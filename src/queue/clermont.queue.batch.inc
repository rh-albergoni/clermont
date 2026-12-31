{ Chains and batches. Part of Clermont.Queue }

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
