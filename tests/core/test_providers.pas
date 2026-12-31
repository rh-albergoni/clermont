{ Clermont.Providers fully wired: config, log, cache, throttle, locale, database commands. No database. }
program test_providers;
{$mode delphi}{$H+}
uses
  {$ifdef unix}cthreads, cwstring,{$endif} Classes, SysUtils, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Config, Clermont.Container, Clermont.Lang, Clermont.Http, Clermont.Routing,
  Clermont.Middleware, Clermont.Exceptions, Clermont.App, Clermont.Console, Clermont.Commands, Clermont.Commands.Local, Clermont.Log, Clermont.Cache, Clermont.RateLimiter, Clermont.Storage, Clermont.Db, Clermont.Db.Driver, Clermont.Support, Clermont.Providers;
type
  TUser = class(TBindable)
  public Id: string; function GetRouteKey: string; override;
  end;
  TEnter = class(TMiddleware) function Handle(Request: TRequest; Next: TNext): TResponse; override; end;
var
  Failures: Integer = 0;
  Reply: TResponse;
  Folder: string;

function TUser.GetRouteKey: string; begin Result := Id; end;
function TEnter.Handle(Request: TRequest; Next: TNext): TResponse;
var User: TUser;
begin
  if Request.Header('X-User') <> '' then begin User := TUser.Create; User.Id := Request.Header('X-User'); Request.SetUser(User); end;
  Result := Next(Request);
end;
procedure Check(const Name: string; Right: Boolean; const Extra: string = '');
begin
  if Right then WriteLn('ok    ', Name) else begin WriteLn('FAILURE ', Name, '  ', Extra); Inc(Failures); end;
end;
function Pong(Request: TRequest): TObject; begin Result := Obj(['ok', True]); end;
function Error(Request: TRequest): TObject; begin Result := nil; raise Exception.Create('blew up {id}'); end;
function Dup(Request: TRequest): TObject; begin Result := nil; raise EDbDuplicate.Create(1062, '23000', 'Duplicate entry'); end;
function Validate(Request: TRequest): TObject; begin Result := Request.Validate(['name', 'required']); end;
function Full(Request: TObject; const Headers: string): TObject; begin Result := Response.Json(['full', True], 429); end;
function ApiLimit(Request: TObject): TLimits;
begin
  if TRequest(Request).Header('X-Vip') <> '' then Exit([Limit.None]);
  Result := [Limit.PerMinute(2).By(TRequest(Request).Ip)];
end;
function CustomLimit(Request: TObject): TLimits; begin Result := [Limit.PerMinute(1).Response(Full)]; end;
procedure Routes;
begin
  Route.Get('/three', Pong).Middleware('throttle:3,1');
  Route.Get('/user', Pong).Middleware(['throttle:1|2,1,u', 'logIn']);
  Route.Get('/api', Pong).Middleware('throttle:api');
  Route.Get('/own', Pong).Middleware('throttle:own');
  Route.Get('/nolimiter', Pong).Middleware('throttle:nothing');
  Route.Get('/unguarded', Pong);
  Route.Get('/error', Error);
  Route.Get('/dup', Dup);
  Route.Post('/validate', Validate).Middleware('locale');
  Route.Get('/locale', Pong).Middleware('locale');
end;
procedure Mw(Config: TMiddlewareConfig);
begin
  Config.Alias('logIn', TEnter);
  Config.PrependToPriorityList(TSubstituteBindings, TEnter); { after the throttle }
  Config.Priority([TEnter, TMiddlewareClass(Config.Find('throttle')), TSubstituteBindings]);
end;
procedure Ask(const Url: string; const Hdr: array of string; const Method: string = 'GET');
begin
  Reply := App.Handle(Method, Url, '', Hdr);
end;
procedure Tests;
var Text: string; I, Cod: Integer;
begin
  for I := 1 to 3 do Ask('/three', []);
  Check('throttle:3,1 allows 3', (Reply.Status = 200) and (Reply.GetHeader('X-RateLimit-Limit') = '3') and (Reply.GetHeader('X-RateLimit-Remaining') = '0'), Reply.Headers);
  Ask('/three', []);
  Check('the fourth = 429 with Retry-After', (Reply.Status = 429) and (StrToIntDef(Reply.GetHeader('Retry-After'), 0) in [1..60]) and (Reply.Content = '{"message":"Too many requests. Try again in a moment."}'), Reply.Content + Reply.Headers);
  Ask('/user', []); Check('guest 1', Reply.Status = 200, Reply.Content); Ask('/user', []); Check('guest ran out', Reply.Status = 429);
  Ask('/user', ['X-User', '5']); Ask('/user', ['X-User', '5']); Check('a user has their own limit', Reply.Status = 200, Reply.Content);
  Ask('/user', ['X-User', '5']); Check('user ran out', Reply.Status = 429); Ask('/user', ['X-User', '6']); Check('another user is not limited', Reply.Status = 200);
  Ask('/api', []); Ask('/api', []); Check('named limiter', Reply.Status = 200, Reply.Content); Ask('/api', []); Check('named ran out', Reply.Status = 429);
  Ask('/api', ['X-Vip', '1']); Check('Limit.None', Reply.Status = 200);
  Ask('/own', []); Ask('/own', []); Check('custom response', (Reply.Status = 429) and (Reply.Content = '{"full":true}'), Reply.Content);
  Ask('/nolimiter', []); Check('unknown limiter = 500, does not let it through', Reply.Status = 500);
  Ask('/unguarded', []); Check('no throttle, no header', Reply.GetHeader('X-RateLimit-Limit') = '');

  Ask('/error', []); Log.FlushAll;
  Text := ReadFile(StoragePath('logs/clermont.log'));
  Check('error went to the log file', (Reply.Status = 500) and (Pos('testing.ERROR: Exception: blew up {id}', Text) > 0) and (Pos('[GET error]', Text) > 0), Text);
  Ask('/dup', []); Check('duplicate = 409 translated', (Reply.Status = 409) and (Reply.Content = '{"message":"Duplicate record."}'), Reply.Content);
  Ask('/validate', ['Accept-Language', 'en-US,pt;q=0.5'], 'POST');
  Check('validation in the locale of the client', Pos('is required', Reply.Content) > 0, Reply.Content);
  Check('  Content-Language', (Reply.GetHeader('Content-Language') = 'en') and (Reply.GetHeader('Vary') = 'Accept-Language'), Reply.Headers);
  Ask('/locale', ['Accept-Language', 'xx']); Check('unknown locale falls back to the default', Reply.GetHeader('Content-Language') = 'en', Reply.Headers);

  Check('date with a time zone becomes app time', FormatDateTime('dd hh:nn', MakeRequest('GET', '/?d=2026-07-02T01:30:00Z', '', []).Date('d')) = '01 22:30');
  Check('  offset', FormatDateTime('dd hh:nn', MakeRequest('GET', '/?d=2026-07-02T01:30:00%2B02:00', '', []).Date('d')) = '01 20:30');
  Cache.Put('a', 5, 60); Check('cache', Integer(Cache.Get('a')) = 5);
  Check('prefix from the project folder', Pos(BasePath, Storage.Path('x')) = 1, Storage.Path('x'));
  Check('database commands in Clermont', Cli.Has('migrate') and Cli.Has('db:seed') and Cli.Has('migrate:rollback'));
  Cod := Cli.Call('migrate:status', [], Text); Check('no database: clear error, code 1', (Cod = 1) and (Pos('atabase', Text) > 0), Text);
  try Cli.Call('migrate', ['--crooked'], Text); Check('wrong option', False); except on E: EConsole do Check('wrong option', Pos('--crooked', E.Message) > 0); end;
  Cod := Cli.Call('lang:publish', [], Text); Check('lang:publish', (Cod = 0) and FileExists(BasePath('lang/pt_BR/http.json')) and FileExists(BasePath('lang/en/validation.json')), Text);
  Cod := Cli.Call('lang:publish', [], Text); Check('lang:publish does not replace existing files', Pos('0 file', Text) = 1, Text);
end;
begin
  Folder := GetTempDir + 'test_prov_' + IntToStr(GetProcessID);
  ForceDirectories(Folder);
  SetBasePath(Folder);
  Config.Put('app.env', 'testing'); Config.Put('app.key', '0123456789abcdef0123456789abcdef'); Config.Put('app.name', 'Test'); Config.Put('app.timezone', 'America/Sao_Paulo');
  Config.Put('cache.default', 'array'); Config.Put('logging.default', 'single');
  RateLimiter.Define('api', ApiLimit); RateLimiter.Define('own', CustomLimit);
  App.WithRouting(nil, nil, '/up', 'api', Routes).WithMiddleware(Mw);
  App.Boot;
  Check('numbers and dates in the app locale', (Number.Currency(1234.5) = '$1,234.50') and (Carbon.Now.SubDays(3).DiffForHumans = '3 days ago'), Number.Currency(1234.5));
  BeginScope;
  Cache.Put('a', 1); Cache.Put('b', 2); Check('cache:forget', (Cli.Call('cache:forget', ['a']) = 0) and not Cache.Has('a') and Cache.Has('b'));
  Check('cache:clear', (Cli.Call('cache:clear') = 0) and not Cache.Has('b'));
  Cache.Tags(['x']).Put('c', 1); Cache.Put('d', 1); Check('cache:clear --tags', (Cli.Call('cache:clear', ['--tags=x']) = 0) and not Cache.Tags(['x']).Has('c') and Cache.Has('d'));
  try Cli.Call('cache:clear', ['nothing']); Check('missing cache', False); except on E: EConsole do Check('missing cache', Pos('nothing', E.Message) > 0); end; Cache.Flush;
  EndScope;
  BeginScope; Tests; EndScope;
  App.Shutdown;
  WriteLn(Failures, ' failure(s)');
  if Failures > 0 then ExitCode := 1;
end.
