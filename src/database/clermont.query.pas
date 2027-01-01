{ Query builder:  Db.Table('customers').Where('active', True).OrderBy('name').Get
  Values are always sent as parameters and names are checked; only the Raw methods paste text into the SQL.
  Whatever differs between databases lives in the dialect (Clermont.Db.Driver). }
unit Clermont.Query;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}{$modeswitch typehelpers}{$macro on}

interface

uses
  SysUtils, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Db, Clermont.Db.Driver, Clermont.Pagination;

const
  { Markers inside the SQL being built, replaced at the end:
    this query's table | same with a dot, omitted when there is no join | the outer query's table }
  MarkTable = #1;
  MarkPrefix = #2;
  MarkOuter = #3;

type
  EQuery = class(Exception);
  { Find/First...OrFail and Sole with no row: becomes a 404 }
  ERecordNotFound = Clermont.Contracts.ERecordNotFound;
  EMultipleRecordsFound = class(Exception);

  TRowPairs = array of TDbValues;

  TQueryCore = class;
  TQueryClass = class of TQueryCore;
  TJoinClause = class;

  TOrderCol = record
    Col: string; { empty = expression }
    Desc: Boolean;
  end;

  { Everything that defines the query. Copying the record copies the query. }
  TQueryState = record
    Table: string;             { unquoted; empty = subquery }
    QTable, QAlias: string;
    FromP: TDbValues;
    Cols: string;
    ColsP: TDbValues;
    Distinct: Boolean;
    Joins: string;
    JoinsP: TDbValues;
    Where: string;
    WhereP: TDbValues;
    HasOr, Open: Boolean;
    Group: string;
    GroupP: TDbValues;
    Having: string;
    HavingP: TDbValues;
    Order: string;
    OrderP: TDbValues;
    OrderCols: array of TOrderCol;
    Unions: string;
    UnionsP: TDbValues;
    Limit, Offset: Int64;
    Lock: Byte;                { 1 = update, 2 = share }
    AllRows: Boolean;
  end;

  { The Do... methods are the non-chaining part; the app uses the methods in clermont.fluent.inc }
  TQueryCore = class(TManaged)
  private
    FDepth, FSkipDepth: Integer;
    FSkip: Boolean;
    procedure CheckOpen;
    procedure RunUpdate(const Sets: string; const SetP: TDbValues; out Affected: Int64);
    procedure Wrap(const Fn: string; out Sql: string; out Params: TDbValues);
    function InsertSql(const Cols: TStringArray; const Rows: array of TDbValues; out Params: TDbValues): string;
    function InsertRows(const Rows: array of TDbValues; Ignore: Boolean): Int64;
    procedure Tabulate(const Rows: array of TDbValues; out Cols, QCols: TStringArray; out Data: TRowPairs);
  protected
    FDb: TDatabase;
    { changes the state before building the SQL (global scopes); only called if NeedsPrepare }
    procedure Prepare; virtual;
    function NeedsPrepare: Boolean; virtual;
    { condition without parameters appended at the end (soft delete) }
    function ExtraWhere: string; virtual;
    { quoted column with MarkPrefix, or '' if the name does not belong to this table }
    function OwnColumn(const Name: string): string; virtual;
    { default SELECT }
    function DefaultCols: string; virtual;
    { column for Latest/Oldest and for the default order of Paginate/Chunk }
    function LatestCol: string; virtual;
    function KeyCol: string; virtual;
    procedure CopyFrom(Query: TQueryCore); virtual;
    { quoted column for INSERT }
    function InsertCol(const Name: string): string; virtual;
    { complete what is about to be saved (updated_at...) }
    procedure PrepareUpdate(var Pairs: TDbValues); virtual;
    procedure PrepareUpsert(var Rows: TRowPairs; var Update_: TStringArray); virtual;
    procedure NoRows; virtual;
    function Skipping: Boolean;
    function WhereSql: string;
    function Resolve(const Sql: string; DropPrefix: Boolean = False): string;
    procedure NeedWhere(const What: string);
    function OrderedCols: Integer;
    procedure CursorWhere(const Cursor: TCursor);
  public
    State: TQueryState;
    constructor Create; virtual;
    constructor CreateTable(ADb: TDatabase; const Table: string);

    { ---- building ---- }
    { checks and quotes: 'col', 'table.col', 'col->a->b' }
    function Quote(const Name: string): string;
    procedure Cond(const Bool, Sql: string);
    procedure Param(const AValue: TDbValue);
    { '?' with the value stored, or the SQL itself for Db.Raw }
    function Mark(const AValue: TDbValue): string;
    { subquery ready to paste, with its parameters in Params }
    function Embed(Sub: TQueryCore; out Params: TDbValues): string;
    { wraps the current Where in parentheses so an AND can be added safely }
    procedure Enclose;
    procedure SetFrom(const Table: string);
    procedure DoWhere(const Bool, Col, Op: string; const AValue: TDbValue);
    procedure DoWhereSub(const Bool, Col, Op: string; Sub: TQueryCore);
    procedure DoSubWhere(const Bool: string; Sub: TQueryCore; const Op: string; const AValue: TDbValue);
    procedure DoWherePairs(const Bool: string; const Pairs: array of TDbValue);
    procedure DoWhereNot(const Bool, Col, Op: string; const AValue: TDbValue);
    procedure DoWhereMany(const Bool: string; const Cols: array of string; const Op: string; const AValue: TDbValue;
      const Glue: string; Negate: Boolean);
    procedure DoWhereIn(const Bool, Col: string; const Values: array of TDbValue; Negate: Boolean);
    { Expr = ready SQL, in place of the column }
    procedure DoWhereInExpr(const Bool, Expr: string; const Values: array of TDbValue; Negate: Boolean);
    procedure DoWhereInSub(const Bool, Col: string; Sub: TQueryCore; Negate: Boolean);
    procedure DoWhereInJson(const Bool, Col: string; List: TJson; Negate: Boolean);
    procedure DoWhereNull(const Bool, Col: string; Negate: Boolean);
    procedure DoBetween(const Bool, Col: string; const Lowest, Highest: TDbValue; Negate: Boolean);
    procedure DoBetween(const Bool, Col: string; const Range: array of TDbValue; Negate: Boolean);
    procedure DoBetweenColumns(const Bool, Col: string; const Range: array of string; Negate: Boolean);
    procedure DoValueBetween(const Bool: string; const AValue: TDbValue; const Range: array of string; Negate: Boolean);
    procedure DoNullSafe(const Bool, Col: string; const AValue: TDbValue);
    procedure DoWhereDate(const Bool: string; Part: TDatePart; const Col, Op: string; const AValue: TDbValue);
    procedure DoWhereNow(const Bool, Col, Op: string);
    procedure DoWhereToday(const Bool, Col, Op: string);
    procedure DoWhereColumn(const Bool, Left, Op, Right: string);
    procedure DoExists(const Bool: string; Sub: TQueryCore; Negate: Boolean);
    procedure DoLike(const Bool, Col, Text: string; Negate, CaseSensitive: Boolean);
    procedure DoContains(const Bool, Col, Text: string);
    procedure DoJsonContains(const Bool, Col: string; const AValue: TDbValue; Negate: Boolean);
    procedure DoJsonContains(const Bool, Col: string; const Values: array of TDbValue; Negate: Boolean);
    procedure DoJsonKey(const Bool, Col: string; Negate: Boolean);
    procedure DoJsonLength(const Bool, Col, Op: string; const AValue: TDbValue);
    procedure DoFullText(const Bool: string; const Cols: array of string; const Text, Mode: string);
    procedure DoRaw(const Bool, Sql: string; const Values: array of TDbValue);
    procedure DoGroup(const Bool: string; Negate: Boolean);
    procedure DoEndGroup;
    procedure DoWhen(Condition: Boolean);
    procedure DoSelect(const Cols: array of string; Add: Boolean);
    procedure DoSelectRaw(const Sql: string; const Values: array of TDbValue);
    procedure DoSelectSub(Sub: TQueryCore; const Alias_: string);
    procedure DoDistinct;
    procedure DoJoin(const Kind, Table, Left, Op, Right: string);
    procedure DoJoinClause(const Kind, Table: string; On_: TJoinClause);
    procedure DoJoinSub(const Kind: string; Sub: TQueryCore; const Alias_: string; On_: TJoinClause);
    procedure DoCrossJoin(const Table: string);
    procedure DoLateral(const Kind: string; Sub: TQueryCore; const Alias_: string);
    procedure DoUnion(Query: TQueryCore; All: Boolean);
    procedure DoOrder(const Col: string; Desc: Boolean);
    procedure DoOrder(const Col, Direction: string);
    procedure DoOrderSub(Sub: TQueryCore; Desc: Boolean);
    procedure DoOrderRaw(const Sql: string; const Values: array of TDbValue);
    procedure DoLatest(const Col: string; Desc: Boolean);
    procedure DoRandom(Seed: Int64);
    procedure DoInOrderOf(const Col: string; const Values: array of TDbValue);
    procedure DoReorder;
    procedure DoReorder(const Col, Direction: string);
    procedure DoGroupBy(const Cols: array of string);
    procedure DoGroupByRaw(const Sql: string; const Values: array of TDbValue);
    procedure DoHaving(const Bool, Col, Op: string; const AValue: TDbValue);
    procedure DoHavingRaw(const Bool, Sql: string; const Values: array of TDbValue);
    procedure DoHavingBetween(const Bool, Col: string; const Left, Right: TDbValue);
    procedure DoHavingNull(const Bool, Col: string; Negate: Boolean);
    procedure DoLimit(Limit: Int64);
    procedure DoOffset(Offset: Int64);
    procedure DoForPage(Page: Int64; PerPage: Integer);
    procedure DoLock(Update_: Boolean);
    procedure DoAllRows;
    { finished SELECT. Empty Cols = the selected ones }
    function Build(const Cols: string; out Params: TDbValues): string;
    function CloneCore: TQueryCore;
    procedure Run(Sink: TDbSink; const Cols: string = '');

    { ---- debugging ---- }
    function ToSql: string;
    function GetBindings: TDbValues;
    { with the values in place of the ?; for viewing only }
    function ToRawSql: string;
    procedure Dump;
    { prints and stops the request }
    procedure DD;

    { ---- aggregates ---- }
    function Aggregate(const Fn, Col: string): TDbValue;
    function Count(const Col: string = '*'): Int64;
    function Sum(const Col: string): Double;
    { exact sum, for money }
    function SumMoney(const Col: string): Currency;
    function Avg(const Col: string): Double;
    function Max(const Col: string): TDbValue;
    function Min(const Col: string): TDbValue;
    function Exists: Boolean;
    function DoesntExist: Boolean;
    { one column of the first row; null if there is none }
    function Value(const Col: string): TDbValue;
    function ValueOrFail(const Col: string): TDbValue;
    { requires exactly one row }
    function SoleValue(const Col: string): TDbValue;
    function Pluck(const Col: string): TDbValues;
    { object (key: value) }
    function Pluck(const Col, Key: string): TJson;
    function Implode(const Col, Glue: string): string;

    { ---- writes, straight to the database ---- }
    { Insert(['name', 'Anna', 'votes', 0]) }
    function Insert(const Pairs: array of TDbValue): Boolean;
    { several rows: Insert([['name', 'Anna'], ['name', 'Beth']]) }
    function Insert(const Rows: array of TDbValues): Boolean;
    { object or array of objects }
    function Insert(Data: TJson): Boolean;
    function InsertGetId(const Pairs: array of TDbValue): Int64;
    { rows written; duplicates are ignored }
    function InsertOrIgnore(const Pairs: array of TDbValue): Int64;
    function InsertOrIgnore(const Rows: array of TDbValues): Int64;
    function InsertUsing(const Cols: array of string; Sub: TQueryCore): Int64;
    { inserts or updates the Update_ columns (empty = all non-key columns) }
    function Upsert(const Rows: array of TDbValues; const UniqueBy, Update_: array of string): Int64;
    function Upsert(const Rows: array of TDbValues; const UniqueBy: array of string): Int64;
    { Update(['votes', Db.Raw('votes + 1'), 'options->theme', 'blue']). Without Where, requires AllRows }
    function Update(const Values: array of TDbValue): Int64;
    function Update(Data: TJson): Int64;
    function UpdateOrInsert(const Attributes, Values: array of TDbValue): Boolean;
    function Increment(const Col: string): Int64;
    function Increment(const Col: string; const By: TDbValue): Int64;
    function Increment(const Col: string; const By: TDbValue; const Extra: array of TDbValue): Int64;
    function Decrement(const Col: string): Int64;
    function Decrement(const Col: string; const By: TDbValue): Int64;
    function Decrement(const Col: string; const By: TDbValue; const Extra: array of TDbValue): Int64;
    function IncrementEach(const Cols: array of TDbValue): Int64;
    function DecrementEach(const Cols: array of TDbValue): Int64;
    function Delete: Int64; virtual;
    procedure Truncate;
    property Database: TDatabase read FDb;
  end;

  { Join conditions: JoinOn('customers.id', 'orders.customer_id').Where('orders.paid', True) }
  TJoinClause = class(TQueryCore)
  public
    function On_(const Left, Right: string): TJoinClause;
    function On_(const Left, Op, Right: string): TJoinClause;
    function OrOn(const Left, Right: string): TJoinClause;
    function OrOn(const Left, Op, Right: string): TJoinClause;
    function Where(const Col: string; const AValue: TDbValue): TJoinClause;
    function Where(const Col, Op: string; const AValue: TDbValue): TJoinClause;
    function OrWhere(const Col: string; const AValue: TDbValue): TJoinClause;
    function OrWhere(const Col, Op: string; const AValue: TDbValue): TJoinClause;
    function WhereIn(const Col: string; const Values: array of TDbValue): TJoinClause;
    function WhereNull(const Col: string): TJoinClause;
    function WhereNotNull(const Col: string): TJoinClause;
    function WhereRaw(const Sql: string; const Values: array of TDbValue): TJoinClause;
  end;

  TBuilder = class;
  TRowsProc = procedure(Rows: TJson);
  TRowsMethod = procedure(Rows: TJson) of object;
  TRowProc = procedure(Row: TJson);
  TRowMethod = procedure(Row: TJson) of object;
  TBuilderProc = procedure(Query: TBuilder);

  { Iterates in chunks: each chunk's memory is freed when the next one starts, including whatever
    the loop body created. Do not keep the rows after the loop. }
  TChunkReader = class
  private
    FBase: TQueryCore;
    FSize: Integer;
    FCol: string;
    FDesc, FById, FDone, FOpen: Boolean;
    FLast: TDbValue;
    FOffset, FMax: Int64;
    FOuter: TScope;
  public
    constructor Create(Base: TQueryCore; Size: Integer; const Col: string; Desc: Boolean);
    destructor Destroy; override;
    { opens the chunk's scope and returns its query; nil = done }
    function Next: TQueryCore;
    { the reader reports how many rows came back and the key of the last one }
    procedure Fetched(Count: Integer; const LastKey: TDbValue);
    property Column: string read FCol;
  end;

  TRowEnumerator = class
  private
    FReader: TChunkReader;
    FRow: TJson;
  public
    constructor Create(Reader: TChunkReader);
    destructor Destroy; override;
    function MoveNext: Boolean;
    property Current: TJson read FRow;
  end;
  TLazyRows = class(TManaged)
  private
    FBase: TBuilder;
    FSize: Integer;
    FCol: string;
    FDesc: Boolean;
  public
    function GetEnumerator: TRowEnumerator;
  end;

  {$define FLUENT_DECL}
  {$define QFN:=function}
  {$define QSELF:=TBuilder}

  { Query without a model. Rows are TJson objects }
  TBuilder = class(TQueryCore)
  public
    {$i clermont.fluent.inc}
    { applies a procedure that adjusts the query }
    function Tap(Proc: TBuilderProc): TBuilder;
    function Clone: TBuilder;
    function Get: TJson;
    { same as Get, straight to JSON text: the fastest way to build listings }
    function ToJson: string;
    { nil if not found }
    function First: TJson;
    function FirstOrFail: TJson;
    function Find(const Id: TDbValue): TJson;
    function Sole: TJson;
    function Paginate(PerPage: Integer = 15): TLengthAwarePaginator;
    function Paginate(PerPage: Integer; Page: Int64; const PageName: string = 'page'): TLengthAwarePaginator;
    function SimplePaginate(PerPage: Integer = 15): TPaginator;
    function SimplePaginate(PerPage: Integer; Page: Int64; const PageName: string = 'page'): TPaginator;
    { requires OrderBy on a column without duplicates; without OrderBy, uses id }
    function CursorPaginate(PerPage: Integer = 15): TCursorPaginator;
    function CursorPaginate(PerPage: Integer; const Cursor: string; const CursorName: string = 'cursor'): TCursorPaginator;
    { Without OrderBy, iterates by key }
    procedure Chunk(Size: Integer; Proc: TRowsProc);
    procedure Chunk(Size: Integer; Proc: TRowsMethod);
    { safe even if Proc changes the filtered rows }
    procedure ChunkById(Size: Integer; Proc: TRowsProc; const Col: string = 'id');
    procedure ChunkById(Size: Integer; Proc: TRowsMethod; const Col: string = 'id');
    procedure Each(Proc: TRowProc; Size: Integer = 1000);
    procedure Each(Proc: TRowMethod; Size: Integer = 1000);
    { for Row in Db.Table('logs').Lazy do ... }
    function Lazy(Size: Integer = 1000): TLazyRows;
    function LazyById(Size: Integer = 1000; const Col: string = 'id'): TLazyRows;
    function LazyByIdDesc(Size: Integer = 1000; const Col: string = 'id'): TLazyRows;
  end;
  {$undef FLUENT_DECL}

  { Db.Table needs this unit in uses }
  TDatabaseQueries = class helper for TDatabase
    { 'customers' or 'customers as c' }
    function Table(const Name: string): TBuilder;
    function FromSub(Sub: TQueryCore; const Alias_: string): TBuilder;
  end;

  TColMode = (cmSkip, cmPlain, cmBool, cmDate, cmDateTime, cmFormat, cmText, cmDecimal, cmEnum);
  TColJson = record
    Prefix: string;
    Mode: TColMode;
    Format: string;
    Decimals: Integer;
    Names: TStringArray; { cmEnum }
  end;
  { Rows straight to JSON text, with no objects in between }
  TTextSink = class(TDbSink)
  private
    FMap: TObject;
  protected
    { who does the mapping; tells apart the maps cached in the prepared statement }
    function MapKey: Pointer; virtual;
    procedure Describe(const Col: TDbColumn; var ColumnJson: TColJson); virtual;
  public
    Writer: TJsonWriter;
    Rows: Integer;
    procedure Start(Stmt: TDbStmt); override;
    procedure Row(Cells: PDbCell); override;
  end;

function JoinOn(const Left, Right: string): TJoinClause;
function JoinOn(const Left, Op, Right: string): TJoinClause;
function JoinOn: TJoinClause;
{ letters, digits and _ }
procedure CheckName(const Text: string);
function QuoteName(Dialect: TDbDialect; const Text: string): string;
function EscapeLike(const Text: string): string;
function JsonToDb(Json: TJson): TDbValue;
{ {"a": 1} becomes ['a', 1] }
function JsonToPairs(Json: TJson): TDbValues;
procedure AddParams(var Params: TDbValues; const More: array of TDbValue);
{ numbers as numbers, everything else as text; null comes first }
function CompareDbValues(const Left, Right: TDbValue): Integer;
{ "name as alias" -> parts }
procedure SplitAlias(const Text: string; out Name, Alias_: string);

implementation

procedure CheckName(const Text: string);
var
  Character: Char;
begin
  if Text = '' then raise EQuery.Create('Empty column or table name');
  for Character in Text do
    if not (Character in ['a'..'z', 'A'..'Z', '0'..'9', '_']) then
      raise EQuery.Create('Invalid column or table name: ' + Text);
end;

function QuoteName(Dialect: TDbDialect; const Text: string): string;
begin
  CheckName(Text);
  Result := Dialect.Quote(Text);
end;

{ 'table' or 'database.table' }
function QuoteTable(Dialect: TDbDialect; const Text: string): string;
var
  Position: Integer;
begin
  Position := Pos('.', Text);
  if Position = 0 then Result := QuoteName(Dialect, Text)
  else Result := QuoteName(Dialect, Copy(Text, 1, Position - 1)) + '.' + QuoteName(Dialect, Copy(Text, Position + 1, MaxInt));
end;

procedure SplitAlias(const Text: string; out Name, Alias_: string);
var
  Position: Integer;
begin
  Position := Pos(' as ', LowerCase(Text));
  if Position = 0 then
  begin
    Name := Text;
    Alias_ := '';
  end
  else
  begin
    Name := Trim(Copy(Text, 1, Position - 1));
    Alias_ := Trim(Copy(Text, Position + 4, MaxInt));
    CheckName(Alias_);
  end;
end;

function EscapeLike(const Text: string): string;
var
  Character: Char;
begin
  Result := '';
  for Character in Text do
  begin
    if Character in ['%', '_', '\'] then Result := Result + '\';
    Result := Result + Character;
  end;
end;

procedure AddParams(var Params: TDbValues; const More: array of TDbValue);
var
  I, Size: Integer;
begin
  if Length(More) = 0 then Exit;
  Size := Length(Params);
  SetLength(Params, Size + Length(More));
  for I := 0 to High(More) do Params[Size + I] := More[I];
end;

function JsonToDb(Json: TJson): TDbValue;
var
  Index: Int64;
begin
  if Json = nil then Exit(DbNull);
  case Json.Kind of
    jkNull: Result := DbNull;
    jkBool: Result := Json.AsBool;
    jkNumber:
      if Json.TryInt(Index) then Result := Index
      else
      begin
        Result := Json.AsString;
        { with an exponent, only Double can parse it }
        if Pos('E', UpperCase(Result.Text)) > 0 then
        begin
          if not Json.TryFloat(Result.Float) then raise EHttp.Create(422, 'Invalid number: ' + Copy(Json.AsString, 1, 40));
          Result.Kind := dkFloat;
          Result.Text := '';
        end
        else
          Result.Kind := dkDecimal;
      end;
    jkString: Result := Json.AsString;
  else
    Result := Json.AsString;
    Result.Kind := dkJson;
  end;
end;

function JsonToPairs(Json: TJson): TDbValues;
var
  Child: TJson;
  Count: Integer;
begin
  Result := nil;
  if (Json = nil) or (Json.Kind <> jkObject) then raise EQuery.Create('Expected a JSON object with the fields');
  SetLength(Result, Json.Count * 2);
  Child := Json.First;
  Count := 0;
  while Child <> nil do
  begin
    Result[Count] := Child.Key;
    Result[Count + 1] := JsonToDb(Child);
    Inc(Count, 2);
    Child := Child.Next;
  end;
end;

function CompareDbValues(const Left, Right: TDbValue): Integer;
const
  Numbers = [dkInt, dkUInt, dkBool, dkFloat, dkDecimal, dkDate, dkDateTime, dkTime];
var
  Float, Number: Double;
begin
  if Left.IsNull or Right.IsNull then Exit(Ord(Right.IsNull) - Ord(Left.IsNull));
  if (Left.Kind in [dkInt, dkBool]) and (Right.Kind in [dkInt, dkBool]) then
  begin
    if Left.Int < Right.Int then Result := -1 else Result := Ord(Left.Int > Right.Int);
    Exit;
  end;
  if (Left.Kind in Numbers) and (Right.Kind in Numbers) then
  begin
    Float := Left.AsFloat;
    Number := Right.AsFloat;
    if Float < Number then Result := -1 else Result := Ord(Float > Number);
    Exit;
  end;
  Result := CompareStr(Left.AsText, Right.AsText);
end;

function CheckOp(const Op: string): string;
const
  Ops: array[0..17] of string = ('=', '<>', '!=', '<', '>', '<=', '>=', 'LIKE', 'NOT LIKE', 'LIKE BINARY',
    'REGEXP', 'NOT REGEXP', 'RLIKE', 'NOT RLIKE', '&', '|', '^', '<=>');
var
  Item: string;
begin
  if Op = '=' then Exit(Op);
  Result := UpperCase(Trim(Op));
  for Item in Ops do
    if Item = Result then Exit;
  raise EQuery.Create('Invalid operator: ' + Op);
end;

{ "a->b->c": what follows the first arrow, as a JSON path }
function JsonPath(const Text: string): string;
var
  Part, Rest: string;
  Position: Integer;
  Character: Char;
begin
  Result := '$';
  Rest := Text;
  repeat
    Position := Pos('->', Rest);
    if Position = 0 then
    begin
      Part := Rest;
      Rest := '';
    end
    else
    begin
      Part := Copy(Rest, 1, Position - 1);
      Rest := Copy(Rest, Position + 2, MaxInt);
    end;
    if Part = '' then raise EQuery.Create('Invalid JSON path: ' + Text);
    for Character in Part do
      if not (Character in ['a'..'z', 'A'..'Z', '0'..'9', '_', '-', '[', ']']) then
        raise EQuery.Create('Invalid JSON path: ' + Text);
    Position := Pos('[', Part);
    if Position = 0 then Result := Result + '."' + Part + '"'
    else
    begin { list[0] }
      if Position > 1 then Result := Result + '."' + Copy(Part, 1, Position - 1) + '"';
      Part := Copy(Part, Position, MaxInt);
      while Part <> '' do
      begin
        Position := Pos(']', Part);
        if (Part[1] <> '[') or (Position < 3) or (StrToIntDef(Copy(Part, 2, Position - 2), -1) < 0) then
          raise EQuery.Create('Invalid JSON path: ' + Text);
        Result := Result + '[' + IntToStr(StrToInt(Copy(Part, 2, Position - 2))) + ']';
        Part := Copy(Part, Position + 1, MaxInt);
      end;
    end;
  until Rest = '';
end;

{ splits 'column->path'; False if not JSON }
function SplitJson(const Text: string; out Col, Path: string): Boolean;
var
  Position: Integer;
begin
  Position := Pos('->', Text);
  Result := Position > 0;
  if not Result then Exit;
  Col := Copy(Text, 1, Position - 1);
  Path := JsonPath(Copy(Text, Position + 2, MaxInt));
end;

{ ---------- TQueryCore ---------- }

constructor TQueryCore.Create;
begin
  FDb := Db;
  State.Limit := -1;
end;

constructor TQueryCore.CreateTable(ADb: TDatabase; const Table: string);
begin
  Create;
  FDb := ADb;
  SetFrom(Table);
end;

procedure TQueryCore.SetFrom(const Table: string);
var
  Text: string;
begin
  SplitAlias(Table, State.Table, Text);
  State.QTable := QuoteTable(FDb.Dialect, State.Table);
  if Text <> '' then State.QAlias := FDb.Dialect.Quote(Text) else State.QAlias := '';
end;

procedure TQueryCore.Prepare;
begin
end;

function TQueryCore.NeedsPrepare: Boolean;
begin
  Result := False;
end;

function TQueryCore.ExtraWhere: string;
begin
  Result := '';
end;

function TQueryCore.OwnColumn(const Name: string): string;
begin
  Result := '';
end;

function TQueryCore.DefaultCols: string;
begin
  Result := '*';
end;

function TQueryCore.LatestCol: string;
begin
  Result := 'created_at';
end;

function TQueryCore.KeyCol: string;
begin
  Result := 'id';
end;

function TQueryCore.InsertCol(const Name: string): string;
begin
  Result := QuoteName(FDb.Dialect, Name);
end;

procedure TQueryCore.PrepareUpdate(var Pairs: TDbValues);
begin
end;

procedure TQueryCore.PrepareUpsert(var Rows: TRowPairs; var Update_: TStringArray);
begin
end;

procedure TQueryCore.NoRows;
begin
  raise ERecordNotFound.Create(404, 'Record not found');
end;

procedure TQueryCore.CopyFrom(Query: TQueryCore);
begin
  if Query.FDepth > 0 then raise EQuery.Create('Missing EndGroup');
  FDb := Query.FDb;
  State := Query.State;
end;

function TQueryCore.CloneCore: TQueryCore;
begin
  Result := TQueryClass(ClassType).Create;
  Result.CopyFrom(Self);
end;

{ True = the current method was turned off by When/Unless }
function TQueryCore.Skipping: Boolean;
begin
  if FSkipDepth > 0 then Exit(True);
  Result := FSkip;
  FSkip := False;
end;

function TQueryCore.Quote(const Name: string): string;
var
  Size: Integer;
  Table, Col, Path: string;
begin
  if Pos('->', Name) > 0 then
  begin
    SplitJson(Name, Col, Path);
    Exit(FDb.Dialect.JsonValue(Quote(Col), Path));
  end;
  Size := Length(Name);
  while (Size > 0) and (Name[Size] <> '.') do Dec(Size);
  if Size = 0 then
  begin
    Result := OwnColumn(Name);
    if Result = '' then Result := QuoteName(FDb.Dialect, Name);
    Exit;
  end;
  Table := Copy(Name, 1, Size - 1);
  Col := Copy(Name, Size + 1, MaxInt);
  { the table itself may get another name when it becomes a subquery }
  if SameText(Table, State.Table) and (State.Table <> '') then Table := MarkTable
  else Table := QuoteTable(FDb.Dialect, Table);
  if Col = '*' then Result := Table + '.*'
  else Result := Table + '.' + QuoteName(FDb.Dialect, Col);
end;

procedure TQueryCore.Param(const AValue: TDbValue);
begin
  SetLength(State.WhereP, Length(State.WhereP) + 1);
  State.WhereP[High(State.WhereP)] := AValue;
end;

function TQueryCore.Mark(const AValue: TDbValue): string;
begin
  if AValue.Kind = dkRaw then Exit(AValue.Text);
  Param(AValue);
  Result := '?';
end;

procedure TQueryCore.Cond(const Bool, Sql: string);
begin
  if (State.Where <> '') and not State.Open then
  begin
    State.Where := State.Where + ' ' + Bool + ' ';
    if (FDepth = 0) and (Bool[1] = 'O') then State.HasOr := True;
  end;
  State.Where := State.Where + Sql;
  State.Open := False;
end;

procedure TQueryCore.Enclose;
begin
  if FDepth > 0 then raise EQuery.Create('Missing EndGroup');
  if State.HasOr then State.Where := '(' + State.Where + ')';
  State.HasOr := False;
end;

function TQueryCore.Embed(Sub: TQueryCore; out Params: TDbValues): string;
begin
  if Sub = nil then raise EQuery.Create('Empty subquery');
  if Sub = Self then raise EQuery.Create('A query cannot contain itself');
  Result := Sub.Build('', Params);
  Result := StringReplace(Result, MarkOuter, MarkTable, [rfReplaceAll]);
end;

procedure TQueryCore.DoWhere(const Bool, Col, Op: string; const AValue: TDbValue);
var
  Text, Name, Path: string;
begin
  if Skipping then Exit;
  Text := FDb.Dialect.Operator_(CheckOp(Op));
  if AValue.IsNull then
  begin
    if Text = '=' then DoWhereNull(Bool, Col, False)
    else if (Text = '<>') or (Text = '!=') then DoWhereNull(Bool, Col, True)
    else if Text = '<=>' then DoWhereNull(Bool, Col, False)
    else raise EQuery.Create('Comparison with null: use WhereNull or WhereNotNull');
    Exit;
  end;
  if (AValue.Kind = dkBool) and SplitJson(Col, Name, Path) then
  begin
    Cond(Bool, FDb.Dialect.JsonBool(Quote(Name), Path, Text, AValue.Int <> 0));
    Exit;
  end;
  if Text = '<=>' then
  begin
    DoNullSafe(Bool, Col, AValue);
    Exit;
  end;
  if AValue.Kind = dkRaw then Cond(Bool, Quote(Col) + ' ' + Text + ' ' + AValue.Text)
  else
  begin
    Cond(Bool, Quote(Col) + ' ' + Text + ' ?');
    Param(AValue);
  end;
end;

procedure TQueryCore.DoWhereSub(const Bool, Col, Op: string; Sub: TQueryCore);
var
  Params: TDbValues;
begin
  if Sub = nil then
  begin { in delphi mode, Where('x', '=', nil) lands here }
    DoWhere(Bool, Col, Op, DbNull);
    Exit;
  end;
  if Skipping then Exit;
  Cond(Bool, Quote(Col) + ' ' + FDb.Dialect.Operator_(CheckOp(Op)) + ' (' + Embed(Sub, Params) + ')');
  AddParams(State.WhereP, Params);
end;

procedure TQueryCore.DoSubWhere(const Bool: string; Sub: TQueryCore; const Op: string; const AValue: TDbValue);
var
  Params: TDbValues;
begin
  if Skipping then Exit;
  Cond(Bool, '(' + Embed(Sub, Params) + ') ' + FDb.Dialect.Operator_(CheckOp(Op)) + ' ');
  AddParams(State.WhereP, Params);
  State.Where := State.Where + Mark(AValue);
end;

procedure TQueryCore.DoWherePairs(const Bool: string; const Pairs: array of TDbValue);
var
  Index: Integer;
begin
  if Skipping or (Length(Pairs) = 0) then Exit;
  if Odd(Length(Pairs)) then raise EQuery.Create('Where expects pairs: column, value, column, value...');
  DoGroup(Bool, False);
  Index := 0;
  while Index < High(Pairs) do
  begin
    DoWhere('AND', Pairs[Index].AsText, '=', Pairs[Index + 1]);
    Inc(Index, 2);
  end;
  DoEndGroup;
end;

procedure TQueryCore.DoWhereNot(const Bool, Col, Op: string; const AValue: TDbValue);
begin
  if Skipping then Exit;
  DoGroup(Bool, True);
  DoWhere('AND', Col, Op, AValue);
  DoEndGroup;
end;

procedure TQueryCore.DoWhereMany(const Bool: string; const Cols: array of string; const Op: string; const AValue: TDbValue;
  const Glue: string; Negate: Boolean);
var
  Column: string;
begin
  if Skipping then Exit;
  if Length(Cols) = 0 then raise EQuery.Create('Provide at least one column');
  DoGroup(Bool, Negate);
  for Column in Cols do DoWhere(Glue, Column, Op, AValue);
  DoEndGroup;
end;

function Marks(Count: Integer): string;
var
  I: Integer;
begin
  Result := '';
  SetLength(Result, Count * 3 - 2);
  FillChar(Result[1], Length(Result), ' ');
  for I := 0 to Count - 1 do
  begin
    Result[I * 3 + 1] := '?';
    if I < Count - 1 then Result[I * 3 + 2] := ',';
  end;
end;

procedure TQueryCore.DoWhereIn(const Bool, Col: string; const Values: array of TDbValue; Negate: Boolean);
begin
  if not Skipping then DoWhereInExpr(Bool, Quote(Col), Values, Negate);
end;

procedure TQueryCore.DoWhereInExpr(const Bool, Expr: string; const Values: array of TDbValue; Negate: Boolean);
var
  I, Size, At: Integer;
begin
  if Length(Values) = 0 then
  begin
    if Negate then Cond(Bool, '1 = 1') else Cond(Bool, '0 = 1');
    Exit;
  end;
  { pads to the next power of 2 by repeating the last value: the database sees few
    distinct statements and reuses the prepared ones }
  Size := 1;
  while Size < Length(Values) do Size := Size * 2;
  if Length(State.WhereP) + Size > FDb.Dialect.MaxParams div 2 then Size := Length(Values);
  if Negate then Cond(Bool, Expr + ' NOT IN (' + Marks(Size) + ')') else Cond(Bool, Expr + ' IN (' + Marks(Size) + ')');
  At := Length(State.WhereP);
  SetLength(State.WhereP, At + Size);
  for I := 0 to Size - 1 do
    if I < Length(Values) then State.WhereP[At + I] := Values[I] else State.WhereP[At + I] := Values[High(Values)];
end;

procedure TQueryCore.DoWhereInSub(const Bool, Col: string; Sub: TQueryCore; Negate: Boolean);
var
  Params: TDbValues;
  Op: string;
begin
  if Skipping then Exit;
  if Negate then Op := ' NOT IN (' else Op := ' IN (';
  Cond(Bool, Quote(Col) + Op + Embed(Sub, Params) + ')');
  AddParams(State.WhereP, Params);
end;

procedure TQueryCore.DoWhereInJson(const Bool, Col: string; List: TJson; Negate: Boolean);
var
  Params: TDbValues;
  Child: TJson;
  Number: Integer;
begin
  if Skipping then Exit;
  Params := nil;
  if List <> nil then
  begin
    if List.Kind <> jkArray then raise EQuery.Create('WhereIn expects a JSON array');
    SetLength(Params, List.Count);
    Child := List.First;
    Number := 0;
    while Child <> nil do
    begin
      Params[Number] := JsonToDb(Child);
      Inc(Number);
      Child := Child.Next;
    end;
  end;
  DoWhereIn(Bool, Col, Params, Negate);
end;

procedure TQueryCore.DoWhereNull(const Bool, Col: string; Negate: Boolean);
begin
  if Skipping then Exit;
  if Negate then Cond(Bool, Quote(Col) + ' IS NOT NULL') else Cond(Bool, Quote(Col) + ' IS NULL');
end;

function BetweenOp(Negate: Boolean): string;
begin
  if Negate then Result := ' NOT BETWEEN ' else Result := ' BETWEEN ';
end;

procedure TQueryCore.DoBetween(const Bool, Col: string; const Lowest, Highest: TDbValue; Negate: Boolean);
begin
  if Skipping then Exit;
  Cond(Bool, Quote(Col) + BetweenOp(Negate));
  State.Where := State.Where + Mark(Lowest) + ' AND ';
  State.Where := State.Where + Mark(Highest);
end;

procedure TQueryCore.DoBetween(const Bool, Col: string; const Range: array of TDbValue; Negate: Boolean);
begin
  if Length(Range) <> 2 then raise EQuery.Create('WhereBetween expects two values');
  DoBetween(Bool, Col, Range[0], Range[1], Negate);
end;

procedure TQueryCore.DoBetweenColumns(const Bool, Col: string; const Range: array of string; Negate: Boolean);
begin
  if Skipping then Exit;
  if Length(Range) <> 2 then raise EQuery.Create('WhereBetweenColumns expects two columns');
  Cond(Bool, Quote(Col) + BetweenOp(Negate) + Quote(Range[0]) + ' AND ' + Quote(Range[1]));
end;

procedure TQueryCore.DoValueBetween(const Bool: string; const AValue: TDbValue; const Range: array of string; Negate: Boolean);
begin
  if Skipping then Exit;
  if Length(Range) <> 2 then raise EQuery.Create('WhereValueBetween expects two columns');
  Cond(Bool, '');
  State.Where := State.Where + Mark(AValue) + BetweenOp(Negate) + Quote(Range[0]) + ' AND ' + Quote(Range[1]);
end;

procedure TQueryCore.DoNullSafe(const Bool, Col: string; const AValue: TDbValue);
begin
  if Skipping then Exit;
  Cond(Bool, FDb.Dialect.NullSafeEquals(Quote(Col)));
  Param(AValue);
end;

procedure TQueryCore.DoWhereDate(const Bool: string; Part: TDatePart; const Col, Op: string; const AValue: TDbValue);
var
  Operand: TDbValue;
begin
  if Skipping then Exit;
  Operand := AValue;
  if AValue.Kind in [dkDate, dkDateTime] then
    case Part of
      dpDate: Operand := FormatDateTime('yyyy-mm-dd', AValue.Float);
      dpTime: Operand := FormatDateTime('hh:nn:ss', AValue.Float);
      dpDay: Operand := StrToInt64(FormatDateTime('d', AValue.Float));
      dpMonth: Operand := StrToInt64(FormatDateTime('m', AValue.Float));
      dpYear: Operand := StrToInt64(FormatDateTime('yyyy', AValue.Float));
    end
  else if (Part in [dpDay, dpMonth, dpYear]) and (AValue.Kind = dkText) then Operand := AValue.AsInt;
  if Operand.IsNull then raise EQuery.Create('WhereDate with a null value: use WhereNull');
  Cond(Bool, FDb.Dialect.DatePart(Part, Quote(Col)) + ' ' + FDb.Dialect.Operator_(CheckOp(Op)) + ' ');
  State.Where := State.Where + Mark(Operand);
end;

procedure TQueryCore.DoWhereNow(const Bool, Col, Op: string);
begin
  if Skipping then Exit;
  Cond(Bool, Quote(Col) + ' ' + Op + ' ?');
  Param(AppNow());
end;

procedure TQueryCore.DoWhereToday(const Bool, Col, Op: string);
begin
  DoWhereDate(Bool, dpDate, Col, Op, AppNow());
end;

procedure TQueryCore.DoWhereColumn(const Bool, Left, Op, Right: string);
begin
  if Skipping then Exit;
  Cond(Bool, Quote(Left) + ' ' + FDb.Dialect.Operator_(CheckOp(Op)) + ' ' + Quote(Right));
end;

procedure TQueryCore.DoExists(const Bool: string; Sub: TQueryCore; Negate: Boolean);
var
  Params: TDbValues;
begin
  if Skipping then Exit;
  if Negate then Cond(Bool, 'NOT EXISTS (' + Embed(Sub, Params) + ')')
  else Cond(Bool, 'EXISTS (' + Embed(Sub, Params) + ')');
  AddParams(State.WhereP, Params);
end;

procedure TQueryCore.DoLike(const Bool, Col, Text: string; Negate, CaseSensitive: Boolean);
begin
  if Skipping then Exit;
  Cond(Bool, FDb.Dialect.Like(Quote(Col), Negate, CaseSensitive));
  Param(Text);
end;

procedure TQueryCore.DoContains(const Bool, Col, Text: string);
begin
  DoLike(Bool, Col, '%' + EscapeLike(Text) + '%', False, False);
end;

procedure SplitJsonCol(const Name: string; out Col, Path: string);
begin
  if SplitJson(Name, Col, Path) then Exit;
  Col := Name;
  Path := '$';
end;

function DbToJsonText(const Value: TDbValue): string;
begin
  case Value.Kind of
    dkNull: Result := 'null';
    dkBool: if Value.Int <> 0 then Result := 'true' else Result := 'false';
    dkInt, dkUInt, dkFloat, dkDecimal, dkJson: Result := Value.AsText;
    dkRaw: raise EQuery.Create('Db.Raw is not allowed inside JSON');
  else
    Result := JsonString(Value.AsText);
  end;
end;

procedure TQueryCore.DoJsonContains(const Bool, Col: string; const AValue: TDbValue; Negate: Boolean);
var
  Column, Path, Sql: string;
begin
  if Skipping then Exit;
  SplitJsonCol(Col, Column, Path);
  Sql := FDb.Dialect.JsonContains(Quote(Column), Path);
  if Negate then Sql := 'NOT ' + Sql;
  Cond(Bool, Sql);
  Param(DbToJsonText(AValue));
end;

procedure TQueryCore.DoJsonContains(const Bool, Col: string; const Values: array of TDbValue; Negate: Boolean);
var
  I: Integer;
  Text: string;
  Operand: TDbValue;
begin
  Text := '';
  for I := 0 to High(Values) do
  begin
    if I > 0 then Text := Text + ',';
    Text := Text + DbToJsonText(Values[I]);
  end;
  Operand := '[' + Text + ']';
  Operand.Kind := dkJson;
  DoJsonContains(Bool, Col, Operand, Negate);
end;

procedure TQueryCore.DoJsonKey(const Bool, Col: string; Negate: Boolean);
var
  Column, Path, Sql: string;
begin
  if Skipping then Exit;
  if not SplitJson(Col, Column, Path) then raise EQuery.Create('Use column->key: ' + Col);
  Sql := FDb.Dialect.JsonHasKey(Quote(Column), Path);
  if Negate then Sql := 'NOT ' + Sql;
  Cond(Bool, Sql);
end;

procedure TQueryCore.DoJsonLength(const Bool, Col, Op: string; const AValue: TDbValue);
var
  Column, Path: string;
begin
  if Skipping then Exit;
  SplitJsonCol(Col, Column, Path);
  Cond(Bool, FDb.Dialect.JsonLength(Quote(Column), Path) + ' ' + FDb.Dialect.Operator_(CheckOp(Op)) + ' ');
  State.Where := State.Where + Mark(AValue);
end;

procedure TQueryCore.DoFullText(const Bool: string; const Cols: array of string; const Text, Mode: string);
var
  Column, Line: string;
begin
  if Skipping then Exit;
  Line := '';
  for Column in Cols do
  begin
    if Line <> '' then Line := Line + ', ';
    Line := Line + Quote(Column);
  end;
  if Line = '' then raise EQuery.Create('WhereFullText needs columns');
  Cond(Bool, FDb.Dialect.FullText(Line, Mode));
  Param(Text);
end;

procedure TQueryCore.DoRaw(const Bool, Sql: string; const Values: array of TDbValue);
begin
  if Skipping then Exit;
  Cond(Bool, '(' + Sql + ')');
  AddParams(State.WhereP, Values);
end;

procedure TQueryCore.DoGroup(const Bool: string; Negate: Boolean);
begin
  if Skipping then
  begin
    Inc(FSkipDepth); { skips everything up to the matching EndGroup }
    Exit;
  end;
  if Negate then Cond(Bool, 'NOT (') else Cond(Bool, '(');
  State.Open := True;
  Inc(FDepth);
end;

procedure TQueryCore.DoEndGroup;
begin
  if FSkipDepth > 0 then
  begin
    Dec(FSkipDepth);
    Exit;
  end;
  FSkip := False;
  if FDepth = 0 then raise EQuery.Create('EndGroup without WhereGroup');
  if State.Open then State.Where := State.Where + '1 = 1';
  State.Where := State.Where + ')';
  State.Open := False;
  Dec(FDepth);
end;

procedure TQueryCore.DoWhen(Condition: Boolean);
begin
  if FSkipDepth > 0 then Exit;
  { When(a).When(b).Where(...): Where only runs if both hold }
  FSkip := FSkip or not Condition;
end;

procedure Append(var Line: string; const Item: string);
begin
  if Line <> '' then Line := Line + ', ';
  Line := Line + Item;
end;

procedure TQueryCore.DoSelect(const Cols: array of string; Add: Boolean);
var
  Column, Name, Text: string;
begin
  if Skipping then Exit;
  if not Add then
  begin
    State.Cols := '';
    State.ColsP := nil;
  end;
  for Column in Cols do
  begin
    if Column = '*' then
    begin
      Append(State.Cols, '*');
      Continue;
    end;
    SplitAlias(Column, Name, Text);
    if (Text = '') and (Pos('->', Name) > 0) then
      { the column is named after the path }
      Append(State.Cols, Quote(Name) + ' AS ' + FDb.Dialect.Quote(Name))
    else if Text = '' then Append(State.Cols, Quote(Name))
    else Append(State.Cols, Quote(Name) + ' AS ' + FDb.Dialect.Quote(Text));
  end;
end;

procedure TQueryCore.DoSelectRaw(const Sql: string; const Values: array of TDbValue);
begin
  if Skipping then Exit;
  Append(State.Cols, Sql);
  AddParams(State.ColsP, Values);
end;

procedure TQueryCore.DoSelectSub(Sub: TQueryCore; const Alias_: string);
var
  Params: TDbValues;
  Sql: string;
begin
  if Skipping then Exit;
  Sql := Embed(Sub, Params);
  { keeps the regular columns }
  if State.Cols = '' then State.Cols := DefaultCols;
  if State.Cols = '*' then State.Cols := MarkTable + '.*';
  Append(State.Cols, '(' + Sql + ') AS ' + QuoteName(FDb.Dialect, Alias_));
  AddParams(State.ColsP, Params);
end;

procedure TQueryCore.DoDistinct;
begin
  if not Skipping then State.Distinct := True;
end;

procedure TQueryCore.DoJoin(const Kind, Table, Left, Op, Right: string);
begin
  if Skipping then Exit;
  if (Pos('.', Left) = 0) or (Pos('.', Right) = 0) then
    raise EQuery.Create('In a Join, use table.column');
  DoJoinClause(Kind, Table, JoinOn(Left, Op, Right));
end;

procedure TQueryCore.DoJoinClause(const Kind, Table: string; On_: TJoinClause);
var
  Name, Text, Sql: string;
begin
  if Skipping then Exit;
  SplitAlias(Table, Name, Text);
  Sql := ' ' + Kind + ' JOIN ' + QuoteTable(FDb.Dialect, Name);
  if Text <> '' then Sql := Sql + ' AS ' + FDb.Dialect.Quote(Text);
  if (On_ = nil) or (On_.State.Where = '') then raise EQuery.Create('Join without a condition: use CrossJoin');
  if On_.FDepth > 0 then raise EQuery.Create('Missing EndGroup');
  State.Joins := State.Joins + Sql + ' ON ' + On_.State.Where;
  AddParams(State.JoinsP, On_.State.WhereP);
end;

procedure TQueryCore.DoJoinSub(const Kind: string; Sub: TQueryCore; const Alias_: string; On_: TJoinClause);
var
  Params: TDbValues;
begin
  if Skipping then Exit;
  if (On_ = nil) or (On_.State.Where = '') then raise EQuery.Create('Join without a condition');
  State.Joins := State.Joins + ' ' + Kind + ' JOIN (' + Embed(Sub, Params) + ') AS ' + QuoteName(FDb.Dialect, Alias_) + ' ON ' + On_.State.Where;
  AddParams(State.JoinsP, Params);
  AddParams(State.JoinsP, On_.State.WhereP);
end;

procedure TQueryCore.DoCrossJoin(const Table: string);
var
  Name, Text: string;
begin
  if Skipping then Exit;
  SplitAlias(Table, Name, Text);
  State.Joins := State.Joins + ' CROSS JOIN ' + QuoteTable(FDb.Dialect, Name);
  if Text <> '' then State.Joins := State.Joins + ' AS ' + FDb.Dialect.Quote(Text);
end;

procedure TQueryCore.DoLateral(const Kind: string; Sub: TQueryCore; const Alias_: string);
var
  Params: TDbValues;
begin
  if Skipping then Exit;
  State.Joins := State.Joins + ' ' + FDb.Dialect.LateralJoin(Kind, Embed(Sub, Params), QuoteName(FDb.Dialect, Alias_));
  AddParams(State.JoinsP, Params);
end;

procedure TQueryCore.DoUnion(Query: TQueryCore; All: Boolean);
var
  Params: TDbValues;
  Sql: string;
begin
  if Skipping then Exit;
  Sql := Embed(Query, Params);
  if All then State.Unions := State.Unions + ' UNION ALL ' + FDb.Dialect.Compound(Sql)
  else State.Unions := State.Unions + ' UNION ' + FDb.Dialect.Compound(Sql);
  AddParams(State.UnionsP, Params);
end;

procedure TQueryCore.DoOrder(const Col: string; Desc: Boolean);
var
  Size: Integer;
  Sql: string;
begin
  if Skipping then Exit;
  Sql := Quote(Col);
  if Desc then Sql := Sql + ' DESC';
  Append(State.Order, Sql);
  Size := Length(State.OrderCols);
  SetLength(State.OrderCols, Size + 1);
  State.OrderCols[Size].Col := Col;
  State.OrderCols[Size].Desc := Desc;
end;

procedure TQueryCore.DoOrder(const Col, Direction: string);
var
  Desc: Boolean;
begin
  Desc := SameText(Direction, 'desc');
  if not Desc and not SameText(Direction, 'asc') then
    raise EQuery.Create('Order direction must be asc or desc');
  DoOrder(Col, Desc);
end;

procedure TQueryCore.DoOrderRaw(const Sql: string; const Values: array of TDbValue);
begin
  if Skipping then Exit;
  Append(State.Order, Sql);
  AddParams(State.OrderP, Values);
  SetLength(State.OrderCols, Length(State.OrderCols) + 1);
end;

procedure TQueryCore.DoOrderSub(Sub: TQueryCore; Desc: Boolean);
var
  Params: TDbValues;
  Sql: string;
begin
  if Skipping then Exit;
  Sql := '(' + Embed(Sub, Params) + ')';
  if Desc then Sql := Sql + ' DESC';
  DoOrderRaw(Sql, Params);
end;

procedure TQueryCore.DoLatest(const Col: string; Desc: Boolean);
begin
  if Col = '' then DoOrder(LatestCol, Desc) else DoOrder(Col, Desc);
end;

procedure TQueryCore.DoRandom(Seed: Int64);
begin
  DoOrderRaw(FDb.Dialect.RandomOrder(Seed), []);
end;

procedure TQueryCore.DoInOrderOf(const Col: string; const Values: array of TDbValue);
var
  Sql, Column: string;
  I: Integer;
begin
  if Skipping or (Length(Values) = 0) then Exit;
  Column := Quote(Col);
  Sql := 'CASE';
  for I := 0 to High(Values) do Sql := Sql + ' WHEN ' + Column + ' = ? THEN ' + IntToStr(I);
  DoOrderRaw(Sql + ' ELSE ' + IntToStr(Length(Values)) + ' END', Values);
end;

procedure TQueryCore.DoReorder;
begin
  if Skipping then Exit;
  State.Order := '';
  State.OrderP := nil;
  State.OrderCols := nil;
end;

procedure TQueryCore.DoReorder(const Col, Direction: string);
begin
  if Skipping then Exit;
  DoReorder;
  DoOrder(Col, Direction);
end;

procedure TQueryCore.DoGroupBy(const Cols: array of string);
var
  Column: string;
begin
  if Skipping then Exit;
  for Column in Cols do Append(State.Group, Quote(Column));
end;

procedure TQueryCore.DoGroupByRaw(const Sql: string; const Values: array of TDbValue);
begin
  if Skipping then Exit;
  Append(State.Group, Sql);
  AddParams(State.GroupP, Values);
end;

procedure TQueryCore.DoHavingRaw(const Bool, Sql: string; const Values: array of TDbValue);
begin
  if Skipping then Exit;
  if State.Having <> '' then State.Having := State.Having + ' ' + Bool + ' ';
  State.Having := State.Having + Sql;
  AddParams(State.HavingP, Values);
end;

procedure TQueryCore.DoHaving(const Bool, Col, Op: string; const AValue: TDbValue);
begin
  if Skipping then Exit;
  if AValue.IsNull then raise EQuery.Create('Having with null: use HavingNull');
  if AValue.Kind = dkRaw then DoHavingRaw(Bool, Quote(Col) + ' ' + FDb.Dialect.Operator_(CheckOp(Op)) + ' ' + AValue.Text, [])
  else DoHavingRaw(Bool, Quote(Col) + ' ' + FDb.Dialect.Operator_(CheckOp(Op)) + ' ?', [AValue]);
end;

procedure TQueryCore.DoHavingBetween(const Bool, Col: string; const Left, Right: TDbValue);
begin
  if Skipping then Exit;
  DoHavingRaw(Bool, Quote(Col) + ' BETWEEN ? AND ?', [Left, Right]);
end;

procedure TQueryCore.DoHavingNull(const Bool, Col: string; Negate: Boolean);
begin
  if Skipping then Exit;
  if Negate then DoHavingRaw(Bool, Quote(Col) + ' IS NOT NULL', []) else DoHavingRaw(Bool, Quote(Col) + ' IS NULL', []);
end;

procedure TQueryCore.DoLimit(Limit: Int64);
begin
  if Skipping then Exit;
  if Limit < 0 then Limit := -1;
  State.Limit := Limit;
end;

procedure TQueryCore.DoOffset(Offset: Int64);
begin
  if Skipping then Exit;
  if Offset < 0 then Offset := 0;
  State.Offset := Offset;
end;

procedure TQueryCore.DoForPage(Page: Int64; PerPage: Integer);
begin
  if Skipping then Exit;
  if Page < 1 then Page := 1;
  if PerPage < 1 then PerPage := 1;
  State.Limit := PerPage;
  if Page - 1 > High(Int64) div PerPage then State.Offset := High(Int64) else State.Offset := (Page - 1) * PerPage;
end;

procedure TQueryCore.DoLock(Update_: Boolean);
begin
  if Skipping then Exit;
  if Update_ then State.Lock := 1 else State.Lock := 2;
end;

procedure TQueryCore.DoAllRows;
begin
  if not Skipping then State.AllRows := True;
end;

{ replaces the markers with the table name }
function TQueryCore.Resolve(const Sql: string; DropPrefix: Boolean): string;
var
  Own, Prefix: string;
  I, Number, From: Integer;
  Cursor: PChar;

  procedure Put(const Text: string);
  begin
    if Text = '' then Exit;
    Move(Text[1], Cursor^, Length(Text));
    Inc(Cursor, Length(Text));
  end;

begin
  Number := 0;
  if State.QAlias <> '' then Own := State.QAlias else Own := State.QTable;
  if (State.Joins <> '') and not DropPrefix then Prefix := Own + '.' else Prefix := '';
  for I := 1 to Length(Sql) do
    if Sql[I] = MarkTable then Inc(Number, Length(Own))
    else if Sql[I] = MarkPrefix then Inc(Number, Length(Prefix))
    else Inc(Number);
  Result := '';
  SetLength(Result, Number);
  Cursor := PChar(Result);
  From := 1;
  for I := 1 to Length(Sql) do
    if Sql[I] in [MarkTable, MarkPrefix] then
    begin
      Move(Sql[From], Cursor^, I - From);
      Inc(Cursor, I - From);
      if Sql[I] = MarkTable then Put(Own) else Put(Prefix);
      From := I + 1;
    end;
  if From <= Length(Sql) then Move(Sql[From], Cursor^, Length(Sql) - From + 1);
end;

procedure TQueryCore.CheckOpen;
begin
  if FDepth > 0 then raise EQuery.Create('Missing EndGroup');
  if FSkip or (FSkipDepth > 0) then raise EQuery.Create('When/Unless without a method after it');
end;

function TQueryCore.WhereSql: string;
var
  Text: string;
begin
  Result := State.Where;
  Text := ExtraWhere;
  if Text <> '' then
    if Result = '' then Result := Text
    else if State.HasOr then Result := '(' + Result + ') AND ' + Text
    else Result := Result + ' AND ' + Text;
  if Result <> '' then Result := ' WHERE ' + Result;
end;

function TQueryCore.Build(const Cols: string; out Params: TDbValues): string;
var
  Saved: TQueryState;
  Prepared: Boolean;
  Columns, Tail, Having: string;
begin
  CheckOpen;
  Prepared := NeedsPrepare;
  if Prepared then
  begin
    Saved := State;
    Prepare;
  end;
  try
    Columns := Cols;
    Params := nil;
    if Columns = '' then
    begin
      Columns := State.Cols;
      if Columns = '' then Columns := DefaultCols;
      Params := Copy(State.ColsP);
    end;
    Result := 'SELECT ';
    if State.Distinct then Result := Result + 'DISTINCT ';
    Result := Result + Columns + ' FROM ' + State.QTable;
    if State.QAlias <> '' then Result := Result + ' AS ' + State.QAlias;
    Tail := WhereSql;
    Having := State.Having;
    if (Having <> '') and (State.Group = '') and FDb.Dialect.HavingIsWhere(Columns, Having) then
    begin
      { right after WHERE, where the parameters already are }
      if Tail <> '' then Tail := ' WHERE (' + Copy(Tail, 8, MaxInt) + ') AND (' + Having + ')' else Tail := ' WHERE ' + Having;
      Having := '';
    end;
    Result := Result + State.Joins + Tail;
    if State.Group <> '' then Result := Result + ' GROUP BY ' + State.Group;
    if Having <> '' then Result := Result + ' HAVING ' + Having;
    AddParams(Params, State.FromP);
    AddParams(Params, State.JoinsP);
    AddParams(Params, State.WhereP);
    AddParams(Params, State.GroupP);
    AddParams(Params, State.HavingP);
    AddParams(Params, State.UnionsP);
    AddParams(Params, State.OrderP);
    Tail := '';
    if State.Order <> '' then Tail := ' ORDER BY ' + State.Order;
    { limit as a parameter: different pages use the same prepared statement }
    if (State.Limit >= 0) or (State.Offset > 0) then
    begin
      Tail := Tail + ' LIMIT ?';
      if State.Limit >= 0 then AddParams(Params, [State.Limit]) else AddParams(Params, [High(Int64)]);
      if State.Offset > 0 then
      begin
        Tail := Tail + ' OFFSET ?';
        AddParams(Params, [State.Offset]);
      end;
    end;
    if State.Lock <> 0 then
    begin
      if not FDb.InTransaction then raise EQuery.Create('LockForUpdate and SharedLock need a transaction');
      if State.Lock = 1 then Tail := Tail + FDb.Dialect.ForUpdate else Tail := Tail + FDb.Dialect.SharedLock;
    end;
    if State.Unions = '' then Result := Resolve(Result + Tail)
    else Result := FDb.Dialect.UnionTail(FDb.Dialect.Compound(Resolve(Result)) + State.Unions, Resolve(Tail, True));
  finally
    if Prepared then State := Saved;
  end;
end;

procedure TQueryCore.Run(Sink: TDbSink; const Cols: string);
var
  Params: TDbValues;
  Sql: string;
begin
  Sql := FDb.Dialect.Finish(Build(Cols, Params));
  FDb.Fetch(Sql, Params, Sink);
end;

function TQueryCore.ToSql: string;
var
  Params: TDbValues;
begin
  Result := Build('', Params);
end;

function TQueryCore.GetBindings: TDbValues;
begin
  Build('', Result);
end;

function TQueryCore.ToRawSql: string;
var
  Params: TDbValues;
begin
  Result := Build('', Params);
  Result := InlineParams(FDb.Dialect, Result, Params);
end;

procedure TQueryCore.Dump;
begin
  WriteLn(ToRawSql);
end;

procedure TQueryCore.DD;
begin
  Dump;
  raise EHttp.Create(500, 'DD');
end;

{ ---- aggregates ---- }

{ SELECT fn FROM (query) when the calculation cannot be done in the query itself }
procedure TQueryCore.Wrap(const Fn: string; out Sql: string; out Params: TDbValues);
begin
  Sql := 'SELECT ' + Fn + ' FROM (' + Build('', Params) + ') AS ' + FDb.Dialect.Quote('aggregate_table');
end;

function TQueryCore.Aggregate(const Fn, Col: string): TDbValue;
var
  Params: TDbValues;
  Column, Sql: string;
  Saved: TQueryState;
begin
  if Col = '*' then Column := '*' else Column := Quote(Col);
  Saved := State;
  try
    State.Order := '';
    State.OrderP := nil;
    State.Limit := -1;
    State.Offset := 0;
    if (State.Group <> '') or (State.Unions <> '') or (State.Having <> '') or (State.Distinct and (Col = '*')) then
    begin
      if Col <> '*' then Column := QuoteName(FDb.Dialect, Copy(Col, LastDelimiter('.', Col) + 1, MaxInt));
      Wrap(Fn + '(' + Column + ')', Sql, Params);
    end
    else
    begin
      if State.Distinct then Column := 'DISTINCT ' + Column;
      State.Distinct := False;
      Sql := Build(Fn + '(' + Column + ')', Params);
    end;
  finally
    State := Saved;
  end;
  Result := FDb.Scalar(Sql, Params);
end;

function TQueryCore.Count(const Col: string): Int64;
begin
  Result := Aggregate('COUNT', Col).AsInt;
end;

function TQueryCore.Sum(const Col: string): Double;
begin
  Result := Aggregate('SUM', Col).AsFloat;
end;

function TQueryCore.SumMoney(const Col: string): Currency;
begin
  Result := Aggregate('SUM', Col).AsMoney;
end;

function TQueryCore.Avg(const Col: string): Double;
begin
  Result := Aggregate('AVG', Col).AsFloat;
end;

function TQueryCore.Max(const Col: string): TDbValue;
begin
  Result := Aggregate('MAX', Col);
end;

function TQueryCore.Min(const Col: string): TDbValue;
begin
  Result := Aggregate('MIN', Col);
end;

function TQueryCore.Exists: Boolean;
var
  Params: TDbValues;
  Saved: TQueryState;
  Sql: string;
begin
  if (State.Unions <> '') or (State.Group <> '') or (State.Having <> '') or (State.Distinct and (State.Offset > 0)) then
  begin
    Wrap('1', Sql, Params);
    Exit(not FDb.Scalar(Sql + ' LIMIT 1', Params).IsNull);
  end;
  Saved := State;
  if (State.Limit < 0) or (State.Limit > 1) then State.Limit := 1;
  { the order does not change the result and may refer to a Select alias }
  State.Distinct := False;
  State.Order := '';
  State.OrderP := nil;
  try
    Sql := Build('1', Params);
  finally
    State := Saved;
  end;
  Result := not FDb.Scalar(Sql, Params).IsNull;
end;

function TQueryCore.DoesntExist: Boolean;
begin
  Result := not Exists;
end;

type
  TPluckSink = class(TDbSink)
  public
    Values: TDbValues;
    Count, Index: Integer;
    { column looked up in the Select the query already had; '' = the first one }
    Name: string;
    procedure Start(Stmt: TDbStmt); override;
    procedure Row(Cells: PDbCell); override;
  end;

procedure TPluckSink.Start(Stmt: TDbStmt);
begin
  Index := 0;
  if Name = '' then Exit;
  Index := High(Stmt.Cols);
  while (Index >= 0) and not SameText(Stmt.Cols[Index].Name, Name) do Dec(Index);
end;

procedure TPluckSink.Row(Cells: PDbCell);
begin
  if Index < 0 then Exit;
  if Count = Length(Values) then SetLength(Values, Count * 2 + 16);
  Values[Count] := CellToValue(@Cells[Index]);
  Inc(Count);
end;

{ name the column gets in the result: 'c.total' -> total, 'x as y' -> y }
function ResultName(const Col: string): string;
var
  Text: string;
begin
  SplitAlias(Col, Result, Text);
  if Text <> '' then Result := Text
  else if Pos('->', Result) = 0 then Result := Copy(Result, LastDelimiter('.', Result) + 1, MaxInt);
end;

function TQueryCore.Pluck(const Col: string): TDbValues;
var
  Sink: TPluckSink;
  Saved: TQueryState;
begin
  Sink := TPluckSink.Create;
  Saved := State;
  try
    { an existing Select is honored: SelectRaw('sum(x) as total').Pluck('total') }
    if State.Cols <> '' then Sink.Name := ResultName(Col) else DoSelect([Col], False);
    Run(Sink);
    if Sink.Index < 0 then
    begin
      Sink.Name := '';
      DoSelect([Col], False);
      Run(Sink);
    end;
    SetLength(Sink.Values, Sink.Count);
    Result := Sink.Values;
  finally
    State := Saved;
    Sink.Free;
  end;
end;

function TQueryCore.Pluck(const Col, Key: string): TJson;
var
  Sink: TJsonSink;
  Saved: TQueryState;
  Root, Json, Node: TJson;
begin
  Result := TJson.New(jkObject);
  Sink := TJsonSink.Create;
  Saved := State;
  try
    Sink.List := TJson.New(jkArray);
    if State.Cols = '' then DoSelect([Col, Key], False);
    Run(Sink);
    Root := Sink.List.First;
    if (Root <> nil) and (Saved.Cols <> '') and ((Root.Find(ResultName(Col)) = nil) or (Root.Find(ResultName(Key)) = nil)) then
    begin
      Sink.List := TJson.New(jkArray);
      DoSelect([Col, Key], False);
      Run(Sink);
      Root := Sink.List.First;
    end;
    while Root <> nil do
    begin
      Json := Root.Find(ResultName(Col));
      Node := Root.Find(ResultName(Key));
      Result.Attach(Node.AsString, Json.Clone);
      Root := Root.Next;
    end;
  finally
    State := Saved;
    Sink.Free;
  end;
end;

function TQueryCore.Implode(const Col, Glue: string): string;
var
  Params: TDbValues;
  I: Integer;
begin
  Params := Pluck(Col);
  Result := '';
  for I := 0 to High(Params) do
  begin
    if I > 0 then Result := Result + Glue;
    Result := Result + Params[I].AsText;
  end;
end;

function TQueryCore.Value(const Col: string): TDbValue;
var
  Params: TDbValues;
  Limit: Int64;
begin
  Limit := State.Limit;
  State.Limit := 1;
  try
    Params := Pluck(Col);
  finally
    State.Limit := Limit;
  end;
  if Params = nil then Result := DbNull else Result := Params[0];
end;

function TQueryCore.ValueOrFail(const Col: string): TDbValue;
var
  Limit: Int64;
  Params: TDbValues;
begin
  Limit := State.Limit;
  State.Limit := 1;
  try
    Params := Pluck(Col);
  finally
    State.Limit := Limit;
  end;
  if Params = nil then NoRows;
  Result := Params[0];
end;

function TQueryCore.SoleValue(const Col: string): TDbValue;
var
  Limit: Int64;
  Params: TDbValues;
begin
  Limit := State.Limit;
  State.Limit := 2;
  try
    Params := Pluck(Col);
  finally
    State.Limit := Limit;
  end;
  if Params = nil then NoRows;
  if Length(Params) > 1 then raise EMultipleRecordsFound.Create('More than one record found');
  Result := Params[0];
end;

{ ---- writing ---- }

function TQueryCore.InsertSql(const Cols: TStringArray; const Rows: array of TDbValues; out Params: TDbValues): string;
var
  Column, One, Line: string;
  I, J, Number: Integer;
begin
  Line := '';
  for Column in Cols do Append(Line, Column);
  Result := 'INSERT INTO ' + State.QTable + ' (' + Line + ') VALUES ';
  Params := nil;
  SetLength(Params, Length(Rows) * Length(Cols));
  Number := 0;
  for I := 0 to High(Rows) do
  begin
    One := '';
    for J := 0 to High(Cols) do
      if Rows[I][J].Kind = dkRaw then Append(One, Rows[I][J].Text)
      else
      begin
        Append(One, '?');
        Params[Number] := Rows[I][J];
        Inc(Number);
      end;
    if I > 0 then Result := Result + ', ';
    Result := Result + '(' + One + ')';
  end;
  SetLength(Params, Number);
end;

{ rows as pairs -> columns (from the first row) and values in the same order }
procedure TQueryCore.Tabulate(const Rows: array of TDbValues; out Cols, QCols: TStringArray; out Data: TRowPairs);
var
  I, J, K, Number: Integer;
begin
  Cols := nil;
  QCols := nil;
  Data := nil;
  Number := Length(Rows[0]) div 2;
  SetLength(Cols, Number);
  SetLength(QCols, Number);
  for J := 0 to Number - 1 do
  begin
    Cols[J] := Rows[0][J * 2].AsText;
    QCols[J] := InsertCol(Cols[J]);
    for K := 0 to J - 1 do
      if Cols[K] = Cols[J] then raise EQuery.Create('Duplicate column: ' + Cols[J]);
  end;
  SetLength(Data, Length(Rows));
  for I := 0 to High(Rows) do
  begin
    if Length(Rows[I]) <> Number * 2 then
      raise EQuery.Create('All rows must have the same columns, as name and value pairs');
    SetLength(Data[I], Number);
    for J := 0 to Number - 1 do
    begin
      K := J; { almost always in the same order }
      if Rows[I][K * 2].Text <> Cols[J] then
      begin
        K := 0;
        while (K < Number) and (Rows[I][K * 2].Text <> Cols[J]) do Inc(K);
        if K = Number then raise EQuery.Create('Missing column ' + Cols[J] + ' in one of the rows');
      end;
      Data[I][J] := Rows[I][K * 2 + 1];
    end;
  end;
end;

function TQueryCore.InsertRows(const Rows: array of TDbValues; Ignore: Boolean): Int64;
var
  Cols, QCols: TStringArray;
  Data: TRowPairs;
  Params: TDbValues;
  Sql: string;
  Reply: TDbResult;
  At, Number, Per: Integer;
begin
  Result := 0;
  if Length(Rows) = 0 then Exit;
  if Length(Rows[0]) = 0 then
  begin
    FDb.Run(FDb.Dialect.EmptyInsert(State.QTable), nil, nil, Reply);
    Exit(Reply.Affected);
  end;
  Tabulate(Rows, Cols, QCols, Data);
  { splits only if it exceeds the database's parameter limit }
  Per := FDb.Dialect.MaxParams div Length(Cols);
  At := 0;
  while At < Length(Data) do
  begin
    Number := Length(Data) - At;
    if Number > Per then Number := Per;
    Sql := InsertSql(QCols, Copy(Data, At, Number), Params);
    if Ignore then Sql := FDb.Dialect.InsertIgnore(Sql);
    FDb.Run(FDb.Dialect.Finish(Sql), Params, nil, Reply);
    Inc(Result, Reply.Affected);
    Inc(At, Number);
  end;
end;

function TQueryCore.Insert(const Pairs: array of TDbValue): Boolean;
begin
  InsertRows([DbParams(Pairs)], False);
  Result := True;
end;

function TQueryCore.Insert(const Rows: array of TDbValues): Boolean;
begin
  InsertRows(Rows, False);
  Result := True;
end;

function TQueryCore.Insert(Data: TJson): Boolean;
var
  Rows: array of TDbValues;
  Child: TJson;
  Number: Integer;
begin
  if (Data <> nil) and (Data.Kind = jkArray) then
  begin
    SetLength(Rows, Data.Count);
    Child := Data.First;
    Number := 0;
    while Child <> nil do
    begin
      Rows[Number] := JsonToPairs(Child);
      Inc(Number);
      Child := Child.Next;
    end;
    InsertRows(Rows, False);
  end
  else
    InsertRows([JsonToPairs(Data)], False);
  Result := True;
end;

function TQueryCore.InsertGetId(const Pairs: array of TDbValue): Int64;
var
  Cols, QCols: TStringArray;
  Data: TRowPairs;
  Params: TDbValues;
  Sql: string;
  Reply: TDbResult;
  Sink: TScalarSink;
begin
  if Length(Pairs) = 0 then
  begin
    Params := nil;
    Sql := FDb.Dialect.EmptyInsert(State.QTable);
  end
  else
  begin
    Tabulate([DbParams(Pairs)], Cols, QCols, Data);
    Sql := InsertSql(QCols, Data, Params);
  end;
  Sink := TScalarSink.Create;
  try
    FDb.Run(FDb.Dialect.Finish(Sql + FDb.Dialect.ReturningKey(FDb.Dialect.Quote(KeyCol))), Params, Sink, Reply);
    if Sink.Got then Result := Sink.Value.AsInt else Result := Reply.LastId;
  finally
    Sink.Free;
  end;
end;

function TQueryCore.InsertOrIgnore(const Pairs: array of TDbValue): Int64;
begin
  Result := InsertRows([DbParams(Pairs)], True);
end;

function TQueryCore.InsertOrIgnore(const Rows: array of TDbValues): Int64;
begin
  Result := InsertRows(Rows, True);
end;

function TQueryCore.InsertUsing(const Cols: array of string; Sub: TQueryCore): Int64;
var
  Params: TDbValues;
  Column, Line, Sql: string;
  Reply: TDbResult;
begin
  Line := '';
  for Column in Cols do Append(Line, QuoteName(FDb.Dialect, Column));
  Sql := 'INSERT INTO ' + State.QTable + ' (' + Line + ') ' + Resolve(Embed(Sub, Params));
  FDb.Run(FDb.Dialect.Finish(Sql), Params, nil, Reply);
  Result := Reply.Affected;
end;

function TQueryCore.Upsert(const Rows: array of TDbValues; const UniqueBy, Update_: array of string): Int64;
var
  Cols, QCols, QK, QU: TStringArray;
  Data: TRowPairs;
  Params: TDbValues;
  Column, Key: string;
  Reply: TDbResult;
  I: Integer;
  IsKey: Boolean;
  All: TRowPairs;
  Up: TStringArray;

  procedure Add(var Items: TStringArray; const Item: string);
  begin
    SetLength(Items, Length(Items) + 1);
    Items[High(Items)] := Item;
  end;

begin
  Result := 0;
  if Length(Rows) = 0 then Exit;
  SetLength(All, Length(Rows));
  for I := 0 to High(Rows) do All[I] := Copy(Rows[I]);
  Up := nil;
  for Column in Update_ do Add(Up, Column);
  PrepareUpsert(All, Up);
  Tabulate(All, Cols, QCols, Data);
  QK := nil;
  QU := nil;
  for Key in UniqueBy do Add(QK, InsertCol(Key));
  if Length(Up) > 0 then
    for Column in Up do Add(QU, InsertCol(Column))
  else
    for I := 0 to High(Cols) do
    begin
      IsKey := False;
      for Key in UniqueBy do IsKey := IsKey or (Key = Cols[I]);
      if not IsKey then Add(QU, QCols[I]);
    end;
  if (QK = nil) or (QU = nil) then
    raise EQuery.Create('Upsert needs the unique columns and at least one column to update');
  FDb.Run(FDb.Dialect.Finish(InsertSql(QCols, Data, Params) + FDb.Dialect.UpsertTail(QK, QU)), Params, nil, Reply);
  Result := Reply.Affected;
end;

function TQueryCore.Upsert(const Rows: array of TDbValues; const UniqueBy: array of string): Int64;
begin
  Result := Upsert(Rows, UniqueBy, []);
end;

procedure TQueryCore.NeedWhere(const What: string);
begin
  if (State.Where = '') and not State.AllRows then
    raise EQuery.Create(What + ' without Where would affect the whole table. If that is what you want, use AllRows');
  if (State.Group <> '') or (State.Unions <> '') or (State.Offset > 0) or (State.Distinct) then
    raise EQuery.Create(What + ' does not accept GroupBy, Union, Distinct or Offset');
  if (State.Joins <> '') and ((State.Limit >= 0) or (State.Order <> '')) then
    raise EQuery.Create(What + ' with Join does not accept OrderBy or Limit');
end;

procedure TQueryCore.RunUpdate(const Sets: string; const SetP: TDbValues; out Affected: Int64);
var
  Saved: TQueryState;
  Prepared: Boolean;
  Params: TDbValues;
  Tail, Sql: string;
  Reply: TDbResult;
begin
  CheckOpen;
  Prepared := NeedsPrepare;
  if Prepared then
  begin
    Saved := State;
    Prepare;
  end;
  try
    Tail := WhereSql;
    if State.Order <> '' then Tail := Tail + ' ORDER BY ' + State.Order;
    if State.Limit >= 0 then Tail := Tail + ' LIMIT ' + IntToStr(State.Limit);
    Params := Copy(State.JoinsP);
    AddParams(Params, SetP);
    AddParams(Params, State.WhereP);
    AddParams(Params, State.OrderP);
    if Sets = '' then Sql := FDb.Dialect.DeleteSql(State.QTable, State.QAlias, Resolve(State.Joins), Resolve(Tail))
    else Sql := FDb.Dialect.UpdateSql(State.QTable, State.QAlias, Resolve(State.Joins), Resolve(Sets), Resolve(Tail));
  finally
    if Prepared then State := Saved;
  end;
  FDb.Run(FDb.Dialect.Finish(Sql), Params, nil, Reply);
  Affected := Reply.Affected;
end;

function TQueryCore.Update(const Values: array of TDbValue): Int64;
var
  Sets, Col, Path: string;
  Index: Integer;
  Operand: TDbValue;
  Params, Pairs: TDbValues;
begin
  NeedWhere('Update');
  if (Length(Values) = 0) or Odd(Length(Values)) then
    raise EQuery.Create('Update expects pairs: column, value, column, value...');
  Pairs := DbParams(Values);
  PrepareUpdate(Pairs);
  Sets := '';
  Params := nil;
  Index := 0;
  while Index < High(Pairs) do
  begin
    Operand := Pairs[Index + 1];
    if SplitJson(Pairs[Index].AsText, Col, Path) then
    begin
      if Operand.Kind = dkRaw then raise EQuery.Create('Db.Raw is not allowed for a field inside JSON');
      if Operand.Kind in [dkBool, dkJson, dkNull] then Operand := DbToJsonText(Operand);
      Append(Sets, FDb.Dialect.JsonSet(Quote(Col), Path, Pairs[Index + 1].Kind in [dkBool, dkJson, dkNull]));
      AddParams(Params, [Operand]);
    end
    else if Operand.Kind = dkRaw then Append(Sets, Quote(Pairs[Index].AsText) + ' = ' + Operand.Text)
    else
    begin
      Append(Sets, Quote(Pairs[Index].AsText) + ' = ?');
      AddParams(Params, [Operand]);
    end;
    Inc(Index, 2);
  end;
  RunUpdate(Sets, Params, Result);
end;

function TQueryCore.Update(Data: TJson): Int64;
begin
  Result := Update(JsonToPairs(Data));
end;

function TQueryCore.UpdateOrInsert(const Attributes, Values: array of TDbValue): Boolean;
var
  Query: TQueryCore;
  Params: TDbValues;
begin
  Query := CloneCore;
  Query.DoWherePairs('AND', Attributes);
  if Query.Exists then
  begin
    if Length(Values) > 0 then Query.Update(Values);
    Exit(True);
  end;
  Params := DbParams(Attributes);
  AddParams(Params, Values);
  Result := Insert(Params);
end;

function Plus(Query: TQueryCore; const Cols, Extra: array of TDbValue; const Sign: string): TDbValues;
var
  Index: Integer;
  Column, Name: string;
begin
  if (Length(Cols) = 0) or Odd(Length(Cols)) then raise EQuery.Create('Provide pairs: column, quantity');
  Result := nil;
  Index := 0;
  while Index < High(Cols) do
  begin
    if not (Cols[Index + 1].Kind in [dkInt, dkUInt, dkFloat, dkDecimal]) then
      raise EQuery.Create('Increment and Decrement only accept numbers');
    Column := Query.Quote(Cols[Index].AsText);
    Name := Cols[Index + 1].AsText;
    { only digits, sign, dot and exponent get here: the value is numeric }
    AddParams(Result, [Cols[Index].AsText, DbRaw('coalesce(' + Column + ', 0) ' + Sign + ' (' + Name + ')')]);
    Inc(Index, 2);
  end;
  AddParams(Result, Extra);
end;

function TQueryCore.Increment(const Col: string): Int64;
begin
  Result := Update(Plus(Self, [Col, 1], [], '+'));
end;

function TQueryCore.Increment(const Col: string; const By: TDbValue): Int64;
begin
  Result := Update(Plus(Self, [Col, By], [], '+'));
end;

function TQueryCore.Increment(const Col: string; const By: TDbValue; const Extra: array of TDbValue): Int64;
begin
  Result := Update(Plus(Self, [Col, By], Extra, '+'));
end;

function TQueryCore.Decrement(const Col: string): Int64;
begin
  Result := Update(Plus(Self, [Col, 1], [], '-'));
end;

function TQueryCore.Decrement(const Col: string; const By: TDbValue): Int64;
begin
  Result := Update(Plus(Self, [Col, By], [], '-'));
end;

function TQueryCore.Decrement(const Col: string; const By: TDbValue; const Extra: array of TDbValue): Int64;
begin
  Result := Update(Plus(Self, [Col, By], Extra, '-'));
end;

function TQueryCore.IncrementEach(const Cols: array of TDbValue): Int64;
begin
  Result := Update(Plus(Self, Cols, [], '+'));
end;

function TQueryCore.DecrementEach(const Cols: array of TDbValue): Int64;
begin
  Result := Update(Plus(Self, Cols, [], '-'));
end;

function TQueryCore.Delete: Int64;
begin
  NeedWhere('Delete');
  RunUpdate('', nil, Result);
end;

procedure TQueryCore.Truncate;
begin
  FDb.Unprepared(FDb.Dialect.TruncateSql(State.QTable));
end;

{ ---- cursor ---- }

{ ensures an order by columns and returns how many there are }
function TQueryCore.OrderedCols: Integer;
var
  Order: TOrderCol;
begin
  if State.Order = '' then DoOrder(KeyCol, False);
  for Order in State.OrderCols do
    if Order.Col = '' then raise EQuery.Create('CursorPaginate only accepts ordering by columns');
  Result := Length(State.OrderCols);
end;

{ (a > ?) or (a = ? and (b > ? ...)); with a backward cursor, reverses the order }
procedure TQueryCore.CursorWhere(const Cursor: TCursor);
var
  I: Integer;
  Cols: array of TOrderCol;
  Op: string;
  Params: TDbValues;
begin
  Cols := Copy(State.OrderCols);
  SetLength(Params, Length(Cols));
  { the cursor comes from the client: a null or an object as the value means tampering, or a column that allows NULL }
  for I := 0 to High(Cols) do
  begin
    if not (Cursor.Values.Find(Cols[I].Col).Kind in [jkNumber, jkString, jkBool]) then
      raise EHttp.Create(422, 'Invalid cursor.');
    try
      Params[I] := JsonToDb(Cursor.Values.Find(Cols[I].Col));
    except
      on EHttp do raise EHttp.Create(422, 'Invalid cursor.');
    end;
  end;
  if not Cursor.PointsToNext then
  begin
    DoReorder;
    for I := 0 to High(Cols) do DoOrder(Cols[I].Col, not Cols[I].Desc);
    Cols := Copy(State.OrderCols);
  end;
  Enclose;
  for I := 0 to High(Cols) do
  begin
    if I > 0 then
    begin
      DoGroup('OR', False);
      DoWhere('AND', Cols[I - 1].Col, '=', Params[I - 1]);
    end;
    DoGroup('AND', False);
    if Cols[I].Desc then Op := '<' else Op := '>';
    DoWhere('AND', Cols[I].Col, Op, Params[I]);
  end;
  for I := 0 to High(Cols) do
  begin
    DoEndGroup;
    if I > 0 then DoEndGroup;
  end;
end;

{ ---------- TJoinClause ---------- }

function JoinOn: TJoinClause;
begin
  Result := TJoinClause.Create;
end;

function JoinOn(const Left, Right: string): TJoinClause;
begin
  Result := TJoinClause.Create;
  Result.DoWhereColumn('AND', Left, '=', Right);
end;

function JoinOn(const Left, Op, Right: string): TJoinClause;
begin
  Result := TJoinClause.Create;
  Result.DoWhereColumn('AND', Left, Op, Right);
end;

function TJoinClause.On_(const Left, Right: string): TJoinClause;
begin
  Result := On_(Left, '=', Right);
end;

function TJoinClause.On_(const Left, Op, Right: string): TJoinClause;
begin
  DoWhereColumn('AND', Left, Op, Right);
  Result := Self;
end;

function TJoinClause.OrOn(const Left, Right: string): TJoinClause;
begin
  Result := OrOn(Left, '=', Right);
end;

function TJoinClause.OrOn(const Left, Op, Right: string): TJoinClause;
begin
  DoWhereColumn('OR', Left, Op, Right);
  Result := Self;
end;

function TJoinClause.Where(const Col: string; const AValue: TDbValue): TJoinClause;
begin
  Result := Where(Col, '=', AValue);
end;

function TJoinClause.Where(const Col, Op: string; const AValue: TDbValue): TJoinClause;
begin
  DoWhere('AND', Col, Op, AValue);
  Result := Self;
end;

function TJoinClause.OrWhere(const Col: string; const AValue: TDbValue): TJoinClause;
begin
  Result := OrWhere(Col, '=', AValue);
end;

function TJoinClause.OrWhere(const Col, Op: string; const AValue: TDbValue): TJoinClause;
begin
  DoWhere('OR', Col, Op, AValue);
  Result := Self;
end;

function TJoinClause.WhereIn(const Col: string; const Values: array of TDbValue): TJoinClause;
begin
  DoWhereIn('AND', Col, Values, False);
  Result := Self;
end;

function TJoinClause.WhereNull(const Col: string): TJoinClause;
begin
  DoWhereNull('AND', Col, False);
  Result := Self;
end;

function TJoinClause.WhereNotNull(const Col: string): TJoinClause;
begin
  DoWhereNull('AND', Col, True);
  Result := Self;
end;

function TJoinClause.WhereRaw(const Sql: string; const Values: array of TDbValue): TJoinClause;
begin
  DoRaw('AND', Sql, Values);
  Result := Self;
end;

{ ---------- chunks ---------- }

constructor TChunkReader.Create(Base: TQueryCore; Size: Integer; const Col: string; Desc: Boolean);
begin
  if Size < 1 then raise EQuery.Create('Chunk size must be greater than zero');
  FBase := Base;
  FSize := Size;
  FCol := Col;
  FDesc := Desc;
  FById := Col <> '';
  FLast := DbNull;
  FMax := Base.State.Limit;
  FOffset := Base.State.Offset;
  if FById and ((Base.State.Order <> '') or (Base.State.Offset > 0)) then
    raise EQuery.Create('This iteration already orders by key: do not use OrderBy or Offset');
  FOuter := CurrentScope;
end;

destructor TChunkReader.Destroy;
begin
  if FOpen then UnwindScope(FOuter);
  inherited Destroy;
end;

function TChunkReader.Next: TQueryCore;
var
  Limit: Integer;
begin
  if FOpen then
  begin
    UnwindScope(FOuter);
    FOpen := False;
  end;
  if FDone or (FMax = 0) then Exit(nil);
  BeginScope;
  FOpen := True;
  Limit := FSize;
  if (FMax >= 0) and (FMax < Limit) then Limit := FMax;
  Result := FBase.CloneCore;
  Result.State.Limit := Limit;
  if FById then
  begin
    if not FLast.IsNull then
    begin
      Result.Enclose;
      if FDesc then Result.DoWhere('AND', FCol, '<', FLast) else Result.DoWhere('AND', FCol, '>', FLast);
    end;
    Result.DoOrder(FCol, FDesc);
  end
  else
    Result.State.Offset := FOffset;
end;

procedure TChunkReader.Fetched(Count: Integer; const LastKey: TDbValue);
begin
  if Count < FSize then FDone := True;
  FLast := LastKey;
  if FById and (Count > 0) and LastKey.IsNull then
    raise EQuery.Create('The column ' + FCol + ' must be in the query and cannot be null');
  Inc(FOffset, Count);
  if FMax >= 0 then Dec(FMax, Count);
end;

function RowKey(Rows: TJson; const Col: string): TDbValue;
var
  Root: TJson;
begin
  if (Col = '') or (Rows.Count = 0) then Exit(DbNull);
  Root := Rows[Rows.Count - 1].Find(Copy(Col, LastDelimiter('.', Col) + 1, MaxInt));
  Result := JsonToDb(Root);
end;

function NextRows(Reader: TChunkReader): TJson;
var
  Query: TQueryCore;
begin
  Query := Reader.Next;
  if Query = nil then Exit(nil);
  Result := (Query as TBuilder).Get;
  Reader.Fetched(Result.Count, RowKey(Result, Reader.Column));
  if Result.Count = 0 then Result := nil;
end;

constructor TRowEnumerator.Create(Reader: TChunkReader);
begin
  FReader := Reader;
end;

destructor TRowEnumerator.Destroy;
begin
  FReader.Free;
  inherited Destroy;
end;

function TRowEnumerator.MoveNext: Boolean;
var
  Rows: TJson;
begin
  if FRow <> nil then FRow := FRow.Next;
  if FRow = nil then
  begin
    Rows := NextRows(FReader);
    if Rows <> nil then FRow := Rows.First;
  end;
  Result := FRow <> nil;
end;

function TLazyRows.GetEnumerator: TRowEnumerator;
begin
  Result := TRowEnumerator.Create(TChunkReader.Create(FBase, FSize, FCol, FDesc));
end;

{ ---------- TTextSink ---------- }

type
  TTextMap = class
  public
    Cols: array of TColJson;
  end;

function TTextSink.MapKey: Pointer;
begin
  Result := Pointer(1);
end;

procedure TTextSink.Describe(const Col: TDbColumn; var ColumnJson: TColJson);
begin
end;

procedure TTextSink.Start(Stmt: TDbStmt);
var
  I: Integer;
  TextMap: TTextMap;
begin
  if Stmt.MapKey <> MapKey then
  begin
    Stmt.ColumnsChanged;
    TextMap := TTextMap.Create;
    Stmt.Map := TextMap;
    SetLength(TextMap.Cols, Length(Stmt.Cols));
    for I := 0 to High(Stmt.Cols) do
    begin
      TextMap.Cols[I].Prefix := JsonString(Stmt.Cols[I].Name) + ':';
      TextMap.Cols[I].Mode := cmPlain;
      Describe(Stmt.Cols[I], TextMap.Cols[I]);
    end;
    Stmt.MapKey := MapKey;
  end;
  FMap := Stmt.Map;
end;

procedure WriteCell(var Writer: TJsonWriter; Cell: PDbCell; const ColumnJson: TColJson);
var
  Cursor: PChar;
  Len: SizeInt;
  Value: Int64;
begin
  if Cell^.Kind = dkNull then
  begin
    Writer.Null;
    Exit;
  end;
  case ColumnJson.Mode of
    cmBool:
      begin
        if CellToInt(Cell) <> 0 then Writer.Raw('true', 4) else Writer.Raw('false', 5);
        Exit;
      end;
    cmDate:
      begin
        Writer.DateOnly(CellToFloat(Cell));
        Exit;
      end;
    cmDateTime:
      begin
        Writer.Date(CellToFloat(Cell));
        Exit;
      end;
    cmFormat:
      begin
        if Cell^.Float = 0 then Writer.Null else Writer.Text(FormatDateChars(ColumnJson.Format, CellToFloat(Cell)));
        Exit;
      end;
    cmText:
      begin
        if Cell^.Kind in [dkText, dkJson] then Writer.TextOf(Cell^.Data, Cell^.Len) else Writer.Text(CellToText(Cell));
        Exit;
      end;
    cmEnum:
      if Cell^.Kind in [dkInt, dkUInt, dkBool] then
      begin
        if (Cell^.Int < 0) or (Cell^.Int > High(ColumnJson.Names)) then raise EQuery.Create('Value not in the enum: ' + IntToStr(Cell^.Int));
        Writer.Text(ColumnJson.Names[Cell^.Int]);
        Exit;
      end;
    cmDecimal:
      begin
        Value := CellToMoney(Cell);
        Writer.Text(FixedMoney(Value, ColumnJson.Decimals));
        Exit;
      end;
  end;
  case Cell^.Kind of
    dkInt, dkUInt, dkBool:
      if (Cell^.Kind = dkUInt) and (Cell^.Int < 0) then Writer.Add(UIntToStr(QWord(Cell^.Int))) else Writer.Int(Cell^.Int);
    dkFloat: Writer.Float(Cell^.Float);
    dkDecimal:
      begin { strips trailing zeros: 10.5000 -> 10.5 }
        Cursor := Cell^.Data;
        Len := Cell^.Len;
        if IndexByte(Cursor^, Len, Ord('.')) >= 0 then
        begin
          while (Cursor + Len - 1)^ = '0' do Dec(Len);
          if (Cursor + Len - 1)^ = '.' then Dec(Len);
        end;
        Writer.Raw(Cursor, Len);
      end;
    dkText: Writer.TextOf(Cell^.Data, Cell^.Len);
    dkJson: Writer.Raw(Cell^.Data, Cell^.Len);
  else
    Writer.Text(CellToText(Cell));
  end;
end;

procedure TTextSink.Row(Cells: PDbCell);
var
  I: Integer;
  First: Boolean;
  TextMap: TTextMap;
  Columns: ^TColJson;
begin
  TextMap := TTextMap(FMap);
  if Rows > 0 then Writer.Ch(',');
  Inc(Rows);
  Writer.Ch('{');
  First := True;
  for I := 0 to High(TextMap.Cols) do
  begin
    Columns := @TextMap.Cols[I];
    if Columns^.Mode = cmSkip then Continue;
    if First then First := False else Writer.Ch(',');
    Writer.Add(Columns^.Prefix);
    WriteCell(Writer, @Cells[I], Columns^);
  end;
  Writer.Ch('}');
end;

{ ---------- TBuilder ---------- }

{$define QCLS:=TBuilder}
{$define QNEW:=Self}
{$i clermont.fluent.inc}

function TBuilder.Tap(Proc: TBuilderProc): TBuilder;
begin
  if not Skipping then Proc(Self);
  Result := Self;
end;

function TBuilder.Clone: TBuilder;
begin
  Result := TBuilder(CloneCore);
end;

function TBuilder.Get: TJson;
var
  Sink: TJsonSink;
begin
  Result := TJson.New(jkArray);
  Sink := TJsonSink.Create;
  try
    Sink.List := Result;
    Run(Sink);
  finally
    Sink.Free;
  end;
end;

function TBuilder.ToJson: string;
var
  Sink: TTextSink;
begin
  Sink := TTextSink.Create;
  try
    SetLength(Sink.Writer.Buf, 4096);
    Sink.Writer.Ch('[');
    Run(Sink);
    Sink.Writer.Ch(']');
    Result := Sink.Writer.Done;
  finally
    Sink.Free;
  end;
end;

function TBuilder.First: TJson;
var
  Size: Int64;
begin
  Size := State.Limit;
  State.Limit := 1;
  try
    Result := Get.First;
  finally
    State.Limit := Size;
  end;
end;

function TBuilder.FirstOrFail: TJson;
begin
  Result := First;
  if Result = nil then NoRows;
end;

function TBuilder.Find(const Id: TDbValue): TJson;
begin
  Result := TBuilder(CloneCore).Where(KeyCol, '=', Id).First;
end;

function TBuilder.Sole: TJson;
var
  Size: Int64;
  Root: TJson;
begin
  Size := State.Limit;
  State.Limit := 2;
  try
    Root := Get;
  finally
    State.Limit := Size;
  end;
  if Root.Count = 0 then NoRows;
  if Root.Count > 1 then raise EMultipleRecordsFound.Create('More than one record found');
  Result := Root.First;
end;

function TBuilder.Paginate(PerPage: Integer): TLengthAwarePaginator;
begin
  Result := Paginate(PerPage, CurrentPage);
end;

function TBuilder.Paginate(PerPage: Integer; Page: Int64; const PageName: string): TLengthAwarePaginator;
var
  Total: Int64;
  Page_: TBuilder;
  Rows: TJson;
begin
  if Page < 1 then Page := 1;
  if PerPage < 1 then PerPage := 1;
  Total := Count;
  if Total = 0 then Rows := TJson.New(jkArray)
  else
  begin
    Page_ := Clone;
    Page_.DoForPage(Page, PerPage);
    Rows := Page_.Get;
  end;
  Result := TLengthAwarePaginator.Create(Rows, Total, PerPage, Page, PageName);
end;

{ array without the last row, read only to know if there are more }
function DropLast(Rows: TJson; Keep: Integer): TJson;
var
  Child, Node: TJson;
begin
  if Rows.Count <= Keep then Exit(Rows);
  Result := TJson.New(jkArray);
  Child := Rows.First;
  while Result.Count < Keep do
  begin
    Node := Child.Next;
    Result.Add('', Child.Detach);
    Child := Node;
  end;
end;

function TBuilder.SimplePaginate(PerPage: Integer): TPaginator;
begin
  Result := SimplePaginate(PerPage, CurrentPage);
end;

function TBuilder.SimplePaginate(PerPage: Integer; Page: Int64; const PageName: string): TPaginator;
var
  Page_: TBuilder;
  Rows: TJson;
begin
  if Page < 1 then Page := 1;
  if PerPage < 1 then PerPage := 1;
  Page_ := Clone;
  Page_.DoForPage(Page, PerPage);
  Page_.State.Limit := PerPage + 1;
  Rows := Page_.Get;
  Result := TPaginator.Create(DropLast(Rows, PerPage), PerPage, Page, Rows.Count > PerPage, PageName);
end;

function TBuilder.CursorPaginate(PerPage: Integer): TCursorPaginator;
begin
  Result := CursorPaginate(PerPage, CurrentCursor);
end;

function TBuilder.CursorPaginate(PerPage: Integer; const Cursor, CursorName: string): TCursorPaginator;
var
  Page_: TBuilder;
  Scan: TCursor;
  Rows, Back, Root, Node: TJson;
  More: Boolean;
  Names: TStringArray;
  I: Integer;
  Prev, Next: string;

  function Encode(Item: TJson; ToNext: Boolean): string;
  var
    Params: TDbValues;
    K: Integer;
    Json: TJson;
  begin
    SetLength(Params, Length(Names));
    for K := 0 to High(Names) do
    begin
      Json := Item.Find(Copy(Names[K], LastDelimiter('.', Names[K]) + 1, MaxInt));
      if Json = nil then raise EQuery.Create('CursorPaginate needs the column ' + Names[K] + ' in the Select');
      Params[K] := JsonToDb(Json);
    end;
    Result := EncodeCursor(Names, Params, ToNext);
  end;

begin
  if PerPage < 1 then PerPage := 1;
  Page_ := Clone;
  SetLength(Names, Page_.OrderedCols);
  for I := 0 to High(Names) do Names[I] := Page_.State.OrderCols[I].Col;
  Scan := DecodeCursor(Cursor);
  for I := 0 to High(Names) do
    if (Scan.Values <> nil) and (Scan.Values.Find(Names[I]) = nil) then Scan.Values := nil;
  if Scan.Values <> nil then Page_.CursorWhere(Scan) else Scan.PointsToNext := True;
  Page_.State.Limit := PerPage + 1;
  Rows := Page_.Get;
  More := Rows.Count > PerPage;
  Rows := DropLast(Rows, PerPage);
  if not Scan.PointsToNext then
  begin
    { came in reverse order }
    Back := TJson.New(jkArray);
    Root := Rows.First;
    while Root <> nil do
    begin
      Node := Root.Next;
      Back.Prepend(Root.Detach);
      Root := Node;
    end;
    Rows := Back;
  end;
  Prev := '';
  Next := '';
  if Rows.Count > 0 then
  begin
    if (Scan.Values <> nil) and (Scan.PointsToNext or More) then Prev := Encode(Rows.First, False);
    if More or not Scan.PointsToNext then Next := Encode(Rows[Rows.Count - 1], True);
  end;
  Result := TCursorPaginator.Create(Rows, PerPage, Prev, Next, CursorName);
end;

procedure TBuilder.Chunk(Size: Integer; Proc: TRowsProc);
var
  ChunkReader: TChunkReader;
  Rows: TJson;
begin
  if State.Order = '' then ChunkReader := TChunkReader.Create(Self, Size, KeyCol, False) else ChunkReader := TChunkReader.Create(Self, Size, '', False);
  try
    repeat
      Rows := NextRows(ChunkReader);
      if Rows <> nil then Proc(Rows);
    until Rows = nil;
  finally
    ChunkReader.Free;
  end;
end;

procedure TBuilder.Chunk(Size: Integer; Proc: TRowsMethod);
var
  ChunkReader: TChunkReader;
  Rows: TJson;
begin
  if State.Order = '' then ChunkReader := TChunkReader.Create(Self, Size, KeyCol, False) else ChunkReader := TChunkReader.Create(Self, Size, '', False);
  try
    repeat
      Rows := NextRows(ChunkReader);
      if Rows <> nil then Proc(Rows);
    until Rows = nil;
  finally
    ChunkReader.Free;
  end;
end;

procedure TBuilder.ChunkById(Size: Integer; Proc: TRowsProc; const Col: string);
var
  ChunkReader: TChunkReader;
  Rows: TJson;
begin
  ChunkReader := TChunkReader.Create(Self, Size, Col, False);
  try
    repeat
      Rows := NextRows(ChunkReader);
      if Rows <> nil then Proc(Rows);
    until Rows = nil;
  finally
    ChunkReader.Free;
  end;
end;

procedure TBuilder.ChunkById(Size: Integer; Proc: TRowsMethod; const Col: string);
var
  ChunkReader: TChunkReader;
  Rows: TJson;
begin
  ChunkReader := TChunkReader.Create(Self, Size, Col, False);
  try
    repeat
      Rows := NextRows(ChunkReader);
      if Rows <> nil then Proc(Rows);
    until Rows = nil;
  finally
    ChunkReader.Free;
  end;
end;

procedure TBuilder.Each(Proc: TRowProc; Size: Integer);
var
  Root: TJson;
begin
  for Root in Lazy(Size) do Proc(Root);
end;

procedure TBuilder.Each(Proc: TRowMethod; Size: Integer);
var
  Root: TJson;
begin
  for Root in Lazy(Size) do Proc(Root);
end;

function TBuilder.Lazy(Size: Integer): TLazyRows;
begin
  Result := TLazyRows.Create;
  Result.FBase := Self;
  Result.FSize := Size;
  if State.Order = '' then Result.FCol := KeyCol;
end;

function TBuilder.LazyById(Size: Integer; const Col: string): TLazyRows;
begin
  Result := TLazyRows.Create;
  Result.FBase := Self;
  Result.FSize := Size;
  Result.FCol := Col;
end;

function TBuilder.LazyByIdDesc(Size: Integer; const Col: string): TLazyRows;
begin
  Result := LazyById(Size, Col);
  Result.FDesc := True;
end;

{ ---------- Db.Table ---------- }

function TDatabaseQueries.Table(const Name: string): TBuilder;
begin
  Result := TBuilder.CreateTable(Self, Name);
end;

function TDatabaseQueries.FromSub(Sub: TQueryCore; const Alias_: string): TBuilder;
var
  Params: TDbValues;
begin
  Result := TBuilder.Create;
  Result.FDb := Self;
  Result.State.QTable := '(' + Result.Embed(Sub, Params) + ')';
  Result.State.QAlias := QuoteName(Dialect, Alias_);
  Result.State.FromP := Params;
end;

end.
