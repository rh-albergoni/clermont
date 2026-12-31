{ End to end: route, controller, real model, resource, pagination, hash and encryption.
  Needs a test MySQL in the DB_* variables. DELETES and recreates the a_* tables. }
program test_app_orm;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring,{$endif}
  SysUtils, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Http, Clermont.Routing, Clermont.App, Clermont.Config, Clermont.Hash, Clermont.Encryption,
  Clermont.Db, Clermont.Db.Driver, Clermont.Query, Clermont.Orm, Clermont.Resources, Clermont.Database;

type
  TCustomer = class;
  TOrder = class;

  TCustomer = class(TModel<TCustomer>)
  private
    FId: Int64;
    FName, FEmail, FPassword, FDocument: string;
    FCreatedAt, FUpdatedAt, FDeletedAt: TDateTime;
    FOrders: TCollection<TOrder>;
  protected
    class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Email: string read FEmail write FEmail;
    property Password: string read FPassword write FPassword;
    property Document: string read FDocument write FDocument;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
    property DeletedAt: TDateTime read FDeletedAt write FDeletedAt;
    property Orders: TCollection<TOrder> read FOrders;
  end;

  TOrder = class(TModel<TOrder>)
  private
    FId, FCustomerId: Int64;
    FCode: string;
    FCustomer: TCustomer;
  protected
    class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property CustomerId: Int64 read FCustomerId write FCustomerId;
    property Code: string read FCode write FCode;
    property Customer: TCustomer read FCustomer;
  end;

  TOrderResource = class(TResource<TOrder>)
    function ToArray: TJson; override;
  end;

  TCustomerResource = class(TResource<TCustomer>)
    function ToArray: TJson; override;
  end;

  TCustomerController = class(TController)
  published
    function Index(Request: TRequest): TObject;
    function Show(Customer: TCustomer): TObject;
    function Store(Request: TRequest): TObject;
    function Destroy(Customer: TCustomer): TObject;
    function Order(Customer: TCustomer; Order: TOrder): TObject;
    function Raw(Request: TRequest): TObject;
    function Plan(Request: TRequest): TObject;
  end;

var
  Failures: Integer = 0;
  Reply: TResponse;

procedure Ok(Condition: Boolean; const Name: string; const Extra: string = '');
begin
  if Condition then WriteLn('ok    ', Name) else begin WriteLn('FAILURE ', Name, '  ', Extra); Inc(Failures); end;
end;

class procedure TCustomer.Configure(Model: TModelInfo);
begin
  Model.Table('a_customers');
  Model.Fillable(['name', 'email', 'password', 'document']);
  Model.Hidden(['password', 'deleted_at']);
  Model.Casts(['password', 'hashed', 'document', 'encrypted']);
  Model.SoftDeletes;
end;

class procedure TOrder.Configure(Model: TModelInfo);
begin
  Model.Table('a_orders');
  Model.Unguarded;
  Model.RouteKey('code');
end;

function TOrderResource.ToArray: TJson;
begin
  Result := Obj(['code', Model.Code]);
end;

function TCustomerResource.ToArray: TJson;
begin
  Result := Obj(['id', Model.Id, 'name', Model.Name, 'orders', TOrderResource.Collection(WhenLoaded('orders'))]);
end;

function TCustomerController.Index(Request: TRequest): TObject;
begin
  Result := TCustomerResource.Collection(TCustomer.Include('orders').OrderBy('id').Paginate(2).WithQueryString);
end;
function TCustomerController.Show(Customer: TCustomer): TObject; begin Result := TCustomerResource.Make(Customer.Load('orders')); end;
function TCustomerController.Store(Request: TRequest): TObject;
begin
  Result := TCustomerResource.Make(TCustomer.New(Request.All)).Header('X-New', '1');
end;
function TCustomerController.Destroy(Customer: TCustomer): TObject; begin Customer.Delete; Result := nil; end;
function TCustomerController.Order(Customer: TCustomer; Order: TOrder): TObject; begin Result := Order; end;
function TCustomerController.Raw(Request: TRequest): TObject; begin Result := TCustomer.Select(['id', 'name']).OrderBy('id').Get; end;
function TCustomerController.Plan(Request: TRequest): TObject; begin Result := TOrder.Select(['code']).OrderBy('id').Paginate(1); end;

procedure Routes;
var
  Controller: TCustomerController;
begin
  Controller := Route.Controller<TCustomerController>;
  Route.Get('/customers', Controller.Index);
  Route.Post('/customers', Controller.Store);
  Route.Get<TCustomer>('/customers/{customer}', Controller.Show);
  Route.Delete<TCustomer>('/customers/{customer}', Controller.Destroy);
  Route.Get<TCustomer, TOrder>('/customers/{customer}/orders/{order}', Controller.Order).ScopeBindings;
  Route.Get('/raw', Controller.Raw);
  Route.Get('/plan', Controller.Plan);
end;

procedure Ask(const Method, Url: string; const Body: string = '');
begin
  Reply := App.Handle(Method, Url, Body, ['Host', 'x.com', 'Accept', 'application/json', 'Content-Type', 'application/json']);
end;

procedure CheckStatus(const Name, Method, Url: string; Status: Integer; const Expected: string; const Body: string = '');
begin
  Ask(Method, Url, Body);
  Ok((Reply.Status = Status) and ((Expected = '*') or (Reply.Content = Expected)), Name, IntToStr(Reply.Status) + ' ' + Reply.Content);
end;

procedure All;
var
  Customer: TCustomer;
begin
  CheckStatus('store with a resource', 'POST', '/customers', 201, '{"data":{"id":1,"name":"Anna"}}', '{"name":"Anna","email":"a@x","password":"secret","document":"123","id":77}');
  Ok(Pos('X-New: 1', Reply.Headers) > 0, 'resource header', Reply.Headers);
  Customer := TCustomer.Find(1);
  Ok(Hash.Check('secret', Customer.Password) and (Customer.Document = '123'), 'hashed and encrypted hooked up');
  Ok(Crypt.Decrypt(Db.Scalar('SELECT document FROM a_customers', []).AsText) = '123', 'encrypted in the database');
  Ask('POST', '/customers', '{"name":"Other","email":"a@x"}');
  Ok((Reply.Status = 409) and (Pos('a@x', Reply.Content) = 0), 'duplicate unique key becomes 409, without showing the value', IntToStr(Reply.Status) + Reply.Content);
  TOrder.New(['customer_id', 1, 'code', 'P1']); TOrder.New(['customer_id', 1, 'code', 'P2']);
  TCustomer.New(['name', 'Beth']); TCustomer.New(['name', 'Carl']); TOrder.New(['customer_id', 4, 'code', 'P3']);
  CheckStatus('show with relation', 'GET', '/customers/1', 200, '{"data":{"id":1,"name":"Anna","orders":[{"code":"P1"},{"code":"P2"}]}}');
  CheckStatus('missing model', 'GET', '/customers/99', 404, '*');
  CheckStatus('id that is not a number', 'GET', '/customers/1abc', 404, '*');
  CheckStatus('child of the right parent', 'GET', '/customers/1/orders/P2', 200, '{"id":2,"customer_id":1,"code":"P2"}');
  CheckStatus('child of another parent', 'GET', '/customers/1/orders/P3', 404, '*');
  Ask('GET', '/customers?page=2&sort=name%20x');
  Ok(Pos('{"data":[{"id":4,"name":"Carl","orders":[{"code":"P3"}]}],"links":{"first":"http://x.com/customers?sort=name%20x&page=1","last":"http://x.com/customers?sort=name%20x&page=2","prev":"http://x.com/customers?sort=name%20x&page=1","next":null}', Reply.Content) = 1, 'page from the query, path and repeated query', Reply.Content);
  Ok((Pos('"label":"&laquo; Previous"', Reply.Content) > 0) and (Pos('"label":"Pr\u', Reply.Content) = 0), 'labels in the locale', Reply.Content);
  Ask('GET', '/customers?page=-5'); Ok(Pos('"current_page":1', Reply.Content) > 0, 'invalid page becomes 1');
  Ask('GET', '/customers?page[]=1'); Ok(Reply.Status = 200, 'page as a list does not break', Reply.Content);
  CheckStatus('direct collection', 'GET', '/raw', 200, '[{"id":1,"name":"Anna"},{"id":3,"name":"Beth"},{"id":4,"name":"Carl"}]');
  Ask('GET', '/plan'); Ok(Pos('{"current_page":1,"data":[{"code":"P1"}],"first_page_url":"http://x.com/plan?page=1"', Reply.Content) = 1, 'direct paginator', Reply.Content);
  CheckStatus('delete', 'DELETE', '/customers/1', 204, '');
  CheckStatus('deleted one is gone from the binding', 'GET', '/customers/1', 404, '*');
end;

begin
  Config.Put('app.key', '0123456789abcdef0123456789abcdef');
  Crypt.Configure('0123456789abcdef0123456789abcdef');
  Hash.Configure(4);
  Db.ConfigureFromEnv;
  Db.Statement('DROP TABLE IF EXISTS a_orders, a_customers');
  Db.Statement('CREATE TABLE a_customers (id bigint auto_increment primary key, name varchar(80) not null, email varchar(80) unique, password varchar(100), document text, created_at datetime, updated_at datetime, deleted_at datetime)');
  Db.Statement('CREATE TABLE a_orders (id bigint auto_increment primary key, customer_id bigint, code varchar(20))');
  App.WithRouting(nil, nil, '/up', 'api', Routes);
  App.Boot;
  BeginScope;
  All;
  EndScope;
  App.Shutdown;
  ReleaseThreadScope;
  WriteLn(Failures, ' failure(s)');
  if Failures > 0 then ExitCode := 1;
end.
