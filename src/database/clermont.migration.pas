{ Migrations. Each one is a unit in database/migrations:
    unit m2026_12_31_120000_create_customers_table;  registered as 2026_12_31_120000_create_customers_table
  The commands (migrate, migrate:rollback...) are in Clermont.Db.Commands. }
unit Clermont.Migration;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Scope, Clermont.Db, Clermont.Db.Driver, Clermont.Schema;

type
  EMigration = class(Exception);

  TBlueprint = Clermont.Schema.TBlueprint;
  TSchema = Clermont.Schema.TSchema;
  TRawSql = Clermont.Db.Driver.TRawSql;
  TColumnDef = Clermont.Db.Driver.TColumnDef;
  TForeignDef = Clermont.Db.Driver.TForeignDef;

  TMigration = class
  protected
    { of this migration's database }
    function Schema: TSchema;
    { same here: Db.Execute('update ...'). Before each query, the tables already requested are written }
    function Db: TDatabase;
  public
    constructor Create; virtual;
    procedure Up; virtual; abstract;
    procedure Down; virtual;
    { False: left for later, without being registered }
    function ShouldRun: Boolean; virtual;
    { only has an effect on databases that roll back CREATE/ALTER; MySQL does not }
    function WithinTransaction: Boolean; virtual;
    { '' = default connection }
    function Connection: string; virtual;
  end;
  TMigrationClass = class of TMigration;

  TMigrationEventKind = (meMigrationsStarted, meMigrationsEnded, meMigrationStarted, meMigrationEnded, meMigrationFailed,
    meMigrationSkipped, meNoPendingMigrations, meSchemaLoaded, meSchemaDumped, meMigrationsPruned, meDatabaseRefreshed);
  TMigrationEvent = record
    Kind: TMigrationEventKind;
    Method: string;       { up or down }
    Name: string;         { migration }
    Migration: TMigration;
    Milliseconds: Double; { in meMigrationEnded }
    Path: string;         { schema file }
    Error: Exception;     { in meMigrationFailed }
  end;

  TMigrationState = (msRan, msPending, msSkipped);
  TMigrationStatus = record
    Name: string;
    Batch: Integer;
    State: TMigrationState;
  end;
  TMigrationStatuses = array of TMigrationStatus;

  { One Migrator per run. Everything that changes the database asks for Lock first }
  TMigrator = class
  private
    FSchema: TSchema;
    FDb: TDatabase;
    FPin: TTransaction;
    FTable: string;
    procedure Apply(const Name: string; Migration: TMigrationClass; const Method: string; Batch: Integer; Pretend: Boolean);
    function RollbackList(const Names: TStringArray; Pretend: Boolean): Integer;
    function Names(const Sql: string; const Params: array of TDbValue): TStringArray;
    function MaxBatch: Integer;
  public
    constructor Create(const Connection: string = '');
    destructor Destroy; override;
    { Only one server migrates at a time. False if another one is migrating and the wait runs out.
      Holds a connection until Unlock }
    function Lock(WaitSeconds: Integer = 30): Boolean;
    procedure Unlock;
    function RepositoryExists: Boolean;
    procedure CreateRepository;
    procedure DeleteRepository;
    function HasRunAnyMigrations: Boolean;
    { names already run, in order }
    function GetRan: TStringArray;
    function GetPending: TStringArray;
    { how many ran. Step = one batch per migration }
    function Run(Pretend: Boolean = False; Step: Boolean = False): Integer;
    { last batch; or the last Steps migrations; or batch number Batch }
    function Rollback(Steps: Integer = 0; Batch: Integer = 0; Pretend: Boolean = False): Integer;
    function Reset(Pretend: Boolean = False): Integer;
    function Status: TMigrationStatuses;
    property Schema: TSchema read FSchema;
  end;

var
  { HOOK (Clermont.Events) }
  OnMigrationEvent: procedure(const Event: TMigrationEvent) = nil;
  MigrationTable: string = 'migrations';
  { maximum wait for a migration command, instead of the TimeoutMs used for requests }
  MigrationTimeoutMs: Integer = 24 * 60 * 60 * 1000;

{ Name sets the execution order }
procedure RegisterMigration(const Name: string; Migration: TMigrationClass);
function RegisteredMigrations: TStringArray;
procedure FireMigrationEvent(Kind: TMigrationEventKind; const Method: string = ''; const Path: string = '');
function Raw(const Sql: string): TRawSql;

implementation

uses
  Math, Clermont.Db.Cli;

type
  TEntry = record
    Name: string;
    Cls: TMigrationClass;
  end;

var
  List: array of TEntry;

function Raw(const Sql: string): TRawSql;
begin
  Result.Sql := Sql;
end;

procedure RegisterMigration(const Name: string; Migration: TMigrationClass);
var
  I: Integer;
begin
  for I := 0 to High(List) do
    if List[I].Name = Name then raise EMigration.Create('Duplicate migration: ' + Name);
  { inserts in order }
  SetLength(List, Length(List) + 1);
  I := High(List);
  while (I > 0) and (List[I - 1].Name > Name) do
  begin
    List[I] := List[I - 1];
    Dec(I);
  end;
  List[I].Name := Name;
  List[I].Cls := Migration;
end;

function RegisteredMigrations: TStringArray;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(List));
  for I := 0 to High(List) do Result[I] := List[I].Name;
end;

function FindClass_(const Name: string): TMigrationClass;
var
  I: Integer;
begin
  for I := 0 to High(List) do
    if List[I].Name = Name then Exit(List[I].Cls);
  Result := nil;
end;

function Contains(const Items: TStringArray; const Text: string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Items) do
    if Items[I] = Text then Exit(True);
  Result := False;
end;

procedure FireMigrationEvent(Kind: TMigrationEventKind; const Method: string; const Path: string);
var
  Event: TMigrationEvent;
begin
  if OnMigrationEvent = nil then Exit;
  Event := Default(TMigrationEvent);
  Event.Kind := Kind;
  Event.Method := Method;
  Event.Path := Path;
  OnMigrationEvent(Event);
end;

{ ---------- TMigration ---------- }

constructor TMigration.Create;
begin
end;

procedure TMigration.Down;
begin
end;

function TMigration.ShouldRun: Boolean;
begin
  Result := True;
end;

function TMigration.WithinTransaction: Boolean;
begin
  Result := True;
end;

function TMigration.Connection: string;
begin
  Result := '';
end;

function TMigration.Schema: TSchema;
begin
  Result := Clermont.Schema.Schema;
end;

function TMigration.Db: TDatabase;
begin
  Result := Schema.Db;
end;

{ ---------- TMigrator ---------- }

constructor TMigrator.Create(const Connection: string);
begin
  FSchema := Clermont.Schema.Schema.Connection(Connection);
  FDb := FSchema.Db;
  FTable := FDb.Dialect.Ident(MigrationTable);
end;

destructor TMigrator.Destroy;
begin
  if FPin <> nil then Unlock;
  inherited Destroy;
end;

function TMigrator.Lock(WaitSeconds: Integer): Boolean;
var
  Sql: string;
  Rows: TDbRows;
begin
  BeginScope;
  try
    FPin := FDb.Reserve;
    { waiting for the lock must not hit the limit meant for requests }
    FDb.SetReservedTimeout(Max(FDb.Config.TimeoutMs, (WaitSeconds + 30) * 1000));
    Sql := FDb.Dialect.MigrationLockSql(WaitSeconds);
    Result := True;
    if Sql <> '' then
    begin
      Rows := FSchema.Rows(Sql, []);
      Result := (Length(Rows) = 1) and (Rows[0][0] = '1');
    end;
  except
    FPin := nil;
    EndScope;
    raise;
  end;
  if Result then
  begin
    FDb.SetReservedTimeout(MigrationTimeoutMs);
    Exit;
  end;
  FDb.SetReservedTimeout(0);
  FPin := nil;
  EndScope;
end;

procedure TMigrator.Unlock;
begin
  if FPin = nil then Exit;
  try
    { if the connection dropped, the database has already released the lock }
    try
      FDb.SetReservedTimeout(0);
      if FDb.Dialect.MigrationUnlockSql <> '' then FSchema.Rows(FDb.Dialect.MigrationUnlockSql, []);
    except
      on E: EDb do ;
    end;
  finally
    FPin := nil;
    EndScope;
  end;
end;

function TMigrator.Names(const Sql: string; const Params: array of TDbValue): TStringArray;
var
  Rows: TDbRows;
  I: Integer;
begin
  Rows := FSchema.Rows(Sql, Params);
  Result := nil;
  SetLength(Result, Length(Rows));
  for I := 0 to High(Rows) do Result[I] := Rows[I][0];
end;

function TMigrator.RepositoryExists: Boolean;
begin
  Result := FSchema.HasTable(MigrationTable);
end;

procedure TMigrator.CreateRepository;
var
  Table: TBlueprint;
begin
  Table := FSchema.Create(MigrationTable);
  Table.Increments('id');
  Table.Str('migration');
  Table.Integer('batch');
  FSchema.Flush;
end;

procedure TMigrator.DeleteRepository;
begin
  FSchema.DropIfExists(MigrationTable);
  FSchema.Flush;
end;

function TMigrator.GetRan: TStringArray;
begin
  if not RepositoryExists then Exit(nil);
  Result := Names('SELECT migration FROM ' + FTable + ' ORDER BY batch, migration', []);
end;

function TMigrator.HasRunAnyMigrations: Boolean;
begin
  Result := RepositoryExists and (Length(FSchema.Rows('SELECT 1 FROM ' + FTable + ' LIMIT 1', [])) > 0);
end;

function TMigrator.GetPending: TStringArray;
var
  Ran: TStringArray;
  I: Integer;
begin
  Ran := GetRan;
  Result := nil;
  for I := 0 to High(List) do
    if not Contains(Ran, List[I].Name) then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := List[I].Name;
    end;
end;

function TMigrator.MaxBatch: Integer;
var
  Rows: TDbRows;
begin
  if not RepositoryExists then Exit(0);
  Rows := FSchema.Rows('SELECT COALESCE(MAX(batch), 0) FROM ' + FTable, []);
  Result := StrToInt(Rows[0][0]);
end;

{ Runs Up or Down with the schema queue of this migration, on its own database }
procedure TMigrator.Apply(const Name: string; Migration: TMigrationClass; const Method: string; Batch: Integer; Pretend: Boolean);
var
  NewMigration: TMigration;
  Connection, Was: TSchema;
  Tx: TTransaction;
  Task: TCliTask;
  Event: TMigrationEvent;
  Began: Int64;
  Sql: TStringArray;
  Done, I: Integer;

  procedure Fire(Kind: TMigrationEventKind);
  begin
    if OnMigrationEvent = nil then Exit;
    Event.Kind := Kind;
    OnMigrationEvent(Event);
  end;

begin
  Event := Default(TMigrationEvent);
  Event.Name := Name;
  Event.Method := Method;
  NewMigration := Migration.Create;
  Was := UseSchema(FSchema);
  try
    Event.Migration := NewMigration;
    Connection := FSchema;
    if NewMigration.Connection <> '' then Connection := FSchema.Connection(NewMigration.Connection);
    UseSchema(Connection);
    ResetSchemaQueue;
    if (Method = 'up') and not NewMigration.ShouldRun then
    begin
      if not Pretend then Fire(meMigrationSkipped);
      Task.Start(Name);
      Task.Finish('SKIPPED');
      Exit;
    end;
    if Pretend then CliTwoColumns(Name, '') else Task.Start(Name);
    BeginScope;
    try
      try
        if not Pretend then Fire(meMigrationStarted);
        Began := MicrosecondsNow;
        if Pretend then BeginPretend;
        Tx := nil;
        if not Pretend and Connection.Db.Dialect.SchemaTransactions and NewMigration.WithinTransaction then Tx := Connection.Db.BeginTransaction;
        if Method = 'up' then NewMigration.Up else NewMigration.Down;
        Connection.Flush;
        if Pretend then
        begin
          Sql := EndPretend;
          for I := 0 to High(Sql) do CliBullet(Sql[I]);
          Exit;
        end;
        { otherwise the migration record would be rolled back too, after the DONE }
        if (Tx = nil) and Connection.Db.InTransaction then
          raise EMigration.Create('The migration ended with an open transaction: Commit is missing');
        if Method = 'up' then
          FDb.Execute('INSERT INTO ' + FTable + ' (migration, batch) VALUES (?, ?)', [Name, Batch])
        else
          FDb.Execute('DELETE FROM ' + FTable + ' WHERE migration = ?', [Name]);
        if Tx <> nil then Tx.Commit;
        Task.Finish('DONE');
        Event.Milliseconds := (MicrosecondsNow - Began) / 1000;
        Fire(meMigrationEnded);
      except
        on Failure: Exception do
        begin
          EndPretend;
          Done := ExecutedStatements;
          { an event listener may query the database, and that would run whatever is still pending }
          ResetSchemaQueue;
          if not Pretend then
          begin
            Task.Finish('FAIL');
            if (Done > 0) and not Connection.Db.Dialect.SchemaTransactions then
              CliWarn(IntToStr(Done) + ' schema command(s) of this migration already ran and the database does not roll them back');
          end;
          Event.Error := Failure;
          Fire(meMigrationFailed);
          raise;
        end;
      end;
    finally
      ResetSchemaQueue;
      EndScope;
      { the migration may have disabled foreign keys and failed before enabling them again }
      if not Pretend and (FDb.Dialect.EnableForeignSql <> '') then
      try
        FDb.Execute(FDb.Dialect.EnableForeignSql);
      except
        on Failure: EDb do ; { connection lost: the original error is the one that matters }
      end;
    end;
  finally
    ResetSchemaQueue;
    UseSchema(Was);
    NewMigration.Free;
  end;
end;

function TMigrator.Run(Pretend: Boolean; Step: Boolean): Integer;
var
  Todo: TStringArray;
  I, Batch: Integer;
begin
  Todo := GetPending;
  Result := 0;
  if Todo = nil then
  begin
    FireMigrationEvent(meNoPendingMigrations, 'up');
    CliInfo('Nothing to migrate');
    Exit;
  end;
  Batch := MaxBatch + 1;
  FireMigrationEvent(meMigrationsStarted, 'up');
  CliInfo('Running migrations');
  for I := 0 to High(Todo) do
  begin
    Apply(Todo[I], FindClass_(Todo[I]), 'up', Batch, Pretend);
    Inc(Result);
    if Step then Inc(Batch);
  end;
  FireMigrationEvent(meMigrationsEnded, 'up');
  CliLine;
end;

function TMigrator.RollbackList(const Names: TStringArray; Pretend: Boolean): Integer;
var
  I: Integer;
  Migration: TMigrationClass;
begin
  Result := 0;
  if Names = nil then
  begin
    FireMigrationEvent(meNoPendingMigrations, 'down');
    CliInfo('Nothing to roll back');
    Exit;
  end;
  FireMigrationEvent(meMigrationsStarted, 'down');
  CliInfo('Rolling back migrations');
  for I := 0 to High(Names) do
  begin
    Migration := FindClass_(Names[I]);
    if Migration = nil then
    begin
      CliTwoColumns(Names[I], Paint('Migration not found', pcYellow, True));
      Continue;
    end;
    Apply(Names[I], Migration, 'down', 0, Pretend);
    Inc(Result);
  end;
  FireMigrationEvent(meMigrationsEnded, 'down');
  CliLine;
end;

function TMigrator.Rollback(Steps: Integer; Batch: Integer; Pretend: Boolean): Integer;
var
  Items: TStringArray;
begin
  Items := nil;
  if RepositoryExists then
    if Steps > 0 then
      Items := Names('SELECT migration FROM ' + FTable + ' ORDER BY batch DESC, migration DESC LIMIT ' + IntToStr(Steps), [])
    else
    begin
      if Batch = 0 then Batch := MaxBatch;
      Items := Names('SELECT migration FROM ' + FTable + ' WHERE batch = ? ORDER BY migration DESC', [Batch]);
    end;
  Result := RollbackList(Items, Pretend);
end;

function TMigrator.Reset(Pretend: Boolean): Integer;
var
  Items: TStringArray;
begin
  Items := nil;
  if RepositoryExists then Items := Names('SELECT migration FROM ' + FTable + ' ORDER BY batch DESC, migration DESC', []);
  Result := RollbackList(Items, Pretend);
end;

function TMigrator.Status: TMigrationStatuses;
var
  Rows: TDbRows;
  I, K: Integer;
  Migration: TMigration;
  Was: TSchema;
begin
  Rows := nil;
  if RepositoryExists then Rows := FSchema.Rows('SELECT migration, batch FROM ' + FTable, []);
  Result := nil;
  SetLength(Result, Length(List));
  for I := 0 to High(List) do
  begin
    Result[I].Name := List[I].Name;
    Result[I].Batch := 0;
    Result[I].State := msPending;
    for K := 0 to High(Rows) do
      if Rows[K][0] = List[I].Name then
      begin
        Result[I].State := msRan;
        Result[I].Batch := StrToInt(Rows[K][1]);
      end;
    if Result[I].State = msRan then Continue;
    Migration := List[I].Cls.Create;
    Was := UseSchema(FSchema);
    try
      if not Migration.ShouldRun then Result[I].State := msSkipped;
    finally
      UseSchema(Was);
      Migration.Free;
    end;
  end;
end;

end.
