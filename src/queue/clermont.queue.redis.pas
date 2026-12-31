{ Redis queue: queues:x (list), queues:x:delayed and queues:x:reserved (zsets)
  and queues:x:notify. Adding this unit to the app's uses enables the "redis" driver. }
unit Clermont.Queue.Redis;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Contracts, Clermont.Redis, Clermont.Queue;

type
  TRedisQueue = class(TQueueConnection)
  private
    FRedis: TRedis;
    function K(const AQueue: string): string;
  public
    { seconds the worker waits on redis for a new job; 0 = does its --sleep }
    BlockFor: Integer;
    constructor Create(ARedis: TRedis);
    function Prepare(const Payload: string): string; override;
    procedure Push(const Payload, AQueue: string; Delay: Int64); override;
    procedure Bulk(const AQueue: string; const Payloads: TStringArray; const Delays: array of Int64); override;
    function Pop(const AQueue: string; Index: Integer): TQueuedJob; override;
    function WaitForJob(const Queues: TStringArray): Boolean; override;
    function Remove(J: TQueuedJob): Boolean; override;
    function Owns(J: TQueuedJob): Boolean; override;
    function Release(J: TQueuedJob; const Payload: string; Delay: Int64): Boolean; override;
    function Size(const AQueue: string = ''): Int64; override;
    function PendingSize(const AQueue: string = ''): Int64; override;
    function DelayedSize(const AQueue: string = ''): Int64; override;
    function ReservedSize(const AQueue: string = ''): Int64; override;
    function Clear(const AQueue: string = ''): Int64; override;
  end;

implementation

uses
  Clermont.Json, Clermont.Support, Clermont.Config;

const
  LuaPush = 'redis.call(''rpush'', KEYS[1], ARGV[1]) redis.call(''rpush'', KEYS[2], 1)';
  LuaBulk =
    'for i = 1, #ARGV do redis.call(''rpush'', KEYS[1], ARGV[i]) redis.call(''rpush'', KEYS[2], 1) end';
  { Moves due delayed jobs and expired reservations and takes the next one, in a single round trip.
    KEYS: queue, delayed, reserved, notify. ARGV: now, reservation expiry, how many to move at a time.
    The attempt count only changes the start of the text; a text with a different field order goes through cjson.
    Unreadable text is reserved as is, for the worker to bury }
  LuaPop =
    'for _, from in ipairs({KEYS[2], KEYS[3]}) do ' +
    '  local val = redis.call(''zrangebyscore'', from, ''-inf'', ARGV[1], ''limit'', 0, ARGV[3]) ' +
    '  for i = 1, #val do ' +
    '    redis.call(''zrem'', from, val[i]) ' +
    '    redis.call(''rpush'', KEYS[1], val[i]) ' +
    '    redis.call(''rpush'', KEYS[4], 1) ' +
    '  end ' +
    'end ' +
    'local job = redis.call(''lpop'', KEYS[1]) ' +
    'if not job then return false end ' +
    'redis.call(''lpop'', KEYS[4]) ' +
    'local reserved = job ' +
    'local a, b, n = string.find(job, ''^{"attempts":(%d+),'') ' +
    'if a then ' +
    '  reserved = ''{"attempts":'' .. string.format(''%d'', tonumber(n) + 1) .. '','' .. string.sub(job, b + 1) ' +
    'else ' +
    '  local ok, t = pcall(cjson.decode, job) ' +
    '  if ok and type(t) == ''table'' then ' +
    '    t[''attempts''] = (tonumber(t[''attempts'']) or 0) + 1 ' +
    '    reserved = cjson.encode(t) ' +
    '  end ' +
    'end ' +
    'redis.call(''zadd'', KEYS[3], ARGV[2], reserved) ' +
    'return reserved';
  { releases only if the reservation still belongs to this attempt. KEYS: queue, delayed, reserved, notify. ARGV: reserved, new, when }
  LuaRelease =
    'if redis.call(''zrem'', KEYS[3], ARGV[1]) == 0 then return 0 end ' +
    'if ARGV[3] == ''0'' then ' +
    '  redis.call(''rpush'', KEYS[1], ARGV[2]) redis.call(''rpush'', KEYS[4], 1) ' +
    'else redis.call(''zadd'', KEYS[2], ARGV[3], ARGV[2]) end ' +
    'return 1';
  LuaSize = 'return redis.call(''llen'', KEYS[1]) + redis.call(''zcard'', KEYS[2]) + redis.call(''zcard'', KEYS[3])';
  LuaClear =
    'local size = redis.call(''llen'', KEYS[1]) + redis.call(''zcard'', KEYS[2]) + redis.call(''zcard'', KEYS[3]) ' +
    'redis.call(''del'', KEYS[1], KEYS[2], KEYS[3], KEYS[4]) return size';
  MoveBatch = '500';

constructor TRedisQueue.Create(ARedis: TRedis);
begin
  FRedis := ARedis;
end;

function TRedisQueue.K(const AQueue: string): string;
begin
  Result := 'queues:' + QueueOr(AQueue);
end;

{ attempts first, for the Lua; id makes the text unique, because a zset does not keep duplicates }
function TRedisQueue.Prepare(const Payload: string): string;
begin
  Result := '{"attempts":0,"id":"' + Str.Random(32) + '",' + Copy(Payload, 2, MaxInt);
end;

procedure TRedisQueue.Push(const Payload, AQueue: string; Delay: Int64);
var
  Q: string;
begin
  Q := K(AQueue);
  if Delay > 0 then FRedis.ZAdd(Q + ':delayed', QueueAfter(Delay), Payload)
  else FRedis.Eval(LuaPush, [Q, Q + ':notify'], [Payload]);
end;

procedure TRedisQueue.Bulk(const AQueue: string; const Payloads: TStringArray; const Delays: array of Int64);
var
  I, N: Integer;
  List: TStringArray;
  Q: string;
begin
  Q := K(AQueue);
  List := nil;
  N := 0;
  for I := 0 to High(Payloads) do
  begin
    if Delays[I] > 0 then
    begin
      Push(Payloads[I], AQueue, Delays[I]);
      Continue;
    end;
    if N = Length(List) then SetLength(List, N * 2 + 16);
    List[N] := Payloads[I];
    Inc(N);
    if N = 500 then
    begin
      SetLength(List, N);
      FRedis.Eval(LuaBulk, [Q, Q + ':notify'], List);
      List := nil;
      N := 0;
    end;
  end;
  SetLength(List, N);
  if N > 0 then FRedis.Eval(LuaBulk, [Q, Q + ':notify'], List);
end;

function TRedisQueue.Pop(const AQueue: string; Index: Integer): TQueuedJob;
var
  Q: string;
  R: TRedisReply;
  N: Int64;
  A: Int64;
  J: TJson;
begin
  Q := K(AQueue);
  N := QueueNow;
  R := FRedis.Eval(LuaPop, [Q, Q + ':delayed', Q + ':reserved', Q + ':notify'],
    [IntToStr(N), IntToStr(N + RetryAfter), MoveBatch]);
  if R.IsNull then Exit(nil);
  Result := TQueuedJob.Create(Self, QueueOr(AQueue), '', R.Text, 1);
  Result.Reserved := R.Text;
  if (Result.Payload = nil) or (Result.Payload.Kind <> jkObject) then Exit;
  J := Result.Payload.Find('attempts');
  if (J <> nil) and J.TryInt(A) then Result.Attempts := A;
  J := Result.Payload.Find('id');
  if J <> nil then Result.Id := J.AsString;
end;

function TRedisQueue.WaitForJob(const Queues: TStringArray): Boolean;
var
  Names: TStringArray;
  I: Integer;
  Key, Value: string;
begin
  if BlockFor <= 0 then Exit(False);
  Names := nil;
  SetLength(Names, Length(Queues));
  for I := 0 to High(Queues) do Names[I] := K(Queues[I]) + ':notify';
  FRedis.BLPop(Names, BlockFor, Key, Value);
  Result := True;
end;

function TRedisQueue.Remove(J: TQueuedJob): Boolean;
begin
  Result := FRedis.ZRem(K(J.Queue) + ':reserved', [J.Reserved]) = 1;
end;

function TRedisQueue.Owns(J: TQueuedJob): Boolean;
var
  Score: Double;
begin
  Result := FRedis.ZScore(K(J.Queue) + ':reserved', J.Reserved, Score);
end;

function TRedisQueue.Release(J: TQueuedJob; const Payload: string; Delay: Int64): Boolean;
var
  Q, When: string;
begin
  Q := K(J.Queue);
  When := '0';
  if Delay > 0 then When := IntToStr(QueueAfter(Delay));
  Result := FRedis.Eval(LuaRelease, [Q, Q + ':delayed', Q + ':reserved', Q + ':notify'], [J.Reserved, Payload, When]).Int = 1;
end;

function TRedisQueue.Size(const AQueue: string): Int64;
var
  Q: string;
begin
  Q := K(AQueue);
  Result := FRedis.Eval(LuaSize, [Q, Q + ':delayed', Q + ':reserved'], []).Int;
end;

function TRedisQueue.PendingSize(const AQueue: string): Int64;
begin
  Result := FRedis.LLen(K(AQueue));
end;

function TRedisQueue.DelayedSize(const AQueue: string): Int64;
begin
  Result := FRedis.ZCard(K(AQueue) + ':delayed');
end;

function TRedisQueue.ReservedSize(const AQueue: string): Int64;
begin
  Result := FRedis.ZCard(K(AQueue) + ':reserved');
end;

function TRedisQueue.Clear(const AQueue: string): Int64;
var
  Q: string;
begin
  Q := K(AQueue);
  Result := FRedis.Eval(LuaClear, [Q, Q + ':delayed', Q + ':reserved', Q + ':notify'], []).Int;
end;

function MakeQueue(const Name: string): TQueueConnection;
var
  P, C: string;
  Q: TRedisQueue;
begin
  P := 'queue.connections.' + Name + '.';
  C := Config(P + 'connection', Env('REDIS_QUEUE_CONNECTION', 'default'));
  if C = 'default' then Q := TRedisQueue.Create(Redis) else Q := TRedisQueue.Create(Redis.Connection(C));
  Q.DefaultQueue := Config(P + 'queue', Env('REDIS_QUEUE', 'default'));
  Q.RetryAfter := EnvInt('REDIS_QUEUE_RETRY_AFTER', 90);
  Q.BlockFor := ConfigInt(P + 'block_for', EnvInt('REDIS_QUEUE_BLOCK_FOR', 0));
  Result := Q;
end;

initialization
  RegisterQueueDriver('redis', @MakeQueue);

end.
