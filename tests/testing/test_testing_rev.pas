{ Clermont.Testing: what one test leaves for the next. The tests in each class come in pairs: one leaves a mess, the other checks.
  DROPS the tables of the DB_* database, which must have "test" in its name. HEAPTRC="log=file" must give 0. }
program test_testing_rev;
{$mode delphi}{$H+}
uses
  {$ifdef unix}cthreads, cwstring,{$endif} SysUtils,
  Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Config, Clermont.Container, Clermont.Http, Clermont.Exceptions, Clermont.Routing, Clermont.App, Clermont.Console, Clermont.Support, Clermont.Log,
  Clermont.Db, Clermont.Db.Driver, Clermont.Database, Clermont.Migration, Clermont.Schema, Clermont.Cache, Clermont.Mail, Clermont.Queue, Clermont.Queue.Database, Clermont.Events, Clermont.Notifications,
  Clermont.Auth.Core, Clermont.Testing, Clermont.Testing.Core, Clermont.Testing.Http, Clermont.Testing.Db, Clermont.Testing.Runner, InfraKit;

type
  TPerson = class(TAuthenticatable)
  public
    Id: string;
    function GetRouteKey: string; override;
  end;
  TCreateThings = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;
  TSave = class(TJob)
  private
    FName: string;
  public
    constructor Create(const Text: string); reintroduce; overload;
    procedure Handle; override;
  published
    property Name: string read FName write FName;
  end;
  TSaveOne = class(TSave, ShouldBeUnique) end;
  TThing = class(TEvent) end;
  TPaidThing = class(TEvent, ShouldDispatchAfterCommit) end;

  TGoodState = class(TTestCase)
  published
    procedure TestA1Listener;
    procedure TestA2ListenerVanished;
    procedure TestB1Defaults;
    procedure TestB2DefaultsCameBack;
    procedure TestC1ActingAs;
    procedure TestC2WithoutUser;
    procedure TestC3Guest;
    procedure TestD1TimeZoneAndContext;
    procedure TestD2TimeZoneAndContextCameBack;
  end;
  TGoodDatabase = class(TTestCase)
  public
    function Traits: TTestTraits; override;
  published
    procedure TestA1AfterResponse;
    procedure TestA2NothingAfter;
    procedure TestB1AfterResponseWithoutRequest;
    procedure TestB2NothingAfter;
    procedure TestC1AfterCommit;
    procedure TestC2Empty;
    procedure TestD1UniqueWithRollback;
    procedure TestD2Empty;
  end;
  { half of them fail, on purpose }
  TBadCrash = class(TTestCase)
  public
    function Traits: TTestTraits; override;
  protected
    procedure TearDown; override;
  published
    procedure TestA1FailureInTransaction;
    procedure TestA2Clean;
    procedure TestB1SqlErrorInTransaction;
    procedure TestB2Clean;
    procedure TestC1ConnectionDrops;
    procedure TestC2Clean;
    procedure TestD1NotAnException;
    procedure TestD2Clean;
    procedure TestE1FailureInTearDown;
    procedure TestE2Clean;
  end;

var
  Heard, PaidCount: Integer;
  BreakAtFinish: Boolean;
  Output: string;

function TPerson.GetRouteKey: string;
begin
  Result := Id;
end;

procedure TCreateThings.Up;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('things');
  Table.Id;
  Table.Str('name');
end;

procedure TCreateThings.Down;
begin
  Schema.DropIfExists('things');
end;

procedure Thing(const Text: string);
begin
  Db.Execute('INSERT INTO things (name) VALUES (?)', [Text]);
end;

constructor TSave.Create(const Text: string);
begin
  FName := Text;
end;

procedure TSave.Handle;
begin
  Thing(Name);
end;

procedure Listen(Event: TEvent);
begin
  Inc(Heard);
end;

procedure Paid(Event: TEvent);
begin
  Inc(PaidCount);
end;

{ guard: the X-Person header says who it is }
function ThroughHeader(Request: TRequest): TAuthenticatable;
var
  Person: TPerson;
begin
  if Request.Header('X-Person') = '' then Exit(nil);
  Person := TPerson.Create;
  Person.Id := Request.Header('X-Person');
  Result := Person;
end;

function Eu(Request: TRequest): TObject;
begin
  if Auth.Guest then Result := Obj(['eu', 'nobody']) else Result := Obj(['eu', TPerson(Auth.User).Id]);
end;

function Postpone(Request: TRequest): TObject;
begin
  TSave.Create('postponed').DispatchAfterResponse;
  Result := Obj(['already', Db.Scalar('SELECT COUNT(*) FROM things').AsInt]);
end;

procedure Routes;
begin
  Route.Get('/eu', Eu);
  Route.Post('/postpone', Postpone);
end;

{ ---------- state ---------- }

procedure TGoodState.TestA1Listener;
begin
  Heard := 0;
  Event.Listen(TThing, Listen);
  TThing.Create.Dispatch;
  AssertEquals(1, Heard);
  Event.Forget(TPaidThing);
end;

procedure TGoodState.TestA2ListenerVanished;
begin
  TThing.Create.Dispatch;
  AssertEquals(1, Heard);
  AssertTrue(Event.HasListeners(TPaidThing), 'Forget in one test does not carry over to the next');
end;

procedure TGoodState.TestB1Defaults;
begin
  Queue.SetDefault('null');
  Cache.SetDefault('other');
  Config.Put('queue.default', 'null');
  AssertTrue(True);
end;

procedure TGoodState.TestB2DefaultsCameBack;
begin
  AssertEquals('sync', Queue.Connection.Name);
  AssertEquals('array', Cache.Name);
end;

procedure TGoodState.TestC1ActingAs;
var
  Person: TPerson;
begin
  Person := TPerson.Create;
  Person.Id := '7';
  ActingAs(Person);
  AssertTrue(Auth.Check, 'Auth.User in the test itself');
  AssertSame(Person, Auth.User);
  GetJson('/eu').AssertJsonPath('eu', '7');
  GetJson('/eu').AssertJsonPath('eu', '7');
end;

procedure TGoodState.TestC2WithoutUser;
begin
  AssertTrue(Auth.Guest);
  GetJson('/eu').AssertJsonPath('eu', 'nobody');
end;

procedure TGoodState.TestC3Guest;
var
  Person: TPerson;
begin
  Person := TPerson.Create;
  Person.Id := '7';
  ActingAs(Person);
  ActingAsGuest;
  AssertTrue(Auth.Guest);
  GetJson('/eu').AssertJsonPath('eu', 'nobody');
  WithHeaders(['X-Person', '9']);
  GetJson('/eu').AssertJsonPath('eu', '9');
end;

procedure TGoodState.TestD1TimeZoneAndContext;
begin
  Carbon.SetTimezone('Asia/Tokyo');
  Context.Add('who', 'test');
  AssertEquals('test', Context.Get('who'));
end;

procedure TGoodState.TestD2TimeZoneAndContextCameBack;
begin
  AssertEquals('UTC', Carbon.Now.TimezoneName);
  AssertEquals('', Context.Get('who'));
end;

{ ---------- database ---------- }

function TGoodDatabase.Traits: TTestTraits;
begin
  Result := [RefreshDatabase];
end;

procedure TGoodDatabase.TestA1AfterResponse;
begin
  PostJson('/postpone').AssertJsonPath('already', 0);
  AssertDatabaseHas('things', ['name', 'postponed']);
end;

procedure TGoodDatabase.TestA2NothingAfter;
begin
  Sleep(100);
  AssertDatabaseEmpty('things');
end;

procedure TGoodDatabase.TestB1AfterResponseWithoutRequest;
begin
  TSave.Create('release').DispatchAfterResponse;
  AssertDatabaseEmpty('things');
end;

procedure TGoodDatabase.TestB2NothingAfter;
begin
  Sleep(100);
  AssertDatabaseEmpty('things');
end;

procedure TGoodDatabase.TestC1AfterCommit;
var
  Transaction: TTransaction;
begin
  PaidCount := 0;
  Transaction := Db.BeginTransaction;
  TSave.Create('commit').AfterCommit.Dispatch;
  TPaidThing.Create.Dispatch;
  AssertDatabaseEmpty('things');
  AssertEquals(0, PaidCount);
  Transaction.Commit;
  AssertDatabaseCount('things', 1);
  AssertEquals(1, PaidCount);
  Db.BeginTransaction;
  TSave.Create('lost').AfterCommit.Dispatch;
  TPaidThing.Create.Dispatch;
end;

procedure TGoodDatabase.TestC2Empty;
begin
  AssertDatabaseEmpty('things');
  AssertEquals(1, PaidCount);
end;

procedure TGoodDatabase.TestD1UniqueWithRollback;
var
  Transaction: TTransaction;
begin
  Transaction := Db.BeginTransaction;
  TSaveOne.Create('one').AfterCommit.Dispatch;
  AssertEquals('', TSaveOne.Create('one').AfterCommit.Dispatch, 'an identical one is already there');
  Transaction.Rollback;
  AssertNotEquals('', TSaveOne.Create('one').AfterCommit.Dispatch, 'the rollback releases the lock right away');
  AssertDatabaseCount('things', 1);
end;

procedure TGoodDatabase.TestD2Empty;
begin
  AssertDatabaseEmpty('things');
end;

{ ---------- drops ---------- }

function TBadCrash.Traits: TTestTraits;
begin
  Result := [RefreshDatabase];
end;

procedure TBadCrash.TearDown;
begin
  if BreakAtFinish then
  begin
    BreakAtFinish := False;
    raise Exception.Create('at the end');
  end;
  inherited TearDown;
end;

procedure TBadCrash.TestA1FailureInTransaction;
begin
  Db.BeginTransaction;
  Thing('x');
  Db.BeginTransaction;
  Thing('y');
  AssertTrue(False);
end;

procedure TBadCrash.TestA2Clean;
begin
  AssertDatabaseEmpty('things');
  AssertEquals(0, Db.TransactionLevel);
end;

procedure TBadCrash.TestB1SqlErrorInTransaction;
begin
  Db.BeginTransaction;
  Thing('x');
  Db.Execute('INSERT INTO does_not_exist VALUES (1)');
end;

procedure TBadCrash.TestB2Clean;
begin
  AssertDatabaseEmpty('things');
end;

{ kills only the connection of this test }
procedure TBadCrash.TestC1ConnectionDrops;
begin
  Thing('x');
  try
    Db.Execute('KILL ' + Db.Scalar('SELECT connection_id()').AsText);
  except
    on EDb do ;
  end;
  Thing('y');
end;

procedure TBadCrash.TestC2Clean;
begin
  AssertDatabaseEmpty('things');
end;

procedure TBadCrash.TestD1NotAnException;
begin
  Thing('x');
  raise TObject.Create;
end;

procedure TBadCrash.TestD2Clean;
begin
  AssertDatabaseEmpty('things');
end;

procedure TBadCrash.TestE1FailureInTearDown;
begin
  BreakAtFinish := True;
  Db.BeginTransaction;
  Thing('x');
  AssertTrue(True);
end;

procedure TBadCrash.TestE2Clean;
begin
  AssertDatabaseEmpty('things');
end;

{ ---------- }

function Run(const Filter: string; Leaks: Boolean = False): Integer;
var
  Options: TRunOptions;
  Target: TConsoleOutput;
begin
  Options := Default(TRunOptions);
  Options.Filter := Filter;
  Options.Leaks := Leaks;
  Target := TConsoleOutput.Create(True);
  try
    Result := RunTests(Options, Target);
    Output := Target.Text;
  finally
    Target.Free;
  end;
end;

procedure Verify(const Filter, Summary: string; Code: Integer; Leaks: Boolean = False);
begin
  Ok((Run(Filter, Leaks) = Code) and (Pos(Summary + ' (', Output) > 0), Filter + ': ' + Summary);
  if Pos(Summary + ' (', Output) = 0 then WriteLn(Output);
end;

begin
  Config.Put('app.env', 'testing');
  Config.Put('app.name', 'Test');
  Config.Put('queue.default', 'sync');
  Config.Put('auth.defaults.guard', 'web');
  Config.Put('auth.guards.web.driver', 'header');
  Auth.ViaRequest('header', ThroughHeader);
  Cache.AddStore('array', TArrayStore.Create);
  Cache.AddStore('other', TArrayStore.Create);
  Cache.SetDefault('array');
  Db.ConfigureFromEnv;
  RegisterMigration('2026_01_01_000000_create_things_table', TCreateThings);
  RegisterJob([TSave, TSaveOne]);
  RegisterEvent([TThing, TPaidThing]);
  Event.Listen(TPaidThing, Paid);
  App.WithRouting(nil, nil, '/up', 'api', Routes);
  RegisterTests([TGoodState, TGoodDatabase, TBadCrash]);
  { as in ./clermont test: there is a command scope around it }
  BeginScope;
  Verify('GoodState', '9 passed', 0, True);
  Verify('GoodDatabase', '8 passed', 0, True);
  Verify('BadCrash', '5 failed, 5 passed', 1);
  EndScope;
  Ok((Db.TransactionLevel = 0) and not Db.Reserved, 'nothing stays open');
  SameInt(Db.Scalar('SELECT COUNT(*) FROM things').AsInt, 0, 'not saved either');
  App.Shutdown;
  Finish;
end.
