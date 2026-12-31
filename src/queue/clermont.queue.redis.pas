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
    function FullKey(const AQueue: string): string;
  public
    { seconds the worker waits on redis for a new job; 0 = does its --sleep }
    BlockFor: Integer;
    constructor Create(ARedis: TRedis);
    function Prepare(const Payload: string): string; override;
    procedure Push(const Payload, AQueue: string; Delay: Int64); override;
    procedure Bulk(const AQueue: string; const Payloads: TStringArray; const Delays: array of Int64); override;
    function Pop(const AQueue: string; Index: Integer): TQueuedJob; override;
    function WaitForJob(const Queues: TStringArray): Boolean; override;
    function Remove(Job: TQueuedJob): Boolean; override;
    function Owns(Job: TQueuedJob): Boolean; override;
    function Release(Job: TQueuedJob; const Payload: string; Delay: Int64): Boolean; override;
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

function TRedisQueue.FullKey(const AQueue: string): string;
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
  Query: string;
begin
  Query := FullKey(AQueue);
  if Delay > 0 then FRedis.ZAdd(Query + ':delayed', QueueAfter(Delay), Payload)
  else FRedis.Eval(LuaPush, [Query, Query + ':notify'], [Payload]);
end;

procedure TRedisQueue.Bulk(const AQueue: string; const Payloads: TStringArray; const Delays: array of Int64);
var
  I, Count: Integer;
  List: TStringArray;
  Query: string;
begin
  Query := FullKey(AQueue);
  List := nil;
  Count := 0;
  for I := 0 to High(Payloads) do
  begin
    if Delays[I] > 0 then
    begin
      Push(Payloads[I], AQueue, Delays[I]);
      Continue;
    end;
    if Count = Length(List) then SetLength(List, Count * 2 + 16);
    List[Count] := Payloads[I];
    Inc(Count);
    if Count = 500 then
    begin
      SetLength(List, Count);
      FRedis.Eval(LuaBulk, [Query, Query + ':notify'], List);
      List := nil;
      Count := 0;
    end;
  end;
  SetLength(List, Count);
  if Count > 0 then FRedis.Eval(LuaBulk, [Query, Query + ':notify'], List);
end;

function TRedisQueue.Pop(const AQueue: string; Index: Integer): TQueuedJob;
var
  Query: string;
  Reply: TRedisReply;
  Count: Int64;
  Attempts: Int64;
  Json: TJson;
begin
  Query := FullKey(AQueue);
  Count := QueueNow;
  Reply := FRedis.Eval(LuaPop, [Query, Query + ':delayed', Query + ':reserved', Query + ':notify'],
    [IntToStr(Count), IntToStr(Count + RetryAfter), MoveBatch]);
  if Reply.IsNull then Exit(nil);
  Result := TQueuedJob.Create(Self, QueueOr(AQueue), '', Reply.Text, 1);
  Result.Reserved := Reply.Text;
  if (Result.Payload = nil) or (Result.Payload.Kind <> jkObject) then Exit;
  Json := Result.Payload.Find('attempts');
  if (Json <> nil) and Json.TryInt(Attempts) then Result.Attempts := Attempts;
  Json := Result.Payload.Find('id');
  if Json <> nil then Result.Id := Json.AsString;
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
  for I := 0 to High(Queues) do Names[I] := FullKey(Queues[I]) + ':notify';
  FRedis.BLPop(Names, BlockFor, Key, Value);
  Result := True;
end;

function TRedisQueue.Remove(Job: TQueuedJob): Boolean;
begin
  Result := FRedis.ZRem(FullKey(Job.Queue) + ':reserved', [Job.Reserved]) = 1;
end;

function TRedisQueue.Owns(Job: TQueuedJob): Boolean;
var
  Score: Double;
begin
  Result := FRedis.ZScore(FullKey(Job.Queue) + ':reserved', Job.Reserved, Score);
end;

function TRedisQueue.Release(Job: TQueuedJob; const Payload: string; Delay: Int64): Boolean;
var
  Query, When: string;
begin
  Query := FullKey(Job.Queue);
  When := '0';
  if Delay > 0 then When := IntToStr(QueueAfter(Delay));
  Result := FRedis.Eval(LuaRelease, [Query, Query + ':delayed', Query + ':reserved', Query + ':notify'], [Job.Reserved, Payload, When]).Int = 1;
end;

function TRedisQueue.Size(const AQueue: string): Int64;
var
  Query: string;
begin
  Query := FullKey(AQueue);
  Result := FRedis.Eval(LuaSize, [Query, Query + ':delayed', Query + ':reserved'], []).Int;
end;

function TRedisQueue.PendingSize(const AQueue: string): Int64;
begin
  Result := FRedis.LLen(FullKey(AQueue));
end;

function TRedisQueue.DelayedSize(const AQueue: string): Int64;
begin
  Result := FRedis.ZCard(FullKey(AQueue) + ':delayed');
end;

function TRedisQueue.ReservedSize(const AQueue: string): Int64;
begin
  Result := FRedis.ZCard(FullKey(AQueue) + ':reserved');
end;

function TRedisQueue.Clear(const AQueue: string): Int64;
var
  Query: string;
begin
  Query := FullKey(AQueue);
  Result := FRedis.Eval(LuaClear, [Query, Query + ':delayed', Query + ':reserved', Query + ':notify'], []).Int;
end;

function MakeQueue(const Name: string): TQueueConnection;
var
  Path, Connection: string;
  RedisQueue: TRedisQueue;
begin
  Path := 'queue.connections.' + Name + '.';
  Connection := Config(Path + 'connection', Env('REDIS_QUEUE_CONNECTION', 'default'));
  if Connection = 'default' then RedisQueue := TRedisQueue.Create(Redis) else RedisQueue := TRedisQueue.Create(Redis.Connection(Connection));
  RedisQueue.DefaultQueue := Config(Path + 'queue', Env('REDIS_QUEUE', 'default'));
  RedisQueue.RetryAfter := EnvInt('REDIS_QUEUE_RETRY_AFTER', 90);
  RedisQueue.BlockFor := ConfigInt(Path + 'block_for', EnvInt('REDIS_QUEUE_BLOCK_FOR', 0));
  Result := RedisQueue;
end;

initialization
  RegisterQueueDriver('redis', @MakeQueue);

end.
