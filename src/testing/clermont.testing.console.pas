{ Console commands in tests:
    Cli('question').ExpectsQuestion('Your name?', 'Anna').ExpectsOutput('Hi, Anna').AssertExitCode(0); }
unit Clermont.Testing.Console;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Clermont.Scope, Clermont.Contracts, Clermont.Console, Clermont.Testing.Core;

type
  { Expectations come first; Run, Assert... run the command (only once) and check them }
  TPendingCommand = class(TManaged)
  private
    FArgs: TStringArray;
    FTitle: string;
    FQuestions: array of record
      Question, Answer: string;
      Options: TStringArray;
      CheckOptions, Asked: Boolean;
    end;
    FLines, FParts, FNoLines, FNoParts: TStringArray;
    FSilent, FRan: Boolean;
    FCode: Integer;
    FOutput: string;
    function Answer(Kind: TQuestionKind; const Question: string; const Options: array of string; out Text: string): Boolean;
    procedure AddQuestion(const Question, Reply: string; const Options: array of string; CheckOptions: Boolean);
    procedure Verify;
    procedure VerifyLines;
    function Late: TPendingCommand;
  public
    constructor Create(const Args: TStringArray);
    { the answer to an Ask, Secret, Confirm or Choice with exactly this text }
    function ExpectsQuestion(const Question, Reply: string): TPendingCommand;
    { Reply: 'yes' or 'no' }
    function ExpectsConfirmation(const Question: string; const Reply: string = 'no'): TPendingCommand;
    { also checks the options offered }
    function ExpectsChoice(const Question, Reply: string; const Options: array of string): TPendingCommand;
    { a full line of the output }
    function ExpectsOutput(const Line: string): TPendingCommand;
    function ExpectsOutputToContain(const Text: string): TPendingCommand;
    { without a parameter: the command writes nothing }
    function DoesntExpectOutput: TPendingCommand; overload;
    function DoesntExpectOutput(const Line: string): TPendingCommand; overload;
    function DoesntExpectOutputToContain(const Text: string): TPendingCommand;
    { cells in sequence, row by row, as in TCommand.Table }
    function ExpectsTable(const Headers, Cells: array of string): TPendingCommand;
    function AssertExitCode(Code: Integer): TPendingCommand;
    function AssertNotExitCode(Code: Integer): TPendingCommand;
    function AssertSuccessful: TPendingCommand;
    function AssertOk: TPendingCommand;
    function AssertFailed: TPendingCommand;
    { runs right away; returns the exit code }
    function Run: Integer;
    { what the command wrote }
    function Output: string;
    property Ran: Boolean read FRan;
    property Title: string read FTitle;
  end;

implementation

procedure Push(var A: TStringArray; const S: string);
begin
  SetLength(A, Length(A) + 1);
  A[High(A)] := S;
end;

constructor TPendingCommand.Create(const Args: TStringArray);
var
  S: string;
begin
  if Length(Args) = 0 then raise EConsole.Create('Clermont without a command name');
  FArgs := Args;
  for S in Args do
  begin
    if FTitle <> '' then FTitle := FTitle + ' ';
    FTitle := FTitle + S;
  end;
end;

{ expectation added after the run: checked right away }
function TPendingCommand.Late: TPendingCommand;
begin
  if FRan then VerifyLines;
  Result := Self;
end;

procedure TPendingCommand.AddQuestion(const Question, Reply: string; const Options: array of string; CheckOptions: Boolean);
var
  I, N: Integer;
begin
  if FRan then raise EConsole.Create('Expected questions must be set before running the command');
  N := Length(FQuestions);
  SetLength(FQuestions, N + 1);
  FQuestions[N].Question := Question;
  FQuestions[N].Answer := Reply;
  FQuestions[N].CheckOptions := CheckOptions;
  for I := 0 to High(Options) do Push(FQuestions[N].Options, Options[I]);
end;

function TPendingCommand.ExpectsQuestion(const Question, Reply: string): TPendingCommand;
begin
  AddQuestion(Question, Reply, [], False);
  Result := Self;
end;

function TPendingCommand.ExpectsConfirmation(const Question, Reply: string): TPendingCommand;
begin
  AddQuestion(Question, Reply, [], False);
  Result := Self;
end;

function TPendingCommand.ExpectsChoice(const Question, Reply: string; const Options: array of string): TPendingCommand;
begin
  AddQuestion(Question, Reply, Options, True);
  Result := Self;
end;

function TPendingCommand.ExpectsOutput(const Line: string): TPendingCommand;
begin
  Push(FLines, Line);
  Result := Late;
end;

function TPendingCommand.ExpectsOutputToContain(const Text: string): TPendingCommand;
begin
  Push(FParts, Text);
  Result := Late;
end;

function TPendingCommand.DoesntExpectOutput: TPendingCommand;
begin
  FSilent := True;
  Result := Late;
end;

function TPendingCommand.DoesntExpectOutput(const Line: string): TPendingCommand;
begin
  Push(FNoLines, Line);
  Result := Late;
end;

function TPendingCommand.DoesntExpectOutputToContain(const Text: string): TPendingCommand;
begin
  Push(FNoParts, Text);
  Result := Late;
end;

type
  { only to draw the table with the same code as the command }
  TTableCommand = class(TCommand)
  public
    Headers, Cells: TStringArray;
    function Signature: string; override;
    function Handle: Integer; override;
  end;

function TTableCommand.Signature: string;
begin
  Result := 'fw:table';
end;

function TTableCommand.Handle: Integer;
begin
  Table(Headers, Cells);
  Result := 0;
end;

function CopyOf(const A: array of string): TStringArray;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(A));
  for I := 0 to High(A) do Result[I] := A[I];
end;

function TPendingCommand.ExpectsTable(const Headers, Cells: array of string): TPendingCommand;
var
  T: TTableCommand;
  Target: TConsoleOutput;
begin
  Target := TConsoleOutput.Create(True);
  try
    T := TTableCommand.Create;
    T.Headers := CopyOf(Headers);
    T.Cells := CopyOf(Cells);
    T.UseOutput(Target);
    T.Handle;
    Push(FParts, Target.Text);
  finally
    Target.Free;
  end;
  Result := Late;
end;

function TPendingCommand.Answer(Kind: TQuestionKind; const Question: string; const Options: array of string; out Text: string): Boolean;
var
  I, K: Integer;
  Same: Boolean;
  List: string;
begin
  for I := 0 to High(FQuestions) do
  begin
    if FQuestions[I].Asked or (FQuestions[I].Question <> Question) then Continue;
    FQuestions[I].Asked := True;
    if FQuestions[I].CheckOptions then
    begin
      Same := Length(Options) = Length(FQuestions[I].Options);
      if Same then
        for K := 0 to High(Options) do Same := Same and (Options[K] = FQuestions[I].Options[K]);
      List := '';
      for K := 0 to High(Options) do List := List + #10'    ' + Options[K];
      Check(Same, 'The options of "' + Question + '" are different:' + List);
    end;
    Text := FQuestions[I].Answer;
    if Kind = qkChoice then
    begin
      Same := False;
      for K := 0 to High(Options) do Same := Same or SameText(Options[K], Text) or (IntToStr(K) = Text);
      { without this the command would keep asking forever }
      if not Same then AssertionFailed('"' + Text + '" is not one of the options of "' + Question + '".');
    end;
    Exit(True);
  end;
  AssertionFailed('The command "' + FTitle + '" asked an unexpected question: "' + Question + '".');
  Result := False;
end;

function TPendingCommand.Run: Integer;
var
  Target: TConsoleOutput;
begin
  if not FRan then
  begin
    FRan := True;
    Target := TConsoleOutput.Create(True);
    try
      Target.OnQuestion := @Answer;
      try
        FCode := Cli.CallOn(Target, FArgs, True);
      finally
        FOutput := Target.Text;
      end;
    finally
      Target.Free;
    end;
    Verify;
  end;
  Result := FCode;
end;

function TPendingCommand.Output: string;
begin
  Run;
  Result := FOutput;
end;

procedure TPendingCommand.Verify;
var
  I: Integer;
begin
  for I := 0 to High(FQuestions) do
    Check(FQuestions[I].Asked, 'The command "' + FTitle + '" did not ask the question "' + FQuestions[I].Question + '".'#10 + Shorten(FOutput));
  VerifyLines;
end;

procedure TPendingCommand.VerifyLines;
var
  L: TStringList;
  S, Shown: string;
  I: Integer;
begin
  Shown := #10'Output of "' + FTitle + '":'#10;
  if FOutput = '' then Shown := Shown + '(nothing)' else Shown := Shown + Shorten(FOutput);
  L := TStringList.Create;
  try
    L.CaseSensitive := True;
    L.Text := FOutput;
    if FSilent then Check(FOutput = '', 'The command should not write anything.' + Shown);
    for S in FNoLines do Check(L.IndexOf(S) < 0, 'The output should not have the line "' + S + '".' + Shown);
    { each expected line consumes one from the output: expecting two equal lines requires two equal lines }
    for S in FLines do
    begin
      I := 0;
      while (I < L.Count) and (L[I] <> S) do Inc(I);
      Check(I < L.Count, 'The output does not have the line "' + S + '".' + Shown);
      L.Delete(I);
    end;
    for S in FParts do Check(Pos(S, FOutput) > 0, 'The output does not contain "' + S + '".' + Shown);
    for S in FNoParts do Check(Pos(S, FOutput) = 0, 'The output should not contain "' + S + '".' + Shown);
  finally
    L.Free;
  end;
end;

function TPendingCommand.AssertExitCode(Code: Integer): TPendingCommand;
begin
  Run;
  Check(FCode = Code, 'Expected exit code ' + IntToStr(Code) + ', received ' + IntToStr(FCode) + '.'#10 + Shorten(FOutput));
  Result := Self;
end;

function TPendingCommand.AssertNotExitCode(Code: Integer): TPendingCommand;
begin
  Run;
  Check(FCode <> Code, 'The exit code should not be ' + IntToStr(Code) + '.'#10 + Shorten(FOutput));
  Result := Self;
end;

function TPendingCommand.AssertSuccessful: TPendingCommand;
begin
  Result := AssertExitCode(0);
end;

function TPendingCommand.AssertOk: TPendingCommand;
begin
  Result := AssertExitCode(0);
end;

function TPendingCommand.AssertFailed: TPendingCommand;
begin
  Result := AssertNotExitCode(0);
end;

end.
