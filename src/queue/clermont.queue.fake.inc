{ The queue in tests: Queue.Fake and its assertions. Part of Clermont.Queue }

{ ---------- tests ---------- }

procedure TQueueManager.Fake;
begin
  Fake([]);
end;

procedure TQueueManager.Fake(const List: array of TJobClass);
var
  I: Integer;
begin
  Restore;
  SetLength(FFakeOnly, Length(List));
  for I := 0 to High(List) do FFakeOnly[I] := List[I];
  FFaking := True;
end;

procedure TQueueManager.Restore;
begin
  FFaking := False;
  FFakeOnly := nil;
  FPushed := nil;
  FPushedCount := 0;
  FFakeBatches := nil;
end;

function TQueueManager.Faking(C: TClass): Boolean;
var
  I: Integer;
begin
  Result := FFaking;
  if not Result or (FFakeOnly = nil) then Exit;
  for I := 0 to High(FFakeOnly) do
    if C = TClass(FFakeOnly[I]) then Exit;
  Result := False;
end;

procedure TQueueManager.Note(C: TClass; const E: TJobEnvelope);
begin
  EnterCriticalSection(FLock);
  if FPushedCount = Length(FPushed) then SetLength(FPushed, FPushedCount * 2 + 16);
  FPushed[FPushedCount].Cls := C;
  FPushed[FPushedCount].Envelope := E;
  Inc(FPushedCount);
  LeaveCriticalSection(FLock);
end;

procedure TQueueManager.NoteBatch(const Name: string; Count: Integer);
begin
  EnterCriticalSection(FLock);
  SetLength(FFakeBatches, Length(FFakeBatches) + 1);
  FFakeBatches[High(FFakeBatches)].Name := Name;
  FFakeBatches[High(FFakeBatches)].Count := Count;
  LeaveCriticalSection(FLock);
end;

function TQueueManager.Matching(C: TJobClass): Integer;
var
  I: Integer;
begin
  Expect(FFaking, 'Call Queue.Fake first');
  Result := 0;
  for I := 0 to FPushedCount - 1 do
    if FPushed[I].Cls = TClass(C) then Inc(Result);
end;

function TQueueManager.Pushed(C: TJobClass): TManagedList;
var
  I: Integer;
begin
  Matching(C);
  Result := TManagedList.Create;
  for I := 0 to FPushedCount - 1 do
    if FPushed[I].Cls = TClass(C) then Result.Add(RestoreJob(FPushed[I].Envelope));
end;

procedure TQueueManager.AssertPushed(C: TJobClass; Times: Integer);
var
  N: Integer;
begin
  N := Matching(C);
  if Times < 0 then Expect(N > 0, C.ClassName + ' was not queued')
  else Expect(N = Times, Format('%s was queued %d time(s), not %d', [C.ClassName, N, Times]));
end;

procedure TQueueManager.AssertPushed(C: TJobClass; const Values: array of TJsonValue);
var
  I: Integer;
begin
  AssertPushed(C);
  for I := 0 to FPushedCount - 1 do
    if (FPushed[I].Cls = TClass(C)) and (FPushed[I].Envelope.Command[1] = '{') and
      DataMatches(FPushed[I].Envelope.Command, Values) then Exit;
  Expect(False, C.ClassName + ' was queued, but not with these values');
end;

procedure TQueueManager.AssertPushedOn(const QueueName: string; C: TJobClass);
var
  I: Integer;
begin
  AssertPushed(C);
  for I := 0 to FPushedCount - 1 do
    if (FPushed[I].Cls = TClass(C)) and (FPushed[I].Envelope.Queue = QueueName) then Exit;
  Expect(False, C.ClassName + ' was not pushed to queue ' + QueueName);
end;

procedure TQueueManager.AssertNotPushed(C: TJobClass);
begin
  Expect(Matching(C) = 0, C.ClassName + ' was queued');
end;

procedure TQueueManager.AssertNothingPushed;
begin
  AssertCount(0);
end;

procedure TQueueManager.AssertCount(Count: Integer);
begin
  Expect(FFaking, 'Call Queue.Fake first');
  Expect(FPushedCount = Count, Format('%d job(s) were queued, not %d', [FPushedCount, Count]));
end;

function ChainNames(const E: TJobEnvelope): string;
var
  C: TJson;
begin
  Result := E.ClassName;
  if E.Chain = '' then Exit;
  C := ParseJson(E.Chain).First;
  while C <> nil do
  begin
    Result := Result + ' -> ' + EnvelopeFromJson(C).ClassName;
    C := C.Next;
  end;
end;

procedure TBus.AssertChained(const Classes: array of TJobClass);
var
  I: Integer;
  Want: string;
begin
  Expect(Manager.FFaking, 'Call Queue.Fake first');
  Want := '';
  for I := 0 to High(Classes) do
  begin
    if I > 0 then Want := Want + ' -> ';
    Want := Want + Classes[I].ClassName;
  end;
  for I := 0 to Manager.FPushedCount - 1 do
    if ChainNames(Manager.FPushed[I].Envelope) = Want then Exit;
  Expect(False, 'No chain ' + Want);
end;

procedure TBus.AssertDispatchedWithoutChain(C: TJobClass);
var
  I: Integer;
begin
  Manager.AssertPushed(C);
  for I := 0 to Manager.FPushedCount - 1 do
    if (Manager.FPushed[I].Cls = TClass(C)) and (Manager.FPushed[I].Envelope.Chain = '') then Exit;
  Expect(False, C.ClassName + ' was dispatched with a chain');
end;

procedure TBus.AssertBatched(const Name: string; JobCount: Integer);
var
  I: Integer;
begin
  Expect(Manager.FFaking, 'Call Queue.Fake first');
  for I := 0 to High(Manager.FFakeBatches) do
    if (Manager.FFakeBatches[I].Name = Name) and (Manager.FFakeBatches[I].Count = JobCount) then Exit;
  Expect(False, Format('No batch "%s" with %d job(s)', [Name, JobCount]));
end;

procedure TBus.AssertBatchCount(Count: Integer);
begin
  Expect(Manager.FFaking, 'Call Queue.Fake first');
  Expect(Length(Manager.FFakeBatches) = Count, Format('There were %d batch(es), not %d', [Length(Manager.FFakeBatches), Count]));
end;

procedure TBus.AssertNothingBatched;
begin
  AssertBatchCount(0);
end;
