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

function TQueueManager.Faking(ClassRef: TClass): Boolean;
var
  I: Integer;
begin
  Result := FFaking;
  if not Result or (FFakeOnly = nil) then Exit;
  for I := 0 to High(FFakeOnly) do
    if ClassRef = TClass(FFakeOnly[I]) then Exit;
  Result := False;
end;

procedure TQueueManager.Note(ClassRef: TClass; const Envelope: TJobEnvelope);
begin
  EnterCriticalSection(FLock);
  if FPushedCount = Length(FPushed) then SetLength(FPushed, FPushedCount * 2 + 16);
  FPushed[FPushedCount].Cls := ClassRef;
  FPushed[FPushedCount].Envelope := Envelope;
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

function TQueueManager.Matching(Job: TJobClass): Integer;
var
  I: Integer;
begin
  Expect(FFaking, 'Call Queue.Fake first');
  Result := 0;
  for I := 0 to FPushedCount - 1 do
    if FPushed[I].Cls = TClass(Job) then Inc(Result);
end;

function TQueueManager.Pushed(Job: TJobClass): TManagedList;
var
  I: Integer;
begin
  Matching(Job);
  Result := TManagedList.Create;
  for I := 0 to FPushedCount - 1 do
    if FPushed[I].Cls = TClass(Job) then Result.Add(RestoreJob(FPushed[I].Envelope));
end;

procedure TQueueManager.AssertPushed(Job: TJobClass; Times: Integer);
var
  Count: Integer;
begin
  Count := Matching(Job);
  if Times < 0 then Expect(Count > 0, Job.ClassName + ' was not queued')
  else Expect(Count = Times, Format('%s was queued %d time(s), not %d', [Job.ClassName, Count, Times]));
end;

procedure TQueueManager.AssertPushed(Job: TJobClass; const Values: array of TJsonValue);
var
  I: Integer;
begin
  AssertPushed(Job);
  for I := 0 to FPushedCount - 1 do
    if (FPushed[I].Cls = TClass(Job)) and (FPushed[I].Envelope.Command[1] = '{') and
      DataMatches(FPushed[I].Envelope.Command, Values) then Exit;
  Expect(False, Job.ClassName + ' was queued, but not with these values');
end;

procedure TQueueManager.AssertPushedOn(const QueueName: string; Job: TJobClass);
var
  I: Integer;
begin
  AssertPushed(Job);
  for I := 0 to FPushedCount - 1 do
    if (FPushed[I].Cls = TClass(Job)) and (FPushed[I].Envelope.Queue = QueueName) then Exit;
  Expect(False, Job.ClassName + ' was not pushed to queue ' + QueueName);
end;

procedure TQueueManager.AssertNotPushed(Job: TJobClass);
begin
  Expect(Matching(Job) = 0, Job.ClassName + ' was queued');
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

function ChainNames(const Envelope: TJobEnvelope): string;
var
  Child: TJson;
begin
  Result := Envelope.ClassName;
  if Envelope.Chain = '' then Exit;
  Child := ParseJson(Envelope.Chain).First;
  while Child <> nil do
  begin
    Result := Result + ' -> ' + EnvelopeFromJson(Child).ClassName;
    Child := Child.Next;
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

procedure TBus.AssertDispatchedWithoutChain(Job: TJobClass);
var
  I: Integer;
begin
  Manager.AssertPushed(Job);
  for I := 0 to Manager.FPushedCount - 1 do
    if (Manager.FPushed[I].Cls = TClass(Job)) and (Manager.FPushed[I].Envelope.Chain = '') then Exit;
  Expect(False, Job.ClassName + ' was dispatched with a chain');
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
