{ Hostile inputs and servers against the infrastructure. Every case here has failed before or could fail.
  Server fixtures/hostile.py on ports 18501 (http), 18502 (smtp) and 18503 (redis); database from the environment. }
program test_hostile;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

uses
  cthreads, SysUtils, Classes, Process, mormot.crypt.core, InfraKit, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Support, Clermont.Cache,
  Clermont.Cache.Database, Clermont.Db, Clermont.Db.MySql, Clermont.Log, Clermont.Regex, Clermont.Mail, Clermont.Redis, Clermont.HttpClient, Clermont.Encryption, Clermont.Storage,
  Clermont.Validation;

const
  BaseUrl = 'http://127.0.0.1:18501';

type
  TInspectData = class(TRule)
  public
    procedure Validate(const Attribute: string; Value: TJson; Fail: TRuleFail); override;
  end;

var
  Dir: string;
  Doc: TCacheStore;
  Errors: LongInt = 0;
  Ended: Boolean = False;

{ took longer than Ms? in debug the math costs more, so the limits are generous }
procedure Fast(Began: Int64; Ms: Integer; const Name: string);
begin
  Ok(NowNanos - Began < Int64(Ms) * 1000000, Name + ' (' + IntToStr((NowNanos - Began) div 1000000) + ' ms)');
end;

{ ---------- cache ---------- }

procedure Locks;
var
  CacheLock, Other: TCacheLock;
begin
  CacheLock := Cache.Lock('a', 1);
  Ok(CacheLock.Get and not CacheLock.Get, 'lock: the same object does not acquire twice');
  Sleep(1100);
  Ok(CacheLock.Get and CacheLock.IsOwnedByCurrentProcess, 'lock: once expired, the same object acquires again');
  Sleep(1100);
  Other := Cache.Lock('a', 60);
  Ok(Other.Get and not CacheLock.Release and not CacheLock.Refresh and Other.IsOwnedByCurrentProcess, 'lock: an owner whose lock expired does not release the lock of another');
  Other.Release;
end;

procedure SaveOrClear(Index: Integer);
var
  I: Integer;
begin
  if Index = 0 then
  begin
    for I := 1 to 200 do Doc.Flush;
    Ended := True;
    Exit;
  end;
  I := 0;
  while not Ended do
    try
      Inc(I);
      Doc.Put('k' + IntToStr(Index * 1000 + I mod 50), 'x', 60);
    except
      on ECache do InterlockedIncrement(Errors);
    end;
end;

procedure FileCache;
var
  Header, Tmp: string;
  Stream: TFileStream;
  Value: TCacheValue;
begin
  Doc := TFileStore.Create(Dir + '/cache');
  try
    Ok(InThreads(4, @SaveOrClear), 'file: Flush alongside Put');
    SameInt(Errors, 0, 'file: Put during Flush does not fail');
    { leftover of a process that died in the middle of a write }
    Doc.Put('alive', 1, 60);
    Header := Sha1('alive');
    Tmp := Dir + '/cache/' + Copy(Header, 1, 2) + '/' + Copy(Header, 3, 2) + '/' + Header + '.abcdefgh';
    Stream := TFileStream.Create(Tmp, fmCreate);
    Stream.Free;
    Ok((Doc.Prune = 0) and not FileExists(Tmp) and Doc.Get('alive', Value), 'file: Prune collects a forgotten temporary file and spares the valid one');
  finally
    Doc.Free;
  end;
end;

procedure SumTooMany;
begin
  Cache.Store('database').Increment('full', 1);
end;

procedure DatabaseCache;
var
  Repository: TCacheRepository;
begin
  Db.ConfigureFromEnv;
  Db.Execute('DROP TABLE IF EXISTS cache');
  Db.Execute('DROP TABLE IF EXISTS cache_locks');
  Db.Execute(CacheTableSql);
  Db.Execute(CacheLocksTableSql);
  Cache.AddStore('database', TDatabaseStore.Create(Db.Config, '', 4));
  Repository := Cache.Store('database');
  Repository.Put('account', 'from one', 60);
  Repository.Put('account ', 'from another', 60);
  Ok((Repository.Get('account').AsString = 'from one') and (Repository.Get('account ').AsString = 'from another'), 'database: a trailing space in the key makes another key');
  Repository.Put('full', High(Int64), 60);
  Raises(@SumTooMany, ECache, 'database: Increment does not wrap around', 'limit');
  Ok((Repository.Increment('zero', 0) = 0) and (Repository.Increment('zero', 0) = 0) and Repository.Touch('zero', 60) and Repository.Touch('zero', 60),
    'database: writing the same value counts as written');
  Db.Execute('DROP TABLE cache');
  Db.Execute('DROP TABLE cache_locks');
end;

procedure Numbers;
var
  Value: TCacheValue;
  Number: Double;
  Index: Int64;
begin
  Value := '1e999';
  Number := Value;
  Ok(Number = 0, 'cache: 1e999 becomes 0');
  { the deferred exception used to show up here, in unrelated math }
  Number := 1.5;
  Value := Number * 2;
  Index := Value;
  Ok(Index = 3, 'cache: the next calculation does not break');
  Value := 1e300;
  Index := Value;
  Ok(Index = 0, 'cache: integer from 1e300 does not raise an exception');
end;

{ ---------- log ---------- }

procedure Logs;
var
  Settings: TLogConfig;
  Lines: TStringList;
begin
  Settings := DefaultLogConfig('single');
  Settings.Path := Dir + '/log/a.log';
  Log.AddChannel('single', Settings);
  Settings := DefaultLogConfig('stack');
  Settings.Channels := ['single'];
  Log.AddChannel('stack', Settings);
  Log.SetDefault('stack');
  { ConfigureFromEnv at boot and, later, a custom channel in the AppServiceProvider }
  Log.AddChannel('audit', DefaultLogConfig('null'));
  Log.Error('arrived'#10'[2026-01-01 00:00:00] production.ERROR: forged', ['k'#13#10, 'v'#10]);
  Log.FlushAll;
  Lines := TStringList.Create;
  try
    if FileExists(Dir + '/log/a.log') then Lines.LoadFromFile(Dir + '/log/a.log');
    SameInt(Lines.Count, 1, 'log: the default channel keeps writing after AddChannel, on a single line');
  finally
    Lines.Free;
  end;
end;

{ ---------- helpers ---------- }

procedure TimeZones;
var
  I, Accepted: Integer;
  Moment: Carbon;
  Item: string;
begin
  for I := 1 to 840 do
    for Item in TStringArray.Create('+', '-') do Carbon.TryParse('2026-01-01T00:00:00' + Item + Format('%.2d:%.2d', [I div 60, I mod 60]), Moment);
  Ok(Carbon.TryParse('2026-01-01T00:00:00-12:30', Moment) and (Carbon.Now('America/Sao_Paulo').UtcOffset = -180),
    'Carbon: dates from outside do not exhaust the time zone table');
  Accepted := 0;
  for Item in TStringArray.Create('+x5:00', '+05A30', '+-5', '--9:00', '+05-30', '+15:00', '-14:01', '+05:60', '+', '+5', 'posix/UTC', '/etc/passwd') do
    if Carbon.TryParse('2026-01-01T00:00:00' + Item, Moment) then
    begin
      Inc(Accepted);
      WriteLn('  accepted ', Item);
    end;
  SameInt(Accepted, 0, 'Carbon: malformed time zones');
  Ok(Carbon.TryParse('2026-01-01T00:00:00+0530', Moment) and (Moment.TimezoneName = '+05:30') and
    Carbon.TryParse('2026-01-01T00:00:00-03', Moment) and (Moment.TimezoneName = '-03:00') and (Moment.Utc.ToTimeString = '03:00:00'), 'Carbon: +hhmm and +hh');
end;

procedure Formats;

  procedure FormatFails(const Fmt, Text, Expected: string);
  begin
    try
      Same(Carbon.CreateFromFormat(Fmt, Text).ToDateTimeString, Expected, 'CreateFromFormat ' + Fmt);
    except
      on E: Exception do Ok(False, 'CreateFromFormat ' + Fmt + ': ' + E.Message);
    end;
  end;

begin
  { verified answers, with the clock on 12/31 }
  Carbon.SetTestNow(Carbon.Parse('2026-12-31 10:00:00'));
  FormatFails('Y-m', '2026-02', '2026-03-03 10:00:00');
  FormatFails('!Y-m', '2026-02', '2026-02-01 00:00:00');
  FormatFails('Y-m|', '2026-02', '2026-02-01 00:00:00');
  FormatFails('H:i|', '10:20', '1970-01-01 10:20:00');
  FormatFails('!H:i', '10:20', '1970-01-01 10:20:00');
  FormatFails('Y|', '2026', '2026-01-01 00:00:00');
  Carbon.SetTestNow;
end;

procedure Defaults;
var
  Pattern: TRegex;
  Ticks: Int64;
  Budget: Integer;
begin
  Pattern := TRegex.Create('/(?=a)[a-z]{1000}[0-9]{900}/');
  try
    Budget := 10 * 1000 * 1000;
    Ticks := NowNanos;
    Ok((Pattern.Match(StringOfChar('z', 1000000), Budget) = rmLimit) and (Budget <= 0), 'regex: the cost of (?=) counts toward the budget');
    Fast(Ticks, 1000, 'regex: (?=) in a huge pattern');
  finally
    Pattern.Free;
  end;
end;

procedure Emails;
var
  Mailable: TMailable;
  Ticks: Int64;
begin
  Mail.Fake;
  Mailable := TMailable.Create;
  Mailable.ToAddress('a@b.com').Subject('x').Html(StringOfChar('&', 300000));
  Ticks := NowNanos;
  Mail.Send(Mailable);
  Fast(Ticks, 1500, 'email: HTML with 300 thousand &');
  Mail.Unfake;
end;

{ ---------- scope ---------- }

procedure TInspectData.Validate(const Attribute: string; Value: TJson; Fail: TRuleFail);
begin
  BeginScope;
  try
    if Validator.GetValue('c7') = nil then Fail('vanished');
    if Validator.Errors.Has('c1') then Fail('repeated');
  finally
    EndScope;
  end;
end;

procedure Scopes;
var
  Validation: TValidator;
  Data: TJson;
  Response: TClientResponse;
  I: Integer;
begin
  { outer object used inside an inner scope: what it creates and keeps must live as long as it does }
  Data := TJson.New(jkObject);
  for I := 1 to 40 do Data.Add('c' + IntToStr(I), TJson.New(jkNumber, IntToStr(I)));
  Validation := TValidator.Make(Data, ['c1', Rule.Use(TInspectData.Create), 'c2', 'integer', 'c3', 'integer']);
  Ok(Validation.Passes and (Validation.Validated.Count = 3) and (Validation.GetValue('c40').AsString = '40'), 'inner scope in an app rule');
  Http.Fake('json.test/*', '{"a":{"b":"value"}}');
  Response := Http.Get('http://json.test/');
  BeginScope;
  I := Response.Json.Count;
  EndScope;
  for I := 1 to 50 do TJson.New(jkString, 'junk');
  Same(Response.Value('a.b'), 'value', 'inner scope reading the response JSON');
  Http.StopFaking;
end;

{ ---------- network ---------- }

procedure Ask(const Path, Expected: string; Ms: Integer = 1500; Max: Int64 = 0);
var
  Ticks: Int64;
  Body: string;
begin
  Ticks := NowNanos;
  try
    Body := Http.Timeout(1).WithOptions(['max_body', Max]).Get(BaseUrl + Path).Body;
  except
    on E: EHttpConnection do Body := 'EHttpConnection: ' + E.Message;
  end;
  Ok(Pos(Expected, Body) = 1, 'http ' + Path + ' | ' + Copy(Body, 1, 150));
  Fast(Ticks, Ms, 'http ' + Path + ': on time');
end;

procedure HostileHttp;
const
  Failed = 'EHttpConnection';
var
  Path: string;
  Heap: PtrUInt;
begin
  Ask('/nolength', 'body until close');
  for Path in TStringArray.Create('/shortchunk', '/chunkbig', '/chunkdelim', '/fakelength', '/longline', '/status999',
    '/chunkbad') do Ask(Path, Failed);
  Ask('/junk', Failed);
  Ask('/many', Failed);
  { second response glued to the first: it must not become the response to the next request }
  Ask('/double', 'ok');
  Ask('/echo', 'GET /echo');
  { one byte at a time }
  Ask('/driphead', Failed, 2500);
  Ask('/dripbody', Failed, 2500);
  Ask('/dripend', Failed, 2500);
  Heap := GetFPCHeapStatus.MaxHeapUsed;
  Ask('/infinite', Failed, 1500, 1000);
  Ok(GetFPCHeapStatus.MaxHeapUsed < Heap + 8 * 1024 * 1024, 'http /infinite: max_body applies before everything is gathered in memory');
  { credentials on redirect }
  Ok(Pos('secret', Http.WithToken('secret').Get(BaseUrl + '/go?http://localhost:18501/echo').Body) = 0, 'http: token does not go to another server');
  Ok(Pos('secret', Http.WithToken('secret').Get(BaseUrl + '/go?//localhost:18501/echo').Body) = 0, 'http: not even with Location //other');
  Ok(Pos('secret', Http.WithToken('secret').Get(BaseUrl + '/go?/echo').Body) > 0, 'http: the same server receives it');
end;

procedure MailCase(const Scenario, Expected: string; Ms: Integer);
var
  Settings: TMailConfig;
  Ticks: Int64;
  Text: string;
begin
  Settings := DefaultMailConfig('smtp');
  Settings.Host := '127.0.0.1';
  Settings.Port := 18502;
  Settings.TimeoutMs := 1000;
  Settings.EhloDomain := Scenario + '.x';
  Mail.AddMailer('hostile', Settings);
  Ticks := NowNanos;
  Text := 'sent';
  try
    Mail.Mailer('hostile').Raw('a@b.com', 'x', 'y');
  except
    on E: EMail do Text := E.ClassName + ': ' + E.Message;
  end;
  Ok((Pos(Expected, Text) = 1) and (Pos(#27, Text) = 0), 'smtp ' + Scenario + ' | ' + Text);
  Fast(Ticks, Ms, 'smtp ' + Scenario + ': on time');
end;

procedure RedisSelect;
begin
  Redis.Command(['select', '3']);
end;

procedure RedisMulti;
begin
  Redis.Pipeline.Command(['MULTI']).Execute;
end;

procedure HostileRedis;
var
  Settings: TRedisConfig;
  Scenario: string;
  GoodList: Integer;
begin
  Settings := DefaultRedisConfig;
  Settings.Port := 18503;
  Settings.TimeoutMs := 1000;
  Redis.Configure(Settings);
  GoodList := 0;
  for Scenario in TStringArray.Create('CHUNK', 'KIND', 'HUGE', 'DEEP', 'NEGATIVE', 'LEFTOVER') do
  begin
    try
      Redis.Command(['PING', Scenario]);
    except
      on ERedisLost do ;
    end;
    { the next response must not be a leftover of the previous one }
    if Redis.Ping then Inc(GoodList);
  end;
  SameInt(GoodList, 6, 'redis: after a broken response, the next one comes out right');
  try
    Redis.Transaction.Put('a', '1').Put('b', '2').Execute;
    Ok(False, 'redis: connection lost mid-transaction');
  except
    on ERedisLost do Ok(Redis.Ping, 'redis: connection lost mid-transaction becomes ERedisLost and the pool goes on');
  end;
  Raises(@RedisSelect, ERedis, 'redis: SELECT on the pool connection', 'shared');
  Raises(@RedisMulti, ERedis, 'redis: stray MULTI in the pipeline', 'shared');
end;

var
  Server: TProcess;

begin
  Dir := TempDir('hostile');
  Server := Spawn('/usr/bin/env', ['python3', '-I', FixturesDir + 'hostile.py', '18501', '18502', '18503']);
  try
    BeginScope;
    if not WaitPort(18501) or not WaitPort(18502) or not WaitPort(18503) then raise Exception.Create('server did not start');
    Locks;
    Numbers;
    FileCache;
    DatabaseCache;
    Logs;
    TimeZones;
    Formats;
    Defaults;
    Emails;
    HostileHttp;
    MailCase('drip', 'EMailTransport', 2500);
    MailCase('infinite', 'EMailTransport', 1500);
    MailCase('letters', 'EMailTransport', 1500);
    MailCase('inject', 'EMailTransport: Unexpected response', 1500);
    MailCase('rcpt', 'EMailTransport', 1500);
    MailCase('drops', 'sent', 1500);
    HostileRedis;
    Scopes;
    EndScope;
  finally
    Stop(Server);
  end;
  Finish;
end.
