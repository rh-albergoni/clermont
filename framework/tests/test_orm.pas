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
    class procedure Configure(M: TModelInfo); override;
  public
    class procedure OnlyActive(Q: TQuery<TCustomer>); static;
    class procedure WithLimit(Q: TQuery<TCustomer>; const Args: array of TDbValue); static;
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
    class procedure Configure(M: TModelInfo); override;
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
    procedure SetViaMethod(const V: string);
  protected
    class procedure Configure(M: TModelInfo); override;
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
    class procedure Configure(M: TModelInfo); override;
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
    class procedure OnlyFromOwner(Q: TQuery<TInvoice>); static;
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
    procedure Creating(N: TInvoice); override;
    procedure Created(N: TInvoice); override;
    procedure Deleted(N: TInvoice); override;
  end;
  TInvoiceAfter = class(TObserver<TInvoice>)
  public
    function AfterCommit: Boolean; override;
    procedure Created(N: TInvoice); override;
  end;

  { same table, with column aliases and no Fillable }
  TClosed = class;
  TClosed = class(TModel<TClosed>)
  private
    FCod: Int64; FLabel: string;
  protected
    class procedure Configure(M: TModelInfo); override;
  published
    property Cod: Int64 read FCod write FCod;
    property Caption: string read FLabel write FLabel;
  end;

  THelp = class
    TotalSum: Int64; Batches: Integer; Id: Int64;
    procedure Batch(L: TCollection<TCustomer>);
    procedure One(C: TCustomer);
    procedure CreateInvoice;
    procedure CreateInvoiceFailure;
    function IsOdd(C: TCustomer): Boolean;
  end;

  TRobot = class(TThread)
    Mode, N: Integer; Error: string;
    procedure Execute; override;
  end;

var
  Failures: Integer = 0;
  Queries: Integer = 0;
  Last, Journal: string;
  Alone: Boolean = True;
  CurrentOwner: Int64 = 0;
  A: THelp;

procedure Ok(C: Boolean; const N: string; const Extra: string = '');
begin
  if C then WriteLn('ok    ', N)
  else begin WriteLn('FAILURE ', N, '  ', Extra); Inc(Failures); end;
end;
procedure Account(const Q: TQueryExecuted); begin { global string: single thread only }
  if Alone then begin Inc(Queries); Last := Q.Sql; end; end;

class procedure TCustomer.Configure(M: TModelInfo);
begin
  M.Table('e_customers'); M.Hidden(['Password']);
  M.Fillable(['name', 'email', 'credit_limit', 'invoice', 'active', 'birth']);
end;
class procedure TCustomer.OnlyActive(Q: TQuery<TCustomer>); begin Q.Where('active', True); end;
class procedure TCustomer.WithLimit(Q: TQuery<TCustomer>; const Args: array of TDbValue); begin Q.Where('credit_limit', '>', Args[0]); end;
class procedure TOrder.Configure(M: TModelInfo); begin M.Table('e_orders'); M.SoftDeletes('RemovedAt'); M.Unguarded; M.Appends(['summary']); end;
function TOrder.GetSummary: string; begin Result := 'Order ' + IntToStr(FId); end;

class procedure TAll.Configure(M: TModelInfo);
begin
  M.Table('e_everything'); M.Unguarded;
  M.Nullable<Int64>('Null', TAll(nil).FNull); M.Nullable<string>('NullText', TAll(nil).FNullText); M.Nullable<TDateTime>('NullDate', TAll(nil).FNullDate);
  M.Nullable<TDate>('NullDay', TAll(nil).FNullDay); M.Nullable<Boolean>('NullBool', TAll(nil).FNullBool); M.Nullable<Currency>('NullValue', TAll(nil).FNullValue);
  M.Nullable<Double>('NullReal', TAll(nil).FNullReal); M.Nullable<TStatus>('NullEnum', TAll(nil).FNullEnum);
  M.Casts(['Password', 'hashed', 'Secret', 'encrypted', 'Price', 'decimal:2', 'Moment', 'datetime:d/m/Y H:i']);
  M.Default('Text', 'default'); M.Default('State', 'paid');
end;
function TAll.GetViaMethod: string; begin Result := FSaved; end;
procedure TAll.SetViaMethod(const V: string); begin FSaved := UpperCase(V); end;

class procedure TInvoice.Configure(M: TModelInfo);
begin
  M.Table('e_invoices'); M.PrimaryKey('Uuid'); M.HasUuids; M.HasUuids(['Code']); M.Fillable(['title', 'owner']);
  M.Timestamps('MadeAt', 'ChangedAt'); M.Nullable<TDateTime>('DeletedAt', TInvoice(nil).FDeletedAt); M.SoftDeletes; M.RouteKey('code');
  AddGlobalScope(M, 'owner', OnlyFromOwner);
end;
class procedure TInvoice.OnlyFromOwner(Q: TQuery<TInvoice>); begin if CurrentOwner > 0 then Q.Where('owner', CurrentOwner).OrWhere('owner', -1); end;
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
procedure TInvoiceObserver.Creating(N: TInvoice); begin Journal := Journal + 'obs:creating '; if N.Title = 'blocked' then CancelEvent; end;
procedure TInvoiceObserver.Created(N: TInvoice); begin Journal := Journal + 'obs:created '; end;
procedure TInvoiceObserver.Deleted(N: TInvoice); begin Journal := Journal + 'obs:deleted '; end;
function TInvoiceAfter.AfterCommit: Boolean; begin Result := True; end;
procedure TInvoiceAfter.Created(N: TInvoice); begin Journal := Journal + 'after:' + N.Title + ' '; end;
class procedure TClosed.Configure(M: TModelInfo); begin M.Table('e_closed'); M.Column('Cod', 'internal_code'); M.PrimaryKey('Cod'); M.WithoutIncrementing; end;

function FazHash(const S: string): string; begin Result := 'H:' + S; end;
function IsHash(const S: string): Boolean; begin Result := Copy(S, 1, 2) = 'H:'; end;
function Cipher(const S: string): string; var I: Integer; begin Result := 'C:'; for I := Length(S) downto 1 do Result := Result + S[I]; end;
function Decrypt(const S: string): string; var I: Integer; begin if Copy(S, 1, 2) <> 'C:' then raise Exception.Create('not encrypted'); Result := ''; for I := Length(S) downto 3 do Result := Result + S[I]; end;

procedure THelp.Batch(L: TCollection<TCustomer>); var C: TCustomer; begin Inc(Batches); for C in L do Inc(TotalSum, C.Id); end;
procedure THelp.One(C: TCustomer); begin Inc(TotalSum, C.Id); end;
function THelp.IsOdd(C: TCustomer): Boolean; begin Result := Odd(C.Id); end;
procedure THelp.CreateInvoice; begin TInvoice.New(['title', 'in the transaction']); Journal := Journal + 'finish '; end;
procedure THelp.CreateInvoiceFailure; begin TInvoice.New(['title', 'undone']); raise Exception.Create('x'); end;
function Par(C: TCustomer): Boolean; begin Result := not Odd(C.Id); end;
function Doubled(C: TCustomer): TDbValue; begin Result := C.Id * 2; end;
function Mini(C: TCustomer): TJson; begin Result := Obj(['n', C.Name]); end;
procedure Silently; begin TInvoice.New(['title', 'quiet']); end;

procedure TRobot.Execute;
var I: Integer; C: TCustomer; L: TCollection<TCustomer>;
begin
  try
    for I := 1 to N do
    begin
      BeginScope;
      try
        case Mode of
          0: begin
               L := TCustomer.Where('id', '>', 0).Include('orders').Limit(3).Get;
               if (L.Count <> 3) or (L[0].Orders = nil) then raise Exception.Create('count');
               if Pos('"name"', L.ToJson) = 0 then raise Exception.Create('json');
             end;
          1: begin
               C := TCustomer.New(['name', 'Robot', 'credit_limit', I]);
               C.CreditLimit := C.CreditLimit + 1; C.Save;
               if TCustomer.Find(C.Id).CreditLimit <> I + 1 then raise Exception.Create('value');
               TOrder.New(['customer_id', C.Id, 'total', 5]); C.Load('orders');
               if C.Orders[0].Total <> 5 then raise Exception.Create('order');
               C.Orders[0].ForceDelete; C.Delete;
             end;
          2: if TClosed.Where('cod', 1).Count + TInvoice.Where('title', 'none').Count + TAll.Query.Count < 0 then ;
        end;
      finally EndScope; end;
    end;
  except on E: Exception do Error := E.ClassName + ': ' + E.Message; end;
  ReleaseThreadScope;
end;

function Run(Mode, Qty, N: Integer): Integer;
var R: array of TRobot; I: Integer;
begin
  Alone := False;
  Result := 0; SetLength(R, Qty);
  for I := 0 to Qty - 1 do begin R[I] := TRobot.Create(True); R[I].Mode := Mode; R[I].N := N; R[I].Start; end;
  for I := 0 to Qty - 1 do begin R[I].WaitFor; if R[I].Error <> '' then begin Inc(Result); Last := R[I].Error; end; R[I].Free; end;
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
var C, C2: TCustomer; P: TOrder; I: Integer; S: string; B: Boolean; J: TJson; D: TDateTime;
begin
  C := TCustomer.Create; C.Name := 'John 😀 "quotes"'; C.Email := 'john@x.com'; C.Password := 'secret'; C.CreditLimit := 1234.56; C.Active := True;
  Ok(not C.Exists and C.Save and (C.Id = 1) and C.Exists and not C.IsDirty and C.WasRecentlyCreated and (C.ResponseStatus = 201), 'insert fills in the key');
  Ok(C.CreatedAt > Now - 1 / 1440, 'automatic created_at');
  C2 := TCustomer.Find(1);
  Ok((C2.Name = C.Name) and (C2.CreditLimit = 1234.56) and C2.Active and (C2.CreatedAt = C.CreatedAt) and (C2.Birth = 0) and (C2.ResponseStatus = 200), 'reads back what it wrote');
  I := Queries; C2.Save; Ok(Queries = I, 'Save without changes does not hit the database');
  C2.Name := 'Maria'; Ok(C2.IsDirty('name') and C2.IsClean('email') and C2.IsDirty(['email', 'name']) and (C2.GetOriginal('name').AsText = C.Name) and (C2.GetDirty.AsString = '{"name":"Maria"}'), 'IsDirty, IsClean, GetOriginal and GetDirty');
  C2.Save; Ok(Pos('SET `name` = ?', Last) > 0, 'UPDATE only what changed', Last);
  Ok(C2.WasChanged('name') and not C2.WasChanged('email') and (C2.GetChanges.Find('name').AsString = 'Maria') and (C2.GetPrevious.Find('name').AsString = C.Name) and C2.IsClean, 'WasChanged, GetChanges and GetPrevious');
  C.Refresh; Ok(C.Name = 'Maria', 'Refresh'); Ok((C.Fresh.Name = 'Maria') and (C.Fresh <> C) and C.IsSame(C2) and C.IsNot(nil), 'Fresh, IsSame and IsNot');
  Ok(C.IsNull('birth') and not C.IsNull('name'), 'IsNull');
  C.Birth := EncodeDate(1988, 2, 29); C.Invoice := 9.75; C.Save; C2 := TCustomer.Find(1);
  Ok((C2.Birth = EncodeDate(1988, 2, 29)) and (C2.Invoice = 9.75), 'date and double');
  C2.SetNull('invoice'); C2.Save; Ok(Db.Scalar('select invoice from e_customers').IsNull, 'SetNull saves NULL');
  C2.Update(['invoice', 0]); Ok((Db.Scalar('select invoice from e_customers').AsFloat = 0) and not Db.Scalar('select invoice from e_customers').IsNull, 'Update with zero on a null field saves zero');
  C2.Update(['invoice', nil]);
  S := C2.ToJson;
  Ok((Pos('secret', S) = 0) and (Pos('"invoice":null', S) > 0) and (Pos('"birth":"1988-02-29"', S) > 0) and (Pos('orders', S) = 0), 'JSON: hidden field, null, date and relation not loaded', S);
  C2.Id := 50; B := False; try C2.Save; except on E: EModel do B := True; end; Ok(B, 'does not let you change the key');

  { --- mass assignment --- }
  C := TCustomer.New(ParseJson('{"name":"Anna","credit_limit":10.5,"password":"hack","id":99,"active":true,"birth":"2000-01-02"}'));
  Ok((C.Id = 2) and (C.Password = '') and (C.CreditLimit = 10.5) and (C.Birth = EncodeDate(2000, 1, 2)), 'New from JSON respects Fillable');
  Ok(C.Update(ParseJson('{"name":"Anna 2"}')) and (TCustomer.Find(2).Name = 'Anna 2'), 'Update from JSON');
  TCustomer.PreventSilentlyDiscardingAttributes; B := False; try C.Fill(['password', 'x']); except on EMassAssignment do B := True; end; TCustomer.PreventSilentlyDiscardingAttributes(False);
  Ok(B, 'strict mode reports a field outside Fillable'); C.Fill(['password', 'x']); Ok(C.Password = '', 'outside strict mode, ignores it');
  B := False; try TClosed.Make(['caption', 'x']); except on EMassAssignment do B := True; end; Ok(B, 'without Fillable, mass assignment is an error');
  C.ForceFill(['password', 'forced']); Ok(C.Password = 'forced', 'ForceFill');
  I := 0;
  try C.Fill(['credit_limit', 'abc']); except on E: EAttribute do if E.Status = 422 then Inc(I); end;
  try C.Fill(['birth', '31/12/2020']); except on E: EAttribute do Inc(I); end;
  try C.Fill(ParseJson('{"name":["x"]}')); except on E: EAttribute do Inc(I); end;
  try C.Fill(ParseJson('{"active":"maybe"}')); except on E: EAttribute do Inc(I); end;
  try C.Fill(ParseJson('{"credit_limit":99999999999999999999}')); except on E: EAttribute do Inc(I); end;
  try TOrder.Make(['status', 'xyz']); except on E: EAttribute do Inc(I); end;
  try TOrder.Make(['customer_id', '12a']); except on E: EAttribute do Inc(I); end;
  Ok(I = 7, 'wrong type becomes 422', IntToStr(I)); C.Refresh;
  D := EncodeDate(2026, 1, 2) + EncodeTime(12, 0, 0, 0); P := TOrder.Make(['removed_at', '2026-01-02T12:00:00.000Z']);
  Ok(Abs(P.RemovedAt - (D + AppUtcOffset(D) / 1440)) < 1 / 864000, 'a date with a time zone becomes local time');
  Ok(TCustomer.Make(['name', 'x']).Exists = False, 'Make does not save');
  Ok(Db.Scalar('select email from e_customers where id = 2').IsNull and (Pos('"email":null', TCustomer.Find(2).ToJson) > 0), 'text nobody filled in keeps the column default');

  { --- find or create --- }
  C := TCustomer.FirstOrCreate(['email', 'fresh@x.com'], ['name', 'Fresh']); Ok(C.WasRecentlyCreated and (C.Name = 'Fresh'), 'FirstOrCreate creates');
  C := TCustomer.FirstOrCreate(['email', 'fresh@x.com'], ['name', 'Other']); Ok(not C.WasRecentlyCreated and (C.Name = 'Fresh'), 'FirstOrCreate finds');
  C := TCustomer.UpdateOrCreate(['email', 'fresh@x.com'], ['name', 'Other']); Ok((C.Name = 'Other') and (TCustomer.Where('email', 'fresh@x.com').Count = 1), 'UpdateOrCreate');
  C := TCustomer.CreateOrFirst(['email', 'fresh@x.com'], ['name', 'Zz']); Ok((C.Name = 'Other') and C.Exists, 'CreateOrFirst on a duplicate key finds it');
  C := TCustomer.FirstOrNew(['email', 'unguarded@x.com'], ['name', 'Unguarded']); Ok(not C.Exists and (C.Name = 'Unguarded') and (C.Email = 'unguarded@x.com'), 'FirstOrNew');
  Ok(TCustomer.FindOrNew(999).Exists = False, 'FindOrNew');
  C := TCustomer.Find(2).Replicate; C.Email := 'copy@x.com'; C.Save; Ok((C.Id > 2) and (C.Name = 'Anna 2') and (C.CreditLimit = 10.5), 'Replicate'); C.Delete;
  C := TCustomer.Find(2); C.Increment('credit_limit', 2.25); C.Decrement('invoice'); C.Refresh; Ok((C.CreditLimit = 12.75) and (C.Invoice = -1), 'Increment and Decrement on the object', CurrToStr(C.CreditLimit)); Ok(C.IsClean, 'and it stays clean');
  Db.Execute('update e_customers set updated_at = ''2020-01-01'' where id = 2'); C.Refresh; C.Touch; Ok(TCustomer.Find(2).UpdatedAt > Now - 1, 'Touch');
  C.Name := 'Transactional'; Ok(C.SaveOrFail and not Db.InTransaction and (TCustomer.Find(2).Name = 'Transactional'), 'SaveOrFail');

  { --- database errors --- }
  C := TCustomer.Create; C.Name := 'x'; C.Email := 'john@x.com'; B := False;
  try C.Save; except on E: EDbDuplicate do B := True; end; Ok(B and not C.Exists, 'duplicate becomes EDbDuplicate');
  B := False; try TOrder.New(['customer_id', 999]); except on E: EDbForeignKey do B := True; end; Ok(B, 'invalid FK becomes EDbForeignKey');
  P := TOrder.Create; P.Save; Ok(Db.Scalar('select customer_id from e_orders where id=?', DbParams([P.Id])).IsNull, 'zero FK saves NULL');
  TOrder.AllRows.ForceDelete;
  B := False; try TCustomer.FindOrFail(999); except on E: EModelNotFound do B := E.Status = 404; end; Ok(B, 'FindOrFail = 404');
  Ok(TCustomer.Find(999) = nil, 'Find returns nil');
  C := TCustomer.Find(2); TCustomer.Where('id', 2).ForceDelete; B := False; try C.Name := 'zz'; C.Save; except on EModelNotFound do B := True; end; Ok(B, 'saving a record that is gone = 404');
  J := TCustomer.Find(1).GetOriginal; Ok((J.Find('name').AsString = 'Maria') and (J.Find('id').AsString = '1'), 'full GetOriginal');
  Ok(Db.Stats.Open = 1, 'errors do not leak connections', IntToStr(Db.Stats.Open));
end;

procedure Kinds;
var T, U: TAll; S: string; D: TDateTime; B: Boolean; N: TNullable<Int64>;
begin
  T := TAll.Create; Ok((T.Text = 'default') and (T.State = paid), 'initial values from M.Default');
  HashMake := nil; T.Password := 'abc'; B := False; try T.Save; except on EModel do B := True; end; Ok(B, 'hashed without a hook warns');
  HashMake := FazHash; HashIsHashed := IsHash; EncryptValue := Cipher; DecryptValue := Decrypt;
  D := EncodeDate(2026, 3, 4) + EncodeTime(5, 6, 0, 0);
  T.Secret := 'card'; T.Price := 10.5; T.Moment := D; T.Int := -7; T.Small := 200; T.ViaMethod := 'hi'; T.Options := Obj(['theme', 'blue', 'list', ListOf([1, 2])]); T.Save;
  Ok((T.Password = 'H:abc') and (Db.Scalar('select password from e_everything').AsText = 'H:abc'), 'cast hashed');
  Ok((T.Secret = 'card') and (Db.Scalar('select secret from e_everything').AsText = 'C:drac'), 'cast encrypted');
  U := TAll.Find(T.Id);
  Ok((U.Secret = 'card') and U.IsClean and (U.Int = -7) and (U.Small = 200) and (U.ViaMethod = 'HI') and (U.State = paid) and (U.Options.Find('list')[1].AsString = '2'), 'round trip of every type');
  Ok(U.Null.IsNull and U.NullText.IsNull and U.NullDate.IsNull and U.NullDay.IsNull and U.NullBool.IsNull and U.NullValue.IsNull and U.NullReal.IsNull, 'TNullable starts null and comes back null');
  S := U.MakeHidden(['id']).ToJson;
  Ok(S = '{"null":null,"text":"default","null_text":null,"int":-7,"small":200,"null_date":null,"null_day":null,"null_bool":null,"null_value":null,"null_real":null,"null_enum":null,"password":"H:abc","secret":"card","price":"10.50","moment":"04/03/2026 05:06","options":{"list":[1,2],"theme":"blue"},"state":"paid","via_method":"HI"}', 'JSON with nulls, decimal:2, date format and json', S);
  U.Null := 0; U.NullText := ''; U.NullBool := False; U.NullValue := 0; U.NullReal := 0; U.NullEnum := canceled; U.NullDate := D; U.NullDay := EncodeDate(2026, 5, 6); U.Save;
  U := TAll.Find(U.Id); Ok(U.Null.HasValue and (U.Null.Value = 0) and U.NullText.HasValue and U.NullBool.HasValue and not U.NullBool.Value and (U.NullValue.Value = 0) and (U.NullDate.Value = D) and (U.NullEnum.Value = canceled) and (Db.Scalar('select null_enum from e_everything').AsText = 'canceled') and (U.NullDay.Value = EncodeDate(2026, 5, 6)), 'zero, empty and false are not null');
  U.Null := nil; U.NullText := nil; Ok(U.IsDirty('null') and U.IsDirty('null_text') and not U.IsDirty('null_bool'), 'going back to nil is a change'); U.Save;
  Ok(Db.Table('e_everything').WhereNull('null').WhereNull('null_text').WhereNotNull('null_bool').Count = 1, 'nil saves NULL');
  U.Fill(ParseJson('{"null":5,"null_text":null,"options":{"a":[true]},"null_bool":true}')); Ok((U.Null.Value = 5) and U.NullText.IsNull and U.NullBool.Value and (U.Options.AsString = '{"a":[true]}') and U.IsDirty('options'), 'Fill on nullable and json');
  U.Save; U := TAll.Find(U.Id); Ok(U.IsClean and (U.Options.AsString = '{"a":[true]}'), 'json just read is not dirty');
  U.Options := nil; U.Save; Ok(Db.Scalar('select options from e_everything').IsNull, 'nil json saves NULL');
  N := 5; Ok((TAll.Where('null', N).Count = 1) and (TAll.Where('null', U.Null).Count = 1), 'TNullable as a query value');
  Ok(TAll.Query.ToJson = ObjectToJson(TAll.All), 'direct ToJson matches the one from the objects', TAll.Query.ToJson);
  U.Password := 'fresh'; U.Save; S := U.Password; U.Text := 'z'; U.Save; Ok((S = 'H:fresh') and (U.Password = S), 'the hash is not made again');
end;

procedure RunQuery;
var C: TCustomer; L, L2: TCollection<TCustomer>; I: Integer; S, S2: string; B: Boolean; P: TPage<TCustomer>; Q: TQuery<TCustomer>; V: TDbValues; J: TJson; G: TCollection<TCustomer>.TGroups; Ch: TCollection<TCustomer>.TChunks;
    K: TCollection<TCustomer>.TKeyed; CP: TCursorPage<TCustomer>; N: Integer;
begin
  Db.Statement('DELETE FROM e_customers WHERE id > 1'); Db.Statement('ALTER TABLE e_customers AUTO_INCREMENT = 2');
  L := TCollection<TCustomer>.Create;
  for I := 2 to 1201 do begin C := TCustomer.Create; C.Name := 'Customer ' + IntToStr(I); C.Email := IntToStr(I) + '@x.com'; C.CreditLimit := I; C.Active := Odd(I); L.Add(C); end;
  I := Queries; TCustomer.InsertMany(L); Ok((TCustomer.Count = 1201) and (Queries - I = 4), 'InsertMany 1200 in 3 statements', IntToStr(Queries - I));
  Ok(TCustomer.Where('active', True).Where('credit_limit', '>', 1000).Count = 102, 'chained where');
  Ok(TCustomer.Where('id', 1).OrWhere('id', 2).Get.Count = 2, 'or');
  Ok(TCustomer.Where('active', True).WhereGroup.Where('id', 3).OrWhere('id', 4).EndGroup.Count = 1, 'group');
  Ok((TCustomer.WhereIn('id', [1, 2, 3, 4, 5]).Count = 5) and (TCustomer.WhereIn('id', []).Count = 0) and (TCustomer.WhereNotIn('id', [1, 2]).Count = 1199), 'where in');
  Ok(TCustomer.WhereBetween('credit_limit', 10, 19.99).Count = 10, 'between');
  Ok(TCustomer.Where('Name', 'Maria').Exists, 'the property name works too');
  Ok(TCustomer.Where('name', '''; drop table e_customers; --').Count = 0, 'injection in the value does not work');
  B := False; try TCustomer.OrderBy('id; drop table x').Get; except on E: EQuery do B := True; end; Ok(B, 'injection in the name is rejected');
  Ok((TCustomer.Query.Scope(TCustomer.OnlyActive).Scope(TCustomer.WithLimit, [1000]).Count = 102) and (TCustomer.Scope(TCustomer.OnlyActive).When(False).Scope(TCustomer.WithLimit, [1000]).Count = 601), 'local scopes');
  L := TCustomer.OrderBy('name').Limit(3).Offset(1).Get; S := ''; for C in L do S := S + IntToStr(C.Id) + ' '; Ok(S = '100 1000 1001 ', 'order, limit, offset and for-in', S);
  Ok((TCustomer.Latest('id').First.Id = 1201) and (L[0].Name = 'Customer 100') and (L.First.Id = 100) and (L.Last.Id = 1001), 'latest, first and last');
  Ok((TCustomer.Query.SumMoney('credit_limit') = 1234.56 + 1201 * 1202 / 2 - 1) and (TCustomer.Max('credit_limit').AsMoney = 1234.56) and (TCustomer.Where('id', 5).Value('name').AsText = 'Customer 5'), 'aggregates');
  C := TCustomer.Select(['id', 'name']).First; Ok(C.ToJson = '{"id":1,"name":"Maria"}', 'partial select', C.ToJson);
  C.Name := 'Maria 2'; C.Save; Ok(TCustomer.Find(1).Email = 'john@x.com', 'saving a partial select does not erase the rest'); Ok(not C.HasAttribute('email') and C.HasAttribute('name'), 'HasAttribute');
  C := TCustomer.SelectRaw('id, credit_limit * 2 as doubled').Where('id', 2).First; Ok((C.GetAttribute('doubled').AsMoney = 4) and (C.ToJson = '{"id":2,"doubled":4}'), 'computed column', C.ToJson);
  Ok((TCustomer.FirstWhere('id', 7).Id = 7) and (TCustomer.FindMany([3, 4]).Count = 2) and (TCustomer.Where('id', 9).Sole.Id = 9) and (TCustomer.WhereKey(5).First.Id = 5), 'firstWhere, findMany, sole and whereKey');

  P := TCustomer.Where('active', False).OrderBy('id').Paginate(50, 3);
  Ok((P.Total = 600) and (P.LastPage = 12) and (P.Items.Count = 50) and (P.Items[0].Id = 202), 'paginate');
  Ok(Pos('{"current_page":3,"data":[{"id":202,', ObjectToJson(P)) = 1, 'page JSON');
  Ok((TCustomer.Paginate.PerPage = 15) and (TCustomer.SimplePaginate(10).Items.Count = 10) and TCustomer.SimplePaginate(10).HasMorePages, 'default of 15 and simplePaginate');
  S := ''; N := 0; repeat CP := TCustomer.OrderByDesc('active').OrderBy('id').CursorPaginate(200, S); Inc(N, CP.Items.Count); S := CP.NextCursor; until S = '';
  CP := TCustomer.OrderByDesc('active').OrderBy('id').CursorPaginate(200, CP.PreviousCursor); Ok((N = 1201) and (CP.Items.Count = 200) and (CP.Items[0].Id = 800), 'cursorPaginate', IntToStr(N) + ' ' + IntToStr(CP.Items[0].Id));
  Q := TCustomer.OrderBy('id').Limit(300); S := Q.ToJson; S2 := ObjectToJson(Q.Get);
  Ok(S = S2, 'direct ToJson matches the one from the objects', Copy(S, 1, 300) + #10 + Copy(S2, 1, 300));

  TCustomer.Chunk(500, A.Batch); Ok((A.Batches = 3) and (A.TotalSum = 1201 * 1202 div 2), 'chunk', IntToStr(A.TotalSum));
  A.TotalSum := 0; TCustomer.Where('id', 1).OrWhere('id', '>', 1195).ChunkById(2, A.Batch); Ok(A.TotalSum = 1 + 1196 + 1197 + 1198 + 1199 + 1200 + 1201, 'chunkById with or');
  A.TotalSum := 0; TCustomer.Where('id', '<', 4).Each(A.One); Ok(A.TotalSum = 6, 'each');
  N := 0; for C in TCustomer.Lazy(100) do begin Inc(N, C.Id); if C.Id = 250 then Break; end; Ok(N = 250 * 251 div 2, 'lazy with break');
  N := 0; for C in TCustomer.Where('id', '<=', 300).LazyByIdDesc(100) do begin Inc(N); C.Update(['invoice', 1]); end; Ok((N = 300) and (TCustomer.Where('invoice', 1).Count = 300), 'lazyByIdDesc while updating');

  { --- bulk --- }
  Ok((TCustomer.Where('id', '<=', 10).Update(['invoice', 5]) = 10) and (Pos('`updated_at` = ?', Last) > 0), 'bulk update touches updated_at', Last);
  B := False; try TCustomer.Query.Update(['invoice', 5]); except on E: EQuery do B := True; end; Ok(B, 'update without where is refused');
  B := False; try TCustomer.Query.Delete; except on E: EQuery do B := True; end; Ok(B, 'delete without where is refused');
  TCustomer.Upsert([['id', 3, 'name', 'Three', 'email', '3@x.com'], ['id', 5000, 'name', 'Five thousand', 'email', '5000@x.com']], ['id'], ['name']);
  Ok((TCustomer.Find(3).Name = 'Three') and (TCustomer.Find(5000).CreatedAt > 0), 'upsert with dates'); TCustomer.Upsert([['id', 3, 'name', 'Three!']], ['id']); Ok(TCustomer.Find(3).Name = 'Three!', 'upsert without a column list');
  Ok((TCustomer.Delete([5000, 1201]) = 2) and (TCustomer.Find(5000) = nil), 'Delete by ids'); Ok(TCustomer.Where('id', '>', 1100).Delete = 100, 'bulk delete');

  { --- collection --- }
  L := TCustomer.Where('id', '<=', 10).OrderBy('id').Get;
  Ok((L.Filter(Par).Count = 5) and (L.Filter(A.IsOdd).Count = 5) and (L.Reject(Par).First.Id = 1) and (L.First(Par).Id = 2), 'filter and reject with a function and a method');
  V := L.Map(Doubled); Ok((V[9].AsInt = 20) and (L.Take(2).Map(Mini).AsString = '[{"n":"Maria 2"},{"n":"Customer 2"}]'), 'map');
  Ok((L.SortByDesc('id').First.Id = 10) and (L.SortBy('name')[0].Id = 10) and (L[0].Id = 1), 'sortBy leaves the original alone', IntToStr(L.SortBy('name')[0].Id));
  G := L.GroupBy('active'); Ok((G.Count = 2) and (G[True].Count = 5) and (G[False][0].Id = 2), 'groupBy');
  K := L.KeyBy('id'); Ok((K[7].Name = 'Customer 7') and (K[70] = nil), 'keyBy');
  Ok((L.Pluck('id')[3].AsInt = 4) and (L.Take(2).Pluck('name', 'id').AsString = '{"1":"Maria 2","2":"Customer 2"}') and (L.Take(3).Implode('id', '-') = '1-2-3'), 'pluck and implode');
  Ok((L.Sum('id') = 55) and (L.Avg('id') = 5.5) and (L.Min('id').AsInt = 1) and (L.Max('credit_limit').AsMoney = 1234.56) and (L.SumMoney('credit_limit') = 1234.56 + 54), 'sum, avg, min and max');
  Ok((L.Unique('active').Count = 2) and (L.Where('id', '>', 7).Count = 3) and (L.WhereIn('id', [1, 50]).Count = 1) and (L.WhereNull('birth').Count = 9), 'unique and where in memory');
  Ch := L.Chunk(4); Ok((Length(Ch) = 3) and (Ch[2].Count = 2) and (L.Skip(8).Count = 2) and (L.Take(-3).First.Id = 8) and (L.Reverse.First.Id = 10), 'chunk, skip, take and reverse');
  L2 := L.Only([1, 2, 3]); Ok((L.Except_([1]).Count = 9) and (L.Diff(L2).Count = 7) and (L.Intersect(L2).Count = 3) and (L.Merge(L2).Count = 10) and (Length(L.ModelKeys) = 10), 'only, except, diff, intersect, merge and modelKeys');
  Ok(L.Contains(5) and not L.Contains(11) and L.Contains(L2[0]) and L.Contains('name', 'Customer 5') and (L.Find(4).Id = 4) and L.IsNotEmpty and not L.IsEmpty, 'contains and find');
  Ok((L2.ToQuery.Update(['invoice', 8]) = 3) and (L2.Fresh[0].Invoice = 8), 'toQuery and fresh');
  Ok(L2.MakeHidden(['name']).MakeVisible(['password'])[0].ToJson.IndexOf('"password"') > 0, 'makeHidden and makeVisible');
  Ok(TCustomer.Find(1).SetVisible(['id']).ToJson = '{"id":1}', 'setVisible');
  J := TCustomer.Where('id', '<', 3).Pluck('name', 'id'); Ok(J.Find('2').AsString = 'Customer 2', 'pluck on the query');

  { --- route --- }
  Ok((TCustomer.ResolveRouteBinding('5', '') as TCustomer).Id = 5, 'route binding');
  Ok((TCustomer.ResolveRouteBinding('5abc', '') = nil) and (TCustomer.ResolveRouteBinding('0', '') = nil) and (TCustomer.ResolveRouteBinding('', '') = nil) and (TCustomer.ResolveRouteBinding('$5', '') = nil), 'invalid value finds nothing');
  Ok(((TCustomer.ResolveRouteBinding('7@x.com', 'email') as TCustomer).Id = 7) and (TCustomer.GetRouteKeyName = 'id') and (TInvoice.GetRouteKeyName = 'code') and (L[4].GetRouteKey = '5'), 'binding by another field');
end;

{ a query with WithTrashed still only sets the deleted date; OnlyTrashed is already a filter }
procedure Loose;
var N: TInvoice;
begin
  N := TInvoice.New(['title', 'release']);
  TInvoice.WithTrashed.Where('uuid', N.Uuid).Delete;
  Ok((TInvoice.Find(N.Uuid) = nil) and (TInvoice.WithTrashed.Where('uuid', N.Uuid).Count = 1), 'WithTrashed.Delete is a soft delete');
  Ok((TInvoice.OnlyTrashed.Restore = 1) and (TInvoice.Find(N.Uuid) <> nil), 'OnlyTrashed.Restore without Where');
  TInvoice.Where('uuid', N.Uuid).Delete; Ok((TInvoice.OnlyTrashed.ForceDelete = 1) and (TInvoice.WithTrashed.Where('uuid', N.Uuid).Count = 0), 'OnlyTrashed.ForceDelete empties the trash');
end;

procedure Events;
var U1, U2, L1, L2: string; N, M: TInvoice; B: Boolean; I: Integer; P: TOrder;
begin
  TInvoice.Observe(TInvoiceObserver);
  Journal := ''; N := TInvoice.New(['title', 'one']); Ok(Journal = 'saving creating obs:creating created obs:created saved ', 'events on create', Journal);
  Ok((Length(N.Uuid) = 36) and (N.Uuid[15] = '7') and (N.Uuid[20] in ['8', '9', 'a', 'b']) and (Length(N.Code) = 36) and (N.Code <> N.Uuid) and (N.MadeAt > 0), 'uuid v7 generated', N.Uuid);
  Journal := ''; M := TInvoice.Find(N.Uuid); Ok((M.Title = 'one') and (Journal = 'retrieved '), 'find by text key'); M.Title := 'two'; Journal := ''; M.Save; Ok(Journal = 'saving updating updated saved ', 'events on update', Journal);
  Journal := ''; M.Save; Ok(Journal = 'saving saved ', 'no changes, only saving and saved', Journal);
  Journal := ''; M.Delete; Ok((Journal = 'deleting trashed deleted obs:deleted ') and M.Trashed and M.Exists and (TInvoice.Count = 0) and (TInvoice.WithTrashed.Count = 1) and (TInvoice.OnlyTrashed.Count = 1), 'soft delete', Journal);
  Journal := ''; M.Restore; Ok((Pos('restoring saving updating updated', Journal) = 1) and (Pos('restored', Journal) > 0) and (TInvoice.Count = 1) and not M.Trashed, 'restore', Journal);
  Journal := ''; M.ForceDelete; Ok((Journal = 'forceDeleting deleting deleted obs:deleted forceDeleted ') and not M.Exists and (TInvoice.WithTrashed.Count = 0), 'forceDelete', Journal);
  Loose;
  N := TInvoice.Make(['title', 'forbidden']); Ok(not N.Save and not N.Exists, 'event cancels Save'); N := TInvoice.Make(['title', 'blocked']); Ok(not N.Save and not N.SaveOrFail and (TInvoice.Count = 0), 'observer cancels Save');
  Journal := ''; WithoutEvents(Silently); Ok((Journal = '') and (TInvoice.WithTrashed.Count = 1), 'WithoutEvents'); N := TInvoice.First; N.Title := 'x'; Journal := ''; N.SaveQuietly; N.DeleteQuietly; N.RestoreQuietly; Ok(Journal = '', 'SaveQuietly and DeleteQuietly', Journal);
  N.Replicate; Ok(Pos('replicating', Journal) > 0, 'replicating');
  TInvoice.Observe(TInvoiceAfter); Journal := ''; Db.Transaction(A.CreateInvoice); Ok(Pos('finish after:in the transaction', Journal) > 0, 'observer after commit', Journal);
  Journal := ''; try Db.Transaction(A.CreateInvoiceFailure); except end; Ok(Pos('after', Journal) = 0, 'rollback discards the event', Journal);
  Journal := ''; TInvoice.New(['title', 'release']); Ok(Pos('after:release saved', Journal) > 0, 'runs right away outside a transaction', Journal);

  { --- global scope --- }
  TInvoice.New(['title', 'a', 'owner', 1]); TInvoice.New(['title', 'b', 'owner', 2]); TInvoice.New(['title', 'c', 'owner', -1]); CurrentOwner := 1;
  Ok((TInvoice.Count = 2) and (TInvoice.Where('title', 'b').OrWhere('title', 'a').Count = 1) and (TInvoice.WithoutGlobalScope('owner').Count = 6) and (TInvoice.All.Count = 2), 'global scope with OR does not leak', IntToStr(TInvoice.Count) + ' ' + TInvoice.Where('title', 'b').OrWhere('title', 'a').ToRawSql);
  Ok((TInvoice.Where('title', '<>', 'z').Update(['title', 'z']) = 2) and (TInvoice.Find(TInvoice.WithoutGlobalScopes.Where('owner', 2).Value('uuid')) = nil), 'global scope in update and find'); CurrentOwner := 0;
  Ok((TInvoice.Where('owner', 2).Value('title').AsText = 'b'), 'rows outside the scope were kept');
  TInvoice.Where('owner', 2).Delete; Ok((TInvoice.Where('owner', 2).Count = 0) and (TInvoice.Where('owner', 2).Restore = 1) and (TInvoice.Where('owner', 2).Count = 1), 'bulk delete and restore');
  N := TInvoice.Where('owner', 2).First; Ok((TInvoice.ResolveRouteBinding(N.Code, '') as TInvoice).IsSame(N), 'route by RouteKey'); N.Delete;
  Ok((TInvoice.ResolveRouteBinding(N.Code, '') = nil) and (TInvoice.ResolveSoftDeletableRouteBinding(N.Code, '') <> nil), 'route and soft delete');

  { --- pruning --- }
  for I := 1 to 5 do TInvoice.New(['title', 'old']); TInvoice.Where('title', 'old').First.Delete; Journal := '';
  Ok((PruneModels([TInvoice]) = 5) and (Pos('pruning', Journal) > 0) and (TInvoice.WithTrashed.Where('title', 'old').Count = 0), 'prune deletes for good, with events');
  B := False; try TCustomer.Prune; except on EModel do B := True; end; Ok(B, 'prune on a model without Prunable raises');

  P := TOrder.New(['customer_id', 1, 'total', 10.1]); Ok((P.Status = fresh) and (Pos('"summary":"Order ', P.ToJson) > 0) and (Pos('"removed_at":null', P.ToJson) > 0), 'accessor in Appends', P.ToJson);
  P.Delete; Ok((TOrder.Count = 0) and P.Trashed and (Pos('Z"', P.ToJson) > 0), 'soft delete with a plain TDateTime and a UTC date'); P.ForceDelete;
  B := True; U1 := ''; L1 := ''; for I := 1 to 5000 do begin U2 := NewUuid7; L2 := NewUlid; B := B and (CompareStr(U1, U2) < 0) and (CompareStr(L1, L2) < 0); U1 := U2; L1 := L2; end; Ok(B and (Length(NewUlid) = 26), 'uuid v7 and ulid in order', NewUlid);
end;

procedure Measure;
var T: QWord; I: Integer; S: string;
begin
  for I := 1 to 3 do
  begin
  T := GetTickCount64; for T := T to T do ;
  T := GetTickCount64; while GetTickCount64 = T do ; T := GetTickCount64;
  Queries := 0; while Queries < 20000 do begin BeginScope; TCustomer.Find(1 + Queries mod 1000); Inc(Queries); EndScope; end; WriteLn('      Find: ', (GetTickCount64 - T) / 20:0:1, ' us');
  T := GetTickCount64; Queries := 0; while Queries < 3000 do begin BeginScope; TCustomer.Limit(100).Get; Inc(Queries); EndScope; end; WriteLn('      Get of 100: ', (GetTickCount64 - T) / 3:0:1, ' us');
  T := GetTickCount64; Queries := 0; while Queries < 3000 do begin BeginScope; S := TCustomer.Limit(100).ToJson; Inc(Queries); EndScope; end; WriteLn('      ToJson of 100: ', (GetTickCount64 - T) / 3:0:1, ' us');
  end;
end;

var
  Cfg: TDbConfig; I: Integer;
begin
  SetMultiByteConversionCodePage(CP_UTF8);
  Db.ConfigureFromEnv; Cfg := Db.Config; Cfg.MaxConns := 4; Cfg.PoolTimeoutMs := 5000; Db.Configure(Cfg);
  A := THelp.Create;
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
  A.Free;
  ReleaseThreadScope;
  if ParamStr(1) <> 'bench' then WriteLn(Failures, ' failure(s)');
  if Failures > 0 then Halt(1);
end.
