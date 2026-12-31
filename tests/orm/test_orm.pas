{ Models. Needs a test MySQL in the DB_* variables. DELETES and recreates the e_* tables.
  "test_orm bench" measures Find, Get and ToJson. }
program test_orm;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring,{$endif}
  Classes, SysUtils, Clermont.Scope, Clermont.Nullable, Clermont.Json, Clermont.Contracts, Clermont.Db.Driver, Clermont.Db.MySql, Clermont.Db, Clermont.Query,
  Clermont.Pagination, Clermont.Orm;

type
  TStatus = (fresh, paid, canceled);
  TCustomer = class;
  TOrder = class;

  TCustomer = class(TModel<TCustomer>)
  private
    FId: Int64; FName, FEmail, FPassword: string; FLimit: Currency; FInvoice: Double; FActive: Boolean;
    FBirthDate: TDate; FCreatedAt, FUpdatedAt: TDateTime; FOrders: TCollection<TOrder>;
  protected
    class procedure Configure(Model: TModelInfo); override;
  public
    class procedure OnlyActive(AQuery: TQuery<TCustomer>); static;
    class procedure WithLimit(AQuery: TQuery<TCustomer>; const Args: array of TDbValue); static;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Email: string read FEmail write FEmail;
    property Password: string read FPassword write FPassword;
    property CreditLimit: Currency read FLimit write FLimit;
    property Invoice: Double read FInvoice write FInvoice;
    property Active: Boolean read FActive write FActive;
    property Birth: TDate read FBirthDate write FBirthDate;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
    property Orders: TCollection<TOrder> read FOrders;
  end;

  TOrder = class(TModel<TOrder>)
  private
    FId, FCustomerId: Int64; FTotal: Currency; FStatus: TStatus; FRemovedAt: TDateTime; FCustomer: TCustomer;
    function GetSummary: string;
  protected
    class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property CustomerId: Int64 read FCustomerId write FCustomerId;
    property Total: Currency read FTotal write FTotal;
    property Status: TStatus read FStatus write FStatus;
    property RemovedAt: TDateTime read FRemovedAt write FRemovedAt;
    property Summary: string read GetSummary;
    property Customer: TCustomer read FCustomer;
  end;

  { every type, nulls and casts }
  TAll = class;
  TAll = class(TModel<TAll>)
  private
    FId: Int64; FNull: TNullable<Int64>; FText: string; FNullText: TNullable<string>; FInt: Integer; FSmall: Byte;
    FNullDate: TNullable<TDateTime>; FNullDay: TNullable<TDate>; FNullBool: TNullable<Boolean>; FNullValue: TNullable<Currency>; FNullReal: TNullable<Double>; FNullEnum: TNullable<TStatus>;
    FPassword, FSecret: string; FPrice: Currency; FWhen: TDateTime; FOptions: TJson; FState: TStatus; FSaved: string; FIndex: Integer;
    function GetViaMethod: string;
    procedure SetViaMethod(const Value: string);
  protected
    class procedure Configure(Model: TModelInfo); override;
  public
    property Null: TNullable<Int64> read FNull write FNull;
    property NullText: TNullable<string> read FNullText write FNullText;
    property NullDate: TNullable<TDateTime> read FNullDate write FNullDate;
    property NullDay: TNullable<TDate> read FNullDay write FNullDay;
    property NullBool: TNullable<Boolean> read FNullBool write FNullBool;
    property NullValue: TNullable<Currency> read FNullValue write FNullValue;
    property NullReal: TNullable<Double> read FNullReal write FNullReal;
    property NullEnum: TNullable<TStatus> read FNullEnum write FNullEnum;
  published
    property Id: Int64 read FId write FId;
    property Text: string read FText write FText;
    property Int: Integer read FInt write FInt;
    property Small: Byte read FSmall write FSmall;
    property Password: string read FPassword write FPassword;
    property Secret: string read FSecret write FSecret;
    property Price: Currency read FPrice write FPrice;
    property Moment: TDateTime read FWhen write FWhen;
    property Options: TJson read FOptions write FOptions;
    property State: TStatus read FState write FState;
    property ViaMethod: string read GetViaMethod write SetViaMethod;
  end;

  { UUID key, soft delete, global scope, events and pruning }
  TInvoice = class;
  TInvoice = class(TModel<TInvoice>)
  private
    FUuid, FCode, FTitle: string; FOwner: Int64; FDeletedAt: TNullable<TDateTime>; FMadeAt, FChangedAt: TDateTime;
  protected
    class procedure Configure(Model: TModelInfo); override;
    procedure Creating; override;
    procedure Created; override;
    procedure Updating; override;
    procedure Updated; override;
    procedure Saving; override;
    procedure Saved; override;
    procedure Deleting; override;
    procedure Deleted; override;
    procedure Trashed_; override;
    procedure ForceDeleting; override;
    procedure ForceDeleted; override;
    procedure Restoring; override;
    procedure Restored; override;
    procedure Retrieved; override;
    procedure Replicating; override;
    procedure Pruning; override;
  public
    class procedure OnlyFromOwner(AQuery: TQuery<TInvoice>); static;
    class function Prunable: TModelQuery; override;
    property DeletedAt: TNullable<TDateTime> read FDeletedAt write FDeletedAt;
  published
    property Uuid: string read FUuid write FUuid;
    property Code: string read FCode write FCode;
    property Title: string read FTitle write FTitle;
    property Owner: Int64 read FOwner write FOwner;
    property MadeAt: TDateTime read FMadeAt write FMadeAt;
    property ChangedAt: TDateTime read FChangedAt write FChangedAt;
  end;

  TInvoiceObserver = class(TObserver<TInvoice>)
  public
    procedure Creating(Invoice: TInvoice); override;
    procedure Created(Invoice: TInvoice); override;
    procedure Deleted(Invoice: TInvoice); override;
  end;
  TInvoiceAfter = class(TObserver<TInvoice>)
  public
    function AfterCommit: Boolean; override;
    procedure Created(Invoice: TInvoice); override;
  end;

  { same table, with column aliases and no Fillable }
  TClosed = class;
  TClosed = class(TModel<TClosed>)
  private
    FCod: Int64; FLabel: string;
  protected
    class procedure Configure(Model: TModelInfo); override;
  published
    property Cod: Int64 read FCod write FCod;
    property Caption: string read FLabel write FLabel;
  end;

  THelp = class
    TotalSum: Int64; Batches: Integer; Id: Int64;
    procedure Batch(Customers: TCollection<TCustomer>);
    procedure One(Customer: TCustomer);
    procedure CreateInvoice;
    procedure CreateInvoiceFailure;
    function IsOdd(Customer: TCustomer): Boolean;
  end;

  TRobot = class(TThread)
    Mode, Number: Integer; Error: string;
    procedure Execute; override;
  end;

var
  Failures: Integer = 0;
  Queries: Integer = 0;
  Last, Journal: string;
  Alone: Boolean = True;
  CurrentOwner: Int64 = 0;
  Helper: THelp;

procedure Ok(Condition: Boolean; const Name: string; const Extra: string = '');
begin
  if Condition then WriteLn('ok    ', Name)
  else begin WriteLn('FAILURE ', Name, '  ', Extra); Inc(Failures); end;
end;
procedure Account(const QueryExecuted: TQueryExecuted); begin { global string: single thread only }
  if Alone then begin Inc(Queries); Last := QueryExecuted.Sql; end; end;

class procedure TCustomer.Configure(Model: TModelInfo);
begin
  Model.Table('e_customers'); Model.Hidden(['Password']);
  Model.Fillable(['name', 'email', 'credit_limit', 'invoice', 'active', 'birth']);
end;
class procedure TCustomer.OnlyActive(AQuery: TQuery<TCustomer>); begin AQuery.Where('active', True); end;
class procedure TCustomer.WithLimit(AQuery: TQuery<TCustomer>; const Args: array of TDbValue); begin AQuery.Where('credit_limit', '>', Args[0]); end;
class procedure TOrder.Configure(Model: TModelInfo); begin Model.Table('e_orders'); Model.SoftDeletes('RemovedAt'); Model.Unguarded; Model.Appends(['summary']); end;
function TOrder.GetSummary: string; begin Result := 'Order ' + IntToStr(FId); end;

class procedure TAll.Configure(Model: TModelInfo);
begin
  Model.Table('e_everything'); Model.Unguarded;
  Model.Nullable<Int64>('Null', TAll(nil).FNull); Model.Nullable<string>('NullText', TAll(nil).FNullText); Model.Nullable<TDateTime>('NullDate', TAll(nil).FNullDate);
  Model.Nullable<TDate>('NullDay', TAll(nil).FNullDay); Model.Nullable<Boolean>('NullBool', TAll(nil).FNullBool); Model.Nullable<Currency>('NullValue', TAll(nil).FNullValue);
  Model.Nullable<Double>('NullReal', TAll(nil).FNullReal); Model.Nullable<TStatus>('NullEnum', TAll(nil).FNullEnum);
  Model.Casts(['Password', 'hashed', 'Secret', 'encrypted', 'Price', 'decimal:2', 'Moment', 'datetime:d/m/Y H:i']);
  Model.Default('Text', 'default'); Model.Default('State', 'paid');
end;
function TAll.GetViaMethod: string; begin Result := FSaved; end;
procedure TAll.SetViaMethod(const Value: string); begin FSaved := UpperCase(Value); end;

class procedure TInvoice.Configure(Model: TModelInfo);
begin
  Model.Table('e_invoices'); Model.PrimaryKey('Uuid'); Model.HasUuids; Model.HasUuids(['Code']); Model.Fillable(['title', 'owner']);
  Model.Timestamps('MadeAt', 'ChangedAt'); Model.Nullable<TDateTime>('DeletedAt', TInvoice(nil).FDeletedAt); Model.SoftDeletes; Model.RouteKey('code');
  AddGlobalScope(Model, 'owner', OnlyFromOwner);
end;
class procedure TInvoice.OnlyFromOwner(AQuery: TQuery<TInvoice>); begin if CurrentOwner > 0 then AQuery.Where('owner', CurrentOwner).OrWhere('owner', -1); end;
class function TInvoice.Prunable: TModelQuery; begin Result := Where('title', 'old'); end;
procedure TInvoice.Creating; begin Journal := Journal + 'creating '; if FTitle = 'forbidden' then CancelEvent; end;
procedure TInvoice.Created; begin Journal := Journal + 'created '; end;
procedure TInvoice.Updating; begin Journal := Journal + 'updating '; end;
procedure TInvoice.Updated; begin Journal := Journal + 'updated '; if not WasChanged('title') then Journal := Journal + '(no title) '; end;
procedure TInvoice.Saving; begin Journal := Journal + 'saving '; end;
procedure TInvoice.Saved; begin Journal := Journal + 'saved '; end;
procedure TInvoice.Deleting; begin Journal := Journal + 'deleting '; end;
procedure TInvoice.Deleted; begin Journal := Journal + 'deleted '; end;
procedure TInvoice.Trashed_; begin Journal := Journal + 'trashed '; end;
procedure TInvoice.ForceDeleting; begin Journal := Journal + 'forceDeleting '; end;
procedure TInvoice.ForceDeleted; begin Journal := Journal + 'forceDeleted '; end;
procedure TInvoice.Restoring; begin Journal := Journal + 'restoring '; end;
procedure TInvoice.Restored; begin Journal := Journal + 'restored '; end;
procedure TInvoice.Retrieved; begin Journal := Journal + 'retrieved '; end;
procedure TInvoice.Replicating; begin Journal := Journal + 'replicating '; end;
procedure TInvoice.Pruning; begin Journal := Journal + 'pruning '; end;
procedure TInvoiceObserver.Creating(Invoice: TInvoice); begin Journal := Journal + 'obs:creating '; if Invoice.Title = 'blocked' then CancelEvent; end;
procedure TInvoiceObserver.Created(Invoice: TInvoice); begin Journal := Journal + 'obs:created '; end;
procedure TInvoiceObserver.Deleted(Invoice: TInvoice); begin Journal := Journal + 'obs:deleted '; end;
function TInvoiceAfter.AfterCommit: Boolean; begin Result := True; end;
procedure TInvoiceAfter.Created(Invoice: TInvoice); begin Journal := Journal + 'after:' + Invoice.Title + ' '; end;
class procedure TClosed.Configure(Model: TModelInfo); begin Model.Table('e_closed'); Model.Column('Cod', 'internal_code'); Model.PrimaryKey('Cod'); Model.WithoutIncrementing; end;

function FazHash(const Text: string): string; begin Result := 'H:' + Text; end;
function IsHash(const Text: string): Boolean; begin Result := Copy(Text, 1, 2) = 'H:'; end;
function Cipher(const Text: string): string; var I: Integer; begin Result := 'C:'; for I := Length(Text) downto 1 do Result := Result + Text[I]; end;
function Decrypt(const Text: string): string; var I: Integer; begin if Copy(Text, 1, 2) <> 'C:' then raise Exception.Create('not encrypted'); Result := ''; for I := Length(Text) downto 3 do Result := Result + Text[I]; end;

procedure THelp.Batch(Customers: TCollection<TCustomer>); var Customer: TCustomer; begin Inc(Batches); for Customer in Customers do Inc(TotalSum, Customer.Id); end;
procedure THelp.One(Customer: TCustomer); begin Inc(TotalSum, Customer.Id); end;
function THelp.IsOdd(Customer: TCustomer): Boolean; begin Result := Odd(Customer.Id); end;
procedure THelp.CreateInvoice; begin TInvoice.New(['title', 'in the transaction']); Journal := Journal + 'finish '; end;
procedure THelp.CreateInvoiceFailure; begin TInvoice.New(['title', 'undone']); raise Exception.Create('x'); end;
function Par(Customer: TCustomer): Boolean; begin Result := not Odd(Customer.Id); end;
function Doubled(Customer: TCustomer): TDbValue; begin Result := Customer.Id * 2; end;
function Mini(Customer: TCustomer): TJson; begin Result := Obj(['n', Customer.Name]); end;
procedure Silently; begin TInvoice.New(['title', 'quiet']); end;

procedure TRobot.Execute;
var I: Integer; Customer: TCustomer; Customers: TCollection<TCustomer>;
begin
  try
    for I := 1 to Number do
    begin
      BeginScope;
      try
        case Mode of
          0: begin
               Customers := TCustomer.Where('id', '>', 0).Include('orders').Limit(3).Get;
               if (Customers.Count <> 3) or (Customers[0].Orders = nil) then raise Exception.Create('count');
               if Pos('"name"', Customers.ToJson) = 0 then raise Exception.Create('json');
             end;
          1: begin
               Customer := TCustomer.New(['name', 'Robot', 'credit_limit', I]);
               Customer.CreditLimit := Customer.CreditLimit + 1; Customer.Save;
               if TCustomer.Find(Customer.Id).CreditLimit <> I + 1 then raise Exception.Create('value');
               TOrder.New(['customer_id', Customer.Id, 'total', 5]); Customer.Load('orders');
               if Customer.Orders[0].Total <> 5 then raise Exception.Create('order');
               Customer.Orders[0].ForceDelete; Customer.Delete;
             end;
          2: if TClosed.Where('cod', 1).Count + TInvoice.Where('title', 'none').Count + TAll.Query.Count < 0 then ;
        end;
      finally EndScope; end;
    end;
  except on E: Exception do Error := E.ClassName + ': ' + E.Message; end;
  ReleaseThreadScope;
end;

function Run(Mode, Qty, Count: Integer): Integer;
var Robots: array of TRobot; I: Integer;
begin
  Alone := False;
  Result := 0; SetLength(Robots, Qty);
  for I := 0 to Qty - 1 do begin Robots[I] := TRobot.Create(True); Robots[I].Mode := Mode; Robots[I].Number := Count; Robots[I].Start; end;
  for I := 0 to Qty - 1 do begin Robots[I].WaitFor; if Robots[I].Error <> '' then begin Inc(Result); Last := Robots[I].Error; end; Robots[I].Free; end;
  Alone := True;
end;

procedure Tables;
begin
  Db.Statement('SET foreign_key_checks=0'); Db.Statement('DROP TABLE IF EXISTS e_orders, e_customers, e_everything, e_invoices, e_closed'); Db.Statement('SET foreign_key_checks=1');
  Db.Statement('CREATE TABLE e_customers (id bigint auto_increment primary key, name varchar(100) not null, email varchar(100) unique, password varchar(50), credit_limit decimal(15,2) not null default 0, invoice double, active tinyint(1) not null default 1, birth date, city_id bigint, created_at datetime, updated_at datetime)');
  Db.Statement('CREATE TABLE e_orders (id bigint auto_increment primary key, customer_id bigint null, total decimal(15,2), status varchar(20) not null, removed_at datetime null, foreign key (customer_id) references e_customers(id))');
  Db.Statement('CREATE TABLE e_everything (id bigint auto_increment primary key, `null` bigint, text varchar(50), null_text varchar(50), `int` int, small tinyint unsigned, null_date datetime, null_day date, null_bool tinyint(1), null_value decimal(12,2), null_real double, null_enum varchar(10), password varchar(50), secret varchar(80), price decimal(12,4), moment datetime, options json, state varchar(10), via_method varchar(20))');
  Db.Statement('CREATE TABLE e_invoices (uuid char(36) primary key, code char(36), title varchar(50), owner bigint not null default 0, deleted_at datetime, made_at datetime, changed_at datetime)');
  Db.Statement('CREATE TABLE e_closed (internal_code bigint primary key, caption varchar(20))');
end;

procedure Save;
var Customer, C2: TCustomer; Order: TOrder; Index: Integer; Text: string; Flag: Boolean; Original: TJson; Moment: TDateTime;
begin
  Customer := TCustomer.Create; Customer.Name := 'John 😀 "quotes"'; Customer.Email := 'john@x.com'; Customer.Password := 'secret'; Customer.CreditLimit := 1234.56; Customer.Active := True;
  Ok(not Customer.Exists and Customer.Save and (Customer.Id = 1) and Customer.Exists and not Customer.IsDirty and Customer.WasRecentlyCreated and (Customer.ResponseStatus = 201), 'insert fills in the key');
  Ok(Customer.CreatedAt > Now - 1 / 1440, 'automatic created_at');
  C2 := TCustomer.Find(1);
  Ok((C2.Name = Customer.Name) and (C2.CreditLimit = 1234.56) and C2.Active and (C2.CreatedAt = Customer.CreatedAt) and (C2.Birth = 0) and (C2.ResponseStatus = 200), 'reads back what it wrote');
  Index := Queries; C2.Save; Ok(Queries = Index, 'Save without changes does not hit the database');
  C2.Name := 'Maria'; Ok(C2.IsDirty('name') and C2.IsClean('email') and C2.IsDirty(['email', 'name']) and (C2.GetOriginal('name').AsText = Customer.Name) and (C2.GetDirty.AsString = '{"name":"Maria"}'), 'IsDirty, IsClean, GetOriginal and GetDirty');
  C2.Save; Ok(Pos('SET `name` = ?', Last) > 0, 'UPDATE only what changed', Last);
  Ok(C2.WasChanged('name') and not C2.WasChanged('email') and (C2.GetChanges.Find('name').AsString = 'Maria') and (C2.GetPrevious.Find('name').AsString = Customer.Name) and C2.IsClean, 'WasChanged, GetChanges and GetPrevious');
  Customer.Refresh; Ok(Customer.Name = 'Maria', 'Refresh'); Ok((Customer.Fresh.Name = 'Maria') and (Customer.Fresh <> Customer) and Customer.IsSame(C2) and Customer.IsNot(nil), 'Fresh, IsSame and IsNot');
  Ok(Customer.IsNull('birth') and not Customer.IsNull('name'), 'IsNull');
  Customer.Birth := EncodeDate(1988, 2, 29); Customer.Invoice := 9.75; Customer.Save; C2 := TCustomer.Find(1);
  Ok((C2.Birth = EncodeDate(1988, 2, 29)) and (C2.Invoice = 9.75), 'date and double');
  C2.SetNull('invoice'); C2.Save; Ok(Db.Scalar('select invoice from e_customers').IsNull, 'SetNull saves NULL');
  C2.Update(['invoice', 0]); Ok((Db.Scalar('select invoice from e_customers').AsFloat = 0) and not Db.Scalar('select invoice from e_customers').IsNull, 'Update with zero on a null field saves zero');
  C2.Update(['invoice', nil]);
  Text := C2.ToJson;
  Ok((Pos('secret', Text) = 0) and (Pos('"invoice":null', Text) > 0) and (Pos('"birth":"1988-02-29"', Text) > 0) and (Pos('orders', Text) = 0), 'JSON: hidden field, null, date and relation not loaded', Text);
  C2.Id := 50; Flag := False; try C2.Save; except on E: EModel do Flag := True; end; Ok(Flag, 'does not let you change the key');

  { --- mass assignment --- }
  Customer := TCustomer.New(ParseJson('{"name":"Anna","credit_limit":10.5,"password":"hack","id":99,"active":true,"birth":"2000-01-02"}'));
  Ok((Customer.Id = 2) and (Customer.Password = '') and (Customer.CreditLimit = 10.5) and (Customer.Birth = EncodeDate(2000, 1, 2)), 'New from JSON respects Fillable');
  Ok(Customer.Update(ParseJson('{"name":"Anna 2"}')) and (TCustomer.Find(2).Name = 'Anna 2'), 'Update from JSON');
  TCustomer.PreventSilentlyDiscardingAttributes; Flag := False; try Customer.Fill(['password', 'x']); except on EMassAssignment do Flag := True; end; TCustomer.PreventSilentlyDiscardingAttributes(False);
  Ok(Flag, 'strict mode reports a field outside Fillable'); Customer.Fill(['password', 'x']); Ok(Customer.Password = '', 'outside strict mode, ignores it');
  Flag := False; try TClosed.Make(['caption', 'x']); except on EMassAssignment do Flag := True; end; Ok(Flag, 'without Fillable, mass assignment is an error');
  Customer.ForceFill(['password', 'forced']); Ok(Customer.Password = 'forced', 'ForceFill');
  Index := 0;
  try Customer.Fill(['credit_limit', 'abc']); except on E: EAttribute do if E.Status = 422 then Inc(Index); end;
  try Customer.Fill(['birth', '31/12/2020']); except on E: EAttribute do Inc(Index); end;
  try Customer.Fill(ParseJson('{"name":["x"]}')); except on E: EAttribute do Inc(Index); end;
  try Customer.Fill(ParseJson('{"active":"maybe"}')); except on E: EAttribute do Inc(Index); end;
  try Customer.Fill(ParseJson('{"credit_limit":99999999999999999999}')); except on E: EAttribute do Inc(Index); end;
  try TOrder.Make(['status', 'xyz']); except on E: EAttribute do Inc(Index); end;
  try TOrder.Make(['customer_id', '12a']); except on E: EAttribute do Inc(Index); end;
  Ok(Index = 7, 'wrong type becomes 422', IntToStr(Index)); Customer.Refresh;
  Moment := EncodeDate(2026, 1, 2) + EncodeTime(12, 0, 0, 0); Order := TOrder.Make(['removed_at', '2026-01-02T12:00:00.000Z']);
  Ok(Abs(Order.RemovedAt - (Moment + AppUtcOffset(Moment) / 1440)) < 1 / 864000, 'a date with a time zone becomes local time');
  Ok(TCustomer.Make(['name', 'x']).Exists = False, 'Make does not save');
  Ok(Db.Scalar('select email from e_customers where id = 2').IsNull and (Pos('"email":null', TCustomer.Find(2).ToJson) > 0), 'text nobody filled in keeps the column default');

  { --- find or create --- }
  Customer := TCustomer.FirstOrCreate(['email', 'fresh@x.com'], ['name', 'Fresh']); Ok(Customer.WasRecentlyCreated and (Customer.Name = 'Fresh'), 'FirstOrCreate creates');
  Customer := TCustomer.FirstOrCreate(['email', 'fresh@x.com'], ['name', 'Other']); Ok(not Customer.WasRecentlyCreated and (Customer.Name = 'Fresh'), 'FirstOrCreate finds');
  Customer := TCustomer.UpdateOrCreate(['email', 'fresh@x.com'], ['name', 'Other']); Ok((Customer.Name = 'Other') and (TCustomer.Where('email', 'fresh@x.com').Count = 1), 'UpdateOrCreate');
  Customer := TCustomer.CreateOrFirst(['email', 'fresh@x.com'], ['name', 'Zz']); Ok((Customer.Name = 'Other') and Customer.Exists, 'CreateOrFirst on a duplicate key finds it');
  Customer := TCustomer.FirstOrNew(['email', 'unguarded@x.com'], ['name', 'Unguarded']); Ok(not Customer.Exists and (Customer.Name = 'Unguarded') and (Customer.Email = 'unguarded@x.com'), 'FirstOrNew');
  Ok(TCustomer.FindOrNew(999).Exists = False, 'FindOrNew');
  Customer := TCustomer.Find(2).Replicate; Customer.Email := 'copy@x.com'; Customer.Save; Ok((Customer.Id > 2) and (Customer.Name = 'Anna 2') and (Customer.CreditLimit = 10.5), 'Replicate'); Customer.Delete;
  Customer := TCustomer.Find(2); Customer.Increment('credit_limit', 2.25); Customer.Decrement('invoice'); Customer.Refresh; Ok((Customer.CreditLimit = 12.75) and (Customer.Invoice = -1), 'Increment and Decrement on the object', CurrToStr(Customer.CreditLimit)); Ok(Customer.IsClean, 'and it stays clean');
  Db.Execute('update e_customers set updated_at = ''2020-01-01'' where id = 2'); Customer.Refresh; Customer.Touch; Ok(TCustomer.Find(2).UpdatedAt > Now - 1, 'Touch');
  Customer.Name := 'Transactional'; Ok(Customer.SaveOrFail and not Db.InTransaction and (TCustomer.Find(2).Name = 'Transactional'), 'SaveOrFail');

  { --- database errors --- }
  Customer := TCustomer.Create; Customer.Name := 'x'; Customer.Email := 'john@x.com'; Flag := False;
  try Customer.Save; except on E: EDbDuplicate do Flag := True; end; Ok(Flag and not Customer.Exists, 'duplicate becomes EDbDuplicate');
  Flag := False; try TOrder.New(['customer_id', 999]); except on E: EDbForeignKey do Flag := True; end; Ok(Flag, 'invalid FK becomes EDbForeignKey');
  Order := TOrder.Create; Order.Save; Ok(Db.Scalar('select customer_id from e_orders where id=?', DbParams([Order.Id])).IsNull, 'zero FK saves NULL');
  TOrder.AllRows.ForceDelete;
  Flag := False; try TCustomer.FindOrFail(999); except on E: EModelNotFound do Flag := E.Status = 404; end; Ok(Flag, 'FindOrFail = 404');
  Ok(TCustomer.Find(999) = nil, 'Find returns nil');
  Customer := TCustomer.Find(2); TCustomer.Where('id', 2).ForceDelete; Flag := False; try Customer.Name := 'zz'; Customer.Save; except on EModelNotFound do Flag := True; end; Ok(Flag, 'saving a record that is gone = 404');
  Original := TCustomer.Find(1).GetOriginal; Ok((Original.Find('name').AsString = 'Maria') and (Original.Find('id').AsString = '1'), 'full GetOriginal');
  Ok(Db.Stats.Open = 1, 'errors do not leak connections', IntToStr(Db.Stats.Open));
end;

procedure Kinds;
var Everything, CurrentEverything: TAll; Password: string; Moment: TDateTime; Flag: Boolean; Nullable: TNullable<Int64>;
begin
  Everything := TAll.Create; Ok((Everything.Text = 'default') and (Everything.State = paid), 'initial values from Model.Default');
  HashMake := nil; Everything.Password := 'abc'; Flag := False; try Everything.Save; except on EModel do Flag := True; end; Ok(Flag, 'hashed without a hook warns');
  HashMake := FazHash; HashIsHashed := IsHash; EncryptValue := Cipher; DecryptValue := Decrypt;
  Moment := EncodeDate(2026, 3, 4) + EncodeTime(5, 6, 0, 0);
  Everything.Secret := 'card'; Everything.Price := 10.5; Everything.Moment := Moment; Everything.Int := -7; Everything.Small := 200; Everything.ViaMethod := 'hi'; Everything.Options := Obj(['theme', 'blue', 'list', ListOf([1, 2])]); Everything.Save;
  Ok((Everything.Password = 'H:abc') and (Db.Scalar('select password from e_everything').AsText = 'H:abc'), 'cast hashed');
  Ok((Everything.Secret = 'card') and (Db.Scalar('select secret from e_everything').AsText = 'C:drac'), 'cast encrypted');
  CurrentEverything := TAll.Find(Everything.Id);
  Ok((CurrentEverything.Secret = 'card') and CurrentEverything.IsClean and (CurrentEverything.Int = -7) and (CurrentEverything.Small = 200) and (CurrentEverything.ViaMethod = 'HI') and (CurrentEverything.State = paid) and (CurrentEverything.Options.Find('list')[1].AsString = '2'), 'round trip of every type');
  Ok(CurrentEverything.Null.IsNull and CurrentEverything.NullText.IsNull and CurrentEverything.NullDate.IsNull and CurrentEverything.NullDay.IsNull and CurrentEverything.NullBool.IsNull and CurrentEverything.NullValue.IsNull and CurrentEverything.NullReal.IsNull, 'TNullable starts null and comes back null');
  Password := CurrentEverything.MakeHidden(['id']).ToJson;
  Ok(Password = '{"null":null,"text":"default","null_text":null,"int":-7,"small":200,"null_date":null,"null_day":null,"null_bool":null,"null_value":null,"null_real":null,"null_enum":null,"password":"H:abc","secret":"card","price":"10.50","moment":"04/03/2026 05:06","options":{"list":[1,2],"theme":"blue"},"state":"paid","via_method":"HI"}', 'JSON with nulls, decimal:2, date format and json', Password);
  CurrentEverything.Null := 0; CurrentEverything.NullText := ''; CurrentEverything.NullBool := False; CurrentEverything.NullValue := 0; CurrentEverything.NullReal := 0; CurrentEverything.NullEnum := canceled; CurrentEverything.NullDate := Moment; CurrentEverything.NullDay := EncodeDate(2026, 5, 6); CurrentEverything.Save;
  CurrentEverything := TAll.Find(CurrentEverything.Id); Ok(CurrentEverything.Null.HasValue and (CurrentEverything.Null.Value = 0) and CurrentEverything.NullText.HasValue and CurrentEverything.NullBool.HasValue and not CurrentEverything.NullBool.Value and (CurrentEverything.NullValue.Value = 0) and (CurrentEverything.NullDate.Value = Moment) and (CurrentEverything.NullEnum.Value = canceled) and (Db.Scalar('select null_enum from e_everything').AsText = 'canceled') and (CurrentEverything.NullDay.Value = EncodeDate(2026, 5, 6)), 'zero, empty and false are not null');
  CurrentEverything.Null := nil; CurrentEverything.NullText := nil; Ok(CurrentEverything.IsDirty('null') and CurrentEverything.IsDirty('null_text') and not CurrentEverything.IsDirty('null_bool'), 'going back to nil is a change'); CurrentEverything.Save;
  Ok(Db.Table('e_everything').WhereNull('null').WhereNull('null_text').WhereNotNull('null_bool').Count = 1, 'nil saves NULL');
  CurrentEverything.Fill(ParseJson('{"null":5,"null_text":null,"options":{"a":[true]},"null_bool":true}')); Ok((CurrentEverything.Null.Value = 5) and CurrentEverything.NullText.IsNull and CurrentEverything.NullBool.Value and (CurrentEverything.Options.AsString = '{"a":[true]}') and CurrentEverything.IsDirty('options'), 'Fill on nullable and json');
  CurrentEverything.Save; CurrentEverything := TAll.Find(CurrentEverything.Id); Ok(CurrentEverything.IsClean and (CurrentEverything.Options.AsString = '{"a":[true]}'), 'json just read is not dirty');
  CurrentEverything.Options := nil; CurrentEverything.Save; Ok(Db.Scalar('select options from e_everything').IsNull, 'nil json saves NULL');
  Nullable := 5; Ok((TAll.Where('null', Nullable).Count = 1) and (TAll.Where('null', CurrentEverything.Null).Count = 1), 'TNullable as a query value');
  Ok(TAll.Query.ToJson = ObjectToJson(TAll.All), 'direct ToJson matches the one from the objects', TAll.Query.ToJson);
  CurrentEverything.Password := 'fresh'; CurrentEverything.Save; Password := CurrentEverything.Password; CurrentEverything.Text := 'z'; CurrentEverything.Save; Ok((Password = 'H:fresh') and (CurrentEverything.Password = Password), 'the hash is not made again');
end;

procedure RunQuery;
var Customer: TCustomer; Customers, L2: TCollection<TCustomer>; I: Integer; Text, S2: string; Flag: Boolean; Page: TPage<TCustomer>; Query: TQuery<TCustomer>; Map: TDbValues; Json: TJson; CurrentCustomers: TCollection<TCustomer>.TGroups; Ch: TCollection<TCustomer>.TChunks;
    FoundCustomers: TCollection<TCustomer>.TKeyed; CP: TCursorPage<TCustomer>; Count: Integer;
begin
  Db.Statement('DELETE FROM e_customers WHERE id > 1'); Db.Statement('ALTER TABLE e_customers AUTO_INCREMENT = 2');
  Customers := TCollection<TCustomer>.Create;
  for I := 2 to 1201 do begin Customer := TCustomer.Create; Customer.Name := 'Customer ' + IntToStr(I); Customer.Email := IntToStr(I) + '@x.com'; Customer.CreditLimit := I; Customer.Active := Odd(I); Customers.Add(Customer); end;
  I := Queries; TCustomer.InsertMany(Customers); Ok((TCustomer.Count = 1201) and (Queries - I = 4), 'InsertMany 1200 in 3 statements', IntToStr(Queries - I));
  Ok(TCustomer.Where('active', True).Where('credit_limit', '>', 1000).Count = 102, 'chained where');
  Ok(TCustomer.Where('id', 1).OrWhere('id', 2).Get.Count = 2, 'or');
  Ok(TCustomer.Where('active', True).WhereGroup.Where('id', 3).OrWhere('id', 4).EndGroup.Count = 1, 'group');
  Ok((TCustomer.WhereIn('id', [1, 2, 3, 4, 5]).Count = 5) and (TCustomer.WhereIn('id', []).Count = 0) and (TCustomer.WhereNotIn('id', [1, 2]).Count = 1199), 'where in');
  Ok(TCustomer.WhereBetween('credit_limit', 10, 19.99).Count = 10, 'between');
  Ok(TCustomer.Where('Name', 'Maria').Exists, 'the property name works too');
  Ok(TCustomer.Where('name', '''; drop table e_customers; --').Count = 0, 'injection in the value does not work');
  Flag := False; try TCustomer.OrderBy('id; drop table x').Get; except on E: EQuery do Flag := True; end; Ok(Flag, 'injection in the name is rejected');
  Ok((TCustomer.Query.Scope(TCustomer.OnlyActive).Scope(TCustomer.WithLimit, [1000]).Count = 102) and (TCustomer.Scope(TCustomer.OnlyActive).When(False).Scope(TCustomer.WithLimit, [1000]).Count = 601), 'local scopes');
  Customers := TCustomer.OrderBy('name').Limit(3).Offset(1).Get; Text := ''; for Customer in Customers do Text := Text + IntToStr(Customer.Id) + ' '; Ok(Text = '100 1000 1001 ', 'order, limit, offset and for-in', Text);
  Ok((TCustomer.Latest('id').First.Id = 1201) and (Customers[0].Name = 'Customer 100') and (Customers.First.Id = 100) and (Customers.Last.Id = 1001), 'latest, first and last');
  Ok((TCustomer.Query.SumMoney('credit_limit') = 1234.56 + 1201 * 1202 / 2 - 1) and (TCustomer.Max('credit_limit').AsMoney = 1234.56) and (TCustomer.Where('id', 5).Value('name').AsText = 'Customer 5'), 'aggregates');
  Customer := TCustomer.Select(['id', 'name']).First; Ok(Customer.ToJson = '{"id":1,"name":"Maria"}', 'partial select', Customer.ToJson);
  Customer.Name := 'Maria 2'; Customer.Save; Ok(TCustomer.Find(1).Email = 'john@x.com', 'saving a partial select does not erase the rest'); Ok(not Customer.HasAttribute('email') and Customer.HasAttribute('name'), 'HasAttribute');
  Customer := TCustomer.SelectRaw('id, credit_limit * 2 as doubled').Where('id', 2).First; Ok((Customer.GetAttribute('doubled').AsMoney = 4) and (Customer.ToJson = '{"id":2,"doubled":4}'), 'computed column', Customer.ToJson);
  Ok((TCustomer.FirstWhere('id', 7).Id = 7) and (TCustomer.FindMany([3, 4]).Count = 2) and (TCustomer.Where('id', 9).Sole.Id = 9) and (TCustomer.WhereKey(5).First.Id = 5), 'firstWhere, findMany, sole and whereKey');

  Page := TCustomer.Where('active', False).OrderBy('id').Paginate(50, 3);
  Ok((Page.Total = 600) and (Page.LastPage = 12) and (Page.Items.Count = 50) and (Page.Items[0].Id = 202), 'paginate');
  Ok(Pos('{"current_page":3,"data":[{"id":202,', ObjectToJson(Page)) = 1, 'page JSON');
  Ok((TCustomer.Paginate.PerPage = 15) and (TCustomer.SimplePaginate(10).Items.Count = 10) and TCustomer.SimplePaginate(10).HasMorePages, 'default of 15 and simplePaginate');
  Text := ''; Count := 0; repeat CP := TCustomer.OrderByDesc('active').OrderBy('id').CursorPaginate(200, Text); Inc(Count, CP.Items.Count); Text := CP.NextCursor; until Text = '';
  CP := TCustomer.OrderByDesc('active').OrderBy('id').CursorPaginate(200, CP.PreviousCursor); Ok((Count = 1201) and (CP.Items.Count = 200) and (CP.Items[0].Id = 800), 'cursorPaginate', IntToStr(Count) + ' ' + IntToStr(CP.Items[0].Id));
  Query := TCustomer.OrderBy('id').Limit(300); Text := Query.ToJson; S2 := ObjectToJson(Query.Get);
  Ok(Text = S2, 'direct ToJson matches the one from the objects', Copy(Text, 1, 300) + #10 + Copy(S2, 1, 300));

  TCustomer.Chunk(500, Helper.Batch); Ok((Helper.Batches = 3) and (Helper.TotalSum = 1201 * 1202 div 2), 'chunk', IntToStr(Helper.TotalSum));
  Helper.TotalSum := 0; TCustomer.Where('id', 1).OrWhere('id', '>', 1195).ChunkById(2, Helper.Batch); Ok(Helper.TotalSum = 1 + 1196 + 1197 + 1198 + 1199 + 1200 + 1201, 'chunkById with or');
  Helper.TotalSum := 0; TCustomer.Where('id', '<', 4).Each(Helper.One); Ok(Helper.TotalSum = 6, 'each');
  Count := 0; for Customer in TCustomer.Lazy(100) do begin Inc(Count, Customer.Id); if Customer.Id = 250 then Break; end; Ok(Count = 250 * 251 div 2, 'lazy with break');
  Count := 0; for Customer in TCustomer.Where('id', '<=', 300).LazyByIdDesc(100) do begin Inc(Count); Customer.Update(['invoice', 1]); end; Ok((Count = 300) and (TCustomer.Where('invoice', 1).Count = 300), 'lazyByIdDesc while updating');

  { --- bulk --- }
  Ok((TCustomer.Where('id', '<=', 10).Update(['invoice', 5]) = 10) and (Pos('`updated_at` = ?', Last) > 0), 'bulk update touches updated_at', Last);
  Flag := False; try TCustomer.Query.Update(['invoice', 5]); except on E: EQuery do Flag := True; end; Ok(Flag, 'update without where is refused');
  Flag := False; try TCustomer.Query.Delete; except on E: EQuery do Flag := True; end; Ok(Flag, 'delete without where is refused');
  TCustomer.Upsert([['id', 3, 'name', 'Three', 'email', '3@x.com'], ['id', 5000, 'name', 'Five thousand', 'email', '5000@x.com']], ['id'], ['name']);
  Ok((TCustomer.Find(3).Name = 'Three') and (TCustomer.Find(5000).CreatedAt > 0), 'upsert with dates'); TCustomer.Upsert([['id', 3, 'name', 'Three!']], ['id']); Ok(TCustomer.Find(3).Name = 'Three!', 'upsert without a column list');
  Ok((TCustomer.Delete([5000, 1201]) = 2) and (TCustomer.Find(5000) = nil), 'Delete by ids'); Ok(TCustomer.Where('id', '>', 1100).Delete = 100, 'bulk delete');

  { --- collection --- }
  Customers := TCustomer.Where('id', '<=', 10).OrderBy('id').Get;
  Ok((Customers.Filter(Par).Count = 5) and (Customers.Filter(Helper.IsOdd).Count = 5) and (Customers.Reject(Par).First.Id = 1) and (Customers.First(Par).Id = 2), 'filter and reject with a function and a method');
  Map := Customers.Map(Doubled); Ok((Map[9].AsInt = 20) and (Customers.Take(2).Map(Mini).AsString = '[{"n":"Maria 2"},{"n":"Customer 2"}]'), 'map');
  Ok((Customers.SortByDesc('id').First.Id = 10) and (Customers.SortBy('name')[0].Id = 10) and (Customers[0].Id = 1), 'sortBy leaves the original alone', IntToStr(Customers.SortBy('name')[0].Id));
  CurrentCustomers := Customers.GroupBy('active'); Ok((CurrentCustomers.Count = 2) and (CurrentCustomers[True].Count = 5) and (CurrentCustomers[False][0].Id = 2), 'groupBy');
  FoundCustomers := Customers.KeyBy('id'); Ok((FoundCustomers[7].Name = 'Customer 7') and (FoundCustomers[70] = nil), 'keyBy');
  Ok((Customers.Pluck('id')[3].AsInt = 4) and (Customers.Take(2).Pluck('name', 'id').AsString = '{"1":"Maria 2","2":"Customer 2"}') and (Customers.Take(3).Implode('id', '-') = '1-2-3'), 'pluck and implode');
  Ok((Customers.Sum('id') = 55) and (Customers.Avg('id') = 5.5) and (Customers.Min('id').AsInt = 1) and (Customers.Max('credit_limit').AsMoney = 1234.56) and (Customers.SumMoney('credit_limit') = 1234.56 + 54), 'sum, avg, min and max');
  Ok((Customers.Unique('active').Count = 2) and (Customers.Where('id', '>', 7).Count = 3) and (Customers.WhereIn('id', [1, 50]).Count = 1) and (Customers.WhereNull('birth').Count = 9), 'unique and where in memory');
  Ch := Customers.Chunk(4); Ok((Length(Ch) = 3) and (Ch[2].Count = 2) and (Customers.Skip(8).Count = 2) and (Customers.Take(-3).First.Id = 8) and (Customers.Reverse.First.Id = 10), 'chunk, skip, take and reverse');
  L2 := Customers.Only([1, 2, 3]); Ok((Customers.Except_([1]).Count = 9) and (Customers.Diff(L2).Count = 7) and (Customers.Intersect(L2).Count = 3) and (Customers.Merge(L2).Count = 10) and (Length(Customers.ModelKeys) = 10), 'only, except, diff, intersect, merge and modelKeys');
  Ok(Customers.Contains(5) and not Customers.Contains(11) and Customers.Contains(L2[0]) and Customers.Contains('name', 'Customer 5') and (Customers.Find(4).Id = 4) and Customers.IsNotEmpty and not Customers.IsEmpty, 'contains and find');
  Ok((L2.ToQuery.Update(['invoice', 8]) = 3) and (L2.Fresh[0].Invoice = 8), 'toQuery and fresh');
  Ok(L2.MakeHidden(['name']).MakeVisible(['password'])[0].ToJson.IndexOf('"password"') > 0, 'makeHidden and makeVisible');
  Ok(TCustomer.Find(1).SetVisible(['id']).ToJson = '{"id":1}', 'setVisible');
  Json := TCustomer.Where('id', '<', 3).Pluck('name', 'id'); Ok(Json.Find('2').AsString = 'Customer 2', 'pluck on the query');

  { --- route --- }
  Ok((TCustomer.ResolveRouteBinding('5', '') as TCustomer).Id = 5, 'route binding');
  Ok((TCustomer.ResolveRouteBinding('5abc', '') = nil) and (TCustomer.ResolveRouteBinding('0', '') = nil) and (TCustomer.ResolveRouteBinding('', '') = nil) and (TCustomer.ResolveRouteBinding('$5', '') = nil), 'invalid value finds nothing');
  Ok(((TCustomer.ResolveRouteBinding('7@x.com', 'email') as TCustomer).Id = 7) and (TCustomer.GetRouteKeyName = 'id') and (TInvoice.GetRouteKeyName = 'code') and (Customers[4].GetRouteKey = '5'), 'binding by another field');
end;

{ a query with WithTrashed still only sets the deleted date; OnlyTrashed is already a filter }
procedure Loose;
var Invoice: TInvoice;
begin
  Invoice := TInvoice.New(['title', 'release']);
  TInvoice.WithTrashed.Where('uuid', Invoice.Uuid).Delete;
  Ok((TInvoice.Find(Invoice.Uuid) = nil) and (TInvoice.WithTrashed.Where('uuid', Invoice.Uuid).Count = 1), 'WithTrashed.Delete is a soft delete');
  Ok((TInvoice.OnlyTrashed.Restore = 1) and (TInvoice.Find(Invoice.Uuid) <> nil), 'OnlyTrashed.Restore without Where');
  TInvoice.Where('uuid', Invoice.Uuid).Delete; Ok((TInvoice.OnlyTrashed.ForceDelete = 1) and (TInvoice.WithTrashed.Where('uuid', Invoice.Uuid).Count = 0), 'OnlyTrashed.ForceDelete empties the trash');
end;

procedure Events;
var U1, U2, L1, L2: string; Invoice, CurrentInvoice: TInvoice; Flag: Boolean; I: Integer; Order: TOrder;
begin
  TInvoice.Observe(TInvoiceObserver);
  Journal := ''; Invoice := TInvoice.New(['title', 'one']); Ok(Journal = 'saving creating obs:creating created obs:created saved ', 'events on create', Journal);
  Ok((Length(Invoice.Uuid) = 36) and (Invoice.Uuid[15] = '7') and (Invoice.Uuid[20] in ['8', '9', 'a', 'b']) and (Length(Invoice.Code) = 36) and (Invoice.Code <> Invoice.Uuid) and (Invoice.MadeAt > 0), 'uuid v7 generated', Invoice.Uuid);
  Journal := ''; CurrentInvoice := TInvoice.Find(Invoice.Uuid); Ok((CurrentInvoice.Title = 'one') and (Journal = 'retrieved '), 'find by text key'); CurrentInvoice.Title := 'two'; Journal := ''; CurrentInvoice.Save; Ok(Journal = 'saving updating updated saved ', 'events on update', Journal);
  Journal := ''; CurrentInvoice.Save; Ok(Journal = 'saving saved ', 'no changes, only saving and saved', Journal);
  Journal := ''; CurrentInvoice.Delete; Ok((Journal = 'deleting trashed deleted obs:deleted ') and CurrentInvoice.Trashed and CurrentInvoice.Exists and (TInvoice.Count = 0) and (TInvoice.WithTrashed.Count = 1) and (TInvoice.OnlyTrashed.Count = 1), 'soft delete', Journal);
  Journal := ''; CurrentInvoice.Restore; Ok((Pos('restoring saving updating updated', Journal) = 1) and (Pos('restored', Journal) > 0) and (TInvoice.Count = 1) and not CurrentInvoice.Trashed, 'restore', Journal);
  Journal := ''; CurrentInvoice.ForceDelete; Ok((Journal = 'forceDeleting deleting deleted obs:deleted forceDeleted ') and not CurrentInvoice.Exists and (TInvoice.WithTrashed.Count = 0), 'forceDelete', Journal);
  Loose;
  Invoice := TInvoice.Make(['title', 'forbidden']); Ok(not Invoice.Save and not Invoice.Exists, 'event cancels Save'); Invoice := TInvoice.Make(['title', 'blocked']); Ok(not Invoice.Save and not Invoice.SaveOrFail and (TInvoice.Count = 0), 'observer cancels Save');
  Journal := ''; WithoutEvents(Silently); Ok((Journal = '') and (TInvoice.WithTrashed.Count = 1), 'WithoutEvents'); Invoice := TInvoice.First; Invoice.Title := 'x'; Journal := ''; Invoice.SaveQuietly; Invoice.DeleteQuietly; Invoice.RestoreQuietly; Ok(Journal = '', 'SaveQuietly and DeleteQuietly', Journal);
  Invoice.Replicate; Ok(Pos('replicating', Journal) > 0, 'replicating');
  TInvoice.Observe(TInvoiceAfter); Journal := ''; Db.Transaction(Helper.CreateInvoice); Ok(Pos('finish after:in the transaction', Journal) > 0, 'observer after commit', Journal);
  Journal := ''; try Db.Transaction(Helper.CreateInvoiceFailure); except end; Ok(Pos('after', Journal) = 0, 'rollback discards the event', Journal);
  Journal := ''; TInvoice.New(['title', 'release']); Ok(Pos('after:release saved', Journal) > 0, 'runs right away outside a transaction', Journal);

  { --- global scope --- }
  TInvoice.New(['title', 'a', 'owner', 1]); TInvoice.New(['title', 'b', 'owner', 2]); TInvoice.New(['title', 'c', 'owner', -1]); CurrentOwner := 1;
  Ok((TInvoice.Count = 2) and (TInvoice.Where('title', 'b').OrWhere('title', 'a').Count = 1) and (TInvoice.WithoutGlobalScope('owner').Count = 6) and (TInvoice.All.Count = 2), 'global scope with OR does not leak', IntToStr(TInvoice.Count) + ' ' + TInvoice.Where('title', 'b').OrWhere('title', 'a').ToRawSql);
  Ok((TInvoice.Where('title', '<>', 'z').Update(['title', 'z']) = 2) and (TInvoice.Find(TInvoice.WithoutGlobalScopes.Where('owner', 2).Value('uuid')) = nil), 'global scope in update and find'); CurrentOwner := 0;
  Ok((TInvoice.Where('owner', 2).Value('title').AsText = 'b'), 'rows outside the scope were kept');
  TInvoice.Where('owner', 2).Delete; Ok((TInvoice.Where('owner', 2).Count = 0) and (TInvoice.Where('owner', 2).Restore = 1) and (TInvoice.Where('owner', 2).Count = 1), 'bulk delete and restore');
  Invoice := TInvoice.Where('owner', 2).First; Ok((TInvoice.ResolveRouteBinding(Invoice.Code, '') as TInvoice).IsSame(Invoice), 'route by RouteKey'); Invoice.Delete;
  Ok((TInvoice.ResolveRouteBinding(Invoice.Code, '') = nil) and (TInvoice.ResolveSoftDeletableRouteBinding(Invoice.Code, '') <> nil), 'route and soft delete');

  { --- pruning --- }
  for I := 1 to 5 do TInvoice.New(['title', 'old']); TInvoice.Where('title', 'old').First.Delete; Journal := '';
  Ok((PruneModels([TInvoice]) = 5) and (Pos('pruning', Journal) > 0) and (TInvoice.WithTrashed.Where('title', 'old').Count = 0), 'prune deletes for good, with events');
  Flag := False; try TCustomer.Prune; except on EModel do Flag := True; end; Ok(Flag, 'prune on a model without Prunable raises');

  Order := TOrder.New(['customer_id', 1, 'total', 10.1]); Ok((Order.Status = fresh) and (Pos('"summary":"Order ', Order.ToJson) > 0) and (Pos('"removed_at":null', Order.ToJson) > 0), 'accessor in Appends', Order.ToJson);
  Order.Delete; Ok((TOrder.Count = 0) and Order.Trashed and (Pos('Z"', Order.ToJson) > 0), 'soft delete with a plain TDateTime and a UTC date'); Order.ForceDelete;
  Flag := True; U1 := ''; L1 := ''; for I := 1 to 5000 do begin U2 := NewUuid7; L2 := NewUlid; Flag := Flag and (CompareStr(U1, U2) < 0) and (CompareStr(L1, L2) < 0); U1 := U2; L1 := L2; end; Ok(Flag and (Length(NewUlid) = 26), 'uuid v7 and ulid in order', NewUlid);
end;

procedure Measure;
var Started: QWord; I: Integer; Text: string;
begin
  for I := 1 to 3 do
  begin
  Started := GetTickCount64; for Started := Started to Started do ;
  Started := GetTickCount64; while GetTickCount64 = Started do ; Started := GetTickCount64;
  Queries := 0; while Queries < 20000 do begin BeginScope; TCustomer.Find(1 + Queries mod 1000); Inc(Queries); EndScope; end; WriteLn('      Find: ', (GetTickCount64 - Started) / 20:0:1, ' us');
  Started := GetTickCount64; Queries := 0; while Queries < 3000 do begin BeginScope; TCustomer.Limit(100).Get; Inc(Queries); EndScope; end; WriteLn('      Get of 100: ', (GetTickCount64 - Started) / 3:0:1, ' us');
  Started := GetTickCount64; Queries := 0; while Queries < 3000 do begin BeginScope; Text := TCustomer.Limit(100).ToJson; Inc(Queries); EndScope; end; WriteLn('      ToJson of 100: ', (GetTickCount64 - Started) / 3:0:1, ' us');
  end;
end;

var
  Cfg: TDbConfig; I: Integer;
begin
  SetMultiByteConversionCodePage(CP_UTF8);
  Db.ConfigureFromEnv; Cfg := Db.Config; Cfg.MaxConns := 4; Cfg.PoolTimeoutMs := 5000; Db.Configure(Cfg);
  Helper := THelp.Create;
  BeginScope;
  if ParamStr(1) = 'bench' then Measure
  else
  begin
    Tables;
    { several threads building the descriptions at the same time, on first use }
    I := Run(2, 8, 1); Ok(I = 0, 'descriptions built by 8 threads at once', Last);
    Db.Listen(Account);
    Db.Disconnect;
    Save; Kinds; RunQuery; Events;
    I := Run(1, 8, 100); Ok(I = 0, '800 create/update/relate/delete cycles in 8 threads', Last);
    I := Run(0, 16, 200); Ok((I = 0) and (Db.Stats.Open <= 4), '16 threads on 4 connections', Last);
    Ok(Db.Stats.Idle = Db.Stats.Open, 'all connections were returned');
    Journal := '';
  end;
  EndScope;
  Helper.Free;
  ReleaseThreadScope;
  if ParamStr(1) <> 'bench' then WriteLn(Failures, ' failure(s)');
  if Failures > 0 then Halt(1);
end.
