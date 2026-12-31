{ Clermont.Cache (array, file, database, redis, null), locks, tags, Remember/Flexible and Clermont.RateLimiter.
  Redis on port 18211; database fw_infra. }
program test_cache;

{$mode objfpc}{$H+}

uses
  {$ifdef unix}cthreads,{$endif} SysUtils, Classes, Process, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Support, Clermont.Db, Clermont.Db.MySql,
  Clermont.Redis, Clermont.Cache, Clermont.Cache.Database, Clermont.RateLimiter, InfraKit;

type
  TOwner = class(TManaged)
  public
    Calls: Integer;
    function Load: TCacheValue;
    function Failure: TCacheValue;
    function WithArg(const Arg: TCacheValue): TCacheValue;
    procedure InsideLock;
  end;

var
  Dir, Current: string;
  Server: TProcess;
  Calculations, Inside, MaxInside, Wins, Errors: Integer;

function TOwner.Load: TCacheValue;
begin
  Inc(Calls);
  Result := 'v' + IntToStr(Calls);
end;

function TOwner.Failure: TCacheValue;
begin
  raise Exception.Create('failed');
end;

function TOwner.WithArg(const Arg: TCacheValue): TCacheValue;
begin
  Inc(Calls);
  Result := 'arg ' + Arg.AsString;
end;

procedure TOwner.InsideLock;
begin
  Inc(Calls);
  if Cache.Store(Current).Lock('t', 10).Get then Inc(Calls, 100);
end;

function Slow: TCacheValue;
begin
  InterlockedIncrement(Calculations);
  Sleep(150);
  Result := 'ready';
end;

function SlowArg(const Arg: TCacheValue): TCacheValue;
begin
  InterlockedIncrement(Calculations);
  Sleep(50);
  Result := Arg.AsInt * 2;
end;

function Nothing: TCacheValue;
begin
  InterlockedIncrement(Calculations);
  Result := CacheNull;
end;

function Nested: TCacheValue;
begin
  Result := Cache.Remember('nested', 5, @Slow);
end;

function Store: TCacheRepository;
begin
  Result := Cache.Store(Current);
end;

procedure IncrementText;
begin
  Store.Put('txt', 'abc', 60);
  Store.Increment('txt');
end;

procedure BusyLock;
begin
  Store.Lock('busy', 5).Block(0);
end;

{ moves the framework clock forward; on redis only a real wait works }
procedure Pass(Seconds: Integer);
begin
  if Current = 'redis' then Sleep(Seconds * 1000 + 50) else Carbon.Travel(Seconds);
end;

procedure SumThreads(Index: Integer);
var
  I: Integer;
begin
  for I := 1 to 200 do Store.Increment('sum');
end;

procedure TakeLock(Index: Integer);
var
  I, Count: Integer;
  CacheLock: TCacheLock;
begin
  for I := 1 to 15 do
  begin
    CacheLock := Store.Lock('exclusive', 30);
    CacheLock.Block(30);
    Count := InterlockedIncrement(Inside);
    if Count > MaxInside then MaxInside := Count;
    if I mod 5 = 0 then Sleep(1);
    InterlockedDecrement(Inside);
    CacheLock.Release;
  end;
end;

procedure PullOnce(Index: Integer);
var
  I: Integer;
begin
  for I := 1 to 50 do
    if not Store.Pull('card' + IntToStr(I)).IsNull then InterlockedIncrement(Wins);
end;

procedure AddOnce(Index: Integer);
var
  I: Integer;
begin
  for I := 1 to 50 do
    if Store.Add('unique' + IntToStr(I), Index, 60) then InterlockedIncrement(Wins);
end;

procedure SlotsThreads(Index: Integer);
var
  I: Integer;
begin
  for I := 1 to 40 do
    if RateLimiter.Attempt('slots', 100, 60) then InterlockedIncrement(Wins);
end;

procedure Suite(const Name: string);
var
  Bin: string;
  I: Integer;
  Flag: Boolean;
  Json: TJson;
  Number: Double;
  Owner: TOwner;
  CacheLock: TCacheLock;
  CacheValues: TCacheValues;
  Value: TCacheValue;
  Count: Int64;

  procedure Check(Cond: Boolean; const What: string);
  begin
    Ok(Cond, Name + ': ' + What);
  end;

begin
  Current := Name;
  Carbon.SetTestNow;
  if Name <> 'redis' then Carbon.SetTestNow(Carbon.Now);
  Store.Flush;
  Owner := TOwner.Create;
  Store.Put('s', 'hello '#13#10'"x"', 60);
  Bin := Store.Get('s');
  Check(Bin = 'hello '#13#10'"x"', 'text');
  Store.Put('bin', #0#255#1, 60);
  Bin := Store.Get('bin');
  Check(Bin = #0#255#1, 'binary');
  Store.Put('empty', '', 60);
  Check(Store.Has('empty') and (Store.Get('empty').Kind = ckText) and (Store.Get('empty').AsString = ''), 'empty text exists');
  Store.Put('i', -42, 60);
  I := Store.Get('i');
  Check((I = -42) and (Store.Get('i').Kind = ckInt), 'int');
  Store.Put('b', True, 60);
  Flag := Store.Get('b');
  Check(Flag and (Store.Get('b').Kind = ckBool), 'boolean');
  Store.Put('d', 1.5, 60);
  Number := Store.Get('d');
  Check(Number = 1.5, 'fraction');
  Store.Put('j', ParseJson('{"a":[1,{"b":"ç"}]}'), 60);
  Json := Store.Get('j');
  Check((Json <> nil) and (Arr.GetString(Json, 'a.1.b') = 'ç'), 'TJson');
  Store.Put('123', '456', 60);
  Check(Store.Get('123').Kind = ckText, 'text made only of digits stays text');
  Check(Store.Get('nothing').IsNull and Store.Missing('nothing') and (Store.Get('nothing', 'default').AsString = 'default') and (Store.Get('nothing', 7).AsInt = 7), 'default');
  Check(Store.Add('fresh', 1, 60) and not Store.Add('fresh', 2, 60) and (Store.Get('fresh').AsInt = 1), 'Add');
  Check((Store.Increment('n') = 1) and (Store.Increment('n', 10) = 11) and (Store.Decrement('n', 4) = 7) and (Store.Get('n').AsInt = 7), 'Increment and Decrement');
  Raises(@IncrementText, Exception, Name + ': Increment on text');
  Check((Store.Pull('n').AsInt = 7) and Store.Missing('n') and (Store.Pull('n', 9).AsInt = 9), 'Pull');
  Check(Store.Forget('s') and not Store.Forget('s') and Store.Missing('s'), 'Forget');
  Store.PutMany(['m1', 1, 'm2', 'two'], 60);
  CacheValues := Store.Many(['m1', 'mx', 'm2']);
  Check((CacheValues[0].AsInt = 1) and CacheValues[1].IsNull and (CacheValues[2].AsString = 'two'), 'Many and PutMany');
  Store.Put('m1', 5, 0);
  Store.Put('m2', 5, -3);
  Check(Store.Missing('m1') and Store.Missing('m2'), 'zero or negative expiry deletes');
  Bin := StringOfChar('k', 400) + #0'ã';
  Store.Put(Bin, 1, 60);
  Check((Store.Get(Bin).AsInt = 1) and Store.Missing(Bin + 'x') and Store.Forget(Bin), 'long and odd key');
  Store.Put('../../outside', 'x', 60);
  Check((Store.Get('../../outside').AsString = 'x') and not FileExists(Dir + '/outside'), 'key with ../');
  Bin := StringOfChar('g', 900000);
  Store.Put('big', Bin, 60);
  Check((Store.Get('big').AsString = Bin) or (Name = 'array'), 'large value');

  { expiry }
  Store.Put('short', 1, 2);
  Store.Put('long', 1, 100);
  Store.Forever('always', 1);
  Check(Store.Touch('short', 100) and not Store.Touch('nothing', 5), 'Touch');
  Store.Put('short2', 1, 1);
  Store.Add('inc', 5, 2);
  Store.Increment('inc');
  Pass(2);
  Check(Store.Missing('short2') and Store.Has('short') and Store.Has('long') and Store.Has('always') and Store.Missing('inc'), 'expires at the right time');
  Check(Store.Add('short2', 3, 60) and (Store.Get('short2').AsInt = 3), 'Add over an expired one');

  { Remember }
  Check((Store.Remember('r', 60, @Owner.Load).AsString = 'v1') and (Store.Remember('r', 60, @Owner.Load).AsString = 'v1') and (Owner.Calls = 1), 'Remember with a method');
  Check(Store.Remember('ra', 60, @Owner.WithArg, 5).AsString = 'arg 5', 'Remember with an argument');
  Check(Store.RememberForever('rf', @Owner.Load).AsString = 'v3', 'RememberForever');
  Calculations := 0;
  Store.Remember('null', 60, @Nothing);
  Store.Remember('null', 60, @Nothing);
  Check((Calculations = 2) and Store.Missing('null'), 'null is not stored');
  Flag := False;
  try
    Store.Remember('failure', 60, @Owner.Failure);
  except
    on Exception do Flag := True;
  end;
  Check(Flag and (Store.Remember('failure', 60, @Owner.Load).AsString = 'v4'), 'a computation that fails does not stay locked');

  { locks }
  CacheLock := Store.Lock('t', 10);
  Check(CacheLock.Get and not CacheLock.Get and not Store.Lock('t', 10).Get, 'exclusive lock');
  Check(CacheLock.IsOwnedByCurrentProcess and not Store.Lock('t').IsOwnedByCurrentProcess, 'owner');
  Check(not Store.Lock('t', 10).Release and CacheLock.Refresh(20) and CacheLock.Release and not CacheLock.Release, 'only the owner releases');
  BeginScope;
  Store.Lock('t', 10).Get;
  EndScope;
  Check(Store.Lock('t', 10).Get, 'released by itself at the end of the scope');
  Store.Lock('t').ForceRelease;
  BeginScope;
  CacheLock := Store.Lock('t', 10);
  CacheLock.Get;
  Bin := CacheLock.Detach.Owner;
  EndScope;
  Check(not Store.Lock('t', 10).Get and not Store.RestoreLock('t', 'other').Release and Store.RestoreLock('t', Bin).Release, 'Detach and RestoreLock');
  Owner.Calls := 0;
  Check(Store.Lock('t', 10).Get(@Owner.InsideLock) and (Owner.Calls = 1) and Store.Lock('t', 1).Get, 'Get with a procedure');
  Store.Lock('t').ForceRelease;
  BeginScope;
  CacheLock := Store.Lock('due', 1);
  CacheLock.Get;
  Pass(1);
  Check(Store.Lock('due', 5).Get and not CacheLock.Release and not CacheLock.Refresh(5), 'an expired lock passes to another owner');
  EndScope;
  Store.Lock('busy', 30).Get;
  Raises(@BusyLock, ELockTimeout, Name + ': Block gives up');
  Store.WithoutOverlapping('wo', @Owner.InsideLock);
  Check(Owner.Calls > 1, 'WithoutOverlapping');

  { window counter }
  Store.Forget('jan');
  Check(Store.Driver.Hit('jan', 1, 2, 3, Count, Value.Int) and (Count = 1) and (Value.Int > 1000) and (Value.Int <= 3000) and Store.Driver.Hit('jan', 1, 2, 3, Count, Value.Int) and
    not Store.Driver.Hit('jan', 1, 2, 3, Count, Value.Int) and (Count = 2), 'Hit respects the maximum');
  Pass(3);
  Check(Store.Driver.Hit('jan', 1, 2, 3, Count, Value.Int) and (Count = 1), 'Hit restarts the window');
  Store.Driver.Peek('jan', Count, Value.Int);
  Check((Count = 1) and (Value.Int > 0), 'Peek');

  { several threads }
  Store.Forget('sum');
  Check(InThreads(6, @SumThreads) and (Store.Get('sum').AsInt = 1200), 'Increment in 6 threads');
  for I := 1 to 50 do Store.Put('card' + IntToStr(I), I, 60);
  Wins := 0;
  Check(InThreads(6, @PullOnce) and (Wins = 50), 'Pull: only one gets it');
  Wins := 0;
  Check(InThreads(6, @AddOnce) and (Wins = 50), 'Add: only one writes');
  Inside := 0; MaxInside := 0;
  Check(InThreads(6, @TakeLock) and (MaxInside = 1), 'lock with 6 threads');
  RateLimiter.UseStore(Name);
  RateLimiter.Clear('slots');
  Wins := 0;
  Check(InThreads(6, @SlotsThreads) and (Wins = 100), 'RateLimiter: exactly 100 slots');

  if Name <> 'file' then
  begin
    Store.Lock('fl', 60).Get;
    Store.FlushLocks;
    Check(Store.Lock('fl', 60).Get, 'FlushLocks');
  end;
  if Name <> 'redis' then
  begin
    Store.Put('prune', 1, 1);
    Pass(2);
    Check(Store.Prune >= 1, 'Prune');
  end;
  Store.Flush;
  Check(Store.Missing('always') and Store.Missing('long'), 'Flush');
  Carbon.SetTestNow;
end;

procedure TagsInFile;
begin
  Cache.Store('file').Tags('x').Put('a', 1);
end;

procedure Tags(const Name: string);
begin
  Current := Name;
  Store.Flush;
  Store.Tags(['folks', 'artists']).Put('john', 'j', 60);
  Store.Tags(['folks', 'authors']).Put('anna', 'a', 60);
  Store.Tags('authors').Forever('book', 'l');
  Store.Put('loose', 's', 60);
  Ok((Store.Tags(['folks', 'artists']).Get('john').AsString = 'j') and Store.Missing('john') and Store.Tags('folks').Missing('john'), Name + ': read with the same tags');
  Store.Tags('authors').Flush;
  Ok(Store.Tags(['folks', 'authors']).Missing('anna') and Store.Tags('authors').Missing('book') and
    (Store.Tags(['folks', 'artists']).Get('john').AsString = 'j') and Store.Has('loose'), Name + ': Flush of one tag');
  Store.Tags(['folks', 'x']).Flush;
  Ok(Store.Tags(['folks', 'artists']).Missing('john') and Store.Has('loose'), Name + ': Flush of several tags');
end;

procedure Stampede(Index: Integer);
begin
  if Store.Remember('stampede', 60, @Slow).AsString <> 'ready' then raise Exception.Create('wrong value');
end;

procedure AvalancheFailure(Index: Integer);
begin
  try
    if Store.Remember('avalanche2', 60, @SlowArg, 21).AsInt <> 42 then raise Exception.Create('wrong value');
  except
    on E: Exception do InterlockedIncrement(Errors);
  end;
end;

procedure FlexThread(Index: Integer);
begin
  if Store.Flexible('flex', 5, 100, @Slow).IsNull then raise Exception.Create('null');
end;

procedure Bursts;
var
  Owner: TOwner;
  Started: Integer;
begin
  Current := 'array';
  Store.Flush;
  Calculations := 0;
  Ok(InThreads(12, @Stampede) and (Calculations = 1), 'Remember: 12 threads, one computation');
  Calculations := 0; Errors := 0;
  Ok(InThreads(8, @AvalancheFailure) and (Calculations = 1) and (Errors = 0), 'Remember with an argument: one computation');
  Cache.SetDefault('array');
  Calculations := 0;
  Ok((Cache.Remember('nested', 5, @Nested).AsString = 'ready') and (Calculations = 1), 'Remember of the same key inside the computation');

  Carbon.SetTestNow(Carbon.Now);
  Calculations := 0;
  Ok(InThreads(6, @FlexThread) and (Calculations = 1), 'Flexible: first time computes once');
  Carbon.Travel(3);
  Store.Flexible('flex', 5, 100, @Slow);
  Ok(Calculations = 1, 'Flexible: fresh does not recompute');
  Carbon.Travel(10);
  Started := GetTickCount64;
  Ok(InThreads(6, @FlexThread) and (GetTickCount64 - Started < 120), 'Flexible: stale answers right away');
  Sleep(400);
  Ok(Calculations = 2, 'Flexible: refreshed once in the background');
  Store.Flexible('flex', 5, 100, @Slow);
  Ok(Calculations = 2, 'Flexible: fresh again');
  Owner := TOwner.Create;
  Store.Flexible('flexm', 5, 100, @Owner.Load);
  Carbon.Travel(10);
  Ok(Store.Flexible('flexm', 5, 100, @Owner.Load).AsString = 'v2', 'Flexible with a method refreshes before answering');
  Carbon.Travel(200);
  Ok(Store.Flexible('flexm', 5, 100, @Owner.Load).AsString = 'v3', 'Flexible: past the limit it recomputes');
  Carbon.SetTestNow;
end;

procedure Limits;
var
  St: TArrayStore;
  I: Integer;
  Items, Bytes: Int64;
  Value: TCacheValue;
begin
  St := TArrayStore.Create(2 * 1024 * 1024);
  try
    St.Put('hot', 'x', 0);
    for I := 1 to 60000 do
    begin
      St.Put('key' + IntToStr(I), StringOfChar('v', 100), 0);
      St.Get('hot', Value);
    end;
    St.Stats(Items, Bytes);
    Ok((Bytes <= 2 * 1024 * 1024) and (Items > 4000) and (Items < 20000), 'array: respects the memory limit (' + IntToStr(Items) + ' items, ' + IntToStr(Bytes) + ' bytes)');
    Ok(St.Get('hot', Value) and not St.Get('key1', Value) and St.Get('key60000', Value), 'array: the least recently used goes out');
    St.Acquire('lock', 'eu', 0);
    for I := 1 to 60000 do St.Put('other' + IntToStr(I), StringOfChar('v', 100), 0);
    Ok(St.LockOwner('lock') = 'eu', 'array: locks are not evicted');
    Carbon.SetTestNow(Carbon.Now);
    St.Flush;
    for I := 1 to 5000 do St.Put('v' + IntToStr(I), I, 1);
    Carbon.Travel(5);
    for I := 1 to 20000 do St.Put('n' + IntToStr(I mod 200), I, 60);
    St.Stats(Items, Bytes);
    Ok(Items <= 1000, 'array: expired items are removed on their own (' + IntToStr(Items) + ')');
    Carbon.SetTestNow;
  finally
    St.Free;
  end;
end;

{ ---------- limiter ---------- }

function ApiLimits(Request: TObject): TLimits;
begin
  Result := [Limit.PerMinute(5).By('u1'), Limit.PerMinute(3).By('u1')];
end;

procedure Limiter;
var
  Throttle: TThrottleResult;
  I: Integer;
  Owner: TOwner;
begin
  Cache.Store('array').Flush;
  RateLimiter.UseStore('array');
  Carbon.SetTestNow(Carbon.Now);
  for I := 1 to 3 do Throttle := RateLimiter.Throttle('ip', 3, 60);
  Ok(Throttle.Allowed and (Throttle.Remaining = 0), 'throttle: 3 of 3 pass');
  Same(Throttle.Headers, 'X-RateLimit-Limit: 3'#13#10'X-RateLimit-Remaining: 0', 'throttle: headers');
  Carbon.Travel(20);
  Throttle := RateLimiter.Throttle('ip', 3, 60);
  Ok(not Throttle.Allowed and (Throttle.RetryAfter = 40) and (Throttle.ResetAt = Carbon.Now.AddSeconds(40).Timestamp), 'throttle: the fourth is denied');
  Same(Throttle.Headers, 'X-RateLimit-Limit: 3'#13#10'X-RateLimit-Remaining: 0'#13#10'Retry-After: 40'#13#10'X-RateLimit-Reset: ' + IntToStr(Throttle.ResetAt), 'throttle: Retry-After');
  Ok(RateLimiter.Throttle('ip2', 3, 60).Allowed, 'throttle: another key has its own count');
  Carbon.Travel(40);
  Ok(RateLimiter.Throttle('ip', 3, 60).Allowed, 'throttle: allows again when the window ends');

  RateLimiter.Define('api', @ApiLimits);
  Ok(RateLimiter.Has('api') and not RateLimiter.Has('x'), 'Define');
  for I := 1 to 3 do Throttle := RateLimiter.Throttle('api', RateLimiter.Resolve('api', nil));
  Ok(Throttle.Allowed and (Throttle.MaxAttempts = 3) and (Throttle.Remaining = 0), 'several limits: shows the tightest');
  for I := 1 to 5 do Throttle := RateLimiter.Throttle('api', RateLimiter.Resolve('api', nil));
  Ok(not Throttle.Allowed and (Throttle.Blocked = 1) and (RateLimiter.Attempts('api:u1') = 3), 'a denied one does not use up a slot of the other limit');
  Ok(RateLimiter.Throttle('unguarded', [Limit.None]).Allowed and (RateLimiter.Throttle('unguarded', [Limit.None]).Headers = ''), 'Limit.None');
  Ok(not RateLimiter.Throttle('zero', 0, 60).Allowed, 'a zero limit denies everything');

  Owner := TOwner.Create;
  RateLimiter.Clear('msg');
  Ok(RateLimiter.Attempt('msg', 1, @Owner.InsideLock) and not RateLimiter.Attempt('msg', 1, @Owner.InsideLock), 'Attempt');
  RateLimiter.Clear('k');
  Ok((RateLimiter.Hit('k') = 1) and (RateLimiter.Increment('k', 60, 4) = 5) and RateLimiter.TooManyAttempts('k', 5) and
    not RateLimiter.TooManyAttempts('k', 6) and (RateLimiter.Remaining('k', 7) = 2) and (RateLimiter.AvailableIn('k') = 60), 'Hit, Remaining and AvailableIn');
  RateLimiter.Clear('k');
  Ok((RateLimiter.Attempts('k') = 0) and (RateLimiter.AvailableIn('k') = 0), 'Clear');
  Carbon.SetTestNow;
end;

{ ---------- speed ---------- }

procedure ReadALot(Index: Integer);
var
  I: Integer;
  Value: TCacheValue;
begin
  for I := 1 to 1000000 do Cache.TryGet('user:profile:123', Value);
end;

procedure Speed;
var
  Finish: Int64;
  I, Count: Integer;
  Value: TCacheValue;
  Items: array[0..1023] of string;
begin
  Count := 2000000;
  Cache.SetDefault('array');
  Cache.Put('user:profile:123', 'a short text value');
  Finish := NowNanos;
  for I := 1 to Count do Value := Cache.Get('user:profile:123');
  WriteLn('Cache.Get in memory: ', NanosPer(Finish, Count):0:0, ' ns');
  for I := 0 to High(Items) do
  begin
    Items[I] := 'user:profile:' + IntToStr(I);
    Cache.Put(Items[I], I);
  end;
  Finish := NowNanos;
  for I := 1 to Count do Value := Cache.Get(Items[I and 1023]);
  WriteLn('Cache.Get, 1024 keys: ', NanosPer(Finish, Count):0:0, ' ns');
  Finish := NowNanos;
  for I := 1 to Count do Cache.Put(Items[I and 1023], I, 60);
  WriteLn('Cache.Put: ', NanosPer(Finish, Count):0:0, ' ns');
  Finish := NowNanos;
  InThreads(2, @ReadALot);
  WriteLn('2 threads on the SAME key: ', NanosPer(Finish, 2000000):0:0, ' ns per read');
  RateLimiter.UseStore('array');
  Finish := NowNanos;
  for I := 1 to 500000 do RateLimiter.Throttle('ip', 1000000, 60);
  WriteLn('RateLimiter.Throttle: ', NanosPer(Finish, 500000):0:0, ' ns');
end;

procedure StartRedis;
var
  Settings: TRedisConfig;
begin
  Server := Spawn('/usr/bin/redis-server', ['--port', '18211', '--bind', '127.0.0.1', '--appendonly', 'no', '--dir', Dir, '--logfile', Dir + '/redis.log']);
  if not WaitPort(18211) then raise Exception.Create('redis did not start');
  Settings := DefaultRedisConfig;
  Settings.Port := 18211;
  Redis.Configure(Settings);
  Cache.AddStore('redis', TRedisStore.Create(Redis, 'test[x]*-'));
end;

var
  I: Integer;

begin
  Dir := TempDir('cache');
  BeginScope;
  Randomize;
  if (ParamStr(1) = 'bench') then
  begin
    Speed;
    EndScope;
    Exit;
  end;
  StartRedis;
  try
    Db.ConfigureFromEnv;
    Db.Execute('DROP TABLE IF EXISTS cache');
    Db.Execute('DROP TABLE IF EXISTS cache_locks');
    Db.Execute(CacheTableSql);
    Db.Execute(CacheLocksTableSql);
    Cache.AddStore('database', TDatabaseStore.Create(Db.Config, 'app_', 4));
    Cache.AddStore('file', TFileStore.Create(Dir + '/data'));
    Redis.Put('from another', 'stays');
    Suite('array');
    Suite('file');
    I := OpenFiles;
    Suite('file');
    Ok(OpenFiles = I, 'file: no file left open');
    Suite('database');
    Suite('redis');
    Ok(Redis.Get('from another') = 'stays', 'redis: Flush does not delete outside keys');
    Tags('array');
    Tags('redis');
    Raises(@TagsInFile, ECache, 'tags on the file cache');
    Current := 'null';
    Store.Put('a', 1);
    Ok(Store.Missing('a') and Store.Lock('x').Get, 'null');
    Bursts;
    Limits;
    Limiter;
    Speed;
  finally
    Stop(Server);
    EndScope;
  end;
  Finish;
end.
