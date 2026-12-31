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

procedure Push(var Items: TStringArray; const Text: string);
begin
  SetLength(Items, Length(Items) + 1);
  Items[High(Items)] := Text;
end;

constructor TPendingCommand.Create(const Args: TStringArray);
var
  Arg: string;
begin
  if Length(Args) = 0 then raise EConsole.Create('Clermont without a command name');
  FArgs := Args;
  for Arg in Args do
  begin
    if FTitle <> '' then FTitle := FTitle + ' ';
    FTitle := FTitle + Arg;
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
  I, Size: Integer;
begin
  if FRan then raise EConsole.Create('Expected questions must be set before running the command');
  Size := Length(FQuestions);
  SetLength(FQuestions, Size + 1);
  FQuestions[Size].Question := Question;
  FQuestions[Size].Answer := Reply;
  FQuestions[Size].CheckOptions := CheckOptions;
  for I := 0 to High(Options) do Push(FQuestions[Size].Options, Options[I]);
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

function CopyOf(const Items: array of string): TStringArray;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(Items));
  for I := 0 to High(Items) do Result[I] := Items[I];
end;

function TPendingCommand.ExpectsTable(const Headers, Cells: array of string): TPendingCommand;
var
  TableCommand: TTableCommand;
  Target: TConsoleOutput;
begin
  Target := TConsoleOutput.Create(True);
  try
    TableCommand := TTableCommand.Create;
    TableCommand.Headers := CopyOf(Headers);
    TableCommand.Cells := CopyOf(Cells);
    TableCommand.UseOutput(Target);
    TableCommand.Handle;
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
  Lines: TStringList;
  NoLine, Shown: string;
  Index: Integer;
begin
  Shown := #10'Output of "' + FTitle + '":'#10;
  if FOutput = '' then Shown := Shown + '(nothing)' else Shown := Shown + Shorten(FOutput);
  Lines := TStringList.Create;
  try
    Lines.CaseSensitive := True;
    Lines.Text := FOutput;
    if FSilent then Check(FOutput = '', 'The command should not write anything.' + Shown);
    for NoLine in FNoLines do Check(Lines.IndexOf(NoLine) < 0, 'The output should not have the line "' + NoLine + '".' + Shown);
    { each expected line consumes one from the output: expecting two equal lines requires two equal lines }
    for NoLine in FLines do
    begin
      Index := 0;
      while (Index < Lines.Count) and (Lines[Index] <> NoLine) do Inc(Index);
      Check(Index < Lines.Count, 'The output does not have the line "' + NoLine + '".' + Shown);
      Lines.Delete(Index);
    end;
    for NoLine in FParts do Check(Pos(NoLine, FOutput) > 0, 'The output does not contain "' + NoLine + '".' + Shown);
    for NoLine in FNoParts do Check(Pos(NoLine, FOutput) = 0, 'The output should not contain "' + NoLine + '".' + Shown);
  finally
    Lines.Free;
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
