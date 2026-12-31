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
function TestMethods(TestCase: TTestCaseClass): TStringArray;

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
    procedure ShowFailure(const Title: string; const Outcome: TTestResult);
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

function TestMethods(TestCase: TTestCaseClass): TStringArray;
var
  Cls: TClass;
  MethodTable: PMethodTable;
  I, K: Integer;
  Name: string;
  Known: Boolean;
begin
  Result := nil;
  Cls := TestCase;
  while Cls <> nil do
  begin
    MethodTable := PMethodTable(PVmt(Cls)^.vMethodTable);
    if MethodTable <> nil then
      for I := 0 to Integer(MethodTable^.Count) - 1 do
      begin
        Name := {$push}{$R-}MethodTable^.Entries[I].Name^{$pop};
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
  Text: string;
  I: Integer;
  Break_: Boolean;
begin
  Text := Method;
  if SameText(Copy(Text, 1, 4), 'Test') and (Length(Text) > 4) then System.Delete(Text, 1, 4);
  Result := '';
  for I := 1 to Length(Text) do
  begin
    if Text[I] = '_' then
    begin
      Result := Result + ' ';
      Continue;
    end;
    Break_ := False;
    if I > 1 then
      case Text[I] of
        { 'badJSONError' -> bad json error }
        'A'..'Z': Break_ := (Text[I - 1] in ['a'..'z', '0'..'9']) or
          ((Text[I - 1] in ['A'..'Z']) and (I < Length(Text)) and (Text[I + 1] in ['a'..'z']));
        '0'..'9': Break_ := Text[I - 1] in ['a'..'z', 'A'..'Z'];
      end;
    if Break_ then Result := Result + ' ';
    Result := Result + LowerCase(Text[I]);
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
  Text, Name: string;
begin
  Text := StringReplace(Path, '/', '\', [rfReplaceAll]);
  if Copy(Text, 1, 2) = '.\' then System.Delete(Text, 1, 2);
  if SameText(Copy(Text, 1, 6), 'tests\') then System.Delete(Text, 1, 6);
  while (Text <> '') and (Text[Length(Text)] = '\') do SetLength(Text, Length(Text) - 1);
  if (Text = '') or SameText(Text, 'tests') then Exit(True);
  Name := Text;
  if LastDelimiter('\', Name) > 0 then Name := Copy(Name, LastDelimiter('\', Name) + 1, MaxInt);
  if SameText(ExtractFileExt(Name), '.pas') or (Name = Text) then
    if SameText(ChangeFileExt(Name, ''), Suite.Cls.UnitName) then Exit(True);
  Result := InFolder(Suite.Folder, Text);
end;

function BuildPlan(const Options: TRunOptions): TPlan;
var
  Suite: TTestSuite;
  Methods, Kept: TStringArray;
  Path: string;
  Pattern: TRegex;
  Ok: Boolean;
begin
  Result := nil;
  Pattern := nil;
  if Options.Filter <> '' then
    try
      Pattern := TRegex.Create('/' + StringReplace(Options.Filter, '/', '\/', [rfReplaceAll]) + '/i');
    except
      on E: ERegex do raise EConsole.Create('Invalid --filter: ' + E.Message);
    end;
  try
    for Suite in TestSuites do
    begin
      Ok := Options.Suites = '';
      for Path in SplitList(Options.Suites) do Ok := Ok or InFolder(Suite.Folder, StringReplace(Path, '/', '\', [rfReplaceAll]));
      if not Ok then Continue;
      Ok := Options.Paths = nil;
      for Path in Options.Paths do Ok := Ok or PathMatches(Suite, Path);
      if not Ok then Continue;
      Methods := TestMethods(Suite.Cls);
      Kept := nil;
      for Path in Methods do
      begin
        if (Pattern <> nil) and (Pattern.Match(Suite.Title + '::' + Path) <> rmYes) then Continue;
        SetLength(Kept, Length(Kept) + 1);
        Kept[High(Kept)] := Path;
      end;
      if Kept = nil then Continue;
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)].Suite := Suite;
      Result[High(Result)].Methods := Kept;
    end;
  finally
    Pattern.Free;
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
  Repository: TCacheRepository;
begin
  if Name = '' then Repository := Cache else Repository := Cache.Store(Name);
  if not (Repository.Driver is TArrayStore) then Exit;
  Repository.Flush;
  Repository.FlushLocks;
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
  FileName: string;
begin
  for FileName in Frames do
    if Pos('clermont.', LowerCase(ExtractFileName(FileName))) <> 1 then Exit(FileName);
  Result := '';
end;

{ inside the except block }
procedure Failure(var Outcome: TTestResult; const ErrorClass, Msg: string);
var
  Frames: TStringArray;
begin
  { the first failure counts: one in TearDown is usually a consequence }
  if Outcome.Status = tsFailed then Exit;
  Outcome.Status := tsFailed;
  Outcome.ErrorClass := ErrorClass;
  Outcome.Message := Msg;
  Frames := CurrentErrorFrames;
  Outcome.Location := UserFrame(Frames);
  if RethrownFrom <> '' then Outcome.Origin := RethrownFrom
  else if (ErrorClass <> '') and (Frames <> nil) then Outcome.Origin := Frames[0];
  if Outcome.Origin = Outcome.Location then Outcome.Origin := '';
end;

procedure Handle(var Outcome: TTestResult; E: Exception);
begin
  if E is ESkippedTest then
  begin
    if Outcome.Status <> tsFailed then Outcome.Status := tsSkipped;
    Outcome.Message := E.Message;
  end
  else if E is EIncompleteTest then
  begin
    if Outcome.Status <> tsFailed then Outcome.Status := tsIncomplete;
    Outcome.Message := E.Message;
  end
  else if E is EStopTests then
  begin
    Failure(Outcome, '', E.Message);
    Outcome.Stop := True;
  end
  { the assertions of the Fakes use the FCL class }
  else if (E is EAssertionFailedError) or (E is EAssertionFailed) then Failure(Outcome, '', E.Message)
  else Failure(Outcome, E.ClassName, E.Message);
end;

procedure CallMethod(Test: TTestCase; const Name: string);
var
  Method: TMethod;
begin
  Method.Data := Test;
  Method.Code := Test.MethodAddress(Name);
  if Method.Code = nil then raise EConsole.Create('Test not found: ' + Name);
  TTestMethod(Method)();
end;

procedure Body(Test: TTestCase; const Method: string; var Outcome: TTestResult);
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
      on E: Exception do Handle(Outcome, E);
      else Failure(Outcome, 'error', 'Exception that does not descend from Exception');
    end;
    Test.CallTearDown;
  except
    on E: Exception do Handle(Outcome, E);
    else Failure(Outcome, 'error', 'Exception that does not descend from Exception');
  end;
end;

procedure RunOnce(TestCase: TTestCaseClass; const Method: string; out Outcome: TTestResult);
var
  Test: TTestCase;
  Outer: TScope;
  Bag: TManaged;
  Error: ShortString;
  Reset: string;
begin
  Outcome := Default(TTestResult);
  Outcome.Method := Method;
  AssertionCount := 0;
  { the test scope is the outermost one, like that of a request: nothing it creates waits for the command to end }
  Outer := SwitchScope(nil);
  Test := nil;
  BeginScope;
  Bag := BeginLifetime;
  try
    Test := TestCase.Create;
    Body(Test, Method, Outcome);
    if (Outcome.Status = tsPassed) and (AssertionCount = 0) and not Test.NoAssertions then
    begin
      Outcome.Status := tsRisky;
      Outcome.Message := 'no assertions';
    end;
  except
    { only gets here if the constructor fails }
    on E: Exception do Failure(Outcome, E.ClassName, E.Message);
  end;
  Outcome.Assertions := AssertionCount;
  if Test <> nil then EndDatabase(Test);
  Reset := ResetState(Test);
  try
    Test.Free;
  except
    on E: Exception do Failure(Outcome, E.ClassName, E.Message);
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
  if Outcome.Status = tsFailed then Exit;
  if (Reset <> '') or (Error <> '') then
  begin
    Outcome.Status := tsFailed;
    if Reset <> '' then Outcome.Message := Reset else Outcome.Message := 'Error in destructor: ' + Error;
  end;
end;

function HeapUsed: PtrInt;
begin
  Result := GetFPCHeapStatus.CurrHeapUsed;
end;

{ The first run fills caches (prepared statements, RTTI, database commands...). A leak is what grows on EVERY repetition }
function LeakOf(TestCase: TTestCaseClass; const Method: string): PtrInt;
const
  Repeats = 4;
var
  I: Integer;
  Was, Grown: PtrInt;
  Outcome: TTestResult;
begin
  Result := High(PtrInt);
  for I := 1 to Repeats do
  begin
    Outcome := Default(TTestResult);
    Was := HeapUsed;
    RunOnce(TestCase, Method, Outcome);
    { failed when repeated: cannot measure }
    if Outcome.Status = tsFailed then Exit(0);
    Outcome := Default(TTestResult);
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

function Width(const Text: string): Integer;
var
  Character: Char;
begin
  Result := 0;
  for Character in Text do
    if Ord(Character) and $C0 <> $80 then Inc(Result);
end;

function Seconds(Micros: Int64): string;
begin
  System.Str(Micros / 1000000: 0: 2, Result);
  Result := Result + 's';
end;

function FirstLine(const Text: string): string;
var
  Position: Integer;
begin
  Position := Pos(#10, Text);
  if Position = 0 then Result := Text else Result := Copy(Text, 1, Position - 1);
end;

procedure TReport.ShowClass(const Title: string; const Results: TTestResults);
const
  Marks: array[TTestStatus] of string = ('✓', '⨯', '-', '…', '!');
  Colors: array[TTestStatus] of string = ('32;1', '31;1', '33;1', '33;1', '33;1');
var
  Outcome: TTestResult;
  Any: set of TTestStatus;
  Name, Note, Time: string;
  Dots: Integer;
begin
  if Results = nil then Exit;
  Any := [];
  for Outcome in Results do Include(Any, Outcome.Status);
  FOut.WriteLn('');
  if tsFailed in Any then Badge('FAIL', '41;37')
  else if Any <> [tsPassed] then Badge('WARN', '43;30')
  else Badge('PASS', '42;30');
  FOut.WriteLn(' ' + Title);
  for Outcome in Results do
  begin
    Inc(FCount);
    Inc(FTotals[Outcome.Status]);
    Inc(FAssertions, Outcome.Assertions);
    if Outcome.Status = tsFailed then
    begin
      SetLength(FFailures, Length(FFailures) + 1);
      FFailures[High(FFailures)].Title := Title;
      FFailures[High(FFailures)].Result := Outcome;
    end;
    Name := ReadableName(Outcome.Method);
    Note := '';
    if (Outcome.Status in [tsSkipped, tsIncomplete, tsRisky]) and (Outcome.Message <> '') then Note := ' → ' + FirstLine(Outcome.Message);
    Time := Seconds(Outcome.Micros);
    if FOut.Color then FOut.Write('  '#27'[' + Colors[Outcome.Status] + 'm' + Marks[Outcome.Status] + #27'[0m '#27'[90m' + Name + Note + #27'[0m')
    else FOut.Write('  ' + Marks[Outcome.Status] + ' ' + Name + Note);
    Dots := FWidth - 4 - Width(Name + Note) - Length(Time) - 2;
    if Dots < 1 then Dots := 1;
    FOut.WriteLn(StringOfChar(' ', Dots) + Time, '90');
  end;
end;

{ project source with this name; '' if not found }
function FindSource(const FileName: string): string;

  function Search(const Dir: string; Depth: Integer): string;
  var
    Entry: TSearchRec;
  begin
    Result := '';
    if FileExists(Dir + ExtractFileName(FileName)) then Exit(Dir + ExtractFileName(FileName));
    if Depth = 0 then Exit;
    if FindFirst(Dir + '*', faDirectory, Entry) = 0 then
      repeat
        if ((Entry.Attr and faDirectory) = 0) or (Entry.Name = '') or (Entry.Name[1] = '.') then Continue;
        Result := Search(Dir + Entry.Name + '/', Depth - 1);
      until (Result <> '') or (FindNext(Entry) <> 0);
    FindClose(Entry);
  end;

const
  Dirs: array[0..4] of string = ('tests/', 'app/', 'database/', 'routes/', 'config/');
var
  Item: string;
begin
  if FileExists(FileName) then Exit(FileName);
  if FileExists(BasePath(FileName)) then Exit(BasePath(FileName));
  for Item in Dirs do
  begin
    Result := Search(BasePath(Item), 6);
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
  Position, Line, I: Integer;
  Name, Source, Num: string;
  Lines: TStringList;
begin
  Position := LastDelimiter(':', Location);
  Name := Copy(Location, 1, Position - 1);
  Line := StrToIntDef(Copy(Location, Position + 1, MaxInt), 0);
  Source := FindSource(Name);
  if Source = '' then
  begin
    FOut.WriteLn('  at ' + Location, '32');
    Exit;
  end;
  FOut.WriteLn('  at ' + ShortPath(Source) + ':' + IntToStr(Line), '32');
  Lines := TStringList.Create;
  try
    Lines.LoadFromFile(Source);
    for I := Line - 4 to Line + 2 do
    begin
      if (I < 1) or (I > Lines.Count) then Continue;
      Num := IntToStr(I);
      Num := StringOfChar(' ', 5 - Length(Num)) + Num + '▕ ' + Lines[I - 1];
      if I = Line then FOut.WriteLn('  ➜' + Num, '31') else FOut.WriteLn('   ' + Num, '90');
    end;
  finally
    Lines.Free;
  end;
end;

procedure TReport.ShowFailure(const Title: string; const Outcome: TTestResult);
var
  Lines: TStringList;
  Item, Color: string;
begin
  FOut.WriteLn('  ' + StringReplace(StringOfChar('-', FWidth - 4), '-', '─', [rfReplaceAll]), '31');
  Badge('FAILED', '41;37');
  FOut.Write(' ' + Title + ' > ' + ReadableName(Outcome.Method));
  if Outcome.ErrorClass <> '' then FOut.Write('   ' + Outcome.ErrorClass);
  FOut.WriteLn('');
  Lines := TStringList.Create;
  try
    Lines.Text := Outcome.Message;
    for Item in Lines do
    begin
      Color := '';
      if Item <> '' then
        case Item[1] of
          '-': Color := '31';
          '+': Color := '32';
        end;
      FOut.WriteLn('  ' + Item, Color);
    end;
  finally
    Lines.Free;
  end;
  if (Outcome.Location <> '') or (Outcome.Origin <> '') then FOut.WriteLn('');
  if Outcome.Origin <> '' then FOut.WriteLn('  the exception was raised at ' + ShortPath(Outcome.Origin), '90');
  if Outcome.Location <> '' then Snippet(Outcome.Location);
  FOut.WriteLn('');
end;

function TReport.Finish(Processes: Integer): Integer;
const
  Order: array[0..4] of TTestStatus = (tsFailed, tsRisky, tsIncomplete, tsSkipped, tsPassed);
  Colors: array[TTestStatus] of string = ('32;1', '31;1', '33;1', '33;1', '33;1');
var
  I: Integer;
  Text: string;
begin
  if FFailures <> nil then FOut.WriteLn('');
  for I := 0 to High(FFailures) do ShowFailure(FFailures[I].Title, FFailures[I].Result);
  if FFailures = nil then FOut.WriteLn('');
  Text := '';
  for I := 0 to High(Order) do
  begin
    if FTotals[Order[I]] = 0 then Continue;
    if Text <> '' then Text := Text + ', ';
    if FOut.Color then Text := Text + #27'[' + Colors[Order[I]] + 'm';
    Text := Text + IntToStr(FTotals[Order[I]]) + ' ' + StatusNames[Order[I]];
    if FOut.Color then Text := Text + #27'[0m';
  end;
  FOut.WriteLn('  Tests:    ' + Text + ' (' + IntToStr(FAssertions) + ' assertions)');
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
  Func: cint;
  Count: LongInt;
begin
  Func := fpOpen(Dir + QueueFile, O_RDWR or O_CREAT, &600);
  if Func < 0 then raise EConsole.Create('Could not open the test queue: ' + SysErrorMessage(fpGetErrno));
  try
    fpFlock(Func, LOCK_EX);
    Count := 0;
    if fpRead(Func, Count, SizeOf(Count)) <> SizeOf(Count) then Count := 0;
    Result := Count;
    Inc(Count);
    fpLSeek(Func, 0, SEEK_SET);
    if fpWrite(Func, Count, SizeOf(Count)) <> SizeOf(Count) then raise EConsole.Create('Could not write the test queue');
  finally
    fpClose(Func); { releases the lock }
  end;
end;

procedure WriteRecord(AStream: TFileStream; const Pairs: array of TJsonValue);
var
  Text: string;
begin
  BeginScope;
  try
    Text := ObjectToJson(Obj(Pairs)) + #10;
  finally
    EndScope;
  end;
  AStream.WriteBuffer(Text[1], Length(Text));
end;

{ text that is not valid UTF-8 would break the line }
function Clean(const Text: string): string;
begin
  Result := UTF8Encode(UTF8Decode(Text));
end;

function RunWorker(const Plan: TPlan; const Options: TRunOptions; const Dir, Token: string): Integer;
var
  NewStream: TFileStream;
  Index: Integer;
  Item: string;
  Outcome: TTestResult;
begin
  Result := 0;
  NewStream := TFileStream.Create(Dir + 'r' + Token, fmCreate or fmShareDenyNone);
  try
    SetParallelToken(Token);
    UseParallelDatabases(Token, Options.Recreate);
    TakeBaseline;
    repeat
      Index := NextIndex(Dir);
      if Index > High(Plan) then Break;
      for Item in Plan[Index].Methods do
      begin
        if FileExists(Dir + StopFile) then Exit;
        WriteRecord(NewStream, ['k', 'start', 'c', Index, 'm', Item]);
        Outcome := RunTest(Plan[Index].Suite, Item, Options.Leaks);
        WriteRecord(NewStream, ['k', 'test', 'c', Index, 'm', Item, 's', Ord(Outcome.Status), 'e', Outcome.ErrorClass, 't', Clean(Outcome.Message),
          'l', Outcome.Location, 'o', Outcome.Origin, 'u', Outcome.Micros, 'a', Outcome.Assertions]);
        if Outcome.Status = tsFailed then Result := 1;
        if Outcome.Stop or (Options.StopOnFailure and (Outcome.Status = tsFailed)) then
        begin
          TFileStream.Create(Dir + StopFile, fmCreate).Free;
          Exit;
        end;
      end;
      WriteRecord(NewStream, ['k', 'end', 'c', Index]);
    until False;
  finally
    NewStream.Free;
  end;
end;

type
  TWorker = record
    Process: TProcess;
    Stream: TFileStream;
    Rest: string;       { incomplete line }
    Cls: Integer;       { class in progress, or -1 }
    Method: string;     { test in progress }
    Results: TTestResults;
  end;

function RunParallel(const Plan: TPlan; const Options: TRunOptions; Report: TReport): Integer;
var
  Workers: array of TWorker;
  Dir, Arg: string;
  I, Alive: Integer;
  Seen: array of Boolean;
  Args: TStringArray;

  procedure Close(var Worker: TWorker);
  begin
    if Worker.Cls >= 0 then Report.ShowClass(Plan[Worker.Cls].Suite.Title, Worker.Results);
    Worker.Cls := -1;
    Worker.Method := '';
    Worker.Results := nil;
  end;

  procedure AddResult(var Worker: TWorker; const Outcome: TTestResult);
  begin
    SetLength(Worker.Results, Length(Worker.Results) + 1);
    Worker.Results[High(Worker.Results)] := Outcome;
  end;

  procedure Line(var Worker: TWorker; const Text: string);
  var
    Json: TJson;
    Outcome: TTestResult;
    ClassRef: Int64;

    function Number(const Key: string): Int64;
    begin
      if not Json.Find(Key).TryInt(Result) then Result := 0;
    end;

  begin
    BeginScope;
    try
      Json := ParseJson(Text);
      ClassRef := Number('c');
      case Json.Find('k').AsString of
        'start':
          begin
            Worker.Cls := ClassRef;
            Seen[ClassRef] := True;
            Worker.Method := Json.Find('m').AsString;
          end;
        'test':
          begin
            Outcome := Default(TTestResult);
            Outcome.Method := Json.Find('m').AsString;
            Outcome.Status := TTestStatus(Number('s'));
            Outcome.ErrorClass := Json.Find('e').AsString;
            Outcome.Message := Json.Find('t').AsString;
            Outcome.Location := Json.Find('l').AsString;
            Outcome.Origin := Json.Find('o').AsString;
            Outcome.Micros := Number('u');
            Outcome.Assertions := Number('a');
            AddResult(Worker, Outcome);
            Worker.Method := '';
          end;
        'end': Close(Worker);
      end;
    finally
      EndScope;
    end;
  end;

  procedure Read_(var Worker: TWorker);
  var
    Buf: array[0..16383] of Char;
    Count, Position: Integer;
    Part: string;
  begin
    if Worker.Stream = nil then
    begin
      if not FileExists(Dir + 'r' + IntToStr(I + 1)) then Exit;
      Worker.Stream := TFileStream.Create(Dir + 'r' + IntToStr(I + 1), fmOpenRead or fmShareDenyNone);
    end;
    repeat
      Count := Worker.Stream.Read(Buf, SizeOf(Buf));
      if Count <= 0 then Break;
      SetString(Part, Buf, Count);
      Worker.Rest := Worker.Rest + Part;
    until False;
    Position := Pos(#10, Worker.Rest);
    while Position > 0 do
    begin
      Line(Worker, Copy(Worker.Rest, 1, Position - 1));
      System.Delete(Worker.Rest, 1, Position);
      Position := Pos(#10, Worker.Rest);
    end;
  end;

  { the process ended: if it was in the middle of a test, that test is to blame }
  procedure Ended(var Worker: TWorker);
  var
    Outcome: TTestResult;
  begin
    { ExitStatus is the one from wait: the low 7 bits tell which signal killed it }
    if (Worker.Method <> '') or ((Worker.Process.ExitCode <> 0) and (Worker.Process.ExitCode <> 1)) or (Worker.Process.ExitStatus and 127 <> 0) then
    begin
      Outcome := Default(TTestResult);
      Outcome.Method := Worker.Method;
      Outcome.Status := tsFailed;
      Outcome.Message := 'Test process ' + IntToStr(I + 1) + ' ended halfway (code ' + IntToStr(Worker.Process.ExitCode) +
        ', signal ' + IntToStr(Worker.Process.ExitStatus and 127) + '). The remaining tests of this class did not run.';
      if Worker.Cls < 0 then
      begin
        Outcome.Method := 'Process' + IntToStr(I + 1);
        Report.ShowClass('Tests', [Outcome]);
      end
      else
        AddResult(Worker, Outcome);
    end;
    Close(Worker);
  end;

  procedure NeverRan;
  var
    Outcome: TTestResult;
    K: Integer;
  begin
    if FileExists(Dir + StopFile) then Exit;
    for K := 0 to High(Plan) do
    begin
      if Seen[K] then Continue;
      Outcome := Default(TTestResult);
      Outcome.Method := Plan[K].Methods[0];
      Outcome.Status := tsFailed;
      Outcome.Message := 'No process got to run this class.';
      Report.ShowClass(Plan[K].Suite.Title, [Outcome]);
    end;
  end;

begin
  Dir := IncludeTrailingPathDelimiter(GetTempDir) + 'fw-test-' + IntToStr(GetProcessID) + '-' + LowerCase(Clermont.Support.Str.Random(12)) + '/';
  if fpMkdir(Dir, &700) <> 0 then raise EConsole.Create('Could not create ' + Dir);
  Workers := nil;
  Seen := nil;
  SetLength(Seen, Length(Plan));
  SetLength(Workers, Options.Processes);
  try
    Args := nil;
    for Arg in CommandLine do
      if (Copy(Arg, 1, 10) <> '--parallel') then
      begin
        SetLength(Args, Length(Args) + 1);
        Args[High(Args)] := Arg;
      end;
    for I := 0 to High(Workers) do
    begin
      Workers[I].Cls := -1;
      Workers[I].Process := TProcess.Create(nil);
      Workers[I].Process.Executable := ParamStr(0);
      for Arg in Args do Workers[I].Process.Parameters.Add(Arg);
      Workers[I].Process.Parameters.Add('--worker=' + Dir);
      Workers[I].Process.Parameters.Add('--token=' + IntToStr(I + 1));
      Workers[I].Process.Execute;
    end;
    repeat
      Alive := 0;
      for I := 0 to High(Workers) do
      begin
        if Workers[I].Process = nil then Continue;
        { in this order: what it wrote before exiting still has to be read }
        if Workers[I].Process.Running then Inc(Alive) else Workers[I].Process.WaitOnExit;
        if Workers[I].Process.Running then
          Read_(Workers[I])
        else
        begin
          Read_(Workers[I]);
          Ended(Workers[I]);
          FreeAndNil(Workers[I].Process);
        end;
      end;
      if Alive > 0 then Sleep(20);
    until Alive = 0;
    { those that exited between the count and the read }
    for I := 0 to High(Workers) do
      if Workers[I].Process <> nil then
      begin
        Workers[I].Process.WaitOnExit;
        Read_(Workers[I]);
        Ended(Workers[I]);
        FreeAndNil(Workers[I].Process);
      end;
    NeverRan;
  finally
    for I := 0 to High(Workers) do
    begin
      if Workers[I].Process <> nil then
      begin
        Workers[I].Process.Terminate(1);
        Workers[I].Process.Free;
      end;
      Workers[I].Stream.Free;
      DeleteFile(Dir + 'r' + IntToStr(I + 1));
    end;
    DeleteFile(Dir + QueueFile);
    DeleteFile(Dir + StopFile);
    RemoveDir(ExcludeTrailingPathDelimiter(Dir));
  end;
  Result := Report.Finish(Options.Processes);
end;

{ ---------- input ---------- }

procedure RunHere(const Plan: TPlan; const Options: TRunOptions; Report: TReport);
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
      Results[K] := RunTest(Plan[I].Suite, Plan[I].Methods[K], Options.Leaks);
      Stop := Results[K].Stop or (Options.StopOnFailure and (Results[K].Status = tsFailed));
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
  Settings: TRunOptions;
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
    Settings := Options;
    if Settings.Processes > Length(Plan) then Settings.Processes := Length(Plan);
    if Settings.Processes > 0 then Exit(RunParallel(Plan, Settings, Report));
    TakeBaseline;
    RunHere(Plan, Settings, Report);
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
  Options: TRunOptions;
  Plan: TPlan;
begin
  Options := Default(TRunOptions);
  Options.Filter := Option('filter');
  Options.Suites := Option('testsuite');
  Options.Paths := ArgumentList('path');
  Options.StopOnFailure := HasOption('stop-on-failure');
  Options.Recreate := HasOption('recreate-databases');
  Options.Leaks := HasOption('leaks') {$ifdef CLERMONT_DEBUG} or True{$endif};
  if HasOption('parallel') then
  begin
    Options.Processes := OptionInt('processes', SystemInfo.dwNumberOfProcessors);
    if Options.Processes < 1 then Fail('--processes must be greater than zero');
  end;
  if HasOption('worker') then
  begin
    Options.Processes := 0;
    Prepare;
    Plan := BuildPlan(Options);
    Exit(RunWorker(Plan, Options, Option('worker'), Option('token')));
  end;
  Result := RunTests(Options, Output);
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
