{ Application: configuration in bootstrap/app.pas, boot and asynchronous HTTP server (mORMot 2). }
unit Clermont.App;

{$mode objfpc}{$H+}

interface

uses
  {$ifdef unix}BaseUnix,{$endif}
  Classes, SysUtils,
  mormot.core.base, mormot.core.os, mormot.core.threads, mormot.net.http, mormot.net.server, mormot.net.async,
  Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Config, Clermont.Container, Clermont.Lang, Clermont.Http, Clermont.Exceptions, Clermont.Routing, Clermont.Middleware, Clermont.Console;

const
  FrameworkVersion = '0.2.0';

type
  { Register services in Register; use them only in Boot, when all of them have been registered }
  TServiceProvider = class
  public
    constructor Create; virtual;
    procedure Register; virtual;
    procedure Boot; virtual;
  end;
  TServiceProviderClass = class of TServiceProvider;

  TMiddlewareProc = procedure(Middleware: TMiddlewareConfig);
  TExceptionsProc = procedure(Exceptions: TExceptionHandler);
  TAppProc = procedure;

  TApp = class(TContainer)
  private
    FApi, FThen: TRouteGroupProc;
    FCommandsProc: TAppProc;
    FHealth, FApiPrefix: string;
    FMiddlewareProcs: array of TMiddlewareProc;
    FExceptionProcs: array of TExceptionsProc;
    FClasses: array of TServiceProviderClass;
    FProviders: array of TServiceProvider;
    FBooted, FTerminating: array of TAppProc;
    FReady, FClosed: Boolean;
    procedure RunTerminating;
    procedure RegisterRoutes;
    function OnRequest(Ctxt: THttpServerRequestAbstract): cardinal;
    procedure OnAfterResponse(var Context: TOnHttpServerAfterResponseContext);
    procedure OnThreadStart(Sender: TThreadAbstract);
    procedure OnThreadStop(Sender: TThreadAbstract);
  public
    destructor Destroy; override;
    { ---- bootstrap/app.pas ----
      Api: routes with the /api prefix and the "api" middleware group. Commands: routes/console.pas.
      Health: route that responds with 200 ('' turns it off). Extra: routes with no prefix at all }
    function WithRouting(Api: TRouteGroupProc; Commands: TAppProc = nil; const Health: string = '/up';
      const ApiPrefix: string = 'api'; Extra: TRouteGroupProc = nil): TApp;
    function WithMiddleware(Proc: TMiddlewareProc): TApp;
    function WithExceptions(Proc: TExceptionsProc): TApp;
    function WithProviders(const List: array of TServiceProviderClass): TApp;
    function WithCommands(const List: array of TCommandClass): TApp;
    { a single provider; used by framework modules }
    procedure Provider(AProvider: TServiceProviderClass);
    { called at the end of boot }
    procedure Booted(Proc: TAppProc);
    { called when the app shuts down, before the singletons are freed }
    procedure Terminating(Proc: TAppProc);

    { reads the config, registers providers, builds the routes. Only the first call has any effect }
    procedure Boot;
    { handles the command line: ./app serve, ./app route:list... Sets ExitCode }
    procedure Run;
    { starts the server and only returns on SIGTERM/SIGINT }
    function Serve(const Host: string; Port: Word; Threads: Integer = 0): Integer;
    { stops the server of this same application }
    procedure Stop;
    { closes the app: Terminating and singletons }
    procedure Shutdown;

    { ---- in-memory request, no socket (tests) ----
      Needs an open scope; the response is valid until it closes }
    function Handle(Request: TRequest): TResponse; overload;
    function Handle(const Raw: TRawRequest): TResponse; overload;
    { Headers: name, value pairs }
    function Handle(const Method, Url: string; const Content: string = ''): TResponse; overload;
    function Handle(const Method, Url, Content: string; const Headers: array of string): TResponse; overload;

    { APP_ENV: Environment(['local', 'testing']) }
    function Environment: string; overload;
    function Environment(const Names: array of string): Boolean; overload;
    function IsProduction: Boolean;
    function IsLocal: Boolean;
    function Version: string;
  end;

function App: TApp;
{ builds the header text from name, value pairs }
function HeaderText(const Pairs: array of string): string;
function MakeRequest(const Method, Url, Content: string; const Headers: array of string): TRequest;

implementation

var
  Instance: TApp;
  Stopping: Boolean = False;
  StopEvent: PRTLEvent;

threadvar
  { request already answered whose Terminate calls have not run yet }
  Pending: TDispatched;
  PendingScope: TScope;

function App: TApp;
begin
  Result := Instance;
end;

{$ifdef unix}
procedure OnSignal(Sig: cint); cdecl;
begin
  { in a signal handler only simple variables can be touched }
  Stopping := True;
end;
{$endif}

{ ---------- TServiceProvider ---------- }

constructor TServiceProvider.Create;
begin
end;

procedure TServiceProvider.Register;
begin
end;

procedure TServiceProvider.Boot;
begin
end;

{ ---------- setup ---------- }

destructor TApp.Destroy;
begin
  Shutdown;
  inherited Destroy;
end;

function TApp.WithRouting(Api: TRouteGroupProc; Commands: TAppProc; const Health: string; const ApiPrefix: string;
  Extra: TRouteGroupProc): TApp;
begin
  FApi := Api;
  FCommandsProc := Commands;
  FHealth := Health;
  FApiPrefix := ApiPrefix;
  FThen := Extra;
  Result := Self;
end;

function TApp.WithMiddleware(Proc: TMiddlewareProc): TApp;
begin
  SetLength(FMiddlewareProcs, Length(FMiddlewareProcs) + 1);
  FMiddlewareProcs[High(FMiddlewareProcs)] := Proc;
  Result := Self;
end;

function TApp.WithExceptions(Proc: TExceptionsProc): TApp;
begin
  SetLength(FExceptionProcs, Length(FExceptionProcs) + 1);
  FExceptionProcs[High(FExceptionProcs)] := Proc;
  Result := Self;
end;

procedure TApp.Provider(AProvider: TServiceProviderClass);
var
  I: Integer;
begin
  if FReady then raise Exception.Create('Provider registered after boot: ' + AProvider.ClassName);
  for I := 0 to High(FClasses) do
    if FClasses[I] = AProvider then Exit;
  SetLength(FClasses, Length(FClasses) + 1);
  FClasses[High(FClasses)] := AProvider;
end;

function TApp.WithProviders(const List: array of TServiceProviderClass): TApp;
var
  I: Integer;
begin
  for I := 0 to High(List) do Provider(List[I]);
  Result := Self;
end;

function TApp.WithCommands(const List: array of TCommandClass): TApp;
begin
  Cli.Add(List);
  Result := Self;
end;

procedure TApp.Booted(Proc: TAppProc);
begin
  SetLength(FBooted, Length(FBooted) + 1);
  FBooted[High(FBooted)] := Proc;
end;

procedure TApp.Terminating(Proc: TAppProc);
begin
  SetLength(FTerminating, Length(FTerminating) + 1);
  FTerminating[High(FTerminating)] := Proc;
end;

function HealthCheck(Request: TRequest): TObject;
begin
  Result := Response.JsonText('{"status":"up"}').Header('Cache-Control', 'no-store');
end;

procedure TApp.RegisterRoutes;
begin
  if FHealth <> '' then Route.Get(FHealth, @HealthCheck);
  if Assigned(FApi) then Route.Prefix(FApiPrefix).Middleware('api').Group(FApi);
  if Assigned(FThen) then Route.Group(FThen);
end;

procedure TApp.Boot;
var
  I, Size: Integer;
  Outer: TScope;
  Keys, Old: TStringArray;
begin
  if FReady then Exit;
  FReady := True;
  SetMultiByteConversionCodePage(CP_UTF8);
  Outer := CurrentScope;
  BeginScope;
  try
    Config.Load;
    Exceptions.Debug := ConfigBool('app.debug');
    Lang.Load(BasePath('lang'));
    Lang.SetDefault(Config('app.locale', 'en'), Config('app.fallback_locale', 'en'));
    MaxUploadFiles := ConfigInt('server.max_files', 20);
    MaxInputVars := ConfigInt('server.max_input_vars', 1000);
    RegisterDefaultMiddleware;
    ConfigureMiddleware;

    Old := ConfigList('app.previous_keys');
    Keys := nil;
    SetLength(Keys, Length(Old) + 1);
    Keys[0] := Config('app.key');
    for I := 0 to High(Old) do Keys[I + 1] := Old[I];
    Url.Configure(Config('app.url', 'http://localhost'), Keys);

    { a provider's Register may bring in others: hence the while }
    I := 0;
    while I < Length(FClasses) do
    begin
      SetLength(FProviders, I + 1);
      FReady := False; { lets App.Provider work inside Register }
      try
        FProviders[I] := FClasses[I].Create;
        FProviders[I].Register;
      finally
        FReady := True;
      end;
      Inc(I);
    end;
    for I := 0 to High(FMiddlewareProcs) do FMiddlewareProcs[I](Middlewares);
    for I := 0 to High(FExceptionProcs) do FExceptionProcs[I](Exceptions);
    Size := Length(FProviders);
    for I := 0 to Size - 1 do FProviders[I].Boot;
    RegisterRoutes;
    if Assigned(FCommandsProc) then FCommandsProc();
    Route.Prepare;
    for I := 0 to High(FBooted) do FBooted[I]();
  finally
    UnwindScope(Outer);
  end;
end;

procedure TApp.RunTerminating;
var
  I: Integer;
begin
  for I := High(FTerminating) downto 0 do
    try
      FTerminating[I]();
    except
      on E: Exception do Exceptions.Report(E);
    end;
end;

procedure TApp.Shutdown;
var
  I: Integer;
begin
  if FClosed then Exit;
  FClosed := True;
  RunTerminating;
  Release;
  for I := High(FProviders) downto 0 do FProviders[I].Free;
  FProviders := nil;
end;

procedure TApp.Run;
begin
  try
    if Cli.Title = '' then Cli.Title := 'Clermont ' + FrameworkVersion;
    Boot;
    ExitCode := Cli.Run(CommandLine);
  except
    on E: Exception do
    begin
      { config or route error: must show up even without a log }
      WriteLn(StdErr, 'Failed to start: ', E.ClassName, ': ', E.Message);
      ExitCode := 1;
    end;
  end;
  Shutdown;
end;

{ ---------- environment ---------- }

function TApp.Environment: string;
begin
  Result := Config('app.env', Env('APP_ENV', 'production'));
end;

function TApp.Environment(const Names: array of string): Boolean;
var
  I: Integer;
  Text: string;
begin
  Text := Self.Environment();
  for I := 0 to High(Names) do
    if Clermont.Http.MatchesPattern(Names[I], Text) then Exit(True);
  Result := False;
end;

function TApp.IsProduction: Boolean;
begin
  Result := Environment = 'production';
end;

function TApp.IsLocal: Boolean;
begin
  Result := Environment = 'local';
end;

function TApp.Version: string;
begin
  Result := FrameworkVersion;
end;

{ ---------- in memory ---------- }

function HeaderText(const Pairs: array of string): string;
var
  I: Integer;
begin
  if Odd(Length(Pairs)) then raise Exception.Create('Headers expects pairs: name, value');
  Result := '';
  for I := 0 to Length(Pairs) div 2 - 1 do
  begin
    CheckHeader(Pairs[I * 2], Pairs[I * 2 + 1]);
    Result := Result + Pairs[I * 2] + ': ' + Pairs[I * 2 + 1] + #13#10;
  end;
end;

function RawOf(const Method, Url, Content: string; const Headers: array of string): TRawRequest;
begin
  Result.Method := Method;
  Result.Url := Url;
  Result.Content := Content;
  Result.Headers := HeaderText(Headers);
  Result.Ip := '127.0.0.1';
  Result.Https := False;
  Result.User := nil;
end;

function MakeRequest(const Method, Url, Content: string; const Headers: array of string): TRequest;
var
  None: TSlices;
begin
  Result := TRequest.Create;
  Result.Prepare(RawUtf8(Method), RawUtf8(Url), RawUtf8(HeaderText(Headers)), RawUtf8(Content), '127.0.0.1', vGet, nil, None, 0, []);
end;

function TApp.Handle(const Raw: TRawRequest): TResponse;
var
  Dispatched: TDispatched;
  Bag: TManaged;
  Locale: string;
begin
  Boot;
  { the scope belongs to the caller: whatever the request changes in it must be put back }
  Locale := Lang.Locale;
  Bag := BeginLifetime;
  try
    Route.Dispatch(Raw, Dispatched);
    try
      Result := Dispatched.Response;
    finally
      Route.Finish(Dispatched);
    end;
  finally
    EndLifetime(Bag);
    Lang.SetLocale(Locale);
  end;
  if Raw.Method = 'HEAD' then Result.SetContent('');
end;

function TApp.Handle(Request: TRequest): TResponse;
begin
  Result := Handle(Request.ToRaw);
end;

function TApp.Handle(const Method, Url: string; const Content: string): TResponse;
begin
  Result := Handle(RawOf(Method, Url, Content, []));
end;

function TApp.Handle(const Method, Url, Content: string; const Headers: array of string): TResponse;
begin
  Result := Handle(RawOf(Method, Url, Content, Headers));
end;

{ ---------- server ---------- }

const
  LocalIp: RawUtf8 = '127.0.0.1';

procedure ReportScope(const Error: ShortString);
var
  E: Exception;
begin
  E := EScope.Create('Error in destructor: ' + Error);
  try
    Exceptions.SafeReport(E);
  finally
    E.Free;
  end;
end;

{ end of the request: Terminate, if any, and memory }
procedure CloseRequest(var Dispatched: TDispatched; Outer: TScope);
var
  Error: ShortString;
begin
  if Dispatched.Active then Route.Finish(Dispatched);
  CloseScopes(Outer, Error);
  if Error <> '' then ReportScope(Error);
end;

{ previous request of this thread, which was waiting for the response to go out }
procedure FlushPending;
begin
  if Pending.Active then CloseRequest(Pending, PendingScope);
end;

procedure SendResponse(Ctxt: THttpServerRequestAbstract; Res: TResponse);
begin
  if Res.FilePath <> '' then
  begin
    Ctxt.OutContent := Res.FilePath;
    Ctxt.OutContentType := STATICFILE_CONTENT_TYPE;
    Ctxt.OutCustomHeaders := HEADER_CONTENT_TYPE + Res.ContentType;
    if Res.Headers <> '' then Ctxt.OutCustomHeaders := Ctxt.OutCustomHeaders + #13#10 + Res.Headers;
    Exit;
  end;
  if Res.Headers <> '' then Ctxt.OutCustomHeaders := Res.Headers;
  if Res.IsStream then Ctxt.SetOutStream(Res.TakeStream, [hosOwned], Res.ContentType)
  else if Res.Content <> '' then
  begin
    Ctxt.OutContent := Res.Content;
    Ctxt.OutContentType := Res.ContentType;
  end;
end;

procedure SendFailure(Ctxt: THttpServerRequestAbstract; E: Exception);
begin
  Exceptions.SafeReport(E);
  Ctxt.OutContent := '{"message":' + JsonString(StatusMessage(500)) + '}';
  Ctxt.OutContentType := 'application/json';
  Ctxt.OutCustomHeaders := '';
end;

{ Path of every request. No local strings: each one would cost an exception frame }
function TApp.OnRequest(Ctxt: THttpServerRequestAbstract): cardinal;
const
  { up to this size mORMot sends the response on this same thread and calls OnAfterResponse }
  SmallBody = 8 * 1024;
var
  Dispatched: TDispatched;
  Outer: TScope;
begin
  FlushPending;
  Dispatched.Active := False;
  Outer := CurrentScope;
  BeginScope;
  try
    if Ctxt.RemoteIP = '' then { mORMot leaves it empty for the local machine }
      Route.Dispatch(Ctxt.Method, Ctxt.Url, Ctxt.InHeaders, RawUtf8(Pointer(Ctxt.InContent)), LocalIp, hsrHttps in Ctxt.ConnectionFlags, nil, Dispatched)
    else
      Route.Dispatch(Ctxt.Method, Ctxt.Url, Ctxt.InHeaders, RawUtf8(Pointer(Ctxt.InContent)), Ctxt.RemoteIP, hsrHttps in Ctxt.ConnectionFlags, nil, Dispatched);
    Result := Dispatched.Response.Status;
    SendResponse(Ctxt, Dispatched.Response);
    if TRouter.NeedsTerminate(Dispatched) and (Length(Ctxt.OutContent) <= SmallBody) and
       (Ctxt.OutContentStream = nil) and (Dispatched.Response.FilePath = '') then
    begin
      Pending := Dispatched;
      PendingScope := Outer;
      Exit;
    end;
  except
    on E: Exception do
    begin
      SendFailure(Ctxt, E);
      Result := 500;
    end;
  end;
  CloseRequest(Dispatched, Outer);
end;

procedure TApp.OnAfterResponse(var Context: TOnHttpServerAfterResponseContext);
begin
  if Pending.Active then FlushPending;
end;

procedure TApp.OnThreadStart(Sender: TThreadAbstract);
begin
  { empty, but needed: mORMot only reports the end of threads whose start was reported }
end;

procedure TApp.OnThreadStop(Sender: TThreadAbstract);
begin
  if Pending.Active then FlushPending;
  ReleaseThreadScope;
end;

procedure TApp.Stop;
begin
  Stopping := True;
  RTLEventSetEvent(StopEvent);
end;

function TApp.Serve(const Host: string; Port: Word; Threads: Integer): Integer;
var
  AsyncServer: THttpAsyncServer;
  Limit: Int64;
begin
  Boot;
  if Threads <= 0 then Threads := ConfigInt('server.threads', 16);
  Stopping := False;
  {$ifdef unix}
  fpSignal(SIGINT, @OnSignal);
  fpSignal(SIGTERM, @OnSignal);
  fpSignal(SIGPIPE, SignalHandler(SIG_IGN));
  {$endif}
  Config.Freeze;
  AsyncServer := nil;
  try
    try
      { created stopped: no request gets in before the limits are in place }
      AsyncServer := THttpAsyncServer.Create(Host + ':' + IntToStr(Port), @OnThreadStart, @OnThreadStop, 'api', Threads,
        ConfigInt('server.keep_alive', 30) * 1000,
        [hsoNoXPoweredHeader, hsoNoStats, hsoHeadersUnfiltered, hsoTextError, hsoIncludeDateHeader, hsoCreateSuspended]);
      AsyncServer.MaximumAllowedContentLength := ConfigInt('server.max_body', 2 * 1024 * 1024);
      AsyncServer.OnRequest := @OnRequest;
      AsyncServer.OnAfterResponse := @OnAfterResponse;
      AsyncServer.Start;
      AsyncServer.WaitStarted;
    except
      on E: Exception do
      begin
        WriteLn(StdErr, 'Could not open ', Host, ':', Port, '. If another program is already using the port, choose another one with --port.');
        WriteLn(StdErr, '  ', E.Message);
        Exit(1);
      end;
    end;
    WriteLn('Server running at http://', Host, ':', Port, '  (', Threads, ' threads, ', Environment, ')');
    Flush(Output);
    { a signal cannot safely wake the event, hence the 100 ms limit }
    while not Stopping do RTLEventWaitFor(StopEvent, 100);
    { finishes what has already started, up to the configured limit }
    Limit := GetTickCount64 + ConfigInt('server.shutdown_timeout', 10) * 1000;
    while (AsyncServer.CurrentProcess > 0) and (GetTickCount64 < Limit) do Sleep(10);
    Result := 0;
  finally
    AsyncServer.Free;
    Config.Unfreeze;
  end;
end;

initialization
  StopEvent := RTLEventCreate;
  Instance := TApp.Create;
  UseContainer(Instance);

finalization
  RTLEventDestroy(StopEvent);

end.
