{ Database in tests: guard against the wrong database, RefreshDatabase, DatabaseMigrations, DatabaseTruncation and the assertions. }
unit Clermont.Testing.Db;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Scope, Clermont.Contracts, Clermont.Db, Clermont.Db.Driver, Clermont.Seeder, Clermont.Orm, Clermont.Testing.Core, Clermont.Testing.Http;

type
  { not a test database }
  ETestDatabase = class(Exception);

  { What happens to the database between tests:
      RefreshDatabase     migrates once per run; each test runs in a transaction, rolled back at the end
      DatabaseMigrations  migrate:fresh before each test (slow)
      DatabaseTruncation  migrates once; empties the tables after each test. For code that uses other threads }
  TTestTrait = (RefreshDatabase, DatabaseMigrations, DatabaseTruncation);
  TTestTraits = set of TTestTrait;

  TDatabaseCase = class(TRequestCase)
  private
    FExpected: Integer; { ExpectsDatabaseQueryCount; -1 = not requested }
    procedure DoHas(const Table, Conn: string; const Pairs: array of TDbValue; Wanted: Boolean);
    procedure DoSoftDeleted(Model: TModelBase; Wanted: Boolean);
  public
    constructor Create; virtual;
    { Override: Result := [RefreshDatabase] }
    function Traits: TTestTraits; virtual;
    { seeder run along with the migrations; nil = none }
    function Seeder: TSeederClass; virtual;
    { connections RefreshDatabase puts in a transaction; '' = the default one }
    function ConnectionsToTransact: TStringArray; virtual;
    { tables DatabaseTruncation keeps, besides the migrations table }
    function ExceptTables: TStringArray; virtual;

    { DatabaseSeeder }
    procedure Seed; overload;
    procedure Seed(C: TSeederClass); overload;
    procedure Seed(const List: array of TSeederClass); overload;

    { there is a row with these values. Accepts null and column->key for JSON }
    procedure AssertDatabaseHas(const Table: string; const Pairs: array of TDbValue; const Connection: string = ''); overload;
    procedure AssertDatabaseHas(Model: TModelClass; const Pairs: array of TDbValue); overload;
    procedure AssertDatabaseMissing(const Table: string; const Pairs: array of TDbValue; const Connection: string = ''); overload;
    procedure AssertDatabaseMissing(Model: TModelClass; const Pairs: array of TDbValue); overload;
    procedure AssertDatabaseCount(const Table: string; Count: Int64; const Connection: string = ''); overload;
    procedure AssertDatabaseCount(Model: TModelClass; Count: Int64); overload;
    procedure AssertDatabaseEmpty(const Table: string; const Connection: string = ''); overload;
    procedure AssertDatabaseEmpty(Model: TModelClass); overload;
    procedure AssertSoftDeleted(Model: TModelBase); overload;
    procedure AssertSoftDeleted(const Table: string; const Pairs: array of TDbValue; const Connection: string = '';
      const DeletedAt: string = 'deleted_at'); overload;
    procedure AssertNotSoftDeleted(Model: TModelBase); overload;
    procedure AssertNotSoftDeleted(const Table: string; const Pairs: array of TDbValue; const Connection: string = '';
      const DeletedAt: string = 'deleted_at'); overload;
    { the row of this model is still in the database (even if soft deleted) }
    procedure AssertModelExists(Model: TModelBase);
    procedure AssertModelMissing(Model: TModelBase);
    { From here to the end of the test, exactly N queries (those made by the assertions count too).
      Checked after the test }
    procedure ExpectsDatabaseQueryCount(Count: Integer);
  end;

{ ---- used by Clermont.Testing ---- }
{ turns the guard on: from here on no connection opens to a database that is not for tests }
procedure InstallDatabaseGuard;
{ each --parallel process uses its own: <database>_test_<Token>, created if missing }
procedure UseParallelDatabases(const Token: string; Recreate: Boolean);
procedure BeginDatabase(T: TDatabaseCase);
{ never raises; if anything goes wrong, the next test migrates again }
procedure EndDatabase(T: TDatabaseCase);
procedure VerifyQueryCount(T: TDatabaseCase);
{ '' if the database can be used in tests; otherwise, the reason }
function DatabaseProblem(const Env, Name, Host, DotEnvName, DotEnvHost, DotEnvEnv: string): string;

implementation

uses
  Classes, Clermont.Json, Clermont.Config, Clermont.Query, Clermont.Schema, Clermont.Migration, Clermont.Db.Cli, Clermont.Db.Commands, Clermont.App;

const
  Marker = 'fw_test';

type
  { swallows the migration output; shown only if something fails }
  TSink = class
    Text: string;
    procedure Write(const S: string);
  end;

var
  Migrated: Boolean = False;
  { rows written by migrations or seeders may be gone }
  Emptied: Boolean = False;
  SeededWith: TSeederClass = nil;
  Open: array of TTransaction;
  Listening: Boolean = False;
  Queries: LongInt = 0;
  Allowed: string = #0;
  { --parallel databases not created yet }
  Missing: array of TDbConfig;
  Recreating: Boolean = False;

procedure TSink.Write(const S: string);
begin
  Text := Text + S;
end;

{ ---------- guard ---------- }

function DatabaseProblem(const Env, Name, Host, DotEnvName, DotEnvHost, DotEnvEnv: string): string;
begin
  Result := '';
  if Env <> 'testing' then
    Exit('APP_ENV is "' + Env + '", and it must be "testing". Run with ./clermont test');
  if Pos('test', LowerCase(Name)) = 0 then
    Exit('the database name must contain "test". Set DB_DATABASE in .env.testing (e.g. my_api_test)');
  { the everyday .env points to the same database: the tests would delete the development data }
  if (DotEnvEnv <> 'testing') and SameText(Name, DotEnvName) and SameText(Host, DotEnvHost) then
    Exit('it is the same database as in .env, used for development. Set another one in DB_DATABASE in .env.testing');
end;

{ value in the .env of the folder, without touching what is already loaded }
function DotEnv(const Key, Default: string): string;
var
  L: TStringList;
  I: Integer;
  S: string;
begin
  Result := Default;
  if not FileExists(BasePath('.env')) then Exit;
  L := TStringList.Create;
  try
    L.LoadFromFile(BasePath('.env'));
    for I := 0 to L.Count - 1 do
    begin
      S := Trim(L[I]);
      if Copy(S, 1, 7) = 'export ' then S := Trim(Copy(S, 8, MaxInt));
      if Copy(S, 1, Length(Key)) <> Key then Continue;
      S := Trim(Copy(S, Length(Key) + 1, MaxInt));
      if (S = '') or (S[1] <> '=') then Continue;
      S := Trim(Copy(S, 2, MaxInt));
      if Pos(' #', S) > 0 then S := Trim(Copy(S, 1, Pos(' #', S)));
      if (Length(S) > 1) and (S[1] in ['"', '''']) and (S[Length(S)] = S[1]) then S := Copy(S, 2, Length(S) - 2);
      if S <> '' then Result := S;
    end;
  finally
    L.Free;
  end;
end;

function ProblemOf(const C: TDbConfig): string;
begin
  Result := DatabaseProblem(App.Environment, C.Database, C.Host, DotEnv('DB_DATABASE', ''), DotEnv('DB_HOST', '127.0.0.1'),
    DotEnv('APP_ENV', 'production'));
end;

procedure CreateDatabase(C: TDbConfig);
var
  Admin: TDatabase;
  Name: string;
begin
  Name := C.Database;
  C.Database := '';
  C.ReadHosts := '';
  Admin := TDatabase.Create;
  try
    Admin.Configure(C);
    if Recreating then Admin.Unprepared('DROP DATABASE IF EXISTS ' + Admin.Dialect.QuoteAny(Name));
    try
      Admin.Unprepared(Admin.Dialect.CreateDatabaseSql(Name));
    except
      on E: EDb do
        if E.Code <> 1007 then { already exists, from the previous run }
          raise ETestDatabase.Create('Could not create the database ' + Name + ' for the parallel tests: ' + E.Message);
    end;
  finally
    Admin.Free;
  end;
end;

procedure Guard(const C: TDbConfig);
var
  Why, Key: string;
  I: Integer;
  New_: TDbConfig;
begin
  { no database selected: only to create one }
  if C.Database = '' then Exit;
  Key := C.Host + #0 + C.Database;
  if Key = Allowed then Exit;
  Why := ProblemOf(C);
  if Why <> '' then
    raise ETestDatabase.Create('Database "' + C.Database + '" rejected by the tests: ' + Why + '.');
  for I := High(Missing) downto 0 do
    if (Missing[I].Database = C.Database) and (Missing[I].Host = C.Host) then
    begin
      New_ := Missing[I];
      Delete(Missing, I, 1);
      CreateDatabase(New_);
    end;
  Allowed := Key;
end;

procedure InstallDatabaseGuard;
begin
  Allowed := #0;
  ConnectionGuard := @Guard;
end;

{ ---------- structure ---------- }

procedure RunQuiet(const Command: string; const Args: array of string);
var
  Sink: TSink;
  Was: procedure(const S: string) of object;
  WasColor: Boolean;
  Code: Integer;
begin
  Sink := TSink.Create;
  Was := CliTarget;
  WasColor := CliTargetColor;
  CliTarget := @Sink.Write;
  CliTargetColor := False;
  try
    Code := RunDbCommand(Command, Args);
    if Code <> 0 then
      raise ETestDatabase.Create('Command ' + Command + ' failed (code ' + IntToStr(Code) + '):'#10 + Trim(Sink.Text));
  finally
    CliTarget := Was;
    CliTargetColor := WasColor;
    Sink.Free;
  end;
end;

{ seeders write their progress to the terminal }
procedure SeedQuiet(C: TSeederClass);
var
  Sink: TSink;
  Was: procedure(const S: string) of object;
begin
  Sink := TSink.Create;
  Was := CliTarget;
  CliTarget := @Sink.Write;
  try
    RunSeeder(C);
  finally
    CliTarget := Was;
    Sink.Free;
  end;
end;

procedure Fresh(Seeder: TSeederClass);
begin
  Migrated := False;
  SeededWith := nil;
  RunQuiet('migrate:fresh', ['--force']);
  if Seeder <> nil then SeedQuiet(Seeder);
  Migrated := True;
  Emptied := False;
  SeededWith := Seeder;
end;

function Contains(const List: TStringArray; const S: string): Boolean;
var
  Item: string;
begin
  for Item in List do
    if SameText(Item, S) then Exit(True);
  Result := False;
end;

procedure TruncateTables(const Keep: TStringArray);
var
  D: TDatabase;
  Pin: TTransaction;
  Table, Q: string;
begin
  D := Clermont.Db.Db;
  { foreign key checks are turned off per connection }
  Pin := D.Reserve;
  try
    D.Unprepared(D.Dialect.DisableForeignSql);
    try
      for Table in Schema.GetTableListing do
      begin
        if SameText(Table, MigrationTable) or Contains(Keep, Table) then Continue;
        Q := D.Dialect.QuoteAny(Table);
        { TRUNCATE is expensive: only where there are rows }
        if not D.Scalar('SELECT 1 FROM ' + Q + ' LIMIT 1').IsNull then D.Unprepared(D.Dialect.TruncateSql(Q));
      end;
    finally
      D.Unprepared(D.Dialect.EnableForeignSql);
    end;
  finally
    Pin.Rollback;
  end;
  Emptied := True;
  SeededWith := nil;
end;

procedure UseParallelDatabases(const Token: string; Recreate: Boolean);
var
  D: TDatabase;
  C: TDbConfig;
begin
  Recreating := Recreate;
  for D in Databases do
  begin
    C := D.Config;
    if C.Database = '' then Continue;
    { A rejected database stays as is, so the guard rejects it on use: the suffix must not turn it into a "test" one }
    if ProblemOf(C) <> '' then Continue;
    C.Database := C.Database + '_test_' + Token;
    { created on first use: if no test uses the database, it does not need to be up }
    SetLength(Missing, Length(Missing) + 1);
    Missing[High(Missing)] := C;
    D.Disconnect;
    D.Configure(C);
  end;
end;

procedure BeginDatabase(T: TDatabaseCase);
var
  Wanted: TTestTraits;
  Name: string;
  D: TDatabase;
begin
  Queries := 0;
  Wanted := T.Traits;
  if Wanted = [] then Exit;
  if (Wanted <> [RefreshDatabase]) and (Wanted <> [DatabaseMigrations]) and (Wanted <> [DatabaseTruncation]) then
    raise ETestDatabase.Create(T.ClassName + '.Traits: choose only one of RefreshDatabase, DatabaseMigrations and DatabaseTruncation');
  if DatabaseMigrations in Wanted then
  begin
    Fresh(T.Seeder);
    Exit;
  end;
  if DatabaseTruncation in Wanted then
  begin
    if not Migrated then Fresh(nil)
    else if SeededWith <> nil then TruncateTables(T.ExceptTables);
    if T.Seeder <> nil then SeedQuiet(T.Seeder);
    { if this process dies halfway, the state is no longer that of a fresh migration }
    Emptied := True;
    Exit;
  end;
  if not Migrated or Emptied or (SeededWith <> T.Seeder) then Fresh(T.Seeder);
  for Name in T.ConnectionsToTransact do
  begin
    D := Clermont.Db.Db.Connection(Name);
    SetLength(Open, Length(Open) + 1);
    Open[High(Open)] := D.BeginTestTransaction;
    { goes away if something commits the transaction silently (CREATE, ALTER, TRUNCATE...) }
    D.Unprepared('SAVEPOINT ' + Marker);
  end;
end;

procedure EndDatabase(T: TDatabaseCase);
var
  I: Integer;
  D: TDatabase;
  Names: TStringArray;
begin
  Names := nil;
  if Open <> nil then Names := T.ConnectionsToTransact;
  for I := High(Open) downto 0 do
  begin
    { nil: BeginTestTransaction failed }
    if Open[I] = nil then Continue;
    try
      D := Clermont.Db.Db.Connection(Names[I]);
      D.Unprepared('RELEASE SAVEPOINT ' + Marker);
    except
      on E: Exception do Migrated := False;
    end;
    Open[I].Rollback;
  end;
  Open := nil;
  try
    if DatabaseMigrations in T.Traits then Migrated := False;
    if (DatabaseTruncation in T.Traits) and Migrated then TruncateTables(T.ExceptTables);
  except
    on E: Exception do Migrated := False;
  end;
end;

{ ---------- query count ---------- }

procedure OnQuery(const Query: TQueryExecuted);
begin
  InterlockedIncrement(Queries);
end;

procedure VerifyQueryCount(T: TDatabaseCase);
var
  Got: Integer;
begin
  if T.FExpected < 0 then Exit;
  Got := Queries;
  Check(Got = T.FExpected, 'Expected ' + IntToStr(T.FExpected) + ' database query(ies), ran ' + IntToStr(Got) + '.');
end;

{ ---------- TDatabaseCase ---------- }

constructor TDatabaseCase.Create;
begin
  FExpected := -1;
end;

function TDatabaseCase.Traits: TTestTraits;
begin
  Result := [];
end;

function TDatabaseCase.Seeder: TSeederClass;
begin
  Result := nil;
end;

function TDatabaseCase.ConnectionsToTransact: TStringArray;
begin
  Result := TStringArray.Create('');
end;

function TDatabaseCase.ExceptTables: TStringArray;
begin
  Result := nil;
end;

procedure TDatabaseCase.ExpectsDatabaseQueryCount(Count: Integer);
var
  D: TDatabase;
begin
  if not Listening then
    for D in Databases do D.Listen(@OnQuery);
  Listening := True;
  Queries := 0;
  FExpected := Count;
end;

procedure TDatabaseCase.Seed(C: TSeederClass);
begin
  if C = nil then raise ESeeder.Create('Seed(nil): no seeder given');
  SeedQuiet(C);
end;

procedure TDatabaseCase.Seed;
var
  C: TSeederClass;
begin
  C := FindSeeder('DatabaseSeeder');
  if C = nil then raise ESeeder.Create('DatabaseSeeder not found: create it with make:seeder DatabaseSeeder');
  Seed(C);
end;

procedure TDatabaseCase.Seed(const List: array of TSeederClass);
var
  I: Integer;
begin
  for I := 0 to High(List) do Seed(List[I]);
end;

function ShowValue(const V: TDbValue): string;
begin
  if V.IsNull then Result := 'null'
  else if V.Kind in [dkText, dkJson, dkDate, dkDateTime, dkTime] then Result := '''' + V.AsText + ''''
  else if V.Kind = dkBool then Result := IntToStr(V.AsInt)
  else Result := V.AsText;
end;

function ShowPairs(const Pairs: array of TDbValue): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to Length(Pairs) div 2 - 1 do
    Result := Result + #10'    ' + Pairs[I * 2].AsText + ': ' + ShowValue(Pairs[I * 2 + 1]);
end;

function NewQuery(const Table, Conn: string): TBuilder;
begin
  Result := Clermont.Db.Db.Connection(Conn).Table(Table);
end;

procedure TDatabaseCase.DoHas(const Table, Conn: string; const Pairs: array of TDbValue; Wanted: Boolean);
var
  Q: TBuilder;
  Msg: string;
  Total: Int64;
begin
  CountAssertion;
  Q := NewQuery(Table, Conn);
  Q.DoWherePairs('AND', Pairs);
  if Q.Exists = Wanted then Exit;
  if not Wanted then
    AssertionFailed('The table ' + Table + ' should not have a row with:' + ShowPairs(Pairs));
  Msg := 'The table ' + Table + ' does not have a row with:' + ShowPairs(Pairs);
  { rows that match on the first column help more than the first rows of the table }
  if Length(Pairs) > 2 then
  begin
    Q := NewQuery(Table, Conn);
    Q.DoWherePairs('AND', [Pairs[0], Pairs[1]]);
    Total := Q.Count;
    if Total > 0 then
    begin
      Q := NewQuery(Table, Conn);
      Q.DoWherePairs('AND', [Pairs[0], Pairs[1]]);
      AssertionFailed(Msg + #10'Similar (' + IntToStr(Total) + '):'#10 + Shorten(PrettyJson(Q.Limit(3).Get)));
    end;
  end;
  Total := NewQuery(Table, Conn).Count;
  if Total = 0 then AssertionFailed(Msg + #10'The table is empty.');
  AssertionFailed(Msg + #10'Table rows (' + IntToStr(Total) + '):'#10 +
    Shorten(PrettyJson(NewQuery(Table, Conn).Limit(3).Get)));
end;

function ConnOf(Model: TModelClass): string;
begin
  Result := InfoOf(Model).Db.Name;
end;

procedure TDatabaseCase.AssertDatabaseHas(const Table: string; const Pairs: array of TDbValue; const Connection: string);
begin
  DoHas(Table, Connection, Pairs, True);
end;

procedure TDatabaseCase.AssertDatabaseHas(Model: TModelClass; const Pairs: array of TDbValue);
begin
  DoHas(InfoOf(Model).TableName, ConnOf(Model), Pairs, True);
end;

procedure TDatabaseCase.AssertDatabaseMissing(const Table: string; const Pairs: array of TDbValue; const Connection: string);
begin
  DoHas(Table, Connection, Pairs, False);
end;

procedure TDatabaseCase.AssertDatabaseMissing(Model: TModelClass; const Pairs: array of TDbValue);
begin
  DoHas(InfoOf(Model).TableName, ConnOf(Model), Pairs, False);
end;

procedure TDatabaseCase.AssertDatabaseCount(const Table: string; Count: Int64; const Connection: string);
var
  Got: Int64;
begin
  Got := NewQuery(Table, Connection).Count;
  Check(Got = Count, 'The table ' + Table + ' should have ' + IntToStr(Count) + ' row(s), but has ' + IntToStr(Got) + '.');
end;

procedure TDatabaseCase.AssertDatabaseCount(Model: TModelClass; Count: Int64);
begin
  AssertDatabaseCount(InfoOf(Model).TableName, Count, ConnOf(Model));
end;

procedure TDatabaseCase.AssertDatabaseEmpty(const Table: string; const Connection: string);
begin
  AssertDatabaseCount(Table, 0, Connection);
end;

procedure TDatabaseCase.AssertDatabaseEmpty(Model: TModelClass);
begin
  AssertDatabaseCount(Model, 0);
end;

function RowOf(Model: TModelBase): TBuilder;
begin
  if Model = nil then raise EAssertionFailedError.Create('The model is nil.');
  Result := NewQuery(Model.Info.TableName, Model.Info.Db.Name);
  Result.DoWhere('AND', Model.Info.KeyColumn, '=', Model.KeyValue);
end;

function TitleOf(Model: TModelBase): string;
begin
  Result := Model.ClassName + ' ' + ShowValue(Model.KeyValue);
end;

procedure TDatabaseCase.DoSoftDeleted(Model: TModelBase; Wanted: Boolean);
const
  Words: array[Boolean] of string = ('should not be', 'should be');
var
  Q: TBuilder;
begin
  Check(RowOf(Model).Exists, TitleOf(Model) + ' is no longer in the table ' + Model.Info.TableName + '.');
  Q := RowOf(Model);
  Q.DoWhereNull('AND', Model.Info.DeletedAtColumn, True);
  Check(Q.Exists = Wanted, TitleOf(Model) + ' ' + Words[Wanted] + ' deleted (soft delete).');
end;

procedure TDatabaseCase.AssertSoftDeleted(Model: TModelBase);
begin
  DoSoftDeleted(Model, True);
end;

procedure TDatabaseCase.AssertNotSoftDeleted(Model: TModelBase);
begin
  DoSoftDeleted(Model, False);
end;

procedure TDatabaseCase.AssertSoftDeleted(const Table: string; const Pairs: array of TDbValue; const Connection, DeletedAt: string);
var
  Q: TBuilder;
begin
  Q := NewQuery(Table, Connection);
  Q.DoWherePairs('AND', Pairs);
  Q.DoWhereNull('AND', DeletedAt, True);
  Check(Q.Exists, 'The table ' + Table + ' does not have a soft deleted row with:' + ShowPairs(Pairs));
end;

procedure TDatabaseCase.AssertNotSoftDeleted(const Table: string; const Pairs: array of TDbValue;
  const Connection, DeletedAt: string);
var
  Q: TBuilder;
begin
  Q := NewQuery(Table, Connection);
  Q.DoWherePairs('AND', Pairs);
  Q.DoWhereNull('AND', DeletedAt, False);
  Check(Q.Exists, 'The table ' + Table + ' does not have an active row (not soft deleted) with:' + ShowPairs(Pairs));
end;

procedure TDatabaseCase.AssertModelExists(Model: TModelBase);
begin
  Check(RowOf(Model).Exists, TitleOf(Model) + ' is not in the table ' + Model.Info.TableName + '.');
end;

procedure TDatabaseCase.AssertModelMissing(Model: TModelBase);
begin
  Check(not RowOf(Model).Exists, TitleOf(Model) + ' is still in the table ' + Model.Info.TableName + '.');
end;

end.
