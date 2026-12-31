{ The job as JSON, and the lock of unique jobs. Part of Clermont.Queue }

{ ---------- envelope ---------- }

function MakeEnvelope(Job: TJob): TJobEnvelope;
var
  Limit: TDateTime;
begin
  if LookupType(Job.ClassName) <> Job.ClassType then
    raise EQueue.CreateFmt('%s is not registered: call RegisterJob([%0:s]) in the initialization section of the unit', [Job.ClassName]);
  Result := Default(TJobEnvelope);
  Result.ClassName := Job.ClassName;
  Result.DisplayName := Job.DisplayName;
  Result.Command := SerializeObject(Job);
  if Job.FEncrypted then Result.Command := Crypt.Encrypt(Result.Command);
  Result.Connection := Job.ConnectionName;
  Result.Queue := Job.QueueName;
  Result.Delay := Job.DelaySeconds;
  Result.Tries := Job.Tries;
  Result.MaxExceptions := Job.MaxExceptions;
  Result.Timeout := Job.Timeout;
  Result.Backoff := JoinInts(Job.Backoff);
  Result.RetryFor := Job.RetryFor;
  Limit := Job.RetryUntil;
  if Limit <> 0 then Result.RetryUntil := Carbon.FromDateTime(Limit).Timestamp;
  Result.FailOnTimeout := Job.FailOnTimeout;
  Result.DeleteWhenMissingModels := Job.DeleteWhenMissingModels;
  Result.Commit := Job.CommitMode;
  Result.BatchId := Job.BatchId;
  Result.BatchCounted := Job.FBatchCounted;
  if Job.FUnique then
  begin
    Result.UniqueKey := 'clermont_unique_job:' + Result.DisplayName + ':' + Job.UniqueId;
    Result.UniqueVia := Job.UniqueVia;
    Result.UniqueFor := Job.UniqueFor;
    Result.UniqueUntil := Job.FUniqueUntil;
  end;
  Queue.RouteOf(Job.ClassType, Result);
end;

{ the job contents; internal data goes in "fw". Command and Chain are strings: the redis Lua rewrites
  numbers and empty lists, but does not touch what is inside a string }
function EnvelopeToJson(const E: TJobEnvelope): string;
var
  W: TJsonWriter;

  procedure Text(const Key, Value: string);
  begin
    if Value = '' then Exit;
    W.Add(',"' + Key + '":');
    W.Text(Value);
  end;

  procedure IntOrNull(const Key: string; Value: Int64; Present: Boolean);
  begin
    W.Add(',"' + Key + '":');
    if Present then W.Int(Value) else W.Null;
  end;

  procedure Bool(const Key: string; Value: Boolean);
  begin
    W.Add(',"' + Key + '":' + BoolToStr(Value, 'true', 'false'));
  end;

begin
  W.Len := 0;
  W.Buf := '';
  SetLength(W.Buf, 1024 + Length(E.Command) + Length(E.Chain));
  W.Add('{"uuid":');
  W.Text(E.Uuid);
  W.Add(',"displayName":');
  W.Text(E.DisplayName);
  W.Add(',"job":"Clermont.Queue@call"');
  IntOrNull('maxTries', E.Tries, E.Tries >= 0);
  IntOrNull('maxExceptions', E.MaxExceptions, E.MaxExceptions > 0);
  Bool('failOnTimeout', E.FailOnTimeout);
  W.Add(',"backoff":');
  if E.Backoff = '' then W.Null else W.Text(E.Backoff);
  IntOrNull('timeout', E.Timeout, E.Timeout >= 0);
  IntOrNull('retryUntil', E.RetryUntil, E.RetryUntil > 0);
  Bool('deleteWhenMissingModels', E.DeleteWhenMissingModels);
  W.Add(',"data":{"commandName":');
  W.Text(E.ClassName);
  W.Add(',"command":');
  W.Text(E.Command);
  Text('batchId', E.BatchId);
  W.Add('},"createdAt":');
  W.Int(QueueNow);
  IntOrNull('delay', E.Delay, E.Delay > 0);
  W.Add(',"fw":{"v":1');
  if not E.BatchCounted then Bool('callback', True);
  Text('connection', E.Connection);
  Text('queue', E.Queue);
  if E.RetryFor > 0 then IntOrNull('retryFor', E.RetryFor, True);
  if E.Commit <> cmDefault then IntOrNull('commit', Ord(E.Commit), True);
  Text('uniqueKey', E.UniqueKey);
  Text('uniqueOwner', E.UniqueOwner);
  Text('uniqueVia', E.UniqueVia);
  if E.UniqueFor > 0 then IntOrNull('uniqueFor', E.UniqueFor, True);
  if E.UniqueUntil then Bool('uniqueUntil', True);
  Text('chain', E.Chain);
  Text('chainConnection', E.ChainConnection);
  Text('chainQueue', E.ChainQueue);
  Text('chainCatch', E.ChainCatch);
  Text('context', E.Context);
  if E.Exceptions > 0 then IntOrNull('exceptions', E.Exceptions, True);
  W.Add('}}');
  Result := W.Done;
end;

function EnvelopeFromJson(J: TJson): TJobEnvelope;

  function Text(From: TJson; const Key: string): string;
  var
    V: TJson;
  begin
    Result := '';
    if From = nil then Exit;
    V := From.Find(Key);
    if (V <> nil) and (V.Kind = jkString) then Result := V.AsString;
  end;

  function Int(From: TJson; const Key: string; Default: Int64): Int64;
  var
    V: TJson;
  begin
    Result := Default;
    if From = nil then Exit;
    V := From.Find(Key);
    if (V <> nil) and (V.Kind = jkNumber) and not V.TryInt(Result) then Result := Default;
  end;

  function Bool(From: TJson; const Key: string): Boolean;
  var
    V: TJson;
  begin
    Result := False;
    if From = nil then Exit;
    V := From.Find(Key);
    Result := (V <> nil) and (V.Kind = jkBool) and V.AsBool;
  end;

var
  Data, Fw: TJson;
begin
  Result := Default(TJobEnvelope);
  Data := J.Find('data');
  Fw := J.Find('fw');
  Result.Uuid := Text(J, 'uuid');
  Result.DisplayName := Text(J, 'displayName');
  Result.ClassName := Text(Data, 'commandName');
  Result.Command := Text(Data, 'command');
  Result.BatchId := Text(Data, 'batchId');
  Result.Tries := Int(J, 'maxTries', -1);
  Result.MaxExceptions := Int(J, 'maxExceptions', 0);
  Result.FailOnTimeout := Bool(J, 'failOnTimeout');
  Result.Backoff := Text(J, 'backoff');
  Result.Timeout := Int(J, 'timeout', -1);
  Result.RetryUntil := Int(J, 'retryUntil', 0);
  Result.DeleteWhenMissingModels := Bool(J, 'deleteWhenMissingModels');
  Result.Delay := Int(J, 'delay', 0);
  Result.BatchCounted := not Bool(Fw, 'callback');
  Result.Connection := Text(Fw, 'connection');
  Result.Queue := Text(Fw, 'queue');
  Result.RetryFor := Int(Fw, 'retryFor', 0);
  Result.Commit := TCommitMode(Int(Fw, 'commit', 0) and 3);
  Result.UniqueKey := Text(Fw, 'uniqueKey');
  Result.UniqueOwner := Text(Fw, 'uniqueOwner');
  Result.UniqueVia := Text(Fw, 'uniqueVia');
  Result.UniqueFor := Int(Fw, 'uniqueFor', 0);
  Result.UniqueUntil := Bool(Fw, 'uniqueUntil');
  Result.Chain := Text(Fw, 'chain');
  Result.ChainConnection := Text(Fw, 'chainConnection');
  Result.ChainQueue := Text(Fw, 'chainQueue');
  Result.ChainCatch := Text(Fw, 'chainCatch');
  Result.Context := Text(Fw, 'context');
  Result.Exceptions := Int(Fw, 'exceptions', 0);
end;

{ sets the batch on the envelope and on all those that follow it in the chain }
procedure AssignBatch(var E: TJobEnvelope; const BatchId: string);
var
  C: TJson;
  Item: TJobEnvelope;
  S: string;
begin
  E.BatchId := BatchId;
  if E.Chain = '' then Exit;
  S := '';
  C := ParseJson(E.Chain).First;
  while C <> nil do
  begin
    Item := EnvelopeFromJson(C);
    AssignBatch(Item, BatchId);
    if S <> '' then S := S + ',';
    S := S + EnvelopeToJson(Item);
    C := C.Next;
  end;
  E.Chain := '[' + S + ']';
end;

{ ---------- uniqueness ---------- }

function UniqueStore(const E: TJobEnvelope): TCacheStore;
begin
  if E.UniqueVia = '' then Result := Cache.Driver else Result := Cache.Store(E.UniqueVia).Driver;
end;

function TakeUnique(var E: TJobEnvelope): Boolean;
begin
  { uniqueness does not apply to batch jobs }
  if (E.UniqueKey = '') or (E.BatchId <> '') then Exit(True);
  { in this process's memory, the worker could not release the lock: the second dispatch would never get in again }
  if (UniqueStore(E) is TArrayStore) and not Queue.Connection(E.Connection).Immediate then
    raise EQueue.CreateFmt('%s is unique, and the worker cannot see the "array" cache. Use CACHE_STORE=file, database or redis, or UniqueVia',
      [E.DisplayName]);
  E.UniqueOwner := Str.Random(24);
  Result := UniqueStore(E).Acquire(E.UniqueKey, E.UniqueOwner, E.UniqueFor);
end;

procedure DropUnique(const E: TJobEnvelope);
begin
  if E.UniqueOwner = '' then Exit;
  try
    UniqueStore(E).Release(E.UniqueKey, E.UniqueOwner);
  except
    on X: Exception do Report(X);
  end;
end;
