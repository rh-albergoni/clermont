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
  R: TResponse;
  Folder: string;

function TUser.GetRouteKey: string; begin Result := Id; end;
function TEnter.Handle(Request: TRequest; Next: TNext): TResponse;
var U: TUser;
begin
  if Request.Header('X-User') <> '' then begin U := TUser.Create; U.Id := Request.Header('X-User'); Request.SetUser(U); end;
  Result := Next(Request);
end;
procedure T(const Name: string; Right: Boolean; const Extra: string = '');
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
procedure Mw(M: TMiddlewareConfig);
begin
  M.Alias('logIn', TEnter);
  M.PrependToPriorityList(TSubstituteBindings, TEnter); { after the throttle }
  M.Priority([TEnter, TMiddlewareClass(M.Find('throttle')), TSubstituteBindings]);
end;
procedure Ask(const Url: string; const Hdr: array of string; const Method: string = 'GET');
begin
  R := App.Handle(Method, Url, '', Hdr);
end;
procedure Tests;
var S: string; I, Cod: Integer;
begin
  for I := 1 to 3 do Ask('/three', []);
  T('throttle:3,1 allows 3', (R.Status = 200) and (R.GetHeader('X-RateLimit-Limit') = '3') and (R.GetHeader('X-RateLimit-Remaining') = '0'), R.Headers);
  Ask('/three', []);
  T('the fourth = 429 with Retry-After', (R.Status = 429) and (StrToIntDef(R.GetHeader('Retry-After'), 0) in [1..60]) and (R.Content = '{"message":"Too many requests. Try again in a moment."}'), R.Content + R.Headers);
  Ask('/user', []); T('guest 1', R.Status = 200, R.Content); Ask('/user', []); T('guest ran out', R.Status = 429);
  Ask('/user', ['X-User', '5']); Ask('/user', ['X-User', '5']); T('a user has their own limit', R.Status = 200, R.Content);
  Ask('/user', ['X-User', '5']); T('user ran out', R.Status = 429); Ask('/user', ['X-User', '6']); T('another user is not limited', R.Status = 200);
  Ask('/api', []); Ask('/api', []); T('named limiter', R.Status = 200, R.Content); Ask('/api', []); T('named ran out', R.Status = 429);
  Ask('/api', ['X-Vip', '1']); T('Limit.None', R.Status = 200);
  Ask('/own', []); Ask('/own', []); T('custom response', (R.Status = 429) and (R.Content = '{"full":true}'), R.Content);
  Ask('/nolimiter', []); T('unknown limiter = 500, does not let it through', R.Status = 500);
  Ask('/unguarded', []); T('no throttle, no header', R.GetHeader('X-RateLimit-Limit') = '');

  Ask('/error', []); Log.FlushAll;
  S := ReadFile(StoragePath('logs/clermont.log'));
  T('error went to the log file', (R.Status = 500) and (Pos('testing.ERROR: Exception: blew up {id}', S) > 0) and (Pos('[GET error]', S) > 0), S);
  Ask('/dup', []); T('duplicate = 409 translated', (R.Status = 409) and (R.Content = '{"message":"Duplicate record."}'), R.Content);
  Ask('/validate', ['Accept-Language', 'en-US,pt;q=0.5'], 'POST');
  T('validation in the locale of the client', Pos('is required', R.Content) > 0, R.Content);
  T('  Content-Language', (R.GetHeader('Content-Language') = 'en') and (R.GetHeader('Vary') = 'Accept-Language'), R.Headers);
  Ask('/locale', ['Accept-Language', 'xx']); T('unknown locale falls back to the default', R.GetHeader('Content-Language') = 'en', R.Headers);

  T('date with a time zone becomes app time', FormatDateTime('dd hh:nn', MakeRequest('GET', '/?d=2026-07-02T01:30:00Z', '', []).Date('d')) = '01 22:30');
  T('  offset', FormatDateTime('dd hh:nn', MakeRequest('GET', '/?d=2026-07-02T01:30:00%2B02:00', '', []).Date('d')) = '01 20:30');
  Cache.Put('a', 5, 60); T('cache', Integer(Cache.Get('a')) = 5);
  T('prefix from the project folder', Pos(BasePath, Storage.Path('x')) = 1, Storage.Path('x'));
  T('database commands in Clermont', Cli.Has('migrate') and Cli.Has('db:seed') and Cli.Has('migrate:rollback'));
  Cod := Cli.Call('migrate:status', [], S); T('no database: clear error, code 1', (Cod = 1) and (Pos('atabase', S) > 0), S);
  try Cli.Call('migrate', ['--crooked'], S); T('wrong option', False); except on E: EConsole do T('wrong option', Pos('--crooked', E.Message) > 0); end;
  Cod := Cli.Call('lang:publish', [], S); T('lang:publish', (Cod = 0) and FileExists(BasePath('lang/pt_BR/http.json')) and FileExists(BasePath('lang/en/validation.json')), S);
  Cod := Cli.Call('lang:publish', [], S); T('lang:publish does not replace existing files', Pos('0 file', S) = 1, S);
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
  T('numbers and dates in the app locale', (Number.Currency(1234.5) = '$1,234.50') and (Carbon.Now.SubDays(3).DiffForHumans = '3 days ago'), Number.Currency(1234.5));
  BeginScope;
  Cache.Put('a', 1); Cache.Put('b', 2); T('cache:forget', (Cli.Call('cache:forget', ['a']) = 0) and not Cache.Has('a') and Cache.Has('b'));
  T('cache:clear', (Cli.Call('cache:clear') = 0) and not Cache.Has('b'));
  Cache.Tags(['x']).Put('c', 1); Cache.Put('d', 1); T('cache:clear --tags', (Cli.Call('cache:clear', ['--tags=x']) = 0) and not Cache.Tags(['x']).Has('c') and Cache.Has('d'));
  try Cli.Call('cache:clear', ['nothing']); T('missing cache', False); except on E: EConsole do T('missing cache', Pos('nothing', E.Message) > 0); end; Cache.Flush;
  EndScope;
  BeginScope; Tests; EndScope;
  App.Shutdown;
  WriteLn(Failures, ' failure(s)');
  if Failures > 0 then ExitCode := 1;
end.
