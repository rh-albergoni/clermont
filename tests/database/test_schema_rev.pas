{ Breaking cases for migrations, dump and faker, some with two processes: the program calls itself with a
  command (./test_schema_rev migrate --force) and responds like a real app, through Clermont.App and Clermont.Db.Register.
  DELETES everything in the DB_* database, whose name must start with fw_schema. Uses the second connection DB_DATABASE2 if set. }
program test_schema_rev;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring, BaseUnix,{$endif}
  SysUtils, Classes, Process, Clermont.Scope, Clermont.Json, Clermont.Config, Clermont.App, Clermont.Console, Clermont.Db.Driver, Clermont.Db.MySql, Clermont.Db,
  Clermont.Schema, Clermont.Schema.State, Clermont.Migration, Clermont.Seeder, Clermont.Db.Cli, Clermont.Db.Commands, Clermont.Db.Register, Clermont.Faker;

var
  Fails, Total: Integer;
  Second, Hasty: TDatabase;
  Work: string;

procedure Check(Ok: Boolean; const Name: string; const Detail: string = '');
begin
  Inc(Total);
  if Ok then WriteLn('ok     ', Name)
  else
  begin
    Inc(Fails);
    WriteLn('FAILURE  ', Name);
    if Detail <> '' then WriteLn('       ', Detail);
  end;
end;

procedure Same(const Got, Want, Name: string);
begin
  Check(Got = Want, Name, 'got: ' + Got + LineEnding + '       expected: ' + Want);
end;

function Sql(const Text: string): string;
var
  Rows: TDbRows;
begin
  Rows := Schema.Rows(Text, []);
  Result := '';
  if Length(Rows) > 0 then Result := Rows[0][High(Rows[0])];
end;

function Mode(const Text: string): Boolean;
begin
  Result := Pos(',' + Text + ',', ',' + GetEnvironmentVariable('REV_MODE') + ',') > 0;
end;

{ ---------- child process migrations, turned on by REV_MODE ---------- }

type
  TOne = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;
  TTwo = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;
  TOpen = class(TMigration)
  public
    procedure Up; override;
    function ShouldRun: Boolean; override;
  end;
  TPending = class(TMigration)
  public
    procedure Up; override;
    function ShouldRun: Boolean; override;
  end;
  TOtherDatabase = class(TMigration)
  public
    procedure Up; override;
    function ShouldRun: Boolean; override;
  end;
  TCallSeeder = class(TMigration)
  public
    procedure Up; override;
    function ShouldRun: Boolean; override;
  end;
  TDatabaseSeeder = class(TSeeder)
  public
    procedure Run; override;
  end;

procedure TOne.Up;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('one');
  Table.Id;
  Table.Integer('n').Default(0);
  if Mode('slow') then
  begin
    Db.Execute('INSERT INTO one (n) VALUES (1)');
    Sleep(1500);
    Db.Execute('INSERT INTO one (n) VALUES (2)');
  end;
end;

procedure TOne.Down;
begin
  Schema.DropIfExists('one');
end;

procedure TTwo.Up;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('two');
  Table.Id;
  Table.ForeignId('one_id').Constrained('one');
end;

procedure TTwo.Down;
var
  Table: TBlueprint;
begin
  if Mode('broken_down') then
  begin
    Table := Schema.Table('two');
    Table.DropConstrainedForeignId('one_id');
    Table := Schema.Table('does_not_exist');
    Table.DropColumn('x');
    Exit;
  end;
  Schema.DropIfExists('two');
end;

function TOpen.ShouldRun: Boolean;
begin
  Result := Mode('open');
end;

procedure TOpen.Up;
begin
  Db.BeginTransaction;
  Db.Execute('INSERT INTO one (n) VALUES (99)');
end;

function TPending.ShouldRun: Boolean;
begin
  Result := Mode('pending');
end;

procedure TPending.Up;
begin
  Schema.Drop('two');
  raise Exception.Create('before the drop');
end;

function TOtherDatabase.ShouldRun: Boolean;
begin
  Result := Mode('other');
end;

procedure TOtherDatabase.Up;
begin
  { straight to the database of the connection, without going through any table }
  Schema.Connection('second').Db.Execute('INSERT INTO target VALUES (1)');
  Clermont.Db.Db.Execute('INSERT INTO target VALUES (1)');
end;

function TCallSeeder.ShouldRun: Boolean;
begin
  Result := Mode('seeder');
end;

procedure TCallSeeder.Up;
var
  Text: string;
begin
  if Cli.Call('db:seed', ['--force'], Text) <> 0 then raise Exception.Create(Text);
end;

procedure TDatabaseSeeder.Run;
begin
  Db.Execute('INSERT INTO one (n) VALUES (7)');
end;

procedure OnFailed(const Event: TMigrationEvent);
begin
  { the listener writes the error to the database }
  if (Event.Kind = meMigrationFailed) and Mode('pending') then Db.Execute('INSERT INTO one (n) VALUES (55)');
end;

function Resolve(const Name: string): TDatabase;
begin
  Result := Second;
end;

function ResolveHasty(const Name: string): TDatabase;
begin
  Result := Hasty;
end;

{ ---------- processes ---------- }

type
  TChild = class
  public
    Process: TProcess;
    Out_: string;
    Code: Integer;
    procedure Wait;
    destructor Destroy; override;
  end;

function Start(const Args, Vars: array of string): TChild;
var
  I, K: Integer;
  Text: string;
  Keep: Boolean;
begin
  Result := TChild.Create;
  Result.Process := TProcess.Create(nil);
  Result.Process.Executable := ParamStr(0);
  Result.Process.Options := [poUsePipes, poStderrToOutPut];
  Result.Process.CurrentDirectory := Work;
  for I := 1 to GetEnvironmentVariableCount do
  begin
    Text := GetEnvironmentString(I);
    Keep := (Pos('HEAPTRC=', Text) <> 1) and (Pos('APP_ENV=', Text) <> 1);
    for K := 0 to High(Vars) do
      if Pos(Copy(Vars[K], 1, Pos('=', Vars[K])), Text) = 1 then Keep := False;
    if Keep then Result.Process.Environment.Add(Text);
  end;
  Result.Process.Environment.Add('HEAPTRC=log=' + Work + '/child.heap');
  for I := 0 to High(Vars) do Result.Process.Environment.Add(Vars[I]);
  for I := 0 to High(Args) do Result.Process.Parameters.Add(Args[I]);
  Result.Process.Execute;
  { no terminal: the confirmation must not sit waiting }
  Result.Process.CloseInput;
end;

procedure TChild.Wait;
var
  Buf: array[0..4095] of Char;
  Number: Integer;
  Text: string;
begin
  repeat
    Number := Process.Output.Read(Buf, SizeOf(Buf));
    if Number <= 0 then Break;
    SetString(Text, PChar(@Buf[0]), Number);
    Out_ := Out_ + Text;
  until False;
  Process.WaitOnExit;
  Code := Process.ExitCode;
  if Code = 0 then Code := Process.ExitStatus;
end;

destructor TChild.Destroy;
begin
  Process.Free;
  inherited Destroy;
end;

var
  Said: string;

function Run(const Args, Vars: array of string): Integer;
var
  Child: TChild;
begin
  Child := Start(Args, Vars);
  try
    Child.Wait;
    Result := Child.Code;
    Said := Child.Out_;
  finally
    Child.Free;
  end;
end;

{ schema and data, to prove that nothing changed }
function Everything: string;
var
  Item: string;
begin
  Result := '';
  for Item in Schema.GetTableListing do
    Result := Result + Sql('SHOW CREATE TABLE `' + Item + '`') + Sql('CHECKSUM TABLE `' + Item + '`') + #10;
end;

function NoLeaks: Boolean;
var
  Lines: TStringList;
  I: Integer;
begin
  Lines := TStringList.Create;
  try
    Lines.LoadFromFile(Work + '/child.heap');
    Result := Lines.Count > 0;
    for I := 0 to Lines.Count - 1 do
      if (Pos('unfreed memory blocks', Lines[I]) > 0) and (Pos('0 unfreed', Lines[I]) <> 1) then Result := False;
  finally
    Lines.Free;
  end;
end;

procedure Clean;
begin
  Schema.DropAllViews;
  Schema.DropAllTables;
end;

procedure TestProcesses;
var
  Left, Right, Child: TChild;
  Before, Id: string;
  I: Integer;
begin
  Clean;
  Check((Run(['migrate'], ['APP_ENV=production']) = 1) and (Pos('--force', Said) > 0) and (Length(Schema.GetTables) = 0),
    'Production without --force: code 1 and nothing changes', Said);
  Check((Run(['migrate'], []) = 1) and (Length(Schema.GetTables) = 0), 'No APP_ENV means production', Said);
  Check(Run(['migrate:fresh'], ['APP_ENV=production']) = 1, 'migrate:fresh in production: code 1', Said);
  Check(Run(['db:wipe', '-n'], ['APP_ENV=production']) = 1, 'db:wipe -n in production: code 1', Said);
  Check((Run(['migrate', '--pretend'], ['APP_ENV=local', 'REV_MODE=slow']) = 0) and (Pos('CREATE TABLE `one`', Said) > 0) and
    (Length(Schema.GetTables) = 0), 'migrate --pretend on an empty database creates nothing', Said);
  Check((Run(['migrate:status', '--pending=5'], ['APP_ENV=local']) = 1), 'migrate:status without the table: code 1', Said);
  Check(Run(['migrate', '--missing'], ['APP_ENV=local']) = 1, 'Wrong option: code 1', Said);
  Check(Run(['migrate', '--force'], ['APP_ENV=production', 'DB_PASSWORD=wrong']) = 1, 'Wrong password: code 1', Said);
  Check(Run(['migrate', '--force'], ['APP_ENV=production', 'DB_PORT=1']) = 1, 'Database down: code 1', Said);

  { three processes at once }
  Left := Start(['migrate', '--force'], ['APP_ENV=production', 'REV_MODE=slow']);
  Right := Start(['migrate', '--force'], ['APP_ENV=production', 'REV_MODE=slow']);
  Child := Start(['migrate', '--force'], ['APP_ENV=production', 'REV_MODE=slow']);
  try
    Left.Wait;
    Right.Wait;
    Child.Wait;
    Check((Left.Code = 0) and (Right.Code = 0) and (Child.Code = 0), 'Three processes migrating at once: all exit with 0', Left.Out_ + Right.Out_ + Child.Out_);
    Same(Sql('SELECT GROUP_CONCAT(migration, batch ORDER BY id) FROM migrations') + ' ' + Sql('SELECT COUNT(*) FROM one'),
      '2026_01_01_000001_one1,2026_01_01_000002_two1 2', 'Three processes: each migration ran once');
  finally
    Left.Free;
    Right.Free;
    Child.Free;
  end;
  Check((Run(['migrate:status', '--pending=5'], ['APP_ENV=local']) = 0) and (Pos('No ', Said) > 0), 'migrate:status --pending', Said);
  Before := Everything;
  Check((Run(['migrate:rollback', '--pretend'], ['APP_ENV=local']) = 0) and (Everything = Before) and (Pos('DROP TABLE', Said) > 0),
    'migrate:rollback --pretend changes nothing', Said);

  { rollback that fails midway }
  Check((Run(['migrate:rollback'], ['APP_ENV=local', 'REV_MODE=broken_down']) = 1) and
    (Sql('SELECT COUNT(*) FROM migrations') = '2') and Schema.HasTable('one') and (Pos('already ran', Said) > 0),
    'Failing rollback: code 1, stops there and the migration stays recorded', Said);
  Clean;

  { dies midway: kill -9 }
  Left := Start(['migrate'], ['APP_ENV=local', 'REV_MODE=slow']);
  try
    for I := 1 to 100 do
      if Schema.HasTable('one') and (Sql('SELECT COUNT(*) FROM one') = '1') then Break else Sleep(20);
    fpKill(Left.Process.ProcessID, SIGKILL);
    Left.Wait;
  finally
    Left.Free;
  end;
  Check(Sql('SELECT COUNT(*) FROM migrations') = '0', 'kill -9 midway: the migration is not recorded');
  Schema.Drop('one');
  Schema.Flush;
  Check((Run(['migrate', '--isolated'], ['APP_ENV=local']) = 0) and Schema.HasTable('two'), 'kill -9 midway: the lock was released', Said);
  Clean;

  { the database drops the connection midway }
  Left := Start(['migrate'], ['APP_ENV=local', 'REV_MODE=slow']);
  try
    for I := 1 to 100 do
      if Schema.HasTable('one') and (Sql('SELECT COUNT(*) FROM one') = '1') then Break else Sleep(20);
    Id := Sql('SELECT IS_USED_LOCK(CONCAT(''fw_migrate_'', LEFT(DATABASE(), 40)))');
    Schema.Db.Execute('KILL ' + Id);
    Left.Wait;
    Check((Left.Code = 1) and (Pos('FAIL', Left.Out_) > 0), 'Connection dropped midway: code 1', Left.Out_);
    Same(Sql('SELECT COUNT(*) FROM one') + Sql('SELECT COUNT(*) FROM migrations'), '10',
      'Connection dropped midway: does not continue on another connection, without the lock');
  finally
    Left.Free;
  end;
  Clean;

  Check(Run(['migrate'], ['APP_ENV=local']) = 0, 'migrate', Said);
  Check((Run(['migrate'], ['APP_ENV=local', 'REV_MODE=open']) = 1) and (Pos('Commit', Said) > 0) and
    (Sql('SELECT COUNT(*) FROM one') = '0') and (Sql('SELECT COUNT(*) FROM migrations') = '2'),
    'Migration that forgets Commit: fails instead of saying DONE and losing the data', Said);
  Check((Run(['migrate'], ['APP_ENV=local', 'REV_MODE=pending']) = 1) and Schema.HasTable('two'),
    'Error in Up with a pending DROP: the event listener does not make the DROP run', Said);
  Check((Run(['migrate'], ['APP_ENV=local', 'REV_MODE=seeder']) = 0) and (Sql('SELECT n FROM one ORDER BY id DESC LIMIT 1') = '7') and
    (Pos('call_seeder', Said) > 0) and (Pos('DONE', Said) > 0), 'Migration that calls Cli.Call(db:seed)', Said);

  if Second <> nil then
  begin
    Schema.Statement('CREATE TABLE target (n int)');
    Schema.Flush;
    Schema.Connection('second').Statement('CREATE TABLE IF NOT EXISTS target (n int)');
    Schema.Connection('second').Flush;
    Check((Run(['migrate', '--pretend'], ['APP_ENV=local', 'REV_MODE=other']) = 0) and (Sql('SELECT COUNT(*) FROM target') = '0') and
      (Second.Scalar('SELECT COUNT(*) FROM target', nil).AsInt = 0) and (Pos('INSERT INTO target', Said) > 0),
      '--pretend also holds back queries on another connection', Said);
    Check((Run(['migrate', '--pretend', '--database=second'], ['APP_ENV=local', 'REV_MODE=other']) = 0) and
      (Sql('SELECT COUNT(*) FROM target') = '0'), '--pretend --database=x holds back queries on the default database', Said);
    Second.Execute('DROP TABLE target');
  end;
  { each child appends its result to the file, which only exists in debug mode }
  if FileExists(Work + '/child.heap') then Check(NoLeaks, 'No process leaked memory');
end;

{ ---------- in this process ---------- }

type
  TProcs = class(TManaged)
  public
    procedure DropAndFail;
  end;

procedure TProcs.DropAndFail;
begin
  Schema.Drop('target');
  raise Exception.Create('halfway');
end;

procedure TestSchema;
var
  Table: TBlueprint;
  Tx: TTransaction;
  Procs: TProcs;
  Msg: string;
  Settings: TDbConfig;
  Migrator: TMigrator;
  Child: TChild;
begin
  Clean;
  Table := Schema.Create('target');
  Table.Id;
  Table.Integer('n');
  Tx := Db.BeginTransaction;
  Db.Execute('INSERT INTO target (n) VALUES (1)');
  Tx.Rollback;
  Same(Sql('SELECT COUNT(*) FROM target'), '0', 'Table requested before BeginTransaction: Rollback undoes the data');

  Tx := Db.Reserve;
  Procs := TProcs.Create;
  Msg := '';
  try
    Schema.WithoutForeignKeyConstraints(Procs.DropAndFail);
  except
    on E: Exception do Msg := E.Message;
  end;
  Check((Msg = 'halfway') and Schema.HasTable('target') and (Sql('SELECT @@foreign_key_checks') = '1'),
    'WithoutForeignKeyConstraints: pending statements do not run after the error');
  Tx.Commit;

  Schema.Statement('CREATE TABLE defaults (id int PRIMARY KEY)');
  Schema.Statement('INSERT INTO defaults (id) VALUES (1)');
  try
    Schema.Statement('INSERT INTO defaults (id) VALUES (1)');
    Schema.Flush;
    Check(False, 'Statement keeps the error class');
  except
    on E: EDbDuplicate do Check(Pos('(SQL: INSERT', E.Message) > 0, 'Statement keeps the error class', E.Message);
  end;

  { even with a short response timeout you can still wait for the lock }
  Settings := Db.Config;
  Settings.TimeoutMs := 700;
  Hasty := TDatabase.Create;
  Hasty.Configure(Settings);
  Clean;
  Child := Start(['migrate'], ['APP_ENV=local', 'REV_MODE=slow']);
  try
    Sleep(600);
    ConnectionResolver := ResolveHasty;
    Migrator := TMigrator.Create('rushed');
    try
      Msg := '';
      try
        if not Migrator.Lock(20) then Msg := 'could not get it';
      except
        on E: Exception do Msg := E.Message;
      end;
      Same(Msg, '', 'Waiting for the lock does not hit TimeoutMs');
    finally
      Migrator.Free;
    end;
    Child.Wait;
  finally
    Child.Free;
    ConnectionResolver := Resolve;
    Hasty.Free;
    Hasty := nil;
  end;
  Clean;
end;

procedure TestDefaults;
var
  Table: TBlueprint;
  Bytes: string;
begin
  Clean;
  Bytes := 'a'#0'b'''#255;
  Table := Schema.Create('defaults');
  Table.Id;
  Table.Binary('short', 10).Default(DbBlob(Bytes));
  Table.Binary('long').Default(DbBlob(Bytes));
  Table.Binary('text').Default('it''s \');
  Db.Execute('INSERT INTO defaults () VALUES ()');
  Same(Sql('SELECT CONCAT(HEX(`short`), '' '', HEX(`long`), '' '', text) FROM defaults'), '61006227FF 61006227FF it''s \',
    'Default on Binary: blob and arbitrary bytes');
end;

procedure TestDump;
const
  Views = 'SELECT GROUP_CONCAT(view_definition ORDER BY table_name) FROM information_schema.views WHERE table_schema = DATABASE()';
  Routines = 'SELECT routine_definition FROM information_schema.routines WHERE routine_schema = DATABASE()';
var
  FileName, Value: string;
begin
  Clean;
  Db.Execute('DROP PROCEDURE IF EXISTS rev_sum');
  Schema.Statement('CREATE TABLE base (id int PRIMARY KEY, total int, text varchar(40))');
  { each view has a column named after the other; the third mentions the last one inside a string }
  Schema.Statement('CREATE VIEW total AS SELECT id, total AS sales FROM base');
  Schema.Statement('CREATE VIEW sales AS SELECT sales AS total FROM total');
  Schema.Statement('CREATE VIEW `before` AS SELECT x.total, b.id FROM base b JOIN sales x ON x.total = b.id WHERE b.text <> ''\'' from `after`''');
  Schema.Statement('CREATE VIEW `after` AS SELECT id FROM `before`');
  Schema.Statement('CREATE PROCEDURE rev_sum(OUT s int) BEGIN/* paste; */DECLARE x int DEFAULT 1; -- it''s'#10' SET s = x + 1; END');
  Schema.Flush;
  Value := Sql(Views) + Sql(Routines);
  FileName := Work + '/dump.sql';
  DumpSchemaTo(Schema, FileName, '');
  Clean;
  Db.Execute('DROP PROCEDURE rev_sum');
  LoadSchemaFrom(Schema, FileName);
  Same(Sql(Views) + Sql(Routines), Value, 'schema:dump: views with crossed names and a routine with comments come back the same');
  Db.Execute('DROP PROCEDURE rev_sum');
  Clean;
end;

{ ---------- faker ---------- }

type
  TUniqueThread = class(TThread)
  public
    List: TStringList;
    Error: string;
    procedure Execute; override;
  end;

procedure TUniqueThread.Execute;
var
  I: Integer;
begin
  try
    for I := 1 to 5000 do
    begin
      List.Add(Fake.Unique.SafeEmail);
      Fake.Unique.Sentence(8);
      Fake.Unique.AlphanumericCnpj;
    end;
  except
    on E: Exception do Error := E.Message;
  end;
end;

procedure TestFaker;
var
  Lines: TStringList;
  Threads: array[0..5] of TUniqueThread;
  I, K, Wrong: Integer;
  Number: Double;
  Msg: string;
begin
  Msg := '';
  try
    for I := 1 to 3000 do
    begin
      Fake.Unique.Password;
      Fake.Unique.Paragraph;
    end;
    { there are 4 titles in English: the gender choice must not get stuck when one of them runs out }
    for I := 1 to 20 do
    begin
      Fake.Unique(True);
      for K := 1 to 4 do Fake.Unique.Title;
    end;
  except
    on E: Exception do Msg := E.Message;
  end;
  Same(Msg, '', 'Unique: Password, Paragraph and Title use their own random draw');
  Wrong := 0;
  for I := 1 to 500 do
  begin
    Msg := Fake.Optional(0.5).Sentence(10);
    if (Msg <> '') and (Pos(' ', Msg) = 0) then Inc(Wrong);
  end;
  Same(IntToStr(Wrong), '0', 'Optional.Sentence: either empty or the whole sentence');
  Wrong := 0;
  for I := 1 to 2000 do
  begin
    Number := Fake.RandomFloat(2, 0.29, 0.3);
    if (Number < 0.29 - 1e-9) or (Number > 0.3 + 1e-9) then Inc(Wrong);
    Number := Fake.RandomFloat(1, 5, 2);
    if (Number < 2) or (Number > 5) then Inc(Wrong);
    Number := Fake.RandomFloat(0, -1.5, -0.5);
    if Number <> -1 then Inc(Wrong);
  end;
  Same(IntToStr(Wrong), '0', 'RandomFloat stays in range');

  Fake.Unique(True);
  Lines := TStringList.Create;
  Msg := '';
  for I := 0 to High(Threads) do
  begin
    Threads[I] := TUniqueThread.Create(True);
    Threads[I].List := TStringList.Create;
    Threads[I].Start;
  end;
  for I := 0 to High(Threads) do
  begin
    Threads[I].WaitFor;
    Msg := Msg + Threads[I].Error;
    Lines.AddStrings(Threads[I].List);
    Threads[I].List.Free;
    Threads[I].Free;
  end;
  Lines.Sort;
  Wrong := 0;
  for I := 1 to Lines.Count - 1 do
    if Lines[I] = Lines[I - 1] then Inc(Wrong);
  Check((Msg = '') and (Lines.Count = 30000) and (Wrong = 0), 'Unique in 6 threads: 30000 different e-mails', Msg);
  Lines.Free;
end;

type
  TTestProc = procedure;

procedure Guarded(Proc: TTestProc);
begin
  try
    Proc;
  except
    on E: Exception do
    begin
      Inc(Fails);
      WriteLn('ERROR   ', E.ClassName, ': ', E.Message);
    end;
  end;
end;

procedure Configure;
var
  Settings: TDbConfig;
begin
  Db.ConfigureFromEnv;
  if GetEnvironmentVariable('DB_DATABASE2') = '' then Exit;
  Settings := Db.Config;
  Settings.Database := GetEnvironmentVariable('DB_DATABASE2');
  Second := TDatabase.Create;
  Second.Configure(Settings);
  ConnectionResolver := Resolve;
end;

begin
  if Copy(GetEnvironmentVariable('DB_DATABASE'), 1, 9) <> 'fw_schema' then
  begin
    WriteLn('This test wipes the database: use DB_DATABASE=fw_schema');
    Halt(2);
  end;
  Configure;
  RegisterSeeder(TDatabaseSeeder);
  RegisterMigration('2026_01_01_000001_one', TOne);
  RegisterMigration('2026_01_01_000002_two', TTwo);
  RegisterMigration('2026_01_01_000003_open', TOpen);
  RegisterMigration('2026_01_01_000004_pending', TPending);
  RegisterMigration('2026_01_01_000005_other_database', TOtherDatabase);
  RegisterMigration('2026_01_01_000006_call_seeder', TCallSeeder);
  if ParamCount > 0 then
  begin
    OnMigrationEvent := OnFailed;
    App.Run;
    Second.Free;
    Exit;
  end;

  Work := ExpandFileName(ExtractFilePath(ParamStr(0)) + 'rev_' + FormatDateTime('yyyymmddhhnnss', Now));
  ForceDirectories(Work);
  BeginScope;
  try
    Guarded(TestFaker);
    Guarded(TestSchema);
    Guarded(TestDefaults);
    Guarded(TestDump);
    Guarded(TestProcesses);
    Guarded(Clean);
  finally
    EndScope;
  end;
  Second.Free;
  WriteLn(Total, ' checks, ', Fails, ' failure(s)');
  if Fails > 0 then ExitCode := 1;
end.
