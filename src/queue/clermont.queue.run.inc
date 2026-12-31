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
