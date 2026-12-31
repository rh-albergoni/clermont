{ App tests, with requests, database and assertions ready to use:

    TCustomerTest = class(TTestCase)
    public
      function Traits: TTestTraits; override;      Result := [RefreshDatabase];
    published
      procedure TestCreatesCustomer;
    end;

    procedure TCustomerTest.TestCreatesCustomer;
    begin
      PostJson('/api/customers', ['name', 'Anna']).AssertCreated.AssertJsonPath('name', 'Anna');
      AssertDatabaseHas('customers', ['name', 'Anna']);
    end;

    initialization RegisterTest(TCustomerTest);

  Each published method whose name starts with Test is a test, in a new object and its own scope: models, responses and
  factories created in it die at the end. Run with ./clermont test (Clermont.Testing.Runner). }
unit Clermont.Testing;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Container, Clermont.Console, Clermont.Support,
  Clermont.Testing.Core, Clermont.Testing.Json, Clermont.Testing.Http, Clermont.Testing.Db, Clermont.Testing.Console;

type
  { so tests do not need to list the other units }
  TStringArray = Clermont.Contracts.TStringArray;
  TAssertableJson = Clermont.Testing.Json.TAssertableJson;
  TTestResponse = Clermont.Testing.Http.TTestResponse;
  TFakeFile = Clermont.Testing.Http.TFakeFile;
  TPendingCommand = Clermont.Testing.Console.TPendingCommand;
  EAssertionFailedError = Clermont.Testing.Core.EAssertionFailedError;
  TTestTrait = Clermont.Testing.Db.TTestTrait;
  TTestTraits = Clermont.Testing.Db.TTestTraits;

const
  RefreshDatabase = Clermont.Testing.Db.RefreshDatabase;
  DatabaseMigrations = Clermont.Testing.Db.DatabaseMigrations;
  DatabaseTruncation = Clermont.Testing.Db.DatabaseTruncation;

type
  { Travel(5).Days; negative goes back in time. The clock stays frozen at the new instant.
    Applies to Carbon and to dates written by the framework; Now from SysUtils does not change }
  TWormhole = record
  private
    FValue: Integer;
  public
    procedure Milliseconds;
    procedure Seconds;
    procedure Minutes;
    procedure Hours;
    procedure Days;
    procedure Weeks;
    procedure Months;
    procedure Years;
  end;

  TTestCase = class(TDatabaseCase)
  private
    FException: ExceptClass;
    FExceptionText: string;
    FNoAssertions: Boolean;
    FCommands: array of TPendingCommand;
  protected
    { before and after each test; call inherited }
    procedure SetUp; virtual;
    procedure TearDown; virtual;
  public
    { the test must end with this exception (or a descendant) }
    procedure ExpectException(Exception: ExceptClass);
    { part of the message }
    procedure ExpectExceptionMessage(const Text: string);
    { does not warn that the test checked nothing }
    procedure ExpectNotToPerformAssertions;

    { Cli('mail:send 1 --queue=default') or Cli('mail:send', ['1', '--queue=default']).
      Only runs on Run, AssertExitCode, AssertSuccessful, AssertFailed... }
    function Cli(const Line: string): TPendingCommand; overload;
    function Cli(const Command: string; const Args: array of string): TPendingCommand; overload;

    procedure FreezeTime;
    { frozen at the start of the second: matches columns without fractions }
    procedure FreezeSecond;
    function Travel(Value: Integer): TWormhole;
    procedure TravelTo(const Moment: Carbon);
    procedure TravelBack;

    { Creates a T and puts it in the container in place of Abstract, until the end of the test:
        Fake := Mock<TFakePayment>(IPayment);
      You write T; with TSpy it also records the calls }
    generic function Mock<T>(const Intf: TGUID): T; overload;
    generic function Mock<T>(Abstract: TClass): T; overload;
    { the same, without the type }
    function PutMock(const Intf: TGUID; ClassRef: TClass): TObject; overload;
    function PutMock(Abstract, ClassRef: TClass): TObject; overload;

    { ---- used by the runner ---- }
    procedure CallSetUp;
    procedure CallTearDown;
    { checks what can only be known at the end of the test }
    procedure VerifyExpectations;
    { Is E the expected one? Fails if the class matches and the message does not }
    function Expects(E: Exception): Boolean;
    property ExpectedException: ExceptClass read FException;
    property NoAssertions: Boolean read FNoAssertions;
  end;
  TTestCaseClass = class of TTestCase;

  { Base for fake interface objects: each method calls Called, and the test checks afterwards.
      function TFakePayment.Charge(Amount: Currency): Boolean;
      begin Called('Charge', [Amount]); Result := True; end; }
  TSpy = class(TInjectable)
  private
    FCalls: array of record Method, Args: string; end;
  protected
    procedure Called(const Method: string); overload;
    procedure Called(const Method: string; const Args: array of TJsonValue); overload;
  public
    function CallCount(const Method: string): Integer;
    { Times = -1: one or more }
    procedure AssertCalled(const Method: string; Times: Integer = -1);
    procedure AssertCalledWith(const Method: string; const Args: array of TJsonValue);
    procedure AssertNotCalled(const Method: string);
    procedure AssertNothingCalled;
  end;

  TTestHook = procedure(Test: TTestCase);

  { used by the runner }
  TTestSuite = record
    Cls: TTestCaseClass;
    { 'Feature', 'Unit', 'Feature\Api'; '' if the unit did not come from tests/ }
    Folder: string;
    { 'Tests\Feature\CustomerTest' }
    Title: string;
  end;
  TTestSuites = array of TTestSuite;

{ in the initialization of the test unit }
procedure RegisterTest(TestCase: TTestCaseClass);
procedure RegisterTests(const List: array of TTestCaseClass);
{ folder of each unit, inside tests/: unit, folder pairs. Called by the unit generated by make:test }
procedure RegisterTestFolders(const Pairs: array of string);
{ HOOK for modules with global state (Queue.Fake, Event.Fake...): AfterEachTest undoes what the test turned on.
  They run with the test scope open }
procedure BeforeEachTest(Hook: TTestHook);
procedure AfterEachTest(Hook: TTestHook);
{ number of this process in --parallel; '' outside it. Separates folders, queues, cache keys... }
function ParallelToken: string;

{ UploadedFile.Fake.Image('photo.jpg', 100, 100).Size(200) }
function UploadedFile: TUploadedFileFacade;

function TestSuites: TTestSuites;
procedure RunBeforeHooks(Test: TTestCase);
procedure RunAfterHooks(Test: TTestCase);
procedure SetParallelToken(const Token: string);

implementation

uses
  Clermont.App;

var
  Classes: array of TTestCaseClass;
  Folders: array of record UnitName, Folder: string; end;
  Before, After: array of TTestHook;
  Token_: string = '';

{ ---------- registration ---------- }

procedure RegisterTest(TestCase: TTestCaseClass);
var
  I: Integer;
begin
  for I := 0 to High(Classes) do
    if Classes[I] = TestCase then Exit;
  SetLength(Classes, Length(Classes) + 1);
  Classes[High(Classes)] := TestCase;
end;

procedure RegisterTests(const List: array of TTestCaseClass);
var
  I: Integer;
begin
  for I := 0 to High(List) do RegisterTest(List[I]);
end;

procedure RegisterTestFolders(const Pairs: array of string);
var
  I, Size: Integer;
begin
  Size := Length(Folders);
  SetLength(Folders, Size + Length(Pairs) div 2);
  for I := 0 to Length(Pairs) div 2 - 1 do
  begin
    Folders[Size + I].UnitName := Pairs[I * 2];
    Folders[Size + I].Folder := StringReplace(Pairs[I * 2 + 1], '/', '\', [rfReplaceAll]);
  end;
end;

function TestSuites: TTestSuites;
var
  I, K: Integer;
  Name: string;
begin
  Result := nil;
  SetLength(Result, Length(Classes));
  for I := 0 to High(Classes) do
  begin
    Result[I].Cls := Classes[I];
    for K := 0 to High(Folders) do
      if SameText(Folders[K].UnitName, Classes[I].UnitName) then Result[I].Folder := Folders[K].Folder;
    Name := Classes[I].ClassName;
    if (Length(Name) > 1) and (Name[1] = 'T') then System.Delete(Name, 1, 1);
    Result[I].Title := 'Tests\';
    if Result[I].Folder <> '' then Result[I].Title := Result[I].Title + Result[I].Folder + '\';
    Result[I].Title := Result[I].Title + Name;
  end;
end;

procedure BeforeEachTest(Hook: TTestHook);
begin
  SetLength(Before, Length(Before) + 1);
  Before[High(Before)] := Hook;
end;

procedure AfterEachTest(Hook: TTestHook);
begin
  SetLength(After, Length(After) + 1);
  After[High(After)] := Hook;
end;

procedure RunBeforeHooks(Test: TTestCase);
var
  I: Integer;
begin
  for I := 0 to High(Before) do Before[I](Test);
end;

procedure RunAfterHooks(Test: TTestCase);
var
  I: Integer;
begin
  for I := High(After) downto 0 do After[I](Test);
end;

function ParallelToken: string;
begin
  Result := Token_;
end;

procedure SetParallelToken(const Token: string);
begin
  Token_ := Token;
end;

function UploadedFile: TUploadedFileFacade;
begin
  Result := Clermont.Testing.Http.UploadedFile;
end;

{ ---------- time ---------- }

procedure TWormhole.Milliseconds;
begin
  Carbon.SetTestNow(Carbon.Now.AddMilliseconds(FValue));
end;

procedure TWormhole.Seconds;
begin
  Carbon.SetTestNow(Carbon.Now.AddSeconds(FValue));
end;

procedure TWormhole.Minutes;
begin
  Carbon.SetTestNow(Carbon.Now.AddMinutes(FValue));
end;

procedure TWormhole.Hours;
begin
  Carbon.SetTestNow(Carbon.Now.AddHours(FValue));
end;

procedure TWormhole.Days;
begin
  Carbon.SetTestNow(Carbon.Now.AddDays(FValue));
end;

procedure TWormhole.Weeks;
begin
  Carbon.SetTestNow(Carbon.Now.AddWeeks(FValue));
end;

procedure TWormhole.Months;
begin
  Carbon.SetTestNow(Carbon.Now.AddMonths(FValue));
end;

procedure TWormhole.Years;
begin
  Carbon.SetTestNow(Carbon.Now.AddYears(FValue));
end;

procedure TTestCase.FreezeTime;
begin
  Carbon.SetTestNow(Carbon.Now);
end;

procedure TTestCase.FreezeSecond;
begin
  Carbon.SetTestNow(Carbon.FromTimestamp(Carbon.Now.Timestamp));
end;

function TTestCase.Travel(Value: Integer): TWormhole;
begin
  Result.FValue := Value;
end;

procedure TTestCase.TravelTo(const Moment: Carbon);
begin
  Carbon.SetTestNow(Moment);
end;

procedure TTestCase.TravelBack;
begin
  Carbon.SetTestNow;
end;

{ ---------- TTestCase ---------- }

procedure TTestCase.SetUp;
begin
end;

procedure TTestCase.TearDown;
begin
end;

procedure TTestCase.CallSetUp;
begin
  SetUp;
end;

procedure TTestCase.CallTearDown;
begin
  TearDown;
end;

procedure TTestCase.ExpectException(Exception: ExceptClass);
begin
  FException := Exception;
end;

procedure TTestCase.ExpectExceptionMessage(const Text: string);
begin
  if FException = nil then FException := Exception;
  FExceptionText := Text;
end;

procedure TTestCase.ExpectNotToPerformAssertions;
begin
  FNoAssertions := True;
end;

function TTestCase.Expects(E: Exception): Boolean;
begin
  Result := (FException <> nil) and (E is FException);
  { Exception would accept anything, even a failed assertion }
  if Result and ((E is EAssertionFailedError) or (E is ESkippedTest) or (E is EIncompleteTest) or (E is EStopTests)) then
    Result := FException.InheritsFrom(EAssertionFailedError);
  if not Result then Exit;
  Check((FExceptionText = '') or (Pos(FExceptionText, E.Message) > 0),
    'The message of ' + E.ClassName + ' does not contain "' + FExceptionText + '": ' + E.Message);
end;

procedure TTestCase.VerifyExpectations;
var
  I: Integer;
begin
  for I := 0 to High(FCommands) do
    if not FCommands[I].Ran then
      AssertionFailed('The command "' + FCommands[I].Title + '" was not run: end with .Run, .AssertExitCode or .AssertSuccessful.');
  VerifyQueryCount(Self);
  if FException <> nil then
  begin
    CountAssertion;
    AssertionFailed('Expected the exception ' + FException.ClassName + ', but none was raised.');
  end;
end;

function TTestCase.Cli(const Line: string): TPendingCommand;
begin
  App.Boot;
  Result := TPendingCommand.Create(SplitCommandLine(Line));
  SetLength(FCommands, Length(FCommands) + 1);
  FCommands[High(FCommands)] := Result;
end;

function TTestCase.Cli(const Command: string; const Args: array of string): TPendingCommand;
var
  List: TStringArray;
  I: Integer;
begin
  App.Boot;
  List := nil;
  SetLength(List, Length(Args) + 1);
  List[0] := Command;
  for I := 0 to High(Args) do List[I + 1] := Args[I];
  Result := TPendingCommand.Create(List);
  SetLength(FCommands, Length(FCommands) + 1);
  FCommands[High(FCommands)] := Result;
end;

{ creates and injects outside the test scope, so it can go into the container }
function MakeMock(ClassRef: TClass): TObject;
var
  Was: TScope;
begin
  if not ClassRef.InheritsFrom(TInjectable) then
    raise EContainer.Create('Mock: ' + ClassRef.ClassName + ' must inherit from TInjectable or TSpy');
  Was := SwitchScope(nil);
  try
    Result := TInjectableClass(ClassRef).Create;
    try
      Container.Inject(Result);
    except
      Result.Free;
      raise;
    end;
  finally
    SwitchScope(Was);
  end;
end;

function TTestCase.PutMock(const Intf: TGUID; ClassRef: TClass): TObject;
begin
  Result := MakeMock(ClassRef);
  try
    Container.Instance(Intf, Result);
  except
    Result.Free;
    raise;
  end;
end;

function TTestCase.PutMock(Abstract, ClassRef: TClass): TObject;
begin
  Result := MakeMock(ClassRef);
  try
    Container.Instance(Abstract, Result);
  except
    Result.Free;
    raise;
  end;
end;

generic function TTestCase.Mock<T>(const Intf: TGUID): T;
begin
  Result := T(PutMock(Intf, T));
end;

generic function TTestCase.Mock<T>(Abstract: TClass): T;
begin
  Result := T(PutMock(Abstract, T));
end;

{ ---------- TSpy ---------- }

procedure TSpy.Called(const Method: string);
begin
  Called(Method, []);
end;

procedure TSpy.Called(const Method: string; const Args: array of TJsonValue);
begin
  SetLength(FCalls, Length(FCalls) + 1);
  FCalls[High(FCalls)].Method := Method;
  FCalls[High(FCalls)].Args := ObjectToJson(ListOf(Args));
end;

function TSpy.CallCount(const Method: string): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(FCalls) do
    if SameText(FCalls[I].Method, Method) then Inc(Result);
end;

procedure TSpy.AssertCalled(const Method: string; Times: Integer);
var
  Count: Integer;
begin
  Count := CallCount(Method);
  if Times < 0 then Check(Count > 0, ClassName + '.' + Method + ' was not called.')
  else Check(Count = Times, ClassName + '.' + Method + ' should be called ' + IntToStr(Times) + ' time(s), but was called ' + IntToStr(Count) + '.');
end;

procedure TSpy.AssertCalledWith(const Method: string; const Args: array of TJsonValue);
var
  I: Integer;
  Wanted: TJson;
  Seen: string;
begin
  CountAssertion;
  Wanted := PlainJson(ListOf(Args));
  Seen := '';
  for I := 0 to High(FCalls) do
    if SameText(FCalls[I].Method, Method) then
    begin
      if JsonEquals(Wanted, ParseJson(FCalls[I].Args)) then Exit;
      Seen := Seen + #10'    ' + FCalls[I].Args;
    end;
  if Seen = '' then Seen := ' none';
  AssertionFailed(ClassName + '.' + Method + ' was not called with ' + ObjectToJson(Wanted) + '. Calls:' + Seen);
end;

procedure TSpy.AssertNotCalled(const Method: string);
begin
  AssertCalled(Method, 0);
end;

procedure TSpy.AssertNothingCalled;
begin
  if FCalls = nil then CountAssertion
  else Check(False, ClassName + ' should not be used, but ' + FCalls[0].Method + ' was called.');
end;

end.
