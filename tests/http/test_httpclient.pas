{ Clermont.HttpClient against a local server (18221 http, 18222 valid https, 18223 https with another name) }
program test_httpclient;

{$mode objfpc}{$H+}

uses
  {$ifdef unix}cthreads,{$endif} SysUtils, Classes, Process, Clermont.Scope, Clermont.Json, Clermont.Support, Clermont.HttpClient, InfraKit;

const
  BaseUrl = 'http://127.0.0.1:18221';

type
  TRenew = class(TManaged)
  public
    Times: Integer;
    function When(E: Exception; Request: TPendingRequest): Boolean;
    function Verify(Request: TClientRequest): Boolean;
  end;

var
  Dir: string;
  P1, P2, P3: TProcess;

function TRenew.When(E: Exception; Request: TPendingRequest): Boolean;
begin
  Inc(Times);
  Result := (E is EHttpRequest) and (EHttpRequest(E).Status = 401);
  Request.WithToken('fresh');
end;

function TRenew.Verify(Request: TClientRequest): Boolean;
begin
  Inc(Times);
  Result := (Request['name'] = 'Anna') and Request.HasHeader('X-First', 'foo') and (Request.Method = 'POST');
end;

function OnlyConnection(E: Exception; Request: TPendingRequest): Boolean;
begin
  Result := E is EHttpConnection;
end;

procedure Status500; begin Http.Get(BaseUrl + '/status/500').Throw; end;
procedure Automatic; begin Http.Throw.Get(BaseUrl + '/status/404'); end;
procedure WithoutServer; begin Http.Get('http://127.0.0.1:18299/'); end;
procedure NoDns; begin Http.ConnectTimeout(3).Get('http://does-not-exist.invalid/'); end;
procedure Stall; begin Http.Timeout(1).Get(BaseUrl + '/slow'); end;
procedure Drip; begin Http.Timeout(1).Get(BaseUrl + '/drip'); end;
procedure Close; begin Http.Get(BaseUrl + '/close'); end;
procedure Half; begin Http.Timeout(2).Get(BaseUrl + '/half'); end;
procedure Inject; begin Http.WithHeader('X-A', 'b'#13#10'X-Evil: 1').Get(BaseUrl); end;
procedure InjectName; begin Http.WithHeader('X-A: b'#10'X', 'b').Get(BaseUrl); end;
procedure InjectUrl; begin Http.Get(BaseUrl + '/a b'#13#10'X: 1'); end;
procedure OtherScheme; begin Http.Get('file:///etc/passwd'); end;
procedure Unix_; begin Http.Get('http://unix:/tmp/x.sock:/'); end;
procedure TlsWithoutCa; begin Http.Get('https://localhost:18222/'); end;
procedure TlsOtherName; begin Http.WithOptions(['verify', Dir + '/ca.pem']).Get('https://localhost:18223/'); end;
procedure EverythingFails; begin Http.Retry(2, 5).Get(BaseUrl + '/status/503'); end;
procedure BigBody; begin Http.WithOptions(['max_body', 1000000]).Get(BaseUrl + '/big'); end;
procedure Lost; begin Http.Get('https://example.com/x?token=abc'); end;
procedure SequenceEnded; begin Http.Get('http://seq.test/'); end;
procedure WrongCount; begin Http.AssertSentCount(99); end;
procedure WasNotSent; begin Http.AssertSent('nothing.test/*'); end;
procedure SimulatedFailure; begin Http.Get('http://drops.test/'); end;

function Echo(Response: TClientResponse; const Path: string): string;
begin
  Result := Response.Value(Path);
end;

procedure Basic;
var
  Response: TClientResponse;
  Json: TJson;
  Worker: TRenew;
  Started: Integer;
  Column: string;
begin
  Response := Http.Get(BaseUrl + '/echo', ['name', 'José & Co', 'p', 1, 'b', True]);
  Same(Echo(Response, 'path'), '/echo?name=Jos%C3%A9%20%26%20Co&p=1&b=1', 'Get with a query');
  Ok(Response.Ok and Response.Successful and not Response.Failed and (Response.Status = 200) and (Response.Header('content-type') = 'application/json'), 'Response');
  Same(Http.WithQueryParameters(['a', 1]).WithQueryParameters(['b', 2]).Get(BaseUrl + '/echo?x=0').Value('path'), '/echo?x=0&a=1&b=2', 'WithQueryParameters');
  Response := Http.WithHeaders(['X-One', '1', 'X-Two', 'two']).WithToken('tok').AcceptJson.WithUserAgent('app/2').Post(BaseUrl + '/echo', ['name', 'ção', 'n', 5, 'j', ParseJson('[1]')]);
  Same(Echo(Response, 'headers.x-one') + Echo(Response, 'headers.x-two') + Echo(Response, 'headers.authorization') + Echo(Response, 'headers.accept') + Echo(Response, 'headers.user-agent'),
    '1twoBearer tokapplication/jsonapp/2', 'headers');
  Same(Echo(Response, 'method') + Echo(Response, 'headers.content-type') + Echo(Response, 'sha'), 'POSTapplication/json' +
    Capture('/bin/sh', ['-c', 'printf ''{"name":"ção","n":5,"j":[1]}'' | sha256sum | cut -c1-64 | tr -d "\n"']), 'Post JSON');
  Response := Http.AsForm.Post(BaseUrl + '/echo', ['name', 'a b&c', 'list', ParseJson('{"x":[1,2]}')]);
  Same(Echo(Response, 'body') + '|' + Echo(Response, 'headers.content-type'), 'name=a%20b%26c&list%5Bx%5D%5B0%5D=1&list%5Bx%5D%5B1%5D=2|application/x-www-form-urlencoded', 'AsForm');
  Response := Http.Attach('doc', 'content'#0#13#10, 'fo"to.jpg', 'image/jpeg').Post(BaseUrl + '/echo', ['field', 'value']);
  Column := Echo(Response, 'body');
  Ok(Str.Contains(Column, 'name="field"'#13#10#13#10'value'#13#10) and Str.Contains(Column, 'name="doc"; filename="fo%22to.jpg"'#13#10'Content-Type: image/jpeg'#13#10#13#10'content'#0#13#10#13#10'--') and
    Str.StartsWith(Echo(Response, 'headers.content-type'), 'multipart/form-data; boundary='), 'multipart');
  Same(Echo(Http.WithBody('raw', 'text/x').Put(BaseUrl + '/echo'), 'body') + Echo(Http.WithBody('raw', 'text/x').Send('OPTIONS', BaseUrl + '/echo'), 'headers.content-type'), 'rawtext/x', 'WithBody and Send');
  Json := TJson.New(jkObject);
  Json.Add('a', TJson.New(jkNumber, '1'));
  Same(Echo(Http.Patch(BaseUrl + '/echo', Json), 'method') + Echo(Http.Delete(BaseUrl + '/echo', ['id', 3]), 'body'), 'PATCH{"id":3}', 'Patch and Delete');
  Same(Echo(Http.WithBasicAuth('us', 'se:cret').Get(BaseUrl + '/echo'), 'headers.authorization'), 'Basic ' + Str.ToBase64('us:se:cret'), 'WithBasicAuth');
  Same(Echo(Http.Get('http://u:p%40x@127.0.0.1:18221/echo'), 'headers.authorization'), 'Basic ' + Str.ToBase64('u:p@x'), 'user in the URL');
  Response := Http.Head(BaseUrl + '/echo');
  Ok(Response.Ok and (Response.Body = ''), 'Head');
  Same(Http.BaseUrl(BaseUrl + '/').WithUrlParameters(['id', 'a/b', 'v', 'x/y']).Get('/echo/{id}/{+v}').Value('path'), '/echo/a%2Fb/x/y', 'BaseUrl and WithUrlParameters');
  Ok(Http.Get(BaseUrl + '/text').Json = nil, 'body that is not JSON');
  Ok(Length(Http.Get(BaseUrl + '/big').Body) = 3000000, '3 MB response');
  Ok(Length(Http.Get(BaseUrl + '/pieces').Body) = 90000, 'chunked');
  Column := StringOfChar('z', 5000000);
  Same(Http.WithBody(Column, 'text/plain').Post(BaseUrl + '/echo').Value('sha'), Capture('/bin/sh', ['-c', 'head -c 5000000 /dev/zero | tr "\0" z | sha256sum | cut -c1-64 | tr -d "\n"']), '5 MB upload');

  { statuses }
  Response := Http.Get(BaseUrl + '/status/404');
  Ok(Response.NotFound and Response.ClientError and Response.Failed and not Response.ServerError, '404 does not raise an exception by itself');
  Ok(Http.Get(BaseUrl + '/status/204').NoContent and Http.Get(BaseUrl + '/status/422').UnprocessableEntity, '204 and 422');
  Raises(@Status500, EHttpRequest, 'Throw', '500');
  Raises(@Automatic, EHttpRequest, 'Throw on the request', '404');
  Ok(Response.ThrowIf(False) = Response, 'ThrowIf');
  Raises(@WithoutServer, EHttpConnection, 'no server');
  Raises(@NoDns, EHttpConnection, 'no DNS');
  Started := GetTickCount64;
  Raises(@Stall, EHttpConnection, 'timeout', 'imed out');
  Ok(GetTickCount64 - Started < 1500, 'respects the Timeout');
  Started := GetTickCount64;
  Raises(@Drip, EHttpConnection, 'a slow trickle response also times out');
  Ok(GetTickCount64 - Started < 1700, 'Timeout covers the whole response');
  Raises(@Close, EHttpConnection, 'server closes without answering');
  Raises(@Half, EHttpConnection, 'truncated response');
  Raises(@BigBody, EHttpConnection, 'max_body');
  Raises(@Inject, EHttpClient, 'line break in the header value');
  Raises(@InjectName, EHttpClient, 'line break in the header name');
  Raises(@InjectUrl, EHttpConnection, 'line break in the URL');
  Raises(@OtherScheme, EHttpConnection, 'file://');
  Raises(@Unix_, EHttpConnection, 'unix socket in the URL');

  { redirects }
  Same(Http.Post(BaseUrl + '/redir', ['a', 1]).Value('method') + Http.Post(BaseUrl + '/redir', ['a', 1]).Value('path'), 'GET/echo?got=redir', '302 becomes GET');
  Response := Http.Post(BaseUrl + '/redir307', ['a', 1]);
  Same(Response.Value('method') + Response.Value('body') + Response.EffectiveUri, 'POST{"a":1}' + BaseUrl + '/echo', '307 keeps the method and the body');
  Same(Http.WithToken('secret').Get(BaseUrl + '/redir').Value('headers.authorization'), 'Bearer secret', 'same server keeps the token');
  Same(Http.WithToken('secret').Get(BaseUrl + '/redirout').Value('headers.authorization', 'nothing'), 'nothing', 'another server does not get the token');
  Ok(Http.WithoutRedirecting.Get(BaseUrl + '/redir').Status = 302, 'WithoutRedirecting');
  Ok((Http.Get(BaseUrl + '/loop').Status = 302) and (Http.Get(BaseUrl + '/doc').Status = 302), 'a loop and file:// stop at the 302');

  { retries }
  Response := Http.Retry(3, 5).Get(BaseUrl + '/failure2');
  Same(Response.Value('turn'), '3', 'Retry until it works');
  Raises(@EverythingFails, EHttpRequest, 'Retry exhausted', '503');
  Ok(Http.Retry(2, 5, False).Get(BaseUrl + '/status/503').ServerError, 'Retry without an exception at the end');
  Http.Retry([1, 1, 1], False).Get(BaseUrl + '/status/500?r=4');
  Worker := TRenew.Create;
  Response := Http.WithToken('stale').Retry(3, 1, @Worker.When, False).Get(BaseUrl + '/status/401');
  Ok((Worker.Times = 2) and Response.Unauthorized, 'Retry with a condition');
  Ok(Http.Retry(3, 1, @OnlyConnection, False).Get(BaseUrl + '/status/500').ServerError, 'the condition prevents the retry');

  { connections }
  Column := Http.Get(BaseUrl + '/echo').Value('connection');
  Same(Http.Get(BaseUrl + '/echo').Value('connection'), Column, 'reuses the connection');
end;

procedure Tls;
var
  Response: TClientResponse;
begin
  Raises(@TlsWithoutCa, EHttpConnection, 'TLS: unknown CA is rejected');
  Response := Http.WithOptions(['verify', Dir + '/ca.pem']).Get('https://localhost:18222/echo');
  Ok(Response.Ok, 'TLS with a given CA');
  Raises(@TlsOtherName, EHttpConnection, 'TLS: certificate for another name is rejected');
  Ok(Http.WithoutVerifying.Get('https://localhost:18223/echo').Ok, 'WithoutVerifying');
  { the server closes the idle connection: the next POST must open another one, without an error }
  Http.WithOptions(['verify', Dir + '/ca.pem']).Get('https://localhost:18222/ephemeral');
  Http.Get(BaseUrl + '/ephemeral');
  Sleep(500);
  Ok(Http.WithOptions(['verify', Dir + '/ca.pem']).Post('https://localhost:18222/echo', ['a', 1]).Ok and Http.Post(BaseUrl + '/echo', ['a', 1]).Ok,
    'a connection the server closed is not reused');
  Raises(@TlsWithoutCa, EHttpConnection, 'an unverified connection is not reused by a verifying client');
end;

procedure Concurrent;
var
  RequestPool: TRequestPool;
  I: Integer;
  Started: Int64;
  Good: Boolean;
begin
  RequestPool := Http.Pool;
  for I := 0 to 9 do RequestPool.Add.Get(BaseUrl + '/wait?i=' + IntToStr(I));
  RequestPool.Add('echo').WithToken('t').Post(BaseUrl + '/echo', ['i', 7]);
  RequestPool.Add('bad').Get('http://127.0.0.1:18299/');
  RequestPool.Add('retry').Retry(3, 5).Get(BaseUrl + '/failure2?pool');
  Started := GetTickCount64;
  RequestPool.Send(5);
  Started := GetTickCount64 - Started;
  Good := True;
  for I := 0 to 9 do
    if not RequestPool[I].Ok or (RequestPool[I].Value('ok') <> 'true') then Good := False;
  Ok(Good and (Started > 350) and (Started < 1500), 'Pool: 10 of 200 ms, 5 at a time, in ' + IntToStr(Started) + ' ms');
  Ok((RequestPool.Named('echo').Value('body') = '{"i":7}') and (RequestPool.Named('echo').Value('headers.authorization') = 'Bearer t'), 'Pool: by name');
  Ok(RequestPool.Named('bad').ConnectionFailed and RequestPool.Named('bad').Failed and (RequestPool.Named('bad').Error <> ''), 'Pool: a connection failure does not take down the others');
  Same(RequestPool.Named('retry').Value('turn'), '3', 'Pool with Retry');
end;

function Response(Request: TClientRequest): TFakeResponse;
begin
  Result := Http.Response('{"url":"' + Request.Url + '"}', 201);
end;

function IsPost(Request: TClientRequest): Boolean;
begin
  Result := Request.Method = 'POST';
end;

procedure Fake;
var
  Worker: TRenew;
begin
  Http.Fake('github.com/*', Http.Response(ParseJson('{"foo":"bar"}'), 200));
  Http.Fake('text.test', 'Hello', 202);
  Http.Fake('drops.test/*', Http.FailedConnection);
  Http.FakeSequence('seq.test/*').Push('one').Push(ParseJson('{"n":2}'), 201).PushStatus(404);
  Same(Http.Get('https://github.com/x').Value('foo') + Http.Get('http://text.test').Body, 'barHello', 'Fake by URL pattern');
  Same(Http.Get('http://seq.test/').Body + Http.Get('http://seq.test/').Value('n') + IntToStr(Http.Get('http://seq.test/').Status), 'one2404', 'FakeSequence');
  Raises(@SequenceEnded, EHttpClient, 'sequence exhausted');
  Raises(@SimulatedFailure, EHttpConnection, 'simulated failure');
  Ok(Http.Get(BaseUrl + '/echo').Value('method') = 'GET', 'URL without a test response goes to the network');
  Http.PreventStrayRequests;
  Raises(@Lost, EHttpClient, 'PreventStrayRequests', 'https://example.com/x');
  Http.AllowStrayRequests(['127.0.0.1:18221/*']);
  Ok(Http.Get(BaseUrl + '/echo').Ok, 'AllowStrayRequests');
  Http.StopFaking;

  Http.Fake;
  Http.AssertNothingSent;
  Http.WithHeaders(['X-First', 'foo']).Post('http://example.com/users', ['name', 'Anna', 'role', 'Developer']);
  Http.AsForm.Post('http://example.com/form', ['a', 'b c']);
  Worker := TRenew.Create;
  Http.AssertSent(@Worker.Verify);
  Http.AssertSent(@IsPost);
  Http.AssertSent('example.com/users');
  Http.AssertNotSent('other.com/*');
  Http.AssertSentCount(2);
  Same(Http.Recorded(1)['a'], 'b c', 'Recorded for a form');
  Raises(@WrongCount, EAssertionFailed, 'AssertSentCount catches it');
  Raises(@WasNotSent, EAssertionFailed, 'AssertSent catches it');
  Http.StopFaking;
  Http.Fake(@Response);
  Same(Http.Get('http://a.b/c').Value('url'), 'http://a.b/c', 'Fake with a function');
  Http.StopFaking;
end;

procedure Parallel(Index: Integer);
var
  I: Integer;
begin
  for I := 1 to 150 do
    if Http.Post(BaseUrl + '/echo', ['i', Index * 1000 + I]).Value('body') <> '{"i":' + IntToStr(Index * 1000 + I) + '}' then
      raise Exception.Create('response swapped');
end;

procedure Speed;
var
  Ticks: Int64;
  I, Before: Integer;
begin
  Before := StrToInt(Http.Get(BaseUrl + '/connections').Body);
  Ticks := NowNanos;
  for I := 1 to 300 do Http.Get(BaseUrl + '/text');
  WriteLn('Get with a reused connection (Python server): ', NanosPer(Ticks, 300) / 1000:0:0, ' us');
  Ok(StrToInt(Http.Get(BaseUrl + '/connections').Body) - Before <= 1, '300 requests without opening a new connection');
end;

begin
  Dir := TempDir('http');
  Capture(FixturesDir + 'certs.sh', [Dir]);
  P1 := Spawn('/usr/bin/env', ['python3', '-I', FixturesDir + 'http.py', '18221']);
  P2 := Spawn('/usr/bin/env', ['python3', '-I', FixturesDir + 'http.py', '18222', Dir + '/localhost-all.pem']);
  P3 := Spawn('/usr/bin/env', ['python3', '-I', FixturesDir + 'http.py', '18223', Dir + '/other-all.pem']);
  try
    BeginScope;
    if not WaitPort(18221) or not WaitPort(18222) or not WaitPort(18223) then raise Exception.Create('servers did not start');
    Basic;
    Tls;
    Concurrent;
    Fake;
    Ok(InThreads(6, @Parallel), '6 threads without mixing up responses');
    Speed;
    EndScope;
  finally
    Stop(P1);
    Stop(P2);
    Stop(P3);
  end;
  Finish;
end.
