{ queue:* commands and the wiring of queues to the app. Adding this unit to the app's uses is enough. }
unit Clermont.Queue.Commands;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Contracts, Clermont.Console, Clermont.App, Clermont.Queue, Clermont.Queue.Worker;

type
  TQueueServiceProvider = class(TServiceProvider)
  public
    procedure Register; override;
    procedure Boot; override;
  end;

  TQueueWorkCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

  TQueueRestartCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

  TQueuePauseCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

  TQueueContinueCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

  { another name for --all }
  TQueueResumeCommand = class(TQueueContinueCommand)
  public
    function Signature: string; override;
  end;

  TQueueFailedCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

  TQueueRetryCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

  TQueueRetryBatchCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

  TQueueForgetCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

  TQueueFlushCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

  TQueuePruneFailedCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

  TQueuePruneBatchesCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

  TQueueClearCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

  TQueueMonitorCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

implementation

uses
  Clermont.Json, Clermont.Config, Clermont.Db;

procedure TQueueServiceProvider.Register;
begin
  Cli.Add([TQueueWorkCommand, TQueueRestartCommand, TQueuePauseCommand, TQueueContinueCommand, TQueueResumeCommand,
    TQueueFailedCommand, TQueueRetryCommand, TQueueRetryBatchCommand, TQueueForgetCommand, TQueueFlushCommand,
    TQueuePruneFailedCommand, TQueuePruneBatchesCommand, TQueueClearCommand, TQueueMonitorCommand]);
end;

procedure TQueueServiceProvider.Boot;
begin
  App.Terminating(@DrainDeferred);
end;

{ --hours=48 }
function Natural(Command: TCommand; const Name: string; Default: Integer): Integer;
var
  S: string;
begin
  S := Command.Option(Name);
  if S = '' then Exit(Default);
  if not TryStrToInt(S, Result) or (Result < 0) then Command.Fail('--' + Name + ' expects a number');
end;

{ '0.5' s -> 500 ms }
function Millis(Command: TCommand; const Name: string; Default: Integer): Integer;
var
  S: string;
  V: Double;
  Code: Integer;
begin
  S := Command.Option(Name);
  if S = '' then Exit(Default);
  Val(S, V, Code);
  if (Code <> 0) or (V < 0) or (V > 86400) then Command.Fail('--' + Name + ' expects a number of seconds');
  Result := Round(V * 1000);
end;

function NeedFailed(Command: TCommand): TFailedStore;
begin
  Result := Queue.FailedJobs;
  if Result = nil then Command.Fail('Failed jobs are not stored (QUEUE_FAILED_DRIVER=null or Clermont.Queue.Database missing from uses)');
end;

{ ---------- queue:work ---------- }

function TQueueWorkCommand.Signature: string;
begin
  Result := 'queue:work {connection? : Connection; the default if omitted} {--queue= : Queues, in priority order (a,b,c)} ' +
    '{--workers=1 : Worker threads in this process} {--once : Process one job and exit} ' +
    '{--stop-when-empty : Exit when the queue is empty} {--max-jobs=0 : Exit after N jobs} ' +
    '{--max-time=0 : Exit after N seconds} {--memory=128 : Memory limit in MB} ' +
    '{--sleep=3 : Seconds to wait when the queue is empty} {--rest=0 : Seconds between two jobs} ' +
    '{--tries=1 : Attempts per job; 0 = no limit} {--timeout=60 : Seconds per job; 0 = no limit} ' +
    '{--backoff=0 : Seconds before retrying (1,5,10)} {--force : Work even in maintenance mode} ' +
    '{--no-supervisor : Do not create the supervisor process; systemd, Docker... handles restarts}';
end;

function TQueueWorkCommand.Description: string;
begin
  Result := 'Process the jobs in the queue';
end;

function TQueueWorkCommand.Handle: Integer;
const
  Values: array[0..9] of string = ('queue', 'workers', 'max-jobs', 'max-time', 'memory', 'sleep', 'rest', 'tries', 'timeout',
    'backoff');
var
  O: TWorkerOptions;
  Args: TStringArray;
  I: Integer;

  procedure Add(const S: string);
  begin
    SetLength(Args, Length(Args) + 1);
    Args[High(Args)] := S;
  end;

begin
  O := DefaultWorkerOptions;
  O.Connection := Argument('connection');
  O.Queues := SplitList(Option('queue'));
  O.Workers := Natural(Self, 'workers', 1);
  if (O.Workers < 1) or (O.Workers > 256) then Fail('--workers must be between 1 and 256');
  O.Once := HasOption('once');
  O.StopWhenEmpty := HasOption('stop-when-empty');
  O.Force := HasOption('force');
  O.MaxJobs := Natural(Self, 'max-jobs', 0);
  O.MaxTime := Natural(Self, 'max-time', 0);
  O.MemoryMb := Natural(Self, 'memory', 128);
  O.Sleep := Millis(Self, 'sleep', 3000);
  O.Rest := Millis(Self, 'rest', 0);
  O.Run.Tries := Natural(Self, 'tries', 1);
  O.Run.Timeout := Natural(Self, 'timeout', 60);
  O.Run.Backoff := Option('backoff');
  O.Quiet := Output.Quiet;
  { fails here, not in the child process }
  if Queue.Connection(O.Connection).Immediate then Fail('The connection ' + Queue.Connection(O.Connection).Name + ' runs jobs immediately: it has no worker');

  if not IsSupervised and Db.Configured and (Db.Config.MaxConns < O.Workers) then
    Warn(Format('DB_POOL=%d is less than --workers=%d: jobs will wait for a connection', [Db.Config.MaxConns, O.Workers]));

  if O.Once or HasOption('no-supervisor') or IsSupervised then Exit(RunWorker(O));

  Args := nil;
  Add('queue:work');
  if O.Connection <> '' then Add(O.Connection);
  for I := 0 to High(Values) do
    if Option(Values[I]) <> '' then Add('--' + Values[I] + '=' + Option(Values[I]));
  if O.StopWhenEmpty then Add('--stop-when-empty');
  if O.Force then Add('--force');
  if O.Quiet then Add('--quiet') else
    Info('Processing the queue ' + Queue.Connection(O.Connection).Name + ' with ' + IntToStr(O.Workers) + ' thread(s)');
  Result := Supervise(Args);
end;

{ ---------- signals ---------- }

function TQueueRestartCommand.Signature: string;
begin
  Result := 'queue:restart';
end;

function TQueueRestartCommand.Description: string;
begin
  Result := 'Ask the workers to finish the current job and exit (use it when deploying)';
end;

function TQueueRestartCommand.Handle: Integer;
begin
  RestartWorkers;
  Info('Restart signal sent to the workers');
  Result := 0;
end;

{ 'redis:emails', 'emails' or --all }
procedure Target(Command: TCommand; out ConnectionName, QueueName: string);
var
  P: Integer;
  S: string;
begin
  ConnectionName := '';
  QueueName := '';
  if Command.HasOption('all') then Exit;
  S := Command.Argument('queue');
  if S = '' then Command.Fail('Provide connection:queue or --all');
  P := Pos(':', S);
  ConnectionName := Queue.Connection(Copy(S, 1, P - 1)).Name;
  QueueName := Copy(S, P + 1, MaxInt);
end;

function TQueuePauseCommand.Signature: string;
begin
  Result := 'queue:pause {queue? : connection:queue} {--all : All queues}';
end;

function TQueuePauseCommand.Description: string;
begin
  Result := 'Workers stop taking jobs from the queue, without exiting';
end;

function TQueuePauseCommand.Handle: Integer;
var
  C, Q: string;
begin
  Target(Self, C, Q);
  PauseQueue(C, Q);
  if C = '' then Info('All queues paused') else Info('Queue ' + C + ':' + Q + ' paused');
  Result := 0;
end;

function TQueueContinueCommand.Signature: string;
begin
  Result := 'queue:continue {queue? : connection:queue} {--all : Undo queue:pause --all}';
end;

function TQueueResumeCommand.Signature: string;
begin
  Result := 'queue:resume {queue? : connection:queue} {--all : Undo queue:pause --all}';
end;

function TQueueContinueCommand.Description: string;
begin
  Result := 'Resume processing a paused queue';
end;

function TQueueContinueCommand.Handle: Integer;
var
  C, Q: string;
begin
  Target(Self, C, Q);
  ResumeQueue(C, Q);
  if C = '' then Info('Queues resumed') else Info('Queue ' + C + ':' + Q + ' resumed');
  Result := 0;
end;

{ ---------- failed jobs ---------- }

function TQueueFailedCommand.Signature: string;
begin
  Result := 'queue:failed';
end;

function TQueueFailedCommand.Description: string;
begin
  Result := 'List the failed jobs';
end;

function JobName(const Payload: string): string;
var
  J: TJson;
begin
  Result := '?';
  try
    J := ParseJson(Payload).Find('displayName');
    if J <> nil then Result := J.AsString;
  except
    on EJson do ;
  end;
end;

function FirstLine(const S: string): string;
var
  P: Integer;
begin
  Result := S;
  P := Pos(#10, Result);
  if P > 0 then SetLength(Result, P - 1);
  if Length(Result) > 80 then Result := Copy(Result, 1, 77) + '...';
end;

function TQueueFailedCommand.Handle: Integer;
var
  L: TFailedJobs;
  Cells: TStringArray;
  I: Integer;
begin
  L := NeedFailed(Self).All;
  Result := 0;
  if L = nil then
  begin
    Info('No failed jobs');
    Exit;
  end;
  Cells := nil;
  SetLength(Cells, Length(L) * 5);
  for I := 0 to High(L) do
  begin
    Cells[I * 5] := L[I].FailedAt;
    Cells[I * 5 + 1] := L[I].Uuid;
    Cells[I * 5 + 2] := L[I].Connection + ':' + L[I].Queue;
    Cells[I * 5 + 3] := JobName(L[I].Payload);
    Cells[I * 5 + 4] := FirstLine(L[I].Error);
  end;
  Table(['When', 'ID', 'Queue', 'Job', 'Error'], Cells);
end;

function RetryOne(Command: TCommand; Store: TFailedStore; const F: TFailedJob): Boolean;
begin
  try
    { queue first: if it crashes halfway, the job runs twice but is not lost }
    RetryFailed(F);
    Store.Forget(F.Uuid);
    Command.Info('Job ' + F.Uuid + ' back on the queue');
    Result := True;
  except
    on E: Exception do
    begin
      Command.Error('Job ' + F.Uuid + ': ' + E.Message);
      Result := False;
    end;
  end;
end;

function TQueueRetryCommand.Signature: string;
begin
  Result := 'queue:retry {id?* : IDs, or all} {--queue= : All failed jobs of this queue}';
end;

function TQueueRetryCommand.Description: string;
begin
  Result := 'Put failed jobs back on the queue';
end;

function TQueueRetryCommand.Handle: Integer;
var
  Store: TFailedStore;
  Ids: TStringArray;
  L: TFailedJobs;
  F: TFailedJob;
  I, N: Integer;
begin
  Store := NeedFailed(Self);
  Ids := ArgumentList('id');
  Result := 0;
  N := 0;
  if (Option('queue') <> '') or ((Length(Ids) = 1) and (Ids[0] = 'all')) then
  begin
    L := Store.All;
    { from oldest to newest }
    for I := High(L) downto 0 do
      if (Option('queue') = '') or (L[I].Queue = Option('queue')) then
      begin
        Inc(N);
        if not RetryOne(Self, Store, L[I]) then Result := 1;
      end;
    if N = 0 then Info('No failed jobs');
    Exit;
  end;
  if Ids = nil then Fail('Provide the IDs, all or --queue');
  for I := 0 to High(Ids) do
    if not Store.Find(Ids[I], F) then
    begin
      Error('Failed job ' + Ids[I] + ' not found');
      Result := 1;
    end
    else if not RetryOne(Self, Store, F) then Result := 1;
end;

function TQueueRetryBatchCommand.Signature: string;
begin
  Result := 'queue:retry-batch {id : Batch ID}';
end;

function TQueueRetryBatchCommand.Description: string;
begin
  Result := 'Put the failed jobs of a batch back on the queue';
end;

function TQueueRetryBatchCommand.Handle: Integer;
var
  B: TBatch;
  Store: TFailedStore;
  F: TFailedJob;
  I: Integer;
begin
  Store := NeedFailed(Self);
  B := Bus.FindBatch(Argument('id'));
  if B = nil then Fail('Batch not found');
  Result := 0;
  for I := 0 to High(B.FailedJobIds) do
    if not Store.Find(B.FailedJobIds[I], F) then Error('Failed job ' + B.FailedJobIds[I] + ' not found')
    else if not RetryOne(Self, Store, F) then Result := 1;
end;

function TQueueForgetCommand.Signature: string;
begin
  Result := 'queue:forget {id : Failed job ID}';
end;

function TQueueForgetCommand.Description: string;
begin
  Result := 'Delete a failed job';
end;

function TQueueForgetCommand.Handle: Integer;
begin
  if not NeedFailed(Self).Forget(Argument('id')) then Fail('Failed job not found');
  Info('Failed job deleted');
  Result := 0;
end;

function TQueueFlushCommand.Signature: string;
begin
  Result := 'queue:flush {--hours= : Only those that failed at least N hours ago}';
end;

function TQueueFlushCommand.Description: string;
begin
  Result := 'Delete all failed jobs';
end;

function TQueueFlushCommand.Handle: Integer;
begin
  Info(IntToStr(NeedFailed(Self).Flush(Natural(Self, 'hours', -1))) + ' failed job(s) deleted');
  Result := 0;
end;

function TQueuePruneFailedCommand.Signature: string;
begin
  Result := 'queue:prune-failed {--hours=24 : Keep those from the last N hours}';
end;

function TQueuePruneFailedCommand.Description: string;
begin
  Result := 'Delete old failed jobs';
end;

function TQueuePruneFailedCommand.Handle: Integer;
begin
  Info(IntToStr(NeedFailed(Self).Flush(Natural(Self, 'hours', 24))) + ' failed job(s) deleted');
  Result := 0;
end;

function TQueuePruneBatchesCommand.Signature: string;
begin
  Result := 'queue:prune-batches {--hours=24 : Batches finished more than N hours ago} ' +
    '{--unfinished= : Also unfinished ones older than N hours} {--cancelled= : Also canceled ones older than N hours}';
end;

function TQueuePruneBatchesCommand.Description: string;
begin
  Result := 'Delete old batches';
end;

function TQueuePruneBatchesCommand.Handle: Integer;
begin
  Info(IntToStr(Queue.Batches.Prune(Natural(Self, 'hours', 24), Natural(Self, 'unfinished', -1),
    Natural(Self, 'cancelled', -1))) + ' batch(es) deleted');
  Result := 0;
end;

{ ---------- queues ---------- }

function TQueueClearCommand.Signature: string;
begin
  Result := 'queue:clear {connection? : Connection} {--queue= : Queue} {--force : Do not ask in production}';
end;

function TQueueClearCommand.Description: string;
begin
  Result := 'Delete all jobs from a queue';
end;

function TQueueClearCommand.Handle: Integer;
var
  C: TQueueConnection;
  Q: string;
begin
  if App.IsProduction and not HasOption('force') and not Confirm('Production environment. Delete the jobs in the queue?') then
  begin
    Warn('Canceled');
    Exit(1);
  end;
  C := Queue.Connection(Argument('connection'));
  Q := C.QueueOr(Option('queue'));
  Info(IntToStr(C.Clear(Q)) + ' job(s) deleted from ' + C.Name + ':' + Q);
  Result := 0;
end;

function TQueueMonitorCommand.Signature: string;
begin
  Result := 'queue:monitor {queues : connection:queue, separated by commas} {--max=1000 : Size that triggers the notice}';
end;

function TQueueMonitorCommand.Description: string;
begin
  Result := 'Show the size of the queues and warn when they exceed the limit';
end;

function TQueueMonitorCommand.Handle: Integer;
var
  L, Cells: TStringArray;
  I, P, Max: Integer;
  C: TQueueConnection;
  Q, Status: string;
  N: Int64;
begin
  L := SplitList(Argument('queues'));
  Max := Natural(Self, 'max', 1000);
  Cells := nil;
  SetLength(Cells, Length(L) * 6);
  for I := 0 to High(L) do
  begin
    P := Pos(':', L[I]);
    C := Queue.Connection(Copy(L[I], 1, P - 1));
    Q := C.QueueOr(Copy(L[I], P + 1, MaxInt));
    N := C.Size(Q);
    Status := 'OK';
    if N >= Max then
    begin
      Status := 'ALERT';
      if QueueBusyHook <> nil then QueueBusyHook(C.Name, Q, N);
    end;
    Cells[I * 6] := C.Name + ':' + Q;
    Cells[I * 6 + 1] := IntToStr(N);
    Cells[I * 6 + 2] := IntToStr(C.PendingSize(Q));
    Cells[I * 6 + 3] := IntToStr(C.DelayedSize(Q));
    Cells[I * 6 + 4] := IntToStr(C.ReservedSize(Q));
    Cells[I * 6 + 5] := Status;
  end;
  Table(['Queue', 'Total', 'Waiting', 'Postponed', 'Reserved', 'State'], Cells);
  Result := 0;
end;

initialization
  App.Provider(TQueueServiceProvider);

end.
