{ Jobs: what the app configures on a job before sending it. Part of Clermont.Queue }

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
  Job: TQueuedJob;
begin
  Job := Current;
  if Seconds < 0 then Seconds := 0;
  Job.FAction := jaRelease;
  Job.ReleaseDelay := Seconds;
end;

procedure TQueueable.ReleaseUsingBackoff;
begin
  Release(BackoffFor(Current.Envelope.Backoff, Attempts));
end;

procedure TQueueable.Fail(const Reason: string);
var
  Job: TQueuedJob;
begin
  Job := Current;
  Job.FAction := jaFail;
  Job.FReason := Reason;
  if Reason = '' then Job.FReason := 'The job was marked as failed';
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

procedure TJob.CopyMarks(ClassRef: TClass);
begin
  FUniqueUntil := ClassRef.GetInterfaceEntry(ShouldBeUniqueUntilProcessing) <> nil;
  FUnique := FUniqueUntil or (ClassRef.GetInterfaceEntry(ShouldBeUnique) <> nil);
  FEncrypted := ClassRef.GetInterfaceEntry(ShouldBeEncrypted) <> nil;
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
