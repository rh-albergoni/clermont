{ Database commands: migrate*, db:*, schema:dump and model:prune.
  Each one is a function options -> exit code; RunDbCommand('migrate', ['--step']) runs one by name.
  Clermont.Db.Register adds the list to Clermont. }
unit Clermont.Db.Commands;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Db.Cli;

type
  { Deletes (or just counts, with Pretend) what the model says is prunable. Returns the count }
  TPruneFunc = function(Model: TClass; Chunk: Integer; Pretend: Boolean): Int64;

var
  { schema/ folder }
  DatabasePath: string = 'database';
  { HOOK (Clermont.Events): DatabaseBusy event, from db:monitor --max }
  OnDatabaseBusy: procedure(const Connection: string; Connections: Integer) = nil;

function DbCommands: TCliCommands;
function RunDbCommand(const Name: string; const Argv: array of string): Integer;

{ HOOK (ORM): a model with Prunable registers itself }
procedure RegisterPrunable(Model: TClass; Prune: TPruneFunc);

implementation

uses
  Clermont.Scope, Clermont.Json, Clermont.Db, Clermont.Db.Driver, Clermont.Schema, Clermont.Schema.State, Clermont.Migration, Clermont.Seeder, Clermont.Make;

type
  TPrunable = record
    Model: TClass;
    Prune: TPruneFunc;
  end;

var
  Prunables: array of TPrunable;

procedure RegisterPrunable(Model: TClass; Prune: TPruneFunc);
begin
  SetLength(Prunables, Length(Prunables) + 1);
  Prunables[High(Prunables)].Model := Model;
  Prunables[High(Prunables)].Prune := Prune;
end;

function ConnectionName(const O: TOptions): string;
begin
  Result := O.Value('database');
  if Result = '' then Result := Schema.Db.Config.Driver;
end;

{ ---------- migrate ---------- }

{ The database may not exist yet }
procedure EnsureDatabase(const O: TOptions);
var
  S: TSchema;
  C: TDbConfig;
  T: TDatabase;
begin
  S := Schema.Connection(O.Value('database'));
  try
    S.Rows('SELECT 1', []);
    Exit;
  except
    on E: EDb do
      if not S.Db.Dialect.IsUnknownDatabase(E) or O.Has('pretend') then raise;
  end;
  C := S.Db.Config;
  if not O.Has('force') then
  begin
    CliWarn('Database ' + C.Database + ' does not exist');
    if not Confirm('Do you want to create it?') then raise ECli.Create('Database not created. To create it without asking, use --force');
  end;
  T := TDatabase.Create;
  try
    C.Database := '';
    T.Configure(C);
    T.Execute(T.Dialect.CreateDatabaseSql(S.Db.Config.Database));
  finally
    T.Free;
  end;
end;

function SchemaFile(const O: TOptions): string;
begin
  Result := O.Value('schema-path');
  if Result = '' then Result := IncludeTrailingPathDelimiter(DatabasePath) + 'schema/' + ConnectionName(O) + '-schema.sql';
end;

procedure PrepareDatabase(M: TMigrator; const O: TOptions);
var
  T: TCliTask;
  F: string;
begin
  if not M.RepositoryExists then
  begin
    CliInfo('Preparing the database');
    T.Start('Creating the migrations table');
    try
      M.CreateRepository;
    except
      T.Finish('FAIL');
      raise;
    end;
    T.Finish('DONE');
  end;
  if M.HasRunAnyMigrations then Exit;
  F := SchemaFile(O);
  if not FileExists(F) then
  begin
    if O.Value('schema-path') <> '' then raise ECli.Create('Schema file not found: ' + F);
    Exit;
  end;
  CliInfo('Loading the saved schema');
  T.Start(F);
  try
    { the file recreates the migrations table }
    M.DeleteRepository;
    LoadSchemaFrom(M.Schema, F);
    if not M.RepositoryExists then M.CreateRepository;
  except
    T.Finish('FAIL');
    raise;
  end;
  T.Finish('DONE');
  FireMigrationEvent(meSchemaLoaded, '', F);
end;

procedure NeedLock(M: TMigrator);
begin
  if not M.Lock then raise ECli.Create('Another migration is running on this database');
end;

procedure DoMigrate(const O: TOptions; Pretend, Step: Boolean);
var
  M: TMigrator;
begin
  M := TMigrator.Create(O.Value('database'));
  try
    if O.Has('isolated') then
    begin
      if not M.Lock(0) then
      begin
        CliInfo('The [migrate] command is already running');
        Exit;
      end;
    end
    else NeedLock(M);
    if not Pretend then PrepareDatabase(M, O);
    if not O.Has('schema-only') then M.Run(Pretend, Step);
  finally
    M.Free; { releases the lock }
  end;
end;

function Seed(const Name: string): Integer;
var
  C: TSeederClass;
  Title: string;
  Began: Int64;
begin
  Title := Name;
  if Title = '' then Title := 'DatabaseSeeder';
  C := FindSeeder(Title);
  if C = nil then raise ECli.Create('Seeder not found: ' + Title);
  CliInfo('Seeding the database');
  if not SameText(C.ClassName, 'TDatabaseSeeder') then
    CliTwoColumns(C.ClassName, Paint('RUNNING', pcYellow, True));
  Began := MicrosecondsNow;
  RunSeeder(C);
  if not SameText(C.ClassName, 'TDatabaseSeeder') then
  begin
    CliTwoColumns(C.ClassName, Paint(IntToStr((MicrosecondsNow - Began) div 1000) + ' ms', pcGray) + ' ' + Paint('DONE', pcGreen, True));
    CliLine;
  end;
  Result := 0;
end;

function WantsSeed(const O: TOptions): Boolean;
begin
  Result := O.Has('seed') or O.Has('seeder');
  { seeders write through the default Db: on another connection they would go to the wrong database }
  if Result and O.Has('database') then
    raise ECli.Create('--seed and --database cannot be used together: seeders write to the default connection');
  if Result and (FindSeeder(O.Value('seeder', 'DatabaseSeeder')) = nil) then
    raise ECli.Create('Seeder not found: ' + O.Value('seeder', 'DatabaseSeeder'));
end;

function CmdMigrate(const O: TOptions): Integer;
var
  Seeds: Boolean;
begin
  if not ConfirmToProceed(O) then Exit(1);
  try
    Seeds := WantsSeed(O);
    EnsureDatabase(O);
    DoMigrate(O, O.Has('pretend'), O.Has('step'));
    if Seeds and not O.Has('pretend') then Seed(O.Value('seeder'));
  except
    on E: Exception do
    begin
      if not O.Has('graceful') then raise;
      CliWarn(E.Message);
    end;
  end;
  Result := 0;
end;

procedure Wipe(S: TSchema; Views: Boolean);
var
  T: TCliTask;
begin
  T.Start('Dropping all tables');
  try
    if Views then S.DropAllViews;
    S.DropAllTables;
  except
    T.Finish('FAIL');
    raise;
  end;
  T.Finish('DONE');
end;

function CmdFresh(const O: TOptions): Integer;
var
  M: TMigrator;
  Seeds: Boolean;
begin
  if not ConfirmToProceed(O) then Exit(1);
  Seeds := WantsSeed(O);
  EnsureDatabase(O);
  M := TMigrator.Create(O.Value('database'));
  try
    { the same lock covers dropping and recreating }
    NeedLock(M);
    CliLine;
    Wipe(M.Schema, O.Has('drop-views'));
    DoMigrate(O, False, O.Has('step'));
  finally
    M.Free;
  end;
  FireMigrationEvent(meDatabaseRefreshed);
  if Seeds then Seed(O.Value('seeder'));
  Result := 0;
end;

function CmdRefresh(const O: TOptions): Integer;
var
  M: TMigrator;
  Seeds: Boolean;
begin
  if not ConfirmToProceed(O) then Exit(1);
  Seeds := WantsSeed(O);
  M := TMigrator.Create(O.Value('database'));
  try
    NeedLock(M);
    if O.Int('step') > 0 then M.Rollback(O.Int('step')) else M.Reset;
    DoMigrate(O, False, False);
  finally
    M.Free;
  end;
  FireMigrationEvent(meDatabaseRefreshed);
  if Seeds then Seed(O.Value('seeder'));
  Result := 0;
end;

function CmdRollback(const O: TOptions): Integer;
var
  M: TMigrator;
  Steps, Batch: Integer;
begin
  Steps := O.Int('step');
  Batch := O.Int('batch');
  if O.Has('step') and (Steps < 1) then raise ECli.Create('Use --step=N, with N greater than zero');
  if O.Has('batch') and (Batch < 1) then raise ECli.Create('Use --batch=N, with N greater than zero');
  if not ConfirmToProceed(O) then Exit(1);
  M := TMigrator.Create(O.Value('database'));
  try
    NeedLock(M);
    M.Rollback(Steps, Batch, O.Has('pretend'));
  finally
    M.Free;
  end;
  Result := 0;
end;

function CmdReset(const O: TOptions): Integer;
var
  M: TMigrator;
begin
  if not ConfirmToProceed(O) then Exit(1);
  M := TMigrator.Create(O.Value('database'));
  try
    NeedLock(M);
    if M.RepositoryExists then M.Reset(O.Has('pretend')) else CliWarn('Migrations table not found');
  finally
    M.Free;
  end;
  Result := 0;
end;

function CmdInstall(const O: TOptions): Integer;
var
  M: TMigrator;
begin
  M := TMigrator.Create(O.Value('database'));
  try
    NeedLock(M);
    if not M.RepositoryExists then M.CreateRepository;
  finally
    M.Free;
  end;
  CliInfo('Migrations table created');
  Result := 0;
end;

function CmdStatus(const O: TOptions): Integer;
var
  M: TMigrator;
  L: TMigrationStatuses;
  I, Shown, Pending: Integer;
  S: string;
begin
  M := TMigrator.Create(O.Value('database'));
  try
    if not M.RepositoryExists then
    begin
      CliError('Migrations table not found');
      Exit(1);
    end;
    L := M.Status;
  finally
    M.Free;
  end;
  Shown := 0;
  Pending := 0;
  for I := 0 to High(L) do
  begin
    case L[I].State of
      msRan: S := '[' + IntToStr(L[I].Batch) + '] ' + Paint('Ran', pcGreen, True);
      msSkipped: S := Paint('Skipped', pcGray, True);
    else
      S := Paint('Pending', pcYellow, True);
      Inc(Pending);
    end;
    if O.Has('pending') and (L[I].State <> msPending) then Continue;
    if Shown = 0 then
    begin
      CliLine;
      CliTwoColumns(Paint('Migration name', pcGray), Paint('Batch / Status', pcGray));
    end;
    Inc(Shown);
    CliTwoColumns(L[I].Name, S);
  end;
  if Shown > 0 then CliLine
  else if O.Has('pending') then CliInfo('No pending migrations')
  else CliInfo('No migrations found');
  { --pending=2 exits with code 2 if there are pending migrations }
  Result := 0;
  if Pending > 0 then Result := O.Int('pending');
end;

{ ---------- schema:dump, db:wipe, db:seed ---------- }

function CmdDump(const O: TOptions): Integer;
var
  S: TSchema;
  F, Table, Msg: string;
begin
  S := Schema.Connection(O.Value('database'));
  F := O.Value('path');
  if F = '' then F := SchemaFile(O);
  Table := MigrationTable;
  if O.Has('without-migration-data') then Table := '';
  DumpSchemaTo(S, F, Table);
  FireMigrationEvent(meSchemaDumped, '', F);
  Msg := 'Database schema saved to ' + F;
  if O.Has('prune') then
  begin
    Msg := Msg + '; ' + IntToStr(PruneMigrations) + ' migration(s) deleted';
    FireMigrationEvent(meMigrationsPruned, '', 'database/migrations');
  end;
  CliInfo(Msg);
  Result := 0;
end;

function CmdWipe(const O: TOptions): Integer;
var
  S: TSchema;
begin
  if not ConfirmToProceed(O) then Exit(1);
  S := Schema.Connection(O.Value('database'));
  if O.Has('drop-views') then
  begin
    S.DropAllViews;
    CliInfo('All views were dropped');
  end;
  S.DropAllTables;
  CliInfo('All tables were dropped');
  Result := 0;
end;

function CmdSeed(const O: TOptions): Integer;
var
  Name: string;
begin
  if not ConfirmToProceed(O) then Exit(1);
  Name := O.Arg(0);
  if Name = '' then Name := O.Value('class');
  Result := Seed(Name);
end;

{ ---------- queries ---------- }

function Num(V: Int64): TJson;
begin
  Result := TJson.New(jkNumber, IntToStr(V));
end;

function Txt(const S: string): TJson;
begin
  Result := TJson.New(jkString, S);
end;

function TxtOrNull(const S: string): TJson;
begin
  if S = '' then Result := TJson.New(jkNull) else Result := Txt(S);
end;

function Join(const A: TStringArray): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(A) do
  begin
    if I > 0 then Result := Result + ', ';
    Result := Result + A[I];
  end;
end;

function TxtList(const A: TStringArray): TJson;
var
  I: Integer;
begin
  Result := TJson.New(jkArray);
  for I := 0 to High(A) do Result.Add('', Txt(A[I]));
end;

function OpenConnections(S: TSchema): Integer;
var
  R: TDbRows;
begin
  R := S.Rows(S.Db.Dialect.OpenConnectionsSql, []);
  Result := StrToInt(R[0][High(R[0])]);
end;

function CountRows(S: TSchema; const Table: string): Int64;
begin
  Result := StrToInt64(S.Rows('SELECT COUNT(*) FROM ' + S.Db.Dialect.QuoteAny(Table), [])[0][0]);
end;

function CmdShow(const O: TOptions): Integer;
var
  S: TSchema;
  Server: TStringArray;
  Tables: TTableInfos;
  Views: TStringArray;
  C: TDbConfig;
  I, Open: Integer;
  Total: Int64;
  Counts: array of Int64;
  J, L, X: TJson;
  Detail: string;
begin
  S := Schema.Connection(O.Value('database'));
  C := S.Db.Config;
  Server := S.Rows(S.Db.Dialect.ServerSql, [])[0];
  Open := OpenConnections(S);
  Tables := S.GetTables;
  Views := nil;
  if O.Has('views') then Views := S.GetViews;
  Counts := nil;
  SetLength(Counts, Length(Tables));
  Total := 0;
  for I := 0 to High(Tables) do
  begin
    Total := Total + Tables[I].Size;
    if O.Has('counts') then Counts[I] := CountRows(S, Tables[I].Name);
  end;
  Result := 0;
  if O.Has('json') then
  begin
    BeginScope;
    try
      J := TJson.New(jkObject);
      X := TJson.New(jkObject);
      X.Add('name', Txt(Server[0]));
      X.Add('version', Txt(Server[1]));
      X.Add('connection', Txt(ConnectionName(O)));
      X.Add('database', Txt(C.Database));
      X.Add('open_connections', Num(Open));
      J.Add('platform', X);
      L := TJson.New(jkArray);
      for I := 0 to High(Tables) do
      begin
        X := TJson.New(jkObject);
        X.Add('table', Txt(Tables[I].Name));
        X.Add('size', Num(Tables[I].Size));
        if O.Has('counts') then X.Add('rows', Num(Counts[I])) else X.Add('rows', TJson.New(jkNull));
        X.Add('engine', TxtOrNull(Tables[I].Engine));
        X.Add('collation', TxtOrNull(Tables[I].Collation));
        X.Add('comment', TxtOrNull(Tables[I].Comment));
        L.Add('', X);
      end;
      J.Add('tables', L);
      if O.Has('views') then J.Add('views', TxtList(Views));
      CliLine(J.AsString);
    finally
      EndScope;
    end;
    Exit;
  end;
  CliLine;
  CliTwoColumns(Paint(Server[0], pcGreen, True), Server[1]);
  CliTwoColumns('Connection', ConnectionName(O));
  CliTwoColumns('Database', C.Database);
  CliTwoColumns('Host', C.Host);
  CliTwoColumns('Port', IntToStr(C.Port));
  CliTwoColumns('Username', C.User);
  CliTwoColumns('Open Connections', IntToStr(Open));
  CliTwoColumns('Tables', IntToStr(Length(Tables)));
  if Total > 0 then CliTwoColumns('Total Size', FileSizeText(Total));
  CliLine;
  if Length(Tables) > 0 then
  begin
    Detail := 'Size';
    if O.Has('counts') then Detail := 'Size / ' + Paint('Rows', pcYellow, True);
    CliTwoColumns(Paint('Table', pcGreen, True), Detail);
    for I := 0 to High(Tables) do
    begin
      Detail := FileSizeText(Tables[I].Size);
      if O.Has('counts') then Detail := Detail + ' / ' + Paint(IntToStr(Counts[I]), pcYellow, True);
      CliTwoColumns(Tables[I].Name, Detail);
    end;
    CliLine;
  end;
  if Length(Views) > 0 then
  begin
    CliTwoColumns(Paint('View', pcGreen, True), Paint('Rows', pcGreen, True));
    for I := 0 to High(Views) do CliTwoColumns(Views[I], IntToStr(CountRows(S, Views[I])));
    CliLine;
  end;
end;

function CmdTable(const O: TOptions): Integer;
var
  S: TSchema;
  T: TTableInfo;
  Found: Boolean;
  Cols: TColumnInfos;
  Idx: TIndexInfos;
  Keys: TForeignKeyInfos;
  I: Integer;
  A: string;
  J, L, X: TJson;

  procedure Attr(const V: string);
  begin
    if V = '' then Exit;
    if A <> '' then A := A + ', ';
    A := A + V;
  end;

  procedure ColumnAttributes(const C: TColumnInfo);
  begin
    A := '';
    Attr(C.TypeName);
    Attr(C.Generation);
    if C.AutoIncrement then Attr('autoincrement');
    if C.Nullable then Attr('nullable');
    if C.Invisible then Attr('invisible');
    Attr(C.Collation);
  end;

  procedure IndexAttributes(const X_: TIndexInfo);
  begin
    A := '';
    Attr(X_.TypeName);
    if Length(X_.Columns) > 1 then Attr('compound');
    if X_.Primary then Attr('primary') else if X_.Unique then Attr('unique');
  end;

begin
  if O.Arg(0) = '' then raise ECli.Create('Provide the table: db:table customers');
  S := Schema.Connection(O.Value('database'));
  Found := False;
  for T in S.GetTables do
    if SameText(T.Name, O.Arg(0)) then
    begin
      Found := True;
      Break;
    end;
  if not Found then
  begin
    CliWarn('The table [' + O.Arg(0) + '] does not exist');
    Exit(1);
  end;
  Cols := S.GetColumns(T.Name);
  Idx := S.GetIndexes(T.Name);
  Keys := S.GetForeignKeys(T.Name);
  Result := 0;
  if O.Has('json') then
  begin
    BeginScope;
    try
      J := TJson.New(jkObject);
      X := TJson.New(jkObject);
      X.Add('name', Txt(T.Name));
      X.Add('columns', Num(Length(Cols)));
      X.Add('size', Num(T.Size));
      X.Add('comment', TxtOrNull(T.Comment));
      X.Add('collation', TxtOrNull(T.Collation));
      X.Add('engine', TxtOrNull(T.Engine));
      J.Add('table', X);
      L := TJson.New(jkArray);
      for I := 0 to High(Cols) do
      begin
        X := TJson.New(jkObject);
        ColumnAttributes(Cols[I]);
        X.Add('column', Txt(Cols[I].Name));
        X.Add('attributes', Txt(A));
        if Cols[I].HasDefault then X.Add('default', Txt(Cols[I].Default)) else X.Add('default', TJson.New(jkNull));
        X.Add('type', Txt(Cols[I].FullType));
        L.Add('', X);
      end;
      J.Add('columns', L);
      L := TJson.New(jkArray);
      for I := 0 to High(Idx) do
      begin
        X := TJson.New(jkObject);
        IndexAttributes(Idx[I]);
        X.Add('name', Txt(Idx[I].Name));
        X.Add('columns', TxtList(Idx[I].Columns));
        X.Add('attributes', Txt(A));
        L.Add('', X);
      end;
      J.Add('indexes', L);
      L := TJson.New(jkArray);
      for I := 0 to High(Keys) do
      begin
        X := TJson.New(jkObject);
        X.Add('name', Txt(Keys[I].Name));
        X.Add('columns', TxtList(Keys[I].Columns));
        X.Add('foreign_table', Txt(Keys[I].ForeignTable));
        X.Add('foreign_columns', TxtList(Keys[I].ForeignColumns));
        X.Add('on_update', Txt(Keys[I].OnUpdate));
        X.Add('on_delete', Txt(Keys[I].OnDelete));
        L.Add('', X);
      end;
      J.Add('foreign_keys', L);
      CliLine(J.AsString);
    finally
      EndScope;
    end;
    Exit;
  end;
  CliLine;
  CliTwoColumns(Paint(T.Name, pcGreen, True), Paint(T.Comment, pcGray));
  CliTwoColumns('Columns', IntToStr(Length(Cols)));
  CliTwoColumns('Size', FileSizeText(T.Size));
  CliTwoColumns('Engine', T.Engine);
  CliTwoColumns('Collation', T.Collation);
  CliLine;
  CliTwoColumns(Paint('Column', pcGreen, True), 'Type');
  for I := 0 to High(Cols) do
  begin
    ColumnAttributes(Cols[I]);
    if Cols[I].HasDefault then
      CliTwoColumns(Cols[I].Name + ' ' + Paint(A, pcGray), Paint(Cols[I].Default, pcGray) + ' ' + Cols[I].FullType)
    else
      CliTwoColumns(Cols[I].Name + ' ' + Paint(A, pcGray), Cols[I].FullType);
  end;
  CliLine;
  if Length(Idx) > 0 then
  begin
    CliTwoColumns(Paint('Index', pcGreen, True), '');
    for I := 0 to High(Idx) do
    begin
      IndexAttributes(Idx[I]);
      CliTwoColumns(Idx[I].Name + ' ' + Paint(Join(Idx[I].Columns), pcGray), A);
    end;
    CliLine;
  end;
  if Length(Keys) > 0 then
  begin
    CliTwoColumns(Paint('Foreign Key', pcGreen, True), 'On Update / On Delete');
    for I := 0 to High(Keys) do
      CliTwoColumns(Keys[I].Name + ' ' + Paint(Join(Keys[I].Columns) + ' references ' + Join(Keys[I].ForeignColumns) +
        ' on ' + Keys[I].ForeignTable, pcGray), Keys[I].OnUpdate + ' / ' + Keys[I].OnDelete);
    CliLine;
  end;
end;

function CmdMonitor(const O: TOptions): Integer;
var
  Names: TStringArray;
  I, N, Max: Integer;
  Busy: Boolean;
  S, Name: string;
begin
  Max := O.Int('max');
  Names := O.All('databases');
  if Names = nil then
  begin
    SetLength(Names, 1);
    Names[0] := '';
  end;
  CliLine;
  CliTwoColumns(Paint('Database name', pcGray), Paint('Connections', pcGray));
  for I := 0 to High(Names) do
  begin
    N := OpenConnections(Schema.Connection(Names[I]));
    Name := Names[I];
    if Name = '' then Name := ConnectionName(O);
    Busy := (Max > 0) and (N >= Max);
    if Busy then S := Paint('ALERT', pcYellow, True) else S := Paint('OK', pcGreen, True);
    CliTwoColumns(Name, '[' + IntToStr(N) + '] ' + S);
    if Busy and (OnDatabaseBusy <> nil) then OnDatabaseBusy(Name, N);
  end;
  CliLine;
  Result := 0;
end;

function CmdPrune(const O: TOptions): Integer;
var
  Only, Except_: TStringArray;
  I, Chunk, Used: Integer;
  N: Int64;
  Name: string;

  function Listed(const A: TStringArray): Boolean;
  var
    K: Integer;
  begin
    for K := 0 to High(A) do
      if SameText(A[K], Name) or SameText('T' + A[K], Name) then Exit(True);
    Result := False;
  end;

begin
  Only := O.All('model');
  Except_ := O.All('except');
  if (Only <> nil) and (Except_ <> nil) then raise ECli.Create('--model and --except cannot be used together');
  Chunk := O.Int('chunk', 1000);
  if Chunk < 1 then raise ECli.Create('--chunk must be greater than zero');
  Used := 0;
  for I := 0 to High(Prunables) do
  begin
    Name := Prunables[I].Model.ClassName;
    if (Only <> nil) and not Listed(Only) then Continue;
    if Listed(Except_) then Continue;
    Inc(Used);
    BeginScope;
    try
      N := Prunables[I].Prune(Prunables[I].Model, Chunk, O.Has('pretend'));
    finally
      EndScope;
    end;
    if N = 0 then CliInfo('No records of [' + Name + '] to delete')
    else if O.Has('pretend') then CliInfo(IntToStr(N) + ' record(s) of [' + Name + '] would be deleted')
    else CliTwoColumns(Name, IntToStr(N) + ' record(s)');
  end;
  if Used = 0 then CliInfo('No model with Prunable found');
  Result := 0;
end;

{ ---------- list ---------- }

function DbCommands: TCliCommands;
const
  Base = '{--database= : Connection} ';
  Force = '{--force : Run in production without asking} ';
  Seed_ = '{--seed : Run the seeders at the end} {--seeder= : Seeder class} ';
  Path_ = '{--schema-path= : Schema file} {--schema-only : Only load the schema file} ';

  procedure Add(const Name, Signature, Description: string; Run: TCliFunc);
  begin
    SetLength(DbCommands, Length(DbCommands) + 1);
    DbCommands[High(DbCommands)].Name := Name;
    DbCommands[High(DbCommands)].Signature := Trim(Signature);
    DbCommands[High(DbCommands)].Description := Description;
    DbCommands[High(DbCommands)].Run := Run;
  end;

begin
  Result := nil;
  Add('migrate', Base + Force + Path_ + '{--pretend : Only show the SQL} ' + Seed_ +
    '{--step : One batch per migration} {--graceful : Exit code 0 even on error} ' +
    '{--isolated : Do not wait if another server is migrating}', 'Run the pending migrations', @CmdMigrate);
  Add('migrate:install', Base, 'Create the migrations table', @CmdInstall);
  Add('migrate:status', Base + '{--pending= : Only pending ones. With a value, use it as the exit code if there are any}',
    'Show the status of each migration', @CmdStatus);
  Add('migrate:rollback', Base + Force + '{--pretend : Only show the SQL} {--step= : How many migrations to roll back} ' +
    '{--batch= : Batch to roll back}', 'Roll back the last batch of migrations', @CmdRollback);
  Add('migrate:reset', Base + Force + '{--pretend : Only show the SQL}', 'Roll back all migrations', @CmdReset);
  Add('migrate:refresh', Base + Force + Seed_ + '{--step= : How many migrations to roll back and run again}',
    'Roll back the migrations and run them again', @CmdRefresh);
  Add('migrate:fresh', Base + Force + Path_ + Seed_ + '{--drop-views : Drop the views too} ' +
    '{--step : One batch per migration}', 'DROP all tables and run all migrations', @CmdFresh);
  Add('schema:dump', Base + '{--path= : Output file} {--prune : Delete the existing migrations} ' +
    '{--without-migration-data : Leave out the list of migrations already run}', 'Save the database schema to a file', @CmdDump);
  Add('db:seed', '{class? : Seeder class} {--class= : Seeder class} ' + Force, 'Seed the database', @CmdSeed);
  Add('db:wipe', Base + Force + '{--drop-views : Drop the views too}', 'DROP all tables', @CmdWipe);
  Add('db:show', Base + '{--json : Output as JSON} {--counts : Count the records (slow)} {--views : Show the views}',
    'Show a summary of the database', @CmdShow);
  Add('db:table', '{table : Table} ' + Base + '{--json : Output as JSON}', 'Show the columns, indexes and keys of a table', @CmdTable);
  Add('db:monitor', '{--databases= : Connections, separated by commas} {--max= : Limit of open connections}',
    'Show the open connections on the server', @CmdMonitor);
  Add('model:prune', '{--model=* : Only these models} {--except=* : All but these models} ' +
    '{--chunk= : Records at a time (1000)} {--pretend : Only count}', 'Delete records that are no longer needed', @CmdPrune);
end;

function RunDbCommand(const Name: string; const Argv: array of string): Integer;
begin
  Result := RunCli(DbCommands, Name, Argv);
end;

end.
