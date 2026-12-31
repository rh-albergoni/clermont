{ TQueueManager. Part of Clermont.Queue }

{ ---------- TQueueManager ---------- }

constructor TQueueManager.Create;
begin
  InitCriticalSection(FLock);
end;

destructor TQueueManager.Destroy;
var
  Conn: TQueueConnection;
begin
  for Conn in FConnections do Conn.Free;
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
  I, Position: Integer;
  Name, Driver: string;

  function Exists(const Text: string): Boolean;
  var
    Count: Integer;
  begin
    for Count := 0 to High(FConnections) do
      if FConnections[Count].Name = Text then Exit(True);
    Result := False;
  end;

  procedure Make(const AName, ADriver: string);
  var
    Count: Integer;
    Factory: TQueueConnection;
    Path: string;
  begin
    if Exists(AName) then Exit;
    Factory := nil;
    if ADriver = 'sync' then Factory := TSyncConnection.Create
    else if ADriver = 'null' then Factory := TNullConnection.Create
    else if ADriver = 'deferred' then Factory := TDeferredConnection.Create
    else
      for Count := High(Drivers) downto 0 do
        if Drivers[Count].Name = ADriver then
        begin
          Factory := Drivers[Count].Factory(AName);
          Break;
        end;
    if Factory = nil then
      raise EQueue.CreateFmt('Queue connection "%s": unknown driver "%s". Add Clermont.Queue.Database or Clermont.Queue.Redis to the app''s uses', [AName, ADriver]);
    Path := 'queue.connections.' + AName + '.';
    Factory.Name := AName;
    if Factory.DefaultQueue = '' then Factory.DefaultQueue := Config(Path + 'queue', 'default');
    if Config.Has(Path + 'retry_after') then Factory.RetryAfter := ConfigInt(Path + 'retry_after');
    if Factory.RetryAfter <= 0 then Factory.RetryAfter := 90;
    Factory.AfterCommit := ConfigBool(Path + 'after_commit');
    AddConnection(Factory);
  end;

begin
  if FReady then Exit;
  Names := Config.Keys('queue.connections.');
  for I := 0 to High(Names) do
  begin
    Name := Copy(Names[I], Length('queue.connections.') + 1, MaxInt);
    Position := Pos('.', Name);
    if (Position = 0) or (Copy(Name, Position + 1, MaxInt) <> 'driver') then Continue;
    Driver := Config(Names[I]);
    Make(Copy(Name, 1, Position - 1), Driver);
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

procedure TQueueManager.AddConnection(AConnection: TQueueConnection);
var
  I: Integer;
begin
  if AConnection.RetryAfter <= 0 then AConnection.RetryAfter := 90;
  for I := 0 to High(FConnections) do
    if FConnections[I].Name = AConnection.Name then
    begin
      FConnections[I].Free;
      FConnections[I] := AConnection;
      Exit;
    end;
  SetLength(FConnections, Length(FConnections) + 1);
  FConnections[High(FConnections)] := AConnection;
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
  Text: string;
begin
  NeedReady;
  Text := Name;
  if Text = '' then Text := FDefault;
  for I := 0 to High(FConnections) do
    if FConnections[I].Name = Text then Exit(FConnections[I]);
  raise EQueue.CreateFmt('Queue connection "%s" is not configured', [Text]);
end;

procedure TQueueManager.SetFailedStore(FailedStore: TFailedStore);
begin
  FFailed.Free;
  FFailed := FailedStore;
end;

procedure TQueueManager.SetBatchRepository(Repository: TBatchRepository);
begin
  FBatches.Free;
  FBatches := Repository;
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
  CallHandler: TCallHandler;
begin
  FindHandler(HandlerName);
  CallHandler := TCallHandler.Create;
  CallHandler.FName := HandlerName;
  CallHandler.FData := Data;
  CallHandler.QueueName := QueueName;
  CallHandler.ConnectionName := ConnectionName;
  CallHandler.DelaySeconds := Delay;
  CallHandler.Tries := ATries;
  Result := CallHandler.Dispatch;
end;

function TCallHandler.DisplayName: string;
begin
  Result := 'handler:' + FName;
end;

procedure TCallHandler.Handle;
var
  QueueHandler: TQueueHandler;
begin
  QueueHandler := Clermont.Queue.Queue.FindHandler(FName);
  QueueHandler(FData);
end;

procedure TQueueManager.Route(Job: TJobClass; const QueueName, ConnectionName: string);
begin
  SetLength(FRoutes, Length(FRoutes) + 1);
  FRoutes[High(FRoutes)].Cls := Job;
  FRoutes[High(FRoutes)].Queue := QueueName;
  FRoutes[High(FRoutes)].Connection := ConnectionName;
end;

{ the closest class wins }
procedure TQueueManager.RouteOf(Parent: TClass; var Envelope: TJobEnvelope);
var
  I: Integer;
begin
  if FRoutes = nil then Exit;
  while Parent <> nil do
  begin
    for I := High(FRoutes) downto 0 do
      if FRoutes[I].Cls = Parent then
      begin
        if Envelope.Queue = '' then Envelope.Queue := FRoutes[I].Queue;
        if Envelope.Connection = '' then Envelope.Connection := FRoutes[I].Connection;
        Exit;
      end;
    Parent := Parent.ClassParent;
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
    on Failure: Exception do
    begin
      { before it starts, an error can still stop the job; after that, it is only logged }
      if Kind = qeProcessing then raise;
      Report(Failure);
    end;
  end;
end;
