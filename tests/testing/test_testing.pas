{ Clermont.Testing testing itself: the "Good" classes must pass in full; every method of the "Bad" ones must fail with the
  right message. DROPS the tables of the DB_* database, which must have "test" in its name. HEAPTRC="log=file" must give 0. }
program test_testing;
{$mode delphi}{$H+}
uses
  {$ifdef unix}cthreads, cwstring,{$endif} Classes, SysUtils,
  Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Config, Clermont.Container, Clermont.Http, Clermont.Exceptions, Clermont.Routing, Clermont.App, Clermont.Console, Clermont.Support,
  Clermont.Db, Clermont.Db.Driver, Clermont.Database, Clermont.Migration, Clermont.Seeder, Clermont.Factory, Clermont.Orm, Clermont.Query, Clermont.Schema,
  Clermont.Cache, Clermont.RateLimiter, Clermont.Mail, Clermont.HttpClient, Clermont.Storage, Clermont.Lang,
  Clermont.Testing, Clermont.Testing.Core, Clermont.Testing.Http, Clermont.Testing.Db, Clermont.Testing.Runner;

{ ================= the app ================= }
type
  TCustomer = class;
  TCustomer = class(TModel<TCustomer>)
  private FId: Int64; FName: string; FBalance: Currency; FActive: Boolean; FCreatedAt, FUpdatedAt, FDeletedAt: TDateTime;
  protected class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Balance: Currency read FBalance write FBalance;
    property Active: Boolean read FActive write FActive;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
    property DeletedAt: TDateTime read FDeletedAt write FDeletedAt;
  end;
  TCustomerFactory = class(TFactory<TCustomer>) public procedure Definition(Customer: TCustomer); override; end;
  TCreateCustomers = class(TMigration) public procedure Up; override; procedure Down; override; end;
  TCustomerSeeder = class(TSeeder) public procedure Run; override; end;
  TOtherSeeder = class(TSeeder) public procedure Run; override; end;

  IPayment = interface
    ['{0B1E7C3A-5E2B-4B7A-9A51-6F2A3C4D5E6F}']
    function Charge(Value: Currency): string;
  end;
  TRealPayment = class(TService, IPayment) public function Charge(Value: Currency): string; end;
  TFakePayment = class(TSpy, IPayment) public Response: string; function Charge(Value: Currency): string; end;
  TCounter = class(TInjectable) public Number: Integer; end;
  TNew = class(TInjectable) public Number: Integer; end;
  TNewFake = class(TNew) end;

  EInvalidOrder = class(Exception);
  TLatch = class(TMiddleware) public function Handle(Request: TRequest; Next: TNext): TResponse; override; end;
  TStamp = class(TMiddleware) public function Handle(Request: TRequest; Next: TNext): TResponse; override; end;
  TPurchaseController = class(TController)
  private FPayment: IPayment; FCounter: TCounter;
  public function Buy(ARequest: TRequest): TObject;
  published
    property Payment: IPayment read FPayment write FPayment;
    property Counter: TCounter read FCounter write FCounter;
  end;
  TQuestion = class(TCommand)
  public function Signature: string; override; function Handle: Integer; override;
  end;
  TMsg = class(TMailable) public procedure Build; override; end;

var
  Commits: Integer = 0;
  Leak: array of Pointer;
  Orders: string;

class procedure TCustomer.Configure(Model: TModelInfo); begin Model.Table('t_customers'); Model.SoftDeletes; Model.Fillable(['name', 'balance', 'active']); end;
procedure TCustomerFactory.Definition(Customer: TCustomer); begin Customer.Name := Faker.Unique.Name; Customer.Balance := 10.5; Customer.Active := True; end;
procedure TCreateCustomers.Up;
var Table: TBlueprint;
begin
  Table := Schema.Create('t_customers');
  Table.Id; Table.Str('name').Unique; Table.Decimal('balance', 10, 2).Default(0); Table.Bool('active').Default(True); Table.Json('extra').Nullable; Table.Timestamps; Table.SoftDeletes;
end;
procedure TCreateCustomers.Down; begin Schema.DropIfExists('t_customers'); end;
procedure TCustomerSeeder.Run; begin TCustomer.New(['name', 'Seed', 'balance', 1]); end;
procedure TOtherSeeder.Run; begin TCustomer.New(['name', 'Other', 'balance', 2]); end;
function TRealPayment.Charge(Value: Currency): string; begin Result := 'real'; end;
function TFakePayment.Charge(Value: Currency): string; begin Called('Charge', [Value]); if Response = '' then Result := 'fake' else Result := Response; end;
function TLatch.Handle(Request: TRequest; Next: TNext): TResponse; begin if Request.User = nil then Abort(401); Result := Next(Request); end;
function TStamp.Handle(Request: TRequest; Next: TNext): TResponse; begin Result := Next(Request).Header('X-Stamp', 'yes'); end;
procedure TMsg.Build; begin Subject('Hi').Text('body'); end;

function TPurchaseController.Buy(ARequest: TRequest): TObject;
begin
  Inc(Counter.Number);
  Result := Obj(['payment', Payment.Charge(ARequest.Money('value')), 'uses_count', Counter.Number]);
end;

function TQuestion.Signature: string; begin Result := 'question {--silent} {--code=0}'; end;
function TQuestion.Handle: Integer;
var Name, Ling: string;
begin
  if HasOption('silent') then Exit(OptionInt('code'));
  Name := Ask('Your name?');
  Ling := Choice('Language?', ['C', 'Pascal']);
  if not Confirm('Continue?') then begin Error('Stopped'); Exit(1); end;
  Line(Name + ' uses ' + Ling);
  Table(['ID', 'Name'], ['1', 'Anna', '2', 'Beth']);
  Result := 0;
end;

procedure AfterTheCommit; begin Inc(Commits); end;
function Echo(Request: TRequest): TObject;
begin
  Result := Obj(['method', Request.Method, 'data', Request.All, 'json', Request.WantsJson, 'token', Request.BearerToken, 'color', Request.Cookie('color'), 'url', Request.FullUrl,
    'auth', Request.Header('Authorization'), 'x', Request.Header('X-Test'), 'user', Request.User <> nil]);
end;
function Index(Request: TRequest): TObject; begin Result := Obj(['data', TCustomer.OrderBy('id').Get]); end;
function Store(Request: TRequest): TObject;
begin
  Db.BeginTransaction;
  Db.AfterCommit(AfterTheCommit);
  Result := TCustomer.New(Request.Validate(['name', 'required|string|max:20|unique:t_customers,name', 'balance', 'numeric']));
  Db.Commit;
end;
function Forget(Request: TRequest): TObject; { transaction opened and never committed: in production, it goes away with the request }
begin Db.BeginTransaction; TCustomer.New(['name', 'Ghost']); Result := Obj(['ok', True]); end;
function RollBack(Request: TRequest): TObject;
begin Result := nil; Db.BeginTransaction; TCustomer.New(['name', 'RolledBack']); Db.RollBack; end;
function Bug(Request: TRequest): TObject; begin Result := nil; raise EInvalidOrder.Create('order without items'); end;
function Go(Request: TRequest): TObject; begin Result := Response.Redirect('/echo?got=1'); end;
function Loop(Request: TRequest): TObject; begin Result := Response.Redirect('/loop'); end;
function Low(Request: TRequest): TObject; begin Result := Response.Download(ParamStr(0) + '.txt', 'résumé.txt'); end;
function Flow(Request: TRequest): TObject; begin Result := Response.Stream(TStringStream.Create('pieces'), 'text/csv', 'a.csv'); end;
function Photo(Request: TRequest): TObject;
begin
  Request.Validate(['photo', 'required|image|dimensions:min_width=50', 'doc', 'mimes:pdf']);
  Result := Obj(['name', Request.GetFile('photo').ClientName, 'mime', Request.GetFile('photo').ClientMime, 'bytes', Request.GetFile('photo').Size, 'title', Request.Str('title'), 'tags', Request.Json('tags')]);
end;
function Files(Request: TRequest): TObject; begin Result := Obj(['n', Length(Request.Files), 'second', Request.GetFile('photos.1').ClientName]); end;
function Empty(Request: TRequest): TObject; begin Result := nil; end;
function Biscuit(Request: TRequest): TObject; begin Result := Response.Json(['ok', True]).Cookie('color', 'light blue'); end;
function Limited(Request: TRequest): TObject;
begin if not RateLimiter.Attempt('x', 1) then Abort(429); Result := nil; end;
function List(Request: TRequest): TObject; begin Result := ListOf([Obj(['id', 1, 'name', 'Anna', 'invoice', 1.5]), Obj(['id', 2, 'name', 'Beth', 'invoice', TObject(nil)])]); end;

procedure Routes;
var Controller: TPurchaseController;
begin
  Controller := Route.Controller<TPurchaseController>;
  Route.Any('/echo', Echo); Route.Get('/customers', Index); Route.Post('/customers', Store); Route.Post('/forget', Forget); Route.Post('/rollBack', RollBack);
  Route.Get('/bug', Bug); Route.Get('/go', Go); Route.Get('/loop', Loop); Route.Get('/low', Low); Route.Get('/flow', Flow); Route.Post('/photo', Photo); Route.Post('/files', Files);
  Route.Delete('/empty', Empty); Route.Get('/cookie', Biscuit); Route.Get('/limited', Limited); Route.Get('/list', List);
  Route.Post('/buy', Controller.Buy); Route.Get('/private', Echo).Middleware([TLatch.ClassName]).Middleware(TStamp);
  Route.Get('/customers/{customer}', Echo);
end;
procedure Mw(Config: TMiddlewareConfig); begin Config.Alias('TLatch', TLatch); end;

{ ================= tests that pass ================= }
type
  TGoodAssertions = class(TTestCase)
  private procedure BlowUp; procedure Easy;
  published
    procedure TestEqualValues;
    procedure TestTextsAndLists;
    procedure TestExceptions;
    procedure TestExpectedException;
    procedure Testskipped;
    procedure TestIncomplete;
    procedure TestWithoutAssertion;
    procedure TestMissingAssertionIsReported;
    procedure NotATest;
  end;

  TGoodSequence = class(TTestCase)
  protected procedure SetUp; override; procedure TearDown; override;
  published procedure TestSetUpFirst;
  end;

  TGoodHttp = class(TTestCase)
  private procedure List2(AJson: TAssertableJson); procedure Body(AJson: TAssertableJson); procedure Datum(AJson: TAssertableJson); procedure Person(AJson: TAssertableJson); procedure Item(AJson: TAssertableJson); procedure ItemWithList(AJson: TAssertableJson); procedure AskBug;
  published
    procedure TestVerbsAndData;
    procedure TestHeadersTokenAndCookie;
    procedure TestFormAndFiles;
    procedure TestRedirects;
    procedure TestDownloadEStream;
    procedure TestUserAndMiddleware;
    procedure TestErrorsBecomeResponses;
    procedure TestWithoutErrorHandling;
    procedure TestJson;
    procedure TestFluentJson;
    procedure TestValidation;
  end;

  TGoodDatabase = class(TTestCase)
  public function Traits: TTestTraits; override;
  published
    procedure TestAOneCreatesThroughApi;
    procedure TestATwoStartsEmpty;
    procedure TestForgottenTransactionVanishes;
    procedure TestRollbackDoApp;
    procedure TestCommitWithoutTransactionFails;
    procedure TestDeadlockAndNestedTransaction;
    procedure TestDatabaseAssertions;
    procedure TestSoftDelete;
    procedure TestCountsQueries;
    procedure TestSeed;
    procedure TestBDdlCommitsTransaction;
    procedure TestBCleanAgainAfterDdl;
  end;
  TGoodSeeded = class(TTestCase)
  public function Traits: TTestTraits; override; function Seeder: TSeederClass; override;
  published procedure TestComesSeeded; procedure TestContinuesWithOnlyOne;
  end;
  TGoodTruncate = class(TTestCase)
  public function Traits: TTestTraits; override; function Seeder: TSeederClass; override;
  published procedure TestReallySaves; procedure TestEmptiedAndSeeded;
  end;
  TGoodRollback = class(TGoodDatabase) end; { after truncation, RefreshDatabase is still right }
  TGoodMigrate = class(TTestCase)
  public function Traits: TTestTraits; override;
  published procedure TestOne; procedure TestTwo;
  end;

  { the first one leaves a mess, the second one checks }
  TGoodState = class(TTestCase)
  published
    procedure TestADirtiesEverything;
    procedure TestBEverythingCameBack;
    procedure TestMockWithSpy;
    procedure TestMockIsGone;
    procedure TestTime;
    procedure TestNewRecordVanishes;
    procedure TestNewRecordVanished;
  end;

  TGoodBinding = class(TTestCase)
  public function Traits: TTestTraits; override; function ConnectionsToTransact: TStringArray; override;
  published procedure TestActingAsHook; procedure TestFilesInList; procedure TestASavesOnOtherConnection; procedure TestBOtherConnectionCameBack;
  end;

  TGoodCommand = class(TTestCase)
  published
    procedure TestQuestions;
    procedure TestOutputAndCode;
  end;

  { ================= tests that must fail ================= }
  TBadGeneral = class(TTestCase)
  published
    procedure TestEqual;
    procedure TestCustomMessage;
    procedure TestStrayException;
    procedure TestDidNotGenerate;
    procedure TestWrongMessage;
    procedure TestLeaks;
    procedure TestForgottenCommand;
    procedure TestUnexpectedQuestion;
    procedure TestWrongOutput;
    procedure TestSpy;
  end;
  TBadFinish = class(TTestCase)
  protected procedure TearDown; override;
  published procedure TestFailureInTearDown;
  end;
  TBadStart = class(TTestCase)
  protected procedure SetUp; override;
  published procedure TestFailureInSetUp;
  end;
  TBadHttp = class(TTestCase)
  private procedure WithoutEtc(AJson: TAssertableJson); procedure WrongType(AJson: TAssertableJson);
  published
    procedure TestStatus;
    procedure TestStatusWithException;
    procedure TestPartialJson;
    procedure TestExactJson;
    procedure TestPath;
    procedure TestStructure;
    procedure TestTypeNumberAndText;
    procedure TestExtraField;
    procedure TestFluentType;
    procedure TestHeader;
    procedure TestNotJson;
    procedure TestNoValidationError;
    procedure TestRedirectLoop;
  end;
  TBadDatabase = class(TTestCase)
  public function Traits: TTestTraits; override;
  published
    procedure TestMissingRow;
    procedure TestEmptyTable;
    procedure TestCount;
    procedure TestQueries;
    procedure TestDatabaseException;
  end;
  TBadDd = class(TTestCase)
  published procedure TestStop; procedure TestDoesNotRun;
  end;

{ ---- assertions ---- }
procedure TGoodAssertions.NotATest; begin Fail('should not run'); end;
procedure TGoodAssertions.BlowUp; begin raise EInvalidOrder.Create('without items'); end;
procedure TGoodAssertions.Easy; begin end;
procedure TGoodAssertions.TestEqualValues;
var Amount: Currency; Moment: TDateTime; Instance: TJson;
begin
  Amount := 10.1; Moment := EncodeDate(2026, 12, 31); Instance := Obj(['a', 1, 'b', ListOf([1, 2])]);
  AssertEquals(10.1, Amount); AssertEquals(5, 5.0); AssertEquals('é', 'é'); AssertEquals(Moment, Carbon.FromDateTime(Moment)); AssertNotEquals('5', 5); AssertNotEquals(True, 1);
  AssertEquals(1, Instance.Get('a')); AssertEquals(Obj(['b', ListOf([1, 2]), 'a', 1]), Instance); AssertNull(Instance.Get('nothing')); AssertSame(Instance, Instance);
  AssertEqualsWithDelta(1.0, 1.01, 0.1); AssertEqualsIgnoringCase('WATER', 'water'); AssertEmpty(''); AssertEmpty(0); AssertNotEmpty('x');
  AssertGreaterThan(5, 6); AssertLessThanOrEqual(5, 5);
end;
procedure TGoodAssertions.TestTextsAndLists;
begin
  AssertEquals(['a', 'b'], TStringArray.Create('a', 'b')); AssertEquals([1, 2], [1, 2]); AssertContains('a', ['a', 'b']); AssertNotContains('c', ['a', 'b']); AssertCount(2, ['a', 'b']);
  AssertStringContainsString('od', 'body'); AssertStringStartsWith('bo', 'body'); AssertStringEndsWith('dy', 'body'); AssertMatchesRegularExpression('/^b.*Y$/i', 'body');
  AssertInstanceOf(TTestCase, Self); AssertFileExists(ParamStr(0)); AssertDirectoryExists(GetTempDir); AssertJsonStringEqualsJsonString('{"a":1,"b":2}', '{ "b":2, "a":1.0 }');
end;
procedure TGoodAssertions.TestExceptions; begin AssertThrows(EInvalidOrder, BlowUp, 'items'); AssertDoesntThrow(Easy); end;
procedure TGoodAssertions.TestExpectedException; begin ExpectException(EInvalidOrder); ExpectExceptionMessage('without'); BlowUp; end;
procedure TGoodAssertions.Testskipped; begin MarkTestSkipped('Windows only'); end;
procedure TGoodAssertions.TestIncomplete; begin MarkTestIncomplete('still to be written'); end;
procedure TGoodAssertions.TestWithoutAssertion; begin end;
procedure TGoodAssertions.TestMissingAssertionIsReported; begin ExpectNotToPerformAssertions; end;
procedure TGoodSequence.SetUp; begin inherited SetUp; Orders := 'setup'; end;
procedure TGoodSequence.TearDown; begin Orders := Orders + ' teardown'; inherited TearDown; end;
procedure TGoodSequence.TestSetUpFirst; begin AssertEquals('setup', Orders); Orders := Orders + ' test'; end;

{ ---- http ---- }
procedure TGoodHttp.TestVerbsAndData;
var Text: string;
begin
  for Text in TStringArray.Create('POST', 'PUT', 'PATCH', 'DELETE') do Json(Text, '/echo', Obj(['a', 1])).AssertOk.AssertJsonPath('method', Text).AssertJsonPath('data.a', 1).AssertJsonPath('json', True);
  GetJson('/echo?p=2').AssertJsonPath('data.p', '2'); PostJson('/echo', ['items', ListOf([Obj(['q', 2])])]).AssertJsonPath('data.items.0.q', 2);
  Get(Url.UrlTo('/echo')).AssertJsonPath('method', 'GET').AssertJsonPath('json', False); Get('https://store.example.com/echo').AssertJsonPath('url', 'https://store.example.com/echo');
  Head('/echo').AssertOk.AssertContent(''); Options('/customers').AssertSuccessful.AssertHeader('Allow'); DeleteJson('/empty').AssertNoContent; PostJson('/bug').AssertMethodNotAllowed;
  Call('POST', '/echo', '{"a":2}', ['Content-Type', 'application/json']).AssertJsonPath('data.a', 2);
end;
procedure TGoodHttp.TestHeadersTokenAndCookie;
begin
  WithHeaders(['X-Test', 'one']).WithToken('abc').GetJson('/echo').AssertJsonPath('x', 'one').AssertJsonPath('token', 'abc');
  GetJson('/echo', ['X-Test', 'two']).AssertJsonPath('x', 'two'); WithoutToken.WithoutHeader('x-test').GetJson('/echo').AssertJsonPath('x', '').AssertJsonPath('auth', '');
  WithBasicAuth('anna', 'password').GetJson('/echo').AssertJsonPath('auth', 'Basic YW5uYTpwYXNzd29yZA=='); WithCookie('other', '1').WithCookie('color', 'light blue;').GetJson('/echo').AssertJsonPath('color', 'light blue;');
  Get('/cookie').AssertCookie('color', 'light blue').AssertCookieMissing('nothing').AssertHeaderMissing('X-Nothing').AssertHeaderContains('Content-Type', 'json');
end;
procedure TGoodHttp.TestFormAndFiles;
begin
  Post('/echo', ['name', 'Anna & Beth', 'tags', ListOf(['a', 'b']), 'ok', True]).AssertJsonPath('data.name', 'Anna & Beth').AssertJsonPath('data.tags.1', 'b').AssertJsonPath('data.ok', '1');
  Post('/photo', ['title', 'Eu', 'tags', ListOf(['x']), 'photo', UploadedFile.Fake.Image('eu "a".png', 60, 60).Size(20), 'doc', UploadedFile.Fake.Create('a.pdf', 5)])
    .AssertOk.AssertJson(['mime', 'image/png', 'bytes', 20480, 'title', 'Eu', 'tags', ListOf(['x'])]);
  Post('/photo', ['photo', UploadedFile.Fake.Image('p.jpg', 10, 10)]).AssertJsonValidationErrors(['photo']); Post('/photo', ['photo', UploadedFile.Fake.Image('p.gif', 70, 70)]).AssertOk;
  Post('/photo', ['photo', UploadedFile.Fake.Image('p.bmp', 70, 70)]).AssertOk; Post('/photo', ['photo', UploadedFile.Fake.Image('p.jpg', 70, 70), 'doc', UploadedFile.Fake.Create('x.txt', 1)]).AssertJsonValidationErrors(['doc']).AssertJsonMissingValidationErrors(['photo']);
end;
procedure TGoodHttp.TestRedirects;
begin
  Get('/go').AssertRedirect('/echo?got=1').AssertStatus(302); FollowingRedirects.Get('/go').AssertOk.AssertJsonPath('data.got', '1'); Get('/go').AssertRedirect;
end;
procedure TGoodHttp.TestDownloadEStream;
begin
  Get('/low').AssertOk.AssertDownload('résumé.txt').AssertContent('line').AssertNotStreamed; Get('/flow').AssertDownload('a.csv').AssertStreamed.AssertContent('pieces').AssertSee('piec').AssertDontSee('xyz');
end;
procedure TGoodHttp.TestUserAndMiddleware;
begin
  GetJson('/private').AssertUnauthorized; ActingAs(TCustomer.Create).GetJson('/private').AssertOk.AssertJsonPath('user', True).AssertHeader('X-Stamp', 'yes');
  ActingAsGuest.GetJson('/private').AssertUnauthorized; WithoutMiddleware([TLatch]).GetJson('/private').AssertOk.AssertHeader('X-Stamp'); WithoutMiddleware.GetJson('/private').AssertOk.AssertHeaderMissing('X-Stamp');
  WithMiddleware.GetJson('/private').AssertUnauthorized;
end;
procedure TGoodHttp.TestErrorsBecomeResponses;
begin GetJson('/bug').AssertServerError.AssertInternalServerError; AssertEquals('EInvalidOrder', Get('/bug').Error.ClassName); AssertEquals('', Get('/echo').Error.ClassName); end;
procedure TGoodHttp.AskBug; begin Get('/bug'); end;
procedure TGoodHttp.TestWithoutErrorHandling;
begin
  WithoutExceptionHandling; AssertThrows(EInvalidOrder, AskBug, 'without items'); WithoutExceptionHandling([EInvalidOrder]).Get('/bug').AssertServerError; WithExceptionHandling.Get('/bug').AssertServerError;
  WithoutExceptionHandling; ExpectException(EInvalidOrder); Get('/bug');
end;
procedure TGoodHttp.TestJson;
begin
  GetJson('/list').AssertJsonCount(2).AssertJsonIsArray.AssertJsonIsObject('0').AssertJsonStructure(['*.{id,name}', '0.invoice']).AssertJsonFragment(['name', 'Beth']).AssertJsonMissing(['name', 'Carl'])
    .AssertJsonMissingPath('0.password').AssertJsonMissingPath('*.password').AssertJsonPath('*.id', ListOf([1, 2])).AssertJsonPaths(['0.invoice', 1.5, '1.invoice', TObject(nil)]).AssertExactJson(ListOf([Obj(['name', 'Anna', 'id', 1, 'invoice', 1.5]), Obj(['id', 2, 'name', 'Beth', 'invoice', TObject(nil)])]));
  AssertEquals(2, GetJson('/list').Json('1.id')); AssertEquals('Anna', GetJson('/list').JsonStr('0.name')); AssertEquals(1, GetJson('/list').JsonInt('0.id'));
end;
procedure TGoodHttp.Person(AJson: TAssertableJson); begin AJson.Where('id', 1).WhereType('name', 'string').WhereNot('name', 'Beth').WhereType('invoice', 'double').Missing('password'); end;
procedure TGoodHttp.Item(AJson: TAssertableJson); begin AJson.HasAll(['id', 'name']).WhereType('invoice', ['double', 'null']); end;
procedure TGoodHttp.ItemWithList(AJson: TAssertableJson); begin Item(AJson); AJson.Has('list', 2); end;
procedure TGoodHttp.Datum(AJson: TAssertableJson); begin AJson.Has('items', 2, ItemWithList).WhereContains('items.0.list', 3).HasAny(['x', 'items']).Etc; end;
procedure TGoodHttp.TestFluentJson;
begin
  GetJson('/list').AssertJson(List2);
  PostJson('/echo', ['items', ListOf([Obj(['id', 1, 'name', 'A', 'invoice', 1.5, 'list', ListOf([2, 3])]), Obj(['id', 2, 'name', 'B', 'invoice', TObject(nil)])])]).AssertJson(Body);
end;
procedure TGoodHttp.List2(AJson: TAssertableJson); begin AJson.Has(2).First(Person).Each(Item); end;
procedure TGoodHttp.Body(AJson: TAssertableJson); begin AJson.Has('data', Datum).Count('data.items', 2).Etc; end;
procedure TGoodHttp.TestValidation;
begin
  PostJson('/photo').AssertUnprocessable.AssertUnprocessableEntity.AssertInvalid(['photo']).AssertJsonValidationErrorFor('photo', 'requir'); Get('/echo').AssertValid;
end;

{ ---- database ---- }
function TGoodDatabase.Traits: TTestTraits; begin Result := [RefreshDatabase]; end;
procedure TGoodDatabase.TestAOneCreatesThroughApi;
var Before: Integer;
begin
  Before := Commits;
  PostJson('/customers', ['name', 'Anna', 'balance', 5]).AssertCreated.AssertJsonPath('name', 'Anna'); AssertEquals(Before + 1, Commits, 'AfterCommit runs as in production');
  AssertDatabaseHas('t_customers', ['name', 'Anna', 'balance', 5, 'deleted_at', nil]); PostJson('/customers', ['name', 'Anna']).AssertJsonValidationErrors(['name']);
  GetJson('/customers').AssertJsonCount(1, 'data'); AssertEquals(0, Db.TransactionLevel, 'the app does not see the test transaction');
end;
procedure TGoodDatabase.TestATwoStartsEmpty; begin AssertDatabaseEmpty('t_customers'); AssertDatabaseEmpty(TCustomer); end;
procedure TGoodDatabase.TestForgottenTransactionVanishes; begin PostJson('/forget').AssertOk; AssertDatabaseMissing(TCustomer, ['name', 'Ghost']); end;
procedure TGoodDatabase.TestRollbackDoApp; begin TCustomerFactory.New.Create; PostJson('/rollBack').AssertNoContent; AssertDatabaseCount('t_customers', 1); end;
procedure TGoodDatabase.TestCommitWithoutTransactionFails;
begin AssertThrows(EDb, Db.Commit, 'Commit without BeginTransaction'); AssertThrows(EDb, Db.RollBack, 'RollBack without'); TCustomer.New(['name', 'X']); end;
procedure TGoodDatabase.TestDeadlockAndNestedTransaction;
begin
  Db.BeginTransaction; AssertEquals(1, Db.TransactionLevel); TCustomer.New(['name', 'A']); Db.BeginTransaction; TCustomer.New(['name', 'B']); Db.RollBack; Db.Commit;
  AssertDatabaseHas(TCustomer, ['name', 'A']); AssertDatabaseMissing(TCustomer, ['name', 'B']);
end;
procedure TGoodDatabase.TestDatabaseAssertions;
var Customer: TCustomer;
begin
  Customer := TCustomerFactory.New.Create(['name', 'Zed']); Db.Execute('update t_customers set extra = ?', ['{"color":"blue"}']);
  AssertDatabaseHas(TCustomer, ['name', 'Zed', 'balance', 10.5, 'active', True, 'extra->color', 'blue']); AssertDatabaseCount(TCustomer, 1); AssertModelExists(Customer); Customer.ForceDelete; AssertModelMissing(Customer);
end;
procedure TGoodDatabase.TestSoftDelete;
var Customer: TCustomer;
begin
  Customer := TCustomerFactory.New.Create; AssertNotSoftDeleted(Customer); AssertNotSoftDeleted('t_customers', ['id', Customer.Id]); Customer.Delete; AssertSoftDeleted(Customer); AssertSoftDeleted('t_customers', ['id', Customer.Id]); AssertModelExists(Customer);
end;
procedure TGoodDatabase.TestCountsQueries; begin ExpectsDatabaseQueryCount(2); TCustomer.Count; TCustomer.Count; end;
procedure TGoodDatabase.TestSeed; begin Seed(TCustomerSeeder); AssertDatabaseHas(TCustomer, ['name', 'Seed']); end;
procedure TGoodDatabase.TestBDdlCommitsTransaction;
begin TCustomer.New(['name', 'Stays']); Db.Statement('create table t_leftover (id int)'); AssertTrue(Schema.HasTable('t_leftover')); end;
procedure TGoodDatabase.TestBCleanAgainAfterDdl; begin AssertDatabaseEmpty('t_customers'); AssertFalse(Schema.HasTable('t_leftover')); end;
function TGoodSeeded.Traits: TTestTraits; begin Result := [RefreshDatabase]; end;
function TGoodSeeded.Seeder: TSeederClass; begin Result := TCustomerSeeder; end;
procedure TGoodSeeded.TestComesSeeded; begin AssertDatabaseHas(TCustomer, ['name', 'Seed']); TCustomer.New(['name', 'More']); end;
procedure TGoodSeeded.TestContinuesWithOnlyOne; begin AssertDatabaseCount(TCustomer, 1); end;
function TGoodTruncate.Traits: TTestTraits; begin Result := [DatabaseTruncation]; end;
function TGoodTruncate.Seeder: TSeederClass; begin Result := TOtherSeeder; end;
procedure TGoodTruncate.TestReallySaves; begin AssertDatabaseCount(TCustomer, 1); TCustomer.New(['name', 'Saved']); AssertEquals(0, Db.TransactionLevel); end;
procedure TGoodTruncate.TestEmptiedAndSeeded; begin AssertDatabaseCount(TCustomer, 1); AssertDatabaseHas(TCustomer, ['name', 'Other']); end;
function TGoodMigrate.Traits: TTestTraits; begin Result := [DatabaseMigrations]; end;
procedure TGoodMigrate.TestOne; begin AssertDatabaseEmpty(TCustomer); TCustomer.New(['name', 'One']); end;
procedure TGoodMigrate.TestTwo; begin AssertDatabaseEmpty(TCustomer); TCustomer.New(['name', 'One']); end;

{ ---- state ---- }
procedure TGoodState.TestADirtiesEverything;
begin
  Config.Put('app.name_x', 'dirty'); Config.Put('app.name', 'dirty'); Cache.Put('k', 1); Get('/limited').AssertNoContent; Get('/limited').AssertTooManyRequests;
  Mail.Fake; Mail.ToAddress('a@x.com').Send(TMsg.Create); Mail.AssertSent(TMsg); Http.Fake('*', '{"ok":1}'); AssertEquals(1, Http.Get('http://x.invalid/').Json.Get('ok')); Http.AssertSentCount(1);
  Storage.Fake.Put('a.txt', 'x'); Storage.AssertExists('a.txt'); Storage.Fake; Storage.AssertMissing('a.txt');
  FreezeTime; Lang.SetLocale('pt_BR'); Exceptions.Debug := not Exceptions.Debug; UnguardModels(True); WithoutMiddleware; WithoutExceptionHandling; Db.BeginTransaction;
  App.Make<TCounter>.Number := 50; PostJson('/buy').AssertJsonPath('uses_count', 51);
  Mail.Unfake; Mail.AddMailer('cashier', DefaultMailConfig('array')); Mail.SetDefault('cashier'); Mail.ToAddress('a@x.com').Send(TMsg.Create); AssertEquals(1, Mail.Sent);
end;
procedure TGoodState.TestBEverythingCameBack;
begin
  AssertEquals(0, Mail.Sent);
  AssertFalse(Config.Has('app.name_x')); AssertEquals('Test', Config('app.name')); AssertFalse(Cache.Has('k')); Get('/limited').AssertNoContent; AssertFalse(Carbon.HasTestNow); AssertEquals('en', Lang.Locale);
  AssertFalse(Exceptions.Debug); AssertEquals('local', Storage.Name); AssertStringNotContainsString('fake', Storage.Path('x')); AssertEquals(0, Http.RecordedCount); AssertEquals(0, Db.TransactionLevel); AssertFalse(Db.Reserved);
  GetJson('/private').AssertUnauthorized; Get('/bug').AssertServerError; PostJson('/buy').AssertJsonPath('uses_count', 1).AssertJsonPath('payment', 'real');
end;
procedure TGoodState.TestMockWithSpy;
var FakePayment: TFakePayment;
begin
  FakePayment := Mock<TFakePayment>(IPayment); FakePayment.AssertNothingCalled; PostJson('/buy', ['value', 12.5]).AssertJsonPath('payment', 'fake'); FakePayment.Response := 'other'; PostJson('/buy', ['value', 1]).AssertJsonPath('payment', 'other');
  FakePayment.AssertCalled('Charge', 2); FakePayment.AssertCalledWith('Charge', [12.5]); FakePayment.AssertNotCalled('Refund');
end;
procedure TGoodState.TestMockIsGone; begin PostJson('/buy').AssertJsonPath('payment', 'real'); end;
procedure TGoodState.TestTime;
var Moment: Carbon;
begin
  FreezeSecond; Moment := Carbon.Now; Travel(5).Days; AssertEquals(5, Moment.DiffInDays(Carbon.Now)); Travel(-5).Days; AssertEquals(Moment, Carbon.Now); TravelTo(Carbon.Parse('2030-01-02 03:04:05')); AssertEquals(2030, Carbon.Now.Year);
  AssertEquals('2030-01-02 03:04:05', FormatDateTime('yyyy-mm-dd hh:nn:ss', AppNow())); TravelBack; AssertFalse(Carbon.HasTestNow);
end;
procedure TGoodState.TestNewRecordVanishes;
begin AssertFalse(App.Bound(TNew)); Mock<TNewFake>(TNew); AssertInstanceOf(TNewFake, App.Make<TNew>); end;
procedure TGoodState.TestNewRecordVanished; begin AssertEquals('TNew', App.Make<TNew>.ClassName); end;

{ ---- bindings ---- }
var Hook, After: string;
procedure Authenticate(User: TAuthenticatable; const Guard: string); begin Hook := Hook + Guard + BoolToStr(User <> nil, '+', '-') + ' '; end;
procedure Clear(Test: TTestCase); begin After := Test.ClassName; end;
function TGoodBinding.Traits: TTestTraits; begin Result := [RefreshDatabase]; end;
function TGoodBinding.ConnectionsToTransact: TStringArray; begin Result := TStringArray.Create('', 'other'); end;
procedure TGoodBinding.TestActingAsHook;
begin
  Hook := ''; ActingAsHook := Authenticate;
  try ActingAs(TCustomer.Create, 'api').GetJson('/private').AssertOk; ActingAsGuest.GetJson('/private').AssertUnauthorized; finally ActingAsHook := nil; end;
  AssertEquals('api+ api+ - - ', Hook);
end;
procedure TGoodBinding.TestFilesInList;
begin Post('/files', ['photos[0]', UploadedFile.Fake.Image('a.png'), 'photos[1]', UploadedFile.Fake.Image('b.png')]).AssertExactJson(['n', 2, 'second', 'b.png']); end;
procedure TGoodBinding.TestASavesOnOtherConnection;
begin Db.Connection('other').Execute('insert into t_customers (name) values (?)', ['Lá']); AssertDatabaseHas('t_customers', ['name', 'Lá'], 'other'); AssertDatabaseEmpty('t_customers'); end;
procedure TGoodBinding.TestBOtherConnectionCameBack; begin AssertDatabaseEmpty('t_customers', 'other'); end;

{ ---- commands ---- }
procedure TGoodCommand.TestQuestions;
begin
  Cli('question').ExpectsQuestion('Your name?', 'Anna').ExpectsChoice('Language?', 'Pascal', ['C', 'Pascal']).ExpectsConfirmation('Continue?', 'yes').ExpectsOutput('Anna uses Pascal').DoesntExpectOutput('Anna uses C')
    .ExpectsOutputToContain('uses').ExpectsTable(['ID', 'Name'], ['1', 'Anna', '2', 'Beth']).AssertExitCode(0);
  Cli('question').ExpectsQuestion('Your name?', 'Anna').ExpectsQuestion('Language?', 'C').ExpectsConfirmation('Continue?').AssertFailed.ExpectsOutput('Stopped');
end;
procedure TGoodCommand.TestOutputAndCode;
begin Cli('question', ['--silent']).DoesntExpectOutput.AssertSuccessful; Cli('question --silent --code=7').AssertExitCode(7).AssertNotExitCode(0); AssertEquals(1, Cli('no:exists').Run); end;

{ ---- bad ones ---- }
procedure TBadGeneral.TestEqual; begin AssertEquals(10, 11); end;
procedure TBadGeneral.TestCustomMessage; begin AssertTrue(False, 'the customer should be active'); end;
procedure TBadGeneral.TestStrayException; begin raise EInvalidOrder.Create('blew up in the test'); end;
procedure TBadGeneral.TestDidNotGenerate; begin ExpectException(EInvalidOrder); AssertTrue(True); end;
procedure TBadGeneral.TestWrongMessage; begin ExpectException(EInvalidOrder); ExpectExceptionMessage('other thing'); raise EInvalidOrder.Create('this'); end;
procedure TBadGeneral.TestLeaks; var Address: Pointer; begin GetMem(Address, 1000); SetLength(Leak, Length(Leak) + 1); Leak[High(Leak)] := Address; AssertTrue(True); end;
procedure TBadGeneral.TestForgottenCommand; begin Cli('question'); AssertTrue(True); end;
procedure TBadGeneral.TestUnexpectedQuestion; begin Cli('question').ExpectsQuestion('Your name?', 'Anna').AssertExitCode(0); end;
procedure TBadGeneral.TestWrongOutput; begin Cli('question --silent').ExpectsOutput('something').AssertExitCode(0); end;
procedure TBadGeneral.TestSpy; begin Mock<TFakePayment>(IPayment).AssertCalled('Charge'); end;
procedure TBadFinish.TearDown; begin inherited TearDown; raise EInvalidOrder.Create('at the end'); end;
procedure TBadFinish.TestFailureInTearDown; begin AssertTrue(True); end;
procedure TBadStart.SetUp; begin inherited SetUp; raise EInvalidOrder.Create('at the start'); end;
procedure TBadStart.TestFailureInSetUp; begin AssertTrue(True); end;
procedure TBadHttp.TestStatus; begin GetJson('/echo').AssertCreated; end;
procedure TBadHttp.TestStatusWithException; begin GetJson('/bug').AssertOk; end;
procedure TBadHttp.TestPartialJson; begin GetJson('/list').AssertJson(ListOf([Obj(['name', 'Beth'])])); end;
procedure TBadHttp.TestExactJson; begin PostJson('/buy').AssertExactJson(['payment', 'real']); end;
procedure TBadHttp.TestPath; begin GetJson('/list').AssertJsonPath('0.age', 5); end;
procedure TBadHttp.TestStructure; begin GetJson('/list').AssertJsonStructure(['*.{id,email}']); end;
procedure TBadHttp.TestTypeNumberAndText; begin GetJson('/list').AssertJsonPath('0.id', '1'); end;
procedure TBadHttp.WithoutEtc(AJson: TAssertableJson); begin AJson.Where('payment', 'real'); end;
procedure TBadHttp.TestExtraField; begin PostJson('/buy').AssertJson(WithoutEtc); end;
procedure TBadHttp.WrongType(AJson: TAssertableJson); begin AJson.WhereType('uses_count', 'string|null').Etc; end;
procedure TBadHttp.TestFluentType; begin PostJson('/buy').AssertJson(WrongType); end;
procedure TBadHttp.TestHeader; begin Get('/cookie').AssertHeader('Content-Type', 'text/html'); end;
procedure TBadHttp.TestNotJson; begin Get('/low').AssertJsonPath('a', 1); end;
procedure TBadHttp.TestNoValidationError; begin PostJson('/photo').AssertJsonValidationErrors(['title']); end;
procedure TBadHttp.TestRedirectLoop; begin FollowingRedirects.Get('/loop'); end;
function TBadDatabase.Traits: TTestTraits; begin Result := [RefreshDatabase]; end;
procedure TBadDatabase.TestMissingRow; begin TCustomer.New(['name', 'Anna', 'balance', 3]); AssertDatabaseHas(TCustomer, ['name', 'Anna', 'balance', 4]); end;
procedure TBadDatabase.TestEmptyTable; begin AssertDatabaseHas('t_customers', ['name', 'Anna']); end;
procedure TBadDatabase.TestCount; begin AssertDatabaseCount(TCustomer, 3); end;
procedure TBadDatabase.TestQueries; begin ExpectsDatabaseQueryCount(1); TCustomer.Count; TCustomer.Count; end;
procedure TBadDatabase.TestDatabaseException; begin Db.Select('select * from does_not_exist'); end;
procedure TBadDd.TestStop; begin Get('/echo').DD; end;
procedure TBadDd.TestDoesNotRun; begin AssertTrue(True); end;

{ ================= checks ================= }
var
  Failures: Integer = 0;
  Output: string;

procedure Check(const Name: string; Right: Boolean; const Extra: string = '');
begin
  if Right then WriteLn('ok    ', Name) else begin WriteLn('FAILURE ', Name, '  ', Extra); Inc(Failures); end;
end;

function Run(const Filter: string; Leaks: Boolean = False; Stop: Boolean = False): Integer;
var Options: TRunOptions; Target: TConsoleOutput;
begin
  Options := Default(TRunOptions); Options.Filter := Filter; Options.Leaks := Leaks; Options.StopOnFailure := Stop;
  Target := TConsoleOutput.Create(True);
  try Result := RunTests(Options, Target); Output := Target.Text; finally Target.Free; end;
end;

{ the test fails and the message has every part }
procedure Failure(const Method: string; const Snippets: array of string);
var I, Cod: Integer; Right: Boolean;
begin
  Cod := Run('Bad[A-Za-z]*::' + Method + '$');
  Right := (Cod = 1) and (Pos('⨯', Output) > 0) and (Pos('1 failed (', Output) > 0);
  for I := 0 to High(Snippets) do if Pos(Snippets[I], Output) = 0 then begin Right := False; WriteLn('   missing: ', Snippets[I]); end;
  Check(Method + ' fails with the right message', Right, Output);
end;

procedure Good(const CharClass, Summary: string; Leaks: Boolean = True);
var Cod: Integer;
begin Cod := Run('\\' + CharClass + '::', Leaks); Check(CharClass + ': ' + Summary, (Cod = 0) and (Pos(Summary + ' (', Output) > 0), Output); end;

procedure Lock;
begin
  Check('guard: APP_ENV', DatabaseProblem('local', 'x_test', 'h', '', 'h', 'local') <> '');
  Check('guard: name without test', DatabaseProblem('testing', 'production', 'h', '', 'h', 'local') <> '');
  Check('guard: same database as .env', DatabaseProblem('testing', 'x_test', 'h', 'x_test', 'h', 'local') <> '');
  Check('guard: allows', (DatabaseProblem('testing', 'x_test', 'h', 'x', 'h', 'local') = '') and (DatabaseProblem('testing', 'x_test', 'h', 'x_test', 'other', 'local') = '') and (DatabaseProblem('testing', 'x_test', 'h', 'x_test', 'h', 'testing') = ''));
end;

procedure Connections;
var Database: TDatabase; Settings: TDbConfig; Caught: string;
begin
  Settings := Db.Config; Settings.Database := 'production'; Database := TDatabase.Create; Caught := '';
  try Database.Configure(Settings); try Database.Execute('select 1'); except on E: ETestDatabase do Caught := E.Message; end; finally Database.Free; end;
  Check('a connection to a non-test database does not even open', Pos('"production" rejected', Caught) > 0, Caught);
  Check('no connection stuck', (Db.Stats.Open = Db.Stats.Idle) and not Db.Reserved);
end;

var
  Lines: TStringList;
  Cod, I: Integer;
begin
  Lines := TStringList.Create; Lines.LineBreak := ''; Lines.Add('line'); Lines.SaveToFile(ParamStr(0) + '.txt'); Lines.Free;
  Config.Put('app.env', 'testing'); Config.Put('app.name', 'Test'); Config.Put('app.locale', 'en'); Config.Put('app.url', 'http://localhost');
  Db.ConfigureFromEnv;
  RegisterMigration('2026_01_01_000000_create_t_customers_table', TCreateCustomers); RegisterSeeder(TCustomerSeeder); RegisterSeeder(TOtherSeeder);
  App.Bind(IPayment, TRealPayment); App.Singleton(TCounter);
  Cli.Add(TQuestion);
  App.WithRouting(nil, nil, '/up', 'api', Routes).WithMiddleware(Mw);
  RegisterTests([TGoodAssertions, TGoodSequence, TGoodHttp, TGoodDatabase, TGoodSeeded, TGoodTruncate, TGoodRollback, TGoodMigrate, TGoodState, TGoodCommand, TGoodBinding]);
  AfterEachTest(Clear); Db.AddConnection('other', Db.Config);
  RegisterTests([TBadGeneral, TBadFinish, TBadStart, TBadHttp, TBadDatabase, TBadDd]);

  Check('readable names', (ReadableName('TestShowsError404') = 'shows error 404') and (ReadableName('Test_creates_customer') = 'creates customer') and (ReadableName('TestReadsBadJSON') = 'reads bad json'));
  Check('discovers in order', (Length(TestMethods(TGoodAssertions)) = 8) and (TestMethods(TGoodAssertions)[0] = 'TestEqualValues') and (Length(TestMethods(TGoodRollback)) = 12));
  Lock;
  Good('GoodAssertions', '1 risky, 1 incomplete, 1 skipped, 5 passed');
  Check('  markers', (Pos('- skipped → Windows only', Output) > 0) and (Pos('! without assertion → no assertions', Output) > 0) and (Pos('WARN  Tests\GoodAssertions', Output) > 0), Output);
  Good('GoodSequence', '1 passed', False); Check('  SetUp, test, TearDown', Orders = 'setup test teardown', Orders);
  Good('GoodHttp', '11 passed');
  Good('GoodDatabase', '12 passed'); Good('GoodSeeded', '2 passed'); Good('GoodTruncate', '2 passed'); Good('GoodRollback', '12 passed', False); Good('GoodMigrate', '2 passed', False);
  Good('GoodState', '7 passed'); Good('GoodCommand', '2 passed'); Good('GoodBinding', '4 passed'); Check('AfterEachTest', After = 'TGoodBinding', After);
  Connections;

  Failure('TestEqual', ['-10', '+11', 'FAILED  Tests\BadGeneral > equal', 'test_testing.pas:']); Failure('TestCustomMessage', ['the customer should be active', 'Expected true']);
  Failure('TestStrayException', ['EInvalidOrder', 'blew up in the test', '➜']); Failure('TestDidNotGenerate', ['Expected the exception EInvalidOrder, but none']); Failure('TestWrongMessage', ['does not contain "other thing": this']);
  Failure('TestForgottenCommand', ['was not run']); Failure('TestUnexpectedQuestion', ['unexpected question: "Language?"']); Failure('TestWrongOutput', ['does not have the line "something"', '(nothing)']); Failure('TestSpy', ['TFakePayment.Charge was not called']);
  Failure('TestFailureInTearDown', ['at the end']); Failure('TestFailureInSetUp', ['at the start']);
  Failure('TestStatus', ['Expected status 201, received 200.', 'GET /echo responded 200', '"method": "GET"']); Failure('TestStatusWithException', ['Exception during the request: EInvalidOrder: order without items', 'at ']);
  Failure('TestPartialJson', ['-        "name": "Beth"', '+        "name": "Anna"']); Failure('TestExactJson', ['+    "uses_count": 1']); Failure('TestPath', ['Missing "0.age"']); Failure('TestStructure', ['Missing "0.email"']);
  Failure('TestTypeNumberAndText', ['-"1"', '+1']); Failure('TestExtraField', ['Unexpected fields in "(root)": uses_count']); Failure('TestFluentType', ['"uses_count" should be string|null, but is integer']);
  Failure('TestHeader', ['-text/html', '+application/json']); Failure('TestNotJson', ['is not valid JSON']); Failure('TestNoValidationError', ['No validation error for "title"', '"photo"']); Failure('TestRedirectLoop', ['Too many redirects']);
  Failure('TestMissingRow', ['does not have a row with', 'Similar (1)', '3.00']); Failure('TestEmptyTable', ['The table is empty']); Failure('TestCount', ['should have 3 row(s), but has 0']); Failure('TestQueries', ['Expected 1 database query(ies), ran 2']);
  Failure('TestDatabaseException', ['does_not_exist', 'EDb']);
  Cod := Run('Bad[A-Za-z]*::TestLeaks$', True); Check('leak is reported', (Cod = 1) and (Pos('leaks 1', Output) > 0) and (Pos('bytes on each run', Output) > 0), Output);
  for I := 0 to High(Leak) do FreeMem(Leak[I]); Leak := nil;
  Cod := Run('BadDd'); Check('DD stops the run', (Cod = 1) and (Pos('does not run', Output) = 0) and (Pos('DD: tests interrupted', Output) > 0), Output);
  Cod := Run('BadGeneral', False, True); Check('stop-on-failure', (Cod = 1) and (Pos('1 failed (', Output) > 0), Output);
  Cod := Run('none_of_that'); Check('no tests = 1', (Cod = 1) and (Pos('No tests found', Output) > 0), Output);
  Check('after everything, without a transaction', (Db.TransactionLevel = 0) and not Db.Reserved and (CurrentScope = nil));
  DeleteFile(ParamStr(0) + '.txt');
  App.Shutdown;
  WriteLn(Failures, ' failure(s)');
  if Failures > 0 then ExitCode := 1;
end.
