{ Examples from the queries, orm, orm-relationships, pagination and orm-resources chapters.
  The parts between doc: and end are the ones shown in docs/: if you change it here, change it there.
  Needs a test MySQL in the DB_* variables. DELETES and recreates the x_* tables. }
program examples_database;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring,{$endif}
  SysUtils, Clermont.Scope, Clermont.Json, Clermont.Nullable, Clermont.Db, Clermont.Db.Driver, Clermont.Query, Clermont.Orm, Clermont.Resources, Clermont.Hash, Clermont.Database;

{doc:model}
type
  TOrder = class;
  TRole = class;
  TCustomer = class;

  TCustomer = class(TModel<TCustomer>)
  private
    FId: Int64;
    FName, FEmail, FPassword: string;
    FLimit: Currency;
    FActive: Boolean;
    FVisitAt: TNullable<TDateTime>;
    FCreatedAt, FUpdatedAt, FDeletedAt: TDateTime;
    FOrders: TCollection<TOrder>;
    FRoles: TCollection<TRole>;
    function GetInitial: string;
  protected
    class procedure Configure(Model: TModelInfo); override;
    procedure Creating; override;
    class procedure OnlyActive(Query: TQuery<TCustomer>); static;
  public
    { a TNullable tells NULL from empty; without it, NULL is read as '' or 0 }
    property VisitAt: TNullable<TDateTime> read FVisitAt write FVisitAt;
    function OrdersQuery: TQuery<TOrder>;
    function RolesQuery: TQuery<TRole>;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Email: string read FEmail write FEmail;
    property Password: string read FPassword write FPassword;
    property CreditLimit: Currency read FLimit write FLimit;
    property Active: Boolean read FActive write FActive;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
    property DeletedAt: TDateTime read FDeletedAt write FDeletedAt;
    property Initial: string read GetInitial;                    { accessor }
    property Orders: TCollection<TOrder> read FOrders;        { has many: x_orders.customer_id }
    property Roles: TCollection<TRole> read FRoles;
  end;

  TOrder = class(TModel<TOrder>)
  private
    FId, FCustomerId: Int64;
    FTotal: Currency;
    FPaid: Boolean;
    FCustomer: TCustomer;
  protected
    class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property CustomerId: Int64 read FCustomerId write FCustomerId;
    property Total: Currency read FTotal write FTotal;
    property Paid: Boolean read FPaid write FPaid;
    property Customer: TCustomer read FCustomer;                    { belongs to: customer_id }
  end;

  TRole = class(TModel<TRole>)
  private
    FId: Int64;
    FName: string;
  protected
    class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
  end;

class procedure TCustomer.Configure(Model: TModelInfo);
begin
  Model.Table('x_customers');                   { without this: plural of the class name }
  Model.Fillable(['name', 'email', 'password', 'credit_limit', 'active', 'visit_at']);
  Model.Hidden(['password', 'deleted_at']);
  Model.Appends(['initial']);
  Model.Casts(['password', 'hashed']);
  Model.Default('active', True);
  Model.Nullable<TDateTime>('VisitAt', TCustomer(nil).FVisitAt);
  Model.SoftDeletes;
  Model.BelongsToMany('Roles', TRole).Table('x_customer_role').WithPivot(['level']);
end;

procedure TCustomer.Creating;
begin
  if Name = '' then CancelEvent;
  Email := LowerCase(Email);
end;

class procedure TCustomer.OnlyActive(Query: TQuery<TCustomer>);
begin
  Query.Where('active', True);
end;

function TCustomer.GetInitial: string;
begin
  Result := Copy(Name, 1, 1);
end;

function TCustomer.OrdersQuery: TQuery<TOrder>;
begin
  Result := Related<TOrder>('orders');
end;

function TCustomer.RolesQuery: TQuery<TRole>;
begin
  Result := Related<TRole>('roles');
end;

class procedure TOrder.Configure(Model: TModelInfo);
begin
  Model.Table('x_orders');
  Model.Unguarded;
end;

class procedure TRole.Configure(Model: TModelInfo);
begin
  Model.Table('x_roles');
  Model.Unguarded;
end;
{end}

{doc:observer}
type
  TCustomerObserver = class(TObserver<TCustomer>)
    procedure Deleted(Model: TCustomer); override;
  end;

procedure TCustomerObserver.Deleted(Model: TCustomer);
begin
  Model.OrdersQuery.Delete;
end;
{end}

{doc:resource}
type
  TOrderResource = class(TResource<TOrder>)
    function ToArray: TJson; override;
  end;

  TCustomerResource = class(TResource<TCustomer>)
    function HowManyPaid: TJsonValue;
    function ToArray: TJson; override;
  end;

function TOrderResource.ToArray: TJson;
begin
  Result := Obj(['id', Model.Id, 'total', Model.Total, 'customer', TCustomerResource.Make(WhenLoaded('customer'))]);
end;

function TCustomerResource.HowManyPaid: TJsonValue;
begin
  Result := Model.Orders.Where('paid', True).Count;
end;

function TCustomerResource.ToArray: TJson;
begin
  Result := Obj([
    'id', Model.Id,
    'name', Model.Name,
    'credit_limit', When(Model.CreditLimit > 0, Model.CreditLimit),
    'visit_at', WhenNotNull(Model.VisitAt),
    'orders', TOrderResource.Collection(WhenLoaded('orders')),
    'paid', WhenLoadedDo('orders', HowManyPaid),              { ...Do: only called if the relation was loaded }
    'orders_count', WhenCounted('orders'),
    'level', WhenPivotLoaded('x_customer_role', 'level'),
    MergeWhen(Model.Active, ['state', 'active'])]);
end;
{end}

var
  Failures: Integer = 0;

procedure Ok(Condition: Boolean; const Name: string; const Extra: string = '');
begin
  if Condition then WriteLn('ok    ', Name) else begin WriteLn('FAILURE ', Name, '  ', Extra); Inc(Failures); end;
end;

procedure Mark(Lines: TJson); begin end;

procedure Queries;
var
  Orders, Line: TJson;
  Changed: Int64;
  Total: Int64 = 0;
  Tx: TTransaction;
begin
{doc:query}
Orders := Db.Table('x_orders as p')
  .Join('x_customers as c', 'c.id', 'p.customer_id')
  .Where('p.paid', True)
  .WhereGroup.Where('p.total', '>=', 100).OrWhereNull('c.deleted_at').EndGroup
  .WhereIn('c.id', Db.Table('x_customers').Select(['id']).Where('active', True))
  .GroupBy(['c.id', 'c.name'])
  .Having('sum', '>', 0)
  .Select(['c.name']).SelectRaw('sum(p.total) as sum')
  .OrderByDesc('sum').Limit(10)
  .Get;                                        { TJson: an array of objects }

Changed := Db.Table('x_orders').Where('paid', False).Update(['paid', True, 'total', Db.Raw('total + 1')]);
Db.Table('x_roles').Upsert([['id', 1, 'name', 'admin'], ['id', 2, 'name', 'reader']], ['id'], ['name']);
Db.Table('x_roles').Where('id', 2).Increment('uses_count', 5);

for Line in Db.Table('x_orders').Lazy(500) do   { in batches; each batch frees the previous one }
  Inc(Total, Line.Get('id').AsInt);
{end}
  Ok((Orders.Count = 1) and (Orders[0].Get('name').AsString = 'Anna') and (Changed + Total > 0), 'query', Orders.AsString);

{doc:transaction}
Tx := Db.BeginTransaction;                     { without Commit, it rolls back by itself at the end of the scope, even on an exception }
Db.Table('x_customers').Where('id', 1).LockForUpdate.First;
Db.Update('update x_customers set credit_limit = credit_limit - ? where id = ?', [10, 1]);
Tx.Commit;
{end}
  Ok(Db.Scalar('select credit_limit from x_customers where id = 1', []).AsInt = 490, 'transaction');
end;

procedure Models;
var
  Customer: TCustomer;
  Role: TRole;
  Customers: TCollection<TCustomer>;
  Names: TDbValues;
begin
{doc:usage}
Customer := TCustomer.New(['name', 'Beth', 'email', 'BETH@x.com', 'password', 'secret']); { create: only the Fillable fields go in }
Customer.CreditLimit := 200;
Customer.Save;                                 { UPDATE only what changed }
Customer := TCustomer.FindOrFail(Customer.Id);  { 404 if there is none }
Customer.VisitAt := Now;
if Customer.IsDirty('visit_at') then Customer.Save;
Customer.Update(['name', 'Bethany']);
TCustomer.UpdateOrCreate(['email', 'carl@x.com'], ['name', 'Carl']);

Customers := TCustomer.Scope(TCustomer.OnlyActive).WhereNull('visit_at').OrderBy('name').Get;
for Customer in Customers do WriteLn('      ', Customer.Name);
Names := Customers.Where('credit_limit', '>', 0).SortBy('name').Pluck('name');

TCustomer.Where('email', 'carl@x.com').First.Delete;      { soft delete }
TCustomer.OnlyTrashed.Restore;
{end}
  Ok((TCustomer.Count = 3) and (Customers.Count = 2) and (Length(Names) = 1) and Hash.Check('secret', TCustomer.Find(2).Password), 'model');

{doc:relations}
Customers := TCustomer.Include('orders').Include('roles').WithCount('orders').WithSum('orders', 'total').Get; { 3 queries in all }
Customers := TCustomer.WhereHas('orders', TOrder.Where('total', '>', 50)).Get;
Customers := TCustomer.WhereRelation('orders', 'paid', True).WhereDoesntHave('roles').Get;

Customer := TCustomer.First;
Customer.OrdersQuery.New(['total', 30]);      { saves with customer_id filled in }
Customer.RolesQuery.Attach(1, ['level', 3]);
Customer.RolesQuery.Sync([1, PivotRow(2, ['level', 9])]);
Customer.Load('roles');
for Role in Customer.Roles do WriteLn('      ', Role.Name, ' ', Role.Pivot['level'].AsInt);
{end}
  Ok((Customer.Roles.Count = 2) and (Customer.Roles[1].Pivot['level'].AsInt = 9) and (Customers.Count = 1), 'relations', IntToStr(Customers.Count));
end;

procedure Pages;
var
  Json: string;
begin
{doc:pagination}
Json := ObjectToJson(TCustomer.OrderBy('name').Paginate(2));               { current_page, data, total, links... }
Json := ObjectToJson(TCustomer.OrderBy('name').SimplePaginate(2));         { without the total }
Json := ObjectToJson(Db.Table('x_customers').OrderBy('id').CursorPaginate(2)); { next_cursor, prev_cursor }
Json := TCustomerResource.Collection(TCustomer.Include('orders').Paginate(2).WithQueryString).ToJson; { data, links, meta }
{end}
  Ok((Pos('{"data":[{"id":1,"name":"Anna","credit_limit":490,"orders":[', Json) = 1) and (Pos('"meta":{"current_page":1', Json) > 0) and (Pos('"paid":', Json) > 0), 'pagination in a resource', Json);
end;

begin
  Hash.Configure(4);
  Db.ConfigureFromEnv;
  BeginScope;
  Db.Statement('DROP TABLE IF EXISTS x_customers, x_orders, x_roles, x_customer_role');
  Db.Statement('CREATE TABLE x_customers (id bigint auto_increment primary key, name varchar(80), email varchar(80) unique, password varchar(100), credit_limit decimal(12,2) not null default 0, active tinyint(1) not null default 1, visit_at datetime, created_at datetime, updated_at datetime, deleted_at datetime)');
  Db.Statement('CREATE TABLE x_orders (id bigint auto_increment primary key, customer_id bigint, total decimal(12,2), paid tinyint(1) not null default 0)');
  Db.Statement('CREATE TABLE x_roles (id bigint auto_increment primary key, name varchar(80), uses_count int not null default 0)');
  Db.Statement('CREATE TABLE x_customer_role (customer_id bigint, role_id bigint, level int)');
  TCustomer.Observe(TCustomerObserver);
  TCustomer.New(['name', 'Anna', 'email', 'anna@x.com', 'credit_limit', 500]).OrdersQuery.NewMany([['total', 100, 'paid', True], ['total', 20]]);
  Queries;
  Models;
  Pages;
  EndScope;
  ReleaseThreadScope;
  WriteLn(Failures, ' failure(s)');
  if Failures > 0 then ExitCode := 1;
end.
