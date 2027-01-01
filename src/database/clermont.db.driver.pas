{ Contract between the framework and a database. To support another database (PostgreSQL...):
  1) descend from TDbConn (connection), TDbDialect (SQL differences) and TDbDriver (factory)
  2) call RegisterDbDriver in the initialization of the unit
  The query builder, models, pool and transactions do not change. }
unit Clermont.Db.Driver;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils, Clermont.Nullable;

type
  EDb = class(Exception)
  public
    Code: Integer;
    SqlState: string;
    { statement that failed, without the values }
    Sql: string;
    constructor Create(ACode: Integer; const AState, Msg: string);
  end;
  EDbLost = class(EDb);       { connection lost }
  EDbDuplicate = class(EDb);  { duplicate unique key }
  EDbForeignKey = class(EDb); { foreign key }
  EDbDeadlock = class(EDb);   { deadlock or lock wait timeout: the transaction can be retried }

  TDbKind = (dkNull, dkInt, dkUInt, dkBool, dkFloat, dkDecimal, dkText, dkJson, dkBlob, dkDate, dkDateTime, dkTime,
    { SQL fragment (Db.Raw): the builder pastes it into the statement; it never reaches the driver }
    dkRaw);

  { Value sent to the database. Accepts directly: 10, 'text', 1.5, True, Now, Currency, nil, TNullable }
  TDbValue = record
    Kind: TDbKind;
    Int: Int64;
    Float: Double;
    Text: string;
    class operator := (Value: Int64): TDbValue;
    class operator := (const Value: string): TDbValue;
    class operator := (Number: Double): TDbValue;
    class operator := (Moment: TDateTime): TDbValue;
    class operator := (Amount: Currency): TDbValue;
    class operator := (Flag: Boolean): TDbValue;
    class operator := (Day: TDate): TDbValue;
    { nil only }
    class operator := (Address: Pointer): TDbValue;
    class operator := (const NullInt: TNullInt): TDbValue;
    class operator := (const NullInt: TNullInt32): TDbValue;
    class operator := (const NullFloat: TNullFloat): TDbValue;
    class operator := (const NullMoney: TNullMoney): TDbValue;
    class operator := (const NullText: TNullText): TDbValue;
    class operator := (const NullBool: TNullBool): TDbValue;
    class operator := (const DateTime: TNullDateTime): TDbValue;
    class operator := (const NullDate: TNullDate): TDbValue;
    function AsInt: Int64;
    function AsFloat: Double;
    function AsText: string;
    function AsBool: Boolean;
    function AsMoney: Currency;
    function AsDateTime: TDateTime;
    function IsNull: Boolean;
  end;
  TDbValues = array of TDbValue;

  { part of a date in WhereDate, WhereYear... }
  TDatePart = (dpDate, dpTime, dpDay, dpMonth, dpYear);

  { Cell read. Text points to the connection buffer: only valid during TDbSink.Row }
  PDbCell = ^TDbCell;
  TDbCell = record
    Kind: TDbKind;
    Len: SizeInt;
    case Integer of
      0: (Int: Int64);
      1: (Float: Double);
      2: (Data: PChar);
  end;

  TDbColumn = record
    Name: string;
    Kind: TDbKind;
  end;

  { Prepared statement. Map holds what the consumer worked out for these columns;
    the driver calls ColumnsChanged if they change. }
  TDbStmt = class
  public
    Cols: array of TDbColumn;
    MapKey: Pointer;
    Map: TObject;
    destructor Destroy; override;
    procedure ColumnsChanged;
  end;

  { Receives rows straight from the connection, with no intermediate copy }
  TDbSink = class
  public
    procedure Start(Stmt: TDbStmt); virtual;
    procedure Row(Cells: PDbCell); virtual; abstract;
  end;

  TDbResult = record
    Affected: Int64;
    LastId: Int64;
  end;

  TDbConfig = record
    Driver, Host, Database, User, Password: string;
    Port: Word;
    { '' = no TLS; 'require' = TLS verifying the certificate; 'insecure' = TLS without verifying }
    Tls: string;
    TimeoutMs: Integer;     { maximum wait for a database response }
    MaxConns: Integer;      { pool size }
    PoolTimeoutMs: Integer; { maximum wait for a free connection }
    MaxStatements: Integer; { prepared statements kept per connection }
    { read-only servers, separated by commas; the rest of the configuration is the same }
    ReadHosts: string;
    { after a write, reads in the same request go to the write server }
    Sticky: Boolean;
  end;

  TDbConn = class
  public
    Broken: Boolean;   { does not go back to the pool }
    { prepared statement; Sink can be nil }
    procedure Run(const Sql: string; const Params: TDbValues; Sink: TDbSink; out Res: TDbResult); virtual; abstract;
    { simple statement, no parameters or rows (BEGIN, SET...) }
    procedure Exec(const Sql: string); virtual; abstract;
    { cheap check: did the server close the connection while it was idle? }
    function StillOpen: Boolean; virtual; abstract;
    { maximum wait for a response on this connection (ALTER on a large table is slow). Not supported = does nothing }
    procedure SetReadTimeout(Ms: Integer); virtual;
  end;

  { ==== database schema (Clermont.Schema and Clermont.Migration): start ==== }
  TColumnType = (ctBigInteger, ctInteger, ctMediumInteger, ctSmallInteger, ctTinyInteger, ctStr, ctChar, ctText,
    ctTinyText, ctMediumText, ctLongText, ctDecimal, ctDouble, ctFloat, ctBoolean, ctDate, ctDateTime, ctTimestamp,
    ctTime, ctYear, ctJson, ctBinary, ctLongBinary, ctEnum, ctSet, ctUuid, ctUlid, ctIpAddress, ctMacAddress,
    ctGeometry, ctRaw);
  TIndexKind = (ikPrimary, ikUnique, ikIndex, ikFullText, ikSpatial);
  TTriState = (tsUnset, tsYes, tsNo);

  { SQL that goes in without quotes or escaping. Create it with Raw('...') }
  TRawSql = record
    Sql: string;
  end;

  TTableDef = class;

  { One step on the table. Steps run in the order they were requested }
  TTableCommand = class
  public
    Table: TTableDef;
    { online ALTER options; '' = the database decides }
    LockMode, AlterAlgorithm: string;
  end;

  TForeignDef = class;

  { Column. The modifiers return the column itself, for chaining }
  TColumnDef = class(TTableCommand)
  public
    Name, AfterCol, CharsetName, CollationName, CommentText, StoredExpr, VirtualExpr, DefaultExpr, RawType: string;
    Kind: TColumnType;
    Size, Decimals: Integer;   { size, digits, precision or SRID, depending on the type }
    Values: TStringArray;      { enum and set }
    NullState: TTriState;
    IsUnsigned, IsAutoIncrement, IsFirst, IsInvisible, IsChange, IsFixed, HasDefault, HasComment: Boolean;
    CurrentDefault, CurrentOnUpdate: Boolean;
    DefaultValue: TDbValue;
    StartValue: Int64;
    { indexes requested on the column itself: '' = name by convention }
    IndexState: array[TIndexKind] of TTriState;
    IndexName: array[TIndexKind] of string;
    { table Constrained uses when not given one (ForeignIdFor) }
    ForeignTable: string;
    function Nullable(Flag: Boolean = True): TColumnDef;
    function Default(const Value: TDbValue): TColumnDef; overload;
    { expression: Default(Raw('(JSON_ARRAY())')) }
    function Default(const RawSql: TRawSql): TColumnDef; overload;
    function Unsigned: TColumnDef;
    function AutoIncrement: TColumnDef;
    { first autoincrement value }
    function From(Value: Int64): TColumnDef;
    function First: TColumnDef;
    function After(const Col: string): TColumnDef;
    function Charset(const Text: string): TColumnDef;
    function Collation(const Text: string): TColumnDef;
    function Comment(const Text: string): TColumnDef;
    function UseCurrent: TColumnDef;
    function UseCurrentOnUpdate: TColumnDef;
    { generated column, stored (StoredAs) or not (VirtualAs) }
    function StoredAs(const Expr: string): TColumnDef;
    function VirtualAs(const Expr: string): TColumnDef;
    { left out of SELECT * }
    function Invisible: TColumnDef;
    { changes the existing column; any attribute not repeated is lost }
    function Change: TColumnDef;
    { False, together with Change, drops the index with the conventional name }
    function Primary(Flag: Boolean = True): TColumnDef;
    function Unique(const Name_: string = ''): TColumnDef; overload;
    function Unique(Flag: Boolean): TColumnDef; overload;
    function Index(const Name_: string = ''): TColumnDef; overload;
    function Index(Flag: Boolean): TColumnDef; overload;
    function FullText(const Name_: string = ''): TColumnDef; overload;
    function FullText(Flag: Boolean): TColumnDef; overload;
    function SpatialIndex(const Name_: string = ''): TColumnDef; overload;
    function SpatialIndex(Flag: Boolean): TColumnDef; overload;
    { MySQL: ALGORITHM=INSTANT and LOCK=none/shared/exclusive/default }
    function Instant: TColumnDef;
    function Lock(const Mode: string): TColumnDef;
    { foreign key. Without a table: customer_id -> customers. Column modifiers come first }
    function Constrained(const ATable: string = ''; const Column: string = 'id'; const Name_: string = ''): TForeignDef;
    function References(const Column: string; const Name_: string = ''): TForeignDef;
  end;

  TIndexDef = class(TTableCommand)
  public
    Kind: TIndexKind;
    Name, Method: string;
    Columns: TStringArray;
    { btree or hash }
    function Algorithm(const Text: string): TIndexDef;
    function Inplace: TIndexDef;
    function Lock(const Mode: string): TIndexDef;
  end;

  TForeignDef = class(TTableCommand)
  public
    Name, RefTable, DeleteRule, UpdateRule: string;
    Columns, RefColumns: TStringArray;
    function References(const Column: string): TForeignDef; overload;
    function References(const Cols: array of string): TForeignDef; overload;
    function On(const ATable: string): TForeignDef;
    { cascade, restrict, set null, no action }
    function OnDelete(const Action: string): TForeignDef;
    function OnUpdate(const Action: string): TForeignDef;
    function CascadeOnDelete: TForeignDef;
    function RestrictOnDelete: TForeignDef;
    function NullOnDelete: TForeignDef;
    function NoActionOnDelete: TForeignDef;
    function CascadeOnUpdate: TForeignDef;
    function RestrictOnUpdate: TForeignDef;
    function NullOnUpdate: TForeignDef;
    function NoActionOnUpdate: TForeignDef;
    function Inplace: TForeignDef;
    function Lock(const Mode: string): TForeignDef;
  end;

  { what gets dropped or renamed. Name = target; NewName only for renames }
  TChangeKind = (ckDropColumn, ckDropPrimary, ckDropIndex, ckDropForeign, ckRenameColumn, ckRenameIndex);
  TChangeDef = class(TTableCommand)
  public
    Kind: TChangeKind;
    Name, NewName: string;
    function Instant: TChangeDef;
    function Lock(const Mode: string): TChangeDef;
  end;

  { Table created or altered, as data. TBlueprint (Clermont.Schema) fills it in and the dialect writes the SQL }
  TTableDef = class
  private
    FCommands: array of TTableCommand;
    FCount: Integer;
    function GetCommand(Index: Integer): TTableCommand;
  public
    TableName, EngineName, CharsetName, CollationName, CommentText: string;
    IsNew, IsTemporary, HasComment: Boolean;
    { the SQL has already run: nothing more is accepted }
    IsBuilt: Boolean;
    destructor Destroy; override;
    { the table becomes the owner of the step }
    procedure Add(TableCommand: TTableCommand);
    { customers_name_unique; shortened with a hash if it exceeds the database limit }
    function IndexNameFor(const Cols: array of string; const Suffix: string): string;
    property Count: Integer read FCount;
    property Commands[I: Integer]: TTableCommand read GetCommand;
  end;

  TDbRows = array of TStringArray; { NULL becomes '' }
  TDbFetch = function(const Sql: string): TDbRows of object;
  { ==== database schema: end ==== }

  TDbDialect = class
  public
    { ==== schema: each database writes its own ==== }
    { True if ROLLBACK undoes CREATE/ALTER: each migration runs in a transaction }
    SchemaTransactions: Boolean;
    { statements that create or alter the table, in execution order }
    function CompileTable(Table: TTableDef): TStringArray; virtual; abstract;
    function DropTableSql(const Name: string; IfExists: Boolean): string; virtual;
    function DropViewSql(const Name: string): string; virtual;
    function RenameTableSql(const Old, New_: string): string; virtual;
    function QuoteText(const Text: string): string; virtual;
    { validates (letters, numbers and _) and adds quotes }
    function Ident(const Name: string): string;
    { any name that comes from the database itself }
    function QuoteAny(const Name: string): string; virtual; abstract;
    { query with one parameter (table) that returns a row if it exists }
    function TableExistsSql: string; virtual; abstract;
    { Schema queries. The result columns have a fixed order:
      Tables: name, size in bytes, engine, collation, comment
      Views: name
      Columns (param: table): name, type, full type, collation, accepts null 0/1, has default 0/1, default,
        comment, autoincrement 0/1, invisible 0/1, generated ('', 'stored', 'virtual'), expression
      Indexes (param: table), one row per column in order: name, column, type, unique 0/1, primary 0/1
      ForeignKeys (param: table), one row per column: name, column, table, referenced column, on update, on delete }
    function TablesSql: string; virtual; abstract;
    function ViewsSql: string; virtual; abstract;
    function ColumnsSql: string; virtual; abstract;
    function IndexesSql: string; virtual; abstract;
    function ForeignKeysSql: string; virtual; abstract;
    { product name and version, on one line }
    function ServerSql: string; virtual; abstract;
    { open connections on the server: last column of the first row }
    function OpenConnectionsSql: string; virtual; abstract;
    function CreateDatabaseSql(const Name: string): string; virtual;
    { does the error say the database does not exist? }
    function IsUnknownDatabase(E: EDb): Boolean; virtual;
    { schema:dump: SQL that recreates the schema, without an external client }
    function DumpSchema(Fetch: TDbFetch): string; virtual;
    { lock that keeps two servers from migrating at once; returns 1 if acquired. Empty = not supported }
    function MigrationLockSql(TimeoutSeconds: Integer): string; virtual;
    function MigrationUnlockSql: string; virtual;
    { apply only to the current connection }
    function DisableForeignSql: string; virtual;
    function EnableForeignSql: string; virtual;
    { ==== schema: end ==== }

    { name already validated: only letters, numbers and _ }
    function Quote(const Name: string): string; virtual; abstract;
    { the SQL is built with ?; replace it here if the database uses $1, $2... }
    function Finish(const Sql: string): string; virtual;
    { INSERT suffix that returns the key (RETURNING). Empty = the driver fills in LastId }
    function ReturningKey(const QuotedKey: string): string; virtual;
    function ForUpdate: string; virtual;
    { like ForUpdate, skipping rows locked by others (queues). Empty = not supported }
    function SkipLocked: string; virtual;
    function SharedLock: string; virtual;
    { ---- query builder differences. Col is already quoted; Path is already validated ('$."a"."b"') ---- }
    { scalar value inside a JSON column, as text }
    function JsonValue(const Col, Path: string): string; virtual; abstract;
    { compares with true/false inside the JSON }
    function JsonBool(const Col, Path, Op: string; Value: Boolean): string; virtual; abstract;
    { one parameter: the JSON to look for }
    function JsonContains(const Col, Path: string): string; virtual; abstract;
    function JsonHasKey(const Col, Path: string): string; virtual; abstract;
    function JsonLength(const Col, Path: string): string; virtual; abstract;
    { assignment in UPDATE; one parameter. AsJson = the parameter is already JSON }
    function JsonSet(const Col, Path: string; AsJson: Boolean): string; virtual; abstract;
    function DatePart(Part: TDatePart; const Col: string): string; virtual; abstract;
    { one parameter }
    function Like(const Col: string; Negate, CaseSensitive: Boolean): string; virtual; abstract;
    { one parameter. Mode: '' natural, 'boolean' }
    function FullText(const Cols, Mode: string): string; virtual; abstract;
    { equality where null equals null; one parameter }
    function NullSafeEquals(const Col: string): string; virtual;
    function RandomOrder(Seed: Int64): string; virtual; abstract;
    { replaces INSERT INTO with one that ignores duplicate rows }
    function InsertIgnore(const InsertSql: string): string; virtual; abstract;
    function EmptyInsert(const QTable: string): string; virtual;
    function TruncateSql(const QTable: string): string; virtual;
    { Parameters follow this order: joins, set, where, order. Error if the database does not accept joins/limit }
    function UpdateSql(const QTable, QAlias, Joins, Sets, Tail: string): string; virtual;
    function DeleteSql(const QTable, QAlias, Joins, Tail: string): string; virtual;
    function LateralJoin(const Kind, Sub, QAlias: string): string; virtual;
    { end of an INSERT that updates if the key already exists }
    function UpsertTail(const QuotedKeys, QuotedCols: array of string): string; virtual; abstract;
    function MaxParams: Integer; virtual;
    function BeginSql: string; virtual;
    { each SELECT of a UNION, set apart so that it can have its own ORDER BY and LIMIT }
    function Compound(const Sql: string): string; virtual;
    { ORDER BY and LIMIT of the whole UNION }
    function UnionTail(const Sql, Tail: string): string; virtual;
    { True if HAVING without GROUP BY must be written as WHERE }
    function HavingIsWhere(const Cols, Having: string): Boolean; virtual;
    { comparison operator, already checked, as this database writes it }
    function Operator_(const Op: string): string; virtual;
  end;

  TDbDriver = class
  public
    Dialect: TDbDialect;
    destructor Destroy; override;
    function DefaultPort: Word; virtual; abstract;
    function Connect(const Config: TDbConfig): TDbConn; virtual; abstract;
  end;

{ the registry takes ownership of the driver }
procedure RegisterDbDriver(const Name: string; Driver: TDbDriver);
function FindDbDriver(const Name: string): TDbDriver;

{ schema: customer -> customers, category -> categories }
function PluralName(const Text: string): string;

function DbNull: TDbValue;
function DbBlob(const Bytes: string): TDbValue;
{ SQL pasted as is: never concatenate user data into it }
function DbRaw(const Sql: string): TDbValue;
function DbParams(const Values: array of TDbValue): TDbValues;
function ParseIsoDate(const Text: string; out Moment: TDateTime): Boolean;
function ParseIsoDate(const Text: string; out Moment: TDateTime; out HasZone: Boolean): Boolean;

function CellToInt(Cell: PDbCell): Int64;
function CellToFloat(Cell: PDbCell): Double;
function CellToText(Cell: PDbCell): string;
{ money as an integer with 4 decimal places, without going through floating point }
function CellToMoney(Cell: PDbCell): Int64;
function CellToValue(Cell: PDbCell): TDbValue;
function TextToMoney(Cursor: PChar; Len: SizeInt): Int64;
{ plain decimal number (-1.5, 2e3); False if it is not one, or if it does not fit in a Double }
function TryTextToFloat(const Text: string; out Number: Double): Boolean;
function MoneyToText(Value: Int64): string;
{ with a fixed number of decimal places (0 to 4), rounded: 10.5 -> '10.50' }
function FixedMoney(Value: Int64; Decimals: Integer): string;
{ `table` AS `alias` }
function WithAlias(const QTable, QAlias: string): string;
{ days and microseconds of the day. Snap removes leftovers of fraction math (up to 1 us off a whole millisecond) }
procedure SplitDateTime(Number: Double; out Days: Integer; out Micros: Int64; Snap: Boolean);

implementation

type
  TEntry = record
    Name: string;
    Driver: TDbDriver;
  end;

var
  Drivers: array of TEntry;

constructor EDb.Create(ACode: Integer; const AState, Msg: string);
begin
  inherited Create(Msg);
  Code := ACode;
  SqlState := AState;
end;

{ TDbValue }

class operator TDbValue.:= (Value: Int64): TDbValue;
begin
  Result.Kind := dkInt; Result.Int := Value; Result.Float := 0; Result.Text := '';
end;

class operator TDbValue.:= (const Value: string): TDbValue;
begin
  Result.Kind := dkText; Result.Int := 0; Result.Float := 0; Result.Text := Value;
end;

function Pick(Has: Boolean; const Value: TDbValue): TDbValue;
begin
  if Has then Result := Value else Result := DbNull;
end;

class operator TDbValue.:= (Day: TDate): TDbValue;
begin
  Result.Kind := dkDate; Result.Int := 0; Result.Float := Day; Result.Text := '';
end;

class operator TDbValue.:= (Address: Pointer): TDbValue;
begin
  if Address <> nil then raise EDb.Create(0, '', 'An object cannot be used as a database value');
  Result := DbNull;
end;

class operator TDbValue.:= (const NullInt: TNullInt): TDbValue;
begin
  Result := Pick(NullInt.HasValue, NullInt.ValueOr(0));
end;

class operator TDbValue.:= (const NullInt: TNullInt32): TDbValue;
begin
  Result := Pick(NullInt.HasValue, Int64(NullInt.ValueOr(0)));
end;

class operator TDbValue.:= (const NullFloat: TNullFloat): TDbValue;
begin
  Result := Pick(NullFloat.HasValue, NullFloat.ValueOr(0));
  { TNullable<TDateTime> and <TDate> also end up here }
  if NullFloat.HasValue then
    if NullFloat.DataType = TypeInfo(TDateTime) then Result.Kind := dkDateTime
    else if NullFloat.DataType = TypeInfo(TDate) then Result.Kind := dkDate;
end;

class operator TDbValue.:= (const NullMoney: TNullMoney): TDbValue;
begin
  Result := Pick(NullMoney.HasValue, NullMoney.ValueOr(0));
end;

class operator TDbValue.:= (const NullText: TNullText): TDbValue;
begin
  Result := Pick(NullText.HasValue, NullText.ValueOr(''));
end;

class operator TDbValue.:= (const NullBool: TNullBool): TDbValue;
begin
  Result := Pick(NullBool.HasValue, NullBool.ValueOr(False));
end;

class operator TDbValue.:= (const DateTime: TNullDateTime): TDbValue;
begin
  Result := Pick(DateTime.HasValue, DateTime.ValueOr(0));
end;

class operator TDbValue.:= (const NullDate: TNullDate): TDbValue;
begin
  Result := Pick(NullDate.HasValue, NullDate.ValueOr(0));
end;

class operator TDbValue.:= (Number: Double): TDbValue;
begin
  Result.Kind := dkFloat; Result.Int := 0; Result.Float := Number; Result.Text := '';
end;

class operator TDbValue.:= (Moment: TDateTime): TDbValue;
begin
  Result.Kind := dkDateTime; Result.Int := 0; Result.Float := Moment; Result.Text := '';
end;

class operator TDbValue.:= (Amount: Currency): TDbValue;
begin
  Result.Kind := dkDecimal; Result.Int := 0; Result.Float := 0; Result.Text := MoneyToText(PInt64(@Amount)^);
end;

class operator TDbValue.:= (Flag: Boolean): TDbValue;
begin
  Result.Kind := dkBool; Result.Int := Ord(Flag); Result.Float := 0; Result.Text := '';
end;

function TDbValue.IsNull: Boolean;
begin
  Result := Kind = dkNull;
end;

procedure ValueCell(const Value: TDbValue; out Cell: TDbCell);
begin
  Cell.Kind := Value.Kind;
  Cell.Len := Length(Value.Text);
  Cell.Int := 0;
  case Value.Kind of
    dkInt, dkUInt, dkBool: Cell.Int := Value.Int;
    dkFloat, dkDate, dkDateTime, dkTime: Cell.Float := Value.Float;
    dkDecimal, dkText, dkJson, dkBlob, dkRaw: Cell.Data := PChar(Value.Text);
  end;
end;

function TDbValue.AsInt: Int64;
var
  Cell: TDbCell;
begin
  ValueCell(Self, Cell);
  Result := CellToInt(@Cell);
end;

function TDbValue.AsFloat: Double;
var
  Cell: TDbCell;
begin
  ValueCell(Self, Cell);
  Result := CellToFloat(@Cell);
end;

function TDbValue.AsText: string;
var
  Cell: TDbCell;
begin
  ValueCell(Self, Cell);
  Result := CellToText(@Cell);
end;

function TDbValue.AsBool: Boolean;
begin
  case Kind of
    dkNull: Result := False;
    dkText: Result := (Text <> '') and (Text <> '0') and (LowerCase(Text) <> 'false');
  else
    Result := AsFloat <> 0;
  end;
end;

function TDbValue.AsMoney: Currency;
var
  Cell: TDbCell;
  Number: Int64;
begin
  ValueCell(Self, Cell);
  Number := CellToMoney(@Cell);
  Result := PCurrency(@Number)^;
end;

function TDbValue.AsDateTime: TDateTime;
begin
  case Kind of
    dkNull: Result := 0;
    dkDate, dkDateTime, dkTime, dkFloat: Result := Float;
    dkInt: Result := Int;
  else
    if not ParseIsoDate(Text, Result) then
      raise EDb.Create(0, '', 'Value is not a date: ' + Text);
  end;
end;

{ YYYY-MM-DD, with optional time (T or space) and fraction. With Z or +hh:mm, returns the time in UTC
  and the caller converts it (HasZone) }
function ParseIsoDate(const Text: string; out Moment: TDateTime; out HasZone: Boolean): Boolean;
var
  Year, Month, Day, Hour, Minute, Sec, Ms, Index, Digits, Sign, Zh, Zn: Integer;
  Instant, Clock: TDateTime;

  function Num(At, Len: Integer; out Value: Integer): Boolean;
  var
    K: Integer;
  begin
    Value := 0;
    if Length(Text) < At + Len - 1 then Exit(False);
    for K := At to At + Len - 1 do
      if Text[K] in ['0'..'9'] then Value := Value * 10 + Ord(Text[K]) - 48 else Exit(False);
    Result := True;
  end;

begin
  Moment := 0;
  HasZone := False;
  Result := False;
  if not (Num(1, 4, Year) and Num(6, 2, Month) and Num(9, 2, Day)) or (Text[5] <> '-') or (Text[8] <> '-') then Exit;
  if not TryEncodeDate(Year, Month, Day, Instant) then Exit;
  if Length(Text) > 10 then
  begin
    if not (Text[11] in ['T', ' ']) or not (Num(12, 2, Hour) and Num(15, 2, Minute)) or (Text[14] <> ':') then Exit;
    Sec := 0;
    Ms := 0;
    Index := 17;
    if (Length(Text) >= Index) and (Text[Index] = ':') then
    begin
      if not Num(18, 2, Sec) then Exit;
      Index := 20;
      if (Length(Text) >= Index) and (Text[Index] = '.') then
      begin
        Inc(Index);
        Digits := 0;
        while (Index <= Length(Text)) and (Text[Index] in ['0'..'9']) do
        begin
          if Digits < 3 then Ms := Ms * 10 + Ord(Text[Index]) - 48;
          Inc(Digits);
          Inc(Index);
        end;
        if Digits = 0 then Exit;
        while Digits < 3 do
        begin
          Ms := Ms * 10;
          Inc(Digits);
        end;
      end;
    end;
    if not TryEncodeTime(Hour, Minute, Sec, Ms, Clock) then Exit;
    if Instant < 0 then Instant := Instant - Clock else Instant := Instant + Clock;
    if Index <= Length(Text) then
    begin
      HasZone := True;
      if Text[Index] = 'Z' then
      begin
        if Index <> Length(Text) then Exit;
      end
      else
      begin
        if Text[Index] = '+' then Sign := 1 else if Text[Index] = '-' then Sign := -1 else Exit;
        if not Num(Index + 1, 2, Zh) then Exit;
        Inc(Index, 3);
        if (Index <= Length(Text)) and (Text[Index] = ':') then Inc(Index);
        if not Num(Index, 2, Zn) or (Index + 1 <> Length(Text)) or (Zh > 14) or (Zn > 59) then Exit;
        Instant := Instant - Sign * (Zh * 60 + Zn) / 1440;
      end;
    end;
  end;
  Moment := Instant;
  Result := True;
end;

function ParseIsoDate(const Text: string; out Moment: TDateTime): Boolean;
var
  Zone: Boolean;
begin
  Result := ParseIsoDate(Text, Moment, Zone);
end;

function DbRaw(const Sql: string): TDbValue;
begin
  Result.Kind := dkRaw; Result.Int := 0; Result.Float := 0; Result.Text := Sql;
end;

function DbParams(const Values: array of TDbValue): TDbValues;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(Values));
  for I := 0 to High(Values) do Result[I] := Values[I];
end;

function DbNull: TDbValue;
begin
  Result.Kind := dkNull; Result.Int := 0; Result.Float := 0; Result.Text := '';
end;

function DbBlob(const Bytes: string): TDbValue;
begin
  Result.Kind := dkBlob; Result.Int := 0; Result.Float := 0; Result.Text := Bytes;
end;

{ cells }

function TryTextToFloat(const Text: string; out Number: Double): Boolean;
var
  Amount: Extended;
  Code, I: Integer;
begin
  Number := 0;
  Result := False;
  if Text = '' then Exit;
  { Val also accepts $FF, nan, inf and spaces }
  for I := 1 to Length(Text) do
    if not (Text[I] in ['0'..'9', '-', '+', '.', 'e', 'E']) then Exit;
  try
    Val(Text, Amount, Code);
    { converting an Extended that is too large would only fail later, far from here }
    if (Code <> 0) or not (Abs(Amount) <= 1.7976931348623157e308) then Exit;
    Number := Amount;
    Result := True;
  except
    on EMathError do Result := False; { e.g. 1e99999 }
  end;
end;

{ kept apart from the ones below: a local string costs a try/finally on every call, even when unused }
function TextCellToInt(Cell: PDbCell): Int64;
var
  Code: Integer;
  Text: string;
  Number: Double;
begin
  SetString(Text, Cell^.Data, Cell^.Len);
  Val(Text, Result, Code);
  if Code <> 0 then
  begin
    if not TryTextToFloat(Text, Number) or (Abs(Number) > 9.2e18) then
      raise EDb.Create(0, '', 'Database value is not an integer: ' + Text);
    Result := Round(Number);
  end;
end;

function TextCellToFloat(Cell: PDbCell): Double;
var
  Text: string;
begin
  SetString(Text, Cell^.Data, Cell^.Len);
  if not TryTextToFloat(Text, Result) then
    raise EDb.Create(0, '', 'Database value is not a number: ' + Text);
end;

function CellToInt(Cell: PDbCell): Int64;
begin
  case Cell^.Kind of
    dkNull: Result := 0;
    dkInt, dkUInt, dkBool: Result := Cell^.Int;
    dkFloat, dkDate, dkDateTime, dkTime: Result := Round(Cell^.Float);
  else
    Result := TextCellToInt(Cell);
  end;
end;

function CellToFloat(Cell: PDbCell): Double;
begin
  case Cell^.Kind of
    dkNull: Result := 0;
    dkInt, dkBool: Result := Cell^.Int;
    dkUInt: Result := QWord(Cell^.Int);
    dkFloat, dkDate, dkDateTime, dkTime: Result := Cell^.Float;
  else
    Result := TextCellToFloat(Cell);
  end;
end;

{ the shortest text that converts back to the same value }
function FloatText(Number: Double): string;
var
  Settings: TFormatSettings;
  Back: Double;
  Code: Integer;
begin
  Settings := DefaultFormatSettings;
  Settings.DecimalSeparator := '.';
  Result := FloatToStrF(Number, ffGeneral, 15, 0, Settings);
  if Abs(Number) >= 1e300 then Exit(FloatToStrF(Number, ffGeneral, 17, 0, Settings));
  Val(Result, Back, Code);
  if Back <> Number then Result := FloatToStrF(Number, ffGeneral, 17, 0, Settings);
end;

procedure SplitDateTime(Number: Double; out Days: Integer; out Micros: Int64; Snap: Boolean);
const
  DayMicros = Int64(86400000000);
var
  Remainder: Int64;
begin
  Days := Trunc(Number);
  Micros := Round(Abs(Number - Days) * DayMicros);
  if Snap then
  begin
    Remainder := (Micros + 1) mod 1000;
    if Remainder <= 2 then Micros := Micros + 1 - Remainder;
  end;
  if Micros >= DayMicros then
  begin
    Dec(Micros, DayMicros);
    Inc(Days);
  end;
end;

{ .5 -> '.500', .123456 -> '.123456', 0 -> '' }
function FractionText(Micros: Int64): string;
begin
  Micros := Micros mod 1000000;
  if Micros = 0 then Exit('');
  if Micros mod 1000 = 0 then Result := '.' + Copy(IntToStr(1000 + Micros div 1000), 2, 3)
  else Result := '.' + Copy(IntToStr(1000000 + Micros), 2, 6);
end;

function ClockText(Micros: Int64): string;
var
  Size: Integer;
begin
  Size := Micros div 1000000;
  Result := Format('%.2d:%.2d:%.2d', [Size div 3600, Size div 60 mod 60, Size mod 60]) + FractionText(Micros);
end;

function CellToText(Cell: PDbCell): string;
var
  Days: Integer;
  Micros: Int64;
begin
  case Cell^.Kind of
    dkNull: Result := '';
    dkInt, dkBool: Result := IntToStr(Cell^.Int);
    dkUInt: Result := UIntToStr(QWord(Cell^.Int));
    dkFloat: Result := FloatText(Cell^.Float);
    dkDate: Result := FormatDateTime('yyyy-mm-dd', Cell^.Float);
    dkDateTime:
      begin
        SplitDateTime(Cell^.Float, Days, Micros, False);
        Result := FormatDateTime('yyyy-mm-dd', Days) + ' ' + ClockText(Micros);
      end;
    dkTime: { TIME ranges from -838 to 838 hours }
      begin
        SplitDateTime(Abs(Cell^.Float), Days, Micros, False);
        Result := ClockText(Int64(Days) * 86400000000 + Micros);
        if Cell^.Float < 0 then Result := '-' + Result;
      end;
  else
    SetString(Result, Cell^.Data, Cell^.Len);
  end;
end;

function TextToMoney(Cursor: PChar; Len: SizeInt): Int64;
var
  Stop: PChar;
  Neg, Up: Boolean;
  Dec: Integer;
begin
  Stop := Cursor + Len;
  Neg := (Cursor < Stop) and (Cursor^ = '-');
  if (Cursor < Stop) and (Cursor^ in ['-', '+']) then Inc(Cursor);
  if Cursor = Stop then raise EConvertError.Create('Invalid decimal value');
  Result := 0;
  Dec := -1;
  Up := False;
  while Cursor < Stop do
  begin
    case Cursor^ of
      '.': if Dec >= 0 then raise EConvertError.Create('Invalid decimal value') else Dec := 0;
      '0'..'9':
        if Dec < 4 then
        begin
          if Result > (High(Int64) - 9) div 10 then
            raise ERangeError.Create('Value does not fit in Currency');
          Result := Result * 10 + Ord(Cursor^) - 48;
          if Dec >= 0 then Inc(Dec);
        end
        else
        begin
          if Dec = 4 then Up := Cursor^ >= '5';
          Inc(Dec);
        end;
    else
      raise EConvertError.Create('Invalid decimal value');
    end;
    Inc(Cursor);
  end;
  if Dec < 0 then Dec := 0;
  while Dec < 4 do
  begin
    if Result > High(Int64) div 10 then
      raise ERangeError.Create('Value does not fit in Currency');
    Result := Result * 10;
    Inc(Dec);
  end;
  if Up then Inc(Result);
  if Neg then Result := -Result;
end;

function MoneyToText(Value: Int64): string;
var
  Count: QWord;
  FileName: string;
begin
  if Value < 0 then Count := QWord(-(Value + 1)) + 1 else Count := Value;
  FileName := IntToStr(10000 + Int64(Count mod 10000));
  Result := UIntToStr(Count div 10000) + '.' + Copy(FileName, 2, 4);
  if Value < 0 then Result := '-' + Result;
end;

function FixedMoney(Value: Int64; Decimals: Integer): string;
const
  Unit_: array[0..4] of Int64 = (10000, 1000, 100, 10, 1);
var
  Remainder: Int64;
begin
  if Decimals > 4 then Decimals := 4;
  Remainder := Unit_[Decimals];
  if Value < 0 then Value := (Value - Remainder div 2) div Remainder * Remainder else Value := (Value + Remainder div 2) div Remainder * Remainder;
  Result := MoneyToText(Value);
  SetLength(Result, Length(Result) - 4 + Decimals);
  if Decimals = 0 then SetLength(Result, Length(Result) - 1);
end;

function CellToMoney(Cell: PDbCell): Int64;
const
  Top = High(Int64) div 10000;

  procedure Overflow;
  begin
    raise ERangeError.Create('Value does not fit in Currency');
  end;

begin
  case Cell^.Kind of
    dkNull: Result := 0;
    dkInt, dkUInt, dkBool:
      begin
        if (Cell^.Int > Top) or (Cell^.Int < -Top) or ((Cell^.Kind = dkUInt) and (Cell^.Int < 0)) then Overflow;
        Result := Cell^.Int * 10000;
      end;
    dkFloat:
      begin
        if not (Abs(Cell^.Float) <= Top) then Overflow;
        Result := Round(Cell^.Float * 10000);
      end;
  else
    Result := TextToMoney(Cell^.Data, Cell^.Len);
  end;
end;

function CellToValue(Cell: PDbCell): TDbValue;
begin
  Result.Kind := Cell^.Kind;
  Result.Int := 0;
  Result.Float := 0;
  Result.Text := '';
  case Cell^.Kind of
    dkInt, dkUInt, dkBool: Result.Int := Cell^.Int;
    dkFloat, dkDate, dkDateTime, dkTime: Result.Float := Cell^.Float;
    dkDecimal, dkText, dkJson, dkBlob: SetString(Result.Text, Cell^.Data, Cell^.Len);
  end;
end;

{ TDbStmt }

destructor TDbStmt.Destroy;
begin
  Map.Free;
  inherited Destroy;
end;

procedure TDbStmt.ColumnsChanged;
begin
  FreeAndNil(Map);
  MapKey := nil;
end;

procedure TDbSink.Start(Stmt: TDbStmt);
begin
end;

{ ==== database schema: start ==== }

{ TDbConn }

procedure TDbConn.SetReadTimeout(Ms: Integer);
begin
end;

{ TTableDef }

destructor TTableDef.Destroy;
var
  I: Integer;
begin
  for I := 0 to FCount - 1 do FCommands[I].Free;
  inherited Destroy;
end;

function TTableDef.GetCommand(Index: Integer): TTableCommand;
begin
  Result := FCommands[Index];
end;

procedure TTableDef.Add(TableCommand: TTableCommand);
begin
  if IsBuilt then
  begin
    TableCommand.Free;
    raise EDb.Create(0, '', 'The table ' + TableName + ' has already been saved. To continue, call Schema.Table(''' + TableName + ''')');
  end;
  TableCommand.Table := Self;
  if FCount = Length(FCommands) then SetLength(FCommands, FCount * 2 + 8);
  FCommands[FCount] := TableCommand;
  Inc(FCount);
end;

function TTableDef.IndexNameFor(const Cols: array of string; const Suffix: string): string;
const
  MaxName = 64;
var
  I: Integer;
  Hash: Cardinal;
begin
  Result := TableName;
  for I := 0 to High(Cols) do Result := Result + '_' + Cols[I];
  Result := LowerCase(Result + '_' + Suffix);
  if Length(Result) <= MaxName then Exit;
  Hash := 2166136261;
  {$push}{$Q-}{$R-}
  for I := 1 to Length(Result) do Hash := (Hash xor Ord(Result[I])) * 16777619;
  {$pop}
  Result := Copy(Result, 1, MaxName - Length(Suffix) - 10) + '_' + LowerCase(IntToHex(Hash, 8)) + '_' + Suffix;
end;

{ TColumnDef }

function TColumnDef.Nullable(Flag: Boolean): TColumnDef;
begin
  if Flag then NullState := tsYes else NullState := tsNo;
  Result := Self;
end;

function TColumnDef.Default(const Value: TDbValue): TColumnDef;
begin
  HasDefault := True;
  DefaultExpr := '';
  DefaultValue := Value;
  Result := Self;
end;

function TColumnDef.Default(const RawSql: TRawSql): TColumnDef;
begin
  HasDefault := True;
  DefaultExpr := RawSql.Sql;
  Result := Self;
end;

function TColumnDef.Unsigned: TColumnDef;
begin
  IsUnsigned := True;
  Result := Self;
end;

function TColumnDef.AutoIncrement: TColumnDef;
begin
  IsAutoIncrement := True;
  Result := Self;
end;

function TColumnDef.From(Value: Int64): TColumnDef;
begin
  StartValue := Value;
  Result := Self;
end;

function TColumnDef.First: TColumnDef;
begin
  IsFirst := True;
  Result := Self;
end;

function TColumnDef.After(const Col: string): TColumnDef;
begin
  AfterCol := Col;
  Result := Self;
end;

function TColumnDef.Charset(const Text: string): TColumnDef;
begin
  CharsetName := Text;
  Result := Self;
end;

function TColumnDef.Collation(const Text: string): TColumnDef;
begin
  CollationName := Text;
  Result := Self;
end;

function TColumnDef.Comment(const Text: string): TColumnDef;
begin
  CommentText := Text;
  HasComment := True;
  Result := Self;
end;

function TColumnDef.UseCurrent: TColumnDef;
begin
  CurrentDefault := True;
  Result := Self;
end;

function TColumnDef.UseCurrentOnUpdate: TColumnDef;
begin
  CurrentOnUpdate := True;
  Result := Self;
end;

function TColumnDef.StoredAs(const Expr: string): TColumnDef;
begin
  StoredExpr := Expr;
  Result := Self;
end;

function TColumnDef.VirtualAs(const Expr: string): TColumnDef;
begin
  VirtualExpr := Expr;
  Result := Self;
end;

function TColumnDef.Invisible: TColumnDef;
begin
  IsInvisible := True;
  Result := Self;
end;

function TColumnDef.Change: TColumnDef;
begin
  IsChange := True;
  Result := Self;
end;

function SetIndex(Column: TColumnDef; Kind: TIndexKind; Flag: Boolean; const Name: string): TColumnDef;
begin
  if Flag then Column.IndexState[Kind] := tsYes else Column.IndexState[Kind] := tsNo;
  Column.IndexName[Kind] := Name;
  Result := Column;
end;

function TColumnDef.Primary(Flag: Boolean): TColumnDef;
begin
  Result := SetIndex(Self, ikPrimary, Flag, '');
end;

function TColumnDef.Unique(const Name_: string): TColumnDef;
begin
  Result := SetIndex(Self, ikUnique, True, Name_);
end;

function TColumnDef.Unique(Flag: Boolean): TColumnDef;
begin
  Result := SetIndex(Self, ikUnique, Flag, '');
end;

function TColumnDef.Index(const Name_: string): TColumnDef;
begin
  Result := SetIndex(Self, ikIndex, True, Name_);
end;

function TColumnDef.Index(Flag: Boolean): TColumnDef;
begin
  Result := SetIndex(Self, ikIndex, Flag, '');
end;

function TColumnDef.FullText(const Name_: string): TColumnDef;
begin
  Result := SetIndex(Self, ikFullText, True, Name_);
end;

function TColumnDef.FullText(Flag: Boolean): TColumnDef;
begin
  Result := SetIndex(Self, ikFullText, Flag, '');
end;

function TColumnDef.SpatialIndex(const Name_: string): TColumnDef;
begin
  Result := SetIndex(Self, ikSpatial, True, Name_);
end;

function TColumnDef.SpatialIndex(Flag: Boolean): TColumnDef;
begin
  Result := SetIndex(Self, ikSpatial, Flag, '');
end;

function TColumnDef.Instant: TColumnDef;
begin
  AlterAlgorithm := 'instant';
  Result := Self;
end;

function TColumnDef.Lock(const Mode: string): TColumnDef;
begin
  LockMode := Mode;
  Result := Self;
end;

{ customer_id -> customers. Short rule on purpose: a name outside it needs the table in Constrained('...') }
function PluralName(const Text: string): string;
var
  Size: Integer;
begin
  Size := Length(Text);
  if Size < 2 then Exit(Text + 's');
  if (Text[Size] = 'y') and not (Text[Size - 1] in ['a', 'e', 'i', 'o', 'u']) then Exit(Copy(Text, 1, Size - 1) + 'ies');
  if (Size > 3) and (Copy(Text, Size - 2, 3) = 'cao') then Exit(Copy(Text, 1, Size - 2) + 'oes');
  if (Text[Size] in ['s', 'x', 'z']) or (Copy(Text, Size - 1, 2) = 'ch') or (Copy(Text, Size - 1, 2) = 'sh') then Exit(Text + 'es');
  Result := Text + 's';
end;

function TColumnDef.Constrained(const ATable: string; const Column: string; const Name_: string): TForeignDef;
var
  Text, Tail: string;
begin
  Text := ATable;
  if Text = '' then Text := ForeignTable;
  if Text = '' then
  begin
    Tail := '_' + Column;
    if Copy(Name, Length(Name) - Length(Tail) + 1, MaxInt) <> Tail then
      raise EDb.Create(0, '', Table.TableName + '.' + Name + ': provide the table in Constrained(''table'')');
    Text := PluralName(Copy(Name, 1, Length(Name) - Length(Tail)));
  end;
  Result := References(Column, Name_).On(Text);
end;

function TColumnDef.References(const Column: string; const Name_: string): TForeignDef;
begin
  Result := TForeignDef.Create;
  Table.Add(Result);
  SetLength(Result.Columns, 1);
  Result.Columns[0] := Name;
  Result.Name := Name_;
  if Name_ = '' then Result.Name := Table.IndexNameFor([Name], 'foreign');
  Result.References(Column);
end;

{ TIndexDef }

function TIndexDef.Algorithm(const Text: string): TIndexDef;
begin
  Method := Text;
  Result := Self;
end;

function TIndexDef.Inplace: TIndexDef;
begin
  AlterAlgorithm := 'inplace';
  Result := Self;
end;

function TIndexDef.Lock(const Mode: string): TIndexDef;
begin
  LockMode := Mode;
  Result := Self;
end;

{ TForeignDef }

function TForeignDef.References(const Column: string): TForeignDef;
begin
  Result := References([Column]);
end;

function TForeignDef.References(const Cols: array of string): TForeignDef;
var
  I: Integer;
begin
  SetLength(RefColumns, Length(Cols));
  for I := 0 to High(Cols) do RefColumns[I] := Cols[I];
  Result := Self;
end;

function TForeignDef.On(const ATable: string): TForeignDef;
begin
  RefTable := ATable;
  Result := Self;
end;

function RuleOf(const Action: string): string;
begin
  Result := UpperCase(Action);
  if (Result <> 'CASCADE') and (Result <> 'RESTRICT') and (Result <> 'SET NULL') and (Result <> 'NO ACTION') then
    raise EDb.Create(0, '', 'Invalid foreign key action: ' + Action);
end;

function TForeignDef.OnDelete(const Action: string): TForeignDef;
begin
  DeleteRule := RuleOf(Action);
  Result := Self;
end;

function TForeignDef.OnUpdate(const Action: string): TForeignDef;
begin
  UpdateRule := RuleOf(Action);
  Result := Self;
end;

function TForeignDef.CascadeOnDelete: TForeignDef;
begin
  Result := OnDelete('cascade');
end;

function TForeignDef.RestrictOnDelete: TForeignDef;
begin
  Result := OnDelete('restrict');
end;

function TForeignDef.NullOnDelete: TForeignDef;
begin
  Result := OnDelete('set null');
end;

function TForeignDef.NoActionOnDelete: TForeignDef;
begin
  Result := OnDelete('no action');
end;

function TForeignDef.CascadeOnUpdate: TForeignDef;
begin
  Result := OnUpdate('cascade');
end;

function TForeignDef.RestrictOnUpdate: TForeignDef;
begin
  Result := OnUpdate('restrict');
end;

function TForeignDef.NullOnUpdate: TForeignDef;
begin
  Result := OnUpdate('set null');
end;

function TForeignDef.NoActionOnUpdate: TForeignDef;
begin
  Result := OnUpdate('no action');
end;

function TForeignDef.Inplace: TForeignDef;
begin
  AlterAlgorithm := 'inplace';
  Result := Self;
end;

function TForeignDef.Lock(const Mode: string): TForeignDef;
begin
  LockMode := Mode;
  Result := Self;
end;

{ TChangeDef }

function TChangeDef.Instant: TChangeDef;
begin
  AlterAlgorithm := 'instant';
  Result := Self;
end;

function TChangeDef.Lock(const Mode: string): TChangeDef;
begin
  LockMode := Mode;
  Result := Self;
end;

{ TDbDialect: schema }

function TDbDialect.Ident(const Name: string): string;
var
  Character: Char;
begin
  if Name = '' then raise EDb.Create(0, '', 'Empty table, column or index name');
  for Character in Name do
    if not (Character in ['a'..'z', 'A'..'Z', '0'..'9', '_']) then
      raise EDb.Create(0, '', 'Invalid name: ' + Name);
  Result := Quote(Name);
end;

function TDbDialect.DropTableSql(const Name: string; IfExists: Boolean): string;
begin
  Result := 'DROP TABLE ';
  if IfExists then Result := Result + 'IF EXISTS ';
  Result := Result + QuoteAny(Name);
end;

function TDbDialect.DropViewSql(const Name: string): string;
begin
  Result := 'DROP VIEW IF EXISTS ' + QuoteAny(Name);
end;

function TDbDialect.RenameTableSql(const Old, New_: string): string;
begin
  Result := 'ALTER TABLE ' + Ident(Old) + ' RENAME TO ' + Ident(New_);
end;

function TDbDialect.CreateDatabaseSql(const Name: string): string;
begin
  Result := 'CREATE DATABASE ' + Ident(Name);
end;

function TDbDialect.IsUnknownDatabase(E: EDb): Boolean;
begin
  Result := False;
end;

function TDbDialect.DumpSchema(Fetch: TDbFetch): string;
begin
  Result := '';
  raise EDb.Create(0, '', 'schema:dump is not supported on this database');
end;

function TDbDialect.QuoteText(const Text: string): string;
begin
  Result := '''' + StringReplace(Text, '''', '''''', [rfReplaceAll]) + '''';
end;

function TDbDialect.MigrationLockSql(TimeoutSeconds: Integer): string;
begin
  Result := '';
end;

function TDbDialect.MigrationUnlockSql: string;
begin
  Result := '';
end;

function TDbDialect.DisableForeignSql: string;
begin
  Result := '';
end;

function TDbDialect.EnableForeignSql: string;
begin
  Result := '';
end;

{ ==== database schema: end ==== }

{ TDbDialect }

function TDbDialect.Finish(const Sql: string): string;
begin
  Result := Sql;
end;

function TDbDialect.ReturningKey(const QuotedKey: string): string;
begin
  Result := '';
end;

function TDbDialect.SkipLocked: string;
begin
  Result := '';
end;

function TDbDialect.ForUpdate: string;
begin
  Result := ' FOR UPDATE';
end;

function TDbDialect.SharedLock: string;
begin
  Result := ' FOR SHARE';
end;

function TDbDialect.NullSafeEquals(const Col: string): string;
begin
  Result := Col + ' IS NOT DISTINCT FROM ?';
end;

function TDbDialect.EmptyInsert(const QTable: string): string;
begin
  Result := 'INSERT INTO ' + QTable + ' DEFAULT VALUES';
end;

function WithAlias(const QTable, QAlias: string): string;
begin
  Result := QTable;
  if QAlias <> '' then Result := Result + ' AS ' + QAlias;
end;

function TDbDialect.TruncateSql(const QTable: string): string;
begin
  Result := 'TRUNCATE TABLE ' + QTable;
end;

function TDbDialect.UpdateSql(const QTable, QAlias, Joins, Sets, Tail: string): string;
begin
  if Joins <> '' then raise EDb.Create(0, '', 'This database does not accept UPDATE with Join');
  Result := 'UPDATE ' + WithAlias(QTable, QAlias) + ' SET ' + Sets + Tail;
end;

function TDbDialect.DeleteSql(const QTable, QAlias, Joins, Tail: string): string;
begin
  if Joins <> '' then raise EDb.Create(0, '', 'This database does not accept DELETE with Join');
  Result := 'DELETE FROM ' + WithAlias(QTable, QAlias) + Tail;
end;

function TDbDialect.LateralJoin(const Kind, Sub, QAlias: string): string;
begin
  Result := Kind + ' JOIN LATERAL (' + Sub + ') AS ' + QAlias + ' ON TRUE';
end;

function TDbDialect.MaxParams: Integer;
begin
  Result := 30000;
end;

function TDbDialect.BeginSql: string;
begin
  Result := 'BEGIN';
end;

function TDbDialect.Compound(const Sql: string): string;
begin
  Result := '(' + Sql + ')';
end;

function TDbDialect.UnionTail(const Sql, Tail: string): string;
begin
  Result := Sql + Tail;
end;

function TDbDialect.HavingIsWhere(const Cols, Having: string): Boolean;
begin
  Result := False;
end;

function TDbDialect.Operator_(const Op: string): string;
begin
  Result := Op;
end;

destructor TDbDriver.Destroy;
begin
  Dialect.Free;
  inherited Destroy;
end;

procedure RegisterDbDriver(const Name: string; Driver: TDbDriver);
begin
  SetLength(Drivers, Length(Drivers) + 1);
  Drivers[High(Drivers)].Name := Name;
  Drivers[High(Drivers)].Driver := Driver;
end;

function FindDbDriver(const Name: string): TDbDriver;
var
  Entry: TEntry;
begin
  for Entry in Drivers do
    if SameText(Entry.Name, Name) then Exit(Entry.Driver);
  raise EDb.Create(0, '', 'Database driver not registered: ' + Name + ' (is its unit missing from uses?)');
end;

procedure FreeDrivers;
var
  Entry: TEntry;
begin
  for Entry in Drivers do Entry.Driver.Free;
  Drivers := nil;
end;

finalization
  FreeDrivers;

end.
