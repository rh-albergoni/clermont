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

function ConnectionName(const Options: TOptions): string;
begin
  Result := Options.Value('database');
  if Result = '' then Result := Schema.Db.Config.Driver;
end;

{ ---------- migrate ---------- }

{ The database may not exist yet }
procedure EnsureDatabase(const Options: TOptions);
var
  Connection: TSchema;
  Settings: TDbConfig;
  Database: TDatabase;
begin
  Connection := Schema.Connection(Options.Value('database'));
  try
    Connection.Rows('SELECT 1', []);
    Exit;
  except
    on E: EDb do
      if not Connection.Db.Dialect.IsUnknownDatabase(E) or Options.Has('pretend') then raise;
  end;
  Settings := Connection.Db.Config;
  if not Options.Has('force') then
  begin
    CliWarn('Database ' + Settings.Database + ' does not exist');
    if not Confirm('Do you want to create it?') then raise ECli.Create('Database not created. To create it without asking, use --force');
  end;
  Database := TDatabase.Create;
  try
    Settings.Database := '';
    Database.Configure(Settings);
    Database.Execute(Database.Dialect.CreateDatabaseSql(Connection.Db.Config.Database));
  finally
    Database.Free;
  end;
end;

function SchemaFile(const Options: TOptions): string;
begin
  Result := Options.Value('schema-path');
  if Result = '' then Result := IncludeTrailingPathDelimiter(DatabasePath) + 'schema/' + ConnectionName(Options) + '-schema.sql';
end;

procedure PrepareDatabase(Migrator: TMigrator; const Options: TOptions);
var
  CliTask: TCliTask;
  FileName: string;
begin
  if not Migrator.RepositoryExists then
  begin
    CliInfo('Preparing the database');
    CliTask.Start('Creating the migrations table');
    try
      Migrator.CreateRepository;
    except
      CliTask.Finish('FAIL');
      raise;
    end;
    CliTask.Finish('DONE');
  end;
  if Migrator.HasRunAnyMigrations then Exit;
  FileName := SchemaFile(Options);
  if not FileExists(FileName) then
  begin
    if Options.Value('schema-path') <> '' then raise ECli.Create('Schema file not found: ' + FileName);
    Exit;
  end;
  CliInfo('Loading the saved schema');
  CliTask.Start(FileName);
  try
    { the file recreates the migrations table }
    Migrator.DeleteRepository;
    LoadSchemaFrom(Migrator.Schema, FileName);
    if not Migrator.RepositoryExists then Migrator.CreateRepository;
  except
    CliTask.Finish('FAIL');
    raise;
  end;
  CliTask.Finish('DONE');
  FireMigrationEvent(meSchemaLoaded, '', FileName);
end;

procedure NeedLock(Migrator: TMigrator);
begin
  if not Migrator.Lock then raise ECli.Create('Another migration is running on this database');
end;

procedure DoMigrate(const Options: TOptions; Pretend, Step: Boolean);
var
  Migrator: TMigrator;
begin
  Migrator := TMigrator.Create(Options.Value('database'));
  try
    if Options.Has('isolated') then
    begin
      if not Migrator.Lock(0) then
      begin
        CliInfo('The [migrate] command is already running');
        Exit;
      end;
    end
    else NeedLock(Migrator);
    if not Pretend then PrepareDatabase(Migrator, Options);
    if not Options.Has('schema-only') then Migrator.Run(Pretend, Step);
  finally
    Migrator.Free; { releases the lock }
  end;
end;

function Seed(const Name: string): Integer;
var
  Seeder: TSeederClass;
  Title: string;
  Began: Int64;
begin
  Title := Name;
  if Title = '' then Title := 'DatabaseSeeder';
  Seeder := FindSeeder(Title);
  if Seeder = nil then raise ECli.Create('Seeder not found: ' + Title);
  CliInfo('Seeding the database');
  if not SameText(Seeder.ClassName, 'TDatabaseSeeder') then
    CliTwoColumns(Seeder.ClassName, Paint('RUNNING', pcYellow, True));
  Began := MicrosecondsNow;
  RunSeeder(Seeder);
  if not SameText(Seeder.ClassName, 'TDatabaseSeeder') then
  begin
    CliTwoColumns(Seeder.ClassName, Paint(IntToStr((MicrosecondsNow - Began) div 1000) + ' ms', pcGray) + ' ' + Paint('DONE', pcGreen, True));
    CliLine;
  end;
  Result := 0;
end;

function WantsSeed(const Options: TOptions): Boolean;
begin
  Result := Options.Has('seed') or Options.Has('seeder');
  { seeders write through the default Db: on another connection they would go to the wrong database }
  if Result and Options.Has('database') then
    raise ECli.Create('--seed and --database cannot be used together: seeders write to the default connection');
  if Result and (FindSeeder(Options.Value('seeder', 'DatabaseSeeder')) = nil) then
    raise ECli.Create('Seeder not found: ' + Options.Value('seeder', 'DatabaseSeeder'));
end;

function CmdMigrate(const Options: TOptions): Integer;
var
  Seeds: Boolean;
begin
  if not ConfirmToProceed(Options) then Exit(1);
  try
    Seeds := WantsSeed(Options);
    EnsureDatabase(Options);
    DoMigrate(Options, Options.Has('pretend'), Options.Has('step'));
    if Seeds and not Options.Has('pretend') then Seed(Options.Value('seeder'));
  except
    on E: Exception do
    begin
      if not Options.Has('graceful') then raise;
      CliWarn(E.Message);
    end;
  end;
  Result := 0;
end;

procedure Wipe(Schema: TSchema; Views: Boolean);
var
  CliTask: TCliTask;
begin
  CliTask.Start('Dropping all tables');
  try
    if Views then Schema.DropAllViews;
    Schema.DropAllTables;
  except
    CliTask.Finish('FAIL');
    raise;
  end;
  CliTask.Finish('DONE');
end;

function CmdFresh(const Options: TOptions): Integer;
var
  Migrator: TMigrator;
  Seeds: Boolean;
begin
  if not ConfirmToProceed(Options) then Exit(1);
  Seeds := WantsSeed(Options);
  EnsureDatabase(Options);
  Migrator := TMigrator.Create(Options.Value('database'));
  try
    { the same lock covers dropping and recreating }
    NeedLock(Migrator);
    CliLine;
    Wipe(Migrator.Schema, Options.Has('drop-views'));
    DoMigrate(Options, False, Options.Has('step'));
  finally
    Migrator.Free;
  end;
  FireMigrationEvent(meDatabaseRefreshed);
  if Seeds then Seed(Options.Value('seeder'));
  Result := 0;
end;

function CmdRefresh(const Options: TOptions): Integer;
var
  Migrator: TMigrator;
  Seeds: Boolean;
begin
  if not ConfirmToProceed(Options) then Exit(1);
  Seeds := WantsSeed(Options);
  Migrator := TMigrator.Create(Options.Value('database'));
  try
    NeedLock(Migrator);
    if Options.Int('step') > 0 then Migrator.Rollback(Options.Int('step')) else Migrator.Reset;
    DoMigrate(Options, False, False);
  finally
    Migrator.Free;
  end;
  FireMigrationEvent(meDatabaseRefreshed);
  if Seeds then Seed(Options.Value('seeder'));
  Result := 0;
end;

function CmdRollback(const Options: TOptions): Integer;
var
  Migrator: TMigrator;
  Steps, Batch: Integer;
begin
  Steps := Options.Int('step');
  Batch := Options.Int('batch');
  if Options.Has('step') and (Steps < 1) then raise ECli.Create('Use --step=N, with N greater than zero');
  if Options.Has('batch') and (Batch < 1) then raise ECli.Create('Use --batch=N, with N greater than zero');
  if not ConfirmToProceed(Options) then Exit(1);
  Migrator := TMigrator.Create(Options.Value('database'));
  try
    NeedLock(Migrator);
    Migrator.Rollback(Steps, Batch, Options.Has('pretend'));
  finally
    Migrator.Free;
  end;
  Result := 0;
end;

function CmdReset(const Options: TOptions): Integer;
var
  Migrator: TMigrator;
begin
  if not ConfirmToProceed(Options) then Exit(1);
  Migrator := TMigrator.Create(Options.Value('database'));
  try
    NeedLock(Migrator);
    if Migrator.RepositoryExists then Migrator.Reset(Options.Has('pretend')) else CliWarn('Migrations table not found');
  finally
    Migrator.Free;
  end;
  Result := 0;
end;

function CmdInstall(const Options: TOptions): Integer;
var
  Migrator: TMigrator;
begin
  Migrator := TMigrator.Create(Options.Value('database'));
  try
    NeedLock(Migrator);
    if not Migrator.RepositoryExists then Migrator.CreateRepository;
  finally
    Migrator.Free;
  end;
  CliInfo('Migrations table created');
  Result := 0;
end;

function CmdStatus(const Options: TOptions): Integer;
var
  Migrator: TMigrator;
  Statuses: TMigrationStatuses;
  I, Shown, Pending: Integer;
  Text: string;
begin
  Migrator := TMigrator.Create(Options.Value('database'));
  try
    if not Migrator.RepositoryExists then
    begin
      CliError('Migrations table not found');
      Exit(1);
    end;
    Statuses := Migrator.Status;
  finally
    Migrator.Free;
  end;
  Shown := 0;
  Pending := 0;
  for I := 0 to High(Statuses) do
  begin
    case Statuses[I].State of
      msRan: Text := '[' + IntToStr(Statuses[I].Batch) + '] ' + Paint('Ran', pcGreen, True);
      msSkipped: Text := Paint('Skipped', pcGray, True);
    else
      Text := Paint('Pending', pcYellow, True);
      Inc(Pending);
    end;
    if Options.Has('pending') and (Statuses[I].State <> msPending) then Continue;
    if Shown = 0 then
    begin
      CliLine;
      CliTwoColumns(Paint('Migration name', pcGray), Paint('Batch / Status', pcGray));
    end;
    Inc(Shown);
    CliTwoColumns(Statuses[I].Name, Text);
  end;
  if Shown > 0 then CliLine
  else if Options.Has('pending') then CliInfo('No pending migrations')
  else CliInfo('No migrations found');
  { --pending=2 exits with code 2 if there are pending migrations }
  Result := 0;
  if Pending > 0 then Result := Options.Int('pending');
end;

{ ---------- schema:dump, db:wipe, db:seed ---------- }

function CmdDump(const Options: TOptions): Integer;
var
  Connection: TSchema;
  Path, Table, Msg: string;
begin
  Connection := Schema.Connection(Options.Value('database'));
  Path := Options.Value('path');
  if Path = '' then Path := SchemaFile(Options);
  Table := MigrationTable;
  if Options.Has('without-migration-data') then Table := '';
  DumpSchemaTo(Connection, Path, Table);
  FireMigrationEvent(meSchemaDumped, '', Path);
  Msg := 'Database schema saved to ' + Path;
  if Options.Has('prune') then
  begin
    Msg := Msg + '; ' + IntToStr(PruneMigrations) + ' migration(s) deleted';
    FireMigrationEvent(meMigrationsPruned, '', 'database/migrations');
  end;
  CliInfo(Msg);
  Result := 0;
end;

function CmdWipe(const Options: TOptions): Integer;
var
  Connection: TSchema;
begin
  if not ConfirmToProceed(Options) then Exit(1);
  Connection := Schema.Connection(Options.Value('database'));
  if Options.Has('drop-views') then
  begin
    Connection.DropAllViews;
    CliInfo('All views were dropped');
  end;
  Connection.DropAllTables;
  CliInfo('All tables were dropped');
  Result := 0;
end;

function CmdSeed(const Options: TOptions): Integer;
var
  Name: string;
begin
  if not ConfirmToProceed(Options) then Exit(1);
  Name := Options.Arg(0);
  if Name = '' then Name := Options.Value('class');
  Result := Seed(Name);
end;

{ ---------- queries ---------- }

function Num(Value: Int64): TJson;
begin
  Result := TJson.New(jkNumber, IntToStr(Value));
end;

function Txt(const Text: string): TJson;
begin
  Result := TJson.New(jkString, Text);
end;

function TxtOrNull(const Text: string): TJson;
begin
  if Text = '' then Result := TJson.New(jkNull) else Result := Txt(Text);
end;

function Join(const Items: TStringArray): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(Items) do
  begin
    if I > 0 then Result := Result + ', ';
    Result := Result + Items[I];
  end;
end;

function TxtList(const Items: TStringArray): TJson;
var
  I: Integer;
begin
  Result := TJson.New(jkArray);
  for I := 0 to High(Items) do Result.Add('', Txt(Items[I]));
end;

function OpenConnections(Schema: TSchema): Integer;
var
  Rows: TDbRows;
begin
  Rows := Schema.Rows(Schema.Db.Dialect.OpenConnectionsSql, []);
  Result := StrToInt(Rows[0][High(Rows[0])]);
end;

function CountRows(Schema: TSchema; const Table: string): Int64;
begin
  Result := StrToInt64(Schema.Rows('SELECT COUNT(*) FROM ' + Schema.Db.Dialect.QuoteAny(Table), [])[0][0]);
end;

function CmdShow(const Options: TOptions): Integer;
var
  Connection: TSchema;
  Server: TStringArray;
  Tables: TTableInfos;
  Views: TStringArray;
  Settings: TDbConfig;
  I, Open: Integer;
  Total: Int64;
  Counts: array of Int64;
  Json, List, Node: TJson;
  Detail: string;
begin
  Connection := Schema.Connection(Options.Value('database'));
  Settings := Connection.Db.Config;
  Server := Connection.Rows(Connection.Db.Dialect.ServerSql, [])[0];
  Open := OpenConnections(Connection);
  Tables := Connection.GetTables;
  Views := nil;
  if Options.Has('views') then Views := Connection.GetViews;
  Counts := nil;
  SetLength(Counts, Length(Tables));
  Total := 0;
  for I := 0 to High(Tables) do
  begin
    Total := Total + Tables[I].Size;
    if Options.Has('counts') then Counts[I] := CountRows(Connection, Tables[I].Name);
  end;
  Result := 0;
  if Options.Has('json') then
  begin
    BeginScope;
    try
      Json := TJson.New(jkObject);
      Node := TJson.New(jkObject);
      Node.Add('name', Txt(Server[0]));
      Node.Add('version', Txt(Server[1]));
      Node.Add('connection', Txt(ConnectionName(Options)));
      Node.Add('database', Txt(Settings.Database));
      Node.Add('open_connections', Num(Open));
      Json.Add('platform', Node);
      List := TJson.New(jkArray);
      for I := 0 to High(Tables) do
      begin
        Node := TJson.New(jkObject);
        Node.Add('table', Txt(Tables[I].Name));
        Node.Add('size', Num(Tables[I].Size));
        if Options.Has('counts') then Node.Add('rows', Num(Counts[I])) else Node.Add('rows', TJson.New(jkNull));
        Node.Add('engine', TxtOrNull(Tables[I].Engine));
        Node.Add('collation', TxtOrNull(Tables[I].Collation));
        Node.Add('comment', TxtOrNull(Tables[I].Comment));
        List.Add('', Node);
      end;
      Json.Add('tables', List);
      if Options.Has('views') then Json.Add('views', TxtList(Views));
      CliLine(Json.AsString);
    finally
      EndScope;
    end;
    Exit;
  end;
  CliLine;
  CliTwoColumns(Paint(Server[0], pcGreen, True), Server[1]);
  CliTwoColumns('Connection', ConnectionName(Options));
  CliTwoColumns('Database', Settings.Database);
  CliTwoColumns('Host', Settings.Host);
  CliTwoColumns('Port', IntToStr(Settings.Port));
  CliTwoColumns('Username', Settings.User);
  CliTwoColumns('Open Connections', IntToStr(Open));
  CliTwoColumns('Tables', IntToStr(Length(Tables)));
  if Total > 0 then CliTwoColumns('Total Size', FileSizeText(Total));
  CliLine;
  if Length(Tables) > 0 then
  begin
    Detail := 'Size';
    if Options.Has('counts') then Detail := 'Size / ' + Paint('Rows', pcYellow, True);
    CliTwoColumns(Paint('Table', pcGreen, True), Detail);
    for I := 0 to High(Tables) do
    begin
      Detail := FileSizeText(Tables[I].Size);
      if Options.Has('counts') then Detail := Detail + ' / ' + Paint(IntToStr(Counts[I]), pcYellow, True);
      CliTwoColumns(Tables[I].Name, Detail);
    end;
    CliLine;
  end;
  if Length(Views) > 0 then
  begin
    CliTwoColumns(Paint('View', pcGreen, True), Paint('Rows', pcGreen, True));
    for I := 0 to High(Views) do CliTwoColumns(Views[I], IntToStr(CountRows(Connection, Views[I])));
    CliLine;
  end;
end;

function CmdTable(const Options: TOptions): Integer;
var
  Connection: TSchema;
  Table: TTableInfo;
  Found: Boolean;
  Cols: TColumnInfos;
  Idx: TIndexInfos;
  Keys: TForeignKeyInfos;
  I: Integer;
  Text: string;
  Json, List, Node: TJson;

  procedure Attr(const Value: string);
  begin
    if Value = '' then Exit;
    if Text <> '' then Text := Text + ', ';
    Text := Text + Value;
  end;

  procedure ColumnAttributes(const Column: TColumnInfo);
  begin
    Text := '';
    Attr(Column.TypeName);
    Attr(Column.Generation);
    if Column.AutoIncrement then Attr('autoincrement');
    if Column.Nullable then Attr('nullable');
    if Column.Invisible then Attr('invisible');
    Attr(Column.Collation);
  end;

  procedure IndexAttributes(const X_: TIndexInfo);
  begin
    Text := '';
    Attr(X_.TypeName);
    if Length(X_.Columns) > 1 then Attr('compound');
    if X_.Primary then Attr('primary') else if X_.Unique then Attr('unique');
  end;

begin
  if Options.Arg(0) = '' then raise ECli.Create('Provide the table: db:table customers');
  Connection := Schema.Connection(Options.Value('database'));
  Found := False;
  for Table in Connection.GetTables do
    if SameText(Table.Name, Options.Arg(0)) then
    begin
      Found := True;
      Break;
    end;
  if not Found then
  begin
    CliWarn('The table [' + Options.Arg(0) + '] does not exist');
    Exit(1);
  end;
  Cols := Connection.GetColumns(Table.Name);
  Idx := Connection.GetIndexes(Table.Name);
  Keys := Connection.GetForeignKeys(Table.Name);
  Result := 0;
  if Options.Has('json') then
  begin
    BeginScope;
    try
      Json := TJson.New(jkObject);
      Node := TJson.New(jkObject);
      Node.Add('name', Txt(Table.Name));
      Node.Add('columns', Num(Length(Cols)));
      Node.Add('size', Num(Table.Size));
      Node.Add('comment', TxtOrNull(Table.Comment));
      Node.Add('collation', TxtOrNull(Table.Collation));
      Node.Add('engine', TxtOrNull(Table.Engine));
      Json.Add('table', Node);
      List := TJson.New(jkArray);
      for I := 0 to High(Cols) do
      begin
        Node := TJson.New(jkObject);
        ColumnAttributes(Cols[I]);
        Node.Add('column', Txt(Cols[I].Name));
        Node.Add('attributes', Txt(Text));
        if Cols[I].HasDefault then Node.Add('default', Txt(Cols[I].Default)) else Node.Add('default', TJson.New(jkNull));
        Node.Add('type', Txt(Cols[I].FullType));
        List.Add('', Node);
      end;
      Json.Add('columns', List);
      List := TJson.New(jkArray);
      for I := 0 to High(Idx) do
      begin
        Node := TJson.New(jkObject);
        IndexAttributes(Idx[I]);
        Node.Add('name', Txt(Idx[I].Name));
        Node.Add('columns', TxtList(Idx[I].Columns));
        Node.Add('attributes', Txt(Text));
        List.Add('', Node);
      end;
      Json.Add('indexes', List);
      List := TJson.New(jkArray);
      for I := 0 to High(Keys) do
      begin
        Node := TJson.New(jkObject);
        Node.Add('name', Txt(Keys[I].Name));
        Node.Add('columns', TxtList(Keys[I].Columns));
        Node.Add('foreign_table', Txt(Keys[I].ForeignTable));
        Node.Add('foreign_columns', TxtList(Keys[I].ForeignColumns));
        Node.Add('on_update', Txt(Keys[I].OnUpdate));
        Node.Add('on_delete', Txt(Keys[I].OnDelete));
        List.Add('', Node);
      end;
      Json.Add('foreign_keys', List);
      CliLine(Json.AsString);
    finally
      EndScope;
    end;
    Exit;
  end;
  CliLine;
  CliTwoColumns(Paint(Table.Name, pcGreen, True), Paint(Table.Comment, pcGray));
  CliTwoColumns('Columns', IntToStr(Length(Cols)));
  CliTwoColumns('Size', FileSizeText(Table.Size));
  CliTwoColumns('Engine', Table.Engine);
  CliTwoColumns('Collation', Table.Collation);
  CliLine;
  CliTwoColumns(Paint('Column', pcGreen, True), 'Type');
  for I := 0 to High(Cols) do
  begin
    ColumnAttributes(Cols[I]);
    if Cols[I].HasDefault then
      CliTwoColumns(Cols[I].Name + ' ' + Paint(Text, pcGray), Paint(Cols[I].Default, pcGray) + ' ' + Cols[I].FullType)
    else
      CliTwoColumns(Cols[I].Name + ' ' + Paint(Text, pcGray), Cols[I].FullType);
  end;
  CliLine;
  if Length(Idx) > 0 then
  begin
    CliTwoColumns(Paint('Index', pcGreen, True), '');
    for I := 0 to High(Idx) do
    begin
      IndexAttributes(Idx[I]);
      CliTwoColumns(Idx[I].Name + ' ' + Paint(Join(Idx[I].Columns), pcGray), Text);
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

function CmdMonitor(const Options: TOptions): Integer;
var
  Names: TStringArray;
  I, Count, Max: Integer;
  Busy: Boolean;
  Text, Name: string;
begin
  Max := Options.Int('max');
  Names := Options.All('databases');
  if Names = nil then
  begin
    SetLength(Names, 1);
    Names[0] := '';
  end;
  CliLine;
  CliTwoColumns(Paint('Database name', pcGray), Paint('Connections', pcGray));
  for I := 0 to High(Names) do
  begin
    Count := OpenConnections(Schema.Connection(Names[I]));
    Name := Names[I];
    if Name = '' then Name := ConnectionName(Options);
    Busy := (Max > 0) and (Count >= Max);
    if Busy then Text := Paint('ALERT', pcYellow, True) else Text := Paint('OK', pcGreen, True);
    CliTwoColumns(Name, '[' + IntToStr(Count) + '] ' + Text);
    if Busy and (OnDatabaseBusy <> nil) then OnDatabaseBusy(Name, Count);
  end;
  CliLine;
  Result := 0;
end;

function CmdPrune(const Options: TOptions): Integer;
var
  Only, Except_: TStringArray;
  I, Chunk, Used: Integer;
  Count: Int64;
  Name: string;

  function Listed(const Items: TStringArray): Boolean;
  var
    K: Integer;
  begin
    for K := 0 to High(Items) do
      if SameText(Items[K], Name) or SameText('T' + Items[K], Name) then Exit(True);
    Result := False;
  end;

begin
  Only := Options.All('model');
  Except_ := Options.All('except');
  if (Only <> nil) and (Except_ <> nil) then raise ECli.Create('--model and --except cannot be used together');
  Chunk := Options.Int('chunk', 1000);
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
      Count := Prunables[I].Prune(Prunables[I].Model, Chunk, Options.Has('pretend'));
    finally
      EndScope;
    end;
    if Count = 0 then CliInfo('No records of [' + Name + '] to delete')
    else if Options.Has('pretend') then CliInfo(IntToStr(Count) + ' record(s) of [' + Name + '] would be deleted')
    else CliTwoColumns(Name, IntToStr(Count) + ' record(s)');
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
