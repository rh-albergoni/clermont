{ Sending jobs to the connections. Part of Clermont.Queue }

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
