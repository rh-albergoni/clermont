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

  TCliFunc = function(const Options: TOptions): Integer;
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
  CliWrite: procedure(const Text: string) = nil;
  { yes/no question. nil = ask in the terminal; without a terminal, the answer is no }
  CliConfirm: function(const Question: string): Boolean = nil;
  { application environment. nil = APP_ENV variable; without it, production }
  CliEnvironment: function: string = nil;

threadvar
  { --no-interaction }
  CliNoInteraction: Boolean;
  { output of the command running on this thread; takes precedence over CliWrite. Clermont.Db.Register points it to Clermont's }
  CliTarget: procedure(const Text: string) of object;
  CliTargetColor: Boolean;

{ Finds the command, parses the options, runs it and turns an exception into a message and code 1 }
function RunCli(const Commands: TCliCommands; const Name: string; const Argv: array of string): Integer;

{ a command with its options already parsed }
function RunCommand(const CliCommand: TCliCommand; const Options: TOptions): Integer;

procedure CliLine(const Text: string = '');
procedure CliInfo(const Text: string);
procedure CliWarn(const Text: string);
procedure CliError(const Text: string);
procedure CliTwoColumns(const First, Second: string);
procedure CliBullet(const Text: string);
function Paint(const Text: string; Color: TPaint; Bold: Boolean = False): string;
{ outside production, or with --force, goes straight on; otherwise asks }
function ConfirmToProceed(const Options: TOptions): Boolean;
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
  Time: TTimeVal;
begin
  fpGetTimeOfDay(@Time, nil);
  Result := Int64(Time.tv_sec) * 1000000 + Time.tv_usec;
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
  Size: TWinSize;
{$endif}
begin
  Result := StrToIntDef(GetEnvironmentVariable('COLUMNS'), 0);
  {$ifdef unix}
  if (Result = 0) and IsTerminal(1) and (fpIOCtl(1, TIOCGWINSZ, @Size) = 0) then Result := Size.ws_col;
  {$endif}
  if Result < 40 then Result := 80;
  if Result > 150 then Result := 150;
end;

procedure Put(const Text: string);
begin
  if CliTarget <> nil then
  begin
    CliTarget(Text);
    Exit;
  end;
  if CliWrite <> nil then
  begin
    CliWrite(Text);
    Exit;
  end;
  Write(Text);
  Flush(Output);
end;

procedure CliLine(const Text: string);
begin
  Put(Text + LineEnding);
end;

{ width on screen: ignores colors and counts letters, not bytes }
function Visible(const Text: string): Integer;
var
  Index: Integer;
begin
  Result := 0;
  Index := 1;
  while Index <= Length(Text) do
  begin
    if Text[Index] = #27 then
      while (Index <= Length(Text)) and (Text[Index] <> 'm') do Inc(Index)
    else if Ord(Text[Index]) and $C0 <> $80 then Inc(Result);
    Inc(Index);
  end;
end;

function Paint(const Text: string; Color: TPaint; Bold: Boolean): string;
const
  Codes: array[TPaint] of string = ('90', '32', '33', '31');
begin
  if not Decorated then Exit(Text);
  Result := #27'[' + Codes[Color];
  if Bold then Result := Result + ';1';
  Result := Result + 'm' + Text + #27'[0m';
end;

procedure Badge(const Word_, Back, Content: string);
var
  Term, Text: string;
begin
  Term := ' ' + Word_ + ' ';
  if Decorated then Term := #27'[' + Back + 'm' + Term + #27'[0m';
  Text := Content;
  if (Text <> '') and not (Text[Length(Text)] in ['.', '?', '!', ':']) then Text := Text + '.';
  CliLine;
  CliLine('  ' + Term + ' ' + Text);
  CliLine;
end;

procedure CliInfo(const Text: string);
begin
  Badge('INFO', '44;37;1', Text);
end;

procedure CliWarn(const Text: string);
begin
  Badge('WARN', '43;30;1', Text);
end;

procedure CliError(const Text: string);
begin
  Badge('ERROR', '41;37;1', Text);
end;

procedure CliTwoColumns(const First, Second: string);
var
  Dots: Integer;
  Text: string;
begin
  Dots := TerminalWidth - 6 - Visible(First) - Visible(Second);
  if Second = '' then Inc(Dots);
  if Dots < 1 then Dots := 1;
  Text := '  ' + First + ' ' + Paint(StringOfChar('.', Dots), pcGray);
  if Second <> '' then Text := Text + ' ' + Second;
  CliLine(Text);
end;

procedure CliBullet(const Text: string);
begin
  CliLine('  ' + Paint('⇂', pcGray) + ' ' + Text);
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
  Text, Content: string;
  Dots: Integer;
  Settings: TFormatSettings;
begin
  Settings := DefaultFormatSettings;
  Settings.DecimalSeparator := '.';
  Ms := (MicrosecondsNow - FStart) / 1000;
  if Ms < 1000 then Text := FormatFloat('0.00', Ms, Settings) + 'ms'
  else if Ms < 60000 then Text := FormatFloat('0.0', Ms / 1000, Settings) + 's'
  else Text := IntToStr(Trunc(Ms / 60000)) + 'm ' + IntToStr(Trunc(Ms / 1000) mod 60) + 's';
  Content := '';
  if Status = 'DONE' then Content := Paint(Status, pcGreen, True)
  else if Status = 'FAIL' then Content := Paint(Status, pcRed, True)
  else Content := Paint(Status, pcYellow, True);
  Dots := TerminalWidth - Visible(FTitle) - Length(Text) - 1 - 10;
  if Dots < 1 then Dots := 1;
  Put(Paint(StringOfChar('.', Dots) + ' ' + Text, pcGray) + ' ' + Content + LineEnding);
end;

{ ---------- options ---------- }

type
  TOptionKind = (okNone, okFlag, okValue);

(* looks for '{--name' in the signature *)
function KindOf(const Signature, Name: string): TOptionKind;
var
  Position: Integer;
  After: Char;
begin
  Result := okNone;
  Position := Pos('{--' + Name, Signature);
  while Position > 0 do
  begin
    After := Signature[Position + 3 + Length(Name)];
    if After = '=' then Exit(okValue);
    if After in [' ', '}'] then Exit(okFlag);
    Position := PosEx('{--' + Name, Signature, Position + 1);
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
  Index, Position: Integer;
  Text, Name, Other: string;
  OptionKind: TOptionKind;
begin
  FNames := nil;
  FValues := nil;
  FArgs := nil;
  Index := 0;
  while Index <= High(Argv) do
  begin
    Text := Argv[Index];
    Inc(Index);
    if Text = '-n' then Text := '--no-interaction';
    if Copy(Text, 1, 2) <> '--' then
    begin
      if (Text <> '') and (Text[1] = '-') then raise ECli.Create('The option "' + Text + '" does not exist');
      if Pos('{' , StringReplace(Signature, '{--', '', [rfReplaceAll])) = 0 then
        raise ECli.Create('Unexpected argument: ' + Text);
      AddArg(Text);
      Continue;
    end;
    Position := Pos('=', Text);
    if Position = 0 then Position := Length(Text) + 1;
    Name := Copy(Text, 3, Position - 3);
    Other := Copy(Text, Position + 1, MaxInt);
    if Name = 'no-interaction' then
    begin
      Add(Name);
      Continue;
    end;
    OptionKind := KindOf(Signature, Name);
    if OptionKind = okNone then raise ECli.Create('The option "--' + Name + '" does not exist');
    if (OptionKind = okFlag) and (Position <= Length(Text)) then raise ECli.Create('The option "--' + Name + '" does not accept a value');
    if (OptionKind = okValue) and (Position > Length(Text)) and (Index <= High(Argv)) and (Copy(Argv[Index], 1, 1) <> '-') then
    begin
      Other := Argv[Index];
      Inc(Index);
    end;
    Add(Name, Other);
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
  Text: string;
begin
  Text := Value(Name);
  if Text = '' then Exit(Default);
  if not TryStrToInt(Text, Result) or (Result < 0) then
    raise ECli.Create('--' + Name + ' expects an integer, but got "' + Text + '"');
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
  Text: string;
begin
  if CliNoInteraction then Exit(False);
  if CliConfirm <> nil then Exit(CliConfirm(Question));
  if not IsTerminal(0) then Exit(False);
  Put('  ' + Question + ' (yes/no) [no]: ');
  ReadLn(Text);
  Text := LowerCase(Trim(Text));
  Result := (Text = 'y') or (Text = 'yes');
end;

function ConfirmToProceed(const Options: TOptions): Boolean;
var
  Text: string;
begin
  if Options.Has('force') then Exit(True);
  if CliEnvironment <> nil then Text := CliEnvironment()
  else Text := GetEnvironmentVariable('APP_ENV');
  if (Text <> '') and (Text <> 'production') then Exit(True);
  CliWarn('Application in production');
  Result := Confirm('Are you sure you want to run this command?');
  if not Result then CliWarn('Command canceled. To run without asking, use --force');
end;

function RunCommand(const CliCommand: TCliCommand; const Options: TOptions): Integer;
var
  Was: Boolean;
begin
  Was := CliNoInteraction;
  try
    if Options.Has('no-interaction') then CliNoInteraction := True;
    try
      Result := CliCommand.Run(Options);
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
  Options: TOptions;
begin
  try
    for I := 0 to High(Commands) do
      if Commands[I].Name = Name then
      begin
        Options := Default(TOptions);
        Options.Parse(Commands[I].Signature, Argv);
        Exit(RunCommand(Commands[I], Options));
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
  Number: Double;
  Index: Integer;
  Settings: TFormatSettings;
begin
  Settings := DefaultFormatSettings;
  Settings.DecimalSeparator := '.';
  Number := Bytes;
  Index := 0;
  while (Number > 900) and (Index < High(Units)) do
  begin
    Number := Number / 1024;
    Inc(Index);
  end;
  Result := FormatFloat('0.00', Number, Settings) + ' ' + Units[Index];
end;

end.
