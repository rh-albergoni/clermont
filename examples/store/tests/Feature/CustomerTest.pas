unit CustomerTest;

{$mode delphi}{$H+}

interface

uses
  Clermont.Testing, TestCase;

type
  TCustomerTest = class(TTestCase)
  published
    procedure TestCreatesWithUnmaskedDocument;
    procedure TestLocalizedMessages;
    procedure TestFindsByName;
    procedure TestDuplicateEmailOnlyFailsForAnotherCustomer;
    procedure TestOnlyAdministratorDeletes;
  end;

implementation

uses
  SysUtils, Clermont.Json, Customer, CustomerFactory;

procedure TCustomerTest.TestCreatesWithUnmaskedDocument;
var
  ReadBack: TCustomer;
begin
  AsSeller;
  PostJson('/api/customers', ['name', 'John Action', 'email', 'john@example.com', 'document', '529.982.247-25', 'uf', 'SP'])
    .AssertCreated
    .AssertJsonPath('data.document', '52998224725')
    .AssertJsonPath('data.phone', JsonNull);
  AssertDatabaseHas(TCustomer, ['name', 'John Action', 'document', '52998224725']);
  ReadBack := TCustomer.Where('document', '52998224725').FirstOrFail;
  GetJson('/api/customers/' + IntToStr(ReadBack.Id)).AssertOk.AssertJsonPath('data.phone', JsonNull).AssertJsonPath('data.uf', 'SP');
end;

procedure TCustomerTest.TestLocalizedMessages;
begin
  AsSeller;
  PostJson('/api/customers', ['email', 'x', 'document', '111.111.111-11'])
    .AssertUnprocessable
    .AssertJsonPath('errors.name.0', 'name is required.')
    .AssertJsonValidationErrors(['email', 'document']);
end;

procedure TCustomerTest.TestFindsByName;
begin
  AsSeller;
  TCustomerFactory.New.Create(['name', 'Maria Connor']);
  TCustomerFactory.New.Create(['name', 'Peter']);
  GetJson('/api/customers?search=connor').AssertOk.AssertJsonCount(1, 'data').AssertJsonPath('data.0.name', 'Maria Connor');
end;

procedure TCustomerTest.TestDuplicateEmailOnlyFailsForAnotherCustomer;
var
  Anna, Beth: TCustomer;
begin
  AsSeller;
  Anna := TCustomerFactory.New.Create;
  Beth := TCustomerFactory.New.Create;
  PatchJson('/api/customers/' + IntToStr(Anna.Id), ['email', Anna.Email]).AssertOk;
  PatchJson('/api/customers/' + IntToStr(Anna.Id), ['email', Beth.Email]).AssertJsonValidationErrors(['email']);
end;

procedure TCustomerTest.TestOnlyAdministratorDeletes;
var
  Customer: TCustomer;
begin
  Customer := TCustomerFactory.New.Create;
  AsSeller;
  DeleteJson('/api/customers/' + IntToStr(Customer.Id)).AssertForbidden;
  AsAdmin;
  DeleteJson('/api/customers/' + IntToStr(Customer.Id)).AssertNoContent;
  AssertSoftDeleted(Customer);
end;

initialization
  RegisterTest(TCustomerTest);

end.
