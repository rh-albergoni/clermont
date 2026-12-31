{ Test runner: the "test" command of Clermont. Just add it to the test program (./clermont test does this).
  Between tests, these go back to what they were: container, config, clock, fakes, in-memory cache, locale and database. }
unit Clermont.Testing.Runner;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Clermont.Contracts, Clermont.Console, Clermont.Testing;

type
  TTestStatus = (tsPassed, tsFailed, tsSkipped, tsIncomplete, tsRisky);

  TTestResult = record
    Method: string;
    Status: TTestStatus;
    { error class; '' = failed assertion }
    ErrorClass, Message: string;
    { 'file.pas:12'. Origin: where it was raised, if somewhere else }
    Location, Origin: string;
    Micros: Int64;
    Assertions: Integer;
    { DD: stops everything }
    Stop: Boolean;
  end;
  TTestResults = array of TTestResult;

  TRunOptions = record
    Filter: string;
    { 'Feature,Unit' }
    Suites: string;
    { files or folders }
    Paths: TStringArray;
    StopOnFailure, Leaks: Boolean;
    { 0 = in this process }
    Processes: Integer;
    Recreate: Boolean;
  end;

  TTestCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

{ runs and reports; returns the exit code: 0 = all good }
function RunTests(const Options: TRunOptions; Target: TConsoleOutput): Integer;
{ 'TestShowsError404' -> 'shows error 404' }
function ReadableName(const Method: string): string;
{ published methods whose names start with Test: those of the class in declaration order, then the inherited ones }
function TestMethods(C: TTestCaseClass): TStringArray;

implementation

uses
  BaseUnix, Unix, Process, mormot.core.os,
  Clermont.Scope, Clermont.Json, Clermont.Config, Clermont.Container, Clermont.Exceptions, Clermont.Support, Clermont.Regex, Clermont.Lang, Clermont.Db, Clermont.Db.Cli, Clermont.Orm,
  Clermont.Cache, Clermont.Mail, Clermont.HttpClient, Clermont.Storage, Clermont.Faker, Clermont.App, Clermont.Queue, Clermont.Events, Clermont.Notifications, Clermont.Http,
  Clermont.Testing.Core, Clermont.Testing.Http, Clermont.Testing.Db, Clermont.Testing.Options;

type
  TPlanItem = record
    Suite: TTestSuite;
    Methods: TStringArray;
  end;
  TPlan = array of TPlanItem;

  { what a test changes and is restored after it }
  TBaseline = record
    Container: TContainerState;
    Config: TConfigState;
    Locale: string;
    Debug: Boolean;
    Listeners: TListenerEntries;
    { '' = not configured in this app }
    Queue, Cache, Timezone: string;
  end;

  { shows the progress and keeps the failures for the end }
  TReport = class
  private
    FOut: TConsoleOutput;
    FWidth, FCount: Integer;
    FTotals: array[TTestStatus] of Integer;
    FAssertions: Int64;
    FFailures: array of record Title: string; Result: TTestResult; end;
    FBegan: Int64;
    procedure Badge(const Text, Color: string);
    procedure ShowFailure(const Title: string; const R: TTestResult);
    procedure Snippet(const Location: string);
  public
    constructor Create(Target: TConsoleOutput);
    procedure ShowClass(const Title: string; const Results: TTestResults);
    { 0 or 1 }
    function Finish(Processes: Integer): Integer;
    function Failed: Boolean;
  end;

const
  StatusNames: array[TTestStatus] of string = ('passed', 'failed', 'skipped', 'incomplete', 'risky');

var
  Base: TBaseline;
  { test in progress: a Halt halfway must not look like success }
  Current: string = '';

{ ---------- discovery ---------- }

type
  TMethodEntry = packed record
    Name: PShortString;
    Addr: CodePointer;
  end;
  PMethodTable = ^TMethodTable;
  TMethodTable = packed record
    Count: DWord;
    Entries: packed array[0..0] of TMethodEntry;
  end;

function TestMethods(C: TTestCaseClass): TStringArray;
var
  Cls: TClass;
  T: PMethodTable;
  I, K: Integer;
  Name: string;
  Known: Boolean;
begin
  Result := nil;
  Cls := C;
  while Cls <> nil do
  begin
    T := PMethodTable(PVmt(Cls)^.vMethodTable);
    if T <> nil then
      for I := 0 to Integer(T^.Count) - 1 do
      begin
        Name := {$push}{$R-}T^.Entries[I].Name^{$pop};
        if not SameText(Copy(Name, 1, 4), 'Test') then Continue;
        Known := False;
        for K := 0 to High(Result) do Known := Known or SameText(Result[K], Name);
        if Known then Continue;
        SetLength(Result, Length(Result) + 1);
        Result[High(Result)] := Name;
      end;
    Cls := Cls.ClassParent;
  end;
end;

function ReadableName(const Method: string): string;
var
  S: string;
  I: Integer;
  Break_: Boolean;
begin
  S := Method;
  if SameText(Copy(S, 1, 4), 'Test') and (Length(S) > 4) then System.Delete(S, 1, 4);
  Result := '';
  for I := 1 to Length(S) do
  begin
    if S[I] = '_' then
    begin
      Result := Result + ' ';
      Continue;
    end;
    Break_ := False;
    if I > 1 then
      case S[I] of
        { 'badJSONError' -> bad json error }
        'A'..'Z': Break_ := (S[I - 1] in ['a'..'z', '0'..'9']) or
          ((S[I - 1] in ['A'..'Z']) and (I < Length(S)) and (S[I + 1] in ['a'..'z']));
        '0'..'9': Break_ := S[I - 1] in ['a'..'z', 'A'..'Z'];
      end;
    if Break_ then Result := Result + ' ';
    Result := Result + LowerCase(S[I]);
  end;
  Result := Trim(Result);
end;

function InFolder(const Folder, Wanted: string): Boolean;
begin
  Result := SameText(Folder, Wanted) or SameText(Copy(Folder, 1, Length(Wanted) + 1), Wanted + '\');
end;

{ 'tests/Feature/CustomerTest.pas', 'tests/Feature' or 'CustomerTest' }
function PathMatches(const Suite: TTestSuite; const Path: string): Boolean;
var
  S, Name: string;
begin
  S := StringReplace(Path, '/', '\', [rfReplaceAll]);
  if Copy(S, 1, 2) = '.\' then System.Delete(S, 1, 2);
  if SameText(Copy(S, 1, 6), 'tests\') then System.Delete(S, 1, 6);
  while (S <> '') and (S[Length(S)] = '\') do SetLength(S, Length(S) - 1);
  if (S = '') or SameText(S, 'tests') then Exit(True);
  Name := S;
  if LastDelimiter('\', Name) > 0 then Name := Copy(Name, LastDelimiter('\', Name) + 1, MaxInt);
  if SameText(ExtractFileExt(Name), '.pas') or (Name = S) then
    if SameText(ChangeFileExt(Name, ''), Suite.Cls.UnitName) then Exit(True);
  Result := InFolder(Suite.Folder, S);
end;

function BuildPlan(const O: TRunOptions): TPlan;
var
  Suite: TTestSuite;
  Methods, Kept: TStringArray;
  S: string;
  R: TRegex;
  Ok: Boolean;
begin
  Result := nil;
  R := nil;
  if O.Filter <> '' then
    try
      R := TRegex.Create('/' + StringReplace(O.Filter, '/', '\/', [rfReplaceAll]) + '/i');
    except
      on E: ERegex do raise EConsole.Create('Invalid --filter: ' + E.Message);
    end;
  try
    for Suite in TestSuites do
    begin
      Ok := O.Suites = '';
      for S in SplitList(O.Suites) do Ok := Ok or InFolder(Suite.Folder, StringReplace(S, '/', '\', [rfReplaceAll]));
      if not Ok then Continue;
      Ok := O.Paths = nil;
      for S in O.Paths do Ok := Ok or PathMatches(Suite, S);
      if not Ok then Continue;
      Methods := TestMethods(Suite.Cls);
      Kept := nil;
      for S in Methods do
      begin
        if (R <> nil) and (R.Match(Suite.Title + '::' + S) <> rmYes) then Continue;
        SetLength(Kept, Length(Kept) + 1);
        Kept[High(Kept)] := S;
      end;
      if Kept = nil then Continue;
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)].Suite := Suite;
      Result[High(Result)].Methods := Kept;
    end;
  finally
    R.Free;
  end;
end;

{ ---------- one test ---------- }

procedure Silent(const Level, Msg: string);
begin
end;

procedure TakeBaseline;
begin
  Base.Container := Container.Snapshot;
  Base.Config := Config.Snapshot;
  Base.Locale := Lang.Locale;
  Base.Debug := Exceptions.Debug;
  Base.Listeners := Event.Snapshot;
  Base.Cache := Cache.Name;
  Base.Timezone := 'UTC';
  if Carbon.DefaultTimezone <> nil then Base.Timezone := Carbon.DefaultTimezone.Name;
  { the queue reads the config on first use: make sure it is not the one from a test }
  Base.Queue := '';
  try
    Base.Queue := Queue.DefaultName;
  except
    { no queue configured: the error shows up for whoever uses it }
    on E: EQueue do ;
  end;
end;

procedure FlushArrayCache(const Name: string);
var
  C: TCacheRepository;
begin
  if Name = '' then C := Cache else C := Cache.Store(Name);
  if not (C.Driver is TArrayStore) then Exit;
  C.Flush;
  C.FlushLocks;
end;

{ with the test scope still open. A failing step does not stop the others; returns the first error }
function ResetState(Test: TTestCase): string;

  procedure Step(Index: Integer);
  begin
    try
      case Index of
        0: if Test <> nil then RunAfterHooks(Test);
        1: Http.StopFaking;
        2:
          begin
            Mail.Unfake;
            Mail.ClearSent; { MAIL_MAILER=array keeps what each test sent }
          end;
        3: Storage.Unfake;
        4: Carbon.SetTestNow;
        5: ResetHttpState;
        6: ResetModelThread;
        7: Fake.Unique(True);
        8: FlushArrayCache('');
        9: FlushArrayCache('array');
        10: Lang.SetLocale(Base.Locale);
        11: Exceptions.Debug := Base.Debug;
        12: Config.Restore(Base.Config);
        13: Queue.Restore;
        14: Event.Restore;
        15: Notification.Restore;
        16: Event.RestoreListeners(Base.Listeners);
        17: Cache.SetDefault(Base.Cache);
        18: if Base.Queue <> '' then Queue.SetDefault(Base.Queue);
        19: if (Carbon.DefaultTimezone <> nil) and (Carbon.DefaultTimezone.Name <> Base.Timezone) then Carbon.SetTimezone(Base.Timezone);
        20: DropHeldDeferred;
      end;
    except
      on E: Exception do
        if Result = '' then Result := 'Failed to clean up after the test: ' + E.ClassName + ': ' + E.Message;
    end;
  end;

var
  I: Integer;
begin
  Result := '';
  for I := 0 to 20 do Step(I);
end;

{ frame of your code: the first one that is not from the framework }
function UserFrame(const Frames: TStringArray): string;
var
  S: string;
begin
  for S in Frames do
    if Pos('clermont.', LowerCase(ExtractFileName(S))) <> 1 then Exit(S);
  Result := '';
end;

{ inside the except block }
procedure Failure(var R: TTestResult; const ErrorClass, Msg: string);
var
  Frames: TStringArray;
begin
  { the first failure counts: one in TearDown is usually a consequence }
  if R.Status = tsFailed then Exit;
  R.Status := tsFailed;
  R.ErrorClass := ErrorClass;
  R.Message := Msg;
  Frames := CurrentErrorFrames;
  R.Location := UserFrame(Frames);
  if RethrownFrom <> '' then R.Origin := RethrownFrom
  else if (ErrorClass <> '') and (Frames <> nil) then R.Origin := Frames[0];
  if R.Origin = R.Location then R.Origin := '';
end;

procedure Handle(var R: TTestResult; E: Exception);
begin
  if E is ESkippedTest then
  begin
    if R.Status <> tsFailed then R.Status := tsSkipped;
    R.Message := E.Message;
  end
  else if E is EIncompleteTest then
  begin
    if R.Status <> tsFailed then R.Status := tsIncomplete;
    R.Message := E.Message;
  end
  else if E is EStopTests then
  begin
    Failure(R, '', E.Message);
    R.Stop := True;
  end
  { the assertions of the Fakes use the FCL class }
  else if (E is EAssertionFailedError) or (E is EAssertionFailed) then Failure(R, '', E.Message)
  else Failure(R, E.ClassName, E.Message);
end;

procedure CallMethod(Test: TTestCase; const Name: string);
var
  M: TMethod;
begin
  M.Data := Test;
  M.Code := Test.MethodAddress(Name);
  if M.Code = nil then raise EConsole.Create('Test not found: ' + Name);
  TTestMethod(M)();
end;

procedure Body(Test: TTestCase; const Method: string; var R: TTestResult);
var
  Expected: Boolean;
begin
  try
    BeginDatabase(Test);
    RunBeforeHooks(Test);
    try
      Test.CallSetUp;
      Expected := False;
      try
        CallMethod(Test, Method);
      except
        on E: Exception do
        begin
          Expected := Test.Expects(E);
          if not Expected then raise;
        end;
      end;
      if not Expected then Test.VerifyExpectations;
    except
      { recorded before TearDown, which may raise another exception }
      on E: Exception do Handle(R, E);
      else Failure(R, 'error', 'Exception that does not descend from Exception');
    end;
    Test.CallTearDown;
  except
    on E: Exception do Handle(R, E);
    else Failure(R, 'error', 'Exception that does not descend from Exception');
  end;
end;

procedure RunOnce(C: TTestCaseClass; const Method: string; out R: TTestResult);
var
  Test: TTestCase;
  Outer: TScope;
  Bag: TManaged;
  Error: ShortString;
  Reset: string;
begin
  R := Default(TTestResult);
  R.Method := Method;
  AssertionCount := 0;
  { the test scope is the outermost one, like that of a request: nothing it creates waits for the command to end }
  Outer := SwitchScope(nil);
  Test := nil;
  BeginScope;
  Bag := BeginLifetime;
  try
    Test := C.Create;
    Body(Test, Method, R);
    if (R.Status = tsPassed) and (AssertionCount = 0) and not Test.NoAssertions then
    begin
      R.Status := tsRisky;
      R.Message := 'no assertions';
    end;
  except
    { only gets here if the constructor fails }
    on E: Exception do Failure(R, E.ClassName, E.Message);
  end;
  R.Assertions := AssertionCount;
  if Test <> nil then EndDatabase(Test);
  Reset := ResetState(Test);
  try
    Test.Free;
  except
    on E: Exception do Failure(R, E.ClassName, E.Message);
  end;
  EndLifetime(Bag);
  CloseScopes(nil, Error);
  SwitchScope(Outer);
  { after the scope: one of its objects may use a singleton as it dies }
  try
    Container.Restore(Base.Container);
  except
    on E: Exception do if Reset = '' then Reset := 'Failed to free the singletons of the test: ' + E.ClassName + ': ' + E.Message;
  end;
  if R.Status = tsFailed then Exit;
  if (Reset <> '') or (Error <> '') then
  begin
    R.Status := tsFailed;
    if Reset <> '' then R.Message := Reset else R.Message := 'Error in destructor: ' + Error;
  end;
end;

function HeapUsed: PtrInt;
begin
  Result := GetFPCHeapStatus.CurrHeapUsed;
end;

{ The first run fills caches (prepared statements, RTTI, database commands...). A leak is what grows on EVERY repetition }
function LeakOf(C: TTestCaseClass; const Method: string): PtrInt;
const
  Repeats = 4;
var
  I: Integer;
  Was, Grown: PtrInt;
  R: TTestResult;
begin
  Result := High(PtrInt);
  for I := 1 to Repeats do
  begin
    R := Default(TTestResult);
    Was := HeapUsed;
    RunOnce(C, Method, R);
    { failed when repeated: cannot measure }
    if R.Status = tsFailed then Exit(0);
    R := Default(TTestResult);
    Grown := HeapUsed - Was;
    if Grown <= 0 then Exit(0);
    if Grown < Result then Result := Grown;
  end;
end;

function RunTest(const Suite: TTestSuite; const Method: string; Leaks: Boolean): TTestResult;
var
  Began: Int64;
  Was, Leak: PtrInt;
begin
  Current := Suite.Title + '::' + Method;
  Result := Default(TTestResult);
  Began := MicrosecondsNow;
  Was := HeapUsed;
  RunOnce(Suite.Cls, Method, Result);
  Result.Micros := MicrosecondsNow - Began;
  if Leaks and (Result.Status in [tsPassed, tsRisky]) and (HeapUsed > Was) then
  begin
    Leak := LeakOf(Suite.Cls, Method);
    if Leak > 0 then
    begin
      Result.Status := tsFailed;
      Result.Message := 'The test passed, but leaks ' + IntToStr(Leak) + ' bytes on each run.';
    end;
  end;
  Current := '';
end;

{ ---------- output ---------- }

constructor TReport.Create(Target: TConsoleOutput);
begin
  FOut := Target;
  FBegan := MicrosecondsNow;
  FWidth := StrToIntDef(GetEnvironmentVariable('COLUMNS'), 80);
  if FWidth < 60 then FWidth := 60;
  if FWidth > 150 then FWidth := 150;
end;

function TReport.Failed: Boolean;
begin
  Result := FTotals[tsFailed] > 0;
end;

procedure TReport.Badge(const Text, Color: string);
begin
  if FOut.Color then FOut.Write('  '#27'[' + Color + ';1m ' + Text + ' '#27'[0m') else FOut.Write('   ' + Text + ' ');
end;

function Width(const S: string): Integer;
var
  C: Char;
begin
  Result := 0;
  for C in S do
    if Ord(C) and $C0 <> $80 then Inc(Result);
end;

function Seconds(Micros: Int64): string;
begin
  System.Str(Micros / 1000000: 0: 2, Result);
  Result := Result + 's';
end;

function FirstLine(const S: string): string;
var
  P: Integer;
begin
  P := Pos(#10, S);
  if P = 0 then Result := S else Result := Copy(S, 1, P - 1);
end;

procedure TReport.ShowClass(const Title: string; const Results: TTestResults);
const
  Marks: array[TTestStatus] of string = ('✓', '⨯', '-', '…', '!');
  Colors: array[TTestStatus] of string = ('32;1', '31;1', '33;1', '33;1', '33;1');
var
  R: TTestResult;
  Any: set of TTestStatus;
  Name, Note, Time: string;
  Dots: Integer;
begin
  if Results = nil then Exit;
  Any := [];
  for R in Results do Include(Any, R.Status);
  FOut.WriteLn('');
  if tsFailed in Any then Badge('FAIL', '41;37')
  else if Any <> [tsPassed] then Badge('WARN', '43;30')
  else Badge('PASS', '42;30');
  FOut.WriteLn(' ' + Title);
  for R in Results do
  begin
    Inc(FCount);
    Inc(FTotals[R.Status]);
    Inc(FAssertions, R.Assertions);
    if R.Status = tsFailed then
    begin
      SetLength(FFailures, Length(FFailures) + 1);
      FFailures[High(FFailures)].Title := Title;
      FFailures[High(FFailures)].Result := R;
    end;
    Name := ReadableName(R.Method);
    Note := '';
    if (R.Status in [tsSkipped, tsIncomplete, tsRisky]) and (R.Message <> '') then Note := ' → ' + FirstLine(R.Message);
    Time := Seconds(R.Micros);
    if FOut.Color then FOut.Write('  '#27'[' + Colors[R.Status] + 'm' + Marks[R.Status] + #27'[0m '#27'[90m' + Name + Note + #27'[0m')
    else FOut.Write('  ' + Marks[R.Status] + ' ' + Name + Note);
    Dots := FWidth - 4 - Width(Name + Note) - Length(Time) - 2;
    if Dots < 1 then Dots := 1;
    FOut.WriteLn(StringOfChar(' ', Dots) + Time, '90');
  end;
end;

{ project source with this name; '' if not found }
function FindSource(const FileName: string): string;

  function Search(const Dir: string; Depth: Integer): string;
  var
    S: TSearchRec;
  begin
    Result := '';
    if FileExists(Dir + ExtractFileName(FileName)) then Exit(Dir + ExtractFileName(FileName));
    if Depth = 0 then Exit;
    if FindFirst(Dir + '*', faDirectory, S) = 0 then
      repeat
        if ((S.Attr and faDirectory) = 0) or (S.Name = '') or (S.Name[1] = '.') then Continue;
        Result := Search(Dir + S.Name + '/', Depth - 1);
      until (Result <> '') or (FindNext(S) <> 0);
    FindClose(S);
  end;

const
  Dirs: array[0..4] of string = ('tests/', 'app/', 'database/', 'routes/', 'config/');
var
  D: string;
begin
  if FileExists(FileName) then Exit(FileName);
  if FileExists(BasePath(FileName)) then Exit(BasePath(FileName));
  for D in Dirs do
  begin
    Result := Search(BasePath(D), 6);
    if Result <> '' then Exit;
  end;
  Result := '';
end;

{ relative to the project folder, so the terminal can open it with a click }
function ShortPath(const FileName: string): string;
begin
  Result := FileName;
  if Copy(Result, 1, Length(BasePath)) = BasePath then System.Delete(Result, 1, Length(BasePath));
end;

procedure TReport.Snippet(const Location: string);
var
  P, Line, I: Integer;
  Name, Source, Num: string;
  L: TStringList;
begin
  P := LastDelimiter(':', Location);
  Name := Copy(Location, 1, P - 1);
  Line := StrToIntDef(Copy(Location, P + 1, MaxInt), 0);
  Source := FindSource(Name);
  if Source = '' then
  begin
    FOut.WriteLn('  at ' + Location, '32');
    Exit;
  end;
  FOut.WriteLn('  at ' + ShortPath(Source) + ':' + IntToStr(Line), '32');
  L := TStringList.Create;
  try
    L.LoadFromFile(Source);
    for I := Line - 4 to Line + 2 do
    begin
      if (I < 1) or (I > L.Count) then Continue;
      Num := IntToStr(I);
      Num := StringOfChar(' ', 5 - Length(Num)) + Num + '▕ ' + L[I - 1];
      if I = Line then FOut.WriteLn('  ➜' + Num, '31') else FOut.WriteLn('   ' + Num, '90');
    end;
  finally
    L.Free;
  end;
end;

procedure TReport.ShowFailure(const Title: string; const R: TTestResult);
var
  L: TStringList;
  S, Color: string;
begin
  FOut.WriteLn('  ' + StringReplace(StringOfChar('-', FWidth - 4), '-', '─', [rfReplaceAll]), '31');
  Badge('FAILED', '41;37');
  FOut.Write(' ' + Title + ' > ' + ReadableName(R.Method));
  if R.ErrorClass <> '' then FOut.Write('   ' + R.ErrorClass);
  FOut.WriteLn('');
  L := TStringList.Create;
  try
    L.Text := R.Message;
    for S in L do
    begin
      Color := '';
      if S <> '' then
        case S[1] of
          '-': Color := '31';
          '+': Color := '32';
        end;
      FOut.WriteLn('  ' + S, Color);
    end;
  finally
    L.Free;
  end;
  if (R.Location <> '') or (R.Origin <> '') then FOut.WriteLn('');
  if R.Origin <> '' then FOut.WriteLn('  the exception was raised at ' + ShortPath(R.Origin), '90');
  if R.Location <> '' then Snippet(R.Location);
  FOut.WriteLn('');
end;

function TReport.Finish(Processes: Integer): Integer;
const
  Order: array[0..4] of TTestStatus = (tsFailed, tsRisky, tsIncomplete, tsSkipped, tsPassed);
  Colors: array[TTestStatus] of string = ('32;1', '31;1', '33;1', '33;1', '33;1');
var
  I: Integer;
  S: string;
begin
  if FFailures <> nil then FOut.WriteLn('');
  for I := 0 to High(FFailures) do ShowFailure(FFailures[I].Title, FFailures[I].Result);
  if FFailures = nil then FOut.WriteLn('');
  S := '';
  for I := 0 to High(Order) do
  begin
    if FTotals[Order[I]] = 0 then Continue;
    if S <> '' then S := S + ', ';
    if FOut.Color then S := S + #27'[' + Colors[Order[I]] + 'm';
    S := S + IntToStr(FTotals[Order[I]]) + ' ' + StatusNames[Order[I]];
    if FOut.Color then S := S + #27'[0m';
  end;
  FOut.WriteLn('  Tests:    ' + S + ' (' + IntToStr(FAssertions) + ' assertions)');
  FOut.WriteLn('  Duration: ' + Seconds(MicrosecondsNow - FBegan));
  if Processes > 0 then FOut.WriteLn('  Parallel: ' + IntToStr(Processes) + ' processes');
  FOut.WriteLn('');
  if Failed then Result := 1 else Result := 0;
end;

{ ---------- in parallel ----------
  The main process only reports. Each child takes the next class from a counter in a file (with a lock) and writes what
  happened, one JSON line at a time, to its own file. That way a child that dies neither takes the others down nor vanishes silently. }

const
  QueueFile = 'queue';
  StopFile = 'stop';

function NextIndex(const Dir: string): Integer;
var
  F: cint;
  N: LongInt;
begin
  F := fpOpen(Dir + QueueFile, O_RDWR or O_CREAT, &600);
  if F < 0 then raise EConsole.Create('Could not open the test queue: ' + SysErrorMessage(fpGetErrno));
  try
    fpFlock(F, LOCK_EX);
    N := 0;
    if fpRead(F, N, SizeOf(N)) <> SizeOf(N) then N := 0;
    Result := N;
    Inc(N);
    fpLSeek(F, 0, SEEK_SET);
    if fpWrite(F, N, SizeOf(N)) <> SizeOf(N) then raise EConsole.Create('Could not write the test queue');
  finally
    fpClose(F); { releases the lock }
  end;
end;

procedure WriteRecord(F: TFileStream; const Pairs: array of TJsonValue);
var
  S: string;
begin
  BeginScope;
  try
    S := ObjectToJson(Obj(Pairs)) + #10;
  finally
    EndScope;
  end;
  F.WriteBuffer(S[1], Length(S));
end;

{ text that is not valid UTF-8 would break the line }
function Clean(const S: string): string;
begin
  Result := UTF8Encode(UTF8Decode(S));
end;

function RunWorker(const Plan: TPlan; const O: TRunOptions; const Dir, Token: string): Integer;
var
  F: TFileStream;
  I: Integer;
  M: string;
  R: TTestResult;
begin
  Result := 0;
  F := TFileStream.Create(Dir + 'r' + Token, fmCreate or fmShareDenyNone);
  try
    SetParallelToken(Token);
    UseParallelDatabases(Token, O.Recreate);
    TakeBaseline;
    repeat
      I := NextIndex(Dir);
      if I > High(Plan) then Break;
      for M in Plan[I].Methods do
      begin
        if FileExists(Dir + StopFile) then Exit;
        WriteRecord(F, ['k', 'start', 'c', I, 'm', M]);
        R := RunTest(Plan[I].Suite, M, O.Leaks);
        WriteRecord(F, ['k', 'test', 'c', I, 'm', M, 's', Ord(R.Status), 'e', R.ErrorClass, 't', Clean(R.Message),
          'l', R.Location, 'o', R.Origin, 'u', R.Micros, 'a', R.Assertions]);
        if R.Status = tsFailed then Result := 1;
        if R.Stop or (O.StopOnFailure and (R.Status = tsFailed)) then
        begin
          TFileStream.Create(Dir + StopFile, fmCreate).Free;
          Exit;
        end;
      end;
      WriteRecord(F, ['k', 'end', 'c', I]);
    until False;
  finally
    F.Free;
  end;
end;

type
  TWorker = record
    P: TProcess;
    F: TFileStream;
    Rest: string;       { incomplete line }
    Cls: Integer;       { class in progress, or -1 }
    Method: string;     { test in progress }
    Results: TTestResults;
  end;

function RunParallel(const Plan: TPlan; const O: TRunOptions; Report: TReport): Integer;
var
  W: array of TWorker;
  Dir, S: string;
  I, Alive: Integer;
  Seen: array of Boolean;
  Args: TStringArray;

  procedure Close(var X: TWorker);
  begin
    if X.Cls >= 0 then Report.ShowClass(Plan[X.Cls].Suite.Title, X.Results);
    X.Cls := -1;
    X.Method := '';
    X.Results := nil;
  end;

  procedure AddResult(var X: TWorker; const R: TTestResult);
  begin
    SetLength(X.Results, Length(X.Results) + 1);
    X.Results[High(X.Results)] := R;
  end;

  procedure Line(var X: TWorker; const Text: string);
  var
    J: TJson;
    R: TTestResult;
    N: Int64;

    function Number(const Key: string): Int64;
    begin
      if not J.Find(Key).TryInt(Result) then Result := 0;
    end;

  begin
    BeginScope;
    try
      J := ParseJson(Text);
      N := Number('c');
      case J.Find('k').AsString of
        'start':
          begin
            X.Cls := N;
            Seen[N] := True;
            X.Method := J.Find('m').AsString;
          end;
        'test':
          begin
            R := Default(TTestResult);
            R.Method := J.Find('m').AsString;
            R.Status := TTestStatus(Number('s'));
            R.ErrorClass := J.Find('e').AsString;
            R.Message := J.Find('t').AsString;
            R.Location := J.Find('l').AsString;
            R.Origin := J.Find('o').AsString;
            R.Micros := Number('u');
            R.Assertions := Number('a');
            AddResult(X, R);
            X.Method := '';
          end;
        'end': Close(X);
      end;
    finally
      EndScope;
    end;
  end;

  procedure Read_(var X: TWorker);
  var
    Buf: array[0..16383] of Char;
    N, P: Integer;
    Part: string;
  begin
    if X.F = nil then
    begin
      if not FileExists(Dir + 'r' + IntToStr(I + 1)) then Exit;
      X.F := TFileStream.Create(Dir + 'r' + IntToStr(I + 1), fmOpenRead or fmShareDenyNone);
    end;
    repeat
      N := X.F.Read(Buf, SizeOf(Buf));
      if N <= 0 then Break;
      SetString(Part, Buf, N);
      X.Rest := X.Rest + Part;
    until False;
    P := Pos(#10, X.Rest);
    while P > 0 do
    begin
      Line(X, Copy(X.Rest, 1, P - 1));
      System.Delete(X.Rest, 1, P);
      P := Pos(#10, X.Rest);
    end;
  end;

  { the process ended: if it was in the middle of a test, that test is to blame }
  procedure Ended(var X: TWorker);
  var
    R: TTestResult;
  begin
    { ExitStatus is the one from wait: the low 7 bits tell which signal killed it }
    if (X.Method <> '') or ((X.P.ExitCode <> 0) and (X.P.ExitCode <> 1)) or (X.P.ExitStatus and 127 <> 0) then
    begin
      R := Default(TTestResult);
      R.Method := X.Method;
      R.Status := tsFailed;
      R.Message := 'Test process ' + IntToStr(I + 1) + ' ended halfway (code ' + IntToStr(X.P.ExitCode) +
        ', signal ' + IntToStr(X.P.ExitStatus and 127) + '). The remaining tests of this class did not run.';
      if X.Cls < 0 then
      begin
        R.Method := 'Process' + IntToStr(I + 1);
        Report.ShowClass('Tests', [R]);
      end
      else
        AddResult(X, R);
    end;
    Close(X);
  end;

  procedure NeverRan;
  var
    R: TTestResult;
    K: Integer;
  begin
    if FileExists(Dir + StopFile) then Exit;
    for K := 0 to High(Plan) do
    begin
      if Seen[K] then Continue;
      R := Default(TTestResult);
      R.Method := Plan[K].Methods[0];
      R.Status := tsFailed;
      R.Message := 'No process got to run this class.';
      Report.ShowClass(Plan[K].Suite.Title, [R]);
    end;
  end;

begin
  Dir := IncludeTrailingPathDelimiter(GetTempDir) + 'fw-test-' + IntToStr(GetProcessID) + '-' + LowerCase(Clermont.Support.Str.Random(12)) + '/';
  if fpMkdir(Dir, &700) <> 0 then raise EConsole.Create('Could not create ' + Dir);
  W := nil;
  Seen := nil;
  SetLength(Seen, Length(Plan));
  SetLength(W, O.Processes);
  try
    Args := nil;
    for S in CommandLine do
      if (Copy(S, 1, 10) <> '--parallel') then
      begin
        SetLength(Args, Length(Args) + 1);
        Args[High(Args)] := S;
      end;
    for I := 0 to High(W) do
    begin
      W[I].Cls := -1;
      W[I].P := TProcess.Create(nil);
      W[I].P.Executable := ParamStr(0);
      for S in Args do W[I].P.Parameters.Add(S);
      W[I].P.Parameters.Add('--worker=' + Dir);
      W[I].P.Parameters.Add('--token=' + IntToStr(I + 1));
      W[I].P.Execute;
    end;
    repeat
      Alive := 0;
      for I := 0 to High(W) do
      begin
        if W[I].P = nil then Continue;
        { in this order: what it wrote before exiting still has to be read }
        if W[I].P.Running then Inc(Alive) else W[I].P.WaitOnExit;
        if W[I].P.Running then
          Read_(W[I])
        else
        begin
          Read_(W[I]);
          Ended(W[I]);
          FreeAndNil(W[I].P);
        end;
      end;
      if Alive > 0 then Sleep(20);
    until Alive = 0;
    { those that exited between the count and the read }
    for I := 0 to High(W) do
      if W[I].P <> nil then
      begin
        W[I].P.WaitOnExit;
        Read_(W[I]);
        Ended(W[I]);
        FreeAndNil(W[I].P);
      end;
    NeverRan;
  finally
    for I := 0 to High(W) do
    begin
      if W[I].P <> nil then
      begin
        W[I].P.Terminate(1);
        W[I].P.Free;
      end;
      W[I].F.Free;
      DeleteFile(Dir + 'r' + IntToStr(I + 1));
    end;
    DeleteFile(Dir + QueueFile);
    DeleteFile(Dir + StopFile);
    RemoveDir(ExcludeTrailingPathDelimiter(Dir));
  end;
  Result := Report.Finish(O.Processes);
end;

{ ---------- input ---------- }

procedure RunHere(const Plan: TPlan; const O: TRunOptions; Report: TReport);
var
  I, K: Integer;
  Results: TTestResults;
  Stop: Boolean;
begin
  Stop := False;
  for I := 0 to High(Plan) do
  begin
    Results := nil;
    for K := 0 to High(Plan[I].Methods) do
    begin
      SetLength(Results, K + 1);
      Results[K] := RunTest(Plan[I].Suite, Plan[I].Methods[K], O.Leaks);
      Stop := Results[K].Stop or (O.StopOnFailure and (Results[K].Status = tsFailed));
      if Stop then Break;
    end;
    Report.ShowClass(Plan[I].Suite.Title, Results);
    if Stop then Exit;
  end;
end;

procedure Prepare;
begin
  if App.Environment <> 'testing' then
    raise EConsole.Create('Tests only run with APP_ENV=testing (it is now "' + App.Environment + '"). Use ./clermont test');
  { errors expected in tests do not clutter the screen; with Clermont.Log enabled, they go to the configured channel }
  if LogHook = nil then LogHook := @Silent;
  InstallDatabaseGuard;
  HoldDeferred(True);
  AfterRequestHook := @RunHeldDeferred;
  if ActingAsHook = nil then ActingAsHook := UserForcer;
end;

function RunTests(const Options: TRunOptions; Target: TConsoleOutput): Integer;
var
  Plan: TPlan;
  Report: TReport;
  O: TRunOptions;
begin
  App.Boot;
  Prepare;
  Plan := BuildPlan(Options);
  if Plan = nil then
  begin
    Target.WriteLn('');
    Target.WriteLn('  No tests found.', '33');
    Target.WriteLn('');
    Exit(1);
  end;
  Report := TReport.Create(Target);
  try
    O := Options;
    if O.Processes > Length(Plan) then O.Processes := Length(Plan);
    if O.Processes > 0 then Exit(RunParallel(Plan, O, Report));
    TakeBaseline;
    RunHere(Plan, O, Report);
    Result := Report.Finish(0);
  finally
    Report.Free;
  end;
end;

function TTestCommand.Signature: string;
begin
  Result := TestSignature +
    ' {--worker= : Internal use by --parallel} {--token= : Internal use by --parallel}';
end;

function TTestCommand.Description: string;
begin
  Result := TestDescription;
end;

function TTestCommand.Handle: Integer;
var
  O: TRunOptions;
  Plan: TPlan;
begin
  O := Default(TRunOptions);
  O.Filter := Option('filter');
  O.Suites := Option('testsuite');
  O.Paths := ArgumentList('path');
  O.StopOnFailure := HasOption('stop-on-failure');
  O.Recreate := HasOption('recreate-databases');
  O.Leaks := HasOption('leaks') {$ifdef CLERMONT_DEBUG} or True{$endif};
  if HasOption('parallel') then
  begin
    O.Processes := OptionInt('processes', SystemInfo.dwNumberOfProcessors);
    if O.Processes < 1 then Fail('--processes must be greater than zero');
  end;
  if HasOption('worker') then
  begin
    O.Processes := 0;
    Prepare;
    Plan := BuildPlan(O);
    Exit(RunWorker(Plan, O, Option('worker'), Option('token')));
  end;
  Result := RunTests(O, Output);
end;

initialization
  Cli.Add(TTestCommand);

finalization
  if Current <> '' then
  begin
    WriteLn(StdErr, 'The program ended in the middle of the test ', Current, ' (Halt?).');
    Flush(StdErr);
    ExitCode := 255;
  end;

end.
