{ Review of HTTP, routes, container and errors: hostile inputs and edge cases. }
program test_http_rev;
{$mode delphi}{$H+}
uses
  {$ifdef unix}cthreads, cwstring,{$endif} Classes, SysUtils, DateUtils,
  Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Lang, Clermont.Config, Clermont.Container, Clermont.Http, Clermont.Routing, Clermont.Middleware, Clermont.Exceptions, Clermont.Console, Clermont.Support, Clermont.Database, Clermont.App;

type
  TPerson = class(TBindable)
  private
    FId: Int64;
  public
    class function ResolveRouteBinding(const Value, Field: string): TBindable; override;
  published
    property Id: Int64 read FId write FId;
  end;
  TRoleRequest = class(TFormRequest)
  protected
    function Rules: TStringArray; override;
    procedure PrepareForValidation; override;
  end;
  TC = class(TController)
  private
    FTimes: Integer;
  public
    function Echo(Request: TRequest): TObject;
    function Files(Request: TRequest): TObject;
    function Param(Request: TRequest): TObject;
    function Role(Request: TRoleRequest): TObject;
    function View(Person: TPerson): TObject;
    function Account(Request: TRequest): TObject;
    function IpOf(Request: TRequest): TObject;
    function Go(Request: TRequest): TObject;
    function Low(Request: TRequest): TObject;
    function Biscuit(Request: TRequest): TObject;
    function Breaks(Request: TRequest): TObject;
    function BreakDestructor(Request: TRequest): TObject;
  end;
  TExplode = class(TManaged)
    destructor Destroy; override;
  end;
  TBefore = class(TMiddleware)
  public
    function Handle(Request: TRequest; Next: TNext): TResponse; override;
  end;
  TOnTheWayBack = class(TMiddleware)
  public
    function Handle(Request: TRequest; Next: TNext): TResponse; override;
  end;
  TBadFinish = class(TMiddleware)
  public
    function Handle(Request: TRequest; Next: TNext): TResponse; override;
    procedure Terminate(Request: TRequest; Response: TResponse); override;
  end;

  { container }
  IDebugged = interface
    ['{0D3E4C54-96AA-4C0A-8E56-8A7C7A5B1001}']
  end;
  TPerRequest = class(TService, IDebugged)
  end;
  TKeepRequest = class(TService)
  private
    FD: IDebugged;
  published
    property Debugged: IDebugged read FD write FD;
  end;
  TNeverStarts = class(TService)
  public
    procedure Injected; override;
    destructor Destroy; override;
  end;
  EBad = class(Exception);

var
  Failures: Integer = 0;
  Ends: Integer = 0;
  Dead: Integer = 0;
  Entries: TStringList;

procedure Ok(const Name: string; Condition: Boolean; const Extra: string = '');
begin
  if Condition then WriteLn('ok    ', Name)
  else
  begin
    WriteLn('FAILURE ', Name, '  ', Copy(Extra, 1, 400));
    Inc(Failures);
  end;
end;

procedure Note(const Level, Msg: string);
begin
  Entries.Add(Msg);
end;

class function TPerson.ResolveRouteBinding(const Value, Field: string): TBindable;
var
  Person: TPerson;
  Count: Int64;
begin
  if not TryStrToInt64(Value, Count) or (Count <= 0) then Exit(nil);
  Person := TPerson.Create;
  Person.Id := Count;
  Result := Person;
end;

function TRoleRequest.Rules: TStringArray;
begin
  Result := ['role', 'required|string'];
end;

procedure TRoleRequest.PrepareForValidation;
begin
  Merge(['role', 'common']);
end;

function TC.Echo(Request: TRequest): TObject; begin Result := Request.All; end;
function TC.Param(Request: TRequest): TObject; begin Result := Obj(['v', Request.Route('v')]); end;
function TC.Role(Request: TRoleRequest): TObject; begin Result := Obj(['role', Request.Validated('role'), 'input', Request.Input('role')]); end;
function TC.View(Person: TPerson): TObject; begin Result := Person; end;
function TC.IpOf(Request: TRequest): TObject; begin Result := Obj(['ip', Request.Ip, 'host', Request.Host, 's', Request.IsSecure]); end;
function TC.Go(Request: TRequest): TObject; begin Result := Response.Redirect(Request.Input('to')); end;
function TC.Low(Request: TRequest): TObject; begin Result := Response.Stream(TStringStream.Create('x'), 'text/plain', Request.Input('name')); end;
function TC.Biscuit(Request: TRequest): TObject; begin Result := Response.NoContent.Cookie('c', Request.Input('v'), 5, Request.Input('path', '/')); end;
function TC.Breaks(Request: TRequest): TObject; begin raise EBad.Create('internal secret'); Result := nil; end;
function TC.BreakDestructor(Request: TRequest): TObject; begin TExplode.Create; Result := Obj(['a', 1]); end;

function TC.Files(Request: TRequest): TObject;
var
  UploadedFile: TUploadedFile;
  List: TJson;
begin
  List := TJson.New(jkArray);
  for UploadedFile in Request.Files do List.Add('', Obj(['field', UploadedFile.Field, 'name', UploadedFile.ClientName, 'size', UploadedFile.Size]));
  Result := Obj(['files', List, 'fields', Request.All]);
end;

function TC.Account(Request: TRequest): TObject;
begin
  Inc(FTimes);
  Result := Obj(['n', FTimes]);
end;

destructor TExplode.Destroy;
begin
  inherited Destroy;
  raise EBad.Create('in the destructor');
end;

function TBefore.Handle(Request: TRequest; Next: TNext): TResponse; begin raise EBad.Create('before'); Result := nil; end;
function TOnTheWayBack.Handle(Request: TRequest; Next: TNext): TResponse; begin Next(Request); raise EHttp.Create(418, 'on the way back'); Result := nil; end;
function TBadFinish.Handle(Request: TRequest; Next: TNext): TResponse; begin Result := Next(Request); end;
procedure TBadFinish.Terminate(Request: TRequest; Response: TResponse); begin Inc(Ends); raise EBad.Create('at the end'); end;
procedure TNeverStarts.Injected; begin raise EBad.Create('database down'); end;
destructor TNeverStarts.Destroy; begin Inc(Dead); inherited Destroy; end;

procedure Routes;
var
  Value: TC;
begin
  Value := Route.Controller<TC>;
  Route.Post('/echo', Value.Echo);
  Route.Get('/echo', Value.Echo);
  Route.Post('/files', Value.Files);
  Route.Get('/unguarded/{v}', Value.Param);
  Route.Get('/slug/{v}', Value.Param).Where('v', '[a-z-]+');
  Route.Get('/num/{v}', Value.Param).WhereNumber('v');
  Route.Get('/opt/{v?}', Value.Param);
  Route.Get('/rest/{v}', Value.Param).Where('v', '.*');
  Route.Post<TRoleRequest>('/role', Value.Role);
  Route.Get<TPerson>('/people/{person}', Value.View);
  Route.Get('/account', Value.Account);
  Route.Get('/ip', Value.IpOf);
  Route.Get('/go', Value.Go);
  Route.Get('/low', Value.Low);
  Route.Get('/biscuit', Value.Biscuit);
  Route.Get('/breaks', Value.Breaks);
  Route.Get('/break-destructor', Value.BreakDestructor);
  Route.Get('/m/before', Value.Account).Middleware(TBefore);
  Route.Get('/m/back', Value.Account).Middleware(TOnTheWayBack);
  Route.Get('/m/finish', Value.Account).Middleware(TBadFinish);
  Route.Get('/signed/{v}', Value.Param).Name('signed').Middleware('signed');
  Route.Get('/signed2/{v}', Value.Param).Name('signed2').Middleware('signed:page');
end;

function Ask(const Text, Url: string; const Body: string = ''; const Kind: string = ''): TResponse;
begin
  if Kind = '' then Result := App.Handle(Text, Url, Body) else Result := App.Handle(Text, Url, Body, ['Content-Type', Kind]);
end;

procedure Wait(const Name: string; Response: TResponse; Status: Integer; const Body: string);
begin
  Ok(Name, (Response.Status = Status) and ((Body = '') or (Response.Content = Body)), IntToStr(Response.Status) + ' ' + Response.Content);
end;

const
  Mp = 'multipart/form-data; boundary=XX';

function Part(const Disp, Value: string): string;
begin
  Result := '--XX'#13#10'Content-Disposition: ' + Disp + #13#10#13#10 + Value + #13#10;
end;

procedure TestInput;
var
  Text: string;
  I: Integer;
  Response: TResponse;
  Started: QWord;
begin
  Response := Ask('POST', '/role', '{"role":"admin","role":"admin"}', 'application/json');
  Wait('Merge beats a repeated key in the JSON', Response, 200, '{"role":"common","input":"common"}');
  Wait('duplicate key: the last one wins', Ask('POST', '/echo', '{"a":1,"a":2}', 'application/json'), 200, '');

  Response := Ask('POST', '/files', Part('form-data; name="filename"', 'text') + '--XX--', Mp);
  Wait('text field named filename', Response, 200, '{"files":[],"fields":{"filename":"text"}}');
  Response := Ask('POST', '/files', Part('form-data; name="a"; filename="with \"quotes\" ;x=1.txt"', 'abc') + '--XX--', Mp);
  Wait('file name with quotes and ;', Response, 200, '{"files":[{"field":"a","name":"with \"quotes\" ;x=1.txt","size":3}],"fields":{}}');
  Response := Ask('POST', '/files', Part('form-data; name="a"; filename="../../etc/passwd"', 'abc') + '--XX--', Mp);
  Wait('path in the file name', Response, 200, '{"files":[{"field":"a","name":"passwd","size":3}],"fields":{}}');
  Wait('multipart without an end', Ask('POST', '/files', Part('form-data; name="a"', 'x'), Mp), 400, '');
  Wait('multipart cut at the boundary', Ask('POST', '/files', Part('form-data; name="a"', 'x') + '--X', Mp), 400, '');
  Wait('multipart without a boundary', Ask('POST', '/files', 'x', 'multipart/form-data'), 400, '');
  Wait('multipart without a name', Ask('POST', '/files', Part('form-data', 'x') + '--XX--', Mp), 400, '');

  Wait('JSON nested too deep', Ask('POST', '/echo', StringOfChar('[', 100000), 'application/json'), 400, '');
  Wait('JSON with #0', Ask('POST', '/echo', '{"a":1}'#0'x', 'application/json'), 400, '');
  Wait('lone surrogate', Ask('POST', '/echo', '{"a":"\ud800"}', 'application/json'), 400, '');
  Wait('number 1e999 in Echo', Ask('POST', '/echo', '{"a":1e999}', 'application/json'), 200, '');
  Text := '[1';
  for I := 1 to 900000 do Text := Text + ',1';
  Started := GetTickCount64;
  Response := Ask('POST', '/echo', Text + ']', 'application/json');
  Ok('list with 900 thousand items in linear time (' + IntToStr(GetTickCount64 - Started) + ' ms)', (Response.Status = 200) and (GetTickCount64 - Started < 6000));
  { each query key is looked up in the body }
  Text := '{"k":1';
  for I := 1 to 150000 do Text := Text + ',"k' + IntToStr(I) + '":1';
  Text := Text + '}';
  Started := GetTickCount64;
  Response := Ask('POST', '/echo?' + StringReplace(StringOfChar('&', 900), '&', 'zz=1&', [rfReplaceAll]), Text, 'application/json');
  Ok('huge object plus repeated query (' + IntToStr(GetTickCount64 - Started) + ' ms)', Response.Status = 200);
end;

{ whoever reads the input first may be in an inner scope (a Chunk batch, a Sync job) }
procedure TestInnerScope;
var
  Request: TRequest;
  Instance: TJson;
begin
  Request := MakeRequest('POST', '/x?q=1', '{"a":{"b":[1,2]}}', ['Content-Type', 'application/json']);
  Instance := Obj(['fixed', 1]);
  BeginScope;
  Request.Input('a.b.0');
  Request.Query('q');
  Request.SetAttribute('who', 'anna');
  Request.Merge(['fresh', Obj(['c', ListOf(['x'])])]);
  Instance.Put('n', 7);
  Instance.Add('list', ListOf([Obj(['d', 'deep'])]));
  EndScope;
  BeginScope;
  Obj(['dirty', StringOfChar('z', 500)]);
  Ok('input read in an inner scope stays valid', ObjectToJson(Request.All) = '{"a":{"b":[1,2]},"q":"1","fresh":{"c":["x"]}}', ObjectToJson(Request.All));
  Ok('  query and attribute', (Request.Query('q') = '1') and (Request.Attribute('who') = 'anna'));
  Ok('  outer tree', ObjectToJson(Instance) = '{"fixed":1,"n":7,"list":[{"d":"deep"}]}', ObjectToJson(Instance));
  EndScope;
end;

procedure TestTextAndTime;

  function Hour(const Text: string): string;
  var
    Moment: TDateTime;
  begin
    if ParseIsoDate(Text, Moment) then Result := FormatDateTime('hh:nn', Moment) else Result := 'invalid';
  end;

begin
  try
    ParseJson('{"a":"'#$E9'"}');
    Ok('ParseJson rejects text that is not UTF-8', False);
  except
    on E: EJsonEncoding do Ok('ParseJson rejects text that is not UTF-8', True);
  end;
  Wait('body that is not UTF-8: its own message', Ask('POST', '/echo', '{"a":"'#$E9'"}', 'application/json'), 400, '{"message":"' + Trans('http.invalid_utf8') + '"}');
  Carbon.SetTimezone('America/New_York');
  Ok('repeated hour at the end of daylight saving time', (Hour('2026-11-01T05:30:00Z') = '01:30') and (Hour('2026-11-01T06:30:00Z') = '01:30') and
    (Hour('2026-11-01T07:30:00Z') = '02:30') and (Hour('2026-11-01T04:30:00Z') = '00:30'), Hour('2026-11-01T06:30:00Z'));
  Ok('start of daylight saving time', (Hour('2026-03-08T06:30:00Z') = '01:30') and (Hour('2026-03-08T07:30:00Z') = '03:30'));
end;

procedure TestUrls;
var
  Response: TResponse;
begin
  Wait('%2F stays inside the parameter', Ask('GET', '/unguarded/a%2Fb'), 200, '{"v":"a/b"}');
  Wait('%00 in the parameter', Ask('GET', '/unguarded/a%00b'), 200, '');
  Wait('invalid UTF-8', Ask('GET', '/unguarded/%FF'), 400, '');
  Wait('// does not match an empty parameter', Ask('GET', '/unguarded//x'), 404, '');
  Wait('.. does not go up', Ask('GET', '/unguarded/../breaks'), 404, '');
  Wait('simple constraint', Ask('GET', '/slug/abc-d'), 200, '{"v":"abc-d"}');
  Wait('constraint rejects a trailing line break', Ask('GET', '/slug/abc%0A'), 404, '');
  Wait('number with %0A', Ask('GET', '/num/12%0A'), 404, '');
  Wait('encoded number', Ask('GET', '/num/%31%32'), 200, '{"v":"12"}');
  Wait('optional missing', Ask('GET', '/opt'), 200, '{"v":""}');
  Wait('optional with a trailing slash', Ask('GET', '/opt/'), 200, '{"v":""}');
  Wait('.* with slashes', Ask('GET', '/rest/a/b/c'), 200, '{"v":"a/b/c"}');
  Wait('absurd id on the model', Ask('GET', '/people/99999999999999999999999'), 404, '');
  Wait('id with text', Ask('GET', '/people/1%20or%201=1'), 404, '');
  Wait('controller keeps no state 1', Ask('GET', '/account'), 200, '{"n":1}');
  Wait('controller keeps no state 2', Ask('GET', '/account'), 200, '{"n":1}');
  Wait('_method does not change the verb', Ask('POST', '/echo?_method=DELETE'), 200, '');
  Response := Ask('HEAD', '/account');
  Ok('HEAD without a body', (Response.Status = 200) and (Response.Content = ''));
  Wait('OPTIONS', Ask('OPTIONS', '/echo'), 200, '');
end;

procedure TestHeaders;
var
  Response: TResponse;
begin
  Response := Ask('GET', '/go?to=/x%0D%0ASet-Cookie:%20a=b');
  Ok('redirect with CRLF', (Response.Status = 500) and (Pos(#10, Response.Headers) = 0), IntToStr(Response.Status) + Response.Headers);
  Response := Ask('GET', '/low?name=a%22%3B%20filename%3Dbad.exe%0D%0AX-A:%201');
  Ok('Content-Disposition with quotes and CRLF', (Response.Status = 200) and (Pos(#10, Response.Headers) = 0) and (Pos('"a"', Response.Headers) = 0), Response.Headers);
  Response := Ask('GET', '/biscuit?v=a%3B%20Domain%3Dx%0D%0AX:1');
  Ok('hostile cookie value', (Response.Status = 204) and (Pos('a%3B%20Domain%3Dx%0D%0AX%3A1;', Response.Headers) > 0), Response.Headers);
  Wait('hostile cookie attribute', Ask('GET', '/biscuit?v=a&path=/%3B%20Domain%3Dx'), 500, '');
end;

procedure TestProxies;
begin
  SetTrustedProxies(['127.0.0.1', '10.0.0.0/8']);
  Wait('X-Forwarded-For: the last untrusted one counts',
    App.Handle('GET', '/ip', '', ['Host', 'a.com', 'X-Forwarded-For', '1.1.1.1, 8.8.8.8, 10.1.2.3', 'X-Forwarded-Proto', 'https']), 200,
    '{"ip":"8.8.8.8","host":"a.com","s":true}');
  Wait('junk in X-Forwarded-For does not become an IP',
    App.Handle('GET', '/ip', '', ['Host', 'a.com', 'X-Forwarded-For', '<script>, 999.1.1.1']), 200, '{"ip":"127.0.0.1","host":"a.com","s":false}');
end;

procedure TestCors;

  function Origin(const Text, Url, Other: string): string;
  var
    Response: TResponse;
  begin
    if Text = 'OPTIONS' then Response := App.Handle(Text, Url, '', ['Origin', Other, 'Access-Control-Request-Method', 'DELETE', 'Access-Control-Request-Headers', 'X-One'])
    else Response := App.Handle(Text, Url, '', ['Origin', Other]);
    Result := Response.GetHeader('Access-Control-Allow-Origin') + '|' + Response.GetHeader('Access-Control-Allow-Credentials') + '|' + Response.GetHeader('Access-Control-Allow-Methods');
  end;

begin
  Config.Put('cors.paths', '*');
  Config.Put('cors.allowed_origins', 'https://good.com');
  Config.Put('cors.allowed_origins_patterns', 'https://*.store.com');
  Config.Put('cors.allowed_methods', '*');
  Config.Put('cors.allowed_headers', '*');
  Config.Put('cors.supports_credentials', True);
  ConfigureMiddleware;
  Route.Prepare;
  Ok('allowed origin, with credentials', Origin('GET', '/account', 'https://good.com') = 'https://good.com|true|', Origin('GET', '/account', 'https://good.com'));
  Ok('unknown origin gets nothing', Origin('GET', '/account', 'https://faulty.com') = '||');
  Ok('preflight from an unknown origin', Origin('OPTIONS', '/account', 'https://faulty.com') = '||');
  Ok('allowed preflight', Origin('OPTIONS', '/account', 'https://a.store.com') = 'https://a.store.com|true|DELETE');
  Ok('suffix in the middle of the domain', Origin('GET', '/account', 'https://a.store.com.faulty.com') = '||');
  Ok('prefix of an allowed origin', Origin('GET', '/account', 'https://good.com.faulty.com') = '||');
  Ok('null origin', Origin('GET', '/account', 'null') = '||');
  Ok('a 404 error also carries CORS', Origin('GET', '/does-not-exist', 'https://good.com') = 'https://good.com|true|');
  Ok('a 500 error also carries CORS', Origin('GET', '/breaks', 'https://good.com') = 'https://good.com|true|');
end;

procedure TestSignature;
var
  Text, Value: string;

  function Path(const Content: string): string;
  begin
    Result := Copy(Content, Length('http://localhost') + 1, MaxInt);
  end;

begin
  Text := Path(Url.SignedRoute('signed', ['v', 'john & co/x', 'b', 2, 'a', 'one two']));
  Wait('signed with accent, space and slash', Ask('GET', Text), 200, '{"v":"john & co/x"}');
  Wait('  tampered', Ask('GET', StringReplace(Text, 'b=2', 'b=3', [])), 403, '');
  Wait('  extra parameter', Ask('GET', Text + '&c=1'), 403, '');
  Wait('  repeated signature', Ask('GET', Text + '&signature=x'), 403, '');
  Wait('  signature as a list', Ask('GET', Text + '&signature[]=x'), 403, '');
  Value := StringReplace(Text, 'b=2&a=one%20two', 'a=one%20two&b=2', []);
  Wait('  reordered', Ask('GET', Value), 403, '');
  Wait('  no signature', Ask('GET', '/signed/1'), 403, '');
  Text := Path(Url.TemporarySignedRoute('signed', Now - OneMinute, ['v', 1]));
  Wait('expired', Ask('GET', Text), 403, '');
  Wait('  with expires changed', Ask('GET', StringReplace(Text, 'expires=', 'expires=9', [])), 403, '');
  Wait('ignored parameter', Ask('GET', Path(Url.SignedRoute('signed2', ['v', 1])) + '&page=2'), 200, '');
end;

procedure TestErrors;
var
  Response: TResponse;
begin
  Response := Ask('GET', '/breaks');
  Ok('500 without details', (Response.Status = 500) and (Pos('secret', Response.Content) = 0), Response.Content);
  Wait('exception before Next', Ask('GET', '/m/before'), 500, '');
  Wait('exception on the way back', Ask('GET', '/m/back'), 418, '{"message":"on the way back"}');
  Entries.Clear;
  Wait('exception in Terminate does not change the response', Ask('GET', '/m/finish'), 200, '{"n":1}');
  Ok('  went to the log', (Ends = 1) and (Entries.Count = 1), Entries.Text);
  Entries.Clear;
  BeginScope;
  Wait('exception in a destructor', Ask('GET', '/break-destructor'), 200, '{"a":1}');
  try
    EndScope;
    Ok('  EndScope reports it', False);
  except
    on E: EScope do Ok('  EndScope reports it', True);
  end;
end;

procedure TestContainer;
var
  Container: TContainer;
  I: Integer;
begin
  Container := TContainer.Create;
  try
    Container.Scoped(TPerRequest);
    Container.Bind(IDebugged, TPerRequest);
    Container.Singleton(TKeepRequest);
    try
      Container.CheckAll;
      Ok('singleton that reaches a Scoped through an interface: error at startup', False);
    except
      on E: EContainer do Ok('singleton that reaches a Scoped through an interface: error at startup', True);
    end;
  finally
    Container.Free;
  end;
  Container := TContainer.Create;
  try
    Container.Singleton(TNeverStarts);
    for I := 1 to 50 do
      try
        Container.Make<TNeverStarts>;
      except
        on EBad do;
      end;
    Ok('singleton that fails on creation does not pile up', Dead = 50, IntToStr(Dead));
  finally
    Container.Free;
  end;
end;

begin
  Entries := TStringList.Create;
  LogHook := Note;
  Config.Put('app.key', '0123456789abcdef0123456789abcdef');
  App.WithRouting(nil, nil, '/up', 'api', Routes);
  App.Boot;
  BeginScope;
  TestInput;
  EndScope;
  BeginScope;
  TestInnerScope;
  TestTextAndTime;
  TestUrls;
  TestHeaders;
  TestSignature;
  TestErrors;
  EndScope;
  TestContainer;
  BeginScope;
  Middlewares.Prepend(TTrustProxies);
  SetTrustedProxies(['127.0.0.1']);
  Route.Prepare;
  TestProxies;
  TestCors;
  EndScope;
  App.Shutdown;
  Entries.Free;
  WriteLn(Failures, ' failure(s)');
  if Failures > 0 then ExitCode := 1;
end.
