unit CustomerController;

{$mode delphi}{$H+}

interface

uses
  Clermont.Http, Clermont.Routing, Customer, StoreCustomerRequest, UpdateCustomerRequest;

type
  TCustomerController = class(TApiController<TCustomer, TStoreCustomerRequest, TUpdateCustomerRequest>)
  public
    function Index(Request: TRequest): TObject; override;
    function Store(Request: TStoreCustomerRequest): TObject; override;
    function Show(Customer: TCustomer): TObject; override;
    function Update(Request: TUpdateCustomerRequest; Customer: TCustomer): TObject; override;
    function Delete(Customer: TCustomer): TObject; override;
  end;

implementation

uses
  Clermont.Orm, CustomerResource;

function TCustomerController.Index(Request: TRequest): TObject;
var
  Query: TQuery<TCustomer>;
begin
  Query := TCustomer.OrderBy('name').OrderBy('id');
  if Request.Filled('search') then Query.WhereLike('name', '%' + Request.Query('search') + '%');
  if Request.Filled('uf') then Query.Where('uf', Request.Query('uf'));
  Result := TCustomerResource.Collection(Query.Paginate.WithQueryString);
end;

function TCustomerController.Store(Request: TStoreCustomerRequest): TObject;
begin
  Result := TCustomerResource.Make(TCustomer.New(Request.Validated));   { 201 }
end;

function TCustomerController.Show(Customer: TCustomer): TObject;
begin
  Result := TCustomerResource.Make(Customer);
end;

function TCustomerController.Update(Request: TUpdateCustomerRequest; Customer: TCustomer): TObject;
begin
  Customer.Update(Request.Validated);
  Result := TCustomerResource.Make(Customer);
end;

function TCustomerController.Delete(Customer: TCustomer): TObject;
begin
  Customer.Delete;   { soft delete }
  Result := nil;    { 204 }
end;

end.
