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

function C: TCacheRepository;
begin
  Result := Cache.Store(Current);
end;

procedure IncrementText;
begin
  C.Put('txt', 'abc', 60);
  C.Increment('txt');
end;

procedure BusyLock;
begin
  C.Lock('busy', 5).Block(0);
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
  for I := 1 to 200 do C.Increment('sum');
end;

procedure TakeLock(Index: Integer);
var
  I, N: Integer;
  L: TCacheLock;
begin
  for I := 1 to 15 do
  begin
    L := C.Lock('exclusive', 30);
    L.Block(30);
    N := InterlockedIncrement(Inside);
    if N > MaxInside then MaxInside := N;
    if I mod 5 = 0 then Sleep(1);
    InterlockedDecrement(Inside);
    L.Release;
  end;
end;

procedure PullOnce(Index: Integer);
var
  I: Integer;
begin
  for I := 1 to 50 do
    if not C.Pull('card' + IntToStr(I)).IsNull then InterlockedIncrement(Wins);
end;

procedure AddOnce(Index: Integer);
var
  I: Integer;
begin
  for I := 1 to 50 do
    if C.Add('unique' + IntToStr(I), Index, 60) then InterlockedIncrement(Wins);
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
  S: string;
  I: Integer;
  B: Boolean;
  J: TJson;
  D: Double;
  O: TOwner;
  L: TCacheLock;
  M: TCacheValues;
  V: TCacheValue;
  N: Int64;

  procedure T(Cond: Boolean; const What: string);
  begin
    Ok(Cond, Name + ': ' + What);
  end;

begin
  Current := Name;
  Carbon.SetTestNow;
  if Name <> 'redis' then Carbon.SetTestNow(Carbon.Now);
  C.Flush;
  O := TOwner.Create;
  C.Put('s', 'hello '#13#10'"x"', 60);
  S := C.Get('s');
  T(S = 'hello '#13#10'"x"', 'text');
  C.Put('bin', #0#255#1, 60);
  S := C.Get('bin');
  T(S = #0#255#1, 'binary');
  C.Put('empty', '', 60);
  T(C.Has('empty') and (C.Get('empty').Kind = ckText) and (C.Get('empty').AsString = ''), 'empty text exists');
  C.Put('i', -42, 60);
  I := C.Get('i');
  T((I = -42) and (C.Get('i').Kind = ckInt), 'int');
  C.Put('b', True, 60);
  B := C.Get('b');
  T(B and (C.Get('b').Kind = ckBool), 'boolean');
  C.Put('d', 1.5, 60);
  D := C.Get('d');
  T(D = 1.5, 'fraction');
  C.Put('j', ParseJson('{"a":[1,{"b":"ç"}]}'), 60);
  J := C.Get('j');
  T((J <> nil) and (Arr.GetString(J, 'a.1.b') = 'ç'), 'TJson');
  C.Put('123', '456', 60);
  T(C.Get('123').Kind = ckText, 'text made only of digits stays text');
  T(C.Get('nothing').IsNull and C.Missing('nothing') and (C.Get('nothing', 'default').AsString = 'default') and (C.Get('nothing', 7).AsInt = 7), 'default');
  T(C.Add('fresh', 1, 60) and not C.Add('fresh', 2, 60) and (C.Get('fresh').AsInt = 1), 'Add');
  T((C.Increment('n') = 1) and (C.Increment('n', 10) = 11) and (C.Decrement('n', 4) = 7) and (C.Get('n').AsInt = 7), 'Increment and Decrement');
  Raises(@IncrementText, Exception, Name + ': Increment on text');
  T((C.Pull('n').AsInt = 7) and C.Missing('n') and (C.Pull('n', 9).AsInt = 9), 'Pull');
  T(C.Forget('s') and not C.Forget('s') and C.Missing('s'), 'Forget');
  C.PutMany(['m1', 1, 'm2', 'two'], 60);
  M := C.Many(['m1', 'mx', 'm2']);
  T((M[0].AsInt = 1) and M[1].IsNull and (M[2].AsString = 'two'), 'Many and PutMany');
  C.Put('m1', 5, 0);
  C.Put('m2', 5, -3);
  T(C.Missing('m1') and C.Missing('m2'), 'zero or negative expiry deletes');
  S := StringOfChar('k', 400) + #0'ã';
  C.Put(S, 1, 60);
  T((C.Get(S).AsInt = 1) and C.Missing(S + 'x') and C.Forget(S), 'long and odd key');
  C.Put('../../outside', 'x', 60);
  T((C.Get('../../outside').AsString = 'x') and not FileExists(Dir + '/outside'), 'key with ../');
  S := StringOfChar('g', 900000);
  C.Put('big', S, 60);
  T((C.Get('big').AsString = S) or (Name = 'array'), 'large value');

  { expiry }
  C.Put('short', 1, 2);
  C.Put('long', 1, 100);
  C.Forever('always', 1);
  T(C.Touch('short', 100) and not C.Touch('nothing', 5), 'Touch');
  C.Put('short2', 1, 1);
  C.Add('inc', 5, 2);
  C.Increment('inc');
  Pass(2);
  T(C.Missing('short2') and C.Has('short') and C.Has('long') and C.Has('always') and C.Missing('inc'), 'expires at the right time');
  T(C.Add('short2', 3, 60) and (C.Get('short2').AsInt = 3), 'Add over an expired one');

  { Remember }
  T((C.Remember('r', 60, @O.Load).AsString = 'v1') and (C.Remember('r', 60, @O.Load).AsString = 'v1') and (O.Calls = 1), 'Remember with a method');
  T(C.Remember('ra', 60, @O.WithArg, 5).AsString = 'arg 5', 'Remember with an argument');
  T(C.RememberForever('rf', @O.Load).AsString = 'v3', 'RememberForever');
  Calculations := 0;
  C.Remember('null', 60, @Nothing);
  C.Remember('null', 60, @Nothing);
  T((Calculations = 2) and C.Missing('null'), 'null is not stored');
  B := False;
  try
    C.Remember('failure', 60, @O.Failure);
  except
    on Exception do B := True;
  end;
  T(B and (C.Remember('failure', 60, @O.Load).AsString = 'v4'), 'a computation that fails does not stay locked');

  { locks }
  L := C.Lock('t', 10);
  T(L.Get and not L.Get and not C.Lock('t', 10).Get, 'exclusive lock');
  T(L.IsOwnedByCurrentProcess and not C.Lock('t').IsOwnedByCurrentProcess, 'owner');
  T(not C.Lock('t', 10).Release and L.Refresh(20) and L.Release and not L.Release, 'only the owner releases');
  BeginScope;
  C.Lock('t', 10).Get;
  EndScope;
  T(C.Lock('t', 10).Get, 'released by itself at the end of the scope');
  C.Lock('t').ForceRelease;
  BeginScope;
  L := C.Lock('t', 10);
  L.Get;
  S := L.Detach.Owner;
  EndScope;
  T(not C.Lock('t', 10).Get and not C.RestoreLock('t', 'other').Release and C.RestoreLock('t', S).Release, 'Detach and RestoreLock');
  O.Calls := 0;
  T(C.Lock('t', 10).Get(@O.InsideLock) and (O.Calls = 1) and C.Lock('t', 1).Get, 'Get with a procedure');
  C.Lock('t').ForceRelease;
  BeginScope;
  L := C.Lock('due', 1);
  L.Get;
  Pass(1);
  T(C.Lock('due', 5).Get and not L.Release and not L.Refresh(5), 'an expired lock passes to another owner');
  EndScope;
  C.Lock('busy', 30).Get;
  Raises(@BusyLock, ELockTimeout, Name + ': Block gives up');
  C.WithoutOverlapping('wo', @O.InsideLock);
  T(O.Calls > 1, 'WithoutOverlapping');

  { window counter }
  C.Forget('jan');
  T(C.Driver.Hit('jan', 1, 2, 3, N, V.Int) and (N = 1) and (V.Int > 1000) and (V.Int <= 3000) and C.Driver.Hit('jan', 1, 2, 3, N, V.Int) and
    not C.Driver.Hit('jan', 1, 2, 3, N, V.Int) and (N = 2), 'Hit respects the maximum');
  Pass(3);
  T(C.Driver.Hit('jan', 1, 2, 3, N, V.Int) and (N = 1), 'Hit restarts the window');
  C.Driver.Peek('jan', N, V.Int);
  T((N = 1) and (V.Int > 0), 'Peek');

  { several threads }
  C.Forget('sum');
  T(InThreads(6, @SumThreads) and (C.Get('sum').AsInt = 1200), 'Increment in 6 threads');
  for I := 1 to 50 do C.Put('card' + IntToStr(I), I, 60);
  Wins := 0;
  T(InThreads(6, @PullOnce) and (Wins = 50), 'Pull: only one gets it');
  Wins := 0;
  T(InThreads(6, @AddOnce) and (Wins = 50), 'Add: only one writes');
  Inside := 0; MaxInside := 0;
  T(InThreads(6, @TakeLock) and (MaxInside = 1), 'lock with 6 threads');
  RateLimiter.UseStore(Name);
  RateLimiter.Clear('slots');
  Wins := 0;
  T(InThreads(6, @SlotsThreads) and (Wins = 100), 'RateLimiter: exactly 100 slots');

  if Name <> 'file' then
  begin
    C.Lock('fl', 60).Get;
    C.FlushLocks;
    T(C.Lock('fl', 60).Get, 'FlushLocks');
  end;
  if Name <> 'redis' then
  begin
    C.Put('prune', 1, 1);
    Pass(2);
    T(C.Prune >= 1, 'Prune');
  end;
  C.Flush;
  T(C.Missing('always') and C.Missing('long'), 'Flush');
  Carbon.SetTestNow;
end;

procedure TagsInFile;
begin
  Cache.Store('file').Tags('x').Put('a', 1);
end;

procedure Tags(const Name: string);
begin
  Current := Name;
  C.Flush;
  C.Tags(['folks', 'artists']).Put('john', 'j', 60);
  C.Tags(['folks', 'authors']).Put('anna', 'a', 60);
  C.Tags('authors').Forever('book', 'l');
  C.Put('loose', 's', 60);
  Ok((C.Tags(['folks', 'artists']).Get('john').AsString = 'j') and C.Missing('john') and C.Tags('folks').Missing('john'), Name + ': read with the same tags');
  C.Tags('authors').Flush;
  Ok(C.Tags(['folks', 'authors']).Missing('anna') and C.Tags('authors').Missing('book') and
    (C.Tags(['folks', 'artists']).Get('john').AsString = 'j') and C.Has('loose'), Name + ': Flush of one tag');
  C.Tags(['folks', 'x']).Flush;
  Ok(C.Tags(['folks', 'artists']).Missing('john') and C.Has('loose'), Name + ': Flush of several tags');
end;

procedure Stampede(Index: Integer);
begin
  if C.Remember('stampede', 60, @Slow).AsString <> 'ready' then raise Exception.Create('wrong value');
end;

procedure AvalancheFailure(Index: Integer);
begin
  try
    if C.Remember('avalanche2', 60, @SlowArg, 21).AsInt <> 42 then raise Exception.Create('wrong value');
  except
    on E: Exception do InterlockedIncrement(Errors);
  end;
end;

procedure FlexThread(Index: Integer);
begin
  if C.Flexible('flex', 5, 100, @Slow).IsNull then raise Exception.Create('null');
end;

procedure Bursts;
var
  O: TOwner;
  I: Integer;
begin
  Current := 'array';
  C.Flush;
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
  C.Flexible('flex', 5, 100, @Slow);
  Ok(Calculations = 1, 'Flexible: fresh does not recompute');
  Carbon.Travel(10);
  I := GetTickCount64;
  Ok(InThreads(6, @FlexThread) and (GetTickCount64 - I < 120), 'Flexible: stale answers right away');
  Sleep(400);
  Ok(Calculations = 2, 'Flexible: refreshed once in the background');
  C.Flexible('flex', 5, 100, @Slow);
  Ok(Calculations = 2, 'Flexible: fresh again');
  O := TOwner.Create;
  C.Flexible('flexm', 5, 100, @O.Load);
  Carbon.Travel(10);
  Ok(C.Flexible('flexm', 5, 100, @O.Load).AsString = 'v2', 'Flexible with a method refreshes before answering');
  Carbon.Travel(200);
  Ok(C.Flexible('flexm', 5, 100, @O.Load).AsString = 'v3', 'Flexible: past the limit it recomputes');
  Carbon.SetTestNow;
end;

procedure Limits;
var
  St: TArrayStore;
  I: Integer;
  Items, Bytes: Int64;
  V: TCacheValue;
begin
  St := TArrayStore.Create(2 * 1024 * 1024);
  try
    St.Put('hot', 'x', 0);
    for I := 1 to 60000 do
    begin
      St.Put('key' + IntToStr(I), StringOfChar('v', 100), 0);
      St.Get('hot', V);
    end;
    St.Stats(Items, Bytes);
    Ok((Bytes <= 2 * 1024 * 1024) and (Items > 4000) and (Items < 20000), 'array: respects the memory limit (' + IntToStr(Items) + ' items, ' + IntToStr(Bytes) + ' bytes)');
    Ok(St.Get('hot', V) and not St.Get('key1', V) and St.Get('key60000', V), 'array: the least recently used goes out');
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
  R: TThrottleResult;
  I: Integer;
  O: TOwner;
begin
  Cache.Store('array').Flush;
  RateLimiter.UseStore('array');
  Carbon.SetTestNow(Carbon.Now);
  for I := 1 to 3 do R := RateLimiter.Throttle('ip', 3, 60);
  Ok(R.Allowed and (R.Remaining = 0), 'throttle: 3 of 3 pass');
  Same(R.Headers, 'X-RateLimit-Limit: 3'#13#10'X-RateLimit-Remaining: 0', 'throttle: headers');
  Carbon.Travel(20);
  R := RateLimiter.Throttle('ip', 3, 60);
  Ok(not R.Allowed and (R.RetryAfter = 40) and (R.ResetAt = Carbon.Now.AddSeconds(40).Timestamp), 'throttle: the fourth is denied');
  Same(R.Headers, 'X-RateLimit-Limit: 3'#13#10'X-RateLimit-Remaining: 0'#13#10'Retry-After: 40'#13#10'X-RateLimit-Reset: ' + IntToStr(R.ResetAt), 'throttle: Retry-After');
  Ok(RateLimiter.Throttle('ip2', 3, 60).Allowed, 'throttle: another key has its own count');
  Carbon.Travel(40);
  Ok(RateLimiter.Throttle('ip', 3, 60).Allowed, 'throttle: allows again when the window ends');

  RateLimiter.Define('api', @ApiLimits);
  Ok(RateLimiter.Has('api') and not RateLimiter.Has('x'), 'Define');
  for I := 1 to 3 do R := RateLimiter.Throttle('api', RateLimiter.Resolve('api', nil));
  Ok(R.Allowed and (R.MaxAttempts = 3) and (R.Remaining = 0), 'several limits: shows the tightest');
  for I := 1 to 5 do R := RateLimiter.Throttle('api', RateLimiter.Resolve('api', nil));
  Ok(not R.Allowed and (R.Blocked = 1) and (RateLimiter.Attempts('api:u1') = 3), 'a denied one does not use up a slot of the other limit');
  Ok(RateLimiter.Throttle('unguarded', [Limit.None]).Allowed and (RateLimiter.Throttle('unguarded', [Limit.None]).Headers = ''), 'Limit.None');
  Ok(not RateLimiter.Throttle('zero', 0, 60).Allowed, 'a zero limit denies everything');

  O := TOwner.Create;
  RateLimiter.Clear('msg');
  Ok(RateLimiter.Attempt('msg', 1, @O.InsideLock) and not RateLimiter.Attempt('msg', 1, @O.InsideLock), 'Attempt');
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
  V: TCacheValue;
begin
  for I := 1 to 1000000 do Cache.TryGet('user:profile:123', V);
end;

procedure Speed;
var
  B: Int64;
  I, N: Integer;
  V: TCacheValue;
  K: array[0..1023] of string;
begin
  N := 2000000;
  Cache.SetDefault('array');
  Cache.Put('user:profile:123', 'a short text value');
  B := NowNanos;
  for I := 1 to N do V := Cache.Get('user:profile:123');
  WriteLn('Cache.Get in memory: ', NanosPer(B, N):0:0, ' ns');
  for I := 0 to High(K) do
  begin
    K[I] := 'user:profile:' + IntToStr(I);
    Cache.Put(K[I], I);
  end;
  B := NowNanos;
  for I := 1 to N do V := Cache.Get(K[I and 1023]);
  WriteLn('Cache.Get, 1024 keys: ', NanosPer(B, N):0:0, ' ns');
  B := NowNanos;
  for I := 1 to N do Cache.Put(K[I and 1023], I, 60);
  WriteLn('Cache.Put: ', NanosPer(B, N):0:0, ' ns');
  B := NowNanos;
  InThreads(2, @ReadALot);
  WriteLn('2 threads on the SAME key: ', NanosPer(B, 2000000):0:0, ' ns per read');
  RateLimiter.UseStore('array');
  B := NowNanos;
  for I := 1 to 500000 do RateLimiter.Throttle('ip', 1000000, 60);
  WriteLn('RateLimiter.Throttle: ', NanosPer(B, 500000):0:0, ' ns');
end;

procedure StartRedis;
var
  R: TRedisConfig;
begin
  Server := Spawn('/usr/bin/redis-server', ['--port', '18211', '--bind', '127.0.0.1', '--appendonly', 'no', '--dir', Dir, '--logfile', Dir + '/redis.log']);
  if not WaitPort(18211) then raise Exception.Create('redis did not start');
  R := DefaultRedisConfig;
  R.Port := 18211;
  Redis.Configure(R);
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
    C.Put('a', 1);
    Ok(C.Missing('a') and C.Lock('x').Get, 'null');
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
