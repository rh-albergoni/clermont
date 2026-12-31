{ Database structure.
    Table := Schema.Create('customers');   creates
    Table := Schema.Table('customers');    alters
  There are no closures: the SQL runs by itself before the next query on this thread, at the end of the migration, or
  right away with Table.Build. Name differences: string() -> Str, set() -> SetOf. }
unit Clermont.Schema;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Contnrs, Clermont.Scope, Clermont.Json, Clermont.Db, Clermont.Db.Driver;

type
  { inside TBlueprint, Integer and Boolean are methods }
  TInt = System.Integer;
  TFlag = System.Boolean;

  TColumnDef = Clermont.Db.Driver.TColumnDef;
  TForeignDef = Clermont.Db.Driver.TForeignDef;
  TIndexDef = Clermont.Db.Driver.TIndexDef;
  TChangeDef = Clermont.Db.Driver.TChangeDef;
  TRawSql = Clermont.Db.Driver.TRawSql;

  { Table being created or altered }
  TBlueprint = class(TTableDef)
  private
    FMorphKey: string;
    FStringLength: TInt;
    function AddColumn(const Name: string; Kind: TColumnType; Size: TInt = 0; Decimals: TInt = 0): TColumnDef;
    function AddList(const Name: string; Kind: TColumnType; const Values: array of string): TColumnDef;
    function AddIndex(Kind: TIndexKind; const Cols: array of string; const Name, Suffix: string): TIndexDef;
    function AddChange(Kind: TChangeKind; const Name: string; const NewName: string = ''): TChangeDef;
    procedure AddMorphs(const Name, KeyType, IndexName: string; CanBeNull: TFlag);
  public
    { auto-increment keys, unsigned }
    function Id(const Name: string = 'id'): TColumnDef;
    function BigIncrements(const Name: string): TColumnDef;
    function Increments(const Name: string): TColumnDef;
    function MediumIncrements(const Name: string): TColumnDef;
    function SmallIncrements(const Name: string): TColumnDef;
    function TinyIncrements(const Name: string): TColumnDef;

    function BigInteger(const Name: string): TColumnDef;
    function Integer(const Name: string): TColumnDef;
    function MediumInteger(const Name: string): TColumnDef;
    function SmallInteger(const Name: string): TColumnDef;
    function TinyInteger(const Name: string): TColumnDef;
    function UnsignedBigInteger(const Name: string): TColumnDef;
    function UnsignedInteger(const Name: string): TColumnDef;
    function UnsignedMediumInteger(const Name: string): TColumnDef;
    function UnsignedSmallInteger(const Name: string): TColumnDef;
    function UnsignedTinyInteger(const Name: string): TColumnDef;
    function Decimal(const Name: string; Total: TInt = 8; Places: TInt = 2): TColumnDef;
    function Double(const Name: string): TColumnDef;
    { precision 25 to 53 becomes double }
    function Float(const Name: string; Precision: TInt = 53): TColumnDef;
    function Boolean(const Name: string): TColumnDef;

    { varchar. Length 0 = Schema.DefaultStringLength }
    function Str(const Name: string; Length: TInt = 0): TColumnDef;
    function Char(const Name: string; Length: TInt = 0): TColumnDef;
    function Text(const Name: string): TColumnDef;
    function TinyText(const Name: string): TColumnDef;
    function MediumText(const Name: string): TColumnDef;
    function LongText(const Name: string): TColumnDef;

    function Date(const Name: string): TColumnDef;
    function DateTime(const Name: string; Precision: TInt = 0): TColumnDef;
    function DateTimeTz(const Name: string; Precision: TInt = 0): TColumnDef;
    function Time(const Name: string; Precision: TInt = 0): TColumnDef;
    function TimeTz(const Name: string; Precision: TInt = 0): TColumnDef;
    function Timestamp(const Name: string; Precision: TInt = 0): TColumnDef;
    function TimestampTz(const Name: string; Precision: TInt = 0): TColumnDef;
    function Year(const Name: string): TColumnDef;
    { created_at and updated_at }
    procedure Timestamps(Precision: TInt = 0);
    procedure TimestampsTz(Precision: TInt = 0);
    procedure NullableTimestamps(Precision: TInt = 0);
    function SoftDeletes(const Name: string = 'deleted_at'; Precision: TInt = 0): TColumnDef;
    function SoftDeletesTz(const Name: string = 'deleted_at'; Precision: TInt = 0): TColumnDef;

    function Json(const Name: string): TColumnDef;
    function Jsonb(const Name: string): TColumnDef;
    { no length = blob; with length = varbinary, or binary if Fixed }
    function Binary(const Name: string; Length: TInt = 0; Fixed: TFlag = False): TColumnDef;
    function Enum(const Name: string; const Allowed: array of string): TColumnDef;
    function SetOf(const Name: string; const Allowed: array of string): TColumnDef;
    function Uuid(const Name: string = 'uuid'): TColumnDef;
    function Ulid(const Name: string = 'ulid'): TColumnDef;
    function IpAddress(const Name: string = 'ip_address'): TColumnDef;
    function MacAddress(const Name: string = 'mac_address'): TColumnDef;
    { Subtype: point, linestring, polygon... }
    function Geometry(const Name: string; const Subtype: string = ''; Srid: TInt = 0): TColumnDef;
    function Geography(const Name: string; const Subtype: string = ''; Srid: TInt = 4326): TColumnDef;
    { remember_token }
    function RememberToken: TColumnDef;
    { type written by hand: Table.RawColumn('v', 'varchar(10) binary') }
    function RawColumn(const Name, Definition: string): TColumnDef;

    { name_type, name_id and the index on both }
    procedure Morphs(const Name: string; const IndexName: string = '');
    procedure NullableMorphs(const Name: string; const IndexName: string = '');
    procedure NumericMorphs(const Name: string; const IndexName: string = '');
    procedure NullableNumericMorphs(const Name: string; const IndexName: string = '');
    procedure UuidMorphs(const Name: string; const IndexName: string = '');
    procedure NullableUuidMorphs(const Name: string; const IndexName: string = '');
    procedure UlidMorphs(const Name: string; const IndexName: string = '');
    procedure NullableUlidMorphs(const Name: string; const IndexName: string = '');

    { the column only; the foreign key comes with .Constrained }
    function ForeignId(const Name: string): TColumnDef;
    function ForeignUuid(const Name: string): TColumnDef;
    function ForeignUlid(const Name: string): TColumnDef;
    { customer_id from TCustomer }
    function ForeignIdFor(Model: TClass; const Name: string = ''): TColumnDef;

    function Primary(const Col: string): TIndexDef; overload;
    function Primary(const Cols: array of string): TIndexDef; overload;
    function Unique(const Col: string; const Name: string = ''): TIndexDef; overload;
    function Unique(const Cols: array of string; const Name: string = ''): TIndexDef; overload;
    function Index(const Col: string; const Name: string = ''): TIndexDef; overload;
    function Index(const Cols: array of string; const Name: string = ''): TIndexDef; overload;
    function FullText(const Col: string; const Name: string = ''): TIndexDef; overload;
    function FullText(const Cols: array of string; const Name: string = ''): TIndexDef; overload;
    function SpatialIndex(const Col: string; const Name: string = ''): TIndexDef;
    function Foreign(const Col: string; const Name: string = ''): TForeignDef; overload;
    function Foreign(const Cols: array of string; const Name: string = ''): TForeignDef; overload;

    { ---- only in Schema.Table ---- }
    function DropColumn(const Col: string): TChangeDef; overload;
    procedure DropColumn(const Cols: array of string); overload;
    function RenameColumn(const From, To_: string): TChangeDef;
    function RenameIndex(const From, To_: string): TChangeDef;
    { text = index name; list = columns, with the name set by convention }
    function DropPrimary: TChangeDef;
    function DropUnique(const Name: string): TChangeDef; overload;
    function DropUnique(const Cols: array of string): TChangeDef; overload;
    function DropIndex(const Name: string): TChangeDef; overload;
    function DropIndex(const Cols: array of string): TChangeDef; overload;
    function DropFullText(const Name: string): TChangeDef; overload;
    function DropFullText(const Cols: array of string): TChangeDef; overload;
    function DropSpatialIndex(const Name: string): TChangeDef; overload;
    function DropSpatialIndex(const Cols: array of string): TChangeDef; overload;
    function DropForeign(const Name: string): TChangeDef; overload;
    function DropForeign(const Cols: array of string): TChangeDef; overload;
    { the key and the column }
    procedure DropConstrainedForeignId(const Col: string);
    procedure DropTimestamps;
    procedure DropTimestampsTz;
    procedure DropSoftDeletes(const Col: string = 'deleted_at');
    procedure DropSoftDeletesTz(const Col: string = 'deleted_at');
    procedure DropRememberToken;
    procedure DropMorphs(const Name: string; const IndexName: string = '');

    { ---- table options ---- }
    procedure Engine(const Name: string);
    procedure Charset(const Name: string);
    procedure Collation(const Name: string);
    procedure Comment(const Content: string);
    { only exists on the current connection }
    procedure Temporary;

    { runs now, with everything requested so far. After that, this table can no longer be used }
    procedure Build;

    { ---- house shortcuts ---- }
    function Money(const Name: string; Digits: TInt = 15; Places: TInt = 2): TColumnDef;
    function BigInt(const Name: string): TColumnDef;
    function Int(const Name: string): TColumnDef;
    function Bool(const Name: string): TColumnDef;
    { longblob }
    function Blob(const Name: string): TColumnDef;
  end;

  TTableInfo = record
    Name, Engine, Collation, Comment: string;
    Size: Int64; { bytes, estimated by the database }
  end;
  TColumnInfo = record
    Name, TypeName, FullType, Collation, Default, Comment: string;
    Nullable, HasDefault, AutoIncrement, Invisible: System.Boolean;
    Generation, Expression: string; { '', stored or virtual }
  end;
  TIndexInfo = record
    Name, TypeName: string;
    Columns: TStringArray;
    Unique, Primary: System.Boolean;
  end;
  TForeignKeyInfo = record
    Name, ForeignTable, OnUpdate, OnDelete: string;
    Columns, ForeignColumns: TStringArray;
  end;
  TTableInfos = array of TTableInfo;
  TColumnInfos = array of TColumnInfo;
  TIndexInfos = array of TIndexInfo;
  TForeignKeyInfos = array of TForeignKeyInfo;

  TSchemaProc = procedure of object;

  TSchema = class
  private
    FDb: TDatabase;
    FStringLength: TInt;
    FMorphKey: string;
    procedure Push(Step: TObject);
    procedure PushSql(const Sql: string; NeedsConnection: System.Boolean = False);
    function NewBlueprint(const Name: string; IsNew: System.Boolean): TBlueprint;
  public
    constructor Init(ADb: TDatabase);
    { creates the table }
    function Create(const Name: string): TBlueprint;
    { alters the table }
    function Table(const Name: string): TBlueprint;
    procedure Drop(const Name: string);
    procedure DropIfExists(const Name: string);
    procedure Rename(const From, To_: string);
    procedure DropColumns(const ATable: string; const Cols: array of string);
    procedure DropAllTables;
    procedure DropAllViews;
    { raw SQL, in the order it appears }
    procedure Statement(const Sql: string);

    function HasTable(const Name: string): System.Boolean;
    function HasView(const Name: string): System.Boolean;
    function HasColumn(const ATable, Col: string): System.Boolean;
    function HasColumns(const ATable: string; const Cols: array of string): System.Boolean;
    { by name or by columns. Kind: '' (any), unique, primary, btree, fulltext... }
    function HasIndex(const ATable, Name: string; const Kind: string = ''): System.Boolean; overload;
    function HasIndex(const ATable: string; const Cols: array of string; const Kind: string = ''): System.Boolean; overload;
    function GetTables: TTableInfos;
    function GetTableListing: TStringArray;
    function GetViews: TStringArray;
    function GetColumns(const ATable: string): TColumnInfos;
    function GetColumnListing(const ATable: string): TStringArray;
    { column type, without length; '' if it does not exist }
    function GetColumnType(const ATable, Col: string): string;
    function GetIndexes(const ATable: string): TIndexInfos;
    function GetForeignKeys(const ATable: string): TForeignKeyInfos;

    { These apply to the connection: use them inside a migration, or with Db.Reserve/BeginTransaction open }
    procedure DisableForeignKeyConstraints;
    procedure EnableForeignKeyConstraints;
    procedure WithoutForeignKeyConstraints(Proc: TSchemaProc);

    { length of Str and Char when not given (255). Call at boot }
    procedure DefaultStringLength(Length: TInt);
    { type of Morphs: int, uuid or ulid. Call at boot }
    procedure DefaultMorphKeyType(const Kind: string);
    { another configured database }
    function Connection(const Name: string): TSchema;
    { runs everything pending on this thread now }
    procedure Flush;
    { structure query: also works during --pretend }
    function Rows(const Sql: string; const Params: array of TDbValue): TDbRows;
    property Db: TDatabase read FDb;

    { old names }
    function CreateTable(const Name: string): TBlueprint;
    function AlterTable(const Name: string): TBlueprint;
    procedure DropTable(const Name: string);
  end;

  { what ForeignIdFor needs to know about a model }
  TModelKeyInfo = record
    Table, KeyName, KeyType: string; { KeyType: int, uuid or ulid }
  end;

var
  { HOOK (config/database): returns the database with this name }
  ConnectionResolver: function(const Name: string): TDatabase = nil;
  { HOOK (ORM): table and key of the model. Without it, the naming convention applies }
  ModelKeyResolver: function(Model: TClass; out Info: TModelKeyInfo): Boolean = nil;

{ Schema of the default database, or of the database of the running migration }
function Schema: TSchema;
{ Schema of a specific database }
function SchemaOf(ADb: TDatabase): TSchema;
{ SQL expression for Default }
function Raw(const Sql: string): TRawSql;

{ ---- used by the Migrator ---- }

{ replaces the Schema of this thread; nil goes back to the default. Returns the previous one }
function UseSchema(Schema: TSchema): TSchema;
{ forgets what is pending (after an error) and resets the count }
procedure ResetSchemaQueue;
{ structure statements run since the last ResetSchemaQueue }
function ExecutedStatements: Integer;
{ from Begin to End nothing reaches the database: statements are collected and returned }
procedure BeginPretend;
function EndPretend: TStringArray;

implementation

type
  TRawStep = class
  public
    Sql: string;
    NeedsConnection: Boolean;
  end;

  TStep = class
  public
    Owner: TSchema;
    Work: TObject; { TBlueprint or TRawStep }
    destructor Destroy; override;
  end;

  TRowsSink = class(TDbSink)
  public
    Rows: TDbRows;
    Width: Integer;
    procedure Start(Stmt: TDbStmt); override;
    procedure Row(Cells: PDbCell); override;
  end;

var
  Schemas: TObjectList;
  Lock: TRTLCriticalSection;

threadvar
  Queue: TObjectList;     { steps not run yet }
  Built: TObjectList;     { run by a query in between: your variable still points to them }
  Busy: Boolean;          { running: queries made here go straight through }
  Captured: TStringList;  { --pretend only }
  Executed: Integer;
  Current: TSchema;

function Raw(const Sql: string): TRawSql;
begin
  Result.Sql := Sql;
end;

destructor TStep.Destroy;
begin
  Work.Free;
  inherited Destroy;
end;

procedure TRowsSink.Start(Stmt: TDbStmt);
begin
  Width := Length(Stmt.Cols);
end;

procedure TRowsSink.Row(Cells: PDbCell);
var
  I: Integer;
  Line: TStringArray;
begin
  Line := nil;
  SetLength(Line, Width);
  for I := 0 to Width - 1 do Line[I] := CellToText(@Cells[I]);
  SetLength(Rows, Length(Rows) + 1);
  Rows[High(Rows)] := Line;
end;

{ ---------- queue ---------- }

{ only to show in --pretend }
function WithValues(Dialect: TDbDialect; const Sql: string; const Params: TDbValues): string;
var
  I, Count: Integer;
  Quote: Char;
begin
  Result := '';
  Count := 0;
  Quote := #0;
  for I := 1 to Length(Sql) do
  begin
    if Quote <> #0 then
    begin
      if Sql[I] = Quote then Quote := #0;
    end
    else if Sql[I] in ['''', '"', '`'] then Quote := Sql[I]
    else if (Sql[I] = '?') and (Count <= High(Params)) then
    begin
      case Params[Count].Kind of
        dkNull: Result := Result + 'NULL';
        dkInt, dkUInt, dkBool, dkFloat, dkDecimal: Result := Result + Params[Count].AsText;
      else
        Result := Result + Dialect.QuoteText(Params[Count].AsText);
      end;
      Inc(Count);
      Continue;
    end;
    Result := Result + Sql[I];
  end;
end;

procedure ExecuteStep(Step: TStep);

  procedure Exec(const Sql: string);
  begin
    if Captured <> nil then
    begin
      Captured.Add(Sql);
      Exit;
    end;
    try
      Step.Owner.FDb.Execute(Sql);
    except
      on E: EDb do
      begin
        E.Message := E.Message + ' (SQL: ' + Sql + ')';
        raise;
      end;
    end;
    Inc(Executed);
  end;

var
  Items: TStringArray;
  I: Integer;
  RawStep: TRawStep;
begin
  if Step.Work is TBlueprint then
  begin
    TBlueprint(Step.Work).IsBuilt := True;
    Items := Step.Owner.FDb.Dialect.CompileTable(TBlueprint(Step.Work));
    for I := 0 to High(Items) do Exec(Items[I]);
    Exit;
  end;
  RawStep := TRawStep(Step.Work);
  if RawStep.NeedsConnection and (Captured = nil) and not Step.Owner.FDb.Reserved then
    raise EDb.Create(0, '', 'Turning foreign keys on or off only affects the current connection: use it in a migration or after Db.Reserve');
  Exec(RawStep.Sql);
end;

procedure FlushQueue;
var
  Was: Boolean;
  Step: TStep;
begin
  if (Queue = nil) or Busy then Exit;
  Was := Busy;
  Busy := True;
  try
    try
      while Queue.Count > 0 do
      begin
        Step := TStep(Queue[0]);
        ExecuteStep(Step);
        if Built = nil then Built := TObjectList.Create(True);
        Queue.Extract(Step);
        Built.Add(Step);
      end;
    finally
      { after an error, the rest must not run }
      FreeAndNil(Queue);
    end;
  finally
    Busy := Was;
  end;
end;

function BeforeQuery(ADb: TDatabase; const Sql: string; const Params: TDbValues): Boolean;
begin
  Result := False;
  if Busy then Exit;
  if Queue <> nil then FlushQueue;
  if (Captured <> nil) and (Sql <> '') then
  begin
    Captured.Add(WithValues(ADb.Dialect, Sql, Params));
    Result := True;
  end;
end;

procedure ResetSchemaQueue;
begin
  FreeAndNil(Queue);
  FreeAndNil(Built);
  Executed := 0;
end;

function ExecutedStatements: Integer;
begin
  Result := Executed;
end;

procedure BeginPretend;
begin
  { a migration on another connection may also use the default database }
  SchemaOf(Clermont.Db.Db);
  FreeAndNil(Captured);
  Captured := TStringList.Create;
end;

function EndPretend: TStringArray;
var
  I: Integer;
begin
  Result := nil;
  if Captured = nil then Exit;
  SetLength(Result, Captured.Count);
  for I := 0 to Captured.Count - 1 do Result[I] := Captured[I];
  FreeAndNil(Captured);
end;

function SchemaOf(ADb: TDatabase): TSchema;
var
  I: Integer;
begin
  { without this, Schema.Connection('x').Db.Execute would escape --pretend }
  ADb.BeforeQuery := @BeforeQuery;
  EnterCriticalSection(Lock);
  try
    for I := 0 to Schemas.Count - 1 do
      if TSchema(Schemas[I]).FDb = ADb then Exit(TSchema(Schemas[I]));
    Result := TSchema.Init(ADb);
    Schemas.Add(Result);
  finally
    LeaveCriticalSection(Lock);
  end;
end;

function Schema: TSchema;
begin
  Result := Current;
  if Result = nil then Result := SchemaOf(Clermont.Db.Db);
end;

function UseSchema(Schema: TSchema): TSchema;
begin
  Result := Current;
  Current := Schema;
  { --pretend must intercept queries even when no table was requested }
  if Schema <> nil then Schema.FDb.BeforeQuery := @BeforeQuery;
end;

{ ---------- TSchema ---------- }

constructor TSchema.Init(ADb: TDatabase);
begin
  inherited Create;
  FDb := ADb;
  FStringLength := 255;
  FMorphKey := 'int';
end;

procedure TSchema.Push(Step: TObject);
var
  NewStep: TStep;
begin
  NewStep := TStep.Create;
  NewStep.Owner := Self;
  NewStep.Work := Step;
  { outside a migration, tables already built are freed here }
  if (Queue = nil) and (Current = nil) then FreeAndNil(Built);
  if Queue = nil then Queue := TObjectList.Create(True);
  Queue.Add(NewStep);
  FDb.BeforeQuery := @BeforeQuery;
end;

procedure TSchema.PushSql(const Sql: string; NeedsConnection: System.Boolean);
var
  RawStep: TRawStep;
begin
  if Sql = '' then Exit;
  RawStep := TRawStep.Create;
  RawStep.Sql := Sql;
  RawStep.NeedsConnection := NeedsConnection;
  Push(RawStep);
end;

procedure TSchema.Flush;
begin
  try
    FlushQueue;
  finally
    if Current = nil then FreeAndNil(Built);
  end;
end;

function TSchema.NewBlueprint(const Name: string; IsNew: System.Boolean): TBlueprint;
begin
  FDb.Dialect.Ident(Name);
  Result := TBlueprint.Create;
  Result.TableName := Name;
  Result.IsNew := IsNew;
  Result.FStringLength := FStringLength;
  Result.FMorphKey := FMorphKey;
  Push(Result);
end;

function TSchema.Create(const Name: string): TBlueprint;
begin
  Result := NewBlueprint(Name, True);
end;

function TSchema.Table(const Name: string): TBlueprint;
begin
  Result := NewBlueprint(Name, False);
end;

function TSchema.CreateTable(const Name: string): TBlueprint;
begin
  Result := NewBlueprint(Name, True);
end;

function TSchema.AlterTable(const Name: string): TBlueprint;
begin
  Result := NewBlueprint(Name, False);
end;

procedure TSchema.DropTable(const Name: string);
begin
  DropIfExists(Name);
end;

procedure TSchema.Statement(const Sql: string);
begin
  PushSql(Sql);
end;

procedure TSchema.Drop(const Name: string);
begin
  FDb.Dialect.Ident(Name);
  PushSql(FDb.Dialect.DropTableSql(Name, False));
end;

procedure TSchema.DropIfExists(const Name: string);
begin
  FDb.Dialect.Ident(Name);
  PushSql(FDb.Dialect.DropTableSql(Name, True));
end;

procedure TSchema.Rename(const From, To_: string);
begin
  PushSql(FDb.Dialect.RenameTableSql(From, To_));
end;

procedure TSchema.DropColumns(const ATable: string; const Cols: array of string);
begin
  Table(ATable).DropColumn(Cols);
end;

procedure TSchema.DropAllTables;
var
  Items: TStringArray;
  I: Integer;
  Pin: TTransaction;
begin
  BeginScope;
  try
    Pin := FDb.Reserve;
    Items := GetTableListing;
    if Length(Items) > 0 then
    begin
      DisableForeignKeyConstraints;
      for I := 0 to High(Items) do PushSql(FDb.Dialect.DropTableSql(Items[I], False));
      try
        Flush;
      finally
        EnableForeignKeyConstraints;
        Flush;
      end;
    end;
    Pin.Commit;
  finally
    EndScope;
  end;
end;

procedure TSchema.DropAllViews;
var
  Views: TStringArray;
  I: Integer;
begin
  Views := GetViews;
  for I := 0 to High(Views) do PushSql(FDb.Dialect.DropViewSql(Views[I]));
  Flush;
end;

procedure TSchema.DisableForeignKeyConstraints;
begin
  PushSql(FDb.Dialect.DisableForeignSql, True);
end;

procedure TSchema.EnableForeignKeyConstraints;
begin
  PushSql(FDb.Dialect.EnableForeignSql, True);
end;

procedure TSchema.WithoutForeignKeyConstraints(Proc: TSchemaProc);
begin
  DisableForeignKeyConstraints;
  FlushQueue;
  try
    try
      Proc();
      FlushQueue;
    except
      { what Proc requested before the error must not run along with turning it back on }
      FreeAndNil(Queue);
      raise;
    end;
  finally
    EnableForeignKeyConstraints;
    FlushQueue;
  end;
end;

procedure TSchema.DefaultStringLength(Length: TInt);
begin
  FStringLength := Length;
end;

procedure TSchema.DefaultMorphKeyType(const Kind: string);
begin
  if (Kind <> 'int') and (Kind <> 'uuid') and (Kind <> 'ulid') then
    raise EDb.Create(0, '', 'DefaultMorphKeyType accepts int, uuid or ulid');
  FMorphKey := Kind;
end;

function TSchema.Connection(const Name: string): TSchema;
begin
  if Name = '' then Exit(SchemaOf(Clermont.Db.Db));
  if ConnectionResolver = nil then
    raise EDb.Create(0, '', 'Connection ' + Name + ' is unknown: no named connection has been configured');
  Result := SchemaOf(ConnectionResolver(Name));
end;

{ ---------- queries ---------- }

function TSchema.Rows(const Sql: string; const Params: array of TDbValue): TDbRows;
var
  Sink: TRowsSink;
  Reply: TDbResult;
  Was: System.Boolean;
begin
  FlushQueue;
  Was := Busy;
  Sink := TRowsSink.Create;
  Busy := True;
  try
    FDb.Run(FDb.Dialect.Finish(Sql), DbParams(Params), Sink, Reply);
    Result := Sink.Rows;
  finally
    Busy := Was;
    Sink.Free;
  end;
end;

function TSchema.HasTable(const Name: string): System.Boolean;
begin
  Result := Length(Rows(FDb.Dialect.TableExistsSql, [Name])) > 0;
end;

function TSchema.HasView(const Name: string): System.Boolean;
var
  Views: TStringArray;
  I: Integer;
begin
  Views := GetViews;
  for I := 0 to High(Views) do
    if SameText(Views[I], Name) then Exit(True);
  Result := False;
end;

function TSchema.HasColumn(const ATable, Col: string): System.Boolean;
begin
  Result := HasColumns(ATable, [Col]);
end;

function TSchema.HasColumns(const ATable: string; const Cols: array of string): System.Boolean;
var
  Items: TStringArray;
  I, K: Integer;
  Found: System.Boolean;
begin
  Items := GetColumnListing(ATable);
  for I := 0 to High(Cols) do
  begin
    Found := False;
    for K := 0 to High(Items) do Found := Found or SameText(Items[K], Cols[I]);
    if not Found then Exit(False);
  end;
  Result := True;
end;

function KindMatches(const Index: TIndexInfo; const Kind: string): Boolean;
begin
  Result := (Kind = '') or ((Kind = 'primary') and Index.Primary) or ((Kind = 'unique') and Index.Unique) or SameText(Kind, Index.TypeName);
end;

function TSchema.HasIndex(const ATable, Name: string; const Kind: string): System.Boolean;
var
  Index: TIndexInfo;
begin
  for Index in GetIndexes(ATable) do
    if SameText(Index.Name, Name) and KindMatches(Index, Kind) then Exit(True);
  Result := False;
end;

function TSchema.HasIndex(const ATable: string; const Cols: array of string; const Kind: string): System.Boolean;
var
  Index: TIndexInfo;
  I: Integer;
  Same: System.Boolean;
begin
  for Index in GetIndexes(ATable) do
  begin
    Same := (Length(Index.Columns) = Length(Cols)) and KindMatches(Index, Kind);
    if Same then
      for I := 0 to High(Cols) do Same := Same and SameText(Index.Columns[I], Cols[I]);
    if Same then Exit(True);
  end;
  Result := False;
end;

function TSchema.GetTables: TTableInfos;
var
  CurrentRows: TDbRows;
  I: Integer;
begin
  CurrentRows := Rows(FDb.Dialect.TablesSql, []);
  Result := nil;
  SetLength(Result, Length(CurrentRows));
  for I := 0 to High(CurrentRows) do
  begin
    Result[I].Name := CurrentRows[I][0];
    Result[I].Size := StrToInt64Def(CurrentRows[I][1], 0);
    Result[I].Engine := CurrentRows[I][2];
    Result[I].Collation := CurrentRows[I][3];
    Result[I].Comment := CurrentRows[I][4];
  end;
end;

function TSchema.GetTableListing: TStringArray;
var
  TableInfos: TTableInfos;
  I: Integer;
begin
  TableInfos := GetTables;
  Result := nil;
  SetLength(Result, Length(TableInfos));
  for I := 0 to High(TableInfos) do Result[I] := TableInfos[I].Name;
end;

function TSchema.GetViews: TStringArray;
var
  CurrentRows: TDbRows;
  I: Integer;
begin
  CurrentRows := Rows(FDb.Dialect.ViewsSql, []);
  Result := nil;
  SetLength(Result, Length(CurrentRows));
  for I := 0 to High(CurrentRows) do Result[I] := CurrentRows[I][0];
end;

function TSchema.GetColumns(const ATable: string): TColumnInfos;
var
  CurrentRows: TDbRows;
  I: Integer;
begin
  CurrentRows := Rows(FDb.Dialect.ColumnsSql, [ATable]);
  Result := nil;
  SetLength(Result, Length(CurrentRows));
  for I := 0 to High(CurrentRows) do
  begin
    Result[I].Name := CurrentRows[I][0];
    Result[I].TypeName := CurrentRows[I][1];
    Result[I].FullType := CurrentRows[I][2];
    Result[I].Collation := CurrentRows[I][3];
    Result[I].Nullable := CurrentRows[I][4] = '1';
    Result[I].HasDefault := CurrentRows[I][5] = '1';
    Result[I].Default := CurrentRows[I][6];
    Result[I].Comment := CurrentRows[I][7];
    Result[I].AutoIncrement := CurrentRows[I][8] = '1';
    Result[I].Invisible := CurrentRows[I][9] = '1';
    Result[I].Generation := CurrentRows[I][10];
    Result[I].Expression := CurrentRows[I][11];
  end;
end;

function TSchema.GetColumnListing(const ATable: string): TStringArray;
var
  ColumnInfos: TColumnInfos;
  I: Integer;
begin
  ColumnInfos := GetColumns(ATable);
  Result := nil;
  SetLength(Result, Length(ColumnInfos));
  for I := 0 to High(ColumnInfos) do Result[I] := ColumnInfos[I].Name;
end;

function TSchema.GetColumnType(const ATable, Col: string): string;
var
  Column: TColumnInfo;
begin
  for Column in GetColumns(ATable) do
    if SameText(Column.Name, Col) then Exit(Column.TypeName);
  Result := '';
end;

procedure Append(var Items: TStringArray; const Text: string);
begin
  SetLength(Items, Length(Items) + 1);
  Items[High(Items)] := Text;
end;

function TSchema.GetIndexes(const ATable: string): TIndexInfos;
var
  CurrentRows: TDbRows;
  I, Count: Integer;
begin
  CurrentRows := Rows(FDb.Dialect.IndexesSql, [ATable]);
  Result := nil;
  Count := -1;
  for I := 0 to High(CurrentRows) do
  begin
    if (Count < 0) or (Result[Count].Name <> CurrentRows[I][0]) then
    begin
      Inc(Count);
      SetLength(Result, Count + 1);
      Result[Count].Name := CurrentRows[I][0];
      Result[Count].TypeName := CurrentRows[I][2];
      Result[Count].Unique := CurrentRows[I][3] = '1';
      Result[Count].Primary := CurrentRows[I][4] = '1';
    end;
    Append(Result[Count].Columns, CurrentRows[I][1]);
  end;
end;

function TSchema.GetForeignKeys(const ATable: string): TForeignKeyInfos;
var
  CurrentRows: TDbRows;
  I, Count: Integer;
begin
  CurrentRows := Rows(FDb.Dialect.ForeignKeysSql, [ATable]);
  Result := nil;
  Count := -1;
  for I := 0 to High(CurrentRows) do
  begin
    if (Count < 0) or (Result[Count].Name <> CurrentRows[I][0]) then
    begin
      Inc(Count);
      SetLength(Result, Count + 1);
      Result[Count].Name := CurrentRows[I][0];
      Result[Count].ForeignTable := CurrentRows[I][2];
      Result[Count].OnUpdate := CurrentRows[I][4];
      Result[Count].OnDelete := CurrentRows[I][5];
    end;
    Append(Result[Count].Columns, CurrentRows[I][1]);
    Append(Result[Count].ForeignColumns, CurrentRows[I][3]);
  end;
end;

{ ---------- TBlueprint ---------- }

function TBlueprint.AddColumn(const Name: string; Kind: TColumnType; Size: TInt; Decimals: TInt): TColumnDef;
begin
  Result := TColumnDef.Create;
  Result.Name := Name;
  Result.Kind := Kind;
  Result.Size := Size;
  Result.Decimals := Decimals;
  Add(Result);
end;

function TBlueprint.AddList(const Name: string; Kind: TColumnType; const Values: array of string): TColumnDef;
var
  I: TInt;
begin
  if Length(Values) = 0 then raise EDb.Create(0, '', TableName + '.' + Name + ': provide the accepted values');
  Result := AddColumn(Name, Kind);
  SetLength(Result.Values, Length(Values));
  for I := 0 to High(Values) do Result.Values[I] := Values[I];
end;

function CopyList(const Items: array of string): TStringArray;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(Items));
  for I := 0 to High(Items) do Result[I] := Items[I];
end;

function TBlueprint.AddIndex(Kind: TIndexKind; const Cols: array of string; const Name, Suffix: string): TIndexDef;
begin
  Result := TIndexDef.Create;
  Result.Kind := Kind;
  Result.Columns := CopyList(Cols);
  Result.Name := Name;
  if Name = '' then Result.Name := IndexNameFor(Cols, Suffix);
  Add(Result);
end;

function TBlueprint.AddChange(Kind: TChangeKind; const Name: string; const NewName: string): TChangeDef;
begin
  Result := TChangeDef.Create;
  Result.Kind := Kind;
  Result.Name := Name;
  Result.NewName := NewName;
  Add(Result);
end;

function TBlueprint.Id(const Name: string): TColumnDef;
begin
  Result := BigIncrements(Name);
end;

function TBlueprint.BigIncrements(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctBigInteger).Unsigned.AutoIncrement;
end;

function TBlueprint.Increments(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctInteger).Unsigned.AutoIncrement;
end;

function TBlueprint.MediumIncrements(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctMediumInteger).Unsigned.AutoIncrement;
end;

function TBlueprint.SmallIncrements(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctSmallInteger).Unsigned.AutoIncrement;
end;

function TBlueprint.TinyIncrements(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctTinyInteger).Unsigned.AutoIncrement;
end;

function TBlueprint.BigInteger(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctBigInteger);
end;

function TBlueprint.Integer(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctInteger);
end;

function TBlueprint.MediumInteger(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctMediumInteger);
end;

function TBlueprint.SmallInteger(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctSmallInteger);
end;

function TBlueprint.TinyInteger(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctTinyInteger);
end;

function TBlueprint.UnsignedBigInteger(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctBigInteger).Unsigned;
end;

function TBlueprint.UnsignedInteger(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctInteger).Unsigned;
end;

function TBlueprint.UnsignedMediumInteger(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctMediumInteger).Unsigned;
end;

function TBlueprint.UnsignedSmallInteger(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctSmallInteger).Unsigned;
end;

function TBlueprint.UnsignedTinyInteger(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctTinyInteger).Unsigned;
end;

function TBlueprint.Decimal(const Name: string; Total: TInt; Places: TInt): TColumnDef;
begin
  Result := AddColumn(Name, ctDecimal, Total, Places);
end;

function TBlueprint.Double(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctDouble);
end;

function TBlueprint.Float(const Name: string; Precision: TInt): TColumnDef;
begin
  Result := AddColumn(Name, ctFloat, Precision);
end;

function TBlueprint.Boolean(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctBoolean);
end;

function TBlueprint.Str(const Name: string; Length: TInt): TColumnDef;
begin
  if Length = 0 then Length := FStringLength;
  Result := AddColumn(Name, ctStr, Length);
end;

function TBlueprint.Char(const Name: string; Length: TInt): TColumnDef;
begin
  if Length = 0 then Length := FStringLength;
  Result := AddColumn(Name, ctChar, Length);
end;

function TBlueprint.Text(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctText);
end;

function TBlueprint.TinyText(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctTinyText);
end;

function TBlueprint.MediumText(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctMediumText);
end;

function TBlueprint.LongText(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctLongText);
end;

function TBlueprint.Date(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctDate);
end;

function TBlueprint.DateTime(const Name: string; Precision: TInt): TColumnDef;
begin
  Result := AddColumn(Name, ctDateTime, Precision);
end;

function TBlueprint.DateTimeTz(const Name: string; Precision: TInt): TColumnDef;
begin
  Result := DateTime(Name, Precision);
end;

function TBlueprint.Time(const Name: string; Precision: TInt): TColumnDef;
begin
  Result := AddColumn(Name, ctTime, Precision);
end;

function TBlueprint.TimeTz(const Name: string; Precision: TInt): TColumnDef;
begin
  Result := Time(Name, Precision);
end;

function TBlueprint.Timestamp(const Name: string; Precision: TInt): TColumnDef;
begin
  Result := AddColumn(Name, ctTimestamp, Precision);
end;

function TBlueprint.TimestampTz(const Name: string; Precision: TInt): TColumnDef;
begin
  Result := Timestamp(Name, Precision);
end;

function TBlueprint.Year(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctYear);
end;

procedure TBlueprint.Timestamps(Precision: TInt);
begin
  Timestamp('created_at', Precision).Nullable;
  Timestamp('updated_at', Precision).Nullable;
end;

procedure TBlueprint.TimestampsTz(Precision: TInt);
begin
  Timestamps(Precision);
end;

procedure TBlueprint.NullableTimestamps(Precision: TInt);
begin
  Timestamps(Precision);
end;

function TBlueprint.SoftDeletes(const Name: string; Precision: TInt): TColumnDef;
begin
  Result := Timestamp(Name, Precision).Nullable;
end;

function TBlueprint.SoftDeletesTz(const Name: string; Precision: TInt): TColumnDef;
begin
  Result := SoftDeletes(Name, Precision);
end;

function TBlueprint.Json(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctJson);
end;

function TBlueprint.Jsonb(const Name: string): TColumnDef;
begin
  Result := Json(Name);
end;

function TBlueprint.Binary(const Name: string; Length: TInt; Fixed: TFlag): TColumnDef;
begin
  Result := AddColumn(Name, ctBinary, Length);
  Result.IsFixed := Fixed;
end;

function TBlueprint.Enum(const Name: string; const Allowed: array of string): TColumnDef;
begin
  Result := AddList(Name, ctEnum, Allowed);
end;

function TBlueprint.SetOf(const Name: string; const Allowed: array of string): TColumnDef;
begin
  Result := AddList(Name, ctSet, Allowed);
end;

function TBlueprint.Uuid(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctUuid);
end;

function TBlueprint.Ulid(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctUlid);
end;

function TBlueprint.IpAddress(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctIpAddress);
end;

function TBlueprint.MacAddress(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctMacAddress);
end;

function TBlueprint.Geometry(const Name: string; const Subtype: string; Srid: TInt): TColumnDef;
begin
  Result := AddColumn(Name, ctGeometry, Srid);
  Result.RawType := Subtype;
end;

function TBlueprint.Geography(const Name: string; const Subtype: string; Srid: TInt): TColumnDef;
begin
  Result := Geometry(Name, Subtype, Srid);
end;

function TBlueprint.RememberToken: TColumnDef;
begin
  Result := Str('remember_token', 100).Nullable;
end;

function TBlueprint.RawColumn(const Name, Definition: string): TColumnDef;
begin
  Result := AddColumn(Name, ctRaw);
  Result.RawType := Definition;
end;

procedure TBlueprint.AddMorphs(const Name, KeyType, IndexName: string; CanBeNull: TFlag);
var
  Column: TColumnDef;
begin
  Str(Name + '_type').Nullable(CanBeNull);
  if KeyType = 'uuid' then Column := Uuid(Name + '_id')
  else if KeyType = 'ulid' then Column := Ulid(Name + '_id')
  else Column := UnsignedBigInteger(Name + '_id');
  Column.Nullable(CanBeNull);
  Index([Name + '_type', Name + '_id'], IndexName);
end;

procedure TBlueprint.Morphs(const Name: string; const IndexName: string);
begin
  AddMorphs(Name, FMorphKey, IndexName, False);
end;

procedure TBlueprint.NullableMorphs(const Name: string; const IndexName: string);
begin
  AddMorphs(Name, FMorphKey, IndexName, True);
end;

procedure TBlueprint.NumericMorphs(const Name: string; const IndexName: string);
begin
  AddMorphs(Name, 'int', IndexName, False);
end;

procedure TBlueprint.NullableNumericMorphs(const Name: string; const IndexName: string);
begin
  AddMorphs(Name, 'int', IndexName, True);
end;

procedure TBlueprint.UuidMorphs(const Name: string; const IndexName: string);
begin
  AddMorphs(Name, 'uuid', IndexName, False);
end;

procedure TBlueprint.NullableUuidMorphs(const Name: string; const IndexName: string);
begin
  AddMorphs(Name, 'uuid', IndexName, True);
end;

procedure TBlueprint.UlidMorphs(const Name: string; const IndexName: string);
begin
  AddMorphs(Name, 'ulid', IndexName, False);
end;

procedure TBlueprint.NullableUlidMorphs(const Name: string; const IndexName: string);
begin
  AddMorphs(Name, 'ulid', IndexName, True);
end;

function TBlueprint.ForeignId(const Name: string): TColumnDef;
begin
  Result := UnsignedBigInteger(Name);
end;

function TBlueprint.ForeignUuid(const Name: string): TColumnDef;
begin
  Result := Uuid(Name);
end;

function TBlueprint.ForeignUlid(const Name: string): TColumnDef;
begin
  Result := Ulid(Name);
end;

function TBlueprint.ForeignIdFor(Model: TClass; const Name: string): TColumnDef;
var
  Info: TModelKeyInfo;
  Base, Col: string;
begin
  Base := Model.ClassName;
  if (Base <> '') and (Base[1] in ['T', 't']) then Delete(Base, 1, 1);
  Base := SnakeCase(Base);
  Info := System.Default(TModelKeyInfo);
  if (ModelKeyResolver = nil) or not ModelKeyResolver(Model, Info) then
  begin
    Info.Table := PluralName(Base);
    Info.KeyName := 'id';
    Info.KeyType := 'int';
  end;
  Col := Name;
  if Col = '' then Col := Base + '_' + Info.KeyName;
  if Info.KeyType = 'uuid' then Result := Uuid(Col)
  else if Info.KeyType = 'ulid' then Result := Ulid(Col)
  else Result := UnsignedBigInteger(Col);
  Result.ForeignTable := Info.Table;
end;

function TBlueprint.Primary(const Col: string): TIndexDef;
begin
  Result := Primary([Col]);
end;

function TBlueprint.Primary(const Cols: array of string): TIndexDef;
begin
  Result := AddIndex(ikPrimary, Cols, '', 'primary');
end;

function TBlueprint.Unique(const Col: string; const Name: string): TIndexDef;
begin
  Result := Unique([Col], Name);
end;

function TBlueprint.Unique(const Cols: array of string; const Name: string): TIndexDef;
begin
  Result := AddIndex(ikUnique, Cols, Name, 'unique');
end;

function TBlueprint.Index(const Col: string; const Name: string): TIndexDef;
begin
  Result := Index([Col], Name);
end;

function TBlueprint.Index(const Cols: array of string; const Name: string): TIndexDef;
begin
  Result := AddIndex(ikIndex, Cols, Name, 'index');
end;

function TBlueprint.FullText(const Col: string; const Name: string): TIndexDef;
begin
  Result := FullText([Col], Name);
end;

function TBlueprint.FullText(const Cols: array of string; const Name: string): TIndexDef;
begin
  Result := AddIndex(ikFullText, Cols, Name, 'fulltext');
end;

function TBlueprint.SpatialIndex(const Col: string; const Name: string): TIndexDef;
begin
  Result := AddIndex(ikSpatial, [Col], Name, 'spatialindex');
end;

function TBlueprint.Foreign(const Col: string; const Name: string): TForeignDef;
begin
  Result := Foreign([Col], Name);
end;

function TBlueprint.Foreign(const Cols: array of string; const Name: string): TForeignDef;
begin
  Result := TForeignDef.Create;
  Result.Columns := CopyList(Cols);
  Result.Name := Name;
  if Name = '' then Result.Name := IndexNameFor(Cols, 'foreign');
  Add(Result);
end;

function TBlueprint.DropColumn(const Col: string): TChangeDef;
begin
  Result := AddChange(ckDropColumn, Col);
end;

procedure TBlueprint.DropColumn(const Cols: array of string);
var
  I: TInt;
begin
  for I := 0 to High(Cols) do AddChange(ckDropColumn, Cols[I]);
end;

function TBlueprint.RenameColumn(const From, To_: string): TChangeDef;
begin
  Result := AddChange(ckRenameColumn, From, To_);
end;

function TBlueprint.RenameIndex(const From, To_: string): TChangeDef;
begin
  Result := AddChange(ckRenameIndex, From, To_);
end;

function TBlueprint.DropPrimary: TChangeDef;
begin
  Result := AddChange(ckDropPrimary, '');
end;

function TBlueprint.DropUnique(const Name: string): TChangeDef;
begin
  Result := AddChange(ckDropIndex, Name);
end;

function TBlueprint.DropUnique(const Cols: array of string): TChangeDef;
begin
  Result := AddChange(ckDropIndex, IndexNameFor(Cols, 'unique'));
end;

function TBlueprint.DropIndex(const Name: string): TChangeDef;
begin
  Result := AddChange(ckDropIndex, Name);
end;

function TBlueprint.DropIndex(const Cols: array of string): TChangeDef;
begin
  Result := AddChange(ckDropIndex, IndexNameFor(Cols, 'index'));
end;

function TBlueprint.DropFullText(const Name: string): TChangeDef;
begin
  Result := AddChange(ckDropIndex, Name);
end;

function TBlueprint.DropFullText(const Cols: array of string): TChangeDef;
begin
  Result := AddChange(ckDropIndex, IndexNameFor(Cols, 'fulltext'));
end;

function TBlueprint.DropSpatialIndex(const Name: string): TChangeDef;
begin
  Result := AddChange(ckDropIndex, Name);
end;

function TBlueprint.DropSpatialIndex(const Cols: array of string): TChangeDef;
begin
  Result := AddChange(ckDropIndex, IndexNameFor(Cols, 'spatialindex'));
end;

function TBlueprint.DropForeign(const Name: string): TChangeDef;
begin
  Result := AddChange(ckDropForeign, Name);
end;

function TBlueprint.DropForeign(const Cols: array of string): TChangeDef;
begin
  Result := AddChange(ckDropForeign, IndexNameFor(Cols, 'foreign'));
end;

procedure TBlueprint.DropConstrainedForeignId(const Col: string);
begin
  DropForeign([Col]);
  DropColumn(Col);
end;

procedure TBlueprint.DropTimestamps;
begin
  DropColumn(['created_at', 'updated_at']);
end;

procedure TBlueprint.DropTimestampsTz;
begin
  DropTimestamps;
end;

procedure TBlueprint.DropSoftDeletes(const Col: string);
begin
  DropColumn(Col);
end;

procedure TBlueprint.DropSoftDeletesTz(const Col: string);
begin
  DropColumn(Col);
end;

procedure TBlueprint.DropRememberToken;
begin
  DropColumn('remember_token');
end;

procedure TBlueprint.DropMorphs(const Name: string; const IndexName: string);
begin
  if IndexName <> '' then DropIndex(IndexName)
  else DropIndex([Name + '_type', Name + '_id']);
  DropColumn([Name + '_type', Name + '_id']);
end;

procedure TBlueprint.Engine(const Name: string);
begin
  EngineName := Name;
end;

procedure TBlueprint.Charset(const Name: string);
begin
  CharsetName := Name;
end;

procedure TBlueprint.Collation(const Name: string);
begin
  CollationName := Name;
end;

procedure TBlueprint.Comment(const Content: string);
begin
  CommentText := Content;
  HasComment := True;
end;

procedure TBlueprint.Temporary;
begin
  IsTemporary := True;
end;

procedure TBlueprint.Build;
begin
  Schema.Flush;
end;

function TBlueprint.Money(const Name: string; Digits: TInt; Places: TInt): TColumnDef;
begin
  Result := AddColumn(Name, ctDecimal, Digits, Places);
end;

function TBlueprint.BigInt(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctBigInteger);
end;

function TBlueprint.Int(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctInteger);
end;

function TBlueprint.Bool(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctBoolean);
end;

function TBlueprint.Blob(const Name: string): TColumnDef;
begin
  Result := AddColumn(Name, ctLongBinary);
end;

initialization
  InitCriticalSection(Lock);
  Schemas := TObjectList.Create(True);

finalization
  ResetSchemaQueue;
  Captured.Free;
  Schemas.Free;
  DoneCriticalSection(Lock);

end.
