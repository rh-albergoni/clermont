{ Queues: jobs, dispatching, chains, batches and the engine that runs a job. The database and redis backends are in
  Clermont.Queue.Database and Clermont.Queue.Redis; the process that consumes the queue is in Clermont.Queue.Worker.
  Guarantee: at least once. A job only leaves the queue after it finishes; if the process dies halfway, it comes back
  after retry_after. Write jobs that can safely run again. }
unit Clermont.Queue;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils, Classes, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Container, Clermont.Serializer;

type
  EQueue = class(Exception);
  { passed to Failed when the job itself did not raise an exception }
  EMaxAttemptsExceeded = class(EQueue);
  ETimeoutExceeded = class(EQueue);
  EManuallyFailed = class(EQueue);

  { Markers: TX = class(TJob, ShouldBeUnique, ShouldBeEncrypted) }
  ShouldQueue = interface ['{6F1C2C52-7D0B-4B61-9A6D-2E5B0A6B1001}'] end;
  { listener and notification: only queued after the commit }
  ShouldQueueAfterCommit = interface ['{6F1C2C52-7D0B-4B61-9A6D-2E5B0A6B1002}'] end;
  { only one in the queue per UniqueId, until it finishes }
  ShouldBeUnique = interface ['{6F1C2C52-7D0B-4B61-9A6D-2E5B0A6B1003}'] end;
  { only one in the queue, until it starts }
  ShouldBeUniqueUntilProcessing = interface ['{6F1C2C52-7D0B-4B61-9A6D-2E5B0A6B1004}'] end;
  { the data is encrypted with APP_KEY }
  ShouldBeEncrypted = interface ['{6F1C2C52-7D0B-4B61-9A6D-2E5B0A6B1005}'] end;

  TIntegerArray = array of Integer;
  TCommitMode = (cmDefault, cmAfter, cmBefore);

  TJob = class;
  TJobClass = class of TJob;
  TQueuedJob = class;
  TBatch = class;
  TQueueConnection = class;

  { What jobs, listeners and notifications have in common: options and interaction with the queue }
  TQueueable = class(TInjectable)
  private
    FQueued: TQueuedJob;
    function Current: TQueuedJob;
  public
    { ---- options: set them in Configure ---- }
    ConnectionName, QueueName: string;
    DelaySeconds: Int64;
    { attempts; -1 = the worker's --tries (1); 0 = no limit }
    Tries: Integer;
    { exceptions before giving up, even with attempts left; 0 = no limit }
    MaxExceptions: Integer;
    { seconds; -1 = the worker's --timeout (60); 0 = no limit }
    Timeout: Integer;
    { wait before each retry: Backoff := [1, 5, 10] }
    Backoff: TIntegerArray;
    { seconds, counted from dispatch, during which it may retry. Takes the place of Tries }
    RetryFor: Int64;
    { timeout = failure, with no retry }
    FailOnTimeout: Boolean;
    { deleted model: silently discards the job instead of failing }
    DeleteWhenMissingModels: Boolean;
    { expiry of the uniqueness lock in seconds (0 = until the job finishes) and the cache that holds it ('' = default) }
    UniqueFor: Int64;
    UniqueVia: string;
    CommitMode: TCommitMode;

    procedure AfterConstruction; override;
    { default option values. Runs right after the constructor }
    procedure Configure; virtual;
    procedure CopyOptions(From: TQueueable);

    { ---- inside Handle. All of this takes effect when Handle finishes, with its transactions already closed ---- }
    { puts it back on the queue to try again }
    procedure Release(Seconds: Int64 = 0);
    { with the Backoff wait for the current attempt }
    procedure ReleaseUsingBackoff;
    { marks as failed, with no more attempts }
    procedure Fail(const Reason: string = ''); overload;
    procedure Fail(E: Exception); overload;
    { does not retry, even if Handle raises an exception }
    procedure Delete;
    function Attempts: Integer;
    { the worker was told to stop, or this job ran out of time: save your progress and exit }
    function Interrupted: Boolean;
    { listener and notification: these now refer to the job that runs them }
    procedure AttachTo(Job: TQueuedJob);
    { nil outside the queue }
    property QueuedJob: TQueuedJob read FQueued;

    { ---- tests ---- }
    procedure WithFakeQueueInteractions;
    procedure AssertReleased(Seconds: Int64 = -1);
    procedure AssertNotReleased;
    procedure AssertDeleted;
    procedure AssertNotDeleted;
    procedure AssertFailed;
    procedure AssertNotFailed;
  end;

  TJobNext = procedure(Job: TJob) of object;
  { May have published dependencies, like a controller }
  TJobMiddleware = class(TInjectable)
  public
    { call Next(Job) to continue; not calling it = the job finishes without running }
    procedure Handle(Job: TJob; Next: TJobNext); virtual; abstract;
  end;
  TJobMiddlewares = array of TJobMiddleware;

  { A job. Whatever is published is saved (see Clermont.Serializer); published dependencies are ready to use in Handle.
    A copy goes to the queue: changes made after Dispatch have no effect. }
  TJob = class(TQueueable)
  private
    FUnique, FUniqueUntil, FEncrypted: Boolean;
    FBatchCounted: Boolean;
    FFakeBatch: TBatch;
  public
    BatchId: string;
    class function HoldsData: Boolean; override;
    procedure AfterConstruction; override;
    { copies the ShouldBe* markers from another class (listener, notification) }
    procedure CopyMarks(C: TClass);

    procedure Handle; virtual; abstract;
    { called on a new object, when there are no attempts left }
    procedure Failed(E: Exception); virtual;
    function Middleware: TJobMiddlewares; virtual;
    { part of the key that makes the job unique }
    function UniqueId: string; virtual;
    { deadline for retries; 0 = use RetryFor or Tries }
    function RetryUntil: TDateTime; virtual;
    { name shown in the worker and in locks }
    function DisplayName: string; virtual;
    { False = cancels the dispatch }
    function PrepareForDispatch: Boolean; virtual;

    { ---- dispatch: TSendInvoice.Create(Invoice.Id).OnQueue('invoices').Delay(60).Dispatch ---- }
    function OnQueue(const Name: string): TJob;
    function OnConnection(const Name: string): TJob;
    function Delay(Seconds: Int64): TJob; overload;
    function Delay(const At: TDateTime): TJob; overload;
    function WithoutDelay: TJob;
    { waits for the open transaction to commit; on rollback, the job is not sent }
    function AfterCommit: TJob;
    function BeforeCommit: TJob;
    { returns the uuid; '' if not dispatched (it is unique and there is already one like it) }
    function Dispatch: string; reintroduce;
    function DispatchIf(Condition: Boolean): string;
    function DispatchUnless(Condition: Boolean): string;
    { runs now, in this thread; exceptions propagate to the caller }
    procedure DispatchSync;
    { runs in this process, in another thread, after the request (scope) ends }
    procedure DispatchAfterResponse;

    { ---- chain and batch, inside Handle ---- }
    procedure PrependToChain(Job: TJob);
    procedure AppendToChain(Job: TJob);
    { read from the database on every call; nil if the job is not in a batch }
    function Batch: TBatch;
    { fake batch, to test Handle without a queue or database }
    function WithFakeBatch: TBatch;
  end;

  { Everything about a job that goes to the queue, already as text }
  TJobEnvelope = record
    Uuid, ClassName, DisplayName, Command: string;
    Connection, Queue: string;
    Delay: Int64;
    Tries, MaxExceptions, Timeout: Integer;
    Backoff: string;
    RetryFor, RetryUntil: Int64;
    FailOnTimeout, DeleteWhenMissingModels: Boolean;
    Commit: TCommitMode;
    BatchId: string;
    BatchCounted: Boolean;
    UniqueKey, UniqueOwner, UniqueVia: string;
    UniqueFor: Int64;
    UniqueUntil: Boolean;
    { JSON list with the next envelopes }
    Chain: string;
    ChainConnection, ChainQueue: string;
    { names separated by commas }
    ChainCatch: string;
    Context: string;
    Exceptions: Integer;
  end;
  TJobEnvelopes = array of TJobEnvelope;

  TJobAction = (jaNone, jaRelease, jaDelete, jaFail);

  { A job taken from the queue }
  TQueuedJob = class(TManaged)
  private
    FAction: TJobAction;
    FReason: string;
    FBad: string;
  public
    Connection: TQueueConnection;
    { Id in the database or in redis. Reserved = what identifies this reservation }
    Queue, Id, RawBody, Reserved: string;
    Attempts: Integer;
    ReleaseDelay: Int64;
    Envelope: TJobEnvelope;
    Payload: TJson;
    { seconds the worker gives this job, 0 = no limit; -1 outside a worker }
    TimeLimit: Integer;
    { shared with the worker's monitor; nil outside it }
    State, Stop: PLongint;
    constructor Create(AConnection: TQueueConnection; const AQueue, AId, ABody: string; AAttempts: Integer);
    { only one side finishes the job: the worker that ran it or the monitor that saw it time out }
    function Claim: Boolean;
    function Uuid: string;
    { job name, for display }
    function Name: string;
    function IsReleased: Boolean;
    function IsDeleted: Boolean;
    function HasFailed: Boolean;
  end;

  TQueueMethod = procedure of object;

  { Job backend. Used by several threads at the same time }
  TQueueConnection = class
  public
    Name, DefaultQueue: string;
    { seconds until a reserved job goes back to the queue }
    RetryAfter: Int64;
    { waits for the commit by default }
    AfterCommit: Boolean;
    { removing from the queue and saving everything else fit in the same transaction }
    function Transactional: Boolean; virtual;
    { runs in the process itself; has no worker }
    function Immediate: Boolean; virtual;
    procedure Push(const Payload, AQueue: string; Delay: Int64); virtual; abstract;
    procedure Bulk(const AQueue: string; const Payloads: TStringArray; const Delays: array of Int64); virtual;
    { adds what the backend needs to the job text }
    function Prepare(const Payload: string): string; virtual;
    { reserves the next one; nil if there is none. Index = position in the priority list }
    function Pop(const AQueue: string; Index: Integer): TQueuedJob; virtual;
    { empty queue: waits for something to arrive and returns True, or False to let the worker do its --sleep }
    function WaitForJob(const Queues: TStringArray): Boolean; virtual;
    { removes a reserved job. False = the reservation expired and it now belongs to another worker }
    function Remove(J: TQueuedJob): Boolean; virtual;
    { is the reservation still valid? }
    function Owns(J: TQueuedJob): Boolean; virtual;
    function Release(J: TQueuedJob; const Payload: string; Delay: Int64): Boolean; virtual;
    { waiting + delayed + reserved }
    function Size(const AQueue: string = ''): Int64; virtual;
    function PendingSize(const AQueue: string = ''): Int64; virtual;
    function DelayedSize(const AQueue: string = ''): Int64; virtual;
    function ReservedSize(const AQueue: string = ''): Int64; virtual;
    function Clear(const AQueue: string = ''): Int64; virtual;
    { Finishes a job: all or nothing. May run Proc more than once (deadlock, lost connection); Remove ensures that only
      one counts. Without a transaction, just runs it }
    procedure Atomic(Proc: TQueueMethod); virtual;
    function QueueOr(const AQueue: string): string;
  end;
  TQueueFactory = function(const Name: string): TQueueConnection;

  TFailedJob = record
    Uuid, Connection, Queue, Payload, Error, FailedAt: string;
  end;
  TFailedJobs = array of TFailedJob;

  { Where failed jobs are stored }
  TFailedStore = class
  public
    { saving the same Uuid again replaces it }
    procedure Log(const F: TFailedJob); virtual; abstract;
    function All: TFailedJobs; virtual; abstract;
    function Find(const Uuid: string; out F: TFailedJob): Boolean; virtual; abstract;
    function Forget(const Uuid: string): Boolean; virtual; abstract;
    { Hours < 0 = all }
    function Flush(Hours: Integer = -1): Int64; virtual; abstract;
  end;

  TBatchProc = procedure(Batch: TBatch; E: Exception);
  TErrorProc = procedure(E: Exception);

  { Batch. Can be returned directly by a controller }
  TBatch = class(TManaged)
  private
    FId, FName: string;
    FTotal, FPending, FFailed: Integer;
    FCreatedAt, FCancelledAt, FFinishedAt: TDateTime;
    FFake: Boolean;
    FEnvelopes: TJobEnvelopes;
    FCount: Integer;
    procedure PushAdded;
    function GetProcessed: Integer;
    function GetProgress: Integer;
  public
    Options: TJson;
    FailedJobIds: TStringArray;
    { how many jobs Add received in a fake batch }
    AddedCount: Integer;
    constructor Load(const AId, AName: string; ATotal, APending, AFailed: Integer; const AFailedIds, AOptions: string;
      ACreatedAt, ACancelledAt, AFinishedAt: TDateTime);
    function Finished: Boolean;
    function Cancelled: Boolean;
    function HasFailures: Boolean;
    function AllowsFailures: Boolean;
    { the remaining jobs stay in the queue: use TSkipIfBatchCancelled or Batch.Cancelled in Handle }
    procedure Cancel;
    { only from inside a job of the batch itself. Items: TJob or Bus.Chain([...]) }
    procedure Add(const Jobs: array of TManaged);
    function Fresh: TBatch;
    procedure Delete;
  published
    property Id: string read FId;
    property Name: string read FName;
    property TotalJobs: Integer read FTotal;
    property PendingJobs: Integer read FPending;
    property ProcessedJobs: Integer read GetProcessed;
    property Progress: Integer read GetProgress;
    property FailedJobs: Integer read FFailed;
    property CreatedAt: TDateTime read FCreatedAt;
    property CancelledAt: TDateTime read FCancelledAt;
    property FinishedAt: TDateTime read FFinishedAt;
  end;
  TBatches = array of TBatch;

  { Where batches are stored }
  TBatchRepository = class
  public
    procedure Atomic(Proc: TQueueMethod); virtual; abstract;
    procedure Store(const Id, Name, Options: string); virtual; abstract;
    { nil if it does not exist }
    function Find(const Id: string): TBatch; virtual; abstract;
    function Latest(Count: Integer): TBatches; virtual; abstract;
    procedure IncrementTotal(const Id: string; Count: Integer); virtual; abstract;
    { inside Atomic: they lock the batch and return it already updated; nil if it does not exist }
    function JobSucceeded(const Id, Uuid: string): TBatch; virtual; abstract;
    function JobFailed(const Id, Uuid: string): TBatch; virtual; abstract;
    procedure MarkFinished(const Id: string); virtual; abstract;
    procedure Cancel(const Id: string); virtual; abstract;
    procedure Delete(const Id: string); virtual; abstract;
    { deletes those finished more than Hours ago; Unfinished and Cancelled: same, -1 = leave alone }
    function Prune(Hours, Unfinished, Cancelled: Integer): Int64; virtual; abstract;
  end;

  { Bus.Chain([A, B, C]).OnQueue('x').Dispatch }
  TPendingChain = class(TManaged)
  private
    FItems: TJobEnvelopes;
    FConnection, FQueue, FCatch: string;
    FDelay: Int64;
    FCommit: TCommitMode;
    function Build: TJobEnvelope;
  public
    { for jobs that did not choose their own }
    function OnConnection(const Name: string): TPendingChain;
    function OnQueue(const Name: string): TPendingChain;
    { of the first job }
    function Delay(Seconds: Int64): TPendingChain;
    function AfterCommit: TPendingChain;
    { `catch`: function registered with Bus.ChainCallback, called if a job in the chain fails }
    function CatchDo(const Name: string): TPendingChain; overload;
    function CatchDo(Proc: TErrorProc): TPendingChain; overload;
    { uuid of the first job }
    function Dispatch: string; reintroduce;
  end;

  { Bus.Batch([A, B, Bus.Chain([C, D])]).Name('Import').ThenDo(@Done).Dispatch
    The callbacks (then, catch, finally: reserved or unclear words) are jobs or functions registered with
    Bus.BatchCallback: they are run by whichever process finishes the batch. }
  TPendingBatch = class(TManaged)
  private
    FItems: TJobEnvelopes;
    FCount: Integer;
    FName, FConnection, FQueue: string;
    FAllowFailures: Boolean;
    FCallbacks: TJson;
    function Hook(const Kind, Name: string): TPendingBatch;
    function HookJob(const Kind: string; Job: TJob): TPendingBatch;
    function OptionsText(const Next: string): string;
  public
    function Name(const S: string): TPendingBatch;
    function OnConnection(const S: string): TPendingBatch;
    function OnQueue(const S: string): TPendingBatch;
    { without this, the first failure cancels the batch }
    function AllowFailures(Allow: Boolean = True): TPendingBatch;
    { all finished successfully }
    function ThenDo(const Callback: string): TPendingBatch; overload;
    function ThenDo(Proc: TBatchProc): TPendingBatch; overload;
    function ThenDo(Job: TJob): TPendingBatch; overload;
    { first failure }
    function CatchDo(const Callback: string): TPendingBatch; overload;
    function CatchDo(Proc: TBatchProc): TPendingBatch; overload;
    function CatchDo(Job: TJob): TPendingBatch; overload;
    { all ran, with or without failures }
    function FinallyDo(const Callback: string): TPendingBatch; overload;
    function FinallyDo(Proc: TBatchProc): TPendingBatch; overload;
    function FinallyDo(Job: TJob): TPendingBatch; overload;
    { on each finished job }
    function ProgressDo(const Callback: string): TPendingBatch; overload;
    function ProgressDo(Proc: TBatchProc): TPendingBatch; overload;
    function Dispatch: TBatch; reintroduce;
  end;

  TBus = class
  private
    FBatchProcs: array of record Name: string; Proc: TBatchProc; end;
    FErrorProcs: array of record Name: string; Proc: TErrorProc; end;
  public
    function Dispatch(Job: TJob): string; reintroduce;
    procedure DispatchSync(Job: TJob);
    procedure DispatchAfterResponse(Job: TJob);
    { items: TJob or TPendingBatch }
    function Chain(const Jobs: array of TManaged): TPendingChain;
    { items: TJob or TPendingChain }
    function Batch(const Jobs: array of TManaged): TPendingBatch;
    { many independent jobs at once, with few database round trips }
    procedure Bulk(const Jobs: array of TJob);
    { nil if it does not exist }
    function FindBatch(const Id: string): TBatch;
    { at boot, with the same name in every process }
    procedure BatchCallback(const Name: string; Proc: TBatchProc);
    procedure ChainCallback(const Name: string; Proc: TErrorProc);

    { after Queue.Fake }
    procedure AssertChained(const Classes: array of TJobClass);
    procedure AssertDispatchedWithoutChain(C: TJobClass);
    procedure AssertBatched(const Name: string; JobCount: Integer);
    procedure AssertBatchCount(Count: Integer);
    procedure AssertNothingBatched;
  end;

  TQueueEvent = (qeProcessing, qeProcessed, qeExceptionOccurred, qeReleased, qeFailed, qeTimedOut);
  { E is only set in error events }
  TQueueEventProc = procedure(Kind: TQueueEvent; Job: TQueuedJob; E: Exception);
  TJobEventProc = procedure(Job: TQueuedJob; E: Exception);
  { False = do not take jobs this round }
  TLoopingFunc = function: Boolean;
  TQueueHandler = procedure(const Data: string);

  TFakePush = record
    Cls: TClass;
    Envelope: TJobEnvelope;
  end;
  TFakeBatchInfo = record
    Name: string;
    Count: Integer;
  end;

  { Configuration (config/queue.pas or environment):
      queue.default                       QUEUE_CONNECTION (database)
      queue.connections.X.driver          database, redis, sync, deferred, null
      queue.connections.X.queue           DB_QUEUE, REDIS_QUEUE (default)
      queue.connections.X.retry_after     DB_QUEUE_RETRY_AFTER, REDIS_QUEUE_RETRY_AFTER (90)
      queue.connections.X.after_commit
      queue.connections.X.connection      redis: connection name
      queue.connections.X.block_for       redis: seconds to wait for a job
      queue.failed.driver                 QUEUE_FAILED_DRIVER (database) or null }
  TQueueManager = class
  private
    FLock: TRTLCriticalSection;
    FConnections: array of TQueueConnection;
    FReady: Boolean;
    FDefault: string;
    FFailed: TFailedStore;
    FBatches: TBatchRepository;
    FHooks: array[TQueueEvent] of array of TJobEventProc;
    FLooping: array of TLoopingFunc;
    FRoutes: array of record Cls: TClass; Connection, Queue: string; end;
    FHandlers: array of record Name: string; Proc: TQueueHandler; end;
    FFaking: Boolean;
    FFakeOnly: array of TJobClass;
    FPushed: array of TFakePush;
    FPushedCount: Integer;
    FFakeBatches: array of TFakeBatchInfo;
    procedure NeedReady;
    function GetFailed: TFailedStore;
    function GetBatches: TBatchRepository;
    function Matching(C: TJobClass): Integer;
    procedure RouteOf(C: TClass; var E: TJobEnvelope);
  public
    constructor Create;
    destructor Destroy; override;
    { reads the configuration. Automatic on first use }
    procedure Configure;
    { at boot; replaces it if it already exists. Takes ownership }
    procedure AddConnection(C: TQueueConnection);
    procedure SetDefault(const Name: string);
    function DefaultName: string;
    { '' = default }
    function Connection(const Name: string = ''): TQueueConnection;
    { takes ownership; nil = failed jobs are not stored }
    procedure SetFailedStore(S: TFailedStore);
    procedure SetBatchRepository(R: TBatchRepository);
    { nil if disabled }
    property FailedJobs: TFailedStore read GetFailed;
    property Batches: TBatchRepository read GetBatches;

    function Push(Job: TJob; const QueueName: string = ''): string;
    function Later(Seconds: Int64; Job: TJob; const QueueName: string = ''): string;
    function Size(const QueueName: string = ''): Int64;
    { Function registered at boot and called with a string: for modules that already know how to become text (Clermont.Mail).
        Queue.Handler('mail', @SendMail);  Queue.PushCall('mail', Json, 'emails') }
    procedure Handler(const Name: string; Proc: TQueueHandler);
    function PushCall(const HandlerName, Data: string; const QueueName: string = ''; Delay: Int64 = 0;
      const ConnectionName: string = ''; ATries: Integer = -1): string;
    function FindHandler(const Name: string): TQueueHandler;

    { connection and queue for a class (and its descendants) that did not choose its own. At boot }
    procedure Route(C: TJobClass; const QueueName: string; const ConnectionName: string = '');
    { callbacks. At boot; they run in the worker thread }
    procedure Before(Proc: TJobEventProc);
    procedure After(Proc: TJobEventProc);
    procedure Failing(Proc: TJobEventProc);
    procedure ExceptionOccurred(Proc: TJobEventProc);
    procedure Looping(Func: TLoopingFunc);
    procedure Fire(Kind: TQueueEvent; Job: TQueuedJob; E: Exception);
    function MayLoop: Boolean;

    { ---- tests ---- from here on nothing goes to the queue; List = only these classes }
    procedure Fake; overload;
    procedure Fake(const List: array of TJobClass); overload;
    { back to normal, forgetting what was recorded }
    procedure Restore;
    function Faking(C: TClass): Boolean;
    procedure Note(C: TClass; const E: TJobEnvelope);
    procedure NoteBatch(const Name: string; Count: Integer);
    { rebuilds the recorded jobs of this class in the current scope }
    function Pushed(C: TJobClass): TManagedList;
    procedure AssertPushed(C: TJobClass; Times: Integer = -1); overload;
    { at least one with these values: AssertPushed(TSendInvoice, ['InvoiceId', 5]) }
    procedure AssertPushed(C: TJobClass; const Values: array of TJsonValue); overload;
    procedure AssertPushedOn(const QueueName: string; C: TJobClass);
    procedure AssertNotPushed(C: TJobClass);
    procedure AssertNothingPushed;
    procedure AssertCount(Count: Integer);
  end;

const
  { values of TQueuedJob.State^ }
  JobRunning = 1;
  JobSettling = 2;

type
  { worker defaults for jobs that do not define their own }
  TRunOptions = record
    Tries, Timeout: Integer;
    Backoff: string;
  end;

var
  { HOOK (database): runs Method after this thread's transaction commits, or now if there is none.
    Set by Clermont.Queue.Database. nil = runs now }
  AfterCommitHook: procedure(Method: TQueueMethod) = nil;
  { runs Method if the open transaction is rolled back; without a transaction, never }
  AfterRollbackHook: procedure(Method: TQueueMethod) = nil;
  { Obj died before the end of the transaction: forget its methods }
  ForgetCommitHook: procedure(Obj: TObject) = nil;
  { Clermont.Events forwards these as events }
  QueueEventHook: TQueueEventProc = nil;
  { queue:monitor found a queue above --max }
  QueueBusyHook: procedure(const ConnectionName, QueueName: string; Size: Int64) = nil;

function Queue: TQueueManager;
function Bus: TBus;

{ each job unit calls this in its initialization: RegisterJob([TSendInvoice]) }
procedure RegisterJob(const List: array of TJobClass);
{ driver = value of queue.connections.X.driver }
procedure RegisterQueueDriver(const Driver: string; Factory: TQueueFactory);

{ ---- for the worker, the backends and the other modules ---- }
function MakeEnvelope(Job: TJob): TJobEnvelope;
function EnvelopeToJson(const E: TJobEnvelope): string;
function EnvelopeFromJson(J: TJson): TJobEnvelope;
{ dispatches a stored envelope (scheduler): new uuid, uniqueness lock, transaction }
function PushEnvelope(E: TJobEnvelope): string;
{ rebuilds the job with its data and dependencies }
function RestoreJob(const E: TJobEnvelope): TJob;
{ runs and finishes a reserved job. True = finished successfully or went back to the queue without error. Rethrow: sync connection }
function RunQueuedJob(J: TQueuedJob; const O: TRunOptions; Rethrow: Boolean = False): Boolean;
{ the monitor finishes a job that timed out; J was already taken with Claim }
procedure SettleTimedOut(J: TQueuedJob; const O: TRunOptions);
{ puts a failed job back on the queue, with attempts reset }
procedure RetryFailed(const F: TFailedJob);
function EffectiveTimeout(const E: TJobEnvelope; const O: TRunOptions): Integer;
{ waits for running DispatchAfterResponse jobs and stops their thread }
procedure DrainDeferred;
{ Tests (Clermont.Testing): with HoldDeferred, DispatchAfterResponse jobs are held instead of going to the thread, and
  RunHeldDeferred runs them here, after the response: in the same transaction as the test. DropHeldDeferred forgets them }
procedure HoldDeferred(Hold: Boolean);
procedure RunHeldDeferred;
procedure DropHeldDeferred;
{ unix, in seconds; respects Carbon.SetTestNow }
function QueueNow: Int64;
{ now + Seconds, without overflowing on an absurd delay }
function QueueAfter(Seconds: Int64): Int64;

implementation

uses
  Clermont.Support, Clermont.Cache, Clermont.Config, Clermont.Encryption, Clermont.Exceptions, Clermont.Log;

const
  NoRun: TRunOptions = (Tries: 1; Timeout: 0; Backoff: '');

type
  TSyncConnection = class(TQueueConnection)
  public
    function Immediate: Boolean; override;
    procedure Push(const Payload, AQueue: string; Delay: Int64); override;
  end;

  TNullConnection = class(TQueueConnection)
  public
    procedure Push(const Payload, AQueue: string; Delay: Int64); override;
  end;

  TDeferredConnection = class(TQueueConnection)
  public
    function Immediate: Boolean; override;
    procedure Push(const Payload, AQueue: string; Delay: Int64); override;
  end;

  { Queue.PushCall }
  TCallHandler = class(TJob)
  private
    FName, FData: string;
  public
    function DisplayName: string; override;
    procedure Handle; override;
  published
    property HandlerName: string read FName write FName;
    property Data: string read FData write FData;
  end;

  { a batch inside a chain }
  TChainedBatch = class(TJob)
  private
    FJobs, FOptions: TJson;
    FName: string;
    FCount: Integer;
  public
    procedure Handle; override;
  published
    property Jobs: TJson read FJobs write FJobs;
    property Options: TJson read FOptions write FOptions;
    property Name: string read FName write FName;
    property Count: Integer read FCount write FCount;
  end;

  TPipeStep = class(TManaged)
  public
    Owner: TQueuedJob;
    List: TJobMiddlewares;
    Index: Integer;
    procedure Call(Job: TJob);
  end;

  { dispatch waiting for the commit. Lives in the outermost scope: the transaction may end after the current scope }
  TCommitPush = class(TManaged)
  public
    Connection: TQueueConnection;
    Envelopes: TJobEnvelopes;
    { the jobs are already in the queue, inside the transaction: all that is left is whether it commits }
    Sent: Boolean;
    Done: Boolean;
    destructor Destroy; override;
    procedure Run;
    { rolled back: the job was not sent, so its lock must not remain }
    procedure Undo;
  end;

  { end of a job: everything that must be saved together with its removal from the queue }
  TSettlement = class(TManaged)
  public
    J: TQueuedJob;
    Failed: Boolean;
    Error: Exception;
    Owned: Boolean;
    Next: TJobEnvelope;
    HasNext, NextInside: Boolean;
    Batch: TBatch;
    { batch envelopes waiting for confirmation }
    Late: TJobEnvelopes;
    Calls: TStringArray;
    procedure FindNext;
    procedure Commit;
    procedure Batched;
    procedure Notify(const Kind: string);
    procedure SendLate;
  end;

  TDeferredItem = record
    Payload, Queue: string;
  end;
  TDeferredThread = class(TThread)
  protected
    procedure Execute; override;
  end;

  { hands over to the thread when the request scope closes }
  TDeferredHolder = class(TManaged)
  public
    Payload, Queue: string;
    destructor Destroy; override;
  end;

var
  Manager: TQueueManager;
  TheBus: TBus;
  Drivers: array of record Name: string; Factory: TQueueFactory; end;
  DeferredLock: TRTLCriticalSection;
  DeferredItems, HeldItems: array of TDeferredItem;
  Holding: Boolean = False;
  DeferredThread: TDeferredThread = nil;
  DeferredWake: PRTLEvent;
  DeferredStop: Boolean = False;

function Queue: TQueueManager;
begin
  Result := Manager;
end;

function Bus: TBus;
begin
  Result := TheBus;
end;

function QueueNow: Int64;
begin
  Result := ClockMs div 1000;
end;

function QueueAfter(Seconds: Int64): Int64;
const
  Limit = Int64(1) shl 50;
begin
  if Seconds > Limit then Seconds := Limit;
  if Seconds < -Limit then Seconds := -Limit;
  Result := QueueNow + Seconds;
end;

procedure RegisterJob(const List: array of TJobClass);
var
  I: Integer;
begin
  for I := 0 to High(List) do RegisterTypes([List[I]]);
end;

procedure RegisterQueueDriver(const Driver: string; Factory: TQueueFactory);
begin
  SetLength(Drivers, Length(Drivers) + 1);
  Drivers[High(Drivers)].Name := Driver;
  Drivers[High(Drivers)].Factory := Factory;
end;

function JoinInts(const A: TIntegerArray): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(A) do
  begin
    if I > 0 then Result := Result + ',';
    Result := Result + IntToStr(A[I]);
  end;
end;

{ the last value applies to all later attempts }
function BackoffFor(const List: string; Attempt: Integer): Int64;
var
  A: TStringArray;
begin
  Result := 0;
  A := SplitList(List);
  if A = nil then Exit;
  if Attempt < 1 then Attempt := 1;
  if Attempt > Length(A) then Attempt := Length(A);
  Result := StrToInt64Def(A[Attempt - 1], 0);
end;

{ ---------- TQueueable ---------- }

procedure TQueueable.AfterConstruction;
begin
  inherited AfterConstruction;
  Tries := -1;
  Timeout := -1;
  Configure;
end;

procedure TQueueable.Configure;
begin
end;

procedure TQueueable.CopyOptions(From: TQueueable);
begin
  ConnectionName := From.ConnectionName;
  QueueName := From.QueueName;
  DelaySeconds := From.DelaySeconds;
  Tries := From.Tries;
  MaxExceptions := From.MaxExceptions;
  Timeout := From.Timeout;
  Backoff := From.Backoff;
  RetryFor := From.RetryFor;
  FailOnTimeout := From.FailOnTimeout;
  DeleteWhenMissingModels := From.DeleteWhenMissingModels;
  UniqueFor := From.UniqueFor;
  UniqueVia := From.UniqueVia;
  CommitMode := From.CommitMode;
end;

function TQueueable.Current: TQueuedJob;
begin
  Result := FQueued;
  if Result = nil then raise EQueue.Create(ClassName + ' is not being run by a queue');
end;

procedure TQueueable.Release(Seconds: Int64);
var
  J: TQueuedJob;
begin
  J := Current;
  if Seconds < 0 then Seconds := 0;
  J.FAction := jaRelease;
  J.ReleaseDelay := Seconds;
end;

procedure TQueueable.ReleaseUsingBackoff;
begin
  Release(BackoffFor(Current.Envelope.Backoff, Attempts));
end;

procedure TQueueable.Fail(const Reason: string);
var
  J: TQueuedJob;
begin
  J := Current;
  J.FAction := jaFail;
  J.FReason := Reason;
  if Reason = '' then J.FReason := 'The job was marked as failed';
end;

procedure TQueueable.Fail(E: Exception);
begin
  Fail(E.ClassName + ': ' + E.Message);
end;

procedure TQueueable.Delete;
begin
  Current.FAction := jaDelete;
end;

function TQueueable.Attempts: Integer;
begin
  Result := 1;
  if FQueued <> nil then Result := FQueued.Attempts;
end;

function TQueueable.Interrupted: Boolean;
begin
  Result := (FQueued <> nil) and (((FQueued.Stop <> nil) and (FQueued.Stop^ <> 0)) or
    ((FQueued.State <> nil) and (FQueued.State^ <> JobRunning)));
end;

procedure TQueueable.AttachTo(Job: TQueuedJob);
begin
  FQueued := Job;
end;

procedure TQueueable.WithFakeQueueInteractions;
begin
  FQueued := TQueuedJob.Create(nil, 'default', '1', '', 1);
end;

procedure Expect(Ok: Boolean; const Msg: string);
begin
  if not Ok then raise EAssertionFailed.Create(Msg);
end;

procedure TQueueable.AssertReleased(Seconds: Int64);
begin
  Expect(Current.IsReleased, ClassName + ' was not released back to the queue');
  if Seconds >= 0 then
    Expect(Current.ReleaseDelay = Seconds, Format('%s was released back to the queue with %d seconds, not %d', [ClassName, Current.ReleaseDelay, Seconds]));
end;

procedure TQueueable.AssertNotReleased;
begin
  Expect(not Current.IsReleased, ClassName + ' was released back to the queue');
end;

procedure TQueueable.AssertDeleted;
begin
  Expect(Current.IsDeleted, ClassName + ' was not deleted');
end;

procedure TQueueable.AssertNotDeleted;
begin
  Expect(not Current.IsDeleted, ClassName + ' was deleted');
end;

procedure TQueueable.AssertFailed;
begin
  Expect(Current.HasFailed, ClassName + ' was not marked as failed');
end;

procedure TQueueable.AssertNotFailed;
begin
  Expect(not Current.HasFailed, ClassName + ' was marked as failed');
end;

{ ---------- TJob ---------- }

class function TJob.HoldsData: Boolean;
begin
  Result := True;
end;

procedure TJob.AfterConstruction;
begin
  FBatchCounted := True;
  CopyMarks(ClassType);
  inherited AfterConstruction;
end;

procedure TJob.CopyMarks(C: TClass);
begin
  FUniqueUntil := C.GetInterfaceEntry(ShouldBeUniqueUntilProcessing) <> nil;
  FUnique := FUniqueUntil or (C.GetInterfaceEntry(ShouldBeUnique) <> nil);
  FEncrypted := C.GetInterfaceEntry(ShouldBeEncrypted) <> nil;
end;

procedure TJob.Failed(E: Exception);
begin
end;

function TJob.Middleware: TJobMiddlewares;
begin
  Result := nil;
end;

function TJob.UniqueId: string;
begin
  Result := '';
end;

function TJob.RetryUntil: TDateTime;
begin
  Result := 0;
end;

function TJob.DisplayName: string;
begin
  Result := ClassName;
end;

function TJob.PrepareForDispatch: Boolean;
begin
  Result := True;
end;

function TJob.OnQueue(const Name: string): TJob;
begin
  QueueName := Name;
  Result := Self;
end;

function TJob.OnConnection(const Name: string): TJob;
begin
  ConnectionName := Name;
  Result := Self;
end;

function TJob.Delay(Seconds: Int64): TJob;
begin
  if Seconds < 0 then Seconds := 0;
  DelaySeconds := Seconds;
  Result := Self;
end;

function TJob.Delay(const At: TDateTime): TJob;
begin
  { rounds up: never before the requested time }
  Result := Delay((Carbon.FromDateTime(At).TimestampMs - ClockMs + 999) div 1000);
end;

function TJob.WithoutDelay: TJob;
begin
  DelaySeconds := 0;
  Result := Self;
end;

function TJob.AfterCommit: TJob;
begin
  CommitMode := cmAfter;
  Result := Self;
end;

function TJob.BeforeCommit: TJob;
begin
  CommitMode := cmBefore;
  Result := Self;
end;

function TJob.Dispatch: string;
begin
  Result := TheBus.Dispatch(Self);
end;

function TJob.DispatchIf(Condition: Boolean): string;
begin
  Result := '';
  if Condition then Result := Dispatch;
end;

function TJob.DispatchUnless(Condition: Boolean): string;
begin
  Result := DispatchIf(not Condition);
end;

procedure TJob.DispatchSync;
begin
  TheBus.DispatchSync(Self);
end;

procedure TJob.DispatchAfterResponse;
begin
  TheBus.DispatchAfterResponse(Self);
end;

{ adds the envelope to the start or end of the JSON list }
function ChainWith(const Chain, Item: string; AtEnd: Boolean): string;
begin
  if Chain = '' then Result := '[' + Item + ']'
  else if AtEnd then Result := Copy(Chain, 1, Length(Chain) - 1) + ',' + Item + ']'
  else Result := '[' + Item + ',' + Copy(Chain, 2, MaxInt);
end;

procedure TJob.PrependToChain(Job: TJob);
begin
  if (BatchId <> '') and FBatchCounted then raise EQueue.Create('Batch job: use Batch.Add');
  Current.Envelope.Chain := ChainWith(Current.Envelope.Chain, EnvelopeToJson(MakeEnvelope(Job)), False);
end;

procedure TJob.AppendToChain(Job: TJob);
begin
  if (BatchId <> '') and FBatchCounted then raise EQueue.Create('Batch job: use Batch.Add');
  Current.Envelope.Chain := ChainWith(Current.Envelope.Chain, EnvelopeToJson(MakeEnvelope(Job)), True);
end;

function TJob.Batch: TBatch;
begin
  Result := FFakeBatch;
  if (Result = nil) and (BatchId <> '') then Result := TheBus.FindBatch(BatchId);
end;

function TJob.WithFakeBatch: TBatch;
begin
  Result := TBatch.Load(Str.Uuid, 'fake', 1, 1, 0, '[]', '{}', Now, 0, 0);
  Result.FFake := True;
  BatchId := Result.Id;
  FFakeBatch := Result;
end;

{ ---------- envelope ---------- }

function MakeEnvelope(Job: TJob): TJobEnvelope;
var
  Limit: TDateTime;
begin
  if LookupType(Job.ClassName) <> Job.ClassType then
    raise EQueue.CreateFmt('%s is not registered: call RegisterJob([%0:s]) in the initialization section of the unit', [Job.ClassName]);
  Result := Default(TJobEnvelope);
  Result.ClassName := Job.ClassName;
  Result.DisplayName := Job.DisplayName;
  Result.Command := SerializeObject(Job);
  if Job.FEncrypted then Result.Command := Crypt.Encrypt(Result.Command);
  Result.Connection := Job.ConnectionName;
  Result.Queue := Job.QueueName;
  Result.Delay := Job.DelaySeconds;
  Result.Tries := Job.Tries;
  Result.MaxExceptions := Job.MaxExceptions;
  Result.Timeout := Job.Timeout;
  Result.Backoff := JoinInts(Job.Backoff);
  Result.RetryFor := Job.RetryFor;
  Limit := Job.RetryUntil;
  if Limit <> 0 then Result.RetryUntil := Carbon.FromDateTime(Limit).Timestamp;
  Result.FailOnTimeout := Job.FailOnTimeout;
  Result.DeleteWhenMissingModels := Job.DeleteWhenMissingModels;
  Result.Commit := Job.CommitMode;
  Result.BatchId := Job.BatchId;
  Result.BatchCounted := Job.FBatchCounted;
  if Job.FUnique then
  begin
    Result.UniqueKey := 'clermont_unique_job:' + Result.DisplayName + ':' + Job.UniqueId;
    Result.UniqueVia := Job.UniqueVia;
    Result.UniqueFor := Job.UniqueFor;
    Result.UniqueUntil := Job.FUniqueUntil;
  end;
  Queue.RouteOf(Job.ClassType, Result);
end;

{ the job contents; internal data goes in "fw". Command and Chain are strings: the redis Lua rewrites
  numbers and empty lists, but does not touch what is inside a string }
function EnvelopeToJson(const E: TJobEnvelope): string;
var
  W: TJsonWriter;

  procedure Text(const Key, Value: string);
  begin
    if Value = '' then Exit;
    W.Add(',"' + Key + '":');
    W.Text(Value);
  end;

  procedure IntOrNull(const Key: string; Value: Int64; Present: Boolean);
  begin
    W.Add(',"' + Key + '":');
    if Present then W.Int(Value) else W.Null;
  end;

  procedure Bool(const Key: string; Value: Boolean);
  begin
    W.Add(',"' + Key + '":' + BoolToStr(Value, 'true', 'false'));
  end;

begin
  W.Len := 0;
  W.Buf := '';
  SetLength(W.Buf, 1024 + Length(E.Command) + Length(E.Chain));
  W.Add('{"uuid":');
  W.Text(E.Uuid);
  W.Add(',"displayName":');
  W.Text(E.DisplayName);
  W.Add(',"job":"Clermont.Queue@call"');
  IntOrNull('maxTries', E.Tries, E.Tries >= 0);
  IntOrNull('maxExceptions', E.MaxExceptions, E.MaxExceptions > 0);
  Bool('failOnTimeout', E.FailOnTimeout);
  W.Add(',"backoff":');
  if E.Backoff = '' then W.Null else W.Text(E.Backoff);
  IntOrNull('timeout', E.Timeout, E.Timeout >= 0);
  IntOrNull('retryUntil', E.RetryUntil, E.RetryUntil > 0);
  Bool('deleteWhenMissingModels', E.DeleteWhenMissingModels);
  W.Add(',"data":{"commandName":');
  W.Text(E.ClassName);
  W.Add(',"command":');
  W.Text(E.Command);
  Text('batchId', E.BatchId);
  W.Add('},"createdAt":');
  W.Int(QueueNow);
  IntOrNull('delay', E.Delay, E.Delay > 0);
  W.Add(',"fw":{"v":1');
  if not E.BatchCounted then Bool('callback', True);
  Text('connection', E.Connection);
  Text('queue', E.Queue);
  if E.RetryFor > 0 then IntOrNull('retryFor', E.RetryFor, True);
  if E.Commit <> cmDefault then IntOrNull('commit', Ord(E.Commit), True);
  Text('uniqueKey', E.UniqueKey);
  Text('uniqueOwner', E.UniqueOwner);
  Text('uniqueVia', E.UniqueVia);
  if E.UniqueFor > 0 then IntOrNull('uniqueFor', E.UniqueFor, True);
  if E.UniqueUntil then Bool('uniqueUntil', True);
  Text('chain', E.Chain);
  Text('chainConnection', E.ChainConnection);
  Text('chainQueue', E.ChainQueue);
  Text('chainCatch', E.ChainCatch);
  Text('context', E.Context);
  if E.Exceptions > 0 then IntOrNull('exceptions', E.Exceptions, True);
  W.Add('}}');
  Result := W.Done;
end;

function EnvelopeFromJson(J: TJson): TJobEnvelope;

  function Text(From: TJson; const Key: string): string;
  var
    V: TJson;
  begin
    Result := '';
    if From = nil then Exit;
    V := From.Find(Key);
    if (V <> nil) and (V.Kind = jkString) then Result := V.AsString;
  end;

  function Int(From: TJson; const Key: string; Default: Int64): Int64;
  var
    V: TJson;
  begin
    Result := Default;
    if From = nil then Exit;
    V := From.Find(Key);
    if (V <> nil) and (V.Kind = jkNumber) and not V.TryInt(Result) then Result := Default;
  end;

  function Bool(From: TJson; const Key: string): Boolean;
  var
    V: TJson;
  begin
    Result := False;
    if From = nil then Exit;
    V := From.Find(Key);
    Result := (V <> nil) and (V.Kind = jkBool) and V.AsBool;
  end;

var
  Data, Fw: TJson;
begin
  Result := Default(TJobEnvelope);
  Data := J.Find('data');
  Fw := J.Find('fw');
  Result.Uuid := Text(J, 'uuid');
  Result.DisplayName := Text(J, 'displayName');
  Result.ClassName := Text(Data, 'commandName');
  Result.Command := Text(Data, 'command');
  Result.BatchId := Text(Data, 'batchId');
  Result.Tries := Int(J, 'maxTries', -1);
  Result.MaxExceptions := Int(J, 'maxExceptions', 0);
  Result.FailOnTimeout := Bool(J, 'failOnTimeout');
  Result.Backoff := Text(J, 'backoff');
  Result.Timeout := Int(J, 'timeout', -1);
  Result.RetryUntil := Int(J, 'retryUntil', 0);
  Result.DeleteWhenMissingModels := Bool(J, 'deleteWhenMissingModels');
  Result.Delay := Int(J, 'delay', 0);
  Result.BatchCounted := not Bool(Fw, 'callback');
  Result.Connection := Text(Fw, 'connection');
  Result.Queue := Text(Fw, 'queue');
  Result.RetryFor := Int(Fw, 'retryFor', 0);
  Result.Commit := TCommitMode(Int(Fw, 'commit', 0) and 3);
  Result.UniqueKey := Text(Fw, 'uniqueKey');
  Result.UniqueOwner := Text(Fw, 'uniqueOwner');
  Result.UniqueVia := Text(Fw, 'uniqueVia');
  Result.UniqueFor := Int(Fw, 'uniqueFor', 0);
  Result.UniqueUntil := Bool(Fw, 'uniqueUntil');
  Result.Chain := Text(Fw, 'chain');
  Result.ChainConnection := Text(Fw, 'chainConnection');
  Result.ChainQueue := Text(Fw, 'chainQueue');
  Result.ChainCatch := Text(Fw, 'chainCatch');
  Result.Context := Text(Fw, 'context');
  Result.Exceptions := Int(Fw, 'exceptions', 0);
end;

{ sets the batch on the envelope and on all those that follow it in the chain }
procedure AssignBatch(var E: TJobEnvelope; const BatchId: string);
var
  C: TJson;
  Item: TJobEnvelope;
  S: string;
begin
  E.BatchId := BatchId;
  if E.Chain = '' then Exit;
  S := '';
  C := ParseJson(E.Chain).First;
  while C <> nil do
  begin
    Item := EnvelopeFromJson(C);
    AssignBatch(Item, BatchId);
    if S <> '' then S := S + ',';
    S := S + EnvelopeToJson(Item);
    C := C.Next;
  end;
  E.Chain := '[' + S + ']';
end;

{ ---------- uniqueness ---------- }

function UniqueStore(const E: TJobEnvelope): TCacheStore;
begin
  if E.UniqueVia = '' then Result := Cache.Driver else Result := Cache.Store(E.UniqueVia).Driver;
end;

function TakeUnique(var E: TJobEnvelope): Boolean;
begin
  { uniqueness does not apply to batch jobs }
  if (E.UniqueKey = '') or (E.BatchId <> '') then Exit(True);
  { in this process's memory, the worker could not release the lock: the second dispatch would never get in again }
  if (UniqueStore(E) is TArrayStore) and not Queue.Connection(E.Connection).Immediate then
    raise EQueue.CreateFmt('%s is unique, and the worker cannot see the "array" cache. Use CACHE_STORE=file, database or redis, or UniqueVia',
      [E.DisplayName]);
  E.UniqueOwner := Str.Random(24);
  Result := UniqueStore(E).Acquire(E.UniqueKey, E.UniqueOwner, E.UniqueFor);
end;

procedure DropUnique(const E: TJobEnvelope);
begin
  if E.UniqueOwner = '' then Exit;
  try
    UniqueStore(E).Release(E.UniqueKey, E.UniqueOwner);
  except
    on X: Exception do Report(X);
  end;
end;

{ ---------- dispatch ---------- }

function RootScope: TScope;
begin
  Result := Scope;
  while Result.Parent <> nil do Result := Result.Parent;
end;

procedure TCommitPush.Undo;
var
  I: Integer;
begin
  if Done then Exit;
  Done := True;
  for I := 0 to High(Envelopes) do DropUnique(Envelopes[I]);
  Envelopes := nil;
end;

destructor TCommitPush.Destroy;
begin
  if not Done then
  begin
    if ForgetCommitHook <> nil then ForgetCommitHook(Self);
    Undo;
  end;
  inherited Destroy;
end;

procedure PushNow(C: TQueueConnection; const List: TJobEnvelopes); forward;

procedure TCommitPush.Run;
var
  List: TJobEnvelopes;
begin
  if Done then Exit;
  Done := True;
  List := Envelopes;
  Envelopes := nil;
  if not Sent then PushNow(Connection, List);
end;

{ same connection and same queue }
procedure PushNow(C: TQueueConnection; const List: TJobEnvelopes);
var
  Payloads: TStringArray;
  Delays: array of Int64;
  I: Integer;
begin
  try
    if Length(List) = 1 then
    begin
      C.Push(C.Prepare(EnvelopeToJson(List[0])), List[0].Queue, List[0].Delay);
      Exit;
    end;
    Payloads := nil;
    Delays := nil;
    SetLength(Payloads, Length(List));
    SetLength(Delays, Length(List));
    for I := 0 to High(List) do
    begin
      Payloads[I] := C.Prepare(EnvelopeToJson(List[I]));
      Delays[I] := List[I].Delay;
    end;
    C.Bulk(List[0].Queue, Payloads, Delays);
  except
    for I := 0 to High(List) do DropUnique(List[I]);
    raise;
  end;
end;

{ fills in connection, queue, uuid and deadline at dispatch time }
function Resolve(var E: TJobEnvelope): TQueueConnection;
var
  S: string;
begin
  Result := Queue.Connection(E.Connection);
  E.Connection := Result.Name;
  E.Queue := Result.QueueOr(E.Queue);
  E.Uuid := Str.Uuid;
  if (E.RetryUntil = 0) and (E.RetryFor > 0) then E.RetryUntil := QueueAfter(E.RetryFor);
  if (E.Context = '') and (CurrentScope <> nil) then
  begin
    S := Context.Dehydrate;
    if S <> '[]' then E.Context := S;
  end;
end;

procedure Send(C: TQueueConnection; const List: TJobEnvelopes; Mode: TCommitMode);
var
  P: TCommitPush;
  Previous: TScope;
  I: Integer;
  Sent, Locked: Boolean;
begin
  Sent := (Mode = cmBefore) or ((Mode = cmDefault) and not C.AfterCommit) or (AfterCommitHook = nil);
  if Sent then
  begin
    PushNow(C, List);
    { queue in the app's database: a rollback takes the job with it, and the uniqueness lock (kept in the cache) must go too }
    if not C.Transactional or (AfterCommitHook = nil) then Exit;
    Locked := False;
    for I := 0 to High(List) do Locked := Locked or (List[I].UniqueOwner <> '');
    if not Locked then Exit;
  end;
  Previous := SwitchScope(RootScope);
  try
    P := TCommitPush.Create;
  finally
    SwitchScope(Previous);
  end;
  P.Connection := C;
  P.Envelopes := List;
  P.Sent := Sent;
  if AfterRollbackHook <> nil then AfterRollbackHook(@P.Undo);
  AfterCommitHook(@P.Run);
end;

function PushEnvelope(E: TJobEnvelope): string;
var
  C: TQueueConnection;
  List: TJobEnvelopes;
begin
  C := Resolve(E);
  if Queue.Faking(LookupType(E.ClassName)) then
  begin
    Queue.Note(LookupType(E.ClassName), E);
    Exit(E.Uuid);
  end;
  if not TakeUnique(E) then Exit('');
  List := nil;
  SetLength(List, 1);
  List[0] := E;
  Send(C, List, E.Commit);
  Result := E.Uuid;
end;

function TBus.Dispatch(Job: TJob): string;
begin
  if not Job.PrepareForDispatch then Exit('');
  Result := PushEnvelope(MakeEnvelope(Job));
end;

procedure TBus.DispatchSync(Job: TJob);
var
  E: TJobEnvelope;
begin
  Job.ConnectionName := 'sync';
  Job.CommitMode := cmBefore;
  if not Job.PrepareForDispatch then Exit;
  E := MakeEnvelope(Job);
  { the uniqueness lock belongs to the queue: here it always runs }
  E.UniqueKey := '';
  PushEnvelope(E);
end;

procedure TBus.DispatchAfterResponse(Job: TJob);
begin
  Job.ConnectionName := 'deferred';
  Job.CommitMode := cmBefore;
  Dispatch(Job);
end;

procedure TBus.Bulk(const Jobs: array of TJob);
var
  I, K, G: Integer;
  E: TJobEnvelope;
  C: TQueueConnection;
  Groups: array of record C: TQueueConnection; List: TJobEnvelopes; Count: Integer; Mode: TCommitMode; end;
begin
  Groups := nil;
  for I := 0 to High(Jobs) do
  begin
    if not Jobs[I].PrepareForDispatch then Continue;
    E := MakeEnvelope(Jobs[I]);
    C := Resolve(E);
    if Queue.Faking(Jobs[I].ClassType) then
    begin
      Queue.Note(Jobs[I].ClassType, E);
      Continue;
    end;
    if not TakeUnique(E) then Continue;
    G := -1;
    for K := 0 to High(Groups) do
      if (Groups[K].C = C) and (Groups[K].List[0].Queue = E.Queue) and (Groups[K].Mode = E.Commit) then G := K;
    if G < 0 then
    begin
      SetLength(Groups, Length(Groups) + 1);
      G := High(Groups);
      Groups[G].C := C;
      Groups[G].Mode := E.Commit;
    end;
    if Groups[G].Count = Length(Groups[G].List) then SetLength(Groups[G].List, Groups[G].Count * 2 + 16);
    Groups[G].List[Groups[G].Count] := E;
    Inc(Groups[G].Count);
  end;
  for G := 0 to High(Groups) do
  begin
    SetLength(Groups[G].List, Groups[G].Count);
    Send(Groups[G].C, Groups[G].List, Groups[G].Mode);
  end;
end;

{ ---------- chain ---------- }

procedure PushItem(var List: TJobEnvelopes; const E: TJobEnvelope);
begin
  SetLength(List, Length(List) + 1);
  List[High(List)] := E;
end;

function EnvelopeList(const List: TJobEnvelopes; First: Integer): string;
var
  I: Integer;
begin
  if First > High(List) then Exit('');
  Result := '[';
  for I := First to High(List) do
  begin
    if I > First then Result := Result + ',';
    Result := Result + EnvelopeToJson(List[I]);
  end;
  Result := Result + ']';
end;

function TBus.Chain(const Jobs: array of TManaged): TPendingChain;
var
  I: Integer;
  B: TPendingBatch;
  J: TChainedBatch;
begin
  if Length(Jobs) = 0 then raise EQueue.Create('Chain without jobs');
  Result := TPendingChain.Create;
  for I := 0 to High(Jobs) do
    if Jobs[I] is TJob then PushItem(Result.FItems, MakeEnvelope(TJob(Jobs[I])))
    else if Jobs[I] is TPendingBatch then
    begin
      B := TPendingBatch(Jobs[I]);
      J := TChainedBatch.Create;
      J.FName := B.FName;
      J.FCount := B.FCount;
      if B.FItems = nil then J.FJobs := TJson.New(jkArray) else J.FJobs := ParseJson(EnvelopeList(B.FItems, 0));
      J.FOptions := ParseJson(B.OptionsText(''));
      J.QueueName := B.FQueue;
      J.ConnectionName := B.FConnection;
      PushItem(Result.FItems, MakeEnvelope(J));
    end
    else raise EQueue.Create('Bus.Chain accepts jobs and batches (Bus.Batch)');
end;

function TPendingChain.OnConnection(const Name: string): TPendingChain;
begin
  FConnection := Name;
  Result := Self;
end;

function TPendingChain.OnQueue(const Name: string): TPendingChain;
begin
  FQueue := Name;
  Result := Self;
end;

function TPendingChain.Delay(Seconds: Int64): TPendingChain;
begin
  FDelay := Seconds;
  Result := Self;
end;

function TPendingChain.AfterCommit: TPendingChain;
begin
  FCommit := cmAfter;
  Result := Self;
end;

procedure AddName(var List: string; const Name: string);
begin
  if List <> '' then List := List + ',';
  List := List + Name;
end;

function TPendingChain.CatchDo(const Name: string): TPendingChain;
var
  I: Integer;
begin
  for I := 0 to High(TheBus.FErrorProcs) do
    if TheBus.FErrorProcs[I].Name = Name then
    begin
      AddName(FCatch, Name);
      Exit(Self);
    end;
  raise EQueue.CreateFmt('Function "%s" is not registered: use Bus.ChainCallback at boot', [Name]);
end;

function TPendingChain.CatchDo(Proc: TErrorProc): TPendingChain;
var
  I: Integer;
begin
  for I := 0 to High(TheBus.FErrorProcs) do
    if TheBus.FErrorProcs[I].Proc = Proc then Exit(CatchDo(TheBus.FErrorProcs[I].Name));
  raise EQueue.Create('Function is not registered: use Bus.ChainCallback at boot');
end;

function TPendingChain.Build: TJobEnvelope;
begin
  Result := FItems[0];
  Result.Chain := EnvelopeList(FItems, 1);
  Result.ChainConnection := FConnection;
  Result.ChainQueue := FQueue;
  Result.ChainCatch := FCatch;
  if Result.Connection = '' then Result.Connection := FConnection;
  if Result.Queue = '' then Result.Queue := FQueue;
  if FDelay > 0 then Result.Delay := FDelay;
  if FCommit <> cmDefault then Result.Commit := FCommit;
end;

function TPendingChain.Dispatch: string;
begin
  Result := PushEnvelope(Build);
end;

{ ---------- batch ---------- }

function TBus.Batch(const Jobs: array of TManaged): TPendingBatch;
var
  I: Integer;
begin
  Result := TPendingBatch.Create;
  Result.FCallbacks := TJson.New(jkObject);
  for I := 0 to High(Jobs) do
    if Jobs[I] is TJob then
    begin
      PushItem(Result.FItems, MakeEnvelope(TJob(Jobs[I])));
      Inc(Result.FCount);
    end
    else if Jobs[I] is TPendingChain then
    begin
      PushItem(Result.FItems, TPendingChain(Jobs[I]).Build);
      Inc(Result.FCount, Length(TPendingChain(Jobs[I]).FItems));
    end
    else raise EQueue.Create('Bus.Batch accepts jobs and chains (Bus.Chain)');
end;

function TBus.FindBatch(const Id: string): TBatch;
begin
  Result := Queue.Batches.Find(Id);
end;

procedure TBus.BatchCallback(const Name: string; Proc: TBatchProc);
var
  I: Integer;
begin
  for I := 0 to High(FBatchProcs) do
    if FBatchProcs[I].Name = Name then raise EQueue.Create('Duplicate batch function: ' + Name);
  SetLength(FBatchProcs, Length(FBatchProcs) + 1);
  FBatchProcs[High(FBatchProcs)].Name := Name;
  FBatchProcs[High(FBatchProcs)].Proc := Proc;
end;

procedure TBus.ChainCallback(const Name: string; Proc: TErrorProc);
var
  I: Integer;
begin
  if Pos(',', Name) > 0 then raise EQueue.Create('Name contains a comma: ' + Name);
  for I := 0 to High(FErrorProcs) do
    if FErrorProcs[I].Name = Name then raise EQueue.Create('Duplicate chain function: ' + Name);
  SetLength(FErrorProcs, Length(FErrorProcs) + 1);
  FErrorProcs[High(FErrorProcs)].Name := Name;
  FErrorProcs[High(FErrorProcs)].Proc := Proc;
end;

function BatchProcName(Proc: TBatchProc): string;
var
  I: Integer;
begin
  for I := 0 to High(TheBus.FBatchProcs) do
    if TheBus.FBatchProcs[I].Proc = Proc then Exit(TheBus.FBatchProcs[I].Name);
  raise EQueue.Create('Function is not registered: use Bus.BatchCallback at boot');
end;

procedure AddCallback(List: TJson; const Kind, Key, Value: string);
var
  L: TJson;
begin
  L := List.Find(Kind);
  if L = nil then
  begin
    L := TJson.New(jkArray);
    List.Add(Kind, L);
  end;
  L.Add('', Obj([Key, Value]));
end;

function TPendingBatch.Hook(const Kind, Name: string): TPendingBatch;
var
  I: Integer;
begin
  for I := 0 to High(TheBus.FBatchProcs) do
    if TheBus.FBatchProcs[I].Name = Name then
    begin
      AddCallback(FCallbacks, Kind, 'call', Name);
      Exit(Self);
    end;
  raise EQueue.CreateFmt('Function "%s" is not registered: use Bus.BatchCallback at boot', [Name]);
end;

function TPendingBatch.HookJob(const Kind: string; Job: TJob): TPendingBatch;
begin
  Job.FBatchCounted := False;
  AddCallback(FCallbacks, Kind, 'job', EnvelopeToJson(MakeEnvelope(Job)));
  Result := Self;
end;

function TPendingBatch.Name(const S: string): TPendingBatch;
begin
  FName := S;
  Result := Self;
end;

function TPendingBatch.OnConnection(const S: string): TPendingBatch;
begin
  FConnection := S;
  Result := Self;
end;

function TPendingBatch.OnQueue(const S: string): TPendingBatch;
begin
  FQueue := S;
  Result := Self;
end;

function TPendingBatch.AllowFailures(Allow: Boolean): TPendingBatch;
begin
  FAllowFailures := Allow;
  Result := Self;
end;

function TPendingBatch.ThenDo(const Callback: string): TPendingBatch;
begin
  Result := Hook('then', Callback);
end;

function TPendingBatch.ThenDo(Proc: TBatchProc): TPendingBatch;
begin
  Result := Hook('then', BatchProcName(Proc));
end;

function TPendingBatch.ThenDo(Job: TJob): TPendingBatch;
begin
  Result := HookJob('then', Job);
end;

function TPendingBatch.CatchDo(const Callback: string): TPendingBatch;
begin
  Result := Hook('catch', Callback);
end;

function TPendingBatch.CatchDo(Proc: TBatchProc): TPendingBatch;
begin
  Result := Hook('catch', BatchProcName(Proc));
end;

function TPendingBatch.CatchDo(Job: TJob): TPendingBatch;
begin
  Result := HookJob('catch', Job);
end;

function TPendingBatch.FinallyDo(const Callback: string): TPendingBatch;
begin
  Result := Hook('finally', Callback);
end;

function TPendingBatch.FinallyDo(Proc: TBatchProc): TPendingBatch;
begin
  Result := Hook('finally', BatchProcName(Proc));
end;

function TPendingBatch.FinallyDo(Job: TJob): TPendingBatch;
begin
  Result := HookJob('finally', Job);
end;

function TPendingBatch.ProgressDo(const Callback: string): TPendingBatch;
begin
  Result := Hook('progress', Callback);
end;

function TPendingBatch.ProgressDo(Proc: TBatchProc): TPendingBatch;
begin
  Result := Hook('progress', BatchProcName(Proc));
end;

function TPendingBatch.OptionsText(const Next: string): string;
var
  O: TJson;
begin
  O := Obj(['connection', FConnection, 'queue', FQueue, 'allowFailures', FAllowFailures]);
  O.Add('callbacks', FCallbacks.Clone);
  if Next <> '' then O.Add('next', TJson.New(jkString, Next));
  Result := ObjectToJson(O);
end;

{ saves the batch and puts the jobs on the queue }
function StoreBatch(const Name, Options: string; const Items: TJobEnvelopes; Count: Integer): TBatch;
var
  Id: string;
begin
  Id := Str.OrderedUuid;
  Queue.Batches.Store(Id, Name, Options);
  Result := Queue.Batches.Find(Id);
  Result.FEnvelopes := Items;
  Result.FCount := Count;
  try
    Result.PushAdded;
  except
    { with no jobs in the queue, it would never finish. If even this fails, the first error is the one that counts }
    try
      Queue.Batches.Delete(Id);
    except
      on E: Exception do Report(E);
    end;
    raise;
  end;
  Result := Result.Fresh;
end;

function TPendingBatch.Dispatch: TBatch;
var
  I: Integer;
begin
  if Queue.FFaking then
  begin
    Queue.NoteBatch(FName, FCount);
    Result := TBatch.Load(Str.OrderedUuid, FName, FCount, FCount, 0, '[]', '{}', Now, 0, 0);
    Result.FFake := True;
    for I := 0 to High(FItems) do Queue.Note(LookupType(FItems[I].ClassName), FItems[I]);
    Exit;
  end;
  Result := StoreBatch(FName, OptionsText(''), FItems, FCount);
end;

constructor TBatch.Load(const AId, AName: string; ATotal, APending, AFailed: Integer; const AFailedIds, AOptions: string;
  ACreatedAt, ACancelledAt, AFinishedAt: TDateTime);
var
  C: TJson;
begin
  FId := AId;
  FName := AName;
  FTotal := ATotal;
  FPending := APending;
  FFailed := AFailed;
  FCreatedAt := ACreatedAt;
  FCancelledAt := ACancelledAt;
  FFinishedAt := AFinishedAt;
  C := ParseJson(AFailedIds).First;
  while C <> nil do
  begin
    SetLength(FailedJobIds, Length(FailedJobIds) + 1);
    FailedJobIds[High(FailedJobIds)] := C.AsString;
    C := C.Next;
  end;
  { a batch saved by another program may have options in a different format: show the batch, without the callbacks }
  if (AOptions <> '') and (AOptions[1] = '{') then Options := ParseJson(AOptions) else Options := TJson.New(jkObject);
end;

function TBatch.GetProcessed: Integer;
begin
  Result := FTotal - FPending;
end;

function TBatch.GetProgress: Integer;
begin
  Result := 0;
  if FTotal > 0 then Result := Round((FTotal - FPending) / FTotal * 100);
end;

function TBatch.Finished: Boolean;
begin
  Result := FFinishedAt <> 0;
end;

function TBatch.Cancelled: Boolean;
begin
  Result := FCancelledAt <> 0;
end;

function TBatch.HasFailures: Boolean;
begin
  Result := FFailed > 0;
end;

function OptionText(Options: TJson; const Key: string): string;
var
  J: TJson;
begin
  J := Options.Find(Key);
  if (J = nil) or (J.Kind <> jkString) then Result := '' else Result := J.AsString;
end;

function TBatch.AllowsFailures: Boolean;
var
  J: TJson;
begin
  J := Options.Find('allowFailures');
  Result := (J <> nil) and J.AsBool;
end;

procedure TBatch.Cancel;
begin
  if not FFake then Queue.Batches.Cancel(FId);
  FCancelledAt := Now;
end;

procedure TBatch.Add(const Jobs: array of TManaged);
var
  P: TPendingBatch;
begin
  P := TheBus.Batch(Jobs);
  if FFake then
  begin
    Inc(AddedCount, P.FCount);
    Exit;
  end;
  FEnvelopes := P.FItems;
  FCount := P.FCount;
  PushAdded;
  Inc(FTotal, P.FCount);
  Inc(FPending, P.FCount);
end;

type
  { batch total and queued jobs: together when the queue is in the same database }
  TBatchPush = class(TManaged)
  public
    Batch: TBatch;
    Count: Integer;
    Connection: TQueueConnection;
    List: TJobEnvelopes;
    procedure Run;
  end;

procedure TBatchPush.Run;
begin
  Queue.Batches.IncrementTotal(Batch.Id, Count);
  if Connection.Transactional then PushNow(Connection, List);
end;

procedure TBatch.PushAdded;
var
  B: TBatchPush;
  I: Integer;
  E: TJobEnvelope;
  C, Q: string;
begin
  if Length(FEnvelopes) = 0 then
  begin
    if FTotal = 0 then Queue.Batches.MarkFinished(FId);
    Exit;
  end;
  C := OptionText(Options, 'connection');
  Q := OptionText(Options, 'queue');
  B := TBatchPush.Create;
  B.Batch := Self;
  B.Count := FCount;
  SetLength(B.List, Length(FEnvelopes));
  for I := 0 to High(FEnvelopes) do
  begin
    E := FEnvelopes[I];
    { connection and queue are the batch's }
    E.Connection := C;
    if Q <> '' then E.Queue := Q;
    if I > 0 then
      if Q = '' then E.Queue := B.List[0].Queue;
    if E.Chain <> '' then
    begin
      E.ChainConnection := C;
      if Q <> '' then E.ChainQueue := Q;
    end;
    AssignBatch(E, FId);
    B.Connection := Resolve(E);
    B.List[I] := E;
  end;
  FEnvelopes := nil;
  Queue.Batches.Atomic(@B.Run);
  { outside the database: only after the batch is visible to the workers }
  if not B.Connection.Transactional then Send(B.Connection, B.List, cmAfter);
end;

function TBatch.Fresh: TBatch;
begin
  if FFake then Exit(Self);
  Result := Queue.Batches.Find(FId);
end;

procedure TBatch.Delete;
begin
  if not FFake then Queue.Batches.Delete(FId);
end;

procedure TChainedBatch.Handle;
var
  Items: TJobEnvelopes;
  C, O: TJson;
  Next, Rest: string;
  E: TJobEnvelope;
begin
  Items := nil;
  C := Jobs.First;
  while C <> nil do
  begin
    PushItem(Items, EnvelopeFromJson(C));
    C := C.Next;
  end;
  O := Options.Clone;
  { without its own connection or queue, it stays where the chain is }
  if OptionText(O, 'connection') = '' then O.Put('connection', Current.Connection.Name);
  if OptionText(O, 'queue') = '' then O.Put('queue', Current.Queue);
  Rest := Current.Envelope.Chain;
  { an empty batch has no job to finish it: the chain continues right here }
  if (Rest <> '') and (Items <> nil) then
  begin
    { the rest of the chain now belongs to the batch: it continues when the batch finishes }
    C := ParseJson(Rest);
    E := EnvelopeFromJson(C.First);
    C.Remove('0');
    if C.Count > 0 then E.Chain := ObjectToJson(C);
    E.ChainConnection := Current.Envelope.ChainConnection;
    E.ChainQueue := Current.Envelope.ChainQueue;
    E.ChainCatch := Current.Envelope.ChainCatch;
    if E.Connection = '' then E.Connection := E.ChainConnection;
    if E.Queue = '' then E.Queue := E.ChainQueue;
    Next := EnvelopeToJson(E);
    O.Add('next', TJson.New(jkString, Next));
  end;
  StoreBatch(FName, ObjectToJson(O), Items, FCount);
  if Items <> nil then Current.Envelope.Chain := '';
end;

{ ---------- reserved job ---------- }

constructor TQueuedJob.Create(AConnection: TQueueConnection; const AQueue, AId, ABody: string; AAttempts: Integer);
begin
  Connection := AConnection;
  Queue := AQueue;
  Id := AId;
  RawBody := ABody;
  Attempts := AAttempts;
  TimeLimit := -1;
  { WithFakeQueueInteractions }
  if (ABody = '') and (AConnection = nil) then Exit;
  { corrupted contents must not crash the worker or come back forever: they become a failed job }
  try
    Payload := ParseJson(ABody);
    if Payload.Kind <> jkObject then raise EQueue.Create('the contents are not an object');
    Envelope := EnvelopeFromJson(Payload);
    if Envelope.ClassName = '' then FBad := 'Job without a class (data.commandName)';
    if (Envelope.Command = '') and (FBad = '') then FBad := 'Job without data (data.command)';
  except
    on E: Exception do FBad := 'Job unreadable: ' + E.Message;
  end;
  if Envelope.Uuid = '' then Envelope.Uuid := Str.Uuid;
  if Envelope.DisplayName = '' then Envelope.DisplayName := Envelope.ClassName;
end;

function TQueuedJob.Claim: Boolean;
begin
  Result := (State = nil) or (InterlockedCompareExchange(State^, JobSettling, JobRunning) = JobRunning);
end;

function TQueuedJob.Uuid: string;
begin
  Result := Envelope.Uuid;
end;

function TQueuedJob.Name: string;
begin
  Result := Envelope.DisplayName;
  if Result = '' then Result := '(unreadable)';
end;

function TQueuedJob.IsReleased: Boolean;
begin
  Result := FAction = jaRelease;
end;

function TQueuedJob.IsDeleted: Boolean;
begin
  Result := FAction = jaDelete;
end;

function TQueuedJob.HasFailed: Boolean;
begin
  Result := FAction = jaFail;
end;

{ ---------- running ---------- }

function RestoreJob(const E: TJobEnvelope): TJob;
var
  C: TClass;
  Data: string;
begin
  C := FindType(E.ClassName);
  if not C.InheritsFrom(TJob) then raise EQueue.Create(E.ClassName + ' is not a job');
  Result := TJobClass(C).Create;
  Data := E.Command;
  if (Data <> '') and (Data[1] <> '{') then Data := Crypt.Decrypt(Data);
  RestoreObject(Result, Data);
  Result.BatchId := E.BatchId;
  Result.FBatchCounted := E.BatchCounted;
  Container.Inject(Result);
end;

procedure TPipeStep.Call(Job: TJob);
var
  Next: TPipeStep;
begin
  if Index <= High(List) then
  begin
    Next := TPipeStep.Create;
    Next.Owner := Owner;
    Next.List := List;
    Next.Index := Index + 1;
    Container.Inject(List[Index]);
    List[Index].Handle(Job, @Next.Call);
    Exit;
  end;
  { unique until it starts: from here on another one like it can enter the queue }
  if Owner.Envelope.UniqueUntil then DropUnique(Owner.Envelope);
  Job.Handle;
end;

procedure Execute(J: TQueuedJob);
var
  Job: TJob;
  Step: TPipeStep;
  Bag: TManaged;
begin
  Bag := BeginLifetime;
  try
    if J.Envelope.Context <> '' then Context.Hydrate(J.Envelope.Context);
    Job := RestoreJob(J.Envelope);
    Job.FQueued := J;
    Step := TPipeStep.Create;
    Step.Owner := J;
    Step.List := Job.Middleware;
    Step.Call(Job);
  finally
    EndLifetime(Bag);
  end;
end;

{ ---------- finishing ---------- }

procedure TSettlement.FindNext;
var
  C: TJson;
begin
  if J.Envelope.Chain = '' then Exit;
  C := ParseJson(J.Envelope.Chain);
  if C.First = nil then Exit;
  Next := EnvelopeFromJson(C.First);
  C.Remove('0');
  if C.Count > 0 then Next.Chain := ObjectToJson(C);
  Next.ChainConnection := J.Envelope.ChainConnection;
  Next.ChainQueue := J.Envelope.ChainQueue;
  Next.ChainCatch := J.Envelope.ChainCatch;
  if Next.Context = '' then Next.Context := J.Envelope.Context;
  if Next.Connection = '' then
  begin
    Next.Connection := Next.ChainConnection;
    if Next.Connection = '' then Next.Connection := J.Connection.Name;
  end;
  if Next.Queue = '' then
  begin
    Next.Queue := Next.ChainQueue;
    if (Next.Queue = '') and (Next.Connection = J.Connection.Name) then Next.Queue := J.Queue;
  end;
  Resolve(Next);
  HasNext := TakeUnique(Next);
  NextInside := J.Connection.Transactional and (Next.Connection = J.Connection.Name);
end;

procedure TSettlement.Notify(const Kind: string);
var
  L, C, Item: TJson;
  E: TJobEnvelope;
begin
  L := Batch.Options.Find('callbacks');
  if L <> nil then L := L.Find(Kind);
  if L = nil then Exit;
  C := L.First;
  while C <> nil do
  begin
    Item := C.Find('call');
    if Item <> nil then
    begin
      SetLength(Calls, Length(Calls) + 1);
      Calls[High(Calls)] := Item.AsString;
    end
    else
    begin
      E := EnvelopeFromJson(ParseJson(C.Find('job').AsString));
      E.BatchId := Batch.Id;
      E.BatchCounted := False;
      if E.Connection = '' then E.Connection := OptionText(Batch.Options, 'connection');
      if E.Queue = '' then E.Queue := OptionText(Batch.Options, 'queue');
      PushItem(Late, E);
    end;
    C := C.Next;
  end;
end;

{ batch counts and who needs to be notified }
procedure TSettlement.Batched;
var
  Following: string;
begin
  Late := nil;
  Calls := nil;
  Batch := nil;
  if (J.Envelope.BatchId = '') or not J.Envelope.BatchCounted then Exit;
  if Failed then Batch := Queue.Batches.JobFailed(J.Envelope.BatchId, J.Uuid)
  else Batch := Queue.Batches.JobSucceeded(J.Envelope.BatchId, J.Uuid);
  if Batch = nil then Exit;
  if Failed then
  begin
    if (Batch.FFailed = 1) and not Batch.AllowsFailures then
    begin
      Queue.Batches.Cancel(Batch.Id);
      Batch.FCancelledAt := Now;
    end;
    if Batch.AllowsFailures then Notify('progress');
    if Batch.FFailed = 1 then Notify('catch');
  end
  else
  begin
    Notify('progress');
    if Batch.FPending = 0 then
    begin
      Queue.Batches.MarkFinished(Batch.Id);
      Batch.FFinishedAt := Now;
      Notify('then');
    end;
  end;
  { all ran at least once }
  if Batch.FPending - Batch.FFailed = 0 then
  begin
    if Batch.FFinishedAt = 0 then
    begin
      Queue.Batches.MarkFinished(Batch.Id);
      Batch.FFinishedAt := Now;
    end;
    Notify('finally');
    Following := OptionText(Batch.Options, 'next');
    if (Following <> '') and not Batch.Cancelled then PushItem(Late, EnvelopeFromJson(ParseJson(Following)));
  end;
end;

{ on the database queue it runs entirely in one transaction; may be repeated on deadlock }
procedure TSettlement.Commit;
var
  F: TFailedJob;
  Store: TFailedStore;
begin
  Owned := J.Connection.Remove(J);
  if not Owned then Exit;
  if Failed then
  begin
    Store := Queue.FailedJobs;
    if Store <> nil then
    begin
      F.Uuid := J.Uuid;
      F.Connection := J.Connection.Name;
      F.Queue := J.Queue;
      F.Payload := J.RawBody;
      F.Error := Error.ClassName + ': ' + Error.Message;
      F.FailedAt := '';
      Store.Log(F);
    end;
  end
  else if HasNext and NextInside then
  begin
    { no PushNow: it would release the uniqueness lock on a deadlock that will be retried }
    J.Connection.Push(J.Connection.Prepare(EnvelopeToJson(Next)), Next.Queue, Next.Delay);
  end;
  Batched;
end;

{ the batch's callback jobs and the rest of the chain that contained it }
procedure TSettlement.SendLate;
var
  I: Integer;
begin
  for I := 0 to High(Late) do
    try
      PushEnvelope(Late[I]);
    except
      on E: Exception do Report(E);
    end;
  Late := nil;
end;

procedure RunBatchCalls(S: TSettlement);
var
  I, K: Integer;
begin
  for I := 0 to High(S.Calls) do
    for K := 0 to High(TheBus.FBatchProcs) do
      if TheBus.FBatchProcs[K].Name = S.Calls[I] then
        try
          TheBus.FBatchProcs[K].Proc(S.Batch, S.Error);
        except
          on E: Exception do Report(E);
        end;
end;

procedure SettleSuccess(J: TQueuedJob; GoOn: Boolean);
var
  S: TSettlement;
  List: TJobEnvelopes;
begin
  { the reservation expired: another worker has the job, and that worker continues the chain and counts it in the batch }
  if not J.Connection.Transactional and not J.Connection.Owns(J) then Exit;
  S := TSettlement.Create;
  S.J := J;
  if GoOn then S.FindNext;
  List := nil;
  if S.HasNext and not S.NextInside then
  begin
    { order matters: if the process dies here, the next one may run twice, but is never lost }
    PushItem(List, S.Next);
    PushNow(Queue.Connection(S.Next.Connection), List);
  end;
  try
    if J.Connection.Transactional then J.Connection.Atomic(@S.Commit)
    else
    begin
      if J.Envelope.BatchId <> '' then Queue.Batches.Atomic(@S.Batched);
      S.Owned := J.Connection.Remove(J);
    end;
  except
    { the job will run again and must be able to put the next one on the queue }
    if S.HasNext and S.NextInside then DropUnique(S.Next);
    raise;
  end;
  if not S.Owned and J.Connection.Transactional then
  begin
    if S.HasNext and S.NextInside then DropUnique(S.Next);
    Exit;
  end;
  if not J.Envelope.UniqueUntil then DropUnique(J.Envelope);
  S.SendLate;
  RunBatchCalls(S);
end;

{ Chain: the chain's CatchDo callbacks; otherwise, the job's Failed. One that breaks must not stop the other }
procedure CallFailed(J: TQueuedJob; E: Exception; Chain: Boolean);
var
  Outer: TScope;
  Job: TJob;
  Bag: TManaged;
  A: TStringArray;
  I, K: Integer;
begin
  if Chain and (J.Envelope.ChainCatch = '') then Exit;
  if not Chain and (J.FBad <> '') then Exit;
  Outer := CurrentScope;
  BeginScope;
  try
    try
      Bag := BeginLifetime;
      try
        if not Chain then
        begin
          Job := RestoreJob(J.Envelope);
          Job.FQueued := J;
          Job.Failed(E);
          Exit;
        end;
        A := SplitList(J.Envelope.ChainCatch);
        for I := 0 to High(A) do
          for K := 0 to High(TheBus.FErrorProcs) do
            if TheBus.FErrorProcs[K].Name = A[I] then
              try
                TheBus.FErrorProcs[K].Proc(E);
              except
                on X: Exception do Report(X);
              end;
      finally
        EndLifetime(Bag);
      end;
    except
      { not even Failed may prevent finishing. Deleted model: there is nothing to notify }
      on X: EModelMissing do ;
      on X: Exception do Report(X);
    end;
  finally
    try
      UnwindScope(Outer);
    except
      on X: Exception do Report(X);
    end;
  end;
end;

procedure FailJob(J: TQueuedJob; E: Exception);
var
  S: TSettlement;
  F: TFailedJob;
begin
  J.FAction := jaFail;
  S := TSettlement.Create;
  S.J := J;
  S.Failed := True;
  S.Error := E;
  if J.Connection.Transactional then J.Connection.Atomic(@S.Commit)
  else
  begin
    { records it before removing from the queue: if it crashes halfway, it repeats but does not vanish }
    if not J.Connection.Immediate and (Queue.FailedJobs <> nil) then
    begin
      F.Uuid := J.Uuid;
      F.Connection := J.Connection.Name;
      F.Queue := J.Queue;
      F.Payload := J.RawBody;
      F.Error := E.ClassName + ': ' + E.Message;
      F.FailedAt := '';
      Queue.FailedJobs.Log(F);
    end;
    S.Owned := J.Connection.Remove(J);
    if S.Owned and (J.Envelope.BatchId <> '') then Queue.Batches.Atomic(@S.Batched);
    if not S.Owned and (Queue.FailedJobs <> nil) then Queue.FailedJobs.Forget(J.Uuid);
  end;
  { the reservation expired and another worker has the job: that worker decides }
  if not S.Owned then Exit;
  if not J.Envelope.UniqueUntil then DropUnique(J.Envelope);
  S.SendLate;
  RunBatchCalls(S);
  CallFailed(J, E, False);
  CallFailed(J, E, True);
  Queue.Fire(qeFailed, J, E);
end;

{ counts the exception in the job itself and releases it }
procedure ReleaseJob(J: TQueuedJob; Delay: Int64; Counted: Boolean);
var
  Body: string;
begin
  Body := J.RawBody;
  if Counted and (J.Payload <> nil) and (J.Payload.Find('fw') <> nil) then
  begin
    J.Payload.Find('fw').Put('exceptions', J.Envelope.Exceptions);
    Body := ObjectToJson(J.Payload);
  end;
  if J.Connection.Release(J, Body, Delay) then Queue.Fire(qeReleased, J, nil);
end;

function MaxTries(J: TQueuedJob; const O: TRunOptions): Integer;
begin
  Result := J.Envelope.Tries;
  if Result < 0 then Result := O.Tries;
end;

{ can it still retry after this failure? Counts the exception }
function MustFail(J: TQueuedJob; E: Exception; const O: TRunOptions): Boolean;
var
  Max: Integer;
begin
  if (J.FBad <> '') or J.Connection.Immediate or (E is EModelMissing) then Exit(True);
  Inc(J.Envelope.Exceptions);
  if (J.Envelope.MaxExceptions > 0) and (J.Envelope.Exceptions >= J.Envelope.MaxExceptions) then Exit(True);
  if J.Envelope.RetryUntil > 0 then Exit(J.Envelope.RetryUntil <= QueueNow);
  Max := MaxTries(J, O);
  Result := (Max > 0) and (J.Attempts >= Max);
end;

function RetryDelay(J: TQueuedJob; const O: TRunOptions): Int64;
begin
  if J.Envelope.Backoff <> '' then Result := BackoffFor(J.Envelope.Backoff, J.Attempts)
  else Result := BackoffFor(O.Backoff, J.Attempts);
end;

function EffectiveTimeout(const E: TJobEnvelope; const O: TRunOptions): Integer;
begin
  Result := E.Timeout;
  if Result < 0 then Result := O.Timeout;
end;

function AlreadyExceeded(J: TQueuedJob; const O: TRunOptions): Boolean;
var
  Max: Integer;
begin
  if J.Connection.Immediate then Exit(False);
  if J.Envelope.RetryUntil > 0 then Exit(QueueNow > J.Envelope.RetryUntil);
  Max := MaxTries(J, O);
  Result := (Max > 0) and (J.Attempts > Max);
end;

{ exception while finishing: the job stays reserved and comes back on its own after retry_after }
procedure Settle(J: TQueuedJob; E: Exception; const O: TRunOptions);
var
  Manual: EManuallyFailed;
begin
  try
    if E = nil then
      case J.FAction of
        jaRelease: if J.Connection.Immediate then SettleSuccess(J, False) else ReleaseJob(J, J.ReleaseDelay, False);
        jaFail:
          begin
            Manual := EManuallyFailed.Create(J.FReason);
            try
              FailJob(J, Manual);
            finally
              Manual.Free;
            end;
          end;
      else
        SettleSuccess(J, True);
      end
    else if (E is EModelMissing) and J.Envelope.DeleteWhenMissingModels then SettleSuccess(J, False)
    else if J.FAction = jaDelete then SettleSuccess(J, False)
    else if (J.FAction = jaFail) or MustFail(J, E, O) then FailJob(J, E)
    else if J.FAction = jaRelease then ReleaseJob(J, J.ReleaseDelay, True)
    else ReleaseJob(J, RetryDelay(J, O), True);
  except
    on X: Exception do Report(X);
  end;
end;

function RunQueuedJob(J: TQueuedJob; const O: TRunOptions; Rethrow: Boolean): Boolean;
var
  Outer: TScope;
begin
  Result := False;
  Outer := CurrentScope;
  try
    if J.FBad <> '' then raise EQueue.Create(J.FBad);
    Queue.Fire(qeProcessing, J, nil);
    if AlreadyExceeded(J, O) then
    begin
      J.FAction := jaFail;
      raise EMaxAttemptsExceeded.CreateFmt('%s was attempted too many times or passed its deadline', [J.Name]);
    end;
    BeginScope;
    Execute(J);
    { rolls back a transaction left open and frees the job's objects before touching the queue }
    UnwindScope(Outer);
  except
    on E: Exception do
    begin
      try
        UnwindScope(Outer);
      except
        on X: Exception do Report(X);
      end;
      if not J.Claim then Exit;
      if not ((E is EModelMissing) and J.Envelope.DeleteWhenMissingModels) then
      begin
        Queue.Fire(qeExceptionOccurred, J, E);
        if not Rethrow then Report(E);
      end;
      Settle(J, E, O);
      if Rethrow then raise;
      Exit;
    end;
  end;
  { it timed out while finishing: the monitor has already decided }
  if not J.Claim then Exit;
  Result := J.FAction <> jaFail;
  Settle(J, nil, O);
  if J.FAction in [jaNone, jaDelete] then Queue.Fire(qeProcessed, J, nil);
end;

procedure SettleTimedOut(J: TQueuedJob; const O: TRunOptions);
var
  E: ETimeoutExceeded;
begin
  E := ETimeoutExceeded.CreateFmt('%s exceeded the time limit of %d s', [J.Name, EffectiveTimeout(J.Envelope, O)]);
  try
    Report(E);
    Queue.Fire(qeTimedOut, J, E);
    try
      if J.Envelope.FailOnTimeout or MustFail(J, E, O) then FailJob(J, E)
      else ReleaseJob(J, RetryDelay(J, O), True);
    except
      on X: Exception do Report(X);
    end;
  finally
    E.Free;
  end;
end;

procedure RetryFailed(const F: TFailedJob);
var
  P: TJson;
  E: TJobEnvelope;
  C: TQueueConnection;
  Fw: TJson;
  U: TDateTime;
begin
  P := ParseJson(F.Payload);
  E := EnvelopeFromJson(P);
  C := Queue.Connection(F.Connection);
  if P.Find('attempts') <> nil then P.Put('attempts', 0);
  Fw := P.Find('fw');
  if Fw <> nil then Fw.Remove('exceptions');
  if E.RetryUntil > 0 then
  begin
    { new deadline; the old one has passed }
    if E.RetryFor > 0 then P.Put('retryUntil', QueueAfter(E.RetryFor))
    else
    begin
      U := RestoreJob(E).RetryUntil;
      if U = 0 then P.Put('retryUntil', TObject(nil)) else P.Put('retryUntil', Carbon.FromDateTime(U).Timestamp);
    end;
  end;
  C.Push(ObjectToJson(P), F.Queue, 0);
end;

{ ---------- simple backends ---------- }

function TQueueConnection.Transactional: Boolean;
begin
  Result := False;
end;

function TQueueConnection.Immediate: Boolean;
begin
  Result := False;
end;

procedure TQueueConnection.Bulk(const AQueue: string; const Payloads: TStringArray; const Delays: array of Int64);
var
  I: Integer;
begin
  for I := 0 to High(Payloads) do Push(Payloads[I], AQueue, Delays[I]);
end;

function TQueueConnection.Prepare(const Payload: string): string;
begin
  Result := Payload;
end;

function TQueueConnection.Pop(const AQueue: string; Index: Integer): TQueuedJob;
begin
  Result := nil;
end;

function TQueueConnection.WaitForJob(const Queues: TStringArray): Boolean;
begin
  Result := False;
end;

function TQueueConnection.Remove(J: TQueuedJob): Boolean;
begin
  Result := True;
end;

function TQueueConnection.Owns(J: TQueuedJob): Boolean;
begin
  Result := True;
end;

function TQueueConnection.Release(J: TQueuedJob; const Payload: string; Delay: Int64): Boolean;
begin
  Result := False;
end;

function TQueueConnection.Size(const AQueue: string): Int64;
begin
  Result := 0;
end;

function TQueueConnection.PendingSize(const AQueue: string): Int64;
begin
  Result := 0;
end;

function TQueueConnection.DelayedSize(const AQueue: string): Int64;
begin
  Result := 0;
end;

function TQueueConnection.ReservedSize(const AQueue: string): Int64;
begin
  Result := 0;
end;

function TQueueConnection.Clear(const AQueue: string): Int64;
begin
  Result := 0;
end;

procedure TQueueConnection.Atomic(Proc: TQueueMethod);
begin
  Proc();
end;

function TQueueConnection.QueueOr(const AQueue: string): string;
begin
  Result := AQueue;
  if Result = '' then Result := DefaultQueue;
  if Result = '' then Result := 'default';
end;

function TSyncConnection.Immediate: Boolean;
begin
  Result := True;
end;

procedure TSyncConnection.Push(const Payload, AQueue: string; Delay: Int64);
var
  Outer: TScope;
begin
  Outer := CurrentScope;
  BeginScope;
  try
    RunQueuedJob(TQueuedJob.Create(Self, AQueue, '', Payload, 1), NoRun, True);
  finally
    UnwindScope(Outer);
  end;
end;

procedure TNullConnection.Push(const Payload, AQueue: string; Delay: Int64);
begin
end;

function TDeferredConnection.Immediate: Boolean;
begin
  Result := True;
end;

procedure TDeferredConnection.Push(const Payload, AQueue: string; Delay: Int64);
var
  H: TDeferredHolder;
  Previous: TScope;
begin
  if Holding then
  begin
    EnterCriticalSection(DeferredLock);
    SetLength(HeldItems, Length(HeldItems) + 1);
    HeldItems[High(HeldItems)].Payload := Payload;
    HeldItems[High(HeldItems)].Queue := AQueue;
    LeaveCriticalSection(DeferredLock);
    Exit;
  end;
  Previous := SwitchScope(RootScope);
  try
    H := TDeferredHolder.Create;
  finally
    SwitchScope(Previous);
  end;
  H.Queue := AQueue;
  H.Payload := Payload;
end;

procedure HoldDeferred(Hold: Boolean);
begin
  Holding := Hold;
end;

procedure DropHeldDeferred;
begin
  EnterCriticalSection(DeferredLock);
  HeldItems := nil;
  LeaveCriticalSection(DeferredLock);
end;

procedure RunHeldDeferred;
var
  List: array of TDeferredItem;
  Outer: TScope;
  I: Integer;
begin
  { a job may defer another }
  while HeldItems <> nil do
  begin
    EnterCriticalSection(DeferredLock);
    List := HeldItems;
    HeldItems := nil;
    LeaveCriticalSection(DeferredLock);
    for I := 0 to High(List) do
    begin
      Outer := CurrentScope;
      BeginScope;
      try
        RunQueuedJob(TQueuedJob.Create(Manager.Connection('deferred'), List[I].Queue, '', List[I].Payload, 1), NoRun);
      finally
        UnwindScope(Outer);
      end;
    end;
  end;
end;

destructor TDeferredHolder.Destroy;
begin
  if Payload <> '' then
  begin
    EnterCriticalSection(DeferredLock);
    SetLength(DeferredItems, Length(DeferredItems) + 1);
    DeferredItems[High(DeferredItems)].Payload := Payload;
    DeferredItems[High(DeferredItems)].Queue := Queue;
    if DeferredThread = nil then
    begin
      DeferredStop := False;
      DeferredThread := TDeferredThread.Create(False);
    end;
    LeaveCriticalSection(DeferredLock);
    RTLEventSetEvent(DeferredWake);
  end;
  inherited Destroy;
end;

procedure TDeferredThread.Execute;
var
  List: array of TDeferredItem;
  I: Integer;
  Stop: Boolean;
begin
  repeat
    EnterCriticalSection(DeferredLock);
    List := DeferredItems;
    DeferredItems := nil;
    Stop := DeferredStop;
    LeaveCriticalSection(DeferredLock);
    for I := 0 to High(List) do
      try
        BeginScope;
        try
          RunQueuedJob(TQueuedJob.Create(Manager.Connection('deferred'), List[I].Queue, '', List[I].Payload, 1), NoRun);
        finally
          UnwindScope(nil);
        end;
      except
        on E: Exception do Report(E);
      end;
    if List = nil then
    begin
      if Stop then Break;
      RTLEventWaitFor(DeferredWake, 1000);
    end;
  until False;
  ReleaseThreadScope;
end;

procedure DrainDeferred;
var
  T: TDeferredThread;
begin
  { the app may shut down after this unit, if the program crashed }
  if Manager = nil then Exit;
  EnterCriticalSection(DeferredLock);
  T := DeferredThread;
  DeferredStop := True;
  LeaveCriticalSection(DeferredLock);
  if T = nil then Exit;
  RTLEventSetEvent(DeferredWake);
  T.WaitFor;
  EnterCriticalSection(DeferredLock);
  DeferredThread := nil;
  LeaveCriticalSection(DeferredLock);
  T.Free;
end;

{ ---------- TQueueManager ---------- }

constructor TQueueManager.Create;
begin
  InitCriticalSection(FLock);
end;

destructor TQueueManager.Destroy;
var
  C: TQueueConnection;
begin
  for C in FConnections do C.Free;
  FFailed.Free;
  FBatches.Free;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TQueueManager.NeedReady;
begin
  if FReady then Exit;
  EnterCriticalSection(FLock);
  try
    if not FReady then Configure;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TQueueManager.Configure;
var
  Names: TStringArray;
  I, K: Integer;
  Name, Driver: string;

  function Exists(const S: string): Boolean;
  var
    N: Integer;
  begin
    for N := 0 to High(FConnections) do
      if FConnections[N].Name = S then Exit(True);
    Result := False;
  end;

  procedure Make(const AName, ADriver: string);
  var
    N: Integer;
    C: TQueueConnection;
    P: string;
  begin
    if Exists(AName) then Exit;
    C := nil;
    if ADriver = 'sync' then C := TSyncConnection.Create
    else if ADriver = 'null' then C := TNullConnection.Create
    else if ADriver = 'deferred' then C := TDeferredConnection.Create
    else
      for N := High(Drivers) downto 0 do
        if Drivers[N].Name = ADriver then
        begin
          C := Drivers[N].Factory(AName);
          Break;
        end;
    if C = nil then
      raise EQueue.CreateFmt('Queue connection "%s": unknown driver "%s". Add Clermont.Queue.Database or Clermont.Queue.Redis to the app''s uses', [AName, ADriver]);
    P := 'queue.connections.' + AName + '.';
    C.Name := AName;
    if C.DefaultQueue = '' then C.DefaultQueue := Config(P + 'queue', 'default');
    if Config.Has(P + 'retry_after') then C.RetryAfter := ConfigInt(P + 'retry_after');
    if C.RetryAfter <= 0 then C.RetryAfter := 90;
    C.AfterCommit := ConfigBool(P + 'after_commit');
    AddConnection(C);
  end;

begin
  if FReady then Exit;
  Names := Config.Keys('queue.connections.');
  for I := 0 to High(Names) do
  begin
    Name := Copy(Names[I], Length('queue.connections.') + 1, MaxInt);
    K := Pos('.', Name);
    if (K = 0) or (Copy(Name, K + 1, MaxInt) <> 'driver') then Continue;
    Driver := Config(Names[I]);
    Make(Copy(Name, 1, K - 1), Driver);
  end;
  Make('sync', 'sync');
  Make('null', 'null');
  Make('deferred', 'deferred');
  for I := 0 to High(Drivers) do Make(Drivers[I].Name, Drivers[I].Name);
  if FDefault = '' then FDefault := Config('queue.default', Env('QUEUE_CONNECTION', 'database'));
  if not Exists(FDefault) then
    raise EQueue.CreateFmt('Default queue connection "%s" does not exist (QUEUE_CONNECTION). Add Clermont.Queue.Database or Clermont.Queue.Redis to the app''s uses', [FDefault]);
  if Config('queue.failed.driver', Env('QUEUE_FAILED_DRIVER', 'database')) = 'null' then FreeAndNil(FFailed);
  WriteBarrier;
  FReady := True;
end;

procedure TQueueManager.AddConnection(C: TQueueConnection);
var
  I: Integer;
begin
  if C.RetryAfter <= 0 then C.RetryAfter := 90;
  for I := 0 to High(FConnections) do
    if FConnections[I].Name = C.Name then
    begin
      FConnections[I].Free;
      FConnections[I] := C;
      Exit;
    end;
  SetLength(FConnections, Length(FConnections) + 1);
  FConnections[High(FConnections)] := C;
end;

procedure TQueueManager.SetDefault(const Name: string);
begin
  FDefault := Name;
end;

function TQueueManager.DefaultName: string;
begin
  NeedReady;
  Result := FDefault;
end;

function TQueueManager.Connection(const Name: string): TQueueConnection;
var
  I: Integer;
  S: string;
begin
  NeedReady;
  S := Name;
  if S = '' then S := FDefault;
  for I := 0 to High(FConnections) do
    if FConnections[I].Name = S then Exit(FConnections[I]);
  raise EQueue.CreateFmt('Queue connection "%s" is not configured', [S]);
end;

procedure TQueueManager.SetFailedStore(S: TFailedStore);
begin
  FFailed.Free;
  FFailed := S;
end;

procedure TQueueManager.SetBatchRepository(R: TBatchRepository);
begin
  FBatches.Free;
  FBatches := R;
end;

function TQueueManager.GetFailed: TFailedStore;
begin
  NeedReady;
  Result := FFailed;
end;

function TQueueManager.GetBatches: TBatchRepository;
begin
  NeedReady;
  Result := FBatches;
  if Result = nil then raise EQueue.Create('Batches are stored in the database: add Clermont.Queue.Database to the app''s uses');
end;

function TQueueManager.Push(Job: TJob; const QueueName: string): string;
begin
  if QueueName <> '' then Job.QueueName := QueueName;
  Result := TheBus.Dispatch(Job);
end;

function TQueueManager.Later(Seconds: Int64; Job: TJob; const QueueName: string): string;
begin
  Result := Push(Job.Delay(Seconds), QueueName);
end;

function TQueueManager.Size(const QueueName: string): Int64;
begin
  Result := Connection.Size(QueueName);
end;

procedure TQueueManager.Handler(const Name: string; Proc: TQueueHandler);
var
  I: Integer;
begin
  for I := 0 to High(FHandlers) do
    if FHandlers[I].Name = Name then
    begin
      FHandlers[I].Proc := Proc;
      Exit;
    end;
  SetLength(FHandlers, Length(FHandlers) + 1);
  FHandlers[High(FHandlers)].Name := Name;
  FHandlers[High(FHandlers)].Proc := Proc;
end;

function TQueueManager.FindHandler(const Name: string): TQueueHandler;
var
  I: Integer;
begin
  for I := 0 to High(FHandlers) do
    if FHandlers[I].Name = Name then Exit(FHandlers[I].Proc);
  raise EQueue.CreateFmt('Queue function "%s" is not registered: use Queue.Handler at boot', [Name]);
end;

function TQueueManager.PushCall(const HandlerName, Data, QueueName: string; Delay: Int64; const ConnectionName: string;
  ATries: Integer): string;
var
  J: TCallHandler;
begin
  FindHandler(HandlerName);
  J := TCallHandler.Create;
  J.FName := HandlerName;
  J.FData := Data;
  J.QueueName := QueueName;
  J.ConnectionName := ConnectionName;
  J.DelaySeconds := Delay;
  J.Tries := ATries;
  Result := J.Dispatch;
end;

function TCallHandler.DisplayName: string;
begin
  Result := 'handler:' + FName;
end;

procedure TCallHandler.Handle;
var
  P: TQueueHandler;
begin
  P := Clermont.Queue.Queue.FindHandler(FName);
  P(FData);
end;

procedure TQueueManager.Route(C: TJobClass; const QueueName, ConnectionName: string);
begin
  SetLength(FRoutes, Length(FRoutes) + 1);
  FRoutes[High(FRoutes)].Cls := C;
  FRoutes[High(FRoutes)].Queue := QueueName;
  FRoutes[High(FRoutes)].Connection := ConnectionName;
end;

{ the closest class wins }
procedure TQueueManager.RouteOf(C: TClass; var E: TJobEnvelope);
var
  I: Integer;
begin
  if FRoutes = nil then Exit;
  while C <> nil do
  begin
    for I := High(FRoutes) downto 0 do
      if FRoutes[I].Cls = C then
      begin
        if E.Queue = '' then E.Queue := FRoutes[I].Queue;
        if E.Connection = '' then E.Connection := FRoutes[I].Connection;
        Exit;
      end;
    C := C.ClassParent;
  end;
end;

procedure TQueueManager.Before(Proc: TJobEventProc);
begin
  SetLength(FHooks[qeProcessing], Length(FHooks[qeProcessing]) + 1);
  FHooks[qeProcessing][High(FHooks[qeProcessing])] := Proc;
end;

procedure TQueueManager.After(Proc: TJobEventProc);
begin
  SetLength(FHooks[qeProcessed], Length(FHooks[qeProcessed]) + 1);
  FHooks[qeProcessed][High(FHooks[qeProcessed])] := Proc;
end;

procedure TQueueManager.Failing(Proc: TJobEventProc);
begin
  SetLength(FHooks[qeFailed], Length(FHooks[qeFailed]) + 1);
  FHooks[qeFailed][High(FHooks[qeFailed])] := Proc;
end;

procedure TQueueManager.ExceptionOccurred(Proc: TJobEventProc);
begin
  SetLength(FHooks[qeExceptionOccurred], Length(FHooks[qeExceptionOccurred]) + 1);
  FHooks[qeExceptionOccurred][High(FHooks[qeExceptionOccurred])] := Proc;
end;

procedure TQueueManager.Looping(Func: TLoopingFunc);
begin
  SetLength(FLooping, Length(FLooping) + 1);
  FLooping[High(FLooping)] := Func;
end;

function TQueueManager.MayLoop: Boolean;
var
  I: Integer;
begin
  Result := True;
  for I := 0 to High(FLooping) do
    if not FLooping[I]() then Result := False;
end;

procedure TQueueManager.Fire(Kind: TQueueEvent; Job: TQueuedJob; E: Exception);
var
  I: Integer;
begin
  try
    for I := 0 to High(FHooks[Kind]) do FHooks[Kind][I](Job, E);
    if QueueEventHook <> nil then QueueEventHook(Kind, Job, E);
  except
    on X: Exception do
    begin
      { before it starts, an error can still stop the job; after that, it is only logged }
      if Kind = qeProcessing then raise;
      Report(X);
    end;
  end;
end;

{ ---------- tests ---------- }

procedure TQueueManager.Fake;
begin
  Fake([]);
end;

procedure TQueueManager.Fake(const List: array of TJobClass);
var
  I: Integer;
begin
  Restore;
  SetLength(FFakeOnly, Length(List));
  for I := 0 to High(List) do FFakeOnly[I] := List[I];
  FFaking := True;
end;

procedure TQueueManager.Restore;
begin
  FFaking := False;
  FFakeOnly := nil;
  FPushed := nil;
  FPushedCount := 0;
  FFakeBatches := nil;
end;

function TQueueManager.Faking(C: TClass): Boolean;
var
  I: Integer;
begin
  Result := FFaking;
  if not Result or (FFakeOnly = nil) then Exit;
  for I := 0 to High(FFakeOnly) do
    if C = TClass(FFakeOnly[I]) then Exit;
  Result := False;
end;

procedure TQueueManager.Note(C: TClass; const E: TJobEnvelope);
begin
  EnterCriticalSection(FLock);
  if FPushedCount = Length(FPushed) then SetLength(FPushed, FPushedCount * 2 + 16);
  FPushed[FPushedCount].Cls := C;
  FPushed[FPushedCount].Envelope := E;
  Inc(FPushedCount);
  LeaveCriticalSection(FLock);
end;

procedure TQueueManager.NoteBatch(const Name: string; Count: Integer);
begin
  EnterCriticalSection(FLock);
  SetLength(FFakeBatches, Length(FFakeBatches) + 1);
  FFakeBatches[High(FFakeBatches)].Name := Name;
  FFakeBatches[High(FFakeBatches)].Count := Count;
  LeaveCriticalSection(FLock);
end;

function TQueueManager.Matching(C: TJobClass): Integer;
var
  I: Integer;
begin
  Expect(FFaking, 'Call Queue.Fake first');
  Result := 0;
  for I := 0 to FPushedCount - 1 do
    if FPushed[I].Cls = TClass(C) then Inc(Result);
end;

function TQueueManager.Pushed(C: TJobClass): TManagedList;
var
  I: Integer;
begin
  Matching(C);
  Result := TManagedList.Create;
  for I := 0 to FPushedCount - 1 do
    if FPushed[I].Cls = TClass(C) then Result.Add(RestoreJob(FPushed[I].Envelope));
end;

procedure TQueueManager.AssertPushed(C: TJobClass; Times: Integer);
var
  N: Integer;
begin
  N := Matching(C);
  if Times < 0 then Expect(N > 0, C.ClassName + ' was not queued')
  else Expect(N = Times, Format('%s was queued %d time(s), not %d', [C.ClassName, N, Times]));
end;

procedure TQueueManager.AssertPushed(C: TJobClass; const Values: array of TJsonValue);
var
  I: Integer;
begin
  AssertPushed(C);
  for I := 0 to FPushedCount - 1 do
    if (FPushed[I].Cls = TClass(C)) and (FPushed[I].Envelope.Command[1] = '{') and
      DataMatches(FPushed[I].Envelope.Command, Values) then Exit;
  Expect(False, C.ClassName + ' was queued, but not with these values');
end;

procedure TQueueManager.AssertPushedOn(const QueueName: string; C: TJobClass);
var
  I: Integer;
begin
  AssertPushed(C);
  for I := 0 to FPushedCount - 1 do
    if (FPushed[I].Cls = TClass(C)) and (FPushed[I].Envelope.Queue = QueueName) then Exit;
  Expect(False, C.ClassName + ' was not pushed to queue ' + QueueName);
end;

procedure TQueueManager.AssertNotPushed(C: TJobClass);
begin
  Expect(Matching(C) = 0, C.ClassName + ' was queued');
end;

procedure TQueueManager.AssertNothingPushed;
begin
  AssertCount(0);
end;

procedure TQueueManager.AssertCount(Count: Integer);
begin
  Expect(FFaking, 'Call Queue.Fake first');
  Expect(FPushedCount = Count, Format('%d job(s) were queued, not %d', [FPushedCount, Count]));
end;

function ChainNames(const E: TJobEnvelope): string;
var
  C: TJson;
begin
  Result := E.ClassName;
  if E.Chain = '' then Exit;
  C := ParseJson(E.Chain).First;
  while C <> nil do
  begin
    Result := Result + ' -> ' + EnvelopeFromJson(C).ClassName;
    C := C.Next;
  end;
end;

procedure TBus.AssertChained(const Classes: array of TJobClass);
var
  I: Integer;
  Want: string;
begin
  Expect(Manager.FFaking, 'Call Queue.Fake first');
  Want := '';
  for I := 0 to High(Classes) do
  begin
    if I > 0 then Want := Want + ' -> ';
    Want := Want + Classes[I].ClassName;
  end;
  for I := 0 to Manager.FPushedCount - 1 do
    if ChainNames(Manager.FPushed[I].Envelope) = Want then Exit;
  Expect(False, 'No chain ' + Want);
end;

procedure TBus.AssertDispatchedWithoutChain(C: TJobClass);
var
  I: Integer;
begin
  Manager.AssertPushed(C);
  for I := 0 to Manager.FPushedCount - 1 do
    if (Manager.FPushed[I].Cls = TClass(C)) and (Manager.FPushed[I].Envelope.Chain = '') then Exit;
  Expect(False, C.ClassName + ' was dispatched with a chain');
end;

procedure TBus.AssertBatched(const Name: string; JobCount: Integer);
var
  I: Integer;
begin
  Expect(Manager.FFaking, 'Call Queue.Fake first');
  for I := 0 to High(Manager.FFakeBatches) do
    if (Manager.FFakeBatches[I].Name = Name) and (Manager.FFakeBatches[I].Count = JobCount) then Exit;
  Expect(False, Format('No batch "%s" with %d job(s)', [Name, JobCount]));
end;

procedure TBus.AssertBatchCount(Count: Integer);
begin
  Expect(Manager.FFaking, 'Call Queue.Fake first');
  Expect(Length(Manager.FFakeBatches) = Count, Format('There were %d batch(es), not %d', [Length(Manager.FFakeBatches), Count]));
end;

procedure TBus.AssertNothingBatched;
begin
  AssertBatchCount(0);
end;

initialization
  InitCriticalSection(DeferredLock);
  DeferredWake := RTLEventCreate;
  Manager := TQueueManager.Create;
  TheBus := TBus.Create;
  RegisterJob([TCallHandler, TChainedBatch]);

finalization
  DrainDeferred;
  TheBus.Free;
  FreeAndNil(Manager);
  RTLEventDestroy(DeferredWake);
  DoneCriticalSection(DeferredLock);

end.
