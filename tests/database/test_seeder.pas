{ Seeders and factories. The models are FAKE (a TManaged with published) and the adapter writes through Db with plain SQL:
  they prove the logic here, not the ORM integration (test_factory_orm).
  DELETES everything in the database of the DB_* variables, whose name must start with fw_schema. }
program test_seeder;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring,{$endif}
  SysUtils, Classes, Clermont.Scope, Clermont.Json, Clermont.Db.Driver, Clermont.Db.MySql, Clermont.Db, Clermont.Schema, Clermont.Migration, Clermont.Faker, Clermont.Orm, Clermont.Factory,
  Clermont.Seeder, Clermont.Db.Cli, Clermont.Db.Commands;

type
  {$M+}
  TFakeModel = class(TManaged)
  private
    FId: Int64;
    FDeletedAt: TDateTime;
  published
    property Id: Int64 read FId write FId;
    property DeletedAt: TDateTime read FDeletedAt write FDeletedAt;
  end;

  TCustomer = class(TFakeModel)
  private
    FName, FEmail, FDoc: string;
    FCreditLimit: Currency;
    FActive: Boolean;
  published
    property Name: string read FName write FName;
    property Email: string read FEmail write FEmail;
    property Doc: string read FDoc write FDoc;
    property CreditLimit: Currency read FCreditLimit write FCreditLimit;
    property Active: Boolean read FActive write FActive;
  end;

  TOrder = class(TFakeModel)
  private
    FCustomerId, FSellerId: Int64;
    FObs: string;
    FTotal: Currency;
  published
    property CustomerId: Int64 read FCustomerId write FCustomerId;
    property SellerId: Int64 read FSellerId write FSellerId;
    property Obs: string read FObs write FObs;
    property Total: Currency read FTotal write FTotal;
  end;

  TGroup = class(TFakeModel)
  private
    FName: string;
  published
    property Name: string read FName write FName;
  end;
  {$M-}

  TFakeAdapter = class(TRttiModelAdapter)
  public
    Muted, Unguarded: Boolean;
    EventCount: Integer;
    function NewModel(C: TClass): TObject; override;
    procedure Save(Model: TObject); override;
    function IsManyToMany(Parent: TObject; Child: TClass; const Relation: string): Boolean; override;
    procedure Attach(Parent, Child: TObject; const Relation: string; const Pivot: array of TDbValue); override;
    procedure MuteEvents(Mute: Boolean); override;
    procedure Unguard(On_: Boolean); override;
  end;

  TCustomerFactory = class(TFactory<TCustomer>)
  protected
    procedure Disable(Model: TCustomer);
    procedure Note(Model: TCustomer);
  public
    procedure Definition(Model: TCustomer); override;
    function Inactive: TCustomerFactory;
    function Noted: TCustomerFactory;
  end;

  TOrderFactory = class(TFactory<TOrder>)
  protected
    procedure Configure; override;
    procedure Mark(Model: TOrder);
    procedure CopyName(Model: TOrder; Parent: TObject);
    procedure Enumerate(Model: TOrder; Index: Integer);
  public
    procedure Definition(Model: TOrder); override;
    function WithOwnerName: TOrderFactory;
    function Numbered: TOrderFactory;
  end;

  TGroupFactory = class(TFactory<TGroup>)
  public
    procedure Definition(Model: TGroup); override;
  end;

  TDatabaseSeeder = class(TSeeder)
  public
    procedure Run; override;
  end;
  TCustomerSeeder = class(TSeeder)
  public
    procedure Run; override;
  end;
  TOrderSeeder = class(TSeeder)
  public
    procedure Run; override;
    function WithoutModelEvents: Boolean; override;
  end;
  TBadSeeder = class(TSeeder)
  public
    procedure Run; override;
    function WithoutModelEvents: Boolean; override;
  end;

var
  Fails, Total: Integer;
  Out_, Log_: string;
  Adapter: TFakeAdapter;

procedure Check(Ok: Boolean; const Name: string);
begin
  Inc(Total);
  if Ok then WriteLn('ok     ', Name)
  else
  begin
    Inc(Fails);
    WriteLn('FAILURE  ', Name);
  end;
end;

procedure Same(const Got, Want, Name: string);
begin
  Check(Got = Want, Name);
  if Got <> Want then WriteLn('       got: ', Got, '  expected: ', Want);
end;

procedure Capture(const S: string);
begin
  Out_ := Out_ + S;
end;

function GetEnvironment: string;
begin
  Result := 'local';
end;

function Sql(const S: string): string;
var
  R: TDbRows;
begin
  R := Schema.Rows(S, []);
  Result := '';
  if Length(R) > 0 then Result := R[0][0];
end;

{ ---------- fake adapter ---------- }

function TableOf(C: TClass): string;
begin
  Result := LowerCase(Copy(C.ClassName, 2, 99)) + 's';
end;

function TFakeAdapter.NewModel(C: TClass): TObject;
begin
  Result := C.Create;
end;

procedure TFakeAdapter.Save(Model: TObject);
var
  J, F: TJson;
  Cols, Marks: string;
  V: TDbValues;
  R: TDbResult;
begin
  if not Muted then Inc(EventCount);
  J := Attributes(Model);
  Cols := '';
  Marks := '';
  V := nil;
  F := J.First;
  while F <> nil do
  begin
    if (F.Key <> 'id') and (F.Kind <> jkNull) then
    begin
      if Cols <> '' then
      begin
        Cols := Cols + ',';
        Marks := Marks + ',';
      end;
      Cols := Cols + F.Key;
      Marks := Marks + '?';
      SetLength(V, Length(V) + 1);
      if F.Kind = jkBool then V[High(V)] := F.AsBool
      else if F.Key = 'deleted_at' then V[High(V)] := TFakeModel(Model).DeletedAt
      else V[High(V)] := F.AsString;
    end;
    F := F.Next;
  end;
  Db.Run('INSERT INTO `' + TableOf(Model.ClassType) + '` (' + Cols + ') VALUES (' + Marks + ')', V, nil, R);
  TFakeModel(Model).Id := R.LastId;
end;

function TFakeAdapter.IsManyToMany(Parent: TObject; Child: TClass; const Relation: string): Boolean;
begin
  Result := (Child = TGroup) or (Relation = 'groups');
end;

procedure TFakeAdapter.Attach(Parent, Child: TObject; const Relation: string; const Pivot: array of TDbValue);
var
  Role: TDbValue;
begin
  Role := DbNull;
  if Length(Pivot) = 2 then Role := Pivot[1];
  Db.Execute('INSERT INTO customer_group (customer_id, group_id, role) VALUES (?, ?, ?)',
    [TFakeModel(Parent).Id, TFakeModel(Child).Id, Role]);
end;

procedure TFakeAdapter.MuteEvents(Mute: Boolean);
begin
  Muted := Mute;
end;

procedure TFakeAdapter.Unguard(On_: Boolean);
begin
  Unguarded := On_;
end;

{ ---------- factories ---------- }

procedure TCustomerFactory.Definition(Model: TCustomer);
begin
  Model.Name := Faker.Name;
  Model.Email := Faker.Unique.SafeEmail;
  Model.Doc := Faker.Cpf(False);
  Model.CreditLimit := Faker.Price(100, 5000);
  Model.Active := True;
end;

procedure TCustomerFactory.Disable(Model: TCustomer);
begin
  Model.Active := False;
end;

function TCustomerFactory.Inactive: TCustomerFactory;
begin
  State(Disable);
  Result := Self;
end;

procedure TCustomerFactory.Note(Model: TCustomer);
begin
  Log_ := Log_ + 'c' + IntToStr(Ord(Model.Id > 0));
end;

function TCustomerFactory.Noted: TCustomerFactory;
begin
  AfterMaking(Note).AfterCreating(Note);
  Result := Self;
end;

procedure TOrderFactory.Configure;
begin
  AfterCreating(Mark);
end;

procedure TOrderFactory.Mark(Model: TOrder);
begin
  Log_ := Log_ + 'p';
end;

procedure TOrderFactory.Definition(Model: TOrder);
begin
  Model.CustomerId := ParentId(TCustomerFactory);
  Model.Total := 10;
end;

procedure TOrderFactory.CopyName(Model: TOrder; Parent: TObject);
begin
  if Parent <> nil then Model.Obs := TCustomer(Parent).Name;
end;

function TOrderFactory.WithOwnerName: TOrderFactory;
begin
  StateWithParent(CopyName);
  Result := Self;
end;

procedure TOrderFactory.Enumerate(Model: TOrder; Index: Integer);
begin
  Model.Obs := 'n' + IntToStr(Index);
end;

function TOrderFactory.Numbered: TOrderFactory;
begin
  Sequence(Enumerate);
  Result := Self;
end;

procedure TGroupFactory.Definition(Model: TGroup);
begin
  Model.Name := Faker.Word;
end;

{ ---------- tests ---------- }

procedure CreateTables;
var
  T: TBlueprint;
begin
  Schema.DropAllTables;
  T := Schema.Create('customers');
  T.Id;
  T.Str('name');
  T.Str('email').Unique;
  T.Str('doc');
  T.Decimal('credit_limit', 12, 2);
  T.Boolean('active');
  T.SoftDeletes;
  T := Schema.Create('orders');
  T.Id;
  T.ForeignId('customer_id').Constrained;
  T.UnsignedBigInteger('seller_id').Nullable;
  T.Str('obs').Nullable;
  T.Money('total');
  T.SoftDeletes;
  T := Schema.Create('groups');
  T.Id;
  T.Str('name');
  T.SoftDeletes;
  T := Schema.Create('customer_group');
  T.ForeignId('customer_id').Constrained;
  T.ForeignId('group_id').Constrained;
  T.Str('role').Nullable;
  Schema.Flush;
end;

procedure Clear;
begin
  Db.Execute('DELETE FROM customer_group');
  Db.Execute('DELETE FROM orders');
  Db.Execute('DELETE FROM `groups`');
  Db.Execute('DELETE FROM customers');
  Log_ := '';
end;

procedure TestBasic;
var
  C, Other: TCustomer;
  L: TCollection<TCustomer>;
  J: TJson;
  N: Integer;
begin
  C := TCustomerFactory.New.Make;
  Check((C.Name <> '') and C.Active and (C.Id = 0) and (Sql('SELECT COUNT(*) FROM customers') = '0'), 'Make does not save');
  C := TCustomerFactory.New.Create;
  Check((C.Id > 0) and (Sql('SELECT name FROM customers WHERE id = ' + IntToStr(C.Id)) = C.Name), 'Create saves');
  C := TCustomerFactory.New.Create(['name', 'Abigail', 'credit_limit', 12.5, 'active', False]);
  Same(Sql('SELECT CONCAT(name, credit_limit, active) FROM customers WHERE id = ' + IntToStr(C.Id)), 'Abigail12.500', 'Create with attributes');
  C := TCustomerFactory.New.Inactive.State(['name', 'Beth']).Create;
  Check(not C.Active and (C.Name = 'Beth'), 'State by method and by pairs');
  L := TCustomerFactory.New.Inactive.Count(3).Create;
  Check((L.Count = 3) and (L[0].Email <> L[1].Email) and not L[2].Active and (L.First = L[0]) and (L.Last = L[2]), 'Count(3).Create');
  N := 0;
  for Other in L do
    if Other.Id > 0 then Inc(N);
  Check(N = 3, 'for in over the list');
  L := TCustomerFactory.New.Count(5).Sequence('name', ['a', 'b']).Make;
  Same(L[0].Name + L[1].Name + L[2].Name + L[3].Name + L[4].Name, 'ababa', 'Sequence in rotation');
  Check((TCustomerFactory.New.Count(0).Create.Count = 0) and (TCustomerFactory.New.CreateMany(2).Count = 2) and
    (TCustomerFactory.New.MakeMany(2)[1].Id = 0), 'Count(0), CreateMany and MakeMany');
  C := TCustomerFactory.New.Trashed.Create;
  Check((C.DeletedAt > 0) and (Sql('SELECT deleted_at IS NOT NULL FROM customers WHERE id = ' + IntToStr(C.Id)) = '1'), 'Trashed');
  J := TCustomerFactory.New.State(['name', 'Chris']).Raw;
  Same(J.Find('name').AsString, 'Chris', 'Raw');
  Check(TCustomerFactory.New.Count(2).Raw.Count = 2, 'Count(2).Raw');
  Log_ := '';
  TCustomerFactory.New.Noted.Create;
  Same(Log_, 'c0c1', 'AfterMaking before saving, AfterCreating after');
  Log_ := '';
  TOrderFactory.New.Create;
  Same(Log_, 'p', 'Configure');
  try
    TCustomerFactory.New.Create(['nothing', 1]);
    Check(False, 'Unknown attribute raises an error');
  except
    on E: EFactory do Check(Pos('nothing', E.Message) > 0, 'Unknown attribute raises an error');
  end;
end;

procedure TestRelations;
var
  C, C2: TCustomer;
  P: TOrder;
  L: TCollection<TOrder>;
  Cs: TCollection<TCustomer>;
  G: TCollection<TGroup>;
begin
  Clear;
  P := TOrderFactory.New.Create;
  Same(Sql('SELECT COUNT(*) FROM customers'), '1', 'ParentId creates the parent');
  Clear;
  C := TCustomerFactory.New.Has(TOrderFactory.New.WithOwnerName.Count(3)).Create;
  Same(Sql('SELECT CONCAT(COUNT(*), MIN(customer_id) = ' + IntToStr(C.Id) + ', MIN(obs) = MAX(obs)) FROM orders'), '311', 'Has: three children of the same owner');
  Same(Sql('SELECT obs FROM orders LIMIT 1'), C.Name, 'StateWithParent');
  Same(Sql('SELECT COUNT(*) FROM customers'), '1', 'Has does not create extra parents');
  Clear;
  Cs := TCustomerFactory.New.Count(2).Has(TOrderFactory.New).Create;
  Same(Sql('SELECT COUNT(DISTINCT customer_id) FROM orders'), '2', 'Count(2).Has: one child for each');
  Check(Cs.Count = 2, 'Count(2).Has returns the owners');
  Clear;
  L := TOrderFactory.New.Numbered.Count(3).ForModel(TCustomerFactory.New.State(['name', 'Jessica'])).Create;
  Same(Sql('SELECT CONCAT(COUNT(*), COUNT(DISTINCT customer_id)) FROM orders') + Sql('SELECT CONCAT(COUNT(*), MIN(name)) FROM customers'),
    '311Jessica', 'ForModel(factory): one owner for all');
  Same(L[0].Obs + L[2].Obs, 'n0n2', 'Sequence by method');
  C := TCustomerFactory.New.Create;
  P := TOrderFactory.New.ForModel(C).Create;
  Check((P.CustomerId = C.Id) and (Sql('SELECT COUNT(*) FROM customers') = '2'), 'ForModel(model)');
  P := TOrderFactory.New.ForModel(C, 'seller').Create;
  Check((P.SellerId = C.Id) and (P.CustomerId <> C.Id) and (P.CustomerId > 0), 'ForModel with the relation name does not take the other one');
  P := TOrderFactory.New.ForModel(C, 'customer').Create;
  Check((P.CustomerId = C.Id) and (Sql('SELECT COUNT(*) FROM customers') = '3'), 'ForModel with the default relation name does not create another parent');
  Clear;
  C := TCustomerFactory.New.Create;
  C2 := TCustomerFactory.New.Create;
  TOrderFactory.New.Recycle(C).Count(4).Create;
  Same(Sql('SELECT CONCAT(COUNT(*), COUNT(DISTINCT customer_id), MIN(customer_id) = ' + IntToStr(C.Id) + ') FROM orders'), '411', 'Recycle');
  TOrderFactory.New.Recycle(TCustomerFactory.New.Count(0).Create).Create;
  Check(Sql('SELECT COUNT(*) FROM customers') = '3', 'Recycle with an empty list creates the parent');
  Check(C2.Id > C.Id, 'Recycle leaves the others alone');
  P := TOrderFactory.New.WithoutParents.Make;
  Check((P.CustomerId = 0) and (Sql('SELECT COUNT(*) FROM customers') = '3'), 'WithoutParents');
  Clear;
  C := TCustomerFactory.New.HasAttached(TGroupFactory.New.Count(3), ['role', 'owner']).Create;
  Same(Sql('SELECT CONCAT(COUNT(*), MIN(role)) FROM customer_group WHERE customer_id = ' + IntToStr(C.Id)), '3owner', 'HasAttached with pivot');
  G := TGroupFactory.New.Count(2).Create;
  TCustomerFactory.New.Count(3).HasAttached([G[0], G[1]], ['role', 'x']).Create;
  Same(Sql('SELECT COUNT(*) FROM customer_group WHERE role = ''x'''), '6', 'HasAttached with existing models');
  TCustomerFactory.New.Has(TGroupFactory.New.Count(2)).Create;
  Same(Sql('SELECT COUNT(*) FROM customer_group WHERE role IS NULL'), '2', 'Has on many-to-many');
  Adapter.EventCount := 0;
  TCustomerFactory.New.CreateQuietly;
  Check((Adapter.EventCount = 0) and not Adapter.Muted, 'CreateQuietly');
end;

{ ---------- seeders ---------- }

procedure TDatabaseSeeder.Run;
begin
  Log_ := Log_ + 'D' + IntToStr(Ord(Adapter.Unguarded));
  Call([TCustomerSeeder, TOrderSeeder]);
  CallOnce([TCustomerSeeder]);
  CallSilent([TCustomerSeeder]);
end;

procedure TCustomerSeeder.Run;
begin
  Log_ := Log_ + 'C' + IntToStr(Ord(Adapter.Muted));
  TCustomerFactory.New.Count(5).Create;
end;

procedure TOrderSeeder.Run;
begin
  Log_ := Log_ + 'P' + IntToStr(Ord(Adapter.Muted));
  Call([TCustomerSeeder]);
end;

function TOrderSeeder.WithoutModelEvents: Boolean;
begin
  Result := True;
end;

procedure TBadSeeder.Run;
begin
  Db.Execute('INSERT INTO does_not_exist VALUES (1)');
end;

function TBadSeeder.WithoutModelEvents: Boolean;
begin
  Result := True;
end;

function Cmd(const Name: string; const Args: array of string): Integer;
begin
  Out_ := '';
  Result := RunDbCommand(Name, Args);
end;

type
  TCreateAll = class(TMigration)
  public
    procedure Up; override;
  end;

procedure TCreateAll.Up;
var
  T: TBlueprint;
begin
  T := Schema.Create('customers');
  T.Id;
  T.Str('name');
  T.Str('email').Unique;
  T.Str('doc');
  T.Decimal('credit_limit', 12, 2);
  T.Boolean('active');
  T.SoftDeletes;
end;

procedure TestSeeders;
begin
  Clear;
  Check((Cmd('db:seed', []) = 1) and (Pos('Seeder not found: DatabaseSeeder', Out_) > 0), 'db:seed without DatabaseSeeder: code 1');
  RegisterSeeder(TDatabaseSeeder);
  RegisterSeeder(TCustomerSeeder);
  RegisterSeeder(TOrderSeeder);
  RegisterSeeder(TBadSeeder);
  Check(Cmd('db:seed', []) = 0, 'db:seed: code 0');
  Same(Log_, 'D1C0P1C1C0', 'Call, CallOnce, CallSilent, WithoutModelEvents (applies to the called ones) and unguarded assignment');
  Check(not Adapter.Muted and not Adapter.Unguarded, 'Events and guarding are restored at the end');
  Same(Sql('SELECT COUNT(*) FROM customers'), '15', 'Seeders saved');
  Check((Pos('TCustomerSeeder', Out_) > 0) and (Pos('RUNNING', Out_) > 0) and (Pos('DONE', Out_) > 0), 'db:seed output');
  Check((Cmd('db:seed', ['--class=CustomerSeeder']) = 0) and (Sql('SELECT COUNT(*) FROM customers') = '20'), 'db:seed --class');
  Check((Cmd('db:seed', ['TCustomerSeeder']) = 0) and (Sql('SELECT COUNT(*) FROM customers') = '25'), 'db:seed with an argument');
  Check((Cmd('db:seed', ['--class=BadSeeder']) = 1) and (Pos('does_not_exist', Out_) > 0) and not Adapter.Muted and not Adapter.Unguarded,
    'Failing seeder: code 1 and events restored');
  RegisterMigration('2026_01_01_000001_create_all', TCreateAll);
  Check((Cmd('migrate:fresh', ['--seed']) = 0) and (Sql('SELECT COUNT(*) FROM customers') = '15'), 'migrate:fresh --seed');
  Check((Cmd('migrate:refresh', ['--seeder=CustomerSeeder']) = 1) and (Pos('already exists', Out_) + Pos('exists', Out_) > 0),
    'migrate:refresh with an empty Down: the error shows up');
  Check((Cmd('migrate:fresh', ['--seeder=CustomerSeeder']) = 0) and (Sql('SELECT COUNT(*) FROM customers') = '5'), 'migrate:fresh --seeder');
  Check((Cmd('migrate:fresh', ['--seeder=None']) = 1) and (Sql('SELECT COUNT(*) FROM customers') = '5'),
    'Missing seeder: stops before deleting');
end;

begin
  if Copy(GetEnvironmentVariable('DB_DATABASE'), 1, 9) <> 'fw_schema' then
  begin
    WriteLn('This test wipes the database: use DB_DATABASE=fw_schema');
    Halt(2);
  end;
  CliWrite := Capture;
  CliEnvironment := GetEnvironment;
  DatabasePath := '/no/exists';
  Db.ConfigureFromEnv;
  try
    SetModelAdapter(nil); { removes the ORM one: the models here are fake }
    BeginScope;
    try
      TCustomerFactory.New.Make;
      Check(False, 'No ModelAdapter raises an error');
    except
      on E: EFactory do Check(True, 'No ModelAdapter raises an error');
    end;
    Adapter := TFakeAdapter.Create;
    SetModelAdapter(Adapter);
    CreateTables;
    TestBasic;
    TestRelations;
    EndScope;
    TestSeeders;
    Schema.DropAllTables;
  except
    on E: Exception do
    begin
      WriteLn('ERROR   ', E.ClassName, ': ', E.Message);
      Inc(Fails);
    end;
  end;
  WriteLn(Total, ' checks, ', Fails, ' failure(s)');
  if Fails > 0 then ExitCode := 1;
end.
