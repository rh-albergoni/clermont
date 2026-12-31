{ Generators: make:migration, make:seeder, make:factory and the ready-made migrations (stubs/migrations).
  Pure functions over files; no database involved. HOOK: clermont calls MakeCommands or the functions.
  A stub with the same name in the project's ./stubs wins over the framework one (stub:publish). }
unit Clermont.Make;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Clermont.Db.Cli;

type
  EMake = class(Exception);

var
  { project folder; '' = the current one }
  ProjectPath: string = '';
  { framework stubs. '' = CLERMONT_PATH/stubs, or vendor/clermont/stubs in the project }
  StubPath: string = '';

(* replaces {{ name }} and {{name}}: FillStub(Text, ['class', 'TX', 'table', 'x']) *)
function FillStub(const Text: string; const Pairs: array of string): string;
function ReadStub(const Name: string): string;

{ create_x_table, create_x -> x, creating; add_y_to_x_table, add_y_to_x, alter_x -> x, altering }
function GuessTable(const Name: string; out Table: string; out Creating: Boolean): Boolean;
{ create_customers_table -> CreateCustomersTable }
function Studly(const Text: string): string;

{ They return the path of the created file. Empty Dir = default project folder }
function MakeMigration(const Name: string; const Table: string = ''; Creating: Boolean = False; const Dir: string = ''): string;
function MakeSeeder(const Name: string): string;
function MakeFactory(const Name: string; const Model: string = ''): string;
{ Ready-made stub: users, password_reset_tokens, personal_access_tokens, cache, jobs, notifications.
  Empty Stamp = now }
function MakeStockMigration(const Table: string; const Stamp: string = ''; const Dir: string = ''): string;
{ the ones for a new project, dated 0001_01_01 }
procedure InstallDefaultMigrations(const Dir: string = '');

{ bootstrap/cache/migrations.pas and seeders.pas: units that list every unit in the folder. Only written if something changed }
procedure WriteMigrationIndex;
procedure WriteSeederIndex;
{ deletes the migration units (schema:dump --prune) and rebuilds the index. Returns how many }
function PruneMigrations: Integer;

function MakeCommands: TCliCommands;

implementation

function InProject(const Path: string): string;
begin
  Result := Path;
  if ProjectPath <> '' then Result := IncludeTrailingPathDelimiter(ProjectPath) + Path;
end;

function ReadFile_(const FileName: string): string;
var
  Stream: TStringStream;
begin
  Stream := TStringStream.Create('');
  try
    Stream.LoadFromFile(FileName);
    Result := Stream.DataString;
  finally
    Stream.Free;
  end;
end;

procedure WriteFile_(const FileName, Text: string);
var
  Stream: TStringStream;
begin
  if ExtractFileDir(FileName) <> '' then ForceDirectories(ExtractFileDir(FileName));
  Stream := TStringStream.Create(Text);
  try
    Stream.SaveToFile(FileName);
  finally
    Stream.Free;
  end;
end;

function FillStub(const Text: string; const Pairs: array of string): string;
var
  Index: Integer;
begin
  Result := Text;
  Index := 0;
  while Index < High(Pairs) do
  begin
    Result := StringReplace(Result, '{{ ' + Pairs[Index] + ' }}', Pairs[Index + 1], [rfReplaceAll]);
    Result := StringReplace(Result, '{{' + Pairs[Index] + '}}', Pairs[Index + 1], [rfReplaceAll]);
    Inc(Index, 2);
  end;
end;

function ReadStub(const Name: string): string;
var
  FileName, Base: string;
begin
  FileName := InProject('stubs/' + Name + '.stub');
  if not FileExists(FileName) then
  begin
    Base := StubPath;
    if (Base = '') and (GetEnvironmentVariable('CLERMONT_PATH') <> '') then Base := GetEnvironmentVariable('CLERMONT_PATH') + '/stubs';
    if Base = '' then Base := InProject('vendor/clermont/stubs');
    FileName := IncludeTrailingPathDelimiter(Base) + Name + '.stub';
  end;
  if not FileExists(FileName) then raise EMake.Create('Stub not found: ' + FileName);
  Result := ReadFile_(FileName);
end;

function Studly(const Text: string): string;
var
  I: Integer;
  Up: Boolean;
begin
  Result := '';
  Up := True;
  for I := 1 to Length(Text) do
    if Text[I] = '_' then Up := True
    else
    begin
      if Up then Result := Result + UpCase(Text[I]) else Result := Result + Text[I];
      Up := False;
    end;
end;

{ CustomerSeeder -> customer_seeder }
function Snake(const Text: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to Length(Text) do
  begin
    if (Text[I] in ['A'..'Z']) and (I > 1) and not (Text[I - 1] in ['A'..'Z', '_']) then Result := Result + '_';
    Result := Result + LowerCase(Text[I]);
  end;
end;

procedure CheckName(const Text: string);
var
  I: Integer;
begin
  if (Text = '') or not (Text[1] in ['a'..'z', 'A'..'Z']) or (Length(Text) > 100) then
    raise EMake.Create('Invalid name: start with a letter and use letters, digits and _');
  for I := 1 to Length(Text) do
    if not (Text[I] in ['a'..'z', 'A'..'Z', '0'..'9', '_']) then
      raise EMake.Create('Invalid name: use only letters, digits and _');
end;

function StartsWith(const Text, Prefix: string): Boolean;
begin
  Result := Copy(Text, 1, Length(Prefix)) = Prefix;
end;

function EndsWith(const Text, Tail: string): Boolean;
begin
  Result := (Length(Text) > Length(Tail)) and (Copy(Text, Length(Text) - Length(Tail) + 1, MaxInt) = Tail);
end;

function GuessTable(const Name: string; out Table: string; out Creating: Boolean): Boolean;
var
  Text: string;
  Best, At: Integer;

  { the last occurrence counts: add_date_added_to_cart_to_customers }
  procedure Try_(const Sep: string);
  var
    I: Integer;
  begin
    for I := Length(Text) - Length(Sep) downto 2 do
      if Copy(Text, I, Length(Sep)) = Sep then
      begin
        if I + Length(Sep) > Best then Best := I + Length(Sep);
        Exit;
      end;
  end;

begin
  Text := Name;
  if EndsWith(Text, '_table') then SetLength(Text, Length(Text) - 6);
  Creating := StartsWith(Text, 'create_');
  At := 0;
  if Creating or StartsWith(Text, 'alter_') or StartsWith(Text, 'change_') then At := Pos('_', Text) + 1;
  if not Creating then
  begin
    Best := 0;
    Try_('_to_');
    Try_('_in_');
    { "from" is common in column names (valid_from_date): it only counts when the migration removes something }
    if StartsWith(Text, 'remove_') or StartsWith(Text, 'delete_') or StartsWith(Text, 'drop_') then Try_('_from_');
    if Best > 0 then At := Best;
  end;
  Table := '';
  if At > 0 then Table := Copy(Text, At, MaxInt);
  Result := Table <> '';
end;

function MigrationDir(const Dir: string): string;
begin
  Result := Dir;
  if Dir = '' then Result := InProject('database/migrations');
  Result := IncludeTrailingPathDelimiter(Result);
end;

function FindFiles(const Dir, Mask: string): TStringList;
var
  Entry: TSearchRec;
begin
  Result := TStringList.Create;
  if FindFirst(Dir + Mask, faAnyFile and not faDirectory, Entry) = 0 then
  begin
    repeat
      Result.Add(Entry.Name);
    until FindNext(Entry) <> 0;
    FindClose(Entry);
  end;
  Result.CaseSensitive := True;
  Result.Sort;
end;

{ m2026_12_31_120000_name.pas: 17 digits and _ after the m }
function IsMigrationFile(const FileName: string): Boolean;
var
  I: Integer;
begin
  Result := (Length(FileName) > 23) and (FileName[1] = 'm') and (FileName[19] = '_') and EndsWith(FileName, '.pas');
  for I := 2 to 18 do
    if (I in [6, 9, 12]) then Result := Result and (FileName[I] = '_')
    else Result := Result and (FileName[I] in ['0'..'9']);
end;

function HasFiles(const Dir, Mask: string): Boolean;
var
  Files: TStringList;
begin
  Files := FindFiles(Dir, Mask);
  try
    Result := Files.Count > 0;
  finally
    Files.Free;
  end;
end;

{ a date with no migration in the folder yet, so the order does not depend on the name }
function FreeStamp(const Dir: string): string;
var
  Moment: TDateTime;
begin
  Moment := Now;
  repeat
    Result := FormatDateTime('yyyy"_"mm"_"dd"_"hhnnss', Moment);
    Moment := Moment + 1 / 86400;
  until not HasFiles(Dir, 'm' + Result + '_*.pas');
end;

function SaveMigration(const Stub, Name, Table, Stamp, Dir: string): string;
var
  Text, Content, Full: string;
begin
  Text := MigrationDir(Dir);
  if HasFiles(Text, 'm????_??_??_??????_' + Name + '.pas') then
    raise EMake.Create('A migration already exists with the name ' + Name);
  Content := Stamp;
  if Content = '' then Content := FreeStamp(Text);
  Full := Content + '_' + Name;
  Result := Text + 'm' + Full + '.pas';
  WriteFile_(Result, FillStub(ReadStub(Stub), ['unit', 'm' + Full, 'name', Full, 'class', 'T' + Studly(Name), 'table', Table]));
  if Dir = '' then WriteMigrationIndex;
end;

function MakeMigration(const Name: string; const Table: string; Creating: Boolean; const Dir: string): string;
var
  Title, Text, Stub: string;
  Flag: Boolean;
begin
  Title := Snake(Trim(Name));
  CheckName(Title);
  Text := Table;
  Flag := Creating;
  if Text = '' then GuessTable(Title, Text, Flag) else CheckName(Text);
  Stub := 'migration';
  if Text <> '' then
    if Flag then Stub := 'migration.create' else Stub := 'migration.update';
  Result := SaveMigration(Stub, Title, Text, '', Dir);
end;

function MakeStockMigration(const Table: string; const Stamp: string; const Dir: string): string;
begin
  CheckName(Table);
  Result := SaveMigration('migrations/create_' + Table + '_table', 'create_' + Table + '_table', Table, Stamp, Dir);
end;

procedure InstallDefaultMigrations(const Dir: string);
begin
  MakeStockMigration('users', '0001_01_01_000000', Dir);
  MakeStockMigration('password_reset_tokens', '0001_01_01_000001', Dir);
  MakeStockMigration('cache', '0001_01_01_000002', Dir);
  MakeStockMigration('jobs', '0001_01_01_000003', Dir);
  MakeStockMigration('personal_access_tokens', '0001_01_01_000004', Dir);
end;

{ accepts TCustomerSeeder and CustomerSeeder }
function ClassBase(const Name: string): string;
begin
  Result := Trim(Name);
  CheckName(Result);
  if (Length(Result) > 1) and (Result[1] = 'T') and (Result[2] in ['A'..'Z']) then Delete(Result, 1, 1);
  Result[1] := UpCase(Result[1]);
end;

function SaveNew(const FileName, Text: string): string;
begin
  if FileExists(FileName) then raise EMake.Create('Already exists: ' + FileName);
  WriteFile_(FileName, Text);
  Result := FileName;
end;

function MakeSeeder(const Name: string): string;
var
  Title: string;
begin
  Title := ClassBase(Name);
  Result := SaveNew(InProject('database/seeders/' + Title + '.pas'), FillStub(ReadStub('seeder'), ['unit', Title, 'class', 'T' + Title]));
  WriteSeederIndex;
end;

function MakeFactory(const Name: string; const Model: string): string;
var
  Title, Text: string;
begin
  Title := ClassBase(Name);
  if not EndsWith(Title, 'Factory') then Title := Title + 'Factory';
  if Model <> '' then Text := ClassBase(Model) else Text := Copy(Title, 1, Length(Title) - 7);
  Result := SaveNew(InProject('database/factories/' + Title + '.pas'),
    FillStub(ReadStub('factory'), ['unit', Title, 'class', 'T' + Title, 'modelUnit', Text, 'model', 'T' + Text]));
end;

{ ---------- indexes ---------- }

procedure WriteIndex(const UnitName_, Source: string; Files: TStringList);
var
  I: Integer;
  Text, FileName: string;
begin
  Text := '{ Generated by clermont from ' + Source + '. Do not edit. }'#10'unit ' + UnitName_ + ';'#10#10 +
    '{$mode objfpc}{$H+}'#10#10'interface'#10#10;
  if Files.Count > 0 then
  begin
    Text := Text + 'uses'#10;
    for I := 0 to Files.Count - 1 do
    begin
      Text := Text + '  ' + ChangeFileExt(Files[I], '');
      if I < Files.Count - 1 then Text := Text + ','#10 else Text := Text + ';'#10#10;
    end;
  end;
  Text := Text + 'implementation'#10#10'end.'#10;
  FileName := InProject('bootstrap/cache/' + LowerCase(UnitName_) + '.pas');
  { with no change, the file date stays and nothing is recompiled }
  if FileExists(FileName) and (ReadFile_(FileName) = Text) then Exit;
  WriteFile_(FileName, Text);
end;

procedure WriteMigrationIndex;
var
  Files: TStringList;
  I: Integer;
begin
  Files := FindFiles(MigrationDir(''), '*.pas');
  try
    for I := Files.Count - 1 downto 0 do
      if not IsMigrationFile(Files[I]) then Files.Delete(I);
    WriteIndex('Migrations', 'database/migrations', Files);
  finally
    Files.Free;
  end;
end;

procedure WriteSeederIndex;
var
  Files: TStringList;
begin
  Files := FindFiles(IncludeTrailingPathDelimiter(InProject('database/seeders')), '*.pas');
  try
    WriteIndex('Seeders', 'database/seeders', Files);
  finally
    Files.Free;
  end;
end;

function PruneMigrations: Integer;
var
  Files: TStringList;
  I: Integer;
begin
  Result := 0;
  Files := FindFiles(MigrationDir(''), '*.pas');
  try
    for I := 0 to Files.Count - 1 do
      if IsMigrationFile(Files[I]) then
      begin
        if not DeleteFile(MigrationDir('') + Files[I]) then raise EMake.Create('Could not delete ' + Files[I]);
        Inc(Result);
      end;
  finally
    Files.Free;
  end;
  WriteMigrationIndex;
end;

{ ---------- commands ---------- }

procedure Created(const What, FileName: string);
begin
  CliInfo(What + ' [' + FileName + '] created');
end;

function CmdMigration(const Options: TOptions): Integer;
var
  Table: string;
  Flag: Boolean;
begin
  if Options.Arg(0) = '' then raise EMake.Create('Enter the name: make:migration create_customers_table');
  Table := Options.Value('table');
  Flag := Options.Has('create');
  if Options.Value('create') <> '' then Table := Options.Value('create');
  Created('Migration', MakeMigration(Options.Arg(0), Table, Flag, Options.Value('path')));
  Result := 0;
end;

function CmdSeeder(const Options: TOptions): Integer;
begin
  if Options.Arg(0) = '' then raise EMake.Create('Enter the name: make:seeder CustomerSeeder');
  Created('Seeder', MakeSeeder(Options.Arg(0)));
  Result := 0;
end;

function CmdFactory(const Options: TOptions): Integer;
begin
  if Options.Arg(0) = '' then raise EMake.Create('Enter the name: make:factory CustomerFactory');
  Created('Factory', MakeFactory(Options.Arg(0), Options.Value('model')));
  Result := 0;
end;

function CmdCacheTable(const Options: TOptions): Integer;
begin
  Created('Migration', MakeStockMigration('cache'));
  Result := 0;
end;

function CmdQueueTable(const Options: TOptions): Integer;
begin
  Created('Migration', MakeStockMigration('jobs'));
  Result := 0;
end;

function CmdNotificationsTable(const Options: TOptions): Integer;
begin
  Created('Migration', MakeStockMigration('notifications'));
  Result := 0;
end;

function MakeCommands: TCliCommands;

  procedure Add(const Name, Signature, Description: string; Run: TCliFunc);
  begin
    SetLength(MakeCommands, Length(MakeCommands) + 1);
    MakeCommands[High(MakeCommands)].Name := Name;
    MakeCommands[High(MakeCommands)].Signature := Signature;
    MakeCommands[High(MakeCommands)].Description := Description;
    MakeCommands[High(MakeCommands)].Run := Run;
  end;

begin
  Result := nil;
  Add('make:migration', '{name : Migration name} {--create= : Table to create} {--table= : Table to alter} ' +
    '{--path= : Destination folder}', 'Create a migration', @CmdMigration);
  Add('make:seeder', '{name : Seeder name}', 'Create a seeder', @CmdSeeder);
  Add('make:factory', '{name : Factory name} {--model= : Model}', 'Create a factory', @CmdFactory);
  Add('make:cache-table', '', 'Create the migration for the cache tables', @CmdCacheTable);
  Add('make:queue-table', '', 'Create the migration for the queue tables', @CmdQueueTable);
  Add('make:notifications-table', '', 'Create the migration for the notifications table', @CmdNotificationsTable);
end;

end.
