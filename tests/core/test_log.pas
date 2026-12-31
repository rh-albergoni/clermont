{ Clermont.Log: format, channels, context, rotation, batches, shutdown, webhook (local server 18231) }
program test_log;

{$mode objfpc}{$H+}

uses
  {$ifdef unix}cthreads,{$endif} SysUtils, Classes, Process, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Support, Clermont.HttpClient, Clermont.Log, InfraKit;

var
  Dir: string;

function Read(const FileName: string): string;
var
  Stream: TStringStream;
begin
  if not FileExists(FileName) then Exit('');
  Stream := TStringStream.Create('');
  try
    Stream.LoadFromFile(FileName);
    Result := Stream.DataString;
  finally
    Stream.Free;
  end;
end;

function Conf(const Driver, Path: string): TLogConfig;
begin
  Result := DefaultLogConfig(Driver);
  Result.Path := Dir + '/' + Path;
  Result.Name := 'production';
end;

function Memory: TArrayLogChannel;
begin
  Result := Log.Channel('mem') as TArrayLogChannel;
end;

function Last: string;
var
  Lines: TStringArray;
begin
  Lines := Memory.Lines;
  if Lines = nil then Result := '' else Result := Lines[High(Lines)];
end;

procedure WrongChannel; begin Log.Channel('does-not-exist').Info('x'); end;
procedure WithoutScope; begin Log.WithContext(['a', 1]); end;

procedure CheckFormat;
var
  Settings: TLogConfig;
  Json: TJson;
  E: Exception;
begin
  Log.AddChannel('single', Conf('single', 'fresh/sub/clermont.log'));
  Carbon.SetTimezone('America/Sao_Paulo');
  Carbon.SetTestNow(Carbon.Parse('2026-12-31 03:00:00'));
  Log.Channel('single').Error('message', ['id', 5, 'name', 'Joe "x"', 'v', 1.5, 'ok', True, 'nothing', nil]);
  Log.Channel('single').Info('no context');
  Log.Channel('single').Warning('line1'#13#10'[2026-12-31 03:00:00] production.EMERGENCY: fake'#27'[31m');
  Log.Channel('single').Flush;
  Same(Read(Dir + '/fresh/sub/clermont.log'),
    '[2026-12-31 03:00:00] production.ERROR: message {"id":5,"name":"Joe \"x\"","v":1.5,"ok":true,"nothing":null}'#10 +
    '[2026-12-31 03:00:00] production.INFO: no context'#10 +
    '[2026-12-31 03:00:00] production.WARNING: line1\r\n[2026-12-31 03:00:00] production.EMERGENCY: fake\x1b[31m'#10, 'line format and line break neutralized');

  Settings := DefaultLogConfig('array');
  Log.AddChannel('mem', Settings);
  Log.SetDefault('mem');
  Log.Info('User {id} from {city} {nothing}', ['id', 7, 'city', 'Mogi']);
  Same(Last, 'INFO: User 7 from Mogi {nothing} {"id":7,"city":"Mogi"}', 'replaces {key} from the context');
  Log.Info('login {password}', ['email', 'a@b', 'password', 'abc123', 'Token', 'xyz', 'data', ParseJson('{"a":{"password":"1","b":2},"l":[{"api_key":"k"}]}')]);
  Same(Last, 'INFO: login [hidden] {"email":"a@b","password":"[hidden]","Token":"[hidden]","data":{"a":{"password":"[hidden]","b":2},"l":[{"api_key":"[hidden]"}]}}', 'secrets hidden');
  Json := ParseJson('{"x":1,"cpf":"123"}');
  Log.Hide(['cpf']);
  Log.Debug('json', Json);
  Same(Last, 'DEBUG: json {"x":1,"cpf":"[hidden]"}', 'context as TJson and Hide');
  E := Exception.Create('reason');
  Log.Error('it broke', ['exception', E]);
  E.Free;
  Ok(Str.Contains(Last, '"exception":"[object] (Exception: reason)"'), 'exception in the context');
  Log.Info('odd', ['key only']);
  Ok(Str.Contains(Last, 'odd'), 'an odd-sized context breaks nothing');
  Log.Emergency('1'); Log.Alert('2'); Log.Critical('3'); Log.Notice('4');
  Ok(Memory.Has('EMERGENCY: 1') and Memory.Has('ALERT: 2') and Memory.Has('CRITICAL: 3') and Memory.Has('NOTICE: 4'), 'all levels');

  Settings.Level := llWarning;
  Log.AddChannel('notice', Settings);
  Log.Channel('notice').Info('left out');
  Log.Channel('notice').Warning('logIn');
  Log.Stack(['mem', 'notice']).Info('stack');
  Log.Stack(['mem', 'notice']).Error('stack error');
  Ok((Length(TArrayLogChannel(Log.Channel('notice')).Lines) = 2) and Memory.Has('INFO: stack') and Memory.Has('ERROR: stack error'), 'minimum level and Stack');
  Raises(@WrongChannel, ELog, 'unknown channel');
  Carbon.SetTestNow;
end;

procedure AskContext(Index: Integer);
var
  I: Integer;
begin
  for I := 1 to 200 do
  begin
    BeginScope;
    Log.ShareContext(['req', Index * 1000 + I]);
    Log.Info('t' + IntToStr(Index * 1000 + I));
    EndScope;
  end;
end;

procedure Contexts;
var
  Text: string;
  I, Bad: Integer;
  Lines: TStringArray;
begin
  BeginScope;
  Log.WithContext(['request-id', 'abc', 'n', 1]);
  Log.Info('one', ['n', 2]);
  Same(Last, 'INFO: one {"request-id":"abc","n":2}', 'WithContext, with the call taking precedence');
  Log.WithContext(['request-id', 'fresh']);
  Log.Info('two {request-id}');
  Same(Last, 'INFO: two fresh {"request-id":"fresh","n":1}', 'WithContext replaces the key');
  Log.Channel('notice').Error('three');
  Ok(TArrayLogChannel(Log.Channel('notice')).Has('ERROR: three') and not TArrayLogChannel(Log.Channel('notice')).Has('fresh'), 'WithContext applies to the channel only');
  Log.ShareContext(['url', '/x']);
  Log.Channel('notice').Error('four');
  Ok(TArrayLogChannel(Log.Channel('notice')).Has('four {"url":"/x"}'), 'ShareContext applies to all');
  Context.Add('trace_id', 't-1');
  Context.Add('attempt', 3);
  Context.AddHidden('user', '42');
  Log.WithoutContext;
  Log.Info('five', ['a', 1]);
  Same(Last, 'INFO: five {"url":"/x","a":1} {"trace_id":"t-1","attempt":3}', 'Context goes in after the context');
  Ok((Context.Get('trace_id') = 't-1') and (Context.GetHidden('user') = '42') and (Context.Get('user') = '') and Context.Has('attempt'), 'Context.Get');
  Text := Context.Dehydrate;
  EndScope;
  BeginScope;
  Log.Info('six');
  Same(Last, 'INFO: six', 'the context ends with the request');
  Context.Hydrate(Text);
  Log.Info('seven');
  Same(Last + Context.GetHidden('user'), 'INFO: seven {"trace_id":"t-1","attempt":3}42', 'Context carried to a job');
  EndScope;
  Memory.Clear;
  Ok(InThreads(6, @AskContext), 'context in 6 threads');
  Bad := 0;
  Lines := Memory.Lines;
  for I := 0 to High(Lines) do
    if Str.Between(Lines[I], 't', ' {') <> Str.Between(Lines[I], '"req":', '}') then Inc(Bad);
  Ok((Length(Lines) = 1200) and (Bad = 0), 'each request sees only its own context');
end;

procedure Write(Index: Integer);
var
  I: Integer;
begin
  for I := 1 to 20000 do Log.Channel('batch').Info('load message', ['thread', Index, 'i', I]);
end;

procedure Files;
var
  Settings: TLogConfig;
  Lines: TStringList;
  I, Ticks, Bad: Integer;
  Seen: array[0..5] of Integer;
  Text: string;
begin
  { daily }
  ForceDirectories(Dir + '/d');
  for I := 1 to 20 do FileClose(FileCreate(Dir + '/d/clermont-2026-11-' + Format('%.2d', [I]) + '.log'));
  FileClose(FileCreate(Dir + '/d/clermont-important.log'));
  FileClose(FileCreate(Dir + '/d/other-2026-11-01.log'));
  Settings := Conf('daily', 'd/clermont.log');
  Settings.MaxFiles := 5;
  Log.AddChannel('daily', Settings);
  Carbon.SetTestNow(Carbon.Parse('2026-12-30 23:59:59'));
  Log.Channel('daily').Info('yesterday');
  Carbon.Travel(1);
  Log.Channel('daily').Info('today');
  Log.Channel('daily').Flush;
  Ok(Str.Contains(Read(Dir + '/d/clermont-2026-12-30.log'), 'yesterday') and not Str.Contains(Read(Dir + '/d/clermont-2026-12-30.log'), 'today') and
    Str.Contains(Read(Dir + '/d/clermont-2026-12-31.log'), '[2026-12-31 00:00:00] production.INFO: today'), 'daily separates the days');
  Ok(not FileExists(Dir + '/d/clermont-2026-11-17.log') and FileExists(Dir + '/d/clermont-2026-11-18.log') and FileExists(Dir + '/d/clermont-important.log') and
    FileExists(Dir + '/d/other-2026-11-01.log'), 'daily keeps only the last days and does not touch other files');
  Carbon.SetTestNow;

  { JSON per line }
  Settings := Conf('single', 'json.log');
  Settings.Json := True;
  Log.AddChannel('json', Settings);
  Log.Channel('json').Critical('failure'#10'x'#$E1, ['a', 1]);
  Log.Channel('json').Info('without');
  Log.Channel('json').Flush;
  Text := Read(Dir + '/json.log');
  Same(Str.Before(Text, ',"datetime"'), '{"message":"failure\\nx?","context":{"a":1},"level":500,"level_name":"CRITICAL","channel":"production"', 'JSON per line');
  Ok(Arr.GetString(ParseJson(Str.Before(Text, #10)), 'datetime') <> '', 'valid JSON');

  { many threads and nothing lost }
  Log.AddChannel('batch', Conf('single', 'batch.log'));
  Ok(InThreads(6, @Write), '6 threads x 20 thousand messages');
  Log.FlushAll;
  Lines := TStringList.Create;
  Scope.Own(Lines);
  Lines.LoadFromFile(Dir + '/batch.log');
  FillChar(Seen, SizeOf(Seen), 0);
  Bad := 0;
  for I := 0 to Lines.Count - 1 do
  begin
    Text := Lines[I];
    if not Str.EndsWith(Text, '}') or (Pos('] production.INFO: load message {"thread":', Text) <> 21) then Inc(Bad)
    else
    begin
      Ticks := StrToInt(Str.BetweenFirst(Text, '"thread":', ','));
      Inc(Seen[Ticks]);
      { the order within each thread is kept }
      if StrToInt(Str.Between(Text, '"i":', '}')) <> Seen[Ticks] then Inc(Bad);
    end;
  end;
  Ok((Lines.Count = 120000) and (Bad = 0), 'no line lost, mixed up or out of order (' + IntToStr(Lines.Count) + ', ' + IntToStr(Bad) + ')');

  { logrotate }
  RenameFile(Dir + '/batch.log', Dir + '/batch.log.1');
  Log.Channel('batch').Info('after the switch');
  Log.Channel('batch').Flush;
  Ok(Str.Contains(Read(Dir + '/batch.log'), 'after the switch'), 'notices the file replaced by logrotate');

  { memory limit }
  Settings := Conf('single', 'limit.log');
  Settings.MaxPending := 1000;
  Log.AddChannel('limit', Settings);
  for I := 1 to 5000 do Log.Channel('limit').Info(StringOfChar('x', 100));
  Log.Channel('limit').Flush;
  Ok(Str.Contains(Read(Dir + '/limit.log'), 'log messages dropped'), 'above the limit it discards and warns');

  { without Flush: it shows up by itself shortly }
  Log.Channel('batch').Info('alone');
  Sleep(500);
  Ok(Str.Contains(Read(Dir + '/batch.log'), 'alone'), 'writes on its own');
end;

procedure Webhook;
var
  Settings: TLogConfig;
begin
  Http.Fake('hooks.test/*', 'ok');
  Settings := DefaultLogConfig('slack');
  Settings.Name := 'production';
  Settings.Url := 'https://hooks.test/secret';
  Settings.Username := 'App';
  Settings.Level := llError;
  Log.AddChannel('slack', Settings);
  Log.Channel('slack').Info('does not go');
  Log.Channel('slack').Error('broke <!channel>', ['id', 1]);
  Log.Channel('slack').Flush;
  Sleep(100);
  Http.AssertSentCount(1);
  Same(Http.Recorded(0).Body, '{"username":"App","text":"*production.ERROR*: broke &lt;!channel&gt;\n```{\"id\":1}```"}', 'slack');
  Settings.Driver := 'webhook';
  Log.AddChannel('slack', Settings);
  Log.Channel('slack').Error('other', ['id', 2]);
  Log.Channel('slack').Flush;
  Sleep(100);
  Ok((Http.RecordedCount = 2) and (Http.Recorded(1)['context.id'] = '2') and (Http.Recorded(1)['level_name'] = 'ERROR'), 'webhook in JSON');
  Http.StopFaking;
end;

{ another process: writes and exits without Flush; everything must be in the file }
procedure Shutdown;
var
  Lines: TStringList;
begin
  Capture(ParamStr(0), ['child', Dir + '/finish.log', 'normal']);
  Lines := TStringList.Create;
  Scope.Own(Lines);
  Lines.LoadFromFile(Dir + '/finish.log');
  SameInt(Lines.Count, 50000, 'ending the program does not lose messages');
  Capture(ParamStr(0), ['child', Dir + '/halt.log', 'halt']);
  Lines.LoadFromFile(Dir + '/halt.log');
  SameInt(Lines.Count, 50000, 'Halt does not lose any either');
  Same(Capture('/bin/sh', ['-c', 'LOG_CHANNEL=stdout LOG_LEVEL=info APP_ENV=test ' + ParamStr(0) + ' child x env | cut -d, -f1,3-5']),
    '{"message":"hello","level":200,"level_name":"INFO","channel":"test"'#10, 'ConfigureFromEnv and stdout in JSON');
end;

procedure Child;
var
  I: Integer;
  Settings: TLogConfig;
begin
  if ParamStr(3) = 'env' then
  begin
    Log.ConfigureFromEnv;
    Log.Debug('does not show up');
    Log.Info('hello');
    Exit;
  end;
  Settings := DefaultLogConfig('single');
  Settings.Path := ParamStr(2);
  Log.AddChannel('single', Settings);
  Log.SetDefault('single');
  for I := 1 to 50000 do Log.Info('n', ['i', I]);
  if ParamStr(3) = 'halt' then Halt(0);
end;

procedure Speed;
var
  Ticks: Int64;
  I: Integer;
begin
  Log.AddChannel('speed', Conf('single', 'speed.log'));
  Log.SetDefault('speed');
  for I := 1 to 1000 do Log.Info('warmUp');
  Ticks := NowNanos;
  for I := 1 to 200000 do Log.Info('Order paid');
  WriteLn('Log.Info without context: ', NanosPer(Ticks, 200000):0:0, ' ns');
  Log.FlushAll;
  Ticks := NowNanos;
  for I := 1 to 200000 do Log.Info('Order {id} paid', ['id', I, 'value', 10.5, 'customer', 'Maria']);
  WriteLn('Log.Info with 3 fields and {id}: ', NanosPer(Ticks, 200000):0:0, ' ns');
  Log.FlushAll;
  Log.WithContext(['request-id', 'abc']);
  Ticks := NowNanos;
  for I := 1 to 200000 do Log.Info('Order paid', ['id', I]);
  WriteLn('Log.Info with 1 field and WithContext: ', NanosPer(Ticks, 200000):0:0, ' ns');
  Ticks := NowNanos;
  for I := 1 to 2000000 do Log.Channel('notice').Info('Order paid', ['id', I]);
  WriteLn('below the minimum level: ', NanosPer(Ticks, 2000000):0:0, ' ns');
end;

begin
  if ParamStr(1) = 'child' then
  begin
    Child;
    Exit;
  end;
  Dir := TempDir('log');
  Raises(@WithoutScope, EScope, 'WithContext outside a request');
  BeginScope;
  CheckFormat;
  Contexts;
  if ParamStr(1) <> 'bench' then
  begin
    Files;
    Webhook;
    Shutdown;
  end;
  Speed;
  EndScope;
  Finish;
end.
