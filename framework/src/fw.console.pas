{ Terminal commands: TCommand, text signature, output, questions and Clermont. }
unit Fw.Console;

{$mode objfpc}{$H+}

interface

uses
  {$ifdef unix}BaseUnix, TermIO,{$endif}
  Classes, SysUtils, Contnrs, Fw.Scope, Fw.Contracts, Fw.Container;

type
  { answers in place of the terminal (tests). Options is only set for Choice. False = use the default answer }
  TQuestionKind = (qkAsk, qkSecret, qkConfirm, qkChoice);
  TQuestionHandler = function(Kind: TQuestionKind; const Question: string; const Options: array of string;
    out Answer: string): Boolean of object;

  EConsole = class(Exception);
  { stops the command with code 1 }
  ECommandFail = class(EConsole);

  { where the text goes: the screen, or memory when called by Clermont.Call with capture }
  TConsoleOutput = class
  private
    FBuffer: string;
    FCapture, FColor, FQuiet: Boolean;
    FQuestion: TQuestionHandler;
  public
    constructor Create(Capture: Boolean);
    procedure Write(const S: string);
    procedure WriteLn(const S: string; const Color: string = '');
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
    function ReadAnswer(Kind: TQuestionKind; const Question: string; const Options: array of string; out S: string): Boolean;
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

    procedure Line(const S: string = '');
    procedure Info(const S: string);
    procedure Error(const S: string);
    procedure Warn(const S: string);
    procedure Comment(const S: string);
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
    procedure Fail(const S: string);
    { runs another command with the same output }
    function Call(const Command: string; const Args: array of string): Integer;
    property Output: TConsoleOutput read FOut;
    { to use Line, Table... outside Clermont (tests) }
    procedure UseOutput(Target: TConsoleOutput);
    { False with --no-interaction or inside Clermont.Call }
    property Interactive: Boolean read FInteractive;
    { what was typed, already parsed by the signature }
    property Definition: TCommandDef read FDef;
    { only for commands created with Clermont.Command: the exit code }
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
    function Purpose(const S: string): TCommandEntry;
    property Name: string read FName;
    property Description: string read FPurpose;
  end;

  TClermont = class
  private
    FEntries: TFPObjectList;
    function Find(const Name: string): TCommandEntry;
    function Suggest(const Name: string): string;
    function Execute(E: TCommandEntry; const Args: TStringArray; Target: TConsoleOutput; Interactive: Boolean): Integer;
    procedure PrintList(Target: TConsoleOutput; const Filter: string);
    procedure PrintHelp(E: TCommandEntry; Target: TConsoleOutput);
    function RunWith(const Args: TStringArray; Target: TConsoleOutput; Interactive: Boolean): Integer;
  public
    { name shown at the top of list }
    Title: string;
    constructor Create;
    destructor Destroy; override;
    procedure Add(C: TCommandClass); overload;
    procedure Add(const List: array of TCommandClass); overload;
    { Clermont.Command('clear {--all}', ClearProc).Purpose('Deletes the files') }
    function Command(const Signature: string; Proc: TClosureProc): TCommandEntry;
    function Has(const Name: string): Boolean;
    { runs from inside the app: Clermont.Call('mail:send', ['1', '--queue=default']) }
    function Call(const Name: string; const Args: array of string): Integer; overload;
    { whole line: Clermont.Call('mail:send 1 --queue=default') }
    function Call(const Line: string): Integer; overload;
    { keeps what the command wrote }
    function Call(const Name: string; const Args: array of string; out Output: string): Integer; overload;
    { with the caller's output (and answers, in OnQuestion); Args[0] = command name }
    function CallOn(Target: TConsoleOutput; const Args: TStringArray; Interactive: Boolean = False): Integer;
    { command line of the process; returns the exit code }
    function Run(const Args: TStringArray): Integer;
    function Names: TStringArray;
  end;

function Clermont: TClermont;
{ splits the signature into name, arguments and options }
function ParseSignature(const S: string): TCommandDef;
{ ParamStr(1..n) }
function CommandLine: TStringArray;
{ 'a "b c" d' -> ['a', 'b c', 'd'] }
function SplitCommandLine(const S: string): TStringArray;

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
  Main: TClermont;

function Clermont: TClermont;
begin
  Result := Main;
end;

procedure Push(var A: TStringArray; const S: string);
begin
  SetLength(A, Length(A) + 1);
  A[High(A)] := S;
end;

{ width on screen: counts characters, not bytes }
function Width(const S: string): Integer;
var
  C: Char;
begin
  Result := 0;
  for C in S do
    if Ord(C) and $C0 <> $80 then Inc(Result);
end;

function Pad(const S: string; N: Integer): string;
begin
  Result := S + StringOfChar(' ', N - Width(S));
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

function SplitCommandLine(const S: string): TStringArray;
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
  for I := 1 to Length(S) do
    if Quote <> #0 then
    begin
      if S[I] = Quote then Quote := #0 else Item := Item + S[I];
    end
    else if S[I] in ['"', ''''] then
    begin
      Quote := S[I];
      Open := True;
    end
    else if S[I] = ' ' then
    begin
      if Open or (Item <> '') then Push(Result, Item);
      Item := '';
      Open := False;
    end
    else
      Item := Item + S[I];
  if Open or (Item <> '') then Push(Result, Item);
end;

{ ---------- signature ---------- }

function ParseSignature(const S: string): TCommandDef;
var
  P, Q, N, K: Integer;
  Text: string;
  D: TInputDef;
begin
  Result := Default(TCommandDef);
  P := Pos('{', S);
  if P = 0 then P := Length(S) + 1;
  Result.Name := Trim(Copy(S, 1, P - 1));
  if (Result.Name = '') or (Pos(' ', Result.Name) > 0) then raise EConsole.Create('Invalid command signature: ' + S);
  while P <= Length(S) do
  begin
    Q := Pos('}', S, P);
    if Q = 0 then raise EConsole.Create('Missing closing brace for { in the signature: ' + S);
    Text := Trim(Copy(S, P + 1, Q - P - 1));
    P := Pos('{', S, Q);
    if P = 0 then P := Length(S) + 1;

    D := Default(TInputDef);
    { ' : ' separates the description }
    K := Pos(' : ', Text);
    if K > 0 then
    begin
      D.Help := Trim(Copy(Text, K + 3, MaxInt));
      Text := Trim(Copy(Text, 1, K - 1));
    end;
    if Copy(Text, 1, 2) = '--' then
    begin
      D.IsOption := True;
      System.Delete(Text, 1, 2);
      K := Pos('|', Text);
      if K > 0 then
      begin
        D.Shortcut := Copy(Text, 1, K - 1);
        System.Delete(Text, 1, K);
      end;
      K := Pos('=', Text);
      if K > 0 then
      begin
        D.TakesValue := True;
        D.Default := Copy(Text, K + 1, MaxInt);
        SetLength(Text, K - 1);
        if D.Default = '*' then
        begin
          D.IsArray := True;
          D.Default := '';
        end;
      end;
    end
    else
    begin
      D.TakesValue := True;
      D.Required := True;
      K := Pos('=', Text);
      if K > 0 then
      begin
        D.Default := Copy(Text, K + 1, MaxInt);
        D.Required := False;
        SetLength(Text, K - 1);
      end;
      while (Text <> '') and (Text[Length(Text)] in ['?', '*']) do
      begin
        if Text[Length(Text)] = '?' then D.Required := False else D.IsArray := True;
        SetLength(Text, Length(Text) - 1);
      end;
    end;
    D.Name := Trim(Text);
    if D.Name = '' then raise EConsole.Create('Argument without a name in the signature: ' + S);
    N := Length(Result.Items);
    SetLength(Result.Items, N + 1);
    Result.Items[N] := D;
  end;
end;

{ ---------- TConsoleOutput ---------- }

constructor TConsoleOutput.Create(Capture: Boolean);
begin
  FCapture := Capture;
  FColor := not Capture and IsTerminal(1) and (GetEnvironmentVariable('NO_COLOR') = '');
end;

procedure TConsoleOutput.Write(const S: string);
begin
  if FCapture then FBuffer := FBuffer + S
  else if not FQuiet then
  begin
    System.Write(S);
    Flush(System.Output);
  end;
end;

procedure TConsoleOutput.WriteLn(const S: string; const Color: string);
begin
  if FColor and (Color <> '') then Write(#27'[' + Color + 'm' + S + #27'[0m'#10)
  else Write(S + #10);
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
  I, K, P: Integer;
  S, Name, Value: string;
  OnlyArgs, HasValue: Boolean;

  procedure Give(Index: Integer; const V: string);
  begin
    FDef.Items[Index].Given := True;
    if not FDef.Items[Index].IsArray then FDef.Items[Index].Values := nil;
    Push(FDef.Items[Index].Values, V);
  end;

  procedure GiveArgument(const V: string);
  var
    X: Integer;
  begin
    for X := 0 to High(FDef.Items) do
      if not FDef.Items[X].IsOption and (not FDef.Items[X].Given or FDef.Items[X].IsArray) then
      begin
        Give(X, V);
        Exit;
      end;
    raise EConsole.CreateFmt('Too many arguments: "%s"', [V]);
  end;

begin
  OnlyArgs := False;
  I := 0;
  while I < Length(Args) do
  begin
    S := Args[I];
    Inc(I);
    if OnlyArgs or (S = '') or (S = '-') or (S[1] <> '-') then
    begin
      GiveArgument(S);
      Continue;
    end;
    if S = '--' then
    begin
      OnlyArgs := True;
      Continue;
    end;
    HasValue := False;
    Value := '';
    if S[2] = '-' then
    begin
      Name := Copy(S, 3, MaxInt);
      P := Pos('=', Name);
      if P > 0 then
      begin
        HasValue := True;
        Value := Copy(Name, P + 1, MaxInt);
        SetLength(Name, P - 1);
      end;
      K := Find(Name, True);
      if K < 0 then raise EConsole.CreateFmt('The "--%s" option does not exist.', [Name]);
    end
    else
    begin
      { -Qvalue, -Q value or combined flags: -mcr }
      System.Delete(S, 1, 1);
      repeat
        K := -1;
        for P := 0 to High(FDef.Items) do
          if FDef.Items[P].IsOption and (FDef.Items[P].Shortcut <> '') and
            (Copy(S, 1, Length(FDef.Items[P].Shortcut)) = FDef.Items[P].Shortcut) then K := P;
        if K < 0 then raise EConsole.CreateFmt('The "-%s" option does not exist.', [S]);
        System.Delete(S, 1, Length(FDef.Items[K].Shortcut));
        if FDef.Items[K].TakesValue or (S = '') then Break;
        Give(K, 'true');
      until False;
      Value := S;
      HasValue := Value <> '';
      Name := FDef.Items[K].Name;
    end;
    if not FDef.Items[K].TakesValue then
    begin
      if HasValue then raise EConsole.CreateFmt('The "--%s" option does not accept a value.', [Name]);
      Give(K, 'true');
      Continue;
    end;
    if not HasValue and (I < Length(Args)) and ((Args[I] = '') or (Args[I][1] <> '-')) then
    begin
      Value := Args[I];
      Inc(I);
    end;
    Give(K, Value);
  end;
  for I := 0 to High(FDef.Items) do
    if FDef.Items[I].Required and not FDef.Items[I].Given then
      raise EConsole.CreateFmt('Missing argument "%s".', [FDef.Items[I].Name]);
end;

function TCommand.Argument(const Name: string): string;
var
  I: Integer;
begin
  I := Find(Name, False);
  if I < 0 then raise EConsole.CreateFmt('The command %s does not have the argument %s', [FDef.Name, Name]);
  if FDef.Items[I].Given then Result := FDef.Items[I].Values[0] else Result := FDef.Items[I].Default;
end;

function TCommand.ArgumentList(const Name: string): TStringArray;
var
  I: Integer;
begin
  I := Find(Name, False);
  if I < 0 then raise EConsole.CreateFmt('The command %s does not have the argument %s', [FDef.Name, Name]);
  Result := FDef.Items[I].Values;
end;

function TCommand.Option(const Name: string): string;
var
  I: Integer;
begin
  I := Find(Name, True);
  if I < 0 then raise EConsole.CreateFmt('The command %s does not have the option %s', [FDef.Name, Name]);
  if FDef.Items[I].Given then Result := FDef.Items[I].Values[High(FDef.Items[I].Values)]
  else Result := FDef.Items[I].Default;
end;

function TCommand.OptionInt(const Name: string; Default: Int64): Int64;
var
  S: string;
begin
  S := Option(Name);
  if S = '' then Exit(Default);
  if not TryStrToInt64(S, Result) then raise EConsole.CreateFmt('--%s must be an integer', [Name]);
end;

function TCommand.OptionList(const Name: string): TStringArray;
var
  I: Integer;
begin
  I := Find(Name, True);
  if I < 0 then raise EConsole.CreateFmt('The command %s does not have the option %s', [FDef.Name, Name]);
  Result := FDef.Items[I].Values;
end;

function TCommand.HasOption(const Name: string): Boolean;
var
  I: Integer;
begin
  I := Find(Name, True);
  if I < 0 then raise EConsole.CreateFmt('The command %s does not have the option %s', [FDef.Name, Name]);
  Result := FDef.Items[I].Given;
end;

procedure TCommand.Line(const S: string);
begin
  FOut.WriteLn(S);
end;

procedure TCommand.Info(const S: string);
begin
  FOut.WriteLn(S, Green);
end;

procedure TCommand.Error(const S: string);
begin
  FOut.WriteLn(S, Red);
end;

procedure TCommand.Warn(const S: string);
begin
  FOut.WriteLn(S, Yellow);
end;

procedure TCommand.Comment(const S: string);
begin
  FOut.WriteLn(S, Gray);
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

function TCommand.ReadAnswer(Kind: TQuestionKind; const Question: string; const Options: array of string; out S: string): Boolean;
begin
  S := '';
  if Assigned(FOut.FQuestion) then
  begin
    Result := FOut.FQuestion(Kind, Question, Options, S);
    { the line break the user's Enter would give; Secret already writes its own }
    if Result and (Kind <> qkSecret) then FOut.WriteLn('');
    Exit;
  end;
  Result := FInteractive and not Eof(System.Input);
  if Result then ReadLn(System.Input, S);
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
  S: string;
begin
  if Default then FOut.Write(Question + ' (S/n) ') else FOut.Write(Question + ' (s/N) ');
  if not ReadAnswer(qkConfirm, Question, [], S) then
  begin
    FOut.WriteLn('');
    Exit(Default);
  end;
  case LowerCase(Trim(S)) of
    '': Result := Default;
    'y', 'yes': Result := True;
  else
    Result := False;
  end;
end;

function TCommand.Choice(const Question: string; const Options: array of string; Default: Integer): string;
var
  I, N: Integer;
  S: string;
begin
  if (Default < 0) or (Default > High(Options)) then raise EConsole.Create('Choice: invalid default option');
  repeat
    Line(Question);
    for I := 0 to High(Options) do Line('  [' + IntToStr(I) + '] ' + Options[I]);
    FOut.Write('> ');
    if not ReadAnswer(qkChoice, Question, Options, S) or (Trim(S) = '') then Exit(Options[Default]);
    S := Trim(S);
    if TryStrToInt(S, N) and (N >= 0) and (N <= High(Options)) then Exit(Options[N]);
    for I := 0 to High(Options) do
      if CompareText(Options[I], S) = 0 then Exit(Options[I]);
    Error('Invalid option: ' + S);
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

procedure TCommand.Fail(const S: string);
begin
  raise ECommandFail.Create(S);
end;

function TCommand.Call(const Command: string; const Args: array of string): Integer;
var
  E: TCommandEntry;
  List: TStringArray;
  I: Integer;
begin
  E := Clermont.Find(Command);
  if E = nil then raise EConsole.CreateFmt('Command "%s" not found.', [Command]);
  List := nil;
  for I := 0 to High(Args) do Push(List, Args[I]);
  Result := Clermont.Execute(E, List, FOut, FInteractive);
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

function TCommandEntry.Purpose(const S: string): TCommandEntry;
begin
  FPurpose := S;
  Result := Self;
end;

{ ---------- TClermont ---------- }

constructor TClermont.Create;
begin
  FEntries := TFPObjectList.Create(True);
end;

destructor TClermont.Destroy;
begin
  FEntries.Free;
  inherited Destroy;
end;

procedure TClermont.Add(C: TCommandClass);
var
  E, Old: TCommandEntry;
  Cmd: TCommand;
  Previous: TScope;
begin
  E := TCommandEntry.Create;
  try
    E.FClass := C;
    Previous := SwitchScope(nil);
    try
      Cmd := TCommand(C.Create);
      try
        E.FSignature := Cmd.Signature;
        E.FPurpose := Cmd.Description;
        E.FHidden := Cmd.Hidden;
      finally
        Cmd.Free;
      end;
    finally
      SwitchScope(Previous);
    end;
    E.FName := ParseSignature(E.FSignature).Name;
  except
    E.Free;
    raise;
  end;
  { an app command replaces the framework one with the same name }
  Old := Find(E.FName);
  if Old <> nil then FEntries.Remove(Old);
  FEntries.Add(E);
end;

procedure TClermont.Add(const List: array of TCommandClass);
var
  I: Integer;
begin
  for I := 0 to High(List) do Add(List[I]);
end;

function TClermont.Command(const Signature: string; Proc: TClosureProc): TCommandEntry;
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

function TClermont.Find(const Name: string): TCommandEntry;
var
  I: Integer;
begin
  for I := 0 to FEntries.Count - 1 do
    if TCommandEntry(FEntries[I]).FName = Name then Exit(TCommandEntry(FEntries[I]));
  Result := nil;
end;

function TClermont.Has(const Name: string): Boolean;
begin
  Result := Find(Name) <> nil;
end;

function TClermont.Names: TStringArray;
var
  L: TStringList;
  I: Integer;
begin
  Result := nil;
  L := TStringList.Create;
  try
    for I := 0 to FEntries.Count - 1 do
      if not TCommandEntry(FEntries[I]).FHidden then L.Add(TCommandEntry(FEntries[I]).FName);
    L.Sort;
    for I := 0 to L.Count - 1 do Push(Result, L[I]);
  finally
    L.Free;
  end;
end;

{ similar commands, for when the name is mistyped }
function TClermont.Suggest(const Name: string): string;
var
  S, Piece: string;
  All: TStringArray;
  P: Integer;
begin
  Result := '';
  All := Names;
  { those of the ./clermont tool, when it is what called this program }
  for S in SplitCommandLine(GetEnvironmentVariable('CLERMONT_TOOL_COMMANDS')) do
    if not Has(S) then Push(All, S);
  P := Pos(':', Name);
  if P > 0 then Piece := Copy(Name, P + 1, MaxInt) else Piece := Name;
  for S in All do
    if ((Piece <> '') and (Pos(Piece, S) > 0)) or ((P > 0) and (Copy(S, 1, P) = Copy(Name, 1, P))) then
      Result := Result + #10'  ' + S;
end;

function TClermont.Execute(E: TCommandEntry; const Args: TStringArray; Target: TConsoleOutput; Interactive: Boolean): Integer;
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
      Cmd := TCommand(E.FClass.Create);
      if Cmd is TClosureCommand then TClosureCommand(Cmd).FEntry := E;
      Cmd.FOut := Target;
      Cmd.FInteractive := Interactive;
      Cmd.FDef := ParseSignature(E.FSignature);
      Cmd.Parse(Args);
      if not (Cmd is TClosureCommand) then Container.Inject(Cmd);
      try
        Result := Cmd.Handle;
      except
        on X: ECommandFail do
        begin
          Cmd.Error(X.Message);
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

procedure TClermont.PrintList(Target: TConsoleOutput; const Filter: string);
var
  All: TStringArray;
  S, Space, Last: string;
  W, P: Integer;
  E: TCommandEntry;
begin
  if Title <> '' then Target.WriteLn(Title, Green);
  Target.WriteLn('');
  Target.WriteLn('Usage:', Yellow);
  Target.WriteLn('  command [options] [arguments]      help <command> shows the details');
  Target.WriteLn('');
  Target.WriteLn('Commands:', Yellow);
  All := Names;
  W := 0;
  for S in All do
    if Length(S) > W then W := Length(S);
  { those without a prefix first, then by group }
  Last := '';
  for S in All do
    if (Pos(':', S) = 0) and ((Filter = '') or (Pos(Filter, S) = 1)) then
      Target.WriteLn('  ' + Pad(S, W + 2) + Find(S).FPurpose);
  for S in All do
  begin
    P := Pos(':', S);
    if (P = 0) or ((Filter <> '') and (Pos(Filter, S) <> 1)) then Continue;
    Space := Copy(S, 1, P - 1);
    if Space <> Last then Target.WriteLn(' ' + Space, Yellow);
    Last := Space;
    E := Find(S);
    Target.WriteLn('  ' + Pad(S, W + 2) + E.FPurpose);
  end;
end;

procedure TClermont.PrintHelp(E: TCommandEntry; Target: TConsoleOutput);
var
  D: TCommandDef;
  I, W: Integer;
  Usage, S: string;
  Labels: TStringArray;
  Pass: Integer;
begin
  D := ParseSignature(E.FSignature);
  Labels := nil;
  Usage := D.Name;
  W := 0;
  for I := 0 to High(D.Items) do
  begin
    if D.Items[I].IsOption then
    begin
      if D.Items[I].Shortcut <> '' then S := '-' + D.Items[I].Shortcut + ', --' + D.Items[I].Name
      else S := '--' + D.Items[I].Name;
      if D.Items[I].TakesValue then S := S + '=VALUE';
    end
    else
    begin
      S := D.Items[I].Name;
      if D.Items[I].IsArray then S := S + '...';
      if D.Items[I].Required then Usage := Usage + ' <' + S + '>' else Usage := Usage + ' [' + S + ']';
    end;
    Push(Labels, S);
    if Length(S) > W then W := Length(S);
  end;
  if E.FPurpose <> '' then
  begin
    Target.WriteLn('Description:', Yellow);
    Target.WriteLn('  ' + E.FPurpose);
    Target.WriteLn('');
  end;
  Target.WriteLn('Usage:', Yellow);
  Target.WriteLn('  ' + Usage + ' [options]');
  for Pass := 0 to 1 do
  begin
    S := '';
    for I := 0 to High(D.Items) do
      if D.Items[I].IsOption = (Pass = 1) then
      begin
        if S = '' then
        begin
          Target.WriteLn('');
          if Pass = 0 then Target.WriteLn('Arguments:', Yellow) else Target.WriteLn('Options:', Yellow);
        end;
        S := '  ' + Pad(Labels[I], W + 2) + D.Items[I].Help;
        if D.Items[I].Default <> '' then S := S + ' [default: ' + D.Items[I].Default + ']';
        if D.Items[I].IsArray and D.Items[I].IsOption then S := S + ' (can be repeated)';
        Target.WriteLn(S);
      end;
  end;
end;

function TClermont.RunWith(const Args: TStringArray; Target: TConsoleOutput; Interactive: Boolean): Integer;
var
  Rest: TStringArray;
  Name, S: string;
  Help, OnlyArgs: Boolean;
  E: TCommandEntry;
begin
  Rest := nil;
  Name := '';
  Help := False;
  OnlyArgs := False;
  for S in Args do
  begin
    if S = '--' then OnlyArgs := True;
    if not OnlyArgs then
      case S of
        '-h', '--help': begin Help := True; Continue; end;
        '-q', '--quiet': begin Target.Quiet := True; Continue; end;
        '-n', '--no-interaction': begin Interactive := False; Continue; end;
        '--ansi': begin Target.Color := True; Continue; end;
        '--no-ansi': begin Target.Color := False; Continue; end;
      end;
    if (Name = '') and (S <> '') and (S[1] <> '-') then Name := S else Push(Rest, S);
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
    if Length(Rest) > 0 then S := Rest[0] else S := '';
    PrintList(Target, S);
    Exit(0);
  end;
  E := Find(Name);
  if E = nil then
  begin
    Target.WriteLn('The command "' + Name + '" does not exist.', Red);
    S := Suggest(Name);
    if S <> '' then Target.WriteLn('Did you mean?' + S);
    Exit(1);
  end;
  if Help then
  begin
    PrintHelp(E, Target);
    Exit(0);
  end;
  Result := Execute(E, Rest, Target, Interactive);
end;

function TClermont.Run(const Args: TStringArray): Integer;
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

function TClermont.CallOn(Target: TConsoleOutput; const Args: TStringArray; Interactive: Boolean): Integer;
begin
  Result := RunWith(Args, Target, Interactive);
end;

function TClermont.Call(const Name: string; const Args: array of string; out Output: string): Integer;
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

function TClermont.Call(const Name: string; const Args: array of string): Integer;
var
  Ignored: string;
begin
  Result := Call(Name, Args, Ignored);
end;

function TClermont.Call(const Line: string): Integer;
var
  Args: TStringArray;
  Name: string;
begin
  Args := SplitCommandLine(Line);
  if Length(Args) = 0 then raise EConsole.Create('Clermont.Call without a command');
  Name := Args[0];
  Delete(Args, 0, 1);
  Result := Call(Name, Args);
end;

initialization
  Main := TClermont.Create;

finalization
  Main.Free;

end.
