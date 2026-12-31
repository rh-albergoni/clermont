{ Schema and migrations against the MySQL server in the DB_* variables. DELETES everything in the database, whose name must
  start with fw_schema. Also uses <database>_2 (second connection) and <database>_new (created and dropped here). }
program test_schema;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring,{$endif}
  SysUtils, Classes, Clermont.Scope, Clermont.Json, Clermont.Db.Driver, Clermont.Db.MySql, Clermont.Db, Clermont.Schema, Clermont.Schema.State, Clermont.Migration,
  Clermont.Db.Cli, Clermont.Db.Commands;

var
  Fails, Total: Integer;
  Out_: string;
  OutLock: TRTLCriticalSection;
  Second, Hasty: TDatabase; { Hasty: waits only 1 s for the database }
  SlowSql: Boolean;

procedure Check(Ok: Boolean; const Name: string);
begin
  Inc(Total);
  if Ok then WriteLn('ok     ', Name)
  else
  begin
    Inc(Fails);
    WriteLn('FAILURE  ', Name);
    if Out_ <> '' then WriteLn('       last output: ', Out_);
    Out_ := '';
  end;
end;

procedure Same(const Got, Want, Name: string);
begin
  Check(Got = Want, Name);
  if Got <> Want then
  begin
    WriteLn('       got:      ', Got);
    WriteLn('       expected: ', Want);
  end;
end;

procedure Capture(const Text: string);
begin
  EnterCriticalSection(OutLock);
  Out_ := Out_ + Text;
  LeaveCriticalSection(OutLock);
end;

function Cmd(const Name: string; const Args: array of string): Integer;
begin
  Out_ := '';
  Result := RunDbCommand(Name, Args);
end;

function Said(const Text: string): Boolean;
begin
  Result := Pos(Text, Out_) > 0;
end;

{ full type, null, default, extra }
function Col(const Table, Name: string): string;
var
  Column: TColumnInfo;
begin
  Result := 'does not exist';
  for Column in Schema.GetColumns(Table) do
    if Column.Name = Name then
    begin
      Result := Column.FullType;
      if Column.Nullable then Result := Result + ' null';
      if Column.HasDefault then Result := Result + ' default ' + Column.Default;
      if Column.AutoIncrement then Result := Result + ' auto';
      if Column.Invisible then Result := Result + ' invisible';
      if Column.Generation <> '' then Result := Result + ' ' + Column.Generation;
      if Column.Comment <> '' then Result := Result + ' "' + Column.Comment + '"';
    end;
end;

function Idx(const Table, Name: string): string;
var
  Index: TIndexInfo;
  I: Integer;
begin
  Result := 'does not exist';
  for Index in Schema.GetIndexes(Table) do
    if Index.Name = Name then
    begin
      Result := Index.TypeName;
      if Index.Primary then Result := Result + ' primary' else if Index.Unique then Result := Result + ' unique';
      for I := 0 to High(Index.Columns) do Result := Result + ' ' + Index.Columns[I];
    end;
end;

function Fk(const Table, Name: string): string;
var
  ForeignKey: TForeignKeyInfo;
  I: Integer;
begin
  Result := 'does not exist';
  for ForeignKey in Schema.GetForeignKeys(Table) do
    if ForeignKey.Name = Name then
    begin
      Result := '';
      for I := 0 to High(ForeignKey.Columns) do Result := Result + ForeignKey.Columns[I] + '>' + ForeignKey.ForeignTable + '.' + ForeignKey.ForeignColumns[I] + ' ';
      Result := Result + ForeignKey.OnDelete + '/' + ForeignKey.OnUpdate;
    end;
end;

{ last column of the first row }
function Sql(const Text: string): string;
var
  Rows: TDbRows;
begin
  Rows := Schema.Rows(Text, []);
  Result := '';
  if Length(Rows) > 0 then Result := Rows[0][High(Rows[0])];
end;

function Joined(const Items: TStringArray): string;
var
  Item: string;
begin
  Result := '';
  for Item in Items do
  begin
    if Result <> '' then Result := Result + ',';
    Result := Result + Item;
  end;
end;

function InfoOf(const What, Table, Column: string): string;
begin
  Result := Sql('SELECT ' + What + ' FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = ''' +
    Table + ''' AND column_name = ''' + Column + '''');
end;

function TableInfoOf(const What, Table: string): string;
begin
  Result := Sql('SELECT ' + What + ' FROM information_schema.tables WHERE table_schema = DATABASE() AND table_name = ''' + Table + '''');
end;

{ the counter is data, not schema }
function NoCounters(const Text: string): string;
var
  Position, Count: Integer;
begin
  Result := Text;
  Position := Pos(' AUTO_INCREMENT=', Result);
  while Position > 0 do
  begin
    Count := Position + 16;
    while Result[Count] in ['0'..'9'] do Inc(Count);
    Delete(Result, Position, Count - Position);
    Position := Pos(' AUTO_INCREMENT=', Result);
  end;
end;

{ schema of everything, for comparison }
function Snapshot: string;
var
  View: string;
begin
  Result := '';
  for View in Schema.GetTableListing do Result := Result + Sql('SHOW CREATE TABLE `' + View + '`') + #10;
  for View in Schema.GetViews do Result := Result + Schema.Rows('SHOW CREATE VIEW `' + View + '`', [])[0][1] + #10;
  Result := NoCounters(Result);
end;

function FlushError: string;
begin
  Result := '';
  try
    Schema.Flush;
  except
    on E: Exception do Result := E.Message;
  end;
end;

type
  TCustomer = class
  end;

procedure TestNumbers;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('t_int');
  Table.Id;
  Table.BigInteger('a');
  Table.Integer('b');
  Table.MediumInteger('c');
  Table.SmallInteger('d');
  Table.TinyInteger('e');
  Table.UnsignedBigInteger('f');
  Table.UnsignedInteger('g');
  Table.UnsignedMediumInteger('h');
  Table.UnsignedSmallInteger('i');
  Table.UnsignedTinyInteger('j');
  Table.Boolean('k');
  Table.Decimal('l');
  Table.Decimal('m', 12, 4).Unsigned;
  Table.Double('n');
  Table.Float('o');
  Table.Float('p', 10);
  Table.BigInt('q');
  Table.Int('r');
  Table.Bool('s');
  Table.Money('u');
  Same(Col('t_int', 'id'), 'bigint unsigned auto', 'Id');
  Same(Idx('t_int', 'PRIMARY'), 'btree primary id', 'Id and primary key');
  Same(Col('t_int', 'a'), 'bigint', 'BigInteger');
  Same(Col('t_int', 'b'), 'int', 'Integer');
  Same(Col('t_int', 'c'), 'mediumint', 'MediumInteger');
  Same(Col('t_int', 'd'), 'smallint', 'SmallInteger');
  Same(Col('t_int', 'e'), 'tinyint', 'TinyInteger');
  Same(Col('t_int', 'f'), 'bigint unsigned', 'UnsignedBigInteger');
  Same(Col('t_int', 'g'), 'int unsigned', 'UnsignedInteger');
  Same(Col('t_int', 'h'), 'mediumint unsigned', 'UnsignedMediumInteger');
  Same(Col('t_int', 'i'), 'smallint unsigned', 'UnsignedSmallInteger');
  Same(Col('t_int', 'j'), 'tinyint unsigned', 'UnsignedTinyInteger');
  Same(Col('t_int', 'k'), 'tinyint(1)', 'Boolean');
  Same(Col('t_int', 'l'), 'decimal(8,2)', 'Decimal');
  Same(Col('t_int', 'm'), 'decimal(12,4) unsigned', 'Decimal(12,4) Unsigned');
  Same(Col('t_int', 'n'), 'double', 'Double');
  Same(Col('t_int', 'o'), 'double', 'Float (precision 53 = double)');
  Same(Col('t_int', 'p'), 'float', 'Float(10)');
  Same(Col('t_int', 'q'), 'bigint', 'BigInt');
  Same(Col('t_int', 'r'), 'int', 'Int');
  Same(Col('t_int', 's'), 'tinyint(1)', 'Bool');
  Same(Col('t_int', 'u'), 'decimal(15,2)', 'Money');
  Table := Schema.Create('t_inc1');
  Table.BigIncrements('x');
  Table := Schema.Create('t_inc2');
  Table.Increments('x');
  Table := Schema.Create('t_inc3');
  Table.MediumIncrements('x');
  Table := Schema.Create('t_inc4');
  Table.SmallIncrements('x');
  Table := Schema.Create('t_inc5');
  Table.TinyIncrements('x');
  Same(Col('t_inc1', 'x'), 'bigint unsigned auto', 'BigIncrements');
  Same(Col('t_inc2', 'x'), 'int unsigned auto', 'Increments');
  Same(Col('t_inc3', 'x'), 'mediumint unsigned auto', 'MediumIncrements');
  Same(Col('t_inc4', 'x'), 'smallint unsigned auto', 'SmallIncrements');
  Same(Col('t_inc5', 'x'), 'tinyint unsigned auto', 'TinyIncrements');
end;

procedure TestTexts;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('t_txt');
  Table.Str('a');
  Table.Str('b', 50);
  Table.Char('c', 3);
  Table.Text('d');
  Table.TinyText('e');
  Table.MediumText('f');
  Table.LongText('g');
  Table.Json('h');
  Table.Jsonb('i');
  Table.Binary('j');
  Table.Binary('k', 16);
  Table.Binary('l', 16, True);
  Table.Blob('m');
  Table.Enum('n', ['fresh', 'paid', 'd''water']);
  Table.SetOf('o', ['x', 'y']);
  Table.Uuid('p');
  Table.Ulid('q');
  Table.IpAddress;
  Table.MacAddress;
  Table.RememberToken;
  Table.Text('u').Charset('binary');
  Table.RawColumn('v', 'varchar(7)');
  Table.Geometry('w');
  Table.Geometry('x', 'point', 4326);
  Table.Geography('y', 'polygon');
  Same(Col('t_txt', 'a'), 'varchar(255)', 'Str');
  Same(Col('t_txt', 'b'), 'varchar(50)', 'Str(50)');
  Same(Col('t_txt', 'c'), 'char(3)', 'Char(3)');
  Same(Col('t_txt', 'd'), 'text', 'Text');
  Same(Col('t_txt', 'e'), 'tinytext', 'TinyText');
  Same(Col('t_txt', 'f'), 'mediumtext', 'MediumText');
  Same(Col('t_txt', 'g'), 'longtext', 'LongText');
  Same(Col('t_txt', 'h'), 'json', 'Json');
  Same(Col('t_txt', 'i'), 'json', 'Jsonb');
  Same(Col('t_txt', 'j'), 'blob', 'Binary');
  Same(Col('t_txt', 'k'), 'varbinary(16)', 'Binary(16)');
  Same(Col('t_txt', 'l'), 'binary(16)', 'Binary(16, True)');
  Same(Col('t_txt', 'm'), 'longblob', 'Blob');
  Same(Col('t_txt', 'n'), 'enum(''fresh'',''paid'',''d''''water'')', 'Enum');
  Same(Col('t_txt', 'o'), 'set(''x'',''y'')', 'SetOf');
  Same(Col('t_txt', 'p'), 'char(36)', 'Uuid');
  Same(Col('t_txt', 'q'), 'char(26)', 'Ulid');
  Same(Col('t_txt', 'ip_address'), 'varchar(45)', 'IpAddress');
  Same(Col('t_txt', 'mac_address'), 'varchar(17)', 'MacAddress');
  Same(Col('t_txt', 'remember_token'), 'varchar(100) null', 'RememberToken');
  Same(Col('t_txt', 'u'), 'blob', 'Text.Charset(binary)');
  Same(Col('t_txt', 'v'), 'varchar(7)', 'RawColumn');
  Same(Col('t_txt', 'w'), 'geometry', 'Geometry');
  Same(Col('t_txt', 'x'), 'point', 'Geometry(point)');
  Same(InfoOf('srs_id', 't_txt', 'x'), '4326', 'Geometry with SRID');
  Same(Col('t_txt', 'y'), 'polygon', 'Geography(polygon)');
end;

procedure TestDates;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('t_data');
  Table.Date('a');
  Table.DateTime('b');
  Table.DateTime('c', 3);
  Table.DateTimeTz('d');
  Table.Time('e');
  Table.Time('f', 6);
  Table.TimeTz('g');
  Table.Timestamp('h');
  Table.Timestamp('i', 6);
  Table.TimestampTz('j');
  Table.Year('k');
  Table.Timestamps;
  Table.SoftDeletes;
  Table.SoftDeletesTz('removed_at', 3);
  Same(Col('t_data', 'a'), 'date', 'Date');
  Same(Col('t_data', 'b'), 'datetime', 'DateTime');
  Same(Col('t_data', 'c'), 'datetime(3)', 'DateTime(3)');
  Same(Col('t_data', 'd'), 'datetime', 'DateTimeTz');
  Same(Col('t_data', 'e'), 'time', 'Time');
  Same(Col('t_data', 'f'), 'time(6)', 'Time(6)');
  Same(Col('t_data', 'g'), 'time', 'TimeTz');
  Same(Col('t_data', 'h'), 'timestamp', 'Timestamp');
  Same(Col('t_data', 'i'), 'timestamp(6)', 'Timestamp(6)');
  Same(Col('t_data', 'j'), 'timestamp', 'TimestampTz');
  Same(Col('t_data', 'k'), 'year', 'Year');
  Same(Col('t_data', 'created_at') + ',' + Col('t_data', 'updated_at'), 'timestamp null,timestamp null', 'Timestamps');
  Same(Col('t_data', 'deleted_at'), 'timestamp null', 'SoftDeletes');
  Same(Col('t_data', 'removed_at'), 'timestamp(3) null', 'SoftDeletesTz(3)');
  Table := Schema.Create('t_data2');
  Table.TimestampsTz(6);
  Table := Schema.Create('t_data3');
  Table.NullableTimestamps;
  Same(Col('t_data2', 'updated_at'), 'timestamp(6) null', 'TimestampsTz(6)');
  Same(Col('t_data3', 'created_at'), 'timestamp null', 'NullableTimestamps');
end;

procedure TestMorphs;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('t_morph');
  Table.Morphs('a');
  Table.NullableMorphs('b', 'my_index');
  Table.UuidMorphs('c');
  Table.NullableUuidMorphs('d');
  Table.UlidMorphs('e');
  Table.NullableUlidMorphs('f');
  Table.NumericMorphs('g');
  Table.NullableNumericMorphs('h');
  Same(Col('t_morph', 'a_type') + ',' + Col('t_morph', 'a_id'), 'varchar(255),bigint unsigned', 'Morphs');
  Same(Idx('t_morph', 't_morph_a_type_a_id_index'), 'btree a_type a_id', 'Morphs: index');
  Same(Col('t_morph', 'b_type') + ',' + Col('t_morph', 'b_id'), 'varchar(255) null,bigint unsigned null', 'NullableMorphs');
  Same(Idx('t_morph', 'my_index'), 'btree b_type b_id', 'NullableMorphs: named index');
  Same(Col('t_morph', 'c_id') + ',' + Col('t_morph', 'd_id'), 'char(36),char(36) null', 'UuidMorphs and NullableUuidMorphs');
  Same(Col('t_morph', 'e_id') + ',' + Col('t_morph', 'f_id'), 'char(26),char(26) null', 'UlidMorphs and NullableUlidMorphs');
  Same(Col('t_morph', 'g_id') + ',' + Col('t_morph', 'h_id'), 'bigint unsigned,bigint unsigned null', 'NumericMorphs');
end;

procedure TestModifiers;
var
  Table: TBlueprint;
  Items: TStringArray;
begin
  Table := Schema.Create('m1');
  Table.Integer('cod').Unsigned.AutoIncrement.From(500);
  Table.Str('name').Default('d''Avila \o/').Comment('name of the "customer"');
  Table.Str('null').Nullable;
  Table.Str('not_null').Nullable(False);
  Table.Integer('num').Default(0);
  Table.Boolean('active').Default(True);
  Table.Decimal('fee', 8, 3).Default(1.5);
  Table.Str('empty').Default('');
  Table.Str('default_null').Nullable.Default(DbNull);
  Table.Json('list').Default(Raw('(JSON_ARRAY())'));
  Table.Json('obj').Default('{"a":1}');
  Table.Text('text').Default('hi');
  Table.Timestamp('created').UseCurrent;
  Table.Timestamp('changed', 3).UseCurrent.UseCurrentOnUpdate;
  Table.Date('day').UseCurrent;
  Table.Year('year').UseCurrent;
  Table.Integer('doubled').StoredAs('num * 2');
  Table.Integer('triple').VirtualAs('num * 3');
  Table.Integer('hidden').Default(7).Invisible;
  Table.Str('latin', 10).Charset('latin1').Collation('latin1_general_ci');
  Table.Enum('state', ['a', 'b']).Default('b');
  Same(Col('m1', 'cod'), 'int unsigned auto', 'AutoIncrement and Unsigned');
  Same(Col('m1', 'name'), 'varchar(255) default d''Avila \o/ "name of the "customer""', 'Default with quotes and backslash, Comment');
  Same(Col('m1', 'null') + ',' + Col('m1', 'not_null'), 'varchar(255) null,varchar(255)', 'Nullable');
  Same(Col('m1', 'num') + ',' + Col('m1', 'active') + ',' + Col('m1', 'fee'),
    'int default 0,tinyint(1) default 1,decimal(8,3) default 1.500', 'Numeric default');
  Same(Col('m1', 'empty'), 'varchar(255) default ', 'Empty default');
  Same(Col('m1', 'default_null'), 'varchar(255) null', 'Default(DbNull)');
  Check(Pos('json_array()', Col('m1', 'list')) > 0, 'Default(Raw)');
  Same(Col('m1', 'created'), 'timestamp default CURRENT_TIMESTAMP', 'UseCurrent');
  Same(InfoOf('extra', 'm1', 'changed'), 'DEFAULT_GENERATED on update CURRENT_TIMESTAMP(3)', 'UseCurrentOnUpdate');
  Check(Pos('stored', Col('m1', 'doubled')) > 0, 'StoredAs');
  Check(Pos('virtual', Col('m1', 'triple')) > 0, 'VirtualAs');
  Same(Col('m1', 'hidden'), 'int default 7 invisible', 'Invisible');
  Same(InfoOf('collation_name', 'm1', 'latin'), 'latin1_general_ci', 'Charset and Collation');
  Schema.Db.Execute('INSERT INTO m1 (`null`, not_null, num, latin) VALUES (NULL, ''x'', 4, ''y'')');
  Same(Sql('SELECT CONCAT_WS(''|'', cod, name, doubled, triple, hidden, list, JSON_EXTRACT(obj, ''$.a''), text, state,' +
    ' day = CURDATE(), year = YEAR(CURDATE())) FROM m1'), '500|d''Avila \o/|8|12|7|[]|1|hi|b|1|1', 'From and default values in practice');

  Table := Schema.Table('m1');
  Table.Str('second', 10).After('cod');
  Table.Str('first', 10).First;
  Items := Schema.GetColumnListing('m1');
  Same(Items[0] + ',' + Items[1] + ',' + Items[2], 'first,cod,second', 'First and After');

  Table := Schema.Table('m1');
  Table.Str('name', 50).Nullable.Change;
  Table.BigInteger('num').Default(3).Comment('n').Change;
  Same(Col('m1', 'name'), 'varchar(50) null', 'Change: an attribute you do not repeat is lost');
  Same(Col('m1', 'num'), 'bigint default 3 "n"', 'Change keeps what you repeat');

  Table := Schema.Table('m1');
  Table.Str('extra', 10).Nullable.Instant;
  Table.Str('extra2', 10).Nullable.Instant.Lock('default');
  Same(Col('m1', 'extra') + ',' + Col('m1', 'extra2'), 'varchar(10) null,varchar(10) null', 'Instant and Lock');

  Table := Schema.Create('m2');
  Table.Id;
  Table.Engine('MyISAM');
  Table.Charset('latin1');
  Table.Collation('latin1_bin');
  Table.Comment('table ''old''');
  Same(TableInfoOf('CONCAT_WS(''|'', engine, table_collation, table_comment)', 'm2'), 'MyISAM|latin1_bin|table ''old''',
    'Table Engine, Charset, Collation and Comment');
  Table := Schema.Table('m2');
  Table.Comment('fresh');
  Table.Engine('InnoDB');
  Same(TableInfoOf('CONCAT_WS(''|'', engine, table_comment)', 'm2'), 'InnoDB|fresh', 'Options on an existing table');

  BeginScope;
  Schema.Db.Reserve;
  Table := Schema.Create('m_temp');
  Table.Temporary;
  Table.Integer('x');
  Schema.Db.Execute('INSERT INTO m_temp VALUES (1)');
  Check((Sql('SELECT COUNT(*) FROM m_temp') = '1') and not Schema.HasTable('m_temp'), 'Temporary');
  Schema.Statement('DROP TEMPORARY TABLE m_temp');
  Schema.Flush;
  EndScope;
end;

procedure TestIndexes;
var
  Table: TBlueprint;
  Long: string;
  IndexInfos: TIndexInfos;
begin
  Table := Schema.Create('i1');
  Table.Id;
  Table.Str('a', 50).Unique;
  Table.Str('b', 50).Index;
  Table.Str('c', 50).Index('index_c');
  Table.Text('d').FullText;
  Table.Geometry('e', 'point', 4326).SpatialIndex;
  Table.Str('f', 50);
  Table.Str('g', 50);
  Table.Text('h');
  Table.Unique(['f', 'g']);
  Table.Index(['g', 'f'], 'comp').Algorithm('btree');
  Table.FullText(['d', 'h'], 'ft');
  Same(Idx('i1', 'i1_a_unique'), 'btree unique a', 'Unique on the column');
  Same(Idx('i1', 'i1_b_index'), 'btree b', 'Index on the column');
  Same(Idx('i1', 'index_c'), 'btree c', 'Named index');
  Same(Idx('i1', 'i1_d_fulltext'), 'fulltext d', 'FullText on the column');
  Same(Idx('i1', 'i1_e_spatialindex'), 'spatial e', 'SpatialIndex');
  Same(Idx('i1', 'i1_f_g_unique'), 'btree unique f g', 'Composite unique');
  Same(Idx('i1', 'comp'), 'btree g f', 'Named composite index');
  Same(Idx('i1', 'ft'), 'fulltext d h', 'Composite fulltext');
  Check(Schema.HasIndex('i1', 'comp') and Schema.HasIndex('i1', ['f', 'g'], 'unique') and
    not Schema.HasIndex('i1', ['b'], 'unique') and Schema.HasIndex('i1', ['id'], 'primary') and
    Schema.HasIndex('i1', ['d'], 'fulltext') and not Schema.HasIndex('i1', 'x'), 'HasIndex');

  Table := Schema.Table('i1');
  Table.RenameIndex('comp', 'composite');
  Table.DropUnique(['a']);
  Table.DropIndex(['b']);
  Table.DropIndex('index_c');
  Table.DropFullText(['d']);
  Table.DropSpatialIndex(['e']);
  Table.Unique('b');
  Same(Idx('i1', 'composite') + '|' + Idx('i1', 'comp'), 'btree g f|does not exist', 'RenameIndex');
  Check(not Schema.HasIndex('i1', ['a']) and not Schema.HasIndex('i1', 'i1_b_index') and not Schema.HasIndex('i1', ['c']) and
    not Schema.HasIndex('i1', ['d']) and not Schema.HasIndex('i1', ['e']), 'DropUnique, DropIndex, DropFullText, DropSpatialIndex');
  Same(Idx('i1', 'i1_b_unique'), 'btree unique b', 'Unique on an existing table');
  Table := Schema.Table('i1');
  Table.Str('b', 60).Unique(False).Index.Change;
  Same(Idx('i1', 'i1_b_unique') + '|' + Idx('i1', 'i1_b_index'), 'does not exist|btree b', 'Unique(False).Change drops the index');

  Table := Schema.Create('i2');
  Table.Integer('a');
  Table.Integer('b');
  Table.Primary(['a', 'b']);
  Same(Idx('i2', 'PRIMARY'), 'btree primary a b', 'Composite primary');
  Table := Schema.Table('i2');
  Table.DropPrimary;
  Table.Integer('a').Primary.Change;
  Same(Idx('i2', 'PRIMARY'), 'btree primary a', 'DropPrimary and a new Primary');
  Table := Schema.Create('i3');
  Table.Uuid('id').Primary;
  Table.Id('seq').Index;
  Same(FlushError, 'i3: two primary keys; use Primary([''a'', ''b''])', 'Two primary keys: clear error');
  Table := Schema.Create('i3');
  Table.Uuid('id');
  Table.Primary('id');
  Table.BigInteger('seq').AutoIncrement.Unique;
  Same(Idx('i3', 'PRIMARY') + '|' + Col('i3', 'seq'), 'btree primary id|bigint auto', 'Explicit Primary with auto-increment on another column');
  Table := Schema.Create('i4');
  Table.Integer('x');
  Table := Schema.Table('i4');
  Table.Id.First;
  Same(Col('i4', 'id') + '|' + Idx('i4', 'PRIMARY'), 'bigint unsigned auto|btree primary id', 'Id on an existing table');

  Long := 'column_with_a_really_long_name_that_goes_well_past_the_limit';
  Table := Schema.Create('i5');
  Table.Integer(Long + '1');
  Table.Integer(Long + '2');
  Table.Index([Long + '1', Long + '2']);
  Table.Index([Long + '2', Long + '1']);
  IndexInfos := Schema.GetIndexes('i5');
  Check((Length(IndexInfos) = 2) and (Length(IndexInfos[0].Name) <= 64) and (IndexInfos[0].Name <> IndexInfos[1].Name), 'Long index name is shortened without collisions');
  Table := Schema.Table('i5');
  Table.DropIndex([Long + '1', Long + '2']);
  Check(Length(Schema.GetIndexes('i5')) = 1, 'DropIndex finds the shortened name');
end;

procedure TestForeign;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('customers');
  Table.Id;
  Table := Schema.Create('categories');
  Table.Uuid('id').Primary;
  Table := Schema.Create('f1');
  Table.Id;
  Table.ForeignId('customer_id').Constrained;
  Table.ForeignId('owner_id').Nullable.Constrained('customers').NullOnDelete.CascadeOnUpdate;
  Table.ForeignId('c3').Constrained('customers', 'id', 'my_fk').CascadeOnDelete.RestrictOnUpdate;
  Table.ForeignUuid('category_id').Constrained.RestrictOnDelete.NoActionOnUpdate;
  Table.ForeignIdFor(TCustomer, 'other_id').Constrained.NoActionOnDelete;
  Table.UnsignedBigInteger('c4');
  Table.Foreign('c4').References('id').On('customers').OnDelete('cascade').OnUpdate('cascade');
  Table.ForeignUlid('loose');
  Table.ForeignId('no_key');
  Same(Fk('f1', 'f1_customer_id_foreign'), 'customer_id>customers.id no action/no action', 'ForeignId.Constrained');
  Same(Fk('f1', 'f1_owner_id_foreign'), 'owner_id>customers.id set null/cascade', 'NullOnDelete.CascadeOnUpdate');
  Same(Fk('f1', 'my_fk'), 'c3>customers.id cascade/restrict', 'Named Constrained');
  Same(Fk('f1', 'f1_category_id_foreign'), 'category_id>categories.id restrict/no action', 'ForeignUuid.Constrained');
  Same(Fk('f1', 'f1_other_id_foreign'), 'other_id>customers.id no action/no action', 'ForeignIdFor');
  Same(Fk('f1', 'f1_c4_foreign'), 'c4>customers.id cascade/cascade', 'Foreign.References.On');
  Same(Col('f1', 'loose') + ',' + Col('f1', 'no_key'), 'char(26),bigint unsigned', 'ForeignUlid, and ForeignId without Constrained');
  Check(Length(Schema.GetForeignKeys('f1')) = 6, 'ForeignId alone does not create a key');

  Table := Schema.Create('f_auto');
  Table.Id;
  Table.ForeignId('parent_id').Nullable.Constrained('f_auto').CascadeOnDelete;
  Same(Fk('f_auto', 'f_auto_parent_id_foreign'), 'parent_id>f_auto.id cascade/no action', 'Key to the same table');

  Table := Schema.Create('f2p');
  Table.Integer('a');
  Table.Integer('b');
  Table.Primary(['a', 'b']);
  Table := Schema.Create('f2');
  Table.Integer('x');
  Table.Integer('y');
  Table.Foreign(['x', 'y'], 'fk2').References(['a', 'b']).On('f2p');
  Same(Fk('f2', 'fk2'), 'x>f2p.a y>f2p.b no action/no action', 'Composite key');

  Table := Schema.Table('f1');
  Table.DropConstrainedForeignId('owner_id');
  Table.DropForeign('my_fk');
  Table.DropForeign(['c4']);
  Check((Length(Schema.GetForeignKeys('f1')) = 3) and not Schema.HasColumn('f1', 'owner_id') and Schema.HasColumn('f1', 'c4'),
    'DropConstrainedForeignId and DropForeign (name and columns)');

  Table := Schema.Create('f3');
  Table.ForeignId('customer_id').Constrained.NullOnDelete;
  Same(FlushError, 'f3.customer_id: SET NULL requires Nullable on the column', 'NullOnDelete without Nullable: clear error');
  Table := Schema.Create('f3');
  Table.Integer('x');
  Table.Foreign('x').References('id');
  Same(FlushError, 'f3: foreign key f3_x_foreign without References(...).On(...)', 'Foreign without On: clear error');
  Table := Schema.Create('f3');
  Table.Id;
  Table.ForeignId('nothing_id').Constrained('missing');
  Check((Pos('SQL: CREATE TABLE', FlushError) > 0) and not Schema.HasTable('f3'),
    'A new table is atomic: a wrong key leaves nothing behind');
end;

procedure TestAlter;
var
  Table: TBlueprint;
  Items: TStringArray;
begin
  Table := Schema.Create('a1');
  Table.Id;
  Table.Str('old', 20);
  Table.Str('b', 20).Index;
  Table.Str('c', 20);
  Table.RememberToken;
  Table.Timestamps;
  Table.SoftDeletes;
  Table.Morphs('target');
  Schema.Db.Execute('INSERT INTO a1 (old, b, c, target_type, target_id) VALUES (''x'', ''y'', ''z'', ''t'', 1)');

  BeginPretend;
  Table := Schema.Table('a1');
  Table.Str('n1').Nullable;
  Table.Integer('n2').Default(1).Index;
  Table.DropColumn('c');
  Table.DropIndex(['b']);
  Schema.Flush;
  Items := EndPretend;
  Check(Length(Items) = 1, 'Independent changes: a single ALTER TABLE');

  BeginPretend;
  Table := Schema.Table('a1');
  Table.RenameColumn('old', 'fresh');
  Table.Str('old').Nullable;
  Table.DropColumn('b');
  Table.Integer('b').Default(0);
  Schema.Flush;
  Items := EndPretend;
  Check(Length(Items) = 3, 'Dependent changes: separate');

  Table := Schema.Table('a1');
  Table.RenameColumn('old', 'fresh');
  Table.Str('old', 30).Nullable;
  Table.DropColumn('b');
  Table.Integer('b').Default(9).Index;
  Table.DropColumn(['c', 'target_id']);
  Schema.Flush;
  Same(Sql('SELECT CONCAT_WS(''|'', fresh, COALESCE(old, ''null''), b) FROM a1'), 'x|null|9',
    'RenameColumn keeps the data; a swapped column starts fresh');
  Same(Idx('a1', 'a1_b_index'), 'btree b', 'Index on the recreated column');
  Check(not Schema.HasColumn('a1', 'c') and Schema.HasColumns('a1', ['fresh', 'old']) and
    not Schema.HasColumns('a1', ['fresh', 'x']), 'DropColumn with several, HasColumn and HasColumns');
  Table := Schema.Table('a1');
  Table.DropTimestamps;
  Table.DropSoftDeletes;
  Table.DropRememberToken;
  Same(Joined(Schema.GetColumnListing('a1')), 'id,fresh,target_type,old,b', 'DropTimestamps, DropSoftDeletes, DropRememberToken');
  Table := Schema.Create('a2');
  Table.Id;
  Table.Morphs('target');
  Table := Schema.Table('a2');
  Table.DropMorphs('target');
  Same(Joined(Schema.GetColumnListing('a2')), 'id', 'DropMorphs');

  Schema.Rename('a2', 'a3');
  Check(Schema.HasTable('a3') and not Schema.HasTable('a2'), 'Rename');
  Schema.DropColumns('a1', ['b', 'old']);
  Check(not Schema.HasColumn('a1', 'b'), 'Schema.DropColumns');
  Schema.Drop('a3');
  Schema.DropIfExists('never_existed');
  Check(not Schema.HasTable('a3'), 'Drop and DropIfExists');
  Schema.Drop('never_existed');
  Check(FlushError <> '', 'Dropping a missing table fails');

  Table := Schema.Table('a1');
  Table.Str('after').Nullable;
  Schema.Db.Execute('UPDATE a1 SET after = ''ok''');
  Same(Sql('SELECT after FROM a1'), 'ok', 'A requested change runs before the next query');
  try
    Table.Str('late');
    Check(False, 'Using a table already saved raises an error');
  except
    on E: EDb do Check(Pos('Schema.Table(''a1'')', E.Message) > 0, 'Using a table already saved raises an error');
  end;
  try
    Schema.Create('x; drop table a1');
    Check(False, 'Invalid name is rejected');
  except
    on E: EDb do Check(True, 'Invalid name is rejected');
  end;
  Table := Schema.Create('a4');
  Table.DropColumn('x');
  Same(FlushError, 'a4: drop and rename only work in Schema.Table', 'Drop in Schema.Create: clear error');
  Table := Schema.Create('a4');
  Table.Id;
  Table.Build;
  Check(Schema.HasTable('a4'), 'Build');
end;

type
  TOrphan = class
    procedure Insert;
  end;

procedure TOrphan.Insert;
begin
  Schema.Db.Execute('INSERT INTO f_auto (parent_id) VALUES (999)');
end;

procedure TestSchemaApi;
var
  Table: TBlueprint;
  Connection: TSchema;
  Orphan: TOrphan;
begin
  Schema.DefaultStringLength(120);
  Schema.DefaultMorphKeyType('ulid');
  Table := Schema.Create('s1');
  Table.Str('a');
  Table.Morphs('m');
  Schema.DefaultStringLength(255);
  Schema.DefaultMorphKeyType('int');
  Same(Col('s1', 'a') + ',' + Col('s1', 'm_id'), 'varchar(120),char(26)', 'DefaultStringLength and DefaultMorphKeyType');
  Same(Schema.GetColumnType('s1', 'a') + Schema.GetColumnType('s1', 'zz'), 'varchar', 'GetColumnType');
  Schema.Statement('CREATE VIEW v1 AS SELECT a FROM s1');
  Check(Schema.HasView('v1') and not Schema.HasTable('v1') and (Length(Schema.GetViews) = 1), 'Statement, HasView, GetViews');

  Schema.DisableForeignKeyConstraints;
  Check(Pos('only affects the current connection', FlushError) > 0, 'Disabling keys outside a reserved connection is rejected');
  Orphan := TOrphan.Create;
  BeginScope;
  Schema.Db.Reserve;
  Schema.WithoutForeignKeyConstraints(Orphan.Insert);
  Check(Sql('SELECT COUNT(*) FROM f_auto') = '1', 'WithoutForeignKeyConstraints');
  try
    Orphan.Insert;
    Check(False, 'The keys are enforced again');
  except
    on E: EDbForeignKey do Check(True, 'The keys are enforced again');
  end;
  EndScope;
  Orphan.Free;

  Connection := Schema.Connection('second');
  Connection.DropAllTables;
  Table := Connection.Create('la');
  Table.Id;
  Check(Connection.HasTable('la') and not Schema.HasTable('la'), 'Connection');
  Connection.DropAllTables;
  try
    Schema.Connection('there_is_no');
    Check(False, 'Unknown connection');
  except
    on E: Exception do Check(True, 'Unknown connection');
  end;

  Schema.DropAllViews;
  Schema.DropAllTables;
  Check((Length(Schema.GetTables) = 0) and (Length(Schema.GetViews) = 0), 'DropAllTables (with keys between them) and DropAllViews');
end;

{ ---------- migrations ---------- }

type
  TCreatePeople = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;
  TCreateContacts = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;
  { data in the middle of the schema }
  TAddNickname = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;
  TSkipped = class(TMigration)
  public
    procedure Up; override;
    function ShouldRun: Boolean; override;
  end;
  TBroken = class(TMigration)
  public
    procedure Up; override;
    function ShouldRun: Boolean; override;
  end;
  TData = class(TMigration)
  public
    procedure Up; override;
    function ShouldRun: Boolean; override;
  end;
  TOutside = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
    function Connection: string; override;
  end;

var
  RunBroken, RunData, Slow: Boolean;
  Events: string;

procedure TCreatePeople.Up;
var
  Table: TBlueprint;
begin
  if Slow then Sleep(700);
  if SlowSql then Db.Execute('DO SLEEP(2)');
  Table := Schema.Create('people');
  Table.Id;
  Table.Str('name', 100).Index;
  Table.Str('email').Unique;
  Table.Money('limit').Default(0);
  Table.Timestamps;
end;

procedure TCreatePeople.Down;
begin
  Schema.DropIfExists('people');
end;

procedure TCreateContacts.Up;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('contacts');
  Table.Id;
  Table.ForeignId('person_id').Constrained('people').CascadeOnDelete;
  Table.Enum('kind', ['phone', 'email']).Default('phone');
end;

procedure TCreateContacts.Down;
begin
  Schema.DropIfExists('contacts');
end;

procedure TAddNickname.Up;
var
  Table: TBlueprint;
begin
  Table := Schema.Table('people');
  Table.Str('nickname').Nullable.After('name');
  Db.Execute('INSERT INTO people (name, nickname, email) VALUES (?, ?, ?)', ['Anna', 'Nest', 'anna@example.com']);
  Table := Schema.Table('people');
  Table.Str('nickname').Change;
end;

procedure TAddNickname.Down;
var
  Table: TBlueprint;
begin
  Db.Execute('DELETE FROM people WHERE email = ''anna@example.com''');
  Table := Schema.Table('people');
  Table.DropColumn('nickname');
end;

procedure TSkipped.Up;
begin
  Schema.Statement('CREATE TABLE never (id int)');
end;

function TSkipped.ShouldRun: Boolean;
begin
  Result := False;
end;

function TBroken.ShouldRun: Boolean;
begin
  Result := RunBroken;
end;

procedure TBroken.Up;
var
  Table: TBlueprint;
begin
  Schema.DisableForeignKeyConstraints;
  Table := Schema.Create('halfway');
  Table.Id;
  Table := Schema.Table('does_not_exist');
  Table.Integer('x');
  Table := Schema.Create('never_arrives');
  Table.Id;
end;

function TData.ShouldRun: Boolean;
begin
  Result := RunData;
end;

procedure TData.Up;
begin
  Db.Execute('INSERT INTO people (name, nickname, email) VALUES (''B'', ''b'', ''b@example.com'')');
  raise Exception.Create('on purpose');
end;

procedure TOutside.Up;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('outside');
  Table.Id;
  Db.Execute('INSERT INTO outside VALUES (3)');
end;

procedure TOutside.Down;
begin
  Schema.Drop('outside');
end;

function TOutside.Connection: string;
begin
  Result := 'second';
end;

procedure OnEvent(const Event: TMigrationEvent);
const
  Marks: array[TMigrationEventKind] of string = ('[', ']', '(', ')', 'X', 'S', '0', 'L', 'D', 'P', 'R');
begin
  EnterCriticalSection(OutLock);
  Events := Events + Marks[Event.Kind];
  LeaveCriticalSection(OutLock);
end;

function Resolve(const Name: string): TDatabase;
begin
  if Name = 'rushed' then Exit(Hasty);
  if Name <> 'second' then raise EDb.Create(0, '', 'unknown connection: ' + Name);
  Result := Second;
end;

var
  Environment: string = 'local';
  Answer: Boolean;
  Asked: Integer;

function GetEnvironment: string;
begin
  Result := Environment;
end;

function Ask(const Question: string): Boolean;
begin
  Inc(Asked);
  Result := Answer;
end;

{ 000001:1 = migration 1 in batch 1 }
function Batches: string;
begin
  Result := '';
  if Schema.HasTable('migrations') then
    Result := Sql('SELECT GROUP_CONCAT(CONCAT(SUBSTRING(migration, 12, 6), '':'', batch) ORDER BY id) FROM migrations');
end;

const
  OneBatch = '000001:1,000002:1,000003:1,000005:1';

procedure TestMigrator;
var
  Before: string;
begin
  Check((Cmd('migrate:status', []) = 1) and Said('Migrations table not found'), 'migrate:status without a table: code 1');
  Check((Cmd('migrate', ['--pretend']) = 0) and Said('CREATE TABLE `people`') and Said('ALTER TABLE `people` ADD COLUMN') and
    Said('VALUES (''Anna'', ''Nest''') and Said('⇂') and Said('SKIPPED') and not Said('TABLE never'), 'migrate --pretend shows the SQL, data statements included');
  Check(Length(Schema.GetTables) = 0, 'migrate --pretend does not touch the database');

  Events := '';
  Check(Cmd('migrate', []) = 0, 'migrate: code 0');
  Check(Said('2026_01_01_000001_create_people_table ..') and Said('ms DONE') and Said('ms SKIPPED') and Said('INFO'),
    'migrate: output in the expected format');
  Same(Batches, OneBatch, 'migrate: ordered by name, one batch, ShouldRun=False is left out');
  Same(Events, '[()()()S()SS]', 'Events');
  Same(Sql('SELECT nickname FROM people') + ' ' + Col('people', 'nickname'), 'Nest varchar(255)', 'Data and schema interleaved');
  Check(Schema.Connection('second').HasTable('outside') and not Schema.HasTable('outside'), 'Migration with Connection');
  Check((Cmd('migrate:status', []) = 0) and Said('[1] Ran') and Said('Skipped'), 'migrate:status');
  Check((Cmd('migrate:status', ['--pending=3']) = 0) and Said('No pending migrations'), 'migrate:status --pending with none pending: code 0');

  Before := Snapshot;
  Check((Cmd('migrate:rollback', []) = 0) and (Batches = '') and (Length(Schema.GetTables) = 1), 'migrate:rollback undoes the whole batch');
  Check(not Schema.Connection('second').HasTable('outside'), 'migrate:rollback on the other connection');
  Check((Cmd('migrate:rollback', []) = 0) and Said('Nothing to roll back'), 'migrate:rollback with nothing to do');
  Check((Cmd('migrate:status', ['--pending=3']) = 3) and Said('Pending') and not Said('Skipped'),
    'migrate:status --pending=3 with pending ones: code 3');

  Check(Cmd('migrate', ['--step']) = 0, 'migrate --step: code 0');
  Same(Batches, '000001:1,000002:2,000003:3,000005:5', 'migrate --step: one batch per migration');
  Same(Snapshot, Before, 'Round trip: the same schema');
  Check((Cmd('migrate:rollback', ['--step=2']) = 0) and (Batches = '000001:1,000002:2'), 'migrate:rollback --step=2');
  Check((Cmd('migrate:rollback', ['--batch=2', '--pretend']) = 0) and Said('DROP TABLE') and Schema.HasTable('contacts'),
    'migrate:rollback --pretend');
  Check((Cmd('migrate:rollback', ['--batch=2']) = 0) and (Batches = '000001:1'), 'migrate:rollback --batch=2');
  Check(Cmd('migrate:rollback', ['--step=0']) = 1, 'migrate:rollback --step=0: code 1');
  Check(Cmd('migrate:rollback', ['--step=abc']) = 1, 'migrate:rollback --step=abc: code 1');
  Check((Cmd('migrate', []) = 0) and (Cmd('migrate:reset', []) = 0) and (Batches = ''), 'migrate:reset');
  Check((Cmd('migrate', ['--step']) = 0) and (Cmd('migrate:refresh', ['--step=2']) = 0), 'migrate:refresh --step=2: code 0');
  Same(Batches, '000001:1,000002:2,000003:3,000005:3', 'migrate:refresh --step=2');
  Check((Cmd('migrate:refresh', []) = 0) and (Batches = OneBatch), 'migrate:refresh');
  Schema.Db.Execute('INSERT INTO migrations (migration, batch) VALUES (''2020_vanished'', 2)');
  Check((Cmd('migrate:rollback', []) = 0) and Said('Migration not found'), 'Migration missing from the program: warns and moves on');
  Schema.Db.Execute('DELETE FROM migrations WHERE batch = 2');
end;

procedure TestFailures;
var
  Tx: TTransaction;
begin
  RunBroken := True;
  Events := '';
  Check((Cmd('migrate', []) = 1) and Said('FAIL') and Said('does_not_exist'), 'Failure midway: code 1 and FAIL');
  Check(Said('2 schema command(s) of this migration already ran'), 'Failure midway: warns about what was left');
  Same(Events, '[S(X', 'Failure midway: events');
  Check(Schema.HasTable('halfway') and not Schema.HasTable('never_arrives'), 'Failure midway: stops at the failing statement');
  Same(Batches, OneBatch, 'Failure midway: not recorded');
  Same(Sql('SELECT @@foreign_key_checks'), '1', 'Failure midway: foreign keys turned back on');
  Check((Cmd('migrate', ['--graceful']) = 0) and Said('halfway'), 'migrate --graceful: code 0');
  RunBroken := False;
  Schema.Drop('halfway');
  Check(Cmd('migrate', []) = 0, 'The lock was released after the failure');

  { one transaction per migration, where the database allows it: data only here, which MySQL can roll back }
  RunData := True;
  Schema.Db.Dialect.SchemaTransactions := True;
  Check((Cmd('migrate', []) = 1) and (Sql('SELECT COUNT(*) FROM people') = '1'), 'WithinTransaction rolls back the failed migration');
  Schema.Db.Dialect.SchemaTransactions := False;
  RunData := False;

  Environment := 'production';
  Answer := False;
  Asked := 0;
  Check((Cmd('migrate:rollback', []) = 1) and (Asked = 1) and Said('Command canceled') and (Batches <> ''),
    'Production: asks, and no = code 1');
  Check((Cmd('migrate:fresh', ['--no-interaction']) = 1) and (Asked = 1), 'Production with --no-interaction: code 1 without asking');
  Answer := True;
  Check((Cmd('migrate:rollback', []) = 0) and (Batches = ''), 'Production: yes runs it');
  Asked := 0;
  Check((Cmd('migrate', ['--force']) = 0) and (Asked = 0), 'Production: --force does not ask');
  Environment := 'local';

  Schema.Statement('CREATE TABLE intruder (id int)');
  Events := '';
  Schema.Connection('second').DropAllTables;
  Check((Cmd('migrate:fresh', []) = 0) and not Schema.HasTable('intruder') and Schema.HasTable('people') and
    Said('Dropping all tables'), 'migrate:fresh');
  Check(Pos('R', Events) > 0, 'migrate:fresh: DatabaseRefreshed event');
  Check(Cmd('migrate:install', []) = 0, 'migrate:install with the table already created');
  Check((Cmd('migrate', ['--xyz']) = 1) and Said('does not exist'), 'Unknown option: code 1');
  Check(Cmd('migrate:madeUp', []) = 1, 'Unknown command: code 1');

  BeginScope;
  Schema.Db.Reserve;
  Check(not Schema.Db.InTransaction and Schema.Db.Reserved, 'Reserve is not a transaction');
  Tx := Schema.Db.BeginTransaction;
  Schema.Db.Execute('DELETE FROM people');
  Tx.Rollback;
  Check(Sql('SELECT COUNT(*) FROM people') = '1', 'BeginTransaction inside Reserve rolls back');
  EndScope;
  Check(not Schema.Db.Reserved, 'Reserve releases the connection at the end of the scope');
end;

type
  TMigrateThread = class(TThread)
  public
    Isolated: Boolean;
    Code: Integer;
    procedure Execute; override;
  end;

procedure TMigrateThread.Execute;
begin
  if Isolated then Code := RunDbCommand('migrate', ['--isolated']) else Code := RunDbCommand('migrate', []);
  ReleaseThreadScope;
end;

function CountOf(const Part, Text: string): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 1 to Length(Text) - Length(Part) + 1 do
    if Copy(Text, I, Length(Part)) = Part then Inc(Result);
end;

procedure TestConcurrent;
var
  Left, Right: TMigrateThread;
begin
  Schema.DropAllTables;
  Schema.Connection('second').DropAllTables;
  Slow := True;
  Out_ := '';
  Left := TMigrateThread.Create(True);
  Right := TMigrateThread.Create(True);
  Left.Start;
  Right.Start;
  Left.WaitFor;
  Right.WaitFor;
  Check((Left.Code = 0) and (Right.Code = 0), 'Two concurrent migrations: both exit with 0');
  Check((CountOf('create_people_table', Out_) = 1) and (Batches = OneBatch),
    'Two concurrent migrations: only one runs');
  Left.Free;
  Right.Free;
  Schema.DropAllTables;
  Schema.Connection('second').DropAllTables;
  Out_ := '';
  Left := TMigrateThread.Create(True);
  Right := TMigrateThread.Create(True);
  Right.Isolated := True;
  Left.Start;
  Sleep(250);
  Right.Start;
  Right.WaitFor;
  Check((Right.Code = 0) and Said('is already running'), 'migrate --isolated: exits right away with 0');
  Left.WaitFor;
  Left.Free;
  Right.Free;
  Slow := False;
end;

procedure TestDump;
var
  Before, FileName, Text: string;
  Items: TStringArray;
  Table: TBlueprint;
  Lines: TStringList;
  Triggers: Boolean;
begin
  Table := Schema.Create('extra');
  Table.Id;
  Table.Str('invoice').Default('a;b -- c').Comment('with ; and ''quotes'' # and /* x */');
  Table.Integer('v').VirtualAs('CHAR_LENGTH(invoice) + 1');
  Table.Comment('line 1'#10'line 2; finish');
  Schema.Db.Execute('INSERT INTO extra (id, invoice) VALUES (50, ''x'')');
  Schema.Statement('CREATE VIEW z_base AS SELECT id, invoice FROM extra');
  Schema.Statement('CREATE VIEW a_depends AS SELECT id FROM z_base');
  Schema.Statement('CREATE PROCEDURE account() BEGIN DECLARE n INT; SELECT COUNT(*) INTO n FROM extra; SELECT n; END');
  Schema.Flush;
  Triggers := True;
  try
    Schema.Db.Execute('CREATE TRIGGER extra_before BEFORE INSERT ON extra FOR EACH ROW BEGIN' +
      ' SET NEW.invoice = UPPER(NEW.invoice); SET NEW.invoice = CONCAT(NEW.invoice, '';''); END');
  except
    { with binlog on, only with the privilege or log_bin_trust_function_creators }
    on E: EDb do
      if E.Code = 1419 then Triggers := False else raise;
  end;
  Before := Snapshot;
  FileName := GetTempDir + 'fw_schema_test/mysql-schema.sql';
  Events := '';
  Check((Cmd('schema:dump', ['--path=' + FileName]) = 0) and (Events = 'D'), 'schema:dump');
  Lines := TStringList.Create;
  try
    Lines.LoadFromFile(FileName);
    Text := Lines.Text;
  finally
    Lines.Free;
  end;
  Check((Pos('DEFINER=', Text) = 0) and (Pos('AUTO_INCREMENT=51', Text) = 0) and (Pos('create_contacts_table', Text) > 0),
    'schema:dump: no user or counter, with the migrations already run');

  Schema.DropAllViews;
  Schema.DropAllTables;
  Schema.Db.Execute('DROP PROCEDURE account');
  Events := '';
  Check((Cmd('migrate', ['--schema-path=' + FileName]) = 0) and Said('Loading the saved schema'), 'migrate loads the file first');
  Check(Pos('L', Events) = 1, 'SchemaLoaded event');
  Same(Snapshot, Before, 'Reload: the same structure');
  Same(Batches, OneBatch, 'Reload: migrations in the file do not run again');
  Schema.Db.Execute('INSERT INTO extra (invoice) VALUES (''q'')');
  if Triggers then Same(Sql('SELECT CONCAT(id, invoice) FROM extra'), '1Q;', 'Reload: trigger works')
  else WriteLn('SKIPPED Reload: trigger (the database user cannot create triggers)');
  Schema.Db.Execute('CALL account()');
  Same(Sql('SELECT @@foreign_key_checks'), '1', 'Reload: keys re-enabled');
  Check((Cmd('migrate', ['--schema-path=' + FileName]) = 0) and not Said('Loading'), 'With migrations already run, the file is not loaded');
  Check(Cmd('schema:dump', ['--path=' + FileName, '--without-migration-data']) = 0, 'schema:dump --without-migration-data');
  Schema.Db.Execute('DROP PROCEDURE account');
  Check((Cmd('migrate:fresh', ['--drop-views', '--schema-path=' + FileName, '--schema-only']) = 0) and Schema.HasTable('extra') and
    (Batches = ''), 'migrate:fresh --schema-only');
  Check((Cmd('migrate:fresh', ['--drop-views', '--schema-path=/no/exists.sql']) = 1) and Said('not found'),
    'missing --schema-path: code 1');
  Schema.Db.Execute('DROP PROCEDURE account');

  Items := SplitSql('-- c1'#10'SELECT 1; # x;'#10'/* a;b */ SELECT '';''''\'';''; /*!40101 SET x=1 */;'#10 +
    'DELIMITER ;;'#10'CREATE a; b ;;'#10'DELIMITER ;'#10'SELECT `a;b`, 5-3');
  Check((Length(Items) = 5) and (Items[0] = 'SELECT 1') and (Items[1] = 'SELECT '';''''\'';''') and (Items[2] = '/*!40101 SET x=1 */') and
    (Items[3] = 'CREATE a; b') and (Items[4] = 'SELECT `a;b`, 5-3'), 'SplitSql: quotes, comments and DELIMITER');
  DeleteFile(FileName);
  RemoveDir(ExtractFileDir(FileName));
end;

type
  TPruneMe = class
  end;

var
  BusyCount: Integer;

function DoPrune(Model: TClass; Chunk: Integer; Pretend: Boolean): Int64;
begin
  Result := Chunk;
end;

procedure DbBusy(const Connection: string; Connections: Integer);
begin
  Inc(BusyCount);
end;

procedure TestDbCommands;
var
  Json: TJson;
  Config: TDbConfig;
begin
  Schema.Connection('second').DropAllTables;
  Check(Cmd('migrate:fresh', []) = 0, 'migrate:fresh before the queries');
  Schema.Statement('CREATE VIEW z_base AS SELECT id FROM people');
  Check((Cmd('db:show', ['--counts', '--views']) = 0) and Said('MySQL') and Said('Open Connections') and Said('people') and
    Said('z_base'), 'db:show');
  Check(Cmd('db:show', ['--json', '--counts']) = 0, 'db:show --json');
  BeginScope;
  Json := ParseJson(Out_);
  Check((Json.Find('tables').Count = 3) and (Json.Find('platform').Find('database').AsString = Db.Config.Database), 'db:show --json is valid JSON');
  EndScope;
  Check((Cmd('db:table', ['contacts']) = 0) and Said('person_id references id on people') and Said('no action / cascade') and
    Said('autoincrement'), 'db:table');
  Check(Cmd('db:table', ['contacts', '--json']) = 0, 'db:table --json');
  BeginScope;
  Json := ParseJson(Out_);
  Check(Json.Find('foreign_keys').Count = 1, 'db:table --json is valid JSON');
  EndScope;
  Check((Cmd('db:table', ['nothing']) = 1) and Said('does not exist'), 'db:table on a missing table: code 1');
  OnDatabaseBusy := DbBusy;
  Check((Cmd('db:monitor', ['--max=1']) = 0) and Said('ALERT') and (BusyCount = 1), 'db:monitor --max');
  Check((Cmd('db:monitor', ['--databases=second', '--max', '100000']) = 0) and Said('second') and Said('OK') and (BusyCount = 1),
    'db:monitor --databases');
  Check((Cmd('model:prune', []) = 0) and Said('No model'), 'model:prune without models');
  RegisterPrunable(TPruneMe, DoPrune);
  Check((Cmd('model:prune', ['--chunk=50']) = 0) and Said('TPruneMe') and Said('50 record(s)'), 'model:prune');
  Check((Cmd('model:prune', ['--pretend', '--model=PruneMe']) = 0) and Said('1000 record(s) of [TPruneMe] would be'),
    'model:prune --pretend --model');
  Check((Cmd('model:prune', ['--except=TPruneMe']) = 0) and Said('No model'), 'model:prune --except');
  Check(Cmd('model:prune', ['--except=a', '--model=b']) = 1, 'model:prune --model with --except: code 1');

  { slow ALTER: the request timeout does not apply to migrations }
  Schema.DropAllTables;
  Schema.Connection('second').DropAllTables;
  SlowSql := True;
  Check((Cmd('migrate', ['--database=rushed']) = 0) and Schema.HasTable('people'), 'A statement slower than TimeoutMs does not break the migration');
  SlowSql := False;
  try
    Hasty.Execute('DO SLEEP(2)');
    Check(False, 'Outside the migration, the limit applies again');
  except
    on E: EDbLost do Check(True, 'Outside the migration, the limit applies again');
  end;

  { database that does not exist yet }
  Schema.Db.Execute('DROP DATABASE IF EXISTS ' + Db.Config.Database + '_fresh');
  Second.Disconnect;
  Config := Schema.Db.Config;
  Config.Database := Db.Config.Database + '_fresh';
  Second.Configure(Config);
  Answer := False;
  Asked := 0;
  Check((Cmd('migrate', ['--database=second']) = 1) and (Asked = 1) and Said('does not exist'), 'Missing database: asks before creating it');
  Check((Cmd('migrate', ['--database=second', '--force']) = 0) and Schema.Connection('second').HasTable('people'),
    'migrate --force --database creates the database and migrates it');
  Check((Cmd('migrate', ['--database=second', '--seed']) = 1) and Said('default connection'), '--seed with --database is rejected');
  Check((Cmd('db:wipe', ['--database=second', '--drop-views']) = 0) and (Length(Schema.Connection('second').GetTables) = 0),
    'db:wipe --database');
  Schema.Db.Execute('DROP DATABASE ' + Db.Config.Database + '_fresh');
end;

var
  Settings: TDbConfig;
begin
  if Copy(GetEnvironmentVariable('DB_DATABASE'), 1, 9) <> 'fw_schema' then
  begin
    WriteLn('This test wipes the database: use DB_DATABASE=fw_schema');
    Halt(2);
  end;
  InitCriticalSection(OutLock);
  CliWrite := Capture;
  CliEnvironment := GetEnvironment;
  CliConfirm := Ask;
  DatabasePath := '/no/exists';
  OnMigrationEvent := OnEvent;
  RegisterMigration('2026_01_01_000001_create_people_table', TCreatePeople);
  RegisterMigration('2026_01_01_000003_add_nickname_to_people_table', TAddNickname);
  RegisterMigration('2026_01_01_000002_create_contacts_table', TCreateContacts);
  RegisterMigration('2026_01_01_000004_skipped', TSkipped);
  RegisterMigration('2026_01_01_000005_create_outside_table', TOutside);
  RegisterMigration('2026_01_01_000006_broken', TBroken);
  RegisterMigration('2026_01_01_000007_data', TData);
  Db.ConfigureFromEnv;
  Settings := Db.Config;
  Settings.Database := Db.Config.Database + '_2';
  Second := TDatabase.Create;
  Second.Configure(Settings);
  Settings := Db.Config;
  Settings.TimeoutMs := 1000;
  Hasty := TDatabase.Create;
  Hasty.Configure(Settings);
  ConnectionResolver := Resolve;
  try
    Schema.DropAllViews;
    Schema.DropAllTables;
    Schema.Db.Execute('DROP PROCEDURE IF EXISTS account');
    TestNumbers;
    TestTexts;
    TestDates;
    TestMorphs;
    Schema.DropAllTables;
    TestModifiers;
    TestIndexes;
    TestForeign;
    TestAlter;
    TestSchemaApi;
    TestMigrator;
    TestFailures;
    TestConcurrent;
    TestDump;
    TestDbCommands;
    Schema.DropAllViews;
    Schema.DropAllTables;
  except
    on E: Exception do
    begin
      WriteLn('ERROR   ', E.ClassName, ': ', E.Message);
      Inc(Fails);
    end;
  end;
  Second.Free;
  Hasty.Free;
  DoneCriticalSection(OutLock);
  WriteLn(Total, ' checks, ', Fails, ' failure(s)');
  if Fails > 0 then ExitCode := 1;
end.
