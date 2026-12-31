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
    procedure Wrap(const Fn: string; out Sql: string; out P: TDbValues);
    function InsertSql(const Cols: TStringArray; const Rows: array of TDbValues; out P: TDbValues): string;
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
    procedure CopyFrom(Q: TQueryCore); virtual;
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
    procedure CursorWhere(const C: TCursor);
  public
    S: TQueryState;
    constructor Create; virtual;
    constructor CreateTable(ADb: TDatabase; const Table: string);

    { ---- building ---- }
    { checks and quotes: 'col', 'table.col', 'col->a->b' }
    function Q(const Name: string): string;
    procedure Cond(const Bool, Sql: string);
    procedure Param(const V: TDbValue);
    { '?' with the value stored, or the SQL itself for Db.Raw }
    function Mark(const V: TDbValue): string;
    { subquery ready to paste, with its parameters in P }
    function Embed(Sub: TQueryCore; out P: TDbValues): string;
    { wraps the current Where in parentheses so an AND can be added safely }
    procedure Enclose;
    procedure SetFrom(const Table: string);
    procedure DoWhere(const Bool, Col, Op: string; const V: TDbValue);
    procedure DoWhereSub(const Bool, Col, Op: string; Sub: TQueryCore);
    procedure DoSubWhere(const Bool: string; Sub: TQueryCore; const Op: string; const V: TDbValue);
    procedure DoWherePairs(const Bool: string; const Pairs: array of TDbValue);
    procedure DoWhereNot(const Bool, Col, Op: string; const V: TDbValue);
    procedure DoWhereMany(const Bool: string; const Cols: array of string; const Op: string; const V: TDbValue;
      const Glue: string; Negate: Boolean);
    procedure DoWhereIn(const Bool, Col: string; const V: array of TDbValue; Negate: Boolean);
    { Expr = ready SQL, in place of the column }
    procedure DoWhereInExpr(const Bool, Expr: string; const V: array of TDbValue; Negate: Boolean);
    procedure DoWhereInSub(const Bool, Col: string; Sub: TQueryCore; Negate: Boolean);
    procedure DoWhereInJson(const Bool, Col: string; List: TJson; Negate: Boolean);
    procedure DoWhereNull(const Bool, Col: string; Negate: Boolean);
    procedure DoBetween(const Bool, Col: string; const A, B: TDbValue; Negate: Boolean);
    procedure DoBetween(const Bool, Col: string; const Range: array of TDbValue; Negate: Boolean);
    procedure DoBetweenColumns(const Bool, Col: string; const Range: array of string; Negate: Boolean);
    procedure DoValueBetween(const Bool: string; const V: TDbValue; const Range: array of string; Negate: Boolean);
    procedure DoNullSafe(const Bool, Col: string; const V: TDbValue);
    procedure DoWhereDate(const Bool: string; Part: TDatePart; const Col, Op: string; const V: TDbValue);
    procedure DoWhereNow(const Bool, Col, Op: string);
    procedure DoWhereToday(const Bool, Col, Op: string);
    procedure DoWhereColumn(const Bool, A, Op, B: string);
    procedure DoExists(const Bool: string; Sub: TQueryCore; Negate: Boolean);
    procedure DoLike(const Bool, Col, Text: string; Negate, CaseSensitive: Boolean);
    procedure DoContains(const Bool, Col, Text: string);
    procedure DoJsonContains(const Bool, Col: string; const V: TDbValue; Negate: Boolean);
    procedure DoJsonContains(const Bool, Col: string; const V: array of TDbValue; Negate: Boolean);
    procedure DoJsonKey(const Bool, Col: string; Negate: Boolean);
    procedure DoJsonLength(const Bool, Col, Op: string; const V: TDbValue);
    procedure DoFullText(const Bool: string; const Cols: array of string; const Text, Mode: string);
    procedure DoRaw(const Bool, Sql: string; const V: array of TDbValue);
    procedure DoGroup(const Bool: string; Negate: Boolean);
    procedure DoEndGroup;
    procedure DoWhen(Condition: Boolean);
    procedure DoSelect(const Cols: array of string; Add: Boolean);
    procedure DoSelectRaw(const Sql: string; const V: array of TDbValue);
    procedure DoSelectSub(Sub: TQueryCore; const Alias_: string);
    procedure DoDistinct;
    procedure DoJoin(const Kind, Table, A, Op, B: string);
    procedure DoJoinClause(const Kind, Table: string; On_: TJoinClause);
    procedure DoJoinSub(const Kind: string; Sub: TQueryCore; const Alias_: string; On_: TJoinClause);
    procedure DoCrossJoin(const Table: string);
    procedure DoLateral(const Kind: string; Sub: TQueryCore; const Alias_: string);
    procedure DoUnion(Query: TQueryCore; All: Boolean);
    procedure DoOrder(const Col: string; Desc: Boolean);
    procedure DoOrder(const Col, Direction: string);
    procedure DoOrderSub(Sub: TQueryCore; Desc: Boolean);
    procedure DoOrderRaw(const Sql: string; const V: array of TDbValue);
    procedure DoLatest(const Col: string; Desc: Boolean);
    procedure DoRandom(Seed: Int64);
    procedure DoInOrderOf(const Col: string; const V: array of TDbValue);
    procedure DoReorder;
    procedure DoReorder(const Col, Direction: string);
    procedure DoGroupBy(const Cols: array of string);
    procedure DoGroupByRaw(const Sql: string; const V: array of TDbValue);
    procedure DoHaving(const Bool, Col, Op: string; const V: TDbValue);
    procedure DoHavingRaw(const Bool, Sql: string; const V: array of TDbValue);
    procedure DoHavingBetween(const Bool, Col: string; const A, B: TDbValue);
    procedure DoHavingNull(const Bool, Col: string; Negate: Boolean);
    procedure DoLimit(N: Int64);
    procedure DoOffset(N: Int64);
    procedure DoForPage(Page: Int64; PerPage: Integer);
    procedure DoLock(Update_: Boolean);
    procedure DoAllRows;
    { finished SELECT. Empty Cols = the selected ones }
    function Build(const Cols: string; out P: TDbValues): string;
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
    function On_(const A, B: string): TJoinClause;
    function On_(const A, Op, B: string): TJoinClause;
    function OrOn(const A, B: string): TJoinClause;
    function OrOn(const A, Op, B: string): TJoinClause;
    function Where(const Col: string; const V: TDbValue): TJoinClause;
    function Where(const Col, Op: string; const V: TDbValue): TJoinClause;
    function OrWhere(const Col: string; const V: TDbValue): TJoinClause;
    function OrWhere(const Col, Op: string; const V: TDbValue): TJoinClause;
    function WhereIn(const Col: string; const V: array of TDbValue): TJoinClause;
    function WhereNull(const Col: string): TJoinClause;
    function WhereNotNull(const Col: string): TJoinClause;
    function WhereRaw(const Sql: string; const V: array of TDbValue): TJoinClause;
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
    procedure Describe(const Col: TDbColumn; var R: TColJson); virtual;
  public
    Writer: TJsonWriter;
    Rows: Integer;
    procedure Start(Stmt: TDbStmt); override;
    procedure Row(Cells: PDbCell); override;
  end;

function JoinOn(const A, B: string): TJoinClause;
function JoinOn(const A, Op, B: string): TJoinClause;
function JoinOn: TJoinClause;
{ letters, digits and _ }
procedure CheckName(const S: string);
function QuoteName(D: TDbDialect; const S: string): string;
function EscapeLike(const S: string): string;
function JsonToDb(J: TJson): TDbValue;
{ {"a": 1} becomes ['a', 1] }
function JsonToPairs(J: TJson): TDbValues;
procedure AddParams(var P: TDbValues; const More: array of TDbValue);
{ numbers as numbers, everything else as text; null comes first }
function CompareDbValues(const A, B: TDbValue): Integer;
{ "name as alias" -> parts }
procedure SplitAlias(const S: string; out Name, Alias_: string);

implementation

procedure CheckName(const S: string);
var
  C: Char;
begin
  if S = '' then raise EQuery.Create('Empty column or table name');
  for C in S do
    if not (C in ['a'..'z', 'A'..'Z', '0'..'9', '_']) then
      raise EQuery.Create('Invalid column or table name: ' + S);
end;

function QuoteName(D: TDbDialect; const S: string): string;
begin
  CheckName(S);
  Result := D.Quote(S);
end;

{ 'table' or 'database.table' }
function QuoteTable(D: TDbDialect; const S: string): string;
var
  I: Integer;
begin
  I := Pos('.', S);
  if I = 0 then Result := QuoteName(D, S)
  else Result := QuoteName(D, Copy(S, 1, I - 1)) + '.' + QuoteName(D, Copy(S, I + 1, MaxInt));
end;

procedure SplitAlias(const S: string; out Name, Alias_: string);
var
  I: Integer;
begin
  I := Pos(' as ', LowerCase(S));
  if I = 0 then
  begin
    Name := S;
    Alias_ := '';
  end
  else
  begin
    Name := Trim(Copy(S, 1, I - 1));
    Alias_ := Trim(Copy(S, I + 4, MaxInt));
    CheckName(Alias_);
  end;
end;

function EscapeLike(const S: string): string;
var
  C: Char;
begin
  Result := '';
  for C in S do
  begin
    if C in ['%', '_', '\'] then Result := Result + '\';
    Result := Result + C;
  end;
end;

procedure AddParams(var P: TDbValues; const More: array of TDbValue);
var
  I, N: Integer;
begin
  if Length(More) = 0 then Exit;
  N := Length(P);
  SetLength(P, N + Length(More));
  for I := 0 to High(More) do P[N + I] := More[I];
end;

function JsonToDb(J: TJson): TDbValue;
var
  I: Int64;
begin
  if J = nil then Exit(DbNull);
  case J.Kind of
    jkNull: Result := DbNull;
    jkBool: Result := J.AsBool;
    jkNumber:
      if J.TryInt(I) then Result := I
      else
      begin
        Result := J.AsString;
        { with an exponent, only Double can parse it }
        if Pos('E', UpperCase(Result.S)) > 0 then
        begin
          if not J.TryFloat(Result.D) then raise EHttp.Create(422, 'Invalid number: ' + Copy(J.AsString, 1, 40));
          Result.Kind := dkFloat;
          Result.S := '';
        end
        else
          Result.Kind := dkDecimal;
      end;
    jkString: Result := J.AsString;
  else
    Result := J.AsString;
    Result.Kind := dkJson;
  end;
end;

function JsonToPairs(J: TJson): TDbValues;
var
  C: TJson;
  N: Integer;
begin
  Result := nil;
  if (J = nil) or (J.Kind <> jkObject) then raise EQuery.Create('Expected a JSON object with the fields');
  SetLength(Result, J.Count * 2);
  C := J.First;
  N := 0;
  while C <> nil do
  begin
    Result[N] := C.Key;
    Result[N + 1] := JsonToDb(C);
    Inc(N, 2);
    C := C.Next;
  end;
end;

function CompareDbValues(const A, B: TDbValue): Integer;
const
  Numbers = [dkInt, dkUInt, dkBool, dkFloat, dkDecimal, dkDate, dkDateTime, dkTime];
var
  X, Y: Double;
begin
  if A.IsNull or B.IsNull then Exit(Ord(B.IsNull) - Ord(A.IsNull));
  if (A.Kind in [dkInt, dkBool]) and (B.Kind in [dkInt, dkBool]) then
  begin
    if A.I < B.I then Result := -1 else Result := Ord(A.I > B.I);
    Exit;
  end;
  if (A.Kind in Numbers) and (B.Kind in Numbers) then
  begin
    X := A.AsFloat;
    Y := B.AsFloat;
    if X < Y then Result := -1 else Result := Ord(X > Y);
    Exit;
  end;
  Result := CompareStr(A.AsText, B.AsText);
end;

function CheckOp(const Op: string): string;
const
  Ops: array[0..17] of string = ('=', '<>', '!=', '<', '>', '<=', '>=', 'LIKE', 'NOT LIKE', 'LIKE BINARY',
    'REGEXP', 'NOT REGEXP', 'RLIKE', 'NOT RLIKE', '&', '|', '^', '<=>');
var
  O: string;
begin
  if Op = '=' then Exit(Op);
  Result := UpperCase(Trim(Op));
  for O in Ops do
    if O = Result then Exit;
  raise EQuery.Create('Invalid operator: ' + Op);
end;

{ "a->b->c": what follows the first arrow, as a JSON path }
function JsonPath(const S: string): string;
var
  Part, Rest: string;
  I: Integer;
  C: Char;
begin
  Result := '$';
  Rest := S;
  repeat
    I := Pos('->', Rest);
    if I = 0 then
    begin
      Part := Rest;
      Rest := '';
    end
    else
    begin
      Part := Copy(Rest, 1, I - 1);
      Rest := Copy(Rest, I + 2, MaxInt);
    end;
    if Part = '' then raise EQuery.Create('Invalid JSON path: ' + S);
    for C in Part do
      if not (C in ['a'..'z', 'A'..'Z', '0'..'9', '_', '-', '[', ']']) then
        raise EQuery.Create('Invalid JSON path: ' + S);
    I := Pos('[', Part);
    if I = 0 then Result := Result + '."' + Part + '"'
    else
    begin { list[0] }
      if I > 1 then Result := Result + '."' + Copy(Part, 1, I - 1) + '"';
      Part := Copy(Part, I, MaxInt);
      while Part <> '' do
      begin
        I := Pos(']', Part);
        if (Part[1] <> '[') or (I < 3) or (StrToIntDef(Copy(Part, 2, I - 2), -1) < 0) then
          raise EQuery.Create('Invalid JSON path: ' + S);
        Result := Result + '[' + IntToStr(StrToInt(Copy(Part, 2, I - 2))) + ']';
        Part := Copy(Part, I + 1, MaxInt);
      end;
    end;
  until Rest = '';
end;

{ splits 'column->path'; False if not JSON }
function SplitJson(const S: string; out Col, Path: string): Boolean;
var
  I: Integer;
begin
  I := Pos('->', S);
  Result := I > 0;
  if not Result then Exit;
  Col := Copy(S, 1, I - 1);
  Path := JsonPath(Copy(S, I + 2, MaxInt));
end;

{ ---------- TQueryCore ---------- }

constructor TQueryCore.Create;
begin
  FDb := Db;
  S.Limit := -1;
end;

constructor TQueryCore.CreateTable(ADb: TDatabase; const Table: string);
begin
  Create;
  FDb := ADb;
  SetFrom(Table);
end;

procedure TQueryCore.SetFrom(const Table: string);
var
  A: string;
begin
  SplitAlias(Table, S.Table, A);
  S.QTable := QuoteTable(FDb.Dialect, S.Table);
  if A <> '' then S.QAlias := FDb.Dialect.Quote(A) else S.QAlias := '';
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

procedure TQueryCore.CopyFrom(Q: TQueryCore);
begin
  if Q.FDepth > 0 then raise EQuery.Create('Missing EndGroup');
  FDb := Q.FDb;
  S := Q.S;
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

function TQueryCore.Q(const Name: string): string;
var
  I: Integer;
  Table, Col, Path: string;
begin
  if Pos('->', Name) > 0 then
  begin
    SplitJson(Name, Col, Path);
    Exit(FDb.Dialect.JsonValue(Q(Col), Path));
  end;
  I := Length(Name);
  while (I > 0) and (Name[I] <> '.') do Dec(I);
  if I = 0 then
  begin
    Result := OwnColumn(Name);
    if Result = '' then Result := QuoteName(FDb.Dialect, Name);
    Exit;
  end;
  Table := Copy(Name, 1, I - 1);
  Col := Copy(Name, I + 1, MaxInt);
  { the table itself may get another name when it becomes a subquery }
  if SameText(Table, S.Table) and (S.Table <> '') then Table := MarkTable
  else Table := QuoteTable(FDb.Dialect, Table);
  if Col = '*' then Result := Table + '.*'
  else Result := Table + '.' + QuoteName(FDb.Dialect, Col);
end;

procedure TQueryCore.Param(const V: TDbValue);
begin
  SetLength(S.WhereP, Length(S.WhereP) + 1);
  S.WhereP[High(S.WhereP)] := V;
end;

function TQueryCore.Mark(const V: TDbValue): string;
begin
  if V.Kind = dkRaw then Exit(V.S);
  Param(V);
  Result := '?';
end;

procedure TQueryCore.Cond(const Bool, Sql: string);
begin
  if (S.Where <> '') and not S.Open then
  begin
    S.Where := S.Where + ' ' + Bool + ' ';
    if (FDepth = 0) and (Bool[1] = 'O') then S.HasOr := True;
  end;
  S.Where := S.Where + Sql;
  S.Open := False;
end;

procedure TQueryCore.Enclose;
begin
  if FDepth > 0 then raise EQuery.Create('Missing EndGroup');
  if S.HasOr then S.Where := '(' + S.Where + ')';
  S.HasOr := False;
end;

function TQueryCore.Embed(Sub: TQueryCore; out P: TDbValues): string;
begin
  if Sub = nil then raise EQuery.Create('Empty subquery');
  if Sub = Self then raise EQuery.Create('A query cannot contain itself');
  Result := Sub.Build('', P);
  Result := StringReplace(Result, MarkOuter, MarkTable, [rfReplaceAll]);
end;

procedure TQueryCore.DoWhere(const Bool, Col, Op: string; const V: TDbValue);
var
  O, Name, Path: string;
begin
  if Skipping then Exit;
  O := CheckOp(Op);
  if V.IsNull then
  begin
    if O = '=' then DoWhereNull(Bool, Col, False)
    else if (O = '<>') or (O = '!=') then DoWhereNull(Bool, Col, True)
    else if O = '<=>' then DoWhereNull(Bool, Col, False)
    else raise EQuery.Create('Comparison with null: use WhereNull or WhereNotNull');
    Exit;
  end;
  if (V.Kind = dkBool) and SplitJson(Col, Name, Path) then
  begin
    Cond(Bool, FDb.Dialect.JsonBool(Q(Name), Path, O, V.I <> 0));
    Exit;
  end;
  if O = '<=>' then
  begin
    DoNullSafe(Bool, Col, V);
    Exit;
  end;
  if V.Kind = dkRaw then Cond(Bool, Q(Col) + ' ' + O + ' ' + V.S)
  else
  begin
    Cond(Bool, Q(Col) + ' ' + O + ' ?');
    Param(V);
  end;
end;

procedure TQueryCore.DoWhereSub(const Bool, Col, Op: string; Sub: TQueryCore);
var
  P: TDbValues;
begin
  if Sub = nil then
  begin { in delphi mode, Where('x', '=', nil) lands here }
    DoWhere(Bool, Col, Op, DbNull);
    Exit;
  end;
  if Skipping then Exit;
  Cond(Bool, Q(Col) + ' ' + CheckOp(Op) + ' (' + Embed(Sub, P) + ')');
  AddParams(S.WhereP, P);
end;

procedure TQueryCore.DoSubWhere(const Bool: string; Sub: TQueryCore; const Op: string; const V: TDbValue);
var
  P: TDbValues;
begin
  if Skipping then Exit;
  Cond(Bool, '(' + Embed(Sub, P) + ') ' + CheckOp(Op) + ' ');
  AddParams(S.WhereP, P);
  S.Where := S.Where + Mark(V);
end;

procedure TQueryCore.DoWherePairs(const Bool: string; const Pairs: array of TDbValue);
var
  I: Integer;
begin
  if Skipping or (Length(Pairs) = 0) then Exit;
  if Odd(Length(Pairs)) then raise EQuery.Create('Where expects pairs: column, value, column, value...');
  DoGroup(Bool, False);
  I := 0;
  while I < High(Pairs) do
  begin
    DoWhere('AND', Pairs[I].AsText, '=', Pairs[I + 1]);
    Inc(I, 2);
  end;
  DoEndGroup;
end;

procedure TQueryCore.DoWhereNot(const Bool, Col, Op: string; const V: TDbValue);
begin
  if Skipping then Exit;
  DoGroup(Bool, True);
  DoWhere('AND', Col, Op, V);
  DoEndGroup;
end;

procedure TQueryCore.DoWhereMany(const Bool: string; const Cols: array of string; const Op: string; const V: TDbValue;
  const Glue: string; Negate: Boolean);
var
  C: string;
begin
  if Skipping then Exit;
  if Length(Cols) = 0 then raise EQuery.Create('Provide at least one column');
  DoGroup(Bool, Negate);
  for C in Cols do DoWhere(Glue, C, Op, V);
  DoEndGroup;
end;

function Marks(N: Integer): string;
var
  I: Integer;
begin
  Result := '';
  SetLength(Result, N * 3 - 2);
  FillChar(Result[1], Length(Result), ' ');
  for I := 0 to N - 1 do
  begin
    Result[I * 3 + 1] := '?';
    if I < N - 1 then Result[I * 3 + 2] := ',';
  end;
end;

procedure TQueryCore.DoWhereIn(const Bool, Col: string; const V: array of TDbValue; Negate: Boolean);
begin
  if not Skipping then DoWhereInExpr(Bool, Q(Col), V, Negate);
end;

procedure TQueryCore.DoWhereInExpr(const Bool, Expr: string; const V: array of TDbValue; Negate: Boolean);
var
  I, N, At: Integer;
begin
  if Length(V) = 0 then
  begin
    if Negate then Cond(Bool, '1 = 1') else Cond(Bool, '0 = 1');
    Exit;
  end;
  { pads to the next power of 2 by repeating the last value: the database sees few
    distinct statements and reuses the prepared ones }
  N := 1;
  while N < Length(V) do N := N * 2;
  if Length(S.WhereP) + N > FDb.Dialect.MaxParams div 2 then N := Length(V);
  if Negate then Cond(Bool, Expr + ' NOT IN (' + Marks(N) + ')') else Cond(Bool, Expr + ' IN (' + Marks(N) + ')');
  At := Length(S.WhereP);
  SetLength(S.WhereP, At + N);
  for I := 0 to N - 1 do
    if I < Length(V) then S.WhereP[At + I] := V[I] else S.WhereP[At + I] := V[High(V)];
end;

procedure TQueryCore.DoWhereInSub(const Bool, Col: string; Sub: TQueryCore; Negate: Boolean);
var
  P: TDbValues;
  Op: string;
begin
  if Skipping then Exit;
  if Negate then Op := ' NOT IN (' else Op := ' IN (';
  Cond(Bool, Q(Col) + Op + Embed(Sub, P) + ')');
  AddParams(S.WhereP, P);
end;

procedure TQueryCore.DoWhereInJson(const Bool, Col: string; List: TJson; Negate: Boolean);
var
  V: TDbValues;
  C: TJson;
  N: Integer;
begin
  if Skipping then Exit;
  V := nil;
  if List <> nil then
  begin
    if List.Kind <> jkArray then raise EQuery.Create('WhereIn expects a JSON array');
    SetLength(V, List.Count);
    C := List.First;
    N := 0;
    while C <> nil do
    begin
      V[N] := JsonToDb(C);
      Inc(N);
      C := C.Next;
    end;
  end;
  DoWhereIn(Bool, Col, V, Negate);
end;

procedure TQueryCore.DoWhereNull(const Bool, Col: string; Negate: Boolean);
begin
  if Skipping then Exit;
  if Negate then Cond(Bool, Q(Col) + ' IS NOT NULL') else Cond(Bool, Q(Col) + ' IS NULL');
end;

function BetweenOp(Negate: Boolean): string;
begin
  if Negate then Result := ' NOT BETWEEN ' else Result := ' BETWEEN ';
end;

procedure TQueryCore.DoBetween(const Bool, Col: string; const A, B: TDbValue; Negate: Boolean);
begin
  if Skipping then Exit;
  Cond(Bool, Q(Col) + BetweenOp(Negate));
  S.Where := S.Where + Mark(A) + ' AND ';
  S.Where := S.Where + Mark(B);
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
  Cond(Bool, Q(Col) + BetweenOp(Negate) + Q(Range[0]) + ' AND ' + Q(Range[1]));
end;

procedure TQueryCore.DoValueBetween(const Bool: string; const V: TDbValue; const Range: array of string; Negate: Boolean);
begin
  if Skipping then Exit;
  if Length(Range) <> 2 then raise EQuery.Create('WhereValueBetween expects two columns');
  Cond(Bool, '');
  S.Where := S.Where + Mark(V) + BetweenOp(Negate) + Q(Range[0]) + ' AND ' + Q(Range[1]);
end;

procedure TQueryCore.DoNullSafe(const Bool, Col: string; const V: TDbValue);
begin
  if Skipping then Exit;
  Cond(Bool, FDb.Dialect.NullSafeEquals(Q(Col)));
  Param(V);
end;

procedure TQueryCore.DoWhereDate(const Bool: string; Part: TDatePart; const Col, Op: string; const V: TDbValue);
var
  P: TDbValue;
begin
  if Skipping then Exit;
  P := V;
  if V.Kind in [dkDate, dkDateTime] then
    case Part of
      dpDate: P := FormatDateTime('yyyy-mm-dd', V.D);
      dpTime: P := FormatDateTime('hh:nn:ss', V.D);
      dpDay: P := StrToInt64(FormatDateTime('d', V.D));
      dpMonth: P := StrToInt64(FormatDateTime('m', V.D));
      dpYear: P := StrToInt64(FormatDateTime('yyyy', V.D));
    end
  else if (Part in [dpDay, dpMonth, dpYear]) and (V.Kind = dkText) then P := V.AsInt;
  if P.IsNull then raise EQuery.Create('WhereDate with a null value: use WhereNull');
  Cond(Bool, FDb.Dialect.DatePart(Part, Q(Col)) + ' ' + CheckOp(Op) + ' ');
  S.Where := S.Where + Mark(P);
end;

procedure TQueryCore.DoWhereNow(const Bool, Col, Op: string);
begin
  if Skipping then Exit;
  Cond(Bool, Q(Col) + ' ' + Op + ' ?');
  Param(AppNow());
end;

procedure TQueryCore.DoWhereToday(const Bool, Col, Op: string);
begin
  DoWhereDate(Bool, dpDate, Col, Op, AppNow());
end;

procedure TQueryCore.DoWhereColumn(const Bool, A, Op, B: string);
begin
  if Skipping then Exit;
  Cond(Bool, Q(A) + ' ' + CheckOp(Op) + ' ' + Q(B));
end;

procedure TQueryCore.DoExists(const Bool: string; Sub: TQueryCore; Negate: Boolean);
var
  P: TDbValues;
begin
  if Skipping then Exit;
  if Negate then Cond(Bool, 'NOT EXISTS (' + Embed(Sub, P) + ')')
  else Cond(Bool, 'EXISTS (' + Embed(Sub, P) + ')');
  AddParams(S.WhereP, P);
end;

procedure TQueryCore.DoLike(const Bool, Col, Text: string; Negate, CaseSensitive: Boolean);
begin
  if Skipping then Exit;
  Cond(Bool, FDb.Dialect.Like(Q(Col), Negate, CaseSensitive));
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

function DbToJsonText(const V: TDbValue): string;
begin
  case V.Kind of
    dkNull: Result := 'null';
    dkBool: if V.I <> 0 then Result := 'true' else Result := 'false';
    dkInt, dkUInt, dkFloat, dkDecimal, dkJson: Result := V.AsText;
    dkRaw: raise EQuery.Create('Db.Raw is not allowed inside JSON');
  else
    Result := JsonString(V.AsText);
  end;
end;

procedure TQueryCore.DoJsonContains(const Bool, Col: string; const V: TDbValue; Negate: Boolean);
var
  C, Path, Sql: string;
begin
  if Skipping then Exit;
  SplitJsonCol(Col, C, Path);
  Sql := FDb.Dialect.JsonContains(Q(C), Path);
  if Negate then Sql := 'NOT ' + Sql;
  Cond(Bool, Sql);
  Param(DbToJsonText(V));
end;

procedure TQueryCore.DoJsonContains(const Bool, Col: string; const V: array of TDbValue; Negate: Boolean);
var
  I: Integer;
  T: string;
  J: TDbValue;
begin
  T := '';
  for I := 0 to High(V) do
  begin
    if I > 0 then T := T + ',';
    T := T + DbToJsonText(V[I]);
  end;
  J := '[' + T + ']';
  J.Kind := dkJson;
  DoJsonContains(Bool, Col, J, Negate);
end;

procedure TQueryCore.DoJsonKey(const Bool, Col: string; Negate: Boolean);
var
  C, Path, Sql: string;
begin
  if Skipping then Exit;
  if not SplitJson(Col, C, Path) then raise EQuery.Create('Use column->key: ' + Col);
  Sql := FDb.Dialect.JsonHasKey(Q(C), Path);
  if Negate then Sql := 'NOT ' + Sql;
  Cond(Bool, Sql);
end;

procedure TQueryCore.DoJsonLength(const Bool, Col, Op: string; const V: TDbValue);
var
  C, Path: string;
begin
  if Skipping then Exit;
  SplitJsonCol(Col, C, Path);
  Cond(Bool, FDb.Dialect.JsonLength(Q(C), Path) + ' ' + CheckOp(Op) + ' ');
  S.Where := S.Where + Mark(V);
end;

procedure TQueryCore.DoFullText(const Bool: string; const Cols: array of string; const Text, Mode: string);
var
  C, L: string;
begin
  if Skipping then Exit;
  L := '';
  for C in Cols do
  begin
    if L <> '' then L := L + ', ';
    L := L + Q(C);
  end;
  if L = '' then raise EQuery.Create('WhereFullText needs columns');
  Cond(Bool, FDb.Dialect.FullText(L, Mode));
  Param(Text);
end;

procedure TQueryCore.DoRaw(const Bool, Sql: string; const V: array of TDbValue);
begin
  if Skipping then Exit;
  Cond(Bool, '(' + Sql + ')');
  AddParams(S.WhereP, V);
end;

procedure TQueryCore.DoGroup(const Bool: string; Negate: Boolean);
begin
  if Skipping then
  begin
    Inc(FSkipDepth); { skips everything up to the matching EndGroup }
    Exit;
  end;
  if Negate then Cond(Bool, 'NOT (') else Cond(Bool, '(');
  S.Open := True;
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
  if S.Open then S.Where := S.Where + '1 = 1';
  S.Where := S.Where + ')';
  S.Open := False;
  Dec(FDepth);
end;

procedure TQueryCore.DoWhen(Condition: Boolean);
begin
  if FSkipDepth > 0 then Exit;
  { When(a).When(b).X: X only runs if both hold }
  FSkip := FSkip or not Condition;
end;

procedure Append(var L: string; const Item: string);
begin
  if L <> '' then L := L + ', ';
  L := L + Item;
end;

procedure TQueryCore.DoSelect(const Cols: array of string; Add: Boolean);
var
  C, Name, A: string;
begin
  if Skipping then Exit;
  if not Add then
  begin
    S.Cols := '';
    S.ColsP := nil;
  end;
  for C in Cols do
  begin
    if C = '*' then
    begin
      Append(S.Cols, '*');
      Continue;
    end;
    SplitAlias(C, Name, A);
    if (A = '') and (Pos('->', Name) > 0) then
      { the column is named after the path }
      Append(S.Cols, Q(Name) + ' AS ' + FDb.Dialect.Quote(Name))
    else if A = '' then Append(S.Cols, Q(Name))
    else Append(S.Cols, Q(Name) + ' AS ' + FDb.Dialect.Quote(A));
  end;
end;

procedure TQueryCore.DoSelectRaw(const Sql: string; const V: array of TDbValue);
begin
  if Skipping then Exit;
  Append(S.Cols, Sql);
  AddParams(S.ColsP, V);
end;

procedure TQueryCore.DoSelectSub(Sub: TQueryCore; const Alias_: string);
var
  P: TDbValues;
  Sql: string;
begin
  if Skipping then Exit;
  Sql := Embed(Sub, P);
  { keeps the regular columns }
  if S.Cols = '' then S.Cols := DefaultCols;
  if S.Cols = '*' then S.Cols := MarkTable + '.*';
  Append(S.Cols, '(' + Sql + ') AS ' + QuoteName(FDb.Dialect, Alias_));
  AddParams(S.ColsP, P);
end;

procedure TQueryCore.DoDistinct;
begin
  if not Skipping then S.Distinct := True;
end;

procedure TQueryCore.DoJoin(const Kind, Table, A, Op, B: string);
begin
  if Skipping then Exit;
  if (Pos('.', A) = 0) or (Pos('.', B) = 0) then
    raise EQuery.Create('In a Join, use table.column');
  DoJoinClause(Kind, Table, JoinOn(A, Op, B));
end;

procedure TQueryCore.DoJoinClause(const Kind, Table: string; On_: TJoinClause);
var
  Name, A, Sql: string;
begin
  if Skipping then Exit;
  SplitAlias(Table, Name, A);
  Sql := ' ' + Kind + ' JOIN ' + QuoteTable(FDb.Dialect, Name);
  if A <> '' then Sql := Sql + ' AS ' + FDb.Dialect.Quote(A);
  if (On_ = nil) or (On_.S.Where = '') then raise EQuery.Create('Join without a condition: use CrossJoin');
  if On_.FDepth > 0 then raise EQuery.Create('Missing EndGroup');
  S.Joins := S.Joins + Sql + ' ON ' + On_.S.Where;
  AddParams(S.JoinsP, On_.S.WhereP);
end;

procedure TQueryCore.DoJoinSub(const Kind: string; Sub: TQueryCore; const Alias_: string; On_: TJoinClause);
var
  P: TDbValues;
begin
  if Skipping then Exit;
  if (On_ = nil) or (On_.S.Where = '') then raise EQuery.Create('Join without a condition');
  S.Joins := S.Joins + ' ' + Kind + ' JOIN (' + Embed(Sub, P) + ') AS ' + QuoteName(FDb.Dialect, Alias_) + ' ON ' + On_.S.Where;
  AddParams(S.JoinsP, P);
  AddParams(S.JoinsP, On_.S.WhereP);
end;

procedure TQueryCore.DoCrossJoin(const Table: string);
var
  Name, A: string;
begin
  if Skipping then Exit;
  SplitAlias(Table, Name, A);
  S.Joins := S.Joins + ' CROSS JOIN ' + QuoteTable(FDb.Dialect, Name);
  if A <> '' then S.Joins := S.Joins + ' AS ' + FDb.Dialect.Quote(A);
end;

procedure TQueryCore.DoLateral(const Kind: string; Sub: TQueryCore; const Alias_: string);
var
  P: TDbValues;
begin
  if Skipping then Exit;
  S.Joins := S.Joins + ' ' + FDb.Dialect.LateralJoin(Kind, Embed(Sub, P), QuoteName(FDb.Dialect, Alias_));
  AddParams(S.JoinsP, P);
end;

procedure TQueryCore.DoUnion(Query: TQueryCore; All: Boolean);
var
  P: TDbValues;
  Sql: string;
begin
  if Skipping then Exit;
  Sql := Embed(Query, P);
  if All then S.Unions := S.Unions + ' UNION ALL (' + Sql + ')'
  else S.Unions := S.Unions + ' UNION (' + Sql + ')';
  AddParams(S.UnionsP, P);
end;

procedure TQueryCore.DoOrder(const Col: string; Desc: Boolean);
var
  N: Integer;
  Sql: string;
begin
  if Skipping then Exit;
  Sql := Q(Col);
  if Desc then Sql := Sql + ' DESC';
  Append(S.Order, Sql);
  N := Length(S.OrderCols);
  SetLength(S.OrderCols, N + 1);
  S.OrderCols[N].Col := Col;
  S.OrderCols[N].Desc := Desc;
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

procedure TQueryCore.DoOrderRaw(const Sql: string; const V: array of TDbValue);
begin
  if Skipping then Exit;
  Append(S.Order, Sql);
  AddParams(S.OrderP, V);
  SetLength(S.OrderCols, Length(S.OrderCols) + 1);
end;

procedure TQueryCore.DoOrderSub(Sub: TQueryCore; Desc: Boolean);
var
  P: TDbValues;
  Sql: string;
begin
  if Skipping then Exit;
  Sql := '(' + Embed(Sub, P) + ')';
  if Desc then Sql := Sql + ' DESC';
  DoOrderRaw(Sql, P);
end;

procedure TQueryCore.DoLatest(const Col: string; Desc: Boolean);
begin
  if Col = '' then DoOrder(LatestCol, Desc) else DoOrder(Col, Desc);
end;

procedure TQueryCore.DoRandom(Seed: Int64);
begin
  DoOrderRaw(FDb.Dialect.RandomOrder(Seed), []);
end;

procedure TQueryCore.DoInOrderOf(const Col: string; const V: array of TDbValue);
var
  Sql, C: string;
  I: Integer;
begin
  if Skipping or (Length(V) = 0) then Exit;
  C := Q(Col);
  Sql := 'CASE';
  for I := 0 to High(V) do Sql := Sql + ' WHEN ' + C + ' = ? THEN ' + IntToStr(I);
  DoOrderRaw(Sql + ' ELSE ' + IntToStr(Length(V)) + ' END', V);
end;

procedure TQueryCore.DoReorder;
begin
  if Skipping then Exit;
  S.Order := '';
  S.OrderP := nil;
  S.OrderCols := nil;
end;

procedure TQueryCore.DoReorder(const Col, Direction: string);
begin
  if Skipping then Exit;
  DoReorder;
  DoOrder(Col, Direction);
end;

procedure TQueryCore.DoGroupBy(const Cols: array of string);
var
  C: string;
begin
  if Skipping then Exit;
  for C in Cols do Append(S.Group, Q(C));
end;

procedure TQueryCore.DoGroupByRaw(const Sql: string; const V: array of TDbValue);
begin
  if Skipping then Exit;
  Append(S.Group, Sql);
  AddParams(S.GroupP, V);
end;

procedure TQueryCore.DoHavingRaw(const Bool, Sql: string; const V: array of TDbValue);
begin
  if Skipping then Exit;
  if S.Having <> '' then S.Having := S.Having + ' ' + Bool + ' ';
  S.Having := S.Having + Sql;
  AddParams(S.HavingP, V);
end;

procedure TQueryCore.DoHaving(const Bool, Col, Op: string; const V: TDbValue);
begin
  if Skipping then Exit;
  if V.IsNull then raise EQuery.Create('Having with null: use HavingNull');
  if V.Kind = dkRaw then DoHavingRaw(Bool, Q(Col) + ' ' + CheckOp(Op) + ' ' + V.S, [])
  else DoHavingRaw(Bool, Q(Col) + ' ' + CheckOp(Op) + ' ?', [V]);
end;

procedure TQueryCore.DoHavingBetween(const Bool, Col: string; const A, B: TDbValue);
begin
  if Skipping then Exit;
  DoHavingRaw(Bool, Q(Col) + ' BETWEEN ? AND ?', [A, B]);
end;

procedure TQueryCore.DoHavingNull(const Bool, Col: string; Negate: Boolean);
begin
  if Skipping then Exit;
  if Negate then DoHavingRaw(Bool, Q(Col) + ' IS NOT NULL', []) else DoHavingRaw(Bool, Q(Col) + ' IS NULL', []);
end;

procedure TQueryCore.DoLimit(N: Int64);
begin
  if Skipping then Exit;
  if N < 0 then N := -1;
  S.Limit := N;
end;

procedure TQueryCore.DoOffset(N: Int64);
begin
  if Skipping then Exit;
  if N < 0 then N := 0;
  S.Offset := N;
end;

procedure TQueryCore.DoForPage(Page: Int64; PerPage: Integer);
begin
  if Skipping then Exit;
  if Page < 1 then Page := 1;
  if PerPage < 1 then PerPage := 1;
  S.Limit := PerPage;
  if Page - 1 > High(Int64) div PerPage then S.Offset := High(Int64) else S.Offset := (Page - 1) * PerPage;
end;

procedure TQueryCore.DoLock(Update_: Boolean);
begin
  if Skipping then Exit;
  if Update_ then S.Lock := 1 else S.Lock := 2;
end;

procedure TQueryCore.DoAllRows;
begin
  if not Skipping then S.AllRows := True;
end;

{ replaces the markers with the table name }
function TQueryCore.Resolve(const Sql: string; DropPrefix: Boolean): string;
var
  Own, Prefix: string;
  I, N, From: Integer;
  P: PChar;

  procedure Put(const T: string);
  begin
    if T = '' then Exit;
    Move(T[1], P^, Length(T));
    Inc(P, Length(T));
  end;

begin
  N := 0;
  if S.QAlias <> '' then Own := S.QAlias else Own := S.QTable;
  if (S.Joins <> '') and not DropPrefix then Prefix := Own + '.' else Prefix := '';
  for I := 1 to Length(Sql) do
    if Sql[I] = MarkTable then Inc(N, Length(Own))
    else if Sql[I] = MarkPrefix then Inc(N, Length(Prefix))
    else Inc(N);
  Result := '';
  SetLength(Result, N);
  P := PChar(Result);
  From := 1;
  for I := 1 to Length(Sql) do
    if Sql[I] in [MarkTable, MarkPrefix] then
    begin
      Move(Sql[From], P^, I - From);
      Inc(P, I - From);
      if Sql[I] = MarkTable then Put(Own) else Put(Prefix);
      From := I + 1;
    end;
  if From <= Length(Sql) then Move(Sql[From], P^, Length(Sql) - From + 1);
end;

procedure TQueryCore.CheckOpen;
begin
  if FDepth > 0 then raise EQuery.Create('Missing EndGroup');
  if FSkip or (FSkipDepth > 0) then raise EQuery.Create('When/Unless without a method after it');
end;

function TQueryCore.WhereSql: string;
var
  E: string;
begin
  Result := S.Where;
  E := ExtraWhere;
  if E <> '' then
    if Result = '' then Result := E
    else if S.HasOr then Result := '(' + Result + ') AND ' + E
    else Result := Result + ' AND ' + E;
  if Result <> '' then Result := ' WHERE ' + Result;
end;

function TQueryCore.Build(const Cols: string; out P: TDbValues): string;
var
  Saved: TQueryState;
  Prepared: Boolean;
  C, Tail: string;
begin
  CheckOpen;
  Prepared := NeedsPrepare;
  if Prepared then
  begin
    Saved := S;
    Prepare;
  end;
  try
    C := Cols;
    P := nil;
    if C = '' then
    begin
      C := S.Cols;
      if C = '' then C := DefaultCols;
      P := Copy(S.ColsP);
    end;
    Result := 'SELECT ';
    if S.Distinct then Result := Result + 'DISTINCT ';
    Result := Result + C + ' FROM ' + S.QTable;
    if S.QAlias <> '' then Result := Result + ' AS ' + S.QAlias;
    Result := Result + S.Joins + WhereSql;
    if S.Group <> '' then Result := Result + ' GROUP BY ' + S.Group;
    if S.Having <> '' then Result := Result + ' HAVING ' + S.Having;
    AddParams(P, S.FromP);
    AddParams(P, S.JoinsP);
    AddParams(P, S.WhereP);
    AddParams(P, S.GroupP);
    AddParams(P, S.HavingP);
    AddParams(P, S.UnionsP);
    AddParams(P, S.OrderP);
    Tail := '';
    if S.Order <> '' then Tail := ' ORDER BY ' + S.Order;
    { limit as a parameter: different pages use the same prepared statement }
    if (S.Limit >= 0) or (S.Offset > 0) then
    begin
      Tail := Tail + ' LIMIT ?';
      if S.Limit >= 0 then AddParams(P, [S.Limit]) else AddParams(P, [High(Int64)]);
      if S.Offset > 0 then
      begin
        Tail := Tail + ' OFFSET ?';
        AddParams(P, [S.Offset]);
      end;
    end;
    if S.Lock <> 0 then
    begin
      if not FDb.InTransaction then raise EQuery.Create('LockForUpdate and SharedLock need a transaction');
      if S.Lock = 1 then Tail := Tail + FDb.Dialect.ForUpdate else Tail := Tail + FDb.Dialect.SharedLock;
    end;
    if S.Unions = '' then Result := Resolve(Result + Tail)
    else Result := '(' + Resolve(Result) + ')' + S.Unions + Resolve(Tail, True);
  finally
    if Prepared then S := Saved;
  end;
end;

procedure TQueryCore.Run(Sink: TDbSink; const Cols: string);
var
  P: TDbValues;
  Sql: string;
begin
  Sql := FDb.Dialect.Finish(Build(Cols, P));
  FDb.Fetch(Sql, P, Sink);
end;

function TQueryCore.ToSql: string;
var
  P: TDbValues;
begin
  Result := Build('', P);
end;

function TQueryCore.GetBindings: TDbValues;
begin
  Build('', Result);
end;

function TQueryCore.ToRawSql: string;
var
  P: TDbValues;
begin
  Result := Build('', P);
  Result := InlineParams(FDb.Dialect, Result, P);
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
procedure TQueryCore.Wrap(const Fn: string; out Sql: string; out P: TDbValues);
begin
  Sql := 'SELECT ' + Fn + ' FROM (' + Build('', P) + ') AS ' + FDb.Dialect.Quote('aggregate_table');
end;

function TQueryCore.Aggregate(const Fn, Col: string): TDbValue;
var
  P: TDbValues;
  C, Sql: string;
  Saved: TQueryState;
begin
  if Col = '*' then C := '*' else C := Q(Col);
  Saved := S;
  try
    S.Order := '';
    S.OrderP := nil;
    S.Limit := -1;
    S.Offset := 0;
    if (S.Group <> '') or (S.Unions <> '') or (S.Having <> '') or (S.Distinct and (Col = '*')) then
    begin
      if Col <> '*' then C := QuoteName(FDb.Dialect, Copy(Col, LastDelimiter('.', Col) + 1, MaxInt));
      Wrap(Fn + '(' + C + ')', Sql, P);
    end
    else
    begin
      if S.Distinct then C := 'DISTINCT ' + C;
      S.Distinct := False;
      Sql := Build(Fn + '(' + C + ')', P);
    end;
  finally
    S := Saved;
  end;
  Result := FDb.Scalar(Sql, P);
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
  P: TDbValues;
  Saved: TQueryState;
  Sql: string;
begin
  if (S.Unions <> '') or (S.Group <> '') or (S.Having <> '') or (S.Distinct and (S.Offset > 0)) then
  begin
    Wrap('1', Sql, P);
    Exit(not FDb.Scalar(Sql + ' LIMIT 1', P).IsNull);
  end;
  Saved := S;
  if (S.Limit < 0) or (S.Limit > 1) then S.Limit := 1;
  { the order does not change the result and may refer to a Select alias }
  S.Distinct := False;
  S.Order := '';
  S.OrderP := nil;
  try
    Sql := Build('1', P);
  finally
    S := Saved;
  end;
  Result := not FDb.Scalar(Sql, P).IsNull;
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
  A: string;
begin
  SplitAlias(Col, Result, A);
  if A <> '' then Result := A
  else if Pos('->', Result) = 0 then Result := Copy(Result, LastDelimiter('.', Result) + 1, MaxInt);
end;

function TQueryCore.Pluck(const Col: string): TDbValues;
var
  Sink: TPluckSink;
  Saved: TQueryState;
begin
  Sink := TPluckSink.Create;
  Saved := S;
  try
    { an existing Select is honored: SelectRaw('sum(x) as total').Pluck('total') }
    if S.Cols <> '' then Sink.Name := ResultName(Col) else DoSelect([Col], False);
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
    S := Saved;
    Sink.Free;
  end;
end;

function TQueryCore.Pluck(const Col, Key: string): TJson;
var
  Sink: TJsonSink;
  Saved: TQueryState;
  R, V, K: TJson;
begin
  Result := TJson.New(jkObject);
  Sink := TJsonSink.Create;
  Saved := S;
  try
    Sink.List := TJson.New(jkArray);
    if S.Cols = '' then DoSelect([Col, Key], False);
    Run(Sink);
    R := Sink.List.First;
    if (R <> nil) and (Saved.Cols <> '') and ((R.Find(ResultName(Col)) = nil) or (R.Find(ResultName(Key)) = nil)) then
    begin
      Sink.List := TJson.New(jkArray);
      DoSelect([Col, Key], False);
      Run(Sink);
      R := Sink.List.First;
    end;
    while R <> nil do
    begin
      V := R.Find(ResultName(Col));
      K := R.Find(ResultName(Key));
      Result.Attach(K.AsString, V.Clone);
      R := R.Next;
    end;
  finally
    S := Saved;
    Sink.Free;
  end;
end;

function TQueryCore.Implode(const Col, Glue: string): string;
var
  V: TDbValues;
  I: Integer;
begin
  V := Pluck(Col);
  Result := '';
  for I := 0 to High(V) do
  begin
    if I > 0 then Result := Result + Glue;
    Result := Result + V[I].AsText;
  end;
end;

function TQueryCore.Value(const Col: string): TDbValue;
var
  V: TDbValues;
  L: Int64;
begin
  L := S.Limit;
  S.Limit := 1;
  try
    V := Pluck(Col);
  finally
    S.Limit := L;
  end;
  if V = nil then Result := DbNull else Result := V[0];
end;

function TQueryCore.ValueOrFail(const Col: string): TDbValue;
var
  L: Int64;
  V: TDbValues;
begin
  L := S.Limit;
  S.Limit := 1;
  try
    V := Pluck(Col);
  finally
    S.Limit := L;
  end;
  if V = nil then NoRows;
  Result := V[0];
end;

function TQueryCore.SoleValue(const Col: string): TDbValue;
var
  L: Int64;
  V: TDbValues;
begin
  L := S.Limit;
  S.Limit := 2;
  try
    V := Pluck(Col);
  finally
    S.Limit := L;
  end;
  if V = nil then NoRows;
  if Length(V) > 1 then raise EMultipleRecordsFound.Create('More than one record found');
  Result := V[0];
end;

{ ---- writing ---- }

function TQueryCore.InsertSql(const Cols: TStringArray; const Rows: array of TDbValues; out P: TDbValues): string;
var
  C, One, L: string;
  I, J, N: Integer;
begin
  L := '';
  for C in Cols do Append(L, C);
  Result := 'INSERT INTO ' + S.QTable + ' (' + L + ') VALUES ';
  P := nil;
  SetLength(P, Length(Rows) * Length(Cols));
  N := 0;
  for I := 0 to High(Rows) do
  begin
    One := '';
    for J := 0 to High(Cols) do
      if Rows[I][J].Kind = dkRaw then Append(One, Rows[I][J].S)
      else
      begin
        Append(One, '?');
        P[N] := Rows[I][J];
        Inc(N);
      end;
    if I > 0 then Result := Result + ', ';
    Result := Result + '(' + One + ')';
  end;
  SetLength(P, N);
end;

{ rows as pairs -> columns (from the first row) and values in the same order }
procedure TQueryCore.Tabulate(const Rows: array of TDbValues; out Cols, QCols: TStringArray; out Data: TRowPairs);
var
  I, J, K, N: Integer;
begin
  Cols := nil;
  QCols := nil;
  Data := nil;
  N := Length(Rows[0]) div 2;
  SetLength(Cols, N);
  SetLength(QCols, N);
  for J := 0 to N - 1 do
  begin
    Cols[J] := Rows[0][J * 2].AsText;
    QCols[J] := InsertCol(Cols[J]);
    for K := 0 to J - 1 do
      if Cols[K] = Cols[J] then raise EQuery.Create('Duplicate column: ' + Cols[J]);
  end;
  SetLength(Data, Length(Rows));
  for I := 0 to High(Rows) do
  begin
    if Length(Rows[I]) <> N * 2 then
      raise EQuery.Create('All rows must have the same columns, as name and value pairs');
    SetLength(Data[I], N);
    for J := 0 to N - 1 do
    begin
      K := J; { almost always in the same order }
      if Rows[I][K * 2].S <> Cols[J] then
      begin
        K := 0;
        while (K < N) and (Rows[I][K * 2].S <> Cols[J]) do Inc(K);
        if K = N then raise EQuery.Create('Missing column ' + Cols[J] + ' in one of the rows');
      end;
      Data[I][J] := Rows[I][K * 2 + 1];
    end;
  end;
end;

function TQueryCore.InsertRows(const Rows: array of TDbValues; Ignore: Boolean): Int64;
var
  Cols, QCols: TStringArray;
  Data: TRowPairs;
  P: TDbValues;
  Sql: string;
  R: TDbResult;
  At, N, Per: Integer;
begin
  Result := 0;
  if Length(Rows) = 0 then Exit;
  if Length(Rows[0]) = 0 then
  begin
    FDb.Run(FDb.Dialect.EmptyInsert(S.QTable), nil, nil, R);
    Exit(R.Affected);
  end;
  Tabulate(Rows, Cols, QCols, Data);
  { splits only if it exceeds the database's parameter limit }
  Per := FDb.Dialect.MaxParams div Length(Cols);
  At := 0;
  while At < Length(Data) do
  begin
    N := Length(Data) - At;
    if N > Per then N := Per;
    Sql := InsertSql(QCols, Copy(Data, At, N), P);
    if Ignore then Sql := FDb.Dialect.InsertIgnore(Sql);
    FDb.Run(FDb.Dialect.Finish(Sql), P, nil, R);
    Inc(Result, R.Affected);
    Inc(At, N);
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
  C: TJson;
  N: Integer;
begin
  if (Data <> nil) and (Data.Kind = jkArray) then
  begin
    SetLength(Rows, Data.Count);
    C := Data.First;
    N := 0;
    while C <> nil do
    begin
      Rows[N] := JsonToPairs(C);
      Inc(N);
      C := C.Next;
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
  P: TDbValues;
  Sql: string;
  R: TDbResult;
  Sink: TScalarSink;
begin
  if Length(Pairs) = 0 then
  begin
    P := nil;
    Sql := FDb.Dialect.EmptyInsert(S.QTable);
  end
  else
  begin
    Tabulate([DbParams(Pairs)], Cols, QCols, Data);
    Sql := InsertSql(QCols, Data, P);
  end;
  Sink := TScalarSink.Create;
  try
    FDb.Run(FDb.Dialect.Finish(Sql + FDb.Dialect.ReturningKey(FDb.Dialect.Quote(KeyCol))), P, Sink, R);
    if Sink.Got then Result := Sink.Value.AsInt else Result := R.LastId;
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
  P: TDbValues;
  C, L, Sql: string;
  R: TDbResult;
begin
  L := '';
  for C in Cols do Append(L, QuoteName(FDb.Dialect, C));
  Sql := 'INSERT INTO ' + S.QTable + ' (' + L + ') ' + Resolve(Embed(Sub, P));
  FDb.Run(FDb.Dialect.Finish(Sql), P, nil, R);
  Result := R.Affected;
end;

function TQueryCore.Upsert(const Rows: array of TDbValues; const UniqueBy, Update_: array of string): Int64;
var
  Cols, QCols, QK, QU: TStringArray;
  Data: TRowPairs;
  P: TDbValues;
  C, K: string;
  R: TDbResult;
  I: Integer;
  IsKey: Boolean;
  All: TRowPairs;
  Up: TStringArray;

  procedure Add(var L: TStringArray; const Item: string);
  begin
    SetLength(L, Length(L) + 1);
    L[High(L)] := Item;
  end;

begin
  Result := 0;
  if Length(Rows) = 0 then Exit;
  SetLength(All, Length(Rows));
  for I := 0 to High(Rows) do All[I] := Copy(Rows[I]);
  Up := nil;
  for C in Update_ do Add(Up, C);
  PrepareUpsert(All, Up);
  Tabulate(All, Cols, QCols, Data);
  QK := nil;
  QU := nil;
  for K in UniqueBy do Add(QK, InsertCol(K));
  if Length(Up) > 0 then
    for C in Up do Add(QU, InsertCol(C))
  else
    for I := 0 to High(Cols) do
    begin
      IsKey := False;
      for K in UniqueBy do IsKey := IsKey or (K = Cols[I]);
      if not IsKey then Add(QU, QCols[I]);
    end;
  if (QK = nil) or (QU = nil) then
    raise EQuery.Create('Upsert needs the unique columns and at least one column to update');
  FDb.Run(FDb.Dialect.Finish(InsertSql(QCols, Data, P) + FDb.Dialect.UpsertTail(QK, QU)), P, nil, R);
  Result := R.Affected;
end;

function TQueryCore.Upsert(const Rows: array of TDbValues; const UniqueBy: array of string): Int64;
begin
  Result := Upsert(Rows, UniqueBy, []);
end;

procedure TQueryCore.NeedWhere(const What: string);
begin
  if (S.Where = '') and not S.AllRows then
    raise EQuery.Create(What + ' without Where would affect the whole table. If that is what you want, use AllRows');
  if (S.Group <> '') or (S.Unions <> '') or (S.Offset > 0) or (S.Distinct) then
    raise EQuery.Create(What + ' does not accept GroupBy, Union, Distinct or Offset');
  if (S.Joins <> '') and ((S.Limit >= 0) or (S.Order <> '')) then
    raise EQuery.Create(What + ' with Join does not accept OrderBy or Limit');
end;

procedure TQueryCore.RunUpdate(const Sets: string; const SetP: TDbValues; out Affected: Int64);
var
  Saved: TQueryState;
  Prepared: Boolean;
  P: TDbValues;
  Tail, Sql: string;
  R: TDbResult;
begin
  CheckOpen;
  Prepared := NeedsPrepare;
  if Prepared then
  begin
    Saved := S;
    Prepare;
  end;
  try
    Tail := WhereSql;
    if S.Order <> '' then Tail := Tail + ' ORDER BY ' + S.Order;
    if S.Limit >= 0 then Tail := Tail + ' LIMIT ' + IntToStr(S.Limit);
    P := Copy(S.JoinsP);
    AddParams(P, SetP);
    AddParams(P, S.WhereP);
    AddParams(P, S.OrderP);
    if Sets = '' then Sql := FDb.Dialect.DeleteSql(S.QTable, S.QAlias, S.Joins, Tail)
    else Sql := FDb.Dialect.UpdateSql(S.QTable, S.QAlias, S.Joins, Sets, Tail);
    Sql := Resolve(Sql);
  finally
    if Prepared then S := Saved;
  end;
  FDb.Run(FDb.Dialect.Finish(Sql), P, nil, R);
  Affected := R.Affected;
end;

function TQueryCore.Update(const Values: array of TDbValue): Int64;
var
  Sets, Col, Path: string;
  I: Integer;
  V: TDbValue;
  P, Pairs: TDbValues;
begin
  NeedWhere('Update');
  if (Length(Values) = 0) or Odd(Length(Values)) then
    raise EQuery.Create('Update expects pairs: column, value, column, value...');
  Pairs := DbParams(Values);
  PrepareUpdate(Pairs);
  Sets := '';
  P := nil;
  I := 0;
  while I < High(Pairs) do
  begin
    V := Pairs[I + 1];
    if SplitJson(Pairs[I].AsText, Col, Path) then
    begin
      if V.Kind = dkRaw then raise EQuery.Create('Db.Raw is not allowed for a field inside JSON');
      if V.Kind in [dkBool, dkJson, dkNull] then V := DbToJsonText(V);
      Append(Sets, FDb.Dialect.JsonSet(Q(Col), Path, Pairs[I + 1].Kind in [dkBool, dkJson, dkNull]));
      AddParams(P, [V]);
    end
    else if V.Kind = dkRaw then Append(Sets, Q(Pairs[I].AsText) + ' = ' + V.S)
    else
    begin
      Append(Sets, Q(Pairs[I].AsText) + ' = ?');
      AddParams(P, [V]);
    end;
    Inc(I, 2);
  end;
  RunUpdate(Sets, P, Result);
end;

function TQueryCore.Update(Data: TJson): Int64;
begin
  Result := Update(JsonToPairs(Data));
end;

function TQueryCore.UpdateOrInsert(const Attributes, Values: array of TDbValue): Boolean;
var
  F: TQueryCore;
  P: TDbValues;
begin
  F := CloneCore;
  F.DoWherePairs('AND', Attributes);
  if F.Exists then
  begin
    if Length(Values) > 0 then F.Update(Values);
    Exit(True);
  end;
  P := DbParams(Attributes);
  AddParams(P, Values);
  Result := Insert(P);
end;

function Plus(Q: TQueryCore; const Cols, Extra: array of TDbValue; const Sign: string): TDbValues;
var
  I: Integer;
  C, N: string;
begin
  if (Length(Cols) = 0) or Odd(Length(Cols)) then raise EQuery.Create('Provide pairs: column, quantity');
  Result := nil;
  I := 0;
  while I < High(Cols) do
  begin
    if not (Cols[I + 1].Kind in [dkInt, dkUInt, dkFloat, dkDecimal]) then
      raise EQuery.Create('Increment and Decrement only accept numbers');
    C := Q.Q(Cols[I].AsText);
    N := Cols[I + 1].AsText;
    { only digits, sign, dot and exponent get here: the value is numeric }
    AddParams(Result, [Cols[I].AsText, DbRaw('coalesce(' + C + ', 0) ' + Sign + ' (' + N + ')')]);
    Inc(I, 2);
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
  FDb.Unprepared(FDb.Dialect.TruncateSql(S.QTable));
end;

{ ---- cursor ---- }

{ ensures an order by columns and returns how many there are }
function TQueryCore.OrderedCols: Integer;
var
  O: TOrderCol;
begin
  if S.Order = '' then DoOrder(KeyCol, False);
  for O in S.OrderCols do
    if O.Col = '' then raise EQuery.Create('CursorPaginate only accepts ordering by columns');
  Result := Length(S.OrderCols);
end;

{ (a > ?) or (a = ? and (b > ? ...)); with a backward cursor, reverses the order }
procedure TQueryCore.CursorWhere(const C: TCursor);
var
  I: Integer;
  Cols: array of TOrderCol;
  Op: string;
  V: TDbValues;
begin
  Cols := Copy(S.OrderCols);
  SetLength(V, Length(Cols));
  { the cursor comes from the client: a null or an object as the value means tampering, or a column that allows NULL }
  for I := 0 to High(Cols) do
  begin
    if not (C.Values.Find(Cols[I].Col).Kind in [jkNumber, jkString, jkBool]) then
      raise EHttp.Create(422, 'Invalid cursor.');
    try
      V[I] := JsonToDb(C.Values.Find(Cols[I].Col));
    except
      on EHttp do raise EHttp.Create(422, 'Invalid cursor.');
    end;
  end;
  if not C.PointsToNext then
  begin
    DoReorder;
    for I := 0 to High(Cols) do DoOrder(Cols[I].Col, not Cols[I].Desc);
    Cols := Copy(S.OrderCols);
  end;
  Enclose;
  for I := 0 to High(Cols) do
  begin
    if I > 0 then
    begin
      DoGroup('OR', False);
      DoWhere('AND', Cols[I - 1].Col, '=', V[I - 1]);
    end;
    DoGroup('AND', False);
    if Cols[I].Desc then Op := '<' else Op := '>';
    DoWhere('AND', Cols[I].Col, Op, V[I]);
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

function JoinOn(const A, B: string): TJoinClause;
begin
  Result := TJoinClause.Create;
  Result.DoWhereColumn('AND', A, '=', B);
end;

function JoinOn(const A, Op, B: string): TJoinClause;
begin
  Result := TJoinClause.Create;
  Result.DoWhereColumn('AND', A, Op, B);
end;

function TJoinClause.On_(const A, B: string): TJoinClause;
begin
  Result := On_(A, '=', B);
end;

function TJoinClause.On_(const A, Op, B: string): TJoinClause;
begin
  DoWhereColumn('AND', A, Op, B);
  Result := Self;
end;

function TJoinClause.OrOn(const A, B: string): TJoinClause;
begin
  Result := OrOn(A, '=', B);
end;

function TJoinClause.OrOn(const A, Op, B: string): TJoinClause;
begin
  DoWhereColumn('OR', A, Op, B);
  Result := Self;
end;

function TJoinClause.Where(const Col: string; const V: TDbValue): TJoinClause;
begin
  Result := Where(Col, '=', V);
end;

function TJoinClause.Where(const Col, Op: string; const V: TDbValue): TJoinClause;
begin
  DoWhere('AND', Col, Op, V);
  Result := Self;
end;

function TJoinClause.OrWhere(const Col: string; const V: TDbValue): TJoinClause;
begin
  Result := OrWhere(Col, '=', V);
end;

function TJoinClause.OrWhere(const Col, Op: string; const V: TDbValue): TJoinClause;
begin
  DoWhere('OR', Col, Op, V);
  Result := Self;
end;

function TJoinClause.WhereIn(const Col: string; const V: array of TDbValue): TJoinClause;
begin
  DoWhereIn('AND', Col, V, False);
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

function TJoinClause.WhereRaw(const Sql: string; const V: array of TDbValue): TJoinClause;
begin
  DoRaw('AND', Sql, V);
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
  FMax := Base.S.Limit;
  FOffset := Base.S.Offset;
  if FById and ((Base.S.Order <> '') or (Base.S.Offset > 0)) then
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
  N: Integer;
begin
  if FOpen then
  begin
    UnwindScope(FOuter);
    FOpen := False;
  end;
  if FDone or (FMax = 0) then Exit(nil);
  BeginScope;
  FOpen := True;
  N := FSize;
  if (FMax >= 0) and (FMax < N) then N := FMax;
  Result := FBase.CloneCore;
  Result.S.Limit := N;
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
    Result.S.Offset := FOffset;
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
  R: TJson;
begin
  if (Col = '') or (Rows.Count = 0) then Exit(DbNull);
  R := Rows[Rows.Count - 1].Find(Copy(Col, LastDelimiter('.', Col) + 1, MaxInt));
  Result := JsonToDb(R);
end;

function NextRows(Reader: TChunkReader): TJson;
var
  B: TQueryCore;
begin
  B := Reader.Next;
  if B = nil then Exit(nil);
  Result := (B as TBuilder).Get;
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

procedure TTextSink.Describe(const Col: TDbColumn; var R: TColJson);
begin
end;

procedure TTextSink.Start(Stmt: TDbStmt);
var
  I: Integer;
  M: TTextMap;
begin
  if Stmt.MapKey <> MapKey then
  begin
    Stmt.ColumnsChanged;
    M := TTextMap.Create;
    Stmt.Map := M;
    SetLength(M.Cols, Length(Stmt.Cols));
    for I := 0 to High(Stmt.Cols) do
    begin
      M.Cols[I].Prefix := JsonString(Stmt.Cols[I].Name) + ':';
      M.Cols[I].Mode := cmPlain;
      Describe(Stmt.Cols[I], M.Cols[I]);
    end;
    Stmt.MapKey := MapKey;
  end;
  FMap := Stmt.Map;
end;

procedure WriteCell(var W: TJsonWriter; C: PDbCell; const M: TColJson);
var
  B: PChar;
  Len: SizeInt;
  V: Int64;
begin
  if C^.Kind = dkNull then
  begin
    W.Null;
    Exit;
  end;
  case M.Mode of
    cmBool:
      begin
        if CellToInt(C) <> 0 then W.Raw('true', 4) else W.Raw('false', 5);
        Exit;
      end;
    cmDate:
      begin
        W.DateOnly(CellToFloat(C));
        Exit;
      end;
    cmDateTime:
      begin
        W.Date(CellToFloat(C));
        Exit;
      end;
    cmFormat:
      begin
        if C^.D = 0 then W.Null else W.Text(FormatDateChars(M.Format, CellToFloat(C)));
        Exit;
      end;
    cmText:
      begin
        if C^.Kind in [dkText, dkJson] then W.TextOf(C^.P, C^.Len) else W.Text(CellToText(C));
        Exit;
      end;
    cmEnum:
      if C^.Kind in [dkInt, dkUInt, dkBool] then
      begin
        if (C^.I < 0) or (C^.I > High(M.Names)) then raise EQuery.Create('Value not in the enum: ' + IntToStr(C^.I));
        W.Text(M.Names[C^.I]);
        Exit;
      end;
    cmDecimal:
      begin
        V := CellToMoney(C);
        W.Text(FixedMoney(V, M.Decimals));
        Exit;
      end;
  end;
  case C^.Kind of
    dkInt, dkUInt, dkBool:
      if (C^.Kind = dkUInt) and (C^.I < 0) then W.Add(UIntToStr(QWord(C^.I))) else W.Int(C^.I);
    dkFloat: W.Float(C^.D);
    dkDecimal:
      begin { strips trailing zeros: 10.5000 -> 10.5 }
        B := C^.P;
        Len := C^.Len;
        if IndexByte(B^, Len, Ord('.')) >= 0 then
        begin
          while (B + Len - 1)^ = '0' do Dec(Len);
          if (B + Len - 1)^ = '.' then Dec(Len);
        end;
        W.Raw(B, Len);
      end;
    dkText: W.TextOf(C^.P, C^.Len);
    dkJson: W.Raw(C^.P, C^.Len);
  else
    W.Text(CellToText(C));
  end;
end;

procedure TTextSink.Row(Cells: PDbCell);
var
  I: Integer;
  First: Boolean;
  M: TTextMap;
  C: ^TColJson;
begin
  M := TTextMap(FMap);
  if Rows > 0 then Writer.Ch(',');
  Inc(Rows);
  Writer.Ch('{');
  First := True;
  for I := 0 to High(M.Cols) do
  begin
    C := @M.Cols[I];
    if C^.Mode = cmSkip then Continue;
    if First then First := False else Writer.Ch(',');
    Writer.Add(C^.Prefix);
    WriteCell(Writer, @Cells[I], C^);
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
  L: Int64;
begin
  L := S.Limit;
  S.Limit := 1;
  try
    Result := Get.First;
  finally
    S.Limit := L;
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
  L: Int64;
  R: TJson;
begin
  L := S.Limit;
  S.Limit := 2;
  try
    R := Get;
  finally
    S.Limit := L;
  end;
  if R.Count = 0 then NoRows;
  if R.Count > 1 then raise EMultipleRecordsFound.Create('More than one record found');
  Result := R.First;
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
  C, N: TJson;
begin
  if Rows.Count <= Keep then Exit(Rows);
  Result := TJson.New(jkArray);
  C := Rows.First;
  while Result.Count < Keep do
  begin
    N := C.Next;
    Result.Add('', C.Detach);
    C := N;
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
  Page_.S.Limit := PerPage + 1;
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
  C: TCursor;
  Rows, Back, R, N: TJson;
  More: Boolean;
  Names: TStringArray;
  I: Integer;
  Prev, Next: string;

  function Encode(Item: TJson; ToNext: Boolean): string;
  var
    V: TDbValues;
    K: Integer;
    F: TJson;
  begin
    SetLength(V, Length(Names));
    for K := 0 to High(Names) do
    begin
      F := Item.Find(Copy(Names[K], LastDelimiter('.', Names[K]) + 1, MaxInt));
      if F = nil then raise EQuery.Create('CursorPaginate needs the column ' + Names[K] + ' in the Select');
      V[K] := JsonToDb(F);
    end;
    Result := EncodeCursor(Names, V, ToNext);
  end;

begin
  if PerPage < 1 then PerPage := 1;
  Page_ := Clone;
  SetLength(Names, Page_.OrderedCols);
  for I := 0 to High(Names) do Names[I] := Page_.S.OrderCols[I].Col;
  C := DecodeCursor(Cursor);
  for I := 0 to High(Names) do
    if (C.Values <> nil) and (C.Values.Find(Names[I]) = nil) then C.Values := nil;
  if C.Values <> nil then Page_.CursorWhere(C) else C.PointsToNext := True;
  Page_.S.Limit := PerPage + 1;
  Rows := Page_.Get;
  More := Rows.Count > PerPage;
  Rows := DropLast(Rows, PerPage);
  if not C.PointsToNext then
  begin
    { came in reverse order }
    Back := TJson.New(jkArray);
    R := Rows.First;
    while R <> nil do
    begin
      N := R.Next;
      Back.Prepend(R.Detach);
      R := N;
    end;
    Rows := Back;
  end;
  Prev := '';
  Next := '';
  if Rows.Count > 0 then
  begin
    if (C.Values <> nil) and (C.PointsToNext or More) then Prev := Encode(Rows.First, False);
    if More or not C.PointsToNext then Next := Encode(Rows[Rows.Count - 1], True);
  end;
  Result := TCursorPaginator.Create(Rows, PerPage, Prev, Next, CursorName);
end;

procedure TBuilder.Chunk(Size: Integer; Proc: TRowsProc);
var
  R: TChunkReader;
  Rows: TJson;
begin
  if S.Order = '' then R := TChunkReader.Create(Self, Size, KeyCol, False) else R := TChunkReader.Create(Self, Size, '', False);
  try
    repeat
      Rows := NextRows(R);
      if Rows <> nil then Proc(Rows);
    until Rows = nil;
  finally
    R.Free;
  end;
end;

procedure TBuilder.Chunk(Size: Integer; Proc: TRowsMethod);
var
  R: TChunkReader;
  Rows: TJson;
begin
  if S.Order = '' then R := TChunkReader.Create(Self, Size, KeyCol, False) else R := TChunkReader.Create(Self, Size, '', False);
  try
    repeat
      Rows := NextRows(R);
      if Rows <> nil then Proc(Rows);
    until Rows = nil;
  finally
    R.Free;
  end;
end;

procedure TBuilder.ChunkById(Size: Integer; Proc: TRowsProc; const Col: string);
var
  R: TChunkReader;
  Rows: TJson;
begin
  R := TChunkReader.Create(Self, Size, Col, False);
  try
    repeat
      Rows := NextRows(R);
      if Rows <> nil then Proc(Rows);
    until Rows = nil;
  finally
    R.Free;
  end;
end;

procedure TBuilder.ChunkById(Size: Integer; Proc: TRowsMethod; const Col: string);
var
  R: TChunkReader;
  Rows: TJson;
begin
  R := TChunkReader.Create(Self, Size, Col, False);
  try
    repeat
      Rows := NextRows(R);
      if Rows <> nil then Proc(Rows);
    until Rows = nil;
  finally
    R.Free;
  end;
end;

procedure TBuilder.Each(Proc: TRowProc; Size: Integer);
var
  R: TJson;
begin
  for R in Lazy(Size) do Proc(R);
end;

procedure TBuilder.Each(Proc: TRowMethod; Size: Integer);
var
  R: TJson;
begin
  for R in Lazy(Size) do Proc(R);
end;

function TBuilder.Lazy(Size: Integer): TLazyRows;
begin
  Result := TLazyRows.Create;
  Result.FBase := Self;
  Result.FSize := Size;
  if S.Order = '' then Result.FCol := KeyCol;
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
  P: TDbValues;
begin
  Result := TBuilder.Create;
  Result.FDb := Self;
  Result.S.QTable := '(' + Result.Embed(Sub, P) + ')';
  Result.S.QAlias := QuoteName(Dialect, Alias_);
  Result.S.FromP := P;
end;

end.
