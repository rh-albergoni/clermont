{ Clermont.HttpClient against a local server (18221 http, 18222 valid https, 18223 https with another name) }
program test_httpclient;

{$mode objfpc}{$H+}

uses
  {$ifdef unix}cthreads,{$endif} SysUtils, Classes, Process, Clermont.Scope, Clermont.Json, Clermont.Support, Clermont.HttpClient, InfraKit;

const
  B = 'http://127.0.0.1:18221';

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

procedure Status500; begin Http.Get(B + '/status/500').Throw; end;
procedure Automatic; begin Http.Throw.Get(B + '/status/404'); end;
procedure WithoutServer; begin Http.Get('http://127.0.0.1:18299/'); end;
procedure NoDns; begin Http.ConnectTimeout(3).Get('http://does-not-exist.invalid/'); end;
procedure Stall; begin Http.Timeout(1).Get(B + '/slow'); end;
procedure Drip; begin Http.Timeout(1).Get(B + '/drip'); end;
procedure Close; begin Http.Get(B + '/close'); end;
procedure Half; begin Http.Timeout(2).Get(B + '/half'); end;
procedure Inject; begin Http.WithHeader('X-A', 'b'#13#10'X-Evil: 1').Get(B); end;
procedure InjectName; begin Http.WithHeader('X-A: b'#10'X', 'b').Get(B); end;
procedure InjectUrl; begin Http.Get(B + '/a b'#13#10'X: 1'); end;
procedure OtherScheme; begin Http.Get('file:///etc/passwd'); end;
procedure Unix_; begin Http.Get('http://unix:/tmp/x.sock:/'); end;
procedure TlsWithoutCa; begin Http.Get('https://localhost:18222/'); end;
procedure TlsOtherName; begin Http.WithOptions(['verify', Dir + '/ca.pem']).Get('https://localhost:18223/'); end;
procedure EverythingFails; begin Http.Retry(2, 5).Get(B + '/status/503'); end;
procedure BigBody; begin Http.WithOptions(['max_body', 1000000]).Get(B + '/big'); end;
procedure Lost; begin Http.Get('https://example.com/x?token=abc'); end;
procedure SequenceEnded; begin Http.Get('http://seq.test/'); end;
procedure WrongCount; begin Http.AssertSentCount(99); end;
procedure WasNotSent; begin Http.AssertSent('nothing.test/*'); end;
procedure SimulatedFailure; begin Http.Get('http://drops.test/'); end;

function Echo(R: TClientResponse; const Path: string): string;
begin
  Result := R.Value(Path);
end;

procedure Basic;
var
  R: TClientResponse;
  J: TJson;
  T: TRenew;
  I: Integer;
  C: string;
begin
  R := Http.Get(B + '/echo', ['name', 'José & Co', 'p', 1, 'b', True]);
  Same(Echo(R, 'path'), '/echo?name=Jos%C3%A9%20%26%20Co&p=1&b=1', 'Get with a query');
  Ok(R.Ok and R.Successful and not R.Failed and (R.Status = 200) and (R.Header('content-type') = 'application/json'), 'Response');
  Same(Http.WithQueryParameters(['a', 1]).WithQueryParameters(['b', 2]).Get(B + '/echo?x=0').Value('path'), '/echo?x=0&a=1&b=2', 'WithQueryParameters');
  R := Http.WithHeaders(['X-One', '1', 'X-Two', 'two']).WithToken('tok').AcceptJson.WithUserAgent('app/2').Post(B + '/echo', ['name', 'ção', 'n', 5, 'j', ParseJson('[1]')]);
  Same(Echo(R, 'headers.x-one') + Echo(R, 'headers.x-two') + Echo(R, 'headers.authorization') + Echo(R, 'headers.accept') + Echo(R, 'headers.user-agent'),
    '1twoBearer tokapplication/jsonapp/2', 'headers');
  Same(Echo(R, 'method') + Echo(R, 'headers.content-type') + Echo(R, 'sha'), 'POSTapplication/json' +
    Capture('/bin/sh', ['-c', 'printf ''{"name":"ção","n":5,"j":[1]}'' | sha256sum | cut -c1-64 | tr -d "\n"']), 'Post JSON');
  R := Http.AsForm.Post(B + '/echo', ['name', 'a b&c', 'list', ParseJson('{"x":[1,2]}')]);
  Same(Echo(R, 'body') + '|' + Echo(R, 'headers.content-type'), 'name=a%20b%26c&list%5Bx%5D%5B0%5D=1&list%5Bx%5D%5B1%5D=2|application/x-www-form-urlencoded', 'AsForm');
  R := Http.Attach('doc', 'content'#0#13#10, 'fo"to.jpg', 'image/jpeg').Post(B + '/echo', ['field', 'value']);
  C := Echo(R, 'body');
  Ok(Str.Contains(C, 'name="field"'#13#10#13#10'value'#13#10) and Str.Contains(C, 'name="doc"; filename="fo%22to.jpg"'#13#10'Content-Type: image/jpeg'#13#10#13#10'content'#0#13#10#13#10'--') and
    Str.StartsWith(Echo(R, 'headers.content-type'), 'multipart/form-data; boundary='), 'multipart');
  Same(Echo(Http.WithBody('raw', 'text/x').Put(B + '/echo'), 'body') + Echo(Http.WithBody('raw', 'text/x').Send('OPTIONS', B + '/echo'), 'headers.content-type'), 'rawtext/x', 'WithBody and Send');
  J := TJson.New(jkObject);
  J.Add('a', TJson.New(jkNumber, '1'));
  Same(Echo(Http.Patch(B + '/echo', J), 'method') + Echo(Http.Delete(B + '/echo', ['id', 3]), 'body'), 'PATCH{"id":3}', 'Patch and Delete');
  Same(Echo(Http.WithBasicAuth('us', 'se:cret').Get(B + '/echo'), 'headers.authorization'), 'Basic ' + Str.ToBase64('us:se:cret'), 'WithBasicAuth');
  Same(Echo(Http.Get('http://u:p%40x@127.0.0.1:18221/echo'), 'headers.authorization'), 'Basic ' + Str.ToBase64('u:p@x'), 'user in the URL');
  R := Http.Head(B + '/echo');
  Ok(R.Ok and (R.Body = ''), 'Head');
  Same(Http.BaseUrl(B + '/').WithUrlParameters(['id', 'a/b', 'v', 'x/y']).Get('/echo/{id}/{+v}').Value('path'), '/echo/a%2Fb/x/y', 'BaseUrl and WithUrlParameters');
  Ok(Http.Get(B + '/text').Json = nil, 'body that is not JSON');
  Ok(Length(Http.Get(B + '/big').Body) = 3000000, '3 MB response');
  Ok(Length(Http.Get(B + '/pieces').Body) = 90000, 'chunked');
  C := StringOfChar('z', 5000000);
  Same(Http.WithBody(C, 'text/plain').Post(B + '/echo').Value('sha'), Capture('/bin/sh', ['-c', 'head -c 5000000 /dev/zero | tr "\0" z | sha256sum | cut -c1-64 | tr -d "\n"']), '5 MB upload');

  { statuses }
  R := Http.Get(B + '/status/404');
  Ok(R.NotFound and R.ClientError and R.Failed and not R.ServerError, '404 does not raise an exception by itself');
  Ok(Http.Get(B + '/status/204').NoContent and Http.Get(B + '/status/422').UnprocessableEntity, '204 and 422');
  Raises(@Status500, EHttpRequest, 'Throw', '500');
  Raises(@Automatic, EHttpRequest, 'Throw on the request', '404');
  Ok(R.ThrowIf(False) = R, 'ThrowIf');
  Raises(@WithoutServer, EHttpConnection, 'no server');
  Raises(@NoDns, EHttpConnection, 'no DNS');
  I := GetTickCount64;
  Raises(@Stall, EHttpConnection, 'timeout', 'imed out');
  Ok(GetTickCount64 - I < 1500, 'respects the Timeout');
  I := GetTickCount64;
  Raises(@Drip, EHttpConnection, 'a slow trickle response also times out');
  Ok(GetTickCount64 - I < 1700, 'Timeout covers the whole response');
  Raises(@Close, EHttpConnection, 'server closes without answering');
  Raises(@Half, EHttpConnection, 'truncated response');
  Raises(@BigBody, EHttpConnection, 'max_body');
  Raises(@Inject, EHttpClient, 'line break in the header value');
  Raises(@InjectName, EHttpClient, 'line break in the header name');
  Raises(@InjectUrl, EHttpConnection, 'line break in the URL');
  Raises(@OtherScheme, EHttpConnection, 'file://');
  Raises(@Unix_, EHttpConnection, 'unix socket in the URL');

  { redirects }
  Same(Http.Post(B + '/redir', ['a', 1]).Value('method') + Http.Post(B + '/redir', ['a', 1]).Value('path'), 'GET/echo?got=redir', '302 becomes GET');
  R := Http.Post(B + '/redir307', ['a', 1]);
  Same(R.Value('method') + R.Value('body') + R.EffectiveUri, 'POST{"a":1}' + B + '/echo', '307 keeps the method and the body');
  Same(Http.WithToken('secret').Get(B + '/redir').Value('headers.authorization'), 'Bearer secret', 'same server keeps the token');
  Same(Http.WithToken('secret').Get(B + '/redirout').Value('headers.authorization', 'nothing'), 'nothing', 'another server does not get the token');
  Ok(Http.WithoutRedirecting.Get(B + '/redir').Status = 302, 'WithoutRedirecting');
  Ok((Http.Get(B + '/loop').Status = 302) and (Http.Get(B + '/doc').Status = 302), 'a loop and file:// stop at the 302');

  { retries }
  R := Http.Retry(3, 5).Get(B + '/failure2');
  Same(R.Value('turn'), '3', 'Retry until it works');
  Raises(@EverythingFails, EHttpRequest, 'Retry exhausted', '503');
  Ok(Http.Retry(2, 5, False).Get(B + '/status/503').ServerError, 'Retry without an exception at the end');
  Http.Retry([1, 1, 1], False).Get(B + '/status/500?r=4');
  T := TRenew.Create;
  R := Http.WithToken('stale').Retry(3, 1, @T.When, False).Get(B + '/status/401');
  Ok((T.Times = 2) and R.Unauthorized, 'Retry with a condition');
  Ok(Http.Retry(3, 1, @OnlyConnection, False).Get(B + '/status/500').ServerError, 'the condition prevents the retry');

  { connections }
  C := Http.Get(B + '/echo').Value('connection');
  Same(Http.Get(B + '/echo').Value('connection'), C, 'reuses the connection');
end;

procedure Tls;
var
  R: TClientResponse;
begin
  Raises(@TlsWithoutCa, EHttpConnection, 'TLS: unknown CA is rejected');
  R := Http.WithOptions(['verify', Dir + '/ca.pem']).Get('https://localhost:18222/echo');
  Ok(R.Ok, 'TLS with a given CA');
  Raises(@TlsOtherName, EHttpConnection, 'TLS: certificate for another name is rejected');
  Ok(Http.WithoutVerifying.Get('https://localhost:18223/echo').Ok, 'WithoutVerifying');
  { the server closes the idle connection: the next POST must open another one, without an error }
  Http.WithOptions(['verify', Dir + '/ca.pem']).Get('https://localhost:18222/ephemeral');
  Http.Get(B + '/ephemeral');
  Sleep(500);
  Ok(Http.WithOptions(['verify', Dir + '/ca.pem']).Post('https://localhost:18222/echo', ['a', 1]).Ok and Http.Post(B + '/echo', ['a', 1]).Ok,
    'a connection the server closed is not reused');
  Raises(@TlsWithoutCa, EHttpConnection, 'an unverified connection is not reused by a verifying client');
end;

procedure Concurrent;
var
  P: TRequestPool;
  I: Integer;
  T: Int64;
  Good: Boolean;
begin
  P := Http.Pool;
  for I := 0 to 9 do P.Add.Get(B + '/wait?i=' + IntToStr(I));
  P.Add('echo').WithToken('t').Post(B + '/echo', ['i', 7]);
  P.Add('bad').Get('http://127.0.0.1:18299/');
  P.Add('retry').Retry(3, 5).Get(B + '/failure2?pool');
  T := GetTickCount64;
  P.Send(5);
  T := GetTickCount64 - T;
  Good := True;
  for I := 0 to 9 do
    if not P[I].Ok or (P[I].Value('ok') <> 'true') then Good := False;
  Ok(Good and (T > 350) and (T < 1500), 'Pool: 10 of 200 ms, 5 at a time, in ' + IntToStr(T) + ' ms');
  Ok((P.Named('echo').Value('body') = '{"i":7}') and (P.Named('echo').Value('headers.authorization') = 'Bearer t'), 'Pool: by name');
  Ok(P.Named('bad').ConnectionFailed and P.Named('bad').Failed and (P.Named('bad').Error <> ''), 'Pool: a connection failure does not take down the others');
  Same(P.Named('retry').Value('turn'), '3', 'Pool with Retry');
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
  T: TRenew;
begin
  Http.Fake('github.com/*', Http.Response(ParseJson('{"foo":"bar"}'), 200));
  Http.Fake('text.test', 'Hello', 202);
  Http.Fake('drops.test/*', Http.FailedConnection);
  Http.FakeSequence('seq.test/*').Push('one').Push(ParseJson('{"n":2}'), 201).PushStatus(404);
  Same(Http.Get('https://github.com/x').Value('foo') + Http.Get('http://text.test').Body, 'barHello', 'Fake by URL pattern');
  Same(Http.Get('http://seq.test/').Body + Http.Get('http://seq.test/').Value('n') + IntToStr(Http.Get('http://seq.test/').Status), 'one2404', 'FakeSequence');
  Raises(@SequenceEnded, EHttpClient, 'sequence exhausted');
  Raises(@SimulatedFailure, EHttpConnection, 'simulated failure');
  Ok(Http.Get(B + '/echo').Value('method') = 'GET', 'URL without a test response goes to the network');
  Http.PreventStrayRequests;
  Raises(@Lost, EHttpClient, 'PreventStrayRequests', 'https://example.com/x');
  Http.AllowStrayRequests(['127.0.0.1:18221/*']);
  Ok(Http.Get(B + '/echo').Ok, 'AllowStrayRequests');
  Http.StopFaking;

  Http.Fake;
  Http.AssertNothingSent;
  Http.WithHeaders(['X-First', 'foo']).Post('http://example.com/users', ['name', 'Anna', 'role', 'Developer']);
  Http.AsForm.Post('http://example.com/form', ['a', 'b c']);
  T := TRenew.Create;
  Http.AssertSent(@T.Verify);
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
    if Http.Post(B + '/echo', ['i', Index * 1000 + I]).Value('body') <> '{"i":' + IntToStr(Index * 1000 + I) + '}' then
      raise Exception.Create('response swapped');
end;

procedure Speed;
var
  T: Int64;
  I, Before: Integer;
begin
  Before := StrToInt(Http.Get(B + '/connections').Body);
  T := NowNanos;
  for I := 1 to 300 do Http.Get(B + '/text');
  WriteLn('Get with a reused connection (Python server): ', NanosPer(T, 300) / 1000:0:0, ' us');
  Ok(StrToInt(Http.Get(B + '/connections').Body) - Before <= 1, '300 requests without opening a new connection');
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
