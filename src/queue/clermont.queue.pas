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
    procedure CopyMarks(ClassRef: TClass);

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
    function Remove(Job: TQueuedJob): Boolean; virtual;
    { is the reservation still valid? }
    function Owns(Job: TQueuedJob): Boolean; virtual;
    function Release(Job: TQueuedJob; const Payload: string; Delay: Int64): Boolean; virtual;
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
    procedure Log(const FailedJob: TFailedJob); virtual; abstract;
    function All: TFailedJobs; virtual; abstract;
    function Find(const Uuid: string; out FailedJob: TFailedJob): Boolean; virtual; abstract;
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

  { Bus.Chain([First, Second, Third]).OnQueue('x').Dispatch }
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

  { Bus.Batch([First, Second, Bus.Chain([Third, Fourth])]).Name('Import').ThenDo(@Done).Dispatch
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
    function Name(const Text: string): TPendingBatch;
    function OnConnection(const Connection: string): TPendingBatch;
    function OnQueue(const Queue: string): TPendingBatch;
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
    procedure AssertDispatchedWithoutChain(Job: TJobClass);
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
    function Matching(Job: TJobClass): Integer;
    procedure RouteOf(Parent: TClass; var Envelope: TJobEnvelope);
  public
    constructor Create;
    destructor Destroy; override;
    { reads the configuration. Automatic on first use }
    procedure Configure;
    { at boot; replaces it if it already exists. Takes ownership }
    procedure AddConnection(AConnection: TQueueConnection);
    procedure SetDefault(const Name: string);
    function DefaultName: string;
    { '' = default }
    function Connection(const Name: string = ''): TQueueConnection;
    { takes ownership; nil = failed jobs are not stored }
    procedure SetFailedStore(FailedStore: TFailedStore);
    procedure SetBatchRepository(Repository: TBatchRepository);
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
    procedure Route(Job: TJobClass; const QueueName: string; const ConnectionName: string = '');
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
    function Faking(ClassRef: TClass): Boolean;
    procedure Note(ClassRef: TClass; const Envelope: TJobEnvelope);
    procedure NoteBatch(const Name: string; Count: Integer);
    { rebuilds the recorded jobs of this class in the current scope }
    function Pushed(Job: TJobClass): TManagedList;
    procedure AssertPushed(Job: TJobClass; Times: Integer = -1); overload;
    { at least one with these values: AssertPushed(TSendInvoice, ['InvoiceId', 5]) }
    procedure AssertPushed(Job: TJobClass; const Values: array of TJsonValue); overload;
    procedure AssertPushedOn(const QueueName: string; Job: TJobClass);
    procedure AssertNotPushed(Job: TJobClass);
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
function EnvelopeToJson(const Envelope: TJobEnvelope): string;
function EnvelopeFromJson(Json: TJson): TJobEnvelope;
{ dispatches a stored envelope (scheduler): new uuid, uniqueness lock, transaction }
function PushEnvelope(Envelope: TJobEnvelope): string;
{ rebuilds the job with its data and dependencies }
function RestoreJob(const Envelope: TJobEnvelope): TJob;
{ runs and finishes a reserved job. True = finished successfully or went back to the queue without error. Rethrow: sync connection }
function RunQueuedJob(Job: TQueuedJob; const Options: TRunOptions; Rethrow: Boolean = False): Boolean;
{ the monitor finishes a job that timed out; Job was already taken with Claim }
procedure SettleTimedOut(Job: TQueuedJob; const Options: TRunOptions);
{ puts a failed job back on the queue, with attempts reset }
procedure RetryFailed(const FailedJob: TFailedJob);
function EffectiveTimeout(const Envelope: TJobEnvelope; const Options: TRunOptions): Integer;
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
    Job: TQueuedJob;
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

function JoinInts(const Integers: TIntegerArray): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(Integers) do
  begin
    if I > 0 then Result := Result + ',';
    Result := Result + IntToStr(Integers[I]);
  end;
end;

{ the last value applies to all later attempts }
function BackoffFor(const List: string; Attempt: Integer): Int64;
var
  Items: TStringArray;
begin
  Result := 0;
  Items := SplitList(List);
  if Items = nil then Exit;
  if Attempt < 1 then Attempt := 1;
  if Attempt > Length(Items) then Attempt := Length(Items);
  Result := StrToInt64Def(Items[Attempt - 1], 0);
end;

{$i clermont.queue.job.inc}
{$i clermont.queue.envelope.inc}
{$i clermont.queue.dispatch.inc}
{$i clermont.queue.batch.inc}
{$i clermont.queue.run.inc}
{$i clermont.queue.simple.inc}
{$i clermont.queue.manager.inc}
{$i clermont.queue.fake.inc}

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
