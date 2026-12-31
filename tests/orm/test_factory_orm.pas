{ Clermont.Factory and Clermont.Schema with real models. Needs a test MySQL in the DB_* variables. DELETES and recreates the f_* tables. }
program test_factory_orm;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring,{$endif}
  SysUtils, Clermont.Scope, Clermont.Json, Clermont.Db.Driver, Clermont.Db, Clermont.Query, Clermont.Orm, Clermont.Schema, Clermont.Faker, Clermont.Factory, Clermont.Support, Clermont.Database;

type
  TCustomer = class; TOrder = class; TRole = class;
  TCustomer = class(TModel<TCustomer>)
  private FId: Int64; FName: string; FDeletedAt: TDateTime; FOrders: TCollection<TOrder>; FRoles: TCollection<TRole>;
  protected
    class procedure Configure(Model: TModelInfo); override;
    procedure Created; override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property DeletedAt: TDateTime read FDeletedAt write FDeletedAt;
    property Orders: TCollection<TOrder> read FOrders;
    property Roles: TCollection<TRole> read FRoles;
  end;
  TOrder = class(TModel<TOrder>)
  private FId, FCustomerId: Int64; FTotal: Currency; FCustomer: TCustomer;
  protected class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property CustomerId: Int64 read FCustomerId write FCustomerId;
    property Total: Currency read FTotal write FTotal;
    property Customer: TCustomer read FCustomer;
  end;
  TRole = class(TModel<TRole>)
  private FUuid, FName: string;
  protected class procedure Configure(Model: TModelInfo); override;
  published
    property Uuid: string read FUuid write FUuid;
    property Name: string read FName write FName;
  end;
  TCustomerFactory = class(TFactory<TCustomer>) procedure Definition(ACustomer: TCustomer); override; end;
  TOrderFactory = class(TFactory<TOrder>) procedure Definition(AOrder: TOrder); override; end;
  TRoleFactory = class(TFactory<TRole>) procedure Definition(Role: TRole); override; end;

var
  Failures: Integer = 0;
  Events: Integer = 0;

procedure Ok(Condition: Boolean; const Name: string; const Extra: string = '');
begin
  if Condition then WriteLn('ok    ', Name) else begin WriteLn('FAILURE ', Name, '  ', Extra); Inc(Failures); end;
end;

class procedure TCustomer.Configure(Model: TModelInfo); begin Model.Table('f_customers'); Model.SoftDeletes; Model.BelongsToMany('Roles', TRole).Table('f_customer_role').WithPivot(['level']); end;
procedure TCustomer.Created; begin Inc(Events); end;
class procedure TOrder.Configure(Model: TModelInfo); begin Model.Table('f_orders'); Model.BelongsTo('Customer', TCustomer).WithTrashed; end;
class procedure TRole.Configure(Model: TModelInfo); begin Model.Table('f_roles'); Model.PrimaryKey('Uuid'); Model.HasUuids; end;
procedure TCustomerFactory.Definition(ACustomer: TCustomer); begin ACustomer.Name := Faker.Name; end;
procedure TOrderFactory.Definition(AOrder: TOrder); begin AOrder.CustomerId := ParentId(TCustomerFactory); AOrder.Total := 10; end;
procedure TRoleFactory.Definition(Role: TRole); begin Role.Name := 'role'; end;


function NotFound: Boolean;
begin
  Result := False;
  try TCustomer.Where('id', 1).Get.FindOrFail(99) except on E: EModelNotFound do Result := E.Status = 404 end;
end;

var J: TJson; Text: string = ''; Customer: TCustomer; List: TCollection<TCustomer>; Order: TOrder; Moment: TDateTime;
begin
  Db.ConfigureFromEnv;
  BeginScope;
  Db.Statement('DROP TABLE IF EXISTS f_orders, f_customers, f_roles, f_customer_role');
  Db.Statement('CREATE TABLE f_customers (id bigint auto_increment primary key, name varchar(80) not null, deleted_at datetime)');
  Db.Statement('CREATE TABLE f_orders (id bigint auto_increment primary key, customer_id bigint, total decimal(12,2))');
  Db.Statement('CREATE TABLE f_roles (uuid char(36) primary key, name varchar(50))');
  Db.Statement('CREATE TABLE f_customer_role (customer_id bigint, role_id char(36), level int)');
  Customer := TCustomerFactory.New.Create; Ok(Customer.Exists and (Customer.Name <> '') and (Events = 1), 'creates a real model, with events');
  List := TCustomerFactory.New.Count(3).Create; Ok((List.Count = 3) and (List.Last.Id = 4) and (Length(List.ModelKeys) = 3), 'Count returns TCollection');
  Customer := TCustomerFactory.New.Has(TOrderFactory.New.Count(2)).Create; Ok((Customer.Related<TOrder>('orders').Count = 2) and (TCustomer.Count = 5), 'Has through the relation, without creating another owner');
  Order := TOrderFactory.New.ForModel(Customer).Create; Ok((Order.CustomerId = Customer.Id) and (Order.Customer = Customer), 'ForModel associates');
  Order := TOrderFactory.New.Create(['total', 5]); Ok((Order.CustomerId = 6) and (Order.Total = 5), 'creates the owner when missing');
  Order := TOrderFactory.New.State(['customer_id', 2]).Create(['customer_id', Customer.Id]); Ok((Order.CustomerId = Customer.Id) and (TCustomer.Count = 6), 'owner key given: does not create another', IntToStr(TCustomer.Count));
  TOrderFactory.New.Count(3).Sequence('customer_id', [1, 2]).Create; Ok((TCustomer.Count = 6) and (TOrder.Where('customer_id', 1).Count = 2), 'same, with Sequence');
  Customer := TCustomerFactory.New.HasAttached(TRoleFactory.New.Count(2), ['level', 7]).Create; Customer.Load('roles'); Ok((Customer.Roles.Count = 2) and (Customer.Roles[0].Pivot['level'].AsInt = 7), 'HasAttached on many-to-many with uuid');
  Customer := TCustomerFactory.New.Has(TRoleFactory.New).Create; Ok(Customer.RelationQuery('roles').Count = 1, 'Has detects many-to-many');
  Customer := TCustomerFactory.New.Trashed.Create; Ok(Customer.Trashed and (TCustomer.Find(Customer.Id) = nil), 'Trashed');
  Order := TOrderFactory.New.ForModel(Customer).Create; Order := TOrder.Include('customer').Find(Order.Id); Ok((Order.Customer <> nil) and Order.Customer.Trashed and (Order.Related<TCustomer>('customer').Count = 1) and (TOrder.WhereHas('customer', TCustomer.Where('id', Customer.Id)).Count = 1), 'BelongsTo.WithTrashed: Include, query and WhereHas');
  Events := 0; TCustomerFactory.New.Count(2).CreateQuietly; Ok(Events = 0, 'CreateQuietly');
  Ok(TCustomerFactory.New.Raw.Find('name') <> nil, 'Raw');
  UnguardModels(True); Ok(TOrder.Make(['total', 3]).Total = 3, 'Unguard'); UnguardModels(False);
  Ok((Schema.Connection('').Db = Db) and (InfoOf(TRole).KeyType = 'uuid'), 'Schema hooks');
  Ok((TCustomer.Where('id', '<=', 3).Get.FindOrFail(2).Id = 2) and NotFound, 'Collection.FindOrFail');
  Text := ''; for J in Obj(['a', 1, 'b', 'x']) do Text := Text + J.Key + J.AsString; for J in ListOf([3, 4]) do Text := Text + J.AsString; for J in Obj([]).Get('nothing') do Text := 'error';
  Ok(Text = 'a1bx34', 'for in over TJson: object, list and nil', Text);
  Carbon.SetTimezone('America/Sao_Paulo'); Db.Table('f_customers').Where('id', 1).Update(['deleted_at', Carbon.Now.SubHours(2)]);
  Ok((TCustomer.WithTrashed.Where('id', 1).Where('deleted_at', '<', Carbon.Now.SubHours(1)).Count = 1) and (TCustomer.WithTrashed.Where('id', 1).Where('deleted_at', '<', Carbon.Now.SubHours(3)).Count = 0), 'Carbon as a query value');
  Moment := EncodeDate(2026, 12, 31) + 0.5;
  Ok((ObjectToJson(Obj(['d', Moment])) = '{"d":"2026-12-31T15:00:00.000000Z"}') and (Abs(AppNow() - Carbon.Now.ToDateTime) < 1 / 8640), 'Carbon time zone applies to JSON and to created_at', ObjectToJson(Obj(['d', Moment])));
  EndScope;
  ReleaseThreadScope;
  WriteLn(Failures, ' failure(s)');
  if Failures > 0 then Halt(1);
end.
