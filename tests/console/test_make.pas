{ Generators: sets up a real project in a new folder, compiles what was generated and runs the commands in it, as a
  dev would. Run it from the repository root, with MORMOT, OUT and DB_* set. DELETES everything in the database, whose
  name must be fw_schema*. }
program test_make;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring,{$endif}
  SysUtils, Classes, Process, Clermont.Db.Cli, Clermont.Make, Clermont.Db.Driver, Clermont.Db.MySql, Clermont.Db, Clermont.Schema;

var
  Fails, Total: Integer;
  Root, Project, Exe, Out_: string;
  Runs: Integer;

procedure Check(Ok: Boolean; const Name: string);
begin
  Inc(Total);
  if Ok then WriteLn('ok     ', Name)
  else
  begin
    Inc(Fails);
    WriteLn('FAILURE  ', Name);
    if Out_ <> '' then WriteLn(Out_);
  end;
end;

procedure Quiet(const Text: string);
begin
  Out_ := Out_ + Text;
end;

procedure Save(const Name, Text: string);
var
  Lines: TStringList;
begin
  ForceDirectories(ExtractFileDir(Project + Name));
  Lines := TStringList.Create;
  try
    Lines.Text := Text;
    Lines.SaveToFile(Project + Name);
  finally
    Lines.Free;
  end;
end;

function Load(const Name: string): string;
var
  Lines: TStringList;
begin
  Lines := TStringList.Create;
  try
    Lines.LoadFromFile(Name);
    Result := Lines.Text;
  finally
    Lines.Free;
  end;
end;

function Run(const Dir, Program_: string; const Args: array of string): Integer;
var
  Process: TProcess;
  I, Count: Integer;
  Buf: array[0..4095] of Char;
  Text: string;
begin
  Out_ := '';
  Process := TProcess.Create(nil);
  try
    Process.Executable := Program_;
    Process.CurrentDirectory := Dir;
    Process.Options := [poUsePipes, poStderrToOutPut];
    for I := 0 to High(Args) do Process.Parameters.Add(Args[I]);
    Process.Execute;
    repeat
      Count := Process.Output.Read(Buf, SizeOf(Buf));
      if Count > 0 then
      begin
        SetString(Text, Buf, Count);
        Out_ := Out_ + Text;
      end;
    until Count <= 0;
    Process.WaitOnExit;
    Result := Process.ExitStatus; { after WaitOnExit it is already decoded, and ExitCode would decode it again }
  finally
    Process.Free;
  end;
end;

{ ./api command args, with the memory count in one file per run }
function Api(const Args: array of string; const Environment: string = 'local'): Integer;
var
  All: array of string;
  I: Integer;
  Heap: string;
begin
  Inc(Runs);
  Heap := Project + 'heap' + IntToStr(Runs) + '.txt';
  SetLength(All, Length(Args) + 3);
  All[0] := 'APP_ENV=' + Environment;
  All[1] := 'HEAPTRC=log=' + Heap;
  All[2] := Exe;
  for I := 0 to High(Args) do All[I + 3] := Args[I];
  Result := Run(Project, '/usr/bin/env', All);
  if Pos('0 unfreed memory blocks', Load(Heap)) = 0 then
  begin
    Inc(Fails);
    WriteLn('FAIL  leak in ', Args[0]);
  end;
end;

procedure Guess(const Name, Want: string; WantCreate: Boolean);
var
  Text: string;
  Flag: Boolean;
begin
  GuessTable(Name, Text, Flag);
  Check((Text = Want) and ((Text = '') or (Flag = WantCreate)), 'GuessTable ' + Name + ' -> ' + Text);
end;

function Snapshot: string;
var
  Item: string;
begin
  Result := '';
  for Item in Schema.GetTableListing do
    if Item <> 'migrations' then Result := Result + Schema.Rows('SHOW CREATE TABLE `' + Item + '`', [])[0][1] + #10;
end;

function MigrationFiles: Integer;
var
  Entry: TSearchRec;
begin
  Result := 0;
  if FindFirst(Project + 'database/migrations/m*.pas', faAnyFile, Entry) = 0 then
  begin
    repeat
      Inc(Result);
    until FindNext(Entry) <> 0;
    FindClose(Entry);
  end;
end;

procedure TestStubs;
var
  FileName, Migration: string;
begin
  Guess('create_customers_table', 'customers', True);
  Guess('create_customers', 'customers', True);
  Guess('create_customers', 'customers', True);
  Guess('create_order_items', 'order_items', True);
  Guess('add_votes_to_users_table', 'users', False);
  Guess('remove_votes_from_users', 'users', False);
  Guess('change_x_in_flights_table', 'flights', False);
  Guess('add_cpf_to_customers', 'customers', False);
  Guess('add_birth_date_to_customers', 'customers', False);
  Guess('add_birth_date', '', False);
  Guess('remove_cpf_from_customers', 'customers', False);
  Guess('alter_customers', 'customers', False);
  Guess('general_settings', '', False);
  Check(FillStub('{{ a }}{{b}}{{ a }}', ['a', '1', 'b', '2']) = '121', 'FillStub');
  Check(Studly('create_customers_table') = 'CreateCustomersTable', 'Studly');

  InstallDefaultMigrations;
  Check(FileExists(Project + 'database/migrations/m0001_01_01_000000_create_users_table.pas') and (MigrationFiles = 5), 'InstallDefaultMigrations');
  FileName := MakeStockMigration('notifications');
  Check(FileExists(FileName), 'MakeStockMigration');
  FileName := MakeMigration('create_customers_table');
  Migration := MakeMigration('add_nickname_to_customers_table');
  Check((FileName < Migration) and (Pos('Table.Id;', Load(FileName)) > 0) and (Pos('Schema.Table(''customers'')', Load(Migration)) > 0), 'make:migration: right order and stub');
  Check(Pos('RegisterMigration(''' + Copy(ExtractFileName(FileName), 2, 17), Load(FileName)) > 0, 'The registered name comes without the m');
  MakeMigration('general_settings');
  try
    MakeMigration('create_customers_table');
    Check(False, 'A duplicate migration is rejected');
  except
    on E: EMake do Check(True, 'A duplicate migration is rejected');
  end;
  try
    MakeMigration('../outside');
    Check(False, 'A name with a path is rejected');
  except
    on E: EMake do Check(True, 'A name with a path is rejected');
  end;
  Check(RunCli(MakeCommands, 'make:migration', ['create_products', '--create=new_products']) = 0, 'make:migration --create');
  Check(RunCli(MakeCommands, 'make:migration', []) = 1, 'make:migration without a name: code 1');
  Check(RunCli(MakeCommands, 'make:seeder', ['DatabaseSeeder']) = 0, 'make:seeder');
  Check(RunCli(MakeCommands, 'make:factory', ['CustomerFactory']) = 0, 'make:factory');
  Check(RunCli(MakeCommands, 'make:factory', ['CustomerFactory']) = 1, 'repeated make:factory: code 1');
  Check(Pos('create_users_table,', Load(Project + 'bootstrap/cache/migrations.pas')) > 0, 'Migration index in bootstrap/cache');

  Save('stubs/seeder.stub', 'unit {{ unit }}; { from the project }');
  FileName := MakeSeeder('OtherSeeder');
  Check(Pos('{ from the project }', Load(FileName)) > 0, 'The project stub beats the framework one');
  DeleteFile(FileName);
  DeleteFile(Project + 'stubs/seeder.stub');
  WriteSeederIndex;
end;

procedure TestProject;
var
  Before, Tables: string;
begin
  Save('app/Models/Customer.pas', 'unit Customer;'#10'{$mode delphi}{$H+}'#10'interface'#10'uses Clermont.Scope;'#10 +
    'type'#10'  TCustomer = class(TManaged)'#10'  end;'#10'implementation'#10'end.');
  Save('api.pas', 'program api;'#10'{$mode delphi}{$H+}'#10'uses'#10 +
    '  {$ifdef unix}cthreads, cwstring,{$endif}'#10'  Clermont.App, Clermont.Database, Migrations, Seeders, CustomerFactory;'#10 +
    'begin'#10'  App.Run;'#10'end.');
  Exe := Project + 'build/debug/api';
  Check(Run(Project, '/usr/bin/env', ['OUT=' + Project + 'build', 'EXTRA=-Fudatabase/migrations -Fudatabase/seeders ' +
    '-Fudatabase/factories -Fuapp/Models -Fubootstrap/cache', Root + 'bin/compile', 'api.pas', 'debug']) = 0,
    'All generated units compile');
  if not FileExists(Exe) then Exit;

  Check((Api(['migrate:fresh'], 'production') = 1) and (Pos('--force', Out_) > 0), './api in production without --force: code 1');
  Check(Api(['migrate:fresh']) = 0, './api migrate:fresh');
  Check((Api(['migrate:status']) = 0) and (Pos('create_personal_access_tokens_table', Out_) > 0), './api migrate:status');
  Tables := '';
  for Before in Schema.GetTableListing do Tables := Tables + Before + ' ';
  Check(Tables = 'cache cache_locks customers failed_jobs job_batches jobs migrations new_products notifications password_reset_tokens ' +
    'personal_access_tokens users ', 'Default tables created: ' + Tables);
  Before := Snapshot;
  Check((Api(['migrate:reset']) = 0) and (Length(Schema.GetTables) = 1), './api migrate:reset');
  Check((Api(['migrate']) = 0) and (Snapshot = Before), 'Round trip of the default migrations: the same structure');
  Check(Api(['db:seed']) = 0, './api db:seed');
  Check(Api(['migrate', '--wrong']) = 1, './api with a wrong option: code 1');
  Check(Api(['nothing']) = 1, './api with a wrong command: code 1');

  Check((Api(['schema:dump', '--prune']) = 0) and FileExists(Project + 'database/schema/mysql-schema.sql') and (MigrationFiles = 0),
    './api schema:dump --prune');
  Check(Pos('uses', Load(Project + 'bootstrap/cache/migrations.pas')) = 0, 'Index rebuilt, empty');
  Check((Api(['migrate:fresh']) = 0) and (Pos('Loading the saved schema', Out_) > 0) and (Snapshot = Before),
    'migrate:fresh from the schema file: the same structure');
end;

begin
  if Copy(GetEnvironmentVariable('DB_DATABASE'), 1, 9) <> 'fw_schema' then
  begin
    WriteLn('This test wipes the database: use DB_DATABASE=fw_schema');
    Halt(2);
  end;
  Root := IncludeTrailingPathDelimiter(GetCurrentDir);
  Project := ExpandFileName(GetEnvironmentVariable('OUT')) + '/project_' + FormatDateTime('yyyymmddhhnnss', Now) + '/';
  ForceDirectories(Project);
  ProjectPath := Project;
  StubPath := Root + 'stubs';
  CliWrite := Quiet;
  Db.ConfigureFromEnv;
  try
    TestStubs;
    TestProject;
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
