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

procedure Check(const Name: string; Right: Boolean; const Extra: string = '');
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
    Number: Integer;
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
  published property Second: TCycleB read FB write FB;
  end;
  TCycleB = class(TInjectable)
  private FA: TCycleA;
  published property First: TCycleA read FA write FA;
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
  Customer: TCustomer;
  Total: Integer;
begin
  if Field = 'name' then Total := 7 * Ord(Value = 'maria') else Total := StrToIntDef(Value, 0);
  if (Total < 1) or (Total > 99) then Exit(nil);
  Customer := TCustomer.Create;
  Customer.Id := Total;
  Customer.Name := 'Customer ' + IntToStr(Total);
  Result := Customer;
end;

class function TCustomer.ResolveSoftDeletableRouteBinding(const Value, Field: string): TBindable;
var
  Customer: TCustomer;
begin
  Result := ResolveRouteBinding(Value, Field);
  if (Result <> nil) or (Value <> '100') then Exit;
  Customer := TCustomer.Create;
  Customer.Id := 100;
  Customer.Name := 'deleted';
  Result := Customer;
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
  Address: TAddress;
begin
  if StrToIntDef(Value, 0) < 10 then Exit(nil);
  Address := TAddress.Create;
  Address.Id := StrToInt(Value);
  Address.CustomerId := Address.Id div 10;
  Result := Address;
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
  Inc(Counter.Number);
  Inc(Service.Counter.Number);
  Inc(Service.Unique.UsesCount);
  Result := Obj(['repo', Service.Repo.Name, 'n', Counter.Number, 'same', Counter = Service.Counter, 'uses_count', Service.Unique.UsesCount]);
end;

function TGeneral.Bind(Request: TRequest): TObject;
begin
  Result := Request.Bind<TData>;
end;

function TGeneral.Files(Request: TRequest): TObject;
var
  UploadedFile: TUploadedFile;
  List: TJson;
begin
  List := TJson.New(jkArray);
  for UploadedFile in Request.Files do
    List.Add('', Obj(['field', UploadedFile.Field, 'name', UploadedFile.ClientName, 'size', UploadedFile.Size, 'mime', UploadedFile.ClientMime]));
  Result := Obj(['files', List, 'data', Request.All]);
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
  Customer: TCustomer;
begin
  Customer := TCustomer.Create;
  Customer.Fresh := True;
  Customer.Id := 1;
  Customer.Name := Request.Validated('name');
  Result := Customer;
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
  Inc(Counter.Number);
  Result := Next(Request).Header('X-After', '1');
end;

procedure TAfter.Terminate(Request: TRequest; Response: TResponse);
begin
  Trail := Trail + '!finish' + IntToStr(Response.Status) + '/' + IntToStr(Counter.Number) + Request.Path;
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
  General: TGeneral;
begin
  General := Route.Controller<TGeneral>;
  Route.Get('/inside', General.Ping).Name('inside').Middleware('mark:route');
  Route.Get('/outside', General.Ping).WithoutMiddleware(['mark']);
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
  General: TGeneral;
begin
  General := Route.Controller<TGeneral>;
  Route.Pattern('code', '[A-Z]{3}[0-9]+');
  Route.Get('/', Release).Name('root');
  Route.Get('/ping', General.Ping);
  Route.Get('/empty', General.Empty);
  Route.Get('/echo', General.Echo);
  Route.Get('/release', Release);
  Route.Post('/invoke', TInvokable);
  Route.Match(['GET', 'POST', 'PUT'], '/input', General.Input);
  Route.Get('/param/{id}', General.Param).Name('param').WhereNumber('id');
  Route.Get('/param/{id}/fixed', General.Param);
  Route.Get('/param/fresh', General.Ping);
  Route.Get('/param/{id}', General.Param).Name('param.letter').WhereAlpha('id');
  Route.Get('/opt/{id?}', General.Param).Name('opt');
  Route.Get('/uuid/{id}', General.Param).WhereUuid('id');
  Route.Get('/in/{id}', General.Param).WhereIn('id', ['a', 'bc']);
  Route.Get('/re/{id}', General.Param).Where('id', '[a-c]{2,3}|x~y');
  Route.Get('/cod/{code}', Release);
  Route.Get('/rest/{id}', General.Param).Where('id', '.*').Name('rest');
  Route.Get('/café/x', General.Ping);
  Route.Get('/injected', General.Injected);
  Route.Post('/bind', General.Bind);
  Route.Post('/files', General.Files);
  Route.Get('/blowUp', General.BlowUp);
  Route.Post<TStoreRequest>('/create', General.Create);
  Route.Post<TStoreRequest, TCustomer>('/customers/{customer}/sell', General.Sell).Name('sell');
  Route.Post<TStoreRequest, TCustomer, TAddress>('/two/{customer}/{address}', General.Two);
  Route.Get<TCustomer>('/so/{customer:name}', General.OnlyModel).Name('so');
  Route.Get<TCustomer>('/missing/{customer}', General.OnlyModel).Missing(Vanished);
  Route.Get<TCustomer>('/junk/{customer}', General.OnlyModel).WithTrashed;
  Route.Get<TCustomer, TAddress>('/par/{customer}/{address?}', General.TwoModels);
  Route.Get<TCustomer, TAddress>('/owner/{customer}/{address}', General.TwoModels).ScopeBindings;
  Route.Get('/enable/{owner}', WithModel);
  Route.Bind('owner', FindOwner);
  Route.Get('/resp/{kind}', General.Resp);
  Route.Get('/where/{x?}', General.Where).Name('where');
  Route.Prefix('/a/').Middleware('mark:a').Group(Group1);
  Route.Get('/blocked', General.Ping).Middleware(['mark:outside', 'block', 'mark:inside']);
  Route.Get('/blockerror', General.Ping).Middleware(['mark:outside', 'block:error']);
  Route.Get('/after', General.Injected).Middleware(TAfter);
  Route.Get('/sort', General.Ping).Middleware(['second', 'mark:middle', 'first']);
  Route.Get('/double', General.Ping).Middleware(['mark:x', 'mark:x', 'valueSet']);
  Route.Get('/signed/{id}', General.Param).Name('signed').Middleware('signed:page');
  Route.Get('/cache', General.Ping).Middleware('cache.headers:public;max_age=60;etag');
  Route.Get('/safe', General.Where).Middleware(['request.id', 'security.headers', 'force.json']);
  Route.Get('/max', General.Ping).Middleware('max.body:3');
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

procedure SetupMiddleware(Config: TMiddlewareConfig);
begin
  Config.Alias('mark', TMark);
  Config.Alias('block', TBlock);
  Config.Alias('first', TFirst);
  Config.Alias('second', TSecond);
  Config.Group('valueSet', ['mark:c1', 'mark:c2']);
  Config.Priority([TFirst, TSecond]);
end;

procedure ConfigureErrors(E: TExceptionHandler);
begin
  E.Render(EMine, RenderMine);
  E.Report(EMine, ReportMine);
  E.DontReport([EQuiet]);
end;

{ ---- helpers ---- }

var
  Reply: TResponse;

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
  Reply := App.Handle(Raw);
end;

procedure CheckStatus(const Name, Method, Path: string; Status: Integer; const Body: string; const Delivery: string = ''; const Hdr: string = '');
begin
  Ask(Method, Path, Delivery, Hdr);
  Check(Name, (Reply.Status = Status) and ((Body = '*') or (Reply.Content = Body)), IntToStr(Reply.Status) + ' ' + Copy(Reply.Content, 1, 300));
end;

function Has(const Text: string): Boolean;
begin
  Result := Pos(Text, Reply.Content) > 0;
end;

procedure TestRoutes;
var
  Text: string;
begin
  CheckStatus('root', 'GET', '/', 200, '{"release":true}');
  CheckStatus('controller method', 'GET', '/ping', 200, '{"ok":true}');
  CheckStatus('trailing slash', 'GET', '/ping/', 200, '{"ok":true}');
  CheckStatus('double slash in the middle does not match', 'GET', '/param//5', 404, '*');
  CheckStatus('nil = 204', 'GET', '/empty', 204, '');
  CheckStatus('TResponsable', 'GET', '/echo', 202, '{"responsable":"echo"}');
  CheckStatus('invokable with controller middleware', 'POST', '/invoke', 200, '{"invoke":true}');
  Check('  controller middleware ran', Trail = '>TMarkctrl<200', Trail);
  CheckStatus('WhereNumber', 'GET', '/param/12', 200, '{"id":"12","route":"param"}');
  CheckStatus('same URL, different rule', 'GET', '/param/ab', 200, '{"id":"ab","route":"param.letter"}');
  CheckStatus('fixed segment beats the parameter', 'GET', '/param/fresh', 200, '{"ok":true}');
  CheckStatus('backtracks when the fixed one leads nowhere', 'GET', '/param/fresh/fixed', 200, '{"id":"fresh","route":""}');
  CheckStatus('no rule matches', 'GET', '/param/a1', 404, '*');
  CheckStatus('parameter decoded before the rule', 'GET', '/param/%31%32', 200, '{"id":"12","route":"param"}');
  CheckStatus('optional missing', 'GET', '/opt', 200, '{"id":"","route":"opt"}');
  CheckStatus('optional present', 'GET', '/opt/x%20y', 200, '{"id":"x y","route":"opt"}');
  CheckStatus('valid uuid', 'GET', '/uuid/550e8400-e29b-41d4-a716-446655440000', 200, '*');
  CheckStatus('invalid uuid', 'GET', '/uuid/550e8400', 404, '*');
  CheckStatus('WhereIn', 'GET', '/in/bc', 200, '*');
  CheckStatus('WhereIn, not in the list', 'GET', '/in/b', 404, '*');
  CheckStatus('regex', 'GET', '/re/abc', 200, '*');
  CheckStatus('regex matches the whole value', 'GET', '/re/abcd', 404, '*');
  CheckStatus('regex with alternation and ~', 'GET', '/re/x~y', 200, '*');
  CheckStatus('Pattern global', 'GET', '/cod/ABC12', 200, '*');
  CheckStatus('global Pattern, no match', 'GET', '/cod/AB12', 404, '*');
  CheckStatus('.* accepts slashes', 'GET', '/rest/a/b%2Fc/d?x=1', 200, '{"id":"a/b/c/d","route":"rest"}');
  CheckStatus('route with an accent', 'GET', '/caf%C3%A9/x', 200, '{"ok":true}');
  CheckStatus('invalid utf-8 in the parameter = 400', 'GET', '/opt/%FF', 400, '*');
  CheckStatus('404', 'GET', '/nothing?x=1', 404, '{"message":"There is no route for nothing."}');
  CheckStatus('405', 'POST', '/ping', 405, '*');
  Check('  Allow on the 405', Reply.GetHeader('Allow') = 'GET, HEAD', Reply.GetHeader('Allow'));
  CheckStatus('unknown verb = 405', 'BREW', '/ping', 405, '*');
  Check('  Allow', Reply.GetHeader('Allow') = 'GET, HEAD', Reply.GetHeader('Allow'));
  CheckStatus('unknown verb on a nonexistent route = 404', 'BREW', '/nothing', 404, '*');
  CheckStatus('HEAD answers like GET, without a body', 'HEAD', '/ping', 200, '');
  CheckStatus('automatic OPTIONS', 'OPTIONS', '/input', 200, '');
  Check('  Allow', Reply.GetHeader('Allow') = 'GET, HEAD, POST, PUT, OPTIONS', Reply.GetHeader('Allow'));
  CheckStatus('custom OPTIONS', 'OPTIONS', '/opt', 200, '{"release":true}');
  CheckStatus('redirect', 'GET', '/stale', 302, '');
  Check('  Location', Reply.GetHeader('Location') = 'http://app.test/fresh', Reply.GetHeader('Location'));
  CheckStatus('redirect with a parameter', 'GET', '/old/a%2F..%0d%0aX:1', 302, '');
  Check('  encoded', Reply.GetHeader('Location') = 'http://app.test/fresh/a%2F..%0D%0AX%3A1', Reply.GetHeader('Location'));
  CheckStatus('permanent redirect', 'GET', '/old2', 301, '');
  Check('  external Location', Reply.GetHeader('Location') = 'https://x.com/y');
  CheckStatus('different domain = 404', 'GET', '/who', 404, '*');
end;

procedure TestDomain;
var
  Raw: TRawRequest;
begin
  Raw.Method := 'GET'; Raw.Url := '/who'; Raw.Content := ''; Raw.Ip := '1.1.1.1'; Raw.Https := False; Raw.User := nil;
  Raw.Headers := 'Host: ANNA.example.com:80'#13#10;
  Reply := App.Handle(Raw);
  Check('domain with a parameter', Reply.Content = '{"account":"ANNA"}', Reply.Content);
end;

procedure TestGroups;
begin
  CheckStatus('nested groups', 'GET', '/a/b/inside', 200, '{"ok":true}');
  Check('  middleware order', Trail = '>TMarka>TMarkb>TMarkroute<200<200<200', Trail);
  Check('  name with a prefix', Route.Has('b.inside'));
  CheckStatus('WithoutMiddleware removes every variant', 'GET', '/a/b/outside', 200, '{"ok":true}');
  Check('  did not run', Trail = '', Trail);
  CheckStatus('middleware that blocks', 'GET', '/blocked', 403, '{"message":"blocked"}');
  Check('  the outer one sees the response and the inner one does not run', Trail = '>TMarkoutside<403', Trail);
  CheckStatus('an error in a middleware becomes a response for the outer one', 'GET', '/blockerror', 499, '{"my":"at the barrier"}');
  Check('  saw 499', Trail = '>TMarkoutsidereport<499', Trail);
  CheckStatus('Terminate', 'GET', '/after', 200, '*');
  Check('  runs afterwards, with the same instance and the Scoped of the request', (Trail = '!finish200/3after') and (Reply.GetHeader('X-After') = '1'), Trail);
  CheckStatus('priority', 'GET', '/sort', 200, '*');
  Check('  first before second', Pos('TFirst', Trail) < Pos('TSecond', Trail), Trail);
  CheckStatus('a repeated one runs once; a group expands', 'GET', '/double', 200, '*');
  Check('  trail', Trail = '>TMarkx>TMarkc1>TMarkc2<200<200<200', Trail);
end;

procedure TestInput;
const
  Form = 'Content-Type: application/x-www-form-urlencoded';
  Js = 'Content-Type: application/json; charset=utf-8';
var
  Req: TRequest;
  Text: string;
  I: Integer;
begin
  CheckStatus('query with lists and objects', 'GET', '/input?a[]=1&a[]=2&b[x]=3&b[y][]=4&c=d+e%26&c=f', 200, '{"a":["1","2"],"b":{"x":"3","y":["4"]},"c":"f"}');
  CheckStatus('list of objects', 'GET', '/input?i[0][n]=1&i[0][v]=2&i[1][n]=3', 200, '{"i":[{"n":"1","v":"2"},{"n":"3"}]}');
  CheckStatus('out-of-order indexes become an object', 'GET', '/input?i[0]=a&i[5]=b', 200, '{"i":{"0":"a","5":"b"}}');
  CheckStatus('form', 'POST', '/input', 200, '{"n":"José","v":"a#b"}', 'n=Jos%C3%A9&v=a#b', Form);
  CheckStatus('the query completes the form', 'POST', '/input?q=1&n=other', 200, '{"n":"José","q":"1"}', 'n=Jos%C3%A9', Form);
  CheckStatus('json + query; body wins', 'PUT', '/input?a=9&z=8', 200, '{"a":1,"z":"8"}', '{"a":1}', Js);
  CheckStatus('json array', 'POST', '/input', 200, '[1,2]', '[1,2]', Js);
  CheckStatus('no content-type tries json', 'POST', '/input', 200, '{"a":1}', '{"a":1}');
  CheckStatus('broken json = 400', 'POST', '/input', 400, '{"message":"Invalid JSON."}', '{a', Js);
  CheckStatus('scalar json = 400', 'POST', '/input', 400, '*', '5', Js);
  CheckStatus('invalid utf-8 = 400', 'POST', '/input', 400, '*', '{"a":"'#$FF'"}', Js);
  CheckStatus('invalid utf-8 in the query = 400', 'GET', '/input?a=%C3', 400, '*');
  CheckStatus('trims and turns empty into null', 'POST', '/input', 200, '{"a":"x y","b":null,"password":" s ","l":[null,"z"]}',
    '{"a":"  x y '#$C2#$A0'","b":"  ","password":" s ","l":["","z "]}', Js);
  Text := '/input?a=1';
  for I := 1 to 1100 do Text := Text + '&p' + IntToStr(I) + '=1';
  CheckStatus('too many parameters = 400', 'GET', Text, 400, '*');
  Text := 'a';
  for I := 1 to 40 do Text := Text + '[x]';
  CheckStatus('nested too deep = 400', 'GET', '/input?' + Text + '=1', 400, '*');
  CheckStatus('a malformed name does not break', 'GET', '/input?a[=1&[b]=2&c]=3&=4&a[b=5&&', 200, '*');

  Req := MakeRequest('POST', '/x?p=2', '{"name":"Anna","n":"12","f":1.5,"d":"2026-03-04","dt":"2026-03-04T10:20:30","b":"on","z":null,"e":"","it":[{"n":"a"},{"n":"b"}]}', ['Content-Type', 'application/json', 'X-A', 'b']);
  Check('Input with dots', Req.Input('it.1.n') = 'b');
  Check('Input with *', Req.Input('it.*.n') = '["a","b"]', Req.Input('it.*.n'));
  Check('Input default value', (Req.Input('nothing', 'x') = 'x') and (Req.Input('z', 'y') = 'y'));
  Check('Integer/Float/Money', (Req.Integer('n') = 12) and (Req.Integer('p') = 2) and (Req.Float('f') = 1.5) and (Req.Money('f') = 1.5) and (Req.Integer('nothing', 7) = 7));
  Check('Boolean', Req.Boolean('b') and not Req.Boolean('name') and Req.Boolean('nothing', True));
  Check('Date', (Req.Date('d') = EncodeDate(2026, 3, 4)) and SameDateTime(Req.Date('dt'), EncodeDateTime(2026, 3, 4, 10, 20, 30, 0)) and (Req.Date('nothing') = 0));
  Check('Has/Filled/Missing', Req.Has('z') and not Req.Filled('z') and not Req.Filled('e') and Req.Missing('q') and Req.Has(['name', 'n']) and Req.HasAny(['q', 'n']) and not Req.Has(['q', 'n']) and Req.AnyFilled(['e', 'n']));
  Check('Only/Excluding', (ObjectToJson(Req.Only(['n', 'q', 'it.0.n'])) = '{"n":"12","it":{"0":{"n":"a"}}}') and (Pos('name', ObjectToJson(Req.Excluding(['name']))) = 0), ObjectToJson(Req.Only(['n', 'q', 'it.0.n'])));
  Check('Collect', (Req.Collect('it').Count = 2) and (Req.Collect('nothing').Count = 0));
  Req.Merge(['n', 5, 'fresh', True]);
  Req.MergeIfMissing(['n', 6, 'other', 'o']);
  Check('Merge', (Req.Integer('n') = 5) and Req.Boolean('fresh') and (Req.Input('other') = 'o'));
  Check('Query reads only the query', (Req.Query('p') = '2') and (Req.Query('name', 'no') = 'no') and (Req.QueryInt('p') = 2));
  try
    Req.Integer('name');
    Check('wrong type = 422', False);
  except
    on E: EValidation do Check('wrong type = 422', (E.Status = 422) and (Pos('name', E.ErrorsJson) > 0));
  end;
  Req := MakeRequest('GET', '/', '', ['Accept', 'text/html, application/json']);
  Check('Accepts/WantsJson', Req.Accepts(['application/json']) and not Req.WantsJson and not Req.Accepts(['image/png']));
  Req := MakeRequest('GET', '/', '', ['X-Requested-With', 'XMLHttpRequest', 'Accept', '*/*']);
  Check('ExpectsJson on ajax', Req.ExpectsJson);
end;

procedure TestMultipart;
const
  Value = 'Content-Type: multipart/form-data; boundary="xYz"';
var
  Bin, Column: string;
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
  Column := Part('name="name"', 'Zed') + Part('name="tags[]"', 'a') + Part('name="tags[]"', 'b') + Part('name="empty"', '') +
    Part('name="photo"; filename="C:\\x\\../fo\"to.png"', Bin, 'image/png') +
    Part('name="photos[]"; filename="1.txt"', '1') + Part('name="photos[]"; filename="2.txt"', '') +
    Part('name="u"; filename="a.txt"; filename*=UTF-8''''r%C3%A9sum%C3%A9.txt', 'z') +
    Part('name="nothing"; filename=""', '') + '--xYz--'#13#10;
  CheckStatus('binary multipart', 'POST', '/files', 200,
    '{"files":[{"field":"photo","name":"fo\"to.png","size":' + IntToStr(Length(Bin)) + ',"mime":"image/png"},' +
    '{"field":"photos.0","name":"1.txt","size":1,"mime":""},{"field":"photos.1","name":"2.txt","size":0,"mime":""},' +
    '{"field":"u","name":"résumé.txt","size":1,"mime":""}],"data":{"name":"Zed","tags":["a","b"],"empty":null}}', Column, Value);
  CheckStatus('multipart without an end = 400', 'POST', '/files', 400, '*', Copy(Column, 1, Length(Column) - 12), Value);
  CheckStatus('multipart without a boundary = 400', 'POST', '/files', 400, '*', Column, 'Content-Type: multipart/form-data');
  CheckStatus('empty multipart', 'POST', '/files', 200, '*', '--xYz--', Value);
  CheckStatus('junk multipart = 400', 'POST', '/files', 400, '*', 'hi', Value);
  CheckStatus('part without a name = 400', 'POST', '/files', 400, '*', Part('x="y"', '1') + '--xYz--', Value);
  Column := '';
  for I := 1 to 25 do Column := Column + Part('name="f[]"; filename="a"', 'x');
  CheckStatus('too many files = 400', 'POST', '/files', 400, '*', Column + '--xYz--', Value);
end;

procedure TestValidation;
const
  Js = 'Content-Type: application/json';
begin
  CheckStatus('FormRequest validates', 'POST', '/create', 201, '{"id":1,"name":"Anna"}', '{"name":"Anna"}', Js);
  CheckStatus('PrepareForValidation', 'POST', '/create', 201, '{"id":1,"name":"Beth"}', '{"nickname":"Beth"}', Js);
  CheckStatus('custom message', 'POST', '/create', 422, '{"message":"Enter the name","errors":{"name":["Enter the name"]}}', '{}', Js);
  CheckStatus('After', 'POST', '/create', 422, '*', '{"name":"Anna","start":5,"finish":2}', Js);
  Check('  error on end', Has('"finish":["The end'));
  CheckStatus('Authorize = 403', 'POST', '/create', 403, '*', '{}', Js + #13#10'X-Role: guest');
  CheckStatus('request + model', 'POST', '/customers/5/sell', 200, '{"data":{"name":"Anna"},"customer":{"id":5,"name":"Customer 5"}}', '{"name":"Anna","x":1}', Js);
  CheckStatus('the model comes before validation', 'POST', '/customers/500/sell', 404, '{"message":"Record not found: Customer 500."}', '{}', Js);
  CheckStatus('request + 2 models', 'POST', '/two/5/33', 200, '{"name":"Anna","c":5,"e":33}', '{"name":"Anna"}', Js);
  CheckStatus('Bind', 'POST', '/bind', 200, '{"name":"Anna","age":30,"limit":10.5,"active":true,"since":"2026-01-02T00:00:00.000000Z","address":{"name":"Street","age":0,"limit":0,"active":false,"since":null,"address":null}}',
    '{"name":"Anna","age":"30","limit":10.5,"active":"on","since":"2026-01-02","address":{"name":"Street"},"x":1}', Js);
  CheckStatus('Bind with the wrong type = 422', 'POST', '/bind', 422, '*', '{"address":{"age":"x"}}', Js);
  Check('  tells the path', Has('address.age'), Reply.Content);
  CheckStatus('Bind: number too large = 422', 'POST', '/bind', 422, '*', '{"age":99999999999}', Js);
end;

procedure TestModels;
begin
  CheckStatus('model by field', 'GET', '/so/maria', 200, '{"id":7,"name":"Customer 7"}');
  CheckStatus('missing model', 'GET', '/so/jose', 404, '*');
  CheckStatus('Missing', 'GET', '/missing/500', 302, '');
  CheckStatus('WithTrashed', 'GET', '/junk/100', 200, '{"id":100,"name":"deleted"}');
  CheckStatus('without WithTrashed', 'GET', '/customers/100', 404, '*');
  CheckStatus('second optional model missing', 'GET', '/par/3', 200, '{"c":3,"e":null}');
  CheckStatus('without ScopeBindings the parent is not checked', 'GET', '/par/3/55', 200, '{"c":3,"e":55}');
  CheckStatus('ScopeBindings: correct child', 'GET', '/owner/5/55', 200, '{"c":5,"e":55}');
  CheckStatus('ScopeBindings: child of another = 404', 'GET', '/owner/3/55', 404, '*');
  CheckStatus('Route.Bind', 'GET', '/enable/any', 200, '{"owner":9}');
  CheckStatus('Route.Bind nil = 404', 'GET', '/enable/x', 404, '*');
end;

procedure TestResources;
const
  Js = 'Content-Type: application/json';
begin
  CheckStatus('index', 'GET', '/customers', 200, '{"action":"index"}');
  CheckStatus('store', 'POST', '/customers', 201, '{"action":"store","name":"Anna"}', '{"name":"Anna"}', Js);
  CheckStatus('show', 'GET', '/customers/4', 200, '{"id":4,"name":"Customer 4"}');
  CheckStatus('update put', 'PUT', '/customers/4', 200, '{"id":4,"name":"Rob"}', '{"name":"Rob"}', Js);
  CheckStatus('empty update patch', 'PATCH', '/customers/4', 200, '{"id":4,"name":"Customer 4"}', '{}', Js);
  CheckStatus('destroy', 'DELETE', '/customers/4', 204, '');
  Check('names', Route.Has('customers.list') and not Route.Has('customers.index') and Route.Has('customers.destroy'));
  CheckStatus('Excluding: no index', 'GET', '/partials', 404, '*');
  CheckStatus('a method not overridden does not become a route', 'DELETE', '/partials/3', 405, '*');
  CheckStatus('MiddlewareFor', 'GET', '/partials/3', 200, '*');
  Check('  trail', Trail = '>TMarkres>TMarkshow<200<200', Trail);
  CheckStatus('nested index', 'GET', '/customers/5/addresses', 200, '{"from":5}');
  CheckStatus('nested show', 'GET', '/customers/5/addresses/51', 200, '{"c":5,"e":51}');
  CheckStatus('nested show of another parent', 'GET', '/customers/5/addresses/61', 404, '*');
  CheckStatus('nested update', 'PUT', '/customers/5/addresses/51', 200, '{"n":"Anna","c":5,"e":51}', '{"name":"Anna"}', Js);
  CheckStatus('shallow index', 'GET', '/photos/1/comments', 200, '{"action":"index"}');
  CheckStatus('shallow show', 'GET', '/comments/8', 200, '{"id":8,"name":"Customer 8"}');
  Check('shallow names', Route.Has('photos.comments.index') and Route.Has('comments.show'));
  Check('parameter swapped', Url.Path('comments.show', ['comment', 8]) = '/comments/8');
  CheckStatus('prefix in the resource name', 'GET', '/v1/admin/categories/2', 200, '*');
  Check('  name', Route.Has('v1.categories.show'));
  CheckStatus('singleton show', 'GET', '/profile', 200, '{"profile":true}');
  CheckStatus('singleton update', 'PATCH', '/profile', 200, '{"name":"Anna"}', '{"name":"Anna"}', Js);
  Check('Singular', (Singular('cards') = 'card') and (Singular('items') = 'item') and (Singular('sellers') = 'seller') and
    (Singular('categories') = 'category') and (Singular('status') = 'status') and (Singular('channels') = 'channel') and (Singular('customers') = 'customer'));
end;

procedure TestContainer;
var
  Clock: IClock;
  Error: string;
  Container: TContainer;
begin
  CheckStatus('recursive injection, scoped and singleton', 'GET', '/injected', 200, '*');
  Check('  repo by abstract class and interface', Has('"repo":"mysql/current"') and Has('"n":2') and Has('"same":true'), Reply.Content);
  CheckStatus('scoped starts over on each request', 'GET', '/injected', 200, '*');
  Check('  singleton stays', Has('"n":2'), Reply.Content);
  Clock := App.Make<IClock>;
  Check('Make<interface>', Clock.Hour = 'current');
  Clock := nil;
  Check('Make<class> without registration', App.Make<TCounter> <> nil);
  App.Bind(IClock, TFakeClock);
  CheckStatus('swapping a dependency takes effect right away', 'GET', '/injected', 200, '*');
  Check('  used the fake', Has('mysql/fake'), Reply.Content);
  App.Bind(IClock, TClock);

  Container := TContainer.Create;
  try
    try Container.PlanOf(TCycleA); Error := ''; except on E: EContainer do Error := E.Message; end;
    Check('circular', Error = 'Circular dependency: TCycleA -> TCycleB -> TCycleA', Error);
    Container.Scoped(TCounter);
    Container.Singleton(TStuck);
    try Container.CheckAll; Error := ''; except on E: EContainer do Error := E.Message; end;
    Check('singleton that holds a scoped', Pos('only lives for one request', Error) > 0, Error);
    try Container.PlanOf(TRepositoryMySql); Error := ''; except on E: EContainer do Error := E.Message; end;
    Check('unregistered interface', Pos('was not registered', Error) > 0, Error);
  finally
    Container.Free;
  end;
end;

procedure TestResponse;
begin
  CheckStatus('text', 'GET', '/resp/text', 200, 'hi');
  Check('  type', Reply.ContentType = 'text/plain; charset=utf-8');
  CheckStatus('internal server type does not get through', 'GET', '/resp/kind?t=!STATICFILE', 200, 'x');
  Check('  becomes octet-stream', Reply.ContentType = 'application/octet-stream', Reply.ContentType);
  CheckStatus('headers', 'GET', '/resp/hdr', 200, '*');
  Check('  replaces case-insensitively and appends when asked', Pos('x-a: 2'#13#10'X-B: b'#13#10'X-C: 1'#13#10'X-C: 2'#13#10, Reply.Headers) = 1, Reply.Headers);
  CheckStatus('header injection = 500', 'GET', '/resp/inject?v=a%0d%0aSet-Cookie:x', 500, '*');
  Check('  nothing passed', (Reply.GetHeader('Set-Cookie') = '') and (Reply.GetHeader('X-A') = ''));
  CheckStatus('cookie', 'GET', '/resp/cookie', 200, '*');
  Check('  attributes', (Pos('t=a%20b%3Bc; Expires=', Reply.GetHeader('Set-Cookie')) = 1) and (Pos('Max-Age=3600; Path=/; Secure; HttpOnly; SameSite=Lax', Reply.GetHeader('Set-Cookie')) > 0), Reply.GetHeader('Set-Cookie'));
  CheckStatus('redirect to a route', 'GET', '/resp/redir', 302, '');
  Check('  Location', Reply.GetHeader('Location') = 'http://app.test/param/5', Reply.GetHeader('Location'));
  CheckStatus('download', 'GET', '/resp/low', 200, '');
  Check('  name', Reply.GetHeader('Content-Disposition') = 'attachment; filename="r_sum_ _x_.bin"; filename*=UTF-8''''r%C3%A9sum%C3%A9%20%22x%22.bin', Reply.GetHeader('Content-Disposition'));
  Check('  path', Reply.FilePath <> '');
  CheckStatus('stream', 'GET', '/resp/flow', 200, '');
  Check('  and stream', Reply.IsStream);
  CheckStatus('missing file = 500', 'GET', '/resp/some', 500, '*');
end;

procedure TestErrors;
begin
  CheckStatus('internal error does not leak', 'GET', '/blowUp?kind=x', 500, '{"message":"Internal server error."}');
  Check('  went to the log, without the query', (Pos('Exception: internal secret', LastError) = 1) and (Pos('kind=', LastError) = 0), LastError);
  CheckStatus('custom render', 'GET', '/blowUp?kind=my', 499, '{"my":"my"}');
  Check('  custom report prevented the log', (Trail = 'report') and (LastError = ''), Trail + LastError);
  CheckStatus('DontReport', 'GET', '/blowUp?kind=quiet', 500, '*');
  Check('  no log', LastError = '');
  CheckStatus('Abort', 'GET', '/blowUp?kind=abort', 418, '{"message":"teapot"}');
  CheckStatus('Abort without a message', 'GET', '/blowUp?kind=abort2', 404, '{"message":"Not found."}');
  CheckStatus('AbortIf', 'GET', '/blowUp?kind=if', 402, '*');
  CheckStatus('AbortUnless with true carries on', 'GET', '/blowUp?kind=unless', 204, '');
  CheckStatus('line break in the log', 'GET', '/blowUp?kind=nl', 500, '*');
  Check('  becomes a single line', Pos(#10, LastError) = 0, LastError);
  Exceptions.Debug := True;
  CheckStatus('debug shows it', 'GET', '/blowUp?kind=x', 500, '*');
  Check('  class and message', Has('"message":"internal secret"') and Has('"exception":"Exception"'), Reply.Content);
  {$ifdef CLERMONT_DEBUG}
  Check('  file, line and trace', Has('"file":"') and Has('test_http.pas') and Has('"line":') and Has('"trace":['), Reply.Content);
  {$endif}
  Exceptions.Debug := False;
end;

procedure TestRequest;
begin
  CheckStatus('request data', 'GET', '/where/1?a=b', 200, '*', '', 'Authorization: bearer abc'#13#10'Cookie: b=1; a=x%20y'#13#10'Accept: application/json');
  Check('  all', Reply.Content = '{"path":"where/1","url":"http://app.test:8080/where/1","full":"http://app.test:8080/where/1?a=b","ip":"10.0.0.5","host":"app.test",' +
    '"secure":false,"is":true,"isnot":false,"token":"abc","cookie":"x y","json":true,"accepted":true,"attr":"nothing","ips":1,"routeis":true}', Reply.Content);
  CheckStatus('X-Forwarded without a trusted proxy is ignored', 'GET', '/where', 200, '*', '', 'X-Forwarded-For: 1.2.3.4'#13#10'X-Forwarded-Proto: https');
  Check('  connection ip', Has('"ip":"10.0.0.5"') and Has('"secure":false'));
  SetTrustedProxies(['10.0.0.0/8']);
  Route.Prepare;
  CheckStatus('with a trusted proxy', 'GET', '/where', 200, '*', '', 'X-Forwarded-For: 6.6.6.6, 1.2.3.4'#13#10'X-Forwarded-For: 10.1.1.1'#13#10'X-Forwarded-Proto: https'#13#10'X-Forwarded-Host: store.com');
  Check('  client ip, without believing what the client itself wrote', Has('"ip":"1.2.3.4"') and Has('"secure":true') and Has('"host":"store.com"') and Has('"ips":4'), Reply.Content);
  CheckStatus('forwarded-for with junk', 'GET', '/where', 200, '*', '', 'X-Forwarded-For: <script>, 5.5.5.5:99');
  Check('  ip', Has('"ip":"5.5.5.5"'), Reply.Content);
  SetTrustedProxies([]);
  Route.Prepare;
  CheckStatus('request.id, security.headers, force.json', 'GET', '/safe', 200, '*', '', 'X-Request-Id: abc-1');
  Check('  headers', (Reply.GetHeader('X-Request-Id') = 'abc-1') and (Reply.GetHeader('X-Content-Type-Options') = 'nosniff') and Has('"json":true'), Reply.Headers);
  CheckStatus('forged request.id is replaced', 'GET', '/safe', 200, '*', '', 'X-Request-Id: a b');
  Check('  new', Length(Reply.GetHeader('X-Request-Id')) = 32, Reply.GetHeader('X-Request-Id'));
  CheckStatus('max.body', 'GET', '/max', 413, '*', 'abcd');
end;

procedure TestCors;
const
  Pre = 'Origin: https://store.com'#13#10'Access-Control-Request-Method: PUT'#13#10'Access-Control-Request-Headers: x-token, content-type';
begin
  CheckStatus('open cors', 'GET', '/ping', 200, '*', '', 'Origin: https://a.com');
  Check('  *', Reply.GetHeader('Access-Control-Allow-Origin') = '*', Reply.Headers);
  CheckStatus('cors on the 404 too', 'GET', '/nothing', 404, '*', '', 'Origin: https://a.com');
  Check('  *', Reply.GetHeader('Access-Control-Allow-Origin') = '*', Reply.Headers);
  CheckStatus('preflight', 'OPTIONS', '/customers/1', 204, '', '', Pre);
  Check('  methods and headers', (Reply.GetHeader('Access-Control-Allow-Methods') = 'PUT') and (Reply.GetHeader('Access-Control-Allow-Headers') = 'x-token, content-type'), Reply.Headers);
  Config.Put('cors.allowed_origins', 'https://store.com');
  Config.Put('cors.allowed_origins_patterns', 'https://*.store.com');
  Config.Put('cors.supports_credentials', True);
  Config.Put('cors.exposed_headers', 'X-Total');
  Config.Put('cors.allowed_methods', 'GET,POST');
  Config.Put('cors.max_age', 60);
  ConfigureMiddleware;
  CheckStatus('allowed origin', 'GET', '/ping', 200, '*', '', 'Origin: https://store.com');
  Check('  origin, credentials, exposed and Vary', (Reply.GetHeader('Access-Control-Allow-Origin') = 'https://store.com') and (Reply.GetHeader('Access-Control-Allow-Credentials') = 'true') and
    (Reply.GetHeader('Access-Control-Expose-Headers') = 'X-Total') and (Reply.GetHeader('Vary') = 'Origin'), Reply.Headers);
  CheckStatus('origin by pattern', 'GET', '/ping', 200, '*', '', 'Origin: https://b.store.com');
  Check('  ok', Reply.GetHeader('Access-Control-Allow-Origin') = 'https://b.store.com');
  CheckStatus('forbidden origin', 'GET', '/ping', 200, '*', '', 'Origin: https://store.com.br');
  Check('  no permission', (Reply.GetHeader('Access-Control-Allow-Origin') = '') and (Reply.GetHeader('Vary') = 'Origin'), Reply.Headers);
  CheckStatus('forbidden preflight', 'OPTIONS', '/ping', 204, '', '', 'Origin: https://x.com'#13#10'Access-Control-Request-Method: GET');
  Check('  no methods', Reply.GetHeader('Access-Control-Allow-Methods') = '');
  CheckStatus('allowed preflight', 'OPTIONS', '/ping', 204, '', '', Pre);
  Check('  fixed list', (Reply.GetHeader('Access-Control-Allow-Methods') = 'GET, POST') and (Reply.GetHeader('Access-Control-Max-Age') = '60'), Reply.Headers);
end;

procedure TestUrls;
var
  Text, Query: string;
begin
  Check('Url.Route', Url.Route('param', ['id', 5, 'aba', 'a b', 'x', True]) = 'http://app.test/param/5?aba=a%20b&x=true', Url.Route('param', ['id', 5, 'aba', 'a b', 'x', True]));
  Check('Url.Route with a model', Url.Route('sell', ['customer', TCustomer.ResolveRouteBinding('8', '')]) = 'http://app.test/customers/8/sell');
  Check('Url with a custom field', Url.Path('so', ['customer', 'zé/x']) = '/so/z%C3%A9%2Fx', Url.Path('so', ['customer', 'zé/x']));
  Check('optional', (Url.Path('opt', []) = '/opt') and (Url.Path('opt', ['id', 3]) = '/opt/3'));
  Check('rest', Url.Path('rest', ['id', 'a/b c']) = '/rest/a/b%20c');
  Check('root', Url.Route('root') = 'http://app.test', Url.Route('root'));
  try Url.Route('param'); Check('missing parameter', False); except on E: ERouting do Check('missing parameter', True); end;
  try Url.Route('nothing'); Check('route without a name', False); except on E: ERouting do Check('route without a name', True); end;
  Check('UrlTo', (Url.UrlTo('/x') = 'http://app.test/x') and (Url.UrlTo('https://y') = 'https://y'));

  Text := Url.SignedRoute('signed', ['id', 5, 'a', 'b c']);
  Query := Copy(Text, Length('http://app.test') + 1, MaxInt);
  CheckStatus('signed', 'GET', Query, 200, '*');
  CheckStatus('an ignored parameter can change', 'GET', Query + '&page=3', 200, '*');
  CheckStatus('extra parameter = 403', 'GET', Query + '&z=3', 403, '*');
  CheckStatus('swapped id = 403', 'GET', StringReplace(Query, '/5', '/6', []), 403, '*');
  CheckStatus('repeated signature = 403', 'GET', Query + '&signature=x', 403, '*');
  CheckStatus('no signature = 403', 'GET', '/signed/5', 403, '*');
  Query := Copy(Url.TemporarySignedRoute('signed', Now + 1 / 24, ['id', 5]), Length('http://app.test') + 1, MaxInt);
  CheckStatus('valid temporary URL', 'GET', Query, 200, '*');
  CheckStatus('tampered expires = 403', 'GET', StringReplace(Query, 'expires=', 'expires=9', []), 403, '*');
  Query := Copy(Url.TemporarySignedRoute('signed', Now - 1 / 24, ['id', 5]), Length('http://app.test') + 1, MaxInt);
  CheckStatus('expired temporary URL = 403', 'GET', Query, 403, '*');
  Query := Copy(Url.SignedRoute('signed', ['id', 5]), Length('http://app.test') + 1, MaxInt);
  Url.Configure('http://app.test', ['0123456789abcdef0123456789abcdeZ', '0123456789abcdef0123456789abcdef']);
  CheckStatus('the old key is still valid', 'GET', Query, 200, '*');
end;

procedure TestCache;
var
  Tag: string;
begin
  CheckStatus('cache.headers', 'GET', '/cache', 200, '{"ok":true}');
  Tag := Reply.GetHeader('ETag');
  Check('  Cache-Control and ETag', (Reply.GetHeader('Cache-Control') = 'public, max-age=60') and (Length(Tag) = 34), Reply.Headers);
  CheckStatus('If-None-Match = 304', 'GET', '/cache', 304, '', '', 'If-None-Match: "x", W/' + Tag);
  CheckStatus('stale If-None-Match', 'GET', '/cache', 200, '*', '', 'If-None-Match: "x"');
end;

procedure TestMaintenance;
var
  Lines: TStringList;
begin
  ForceDirectories(StoragePath('framework'));
  Lines := TStringList.Create;
  Scope.Own(Lines);
  Lines.Text := '{"retry":60,"secret":"abc","except":["ping"]}';
  Lines.SaveToFile(MaintenanceFile);
  RefreshMaintenance;
  CheckStatus('maintenance = 503', 'GET', '/customers', 503, '*');
  Check('  Retry-After', Reply.GetHeader('Retry-After') = '60');
  CheckStatus('exception', 'GET', '/ping', 200, '*');
  CheckStatus('secret', 'GET', '/customers', 200, '*', '', 'X-Maintenance-Secret: abc');
  CheckStatus('wrong secret', 'GET', '/customers', 503, '*', '', 'X-Maintenance-Secret: abd');
  Lines.Text := 'junk';
  Lines.SaveToFile(MaintenanceFile);
  RefreshMaintenance;
  CheckStatus('a corrupted file keeps the app closed', 'GET', '/customers', 503, '*');
  DeleteFile(MaintenanceFile);
  RefreshMaintenance;
  CheckStatus('back again', 'GET', '/customers', 200, '*');
end;

procedure TestAssembly;

  { registers a bad route, checks the message and removes the route }
  procedure Failure(const Name: string; ARoute: TRoute; const Snippet: string);
  var
    Msg: string;
  begin
    Msg := '';
    try
      Route.Prepare;
    except
      on E: Exception do Msg := E.Message;
    end;
    Check('setup: ' + Name, Pos(Snippet, Msg) > 0, Msg);
    Route.Forget(ARoute);
  end;

var
  General: TGeneral;
begin
  General := Route.Controller<TGeneral>;
  Failure('duplicate route', Route.Get('/ping', Release), 'Duplicate route: GET, HEAD /ping');
  Failure('duplicate name', Route.Get('/ping2', Release).Name('param'), 'Two routes named param');
  Failure('unknown middleware', Route.Get('/x', Release).Middleware('nothing'), 'Middleware not registered: nothing');
  Failure('duplicate parameter', Route.Get('/x/{a}/{a}', Release), 'Duplicate parameter');
  Failure('parameter in the middle of the segment', Route.Get('/x/{a}.pdf', Release), 'whole segment');
  Failure('optional in the middle', Route.Get('/x/{a?}/b', Release), 'optional');
  Failure('too many models', Route.Get<TCustomer>('/x', General.OnlyModel), 'has 0 parameter');
  Failure('ambiguous model', Route.Get<TCustomer>('/x/{a}/{b}', General.OnlyModel), 'cannot tell which');
  Failure('.* in the middle', Route.Get('/x/{a}/b', Release).Where('a', '.*'), 'last parameter');
  Route.Prepare;
  Route.Fallback(Leftover);
  Route.Prepare;
  CheckStatus('fallback', 'GET', '/nothing/x', 404, '{"leftover":"nothing/x"}');
  CheckStatus('fallback does not hide a 405', 'DELETE', '/ping', 405, '*');
  CheckStatus('fallback does not get in the way of the others', 'GET', '/ping', 200, '{"ok":true}');
end;

procedure Providers;
begin
  App.Bind(IClock, TClock);
  App.Bind(TRepository, TRepositoryMySql);
  App.Scoped(TCounter);
  App.Singleton(TSingleConfig);
end;

procedure Run(AProcedure: TProcedure);
begin
  BeginScope;
  AProcedure;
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
  CheckStatus('health', 'GET', '/up', 200, '{"status":"up"}');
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
