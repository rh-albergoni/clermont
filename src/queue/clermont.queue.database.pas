{ Queue, failed jobs and batches in the database, in the jobs, failed_jobs and job_batches tables.
  Adding this unit to the app's uses enables the "database" driver. }
unit Clermont.Queue.Database;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Scope, Clermont.Contracts, Clermont.Db, Clermont.Db.Driver, Clermont.Queue;

type
  { Uses the app's connection: a Dispatch inside a transaction only becomes visible to workers after the commit.
    Removing the job, continuing the chain, counting it in the batch and recording the failure all happen in one transaction. }
  TDatabaseQueue = class(TQueueConnection)
  private
    FTable: string;
    FNoSkip: Boolean;
    function T: string;
    function PopLocking(const AQueue: string): TQueuedJob;
    function PopOptimistic(const AQueue: string): TQueuedJob;
    function Count(const AQueue, Filter: string; const Extra: array of TDbValue): Int64;
  public
    constructor Create(const Table: string = 'jobs');
    function Transactional: Boolean; override;
    procedure Push(const Payload, AQueue: string; Delay: Int64); override;
    procedure Bulk(const AQueue: string; const Payloads: TStringArray; const Delays: array of Int64); override;
    function Pop(const AQueue: string; Index: Integer): TQueuedJob; override;
    function Remove(J: TQueuedJob): Boolean; override;
    function Release(J: TQueuedJob; const Payload: string; Delay: Int64): Boolean; override;
    function Size(const AQueue: string = ''): Int64; override;
    function PendingSize(const AQueue: string = ''): Int64; override;
    function DelayedSize(const AQueue: string = ''): Int64; override;
    function ReservedSize(const AQueue: string = ''): Int64; override;
    function Clear(const AQueue: string = ''): Int64; override;
    procedure Atomic(Proc: TQueueMethod); override;
    { databases without SKIP LOCKED: reserve with a conditional UPDATE. Chosen automatically; public for testing }
    property WithoutSkipLocked: Boolean read FNoSkip write FNoSkip;
  end;

  TDatabaseFailedStore = class(TFailedStore)
  public
    procedure Log(const F: TFailedJob); override;
    function All: TFailedJobs; override;
    function Find(const Uuid: string; out F: TFailedJob): Boolean; override;
    function Forget(const Uuid: string): Boolean; override;
    function Flush(Hours: Integer = -1): Int64; override;
  end;

  TDatabaseBatches = class(TBatchRepository)
  private
    function Read(const Tail: string; const Params: array of TDbValue): TBatches;
    function Change(const Id, Uuid: string; Failed: Boolean): TBatch;
    function PruneWhere(const Filter: string; Before: Int64): Int64;
  public
    procedure Atomic(Proc: TQueueMethod); override;
    procedure Store(const Id, Name, Options: string); override;
    function Find(const Id: string): TBatch; override;
    function Latest(Count: Integer): TBatches; override;
    procedure IncrementTotal(const Id: string; Count: Integer); override;
    function JobSucceeded(const Id, Uuid: string): TBatch; override;
    function JobFailed(const Id, Uuid: string): TBatch; override;
    procedure MarkFinished(const Id: string); override;
    procedure Cancel(const Id: string); override;
    procedure Delete(const Id: string); override;
    function Prune(Hours, Unfinished, Cancelled: Integer): Int64; override;
  end;

implementation

uses
  Clermont.Json, Clermont.Support, Clermont.Config;

const
  MaxAttempts = 65535; { unsigned smallint column }
  Retries = 10;

type
  { rows as text, always from the write server }
  TRowsSink = class(TDbSink)
  public
    Cols: Integer;
    Rows: array of TStringArray;
    procedure Start(Stmt: TDbStmt); override;
    procedure Row(Cells: PDbCell); override;
  end;
  TRows = array of TStringArray;

procedure TRowsSink.Start(Stmt: TDbStmt);
begin
  Cols := Length(Stmt.Cols);
end;

procedure TRowsSink.Row(Cells: PDbCell);
var
  I, N: Integer;
begin
  N := Length(Rows);
  SetLength(Rows, N + 1);
  SetLength(Rows[N], Cols);
  for I := 0 to Cols - 1 do
    if Cells[I].Kind <> dkNull then Rows[N][I] := CellToText(@Cells[I]);
end;

function Query(const Sql: string; const Params: array of TDbValue): TRows;
var
  S: TRowsSink;
  R: TDbResult;
begin
  S := TRowsSink.Create;
  try
    Db.Run(Db.Dialect.Finish(Sql), DbParams(Params), S, R);
    Result := S.Rows;
  finally
    S.Free;
  end;
end;

function Exec(const Sql: string; const Params: array of TDbValue): Int64;
begin
  Result := Db.Execute(Sql, Params);
end;

{ In the current scope: whatever Proc creates stays alive afterwards. Lost: also retry if the connection drops, which is only
  suitable when repeating a COMMIT that may have gone through does no harm }
procedure InTransaction(Proc: TQueueMethod; Lost: Boolean = False);
var
  Tx: TTransaction;
  I: Integer;
begin
  I := 0;
  repeat
    Inc(I);
    Tx := nil;
    try
      Tx := Db.BeginTransaction;
      Proc();
      Tx.Commit;
      Exit;
    except
      on E: Exception do
      begin
        if Tx <> nil then Tx.Rollback;
        { inside an outer transaction, the outer one does the retrying }
        if not ((E is EDbDeadlock) or (Lost and (E is EDbLost))) or (I >= Retries) or Db.InTransaction then raise;
        if E is EDbLost then Sleep(100 * I);
      end;
    end;
    Sleep(1 + Random(10 * I));
  until False;
end;

{ ---------- TDatabaseQueue ---------- }

constructor TDatabaseQueue.Create(const Table: string);
begin
  FTable := Table;
end;

function TDatabaseQueue.T: string;
begin
  Result := Db.Dialect.Ident(FTable);
end;

function TDatabaseQueue.Transactional: Boolean;
begin
  Result := True;
end;

procedure TDatabaseQueue.Atomic(Proc: TQueueMethod);
begin
  InTransaction(Proc, True);
end;

procedure TDatabaseQueue.Push(const Payload, AQueue: string; Delay: Int64);
var
  N: Int64;
begin
  N := QueueNow;
  Exec('INSERT INTO ' + T + ' (queue, payload, attempts, available_at, created_at) VALUES (?, ?, 0, ?, ?)',
    [QueueOr(AQueue), Payload, QueueAfter(Delay), N]);
end;

procedure TDatabaseQueue.Bulk(const AQueue: string; const Payloads: TStringArray; const Delays: array of Int64);
var
  I, First: Integer;
  Bytes: Int64;
  N: Int64;
  Sql, Q: string;
  P: TDbValues;
  R: TDbResult;

  procedure Flush;
  begin
    if P = nil then Exit;
    Db.Run(Db.Dialect.Finish(Sql), P, nil, R);
    P := nil;
    Bytes := 0;
  end;

begin
  Q := QueueOr(AQueue);
  N := QueueNow;
  P := nil;
  Bytes := 0;
  for I := 0 to High(Payloads) do
  begin
    { statements of limited size: the server rejects packets that are too large }
    if (Length(P) >= 4 * 250) or (Bytes > 1024 * 1024) then Flush;
    if P = nil then Sql := 'INSERT INTO ' + T + ' (queue, payload, attempts, available_at, created_at) VALUES '
    else Sql := Sql + ', ';
    Sql := Sql + '(?, ?, 0, ?, ?)';
    First := Length(P);
    SetLength(P, First + 4);
    P[First] := Q;
    P[First + 1] := Payloads[I];
    P[First + 2] := QueueAfter(Delays[I]);
    P[First + 3] := N;
    Inc(Bytes, Length(Payloads[I]));
  end;
  Flush;
end;

const
  Available = ' WHERE queue = ? AND ((reserved_at IS NULL AND available_at <= ?) OR reserved_at <= ?) ORDER BY id LIMIT ';

function TDatabaseQueue.PopLocking(const AQueue: string): TQueuedJob;
var
  Tx: TTransaction;
  R: TRows;
  N: Int64;
  A: Integer;
begin
  Result := nil;
  N := QueueNow;
  Tx := Db.BeginTransaction;
  try
    R := Query('SELECT id, payload, attempts FROM ' + T + Available + '1' + Db.Dialect.SkipLocked, [AQueue, N, N - RetryAfter]);
    if R <> nil then
    begin
      A := StrToInt(R[0][2]);
      if A < MaxAttempts then Inc(A);
      Exec('UPDATE ' + T + ' SET reserved_at = ?, attempts = ? WHERE id = ?', [N, A, StrToInt64(R[0][0])]);
    end;
    Tx.Commit;
  except
    Tx.Rollback;
    raise;
  end;
  if R <> nil then
  begin
    Result := TQueuedJob.Create(Self, AQueue, R[0][0], R[0][1], A);
    Result.Reserved := IntToStr(A);
  end;
end;

{ reads a few candidates without locking and keeps the first one it manages to mark }
function TDatabaseQueue.PopOptimistic(const AQueue: string): TQueuedJob;
var
  R: TRows;
  N: Int64;
  I, A: Integer;
begin
  Result := nil;
  repeat
    N := QueueNow;
    R := Query('SELECT id, payload, attempts FROM ' + T + Available + '10', [AQueue, N, N - RetryAfter]);
    for I := 0 to High(R) do
    begin
      A := StrToInt(R[I][2]);
      if A < MaxAttempts then Inc(A);
      if Exec('UPDATE ' + T + ' SET reserved_at = ?, attempts = ? WHERE id = ? AND attempts = ? AND ' +
        '(reserved_at IS NULL OR reserved_at <= ?)', [N, A, StrToInt64(R[I][0]), StrToInt(R[I][2]), N - RetryAfter]) = 1 then
      begin
        Result := TQueuedJob.Create(Self, AQueue, R[I][0], R[I][1], A);
        Result.Reserved := IntToStr(A);
        Exit;
      end;
    end;
  { all candidates were taken: other workers are active, try more }
  until R = nil;
end;

function TDatabaseQueue.Pop(const AQueue: string; Index: Integer): TQueuedJob;
const
  SyntaxError = 1064;
begin
  if FNoSkip or (Db.Dialect.SkipLocked = '') then Exit(PopOptimistic(AQueue));
  try
    Result := PopLocking(AQueue);
  except
    { deadlock while reserving: nothing was taken, leave it for the next round }
    on E: EDbDeadlock do Result := nil;
    on E: EDb do
    begin
      if E.Code <> SyntaxError then raise;
      FNoSkip := True;
      Result := PopOptimistic(AQueue);
    end;
  end;
end;

{ attempts changes on every reservation: it works as a token. If another worker already took the job, nothing is deleted }
function TDatabaseQueue.Remove(J: TQueuedJob): Boolean;
begin
  Result := Exec('DELETE FROM ' + T + ' WHERE id = ? AND attempts = ? AND reserved_at IS NOT NULL',
    [StrToInt64(J.Id), StrToInt(J.Reserved)]) = 1;
end;

type
  TReleaser = class(TManaged)
  public
    Q: TDatabaseQueue;
    J: TQueuedJob;
    Payload: string;
    Delay: Int64;
    Ok: Boolean;
    procedure Run;
  end;

{ goes to the end of the queue: a job that keeps releasing itself must not hold up the others }
procedure TReleaser.Run;
var
  N: Int64;
begin
  Ok := Q.Remove(J);
  if not Ok then Exit;
  N := QueueNow;
  Exec('INSERT INTO ' + Q.T + ' (queue, payload, attempts, available_at, created_at) VALUES (?, ?, ?, ?, ?)',
    [J.Queue, Payload, J.Attempts, QueueAfter(Delay), N]);
end;

function TDatabaseQueue.Release(J: TQueuedJob; const Payload: string; Delay: Int64): Boolean;
var
  R: TReleaser;
begin
  R := TReleaser.Create;
  R.Q := Self;
  R.J := J;
  R.Payload := Payload;
  R.Delay := Delay;
  InTransaction(@R.Run, True);
  Result := R.Ok;
end;

function TDatabaseQueue.Count(const AQueue, Filter: string; const Extra: array of TDbValue): Int64;
var
  P: TDbValues;
  I: Integer;
begin
  P := nil;
  SetLength(P, Length(Extra) + 1);
  P[0] := QueueOr(AQueue);
  for I := 0 to High(Extra) do P[I + 1] := Extra[I];
  Result := StrToInt64(Query('SELECT COUNT(*) FROM ' + T + ' WHERE queue = ?' + Filter, P)[0][0]);
end;

function TDatabaseQueue.Size(const AQueue: string): Int64;
begin
  Result := Count(AQueue, '', []);
end;

function TDatabaseQueue.PendingSize(const AQueue: string): Int64;
begin
  Result := Count(AQueue, ' AND reserved_at IS NULL AND available_at <= ?', [QueueNow]);
end;

function TDatabaseQueue.DelayedSize(const AQueue: string): Int64;
begin
  Result := Count(AQueue, ' AND reserved_at IS NULL AND available_at > ?', [QueueNow]);
end;

function TDatabaseQueue.ReservedSize(const AQueue: string): Int64;
begin
  Result := Count(AQueue, ' AND reserved_at IS NOT NULL', []);
end;

function TDatabaseQueue.Clear(const AQueue: string): Int64;
begin
  Result := Exec('DELETE FROM ' + T + ' WHERE queue = ?', [QueueOr(AQueue)]);
end;

{ ---------- failed ---------- }

const
  FailedCols = 'SELECT uuid, connection, queue, payload, exception, failed_at FROM failed_jobs';

procedure TDatabaseFailedStore.Log(const F: TFailedJob);
var
  D: TDbDialect;
begin
  D := Db.Dialect;
  Exec('INSERT INTO failed_jobs (uuid, connection, queue, payload, exception, failed_at) VALUES (?, ?, ?, ?, ?, ?)' +
    D.UpsertTail([D.Quote('uuid')], [D.Quote('exception'), D.Quote('failed_at')]),
    [F.Uuid, F.Connection, F.Queue, F.Payload, ValidUtf8(F.Error), Carbon.Now.ToDateTime]);
end;

function ToFailed(const R: TRows): TFailedJobs;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(R));
  for I := 0 to High(R) do
  begin
    Result[I].Uuid := R[I][0];
    Result[I].Connection := R[I][1];
    Result[I].Queue := R[I][2];
    Result[I].Payload := R[I][3];
    Result[I].Error := R[I][4];
    Result[I].FailedAt := R[I][5];
  end;
end;

function TDatabaseFailedStore.All: TFailedJobs;
begin
  Result := ToFailed(Query(FailedCols + ' ORDER BY id DESC', []));
end;

function TDatabaseFailedStore.Find(const Uuid: string; out F: TFailedJob): Boolean;
var
  L: TFailedJobs;
begin
  F := Default(TFailedJob);
  L := ToFailed(Query(FailedCols + ' WHERE uuid = ?', [Uuid]));
  Result := L <> nil;
  if Result then F := L[0];
end;

function TDatabaseFailedStore.Forget(const Uuid: string): Boolean;
begin
  Result := Exec('DELETE FROM failed_jobs WHERE uuid = ?', [Uuid]) > 0;
end;

function TDatabaseFailedStore.Flush(Hours: Integer): Int64;
begin
  if Hours < 0 then Result := Exec('DELETE FROM failed_jobs', [])
  else Result := Exec('DELETE FROM failed_jobs WHERE failed_at <= ?', [Carbon.Now.SubHours(Hours).ToDateTime]);
end;

{ ---------- chunks ---------- }

function Unix(const S: string): TDateTime;
begin
  if S = '' then Result := 0 else Result := Carbon.FromTimestamp(StrToInt64(S)).ToDateTime;
end;

procedure TDatabaseBatches.Atomic(Proc: TQueueMethod);
begin
  InTransaction(Proc);
end;

function TDatabaseBatches.Read(const Tail: string; const Params: array of TDbValue): TBatches;
var
  R: TRows;
  I: Integer;
begin
  R := Query('SELECT id, name, total_jobs, pending_jobs, failed_jobs, failed_job_ids, options, created_at, cancelled_at, ' +
    'finished_at FROM job_batches' + Tail, Params);
  Result := nil;
  SetLength(Result, Length(R));
  for I := 0 to High(R) do
    Result[I] := TBatch.Load(R[I][0], R[I][1], StrToInt(R[I][2]), StrToInt(R[I][3]), StrToInt(R[I][4]), R[I][5], R[I][6],
      Unix(R[I][7]), Unix(R[I][8]), Unix(R[I][9]));
end;

procedure TDatabaseBatches.Store(const Id, Name, Options: string);
begin
  Exec('INSERT INTO job_batches (id, name, total_jobs, pending_jobs, failed_jobs, failed_job_ids, options, created_at) ' +
    'VALUES (?, ?, 0, 0, 0, ?, ?, ?)', [Id, Name, '[]', Options, QueueNow]);
end;

function TDatabaseBatches.Find(const Id: string): TBatch;
var
  L: TBatches;
begin
  L := Read(' WHERE id = ?', [Id]);
  if L = nil then Result := nil else Result := L[0];
end;

function TDatabaseBatches.Latest(Count: Integer): TBatches;
begin
  Result := Read(' ORDER BY id DESC LIMIT ' + IntToStr(Count), []);
end;

procedure TDatabaseBatches.IncrementTotal(const Id: string; Count: Integer);
begin
  Exec('UPDATE job_batches SET total_jobs = total_jobs + ?, pending_jobs = pending_jobs + ?, finished_at = NULL WHERE id = ?',
    [Count, Count, Id]);
end;

function TDatabaseBatches.Change(const Id, Uuid: string; Failed: Boolean): TBatch;
var
  L: TBatches;
  S: string;
  I: Integer;
begin
  { locks before reading the rest: the next read, in the same transaction, would see the old version }
  L := Read(' WHERE id = ?' + Db.Dialect.ForUpdate, [Id]);
  if L = nil then Exit(nil);
  S := '';
  for I := 0 to High(L[0].FailedJobIds) do
    if L[0].FailedJobIds[I] <> Uuid then
    begin
      if S <> '' then S := S + ',';
      S := S + JsonString(L[0].FailedJobIds[I]);
    end;
  if Failed then
  begin
    if S <> '' then S := S + ',';
    S := S + JsonString(Uuid);
    Exec('UPDATE job_batches SET failed_jobs = failed_jobs + 1, failed_job_ids = ? WHERE id = ?', ['[' + S + ']', Id]);
  end
  else
    Exec('UPDATE job_batches SET pending_jobs = pending_jobs - 1, failed_job_ids = ? WHERE id = ?', ['[' + S + ']', Id]);
  Result := Find(Id);
end;

function TDatabaseBatches.JobSucceeded(const Id, Uuid: string): TBatch;
begin
  Result := Change(Id, Uuid, False);
end;

function TDatabaseBatches.JobFailed(const Id, Uuid: string): TBatch;
begin
  Result := Change(Id, Uuid, True);
end;

procedure TDatabaseBatches.MarkFinished(const Id: string);
begin
  Exec('UPDATE job_batches SET finished_at = ? WHERE id = ?', [QueueNow, Id]);
end;

procedure TDatabaseBatches.Cancel(const Id: string);
begin
  Exec('UPDATE job_batches SET cancelled_at = ?, finished_at = ? WHERE id = ?', [QueueNow, QueueNow, Id]);
end;

procedure TDatabaseBatches.Delete(const Id: string);
begin
  Exec('DELETE FROM job_batches WHERE id = ?', [Id]);
end;

function TDatabaseBatches.PruneWhere(const Filter: string; Before: Int64): Int64;
var
  R: TRows;
  I: Integer;
begin
  Result := 0;
  repeat
    R := Query('SELECT id FROM job_batches WHERE ' + Filter + ' < ? LIMIT 500', [Before]);
    for I := 0 to High(R) do
    begin
      Delete(R[I][0]);
      Inc(Result);
    end;
  until R = nil;
end;

function TDatabaseBatches.Prune(Hours, Unfinished, Cancelled: Integer): Int64;
begin
  Result := PruneWhere('finished_at IS NOT NULL AND finished_at', QueueNow - Int64(Hours) * 3600);
  if Unfinished >= 0 then Inc(Result, PruneWhere('finished_at IS NULL AND created_at', QueueNow - Int64(Unfinished) * 3600));
  if Cancelled >= 0 then Inc(Result, PruneWhere('cancelled_at IS NOT NULL AND created_at', QueueNow - Int64(Cancelled) * 3600));
end;

{ ---------- wiring ---------- }

procedure RunAfterCommit(Method: TQueueMethod);
begin
  Db.AfterCommit(Method);
end;

procedure RunAfterRollback(Method: TQueueMethod);
begin
  Db.AfterRollBack(Method);
end;

procedure ForgetCommit(Obj: TObject);
begin
  Db.ForgetAfterCommit(Obj);
end;

function MakeQueue(const Name: string): TQueueConnection;
var
  P: string;
begin
  P := 'queue.connections.' + Name + '.';
  Result := TDatabaseQueue.Create(Config(P + 'table', Env('DB_QUEUE_TABLE', 'jobs')));
  Result.DefaultQueue := Config(P + 'queue', Env('DB_QUEUE', 'default'));
  Result.RetryAfter := EnvInt('DB_QUEUE_RETRY_AFTER', 90);
end;

initialization
  RegisterQueueDriver('database', @MakeQueue);
  Queue.SetFailedStore(TDatabaseFailedStore.Create);
  Queue.SetBatchRepository(TDatabaseBatches.Create);
  AfterCommitHook := @RunAfterCommit;
  AfterRollbackHook := @RunAfterRollback;
  ForgetCommitHook := @ForgetCommit;

end.
