{ Examples from docs/en/testing.md. Needs a test MySQL in DB_* (name containing "test"); its tables are DELETED.
  In a project, each class goes in a unit in tests/ and ./clermont test builds the program. }
program ExampleTesting;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring,{$endif}
  SysUtils, Clermont.Json, Clermont.Config, Clermont.Container, Clermont.Http, Clermont.Routing, Clermont.App, Clermont.Console, Clermont.Support, Clermont.Migration, Clermont.Orm,
  Clermont.Factory, Clermont.Db, Clermont.Database, Clermont.Mail, Clermont.HttpClient, Clermont.Storage, Clermont.Testing, Clermont.Testing.Runner;

type
  TCustomer = class;
  TCustomer = class(TModel<TCustomer>)
  private
    FId: Int64;
    FName: string;
  protected
    class procedure Configure(M: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
  end;
  TCustomerFactory = class(TFactory<TCustomer>)
  public
    procedure Definition(M: TCustomer); override;
  end;
  TCreateCustomers = class(TMigration)
  public
    procedure Up; override;
  end;
  IPayment = interface
    ['{6E0D6A0E-3C55-4C8E-8B0B-0C1D2E3F4A5B}']
    function Charge(Value: Currency): Boolean;
  end;
  TRealPayment = class(TService, IPayment)
  public
    function Charge(Value: Currency): Boolean;
  end;
  TPayController = class(TController)
  private
    FPayment: IPayment;
  public
    function Invoke(R: TRequest): TObject; override;
  published
    property Payment: IPayment read FPayment write FPayment;
  end;

  { ---- the test ---- }
  TFakePayment = class(TSpy, IPayment)
  public
    function Charge(Value: Currency): Boolean;
  end;

  TCustomerTest = class(TTestCase)
  private
    procedure OneCustomer(Json: TAssertableJson);
    procedure ListBody(Json: TAssertableJson);
  public
    function Traits: TTestTraits; override;
  published
    procedure TestCreatesCustomer;
    procedure TestNameIsRequired;
    procedure TestList;
    procedure TestUploadsPhoto;
    procedure TestChargesOnce;
    procedure TestQuestion;
    procedure TestDueDate;
  end;

class procedure TCustomer.Configure(M: TModelInfo);
begin
  M.Table('customers');
  M.Fillable(['name']);
end;

procedure TCustomerFactory.Definition(M: TCustomer);
begin
  M.Name := Faker.Name;
end;

procedure TCreateCustomers.Up;
var
  T: TBlueprint;
begin
  T := Schema.Create('customers');
  T.Id;
  T.Str('name');
end;

function TRealPayment.Charge(Value: Currency): Boolean;
begin
  Result := False;
end;

function TPayController.Invoke(R: TRequest): TObject;
begin
  Result := Obj(['paid', Payment.Charge(R.Money('value'))]);
end;

function List(R: TRequest): TObject;
begin
  Result := Obj(['data', TCustomer.OrderBy('id').Get]);
end;

function Create(R: TRequest): TObject;
begin
  Result := TCustomer.New(R.Validate(['name', 'required|string|max:80']));
end;

function Photo(R: TRequest): TObject;
begin
  R.Validate(['photo', 'required|image|max:2048']);
  Storage.PutFileAs('photos', R.GetFile('photo'), 'eu.png');
  Result := nil;
end;

procedure Routes;
begin
  Route.Get('/customers', List);
  Route.Post('/customers', Create);
  Route.Post('/photo', Photo);
  Route.Post('/pay', TPayController);
end;

procedure Greeting(Command: TCommand);
begin
  Command.Line('Hi, ' + Command.Ask('Your name?'));
end;

{ ---- the tests ---- }

function TFakePayment.Charge(Value: Currency): Boolean;
begin
  Called('Charge', [Value]);
  Result := True;
end;

function TCustomerTest.Traits: TTestTraits;
begin
  Result := [RefreshDatabase];
end;

procedure TCustomerTest.TestCreatesCustomer;
begin
  PostJson('/api/customers', ['name', 'Anna'])
    .AssertCreated
    .AssertJsonPath('name', 'Anna')
    .AssertJsonMissingPath('password');
  AssertDatabaseHas('customers', ['name', 'Anna']);
end;

procedure TCustomerTest.TestNameIsRequired;
begin
  PostJson('/api/customers').AssertUnprocessable.AssertJsonValidationErrors(['name']);
  AssertDatabaseEmpty(TCustomer);
end;

procedure TCustomerTest.OneCustomer(Json: TAssertableJson);
begin
  Json.WhereType('id', 'integer').Has('name').Missing('password');   { without Etc: any other field fails the test }
end;

procedure TCustomerTest.ListBody(Json: TAssertableJson);
begin
  Json.Has('data', 3, OneCustomer);   { 3 items, and OneCustomer checks the first }
end;

procedure TCustomerTest.TestList;
begin
  TCustomerFactory.New.Count(3).Create;
  GetJson('/api/customers')
    .AssertOk
    .AssertJsonCount(3, 'data')
    .AssertJsonStructure(['data.*.{id,name}']);
  GetJson('/api/customers?page=1').AssertJson(ListBody);
end;

procedure TCustomerTest.TestUploadsPhoto;
begin
  Storage.Fake;
  Post('/api/photo', ['photo', UploadedFile.Fake.Image('eu.png', 100, 100).Size(500)]).AssertNoContent;
  Storage.AssertExists('photos/eu.png');
end;

procedure TCustomerTest.TestChargesOnce;
var
  Stub: TFakePayment;
begin
  Stub := Mock<TFakePayment>(IPayment);
  PostJson('/api/pay', ['value', 12.5]).AssertJson(['paid', True]);
  Stub.AssertCalled('Charge', 1);
  Stub.AssertCalledWith('Charge', [12.5]);
end;

procedure TCustomerTest.TestQuestion;
begin
  Cli('greeting')
    .ExpectsQuestion('Your name?', 'Anna')
    .ExpectsOutput('Hi, Anna')
    .AssertExitCode(0);
end;

procedure TCustomerTest.TestDueDate;
var
  Due: Carbon;
begin
  FreezeSecond;
  Due := Carbon.Now.AddDays(3);
  Travel(4).Days;
  AssertTrue(Due.IsPast);
  GetJson('/up').AssertJson(['status', 'up']);
end;

begin
  Config.Put('app.env', 'testing');
  Db.ConfigureFromEnv;
  App.Bind(IPayment, TRealPayment);
  RegisterMigration('2026_01_01_000000_create_customers_table', TCreateCustomers);
  Cli.Command('greeting', Greeting);
  RegisterTest(TCustomerTest);
  App.WithRouting(Routes).Run;   { ./ExampleTesting test }
end.
