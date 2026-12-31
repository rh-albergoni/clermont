{ In-memory HTTP core, no socket. Run in debug with HEAPTRC="log=file": it must report 0 blocks. }
program test_http;
{$mode delphi}{$H+}
uses
  {$ifdef unix}cthreads, cwstring,{$endif} Classes, SysUtils, StrUtils, DateUtils,
  Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Config, Clermont.Container, Clermont.Validation, Clermont.Http, Clermont.Exceptions, Clermont.Routing, Clermont.Middleware, Clermont.App;

var
  Failures: Integer = 0;
  Trail: string;
  LastError: string;

procedure T(const Name: string; Right: Boolean; const Extra: string = '');
begin
  if Right then WriteLn('ok    ', Name)
  else
  begin
    WriteLn('FAILURE ', Name, '  ', Extra);
    Inc(Failures);
  end;
end;

type
  { fake model: exists from 1 to 99 }
  TCustomer = class(TBindable)
  private
    FId: Int64;
    FName: string;
  public
    Fresh, Deleted: Boolean;
    class function ResolveRouteBinding(const Value, Field: string): TBindable; override;
    class function ResolveSoftDeletableRouteBinding(const Value, Field: string): TBindable; override;
    function ResponseStatus: Integer; override;
    function GetRouteKey: string; override;
    function ResolveChildRouteBinding(const Relation, Value, Field: string): TBindable; override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
  end;

  TAddress = class(TBindable)
  private
    FId, FCustomerId: Int64;
  public
    class function ResolveRouteBinding(const Value, Field: string): TBindable; override;
  published
    property Id: Int64 read FId write FId;
    property CustomerId: Int64 read FCustomerId write FCustomerId;
  end;

  { container }
  IClock = interface
    ['{5B1E9E0C-8B53-4B6F-9B8B-0C3D7A5E1F01}']
    function Hour: string;
  end;
  TClock = class(TService, IClock)
    function Hour: string; virtual;
  end;
  TFakeClock = class(TClock)
    function Hour: string; override;
  end;
  TRepository = class(TInjectable)
  public
    function Name: string; virtual; abstract;
  end;
  TRepositoryMySql = class(TRepository)
  private
    FClock: IClock;
  public
    function Name: string; override;
  published
    property Clock: IClock read FClock write FClock;
  end;
  TCounter = class(TInjectable)
  public
    N: Integer;
  end;
  TSingleConfig = class(TInjectable)
  public
    UsesCount: Integer;
  end;
  TMyService = class(TService)
  private
    FRepo: TRepository;
    FCounter: TCounter;
    FSingle: TSingleConfig;
  published
    property Repo: TRepository read FRepo write FRepo;
    property Counter: TCounter read FCounter write FCounter;
    property Unique: TSingleConfig read FSingle write FSingle;
  end;
  TCycleB = class;
  TCycleA = class(TInjectable)
  private FB: TCycleB;
  published property B: TCycleB read FB write FB;
  end;
  TCycleB = class(TInjectable)
  private FA: TCycleA;
  published property A: TCycleA read FA write FA;
  end;
  TStuck = class(TInjectable)
  private FCounter: TCounter;
  published property Counter: TCounter read FCounter write FCounter;
  end;

  TStoreRequest = class(TFormRequest)
  protected
    function Authorize: Boolean; override;
    function Rules: TStringArray; override;
    function Messages: TStringArray; override;
    procedure PrepareForValidation; override;
    procedure After(Validator: TValidator); override;
  end;
  TUpdateRequest = class(TStoreRequest)
  protected
    function Rules: TStringArray; override;
  end;

  TData = class(TManaged)
  private
    FName: string; FAge: Integer; FLimit: Currency; FActive: Boolean; FSince: TDateTime; FAddress: TData;
  published
    property Name: string read FName write FName;
    property Age: Integer read FAge write FAge;
    property Limit: Currency read FLimit write FLimit;
    property Active: Boolean read FActive write FActive;
    property Since: TDateTime read FSince write FSince;
    property Address: TData read FAddress write FAddress;
  end;

  TEcho = class(TResponsable)
    function ToResponse(Request: TRequest): TResponse; override;
  end;

  TGeneral = class(TController)
  private
    FService: TMyService;
    FCounter: TCounter;
  public
    function Ping(Request: TRequest): TObject;
    function Empty(Request: TRequest): TObject;
    function Echo(Request: TRequest): TObject;
    function Input(Request: TRequest): TObject;
    function Param(Request: TRequest): TObject;
    function Injected(Request: TRequest): TObject;
    function Bind(Request: TRequest): TObject;
    function Files(Request: TRequest): TObject;
    function BlowUp(Request: TRequest): TObject;
    function Create(Request: TStoreRequest): TObject;
    function Sell(Request: TStoreRequest; Customer: TCustomer): TObject;
    function Two(Request: TStoreRequest; Customer: TCustomer; Address: TAddress): TObject;
    function OnlyModel(Customer: TCustomer): TObject;
    function TwoModels(Customer: TCustomer; Address: TAddress): TObject;
    function Resp(Request: TRequest): TObject;
    function Where(Request: TRequest): TObject;
  published
    property Service: TMyService read FService write FService;
    property Counter: TCounter read FCounter write FCounter;
  end;

  TInvokable = class(TController)
    function Invoke(Request: TRequest): TObject; override;
    class function Middleware: TStringArray; override;
  end;

  TCustomerController = class(TApiController<TCustomer, TStoreRequest, TUpdateRequest>)
    function Index(Request: TRequest): TObject; override;
    function Store(Request: TStoreRequest): TObject; override;
    function Show(Customer: TCustomer): TObject; override;
    function Update(Request: TUpdateRequest; Customer: TCustomer): TObject; override;
    function Delete(Customer: TCustomer): TObject; override;
  end;
  TPartialController = class(TApiController<TCustomer, TStoreRequest, TUpdateRequest>)
    function Index(Request: TRequest): TObject; override;
    function Show(Customer: TCustomer): TObject; override;
  end;
  TAddressController = class(TNestedApiController<TCustomer, TAddress, TStoreRequest, TStoreRequest>)
    function Index(Request: TRequest; Customer: TCustomer): TObject; override;
    function Show(Customer: TCustomer; Address: TAddress): TObject; override;
    function Update(Request: TStoreRequest; Customer: TCustomer; Address: TAddress): TObject; override;
  end;
  TProfileController = class(TApiSingletonController<TStoreRequest, TUpdateRequest>)
    function Show(Request: TRequest): TObject; override;
    function Update(Request: TUpdateRequest): TObject; override;
  end;

  { middlewares }
  TMark = class(TMiddleware)
    function Handle(Request: TRequest; Next: TNext): TResponse; override;
  end;
  TBlock = class(TMiddleware)
    function Handle(Request: TRequest; Next: TNext): TResponse; override;
  end;
  TAfter = class(TMiddleware)
  private
    FCounter: TCounter;
  public
    function Handle(Request: TRequest; Next: TNext): TResponse; override;
    procedure Terminate(Request: TRequest; Response: TResponse); override;
  published
    property Counter: TCounter read FCounter write FCounter;
  end;
  TFirst = class(TMark) end;
  TSecond = class(TMark) end;
  EMine = class(Exception);
  EQuiet = class(Exception);

{ ---- models ---- }

class function TCustomer.ResolveRouteBinding(const Value, Field: string): TBindable;
var
  C: TCustomer;
  N: Integer;
begin
  if Field = 'name' then N := 7 * Ord(Value = 'maria') else N := StrToIntDef(Value, 0);
  if (N < 1) or (N > 99) then Exit(nil);
  C := TCustomer.Create;
  C.Id := N;
  C.Name := 'Customer ' + IntToStr(N);
  Result := C;
end;

class function TCustomer.ResolveSoftDeletableRouteBinding(const Value, Field: string): TBindable;
var
  C: TCustomer;
begin
  Result := ResolveRouteBinding(Value, Field);
  if (Result <> nil) or (Value <> '100') then Exit;
  C := TCustomer.Create;
  C.Id := 100;
  C.Name := 'deleted';
  Result := C;
end;

function TCustomer.ResponseStatus: Integer;
begin
  if Fresh then Result := 201 else Result := 200;
end;

function TCustomer.GetRouteKey: string;
begin
  Result := IntToStr(FId);
end;

{ address N belongs to customer N div 10 }
class function TAddress.ResolveRouteBinding(const Value, Field: string): TBindable;
var
  E: TAddress;
begin
  if StrToIntDef(Value, 0) < 10 then Exit(nil);
  E := TAddress.Create;
  E.Id := StrToInt(Value);
  E.CustomerId := E.Id div 10;
  Result := E;
end;

function TCustomer.ResolveChildRouteBinding(const Relation, Value, Field: string): TBindable;
begin
  if Relation <> 'address' then raise Exception.Create('unexpected relation: ' + Relation);
  Result := TAddress.ResolveRouteBinding(Value, Field);
  if (Result <> nil) and (TAddress(Result).CustomerId <> FId) then Result := nil;
end;

{ ---- services ---- }

function TClock.Hour: string; begin Result := 'current'; end;
function TFakeClock.Hour: string; begin Result := 'fake'; end;
function TRepositoryMySql.Name: string; begin Result := 'mysql/' + FClock.Hour; end;

{ ---- requests ---- }

function TStoreRequest.Authorize: Boolean;
begin
  Result := Header('X-Role') <> 'guest';
end;

function TStoreRequest.Rules: TStringArray;
begin
  Result := ['name', 'required|string|min:3', 'start', 'integer', 'finish', 'integer'];
end;

function TStoreRequest.Messages: TStringArray;
begin
  Result := ['name.required', 'Enter the name'];
end;

procedure TStoreRequest.PrepareForValidation;
begin
  if Has('nickname') and Missing('name') then Merge(['name', Input('nickname')]);
end;

procedure TStoreRequest.After(Validator: TValidator);
begin
  if Integer('finish') < Integer('start') then Validator.Errors.Add('finish', 'The end comes after the start');
end;

function TUpdateRequest.Rules: TStringArray;
begin
  Result := ['name', 'string|min:3'];
end;

{ ---- controllers ---- }

function TEcho.ToResponse(Request: TRequest): TResponse;
begin
  Result := Response.Json(['responsable', Request.Path], 202);
end;

function TGeneral.Ping(Request: TRequest): TObject; begin Result := Response.Json(['ok', True]); end;
function TGeneral.Empty(Request: TRequest): TObject; begin Result := nil; end;
function TGeneral.Echo(Request: TRequest): TObject; begin Result := TEcho.Create; end;

function TGeneral.Input(Request: TRequest): TObject;
begin
  Result := Request.All;
end;

function TGeneral.Param(Request: TRequest): TObject;
begin
  Result := Obj(['id', Request.Route('id'), 'route', Request.RouteName]);
end;

function TGeneral.Injected(Request: TRequest): TObject;
begin
  Inc(Counter.N);
  Inc(Service.Counter.N);
  Inc(Service.Unique.UsesCount);
  Result := Obj(['repo', Service.Repo.Name, 'n', Counter.N, 'same', Counter = Service.Counter, 'uses_count', Service.Unique.UsesCount]);
end;

function TGeneral.Bind(Request: TRequest): TObject;
begin
  Result := Request.Bind<TData>;
end;

function TGeneral.Files(Request: TRequest): TObject;
var
  F: TUploadedFile;
  L: TJson;
begin
  L := TJson.New(jkArray);
  for F in Request.Files do
    L.Add('', Obj(['field', F.Field, 'name', F.ClientName, 'size', F.Size, 'mime', F.ClientMime]));
  Result := Obj(['files', L, 'data', Request.All]);
end;

function TGeneral.BlowUp(Request: TRequest): TObject;
begin
  case IndexStr(Request.Query('kind'), ['my', 'quiet', 'abort', 'abort2', 'if', 'unless', 'nl']) of
    0: raise EMine.Create('my');
    1: raise EQuiet.Create('quiet');
    2: Abort(418, 'teapot');
    3: Abort(404);
    4: AbortIf(True, 402);
    5: AbortUnless(True, 402);
    6: raise Exception.Create('line1'#10'[2026] fake');
  end;
  if Request.Query('kind') <> 'unless' then raise Exception.Create('internal secret');
  Result := nil;
end;

function TGeneral.Create(Request: TStoreRequest): TObject;
var
  C: TCustomer;
begin
  C := TCustomer.Create;
  C.Fresh := True;
  C.Id := 1;
  C.Name := Request.Validated('name');
  Result := C;
end;

function TGeneral.Sell(Request: TStoreRequest; Customer: TCustomer): TObject;
begin
  Result := Obj(['data', Request.Safe.Only(['name']), 'customer', Customer]);
end;

function TGeneral.Two(Request: TStoreRequest; Customer: TCustomer; Address: TAddress): TObject;
begin
  Result := Obj(['name', Request.Input('name'), 'c', Customer.Id, 'e', Address.Id]);
end;

function TGeneral.OnlyModel(Customer: TCustomer): TObject; begin Result := Customer; end;

function TGeneral.TwoModels(Customer: TCustomer; Address: TAddress): TObject;
begin
  if Address = nil then Exit(Obj(['c', Customer.Id, 'e', nil]));
  Result := Obj(['c', Customer.Id, 'e', Address.Id]);
end;

function TGeneral.Resp(Request: TRequest): TObject;
begin
  Result := nil;
  case IndexStr(Request.Route('kind'), ['text', 'kind', 'hdr', 'inject', 'cookie', 'redir', 'low', 'flow', 'some']) of
    0: Result := Response.Make('hi');
    1: Result := Response.Make('x', 200, Request.Query('t'));
    2: Result := Response.Json(['a', 1]).Header('X-A', '1').Header('x-a', '2').WithHeaders(['X-B', 'b']).Header('X-C', '1', False).Header('X-C', '2', False);
    3: Result := Response.Json(['a', 1]).Header('X-A', Request.Query('v'));
    4: Result := Response.Json(['a', 1]).Cookie('t', 'a b;c', 60);
    5: Result := Response.Redirect(Url.Route('param', ['id', 5]));
    6: Result := Response.Download(ParamStr(0), 'résumé "x".bin');
    7: Result := Response.Stream(TStringStream.Create('flow'), 'text/csv', 'a.csv');
    8: Result := Response.Inline('/no/exists');
  end;
end;

function TGeneral.Where(Request: TRequest): TObject;
begin
  Result := Obj(['path', Request.Path, 'url', Request.Url, 'full', Request.FullUrl, 'ip', Request.Ip, 'host', Request.Host,
    'secure', Request.IsSecure, 'is', Request.IsPath('where*'), 'isnot', Request.IsPath('api/*'), 'token', Request.BearerToken,
    'cookie', Request.Cookie('a'), 'json', Request.ExpectsJson, 'accepted', Request.Accepts(['application/json']),
    'attr', Request.Attribute('x', 'nothing'), 'ips', Length(Request.Ips), 'routeis', Request.RouteIs('whe*')]);
end;

function TInvokable.Invoke(Request: TRequest): TObject; begin Result := Obj(['invoke', True]); end;
class function TInvokable.Middleware: TStringArray; begin Result := ['mark:ctrl']; end;

function TCustomerController.Index(Request: TRequest): TObject; begin Result := Obj(['action', 'index']); end;
function TCustomerController.Store(Request: TStoreRequest): TObject; begin Result := Response.Json(['action', 'store', 'name', Request.Validated('name')], 201); end;
function TCustomerController.Show(Customer: TCustomer): TObject; begin Result := Customer; end;
function TCustomerController.Update(Request: TUpdateRequest; Customer: TCustomer): TObject; begin Customer.Name := Request.Validated('name', Customer.Name); Result := Customer; end;
function TCustomerController.Delete(Customer: TCustomer): TObject; begin Result := nil; end;
function TPartialController.Index(Request: TRequest): TObject; begin Result := Obj(['action', 'index']); end;
function TPartialController.Show(Customer: TCustomer): TObject; begin Result := Customer; end;
function TAddressController.Index(Request: TRequest; Customer: TCustomer): TObject; begin Result := Obj(['from', Customer.Id]); end;
function TAddressController.Show(Customer: TCustomer; Address: TAddress): TObject; begin Result := Obj(['c', Customer.Id, 'e', Address.Id]); end;
function TAddressController.Update(Request: TStoreRequest; Customer: TCustomer; Address: TAddress): TObject; begin Result := Obj(['n', Request.Validated('name'), 'c', Customer.Id, 'e', Address.Id]); end;
function TProfileController.Show(Request: TRequest): TObject; begin Result := Obj(['profile', True]); end;
function TProfileController.Update(Request: TUpdateRequest): TObject; begin Result := Obj(['name', Request.Validated('name')]); end;

{ ---- middlewares ---- }

function TMark.Handle(Request: TRequest; Next: TNext): TResponse;
begin
  Trail := Trail + '>' + ClassName + Arg(0);
  Request.SetAttribute('x', Arg(0, 'without'));
  Result := Next(Request);
  Trail := Trail + '<' + IntToStr(Result.Status);
end;

function TBlock.Handle(Request: TRequest; Next: TNext): TResponse;
begin
  if Arg(0) = 'error' then raise EMine.Create('at the barrier');
  Result := Response.Json(['message', 'blocked'], 403);
end;

function TAfter.Handle(Request: TRequest; Next: TNext): TResponse;
begin
  Inc(Counter.N);
  Result := Next(Request).Header('X-After', '1');
end;

procedure TAfter.Terminate(Request: TRequest; Response: TResponse);
begin
  Trail := Trail + '!finish' + IntToStr(Response.Status) + '/' + IntToStr(Counter.N) + Request.Path;
end;

{ ---- standalone functions ---- }

function Release(Request: TRequest): TObject; begin Result := Obj(['release', True]); end;
function Leftover(Request: TRequest): TObject; begin Result := Response.Json(['leftover', Request.Path], 404); end;
function Vanished(Request: TRequest): TObject; begin Result := Response.Redirect('/customers'); end;
function FindOwner(const Value: string): TBindable;
begin
  if Value = 'x' then Exit(nil);
  Result := TCustomer.ResolveRouteBinding('9', '');
end;
function WithModel(Request: TRequest): TObject;
begin
  Result := Obj(['owner', Request.Model<TCustomer>('owner').Id]);
end;

procedure Log(const Level, Msg: string); begin LastError := Msg; end;
function RenderMine(E: Exception; Request: TRequest): TResponse; begin Result := Response.Json(['my', E.Message], 499); end;
function ReportMine(E: Exception): Boolean; begin Trail := Trail + 'report'; Result := False; end;

procedure Group2;
var
  C: TGeneral;
begin
  C := Route.Controller<TGeneral>;
  Route.Get('/inside', C.Ping).Name('inside').Middleware('mark:route');
  Route.Get('/outside', C.Ping).WithoutMiddleware(['mark']);
end;

procedure Group1;
begin
  Route.Prefix('b').Name('b.').Middleware(['mark:b']).Group(Group2);
end;

function Account(Request: TRequest): TObject; begin Result := Obj(['account', Request.Route('account')]); end;

procedure AccountGroup;
begin
  Route.Get('/who', Account);
end;

procedure Routes;
var
  C: TGeneral;
begin
  C := Route.Controller<TGeneral>;
  Route.Pattern('code', '[A-Z]{3}[0-9]+');
  Route.Get('/', Release).Name('root');
  Route.Get('/ping', C.Ping);
  Route.Get('/empty', C.Empty);
  Route.Get('/echo', C.Echo);
  Route.Get('/release', Release);
  Route.Post('/invoke', TInvokable);
  Route.Match(['GET', 'POST', 'PUT'], '/input', C.Input);
  Route.Get('/param/{id}', C.Param).Name('param').WhereNumber('id');
  Route.Get('/param/{id}/fixed', C.Param);
  Route.Get('/param/fresh', C.Ping);
  Route.Get('/param/{id}', C.Param).Name('param.letter').WhereAlpha('id');
  Route.Get('/opt/{id?}', C.Param).Name('opt');
  Route.Get('/uuid/{id}', C.Param).WhereUuid('id');
  Route.Get('/in/{id}', C.Param).WhereIn('id', ['a', 'bc']);
  Route.Get('/re/{id}', C.Param).Where('id', '[a-c]{2,3}|x~y');
  Route.Get('/cod/{code}', Release);
  Route.Get('/rest/{id}', C.Param).Where('id', '.*').Name('rest');
  Route.Get('/café/x', C.Ping);
  Route.Get('/injected', C.Injected);
  Route.Post('/bind', C.Bind);
  Route.Post('/files', C.Files);
  Route.Get('/blowUp', C.BlowUp);
  Route.Post<TStoreRequest>('/create', C.Create);
  Route.Post<TStoreRequest, TCustomer>('/customers/{customer}/sell', C.Sell).Name('sell');
  Route.Post<TStoreRequest, TCustomer, TAddress>('/two/{customer}/{address}', C.Two);
  Route.Get<TCustomer>('/so/{customer:name}', C.OnlyModel).Name('so');
  Route.Get<TCustomer>('/missing/{customer}', C.OnlyModel).Missing(Vanished);
  Route.Get<TCustomer>('/junk/{customer}', C.OnlyModel).WithTrashed;
  Route.Get<TCustomer, TAddress>('/par/{customer}/{address?}', C.TwoModels);
  Route.Get<TCustomer, TAddress>('/owner/{customer}/{address}', C.TwoModels).ScopeBindings;
  Route.Get('/enable/{owner}', WithModel);
  Route.Bind('owner', FindOwner);
  Route.Get('/resp/{kind}', C.Resp);
  Route.Get('/where/{x?}', C.Where).Name('where');
  Route.Prefix('/a/').Middleware('mark:a').Group(Group1);
  Route.Get('/blocked', C.Ping).Middleware(['mark:outside', 'block', 'mark:inside']);
  Route.Get('/blockerror', C.Ping).Middleware(['mark:outside', 'block:error']);
  Route.Get('/after', C.Injected).Middleware(TAfter);
  Route.Get('/sort', C.Ping).Middleware(['second', 'mark:middle', 'first']);
  Route.Get('/double', C.Ping).Middleware(['mark:x', 'mark:x', 'valueSet']);
  Route.Get('/signed/{id}', C.Param).Name('signed').Middleware('signed:page');
  Route.Get('/cache', C.Ping).Middleware('cache.headers:public;max_age=60;etag');
  Route.Get('/safe', C.Where).Middleware(['request.id', 'security.headers', 'force.json']);
  Route.Get('/max', C.Ping).Middleware('max.body:3');
  Route.Redirect('/stale', '/fresh');
  Route.Redirect('/old/{id}', '/fresh/{id}');
  Route.PermanentRedirect('/old2', 'https://x.com/y');
  Route.Domain('{account}.example.com').Group(AccountGroup);
  Route.Options('/opt', Release);
  Route.ApiResource('customers', TCustomerController).Names(['index', 'customers.list']);
  Route.ApiResource('partials', TPartialController).Excluding(['index']).Middleware('mark:res').MiddlewareFor(['show'], ['mark:show']);
  Route.ApiResource('customers.addresses', TAddressController).Scoped([]);
  Route.ApiResource('photos.comments', TCustomerController).Shallow.Parameters(['comments', 'comment']).Only(['index', 'show']);
  Route.Prefix('v1').Name('v1.').ApiResource('admin/categories', TPartialController);
  Route.ApiSingleton('profile', TProfileController);
end;

procedure SetupMiddleware(M: TMiddlewareConfig);
begin
  M.Alias('mark', TMark);
  M.Alias('block', TBlock);
  M.Alias('first', TFirst);
  M.Alias('second', TSecond);
  M.Group('valueSet', ['mark:c1', 'mark:c2']);
  M.Priority([TFirst, TSecond]);
end;

procedure ConfigureErrors(E: TExceptionHandler);
begin
  E.Render(EMine, RenderMine);
  E.Report(EMine, ReportMine);
  E.DontReport([EQuiet]);
end;

{ ---- helpers ---- }

var
  R: TResponse;

procedure Ask(const Method, Path: string; const Body: string = ''; const Hdr: string = '');
var
  Raw: TRawRequest;
begin
  Raw.Method := Method;
  Raw.Url := Path;
  Raw.Content := Body;
  Raw.Headers := 'Host: app.test:8080'#13#10 + Hdr;
  Raw.Ip := '10.0.0.5';
  Raw.Https := False;
  Raw.User := nil;
  Trail := '';
  LastError := '';
  R := App.Handle(Raw);
end;

procedure V(const Name, Method, Path: string; Status: Integer; const Body: string; const Delivery: string = ''; const Hdr: string = '');
begin
  Ask(Method, Path, Delivery, Hdr);
  T(Name, (R.Status = Status) and ((Body = '*') or (R.Content = Body)), IntToStr(R.Status) + ' ' + Copy(R.Content, 1, 300));
end;

function Has(const S: string): Boolean;
begin
  Result := Pos(S, R.Content) > 0;
end;

procedure TestRoutes;
var
  S: string;
begin
  V('root', 'GET', '/', 200, '{"release":true}');
  V('controller method', 'GET', '/ping', 200, '{"ok":true}');
  V('trailing slash', 'GET', '/ping/', 200, '{"ok":true}');
  V('double slash in the middle does not match', 'GET', '/param//5', 404, '*');
  V('nil = 204', 'GET', '/empty', 204, '');
  V('TResponsable', 'GET', '/echo', 202, '{"responsable":"echo"}');
  V('invokable with controller middleware', 'POST', '/invoke', 200, '{"invoke":true}');
  T('  controller middleware ran', Trail = '>TMarkctrl<200', Trail);
  V('WhereNumber', 'GET', '/param/12', 200, '{"id":"12","route":"param"}');
  V('same URL, different rule', 'GET', '/param/ab', 200, '{"id":"ab","route":"param.letter"}');
  V('fixed segment beats the parameter', 'GET', '/param/fresh', 200, '{"ok":true}');
  V('backtracks when the fixed one leads nowhere', 'GET', '/param/fresh/fixed', 200, '{"id":"fresh","route":""}');
  V('no rule matches', 'GET', '/param/a1', 404, '*');
  V('parameter decoded before the rule', 'GET', '/param/%31%32', 200, '{"id":"12","route":"param"}');
  V('optional missing', 'GET', '/opt', 200, '{"id":"","route":"opt"}');
  V('optional present', 'GET', '/opt/x%20y', 200, '{"id":"x y","route":"opt"}');
  V('valid uuid', 'GET', '/uuid/550e8400-e29b-41d4-a716-446655440000', 200, '*');
  V('invalid uuid', 'GET', '/uuid/550e8400', 404, '*');
  V('WhereIn', 'GET', '/in/bc', 200, '*');
  V('WhereIn, not in the list', 'GET', '/in/b', 404, '*');
  V('regex', 'GET', '/re/abc', 200, '*');
  V('regex matches the whole value', 'GET', '/re/abcd', 404, '*');
  V('regex with alternation and ~', 'GET', '/re/x~y', 200, '*');
  V('Pattern global', 'GET', '/cod/ABC12', 200, '*');
  V('global Pattern, no match', 'GET', '/cod/AB12', 404, '*');
  V('.* accepts slashes', 'GET', '/rest/a/b%2Fc/d?x=1', 200, '{"id":"a/b/c/d","route":"rest"}');
  V('route with an accent', 'GET', '/caf%C3%A9/x', 200, '{"ok":true}');
  V('invalid utf-8 in the parameter = 400', 'GET', '/opt/%FF', 400, '*');
  V('404', 'GET', '/nothing?x=1', 404, '{"message":"There is no route for nothing."}');
  V('405', 'POST', '/ping', 405, '*');
  T('  Allow on the 405', R.GetHeader('Allow') = 'GET, HEAD', R.GetHeader('Allow'));
  V('unknown verb = 405', 'BREW', '/ping', 405, '*');
  T('  Allow', R.GetHeader('Allow') = 'GET, HEAD', R.GetHeader('Allow'));
  V('unknown verb on a nonexistent route = 404', 'BREW', '/nothing', 404, '*');
  V('HEAD answers like GET, without a body', 'HEAD', '/ping', 200, '');
  V('automatic OPTIONS', 'OPTIONS', '/input', 200, '');
  T('  Allow', R.GetHeader('Allow') = 'GET, HEAD, POST, PUT, OPTIONS', R.GetHeader('Allow'));
  V('custom OPTIONS', 'OPTIONS', '/opt', 200, '{"release":true}');
  V('redirect', 'GET', '/stale', 302, '');
  T('  Location', R.GetHeader('Location') = 'http://app.test/fresh', R.GetHeader('Location'));
  V('redirect with a parameter', 'GET', '/old/a%2F..%0d%0aX:1', 302, '');
  T('  encoded', R.GetHeader('Location') = 'http://app.test/fresh/a%2F..%0D%0AX%3A1', R.GetHeader('Location'));
  V('permanent redirect', 'GET', '/old2', 301, '');
  T('  external Location', R.GetHeader('Location') = 'https://x.com/y');
  V('different domain = 404', 'GET', '/who', 404, '*');
end;

procedure TestDomain;
var
  Raw: TRawRequest;
begin
  Raw.Method := 'GET'; Raw.Url := '/who'; Raw.Content := ''; Raw.Ip := '1.1.1.1'; Raw.Https := False; Raw.User := nil;
  Raw.Headers := 'Host: ANNA.example.com:80'#13#10;
  R := App.Handle(Raw);
  T('domain with a parameter', R.Content = '{"account":"ANNA"}', R.Content);
end;

procedure TestGroups;
begin
  V('nested groups', 'GET', '/a/b/inside', 200, '{"ok":true}');
  T('  middleware order', Trail = '>TMarka>TMarkb>TMarkroute<200<200<200', Trail);
  T('  name with a prefix', Route.Has('b.inside'));
  V('WithoutMiddleware removes every variant', 'GET', '/a/b/outside', 200, '{"ok":true}');
  T('  did not run', Trail = '', Trail);
  V('middleware that blocks', 'GET', '/blocked', 403, '{"message":"blocked"}');
  T('  the outer one sees the response and the inner one does not run', Trail = '>TMarkoutside<403', Trail);
  V('an error in a middleware becomes a response for the outer one', 'GET', '/blockerror', 499, '{"my":"at the barrier"}');
  T('  saw 499', Trail = '>TMarkoutsidereport<499', Trail);
  V('Terminate', 'GET', '/after', 200, '*');
  T('  runs afterwards, with the same instance and the Scoped of the request', (Trail = '!finish200/3after') and (R.GetHeader('X-After') = '1'), Trail);
  V('priority', 'GET', '/sort', 200, '*');
  T('  first before second', Pos('TFirst', Trail) < Pos('TSecond', Trail), Trail);
  V('a repeated one runs once; a group expands', 'GET', '/double', 200, '*');
  T('  trail', Trail = '>TMarkx>TMarkc1>TMarkc2<200<200<200', Trail);
end;

procedure TestInput;
const
  Form = 'Content-Type: application/x-www-form-urlencoded';
  Js = 'Content-Type: application/json; charset=utf-8';
var
  Req: TRequest;
  D: string;
  I: Integer;
begin
  V('query with lists and objects', 'GET', '/input?a[]=1&a[]=2&b[x]=3&b[y][]=4&c=d+e%26&c=f', 200, '{"a":["1","2"],"b":{"x":"3","y":["4"]},"c":"f"}');
  V('list of objects', 'GET', '/input?i[0][n]=1&i[0][v]=2&i[1][n]=3', 200, '{"i":[{"n":"1","v":"2"},{"n":"3"}]}');
  V('out-of-order indexes become an object', 'GET', '/input?i[0]=a&i[5]=b', 200, '{"i":{"0":"a","5":"b"}}');
  V('form', 'POST', '/input', 200, '{"n":"José","v":"a#b"}', 'n=Jos%C3%A9&v=a#b', Form);
  V('the query completes the form', 'POST', '/input?q=1&n=other', 200, '{"n":"José","q":"1"}', 'n=Jos%C3%A9', Form);
  V('json + query; body wins', 'PUT', '/input?a=9&z=8', 200, '{"a":1,"z":"8"}', '{"a":1}', Js);
  V('json array', 'POST', '/input', 200, '[1,2]', '[1,2]', Js);
  V('no content-type tries json', 'POST', '/input', 200, '{"a":1}', '{"a":1}');
  V('broken json = 400', 'POST', '/input', 400, '{"message":"Invalid JSON."}', '{a', Js);
  V('scalar json = 400', 'POST', '/input', 400, '*', '5', Js);
  V('invalid utf-8 = 400', 'POST', '/input', 400, '*', '{"a":"'#$FF'"}', Js);
  V('invalid utf-8 in the query = 400', 'GET', '/input?a=%C3', 400, '*');
  V('trims and turns empty into null', 'POST', '/input', 200, '{"a":"x y","b":null,"password":" s ","l":[null,"z"]}',
    '{"a":"  x y '#$C2#$A0'","b":"  ","password":" s ","l":["","z "]}', Js);
  D := '/input?a=1';
  for I := 1 to 1100 do D := D + '&p' + IntToStr(I) + '=1';
  V('too many parameters = 400', 'GET', D, 400, '*');
  D := 'a';
  for I := 1 to 40 do D := D + '[x]';
  V('nested too deep = 400', 'GET', '/input?' + D + '=1', 400, '*');
  V('a malformed name does not break', 'GET', '/input?a[=1&[b]=2&c]=3&=4&a[b=5&&', 200, '*');

  Req := MakeRequest('POST', '/x?p=2', '{"name":"Anna","n":"12","f":1.5,"d":"2026-03-04","dt":"2026-03-04T10:20:30","b":"on","z":null,"e":"","it":[{"n":"a"},{"n":"b"}]}', ['Content-Type', 'application/json', 'X-A', 'b']);
  T('Input with dots', Req.Input('it.1.n') = 'b');
  T('Input with *', Req.Input('it.*.n') = '["a","b"]', Req.Input('it.*.n'));
  T('Input default value', (Req.Input('nothing', 'x') = 'x') and (Req.Input('z', 'y') = 'y'));
  T('Integer/Float/Money', (Req.Integer('n') = 12) and (Req.Integer('p') = 2) and (Req.Float('f') = 1.5) and (Req.Money('f') = 1.5) and (Req.Integer('nothing', 7) = 7));
  T('Boolean', Req.Boolean('b') and not Req.Boolean('name') and Req.Boolean('nothing', True));
  T('Date', (Req.Date('d') = EncodeDate(2026, 3, 4)) and SameDateTime(Req.Date('dt'), EncodeDateTime(2026, 3, 4, 10, 20, 30, 0)) and (Req.Date('nothing') = 0));
  T('Has/Filled/Missing', Req.Has('z') and not Req.Filled('z') and not Req.Filled('e') and Req.Missing('q') and Req.Has(['name', 'n']) and Req.HasAny(['q', 'n']) and not Req.Has(['q', 'n']) and Req.AnyFilled(['e', 'n']));
  T('Only/Excluding', (ObjectToJson(Req.Only(['n', 'q', 'it.0.n'])) = '{"n":"12","it":{"0":{"n":"a"}}}') and (Pos('name', ObjectToJson(Req.Excluding(['name']))) = 0), ObjectToJson(Req.Only(['n', 'q', 'it.0.n'])));
  T('Collect', (Req.Collect('it').Count = 2) and (Req.Collect('nothing').Count = 0));
  Req.Merge(['n', 5, 'fresh', True]);
  Req.MergeIfMissing(['n', 6, 'other', 'o']);
  T('Merge', (Req.Integer('n') = 5) and Req.Boolean('fresh') and (Req.Input('other') = 'o'));
  T('Query reads only the query', (Req.Query('p') = '2') and (Req.Query('name', 'no') = 'no') and (Req.QueryInt('p') = 2));
  try
    Req.Integer('name');
    T('wrong type = 422', False);
  except
    on E: EValidation do T('wrong type = 422', (E.Status = 422) and (Pos('name', E.ErrorsJson) > 0));
  end;
  Req := MakeRequest('GET', '/', '', ['Accept', 'text/html, application/json']);
  T('Accepts/WantsJson', Req.Accepts(['application/json']) and not Req.WantsJson and not Req.Accepts(['image/png']));
  Req := MakeRequest('GET', '/', '', ['X-Requested-With', 'XMLHttpRequest', 'Accept', '*/*']);
  T('ExpectsJson on ajax', Req.ExpectsJson);
end;

procedure TestMultipart;
const
  B = 'Content-Type: multipart/form-data; boundary="xYz"';
var
  Bin, C: string;
  I: Integer;

  function Part(const Disp, Body: string; const Kind: string = ''): string;
  begin
    Result := '--xYz'#13#10'Content-Disposition: form-data; ' + Disp + #13#10;
    if Kind <> '' then Result := Result + 'Content-Type: ' + Kind + #13#10;
    Result := Result + #13#10 + Body + #13#10;
  end;

begin
  Bin := '';
  for I := 0 to 255 do Bin := Bin + Chr(I);
  Bin := Bin + #13#10'--xY'#13#10'--';
  C := Part('name="name"', 'Zed') + Part('name="tags[]"', 'a') + Part('name="tags[]"', 'b') + Part('name="empty"', '') +
    Part('name="photo"; filename="C:\\x\\../fo\"to.png"', Bin, 'image/png') +
    Part('name="photos[]"; filename="1.txt"', '1') + Part('name="photos[]"; filename="2.txt"', '') +
    Part('name="u"; filename="a.txt"; filename*=UTF-8''''r%C3%A9sum%C3%A9.txt', 'z') +
    Part('name="nothing"; filename=""', '') + '--xYz--'#13#10;
  V('binary multipart', 'POST', '/files', 200,
    '{"files":[{"field":"photo","name":"fo\"to.png","size":' + IntToStr(Length(Bin)) + ',"mime":"image/png"},' +
    '{"field":"photos.0","name":"1.txt","size":1,"mime":""},{"field":"photos.1","name":"2.txt","size":0,"mime":""},' +
    '{"field":"u","name":"résumé.txt","size":1,"mime":""}],"data":{"name":"Zed","tags":["a","b"],"empty":null}}', C, B);
  V('multipart without an end = 400', 'POST', '/files', 400, '*', Copy(C, 1, Length(C) - 12), B);
  V('multipart without a boundary = 400', 'POST', '/files', 400, '*', C, 'Content-Type: multipart/form-data');
  V('empty multipart', 'POST', '/files', 200, '*', '--xYz--', B);
  V('junk multipart = 400', 'POST', '/files', 400, '*', 'hi', B);
  V('part without a name = 400', 'POST', '/files', 400, '*', Part('x="y"', '1') + '--xYz--', B);
  C := '';
  for I := 1 to 25 do C := C + Part('name="f[]"; filename="a"', 'x');
  V('too many files = 400', 'POST', '/files', 400, '*', C + '--xYz--', B);
end;

procedure TestValidation;
const
  Js = 'Content-Type: application/json';
begin
  V('FormRequest validates', 'POST', '/create', 201, '{"id":1,"name":"Anna"}', '{"name":"Anna"}', Js);
  V('PrepareForValidation', 'POST', '/create', 201, '{"id":1,"name":"Beth"}', '{"nickname":"Beth"}', Js);
  V('custom message', 'POST', '/create', 422, '{"message":"Enter the name","errors":{"name":["Enter the name"]}}', '{}', Js);
  V('After', 'POST', '/create', 422, '*', '{"name":"Anna","start":5,"finish":2}', Js);
  T('  error on end', Has('"finish":["The end'));
  V('Authorize = 403', 'POST', '/create', 403, '*', '{}', Js + #13#10'X-Role: guest');
  V('request + model', 'POST', '/customers/5/sell', 200, '{"data":{"name":"Anna"},"customer":{"id":5,"name":"Customer 5"}}', '{"name":"Anna","x":1}', Js);
  V('the model comes before validation', 'POST', '/customers/500/sell', 404, '{"message":"Record not found: Customer 500."}', '{}', Js);
  V('request + 2 models', 'POST', '/two/5/33', 200, '{"name":"Anna","c":5,"e":33}', '{"name":"Anna"}', Js);
  V('Bind', 'POST', '/bind', 200, '{"name":"Anna","age":30,"limit":10.5,"active":true,"since":"2026-01-02T00:00:00.000000Z","address":{"name":"Street","age":0,"limit":0,"active":false,"since":null,"address":null}}',
    '{"name":"Anna","age":"30","limit":10.5,"active":"on","since":"2026-01-02","address":{"name":"Street"},"x":1}', Js);
  V('Bind with the wrong type = 422', 'POST', '/bind', 422, '*', '{"address":{"age":"x"}}', Js);
  T('  tells the path', Has('address.age'), R.Content);
  V('Bind: number too large = 422', 'POST', '/bind', 422, '*', '{"age":99999999999}', Js);
end;

procedure TestModels;
begin
  V('model by field', 'GET', '/so/maria', 200, '{"id":7,"name":"Customer 7"}');
  V('missing model', 'GET', '/so/jose', 404, '*');
  V('Missing', 'GET', '/missing/500', 302, '');
  V('WithTrashed', 'GET', '/junk/100', 200, '{"id":100,"name":"deleted"}');
  V('without WithTrashed', 'GET', '/customers/100', 404, '*');
  V('second optional model missing', 'GET', '/par/3', 200, '{"c":3,"e":null}');
  V('without ScopeBindings the parent is not checked', 'GET', '/par/3/55', 200, '{"c":3,"e":55}');
  V('ScopeBindings: correct child', 'GET', '/owner/5/55', 200, '{"c":5,"e":55}');
  V('ScopeBindings: child of another = 404', 'GET', '/owner/3/55', 404, '*');
  V('Route.Bind', 'GET', '/enable/any', 200, '{"owner":9}');
  V('Route.Bind nil = 404', 'GET', '/enable/x', 404, '*');
end;

procedure TestResources;
const
  Js = 'Content-Type: application/json';
begin
  V('index', 'GET', '/customers', 200, '{"action":"index"}');
  V('store', 'POST', '/customers', 201, '{"action":"store","name":"Anna"}', '{"name":"Anna"}', Js);
  V('show', 'GET', '/customers/4', 200, '{"id":4,"name":"Customer 4"}');
  V('update put', 'PUT', '/customers/4', 200, '{"id":4,"name":"Rob"}', '{"name":"Rob"}', Js);
  V('empty update patch', 'PATCH', '/customers/4', 200, '{"id":4,"name":"Customer 4"}', '{}', Js);
  V('destroy', 'DELETE', '/customers/4', 204, '');
  T('names', Route.Has('customers.list') and not Route.Has('customers.index') and Route.Has('customers.destroy'));
  V('Excluding: no index', 'GET', '/partials', 404, '*');
  V('a method not overridden does not become a route', 'DELETE', '/partials/3', 405, '*');
  V('MiddlewareFor', 'GET', '/partials/3', 200, '*');
  T('  trail', Trail = '>TMarkres>TMarkshow<200<200', Trail);
  V('nested index', 'GET', '/customers/5/addresses', 200, '{"from":5}');
  V('nested show', 'GET', '/customers/5/addresses/51', 200, '{"c":5,"e":51}');
  V('nested show of another parent', 'GET', '/customers/5/addresses/61', 404, '*');
  V('nested update', 'PUT', '/customers/5/addresses/51', 200, '{"n":"Anna","c":5,"e":51}', '{"name":"Anna"}', Js);
  V('shallow index', 'GET', '/photos/1/comments', 200, '{"action":"index"}');
  V('shallow show', 'GET', '/comments/8', 200, '{"id":8,"name":"Customer 8"}');
  T('shallow names', Route.Has('photos.comments.index') and Route.Has('comments.show'));
  T('parameter swapped', Url.Path('comments.show', ['comment', 8]) = '/comments/8');
  V('prefix in the resource name', 'GET', '/v1/admin/categories/2', 200, '*');
  T('  name', Route.Has('v1.categories.show'));
  V('singleton show', 'GET', '/profile', 200, '{"profile":true}');
  V('singleton update', 'PATCH', '/profile', 200, '{"name":"Anna"}', '{"name":"Anna"}', Js);
  T('Singular', (Singular('cards') = 'card') and (Singular('items') = 'item') and (Singular('sellers') = 'seller') and
    (Singular('categories') = 'category') and (Singular('status') = 'status') and (Singular('channels') = 'channel') and (Singular('customers') = 'customer'));
end;

procedure TestContainer;
var
  A: IClock;
  Error: string;
  C: TContainer;
begin
  V('recursive injection, scoped and singleton', 'GET', '/injected', 200, '*');
  T('  repo by abstract class and interface', Has('"repo":"mysql/current"') and Has('"n":2') and Has('"same":true'), R.Content);
  V('scoped starts over on each request', 'GET', '/injected', 200, '*');
  T('  singleton stays', Has('"n":2'), R.Content);
  A := App.Make<IClock>;
  T('Make<interface>', A.Hour = 'current');
  A := nil;
  T('Make<class> without registration', App.Make<TCounter> <> nil);
  App.Bind(IClock, TFakeClock);
  V('swapping a dependency takes effect right away', 'GET', '/injected', 200, '*');
  T('  used the fake', Has('mysql/fake'), R.Content);
  App.Bind(IClock, TClock);

  C := TContainer.Create;
  try
    try C.PlanOf(TCycleA); Error := ''; except on E: EContainer do Error := E.Message; end;
    T('circular', Error = 'Circular dependency: TCycleA -> TCycleB -> TCycleA', Error);
    C.Scoped(TCounter);
    C.Singleton(TStuck);
    try C.CheckAll; Error := ''; except on E: EContainer do Error := E.Message; end;
    T('singleton that holds a scoped', Pos('only lives for one request', Error) > 0, Error);
    try C.PlanOf(TRepositoryMySql); Error := ''; except on E: EContainer do Error := E.Message; end;
    T('unregistered interface', Pos('was not registered', Error) > 0, Error);
  finally
    C.Free;
  end;
end;

procedure TestResponse;
begin
  V('text', 'GET', '/resp/text', 200, 'hi');
  T('  type', R.ContentType = 'text/plain; charset=utf-8');
  V('internal server type does not get through', 'GET', '/resp/kind?t=!STATICFILE', 200, 'x');
  T('  becomes octet-stream', R.ContentType = 'application/octet-stream', R.ContentType);
  V('headers', 'GET', '/resp/hdr', 200, '*');
  T('  replaces case-insensitively and appends when asked', Pos('x-a: 2'#13#10'X-B: b'#13#10'X-C: 1'#13#10'X-C: 2'#13#10, R.Headers) = 1, R.Headers);
  V('header injection = 500', 'GET', '/resp/inject?v=a%0d%0aSet-Cookie:x', 500, '*');
  T('  nothing passed', (R.GetHeader('Set-Cookie') = '') and (R.GetHeader('X-A') = ''));
  V('cookie', 'GET', '/resp/cookie', 200, '*');
  T('  attributes', (Pos('t=a%20b%3Bc; Expires=', R.GetHeader('Set-Cookie')) = 1) and (Pos('Max-Age=3600; Path=/; Secure; HttpOnly; SameSite=Lax', R.GetHeader('Set-Cookie')) > 0), R.GetHeader('Set-Cookie'));
  V('redirect to a route', 'GET', '/resp/redir', 302, '');
  T('  Location', R.GetHeader('Location') = 'http://app.test/param/5', R.GetHeader('Location'));
  V('download', 'GET', '/resp/low', 200, '');
  T('  name', R.GetHeader('Content-Disposition') = 'attachment; filename="r_sum_ _x_.bin"; filename*=UTF-8''''r%C3%A9sum%C3%A9%20%22x%22.bin', R.GetHeader('Content-Disposition'));
  T('  path', R.FilePath <> '');
  V('stream', 'GET', '/resp/flow', 200, '');
  T('  and stream', R.IsStream);
  V('missing file = 500', 'GET', '/resp/some', 500, '*');
end;

procedure TestErrors;
begin
  V('internal error does not leak', 'GET', '/blowUp?kind=x', 500, '{"message":"Internal server error."}');
  T('  went to the log, without the query', (Pos('Exception: internal secret', LastError) = 1) and (Pos('kind=', LastError) = 0), LastError);
  V('custom render', 'GET', '/blowUp?kind=my', 499, '{"my":"my"}');
  T('  custom report prevented the log', (Trail = 'report') and (LastError = ''), Trail + LastError);
  V('DontReport', 'GET', '/blowUp?kind=quiet', 500, '*');
  T('  no log', LastError = '');
  V('Abort', 'GET', '/blowUp?kind=abort', 418, '{"message":"teapot"}');
  V('Abort without a message', 'GET', '/blowUp?kind=abort2', 404, '{"message":"Not found."}');
  V('AbortIf', 'GET', '/blowUp?kind=if', 402, '*');
  V('AbortUnless with true carries on', 'GET', '/blowUp?kind=unless', 204, '');
  V('line break in the log', 'GET', '/blowUp?kind=nl', 500, '*');
  T('  becomes a single line', Pos(#10, LastError) = 0, LastError);
  Exceptions.Debug := True;
  V('debug shows it', 'GET', '/blowUp?kind=x', 500, '*');
  T('  class and message', Has('"message":"internal secret"') and Has('"exception":"Exception"'), R.Content);
  {$ifdef CLERMONT_DEBUG}
  T('  file, line and trace', Has('"file":"') and Has('test_http.pas') and Has('"line":') and Has('"trace":['), R.Content);
  {$endif}
  Exceptions.Debug := False;
end;

procedure TestRequest;
begin
  V('request data', 'GET', '/where/1?a=b', 200, '*', '', 'Authorization: bearer abc'#13#10'Cookie: b=1; a=x%20y'#13#10'Accept: application/json');
  T('  all', R.Content = '{"path":"where/1","url":"http://app.test:8080/where/1","full":"http://app.test:8080/where/1?a=b","ip":"10.0.0.5","host":"app.test",' +
    '"secure":false,"is":true,"isnot":false,"token":"abc","cookie":"x y","json":true,"accepted":true,"attr":"nothing","ips":1,"routeis":true}', R.Content);
  V('X-Forwarded without a trusted proxy is ignored', 'GET', '/where', 200, '*', '', 'X-Forwarded-For: 1.2.3.4'#13#10'X-Forwarded-Proto: https');
  T('  connection ip', Has('"ip":"10.0.0.5"') and Has('"secure":false'));
  SetTrustedProxies(['10.0.0.0/8']);
  Route.Prepare;
  V('with a trusted proxy', 'GET', '/where', 200, '*', '', 'X-Forwarded-For: 6.6.6.6, 1.2.3.4'#13#10'X-Forwarded-For: 10.1.1.1'#13#10'X-Forwarded-Proto: https'#13#10'X-Forwarded-Host: store.com');
  T('  client ip, without believing what the client itself wrote', Has('"ip":"1.2.3.4"') and Has('"secure":true') and Has('"host":"store.com"') and Has('"ips":4'), R.Content);
  V('forwarded-for with junk', 'GET', '/where', 200, '*', '', 'X-Forwarded-For: <script>, 5.5.5.5:99');
  T('  ip', Has('"ip":"5.5.5.5"'), R.Content);
  SetTrustedProxies([]);
  Route.Prepare;
  V('request.id, security.headers, force.json', 'GET', '/safe', 200, '*', '', 'X-Request-Id: abc-1');
  T('  headers', (R.GetHeader('X-Request-Id') = 'abc-1') and (R.GetHeader('X-Content-Type-Options') = 'nosniff') and Has('"json":true'), R.Headers);
  V('forged request.id is replaced', 'GET', '/safe', 200, '*', '', 'X-Request-Id: a b');
  T('  new', Length(R.GetHeader('X-Request-Id')) = 32, R.GetHeader('X-Request-Id'));
  V('max.body', 'GET', '/max', 413, '*', 'abcd');
end;

procedure TestCors;
const
  Pre = 'Origin: https://store.com'#13#10'Access-Control-Request-Method: PUT'#13#10'Access-Control-Request-Headers: x-token, content-type';
begin
  V('open cors', 'GET', '/ping', 200, '*', '', 'Origin: https://a.com');
  T('  *', R.GetHeader('Access-Control-Allow-Origin') = '*', R.Headers);
  V('cors on the 404 too', 'GET', '/nothing', 404, '*', '', 'Origin: https://a.com');
  T('  *', R.GetHeader('Access-Control-Allow-Origin') = '*', R.Headers);
  V('preflight', 'OPTIONS', '/customers/1', 204, '', '', Pre);
  T('  methods and headers', (R.GetHeader('Access-Control-Allow-Methods') = 'PUT') and (R.GetHeader('Access-Control-Allow-Headers') = 'x-token, content-type'), R.Headers);
  Config.Put('cors.allowed_origins', 'https://store.com');
  Config.Put('cors.allowed_origins_patterns', 'https://*.store.com');
  Config.Put('cors.supports_credentials', True);
  Config.Put('cors.exposed_headers', 'X-Total');
  Config.Put('cors.allowed_methods', 'GET,POST');
  Config.Put('cors.max_age', 60);
  ConfigureMiddleware;
  V('allowed origin', 'GET', '/ping', 200, '*', '', 'Origin: https://store.com');
  T('  origin, credentials, exposed and Vary', (R.GetHeader('Access-Control-Allow-Origin') = 'https://store.com') and (R.GetHeader('Access-Control-Allow-Credentials') = 'true') and
    (R.GetHeader('Access-Control-Expose-Headers') = 'X-Total') and (R.GetHeader('Vary') = 'Origin'), R.Headers);
  V('origin by pattern', 'GET', '/ping', 200, '*', '', 'Origin: https://b.store.com');
  T('  ok', R.GetHeader('Access-Control-Allow-Origin') = 'https://b.store.com');
  V('forbidden origin', 'GET', '/ping', 200, '*', '', 'Origin: https://store.com.br');
  T('  no permission', (R.GetHeader('Access-Control-Allow-Origin') = '') and (R.GetHeader('Vary') = 'Origin'), R.Headers);
  V('forbidden preflight', 'OPTIONS', '/ping', 204, '', '', 'Origin: https://x.com'#13#10'Access-Control-Request-Method: GET');
  T('  no methods', R.GetHeader('Access-Control-Allow-Methods') = '');
  V('allowed preflight', 'OPTIONS', '/ping', 204, '', '', Pre);
  T('  fixed list', (R.GetHeader('Access-Control-Allow-Methods') = 'GET, POST') and (R.GetHeader('Access-Control-Max-Age') = '60'), R.Headers);
end;

procedure TestUrls;
var
  S, Q: string;
begin
  T('Url.Route', Url.Route('param', ['id', 5, 'aba', 'a b', 'x', True]) = 'http://app.test/param/5?aba=a%20b&x=true', Url.Route('param', ['id', 5, 'aba', 'a b', 'x', True]));
  T('Url.Route with a model', Url.Route('sell', ['customer', TCustomer.ResolveRouteBinding('8', '')]) = 'http://app.test/customers/8/sell');
  T('Url with a custom field', Url.Path('so', ['customer', 'zé/x']) = '/so/z%C3%A9%2Fx', Url.Path('so', ['customer', 'zé/x']));
  T('optional', (Url.Path('opt', []) = '/opt') and (Url.Path('opt', ['id', 3]) = '/opt/3'));
  T('rest', Url.Path('rest', ['id', 'a/b c']) = '/rest/a/b%20c');
  T('root', Url.Route('root') = 'http://app.test', Url.Route('root'));
  try Url.Route('param'); T('missing parameter', False); except on E: ERouting do T('missing parameter', True); end;
  try Url.Route('nothing'); T('route without a name', False); except on E: ERouting do T('route without a name', True); end;
  T('UrlTo', (Url.UrlTo('/x') = 'http://app.test/x') and (Url.UrlTo('https://y') = 'https://y'));

  S := Url.SignedRoute('signed', ['id', 5, 'a', 'b c']);
  Q := Copy(S, Length('http://app.test') + 1, MaxInt);
  V('signed', 'GET', Q, 200, '*');
  V('an ignored parameter can change', 'GET', Q + '&page=3', 200, '*');
  V('extra parameter = 403', 'GET', Q + '&z=3', 403, '*');
  V('swapped id = 403', 'GET', StringReplace(Q, '/5', '/6', []), 403, '*');
  V('repeated signature = 403', 'GET', Q + '&signature=x', 403, '*');
  V('no signature = 403', 'GET', '/signed/5', 403, '*');
  Q := Copy(Url.TemporarySignedRoute('signed', Now + 1 / 24, ['id', 5]), Length('http://app.test') + 1, MaxInt);
  V('valid temporary URL', 'GET', Q, 200, '*');
  V('tampered expires = 403', 'GET', StringReplace(Q, 'expires=', 'expires=9', []), 403, '*');
  Q := Copy(Url.TemporarySignedRoute('signed', Now - 1 / 24, ['id', 5]), Length('http://app.test') + 1, MaxInt);
  V('expired temporary URL = 403', 'GET', Q, 403, '*');
  Q := Copy(Url.SignedRoute('signed', ['id', 5]), Length('http://app.test') + 1, MaxInt);
  Url.Configure('http://app.test', ['0123456789abcdef0123456789abcdeZ', '0123456789abcdef0123456789abcdef']);
  V('the old key is still valid', 'GET', Q, 200, '*');
end;

procedure TestCache;
var
  Tag: string;
begin
  V('cache.headers', 'GET', '/cache', 200, '{"ok":true}');
  Tag := R.GetHeader('ETag');
  T('  Cache-Control and ETag', (R.GetHeader('Cache-Control') = 'public, max-age=60') and (Length(Tag) = 34), R.Headers);
  V('If-None-Match = 304', 'GET', '/cache', 304, '', '', 'If-None-Match: "x", W/' + Tag);
  V('stale If-None-Match', 'GET', '/cache', 200, '*', '', 'If-None-Match: "x"');
end;

procedure TestMaintenance;
var
  L: TStringList;
begin
  ForceDirectories(StoragePath('framework'));
  L := TStringList.Create;
  Scope.Own(L);
  L.Text := '{"retry":60,"secret":"abc","except":["ping"]}';
  L.SaveToFile(MaintenanceFile);
  RefreshMaintenance;
  V('maintenance = 503', 'GET', '/customers', 503, '*');
  T('  Retry-After', R.GetHeader('Retry-After') = '60');
  V('exception', 'GET', '/ping', 200, '*');
  V('secret', 'GET', '/customers', 200, '*', '', 'X-Maintenance-Secret: abc');
  V('wrong secret', 'GET', '/customers', 503, '*', '', 'X-Maintenance-Secret: abd');
  L.Text := 'junk';
  L.SaveToFile(MaintenanceFile);
  RefreshMaintenance;
  V('a corrupted file keeps the app closed', 'GET', '/customers', 503, '*');
  DeleteFile(MaintenanceFile);
  RefreshMaintenance;
  V('back again', 'GET', '/customers', 200, '*');
end;

procedure TestAssembly;

  { registers a bad route, checks the message and removes the route }
  procedure Failure(const Name: string; R: TRoute; const Snippet: string);
  var
    Msg: string;
  begin
    Msg := '';
    try
      Route.Prepare;
    except
      on E: Exception do Msg := E.Message;
    end;
    T('setup: ' + Name, Pos(Snippet, Msg) > 0, Msg);
    Route.Forget(R);
  end;

var
  C: TGeneral;
begin
  C := Route.Controller<TGeneral>;
  Failure('duplicate route', Route.Get('/ping', Release), 'Duplicate route: GET, HEAD /ping');
  Failure('duplicate name', Route.Get('/ping2', Release).Name('param'), 'Two routes named param');
  Failure('unknown middleware', Route.Get('/x', Release).Middleware('nothing'), 'Middleware not registered: nothing');
  Failure('duplicate parameter', Route.Get('/x/{a}/{a}', Release), 'Duplicate parameter');
  Failure('parameter in the middle of the segment', Route.Get('/x/{a}.pdf', Release), 'whole segment');
  Failure('optional in the middle', Route.Get('/x/{a?}/b', Release), 'optional');
  Failure('too many models', Route.Get<TCustomer>('/x', C.OnlyModel), 'has 0 parameter');
  Failure('ambiguous model', Route.Get<TCustomer>('/x/{a}/{b}', C.OnlyModel), 'cannot tell which');
  Failure('.* in the middle', Route.Get('/x/{a}/b', Release).Where('a', '.*'), 'last parameter');
  Route.Prepare;
  Route.Fallback(Leftover);
  Route.Prepare;
  V('fallback', 'GET', '/nothing/x', 404, '{"leftover":"nothing/x"}');
  V('fallback does not hide a 405', 'DELETE', '/ping', 405, '*');
  V('fallback does not get in the way of the others', 'GET', '/ping', 200, '{"ok":true}');
end;

procedure Providers;
begin
  App.Bind(IClock, TClock);
  App.Bind(TRepository, TRepositoryMySql);
  App.Scoped(TCounter);
  App.Singleton(TSingleConfig);
end;

procedure Run(P: TProcedure);
begin
  BeginScope;
  P;
  EndScope;
end;

var
  Folder: string;
begin
  Folder := GetTempDir + 'test_http_' + IntToStr(GetProcessID);
  ForceDirectories(Folder);
  SetBasePath(Folder);
  LogHook := Log;
  Config.Put('app.url', 'http://app.test/');
  Config.Put('app.key', '0123456789abcdef0123456789abcdef');
  Config.Put('cors.paths', '*');
  Config.Put('cors.allowed_origins', '*');
  Config.Put('cors.allowed_methods', '*');
  Config.Put('cors.allowed_headers', '*');
  Providers;
  App.WithRouting(nil, nil, '/up', 'api', Routes).WithMiddleware(SetupMiddleware).WithExceptions(ConfigureErrors);
  App.Boot;

  BeginScope;
  V('health', 'GET', '/up', 200, '{"status":"up"}');
  EndScope;
  Run(TestRoutes);
  Run(TestDomain);
  Run(TestGroups);
  Run(TestInput);
  Run(TestMultipart);
  Run(TestValidation);
  Run(TestModels);
  Run(TestResources);
  Run(TestContainer);
  Run(TestResponse);
  Run(TestErrors);
  Run(TestRequest);
  Run(TestCors);
  Run(TestUrls);
  Run(TestCache);
  Run(TestMaintenance);
  Run(TestAssembly);
  RemoveDir(StoragePath('framework'));
  RemoveDir(BasePath('storage'));
  RemoveDir(Folder);
  App.Shutdown;
  WriteLn(Failures, ' failure(s)');
  if Failures > 0 then ExitCode := 1;
end.
