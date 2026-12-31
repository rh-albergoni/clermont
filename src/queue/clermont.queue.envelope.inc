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
function EnvelopeToJson(const Envelope: TJobEnvelope): string;
var
  Writer: TJsonWriter;

  procedure Text(const Key, Value: string);
  begin
    if Value = '' then Exit;
    Writer.Add(',"' + Key + '":');
    Writer.Text(Value);
  end;

  procedure IntOrNull(const Key: string; Value: Int64; Present: Boolean);
  begin
    Writer.Add(',"' + Key + '":');
    if Present then Writer.Int(Value) else Writer.Null;
  end;

  procedure Bool(const Key: string; Value: Boolean);
  begin
    Writer.Add(',"' + Key + '":' + BoolToStr(Value, 'true', 'false'));
  end;

begin
  Writer.Len := 0;
  Writer.Buf := '';
  SetLength(Writer.Buf, 1024 + Length(Envelope.Command) + Length(Envelope.Chain));
  Writer.Add('{"uuid":');
  Writer.Text(Envelope.Uuid);
  Writer.Add(',"displayName":');
  Writer.Text(Envelope.DisplayName);
  Writer.Add(',"job":"Clermont.Queue@call"');
  IntOrNull('maxTries', Envelope.Tries, Envelope.Tries >= 0);
  IntOrNull('maxExceptions', Envelope.MaxExceptions, Envelope.MaxExceptions > 0);
  Bool('failOnTimeout', Envelope.FailOnTimeout);
  Writer.Add(',"backoff":');
  if Envelope.Backoff = '' then Writer.Null else Writer.Text(Envelope.Backoff);
  IntOrNull('timeout', Envelope.Timeout, Envelope.Timeout >= 0);
  IntOrNull('retryUntil', Envelope.RetryUntil, Envelope.RetryUntil > 0);
  Bool('deleteWhenMissingModels', Envelope.DeleteWhenMissingModels);
  Writer.Add(',"data":{"commandName":');
  Writer.Text(Envelope.ClassName);
  Writer.Add(',"command":');
  Writer.Text(Envelope.Command);
  Text('batchId', Envelope.BatchId);
  Writer.Add('},"createdAt":');
  Writer.Int(QueueNow);
  IntOrNull('delay', Envelope.Delay, Envelope.Delay > 0);
  Writer.Add(',"fw":{"v":1');
  if not Envelope.BatchCounted then Bool('callback', True);
  Text('connection', Envelope.Connection);
  Text('queue', Envelope.Queue);
  if Envelope.RetryFor > 0 then IntOrNull('retryFor', Envelope.RetryFor, True);
  if Envelope.Commit <> cmDefault then IntOrNull('commit', Ord(Envelope.Commit), True);
  Text('uniqueKey', Envelope.UniqueKey);
  Text('uniqueOwner', Envelope.UniqueOwner);
  Text('uniqueVia', Envelope.UniqueVia);
  if Envelope.UniqueFor > 0 then IntOrNull('uniqueFor', Envelope.UniqueFor, True);
  if Envelope.UniqueUntil then Bool('uniqueUntil', True);
  Text('chain', Envelope.Chain);
  Text('chainConnection', Envelope.ChainConnection);
  Text('chainQueue', Envelope.ChainQueue);
  Text('chainCatch', Envelope.ChainCatch);
  Text('context', Envelope.Context);
  if Envelope.Exceptions > 0 then IntOrNull('exceptions', Envelope.Exceptions, True);
  Writer.Add('}}');
  Result := Writer.Done;
end;

function EnvelopeFromJson(Json: TJson): TJobEnvelope;

  function Text(From: TJson; const Key: string): string;
  var
    Value: TJson;
  begin
    Result := '';
    if From = nil then Exit;
    Value := From.Find(Key);
    if (Value <> nil) and (Value.Kind = jkString) then Result := Value.AsString;
  end;

  function Int(From: TJson; const Key: string; Default: Int64): Int64;
  var
    Value: TJson;
  begin
    Result := Default;
    if From = nil then Exit;
    Value := From.Find(Key);
    if (Value <> nil) and (Value.Kind = jkNumber) and not Value.TryInt(Result) then Result := Default;
  end;

  function Bool(From: TJson; const Key: string): Boolean;
  var
    Value: TJson;
  begin
    Result := False;
    if From = nil then Exit;
    Value := From.Find(Key);
    Result := (Value <> nil) and (Value.Kind = jkBool) and Value.AsBool;
  end;

var
  Data, Fw: TJson;
begin
  Result := Default(TJobEnvelope);
  Data := Json.Find('data');
  Fw := Json.Find('fw');
  Result.Uuid := Text(Json, 'uuid');
  Result.DisplayName := Text(Json, 'displayName');
  Result.ClassName := Text(Data, 'commandName');
  Result.Command := Text(Data, 'command');
  Result.BatchId := Text(Data, 'batchId');
  Result.Tries := Int(Json, 'maxTries', -1);
  Result.MaxExceptions := Int(Json, 'maxExceptions', 0);
  Result.FailOnTimeout := Bool(Json, 'failOnTimeout');
  Result.Backoff := Text(Json, 'backoff');
  Result.Timeout := Int(Json, 'timeout', -1);
  Result.RetryUntil := Int(Json, 'retryUntil', 0);
  Result.DeleteWhenMissingModels := Bool(Json, 'deleteWhenMissingModels');
  Result.Delay := Int(Json, 'delay', 0);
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
procedure AssignBatch(var Envelope: TJobEnvelope; const BatchId: string);
var
  Child: TJson;
  Item: TJobEnvelope;
  Text: string;
begin
  Envelope.BatchId := BatchId;
  if Envelope.Chain = '' then Exit;
  Text := '';
  Child := ParseJson(Envelope.Chain).First;
  while Child <> nil do
  begin
    Item := EnvelopeFromJson(Child);
    AssignBatch(Item, BatchId);
    if Text <> '' then Text := Text + ',';
    Text := Text + EnvelopeToJson(Item);
    Child := Child.Next;
  end;
  Envelope.Chain := '[' + Text + ']';
end;

{ ---------- uniqueness ---------- }

function UniqueStore(const Envelope: TJobEnvelope): TCacheStore;
begin
  if Envelope.UniqueVia = '' then Result := Cache.Driver else Result := Cache.Store(Envelope.UniqueVia).Driver;
end;

function TakeUnique(var Envelope: TJobEnvelope): Boolean;
begin
  { uniqueness does not apply to batch jobs }
  if (Envelope.UniqueKey = '') or (Envelope.BatchId <> '') then Exit(True);
  { in this process's memory, the worker could not release the lock: the second dispatch would never get in again }
  if (UniqueStore(Envelope) is TArrayStore) and not Queue.Connection(Envelope.Connection).Immediate then
    raise EQueue.CreateFmt('%s is unique, and the worker cannot see the "array" cache. Use CACHE_STORE=file, database or redis, or UniqueVia',
      [Envelope.DisplayName]);
  Envelope.UniqueOwner := Str.Random(24);
  Result := UniqueStore(Envelope).Acquire(Envelope.UniqueKey, Envelope.UniqueOwner, Envelope.UniqueFor);
end;

procedure DropUnique(const Envelope: TJobEnvelope);
begin
  if Envelope.UniqueOwner = '' then Exit;
  try
    UniqueStore(Envelope).Release(Envelope.UniqueKey, Envelope.UniqueOwner);
  except
    on Failure: Exception do Report(Failure);
  end;
end;
