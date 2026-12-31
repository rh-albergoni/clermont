{ Queues, events and scheduler: breaking cases. As in test_queue, the program is also the worker.
  Needs DB_*, with DB_DATABASE=fw_rev_queue or fw_queue (drops the queue tables), and redis-server (port 6391). }
program test_queue_rev;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring, BaseUnix,{$endif}
  SysUtils, Classes, Process, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Container, Clermont.Config, Clermont.Support, Clermont.Console, Clermont.App,
  Clermont.Db, Clermont.Db.Driver, Clermont.Db.MySql, Clermont.Schema, Clermont.Redis, Clermont.Cache, Clermont.Encryption, Clermont.Exceptions, Clermont.Log,
  Clermont.Serializer, Clermont.Queue, Clermont.Queue.Database, Clermont.Queue.Redis, Clermont.Queue.Worker, Clermont.Queue.Middleware, Clermont.Queue.Commands,
  Clermont.Database, Clermont.Orm, Clermont.Query, Clermont.Events, Clermont.Notifications, Clermont.Schedule,
  InfraKit;

type
  TVanished = class(TBindable)
  private
    FId: Int64;
  public
    function GetRouteKey: string; override;
    class function ResolveSoftDeletableRouteBinding(const Value, Field: string): TBindable; override;
  published
    property Id: Int64 read FId write FId;
  end;

  TStep = class(TJob)
  private
    FKey: string;
    FN: Int64;
    FMs: Integer;
  public
    constructor Create(const AKey: string; AN: Int64 = 0; AMs: Integer = 0); reintroduce; overload;
    procedure Handle; override;
  published
    property Key: string read FKey write FKey;
    property Number: Int64 read FN write FN;
    property Ms: Integer read FMs write FMs;
  end;
  TBad = class(TStep)
  public
    procedure Handle; override;
    procedure Failed(E: Exception); override;
  end;
  TOrphan = class(TStep)
  private
    FOwner: TVanished;
  published
    property Owner: TVanished read FOwner write FOwner;
  end;
  TOnly = class(TStep, ShouldBeUnique)
  end;
  TOnlyShort = class(TStep, ShouldBeUnique)
  public
    procedure Configure; override;
  end;
  TSeveral = class(TStep)
  private
    FNums: TArray<Integer>;
    FNames: TArray<string>;
    FD: TDateTime;
    FM: Currency;
    FB: Boolean;
    FQ: QWord;
    FF: Double;
    FObject: TJson;
    FOwner: TVanished;
    FList: TManagedList;
  published
    property Nums: TArray<Integer> read FNums write FNums;
    property Names: TArray<string> read FNames write FNames;
    property Moment: TDateTime read FD write FD;
    property Amount: Currency read FM write FM;
    property Flag: Boolean read FB write FB;
    property Unsigned: QWord read FQ write FQ;
    property Float: Double read FF write FF;
    property Obj: TJson read FObject write FObject;
    property Owner: TVanished read FOwner write FOwner;
    property List: TManagedList read FList write FList;
  end;
  { Key = where the process kills itself }
  TDie = class(TStep)
  public
    procedure Handle; override;
    procedure Failed(E: Exception); override;
  end;
  TLeaveOpen = class(TStep)
  public
    procedure Handle; override;
  end;
  TGreedy = class(TStep)
  public
    procedure Handle; override;
  end;
  TLongDeadline = class(TStep)
  public
    procedure Configure; override;
  end;

  TAlone = class(TStep)
  public
    function Middleware: TJobMiddlewares; override;
    procedure Handle; override;
  end;

  { N = 1 dirties the context, 2 shows what it found }
  TContext = class(TStep)
  public
    procedure Handle; override;
  end;
  TNotice = class(TNotification, ShouldQueue)
  public
    function Via(Notifiable: TObject): TStringArray; override;
    function ToArray(Notifiable: TObject): TJson; override;
    procedure Failed(E: Exception); override;
  end;
  TNoticeSilent = class(TNotice)
  public
    procedure Configure; override;
  end;
  { three listeners for the same event; the middle one fails }
  TTrio = class(TEvent) end;
  TTrioQueue = class(TListener<TTrio>, ShouldQueue)
  public
    procedure Handle(Event: TTrio); override;
  end;
  TTrioBreak = class(TListener<TTrio>)
  public
    procedure Handle(Event: TTrio); override;
  end;
  TTrioAfter = class(TListener<TTrio>)
  public
    procedure Handle(Event: TTrio); override;
  end;

  TPaid = class(TEvent, ShouldDispatchAfterCommit)
  end;
  TOnPayment = class(TListener<TPaid>)
  public
    procedure Handle(Event: TPaid); override;
  end;

var
  Conn: string;

procedure Mark(const Key: string; Count: Int64 = 0);
begin
  Db.Execute('INSERT INTO marks (label, n) VALUES (?, ?)', [Key, Count]);
end;

function Account(const Key: string): Int64;
begin
  Result := Db.Scalar('SELECT COUNT(*) FROM marks WHERE label = ?', DbParams([Key])).AsInt;
end;

function Distinct(const Key: string): Int64;
begin
  Result := Db.Scalar('SELECT COUNT(DISTINCT n) FROM marks WHERE label = ?', DbParams([Key])).AsInt;
end;

function Failures: Int64;
begin
  Result := Db.Scalar('SELECT COUNT(*) FROM failed_jobs', nil).AsInt;
end;

function Size: Int64;
begin
  Result := Queue.Connection(Conn).Size;
end;

{ ---------- classes ---------- }

function TVanished.GetRouteKey: string;
begin
  Result := IntToStr(FId);
end;

class function TVanished.ResolveSoftDeletableRouteBinding(const Value, Field: string): TBindable;
begin
  Result := nil;
end;

constructor TStep.Create(const AKey: string; AN: Int64; AMs: Integer);
begin
  FKey := AKey;
  FN := AN;
  FMs := AMs;
end;

procedure TStep.Handle;
begin
  if Ms > 0 then Sleep(Ms);
  Mark(Key, Number);
end;

procedure TBad.Handle;
begin
  raise EConvertError.Create('bad');
end;

procedure TBad.Failed(E: Exception);
begin
  raise Exception.Create('Failed also breaks');
end;

procedure TOnlyShort.Configure;
begin
  UniqueFor := 1;
end;

procedure Kill;
begin
  fpKill(GetProcessID, SIGKILL);
  Sleep(10000);
end;

procedure TDie.Handle;
begin
  Mark('die:' + Key);
  if (Key = 'handle') and (Account('die:handle') = 1) then Kill;
  if Key = 'failed' then raise EConvertError.Create('x');
end;

procedure TDie.Failed(E: Exception);
begin
  Mark('die:failed:' + E.ClassName);
  if Key = 'failed' then Kill;
end;

procedure TLeaveOpen.Handle;
begin
  Db.BeginTransaction;
  TStep.Create('from inside').OnConnection(QueuedJob.Connection.Name).Dispatch;
  Mark('inside');
end;

procedure TGreedy.Handle;
var
  Address: Pointer;
begin
  Mark(Key, Number);
  if Number = 1 then
  begin
    GetMem(Address, 200 * 1024 * 1024);
    FillChar(Address^, 200 * 1024 * 1024, 1);
  end;
end;

procedure TLongDeadline.Configure;
begin
  RetryFor := High(Int64) - 5;
end;

function TAlone.Middleware: TJobMiddlewares;
begin
  Result := [TWithoutOverlapping.Create('k')];
end;

{ records how many seconds the lock still has left }
procedure TAlone.Handle;
begin
  Mark('lock', Redis.Eval('return redis.call(''ttl'', redis.call(''keys'', ''*queue-overlap:TAlone:k'')[1])', [], []).Int);
end;

procedure TContext.Handle;
begin
  if Number = 1 then Context.Add('who', 'first') else Mark('context:' + Context.Get('who'));
end;

function TNotice.Via(Notifiable: TObject): TStringArray;
begin
  Result := ['database'];
end;

function TNotice.ToArray(Notifiable: TObject): TJson;
begin
  Result := Obj(['a', 1]);
end;

procedure TNotice.Failed(E: Exception);
begin
  Mark('notice:' + E.ClassName);
end;

procedure TNoticeSilent.Configure;
begin
  DeleteWhenMissingModels := True;
end;

procedure TTrioQueue.Handle(Event: TTrio);
begin
  Mark('trio:queue');
end;

procedure TTrioBreak.Handle(Event: TTrio);
begin
  raise EConvertError.Create('halfway');
end;

procedure TTrioAfter.Handle(Event: TTrio);
begin
  Mark('trio:after');
end;

procedure TOnPayment.Handle(Event: TPaid);
begin
  Mark('paid:' + IntToStr(Db.TransactionLevel));
end;

procedure BatchFinish(Batch: TBatch; E: Exception);
begin
  Mark('wrapUp:' + Batch.Name);
end;

procedure ChainError(E: Exception);
begin
  Mark('chain:' + E.ClassName);
end;

{ ---------- app ---------- }

procedure Prepare;
var
  Settings: TRedisConfig;
begin
  Db.ConfigureFromEnv;
  Settings := DefaultRedisConfig;
  Settings.Host := '127.0.0.1';
  Settings.Port := 6391;
  Settings.MaxConns := 40;
  Settings.Prefix := 'tr:';
  Redis.Configure(Settings);
  Settings.Port := EnvInt('TEST_CACHE', 6391);
  Redis.AddConnection('cache', Settings);
  Cache.AddStore('redis', TRedisStore.Create(Redis.Connection('cache'), 'c:'));
  Cache.SetDefault('redis');
  Config.Put('queue.default', 'database');
  Config.Put('queue.connections.database.driver', 'database');
  Config.Put('queue.connections.database.retry_after', EnvInt('TEST_RETRY', 90));
  Config.Put('queue.connections.redis.driver', 'redis');
  Config.Put('queue.connections.redis.retry_after', EnvInt('TEST_RETRY', 90));
  Bus.BatchCallback('wrapUp', BatchFinish);
  Bus.ChainCallback('chain', ChainError);
end;

procedure Tables;
var
  Table: TBlueprint;
begin
  Schema.DropIfExists('jobs');
  Schema.DropIfExists('job_batches');
  Schema.DropIfExists('failed_jobs');
  Schema.DropIfExists('marks');
  Table := Schema.Create('jobs');
  Table.Id;
  Table.Str('queue').Index;
  Table.LongText('payload');
  Table.UnsignedSmallInteger('attempts');
  Table.UnsignedInteger('reserved_at').Nullable;
  Table.UnsignedInteger('available_at');
  Table.UnsignedInteger('created_at');
  Table := Schema.Create('job_batches');
  Table.Str('id').Primary;
  Table.Str('name');
  Table.Integer('total_jobs');
  Table.Integer('pending_jobs');
  Table.Integer('failed_jobs');
  Table.LongText('failed_job_ids');
  Table.MediumText('options').Nullable;
  Table.Integer('cancelled_at').Nullable;
  Table.Integer('created_at');
  Table.Integer('finished_at').Nullable;
  Table := Schema.Create('failed_jobs');
  Table.Id;
  Table.Str('uuid').Unique;
  Table.Str('connection');
  Table.Str('queue');
  Table.LongText('payload');
  Table.LongText('exception');
  Table.Timestamp('failed_at').UseCurrent;
  Table := Schema.Create('marks');
  Table.Id;
  Table.Str('label').Index;
  Table.BigInteger('n');
  Db.Execute('DELETE FROM marks');
end;

procedure CleanUp;
begin
  Db.Execute('DELETE FROM marks');
  Db.Execute('DELETE FROM failed_jobs');
  Db.Execute('DELETE FROM job_batches');
  Queue.Connection('database').Clear;
  Redis.FlushDb;
end;

function Work(Threads: Integer = 1; Tries: Integer = 1): Integer;
var
  WorkerOptions: TWorkerOptions;
begin
  WorkerOptions := DefaultWorkerOptions;
  WorkerOptions.Connection := Conn;
  WorkerOptions.Workers := Threads;
  WorkerOptions.Run.Tries := Tries;
  WorkerOptions.StopWhenEmpty := True;
  WorkerOptions.Quiet := True;
  Result := RunWorker(WorkerOptions);
end;

procedure EnvironmentOf(Process: TProcess);
var
  I: Integer;
begin
  for I := 1 to GetEnvironmentVariableCount do
    if Copy(GetEnvironmentString(I), 1, 7) <> 'HEAPTRC' then Process.Environment.Add(GetEnvironmentString(I));
  Process.Environment.Add('HEAPTRC=disabled');
end;

function Worker(const Extra: array of string; const Retry: string = '90'): TProcess;
var
  I: Integer;
begin
  Result := TProcess.Create(nil);
  Result.Executable := SelfPath;
  Result.Parameters.Add('queue:work');
  Result.Parameters.Add(Conn);
  Result.Parameters.Add('--quiet');
  for I := 0 to High(Extra) do Result.Parameters.Add(Extra[I]);
  EnvironmentOf(Result);
  Result.Environment.Add('TEST_RETRY=' + Retry);
  Result.Options := [];
  Result.Execute;
end;

procedure WrapUp(Process: TProcess; Ms: Integer; const Name: string);
var
  Limit: QWord;
begin
  Limit := GetTickCount64 + QWord(Ms);
  while Process.Running and (GetTickCount64 < Limit) do Sleep(20);
  if Process.Running then
  begin
    Ok(False, Name + ' did not finish in time');
    Process.Terminate(9);
  end;
  Process.Free;
end;

function Wait(const Key: string; Count, Ms: Integer): Boolean;
var
  Limit: QWord;
begin
  Limit := GetTickCount64 + QWord(Ms);
  repeat
    if Account(Key) >= Count then Exit(True);
    Sleep(30);
  until GetTickCount64 > Limit;
  Result := False;
end;

{ ---------- tests ---------- }

procedure TestUnique;
var
  Tx: TTransaction;
begin
  CleanUp;
  BeginScope;
  Tx := Db.BeginTransaction;
  TOnly.Create('so').OnConnection(Conn).Dispatch;
  Tx.Rollback;
  EndScope;
  if Conn = 'database' then
  begin
    SameInt(Size, 0, Conn + ': the rollback took the unique job with it');
    Ok(TOnly.Create('so').OnConnection(Conn).Dispatch <> '', Conn + ': and its lock is not left behind');
  end;
  CleanUp;
  BeginScope;
  Tx := Db.BeginTransaction;
  TOnly.Create('so').OnConnection(Conn).Dispatch;
  Tx.Commit;
  EndScope;
  Same(TOnly.Create('so').OnConnection(Conn).Dispatch, '', Conn + ': with a commit, the lock holds');
  TOnly.Create('so').DispatchSync;
  SameInt(Account('so'), 1, Conn + ': DispatchSync runs even with an identical job in the queue');
  Same(TOnly.Create('so').OnConnection(Conn).Dispatch, '', Conn + ': and does not release the lock of the queued one');

  CleanUp;
  TOnlyShort.Create('short', 1).OnConnection(Conn).Dispatch;
  Sleep(1200);
  Ok(TOnlyShort.Create('short', 2).OnConnection(Conn).Dispatch <> '', Conn + ': an expired lock lets another one in');
  Work;
  SameInt(Account('short'), 2, Conn + ': and both run');
end;

procedure TestChain;
var
  Orphan: TOrphan;
  Job: TVanished;
begin
  CleanUp;
  Bus.Chain([TStep.Create('c', 1), Bus.Batch([]).Name('nothing'), TStep.Create('c', 2), TStep.Create('c', 3)]).OnConnection(Conn).Dispatch;
  Work;
  SameInt(Account('c'), 3, Conn + ': empty batch in the middle does not stop the chain');

  Bus.Chain([TBad.Create('r'), TStep.Create('never')]).CatchDo('chain').OnConnection(Conn).Dispatch;
  Work;
  SameInt(Account('chain:EConvertError'), 1, Conn + ': a Failed that raises does not prevent the chain CatchDo');
  SameInt(Failures, 1, Conn + ': and the failure is recorded');

  Job := TVanished.Create;
  Job.Id := 5;
  Orphan := TOrphan.Create('o');
  Orphan.Owner := Job;
  Bus.Chain([Orphan, TStep.Create('never')]).CatchDo('chain').OnConnection(Conn).Dispatch;
  Work;
  SameInt(Account('chain:EModelMissing'), 1, Conn + ': CatchDo also when the job model is gone');
  SameInt(Account('never'), 0, Conn + ': the rest does not run');
end;

procedure TestHostile;
const
  BadList: array[0..24] of string = (
    '', 'null', '[]', '{}', '"x"', '123', '{"uuid":', '{"uuid":5,"data":7}', '{"data":{"commandName":"TDoesNotExist","command":"{}"}}',
    '{"data":{"commandName":"TObject","command":"{}"}}', '{"data":{"commandName":"TStep","command":"{spoiled"}}',
    '{"data":{"commandName":"TStep","command":"not encrypted"}}', '{"data":{"commandName":"TStep","command":"[]"}}',
    '{"data":{"commandName":"TVanished","command":"{}"}}',
    '{"uuid":"a","fw":[1,2],"data":{"commandName":"TBad","command":"{}"},"backoff":[1],"maxTries":"x","timeout":{"a":1}}',
    '{"data":{"commandName":"TBad","command":"{}"},"fw":{"chain":"[{\"x\":","chainCatch":"nothing,chain,,"}}',
    '{"data":{"commandName":"TBad","command":"{}","batchId":"does not exist"}}',
    '{"data":{"commandName":"TBad","command":"{}"},"fw":{"context":"{broken"}}',
    '{"data":{"commandName":"TSeveral","command":"{\"Nums\":\"abc\"}"}}',
    '{"data":{"commandName":"TSeveral","command":"{\"Nums\":[1,\"x\",{}]}"}}',
    '{"data":{"commandName":"TSeveral","command":"{\"Moment\":\"yesterday\"}"}}',
    '{"data":{"commandName":"TSeveral","command":"{\"Owner\":{\"$class\":\"TStep\",\"$key\":\"1\"}}"}}',
    '{"data":{"commandName":"TSeveral","command":"{\"Amount\":[],\"Unsigned\":-1}"}}',
    '{"data":{"commandName":"TSeveral","command":"{\"List\":[{\"$class\":5}]}"}}',
    '{"data":{"commandName":"TSeveral","command":"{\"Float\":\"1e999\"}"}}');
var
  I: Integer;
  Connection: TQueueConnection;
begin
  CleanUp;
  Connection := Queue.Connection(Conn);
  for I := 0 to High(BadList) do Connection.Push(BadList[I], 'default', 0);
  { unreadable chain in a job that succeeds }
  Connection.Push('{"data":{"commandName":"TStep","command":"{\"Key\":\"elo\"}"},"fw":{"chain":"[{\"x\":"}}', 'default', 0);
  Connection.Push('{"data":{"commandName":"TStep","command":"{\"Key\":\"elo\"}"},"fw":{"chain":"[5]"}}', 'default', 0);
  Connection.Push('{"data":{"commandName":"TStep","command":"{\"Key\":\"elo\"}"},"fw":{"chain":"[{}]","chainConnection":"none"}}', 'default', 0);
  TStep.Create('good').OnConnection(Conn).Dispatch;
  Work(2);
  SameInt(Account('good'), 1, Conn + ': after the garbage, the good job runs');
  { in redis, an empty list and an empty object become the same text when reserved together }
  Ok(Failures >= Length(BadList) - 1, Conn + ': each corrupted payload becomes a failure: ' + IntToStr(Failures) + ' of ' + IntToStr(Length(BadList)));
  { the job did its part, but the chain cannot move on: it stays reserved and becomes a failure once the reservation expires }
  Carbon.Travel(Connection.RetryAfter + 1);
  Work(2);
  SameInt(Connection.Size, 0, Conn + ': nothing gets stuck in the queue');
  Cli.Call('queue:failed --quiet');
  Cli.Call('queue:retry all --quiet');
  Work(2);
  Carbon.Travel(Connection.RetryAfter + 1);
  Work(2);
  Carbon.SetTestNow;
  SameInt(Connection.Size, 0, Conn + ': queue:retry of corrupt content does not hang');
end;

procedure TestDelay;
var
  Step: TStep;
begin
  CleanUp;
  try
    TStep.Create('far').OnConnection(Conn).Delay(High(Int64) - 5).Dispatch;
  except
    on E: Exception do Ok(True, Conn + ': impossible delay refused: ' + E.Message);
  end;
  Work;
  SameInt(Account('far'), 0, Conn + ': huge delay does not run now');
  try
    Step := TStep.Create('neg');
    Step.DelaySeconds := -5000000000;
    Step.OnConnection(Conn).Dispatch;
  except
    on E: Exception do Ok(True, Conn + ': negative delay refused: ' + E.Message);
  end;
  TLongDeadline.Create('due').OnConnection(Conn).Dispatch;
  Work;
  SameInt(Account('due'), 1, Conn + ': huge RetryFor does not become an expired deadline');
end;

procedure PTrio;
begin
  TTrio.Create.Dispatch;
end;

procedure TestNeighbors;
var
  Job: TVanished;
begin
  CleanUp;
  Queue.SetDefault(Conn);
  TContext.Create('x', 1).Dispatch;
  TContext.Create('x', 2).Dispatch;
  Work;
  SameInt(Account('context:'), 1, Conn + ': the context of one job does not carry over to the next');
  Job := TVanished.Create;
  Job.Id := 9;
  Notify(Job, TNotice.Create);
  Notify(Job, TNoticeSilent.Create);
  Work;
  Ok((Failures = 1) and (Account('notice:EModelMissing') = 1) and (Size = 0), Conn + ': deleted recipient: fails once, or disappears with DeleteWhenMissingModels');
  Raises(PTrio, EConvertError, Conn + ': a listener exception reaches whoever fired the event');
  Work;
  Ok((Account('trio:queue') = 1) and (Account('trio:after') = 0), Conn + ': what was already queued runs; the later ones do not');
  Queue.SetDefault('database');
end;

procedure TestAlone;
var
  WorkerOptions: TWorkerOptions;
  Ticks: Int64;
begin
  CleanUp;
  WorkerOptions := DefaultWorkerOptions;
  WorkerOptions.Connection := Conn;
  WorkerOptions.StopWhenEmpty := True;
  WorkerOptions.Quiet := True;
  WorkerOptions.Run.Timeout := 3600;
  Queue.Connection(Conn).RetryAfter := 4000;
  TAlone.Create('s').OnConnection(Conn).Dispatch;
  RunWorker(WorkerOptions);
  Queue.Connection(Conn).RetryAfter := 90;
  Ticks := Db.Scalar('SELECT n FROM marks WHERE label = ?', DbParams(['lock'])).AsInt;
  Ok(Ticks > 3600, Conn + ': the TWithoutOverlapping lock outlasts the worker --timeout: ' + IntToStr(Ticks));
end;

{ clock that goes back an hour with a job reserved }
procedure TestClock;
var
  Connection: TQueueConnection;
  Job: TQueuedJob;
begin
  CleanUp;
  Connection := Queue.Connection(Conn);
  Carbon.SetTestNow(Carbon.Now);
  TStep.Create('rel').OnConnection(Conn).Dispatch;
  Job := Connection.Pop('default', 0);
  Carbon.Travel(-3600);
  Ok(Connection.Pop('default', 0) = nil, Conn + ': clock went back: the reservation still holds');
  Ok(Connection.Release(Job, Job.RawBody, 0), Conn + ': and the owner releases it');
  Work(1, 5);
  SameInt(Account('rel'), 1, Conn + ': and runs once');
  Carbon.SetTestNow;
end;

procedure TestTransaction;
begin
  CleanUp;
  TLeaveOpen.Create('x').OnConnection(Conn).Dispatch;
  TStep.Create('following').OnConnection(Conn).Dispatch;
  Work;
  SameInt(Account('inside'), 0, Conn + ': transaction forgotten by the job is rolled back');
  SameInt(Account('following'), 1, Conn + ': the next job commits');
  if Conn = 'database' then SameInt(Account('from inside'), 0, Conn + ': what it dispatched inside is dropped too');
  SameInt(Size, 0, Conn + ': and the queue empties');
end;

{ more threads than --max-jobs, queue empty at the start }
procedure TestMaximum;
var
  Process: TProcess;
  I: Integer;
begin
  CleanUp;
  Process := Worker(['--workers=4', '--max-jobs=2', '--sleep=0.1', '--no-supervisor']);
  Sleep(1500);
  Ok(Process.Running, Conn + ': --max-jobs below --workers: waits for the jobs instead of exiting with nothing done');
  for I := 1 to 6 do TStep.Create('max', I).OnConnection(Conn).Dispatch;
  WrapUp(Process, 8000, Conn + ': --max-jobs');
  SameInt(Account('max'), 2, Conn + ': and does exactly 2');
end;

{ cache redis down when the worker starts: once it is back, an old queue:restart must not stop the worker }
procedure TestCacheDown;
var
  Process, NewProcess: TProcess;
begin
  if Conn <> 'database' then Exit;
  CleanUp;
  NewProcess := nil;
  Process := TProcess.Create(nil);
  Process.Executable := SelfPath;
  Process.Parameters.AddStrings(['queue:work', Conn, '--quiet', '--no-supervisor', '--sleep=0.1']);
  EnvironmentOf(Process);
  Process.Environment.Add('TEST_CACHE=19098');
  Process.Execute;
  Sleep(1500);
  try
    NewProcess := Spawn('/usr/bin/redis-server', ['--port', '19098', '--save', '""', '--appendonly', 'no', '--daemonize', 'no', '--loglevel', 'warning']);
    WaitPort(19098);
    Capture('/usr/bin/redis-cli', ['-p', '19098', 'set', 'tr:c:fw:queue:restart', 's:old']);
    Sleep(2500);
    Ok(Process.Running, Conn + ': a cache that comes back does not stop the worker');
    TStep.Create('keep').OnConnection(Conn).Dispatch;
    Ok(Wait('keep', 1, 5000), Conn + ': and it keeps working');
  finally
    fpKill(Process.ProcessID, SIGTERM);
    WrapUp(Process, 8000, 'cache down');
    Stop(NewProcess);
  end;
end;

procedure TestDeath;
var
  Process: TProcess;
begin
  CleanUp;
  TDie.Create('handle').OnConnection(Conn).Dispatch;
  TStep.Create('after').OnConnection(Conn).Dispatch;
  Process := Worker(['--sleep=0.1', '--tries=3'], '2');
  Ok(Wait('die:handle', 2, 12000), Conn + ': killed in Handle, runs again');
  Ok(Wait('after', 1, 5000), Conn + ': and the queue moves on');
  TDie.Create('failed').OnConnection(Conn).Dispatch;
  TStep.Create('after2').OnConnection(Conn).Dispatch;
  Wait('die:failed:EConvertError', 1, 9000);
  TStep.Create('after2').OnConnection(Conn).Dispatch;
  Ok(Wait('after2', 2, 9000), Conn + ': killed in Failed, the queue moves on');
  SameInt(Failures, 1, Conn + ': with the failure already recorded');
  { memory: goes over the limit, exits and comes back }
  TGreedy.Create('greedy', 1).OnConnection(Conn).Dispatch;
  Sleep(1500);
  TGreedy.Create('greedy', 2).OnConnection(Conn).Dispatch;
  Ok(Wait('greedy', 2, 8000), Conn + ': went over the memory limit and the supervisor replaced it');
  fpKill(Process.ProcessID, SIGTERM);
  WrapUp(Process, 8000, Conn + ': SIGTERM');
  SameInt(Size, 0, Conn + ': nothing left over');
end;

{ killing the process nonstop, with chains and batches under way }
procedure TestKilling;
var
  Process: TProcess;
  I: Integer;
  List: TJson;
begin
  CleanUp;
  for I := 1 to 15 do
  begin
    Bus.Chain([TStep.Create('a', I, 10), TStep.Create('b', I, 10), TStep.Create('d', I)]).OnConnection(Conn).Dispatch;
    Bus.Batch([TStep.Create('l', I * 10, 10), TStep.Create('l', I * 10 + 1, 10)]).Name('m' + IntToStr(I)).ThenDo('wrapUp').OnConnection(Conn).Dispatch;
  end;
  for I := 1 to 12 do
  begin
    Process := Worker(['--workers=3', '--tries=50', '--no-supervisor', '--sleep=0.05'], '1');
    Sleep(150 + Random(250));
    fpKill(Process.ProcessID, SIGKILL);
    Process.WaitOnExit;
    Process.Free;
  end;
  for I := 1 to 6 do
  begin
    Process := Worker(['--workers=3', '--tries=50', '--stop-when-empty', '--sleep=0.1'], '1');
    WrapUp(Process, 30000, 'killing');
    if Size = 0 then Break;
    Sleep(1100);
  end;
  SameInt(Distinct('a') + Distinct('b') + Distinct('d'), 45, Conn + ': chains complete after 12 kill -9; repeated ' +
    IntToStr(Account('a') + Account('b') + Account('d') - 45));
  SameInt(Distinct('l'), 30, Conn + ': every job in the batches');
  List := Db.Select('SELECT pending_jobs, finished_at FROM job_batches WHERE pending_jobs > 0 OR finished_at IS NULL');
  SameInt(List.Count, 0, Conn + ': every batch finishes ' + ObjectToJson(List));
  if Conn = 'database' then
    SameInt(Db.Scalar('SELECT COUNT(*) FROM job_batches WHERE pending_jobs <> 0', nil).AsInt, 0, Conn + ': and the count ends at zero');
  SameInt(Size + Failures, 0, Conn + ': nothing left over');
end;

var
  CutCount: LongInt;

{ cuts only the connections to the database of this test, or to its redis }
procedure Cut(Index: Integer);
var
  Json: TJson;
  I, K: Integer;
begin
  if Index = 0 then
  begin
    Work(4, 50);
    Exit;
  end;
  for K := 1 to 25 do
  begin
    Sleep(35);
    if Conn = 'redis' then
      try
        InterlockedExchangeAdd(CutCount, Redis.Command(['CLIENT', 'KILL', 'TYPE', 'normal', 'SKIPME', 'yes']).Int);
      except
        on Exception do ;
      end
    else
    begin
      Json := Db.Select('SELECT id FROM information_schema.processlist WHERE db = database() AND id <> connection_id()');
      for I := 0 to Json.Count - 1 do
        try
          Db.Execute('KILL ' + Json[I].Get('id').AsString);
          InterlockedIncrement(CutCount);
        except
          on Exception do ;
        end;
    end;
  end;
end;

procedure TestCutoff;
var
  I: Integer;
begin
  CleanUp;
  Queue.Connection(Conn).RetryAfter := 1;
  for I := 1 to 60 do
  begin
    Bus.Chain([TStep.Create('a', I, 15), TStep.Create('b', I, 15), TStep.Create('d', I)]).OnConnection(Conn).Dispatch;
    Bus.Batch([TStep.Create('l', I * 10, 15), TStep.Create('l', I * 10 + 1, 15)]).Name('m' + IntToStr(I)).ThenDo('wrapUp').OnConnection(Conn).Dispatch;
  end;
  CutCount := 0;
  InThreads(2, Cut);
  Ok(CutCount > 5, Conn + ': ' + IntToStr(CutCount) + ' connections cut');
  for I := 1 to 8 do
  begin
    Work(4, 50);
    if Size = 0 then Break;
    Sleep(1100);
  end;
  Queue.Connection(Conn).RetryAfter := 90;
  SameInt(Distinct('a') + Distinct('b') + Distinct('d'), 180, Conn + ': connections cut nonstop: chains complete; repeated ' +
    IntToStr(Account('a') + Account('b') + Account('d') - 180));
  SameInt(Distinct('l'), 120, Conn + ': every job in the batches');
  SameInt(Db.Scalar('SELECT COUNT(*) FROM job_batches WHERE finished_at IS NULL', nil).AsInt, 0, Conn + ': batches finish');
  if Conn = 'database' then
    SameInt(Db.Scalar('SELECT COUNT(*) FROM job_batches WHERE pending_jobs <> 0', nil).AsInt, 0, Conn + ': count ends at zero');
  SameInt(Size + Failures, 0, Conn + ': nothing left over');
end;

type
  TPostponed = class(TManaged)
  public
    procedure Run;
  end;

procedure TPostponed.Run;
begin
  TPaid.Create.Dispatch;
end;

procedure TestEvent;
var
  Tx: TTransaction;
  NewEvent: TPostponed;
begin
  CleanUp;
  BeginScope;
  NewEvent := TPostponed.Create;
  Tx := Db.BeginTransaction;
  Event.Defer(NewEvent.Run);
  SameInt(Account('paid:1'), 0, 'Defer respects ShouldDispatchAfterCommit');
  Tx.Commit;
  SameInt(Account('paid:0'), 1, 'and the event goes out after the commit');
  Tx := Db.BeginTransaction;
  Event.Defer(NewEvent.Run);
  Tx.Rollback;
  EndScope;
  SameInt(Account('paid:0'), 1, 'on rollback, it does not go out');
end;

function Want(const Name: string): Boolean;
var
  Content: string;
begin
  Content := GetEnvironmentVariable('ONLY');
  Result := (Content = '') or (Pos(',' + Name + ',', ',' + Content + ',') > 0);
end;

procedure Silence(const Level, Msg: string);
begin
end;

procedure TestEverything;
var
  Process: TProcess;
begin
  Process := nil;
  if not WaitPort(6391, 100) then
  begin
    Process := Spawn('/usr/bin/redis-server', ['--port', '6391', '--save', '""', '--appendonly', 'no', '--daemonize', 'no', '--loglevel', 'warning']);
    WaitPort(6391);
  end;
  App.Boot;
  if GetEnvironmentVariable('VERBOSE') = '' then LogHook := Silence;
  BeginScope;
  try
    if (Copy(Db.Config.Database, 1, 12) <> 'fw_rev_queue') and (Copy(Db.Config.Database, 1, 8) <> 'fw_queue') then
      raise Exception.Create('Use DB_DATABASE=fw_rev_queue');
    Tables;
    if Want('TestEvent') then TestEvent;
    Conn := 'database';
    repeat
      if Want('TestUnique') then TestUnique;
      if Want('TestChain') then TestChain;
      if Want('TestHostile') then TestHostile;
      if Want('TestDelay') then TestDelay;
      if Want('TestClock') then TestClock;
      if Want('TestNeighbors') then TestNeighbors;
      if Want('TestAlone') then TestAlone;
      if Want('TestTransaction') then TestTransaction;
      if Want('TestMaximum') then TestMaximum;
      if Want('TestCacheDown') then TestCacheDown;
      if Want('TestDeath') then TestDeath;
      if Want('TestKilling') then TestKilling;
      if Want('TestCutoff') then TestCutoff;
      if Conn = 'redis' then Break;
      Conn := 'redis';
    until False;
  finally
    UnwindScope(nil);
    Stop(Process);
  end;
  App.Shutdown;
  Finish;
end;

begin
  RegisterJob([TStep, TBad, TOrphan, TOnly, TOnlyShort, TSeveral, TDie, TLeaveOpen, TGreedy, TLongDeadline, TAlone, TContext]);
  RegisterTypes([TVanished]);
  RegisterEvent([TPaid]);
  RegisterNotification([TNotice, TNoticeSilent]);
  RegisterListener([TOnPayment, TTrioQueue, TTrioBreak, TTrioAfter]);
  App.Booted(Prepare);
  if ParamCount > 0 then App.Run else TestEverything;
end.
