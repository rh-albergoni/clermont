{ Running a reserved job: attempts, failure, release and timeout. Part of Clermont.Queue }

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

function RestoreJob(const Envelope: TJobEnvelope): TJob;
var
  ClassRef: TClass;
  Data: string;
begin
  ClassRef := FindType(Envelope.ClassName);
  if not ClassRef.InheritsFrom(TJob) then raise EQueue.Create(Envelope.ClassName + ' is not a job');
  Result := TJobClass(ClassRef).Create;
  Data := Envelope.Command;
  if (Data <> '') and (Data[1] <> '{') then Data := Crypt.Decrypt(Data);
  RestoreObject(Result, Data);
  Result.BatchId := Envelope.BatchId;
  Result.FBatchCounted := Envelope.BatchCounted;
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

procedure Execute(Queued: TQueuedJob);
var
  Job: TJob;
  Step: TPipeStep;
  Bag: TManaged;
begin
  Bag := BeginLifetime;
  try
    if Queued.Envelope.Context <> '' then Context.Hydrate(Queued.Envelope.Context);
    Job := RestoreJob(Queued.Envelope);
    Job.FQueued := Queued;
    Step := TPipeStep.Create;
    Step.Owner := Queued;
    Step.List := Job.Middleware;
    Step.Call(Job);
  finally
    EndLifetime(Bag);
  end;
end;

{ ---------- finishing ---------- }

procedure TSettlement.FindNext;
var
  Child: TJson;
begin
  if Job.Envelope.Chain = '' then Exit;
  Child := ParseJson(Job.Envelope.Chain);
  if Child.First = nil then Exit;
  Next := EnvelopeFromJson(Child.First);
  Child.Remove('0');
  if Child.Count > 0 then Next.Chain := ObjectToJson(Child);
  Next.ChainConnection := Job.Envelope.ChainConnection;
  Next.ChainQueue := Job.Envelope.ChainQueue;
  Next.ChainCatch := Job.Envelope.ChainCatch;
  if Next.Context = '' then Next.Context := Job.Envelope.Context;
  if Next.Connection = '' then
  begin
    Next.Connection := Next.ChainConnection;
    if Next.Connection = '' then Next.Connection := Job.Connection.Name;
  end;
  if Next.Queue = '' then
  begin
    Next.Queue := Next.ChainQueue;
    if (Next.Queue = '') and (Next.Connection = Job.Connection.Name) then Next.Queue := Job.Queue;
  end;
  Resolve(Next);
  HasNext := TakeUnique(Next);
  NextInside := Job.Connection.Transactional and (Next.Connection = Job.Connection.Name);
end;

procedure TSettlement.Notify(const Kind: string);
var
  Callbacks, Child, Item: TJson;
  Envelope: TJobEnvelope;
begin
  Callbacks := Batch.Options.Find('callbacks');
  if Callbacks <> nil then Callbacks := Callbacks.Find(Kind);
  if Callbacks = nil then Exit;
  Child := Callbacks.First;
  while Child <> nil do
  begin
    Item := Child.Find('call');
    if Item <> nil then
    begin
      SetLength(Calls, Length(Calls) + 1);
      Calls[High(Calls)] := Item.AsString;
    end
    else
    begin
      Envelope := EnvelopeFromJson(ParseJson(Child.Find('job').AsString));
      Envelope.BatchId := Batch.Id;
      Envelope.BatchCounted := False;
      if Envelope.Connection = '' then Envelope.Connection := OptionText(Batch.Options, 'connection');
      if Envelope.Queue = '' then Envelope.Queue := OptionText(Batch.Options, 'queue');
      PushItem(Late, Envelope);
    end;
    Child := Child.Next;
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
  if (Job.Envelope.BatchId = '') or not Job.Envelope.BatchCounted then Exit;
  if Failed then Batch := Queue.Batches.JobFailed(Job.Envelope.BatchId, Job.Uuid)
  else Batch := Queue.Batches.JobSucceeded(Job.Envelope.BatchId, Job.Uuid);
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
  FailedJob: TFailedJob;
  Store: TFailedStore;
begin
  Owned := Job.Connection.Remove(Job);
  if not Owned then Exit;
  if Failed then
  begin
    Store := Queue.FailedJobs;
    if Store <> nil then
    begin
      FailedJob.Uuid := Job.Uuid;
      FailedJob.Connection := Job.Connection.Name;
      FailedJob.Queue := Job.Queue;
      FailedJob.Payload := Job.RawBody;
      FailedJob.Error := Error.ClassName + ': ' + Error.Message;
      FailedJob.FailedAt := '';
      Store.Log(FailedJob);
    end;
  end
  else if HasNext and NextInside then
  begin
    { no PushNow: it would release the uniqueness lock on a deadlock that will be retried }
    Job.Connection.Push(Job.Connection.Prepare(EnvelopeToJson(Next)), Next.Queue, Next.Delay);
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

procedure RunBatchCalls(Settlement: TSettlement);
var
  I, K: Integer;
begin
  for I := 0 to High(Settlement.Calls) do
    for K := 0 to High(TheBus.FBatchProcs) do
      if TheBus.FBatchProcs[K].Name = Settlement.Calls[I] then
        try
          TheBus.FBatchProcs[K].Proc(Settlement.Batch, Settlement.Error);
        except
          on E: Exception do Report(E);
        end;
end;

procedure SettleSuccess(Job: TQueuedJob; GoOn: Boolean);
var
  Settlement: TSettlement;
  List: TJobEnvelopes;
begin
  { the reservation expired: another worker has the job, and that worker continues the chain and counts it in the batch }
  if not Job.Connection.Transactional and not Job.Connection.Owns(Job) then Exit;
  Settlement := TSettlement.Create;
  Settlement.Job := Job;
  if GoOn then Settlement.FindNext;
  List := nil;
  if Settlement.HasNext and not Settlement.NextInside then
  begin
    { order matters: if the process dies here, the next one may run twice, but is never lost }
    PushItem(List, Settlement.Next);
    PushNow(Queue.Connection(Settlement.Next.Connection), List);
  end;
  try
    if Job.Connection.Transactional then Job.Connection.Atomic(@Settlement.Commit)
    else
    begin
      if Job.Envelope.BatchId <> '' then Queue.Batches.Atomic(@Settlement.Batched);
      Settlement.Owned := Job.Connection.Remove(Job);
    end;
  except
    { the job will run again and must be able to put the next one on the queue }
    if Settlement.HasNext and Settlement.NextInside then DropUnique(Settlement.Next);
    raise;
  end;
  if not Settlement.Owned and Job.Connection.Transactional then
  begin
    if Settlement.HasNext and Settlement.NextInside then DropUnique(Settlement.Next);
    Exit;
  end;
  if not Job.Envelope.UniqueUntil then DropUnique(Job.Envelope);
  Settlement.SendLate;
  RunBatchCalls(Settlement);
end;

{ Chain: the chain's CatchDo callbacks; otherwise, the job's Failed. One that breaks must not stop the other }
procedure CallFailed(Queued: TQueuedJob; E: Exception; Chain: Boolean);
var
  Outer: TScope;
  Job: TJob;
  Bag: TManaged;
  Items: TStringArray;
  I, K: Integer;
begin
  if Chain and (Queued.Envelope.ChainCatch = '') then Exit;
  if not Chain and (Queued.FBad <> '') then Exit;
  Outer := CurrentScope;
  BeginScope;
  try
    try
      Bag := BeginLifetime;
      try
        if not Chain then
        begin
          Job := RestoreJob(Queued.Envelope);
          Job.FQueued := Queued;
          Job.Failed(E);
          Exit;
        end;
        Items := SplitList(Queued.Envelope.ChainCatch);
        for I := 0 to High(Items) do
          for K := 0 to High(TheBus.FErrorProcs) do
            if TheBus.FErrorProcs[K].Name = Items[I] then
              try
                TheBus.FErrorProcs[K].Proc(E);
              except
                on Failure: Exception do Report(Failure);
              end;
      finally
        EndLifetime(Bag);
      end;
    except
      { not even Failed may prevent finishing. Deleted model: there is nothing to notify }
      on Failure: EModelMissing do ;
      on Failure: Exception do Report(Failure);
    end;
  finally
    try
      UnwindScope(Outer);
    except
      on Failure: Exception do Report(Failure);
    end;
  end;
end;

procedure FailJob(Job: TQueuedJob; E: Exception);
var
  Settlement: TSettlement;
  FailedJob: TFailedJob;
begin
  Job.FAction := jaFail;
  Settlement := TSettlement.Create;
  Settlement.Job := Job;
  Settlement.Failed := True;
  Settlement.Error := E;
  if Job.Connection.Transactional then Job.Connection.Atomic(@Settlement.Commit)
  else
  begin
    { records it before removing from the queue: if it crashes halfway, it repeats but does not vanish }
    if not Job.Connection.Immediate and (Queue.FailedJobs <> nil) then
    begin
      FailedJob.Uuid := Job.Uuid;
      FailedJob.Connection := Job.Connection.Name;
      FailedJob.Queue := Job.Queue;
      FailedJob.Payload := Job.RawBody;
      FailedJob.Error := E.ClassName + ': ' + E.Message;
      FailedJob.FailedAt := '';
      Queue.FailedJobs.Log(FailedJob);
    end;
    Settlement.Owned := Job.Connection.Remove(Job);
    if Settlement.Owned and (Job.Envelope.BatchId <> '') then Queue.Batches.Atomic(@Settlement.Batched);
    if not Settlement.Owned and (Queue.FailedJobs <> nil) then Queue.FailedJobs.Forget(Job.Uuid);
  end;
  { the reservation expired and another worker has the job: that worker decides }
  if not Settlement.Owned then Exit;
  if not Job.Envelope.UniqueUntil then DropUnique(Job.Envelope);
  Settlement.SendLate;
  RunBatchCalls(Settlement);
  CallFailed(Job, E, False);
  CallFailed(Job, E, True);
  Queue.Fire(qeFailed, Job, E);
end;

{ counts the exception in the job itself and releases it }
procedure ReleaseJob(Job: TQueuedJob; Delay: Int64; Counted: Boolean);
var
  Body: string;
begin
  Body := Job.RawBody;
  if Counted and (Job.Payload <> nil) and (Job.Payload.Find('fw') <> nil) then
  begin
    Job.Payload.Find('fw').Put('exceptions', Job.Envelope.Exceptions);
    Body := ObjectToJson(Job.Payload);
  end;
  if Job.Connection.Release(Job, Body, Delay) then Queue.Fire(qeReleased, Job, nil);
end;

function MaxTries(Job: TQueuedJob; const Options: TRunOptions): Integer;
begin
  Result := Job.Envelope.Tries;
  if Result < 0 then Result := Options.Tries;
end;

{ can it still retry after this failure? Counts the exception }
function MustFail(Job: TQueuedJob; E: Exception; const Options: TRunOptions): Boolean;
var
  Max: Integer;
begin
  if (Job.FBad <> '') or Job.Connection.Immediate or (E is EModelMissing) then Exit(True);
  Inc(Job.Envelope.Exceptions);
  if (Job.Envelope.MaxExceptions > 0) and (Job.Envelope.Exceptions >= Job.Envelope.MaxExceptions) then Exit(True);
  if Job.Envelope.RetryUntil > 0 then Exit(Job.Envelope.RetryUntil <= QueueNow);
  Max := MaxTries(Job, Options);
  Result := (Max > 0) and (Job.Attempts >= Max);
end;

function RetryDelay(Job: TQueuedJob; const Options: TRunOptions): Int64;
begin
  if Job.Envelope.Backoff <> '' then Result := BackoffFor(Job.Envelope.Backoff, Job.Attempts)
  else Result := BackoffFor(Options.Backoff, Job.Attempts);
end;

function EffectiveTimeout(const Envelope: TJobEnvelope; const Options: TRunOptions): Integer;
begin
  Result := Envelope.Timeout;
  if Result < 0 then Result := Options.Timeout;
end;

function AlreadyExceeded(Job: TQueuedJob; const Options: TRunOptions): Boolean;
var
  Max: Integer;
begin
  if Job.Connection.Immediate then Exit(False);
  if Job.Envelope.RetryUntil > 0 then Exit(QueueNow > Job.Envelope.RetryUntil);
  Max := MaxTries(Job, Options);
  Result := (Max > 0) and (Job.Attempts > Max);
end;

{ exception while finishing: the job stays reserved and comes back on its own after retry_after }
procedure Settle(Job: TQueuedJob; E: Exception; const Options: TRunOptions);
var
  Manual: EManuallyFailed;
begin
  try
    if E = nil then
      case Job.FAction of
        jaRelease: if Job.Connection.Immediate then SettleSuccess(Job, False) else ReleaseJob(Job, Job.ReleaseDelay, False);
        jaFail:
          begin
            Manual := EManuallyFailed.Create(Job.FReason);
            try
              FailJob(Job, Manual);
            finally
              Manual.Free;
            end;
          end;
      else
        SettleSuccess(Job, True);
      end
    else if (E is EModelMissing) and Job.Envelope.DeleteWhenMissingModels then SettleSuccess(Job, False)
    else if Job.FAction = jaDelete then SettleSuccess(Job, False)
    else if (Job.FAction = jaFail) or MustFail(Job, E, Options) then FailJob(Job, E)
    else if Job.FAction = jaRelease then ReleaseJob(Job, Job.ReleaseDelay, True)
    else ReleaseJob(Job, RetryDelay(Job, Options), True);
  except
    on Failure: Exception do Report(Failure);
  end;
end;

function RunQueuedJob(Job: TQueuedJob; const Options: TRunOptions; Rethrow: Boolean): Boolean;
var
  Outer: TScope;
begin
  Result := False;
  Outer := CurrentScope;
  try
    if Job.FBad <> '' then raise EQueue.Create(Job.FBad);
    Queue.Fire(qeProcessing, Job, nil);
    if AlreadyExceeded(Job, Options) then
    begin
      Job.FAction := jaFail;
      raise EMaxAttemptsExceeded.CreateFmt('%s was attempted too many times or passed its deadline', [Job.Name]);
    end;
    BeginScope;
    Execute(Job);
    { rolls back a transaction left open and frees the job's objects before touching the queue }
    UnwindScope(Outer);
  except
    on E: Exception do
    begin
      try
        UnwindScope(Outer);
      except
        on Failure: Exception do Report(Failure);
      end;
      if not Job.Claim then Exit;
      if not ((E is EModelMissing) and Job.Envelope.DeleteWhenMissingModels) then
      begin
        Queue.Fire(qeExceptionOccurred, Job, E);
        if not Rethrow then Report(E);
      end;
      Settle(Job, E, Options);
      if Rethrow then raise;
      Exit;
    end;
  end;
  { it timed out while finishing: the monitor has already decided }
  if not Job.Claim then Exit;
  Result := Job.FAction <> jaFail;
  Settle(Job, nil, Options);
  if Job.FAction in [jaNone, jaDelete] then Queue.Fire(qeProcessed, Job, nil);
end;

procedure SettleTimedOut(Job: TQueuedJob; const Options: TRunOptions);
var
  E: ETimeoutExceeded;
begin
  E := ETimeoutExceeded.CreateFmt('%s exceeded the time limit of %d s', [Job.Name, EffectiveTimeout(Job.Envelope, Options)]);
  try
    Report(E);
    Queue.Fire(qeTimedOut, Job, E);
    try
      if Job.Envelope.FailOnTimeout or MustFail(Job, E, Options) then FailJob(Job, E)
      else ReleaseJob(Job, RetryDelay(Job, Options), True);
    except
      on Failure: Exception do Report(Failure);
    end;
  finally
    E.Free;
  end;
end;

procedure RetryFailed(const FailedJob: TFailedJob);
var
  Payload: TJson;
  Envelope: TJobEnvelope;
  Connection: TQueueConnection;
  Fw: TJson;
  RetryUntil: TDateTime;
begin
  Payload := ParseJson(FailedJob.Payload);
  Envelope := EnvelopeFromJson(Payload);
  Connection := Queue.Connection(FailedJob.Connection);
  if Payload.Find('attempts') <> nil then Payload.Put('attempts', 0);
  Fw := Payload.Find('fw');
  if Fw <> nil then Fw.Remove('exceptions');
  if Envelope.RetryUntil > 0 then
  begin
    { new deadline; the old one has passed }
    if Envelope.RetryFor > 0 then Payload.Put('retryUntil', QueueAfter(Envelope.RetryFor))
    else
    begin
      RetryUntil := RestoreJob(Envelope).RetryUntil;
      if RetryUntil = 0 then Payload.Put('retryUntil', TObject(nil)) else Payload.Put('retryUntil', Carbon.FromDateTime(RetryUntil).Timestamp);
    end;
  end;
  Connection.Push(ObjectToJson(Payload), FailedJob.Queue, 0);
end;
