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

procedure PushNow(Connection: TQueueConnection; const List: TJobEnvelopes); forward;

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
procedure PushNow(Connection: TQueueConnection; const List: TJobEnvelopes);
var
  Payloads: TStringArray;
  Delays: array of Int64;
  I: Integer;
begin
  try
    if Length(List) = 1 then
    begin
      Connection.Push(Connection.Prepare(EnvelopeToJson(List[0])), List[0].Queue, List[0].Delay);
      Exit;
    end;
    Payloads := nil;
    Delays := nil;
    SetLength(Payloads, Length(List));
    SetLength(Delays, Length(List));
    for I := 0 to High(List) do
    begin
      Payloads[I] := Connection.Prepare(EnvelopeToJson(List[I]));
      Delays[I] := List[I].Delay;
    end;
    Connection.Bulk(List[0].Queue, Payloads, Delays);
  except
    for I := 0 to High(List) do DropUnique(List[I]);
    raise;
  end;
end;

{ fills in connection, queue, uuid and deadline at dispatch time }
function Resolve(var Envelope: TJobEnvelope): TQueueConnection;
var
  Text: string;
begin
  Result := Queue.Connection(Envelope.Connection);
  Envelope.Connection := Result.Name;
  Envelope.Queue := Result.QueueOr(Envelope.Queue);
  Envelope.Uuid := Str.Uuid;
  if (Envelope.RetryUntil = 0) and (Envelope.RetryFor > 0) then Envelope.RetryUntil := QueueAfter(Envelope.RetryFor);
  if (Envelope.Context = '') and (CurrentScope <> nil) then
  begin
    Text := Context.Dehydrate;
    if Text <> '[]' then Envelope.Context := Text;
  end;
end;

procedure Send(Connection: TQueueConnection; const List: TJobEnvelopes; Mode: TCommitMode);
var
  Push: TCommitPush;
  Previous: TScope;
  I: Integer;
  Sent, Locked: Boolean;
begin
  Sent := (Mode = cmBefore) or ((Mode = cmDefault) and not Connection.AfterCommit) or (AfterCommitHook = nil);
  if Sent then
  begin
    PushNow(Connection, List);
    { queue in the app's database: a rollback takes the job with it, and the uniqueness lock (kept in the cache) must go too }
    if not Connection.Transactional or (AfterCommitHook = nil) then Exit;
    Locked := False;
    for I := 0 to High(List) do Locked := Locked or (List[I].UniqueOwner <> '');
    if not Locked then Exit;
  end;
  Previous := SwitchScope(RootScope);
  try
    Push := TCommitPush.Create;
  finally
    SwitchScope(Previous);
  end;
  Push.Connection := Connection;
  Push.Envelopes := List;
  Push.Sent := Sent;
  if AfterRollbackHook <> nil then AfterRollbackHook(@Push.Undo);
  AfterCommitHook(@Push.Run);
end;

function PushEnvelope(Envelope: TJobEnvelope): string;
var
  Connection: TQueueConnection;
  List: TJobEnvelopes;
begin
  Connection := Resolve(Envelope);
  if Queue.Faking(LookupType(Envelope.ClassName)) then
  begin
    Queue.Note(LookupType(Envelope.ClassName), Envelope);
    Exit(Envelope.Uuid);
  end;
  if not TakeUnique(Envelope) then Exit('');
  List := nil;
  SetLength(List, 1);
  List[0] := Envelope;
  Send(Connection, List, Envelope.Commit);
  Result := Envelope.Uuid;
end;

function TBus.Dispatch(Job: TJob): string;
begin
  if not Job.PrepareForDispatch then Exit('');
  Result := PushEnvelope(MakeEnvelope(Job));
end;

procedure TBus.DispatchSync(Job: TJob);
var
  Envelope: TJobEnvelope;
begin
  Job.ConnectionName := 'sync';
  Job.CommitMode := cmBefore;
  if not Job.PrepareForDispatch then Exit;
  Envelope := MakeEnvelope(Job);
  { the uniqueness lock belongs to the queue: here it always runs }
  Envelope.UniqueKey := '';
  PushEnvelope(Envelope);
end;

procedure TBus.DispatchAfterResponse(Job: TJob);
begin
  Job.ConnectionName := 'deferred';
  Job.CommitMode := cmBefore;
  Dispatch(Job);
end;

procedure TBus.Bulk(const Jobs: array of TJob);
var
  I, K, Last: Integer;
  Envelope: TJobEnvelope;
  Connection: TQueueConnection;
  Groups: array of record Connection: TQueueConnection; List: TJobEnvelopes; Count: Integer; Mode: TCommitMode; end;
begin
  Groups := nil;
  for I := 0 to High(Jobs) do
  begin
    if not Jobs[I].PrepareForDispatch then Continue;
    Envelope := MakeEnvelope(Jobs[I]);
    Connection := Resolve(Envelope);
    if Queue.Faking(Jobs[I].ClassType) then
    begin
      Queue.Note(Jobs[I].ClassType, Envelope);
      Continue;
    end;
    if not TakeUnique(Envelope) then Continue;
    Last := -1;
    for K := 0 to High(Groups) do
      if (Groups[K].Connection = Connection) and (Groups[K].List[0].Queue = Envelope.Queue) and (Groups[K].Mode = Envelope.Commit) then Last := K;
    if Last < 0 then
    begin
      SetLength(Groups, Length(Groups) + 1);
      Last := High(Groups);
      Groups[Last].Connection := Connection;
      Groups[Last].Mode := Envelope.Commit;
    end;
    if Groups[Last].Count = Length(Groups[Last].List) then SetLength(Groups[Last].List, Groups[Last].Count * 2 + 16);
    Groups[Last].List[Groups[Last].Count] := Envelope;
    Inc(Groups[Last].Count);
  end;
  for Last := 0 to High(Groups) do
  begin
    SetLength(Groups[Last].List, Groups[Last].Count);
    Send(Groups[Last].Connection, Groups[Last].List, Groups[Last].Mode);
  end;
end;
