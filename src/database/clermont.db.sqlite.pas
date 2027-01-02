{ SQLite driver: the database is a file, with no server to install. Loads the system library (libsqlite3) on first use.
  The same code must work here and on MySQL, so what SQLite lacks is done in another way: a change to a column rebuilds the
  table, an UPDATE with JOIN becomes a subquery, and values follow the type of the column. Only what has no way at all
  raises an error that says so. }
unit Clermont.Db.Sqlite;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Db.Driver;

implementation

uses
  Math, Clermont.Unicode, Clermont.Db.Sqlite.Lib, Clermont.Db.Sqlite.Sql, Clermont.Db.Sqlite.Functions;

const
  { longest wait for another connection that is writing }
  MaxBusyMs = 5000;

type
  { type the table declares for the column; deNone = expression or a type with nothing special }
  TDeclared = (deNone, deDate, deDateTime, deTime, deDecimal, deJson, deText, deInteger);

  TColumnInfo = record
    Declared: TDeclared;
    IsUnsigned: Boolean;
    { characters, digits, bits of the integer or places of the second, depending on the type; Scale = decimal places }
    Size, Scale: Integer;
  end;

  { what is needed to store or compare a parameter }
  TParamInfo = record
    Column: string;
    IsWrite, IsKnown: Boolean;
    Info: TColumnInfo;
  end;

  TLiteStmt = class(TDbStmt)
  public
    Handle: THandle_;
    Sql: string;
    Busy: Boolean;
    IsInsert: Boolean;
    Used: QWord;
    Info: array of TColumnInfo;
    Params: array of TParamInfo;
    destructor Destroy; override;
  end;

  TLiteConn = class(TDbConn)
  private
    FConn: THandle_;
    FState: TLiteState;
    FFile: string;
    FStmts: array of TLiteStmt;
    FMaxStmts: Integer;
    FTick: QWord;
    procedure Failed(const Sql: string);
    function Compile(Sql: PChar; Len: PtrInt; out Tail: PChar): TLiteStmt;
    function Prepare(const Sql: string): TLiteStmt;
    procedure Describe(Statement: TLiteStmt);
    procedure Bind(Statement: TLiteStmt; const Params: TDbValues);
    function Step(Statement: TLiteStmt): Boolean;
    procedure Fetch(Statement: TLiteStmt; Sink: TDbSink; out Res: TDbResult);
    procedure DescribeParams(Statement: TLiteStmt);
    procedure FindCompared(Statement: TLiteStmt; Index: Integer);
    function Rows(const Sql: string; const Params: array of TDbValue): TDbRows;
    procedure Truncate(const Table: string);
    function Special(const Sql: string): Boolean;
    function AlterTable(const Sql: string): Boolean;
    procedure RenameIndex(const Table, Old, New_: string);
  public
    constructor Create(const Settings: TDbConfig);
    destructor Destroy; override;
    procedure Run(const Sql: string; const Params: TDbValues; Sink: TDbSink; out Res: TDbResult); override;
    procedure Exec(const Sql: string); override;
    function StillOpen: Boolean; override;
  end;

  TLiteDialect = class(TDbDialect)
  public
    constructor Create;
    function Quote(const Name: string): string; override;
    function QuoteAny(const Name: string): string; override;
    function CompileTable(Table: TTableDef): TStringArray; override;
    function TableExistsSql: string; override;
    function TablesSql: string; override;
    function ViewsSql: string; override;
    function ColumnsSql: string; override;
    function IndexesSql: string; override;
    function ForeignKeysSql: string; override;
    function ServerSql: string; override;
    function OpenConnectionsSql: string; override;
    function DumpSchema(Fetch: TDbFetch): string; override;
    function DisableForeignSql: string; override;
    function EnableForeignSql: string; override;
    function Compound(const Sql: string): string; override;
    function UnionTail(const Sql, Tail: string): string; override;
    function HavingIsWhere(const Cols, Having: string): Boolean; override;
    function Operator_(const Op: string): string; override;
    function MigrationLockSql(TimeoutSeconds: Integer): string; override;
    function MigrationUnlockSql: string; override;
    function UpsertTail(const QuotedKeys, QuotedCols: array of string): string; override;
    function MaxParams: Integer; override;
    function ForUpdate: string; override;
    function SharedLock: string; override;
    function JsonValue(const Col, Path: string): string; override;
    function JsonBool(const Col, Path, Op: string; Value: Boolean): string; override;
    function JsonContains(const Col, Path: string): string; override;
    function JsonHasKey(const Col, Path: string): string; override;
    function JsonLength(const Col, Path: string): string; override;
    function JsonSet(const Col, Path: string; AsJson: Boolean): string; override;
    function DatePart(Part: TDatePart; const Col: string): string; override;
    function Like(const Col: string; Negate, CaseSensitive: Boolean): string; override;
    function FullText(const Cols, Mode: string): string; override;
    function NullSafeEquals(const Col: string): string; override;
    function RandomOrder(Seed: Int64): string; override;
    function InsertIgnore(const InsertSql: string): string; override;
    function UpdateSql(const QTable, QAlias, Joins, Sets, Tail: string): string; override;
    function DeleteSql(const QTable, QAlias, Joins, Tail: string): string; override;
    function LateralJoin(const Kind, Sub, QAlias: string): string; override;
    function BeginSql: string; override;
  end;

  TLiteDriver = class(TDbDriver)
  public
    constructor Create;
    function DefaultPort: Word; override;
    function Connect(const Config: TDbConfig): TDbConn; override;
  end;

procedure Unsupported(const What: string);
begin
  raise EDb.Create(0, '', 'SQLite does not support ' + What);
end;

{ ---------- connection ---------- }

destructor TLiteStmt.Destroy;
begin
  if Handle <> nil then sqlite3_finalize(Handle);
  inherited Destroy;
end;

constructor TLiteConn.Create(const Settings: TDbConfig);
var
  Wait: Integer;
begin
  inherited Create;
  if (Settings.Database = '') or (Settings.Database[1] = ':') then
    raise EDb.Create(0, '', 'SQLite needs a file in DB_DATABASE, for example database/database.sqlite');
  LoadSqlite;
  FFile := ExpandFileName(Settings.Database);
  if not DirectoryExists(ExtractFileDir(FFile)) then
    raise EDb.Create(14, '', 'The folder of the SQLite database does not exist: ' + ExtractFileDir(FFile));
  FMaxStmts := Settings.MaxStatements;
  if FMaxStmts < 1 then FMaxStmts := 1;
  if sqlite3_open_v2(PChar(FFile), FConn, OPEN_FLAGS, nil) <> SQLITE_OK then Failed('');
  Wait := MaxBusyMs;
  if (Settings.TimeoutMs > 0) and (Settings.TimeoutMs < Wait) then Wait := Settings.TimeoutMs;
  sqlite3_busy_timeout(FConn, Wait);
  FState := TLiteState.Create(FFile);
  FState.Install(FConn);
  { WAL: reading does not wait for whoever is writing }
  Exec('PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA foreign_keys=ON');
end;

destructor TLiteConn.Destroy;
var
  Statement: TLiteStmt;
begin
  for Statement in FStmts do Statement.Free;
  if FConn <> nil then sqlite3_close_v2(FConn);
  FState.Free;
  inherited Destroy;
end;

procedure TLiteConn.Failed(const Sql: string);
var
  Code: Integer;
  Msg: string;
  Error: EDb;
begin
  if FConn = nil then raise EDb.Create(0, '', 'Not enough memory for SQLite');
  Code := sqlite3_extended_errcode(FConn);
  Msg := sqlite3_errmsg(FConn);
  case Code of
    CONSTRAINT_UNIQUE, CONSTRAINT_PRIMARYKEY: Error := EDbDuplicate.Create(Code, '23000', Msg);
    CONSTRAINT_FOREIGNKEY: Error := EDbForeignKey.Create(Code, '23000', Msg);
  else
    if (Code and $FF = SQLITE_BUSY) or (Code and $FF = SQLITE_LOCKED) then Error := EDbDeadlock.Create(Code, '40001', Msg)
    else Error := EDb.Create(Code, '', Msg + ' (' + FFile + ')');
  end;
  Error.Sql := Sql;
  raise Error;
end;

{ nil when there is only space or a comment }
function TLiteConn.Compile(Sql: PChar; Len: PtrInt; out Tail: PChar): TLiteStmt;
var
  Handle: THandle_;
  Text: string;
begin
  Result := nil;
  if sqlite3_prepare_v2(FConn, Sql, Len, Handle, Tail) <> SQLITE_OK then Failed(Sql);
  if Handle = nil then Exit;
  Result := TLiteStmt.Create;
  Result.Handle := Handle;
  SetString(Text, Sql, Min(Tail - Sql, 32));
  Text := UpperCase(TrimLeft(Text));
  Result.IsInsert := (Copy(Text, 1, 6) = 'INSERT') or (Copy(Text, 1, 7) = 'REPLACE');
  SetString(Result.Sql, Sql, Tail - Sql);
  try
    Describe(Result);
    if sqlite3_bind_parameter_count(Handle) > 0 then DescribeParams(Result);
  except
    Result.Free;
    raise;
  end;
end;

function TLiteConn.Prepare(const Sql: string): TLiteStmt;
var
  I, Slot: Integer;
  Tail: PChar;
  Rest: TLiteStmt;
begin
  Inc(FTick);
  for I := 0 to High(FStmts) do
    { a statement still delivering rows cannot run again: the inner one gets its own }
    if not FStmts[I].Busy and (FStmts[I].Sql = Sql) then
    begin
      FStmts[I].Used := FTick;
      Exit(FStmts[I]);
    end;
  Result := Compile(PChar(Sql), Length(Sql), Tail);
  if Result = nil then raise EDb.Create(0, '', 'Empty SQL statement');
  try
    { a second statement would be ignored in silence }
    Rest := nil;
    while (Tail^ <> #0) and (Tail^ in [' ', #9, #10, #13, ';']) do Inc(Tail);
    if Tail^ <> #0 then Rest := Compile(Tail, Length(Sql) - (Tail - PChar(Sql)), Tail);
    if Rest <> nil then
    begin
      Rest.Free;
      raise EDb.Create(0, '', 'Only one SQL statement at a time');
    end;
  except
    Result.Free;
    raise;
  end;
  { the text asked for, which is the key of the cache }
  Result.Sql := Sql;
  Result.Used := FTick;
  Slot := -1;
  if Length(FStmts) >= FMaxStmts then
    for I := 0 to High(FStmts) do
      if not FStmts[I].Busy and ((Slot < 0) or (FStmts[I].Used < FStmts[Slot].Used)) then Slot := I;
  if Slot < 0 then
  begin
    Slot := Length(FStmts);
    SetLength(FStmts, Slot + 1);
  end
  else
    FStmts[Slot].Free;
  FStmts[Slot] := Result;
end;

function InfoOf(Decl: string): TColumnInfo;
var
  Name: string;
  Position: Integer;
begin
  Result := Default(TColumnInfo);
  Decl := LowerCase(Decl);
  Name := Decl;
  Position := 1;
  while (Position <= Length(Name)) and (Name[Position] in ['a'..'z']) do Inc(Position);
  SetLength(Name, Position - 1);
  Result.IsUnsigned := Pos('unsigned', Decl) > 0;
  if Pos('(', Decl) > 0 then
  begin
    Decl := Copy(Decl, Pos('(', Decl) + 1, MaxInt);
    Decl := Copy(Decl, 1, Pos(')', Decl) - 1);
    Position := Pos(',', Decl + ',');
    Result.Size := StrToIntDef(Trim(Copy(Decl, 1, Position - 1)), 0);
    Result.Scale := StrToIntDef(Trim(Copy(Decl, Position + 1, MaxInt)), 0);
  end;
  case Name of
    'datetime', 'timestamp': Result.Declared := deDateTime;
    'date': Result.Declared := deDate;
    'time': Result.Declared := deTime;
    'json': Result.Declared := deJson;
    'decimal', 'numeric': Result.Declared := deDecimal;
    'varchar', 'char': Result.Declared := deText;
    'bigint', 'int', 'integer', 'mediumint', 'smallint', 'tinyint':
      begin
        Result.Declared := deInteger;
        case Name of
          'int': Result.Size := 32;
          'mediumint': Result.Size := 24;
          'smallint': Result.Size := 16;
          'tinyint': Result.Size := 8;
        else
          Result.Size := 64;
        end;
      end;
  end;
end;

{ names and declared types of the columns }
procedure TLiteConn.Describe(Statement: TLiteStmt);
var
  I, Count: Integer;
begin
  Count := sqlite3_column_count(Statement.Handle);
  Statement.ColumnsChanged;
  SetLength(Statement.Cols, Count);
  SetLength(Statement.Info, Count);
  for I := 0 to Count - 1 do
  begin
    Statement.Cols[I].Name := sqlite3_column_name(Statement.Handle, I);
    Statement.Cols[I].Kind := dkText;
    Statement.Info[I] := InfoOf(sqlite3_column_decltype(Statement.Handle, I));
  end;
end;

{ which column each parameter is stored in or compared with }
procedure TLiteConn.DescribeParams(Statement: TLiteStmt);
var
  Uses_: TParamUses;
  Table: string;
  Cols: TDbRows;
  Infos: array of TColumnInfo;
  I, ColumnIndex: Integer;
begin
  Uses_ := MapParams(Statement.Sql, Table);
  SetLength(Statement.Params, sqlite3_bind_parameter_count(Statement.Handle));
  Cols := nil;
  { pragma has no parameters of its own: no endless recursion }
  if Table <> '' then
    Cols := Rows('SELECT name, type FROM pragma_table_xinfo(''' + StringReplace(Table, '''', '''''', [rfReplaceAll]) + ''')', []);
  Infos := nil;
  SetLength(Infos, Length(Cols));
  for ColumnIndex := 0 to High(Cols) do Infos[ColumnIndex] := InfoOf(Cols[ColumnIndex][1]);
  for I := 0 to High(Statement.Params) do
  begin
    Statement.Params[I] := Default(TParamInfo);
    if I > High(Uses_) then Continue;
    Statement.Params[I].Column := Uses_[I].Column;
    Statement.Params[I].IsWrite := Uses_[I].IsWrite;
    { compared: only looked up if a date arrives }
    Statement.Params[I].IsKnown := Uses_[I].IsWrite or (Uses_[I].Column = '');
    if Uses_[I].IsWrite then
      for ColumnIndex := 0 to High(Cols) do
        if SameText(Cols[ColumnIndex][0], Uses_[I].Column) then
        begin
          Statement.Params[I].Info := Infos[ColumnIndex];
          Break;
        end;
  end;
end;

{ Dates are text: '2026-01-02T10:00' and '2026-01-02 10:00:00' only compare well once written alike. The column is looked for
  in the tables the statement mentions }
procedure TLiteConn.FindCompared(Statement: TLiteStmt; Index: Integer);
var
  Found: TDbRows;
  I: Integer;
begin
  Found := Rows('SELECT info.type FROM sqlite_master AS tables JOIN pragma_table_info(tables.name) AS info WHERE tables.type = ''table''' +
    ' AND instr(lower(?), lower(tables.name)) > 0 AND info.name = ? COLLATE NOCASE', [Statement.Sql, Statement.Params[Index].Column]);
  for I := 0 to High(Found) do
  begin
    Statement.Params[Index].Info := InfoOf(Found[I][0]);
    if Statement.Params[Index].Info.Declared = deDateTime then Break;
  end;
  Statement.Params[Index].IsKnown := True;
end;

type
  TRowsSink = class(TDbSink)
  public
    List: TDbRows;
    Stmt: TDbStmt;
    procedure Start(AStmt: TDbStmt); override;
    procedure Row(Cells: PDbCell); override;
  end;

procedure TRowsSink.Start(AStmt: TDbStmt);
begin
  Stmt := AStmt;
end;

procedure TRowsSink.Row(Cells: PDbCell);
var
  I: Integer;
begin
  SetLength(List, Length(List) + 1);
  SetLength(List[High(List)], Length(Stmt.Cols));
  for I := 0 to High(Stmt.Cols) do
    if Cells[I].Kind <> dkNull then List[High(List)][I] := CellToText(@Cells[I]);
end;

{ for the driver itself: outside the cache }
function TLiteConn.Rows(const Sql: string; const Params: array of TDbValue): TDbRows;
var
  Sink: TRowsSink;
  Statement: TLiteStmt;
  Tail: PChar;
  Res: TDbResult;
  I: Integer;
begin
  Sink := TRowsSink.Create;
  Statement := TLiteStmt.Create;
  try
    if sqlite3_prepare_v2(FConn, PChar(Sql), Length(Sql), Statement.Handle, Tail) <> SQLITE_OK then Failed(Sql);
    Statement.Sql := Sql;
    Describe(Statement);
    SetLength(Statement.Params, Length(Params));
    for I := 0 to High(Params) do Statement.Params[I].IsKnown := True;
    Bind(Statement, DbParams(Params));
    Fetch(Statement, Sink, Res);
    Result := Sink.List;
  finally
    Statement.Free;
    Sink.Free;
  end;
end;

{ Rounded to the places of the column (0 = whole seconds). Without zeros at the end, so that equal times are equal texts }
function DateTimeText(Moment: TDateTime; Places: Integer = 6): string;
var
  Days: Integer;
  Micros, Unit_: Int64;
  Seconds, I: Integer;
begin
  SplitDateTime(Moment, Days, Micros, True);
  Unit_ := 1;
  for I := Places to 5 do Unit_ := Unit_ * 10;
  Micros := (Micros + Unit_ div 2) div Unit_ * Unit_;
  if Micros >= 86400000000 then
  begin
    Dec(Micros, 86400000000);
    Inc(Days);
  end;
  Seconds := Micros div 1000000;
  Result := FormatDateTime('yyyy-mm-dd', Days) + Format(' %.2d:%.2d:%.2d', [Seconds div 3600, Seconds div 60 mod 60, Seconds mod 60]);
  Micros := Micros mod 1000000;
  if Micros = 0 then Exit;
  Result := Result + '.' + Format('%.6d', [Micros]);
  while Result[Length(Result)] = '0' do SetLength(Result, Length(Result) - 1);
end;

{ ParseIsoDate stops at milliseconds }
function ParseMoment(const Text: string; out Moment: TDateTime): Boolean;
var
  Position, I, Micros: Integer;
begin
  Result := ParseIsoDate(Text, Moment);
  if not Result then Exit;
  Position := Pos('.', Text);
  if Position = 0 then Exit;
  Micros := 0;
  for I := 4 to 6 do
  begin
    Micros := Micros * 10;
    if (Position + I <= Length(Text)) and (Text[Position + I] in ['0'..'9']) then Inc(Micros, Ord(Text[Position + I]) - Ord('0')) else Position := MaxInt div 2;
  end;
  Moment := Moment + Micros / 86400000000;
end;

function LooksLikeDate(const Text: string): Boolean;
begin
  Result := (Length(Text) >= 10) and (Length(Text) <= 35) and (Text[5] = '-') and (Text[8] = '-') and (Text[1] in ['0'..'9']) and
    (Text[10] in ['0'..'9']);
end;

{ Same errors as MySQL in strict mode: better to find out in development than on the day of the deploy }
procedure Reject(Code: Integer; const Column, What: string);
begin
  raise EDb.Create(Code, '22001', What + ' for column ''' + Column + '''');
end;

{ the value as the column would keep it }
function Fit(const Value: TDbValue; const Param: TParamInfo): TDbValue;
var
  Moment: TDateTime;
  Number, Limit: Double;
  Whole: Int64;
  Text: string;

  { numbers may arrive as text }
  function ReadNumber: Boolean;
  var
    Code: Integer;
  begin
    Result := Value.Kind in [dkFloat, dkInt, dkUInt, dkBool];
    if Value.Kind = dkFloat then Number := Value.Float
    else if Result then Number := Value.Int
    else
    begin
      Val(Trim(Value.AsText), Number, Code);
      Result := Code = 0;
    end;
  end;

begin
  Result := Value;
  case Param.Info.Declared of
    deDate, deDateTime:
      begin
        if Value.Kind in [dkDate, dkDateTime] then Moment := Value.Float
        else if (Value.Kind <> dkText) then Exit
        else if not ParseMoment(Value.Text, Moment) then
        begin
          if Param.IsWrite then Reject(1292, Param.Column, 'Incorrect date value: ''' + Value.Text + '''');
          Exit;
        end;
        if Param.Info.Declared = deDateTime then
          if Param.IsWrite then Result := DateTimeText(Moment, Param.Info.Size) else Result := DateTimeText(Moment)
        { a day compared with a day and a time: it only matches at midnight }
        else if Param.IsWrite or (Frac(Moment) = 0) then Result := FormatDateTime('yyyy-mm-dd', Moment)
        else Result := DateTimeText(Moment);
      end;
    deTime:
      if Param.IsWrite and (Value.Kind = dkText) then
      begin
        Text := Value.Text;
        if Pos(':', Text) = 2 then Text := '0' + Text;
        if Length(Text) = 5 then Text := Text + ':00';
        Result := Text;
      end;
    deText:
      if Param.IsWrite and (Value.Kind = dkText) and (Param.Info.Size > 0) and (Length(Value.Text) > Param.Info.Size) and
        (CharCount(Value.Text) > Param.Info.Size) then Reject(1406, Param.Column, 'Data too long');
    deDecimal:
      if Param.IsWrite then
      begin
        if not ReadNumber then Reject(1366, Param.Column, 'Incorrect decimal value: ''' + Value.AsText + '''');
        { rounded in decimal digits: 1.005 is one tenth of nothing below it in binary }
        Limit := IntPower(10, Param.Info.Scale);
        Number := Int(Abs(Number) * Limit * (1 + 4e-16) + 0.5) / Limit * Sign(Number);
        if (Param.Info.Size > 0) and (Abs(Number) >= IntPower(10, Param.Info.Size - Param.Info.Scale)) or
          (Param.Info.IsUnsigned and (Number < 0)) then Reject(1264, Param.Column, 'Out of range value');
        Result := Number;
      end;
    deInteger:
      if Param.IsWrite then
      begin
        if Value.Kind in [dkInt, dkUInt, dkBool] then Whole := Value.Int
        else if (Value.Kind = dkText) and TryStrToInt64(Trim(Value.Text), Whole) then Result := Whole
        else
        begin
          if not ReadNumber then Reject(1366, Param.Column, 'Incorrect integer value: ''' + Value.AsText + '''');
          if Abs(Number) >= 9.2e18 then Reject(1264, Param.Column, 'Out of range value');
          Whole := Trunc(Number + 0.5 * Sign(Number));
          Result := Whole;
        end;
        if Param.Info.IsUnsigned then
        begin
          if (Whole < 0) and (Value.Kind <> dkUInt) or (Param.Info.Size < 64) and (Whole >= Int64(1) shl Param.Info.Size) then
            Reject(1264, Param.Column, 'Out of range value');
        end
        else if (Param.Info.Size < 64) and ((Whole >= Int64(1) shl (Param.Info.Size - 1)) or (Whole < -(Int64(1) shl (Param.Info.Size - 1)))) then
          Reject(1264, Param.Column, 'Out of range value');
      end;
  end;
end;

procedure TLiteConn.Bind(Statement: TLiteStmt; const Params: TDbValues);
var
  I, Code: Integer;
  Value: TDbValue;
begin
  if sqlite3_bind_parameter_count(Statement.Handle) <> Length(Params) then
    raise EDb.Create(0, '', Format('The SQL expects %d parameters but got %d', [sqlite3_bind_parameter_count(Statement.Handle), Length(Params)]));
  for I := 0 to High(Params) do
  begin
    Value := Params[I];
    if not Statement.Params[I].IsKnown and ((Value.Kind in [dkDate, dkDateTime]) or (Value.Kind = dkText) and LooksLikeDate(Value.Text)) then
      FindCompared(Statement, I);
    if (Statement.Params[I].Info.Declared <> deNone) and (Value.Kind <> dkNull) then Value := Fit(Value, Statement.Params[I]);
    case Value.Kind of
      dkNull: Code := sqlite3_bind_null(Statement.Handle, I + 1);
      dkInt, dkUInt, dkBool: Code := sqlite3_bind_int64(Statement.Handle, I + 1, Value.Int);
      dkFloat: Code := sqlite3_bind_double(Statement.Handle, I + 1, Value.Float);
      { as text it would be greater than any number in an expression such as SUM(total) > ? }
      dkDecimal: Code := sqlite3_bind_double(Statement.Handle, I + 1, Value.AsFloat);
      dkBlob: Code := sqlite3_bind_blob(Statement.Handle, I + 1, PChar(Value.Text), Length(Value.Text), Transient);
      dkRaw: raise EDb.Create(0, '', 'Db.Raw cannot be a parameter of handwritten SQL');
    else
      if Value.Kind = dkDateTime then Value := DateTimeText(Value.Float) else Value := Value.AsText;
      { SQLite would store broken text without a word, and the JSON of the response would break later }
      if Statement.Params[I].IsWrite and not ValidUtf8(Value.Text) then raise EDb.Create(1366, 'HY000', Format('Parameter %d is not valid UTF-8 text', [I + 1]));
      Code := sqlite3_bind_text(Statement.Handle, I + 1, PChar(Value.Text), Length(Value.Text), Transient);
    end;
    if Code <> SQLITE_OK then Failed(Statement.Sql);
  end;
end;

function TLiteConn.Step(Statement: TLiteStmt): Boolean;
var
  Code: Integer;
  {$ifdef cpux86_64}Saved: DWord;{$endif}
begin
  { SQLite counts on silent floating-point errors, and Pascal turns them into exceptions }
  {$ifdef cpux86_64}
  Saved := GetMXCSR;
  SetMXCSR(Saved or $1F80);
  {$endif}
  Code := sqlite3_step(Statement.Handle);
  {$ifdef cpux86_64}SetMXCSR(Saved);{$endif}
  Result := Code = SQLITE_ROW;
  if not Result and (Code <> SQLITE_DONE) then Failed(Statement.Sql);
end;

procedure TLiteConn.Fetch(Statement: TLiteStmt; Sink: TDbSink; out Res: TDbResult);
var
  Cells: array of TDbCell;
  Texts: array of string;
  I, Before: Integer;
  HasRow, First: Boolean;

  procedure ReadCell(Index: Integer);
  var
    Cell: PDbCell;
    Moment: TDateTime;
    Hour: Integer;
    Negative: Boolean;
    Text: string;
  begin
    Cell := @Cells[Index];
    Cell^.Len := 0;
    Cell^.Int := 0;
    case sqlite3_column_type(Statement.Handle, Index) of
      TYPE_NULL: Cell^.Kind := dkNull;
      TYPE_INTEGER, TYPE_FLOAT:
        if Statement.Info[Index].Declared = deDecimal then
        begin
          { always with the decimal places of the column: 10.50 }
          if sqlite3_column_type(Statement.Handle, Index) = TYPE_FLOAT then
            Str(sqlite3_column_double(Statement.Handle, Index):0:Statement.Info[Index].Scale, Texts[Index])
          else
          begin
            Texts[Index] := IntToStr(sqlite3_column_int64(Statement.Handle, Index));
            if Statement.Info[Index].Scale > 0 then Texts[Index] := Texts[Index] + '.' + StringOfChar('0', Statement.Info[Index].Scale);
          end;
          Cell^.Kind := dkDecimal;
          Cell^.Data := PChar(Texts[Index]);
          Cell^.Len := Length(Texts[Index]);
        end
        else if sqlite3_column_type(Statement.Handle, Index) = TYPE_FLOAT then
        begin
          Cell^.Kind := dkFloat;
          Cell^.Float := sqlite3_column_double(Statement.Handle, Index);
        end
        else
        begin
          Cell^.Kind := dkInt;
          Cell^.Int := sqlite3_column_int64(Statement.Handle, Index);
        end;
      TYPE_TEXT:
        begin
          Cell^.Kind := dkText;
          Cell^.Data := sqlite3_column_text(Statement.Handle, Index);
          Cell^.Len := sqlite3_column_bytes(Statement.Handle, Index);
          case Statement.Info[Index].Declared of
            deJson: Cell^.Kind := dkJson;
            deDate, deDateTime:
              begin
                SetString(Text, Cell^.Data, Cell^.Len);
                if not ParseMoment(Text, Moment) then Exit;
                if Statement.Info[Index].Declared = deDate then
                begin
                  Cell^.Kind := dkDate;
                  Moment := Trunc(Moment);
                end
                else
                  Cell^.Kind := dkDateTime;
                Cell^.Float := Moment;
              end;
            deTime: { up to 838 hours, like MySQL }
              begin
                SetString(Text, Cell^.Data, Cell^.Len);
                Negative := Copy(Text, 1, 1) = '-';
                if Negative then Delete(Text, 1, 1);
                Hour := StrToIntDef(Copy(Text, 1, Pos(':', Text) - 1), -1);
                Text := Copy(Text, Pos(':', Text) + 1, MaxInt);
                if (Hour < 0) or not ParseIsoDate('2000-01-01 00:' + Text, Moment) then Exit;
                Cell^.Kind := dkTime;
                Cell^.Float := Hour / 24 + Frac(Moment);
                if Negative then Cell^.Float := -Cell^.Float;
              end;
          end;
        end;
    else
      Cell^.Kind := dkBlob;
      Cell^.Data := sqlite3_column_blob(Statement.Handle, Index);
      Cell^.Len := sqlite3_column_bytes(Statement.Handle, Index);
    end;
  end;

begin
  Res.Affected := 0;
  Res.LastId := 0;
  Before := sqlite3_total_changes(FConn);
  Statement.Busy := True;
  FState.Restart;
  try
    HasRow := Step(Statement);
    { the table changed after the statement was prepared }
    if sqlite3_stmt_status(Statement.Handle, STATUS_REPREPARE, 1) <> 0 then
    begin
      Describe(Statement);
      if Statement.Params <> nil then DescribeParams(Statement);
    end;
    if Statement.Cols <> nil then
    begin
      Cells := nil;
      Texts := nil;
      SetLength(Cells, Length(Statement.Cols));
      SetLength(Texts, Length(Statement.Cols));
      First := True;
      repeat
        if HasRow then
          for I := 0 to High(Cells) do ReadCell(I);
        if First and (Sink <> nil) then
        begin
          { an expression has no type of its own: the first row tells }
          for I := 0 to High(Cells) do
            if HasRow and (Cells[I].Kind <> dkNull) and (Statement.Cols[I].Kind <> Cells[I].Kind) then
            begin
              Statement.ColumnsChanged;
              Statement.Cols[I].Kind := Cells[I].Kind;
            end;
          Sink.Start(Statement);
        end;
        First := False;
        if not HasRow then Break;
        if Sink <> nil then Sink.Row(Pointer(Cells));
        HasRow := Step(Statement);
      until False;
    end;
    if (sqlite3_stmt_readonly(Statement.Handle) = 0) and (sqlite3_total_changes(FConn) <> Before) then
    begin
      Res.Affected := sqlite3_changes(FConn);
      if Statement.IsInsert then Res.LastId := sqlite3_last_insert_rowid(FConn);
    end;
  finally
    sqlite3_reset(Statement.Handle);
    sqlite3_clear_bindings(Statement.Handle);
    Statement.Busy := False;
  end;
end;

{ TRUNCATE TABLE does not exist here: deletes the rows and starts counting from 1 again }
procedure TLiteConn.Truncate(const Table: string);
var
  Name: string;
begin
  Exec('DELETE FROM ' + Table);
  Name := StringReplace(Table, '`', '', [rfReplaceAll]);
  try
    Exec('DELETE FROM sqlite_sequence WHERE name = ''' + StringReplace(Name, '''', '''''', [rfReplaceAll]) + '''');
  except
    { it only exists after the first table with an autoincrement column }
    on E: EDb do
      if Pos('no such table', E.Message) = 0 then raise;
  end;
end;

{ statements SQLite does not have, or has in part }
function TLiteConn.Special(const Sql: string): Boolean;
begin
  Result := False;
  { this runs for every statement: almost all of them stop at the first letter }
  if (Sql = '') or not (Sql[1] in ['A', 'a', 'T', 't']) then Exit;
  if SameText(Copy(Sql, 1, 15), 'TRUNCATE TABLE ') then
  begin
    Truncate(Trim(StringReplace(Copy(Sql, 16, MaxInt), ';', '', [])));
    Result := True;
  end
  else if SameText(Copy(Sql, 1, 12), 'ALTER TABLE ') then Result := AlterTable(Sql);
end;

procedure TLiteConn.Run(const Sql: string; const Params: TDbValues; Sink: TDbSink; out Res: TDbResult);
var
  Statement: TLiteStmt;
begin
  Res.Affected := 0;
  Res.LastId := 0;
  if (Params = nil) and Special(Sql) then Exit;
  Statement := Prepare(Sql);
  Bind(Statement, Params);
  Fetch(Statement, Sink, Res);
end;

procedure TLiteConn.Exec(const Sql: string);
var
  Cursor, Stop, Tail: PChar;
  Statement: TLiteStmt;
  Res: TDbResult;
begin
  if Special(Sql) then Exit;
  { some errors have already undone the transaction }
  if SameText(Sql, 'ROLLBACK') and (sqlite3_get_autocommit(FConn) <> 0) then Exit;
  Cursor := PChar(Sql);
  Stop := Cursor + Length(Sql);
  while Cursor < Stop do
  begin
    Statement := Compile(Cursor, Stop - Cursor, Tail);
    if Statement <> nil then
      try
        Fetch(Statement, nil, Res);
      finally
        Statement.Free;
      end;
    Cursor := Tail;
  end;
end;

{ ---------- ALTER TABLE ---------- }

function Quoted(const Name: string): string;
begin
  Result := '`' + StringReplace(Name, '`', '``', [rfReplaceAll]) + '`';
end;

function QuotedText(const Text: string): string;
begin
  Result := '''' + StringReplace(Text, '''', '''''', [rfReplaceAll]) + '''';
end;

function QuotedList(const Names: TStringArray): string;
var
  Name: string;
begin
  Result := '';
  for Name in Names do
  begin
    if Result <> '' then Result := Result + ', ';
    Result := Result + Quoted(Name);
  end;
end;

procedure TLiteConn.RenameIndex(const Table, Old, New_: string);
var
  Found: TDbRows;
  Lexer: TLexer;
begin
  Found := Rows('SELECT sql FROM sqlite_master WHERE type = ''index'' AND tbl_name = ? COLLATE NOCASE AND name = ? COLLATE NOCASE', [Table, Old]);
  if Found = nil then raise EDb.Create(1176, '42000', 'Index ' + Old + ' does not exist in ' + Table);
  { the name comes right before ON }
  Lexer.Init(Found[0][0]);
  while Lexer.Next and not SameText(Lexer.Raw, Old) do ;
  Exec('DROP INDEX ' + Quoted(Old));
  Exec(Copy(Found[0][0], 1, Lexer.Start - PChar(Found[0][0])) + Quoted(New_) + Copy(Found[0][0], Lexer.Cursor - PChar(Found[0][0]) + 1, MaxInt));
end;

{ SQLite only adds and renames. The rest follows the recipe of its documentation: create the new table, copy the rows, and
  swap. Understands what the migrations write, which is the syntax of MySQL. False = SQLite can handle it }
function TLiteConn.AlterTable(const Sql: string): Boolean;
const
  Copy_ = 'clermont_rebuild';
var
  Lexer: TLexer;
  Table, Part, Name, Item, Old, NewSql, Into, From: string;
  Table_: TTableSql;
  Parts, Dropped, Cols, Kept: TStringArray;
  Found, Old_, Extra: TDbRows;
  I, Index: Integer;
  Loaded, Outside, WasOn, HasForeign: Boolean;

  procedure Load;
  begin
    if Loaded then Exit;
    Found := Rows('SELECT sql, name FROM sqlite_master WHERE type = ''table'' AND name = ? COLLATE NOCASE', [Table]);
    if Found = nil then raise EDb.Create(1146, '42S02', 'Table ' + Table + ' does not exist');
    Table := Found[0][1];
    Table_ := ParseTable(Found[0][0]);
    Loaded := True;
  end;

  function FindColumn(const Column: string): Integer;
  begin
    for Result := 0 to High(Table_.Items) do
      if SameText(ItemColumn(Table_.Items[Result]), Column) then Exit;
    raise EDb.Create(1054, '42S22', 'Column ' + Column + ' does not exist in ' + Table);
  end;

  { a column goes before the constraints }
  procedure AddItem(const Text: string);
  var
    At: Integer;
  begin
    At := Length(Table_.Items);
    if ItemColumn(Text) <> '' then
      while (At > 0) and (ItemColumn(Table_.Items[At - 1]) = '') do Dec(At);
    Insert(Text, Table_.Items, At);
  end;

  procedure RemovePrimary;
  var
    Index, Position: Integer;
  begin
    for Index := High(Table_.Items) downto 0 do
    begin
      Position := Pos(' PRIMARY KEY', UpperCase(Table_.Items[Index]));
      if ItemColumn(Table_.Items[Index]) = '' then
      begin
        if Copy(UpperCase(Table_.Items[Index]), 1, 11) = 'PRIMARY KEY' then Delete(Table_.Items, Index, 1);
      end
      else if Position > 0 then
      begin
        if Pos('AUTOINCREMENT', UpperCase(Table_.Items[Index])) > 0 then
          raise EDb.Create(1075, '42000', Table + ': the autoincrement column must be a key');
        Delete(Table_.Items[Index], Position, 12);
      end;
    end;
  end;

  procedure DropForeign(const Key: string);
  var
    Index: Integer;
    KeyName: string;
    KeyCols: TStringArray;
  begin
    for Index := 0 to High(Table_.Items) do
      if ItemForeign(Table_.Items[Index], KeyName, KeyCols) and SameText(KeyName, Key) then
      begin
        Delete(Table_.Items, Index, 1);
        Exit;
      end;
    raise EDb.Create(1091, '42000', 'Foreign key ' + Key + ' does not exist in ' + Table);
  end;

  procedure DropColumn(const Column: string);
  var
    Index: Integer;
    KeyName, Col: string;
    KeyCols: TStringArray;
  begin
    for Index := 0 to High(Table_.Items) do
      if ItemForeign(Table_.Items[Index], KeyName, KeyCols) then
        for Col in KeyCols do
          if SameText(Col, Column) then
            raise EDb.Create(1828, 'HY000', 'Column ' + Column + ' is needed in the foreign key ' + KeyName + '. Drop the key first');
    Delete(Table_.Items, FindColumn(Column), 1);
    PushText(Dropped, Column);
  end;

  function IsDropped(const Column: string): Boolean;
  var
    Col: string;
  begin
    for Col in Dropped do
      if SameText(Col, Column) then Exit(True);
    Result := False;
  end;

  { value of a new column in the rows that already exist: what MySQL puts there }
  function FirstValue(const Decl: string): string;
  begin
    case InfoOf(Decl).Declared of
      deInteger, deDecimal: Result := '0';
      deText: Result := '''''';
    else
      if Pos('text', Decl) = 1 then Result := ''''''
      else if (Pos('double', Decl) = 1) or (Pos('float', Decl) = 1) or (Decl = 'year') then Result := '0'
      else if (Pos('text', Decl) > 0) and (Pos('json', Decl) = 0) then Result := ''''''
      else Result := 'NULL';
    end;
  end;

begin
  Lexer.Init(Sql);
  Lexer.Next;
  Lexer.Next;
  Lexer.Next;
  Table := Lexer.Raw;
  Parts := SplitList(TrimRight(Lexer.Rest));
  Loaded := False;
  HasForeign := False;
  Dropped := nil;
  for Part in Parts do
  begin
    Lexer.Init(Part);
    Lexer.Next;
    case Lexer.Text of
      'RENAME':
        begin
          if not Lexer.PeekWord('INDEX') then
          begin
            if Length(Parts) = 1 then Exit(False);
            raise EDb.Create(0, '', 'On SQLite, RENAME goes in an ALTER TABLE of its own');
          end;
          Lexer.Next;
          Lexer.Next;
          Name := Lexer.Raw;
          Lexer.Next;
          Lexer.Next;
          RenameIndex(Table, Name, Lexer.Raw);
        end;
      'ADD':
        begin
          Item := Lexer.Rest;
          Lexer.Next;
          if Lexer.IsWord('COLUMN') then
          begin
            Item := Lexer.Rest;
            if not Loaded then
              try
                Rows('ALTER TABLE ' + Quoted(Table) + ' ADD COLUMN ' + Item, []);
                Continue;
              except
                { NOT NULL without a default, a default that is not constant, a stored column }
                on E: EDb do
                  if Pos('annot add a', E.Message) = 0 then raise;
              end;
            Load;
            AddItem(Item);
          end
          else if Lexer.IsWord('CONSTRAINT') or Lexer.IsWord('FOREIGN') or Lexer.IsWord('PRIMARY') then
          begin
            Load;
            HasForeign := HasForeign or not Lexer.IsWord('PRIMARY');
            if Lexer.IsWord('PRIMARY') then
              for Old in Table_.Items do
                if (Pos('PRIMARY KEY', UpperCase(Old)) > 0) then raise EDb.Create(1068, '42000', Table + ' already has a primary key');
            AddItem(Item);
          end
          else if Length(Parts) = 1 then Exit(False)
          else raise EDb.Create(0, '', 'ALTER TABLE not understood: ' + Part);
        end;
      'MODIFY':
        begin
          Load;
          Lexer.Next;
          Item := Lexer.Rest;
          Index := FindColumn(ItemColumn(Item));
          { the key is not part of the change }
          if (Pos(' PRIMARY KEY', UpperCase(Table_.Items[Index])) > 0) and (Pos(' PRIMARY KEY', UpperCase(Item)) = 0) then Item := Item + ' PRIMARY KEY';
          Table_.Items[Index] := Item;
        end;
      'DROP':
        begin
          Load;
          Lexer.Next;
          if Lexer.IsWord('PRIMARY') then RemovePrimary
          else if Lexer.IsWord('FOREIGN') then
          begin
            Lexer.Next;
            Lexer.Next;
            DropForeign(Lexer.Raw);
          end
          else
          begin
            if Lexer.IsWord('COLUMN') then Lexer.Next;
            DropColumn(Lexer.Raw);
          end;
        end;
    else
      if Length(Parts) = 1 then Exit(False);
      raise EDb.Create(0, '', 'ALTER TABLE not understood: ' + Part);
    end;
  end;
  Result := True;
  if not Loaded then Exit;

  Outside := sqlite3_get_autocommit(FConn) <> 0;
  WasOn := Rows('PRAGMA foreign_keys', [])[0][0] = '1';
  { dropping the old table deletes its rows, and with the keys on that would reach the rows of the other tables. The keys
    cannot be turned off inside a transaction }
  if WasOn and not Outside and (Rows('SELECT 1 FROM ' + Quoted(Table) + ' LIMIT 1', []) <> nil) and
    (Rows('SELECT 1 FROM sqlite_master AS tables JOIN pragma_foreign_key_list(tables.name) AS list WHERE tables.type = ''table''' +
      ' AND list."table" = ? COLLATE NOCASE LIMIT 1', [Table]) <> nil) then
    raise EDb.Create(0, '', 'On SQLite, change ' + Table + ' outside a transaction: other tables point to it');
  Old_ := Rows('SELECT name FROM pragma_table_xinfo(?)', [Table]);
  Extra := Rows('SELECT type, name, sql FROM sqlite_master WHERE type IN (''index'', ''trigger'') AND tbl_name = ? COLLATE NOCASE AND sql IS NOT NULL', [Table]);
  { without the columns that are leaving, before the old table goes away }
  if Dropped <> nil then
    for I := 0 to High(Extra) do
    begin
      if Extra[I][0] <> 'index' then Continue;
      Cols := nil;
      Kept := nil;
      Found := Rows('SELECT name FROM pragma_index_info(?) ORDER BY seqno', [Extra[I][1]]);
      for Index := 0 to High(Found) do
      begin
        PushText(Cols, Found[Index][0]);
        if not IsDropped(Found[Index][0]) then PushText(Kept, Found[Index][0]);
      end;
      if Length(Kept) = Length(Cols) then Continue;
      if Kept = nil then Extra[I][2] := ''
      else
      begin
        Old := 'CREATE ';
        if Pos('CREATE UNIQUE', UpperCase(Extra[I][2])) = 1 then Old := Old + 'UNIQUE ';
        Extra[I][2] := Old + 'INDEX ' + Quoted(Extra[I][1]) + ' ON ' + Quoted(Table) + ' (' + QuotedList(Kept) + ')';
      end;
    end;

  NewSql := 'CREATE ';
  if Table_.IsTemporary then NewSql := NewSql + 'TEMPORARY ';
  NewSql := NewSql + 'TABLE ' + Copy_ + ' (';
  for I := 0 to High(Table_.Items) do
  begin
    if I > 0 then NewSql := NewSql + ', ';
    NewSql := NewSql + Table_.Items[I];
  end;
  NewSql := NewSql + ') ' + Table_.Tail;

  if Outside then Exec('PRAGMA foreign_keys = OFF');
  try
    { otherwise the views that read the table would block the exchange }
    Exec('PRAGMA legacy_alter_table = ON');
    if Outside then Exec('BEGIN IMMEDIATE') else Exec('SAVEPOINT ' + Copy_);
    try
      Exec(NewSql);
      Into := '';
      From := '';
      Found := Rows('SELECT name, lower(type), "notnull", dflt_value IS NULL, dflt_value FROM pragma_table_xinfo(?) WHERE hidden = 0', [Copy_]);
      for I := 0 to High(Found) do
      begin
        Item := '';
        for Index := 0 to High(Old_) do
          if SameText(Old_[Index][0], Found[I][0]) and not IsDropped(Found[I][0]) then Item := Quoted(Old_[Index][0]);
        if Item = '' then
        begin
          { the database fills in the default }
          if (Found[I][2] = '0') or (Found[I][3] = '0') then Continue;
          Item := FirstValue(Found[I][1]);
        end;
        if Into <> '' then
        begin
          Into := Into + ', ';
          From := From + ', ';
        end;
        Into := Into + Quoted(Found[I][0]);
        From := From + Item;
      end;
      if Into <> '' then Exec('INSERT INTO ' + Copy_ + ' (' + Into + ') SELECT ' + From + ' FROM ' + Quoted(Table));
      { the numbering goes on from where it was }
      if Pos('AUTOINCREMENT', UpperCase(NewSql)) > 0 then
      begin
        Exec('DELETE FROM sqlite_sequence WHERE name = ' + QuotedText(Copy_));
        Exec('INSERT INTO sqlite_sequence (name, seq) SELECT ' + QuotedText(Copy_) + ', COALESCE((SELECT seq FROM sqlite_sequence WHERE name = ' +
          QuotedText(Table) + '), (SELECT MAX(rowid) FROM ' + Copy_ + '), 0)');
      end;
      Exec('DROP TABLE ' + Quoted(Table));
      Exec('ALTER TABLE ' + Copy_ + ' RENAME TO ' + Quoted(Table));
      for I := 0 to High(Extra) do
        if Extra[I][2] <> '' then Exec(Extra[I][2]);
      if HasForeign and WasOn and (Rows('SELECT 1 FROM pragma_foreign_key_check(?) LIMIT 1', [Table]) <> nil) then
        raise EDbForeignKey.Create(1452, '23000', Table + ' has rows that point to nothing, and the foreign key does not allow it');
      if Outside then Exec('COMMIT') else Exec('RELEASE ' + Copy_);
    except
      on E: Exception do
      begin
        if Outside then Exec('ROLLBACK') else Exec('ROLLBACK TO ' + Copy_ + '; RELEASE ' + Copy_);
        raise;
      end;
    end;
  finally
    Exec('PRAGMA legacy_alter_table = OFF');
    if Outside and WasOn then Exec('PRAGMA foreign_keys = ON');
  end;
end;

{ whoever deletes the file expects to start over, not to keep writing to one that no longer exists }
function TLiteConn.StillOpen: Boolean;
begin
  Result := not Broken and FileExists(FFile);
end;

{ ---------- dialect: tables ---------- }

constructor TLiteDialect.Create;
begin
  { a table can only be rebuilt safely outside a transaction }
  SchemaTransactions := False;
end;

function TLiteDialect.Quote(const Name: string): string;
begin
  Result := '`' + Name + '`';
end;

function TLiteDialect.QuoteAny(const Name: string): string;
begin
  Result := '`' + StringReplace(Name, '`', '``', [rfReplaceAll]) + '`';
end;

function ColumnList(Dialect: TDbDialect; const Cols: TStringArray): string;
var
  Col: string;
begin
  Result := '';
  for Col in Cols do
  begin
    if Result <> '' then Result := Result + ', ';
    Result := Result + Dialect.Ident(Col);
  end;
  if Result = '' then raise EDb.Create(0, '', 'Index without columns');
end;

{ Same names as MySQL: db:table shows the same thing, and reading a row uses them to tell a date from a text }
function LiteType(Column: TColumnDef): string;
begin
  Result := '';
  case Column.Kind of
    ctBigInteger: Result := 'bigint';
    ctInteger: Result := 'int';
    ctMediumInteger: Result := 'mediumint';
    ctSmallInteger: Result := 'smallint';
    ctTinyInteger: Result := 'tinyint';
    ctStr: Result := 'varchar(' + IntToStr(Column.Size) + ')';
    ctChar: Result := 'char(' + IntToStr(Column.Size) + ')';
    ctText: Result := 'text';
    ctTinyText: Result := 'tinytext';
    ctMediumText: Result := 'mediumtext';
    ctLongText: Result := 'longtext';
    ctDecimal: Result := 'decimal(' + IntToStr(Column.Size) + ',' + IntToStr(Column.Decimals) + ')';
    ctDouble: Result := 'double';
    ctFloat: if Column.Size > 24 then Result := 'double' else Result := 'float';
    ctBoolean: Result := 'tinyint(1)';
    ctDate: Result := 'date';
    ctDateTime: Result := 'datetime';
    ctTimestamp: Result := 'timestamp';
    ctTime: Result := 'time';
    ctYear: Result := 'year';
    { the word text keeps SQLite from turning the JSON 1.0 into a number }
    ctJson: Result := 'json text';
    ctBinary, ctLongBinary: Result := 'blob';
    ctEnum: Result := 'varchar(255)';
    ctSet: Result := 'text';
    ctUuid: Result := 'char(36)';
    ctUlid: Result := 'char(26)';
    ctIpAddress: Result := 'varchar(45)';
    ctMacAddress: Result := 'varchar(17)';
    ctGeometry: Unsupported('geometry columns: ' + Column.Name);
    ctRaw: Result := Column.RawType;
  end;
  { a type ends at the parentheses: decimal unsigned(10,2) }
  if Column.IsUnsigned then
    if Pos('(', Result) > 0 then Insert(' unsigned', Result, Pos('(', Result)) else Result := Result + ' unsigned';
  if (Column.Kind in [ctDateTime, ctTimestamp, ctTime]) and (Column.Size > 0) then Result := Result + '(' + IntToStr(Column.Size) + ')';
end;

function LiteDefault(Dialect: TDbDialect; Column: TColumnDef): string;
var
  I: Integer;
begin
  if Column.CurrentDefault then
    case Column.Kind of
      ctDate: Exit('CURRENT_DATE');
      ctYear: Exit('(CAST(strftime(''%Y'', ''now'') AS INTEGER))');
      ctDateTime, ctTimestamp: Exit('CURRENT_TIMESTAMP');
    else
      raise EDb.Create(0, '', Column.Name + ': UseCurrent only works for date, date and time or year');
    end;
  if Column.DefaultExpr <> '' then
  begin
    Result := Column.DefaultExpr;
    if Copy(Result, 1, 1) <> '(' then Result := '(' + Result + ')';
    Exit;
  end;
  case Column.DefaultValue.Kind of
    dkNull: Result := 'NULL';
    dkInt, dkUInt, dkBool, dkDecimal, dkFloat: Result := Column.DefaultValue.AsText;
    dkDateTime: Result := Dialect.QuoteText(DateTimeText(Column.DefaultValue.Float));
    dkBlob:
      begin
        Result := 'X''';
        for I := 1 to Length(Column.DefaultValue.Text) do Result := Result + IntToHex(Ord(Column.DefaultValue.Text[I]), 2);
        Result := Result + '''';
      end;
  else
    Result := Dialect.QuoteText(Column.DefaultValue.AsText);
  end;
end;

function LiteReferences(Dialect: TDbDialect; Table: TTableDef; Foreign: TForeignDef): string;
begin
  if (Foreign.RefTable = '') or (Length(Foreign.RefColumns) = 0) then
    raise EDb.Create(0, '', Table.TableName + ': foreign key ' + Foreign.Name + ' without References(...).On(...)');
  Result := ' REFERENCES ' + Dialect.Ident(Foreign.RefTable) + ' (' + ColumnList(Dialect, Foreign.RefColumns) + ')';
  if Foreign.DeleteRule <> '' then Result := Result + ' ON DELETE ' + Foreign.DeleteRule;
  if Foreign.UpdateRule <> '' then Result := Result + ' ON UPDATE ' + Foreign.UpdateRule;
end;

function LiteColumn(Dialect: TDbDialect; Column: TColumnDef; IsKey: Boolean): string;
const
  Texts = [ctStr, ctChar, ctText, ctTinyText, ctMediumText, ctLongText, ctEnum, ctUuid, ctUlid, ctIpAddress, ctMacAddress];
var
  Name, Value, List: string;
  Computed: Boolean;
begin
  Name := Dialect.Ident(Column.Name);
  { only this exact type becomes the row number, which SQLite fills in }
  if Column.IsAutoIncrement then Exit(Name + ' integer PRIMARY KEY AUTOINCREMENT NOT NULL');
  if Column.IsInvisible then Unsupported('invisible columns: ' + Column.Name);
  Result := Name + ' ' + LiteType(Column);
  { like the MySQL default: 'José' and 'jose' are equal. _bin and _cs ask for the opposite }
  if (Column.Kind in Texts) and (Pos('_bin', LowerCase(Column.CollationName)) = 0) and (Pos('_cs', LowerCase(Column.CollationName)) = 0) then
    Result := Result + ' COLLATE ' + TextCollation;
  Computed := (Column.VirtualExpr <> '') or (Column.StoredExpr <> '');
  if Column.VirtualExpr <> '' then Result := Result + ' AS (' + Column.VirtualExpr + ')'
  else if Column.StoredExpr <> '' then Result := Result + ' AS (' + Column.StoredExpr + ') STORED';
  if (Column.NullState <> tsYes) and (not Computed or (Column.NullState = tsNo)) then Result := Result + ' NOT NULL';
  if Column.HasDefault or Column.CurrentDefault then Result := Result + ' DEFAULT ' + LiteDefault(Dialect, Column);
  if IsKey then Result := Result + ' PRIMARY KEY';
  if Column.Kind = ctEnum then
  begin
    List := '';
    for Value in Column.Values do
    begin
      if List <> '' then List := List + ', ';
      List := List + Dialect.QuoteText(Value);
    end;
    Result := Result + ' CHECK (' + Name + ' IN (' + List + '))';
  end;
end;

const
  IndexSuffix: array[TIndexKind] of string = ('primary', 'unique', 'index', 'fulltext', 'spatialindex');

{ A new table: CREATE TABLE plus one statement per index. An existing one: ALTER TABLE as in MySQL, which TLiteConn.AlterTable
  carries out. The changes go together, so the table is rebuilt once }
function TLiteDialect.CompileTable(Table: TTableDef): TStringArray;
var
  Name, Body, Keys, Line, Changes: string;
  Primary, One, Statements, After: TStringArray;
  I: Integer;
  Column: TColumnDef;
  Item: TTableCommand;
  Foreign: TForeignDef;
  HasAuto: Boolean;

  { the changes so far, before something that depends on them }
  procedure Flush;
  begin
    if Changes <> '' then PushText(Statements, 'ALTER TABLE ' + Name + ' ' + Changes);
    Changes := '';
  end;

  procedure Alter(const Text: string);
  begin
    if Changes <> '' then Changes := Changes + ', ';
    Changes := Changes + Text;
  end;

  procedure Alone(const Sql: string);
  begin
    Flush;
    if Table.IsNew then PushText(After, Sql) else PushText(Statements, Sql);
  end;

  procedure AddIndex(IndexKind: TIndexKind; IndexName: string; const Cols: TStringArray);
  begin
    if IndexKind = ikSpatial then Unsupported('spatial indexes: ' + Table.TableName);
    if IndexName = '' then IndexName := Table.IndexNameFor(Cols, IndexSuffix[IndexKind]);
    Line := 'CREATE ';
    if IndexKind in [ikUnique, ikPrimary] then Line := Line + 'UNIQUE ';
    Line := Line + 'INDEX ' + Ident(IndexName) + ' ON ' + Name + ' (' + ColumnList(Self, Cols) + ')';
    { the search reads the rows: the index exists to be listed and dropped, and takes no space }
    if IndexKind = ikFullText then Line := Line + ' WHERE 0';
    Alone(Line);
  end;

  { is there already an index starting with this column? }
  function Covered(const Col: string): Boolean;
  var
    Index: Integer;
    Step: TTableCommand;
  begin
    Result := (Primary <> nil) and SameText(Primary[0], Col);
    for Index := 0 to Table.Count - 1 do
    begin
      Step := Table.Commands[Index];
      if Step is TColumnDef then
        Result := Result or SameText(TColumnDef(Step).Name, Col) and (TColumnDef(Step).IsAutoIncrement or
          (TColumnDef(Step).IndexState[ikPrimary] = tsYes) or (TColumnDef(Step).IndexState[ikUnique] = tsYes) or
          (TColumnDef(Step).IndexState[ikIndex] = tsYes))
      else if Step is TIndexDef then
        Result := Result or (TIndexDef(Step).Kind in [ikUnique, ikIndex]) and SameText(TIndexDef(Step).Columns[0], Col);
    end;
  end;

  procedure AddColumn;
  var
    IndexKind: TIndexKind;
  begin
    One[0] := Column.Name;
    if Column.IsChange and Table.IsNew then
      raise EDb.Create(0, '', Table.TableName + '.' + Column.Name + ': Change only works in Schema.Table');
    Line := LiteColumn(Self, Column, (Column.IndexState[ikPrimary] = tsYes) and not Column.IsAutoIncrement);
    if Table.IsNew then
    begin
      if Body <> '' then Body := Body + ', ';
      Body := Body + Line;
    end
    else if Column.IsChange then Alter('MODIFY COLUMN ' + Line)
    else Alter('ADD COLUMN ' + Line);
    if Column.IsAutoIncrement and (Column.StartValue > 0) then
      Alone('INSERT INTO sqlite_sequence (name, seq) VALUES (' + QuoteText(Table.TableName) + ', ' + IntToStr(Column.StartValue - 1) + ')');
    if Column.IsChange then
    begin
      if Column.IndexState[ikPrimary] = tsNo then Alter('DROP PRIMARY KEY');
      for IndexKind := ikUnique to ikFullText do
        if Column.IndexState[IndexKind] = tsNo then
          Alone('DROP INDEX ' + Ident(Table.IndexNameFor(One, IndexSuffix[IndexKind])));
      Alone('DROP TRIGGER IF EXISTS ' + Ident(Table.IndexNameFor(One, 'touch')));
    end;
    if Column.CurrentOnUpdate then
    begin
      if not (Column.Kind in [ctDateTime, ctTimestamp]) then
        raise EDb.Create(0, '', Column.Name + ': UseCurrentOnUpdate only works for DateTime and Timestamp');
      Alone('CREATE TRIGGER ' + Ident(Table.IndexNameFor(One, 'touch')) + ' AFTER UPDATE ON ' + Name + ' FOR EACH ROW WHEN NEW.' +
        Ident(Column.Name) + ' IS OLD.' + Ident(Column.Name) + ' BEGIN UPDATE ' + Name + ' SET ' + Ident(Column.Name) +
        ' = CURRENT_TIMESTAMP WHERE rowid = NEW.rowid; END');
    end;
    for IndexKind := ikUnique to High(TIndexKind) do
      if Column.IndexState[IndexKind] = tsYes then AddIndex(IndexKind, Column.IndexName[IndexKind], One);
  end;

  procedure AddForeign;
  begin
    Foreign := TForeignDef(Item);
    Line := 'CONSTRAINT ' + Ident(Foreign.Name) + ' FOREIGN KEY (' + ColumnList(Self, Foreign.Columns) + ')' + LiteReferences(Self, Table, Foreign);
    if Table.IsNew then Keys := Keys + ', ' + Line else Alter('ADD ' + Line);
    { MySQL indexes the column of the key by itself. Without it, each parent row deleted would read the whole child table }
    if not Covered(Foreign.Columns[0]) then
      Alone('CREATE INDEX IF NOT EXISTS ' + Ident(Foreign.Name) + ' ON ' + Name + ' (' + ColumnList(Self, Foreign.Columns) + ')');
  end;

  procedure AddChange(Change: TChangeDef);
  begin
    if Table.IsNew then raise EDb.Create(0, '', Table.TableName + ': drop and rename only work in Schema.Table');
    case Change.Kind of
      ckDropColumn: Alter('DROP COLUMN ' + Ident(Change.Name));
      ckDropPrimary: Alter('DROP PRIMARY KEY');
      ckDropForeign: Alter('DROP FOREIGN KEY ' + Ident(Change.Name));
      ckDropIndex: Alone('DROP INDEX ' + Ident(Change.Name));
      ckRenameColumn: Alone('ALTER TABLE ' + Name + ' RENAME COLUMN ' + Ident(Change.Name) + ' TO ' + Ident(Change.NewName));
      ckRenameIndex: Alone('ALTER TABLE ' + Name + ' RENAME INDEX ' + Ident(Change.Name) + ' TO ' + Ident(Change.NewName));
    end;
  end;

begin
  Name := Ident(Table.TableName);
  Statements := nil;
  After := nil;
  Primary := nil;
  Body := '';
  Keys := '';
  Changes := '';
  HasAuto := False;
  One := nil;
  SetLength(One, 1);
  for I := 0 to Table.Count - 1 do
  begin
    Item := Table.Commands[I];
    if (Item is TIndexDef) and (TIndexDef(Item).Kind = ikPrimary) then
    begin
      if Primary <> nil then raise EDb.Create(0, '', Table.TableName + ': two primary keys');
      Primary := Copy(TIndexDef(Item).Columns);
    end
    else if Item is TColumnDef then HasAuto := HasAuto or TColumnDef(Item).IsAutoIncrement;
  end;
  for I := 0 to Table.Count - 1 do
  begin
    Item := Table.Commands[I];
    if Item is TColumnDef then
    begin
      Column := TColumnDef(Item);
      AddColumn;
    end
    else if Item is TIndexDef then
    begin
      if TIndexDef(Item).Kind <> ikPrimary then AddIndex(TIndexDef(Item).Kind, TIndexDef(Item).Name, TIndexDef(Item).Columns)
      else if HasAuto then
      begin
        { here the autoincrement column is the whole key: the rest of it only has to be unique }
        if Length(Primary) > 1 then AddIndex(ikPrimary, '', Primary);
      end
      else if Table.IsNew then Keys := ', PRIMARY KEY (' + ColumnList(Self, Primary) + ')' + Keys
      else Alter('ADD PRIMARY KEY (' + ColumnList(Self, Primary) + ')');
    end
    else if Item is TForeignDef then AddForeign
    else AddChange(TChangeDef(Item));
  end;
  Flush;
  if Table.IsNew then
  begin
    if Body = '' then raise EDb.Create(0, '', 'Table without columns: ' + Table.TableName);
    Line := 'CREATE ';
    if Table.IsTemporary then Line := Line + 'TEMPORARY ';
    PushText(Statements, Line + 'TABLE ' + Name + ' (' + Body + Keys + ')');
    for Line in After do PushText(Statements, Line);
  end;
  Result := Statements;
end;

function TLiteDialect.TableExistsSql: string;
begin
  Result := 'SELECT 1 FROM sqlite_master WHERE type = ''table'' AND name = ?';
end;

function TLiteDialect.TablesSql: string;
begin
  Result := 'SELECT name, 0, NULL, NULL, NULL FROM sqlite_master WHERE type = ''table'' AND name NOT LIKE ''sqlite\_%'' ESCAPE ''\'' ORDER BY name';
end;

function TLiteDialect.ViewsSql: string;
begin
  Result := 'SELECT name FROM sqlite_master WHERE type = ''view'' ORDER BY name';
end;

function TLiteDialect.ColumnsSql: string;
begin
  Result := 'SELECT name, lower(CASE WHEN instr(type, ''('') > 0 THEN replace(substr(type, 1, instr(type, ''('') - 1), '' unsigned'', '''') WHEN type = ''json text'' THEN ''json'' WHEN type = ''integer'' THEN ''bigint''' +
    ' ELSE type END), lower(CASE type WHEN ''json text'' THEN ''json'' WHEN ''integer'' THEN ''bigint''' +
    ' ELSE replace(type, '' unsigned('', ''('') || CASE WHEN instr(type, '' unsigned('') > 0 THEN '' unsigned'' ELSE '''' END END), NULL, "notnull" = 0 AND pk = 0, dflt_value IS NOT NULL,' +
    ' CASE WHEN dflt_value LIKE ''''''%'' THEN trim(dflt_value, '''''''') ELSE dflt_value END, '''', pk = 1 AND lower(type) = ''integer'', 0,' +
    ' CASE hidden WHEN 2 THEN ''virtual'' WHEN 3 THEN ''stored'' ELSE '''' END, '''' FROM pragma_table_xinfo(?) ORDER BY cid';
end;

function TLiteDialect.IndexesSql: string;
begin
  Result := 'SELECT ''PRIMARY'' AS title, name, ''btree'', 1, 1, pk AS place FROM pragma_table_info(?1) WHERE pk > 0' +
    ' UNION ALL SELECT list.name, COALESCE(info.name, ''''), CASE list.partial WHEN 1 THEN ''fulltext'' ELSE ''btree'' END, list."unique", 0, info.seqno FROM pragma_index_list(?1) AS list' +
    ' JOIN pragma_index_info(list.name) AS info WHERE list.origin <> ''pk'' ORDER BY title, place';
end;

function TLiteDialect.ForeignKeysSql: string;
begin
  Result := 'SELECT clermont_foreign((SELECT sql FROM sqlite_master WHERE type = ''table'' AND name = ?1),' +
    ' (SELECT group_concat("from") FROM (SELECT "from" FROM pragma_foreign_key_list(?1) AS other WHERE other.id = list.id ORDER BY seq))), "from", "table", COALESCE("to", ''id''), lower(on_update), lower(on_delete)' +
    ' FROM pragma_foreign_key_list(?1) AS list ORDER BY 1, seq';
end;

function TLiteDialect.ServerSql: string;
begin
  Result := 'SELECT ''SQLite'', sqlite_version()';
end;

{ there is no server to ask }
function TLiteDialect.OpenConnectionsSql: string;
begin
  Result := 'SELECT 1';
end;

function TLiteDialect.DumpSchema(Fetch: TDbFetch): string;
var
  Rows: TDbRows;
  I: Integer;
begin
  Result := '';
  Rows := Fetch('SELECT type, sql FROM sqlite_master WHERE sql IS NOT NULL AND name NOT LIKE ''sqlite\_%'' ESCAPE ''\''' +
    ' ORDER BY CASE type WHEN ''table'' THEN 1 WHEN ''index'' THEN 2 WHEN ''view'' THEN 3 ELSE 4 END, rowid');
  for I := 0 to High(Rows) do
    { a trigger has semicolons inside }
    if Rows[I][0] = 'trigger' then Result := Result + 'DELIMITER ;;'#10 + Rows[I][1] + ' ;;'#10'DELIMITER ;'#10
    else Result := Result + Rows[I][1] + ';'#10;
end;

{ has no effect inside a transaction }
function TLiteDialect.DisableForeignSql: string;
begin
  Result := 'PRAGMA foreign_keys = OFF';
end;

function TLiteDialect.EnableForeignSql: string;
begin
  Result := 'PRAGMA foreign_keys = ON';
end;

{ ---------- dialect: queries ---------- }

function TLiteDialect.Compound(const Sql: string): string;
begin
  Result := 'SELECT * FROM (' + Sql + ')';
end;

{ after a UNION, ORDER BY only takes column names. Around it, any expression }
function TLiteDialect.UnionTail(const Sql, Tail: string): string;
begin
  Result := Sql;
  if Tail <> '' then Result := 'SELECT * FROM (' + Sql + ')' + Tail;
end;

{ HAVING only exists with groups, but WHERE sees the names given in SELECT }
function TLiteDialect.HavingIsWhere(const Cols, Having: string): Boolean;
begin
  Result := not HasAggregate(Cols) and not HasAggregate(Having);
end;

function TLiteDialect.Operator_(const Op: string): string;
begin
  case Op of
    'LIKE BINARY': Result := 'MATCH';
    'RLIKE': Result := 'REGEXP';
    'NOT RLIKE': Result := 'NOT REGEXP';
    '<=>': Result := 'IS';
    '^': begin Result := ''; Unsupported('the operator ^'); end;
  else
    Result := Op;
  end;
end;

function TLiteDialect.MigrationLockSql(TimeoutSeconds: Integer): string;
begin
  Result := 'SELECT clermont_lock(' + IntToStr(TimeoutSeconds) + ')';
end;

function TLiteDialect.MigrationUnlockSql: string;
begin
  Result := 'SELECT clermont_unlock()';
end;

{ any unique key, as in MySQL }
function TLiteDialect.UpsertTail(const QuotedKeys, QuotedCols: array of string): string;
var
  Item, Sets: string;
begin
  Sets := '';
  for Item in QuotedCols do
  begin
    if Sets <> '' then Sets := Sets + ', ';
    Sets := Sets + Item + ' = excluded.' + Item;
  end;
  Result := ' ON CONFLICT DO UPDATE SET ' + Sets;
end;

function TLiteDialect.MaxParams: Integer;
begin
  Result := 32766;
end;

{ every transaction here already has the whole database to itself for writing }
function TLiteDialect.ForUpdate: string;
begin
  Result := '';
end;

function TLiteDialect.SharedLock: string;
begin
  Result := '';
end;

function TLiteDialect.JsonValue(const Col, Path: string): string;
begin
  Result := 'json_extract(' + Col + ', ''' + Path + ''')';
end;

function TLiteDialect.JsonBool(const Col, Path, Op: string; Value: Boolean): string;
begin
  Result := 'json_type(' + Col + ', ''' + Path + ''') ' + Op;
  if Value then Result := Result + ' ''true''' else Result := Result + ' ''false''';
end;

{ every item of the parameter must be in the column. true and 1 are different, and an object compares by key }
function TLiteDialect.JsonContains(const Col, Path: string): string;
begin
  Result := '(json_type(' + Col + ', ''' + Path + ''') IS NOT NULL AND NOT EXISTS (SELECT 1 FROM json_each(?) AS wanted WHERE NOT EXISTS (' +
    'SELECT 1 FROM json_each(' + Col + ', ''' + Path + ''') AS item WHERE item.value IS wanted.value' +
    ' AND (item.type IN (''true'', ''false'')) = (wanted.type IN (''true'', ''false''))' +
    ' AND (typeof(wanted.key) <> ''text'' OR item.key = wanted.key))))';
end;

function TLiteDialect.JsonHasKey(const Col, Path: string): string;
begin
  Result := 'json_type(' + Col + ', ''' + Path + ''') IS NOT NULL';
end;

function TLiteDialect.JsonLength(const Col, Path: string): string;
begin
  Result := '(SELECT COUNT(*) FROM json_each(' + Col + ', ''' + Path + '''))';
end;

function TLiteDialect.JsonSet(const Col, Path: string; AsJson: Boolean): string;
begin
  Result := Col + ' = json_set(' + Col + ', ''' + Path + ''', ';
  if AsJson then Result := Result + 'json(?))' else Result := Result + '?)';
end;

function TLiteDialect.DatePart(Part: TDatePart; const Col: string): string;
begin
  Result := '';
  case Part of
    dpDate: Result := 'date(' + Col + ')';
    dpTime: Result := 'time(' + Col + ')';
    dpDay: Result := 'CAST(strftime(''%d'', ' + Col + ') AS INTEGER)';
    dpMonth: Result := 'CAST(strftime(''%m'', ' + Col + ') AS INTEGER)';
    dpYear: Result := 'CAST(strftime(''%Y'', ' + Col + ') AS INTEGER)';
  end;
end;

function TLiteDialect.Like(const Col: string; Negate, CaseSensitive: Boolean): string;
begin
  Result := Col;
  if Negate then Result := Result + ' NOT';
  if CaseSensitive then Result := Result + ' MATCH ?' else Result := Result + ' LIKE ?';
end;

{ shortcut: reads every row that the other conditions let through. For a large table with many searches, use MySQL }
function TLiteDialect.FullText(const Cols, Mode: string): string;
begin
  if (Mode <> '') and (Mode <> 'boolean') then raise EDb.Create(0, '', 'Unknown full-text search mode: ' + Mode);
  Result := 'clermont_match(?, ''' + Mode + ''', ' + Cols + ')';
end;

function TLiteDialect.NullSafeEquals(const Col: string): string;
begin
  Result := Col + ' IS ?';
end;

function TLiteDialect.RandomOrder(Seed: Int64): string;
begin
  if Seed <> 0 then Result := 'RAND(' + IntToStr(Seed) + ')' else Result := 'RANDOM()';
end;

function TLiteDialect.InsertIgnore(const InsertSql: string): string;
begin
  Result := 'INSERT OR IGNORE' + Copy(InsertSql, 7, MaxInt);
end;

{ rows picked in a query apart: UPDATE and DELETE have no JOIN, ORDER BY or LIMIT }
function PickedRows(const QTable, QAlias, Joins, Tail: string): string;
var
  Name: string;
begin
  Name := QAlias;
  if Name = '' then Name := QTable;
  Result := ' WHERE rowid IN (SELECT ' + Name + '.rowid FROM ' + WithAlias(QTable, QAlias) + Joins + Tail + ')';
end;

function NeedsPicking(const Tail: string): Boolean;
begin
  Result := (Pos(' ORDER BY ', Tail) > 0) or (Pos(' LIMIT ', Tail) > 0);
end;

{ With JOIN, the new values are worked out in a query that takes the row with them. The pieces change places, so the parameters
  get numbers: they arrive in the order joins, set, tail }
function TLiteDialect.UpdateSql(const QTable, QAlias, Joins, Sets, Tail: string): string;
var
  Target, Item, Col, Value, Start, Assigned, Picked, From, Where: string;
  Cols, Values: TStringArray;
  Lexer: TLexer;
  Last, Count, I: Integer;
begin
  Target := QAlias;
  if Target = '' then Target := QTable;
  Last := 0;
  From := NumberParams(Joins, Last);
  Cols := nil;
  Values := nil;
  for Item in SplitList(Sets) do
  begin
    Lexer.Init(Item);
    Lexer.Next;
    Col := Lexer.Raw;
    if Lexer.Peek = '.' then
    begin
      { SET only takes the name of the column }
      if not SameText(Col, StringReplace(Target, '`', '', [rfReplaceAll])) then Unsupported('changing the joined table in an UPDATE: ' + Col);
      Lexer.Next;
      Lexer.Next;
      Col := Lexer.Raw;
    end;
    Lexer.Next;
    Value := NumberParams(Lexer.Rest, Last);
    I := High(Cols);
    while (I >= 0) and not SameText(Cols[I], Col) do Dec(I);
    if I < 0 then
    begin
      PushText(Cols, Col);
      PushText(Values, Value);
      Continue;
    end;
    { several paths of the same JSON: each one starts from the result of the one before }
    Start := 'json_set(' + Trim(Copy(Item, 1, Lexer.Start - PChar(Item))) + ', ';
    if Pos(Start, Value) = 1 then Values[I] := 'json_set(' + Values[I] + ', ' + Copy(Value, Length(Start) + 1, MaxInt) else Values[I] := Value;
  end;
  Where := NumberParams(Tail, Last);
  Assigned := '';
  Picked := '';
  Count := 0;
  for I := 0 to High(Cols) do
  begin
    Value := Values[I];
    if Joins <> '' then
    begin
      Lexer.Init(Value);
      Lexer.Next;
      { a plain parameter stays next to its column, whose type it follows }
      if (Lexer.Kind <> tkParam) or (Lexer.Rest <> '') then
      begin
        Inc(Count);
        Picked := Picked + ', ' + Value + ' AS clermont_value' + IntToStr(Count);
        Value := 'clermont_picked.clermont_value' + IntToStr(Count);
      end;
    end;
    if Assigned <> '' then Assigned := Assigned + ', ';
    Assigned := Assigned + QuoteAny(Cols[I]) + ' = ' + Value;
  end;
  if Joins <> '' then
    Exit('UPDATE ' + QTable + ' AS clermont_target SET ' + Assigned + ' FROM (SELECT ' + Target + '.rowid AS clermont_row' + Picked + ' FROM ' +
      WithAlias(QTable, QAlias) + From + Where + ') AS clermont_picked WHERE clermont_picked.clermont_row = clermont_target.rowid');
  Result := 'UPDATE ' + WithAlias(QTable, QAlias) + ' SET ' + Assigned;
  if NeedsPicking(Tail) then Result := Result + PickedRows(QTable, QAlias, '', Where) else Result := Result + Where;
end;

function TLiteDialect.DeleteSql(const QTable, QAlias, Joins, Tail: string): string;
begin
  if (Joins <> '') or NeedsPicking(Tail) then Result := 'DELETE FROM ' + QTable + PickedRows(QTable, QAlias, Joins, Tail)
  else Result := 'DELETE FROM ' + WithAlias(QTable, QAlias) + Tail;
end;

function TLiteDialect.LateralJoin(const Kind, Sub, QAlias: string): string;
begin
  Result := '';
  Unsupported('lateral joins');
end;

{ asks for the write lock at the start: two transactions that read first and write later would block each other }
function TLiteDialect.BeginSql: string;
begin
  Result := 'BEGIN IMMEDIATE';
end;

{ ---------- driver ---------- }

constructor TLiteDriver.Create;
begin
  Dialect := TLiteDialect.Create;
end;

function TLiteDriver.DefaultPort: Word;
begin
  Result := 0;
end;

function TLiteDriver.Connect(const Config: TDbConfig): TDbConn;
begin
  Result := TLiteConn.Create(Config);
end;

initialization
  RegisterDbDriver('sqlite', TLiteDriver.Create);

end.
