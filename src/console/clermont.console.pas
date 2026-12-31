{ Terminal commands: TCommand, text signature, output, questions and Clermont. }
unit Clermont.Console;

{$mode objfpc}{$H+}

interface

uses
  {$ifdef unix}BaseUnix, TermIO,{$endif}
  Classes, SysUtils, Contnrs, Clermont.Scope, Clermont.Contracts, Clermont.Container;

type
  { answers in place of the terminal (tests). Options is only set for Choice. False = use the default answer }
  TQuestionKind = (qkAsk, qkSecret, qkConfirm, qkChoice);
  TQuestionHandler = function(Kind: TQuestionKind; const Question: string; const Options: array of string;
    out Answer: string): Boolean of object;

  EConsole = class(Exception);
  { stops the command with code 1 }
  ECommandFail = class(EConsole);

  { where the text goes: the screen, or memory when called by Cli.Call with capture }
  TConsoleOutput = class
  private
    FBuffer: string;
    FCapture, FColor, FQuiet: Boolean;
    FQuestion: TQuestionHandler;
  public
    constructor Create(Capture: Boolean);
    procedure Write(const Content: string);
    procedure WriteLn(const Content: string; const Color: string = '');
    { captured text }
    property Text: string read FBuffer;
    property OnQuestion: TQuestionHandler read FQuestion write FQuestion;
    property Color: Boolean read FColor write FColor;
    property Quiet: Boolean read FQuiet write FQuiet;
  end;

  TInputDef = record
    Name, Shortcut, Help, Default: string;
    IsOption, TakesValue, Required, IsArray, Given: Boolean;
    Values: TStringArray;
  end;

  TCommandDef = record
    Name: string;
    Items: array of TInputDef;
  end;

  TProgressBar = class;

  TCommand = class(TInjectable)
  private
    FDef: TCommandDef;
    FOut: TConsoleOutput;
    FInteractive: Boolean;
    FExitCode: Integer;
    function Find(const Name: string; IsOption: Boolean): Integer;
    procedure Parse(const Args: TStringArray);
    function ReadAnswer(Kind: TQuestionKind; const Question: string; const Options: array of string; out Text: string): Boolean;
  public
    { 'mail:send {user : User ID} {cc?} {ids*} {--queue=default : Queue} {--F|force}' }
    function Signature: string; virtual; abstract;
    function Description: string; virtual;
    { not shown in list }
    function Hidden: Boolean; virtual;
    { exit code; 0 = success }
    function Handle: Integer; virtual; abstract;

    function Argument(const Name: string): string;
    { arguments with * }
    function ArgumentList(const Name: string): TStringArray;
    { option value; '' if not given and without a default }
    function Option(const Name: string): string;
    function OptionInt(const Name: string; Default: Int64 = 0): Int64;
    function OptionList(const Name: string): TStringArray;
    { was the option passed (with or without a value)? }
    function HasOption(const Name: string): Boolean;

    procedure Line(const Text: string = '');
    procedure Info(const Text: string);
    procedure Error(const Text: string);
    procedure Warn(const Text: string);
    procedure Comment(const Text: string);
    procedure NewLine(Count: Integer = 1);
    { Rows: cells in sequence, row by row }
    procedure Table(const Headers: array of string; const Cells: array of string);
    function Ask(const Question: string; const Default: string = ''): string;
    { does not show what is typed }
    function Secret(const Question: string): string;
    { without a terminal (deploy, cron), returns Default }
    function Confirm(const Question: string; Default: Boolean = False): Boolean;
    function Choice(const Question: string; const Options: array of string; Default: Integer = 0): string;
    { Bar := CreateProgressBar(100); Bar.Advance; Bar.Finish. Freed with the command }
    function CreateProgressBar(Max: Integer): TProgressBar;
    procedure Fail(const Text: string);
    { runs another command with the same output }
    function Call(const Command: string; const Args: array of string): Integer;
    property Output: TConsoleOutput read FOut;
    { to use Line, Table... outside Clermont (tests) }
    procedure UseOutput(Target: TConsoleOutput);
    { False with --no-interaction or inside Cli.Call }
    property Interactive: Boolean read FInteractive;
    { what was typed, already parsed by the signature }
    property Definition: TCommandDef read FDef;
    { only for commands created with Cli.Command: the exit code }
    property ExitCode: Integer read FExitCode write FExitCode;
  end;
  TCommandClass = class of TCommand;

  TProgressBar = class(TManaged)
  private
    FOut: TConsoleOutput;
    FMax, FAt, FShown: Integer;
    procedure Draw;
  public
    procedure Advance(Steps: Integer = 1);
    procedure Finish;
  end;

  { command built from a function, in routes/console.pas }
  TClosureProc = procedure(Command: TCommand);

  TCommandEntry = class
  private
    FClass: TCommandClass;
    FProc: TClosureProc;
    FSignature, FPurpose, FName: string;
    FHidden: Boolean;
  public
    function Purpose(const Text: string): TCommandEntry;
    property Name: string read FName;
    property Description: string read FPurpose;
  end;

  TCli = class
  private
    FEntries: TFPObjectList;
    function Find(const Name: string): TCommandEntry;
    function Suggest(const Name: string): string;
    function Execute(CommandEntry: TCommandEntry; const Args: TStringArray; Target: TConsoleOutput; Interactive: Boolean): Integer;
    procedure PrintList(Target: TConsoleOutput; const Filter: string);
    procedure PrintHelp(CommandEntry: TCommandEntry; Target: TConsoleOutput);
    function RunWith(const Args: TStringArray; Target: TConsoleOutput; Interactive: Boolean): Integer;
  public
    { name shown at the top of list }
    Title: string;
    constructor Create;
    destructor Destroy; override;
    procedure Add(ACommand: TCommandClass); overload;
    procedure Add(const List: array of TCommandClass); overload;
    { Cli.Command('clear {--all}', ClearProc).Purpose('Deletes the files') }
    function Command(const Signature: string; Proc: TClosureProc): TCommandEntry;
    function Has(const Name: string): Boolean;
    { runs from inside the app: Cli.Call('mail:send', ['1', '--queue=default']) }
    function Call(const Name: string; const Args: array of string): Integer; overload;
    { whole line: Cli.Call('mail:send 1 --queue=default') }
    function Call(const Line: string): Integer; overload;
    { keeps what the command wrote }
    function Call(const Name: string; const Args: array of string; out Output: string): Integer; overload;
    { with the caller's output (and answers, in OnQuestion); Args[0] = command name }
    function CallOn(Target: TConsoleOutput; const Args: TStringArray; Interactive: Boolean = False): Integer;
    { command line of the process; returns the exit code }
    function Run(const Args: TStringArray): Integer;
    function Names: TStringArray;
  end;

function Cli: TCli;
{ splits the signature into name, arguments and options }
function ParseSignature(const Content: string): TCommandDef;
{ ParamStr(1..n) }
function CommandLine: TStringArray;
{ 'a "b c" d' -> ['a', 'b c', 'd'] }
function SplitCommandLine(const Text: string): TStringArray;

implementation

const
  Green = '32';
  Yellow = '33';
  Red = '31';
  Gray = '90';

type
  TClosureCommand = class(TCommand)
  private
    FEntry: TCommandEntry;
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

var
  Main: TCli;

function Cli: TCli;
begin
  Result := Main;
end;

procedure Push(var Items: TStringArray; const Text: string);
begin
  SetLength(Items, Length(Items) + 1);
  Items[High(Items)] := Text;
end;

{ width on screen: counts characters, not bytes }
function Width(const Text: string): Integer;
var
  Character: Char;
begin
  Result := 0;
  for Character in Text do
    if Ord(Character) and $C0 <> $80 then Inc(Result);
end;

function Pad(const Text: string; Count: Integer): string;
begin
  Result := Text + StringOfChar(' ', Count - Width(Text));
end;

function IsTerminal(Handle: Integer): Boolean;
begin
  {$ifdef unix}Result := IsATTY(Handle) = 1;{$else}Result := True;{$endif}
end;

function CommandLine: TStringArray;
var
  I: Integer;
begin
  Result := nil;
  for I := 1 to ParamCount do Push(Result, ParamStr(I));
end;

function SplitCommandLine(const Text: string): TStringArray;
var
  I: Integer;
  Quote: Char;
  Item: string;
  Open: Boolean;
begin
  Result := nil;
  Item := '';
  Open := False;
  Quote := #0;
  for I := 1 to Length(Text) do
    if Quote <> #0 then
    begin
      if Text[I] = Quote then Quote := #0 else Item := Item + Text[I];
    end
    else if Text[I] in ['"', ''''] then
    begin
      Quote := Text[I];
      Open := True;
    end
    else if Text[I] = ' ' then
    begin
      if Open or (Item <> '') then Push(Result, Item);
      Item := '';
      Open := False;
    end
    else
      Item := Item + Text[I];
  if Open or (Item <> '') then Push(Result, Item);
end;

{ ---------- signature ---------- }

function ParseSignature(const Content: string): TCommandDef;
var
  Position, Count, Size, Index: Integer;
  Text: string;
  Input: TInputDef;
begin
  Result := Default(TCommandDef);
  Position := Pos('{', Content);
  if Position = 0 then Position := Length(Content) + 1;
  Result.Name := Trim(Copy(Content, 1, Position - 1));
  if (Result.Name = '') or (Pos(' ', Result.Name) > 0) then raise EConsole.Create('Invalid command signature: ' + Content);
  while Position <= Length(Content) do
  begin
    Count := Pos('}', Content, Position);
    if Count = 0 then raise EConsole.Create('Missing closing brace for { in the signature: ' + Content);
    Text := Trim(Copy(Content, Position + 1, Count - Position - 1));
    Position := Pos('{', Content, Count);
    if Position = 0 then Position := Length(Content) + 1;

    Input := Default(TInputDef);
    { ' : ' separates the description }
    Index := Pos(' : ', Text);
    if Index > 0 then
    begin
      Input.Help := Trim(Copy(Text, Index + 3, MaxInt));
      Text := Trim(Copy(Text, 1, Index - 1));
    end;
    if Copy(Text, 1, 2) = '--' then
    begin
      Input.IsOption := True;
      System.Delete(Text, 1, 2);
      Index := Pos('|', Text);
      if Index > 0 then
      begin
        Input.Shortcut := Copy(Text, 1, Index - 1);
        System.Delete(Text, 1, Index);
      end;
      Index := Pos('=', Text);
      if Index > 0 then
      begin
        Input.TakesValue := True;
        Input.Default := Copy(Text, Index + 1, MaxInt);
        SetLength(Text, Index - 1);
        if Input.Default = '*' then
        begin
          Input.IsArray := True;
          Input.Default := '';
        end;
      end;
    end
    else
    begin
      Input.TakesValue := True;
      Input.Required := True;
      Index := Pos('=', Text);
      if Index > 0 then
      begin
        Input.Default := Copy(Text, Index + 1, MaxInt);
        Input.Required := False;
        SetLength(Text, Index - 1);
      end;
      while (Text <> '') and (Text[Length(Text)] in ['?', '*']) do
      begin
        if Text[Length(Text)] = '?' then Input.Required := False else Input.IsArray := True;
        SetLength(Text, Length(Text) - 1);
      end;
    end;
    Input.Name := Trim(Text);
    if Input.Name = '' then raise EConsole.Create('Argument without a name in the signature: ' + Content);
    Size := Length(Result.Items);
    SetLength(Result.Items, Size + 1);
    Result.Items[Size] := Input;
  end;
end;

{ ---------- TConsoleOutput ---------- }

constructor TConsoleOutput.Create(Capture: Boolean);
begin
  FCapture := Capture;
  FColor := not Capture and IsTerminal(1) and (GetEnvironmentVariable('NO_COLOR') = '');
end;

procedure TConsoleOutput.Write(const Content: string);
begin
  if FCapture then FBuffer := FBuffer + Content
  else if not FQuiet then
  begin
    System.Write(Content);
    Flush(System.Output);
  end;
end;

procedure TConsoleOutput.WriteLn(const Content: string; const Color: string);
begin
  if FColor and (Color <> '') then Write(#27'[' + Color + 'm' + Content + #27'[0m'#10)
  else Write(Content + #10);
end;

{ ---------- TCommand ---------- }

function TCommand.Description: string;
begin
  Result := '';
end;

function TCommand.Hidden: Boolean;
begin
  Result := False;
end;

function TCommand.Find(const Name: string; IsOption: Boolean): Integer;
begin
  for Result := 0 to High(FDef.Items) do
    if (FDef.Items[Result].IsOption = IsOption) and (FDef.Items[Result].Name = Name) then Exit;
  Result := -1;
end;

procedure TCommand.Parse(const Args: TStringArray);
var
  I, Slot, Position: Integer;
  Text, Name, Value: string;
  OnlyArgs, HasValue: Boolean;

  procedure Give(Index: Integer; const Value: string);
  begin
    FDef.Items[Index].Given := True;
    if not FDef.Items[Index].IsArray then FDef.Items[Index].Values := nil;
    Push(FDef.Items[Index].Values, Value);
  end;

  procedure GiveArgument(const Value: string);
  var
    First: Integer;
  begin
    for First := 0 to High(FDef.Items) do
      if not FDef.Items[First].IsOption and (not FDef.Items[First].Given or FDef.Items[First].IsArray) then
      begin
        Give(First, Value);
        Exit;
      end;
    raise EConsole.CreateFmt('Too many arguments: "%s"', [Value]);
  end;

begin
  OnlyArgs := False;
  I := 0;
  while I < Length(Args) do
  begin
    Text := Args[I];
    Inc(I);
    if OnlyArgs or (Text = '') or (Text = '-') or (Text[1] <> '-') then
    begin
      GiveArgument(Text);
      Continue;
    end;
    if Text = '--' then
    begin
      OnlyArgs := True;
      Continue;
    end;
    HasValue := False;
    Value := '';
    if Text[2] = '-' then
    begin
      Name := Copy(Text, 3, MaxInt);
      Position := Pos('=', Name);
      if Position > 0 then
      begin
        HasValue := True;
        Value := Copy(Name, Position + 1, MaxInt);
        SetLength(Name, Position - 1);
      end;
      Slot := Find(Name, True);
      if Slot < 0 then raise EConsole.CreateFmt('The "--%s" option does not exist.', [Name]);
    end
    else
    begin
      { -Qvalue, -Q value or combined flags: -mcr }
      System.Delete(Text, 1, 1);
      repeat
        Slot := -1;
        for Position := 0 to High(FDef.Items) do
          if FDef.Items[Position].IsOption and (FDef.Items[Position].Shortcut <> '') and
            (Copy(Text, 1, Length(FDef.Items[Position].Shortcut)) = FDef.Items[Position].Shortcut) then Slot := Position;
        if Slot < 0 then raise EConsole.CreateFmt('The "-%s" option does not exist.', [Text]);
        System.Delete(Text, 1, Length(FDef.Items[Slot].Shortcut));
        if FDef.Items[Slot].TakesValue or (Text = '') then Break;
        Give(Slot, 'true');
      until False;
      Value := Text;
      HasValue := Value <> '';
      Name := FDef.Items[Slot].Name;
    end;
    if not FDef.Items[Slot].TakesValue then
    begin
      if HasValue then raise EConsole.CreateFmt('The "--%s" option does not accept a value.', [Name]);
      Give(Slot, 'true');
      Continue;
    end;
    if not HasValue and (I < Length(Args)) and ((Args[I] = '') or (Args[I][1] <> '-')) then
    begin
      Value := Args[I];
      Inc(I);
    end;
    Give(Slot, Value);
  end;
  for I := 0 to High(FDef.Items) do
    if FDef.Items[I].Required and not FDef.Items[I].Given then
      raise EConsole.CreateFmt('Missing argument "%s".', [FDef.Items[I].Name]);
end;

function TCommand.Argument(const Name: string): string;
var
  Index: Integer;
begin
  Index := Find(Name, False);
  if Index < 0 then raise EConsole.CreateFmt('The command %s does not have the argument %s', [FDef.Name, Name]);
  if FDef.Items[Index].Given then Result := FDef.Items[Index].Values[0] else Result := FDef.Items[Index].Default;
end;

function TCommand.ArgumentList(const Name: string): TStringArray;
var
  Index: Integer;
begin
  Index := Find(Name, False);
  if Index < 0 then raise EConsole.CreateFmt('The command %s does not have the argument %s', [FDef.Name, Name]);
  Result := FDef.Items[Index].Values;
end;

function TCommand.Option(const Name: string): string;
var
  Index: Integer;
begin
  Index := Find(Name, True);
  if Index < 0 then raise EConsole.CreateFmt('The command %s does not have the option %s', [FDef.Name, Name]);
  if FDef.Items[Index].Given then Result := FDef.Items[Index].Values[High(FDef.Items[Index].Values)]
  else Result := FDef.Items[Index].Default;
end;

function TCommand.OptionInt(const Name: string; Default: Int64): Int64;
var
  Text: string;
begin
  Text := Option(Name);
  if Text = '' then Exit(Default);
  if not TryStrToInt64(Text, Result) then raise EConsole.CreateFmt('--%s must be an integer', [Name]);
end;

function TCommand.OptionList(const Name: string): TStringArray;
var
  Index: Integer;
begin
  Index := Find(Name, True);
  if Index < 0 then raise EConsole.CreateFmt('The command %s does not have the option %s', [FDef.Name, Name]);
  Result := FDef.Items[Index].Values;
end;

function TCommand.HasOption(const Name: string): Boolean;
var
  Index: Integer;
begin
  Index := Find(Name, True);
  if Index < 0 then raise EConsole.CreateFmt('The command %s does not have the option %s', [FDef.Name, Name]);
  Result := FDef.Items[Index].Given;
end;

procedure TCommand.Line(const Text: string);
begin
  FOut.WriteLn(Text);
end;

procedure TCommand.Info(const Text: string);
begin
  FOut.WriteLn(Text, Green);
end;

procedure TCommand.Error(const Text: string);
begin
  FOut.WriteLn(Text, Red);
end;

procedure TCommand.Warn(const Text: string);
begin
  FOut.WriteLn(Text, Yellow);
end;

procedure TCommand.Comment(const Text: string);
begin
  FOut.WriteLn(Text, Gray);
end;

procedure TCommand.NewLine(Count: Integer);
begin
  while Count > 0 do
  begin
    FOut.WriteLn('');
    Dec(Count);
  end;
end;

procedure TCommand.Table(const Headers: array of string; const Cells: array of string);
var
  Widths: array of Integer;
  I, Cols: Integer;
  Rule, Row: string;
begin
  Cols := Length(Headers);
  if (Cols = 0) or (Length(Cells) mod Cols <> 0) then
    raise EConsole.Create('Table: the number of cells does not match the number of columns');
  Widths := nil;
  SetLength(Widths, Cols);
  for I := 0 to High(Headers) do Widths[I] := Width(Headers[I]);
  for I := 0 to High(Cells) do
    if Width(Cells[I]) > Widths[I mod Cols] then Widths[I mod Cols] := Width(Cells[I]);
  Rule := '+';
  for I := 0 to Cols - 1 do Rule := Rule + StringOfChar('-', Widths[I] + 2) + '+';
  Line(Rule);
  Row := '|';
  for I := 0 to Cols - 1 do Row := Row + ' ' + Pad(Headers[I], Widths[I]) + ' |';
  Line(Row);
  Line(Rule);
  Row := '|';
  for I := 0 to High(Cells) do
  begin
    Row := Row + ' ' + Pad(Cells[I], Widths[I mod Cols]) + ' |';
    if I mod Cols = Cols - 1 then
    begin
      Line(Row);
      Row := '|';
    end;
  end;
  if Length(Cells) > 0 then Line(Rule);
end;

function TCommand.ReadAnswer(Kind: TQuestionKind; const Question: string; const Options: array of string; out Text: string): Boolean;
begin
  Text := '';
  if Assigned(FOut.FQuestion) then
  begin
    Result := FOut.FQuestion(Kind, Question, Options, Text);
    { the line break the user's Enter would give; Secret already writes its own }
    if Result and (Kind <> qkSecret) then FOut.WriteLn('');
    Exit;
  end;
  Result := FInteractive and not Eof(System.Input);
  if Result then ReadLn(System.Input, Text);
end;

function TCommand.Ask(const Question: string; const Default: string): string;
begin
  if Default = '' then FOut.Write(Question + ': ') else FOut.Write(Question + ' [' + Default + ']: ');
  if not ReadAnswer(qkAsk, Question, [], Result) then FOut.WriteLn('');
  Result := Trim(Result);
  if Result = '' then Result := Default;
end;

function TCommand.Secret(const Question: string): string;
{$ifdef unix}
var
  Old, New: TermIOs;
  Tty: Boolean;
{$endif}
begin
  FOut.Write(Question + ': ');
  {$ifdef unix}
  Tty := FInteractive and IsTerminal(0) and (TCGetAttr(0, Old) = 0);
  if Tty then
  begin
    New := Old;
    New.c_lflag := New.c_lflag and not ECHO;
    TCSetAttr(0, TCSANOW, New);
  end;
  try
    ReadAnswer(qkSecret, Question, [], Result);
  finally
    if Tty then TCSetAttr(0, TCSANOW, Old);
    FOut.WriteLn('');
  end;
  {$else}
  ReadAnswer(qkSecret, Question, [], Result);
  {$endif}
end;

function TCommand.Confirm(const Question: string; Default: Boolean): Boolean;
var
  Text: string;
begin
  if Default then FOut.Write(Question + ' (S/n) ') else FOut.Write(Question + ' (s/N) ');
  if not ReadAnswer(qkConfirm, Question, [], Text) then
  begin
    FOut.WriteLn('');
    Exit(Default);
  end;
  case LowerCase(Trim(Text)) of
    '': Result := Default;
    'y', 'yes': Result := True;
  else
    Result := False;
  end;
end;

function TCommand.Choice(const Question: string; const Options: array of string; Default: Integer): string;
var
  I, Count: Integer;
  Text: string;
begin
  if (Default < 0) or (Default > High(Options)) then raise EConsole.Create('Choice: invalid default option');
  repeat
    Line(Question);
    for I := 0 to High(Options) do Line('  [' + IntToStr(I) + '] ' + Options[I]);
    FOut.Write('> ');
    if not ReadAnswer(qkChoice, Question, Options, Text) or (Trim(Text) = '') then Exit(Options[Default]);
    Text := Trim(Text);
    if TryStrToInt(Text, Count) and (Count >= 0) and (Count <= High(Options)) then Exit(Options[Count]);
    for I := 0 to High(Options) do
      if CompareText(Options[I], Text) = 0 then Exit(Options[I]);
    Error('Invalid option: ' + Text);
  until False;
end;

function TCommand.CreateProgressBar(Max: Integer): TProgressBar;
begin
  Result := TProgressBar.Create;
  Result.FOut := FOut;
  Result.FMax := Max;
  Result.FShown := -1;
  Result.Draw;
end;

procedure TCommand.Fail(const Text: string);
begin
  raise ECommandFail.Create(Text);
end;

function TCommand.Call(const Command: string; const Args: array of string): Integer;
var
  CommandEntry: TCommandEntry;
  List: TStringArray;
  I: Integer;
begin
  CommandEntry := Cli.Find(Command);
  if CommandEntry = nil then raise EConsole.CreateFmt('Command "%s" not found.', [Command]);
  List := nil;
  for I := 0 to High(Args) do Push(List, Args[I]);
  Result := Cli.Execute(CommandEntry, List, FOut, FInteractive);
end;

procedure TCommand.UseOutput(Target: TConsoleOutput);
begin
  FOut := Target;
end;

{ ---------- TProgressBar ---------- }

procedure TProgressBar.Draw;
var
  Percent, Filled: Integer;
begin
  if FMax <= 0 then Percent := 100 else Percent := Int64(FAt) * 100 div FMax;
  { outside a terminal, only the final result }
  if (Percent = FShown) or (not FOut.Color and (Percent < 100)) then Exit;
  FShown := Percent;
  Filled := Percent * 28 div 100;
  if FOut.Color then FOut.Write(#13);
  FOut.Write(Format(' %d/%d [%s%s] %3d%%', [FAt, FMax, StringOfChar('=', Filled), StringOfChar('-', 28 - Filled), Percent]));
end;

procedure TProgressBar.Advance(Steps: Integer);
begin
  Inc(FAt, Steps);
  if FAt > FMax then FAt := FMax;
  Draw;
end;

procedure TProgressBar.Finish;
begin
  FAt := FMax;
  Draw;
  FOut.WriteLn('');
end;

{ ---------- TClosureCommand ---------- }

function TClosureCommand.Signature: string;
begin
  Result := FEntry.FSignature;
end;

function TClosureCommand.Description: string;
begin
  Result := FEntry.FPurpose;
end;

function TClosureCommand.Handle: Integer;
begin
  FEntry.FProc(Self);
  Result := FExitCode;
end;

function TCommandEntry.Purpose(const Text: string): TCommandEntry;
begin
  FPurpose := Text;
  Result := Self;
end;

{ ---------- TCli ---------- }

constructor TCli.Create;
begin
  FEntries := TFPObjectList.Create(True);
end;

destructor TCli.Destroy;
begin
  FEntries.Free;
  inherited Destroy;
end;

procedure TCli.Add(ACommand: TCommandClass);
var
  CommandEntry, Old: TCommandEntry;
  Cmd: TCommand;
  Previous: TScope;
begin
  CommandEntry := TCommandEntry.Create;
  try
    CommandEntry.FClass := ACommand;
    Previous := SwitchScope(nil);
    try
      Cmd := TCommand(ACommand.Create);
      try
        CommandEntry.FSignature := Cmd.Signature;
        CommandEntry.FPurpose := Cmd.Description;
        CommandEntry.FHidden := Cmd.Hidden;
      finally
        Cmd.Free;
      end;
    finally
      SwitchScope(Previous);
    end;
    CommandEntry.FName := ParseSignature(CommandEntry.FSignature).Name;
  except
    CommandEntry.Free;
    raise;
  end;
  { an app command replaces the framework one with the same name }
  Old := Find(CommandEntry.FName);
  if Old <> nil then FEntries.Remove(Old);
  FEntries.Add(CommandEntry);
end;

procedure TCli.Add(const List: array of TCommandClass);
var
  I: Integer;
begin
  for I := 0 to High(List) do Add(List[I]);
end;

function TCli.Command(const Signature: string; Proc: TClosureProc): TCommandEntry;
var
  Old: TCommandEntry;
  Name: string;
begin
  Name := ParseSignature(Signature).Name;
  Old := Find(Name);
  if Old <> nil then FEntries.Remove(Old);
  Result := TCommandEntry.Create;
  FEntries.Add(Result);
  Result.FClass := TClosureCommand;
  Result.FProc := Proc;
  Result.FSignature := Signature;
  Result.FName := Name;
end;

function TCli.Find(const Name: string): TCommandEntry;
var
  I: Integer;
begin
  for I := 0 to FEntries.Count - 1 do
    if TCommandEntry(FEntries[I]).FName = Name then Exit(TCommandEntry(FEntries[I]));
  Result := nil;
end;

function TCli.Has(const Name: string): Boolean;
begin
  Result := Find(Name) <> nil;
end;

function TCli.Names: TStringArray;
var
  Lines: TStringList;
  I: Integer;
begin
  Result := nil;
  Lines := TStringList.Create;
  try
    for I := 0 to FEntries.Count - 1 do
      if not TCommandEntry(FEntries[I]).FHidden then Lines.Add(TCommandEntry(FEntries[I]).FName);
    Lines.Sort;
    for I := 0 to Lines.Count - 1 do Push(Result, Lines[I]);
  finally
    Lines.Free;
  end;
end;

{ similar commands, for when the name is mistyped }
function TCli.Suggest(const Name: string): string;
var
  Item, Piece: string;
  All: TStringArray;
  Position: Integer;
begin
  Result := '';
  All := Names;
  { those of the ./clermont tool, when it is what called this program }
  for Item in SplitCommandLine(GetEnvironmentVariable('CLERMONT_TOOL_COMMANDS')) do
    if not Has(Item) then Push(All, Item);
  Position := Pos(':', Name);
  if Position > 0 then Piece := Copy(Name, Position + 1, MaxInt) else Piece := Name;
  for Item in All do
    if ((Piece <> '') and (Pos(Piece, Item) > 0)) or ((Position > 0) and (Copy(Item, 1, Position) = Copy(Name, 1, Position))) then
      Result := Result + #10'  ' + Item;
end;

function TCli.Execute(CommandEntry: TCommandEntry; const Args: TStringArray; Target: TConsoleOutput; Interactive: Boolean): Integer;
var
  Cmd: TCommand;
  Outer: TScope;
  Bag: TManaged;
begin
  Outer := CurrentScope;
  BeginScope;
  try
    { each run has its own Scoped objects, like a request }
    Bag := BeginLifetime;
    try
      Cmd := TCommand(CommandEntry.FClass.Create);
      if Cmd is TClosureCommand then TClosureCommand(Cmd).FEntry := CommandEntry;
      Cmd.FOut := Target;
      Cmd.FInteractive := Interactive;
      Cmd.FDef := ParseSignature(CommandEntry.FSignature);
      Cmd.Parse(Args);
      if not (Cmd is TClosureCommand) then Container.Inject(Cmd);
      try
        Result := Cmd.Handle;
      except
        on Failure: ECommandFail do
        begin
          Cmd.Error(Failure.Message);
          Result := 1;
        end;
      end;
    finally
      EndLifetime(Bag);
    end;
  finally
    UnwindScope(Outer);
  end;
end;

procedure TCli.PrintList(Target: TConsoleOutput; const Filter: string);
var
  All: TStringArray;
  Item, Space, Last: string;
  Size, Position: Integer;
  CommandEntry: TCommandEntry;
begin
  if Title <> '' then Target.WriteLn(Title, Green);
  Target.WriteLn('');
  Target.WriteLn('Usage:', Yellow);
  Target.WriteLn('  command [options] [arguments]      help <command> shows the details');
  Target.WriteLn('');
  Target.WriteLn('Commands:', Yellow);
  All := Names;
  Size := 0;
  for Item in All do
    if Length(Item) > Size then Size := Length(Item);
  { those without a prefix first, then by group }
  Last := '';
  for Item in All do
    if (Pos(':', Item) = 0) and ((Filter = '') or (Pos(Filter, Item) = 1)) then
      Target.WriteLn('  ' + Pad(Item, Size + 2) + Find(Item).FPurpose);
  for Item in All do
  begin
    Position := Pos(':', Item);
    if (Position = 0) or ((Filter <> '') and (Pos(Filter, Item) <> 1)) then Continue;
    Space := Copy(Item, 1, Position - 1);
    if Space <> Last then Target.WriteLn(' ' + Space, Yellow);
    Last := Space;
    CommandEntry := Find(Item);
    Target.WriteLn('  ' + Pad(Item, Size + 2) + CommandEntry.FPurpose);
  end;
end;

procedure TCli.PrintHelp(CommandEntry: TCommandEntry; Target: TConsoleOutput);
var
  Signature: TCommandDef;
  I, Size: Integer;
  Usage, Name: string;
  Labels: TStringArray;
  Pass: Integer;
begin
  Signature := ParseSignature(CommandEntry.FSignature);
  Labels := nil;
  Usage := Signature.Name;
  Size := 0;
  for I := 0 to High(Signature.Items) do
  begin
    if Signature.Items[I].IsOption then
    begin
      if Signature.Items[I].Shortcut <> '' then Name := '-' + Signature.Items[I].Shortcut + ', --' + Signature.Items[I].Name
      else Name := '--' + Signature.Items[I].Name;
      if Signature.Items[I].TakesValue then Name := Name + '=VALUE';
    end
    else
    begin
      Name := Signature.Items[I].Name;
      if Signature.Items[I].IsArray then Name := Name + '...';
      if Signature.Items[I].Required then Usage := Usage + ' <' + Name + '>' else Usage := Usage + ' [' + Name + ']';
    end;
    Push(Labels, Name);
    if Length(Name) > Size then Size := Length(Name);
  end;
  if CommandEntry.FPurpose <> '' then
  begin
    Target.WriteLn('Description:', Yellow);
    Target.WriteLn('  ' + CommandEntry.FPurpose);
    Target.WriteLn('');
  end;
  Target.WriteLn('Usage:', Yellow);
  Target.WriteLn('  ' + Usage + ' [options]');
  for Pass := 0 to 1 do
  begin
    Name := '';
    for I := 0 to High(Signature.Items) do
      if Signature.Items[I].IsOption = (Pass = 1) then
      begin
        if Name = '' then
        begin
          Target.WriteLn('');
          if Pass = 0 then Target.WriteLn('Arguments:', Yellow) else Target.WriteLn('Options:', Yellow);
        end;
        Name := '  ' + Pad(Labels[I], Size + 2) + Signature.Items[I].Help;
        if Signature.Items[I].Default <> '' then Name := Name + ' [default: ' + Signature.Items[I].Default + ']';
        if Signature.Items[I].IsArray and Signature.Items[I].IsOption then Name := Name + ' (can be repeated)';
        Target.WriteLn(Name);
      end;
  end;
end;

function TCli.RunWith(const Args: TStringArray; Target: TConsoleOutput; Interactive: Boolean): Integer;
var
  Rest: TStringArray;
  Name, Arg: string;
  Help, OnlyArgs: Boolean;
  CommandEntry: TCommandEntry;
begin
  Rest := nil;
  Name := '';
  Help := False;
  OnlyArgs := False;
  for Arg in Args do
  begin
    if Arg = '--' then OnlyArgs := True;
    if not OnlyArgs then
      case Arg of
        '-h', '--help': begin Help := True; Continue; end;
        '-q', '--quiet': begin Target.Quiet := True; Continue; end;
        '-n', '--no-interaction': begin Interactive := False; Continue; end;
        '--ansi': begin Target.Color := True; Continue; end;
        '--no-ansi': begin Target.Color := False; Continue; end;
      end;
    if (Name = '') and (Arg <> '') and (Arg[1] <> '-') then Name := Arg else Push(Rest, Arg);
  end;
  if Name = 'help' then
  begin
    Help := True;
    Name := '';
    if Length(Rest) > 0 then Name := Rest[0];
  end;
  if (Name = '') or (Name = 'list') then
  begin
    if (Name = '') and (Length(Rest) > 0) then
    begin
      if (Rest[0] = '--version') or (Rest[0] = '-V') then
      begin
        Target.WriteLn(Title);
        Exit(0);
      end;
      Target.WriteLn('Unknown option: ' + Rest[0], Red);
      Exit(1);
    end;
    if Length(Rest) > 0 then Arg := Rest[0] else Arg := '';
    PrintList(Target, Arg);
    Exit(0);
  end;
  CommandEntry := Find(Name);
  if CommandEntry = nil then
  begin
    Target.WriteLn('The command "' + Name + '" does not exist.', Red);
    Arg := Suggest(Name);
    if Arg <> '' then Target.WriteLn('Did you mean?' + Arg);
    Exit(1);
  end;
  if Help then
  begin
    PrintHelp(CommandEntry, Target);
    Exit(0);
  end;
  Result := Execute(CommandEntry, Rest, Target, Interactive);
end;

function TCli.Run(const Args: TStringArray): Integer;
var
  Target: TConsoleOutput;
begin
  Target := TConsoleOutput.Create(False);
  try
    try
      { without a terminal as input, nobody answers questions }
      Result := RunWith(Args, Target, IsTerminal(0));
    except
      on E: Exception do
      begin
        Target.Quiet := False;
        if E is EConsole then Target.WriteLn(E.Message, Red)
        else Target.WriteLn(E.ClassName + ': ' + E.Message, Red);
        Result := 1;
      end;
    end;
  finally
    Target.Free;
  end;
end;

function TCli.CallOn(Target: TConsoleOutput; const Args: TStringArray; Interactive: Boolean): Integer;
begin
  Result := RunWith(Args, Target, Interactive);
end;

function TCli.Call(const Name: string; const Args: array of string; out Output: string): Integer;
var
  Target: TConsoleOutput;
  List: TStringArray;
  I: Integer;
begin
  List := nil;
  Push(List, Name);
  for I := 0 to High(Args) do Push(List, Args[I]);
  Target := TConsoleOutput.Create(True);
  try
    Result := RunWith(List, Target, False);
    Output := Target.Text;
  finally
    Target.Free;
  end;
end;

function TCli.Call(const Name: string; const Args: array of string): Integer;
var
  Ignored: string;
begin
  Result := Call(Name, Args, Ignored);
end;

function TCli.Call(const Line: string): Integer;
var
  Args: TStringArray;
  Name: string;
begin
  Args := SplitCommandLine(Line);
  if Length(Args) = 0 then raise EConsole.Create('Cli.Call without a command');
  Name := Args[0];
  Delete(Args, 0, 1);
  Result := Call(Name, Args);
end;

initialization
  Main := TCli.Create;

finalization
  Main.Free;

end.
