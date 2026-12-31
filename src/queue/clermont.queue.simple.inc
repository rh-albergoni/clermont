{ The sync, null and deferred connections. Part of Clermont.Queue }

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

function TQueueConnection.Remove(Job: TQueuedJob): Boolean;
begin
  Result := True;
end;

function TQueueConnection.Owns(Job: TQueuedJob): Boolean;
begin
  Result := True;
end;

function TQueueConnection.Release(Job: TQueuedJob; const Payload: string; Delay: Int64): Boolean;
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
  Holder: TDeferredHolder;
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
    Holder := TDeferredHolder.Create;
  finally
    SwitchScope(Previous);
  end;
  Holder.Queue := AQueue;
  Holder.Payload := Payload;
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
  Thread: TDeferredThread;
begin
  { the app may shut down after this unit, if the program crashed }
  if Manager = nil then Exit;
  EnterCriticalSection(DeferredLock);
  Thread := DeferredThread;
  DeferredStop := True;
  LeaveCriticalSection(DeferredLock);
  if Thread = nil then Exit;
  RTLEventSetEvent(DeferredWake);
  Thread.WaitFor;
  EnterCriticalSection(DeferredLock);
  DeferredThread := nil;
  LeaveCriticalSection(DeferredLock);
  Thread.Free;
end;
