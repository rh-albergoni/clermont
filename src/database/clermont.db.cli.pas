{ Base of the database commands: options, terminal output and confirmation.
  Does not depend on the database or the server. HOOK: Clermont.Console can take over everything through
  CliWrite, CliConfirm and CliEnvironment, and register the commands from TCliCommand. }
unit Clermont.Db.Cli;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils;

type
  ECli = class(Exception);

  { Parsed options. Accepts --name, --name=value, --name value (if the signature takes a value) and arguments }
  TOptions = record
  private
    FNames, FValues, FArgs: TStringArray;
  public
    (* Signature: '{table? : text} {--step= : text} {--force : text}' *)
    procedure Parse(const Signature: string; const Argv: array of string);
    procedure Add(const Name: string; const Value: string = '');
    procedure AddArg(const Value: string);
    function Has(const Name: string): Boolean;
    function Value(const Name: string; const Default: string = ''): string;
    { integer >= 0; error for anything else }
    function Int(const Name: string; Default: Integer = 0): Integer;
    { every occurrence of the option, comma-separated values included }
    function All(const Name: string): TStringArray;
    function Arg(Index: Integer): string;
  end;

  TCliFunc = function(const O: TOptions): Integer;
  TCliCommand = record
    Name, Signature, Description: string;
    Run: TCliFunc; { returns the exit code }
  end;
  TCliCommands = array of TCliCommand;

  { task with name, dots, time and result }
  TCliTask = record
  private
    FTitle: string;
    FStart: Int64;
  public
    procedure Start(const Title: string);
    procedure Finish(const Status: string); { DONE, FAIL or SKIPPED }
  end;

  TPaint = (pcGray, pcGreen, pcYellow, pcRed);

var
  { output; the text already includes line breaks. nil = terminal }
  CliWrite: procedure(const S: string) = nil;
  { yes/no question. nil = ask in the terminal; without a terminal, the answer is no }
  CliConfirm: function(const Question: string): Boolean = nil;
  { application environment. nil = APP_ENV variable; without it, production }
  CliEnvironment: function: string = nil;

threadvar
  { --no-interaction }
  CliNoInteraction: Boolean;
  { output of the command running on this thread; takes precedence over CliWrite. Clermont.Db.Register points it to Clermont's }
  CliTarget: procedure(const S: string) of object;
  CliTargetColor: Boolean;

{ Finds the command, parses the options, runs it and turns an exception into a message and code 1 }
function RunCli(const Commands: TCliCommands; const Name: string; const Argv: array of string): Integer;

{ a command with its options already parsed }
function RunCommand(const C: TCliCommand; const O: TOptions): Integer;

procedure CliLine(const S: string = '');
procedure CliInfo(const S: string);
procedure CliWarn(const S: string);
procedure CliError(const S: string);
procedure CliTwoColumns(const First, Second: string);
procedure CliBullet(const S: string);
function Paint(const S: string; Color: TPaint; Bold: Boolean = False): string;
{ outside production, or with --force, goes straight on; otherwise asks }
function ConfirmToProceed(const O: TOptions): Boolean;
function Confirm(const Question: string): Boolean;
function FileSizeText(Bytes: Int64): string;
function MicrosecondsNow: Int64;

implementation

uses
  {$ifdef unix}Unix, BaseUnix, termio, {$endif}
  StrUtils;

function MicrosecondsNow: Int64;
{$ifdef unix}
var
  T: TTimeVal;
begin
  fpGetTimeOfDay(@T, nil);
  Result := Int64(T.tv_sec) * 1000000 + T.tv_usec;
end;
{$else}
begin
  Result := Int64(GetTickCount64) * 1000;
end;
{$endif}

function IsTerminal(Handle: Integer): Boolean;
begin
  {$ifdef unix}
  Result := IsATTY(Handle) = 1;
  {$else}
  Result := False;
  {$endif}
end;

function Decorated: Boolean;
begin
  if CliTarget <> nil then Exit(CliTargetColor);
  Result := (CliWrite = nil) and IsTerminal(1) and (GetEnvironmentVariable('NO_COLOR') = '');
end;

function TerminalWidth: Integer;
{$ifdef unix}
var
  W: TWinSize;
{$endif}
begin
  Result := StrToIntDef(GetEnvironmentVariable('COLUMNS'), 0);
  {$ifdef unix}
  if (Result = 0) and IsTerminal(1) and (fpIOCtl(1, TIOCGWINSZ, @W) = 0) then Result := W.ws_col;
  {$endif}
  if Result < 40 then Result := 80;
  if Result > 150 then Result := 150;
end;

procedure Put(const S: string);
begin
  if CliTarget <> nil then
  begin
    CliTarget(S);
    Exit;
  end;
  if CliWrite <> nil then
  begin
    CliWrite(S);
    Exit;
  end;
  Write(S);
  Flush(Output);
end;

procedure CliLine(const S: string);
begin
  Put(S + LineEnding);
end;

{ width on screen: ignores colors and counts letters, not bytes }
function Visible(const S: string): Integer;
var
  I: Integer;
begin
  Result := 0;
  I := 1;
  while I <= Length(S) do
  begin
    if S[I] = #27 then
      while (I <= Length(S)) and (S[I] <> 'm') do Inc(I)
    else if Ord(S[I]) and $C0 <> $80 then Inc(Result);
    Inc(I);
  end;
end;

function Paint(const S: string; Color: TPaint; Bold: Boolean): string;
const
  Codes: array[TPaint] of string = ('90', '32', '33', '31');
begin
  if not Decorated then Exit(S);
  Result := #27'[' + Codes[Color];
  if Bold then Result := Result + ';1';
  Result := Result + 'm' + S + #27'[0m';
end;

procedure Badge(const Word_, Back, S: string);
var
  W, Text: string;
begin
  W := ' ' + Word_ + ' ';
  if Decorated then W := #27'[' + Back + 'm' + W + #27'[0m';
  Text := S;
  if (Text <> '') and not (Text[Length(Text)] in ['.', '?', '!', ':']) then Text := Text + '.';
  CliLine;
  CliLine('  ' + W + ' ' + Text);
  CliLine;
end;

procedure CliInfo(const S: string);
begin
  Badge('INFO', '44;37;1', S);
end;

procedure CliWarn(const S: string);
begin
  Badge('WARN', '43;30;1', S);
end;

procedure CliError(const S: string);
begin
  Badge('ERROR', '41;37;1', S);
end;

procedure CliTwoColumns(const First, Second: string);
var
  Dots: Integer;
  S: string;
begin
  Dots := TerminalWidth - 6 - Visible(First) - Visible(Second);
  if Second = '' then Inc(Dots);
  if Dots < 1 then Dots := 1;
  S := '  ' + First + ' ' + Paint(StringOfChar('.', Dots), pcGray);
  if Second <> '' then S := S + ' ' + Second;
  CliLine(S);
end;

procedure CliBullet(const S: string);
begin
  CliLine('  ' + Paint('⇂', pcGray) + ' ' + S);
end;

{ TCliTask }

procedure TCliTask.Start(const Title: string);
begin
  FTitle := Title;
  FStart := MicrosecondsNow;
  Put('  ' + Title + ' ');
end;

procedure TCliTask.Finish(const Status: string);
var
  Ms: Double;
  T, S: string;
  Dots: Integer;
  F: TFormatSettings;
begin
  F := DefaultFormatSettings;
  F.DecimalSeparator := '.';
  Ms := (MicrosecondsNow - FStart) / 1000;
  if Ms < 1000 then T := FormatFloat('0.00', Ms, F) + 'ms'
  else if Ms < 60000 then T := FormatFloat('0.0', Ms / 1000, F) + 's'
  else T := IntToStr(Trunc(Ms / 60000)) + 'm ' + IntToStr(Trunc(Ms / 1000) mod 60) + 's';
  S := '';
  if Status = 'DONE' then S := Paint(Status, pcGreen, True)
  else if Status = 'FAIL' then S := Paint(Status, pcRed, True)
  else S := Paint(Status, pcYellow, True);
  Dots := TerminalWidth - Visible(FTitle) - Length(T) - 1 - 10;
  if Dots < 1 then Dots := 1;
  Put(Paint(StringOfChar('.', Dots) + ' ' + T, pcGray) + ' ' + S + LineEnding);
end;

{ ---------- options ---------- }

type
  TOptionKind = (okNone, okFlag, okValue);

(* looks for '{--name' in the signature *)
function KindOf(const Signature, Name: string): TOptionKind;
var
  P: Integer;
  After: Char;
begin
  Result := okNone;
  P := Pos('{--' + Name, Signature);
  while P > 0 do
  begin
    After := Signature[P + 3 + Length(Name)];
    if After = '=' then Exit(okValue);
    if After in [' ', '}'] then Exit(okFlag);
    P := PosEx('{--' + Name, Signature, P + 1);
  end;
end;

procedure TOptions.Add(const Name: string; const Value: string);
begin
  SetLength(FNames, Length(FNames) + 1);
  SetLength(FValues, Length(FNames));
  FNames[High(FNames)] := Name;
  FValues[High(FValues)] := Value;
end;

procedure TOptions.AddArg(const Value: string);
begin
  SetLength(FArgs, Length(FArgs) + 1);
  FArgs[High(FArgs)] := Value;
end;

procedure TOptions.Parse(const Signature: string; const Argv: array of string);
var
  I, P: Integer;
  S, N, V: string;
  K: TOptionKind;
begin
  FNames := nil;
  FValues := nil;
  FArgs := nil;
  I := 0;
  while I <= High(Argv) do
  begin
    S := Argv[I];
    Inc(I);
    if S = '-n' then S := '--no-interaction';
    if Copy(S, 1, 2) <> '--' then
    begin
      if (S <> '') and (S[1] = '-') then raise ECli.Create('The option "' + S + '" does not exist');
      if Pos('{' , StringReplace(Signature, '{--', '', [rfReplaceAll])) = 0 then
        raise ECli.Create('Unexpected argument: ' + S);
      AddArg(S);
      Continue;
    end;
    P := Pos('=', S);
    if P = 0 then P := Length(S) + 1;
    N := Copy(S, 3, P - 3);
    V := Copy(S, P + 1, MaxInt);
    if N = 'no-interaction' then
    begin
      Add(N);
      Continue;
    end;
    K := KindOf(Signature, N);
    if K = okNone then raise ECli.Create('The option "--' + N + '" does not exist');
    if (K = okFlag) and (P <= Length(S)) then raise ECli.Create('The option "--' + N + '" does not accept a value');
    if (K = okValue) and (P > Length(S)) and (I <= High(Argv)) and (Copy(Argv[I], 1, 1) <> '-') then
    begin
      V := Argv[I];
      Inc(I);
    end;
    Add(N, V);
  end;
end;

function TOptions.Has(const Name: string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(FNames) do
    if FNames[I] = Name then Exit(True);
  Result := False;
end;

function TOptions.Value(const Name: string; const Default: string): string;
var
  I: Integer;
begin
  Result := Default;
  for I := 0 to High(FNames) do
    if (FNames[I] = Name) and (FValues[I] <> '') then Result := FValues[I];
end;

function TOptions.Int(const Name: string; Default: Integer): Integer;
var
  S: string;
begin
  S := Value(Name);
  if S = '' then Exit(Default);
  if not TryStrToInt(S, Result) or (Result < 0) then
    raise ECli.Create('--' + Name + ' expects an integer, but got "' + S + '"');
end;

function TOptions.All(const Name: string): TStringArray;
var
  I: Integer;
  Part: string;
begin
  Result := nil;
  for I := 0 to High(FNames) do
    if FNames[I] = Name then
      for Part in FValues[I].Split([',']) do
        if Part <> '' then
        begin
          SetLength(Result, Length(Result) + 1);
          Result[High(Result)] := Part;
        end;
end;

function TOptions.Arg(Index: Integer): string;
begin
  if Index > High(FArgs) then Exit('');
  Result := FArgs[Index];
end;

{ ---------- running ---------- }

function Confirm(const Question: string): Boolean;
var
  S: string;
begin
  if CliNoInteraction then Exit(False);
  if CliConfirm <> nil then Exit(CliConfirm(Question));
  if not IsTerminal(0) then Exit(False);
  Put('  ' + Question + ' (yes/no) [no]: ');
  ReadLn(S);
  S := LowerCase(Trim(S));
  Result := (S = 'y') or (S = 'yes');
end;

function ConfirmToProceed(const O: TOptions): Boolean;
var
  E: string;
begin
  if O.Has('force') then Exit(True);
  if CliEnvironment <> nil then E := CliEnvironment()
  else E := GetEnvironmentVariable('APP_ENV');
  if (E <> '') and (E <> 'production') then Exit(True);
  CliWarn('Application in production');
  Result := Confirm('Are you sure you want to run this command?');
  if not Result then CliWarn('Command canceled. To run without asking, use --force');
end;

function RunCommand(const C: TCliCommand; const O: TOptions): Integer;
var
  Was: Boolean;
begin
  Was := CliNoInteraction;
  try
    if O.Has('no-interaction') then CliNoInteraction := True;
    try
      Result := C.Run(O);
    except
      on E: Exception do
      begin
        CliError(E.Message);
        Result := 1;
      end;
    end;
  finally
    CliNoInteraction := Was;
  end;
end;

function RunCli(const Commands: TCliCommands; const Name: string; const Argv: array of string): Integer;
var
  I: Integer;
  O: TOptions;
begin
  try
    for I := 0 to High(Commands) do
      if Commands[I].Name = Name then
      begin
        O := Default(TOptions);
        O.Parse(Commands[I].Signature, Argv);
        Exit(RunCommand(Commands[I], O));
      end;
    raise ECli.Create('Unknown command: ' + Name);
  except
    on E: Exception do
    begin
      CliError(E.Message);
      Result := 1;
    end;
  end;
end;

function FileSizeText(Bytes: Int64): string;
const
  Units: array[0..5] of string = ('B', 'KB', 'MB', 'GB', 'TB', 'PB');
var
  V: Double;
  I: Integer;
  F: TFormatSettings;
begin
  F := DefaultFormatSettings;
  F.DecimalSeparator := '.';
  V := Bytes;
  I := 0;
  while (V > 900) and (I < High(Units)) do
  begin
    V := V / 1024;
    Inc(I);
  end;
  Result := FormatFloat('0.00', V, F) + ' ' + Units[I];
end;

end.
