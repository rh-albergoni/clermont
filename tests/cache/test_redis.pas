{ Clermont.Redis against a real redis-server (ports 18201, and 18202 with TLS) }
program test_redis;

{$mode objfpc}{$H+}

uses
  {$ifdef unix}cthreads,{$endif} SysUtils, Classes, Process, Clermont.Scope, Clermont.Contracts, Clermont.Support, Clermont.Redis, InfraKit;

const
  Password = 'test secret';

var
  Dir: string;
  Server: TProcess;

procedure Boot;
var
  L: TStringList;
begin
  L := TStringList.Create;
  L.Text := 'port 18201'#10'tls-port 18202'#10'bind 127.0.0.1'#10'save ""'#10'appendonly no'#10'requirepass "' + Password + '"'#10 +
    'dir ' + Dir + #10'unixsocket ' + Dir + '/redis.sock'#10'logfile ' + Dir + '/redis.log'#10'tls-cert-file ' + Dir + '/localhost.pem'#10 +
    'tls-key-file ' + Dir + '/localhost.key'#10'tls-ca-cert-file ' + Dir + '/ca.pem'#10'tls-auth-clients no'#10 +
    'user app on >apppassword ~app:* +@all';
  L.SaveToFile(Dir + '/redis.conf');
  L.Free;
  Server := Spawn('/usr/bin/redis-server', [Dir + '/redis.conf']);
  if not WaitPort(18201) then raise Exception.Create('redis-server did not start');
end;

function Config: TRedisConfig;
begin
  Result := DefaultRedisConfig;
  Result.Port := 18201;
  Result.Password := Password;
  Result.Prefix := 'app:';
  Result.MaxRetries := 1;
  Result.BackoffMs := 20;
end;

procedure WrongPassword;
var
  R: TRedis;
  C: TRedisConfig;
begin
  R := TRedis.Create;
  try
    C := Config;
    C.Password := 'not this one';
    R.Configure(C);
    R.Ping;
  finally
    R.Free;
  end;
end;

procedure WrongPort;
var
  R: TRedis;
  C: TRedisConfig;
begin
  R := TRedis.Create;
  try
    C := Config;
    C.Port := 18299;
    R.Configure(C);
    R.Ping;
  finally
    R.Free;
  end;
end;

procedure WrongCommand;
begin
  Redis.Command(['DOESNOTEXIST', 'secret value']);
end;

procedure WrongType;
begin
  Redis.Put('text', 'abc');
  Redis.Incr('text');
end;

procedure PipelineWithError;
var
  P: TRedisPipeline;
begin
  P := Redis.Pipeline;
  P.Put('p1', '1').Incr('text').Put('p2', '2').Execute;
end;

procedure TlsWith(const Host, Tls, Ca: string);
var
  R: TRedis;
  C: TRedisConfig;
begin
  R := TRedis.Create;
  try
    C := Config;
    C.Host := Host;
    C.Port := 18202;
    C.Tls := Tls;
    C.CaFile := Ca;
    C.MaxRetries := 0;
    R.Configure(C);
    if not R.Ping then raise Exception.Create('no PONG');
    R.Put('tls', StringOfChar('x', 300000));
    if Length(R.Get('tls')) <> 300000 then raise Exception.Create('size');
  finally
    R.Free;
  end;
end;

procedure TlsWithoutCa;
begin
  TlsWith('localhost', 'require', '');
end;

procedure Commands;
var
  V, W: string;
  D: Double;
  R: TRedisReply;
  B: TRedisReplies;
  A: TStringArray;
  I: Integer;
  T: Int64;
begin
  Ok(Redis.Ping, 'Ping with a password');
  Redis.FlushDb;
  Redis.Put('name', 'hello'#0#13#10'world');
  Same(Redis.Get('name'), 'hello'#0#13#10'world', 'binary value');
  Same(Redis.Command(['GET', 'app:name']).Text, 'hello'#0#13#10'world', 'prefix applied');
  Ok(not Redis.TryGet('nothing', V) and (V = '') and (Redis.Get('nothing') = ''), 'missing key');
  Redis.Put('empty', '');
  Ok(Redis.TryGet('empty', V) and (V = ''), 'empty value exists');
  Ok(Redis.SetNx('nx', '1', 50) and not Redis.SetNx('nx', '2') and (Redis.Ttl('nx') in [49, 50]), 'SetNx with an expiry');
  Ok(Redis.Persist('nx') and (Redis.Ttl('nx') = -1) and (Redis.Ttl('nothing') = -2), 'Persist and Ttl');
  SameInt(Redis.Incr('n', 5) + Redis.Decr('n', 2), 8, 'Incr and Decr');
  Ok(Redis.GetDel('n', V) and (V = '3') and not Redis.Exists('n'), 'GetDel');
  R := Redis.MGet(['nx', 'nothing', 'empty']);
  Ok((Length(R.Items) = 3) and (R.Items[0].Text = '1') and R.Items[1].IsNull and not R.Items[2].IsNull, 'MGet');
  SameInt(Redis.Del(['nx', 'nothing', 'empty']), 2, 'Del with several keys');
  Redis.HSet('h', 'a', '1');
  Redis.HSet('h', 'b', '2');
  SameInt(Redis.HIncrBy('h', 'b', 3), 5, 'HIncrBy');
  Same(string.Join(',', Redis.HGetAll('h')), 'a,1,b,5', 'HGetAll');
  Ok(Redis.HExists('h', 'a') and (Redis.HDel('h', ['a', 'x']) = 1) and (Redis.HGet('h', 'a') = ''), 'HDel');
  Redis.RPush('l', ['a', 'b', 'c', 'b']);
  Redis.LPush('l', ['z']);
  Same(string.Join(',', Redis.LRange('l', 0, -1)) + IntToStr(Redis.LLen('l')) + IntToStr(Redis.LRem('l', 0, 'b')), 'z,a,b,c,b52', 'lists');
  Ok(Redis.LPop('l', V) and (V = 'z') and Redis.RPop('l', V) and (V = 'c'), 'LPop and RPop');
  Ok(Redis.BLPop(['other', 'l'], 1, W, V) and (W = 'l') and (V = 'a'), 'BLPop');
  T := GetTickCount64;
  Ok(not Redis.BRPop(['l'], 1, W, V) and (GetTickCount64 - T >= 900), 'BRPop waits and gives up');
  Redis.SAdd('s', ['a', 'b', 'a']);
  Ok((Redis.SCard('s') = 2) and Redis.SIsMember('s', 'a') and (Redis.SRem('s', ['a']) = 1) and (Length(Redis.SMembers('s')) = 1), 'valueSets');
  Redis.ZAdd('z', 1.5, 'one');
  Redis.ZAdd('z', 1e10, 'two');
  Redis.ZAdd('z', -3, 'three');
  Same(string.Join(',', Redis.ZRange('z', 0, -1)) + '|' + string.Join(',', Redis.ZRangeByScore('z', '(-3', '+inf', 1)), 'three,one,two|one', 'sorted');
  Ok(Redis.ZScore('z', 'one', D) and (D = 1.5) and not Redis.ZScore('z', 'x', D) and (Redis.ZRemRangeByScore('z', '-inf', '2') = 2) and (Redis.ZCard('z') = 1), 'ZScore');
  Same(Redis.Eval('return {KEYS[1], ARGV[1], redis.call("GET", KEYS[1])}', ['name'], ['x']).Items[0].Text, 'app:name', 'Eval');
  SameInt(Redis.Eval('return 7', [], []).AsInt + Redis.Eval('return 7', [], []).AsInt, 14, 'EVALSHA the second time');
  SameInt(Redis.Publish('channel', 'hi'), 0, 'Publish');
  for I := 1 to 3000 do Redis.Pipeline.Put('many[' + IntToStr(I), 'v').Execute;
  A := Redis.Keys('many*');
  SameInt(Length(A), 3000, 'Keys through SCAN');
  B := Redis.Pipeline.Put('x', '1').Incr('x').Get('x').Expire('x', 9).Execute;
  Ok((Length(B) = 4) and (B[1].Int = 2) and (B[2].Text = '2') and (B[3].Int = 1), 'Pipeline');
  B := Redis.Transaction.Incr('x', 10).Get('x').Execute;
  Ok((Length(B) = 2) and (B[0].Int = 12) and (B[1].Text = '12'), 'Transaction');
  Raises(@WrongCommand, ERedis, 'command unknown');
  Raises(@WrongType, ERedis, 'wrong type', 'INCRBY');
  Raises(@PipelineWithError, ERedis, 'error inside the pipeline');
  Same(Redis.Get('p2'), '2', 'a pipeline with an error keeps the connection in sync');
  Same(Redis.Get('name'), 'hello'#0#13#10'world', 'connection still good after the errors');
  SetLength(V, 5000000);
  FillChar(V[1], Length(V), 'k');
  Redis.Put('big', V);
  Ok(Redis.Get('big') = V, '5 MB value');
  Redis.Del('big');
end;

procedure Parallel(Index: Integer);
var
  I: Integer;
  S: string;
begin
  for I := 1 to 2000 do
  begin
    Redis.Incr('counter');
    S := IntToStr(Index) + ':' + IntToStr(I);
    Redis.Put('t' + IntToStr(Index), S);
    if Redis.Get('t' + IntToStr(Index)) <> S then raise Exception.Create('response swapped');
  end;
end;

procedure Connections;
var
  C: TRedisConfig;
  R: TRedis;
begin
  Raises(@WrongPassword, ERedis, 'wrong password');
  Raises(@WrongPort, ERedisLost, 'wrong port');
  R := TRedis.Create;
  Scope.Own(R);
  C := Config;
  C.Username := 'app';
  C.Password := 'apppassword';
  C.Database := 3;
  R.Configure(C);
  R.Put('acl', '1');
  Same(R.Get('acl') + Redis.Get('acl'), '1', 'ACL user and another database');
  C := Config;
  C.Host := Dir + '/redis.sock';
  Redis.AddConnection('local', C);
  Ok(Redis.Connection('local').Ping, 'unix socket and named connection');
  TlsWith('localhost', 'require', Dir + '/ca.pem');
  Ok(True, 'TLS verifying the certificate');
  Raises(@TlsWithoutCa, ERedisLost, 'TLS with an unknown CA');
  TlsWith('localhost', 'insecure', '');
  Ok(True, 'TLS without verification');
  C := DefaultRedisConfig;
  ParseRedisUrl('rediss://us%40r:p%3Aw@server:7000/4', C);
  Same(C.Username + C.Password + C.Host + IntToStr(C.Port) + IntToStr(C.Database) + C.Tls, 'us@rp:wserver70004require', 'REDIS_URL');
end;

procedure Crash;
var
  I: Integer;
  Good: Boolean;
begin
  { the idle connection in the pool dies: the next command reconnects on its own }
  Redis.Command(['CLIENT', 'KILL', 'TYPE', 'normal', 'SKIPME', 'yes']);
  Good := True;
  for I := 1 to 20 do
    if not Redis.Ping then Good := False;
  Ok(Good, 'reconnects after the server closes the connections');
  Stop(Server);
  Good := False;
  try
    Redis.Ping;
  except
    on ERedisLost do Good := True;
  end;
  Ok(Good, 'server down raises ERedisLost');
  Boot;
  Ok(Redis.Ping, 'recovers when the server is back');
end;

procedure Speed;
var
  B: Int64;
  I: Integer;
  P: TRedisPipeline;
begin
  B := NowNanos;
  for I := 1 to 20000 do Redis.Get('name');
  WriteLn('Redis.Get: ', NanosPer(B, 20000) / 1000:0:1, ' us');
  B := NowNanos;
  P := Redis.Pipeline;
  for I := 1 to 20000 do P.Get('name');
  P.Execute;
  WriteLn('Get in a pipeline: ', NanosPer(B, 20000) / 1000:0:2, ' us');
end;

begin
  Dir := TempDir('redis');
  Capture(FixturesDir + 'certs.sh', [Dir]);
  Boot;
  try
    BeginScope;
    Redis.Configure(Config);
    Commands;
    Connections;
    Redis.Del('counter');
    Ok(InThreads(8, @Parallel), '8 threads without mixing up replies');
    SameInt(StrToInt(Redis.Get('counter')), 16000, 'atomic INCR across threads');
    Ok(Redis.OpenConnections <= 16, 'pool respects the limit');
    Speed;
    Crash;
    EndScope;
  finally
    Stop(Server);
  end;
  Finish;
end.
