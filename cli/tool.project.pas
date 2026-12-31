{ The project as the tool sees it: folders, generated units, compiling and running the app. }
unit Tool.Project;

{$mode objfpc}{$H+}

interface

uses
  {$ifdef unix}BaseUnix, Unix,{$endif}
  Classes, SysUtils, Process, Clermont.Contracts, Clermont.Config, Clermont.Console, Clermont.Commands.Local;

type
  EProject = class(EConsole);
  { bmTest and bmTestDebug: the same program, plus the units in tests/ }
  TBuildMode = (bmDev, bmRelease, bmDebug, bmTest, bmTestDebug);

{ framework folder (CLERMONT_HOME) }
function FrameworkPath(const Path: string = ''): string;
function InProject: Boolean;
procedure RequireProject;
{ dev, or release if APP_ENV=production }
function DefaultMode: TBuildMode;
function BinaryPath(Mode: TBuildMode): string;
{ Recreates Autoload.pas, in bootstrap/cache (or bootstrap/cache/testing), if the file list changed }
procedure WriteAutoload(Mode: TBuildMode = bmDev);
{ Text that changes when any source file changes }
function Fingerprint(Mode: TBuildMode): string;
{ Compiles if needed. False = there was an error (already shown) }
function Build(Mode: TBuildMode; Force: Boolean; Verbose: Boolean = False): Boolean;
{ Replaces this process with the app; only returns if it fails }
function ExecApp(Mode: TBuildMode; const Args: TStringArray): Integer; overload;
{ with a different APP_ENV }
function ExecApp(Mode: TBuildMode; const Args: TStringArray; const AppEnv: string): Integer; overload;
{ serve --watch: recompiles and restarts when a source file changes }
function Watch(Mode: TBuildMode; const Args: TStringArray): Integer;
{ unit with this name in any project folder; '' = does not exist }
function FindUnit(const UnitName: string): string;

implementation

const
  { Folders whose units are added to the program automatically. New module: add a line }
  AutoloadFolders: array[0..10] of string = (
    'config', 'app/Providers', 'app/Policies', 'app/Console/Commands', 'app/Events', 'app/Listeners', 'app/Jobs',
    'app/Notifications', 'database/migrations', 'database/seeders', 'database/factories');
  MormotFolders: array[0..4] of string = ('core', 'net', 'lib', 'crypt', 'db');
  ModeNames: array[TBuildMode] of string = ('dev', 'release', 'debug', 'test', 'test-debug');
  ModeFlags: array[TBuildMode] of string = ('-O1 -gl', '-O3 -Xs', '-gh -gl -dCLERMONT_DEBUG', '-O1 -gl', '-gh -gl -dCLERMONT_DEBUG');
  TestModes = [bmTest, bmTestDebug];

function FrameworkPath(const Path: string): string;
begin
  Result := GetEnvironmentVariable('CLERMONT_HOME');
  if Result = '' then raise EProject.Create('CLERMONT_HOME is not set: use the project''s ./clermont script');
  Result := IncludeTrailingPathDelimiter(Result) + Path;
end;

function InProject: Boolean;
begin
  Result := FileExists(BasePath('bootstrap/app.pas'));
end;

procedure RequireProject;
begin
  if not InProject then raise EProject.Create('bootstrap/app.pas not found: run this from a project folder');
end;

function DefaultMode: TBuildMode;
begin
  if Env('APP_ENV', 'production') = 'production' then Result := bmRelease else Result := bmDev;
end;

function BuildPath(Mode: TBuildMode; const Path: string = ''): string;
begin
  Result := BasePath('build/' + ModeNames[Mode] + '/') + Path;
end;

function BinaryPath(Mode: TBuildMode): string;
begin
  Result := BuildPath(Mode, 'app' + {$ifdef windows}'.exe'{$else}''{$endif});
end;

{ ---------- files ---------- }

{ collects in L the .pas/.inc files of Dir (with a trailing slash), or only those with extension Ext; path relative to Root }
procedure Scan(const Root, Dir: string; Deep: Boolean; L: TStringList; const Ext: string = '');
var
  R: TSearchRec;
begin
  if FindFirst(Root + Dir + '*', faAnyFile, R) <> 0 then
  begin
    FindClose(R);
    Exit;
  end;
  repeat
    if (R.Name = '') or (R.Name[1] = '.') then Continue;
    if (R.Attr and faDirectory) <> 0 then
    begin
      if Deep then Scan(Root, Dir + R.Name + '/', True, L, Ext);
    end
    else if Ext <> '' then
    begin
      if CompareText(ExtractFileExt(R.Name), Ext) = 0 then L.Add(Dir + R.Name);
    end
    else
      case LowerCase(ExtractFileExt(R.Name)) of
        '.pas', '.inc', '.pp': L.Add(Dir + R.Name);
      end;
  until FindNext(R) <> 0;
  FindClose(R);
end;

{ folder of the generated units }
function CacheDir(Mode: TBuildMode): string;
begin
  Result := 'bootstrap/cache/';
  if Mode in TestModes then Result := Result + 'testing/';
end;

{ app source files, without the generated ones }
procedure ProjectFiles(L: TStringList; WithTests: Boolean);
begin
  L.CaseSensitive := True;
  Scan(BasePath, 'app/', True, L);
  Scan(BasePath, 'bootstrap/', False, L);
  Scan(BasePath, 'config/', True, L);
  Scan(BasePath, 'database/', True, L);
  Scan(BasePath, 'routes/', True, L);
  if WithTests then Scan(BasePath, 'tests/', True, L);
  L.Sort;
end;

function FindUnit(const UnitName: string): string;
var
  L: TStringList;
  I: Integer;
begin
  Result := '';
  L := TStringList.Create;
  try
    ProjectFiles(L, True);
    for I := 0 to L.Count - 1 do
      if CompareText(ChangeFileExt(ExtractFileName(L[I]), ''), UnitName) = 0 then Exit(L[I]);
  finally
    L.Free;
  end;
end;

{ 'tests/Feature/Api/X.pas' -> 'CustomerTest', 'Feature/Api': the suite name in the results }
function TestFolders: string;
var
  L: TStringList;
  I: Integer;
begin
  Result := '';
  L := TStringList.Create;
  try
    L.CaseSensitive := True;
    Scan(BasePath, 'tests/', True, L);
    L.Sort;
    for I := 0 to L.Count - 1 do
    begin
      if (LowerCase(ExtractFileExt(L[I])) <> '.pas') or (ExtractFilePath(L[I]) = 'tests/') then Continue;
      if Result <> '' then Result := Result + ',';
      Result := Result + #10'    ''' + ChangeFileExt(ExtractFileName(L[I]), '') + ''', ''' +
        Copy(ExcludeTrailingPathDelimiter(ExtractFilePath(L[I])), 7, MaxInt) + '''';
    end;
  finally
    L.Free;
  end;
end;

procedure WriteAutoload(Mode: TBuildMode);
var
  L, All: TStringList;
  Folders: TStringArray;
  Folder, Text, FileName, S: string;
  I: Integer;
begin
  Folders := nil;
  for Folder in AutoloadFolders do
  begin
    SetLength(Folders, Length(Folders) + 1);
    Folders[High(Folders)] := Folder;
  end;
  All := TStringList.Create;
  if Mode in TestModes then
  begin
    SetLength(Folders, Length(Folders) + 1);
    Folders[High(Folders)] := 'tests';
    All.Add('Clermont.Testing');
    All.Add('Clermont.Testing.Runner');
  end;
  try
    for Folder in Folders do
    begin
      L := TStringList.Create;
      try
        L.CaseSensitive := True;
        Scan(BasePath, Folder + '/', True, L);
        L.Sort;
        for I := 0 to L.Count - 1 do
          if LowerCase(ExtractFileExt(L[I])) = '.pas' then All.Add(ChangeFileExt(ExtractFileName(L[I]), ''));
      finally
        L.Free;
      end;
    end;
    Text := '{ Generated by clermont: do not edit. Brings into the program the units that register themselves. }'#10 +
      'unit Autoload;'#10#10'{$mode objfpc}{$H+}'#10#10'interface'#10#10'implementation'#10;
    for I := 0 to All.Count - 1 do
    begin
      if I = 0 then Text := Text + #10'uses'#10;
      S := ',';
      if I = All.Count - 1 then S := ';';
      Text := Text + '  ' + All[I] + S + #10;
    end;
    if (Mode in TestModes) and (TestFolders <> '') then
      Text := Text + #10'initialization'#10'  RegisterTestFolders([' + TestFolders + ']);'#10;
    Text := Text + #10'end.'#10;
  finally
    All.Free;
  end;
  ForceDirectories(BasePath(CacheDir(Mode)));
  FileName := BasePath(CacheDir(Mode) + 'Autoload.pas');
  if not FileExists(FileName) or (ReadFile(FileName) <> Text) then WriteFile(FileName, Text);
  { the program comes in through an include: that way its object is not confused with the one in config/app.pas }
  FileName := BasePath(CacheDir(Mode) + 'main.pas');
  if Mode in TestModes then Text := '{$I ../../app.pas}'#10 else Text := '{$I ../app.pas}'#10;
  if not FileExists(FileName) or (ReadFile(FileName) <> Text) then WriteFile(FileName, Text);
end;

{ two units with the same name: the compiler would use one of them without warning }
procedure CheckDuplicates(L: TStringList);
var
  Seen: TStringList;
  I, K: Integer;
  Name: string;
begin
  Seen := TStringList.Create;
  try
    Seen.Sorted := True;
    Seen.CaseSensitive := False;
    for I := 0 to L.Count - 1 do
    begin
      if (L[I] = 'bootstrap/app.pas') or (LowerCase(ExtractFileExt(L[I])) <> '.pas') then Continue;
      Name := ChangeFileExt(ExtractFileName(L[I]), '');
      K := Seen.IndexOf(Name);
      if K >= 0 then
        raise EProject.CreateFmt('Two units are named %s: %s and %s. Rename one of them.',
          [Name, L[PtrInt(Seen.Objects[K])], L[I]]);
      Seen.AddObject(Name, TObject(PtrInt(I)));
    end;
  finally
    Seen.Free;
  end;
end;

function Mormot: string;
begin
  Result := GetEnvironmentVariable('MORMOT');
  if (Result = '') or not DirectoryExists(Result + '/src/core') then
    raise EProject.Create('mORMot 2 not found: set MORMOT or create the vendor/mormot2 symlink');
  Result := Result + '/src/';
end;

{ path, date and size on one line; '' if the file does not exist }
function StatLine(const FileName: string): string;
{$ifdef unix}
var
  St: Stat;
begin
  Result := '';
  { nanoseconds: two saves within the same second are different versions }
  if fpStat(FileName, St) = 0 then
    Result := FileName + ' ' + IntToStr(St.st_mtime) + '.' + IntToStr(St.st_mtime_nsec) + ' ' + IntToStr(St.st_size) + #10;
end;
{$else}
var
  R: TSearchRec;
begin
  Result := '';
  if FindFirst(FileName, faAnyFile, R) = 0 then
    Result := FileName + ' ' + IntToStr(R.Time) + ' ' + IntToStr(R.Size) + #10;
  FindClose(R);
end;
{$endif}

function Fingerprint(Mode: TBuildMode): string;
var
  L: TStringList;
  I: Integer;
begin
  Result := ModeFlags[Mode] + ' ' + GetEnvironmentVariable('FPC_EXTRA') + ' ' + GetEnvironmentVariable('MORMOT') + #10;
  L := TStringList.Create;
  try
    ProjectFiles(L, Mode in TestModes);
    for I := 0 to L.Count - 1 do Result := Result + StatLine(BasePath(L[I]));
    L.Clear;
    Scan(FrameworkPath, 'src/', True, L);
    L.Sort;
    for I := 0 to L.Count - 1 do Result := Result + StatLine(FrameworkPath(L[I]));
  finally
    L.Free;
  end;
end;

{ what the app reads on startup, with no need to recompile: .env and translations }
function RuntimeFiles: string;
var
  L: TStringList;
  I: Integer;
begin
  Result := StatLine(BasePath('.env'));
  if GetEnvironmentVariable('APP_ENV') <> '' then
    Result := Result + StatLine(BasePath('.env.' + GetEnvironmentVariable('APP_ENV')));
  L := TStringList.Create;
  try
    Scan(BasePath, 'lang/', True, L, '.json');
    L.Sort;
    for I := 0 to L.Count - 1 do Result := Result + StatLine(BasePath(L[I]));
  finally
    L.Free;
  end;
end;

{ ---------- compiling ---------- }

procedure AddWords(P: TStrings; const S: string);
var
  Item: string;
begin
  for Item in SplitCommandLine(S) do P.Add(Item);
end;

{ is fpc in the PATH? On a production server, usually not }
function FindCompiler: string;
begin
  Result := ExeSearch('fpc' + {$ifdef windows}'.exe'{$else}''{$endif}, GetEnvironmentVariable('PATH'));
end;

{ compiler message with the file path (it only gives the name) and a hint for the most common beginner
  mistake: using a project class without listing its unit }
procedure ShowMessage(Line: string);
const
  NotFound = 'Identifier not found "';
var
  P: Integer;
  FileName, Name: string;
begin
  P := Pos('(', Line);
  if P > 1 then
  begin
    FileName := FindUnit(ChangeFileExt(ExtractFileName(Copy(Line, 1, P - 1)), ''));
    if FileName <> '' then Line := FileName + Copy(Line, P, MaxInt);
  end;
  WriteLn(StdErr, Line);
  P := Pos(NotFound, Line);
  if P = 0 then Exit;
  Name := Copy(Line, P + Length(NotFound), MaxInt);
  Name := Copy(Name, 1, Pos('"', Name) - 1);
  if (Length(Name) < 2) or not (UpCase(Name[1]) in ['T', 'E']) then Exit;
  FileName := FindUnit(Copy(Name, 2, MaxInt));
  if FileName <> '' then
    WriteLn(StdErr, '  -> ', Name, ' is in ', FileName, ': add ', ChangeFileExt(ExtractFileName(FileName), ''), ' to uses');
end;

function RunCompiler(Mode: TBuildMode; L: TStringList; Verbose: Boolean): Boolean;
var
  P: TProcess;
  Dirs, Output_: TStringList;
  I, N: Integer;
  Dir, M, Line, NewBinary: string;
  Buffer: array[0..8191] of Byte;
  Text: TStringStream;
begin
  M := Mormot;
  NewBinary := BuildPath(Mode, 'app.new');
  P := TProcess.Create(nil);
  Dirs := TStringList.Create;
  Output_ := TStringList.Create;
  Text := TStringStream.Create('');
  try
    P.Executable := FindCompiler;
    P.CurrentDirectory := BasePath;
    P.Parameters.Add('-l-');
    P.Parameters.Add('-v0ew');
    AddWords(P.Parameters, ModeFlags[Mode]);
    AddWords(P.Parameters, GetEnvironmentVariable('FPC_EXTRA'));
    { app folders first, so a project unit wins over an FCL one with the same name }
    Dirs.CaseSensitive := True;
    for I := 0 to L.Count - 1 do
    begin
      Dir := ExtractFilePath(L[I]);
      if (Dir <> 'bootstrap/') and (Dirs.IndexOf(Dir) < 0) then Dirs.Add(Dir);
    end;
    Dirs.Add(CacheDir(Mode));
    { the last -Fu is the first one searched }
    for Dir in MormotFolders do
      if DirectoryExists(M + Dir) then P.Parameters.Add('-Fu' + M + Dir);
    P.Parameters.Add('-Fi' + M);
    P.Parameters.Add('-Fi' + M + 'core');
    P.Parameters.Add('-Fi' + M + 'net');
    P.Parameters.Add('-Fu' + FrameworkPath('src/*'));
    P.Parameters.Add('-Fi' + FrameworkPath('src/*'));
    for I := 0 to Dirs.Count - 1 do P.Parameters.Add('-Fu' + ExcludeTrailingPathDelimiter(Dirs[I]));
    P.Parameters.Add('-FU' + ExcludeTrailingPathDelimiter(BuildPath(Mode, 'units')));
    P.Parameters.Add('-o' + NewBinary);
    P.Parameters.Add(CacheDir(Mode) + 'main.pas');
    if Verbose then WriteLn(P.Executable, ' ', StringReplace(Trim(P.Parameters.Text), #10, ' ', [rfReplaceAll]));
    P.Options := [poUsePipes, poStderrToOutPut];
    DeleteFile(NewBinary);
    P.Execute;
    repeat
      N := P.Output.Read(Buffer, SizeOf(Buffer));
      if N > 0 then Text.WriteBuffer(Buffer, N);
    until N <= 0;
    P.WaitOnExit;
    Result := (P.ExitCode = 0) and FileExists(NewBinary);
    Output_.Text := Text.DataString;
    for Line in Output_ do
    begin
      { warnings only for project code; for the framework and mORMot, errors only }
      if Pos('cannot find -l', Line) > 0 then WriteLn(StdErr, Line);   { from the linker: a -dev package is missing }
      if (Pos('Error:', Line) = 0) and (Pos('Fatal:', Line) = 0) then
      begin
        if Pos('Warning:', Line) = 0 then Continue;
        Dir := Copy(Line, 1, Pos('(', Line) - 1);
        if (Dir = '') or (FindUnit(ChangeFileExt(ExtractFileName(Dir), '')) = '') then Continue;
      end;
      if (Pos('returned an error exitcode', Line) > 0) or (Pos('Compilation aborted', Line) > 0) then Continue;
      ShowMessage(Line);
    end;
    if Result then
    begin
      { swaps in one step: a running server keeps the old file open }
      {$ifdef windows}DeleteFile(BinaryPath(Mode));{$endif}
      Result := RenameFile(NewBinary, BinaryPath(Mode));
    end
    else
    begin
      WriteLn(StdErr, 'Compilation failed.');
      if (Pos('static/', Output_.Text) > 0) and (Pos('Linking may fail', Output_.Text) > 0) then
        WriteLn(StdErr, '  -> The mORMot 2 static libraries are missing: run bin/install-mormot and use the two exports it shows (see docs/en/installation.md).');
    end;
  finally
    P.Free;
    Dirs.Free;
    Output_.Free;
    Text.Free;
  end;
end;

{ fpc compares dates with a precision of 2 seconds and may reuse a unit that has just changed.
  This removes the .ppu of everything that changed since the last build. Also that of deleted source files: with it
  in place, a uses of a unit that no longer exists would compile here and only fail on another machine }
procedure DropStale(Mode: TBuildMode; const Before, After: string);
var
  Old, New: TStringList;
  Line: string;
  All: Boolean;

  function FileOf(const Entry: string): string;
  begin
    Result := Copy(Entry, 1, LastDelimiter(' ', Entry) - 1);
    Result := Copy(Result, 1, LastDelimiter(' ', Result) - 1);
  end;

  procedure Drop(const Entry: string);
  var
    Name: string;
  begin
    { the name comes out as written in uses, or in lowercase }
    Name := ChangeFileExt(ExtractFileName(FileOf(Entry)), '.ppu');
    DeleteFile(BuildPath(Mode, 'units/') + Name);
    DeleteFile(BuildPath(Mode, 'units/') + LowerCase(Name));
  end;

begin
  Old := TStringList.Create;
  New := TStringList.Create;
  try
    Old.CaseSensitive := True;
    Old.Sorted := True;
    Old.Text := Before;
    New.Text := After;
    All := False;
    { an .inc can be in any unit }
    for Line in New do
      if (Pos('.inc ', Line) > 0) and (Old.IndexOf(Line) < 0) then All := True;
    for Line in New do
      if (Line <> '') and (All or (Old.IndexOf(Line) < 0)) then Drop(Line);
    for Line in Old do
      if (Line <> '') and (LastDelimiter('/', Line) > 0) and not FileExists(FileOf(Line)) then Drop(Line);
  finally
    Old.Free;
    New.Free;
  end;
end;

function Build(Mode: TBuildMode; Force: Boolean; Verbose: Boolean): Boolean;
var
  L: TStringList;
  Print, StampFile: string;
  {$ifdef unix}Lock: cint;{$endif}
begin
  RequireProject;
  if FindCompiler = '' then
  begin
    if FileExists(BinaryPath(Mode)) then Exit(True);
    raise EProject.Create('Free Pascal (fpc) not found, and ' + BinaryPath(Mode) + ' does not exist');
  end;
  if not ForceDirectories(BuildPath(Mode, 'units')) then
    raise EProject.Create('Could not create ' + BuildPath(Mode));
  { one build at a time per project }
  {$ifdef unix}
  Lock := fpOpen(BasePath('build/.lock'), O_CREAT or O_RDWR, &644);
  if Lock >= 0 then
  begin
    fpFcntl(Lock, F_SETFD, 1 { FD_CLOEXEC });
    fpFlock(Lock, LOCK_EX);
  end;
  try
  {$endif}
    WriteAutoload(Mode);
    StampFile := BuildPath(Mode, '.stamp');
    Print := Fingerprint(Mode);
    if not Force and FileExists(BinaryPath(Mode)) and FileExists(StampFile) and (ReadFile(StampFile) = Print) then
      Exit(True);
    L := TStringList.Create;
    try
      ProjectFiles(L, Mode in TestModes);
      CheckDuplicates(L);
      WriteLn(StdErr, 'Compiling (', ModeNames[Mode], ')...');
      if FileExists(StampFile) then DropStale(Mode, ReadFile(StampFile), Print);
      Result := RunCompiler(Mode, L, Verbose);
      if Result then WriteFile(StampFile, Print);
    finally
      L.Free;
    end;
  {$ifdef unix}
  finally
    if Lock >= 0 then fpClose(Lock);
  end;
  {$endif}
end;

{ ---------- running ---------- }

function ExecApp(Mode: TBuildMode; const Args: TStringArray): Integer;
begin
  Result := ExecApp(Mode, Args, '');
end;

function ExecApp(Mode: TBuildMode; const Args: TStringArray; const AppEnv: string): Integer;
{$ifdef unix}
var
  List: array of AnsiString;
  Vars: array of PAnsiChar;
  Known, EnvLine, S: AnsiString;
  I, N: Integer;
begin
  Flush(Output);
  Flush(StdErr);
  if not SetCurrentDir(BasePath) then raise EProject.Create('Cannot access the project folder');
  List := nil;
  SetLength(List, Length(Args) + 1);
  List[0] := BinaryPath(Mode);
  for I := 0 to High(Args) do List[I + 1] := Args[I];
  { if you mistype "make:modle", the suggestion comes from the app, which does not know the tool's commands }
  Known := 'CLERMONT_TOOL_COMMANDS=';
  for S in Cli.Names do Known := Known + S + ' ';
  EnvLine := 'APP_ENV=' + AppEnv;
  Vars := nil;
  I := 0;
  N := 0;
  while envp[I] <> nil do
  begin
    if (AppEnv = '') or (StrLComp(envp[I], 'APP_ENV=', 8) <> 0) then
    begin
      SetLength(Vars, N + 1);
      Vars[N] := envp[I];
      Inc(N);
    end;
    Inc(I);
  end;
  SetLength(Vars, N + 3);
  Vars[N] := PAnsiChar(Known);
  if AppEnv <> '' then Vars[N + 1] := PAnsiChar(EnvLine) else Vars[N + 1] := nil;
  Vars[N + 2] := nil;
  { the app takes over this process: signals, terminal and exit code just work }
  fpExecVE(BinaryPath(Mode), ArrayStringToPPChar(List, 0), @Vars[0]);
  raise EProject.Create('Could not run ' + BinaryPath(Mode) + ': ' + SysErrorMessage(fpGetErrno));
end;
{$else}
begin
  Result := ExecuteProcess(BinaryPath(Mode), Args);
end;
{$endif}

var
  Interrupted: Boolean = False;

{$ifdef unix}
procedure OnSignal(Sig: cint); cdecl;
begin
  Interrupted := True;
end;
{$endif}

function Watch(Mode: TBuildMode; const Args: TStringArray): Integer;
var
  P: TProcess;
  Print, S: string;

  function Snapshot: string;
  begin
    Result := Fingerprint(Mode) + RuntimeFiles;
  end;

  procedure Start;
  begin
    P := TProcess.Create(nil);
    P.Executable := BinaryPath(Mode);
    P.CurrentDirectory := BasePath;
    for S in Args do P.Parameters.Add(S);
    P.Execute;
  end;

  procedure Stop;
  begin
    if P = nil then Exit;
    if P.Running then
    begin
      {$ifdef unix}fpKill(P.ProcessID, SIGTERM);{$else}P.Terminate(0);{$endif}
      P.WaitOnExit;
    end;
    FreeAndNil(P);
  end;

begin
  P := nil;
  {$ifdef unix}
  fpSignal(SIGINT, @OnSignal);
  fpSignal(SIGTERM, @OnSignal);
  {$endif}
  try
    Print := Snapshot;
    if Build(Mode, False) then Start;
    while not Interrupted do
    begin
      Sleep(500);
      if (P <> nil) and not P.Running then
      begin
        if Interrupted then Break;
        WriteLn(StdErr, 'The server stopped (code ', P.ExitCode, '). Waiting for a change...');
        FreeAndNil(P);
      end;
      S := Snapshot;
      if S = Print then Continue;
      { waits for the editor to finish saving }
      repeat
        Print := S;
        Sleep(150);
        S := Snapshot;
      until (S = Print) or Interrupted;
      if Interrupted then Break;
      { if it does not compile, the previous version stays up }
      try
        if not Build(Mode, False) then Continue;
      except
        on E: EConsole do
        begin
          WriteLn(StdErr, E.Message);
          Continue;
        end;
      end;
      Stop;
      Start;
    end;
  finally
    Stop;
  end;
  Result := 0;
end;

end.
