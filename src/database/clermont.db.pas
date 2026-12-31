{ Database: connection pool, named connections, separate reads and writes, transactions and direct SQL.
  Independent of the database used. The query builder (Db.Table) lives in Clermont.Query. }
unit Clermont.Db;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Db.Driver;

const
  MaxConnections = 32;

type
  TDatabase = class;

  PWaiter = ^TWaiter;
  TWaiter = record
    Event: PRTLEvent;
    Conn: TDbConn;
    Granted: Boolean;
    Next: PWaiter;
  end;

  TPoolStats = record
    Open, Idle, Waiting: Integer;
  end;

  { Connections to one server }
  TDbPool = class
  private
    FLock: TRTLCriticalSection;
    FIdle: array of TDbConn;
    FIdleCount, FOpen, FWaiting: Integer;
    FFirst, FLast: PWaiter;
    procedure Leave(Conn: TDbConn);
  public
    Config: TDbConfig;
    Driver: TDbDriver;
    constructor Create(const C: TDbConfig);
    destructor Destroy; override;
    function Acquire: TDbConn;
    procedure Release(C: TDbConn);
    { closes the idle connections }
    procedure Disconnect;
    function Stats: TPoolStats;
  end;

  TDbProc = procedure;
  TDbMethod = procedure of object;
  TDbCallback = record
    Proc: TDbProc;
    Method: TDbMethod;
  end;
  TDbCallbacks = array of TDbCallback;

  { Rolls back on its own if the scope ends without Commit (exception, Exit...). Nested, it becomes a savepoint. }
  TTransaction = class(TManaged)
  private
    FDb: TDatabase;
    FConn: TDbConn;
    FOuter: TTransaction; { on the same database }
    FBelow: TTransaction; { the previous one on this thread, on any database }
    FDepth: Integer;
    FActive: Boolean;
    FPinned: Boolean; { Reserve: holds the connection, without BEGIN }
    FTest: Boolean;   { inside BeginTestTransaction: level 1 is also a savepoint }
    FHome: TScope;    { scope where it was created }
    FAfter, FUndo: TDbCallbacks;
    procedure Finish;
  public
    destructor Destroy; override;
    procedure Commit;
    procedure Rollback;
  end;

  TQueryExecuted = record
    Sql: string;
    Bindings: TDbValues;
    Micros: Int64;
    Connection: TDatabase;
    ConnectionName: string;
    { in milliseconds }
    function Time: Double;
    function ToRawSql: string;
  end;
  TQueryListener = procedure(const Query: TQueryExecuted);
  TQueryListenerMethod = procedure(const Query: TQueryExecuted) of object;

  { True = already handled: the statement does not go to the database. Sql '' = a transaction is about to start }
  TBeforeQuery = function(Db: TDatabase; const Sql: string; const Params: TDbValues): Boolean;

  TDatabase = class
  private
    FName: string;
    FIndex: Integer;
    FWrite: TDbPool;
    FReads: array of TDbPool;
    FNextRead: Cardinal;
    FSticky: Boolean;
    FListeners: array of TQueryListener;
    FMethods: array of TQueryListenerMethod;
    FSlowMicros: Int64;
    FSlow: TQueryListener;
    FWatched: Boolean;
    function GetDialect: TDbDialect;
    function GetConfig: TDbConfig;
    function ReadPool: TDbPool;
    procedure DoRun(const Sql: string; const Params: TDbValues; Sink: TDbSink; out Res: TDbResult; Read: Boolean);
    procedure Notify(const Sql: string; const Params: TDbValues; Micros: Int64);
    procedure RunTransaction(const Call: TDbCallback; Attempts: Integer);
    procedure AddAfterCommit(const Call: TDbCallback);
  public
    { used by Clermont.Schema: first runs the schema changes requested on this thread, and implements --pretend }
    BeforeQuery: TBeforeQuery;
    { unnamed: standalone connection, owned by whoever created it; not listed in Connection }
    constructor Create(const AName: string = '');
    destructor Destroy; override;
    procedure Configure(const C: TDbConfig);
    function Configured: Boolean;
    { DB_DRIVER (mysql), DB_HOST, DB_PORT, DB_DATABASE, DB_USERNAME, DB_PASSWORD, DB_POOL, DB_TLS,
      DB_READ_HOST (separated by commas) and DB_STICKY }
    procedure ConfigureFromEnv;
    procedure Disconnect;

    { Named connection. Register them all at boot with AddConnection }
    function Connection(const Name: string): TDatabase;
    function AddConnection(const Name: string; const C: TDbConfig): TDatabase;

    { Statement on the write server (or in the open transaction). Sink can be nil }
    procedure Run(const Sql: string; const Params: TDbValues; Sink: TDbSink; out Res: TDbResult);
    { Query: goes to the read server, if there is one }
    procedure Fetch(const Sql: string; const Params: TDbValues; Sink: TDbSink);

    { rows as JSON: Db.Select('select * from x where id = ?', [10]) }
    function Select(const Sql: string; const Params: array of TDbValue): TJson;
    function Select(const Sql: string): TJson;
    { affected rows }
    function Execute(const Sql: string; const Params: array of TDbValue): Int64;
    function Execute(const Sql: string): Int64;
    function Insert(const Sql: string; const Params: array of TDbValue): Boolean;
    function Update(const Sql: string; const Params: array of TDbValue): Int64;
    function Delete(const Sql: string; const Params: array of TDbValue): Int64;
    procedure Statement(const Sql: string; const Params: array of TDbValue);
    procedure Statement(const Sql: string);
    { not prepared; only for fixed SQL }
    procedure Unprepared(const Sql: string);
    { first column of the first row }
    function Scalar(const Sql: string; const Params: TDbValues): TDbValue;
    function Scalar(const Sql: string): TDbValue;
    { raw SQL for Select, Update, Where...: Db.Raw('votes + 1') }
    function Raw(const Sql: string): TDbValue;

    { Needs an open scope. Finish with Db.Commit (or with Commit on the returned object) }
    function BeginTransaction: TTransaction;
    procedure Commit;
    procedure RollBack;
    { Ties a connection to this thread until Commit, without opening a transaction: for things that are per connection
      (GET_LOCK, SET, temporary table). BeginTransaction inside it opens a real transaction }
    function Reserve: TTransaction;
    { is a connection tied to this thread, by Reserve or by a transaction? }
    function Reserved: Boolean;
    { Tests (Clermont.Testing): a transaction around everything, which the app does not see. TransactionLevel stays 0, the app
      transactions become savepoints and AfterCommit runs as in production. Finish with Rollback on the object }
    function BeginTestTransaction: TTransaction;
    { maximum wait for a response on the reserved connection; 0 = back to the configured one }
    procedure SetReservedTimeout(Ms: Integer);
    { Runs Proc in a transaction: an exception rolls back and propagates. Attempts = tries in case of deadlock }
    procedure Transaction(Proc: TDbMethod; Attempts: Integer = 1);
    procedure Transaction(Proc: TDbProc; Attempts: Integer = 1);
    function InTransaction: Boolean;
    function TransactionLevel: Integer;
    { Runs after the outermost transaction commits; right away if there is no transaction.
      Rollback discards it }
    procedure AfterCommit(Proc: TDbMethod);
    procedure AfterCommit(Proc: TDbProc);
    { if the current transaction (or an outer one) is rolled back; without a transaction, never }
    procedure AfterRollBack(Proc: TDbMethod);
    { scope of the outermost transaction: anything created in it is still alive in AfterCommit. nil if there is no transaction }
    function TransactionScope: TScope;
    { removes the methods of this object from the queue }
    procedure ForgetAfterCommit(Obj: TObject);

    { Only at boot. Listeners run on the thread of the query: they must be thread-safe }
    procedure Listen(Proc: TQueryListener);
    procedure Listen(Proc: TQueryListenerMethod);
    { once per request, when the total query time exceeds Ms }
    procedure WhenQueryingForLongerThan(Ms: Integer; Proc: TQueryListener);

    function Stats: TPoolStats;
    property Name: string read FName;
    property Dialect: TDbDialect read GetDialect;
    property Config: TDbConfig read GetConfig;
  end;

  TDatabases = array of TDatabase;

  { A database row becomes a TJson object. Dates come out as the database stores them: 2026-12-31 10:00:00 }
  TJsonSink = class(TDbSink)
  private
    FStmt: TDbStmt;
  public
    List: TJson;
    procedure Start(AStmt: TDbStmt); override;
    procedure Row(Cells: PDbCell); override;
  end;

  { First column of the first row }
  TScalarSink = class(TDbSink)
  public
    Value: TDbValue;
    Got: Boolean;
    procedure Row(Cells: PDbCell); override;
  end;

var
  { Tests (Clermont.Testing): called before any connection is handed out; raise an exception to forbid database access }
  ConnectionGuard: procedure(const C: TDbConfig) = nil;

{ default application database }
function Db: TDatabase;
{ all connections configured so far }
function Databases: TDatabases;
function DefaultDbConfig: TDbConfig;
function DbParams(const A: array of TDbValue): TDbValues;
{ The HTTP server and the queue worker call this at the start of each request/job: resets the "sticky" flag and the
  accumulated WhenQueryingForLongerThan time of this thread }
procedure DbBeginRequest;
{ replaces each ? with its value; for debugging only }
function InlineParams(D: TDbDialect; const Sql: string; const Params: TDbValues): string;

{ For validation: 'table,column[,ignore[,ignore column]]'. True = rule satisfied }
function DbRuleCheck(const Args, Value: string; Unique: Boolean): Boolean;

implementation

uses
  mormot.core.os, Clermont.Config;

type
  TThreadDb = record
    Micros: Int64;
    Wrote, Warned: Boolean;
  end;

var
  All: array[0..MaxConnections - 1] of TDatabase;
  AllCount: Integer;
  AllLock: TRTLCriticalSection;

threadvar
  TopTx: TTransaction;
  Mine: array[0..MaxConnections - 1] of TThreadDb;

function Db: TDatabase;
begin
  Result := All[0];
end;

function Databases: TDatabases;
var
  I: Integer;
begin
  Result := nil;
  for I := 0 to AllCount - 1 do
    if (All[I] <> nil) and (All[I].FWrite <> nil) then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := All[I];
    end;
end;

function DbParams(const A: array of TDbValue): TDbValues;
begin
  Result := Clermont.Db.Driver.DbParams(A);
end;

procedure DbBeginRequest;
begin
  FillChar(Mine, SizeOf(Mine), 0);
end;

function DefaultDbConfig: TDbConfig;
begin
  Result := Default(TDbConfig);
  Result.Driver := 'mysql';
  Result.Host := '127.0.0.1';
  Result.TimeoutMs := 60000;
  Result.MaxConns := 16;
  Result.PoolTimeoutMs := 5000;
  Result.MaxStatements := 256;
end;

function InlineParams(D: TDbDialect; const Sql: string; const Params: TDbValues): string;
var
  I, N: Integer;
  Quote: Char;
begin
  Result := '';
  N := 0;
  Quote := #0;
  for I := 1 to Length(Sql) do
  begin
    if Quote <> #0 then
    begin
      if Sql[I] = Quote then Quote := #0;
    end
    else if Sql[I] in ['''', '"', '`'] then Quote := Sql[I]
    else if (Sql[I] = '?') and (N < Length(Params)) then
    begin
      case Params[N].Kind of
        dkNull: Result := Result + 'NULL';
        dkInt, dkUInt, dkBool, dkFloat, dkDecimal: Result := Result + Params[N].AsText;
      else
        Result := Result + D.QuoteText(Params[N].AsText);
      end;
      Inc(N);
      Continue;
    end;
    Result := Result + Sql[I];
  end;
end;

function TQueryExecuted.Time: Double;
begin
  Result := Micros / 1000;
end;

function TQueryExecuted.ToRawSql: string;
begin
  Result := InlineParams(Connection.Dialect, Sql, Bindings);
end;

{ sinks }

procedure TJsonSink.Start(AStmt: TDbStmt);
begin
  FStmt := AStmt;
end;

procedure TJsonSink.Row(Cells: PDbCell);
var
  O, V: TJson;
  I: Integer;
  W: TJsonWriter;
begin
  O := TJson.New(jkObject);
  for I := 0 to High(FStmt.Cols) do
  begin
    case Cells[I].Kind of
      dkNull: V := TJson.New(jkNull);
      dkInt, dkUInt, dkBool, dkDecimal: V := TJson.New(jkNumber, CellToText(@Cells[I]));
      dkFloat:
        begin
          W.Len := 0;
          W.Buf := '';
          W.Float(Cells[I].D);
          V := TJson.New(jkNumber, W.Done);
        end;
      dkJson: V := ParseJson(CellToText(@Cells[I]));
    else
      V := TJson.New(jkString, CellToText(@Cells[I]));
    end;
    O.Add(FStmt.Cols[I].Name, V);
  end;
  List.Add('', O);
end;

procedure TScalarSink.Row(Cells: PDbCell);
begin
  if not Got then Value := CellToValue(Cells);
  Got := True;
end;

{ ---------- TDbPool ---------- }

constructor TDbPool.Create(const C: TDbConfig);
begin
  InitCriticalSection(FLock);
  Config := C;
  Driver := FindDbDriver(C.Driver);
  if Config.Port = 0 then Config.Port := Driver.DefaultPort;
  if Config.MaxConns < 1 then Config.MaxConns := 1;
  SetLength(FIdle, Config.MaxConns);
end;

destructor TDbPool.Destroy;
begin
  Disconnect;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TDbPool.Disconnect;
var
  C: TDbConn;
begin
  repeat
    C := nil;
    EnterCriticalSection(FLock);
    if FIdleCount > 0 then
    begin
      Dec(FIdleCount);
      C := FIdle[FIdleCount];
      Dec(FOpen);
    end;
    LeaveCriticalSection(FLock);
    C.Free;
  until C = nil;
end;

function TDbPool.Stats: TPoolStats;
begin
  EnterCriticalSection(FLock);
  Result.Open := FOpen;
  Result.Idle := FIdleCount;
  Result.Waiting := FWaiting;
  LeaveCriticalSection(FLock);
end;

{ A slot (counted in FOpen) was freed: hands it to the next in line, with or without a ready connection }
procedure TDbPool.Leave(Conn: TDbConn);
var
  W: PWaiter;
begin
  EnterCriticalSection(FLock);
  W := FFirst;
  if W <> nil then
  begin
    FFirst := W^.Next;
    if FFirst = nil then FLast := nil;
    Dec(FWaiting);
    W^.Conn := Conn;
    W^.Granted := True;
    { inside the lock: the waiter only frees the event after acquiring it }
    RTLEventSetEvent(W^.Event);
  end
  else if Conn <> nil then
  begin
    FIdle[FIdleCount] := Conn;
    Inc(FIdleCount);
  end
  else
    Dec(FOpen);
  LeaveCriticalSection(FLock);
end;

function TDbPool.Acquire: TDbConn;
var
  W: TWaiter;
  P, Before: PWaiter;
begin
  if ConnectionGuard <> nil then ConnectionGuard(Config);
  Result := nil;
  EnterCriticalSection(FLock);
  if FIdleCount > 0 then
  begin
    Dec(FIdleCount);
    Result := FIdle[FIdleCount]; { the most recently used: warm cache }
    LeaveCriticalSection(FLock);
  end
  else if FOpen < Config.MaxConns then
  begin
    Inc(FOpen);
    LeaveCriticalSection(FLock);
  end
  else
  begin
    { pool full: joins the queue, in order of arrival }
    W := Default(TWaiter);
    W.Event := RTLEventCreate;
    if FLast = nil then FFirst := @W else FLast^.Next := @W;
    FLast := @W;
    Inc(FWaiting);
    LeaveCriticalSection(FLock);
    RTLEventWaitFor(W.Event, Config.PoolTimeoutMs);
    EnterCriticalSection(FLock);
    if not W.Granted then
    begin
      Before := nil;
      P := FFirst;
      while P <> @W do
      begin
        Before := P;
        P := P^.Next;
      end;
      if Before = nil then FFirst := W.Next else Before^.Next := W.Next;
      if FLast = @W then FLast := Before;
      Dec(FWaiting);
    end;
    LeaveCriticalSection(FLock);
    RTLEventDestroy(W.Event);
    if not W.Granted then
      raise EHttp.Create(503, 'Database busy, try again');
    Result := W.Conn;
  end;

  { one poll per checkout (under 1 us): the server may have just gone down, and repeating a write after
    it was sent would not be safe }
  if (Result <> nil) and not Result.StillOpen then
  begin
    Result.Broken := True;
    FreeAndNil(Result);
  end;
  if Result = nil then
    try
      Result := Driver.Connect(Config);
    except
      Leave(nil);
      raise;
    end;
end;

procedure TDbPool.Release(C: TDbConn);
begin
  if C.Broken then
  begin
    C.Free;
    C := nil;
  end;
  Leave(C);
end;

{ ---------- TDatabase ---------- }

constructor TDatabase.Create(const AName: string);
begin
  FName := AName;
  EnterCriticalSection(AllLock);
  try
    FIndex := 0;
    while (FIndex < MaxConnections) and (All[FIndex] <> nil) do Inc(FIndex);
    if FIndex = MaxConnections then
      raise EDb.Create(0, '', 'Too many database connections');
    All[FIndex] := Self;
    if FIndex >= AllCount then AllCount := FIndex + 1;
  finally
    LeaveCriticalSection(AllLock);
  end;
end;

destructor TDatabase.Destroy;
var
  P: TDbPool;
begin
  for P in FReads do P.Free;
  FWrite.Free;
  if (FIndex < MaxConnections) and (All[FIndex] = Self) then All[FIndex] := nil;
  inherited Destroy;
end;

procedure TDatabase.Configure(const C: TDbConfig);
var
  P: TDbPool;
  R: TDbConfig;
  Host: string;
  Hosts: TStringArray;
begin
  if (FWrite <> nil) and (FWrite.Stats.Open > 0) then
    raise EDb.Create(0, '', 'Configure the database before using it');
  P := TDbPool.Create(C);
  FreeAndNil(FWrite);
  FWrite := P;
  for P in FReads do P.Free;
  FReads := nil;
  FSticky := C.Sticky;
  Hosts := C.ReadHosts.Split([',']);
  for Host in Hosts do
  begin
    if Trim(Host) = '' then Continue;
    R := C;
    R.Host := Trim(Host);
    SetLength(FReads, Length(FReads) + 1);
    FReads[High(FReads)] := TDbPool.Create(R);
  end;
end;

function TDatabase.Configured: Boolean;
begin
  Result := FWrite <> nil;
end;

procedure TDatabase.ConfigureFromEnv;
var
  C: TDbConfig;
begin
  C := DefaultDbConfig;
  C.Driver := Env('DB_CONNECTION', Env('DB_DRIVER', C.Driver));
  C.Host := Env('DB_HOST', C.Host);
  C.Port := StrToInt(Env('DB_PORT', '0'));
  C.Database := Env('DB_DATABASE', '');
  C.User := Env('DB_USERNAME', '');
  C.Password := Env('DB_PASSWORD', '');
  C.Tls := Env('DB_TLS', '');
  C.MaxConns := StrToInt(Env('DB_POOL', IntToStr(C.MaxConns)));
  C.ReadHosts := Env('DB_READ_HOST', '');
  C.Sticky := Env('DB_STICKY', 'false') = 'true';
  Configure(C);
end;

function TDatabase.GetDialect: TDbDialect;
begin
  if FWrite = nil then
    raise EDb.Create(0, '', 'Database not configured: set DB_DATABASE, DB_USERNAME and DB_PASSWORD in .env');
  Result := FWrite.Driver.Dialect;
end;

function TDatabase.GetConfig: TDbConfig;
begin
  GetDialect;
  Result := FWrite.Config;
end;

function TDatabase.Connection(const Name: string): TDatabase;
var
  I: Integer;
begin
  if Name = '' then Exit(Db);
  for I := 0 to AllCount - 1 do
    if (All[I] <> nil) and SameText(All[I].FName, Name) then Exit(All[I]);
  raise EDb.Create(0, '', 'Database connection not registered: ' + Name);
end;

function TDatabase.AddConnection(const Name: string; const C: TDbConfig): TDatabase;
var
  I: Integer;
begin
  for I := 0 to AllCount - 1 do
    if (All[I] <> nil) and SameText(All[I].FName, Name) then
      raise EDb.Create(0, '', 'Duplicate database connection: ' + Name);
  Result := TDatabase.Create(Name);
  Result.Configure(C);
end;

procedure TDatabase.Disconnect;
var
  P: TDbPool;
begin
  if FWrite <> nil then FWrite.Disconnect;
  for P in FReads do P.Disconnect;
end;

function TDatabase.Stats: TPoolStats;
var
  P: TDbPool;
  S: TPoolStats;
begin
  GetDialect;
  Result := FWrite.Stats;
  for P in FReads do
  begin
    S := P.Stats;
    Inc(Result.Open, S.Open);
    Inc(Result.Idle, S.Idle);
    Inc(Result.Waiting, S.Waiting);
  end;
end;

function TDatabase.ReadPool: TDbPool;
begin
  if (FReads = nil) or (FSticky and Mine[FIndex].Wrote) then Exit(FWrite);
  if Length(FReads) = 1 then Exit(FReads[0]);
  Result := FReads[Cardinal(InterlockedIncrement(FNextRead)) mod Cardinal(Length(FReads))];
end;

function TxOf(D: TDatabase): TTransaction;
begin
  Result := TopTx;
  while (Result <> nil) and (Result.FDb <> D) do Result := Result.FBelow;
end;

procedure TDatabase.DoRun(const Sql: string; const Params: TDbValues; Sink: TDbSink; out Res: TDbResult; Read: Boolean);
var
  C: TDbConn;
  Tx: TTransaction;
  Pool: TDbPool;
  Began: Int64;
begin
  if FWrite = nil then GetDialect;
  if (BeforeQuery <> nil) and BeforeQuery(Self, Sql, Params) then
  begin
    Res := Default(TDbResult);
    Exit;
  end;
  Began := 0;
  if FWatched then QueryPerformanceMicroSeconds(Began);
  Tx := TopTx;
  if Tx <> nil then Tx := TxOf(Self);
  try
    if Tx <> nil then
    begin
      if Tx.FConn.Broken then
        raise EDbLost.Create(0, '', 'The connection was lost in the middle of the transaction');
      Tx.FConn.Run(Sql, Params, Sink, Res);
    end
    else
    begin
      if Read then Pool := ReadPool else Pool := FWrite;
      C := Pool.Acquire;
      try
        C.Run(Sql, Params, Sink, Res);
      finally
        Pool.Release(C);
      end;
    end;
  except
    on E: EDb do
    begin
      if E.Sql = '' then E.Sql := Sql;
      raise;
    end;
  end;
  if not Read and FSticky then Mine[FIndex].Wrote := True;
  if FWatched then Notify(Sql, Params, Began);
end;

procedure TDatabase.Notify(const Sql: string; const Params: TDbValues; Micros: Int64);
var
  Now_: Int64;
  E: TQueryExecuted;
  L: TQueryListener;
  M: TQueryListenerMethod;
  T: ^TThreadDb;
begin
  QueryPerformanceMicroSeconds(Now_);
  E.Sql := Sql;
  E.Bindings := Params;
  E.Micros := Now_ - Micros;
  E.Connection := Self;
  E.ConnectionName := FName;
  for L in FListeners do L(E);
  for M in FMethods do M(E);
  if FSlow = nil then Exit;
  T := @Mine[FIndex];
  Inc(T^.Micros, E.Micros);
  if T^.Warned or (T^.Micros <= FSlowMicros) then Exit;
  T^.Warned := True; { before: the notice may query the database }
  FSlow(E);
end;

procedure TDatabase.Run(const Sql: string; const Params: TDbValues; Sink: TDbSink; out Res: TDbResult);
begin
  DoRun(Sql, Params, Sink, Res, False);
end;

procedure TDatabase.Fetch(const Sql: string; const Params: TDbValues; Sink: TDbSink);
var
  R: TDbResult;
begin
  DoRun(Sql, Params, Sink, R, True);
end;

procedure TDatabase.Listen(Proc: TQueryListener);
begin
  SetLength(FListeners, Length(FListeners) + 1);
  FListeners[High(FListeners)] := Proc;
  FWatched := True;
end;

procedure TDatabase.Listen(Proc: TQueryListenerMethod);
begin
  SetLength(FMethods, Length(FMethods) + 1);
  FMethods[High(FMethods)] := Proc;
  FWatched := True;
end;

procedure TDatabase.WhenQueryingForLongerThan(Ms: Integer; Proc: TQueryListener);
begin
  FSlowMicros := Int64(Ms) * 1000;
  FSlow := Proc;
  FWatched := True;
end;

function TDatabase.Select(const Sql: string; const Params: array of TDbValue): TJson;
var
  S: TJsonSink;
begin
  Result := TJson.New(jkArray);
  S := TJsonSink.Create;
  try
    S.List := Result;
    Fetch(Dialect.Finish(Sql), DbParams(Params), S);
  finally
    S.Free;
  end;
end;

function TDatabase.Select(const Sql: string): TJson;
begin
  Result := Select(Sql, []);
end;

function TDatabase.Execute(const Sql: string; const Params: array of TDbValue): Int64;
var
  R: TDbResult;
begin
  Run(Dialect.Finish(Sql), DbParams(Params), nil, R);
  Result := R.Affected;
end;

function TDatabase.Execute(const Sql: string): Int64;
begin
  Result := Execute(Sql, []);
end;

function TDatabase.Insert(const Sql: string; const Params: array of TDbValue): Boolean;
begin
  Execute(Sql, Params);
  Result := True;
end;

function TDatabase.Update(const Sql: string; const Params: array of TDbValue): Int64;
begin
  Result := Execute(Sql, Params);
end;

function TDatabase.Delete(const Sql: string; const Params: array of TDbValue): Int64;
begin
  Result := Execute(Sql, Params);
end;

procedure TDatabase.Statement(const Sql: string; const Params: array of TDbValue);
begin
  Execute(Sql, Params);
end;

procedure TDatabase.Statement(const Sql: string);
begin
  Execute(Sql, []);
end;

procedure TDatabase.Unprepared(const Sql: string);
var
  C: TDbConn;
  Tx: TTransaction;
begin
  GetDialect;
  if (BeforeQuery <> nil) and BeforeQuery(Self, Sql, nil) then Exit;
  Tx := TxOf(Self);
  if Tx <> nil then
  begin
    if Tx.FConn.Broken then
      raise EDbLost.Create(0, '', 'The connection was lost in the middle of the transaction');
    Tx.FConn.Exec(Sql);
  end
  else
  begin
    C := FWrite.Acquire;
    try
      C.Exec(Sql);
    finally
      FWrite.Release(C);
    end;
  end;
  if FSticky then Mine[FIndex].Wrote := True;
end;

function TDatabase.Scalar(const Sql: string; const Params: TDbValues): TDbValue;
var
  S: TScalarSink;
begin
  S := TScalarSink.Create;
  try
    S.Value := DbNull;
    Fetch(Dialect.Finish(Sql), Params, S);
    Result := S.Value;
  finally
    S.Free;
  end;
end;

function TDatabase.Scalar(const Sql: string): TDbValue;
begin
  Result := Scalar(Sql, nil);
end;

function TDatabase.Raw(const Sql: string): TDbValue;
begin
  Result := DbRaw(Sql);
end;

{ transactions }

function TDatabase.InTransaction: Boolean;
begin
  Result := TransactionLevel > 0;
end;

function TDatabase.Reserved: Boolean;
begin
  Result := TxOf(Self) <> nil;
end;

procedure TDatabase.SetReservedTimeout(Ms: Integer);
var
  Tx: TTransaction;
begin
  Tx := TxOf(Self);
  if Tx = nil then raise EDb.Create(0, '', 'SetReservedTimeout needs a connection held by Reserve');
  if Ms = 0 then Ms := Config.TimeoutMs;
  if not Tx.FConn.Broken then Tx.FConn.SetReadTimeout(Ms);
end;

function TDatabase.Reserve: TTransaction;
var
  Outer: TTransaction;
begin
  Scope; { requires a scope: it is what returns the connection }
  GetDialect;
  Outer := TxOf(Self);
  Result := TTransaction.Create;
  Result.FDb := Self;
  Result.FOuter := Outer;
  if Outer = nil then Result.FConn := FWrite.Acquire
  else
  begin
    { a connection is already held: uses the same one }
    Result.FConn := Outer.FConn;
    Result.FDepth := Outer.FDepth;
    Result.FTest := Outer.FTest;
  end;
  Result.FPinned := True;
  Result.FHome := CurrentScope;
  Result.FActive := True;
  Result.FBelow := TopTx;
  TopTx := Result;
end;

function TDatabase.BeginTestTransaction: TTransaction;
begin
  if TxOf(Self) <> nil then raise EDb.Create(0, '', 'BeginTestTransaction inside another transaction');
  if BeforeQuery <> nil then BeforeQuery(Self, '', nil);
  Result := Reserve;
  Result.FConn.Exec(Dialect.BeginSql);
  Result.FTest := True;
end;

{ the test transaction does not belong to the app: as far as the app knows, there is none }
function AppTx(D: TDatabase): TTransaction;
begin
  Result := TxOf(D);
  if (Result <> nil) and Result.FTest and (Result.FOuter = nil) then Result := nil;
end;

function TDatabase.TransactionLevel: Integer;
var
  Tx: TTransaction;
begin
  Tx := TxOf(Self);
  if Tx = nil then Result := 0 else Result := Tx.FDepth;
end;

function TDatabase.BeginTransaction: TTransaction;
var
  Outer: TTransaction;
  C: TDbConn;
begin
  Scope; { requires a scope: it is what guarantees the rollback }
  { a pending CREATE would commit the transaction if it ran inside it }
  if BeforeQuery <> nil then BeforeQuery(Self, '', nil);
  GetDialect;
  Outer := TxOf(Self);
  Result := TTransaction.Create;
  Result.FDb := Self;
  Result.FOuter := Outer;
  if Outer = nil then
  begin
    C := FWrite.Acquire;
    try
      C.Exec(Dialect.BeginSql);
    except
      FWrite.Release(C);
      raise;
    end;
    Result.FConn := C;
    Result.FDepth := 1;
  end
  else
  begin
    if Outer.FConn.Broken then
      raise EDbLost.Create(0, '', 'The connection was lost in the middle of the transaction');
    Result.FConn := Outer.FConn;
    Result.FDepth := Outer.FDepth + 1;
    Result.FTest := Outer.FTest;
    if (Result.FDepth = 1) and not Result.FTest then Result.FConn.Exec(Dialect.BeginSql)
    else Result.FConn.Exec('SAVEPOINT fw' + IntToStr(Result.FDepth));
  end;
  Result.FHome := CurrentScope;
  Result.FActive := True;
  Result.FBelow := TopTx;
  TopTx := Result;
end;

procedure TDatabase.Commit;
var
  Tx: TTransaction;
begin
  Tx := AppTx(Self);
  if Tx = nil then raise EDb.Create(0, '', 'Commit without BeginTransaction');
  Tx.Commit;
end;

procedure TDatabase.RollBack;
var
  Tx: TTransaction;
begin
  Tx := AppTx(Self);
  if Tx = nil then raise EDb.Create(0, '', 'RollBack without BeginTransaction');
  Tx.Rollback;
end;

procedure RunCallback(const C: TDbCallback);
begin
  if C.Proc <> nil then C.Proc() else C.Method();
end;

{ Uses the scope of the caller: whatever Proc creates stays valid after the transaction }
procedure TDatabase.RunTransaction(const Call: TDbCallback; Attempts: Integer);
var
  Tx: TTransaction;
  Own, Saved: Boolean;
begin
  Saved := False;
  Own := CurrentScope = nil;
  if Own then BeginScope;
  try
    repeat
      Dec(Attempts);
      try
        Tx := BeginTransaction;
        try
          RunCallback(Call);
          Tx.Commit;
          Exit;
        except
          { error in an AfterCommit: already committed, retrying would duplicate it }
          Saved := not Tx.FActive;
          Tx.Rollback;
          raise;
        end;
      except
        on E: Exception do
          if not (E is EDbDeadlock) or (Attempts <= 0) or Saved or InTransaction then raise;
      end;
      Sleep(5 + Random(20));
    until False;
  finally
    if Own then EndScope;
  end;
end;

procedure TDatabase.Transaction(Proc: TDbMethod; Attempts: Integer);
var
  C: TDbCallback;
begin
  C.Proc := nil;
  C.Method := Proc;
  RunTransaction(C, Attempts);
end;

procedure TDatabase.Transaction(Proc: TDbProc; Attempts: Integer);
var
  C: TDbCallback;
begin
  C.Proc := Proc;
  C.Method := nil;
  RunTransaction(C, Attempts);
end;

procedure TDatabase.AddAfterCommit(const Call: TDbCallback);
var
  Tx: TTransaction;
begin
  Tx := TxOf(Self);
  while (Tx <> nil) and Tx.FPinned do Tx := Tx.FOuter;
  if Tx = nil then
  begin
    RunCallback(Call);
    Exit;
  end;
  SetLength(Tx.FAfter, Length(Tx.FAfter) + 1);
  Tx.FAfter[High(Tx.FAfter)] := Call;
end;

procedure TDatabase.AfterCommit(Proc: TDbMethod);
var
  C: TDbCallback;
begin
  C.Proc := nil;
  C.Method := Proc;
  AddAfterCommit(C);
end;

procedure TDatabase.AfterCommit(Proc: TDbProc);
var
  C: TDbCallback;
begin
  C.Proc := Proc;
  C.Method := nil;
  AddAfterCommit(C);
end;

procedure TDatabase.AfterRollBack(Proc: TDbMethod);
var
  Tx: TTransaction;
  C: TDbCallback;
begin
  Tx := TxOf(Self);
  while (Tx <> nil) and Tx.FPinned do Tx := Tx.FOuter;
  if Tx = nil then Exit;
  C.Proc := nil;
  C.Method := Proc;
  SetLength(Tx.FUndo, Length(Tx.FUndo) + 1);
  Tx.FUndo[High(Tx.FUndo)] := C;
end;

function TDatabase.TransactionScope: TScope;
var
  Tx: TTransaction;
begin
  Result := nil;
  Tx := TxOf(Self);
  while Tx <> nil do
  begin
    if not Tx.FPinned then Result := Tx.FHome;
    Tx := Tx.FOuter;
  end;
end;

procedure TDatabase.ForgetAfterCommit(Obj: TObject);

  procedure Remove(var L: TDbCallbacks);
  var
    I, N: Integer;
  begin
    N := 0;
    for I := 0 to High(L) do
      if (L[I].Proc <> nil) or (TMethod(L[I].Method).Data <> Pointer(Obj)) then
      begin
        L[N] := L[I];
        Inc(N);
      end;
    SetLength(L, N);
  end;

var
  Tx: TTransaction;
begin
  Tx := TopTx;
  while Tx <> nil do
  begin
    Remove(Tx.FAfter);
    Remove(Tx.FUndo);
    Tx := Tx.FBelow;
  end;
end;

procedure TTransaction.Finish;
var
  Tx: TTransaction;
begin
  FActive := False;
  if TopTx = Self then TopTx := FBelow
  else
  begin
    Tx := TopTx;
    while Tx.FBelow <> Self do Tx := Tx.FBelow;
    Tx.FBelow := FBelow;
  end;
  if FOuter = nil then FDb.FWrite.Release(FConn);
  FConn := nil;
end;

procedure TTransaction.Commit;
var
  Calls: TDbCallbacks;
  Up: TTransaction;
  C: TDbCallback;
  N, I: Integer;
begin
  if not FActive then
    raise EDb.Create(0, '', 'The transaction has already ended');
  if TxOf(FDb) <> Self then
    raise EDb.Create(0, '', 'End the inner transaction first');
  { if COMMIT fails, the transaction stays active and the end of the scope rolls it back }
  if FConn.Broken then
    raise EDbLost.Create(0, '', 'The connection was lost before the commit');
  if FTest and FPinned and (FOuter = nil) then
    raise EDb.Create(0, '', 'The test transaction cannot be committed: use Rollback');
  if FPinned then
  begin { nothing to commit }
    Finish;
    Exit;
  end;
  if (FDepth = 1) and not FTest then FConn.Exec('COMMIT')
  else FConn.Exec('RELEASE SAVEPOINT fw' + IntToStr(FDepth));
  if FDepth = 1 then
  begin
    if FDb.FSticky then Mine[FDb.FIndex].Wrote := True;
    Calls := FAfter;
    FAfter := nil;
    FUndo := nil;
    Finish;
    for C in Calls do RunCallback(C);
  end
  else
  begin
    Up := FOuter;
    while Up.FPinned do Up := Up.FOuter;
    N := Length(Up.FAfter);
    SetLength(Up.FAfter, N + Length(FAfter));
    for I := 0 to High(FAfter) do Up.FAfter[N + I] := FAfter[I];
    FAfter := nil;
    N := Length(Up.FUndo);
    SetLength(Up.FUndo, N + Length(FUndo));
    for I := 0 to High(FUndo) do Up.FUndo[N + I] := FUndo[I];
    FUndo := nil;
    Finish;
  end;
end;

procedure TTransaction.Rollback;
var
  Calls: TDbCallbacks;
  C: TDbCallback;
begin
  if not FActive then Exit;
  FAfter := nil;
  { an inner one left open ends along with it }
  while TxOf(FDb) <> Self do TxOf(FDb).Rollback;
  try
    if not FConn.Broken and (not FPinned or (FTest and (FOuter = nil))) then
      if (FDepth = 0) or (FDepth = 1) and not FTest then FConn.Exec('ROLLBACK')
      else FConn.Exec('ROLLBACK TO SAVEPOINT fw' + IntToStr(FDepth));
  except
    { with an uncertain state, the connection cannot go back to the pool; the database rolls back on close }
    on E: Exception do FConn.Broken := True;
  end;
  Calls := FUndo;
  FUndo := nil;
  Finish;
  for C in Calls do RunCallback(C);
end;

destructor TTransaction.Destroy;
begin
  Rollback;
  inherited Destroy;
end;

{ ---------- links to validation and the error handler ---------- }

function DbRuleCheck(const Args, Value: string; Unique: Boolean): Boolean;
var
  A: TStringArray;
  Sql, IdCol: string;
  P: TDbValues;

  function Name(const S: string): string;
  var
    C: Char;
  begin
    if S = '' then raise EDb.Create(0, '', 'Empty name in validation');
    for C in S do
      if not (C in ['a'..'z', 'A'..'Z', '0'..'9', '_']) then
        raise EDb.Create(0, '', 'Invalid name in validation: ' + S);
    Result := Db.Dialect.Quote(S);
  end;

begin
  A := Args.Split([',']);
  if Length(A) < 2 then
    raise EDb.Create(0, '', 'Use unique:table,column or exists:table,column');
  Sql := 'SELECT 1 FROM ' + Name(A[0]) + ' WHERE ' + Name(A[1]) + ' = ?';
  P := DbParams([Value]);
  if Unique and (Length(A) > 2) and (A[2] <> '') and (A[2] <> '0') and not SameText(A[2], 'NULL') then
  begin
    IdCol := 'id';
    if Length(A) > 3 then IdCol := A[3];
    Sql := Sql + ' AND ' + Name(IdCol) + ' <> ?';
    P := DbParams([Value, A[2]]);
  end;
  Result := Db.Scalar(Sql + ' LIMIT 1', P).IsNull = Unique;
end;

var
  I: Integer;

initialization
  InitCriticalSection(AllLock);
  TDatabase.Create('default');

finalization
  { standalone connections left open belong to whoever created them, but the program is over }
  for I := 0 to AllCount - 1 do All[I].Free;
  DoneCriticalSection(AllLock);

end.
