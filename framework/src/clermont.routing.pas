{ Routes, groups, controllers, model binding, URLs and the path from request to response. }
unit Clermont.Routing;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, DateUtils, Contnrs, mormot.core.base, mormot.core.buffers, mormot.crypt.core,
  Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Container, Clermont.Regex, Clermont.Lang, Clermont.Http, Clermont.Exceptions;

type
  ERouting = class(Exception);

  { A new object per request. Published class or interface properties are injected }
  TController = class(TInjectable)
  private
    FRequest: TRequest;
  public
    { single-action controller: Route.Post('/pay', TPayController) }
    function Invoke(R: TRequest): TObject; virtual;
    { middleware for all actions: Result := ['auth:tokens'] }
    class function Middleware: TStringArray; virtual;
    property Request: TRequest read FRequest;
  end;
  TControllerClass = class of TController;

  TAction = function(Request: TRequest): TObject of object;
  TPlainAction = function(Request: TRequest): TObject;
  generic TAction1<A> = function(X: A): TObject of object;
  generic TAction2<A, B> = function(X: A; Y: B): TObject of object;
  generic TAction3<A, B, C> = function(X: A; Y: B; Z: C): TObject of object;
  TRouteGroupProc = procedure;
  { response when the model in the URL does not exist }
  TMissingFunc = function(Request: TRequest): TObject;
  { nil = 404 }
  TBindFunc = function(const Value: string): TBindable;

  { ---- resource controllers ---- }
  TResourceAction = record
    Name: string;
    Code: CodePointer;
    Args: array of TClass;
    Overridden: Boolean;
  end;
  TResourceActions = array of TResourceAction;

  TResourceController = class(TController)
  protected
    procedure AddAction(var List: TResourceActions; const Name: string; const Mine: TMethod; Base: CodePointer; const Args: array of TClass);
  public
    { how many models the URL has before its own (0 or 1) }
    class function ParentCount: Integer; virtual;
    class function IsSingleton: Boolean; virtual;
    { framework use: which methods were overridden }
    procedure Describe(var List: TResourceActions); virtual; abstract;
  end;
  TResourceControllerClass = class of TResourceController;

  { Only overridden methods become routes }
  generic TApiController<TModel, TStore, TUpdate: TObject> = class(TResourceController)
  public
    function Index(R: TRequest): TObject; virtual;
    function Store(R: TStore): TObject; virtual;
    function Show(M: TModel): TObject; virtual;
    function Update(R: TUpdate; M: TModel): TObject; virtual;
    { deletes; the route is named x.destroy }
    function Delete(M: TModel): TObject; virtual;
    procedure Describe(var List: TResourceActions); override;
  end;

  { Resource inside another: Route.ApiResource('customers.addresses', ...) }
  generic TNestedApiController<TParent, TModel, TStore, TUpdate: TObject> = class(TResourceController)
  public
    function Index(R: TRequest; P: TParent): TObject; virtual;
    function Store(R: TStore; P: TParent): TObject; virtual;
    function Show(P: TParent; M: TModel): TObject; virtual;
    function Update(R: TUpdate; P: TParent; M: TModel): TObject; virtual;
    function Delete(P: TParent; M: TModel): TObject; virtual;
    procedure Describe(var List: TResourceActions); override;
    class function ParentCount: Integer; override;
  end;

  { Single resource, with no id in the URL (profile, settings): Route.ApiSingleton('profile', ...) }
  generic TApiSingletonController<TStore, TUpdate: TObject> = class(TResourceController)
  public
    function Show(R: TRequest): TObject; virtual;
    function Store(R: TStore): TObject; virtual;
    function Update(R: TUpdate): TObject; virtual;
    function Delete(R: TRequest): TObject; virtual;
    procedure Describe(var List: TResourceActions); override;
    class function IsSingleton: Boolean; override;
  end;

  { ---- route ---- }
  TWhereKind = (wkRegex, wkNumber, wkAlpha, wkAlphaNumeric, wkUuid, wkUlid, wkIn, wkAny);

  TWhere = class
  private
    FParam, FPattern: string;
    FKind: TWhereKind;
    FList: TStringArray;
    FRegex: TRegex;
    function TestText(P: PChar; Len: Integer): Boolean;
  public
    constructor Create(const Param: string; Kind: TWhereKind; const Pattern: string; const List: array of string);
    destructor Destroy; override;
    function Test(const S: TSlice): Boolean;
  end;

  TActionKind = (akMethod, akPlain, akInvoke, akRedirect, akNotFound, akNotAllowed, akOptions);
  TRouteAction = record
    Kind: TActionKind;
    Cls: TControllerClass;   { nil = the method belongs to a plain object, in Data }
    Data, Code: Pointer;
    Args: array[0..2] of TClass;
    Count: Integer;
    Name: string;
  end;

  TMiddlewareStep = record
    Cls: TMiddlewareClass;
    Before: TBeforeMiddlewareClass;
    Args: TStringArray;
    Plan: PInjectPlan;
    Terminates: Boolean;
  end;
  TMiddlewareSteps = array of TMiddlewareStep;

  TBindRule = record
    Param: Integer;
    Cls: TBindableClass;
    Func: TBindFunc;
    Field: string;
    Parent: Integer; { with ScopeBindings: parameter of the parent model, or -1 }
  end;

  TGroupAttributes = record
    Prefix, NamePrefix, Domain: string;
    Middleware, Without: TStringArray;
    Wheres: array of record Param, Pattern: string; end;
    Scoped: Boolean;
  end;

  TSegment = record
    Text, Field: string;
    IsParam, Optional, IsRest: Boolean;
  end;

  TRoute = class(TRouteInfo)
  private
    FVerbs: TVerbs;
    FAction: TRouteAction;
    FNamePrefix, FDomain, FTarget: string;
    FMiddleware, FWithout: TStringArray;
    FWheres: array of TWhere;
    FMissing: TMissingFunc;
    FTrashed, FScoped, FRemoved, FFallback: Boolean;
    FTargetStatus: Integer;
    { index of the first model in the URL, when the caller already knows it (resources); -1 = by name }
    FFirstModel: Integer;
    { compiled in Prepare }
    FSegments: array of TSegment;
    FHostParts: TStringArray;
    FPathParams: Integer;
    FChecks: array of TWhere;
    FBinds: array of TBindRule;
    FArgParam: array[0..2] of Integer; { -1 = the request }
    FRequestClass: TRequestClass;
    FSteps: TMiddlewareSteps;
    FPlan: PInjectPlan;
    procedure AddWhere(W: TWhere);
    procedure ParsePath;
    function MatchHost(const Host: TSlice; var Values: TSlices): Boolean;
    function ParamIndex(const Name: string): Integer;
    procedure CompileArgs;
    procedure ResolveBindings(Request: TRequest);
    function Execute(Request: TRequest): TObject;
    function ExecuteSpecial(Request: TRequest): TObject;
  public
    constructor Create;
    destructor Destroy; override;
    { name for generating URLs. Inside a group with Name, the prefix is added }
    function Name(const S: string): TRoute;
    { 'auth', 'throttle:60,1', group name }
    function Middleware(const S: string): TRoute; overload;
    function Middleware(const List: array of string): TRoute; overload;
    function Middleware(C: TMiddlewareClass): TRoute; overload;
    function Middleware(C: TMiddlewareClass; const Args: array of string): TRoute; overload;
    function WithoutMiddleware(const List: array of string): TRoute; overload;
    function WithoutMiddleware(C: TMiddlewareClass): TRoute; overload;
    { authorization (Clermont.Gate): Can('update', 'order') uses the model in the URL; Can('create', TOrder), the class }
    function Can(const Ability: string; const Param: string = ''): TRoute; overload;
    function Can(const Ability: string; Model: TClass): TRoute; overload;
    { regular expression the whole parameter must match; otherwise, 404 }
    function Where(const Param, Pattern: string): TRoute;
    function WhereNumber(const Param: string): TRoute;
    function WhereAlpha(const Param: string): TRoute;
    function WhereAlphaNumeric(const Param: string): TRoute;
    function WhereUuid(const Param: string): TRoute;
    function WhereUlid(const Param: string): TRoute;
    function WhereIn(const Param: string; const Values: array of string): TRoute;
    function Domain(const S: string): TRoute;
    { when the model does not exist, instead of the 404 }
    function Missing(Func: TMissingFunc): TRoute;
    { also finds soft-deleted records }
    function WithTrashed: TRoute;
    { the second model must belong to the first }
    function ScopeBindings: TRoute;
    function WithoutScopedBindings: TRoute;
    { ---- lookup ---- }
    property Verbs: TVerbs read FVerbs;
    { removed by Only/Excluding }
    property Removed: Boolean read FRemoved;
    property Middlewares: TStringArray read FMiddleware;
    property DomainPattern: string read FDomain;
    function ActionName: string;
    { classes already resolved, in execution order }
    function StepNames: TStringArray;
    { used by the generic versions of Match }
    function SetVerbs(const Methods: array of string): TRoute;
    { finds the models in the URL. Returns the Missing response, if applicable; otherwise nil }
    function SubstituteBindings(Request: TRequest): TResponse;
  end;

  TRouteRegistrar = class;
  TResourceRoutes = class;

  { Registration methods, shared by Route and Route.Prefix(...)... }
  TRouteMethods = class
  public
    function Register(Verbs: TVerbs; const Path: string; const Action: TRouteAction): TRoute; virtual; abstract;
    { used by the generic versions }
    function Typed(Verbs: TVerbs; const Path: string; const M: TMethod; const Args: array of TClass): TRoute;

    function Get(const Path: string; Action: TAction): TRoute; overload;
    function Get(const Path: string; Action: TPlainAction): TRoute; overload;
    function Get(const Path: string; Action: TControllerClass): TRoute; overload;
    generic function Get<A: TObject>(const Path: string; Action: specialize TAction1<A>): TRoute; overload;
    generic function Get<A, B: TObject>(const Path: string; Action: specialize TAction2<A, B>): TRoute; overload;
    generic function Get<A, B, C: TObject>(const Path: string; Action: specialize TAction3<A, B, C>): TRoute; overload;

    function Post(const Path: string; Action: TAction): TRoute; overload;
    function Post(const Path: string; Action: TPlainAction): TRoute; overload;
    function Post(const Path: string; Action: TControllerClass): TRoute; overload;
    generic function Post<A: TObject>(const Path: string; Action: specialize TAction1<A>): TRoute; overload;
    generic function Post<A, B: TObject>(const Path: string; Action: specialize TAction2<A, B>): TRoute; overload;
    generic function Post<A, B, C: TObject>(const Path: string; Action: specialize TAction3<A, B, C>): TRoute; overload;

    function Put(const Path: string; Action: TAction): TRoute; overload;
    function Put(const Path: string; Action: TPlainAction): TRoute; overload;
    function Put(const Path: string; Action: TControllerClass): TRoute; overload;
    generic function Put<A: TObject>(const Path: string; Action: specialize TAction1<A>): TRoute; overload;
    generic function Put<A, B: TObject>(const Path: string; Action: specialize TAction2<A, B>): TRoute; overload;
    generic function Put<A, B, C: TObject>(const Path: string; Action: specialize TAction3<A, B, C>): TRoute; overload;

    function Patch(const Path: string; Action: TAction): TRoute; overload;
    function Patch(const Path: string; Action: TPlainAction): TRoute; overload;
    function Patch(const Path: string; Action: TControllerClass): TRoute; overload;
    generic function Patch<A: TObject>(const Path: string; Action: specialize TAction1<A>): TRoute; overload;
    generic function Patch<A, B: TObject>(const Path: string; Action: specialize TAction2<A, B>): TRoute; overload;
    generic function Patch<A, B, C: TObject>(const Path: string; Action: specialize TAction3<A, B, C>): TRoute; overload;

    function Delete(const Path: string; Action: TAction): TRoute; overload;
    function Delete(const Path: string; Action: TPlainAction): TRoute; overload;
    function Delete(const Path: string; Action: TControllerClass): TRoute; overload;
    generic function Delete<A: TObject>(const Path: string; Action: specialize TAction1<A>): TRoute; overload;
    generic function Delete<A, B: TObject>(const Path: string; Action: specialize TAction2<A, B>): TRoute; overload;
    generic function Delete<A, B, C: TObject>(const Path: string; Action: specialize TAction3<A, B, C>): TRoute; overload;

    function Options(const Path: string; Action: TAction): TRoute; overload;
    function Options(const Path: string; Action: TPlainAction): TRoute; overload;
    { all verbs }
    function Any(const Path: string; Action: TAction): TRoute; overload;
    function Any(const Path: string; Action: TPlainAction): TRoute; overload;
    { Route.Match(['GET', 'POST'], '/x', ...) }
    function Match(const Methods: array of string; const Path: string; Action: TAction): TRoute; overload;
    function Match(const Methods: array of string; const Path: string; Action: TPlainAction): TRoute; overload;
    generic function Match<A: TObject>(const Methods: array of string; const Path: string; Action: specialize TAction1<A>): TRoute; overload;
    generic function Match<A, B: TObject>(const Methods: array of string; const Path: string; Action: specialize TAction2<A, B>): TRoute; overload;

    { any path no other route handles }
    function Fallback(Action: TAction): TRoute; overload;
    function Fallback(Action: TPlainAction): TRoute; overload;
    { Target can use the parameters: '/new/{id}' }
    function Redirect(const Path, Target: string; Status: Integer = 302): TRoute;
    function PermanentRedirect(const Path, Target: string): TRoute;

    function ApiResource(const Resource: string; C: TResourceControllerClass): TResourceRoutes; virtual; abstract;
    function ApiSingleton(const Resource: string; C: TResourceControllerClass): TResourceRoutes; virtual; abstract;
  end;

  { Result of Route.Prefix(...), Route.Middleware(...) etc. }
  TRouteRegistrar = class(TRouteMethods)
  private
    FAttr: TGroupAttributes;
  public
    function Register(Verbs: TVerbs; const Path: string; const Action: TRouteAction): TRoute; override;
    function Prefix(const S: string): TRouteRegistrar;
    { name prefix: 'admin.' }
    function Name(const S: string): TRouteRegistrar;
    function Middleware(const S: string): TRouteRegistrar; overload;
    function Middleware(const List: array of string): TRouteRegistrar; overload;
    function Middleware(C: TMiddlewareClass): TRouteRegistrar; overload;
    function WithoutMiddleware(const List: array of string): TRouteRegistrar;
    { 'api.example.com' or '{account}.example.com' }
    function Domain(const S: string): TRouteRegistrar;
    function Where(const Param, Pattern: string): TRouteRegistrar;
    function ScopeBindings: TRouteRegistrar;
    { Proc registers the group's routes }
    procedure Group(Proc: TRouteGroupProc);
    function ApiResource(const Resource: string; C: TResourceControllerClass): TResourceRoutes; override;
    function ApiSingleton(const Resource: string; C: TResourceControllerClass): TResourceRoutes; override;
  end;

  { Result of Route.ApiResource }
  TResourceRoutes = class
  private
    FResource: string;
    FAttr: TGroupAttributes;
    FSingleton, FShallow: Boolean;
    FController: TResourceControllerClass;
    FItems: array of record Action: string; Route: TRoute; Name: string; end;
    FParams: array of record Resource, Param: string; end;
    FFields: array of record Param, Field: string; end;
    function ParamOf(const Part: string): string;
    procedure Rebuild;
    function Each(const Actions: array of string): TFPList;
  public
    { 'index', 'store', 'show', 'update', 'destroy' }
    function Only(const Actions: array of string): TResourceRoutes;
    { all actions except these }
    function Excluding(const Actions: array of string): TResourceRoutes;
    { action, route name pairs }
    function Names(const Pairs: array of string): TResourceRoutes; overload;
    { changes the base: Names('photos') -> photos.index, photos.show... }
    function Names(const BaseName: string): TResourceRoutes; overload;
    { resource, parameter pairs: ['customers', 'account'] }
    function Parameters(const Pairs: array of string): TResourceRoutes;
    { show/update/destroy without the parent id in the URL }
    function Shallow: TResourceRoutes;
    { the child must belong to the parent. Pairs of parameter, lookup field: ['comment', 'slug'] }
    function Scoped(const Fields: array of string): TResourceRoutes;
    function Middleware(const List: array of string): TResourceRoutes; overload;
    function Middleware(const S: string): TResourceRoutes; overload;
    function MiddlewareFor(const Actions, List: array of string): TResourceRoutes;
    function WithoutMiddleware(const List: array of string): TResourceRoutes;
    function WithoutMiddlewareFor(const Actions, List: array of string): TResourceRoutes;
    { Checks Model's policy on each action. Call after Parameters }
    function AuthorizeResource(Model: TClass; const Param: string = ''): TResourceRoutes;
    function Where(const Param, Pattern: string): TResourceRoutes;
    function WhereNumber(const Param: string): TResourceRoutes;
    function WhereUuid(const Param: string): TResourceRoutes;
    function Missing(Func: TMissingFunc): TResourceRoutes;
    function WithTrashed(const Actions: array of string): TResourceRoutes;
  end;

  { ---- middleware configuration (App.WithMiddleware) ---- }
  TMiddlewareConfig = class
  private
    FAliases: array of record Name: string; Cls: TMiddlewareClass; end;
    FGroups: array of record Name: string; Items: TStringArray; end;
    FGlobal: TStringArray;
    FPriority: array of TMiddlewareClass;
    FModels: array of TClass;
    function GroupIndex(const GroupName: string; MayCreate: Boolean): Integer;
    procedure Expand(const Spec: string; var List: TMiddlewareSteps; Depth: Integer);
    procedure Exclude(const Spec: string; var List: TMiddlewareSteps);
    procedure Sort(var List: TMiddlewareSteps);
  public
    { short name to use in routes: Alias('auth', TAuthenticate) }
    procedure Alias(const Name: string; C: TMiddlewareClass);
    function Find(const Name: string): TMiddlewareClass;
    { text that represents the class in the lists }
    class function Spec(C: TMiddlewareClass; const Args: array of string): string;
    { ---- global: run on every request, even those that return 404 ---- }
    procedure Append(C: TMiddlewareClass); overload;
    procedure Append(const S: string); overload;
    procedure Prepend(C: TMiddlewareClass);
    procedure Remove(C: TMiddlewareClass);
    procedure Replace(Old, New: TMiddlewareClass);
    { ---- groups ---- }
    procedure Group(const GroupName: string; const Items: array of string);
    procedure AppendToGroup(const GroupName: string; const Items: array of string);
    procedure PrependToGroup(const GroupName: string; const Items: array of string);
    procedure RemoveFromGroup(const GroupName: string; const Items: array of string);
    { adds to the api group }
    procedure Api(const Items: array of string);
    { ---- fixed order, whatever the order in the route ---- }
    procedure Priority(const List: array of TMiddlewareClass);
    procedure AppendToPriorityList(C: TMiddlewareClass);
    { goes right before Before; if that is not in the list, at the end }
    procedure PrependToPriorityList(Before, C: TMiddlewareClass);
    { limits the api group: ThrottleApi uses the 'api' limiter; ThrottleApi('60,1') also works }
    procedure ThrottleApi(const Limiter: string = 'api');
    { IPs or ranges of the proxies, or '*' }
    procedure TrustProxies(const At: array of string);
    { fields that must not be trimmed, besides passwords }
    procedure TrimStringsExcept(const Fields: array of string);
    function IsGroup(const Name: string): Boolean;
    { class used in .Can('create', TX): the middleware list only stores the name }
    procedure RememberModel(C: TClass);
    function ModelByName(const AClassName: string): TClass;
    property Globals: TStringArray read FGlobal;
  end;

  { One part of the URL }
  TNode = class
  private
    FPart: string;
    FKids: array of TNode;
    FParam: TNode;
    FRoutes, FRest: array of TRoute;
    { fixed-text child, with the segment written in %XX }
    function FindEncoded(P: PChar; Len: Integer): TNode;
  public
    destructor Destroy; override;
  end;

  TRouteMatch = record
    Route: TRoute;
    Count: Integer;
    Allowed: TVerbs;
    { header text and connection IP, for routes with a domain }
    Headers, Ip: Pointer;
    Values: TSlices;
  end;

  { A handled request. Close it with Route.Finish }
  TDispatched = record
    Request: TRequest;
    Response: TResponse;
    Pipeline: TPipeline;
    Previous: TRequest;
    Active: Boolean;
  end;

  TRouter = class(TRouteMethods)
  private
    FRoutes: array of TRoute;
    FRoot: TNode;
    FNames: TFPHashList;
    FGroup: TGroupAttributes;
    FKeep: TFPObjectList;    { registrars and resources: they live until the end, for chaining }
    FPrototypes: TFPList;
    FPatterns: array of record Param, Pattern: string; end;
    FBinders: array of record Param: string; Cls: TBindableClass; Func: TBindFunc; end;
    FNotFound, FNotAllowed, FOptions: TRoute;
    function Search(Node: TNode; P: PChar; Depth: Integer; V: TVerb; var M: TRouteMatch): Boolean;
    function TryRoute(R: TRoute; Depth: Integer; V: TVerb; var M: TRouteMatch): Boolean;
    procedure Insert(R: TRoute);
    procedure CompileSteps(R: TRoute);
    function NewRegistrar: TRouteRegistrar;
    function Prototype(C: TControllerClass): TController;
    procedure GroupWith(const Attr: TGroupAttributes; Proc: TRouteGroupProc);
  public
    constructor Create;
    destructor Destroy; override;
    function Register(Verbs: TVerbs; const Path: string; const Action: TRouteAction): TRoute; override;
    function Prefix(const S: string): TRouteRegistrar;
    function Name(const S: string): TRouteRegistrar;
    function Middleware(const S: string): TRouteRegistrar; overload;
    function Middleware(const List: array of string): TRouteRegistrar; overload;
    function Middleware(C: TMiddlewareClass): TRouteRegistrar; overload;
    function WithoutMiddleware(const List: array of string): TRouteRegistrar;
    function Domain(const S: string): TRouteRegistrar;
    function ScopeBindings: TRouteRegistrar;
    procedure Group(Proc: TRouteGroupProc);
    { Object used only to point to the methods: C := Route.Controller<TStatusController>;
      Route.Get('/status', C.Index). The constructor does not run; each request creates a new one }
    generic function Controller<T: TController>: T;
    function MakePrototype(C: TControllerClass): TController;
    function ApiResource(const Resource: string; C: TResourceControllerClass): TResourceRoutes; override;
    function ApiSingleton(const Resource: string; C: TResourceControllerClass): TResourceRoutes; override;
    { rule for every parameter with this name }
    procedure Pattern(const Param, Regex: string);
    { binds the parameter to the model in any route; read it with Request.Model<TUser>('user') }
    procedure Model(const Param: string; C: TBindableClass);
    procedure Bind(const Param: string; Func: TBindFunc);
    function Has(const RouteName: string): Boolean;
    function FindByName(const RouteName: string): TRoute;

    { at boot: builds the tree, resolves middleware and reports errors. Can be repeated }
    procedure Prepare;
    { Runs it. Requires an open scope; the response lives in it }
    procedure Dispatch(const Raw: TRawRequest; out D: TDispatched); overload;
    { used by the server: no copies }
    procedure Dispatch(const AMethod, AUrl, AHeaders, AContent, AIp: RawUtf8; Https: Boolean; User: TAuthenticatable; out D: TDispatched); overload;
    { runs the Terminate methods, if any }
    procedure Finish(var D: TDispatched);
    class function NeedsTerminate(const D: TDispatched): Boolean;
    function Count: Integer;
    function RouteAt(I: Integer): TRoute;
    { removes a registered route (tests). Call Prepare afterwards }
    procedure Forget(R: TRoute);
  end;

  { ---- URLs ---- }
  TUrlGenerator = class
  private
    FRoot: string;
    FKeys: array of RawByteString;
    function Build(const RouteName: string; const Pairs: array of TJsonValue): string;
    function Sign(const S: string; const Key: RawByteString): string;
    function Signed(const Url: string): string;
  public
    { config app.url and app.key; called at boot }
    procedure Configure(const Root: string; const Keys: array of string);
    { full address of a path }
    function UrlTo(const Path: string): string;
    { Url.Route('customers.show', ['customer', 5, 'tab', 'x']): extras become the query string }
    function Route(const RouteName: string): string; overload;
    function Route(const RouteName: string; const Pairs: array of TJsonValue): string; overload;
    { only the path, without http://host }
    function Path(const RouteName: string; const Pairs: array of TJsonValue): string;
    { signed: nobody can change the URL without the APP_KEY }
    function SignedRoute(const RouteName: string; const Pairs: array of TJsonValue): string;
    { ExpiresAt in local time: Now + 30 * OneMinute }
    function TemporarySignedRoute(const RouteName: string; ExpiresAt: TDateTime; const Pairs: array of TJsonValue): string;
    { Ignore: parameters the client may change without invalidating it }
    function HasValidSignature(Request: TRequest; const Ignore: array of string): Boolean;
    property Root: string read FRoot;
  end;

var
  { tests (WithoutMiddleware): True = skips the middleware }
  SkipMiddleware: function(C: TMiddlewareClass): Boolean = nil;

function Route: TRouter;
function Url: TUrlGenerator;
function Middlewares: TMiddlewareConfig;

{ applies the conversion rule for the controller's return value }
function ToResponse(Value: TObject; Request: TRequest): TResponse;
{ 'customers' -> 'customer'; simple suffix rules }
function Singular(const S: string): string;

implementation

type
  { runs the steps of the route; one per request }
  TRoutePipeline = class(TPipeline)
  private
    FRoute: TRoute;
    FDone: array of TMiddleware;
    function Advance(Request: TRequest; From: Integer): TResponse;
  public
    function Run(Request: TRequest; From: Integer): TResponse; override;
    procedure TerminateAll(Request: TRequest; Response: TResponse);
  end;

var
  Router: TRouter;
  Urls: TUrlGenerator;
  Config: TMiddlewareConfig;

function Route: TRouter;
begin
  Result := Router;
end;

function Url: TUrlGenerator;
begin
  Result := Urls;
end;

function Middlewares: TMiddlewareConfig;
begin
  Result := Config;
end;

{ ---------- helpers ---------- }

procedure Push(var A: TStringArray; const S: string);
begin
  SetLength(A, Length(A) + 1);
  A[High(A)] := S;
end;

procedure PushAll(var A: TStringArray; const List: array of string);
var
  I: Integer;
begin
  for I := 0 to High(List) do Push(A, List[I]);
end;

function InList(const S: string; const List: array of string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(List) do
    if CompareText(List[I], S) = 0 then Exit(True);
  Result := False;
end;

{ no leading, trailing or repeated slashes }
function CleanPath(const S: string): string;
var
  C: Char;
begin
  Result := '';
  for C in S do
    if (C <> '/') or ((Result <> '') and (Result[Length(Result)] <> '/')) then Result := Result + C;
  if (Result <> '') and (Result[Length(Result)] = '/') then SetLength(Result, Length(Result) - 1);
end;

function JoinPath(const A, B: string): string;
begin
  Result := CleanPath(A + '/' + B);
end;

function SplitBy(const S: string; Sep: Char): TStringArray;
var
  I, Start: Integer;
begin
  Result := nil;
  Start := 1;
  for I := 1 to Length(S) + 1 do
    if (I > Length(S)) or (S[I] = Sep) then
    begin
      Push(Result, Copy(S, Start, I - Start));
      Start := I + 1;
    end;
end;

{ address of a class's virtual method, without creating an object: all it takes is something whose
  first field points to the VMT }
function TerminateOf(C: TMiddlewareClass): CodePointer;
type
  TTerminate = procedure(Request: TRequest; Response: TResponse) of object;
var
  Fake: Pointer;
  M: TTerminate;
begin
  Fake := Pointer(C);
  M := @TMiddleware(@Fake).Terminate;
  Result := TMethod(M).Code;
end;

function Singular(const S: string): string;

  function Ends(const Suffix: string): Boolean;
  begin
    Result := (Length(S) > Length(Suffix) + 1) and (Copy(S, Length(S) - Length(Suffix) + 1, MaxInt) = Suffix);
  end;

  function Cut(N: Integer; const Add: string): string;
  begin
    Result := Copy(S, 1, Length(S) - N) + Add;
  end;

begin
  if Ends('ies') then Result := Cut(3, 'y')                        { categories }
  else if Ends('sses') or Ends('shes') or Ends('ches') or Ends('xes') then Result := Cut(2, '')
  else if Ends('ss') or Ends('us') or Ends('is') then Result := S  { address, status, analysis }
  else if Ends('s') then Result := Cut(1, '')
  else Result := S;
end;

function VerbsOf(const Methods: array of string): TVerbs;
var
  I: Integer;
  V: TVerb;
begin
  Result := [];
  for I := 0 to High(Methods) do
  begin
    if not ParseVerb(UpperCase(Methods[I]), V) then raise ERouting.Create('Unknown HTTP verb: ' + Methods[I]);
    Include(Result, V);
  end;
end;

{ ---------- controllers ---------- }

function TController.Invoke(R: TRequest): TObject;
begin
  raise ERouting.Create(ClassName + ' does not implement Invoke');
  Result := nil;
end;

class function TController.Middleware: TStringArray;
begin
  Result := nil;
end;

procedure TResourceController.AddAction(var List: TResourceActions; const Name: string; const Mine: TMethod;
  Base: CodePointer; const Args: array of TClass);
var
  I, N: Integer;
begin
  N := Length(List);
  SetLength(List, N + 1);
  List[N].Name := Name;
  List[N].Code := Mine.Code;
  List[N].Overridden := Mine.Code <> Base;
  SetLength(List[N].Args, Length(Args));
  for I := 0 to High(Args) do List[N].Args[I] := Args[I];
end;

class function TResourceController.ParentCount: Integer;
begin
  Result := 0;
end;

class function TResourceController.IsSingleton: Boolean;
begin
  Result := False;
end;

{ TApiController. The base methods are never called: if not overridden, there is no route }

function TApiController.Index(R: TRequest): TObject;
begin
  Result := nil;
end;

function TApiController.Store(R: TStore): TObject;
begin
  Result := nil;
end;

function TApiController.Show(M: TModel): TObject;
begin
  Result := nil;
end;

function TApiController.Update(R: TUpdate; M: TModel): TObject;
begin
  Result := nil;
end;

function TApiController.Delete(M: TModel): TObject;
begin
  Result := nil;
end;

procedure TApiController.Describe(var List: TResourceActions);
var
  I: TAction;
  S: specialize TAction1<TStore>;
  M, D: specialize TAction1<TModel>;
  U: specialize TAction2<TUpdate, TModel>;
begin
  I := @Self.Index;
  S := @Self.Store;
  M := @Self.Show;
  U := @Self.Update;
  D := @Self.Delete;
  AddAction(List, 'index', TMethod(I), CodePointer(@TApiController.Index), [TRequest]);
  AddAction(List, 'store', TMethod(S), CodePointer(@TApiController.Store), [TClass(TStore)]);
  AddAction(List, 'show', TMethod(M), CodePointer(@TApiController.Show), [TClass(TModel)]);
  AddAction(List, 'update', TMethod(U), CodePointer(@TApiController.Update), [TClass(TUpdate), TClass(TModel)]);
  AddAction(List, 'destroy', TMethod(D), CodePointer(@TApiController.Delete), [TClass(TModel)]);
end;

{ TNestedApiController }

function TNestedApiController.Index(R: TRequest; P: TParent): TObject;
begin
  Result := nil;
end;

function TNestedApiController.Store(R: TStore; P: TParent): TObject;
begin
  Result := nil;
end;

function TNestedApiController.Show(P: TParent; M: TModel): TObject;
begin
  Result := nil;
end;

function TNestedApiController.Update(R: TUpdate; P: TParent; M: TModel): TObject;
begin
  Result := nil;
end;

function TNestedApiController.Delete(P: TParent; M: TModel): TObject;
begin
  Result := nil;
end;

class function TNestedApiController.ParentCount: Integer;
begin
  Result := 1;
end;

procedure TNestedApiController.Describe(var List: TResourceActions);
var
  I: specialize TAction2<TRequest, TParent>;
  S: specialize TAction2<TStore, TParent>;
  M, D: specialize TAction2<TParent, TModel>;
  U: specialize TAction3<TUpdate, TParent, TModel>;
begin
  I := @Self.Index;
  S := @Self.Store;
  M := @Self.Show;
  U := @Self.Update;
  D := @Self.Delete;
  AddAction(List, 'index', TMethod(I), CodePointer(@TNestedApiController.Index), [TRequest, TClass(TParent)]);
  AddAction(List, 'store', TMethod(S), CodePointer(@TNestedApiController.Store), [TClass(TStore), TClass(TParent)]);
  AddAction(List, 'show', TMethod(M), CodePointer(@TNestedApiController.Show), [TClass(TParent), TClass(TModel)]);
  AddAction(List, 'update', TMethod(U), CodePointer(@TNestedApiController.Update), [TClass(TUpdate), TClass(TParent), TClass(TModel)]);
  AddAction(List, 'destroy', TMethod(D), CodePointer(@TNestedApiController.Delete), [TClass(TParent), TClass(TModel)]);
end;

{ TApiSingletonController }

function TApiSingletonController.Show(R: TRequest): TObject;
begin
  Result := nil;
end;

function TApiSingletonController.Store(R: TStore): TObject;
begin
  Result := nil;
end;

function TApiSingletonController.Update(R: TUpdate): TObject;
begin
  Result := nil;
end;

function TApiSingletonController.Delete(R: TRequest): TObject;
begin
  Result := nil;
end;

class function TApiSingletonController.IsSingleton: Boolean;
begin
  Result := True;
end;

procedure TApiSingletonController.Describe(var List: TResourceActions);
var
  M, D: TAction;
  S: specialize TAction1<TStore>;
  U: specialize TAction1<TUpdate>;
begin
  M := @Self.Show;
  S := @Self.Store;
  U := @Self.Update;
  D := @Self.Delete;
  AddAction(List, 'show', TMethod(M), CodePointer(@TApiSingletonController.Show), [TRequest]);
  AddAction(List, 'store', TMethod(S), CodePointer(@TApiSingletonController.Store), [TClass(TStore)]);
  AddAction(List, 'update', TMethod(U), CodePointer(@TApiSingletonController.Update), [TClass(TUpdate)]);
  AddAction(List, 'destroy', TMethod(D), CodePointer(@TApiSingletonController.Delete), [TRequest]);
end;

{ ---------- TWhere ---------- }

constructor TWhere.Create(const Param: string; Kind: TWhereKind; const Pattern: string; const List: array of string);
begin
  FParam := Param;
  FKind := Kind;
  FPattern := Pattern;
  PushAll(FList, List);
  if FKind <> wkRegex then Exit;
  { common expressions do not need the regex engine }
  case Pattern of
    '.*', '.+': FKind := wkAny;
    '[0-9]+', '\d+': FKind := wkNumber;
    '[A-Za-z]+', '[a-zA-Z]+': FKind := wkAlpha;
    '[A-Za-z0-9]+', '[a-zA-Z0-9]+': FKind := wkAlphaNumeric;
  else
    FRegex := TRegex.Create('~^(?:' + StringReplace(Pattern, '~', '\x7E', [rfReplaceAll]) + ')$~');
  end;
end;

destructor TWhere.Destroy;
begin
  FRegex.Free;
  inherited Destroy;
end;

function TWhere.TestText(P: PChar; Len: Integer): Boolean;
type
  TChars = set of Char;

  function AllIn(const Chars: TChars): Boolean;
  var
    I: Integer;
  begin
    for I := 0 to Len - 1 do
      if not (P[I] in Chars) then Exit(False);
    Result := Len > 0;
  end;

var
  I: Integer;
  S: string;
begin
  case FKind of
    wkAny: Result := Len > 0;
    wkNumber: Result := AllIn(['0'..'9']);
    wkAlpha: Result := AllIn(['a'..'z', 'A'..'Z']);
    wkAlphaNumeric: Result := AllIn(['a'..'z', 'A'..'Z', '0'..'9']);
    wkUlid: Result := (Len = 26) and (P^ in ['0'..'7']) and
      AllIn(['0'..'9', 'A'..'H', 'J', 'K', 'M', 'N', 'P'..'T', 'V'..'Z', 'a'..'h', 'j', 'k', 'm', 'n', 'p'..'t', 'v'..'z']);
    wkUuid:
      begin
        if Len <> 36 then Exit(False);
        for I := 0 to 35 do
          if I in [8, 13, 18, 23] then
          begin
            if P[I] <> '-' then Exit(False);
          end
          else if not (P[I] in ['0'..'9', 'a'..'f', 'A'..'F']) then Exit(False);
        Result := True;
      end;
    wkIn:
      begin
        for I := 0 to High(FList) do
          if (Length(FList[I]) = Len) and (CompareByte(PChar(FList[I])^, P^, Len) = 0) then Exit(True);
        Result := False;
      end;
  else
    SetString(S, P, Len);
    Result := FRegex.Match(S) = rmYes;
  end;
end;

function TWhere.Test(const S: TSlice): Boolean;
var
  D: string;
begin
  if S.P = nil then Exit(True); { missing optional }
  if IndexByte(S.P^, S.Len, Ord('%')) < 0 then Exit(TestText(S.P, S.Len));
  D := UrlDecode(S.P, S.Len, False);
  Result := TestText(PChar(D), Length(D));
end;

{ ---------- TRoute ---------- }

constructor TRoute.Create;
begin
  FFirstModel := -1;
end;

destructor TRoute.Destroy;
var
  W: TWhere;
begin
  for W in FWheres do W.Free;
  inherited Destroy;
end;

function TRoute.Name(const S: string): TRoute;
begin
  FName := FNamePrefix + S;
  Result := Self;
end;

function TRoute.Middleware(const S: string): TRoute;
begin
  Push(FMiddleware, S);
  Result := Self;
end;

function TRoute.Middleware(const List: array of string): TRoute;
begin
  PushAll(FMiddleware, List);
  Result := Self;
end;

function TRoute.Middleware(C: TMiddlewareClass): TRoute;
begin
  Result := Middleware(C, []);
end;

function TRoute.Middleware(C: TMiddlewareClass; const Args: array of string): TRoute;
begin
  Push(FMiddleware, TMiddlewareConfig.Spec(C, Args));
  Result := Self;
end;

function TRoute.WithoutMiddleware(const List: array of string): TRoute;
begin
  PushAll(FWithout, List);
  Result := Self;
end;

function TRoute.WithoutMiddleware(C: TMiddlewareClass): TRoute;
begin
  Push(FWithout, TMiddlewareConfig.Spec(C, []));
  Result := Self;
end;

procedure TRoute.AddWhere(W: TWhere);
begin
  SetLength(FWheres, Length(FWheres) + 1);
  FWheres[High(FWheres)] := W;
end;

function TRoute.Can(const Ability: string; const Param: string): TRoute;
begin
  if Param = '' then Result := Middleware('can:' + Ability) else Result := Middleware('can:' + Ability + ',' + Param);
end;

function TRoute.Can(const Ability: string; Model: TClass): TRoute;
begin
  Config.RememberModel(Model);
  Result := Middleware('can:' + Ability + ',' + Model.ClassName);
end;

function TRoute.Where(const Param, Pattern: string): TRoute;
begin
  AddWhere(TWhere.Create(Param, wkRegex, Pattern, []));
  Result := Self;
end;

function TRoute.WhereNumber(const Param: string): TRoute;
begin
  AddWhere(TWhere.Create(Param, wkNumber, '[0-9]+', []));
  Result := Self;
end;

function TRoute.WhereAlpha(const Param: string): TRoute;
begin
  AddWhere(TWhere.Create(Param, wkAlpha, '[a-zA-Z]+', []));
  Result := Self;
end;

function TRoute.WhereAlphaNumeric(const Param: string): TRoute;
begin
  AddWhere(TWhere.Create(Param, wkAlphaNumeric, '[a-zA-Z0-9]+', []));
  Result := Self;
end;

function TRoute.WhereUuid(const Param: string): TRoute;
begin
  AddWhere(TWhere.Create(Param, wkUuid, 'uuid', []));
  Result := Self;
end;

function TRoute.WhereUlid(const Param: string): TRoute;
begin
  AddWhere(TWhere.Create(Param, wkUlid, 'ulid', []));
  Result := Self;
end;

function TRoute.WhereIn(const Param: string; const Values: array of string): TRoute;
begin
  AddWhere(TWhere.Create(Param, wkIn, 'in', Values));
  Result := Self;
end;

function TRoute.Domain(const S: string): TRoute;
begin
  FDomain := LowerCase(S);
  Result := Self;
end;

function TRoute.Missing(Func: TMissingFunc): TRoute;
begin
  FMissing := Func;
  Result := Self;
end;

function TRoute.WithTrashed: TRoute;
begin
  FTrashed := True;
  Result := Self;
end;

function TRoute.ScopeBindings: TRoute;
begin
  FScoped := True;
  Result := Self;
end;

function TRoute.WithoutScopedBindings: TRoute;
begin
  FScoped := False;
  Result := Self;
end;

function TRoute.ActionName: string;
var
  F: TFrame;
  Name_: string;
begin
  case FAction.Kind of
    akRedirect: Exit('redirect -> ' + FTarget);
    akInvoke: Exit(FAction.Cls.ClassName);
  end;
  Result := '';
  if FAction.Cls <> nil then Result := FAction.Cls.ClassName
  else if FAction.Data <> nil then Result := TObject(FAction.Data).ClassName;
  if FAction.Name <> '' then Exit(Result + '@' + FAction.Name);
  if Result <> '' then
  begin
    { only published methods have a name at run time }
    if FAction.Cls <> nil then Name_ := FAction.Cls.MethodName(FAction.Code)
    else Name_ := TObject(FAction.Data).ClassType.MethodName(FAction.Code);
    if Name_ <> '' then Result := Result + '@' + Name_;
    Exit;
  end;
  { standalone function: in dev mode we can tell where it is }
  if Locate(FAction.Code, F) then Result := ExtractFileName(F.FileName) + ':' + IntToStr(F.Line)
  else Result := 'function';
end;

function TRoute.SetVerbs(const Methods: array of string): TRoute;
begin
  FVerbs := VerbsOf(Methods);
  if vGet in FVerbs then System.Include(FVerbs, vHead);
  Result := Self;
end;

function TRoute.StepNames: TStringArray;
var
  I: Integer;
begin
  Result := nil;
  for I := 0 to High(FSteps) do Push(Result, TMiddlewareConfig.Spec(FSteps[I].Cls, FSteps[I].Args));
end;

function TRoute.ParamIndex(const Name: string): Integer;
begin
  for Result := 0 to High(FParams) do
    if FParams[Result] = Name then Exit;
  Result := -1;
end;

procedure TRoute.ParsePath;
var
  Parts, Hosts: TStringArray;
  I, K, P: Integer;
  S: string;
  Seg: TSegment;
  W: TWhere;
  SawOptional: Boolean;
  C: Char;

  procedure AddParam(const ParamName: string);
  var
    Ch: Char;
  begin
    if ParamName = '' then raise ERouting.Create('Unnamed parameter in route ' + FPath);
    for Ch in ParamName do
      if not (Ch in ['a'..'z', 'A'..'Z', '0'..'9', '_']) then
        raise ERouting.CreateFmt('Invalid parameter name in %s: %s', [FPath, ParamName]);
    if ParamIndex(ParamName) >= 0 then
      raise ERouting.CreateFmt('Duplicate parameter in %s: %s', [FPath, ParamName]);
    Push(FParams, ParamName);
    if Length(FParams) > MaxParams then raise ERouting.Create('Too many parameters in route ' + FPath);
  end;

begin
  FParams := nil;
  FSegments := nil;
  FHostParts := nil;
  SawOptional := False;
  if FPath <> '' then
  begin
    Parts := SplitBy(FPath, '/');
    for I := 0 to High(Parts) do
    begin
      Seg := Default(TSegment);
      S := Parts[I];
      if S[1] = '{' then
      begin
        if S[Length(S)] <> '}' then
          raise ERouting.CreateFmt('%s: the parameter must take up the whole segment between the slashes', [FPath]);
        S := Copy(S, 2, Length(S) - 2);
        Seg.IsParam := True;
        if (S <> '') and (S[Length(S)] = '?') then
        begin
          Seg.Optional := True;
          SetLength(S, Length(S) - 1);
        end;
        P := Pos(':', S);
        if P > 0 then
        begin
          Seg.Field := Copy(S, P + 1, MaxInt);
          SetLength(S, P - 1);
          for C in Seg.Field do
            if not (C in ['a'..'z', 'A'..'Z', '0'..'9', '_']) then
              raise ERouting.CreateFmt('Invalid field in %s: %s', [FPath, Seg.Field]);
        end;
        if SawOptional and not Seg.Optional then
          raise ERouting.CreateFmt('%s: an optional parameter can only be followed by another optional one', [FPath]);
        SawOptional := Seg.Optional;
        AddParam(S);
      end
      else
      begin
        if (Pos('{', S) > 0) or (Pos('}', S) > 0) then
          raise ERouting.CreateFmt('%s: the parameter must take up the whole segment between the slashes', [FPath]);
        if SawOptional then
          raise ERouting.CreateFmt('%s: an optional parameter can only be followed by another optional one', [FPath]);
      end;
      Seg.Text := S;
      SetLength(FSegments, I + 1);
      FSegments[I] := Seg;
    end;
  end;
  FPathParams := Length(FParams);
  if FDomain <> '' then
  begin
    Hosts := SplitBy(FDomain, '.');
    for I := 0 to High(Hosts) do
    begin
      S := Hosts[I];
      if (S <> '') and (S[1] = '{') and (S[Length(S)] = '}') then
      begin
        AddParam(Copy(S, 2, Length(S) - 2));
        S := '{';
      end;
      Push(FHostParts, S);
    end;
  end;

  { parameter rules: the route's own wins over the global pattern }
  FChecks := nil;
  SetLength(FChecks, Length(FParams));
  for I := 0 to High(FParams) do
  begin
    for K := 0 to High(Router.FPatterns) do
      if Router.FPatterns[K].Param = FParams[I] then
      begin
        W := nil;
        for P := 0 to High(FWheres) do
          if FWheres[P].FParam = FParams[I] then W := FWheres[P];
        if W = nil then Where(FParams[I], Router.FPatterns[K].Pattern);
      end;
    for K := 0 to High(FWheres) do
      if FWheres[K].FParam = FParams[I] then FChecks[I] := FWheres[K];
  end;
  for K := 0 to High(FWheres) do
    if ParamIndex(FWheres[K].FParam) < 0 then
    begin
      { a group's Where may name a parameter that only some routes have }
      Continue;
    end;
  { .* takes the rest of the path, slashes included, and is only valid in the last segment }
  P := 0;
  for I := 0 to High(FSegments) do
    if FSegments[I].IsParam then
    begin
      if (FChecks[P] <> nil) and (FChecks[P].FKind = wkAny) then
      begin
        if I < High(FSegments) then
          raise ERouting.CreateFmt('%s: .* can only be used in the last parameter', [FPath]);
        FSegments[I].IsRest := True;
      end;
      Inc(P);
    end;
end;

function TRoute.MatchHost(const Host: TSlice; var Values: TSlices): Boolean;
var
  P, Start, Stop: PChar;
  I, N: Integer;
begin
  P := Host.P;
  Stop := P + Host.Len;
  N := FPathParams;
  for I := 0 to High(FHostParts) do
  begin
    Start := P;
    while (P < Stop) and (P^ <> '.') do Inc(P);
    if FHostParts[I] = '{' then
    begin
      if P = Start then Exit(False);
      Values[N].P := Start;
      Values[N].Len := P - Start;
      Inc(N);
    end
    else if (P - Start <> Length(FHostParts[I])) or
      (StrLIComp(Start, PChar(FHostParts[I]), P - Start) <> 0) then Exit(False);
    if I < High(FHostParts) then
    begin
      if P >= Stop then Exit(False);
      Inc(P);
    end;
  end;
  Result := P >= Stop;
end;

{ decides which URL parameter feeds each method argument }
procedure TRoute.CompileArgs;
var
  I, K, Next, Models, Seg: Integer;
  C: TClass;
  S: string;
  Rule: TBindRule;
  Used: array of Boolean;

  procedure AddRule(Param: Integer; Cls: TBindableClass);
  var
    X, SegIdx: Integer;
  begin
    Rule := Default(TBindRule);
    Rule.Param := Param;
    Rule.Cls := Cls;
    Rule.Parent := -1;
    SegIdx := -1;
    for X := 0 to High(FSegments) do
      if FSegments[X].IsParam then
      begin
        Inc(SegIdx);
        if SegIdx = Param then Rule.Field := FSegments[X].Field;
      end;
    { Route.Bind / Route.Model take priority }
    for X := 0 to High(Router.FBinders) do
      if Router.FBinders[X].Param = FParams[Param] then
      begin
        Rule.Func := Router.FBinders[X].Func;
        if Rule.Cls = nil then Rule.Cls := Router.FBinders[X].Cls;
      end;
    if FScoped and (Length(FBinds) > 0) then Rule.Parent := FBinds[High(FBinds)].Param;
    SetLength(FBinds, Length(FBinds) + 1);
    FBinds[High(FBinds)] := Rule;
  end;

begin
  FBinds := nil;
  FRequestClass := TRequest;
  Models := 0;
  for I := 0 to FAction.Count - 1 do
  begin
    C := FAction.Args[I];
    if C.InheritsFrom(TRequest) then
    begin
      if (FRequestClass <> TRequest) and (C <> TRequest) then
        raise ERouting.CreateFmt('%s: only one FormRequest per route', [FPath]);
      if C <> TRequest then FRequestClass := TRequestClass(C);
      FArgParam[I] := -1;
    end
    else if C.InheritsFrom(TBindable) then
    begin
      Inc(Models);
      FArgParam[I] := -2;
    end
    else
      raise ERouting.CreateFmt('%s: %s is neither a TRequest nor a model (TBindable)', [FPath, C.ClassName]);
  end;
  if Models > FPathParams then
    raise ERouting.CreateFmt('%s: the method takes %d model(s), but the URL has %d parameter(s)', [FPath, Models, FPathParams]);

  Used := nil;
  SetLength(Used, FPathParams);
  { 1) by name: TCustomer <- {customer} }
  if FFirstModel < 0 then
    for I := 0 to FAction.Count - 1 do
    begin
      if FArgParam[I] <> -2 then Continue;
      S := SnakeCase(Copy(FAction.Args[I].ClassName, 2, MaxInt));
      for K := 0 to FPathParams - 1 do
        if not Used[K] and ((FParams[K] = S) or
          (CompareText(StringReplace(FParams[K], '_', '', [rfReplaceAll]), Copy(FAction.Args[I].ClassName, 2, MaxInt)) = 0)) then
        begin
          FArgParam[I] := K;
          Used[K] := True;
          Dec(Models);
          Break;
        end;
    end;
  { 2) by order, only when there is no ambiguity }
  Next := 0;
  if FFirstModel >= 0 then Next := FFirstModel
  else
  begin
    K := 0;
    for I := 0 to High(Used) do
      if not Used[I] then Inc(K);
    if (Models > 0) and (K <> Models) then
      raise ERouting.CreateFmt('%s: cannot tell which parameter maps to each model; use the class name ({customer} for TCustomer)', [FPath]);
  end;
  for I := 0 to FAction.Count - 1 do
    if FArgParam[I] = -2 then
    begin
      while (Next < FPathParams) and Used[Next] do Inc(Next);
      if Next >= FPathParams then raise ERouting.CreateFmt('%s: missing parameter for %s', [FPath, FAction.Args[I].ClassName]);
      FArgParam[I] := Next;
      Used[Next] := True;
    end;

  { URL order: parent before child }
  for K := 0 to FPathParams - 1 do
  begin
    Seg := -1;
    for I := 0 to FAction.Count - 1 do
      if FArgParam[I] = K then Seg := I;
    if Seg >= 0 then
    begin
      AddRule(K, TBindableClass(FAction.Args[Seg]));
      Continue;
    end;
    { explicit binding in an untyped route }
    for I := 0 to High(Router.FBinders) do
      if Router.FBinders[I].Param = FParams[K] then
      begin
        AddRule(K, Router.FBinders[I].Cls);
        Break;
      end;
  end;
end;

procedure TRoute.ResolveBindings(Request: TRequest);
var
  I: Integer;
  B: ^TBindRule;
  Obj, Parent: TBindable;
  Value: string;
  E: ERecordNotFound;
begin
  if Request.BindingsResolved then Exit;
  for I := 0 to High(FBinds) do
  begin
    B := @FBinds[I];
    if Request.RouteSlice(B^.Param).P = nil then Continue; { missing optional: nil }
    Value := Request.RouteValue(B^.Param);
    Parent := nil;
    if B^.Parent >= 0 then Parent := Request.BoundModel(FParams[B^.Parent]);
    if Assigned(B^.Func) then Obj := B^.Func(Value)
    else if Parent <> nil then Obj := Parent.ResolveChildRouteBinding(FParams[B^.Param], Value, B^.Field)
    else if FTrashed then Obj := B^.Cls.ResolveSoftDeletableRouteBinding(Value, B^.Field)
    else Obj := B^.Cls.ResolveRouteBinding(Value, B^.Field);
    if Obj = nil then
    begin
      if B^.Cls <> nil then
        E := ERecordNotFound.Create(404, Trans('http.model_not_found', ['model', Copy(B^.Cls.ClassName, 2, MaxInt), 'id', Value]))
      else
        E := ERecordNotFound.Create(404, StatusMessage(404));
      raise E;
    end;
    { a typed route trusts the type when calling the method }
    if (B^.Cls <> nil) and not (Obj is B^.Cls) then
      raise ERouting.CreateFmt('The binding for {%s} returned %s, expected %s', [FParams[B^.Param], Obj.ClassName, B^.Cls.ClassName]);
    Request.SetBound(B^.Param, Obj);
  end;
  Request.BindingsResolved := True;
end;

function TRoute.SubstituteBindings(Request: TRequest): TResponse;
begin
  Result := nil;
  if (FBinds = nil) or Request.BindingsResolved then Exit;
  if not Assigned(FMissing) then
  begin
    ResolveBindings(Request);
    Exit;
  end;
  try
    ResolveBindings(Request);
  except
    on ERecordNotFound do Result := ToResponse(FMissing(Request), Request);
  end;
end;

function TRoute.ExecuteSpecial(Request: TRequest): TObject;
var
  Target: string;
  I: Integer;
begin
  Result := nil;
  case FAction.Kind of
    akRedirect:
      begin
        Target := FTarget;
        { encoded: the value comes from the client and must not change the destination }
        for I := 0 to High(FParams) do
          Target := StringReplace(Target, '{' + FParams[I] + '}', UrlEncode(Request.RouteValue(I)), []);
        Result := Response.Redirect(Urls.UrlTo(Target), FTargetStatus);
      end;
    akNotFound: Abort(404, Trans('http.route_not_found', ['path', Request.Path]));
    akOptions: Result := Response.NoContent(200).Header('Allow', VerbList(Request.Allowed + [vOptions]));
  end;
end;

function TRoute.Execute(Request: TRequest): TObject;
type
  TCall1 = function(A: TObject): TObject of object;
  TCall2 = function(A, B: TObject): TObject of object;
  TCall3 = function(A, B, C: TObject): TObject of object;
var
  M: TMethod;
  C: TController;
  A: array[0..2] of TObject;
  I: Integer;
begin
  if FAction.Kind = akPlain then Exit(TPlainAction(FAction.Code)(Request));
  if FAction.Kind >= akRedirect then Exit(ExecuteSpecial(Request));
  if FAction.Cls <> nil then
  begin
    C := FAction.Cls.Create;
    C.FRequest := Request;
    if Length(FPlan^.Items) > 0 then Container.Inject(C, FPlan) else C.Injected;
    if FAction.Kind = akInvoke then Exit(C.Invoke(Request));
    M.Data := C;
  end
  else
    M.Data := FAction.Data;
  M.Code := FAction.Code;
  for I := 0 to FAction.Count - 1 do
    if FArgParam[I] < 0 then A[I] := Request
    else A[I] := Request.BoundModel(FParams[FArgParam[I]]);
  { safe: the request was created with the class the method expects, and the models were checked }
  case FAction.Count of
    1: Result := TCall1(M)(A[0]);
    2: Result := TCall2(M)(A[0], A[1]);
  else
    Result := TCall3(M)(A[0], A[1], A[2]);
  end;
end;

{ ---------- TRouteMethods ---------- }

function MethodAction(const M: TMethod; const Args: array of TClass): TRouteAction;
var
  I: Integer;
begin
  Result := Default(TRouteAction);
  Result.Kind := akMethod;
  Result.Code := M.Code;
  Result.Data := M.Data;
  if M.Data = nil then
    raise ERouting.Create('Method of a nil object. Use C := Route.Controller<TMyController>; Route.Get(''/x'', C.Method)');
  if TObject(M.Data) is TController then Result.Cls := TControllerClass(TObject(M.Data).ClassType);
  Result.Count := Length(Args);
  for I := 0 to High(Args) do Result.Args[I] := Args[I];
end;

function PlainAction(F: TPlainAction): TRouteAction;
begin
  Result := Default(TRouteAction);
  Result.Kind := akPlain;
  Result.Code := F;
end;

function InvokeAction(C: TControllerClass): TRouteAction;
begin
  Result := Default(TRouteAction);
  Result.Kind := akInvoke;
  Result.Cls := C;
end;

const
  AllVerbs = [vGet, vHead, vPost, vPut, vPatch, vDelete, vOptions, vQuery];

function TRouteMethods.Typed(Verbs: TVerbs; const Path: string; const M: TMethod; const Args: array of TClass): TRoute;
begin
  Result := Register(Verbs, Path, MethodAction(M, Args));
end;

function TRouteMethods.Get(const Path: string; Action: TAction): TRoute;
begin
  Result := Typed([vGet], Path, TMethod(Action), [TRequest]);
end;

function TRouteMethods.Get(const Path: string; Action: TPlainAction): TRoute;
begin
  Result := Register([vGet], Path, PlainAction(Action));
end;

function TRouteMethods.Get(const Path: string; Action: TControllerClass): TRoute;
begin
  Result := Register([vGet], Path, InvokeAction(Action));
end;

generic function TRouteMethods.Get<A>(const Path: string; Action: specialize TAction1<A>): TRoute;
begin
  Result := Typed([vGet], Path, TMethod(Action), [TClass(A)]);
end;

generic function TRouteMethods.Get<A, B>(const Path: string; Action: specialize TAction2<A, B>): TRoute;
begin
  Result := Typed([vGet], Path, TMethod(Action), [TClass(A), TClass(B)]);
end;

generic function TRouteMethods.Get<A, B, C>(const Path: string; Action: specialize TAction3<A, B, C>): TRoute;
begin
  Result := Typed([vGet], Path, TMethod(Action), [TClass(A), TClass(B), TClass(C)]);
end;

function TRouteMethods.Post(const Path: string; Action: TAction): TRoute;
begin
  Result := Typed([vPost], Path, TMethod(Action), [TRequest]);
end;

function TRouteMethods.Post(const Path: string; Action: TPlainAction): TRoute;
begin
  Result := Register([vPost], Path, PlainAction(Action));
end;

function TRouteMethods.Post(const Path: string; Action: TControllerClass): TRoute;
begin
  Result := Register([vPost], Path, InvokeAction(Action));
end;

generic function TRouteMethods.Post<A>(const Path: string; Action: specialize TAction1<A>): TRoute;
begin
  Result := Typed([vPost], Path, TMethod(Action), [TClass(A)]);
end;

generic function TRouteMethods.Post<A, B>(const Path: string; Action: specialize TAction2<A, B>): TRoute;
begin
  Result := Typed([vPost], Path, TMethod(Action), [TClass(A), TClass(B)]);
end;

generic function TRouteMethods.Post<A, B, C>(const Path: string; Action: specialize TAction3<A, B, C>): TRoute;
begin
  Result := Typed([vPost], Path, TMethod(Action), [TClass(A), TClass(B), TClass(C)]);
end;

function TRouteMethods.Put(const Path: string; Action: TAction): TRoute;
begin
  Result := Typed([vPut], Path, TMethod(Action), [TRequest]);
end;

function TRouteMethods.Put(const Path: string; Action: TPlainAction): TRoute;
begin
  Result := Register([vPut], Path, PlainAction(Action));
end;

function TRouteMethods.Put(const Path: string; Action: TControllerClass): TRoute;
begin
  Result := Register([vPut], Path, InvokeAction(Action));
end;

generic function TRouteMethods.Put<A>(const Path: string; Action: specialize TAction1<A>): TRoute;
begin
  Result := Typed([vPut], Path, TMethod(Action), [TClass(A)]);
end;

generic function TRouteMethods.Put<A, B>(const Path: string; Action: specialize TAction2<A, B>): TRoute;
begin
  Result := Typed([vPut], Path, TMethod(Action), [TClass(A), TClass(B)]);
end;

generic function TRouteMethods.Put<A, B, C>(const Path: string; Action: specialize TAction3<A, B, C>): TRoute;
begin
  Result := Typed([vPut], Path, TMethod(Action), [TClass(A), TClass(B), TClass(C)]);
end;

function TRouteMethods.Patch(const Path: string; Action: TAction): TRoute;
begin
  Result := Typed([vPatch], Path, TMethod(Action), [TRequest]);
end;

function TRouteMethods.Patch(const Path: string; Action: TPlainAction): TRoute;
begin
  Result := Register([vPatch], Path, PlainAction(Action));
end;

function TRouteMethods.Patch(const Path: string; Action: TControllerClass): TRoute;
begin
  Result := Register([vPatch], Path, InvokeAction(Action));
end;

generic function TRouteMethods.Patch<A>(const Path: string; Action: specialize TAction1<A>): TRoute;
begin
  Result := Typed([vPatch], Path, TMethod(Action), [TClass(A)]);
end;

generic function TRouteMethods.Patch<A, B>(const Path: string; Action: specialize TAction2<A, B>): TRoute;
begin
  Result := Typed([vPatch], Path, TMethod(Action), [TClass(A), TClass(B)]);
end;

generic function TRouteMethods.Patch<A, B, C>(const Path: string; Action: specialize TAction3<A, B, C>): TRoute;
begin
  Result := Typed([vPatch], Path, TMethod(Action), [TClass(A), TClass(B), TClass(C)]);
end;

function TRouteMethods.Delete(const Path: string; Action: TAction): TRoute;
begin
  Result := Typed([vDelete], Path, TMethod(Action), [TRequest]);
end;

function TRouteMethods.Delete(const Path: string; Action: TPlainAction): TRoute;
begin
  Result := Register([vDelete], Path, PlainAction(Action));
end;

function TRouteMethods.Delete(const Path: string; Action: TControllerClass): TRoute;
begin
  Result := Register([vDelete], Path, InvokeAction(Action));
end;

generic function TRouteMethods.Delete<A>(const Path: string; Action: specialize TAction1<A>): TRoute;
begin
  Result := Typed([vDelete], Path, TMethod(Action), [TClass(A)]);
end;

generic function TRouteMethods.Delete<A, B>(const Path: string; Action: specialize TAction2<A, B>): TRoute;
begin
  Result := Typed([vDelete], Path, TMethod(Action), [TClass(A), TClass(B)]);
end;

generic function TRouteMethods.Delete<A, B, C>(const Path: string; Action: specialize TAction3<A, B, C>): TRoute;
begin
  Result := Typed([vDelete], Path, TMethod(Action), [TClass(A), TClass(B), TClass(C)]);
end;

function TRouteMethods.Options(const Path: string; Action: TAction): TRoute;
begin
  Result := Typed([vOptions], Path, TMethod(Action), [TRequest]);
end;

function TRouteMethods.Options(const Path: string; Action: TPlainAction): TRoute;
begin
  Result := Register([vOptions], Path, PlainAction(Action));
end;

function TRouteMethods.Any(const Path: string; Action: TAction): TRoute;
begin
  Result := Typed(AllVerbs, Path, TMethod(Action), [TRequest]);
end;

function TRouteMethods.Any(const Path: string; Action: TPlainAction): TRoute;
begin
  Result := Register(AllVerbs, Path, PlainAction(Action));
end;

function TRouteMethods.Match(const Methods: array of string; const Path: string; Action: TAction): TRoute;
begin
  Result := Typed(VerbsOf(Methods), Path, TMethod(Action), [TRequest]);
end;

function TRouteMethods.Match(const Methods: array of string; const Path: string; Action: TPlainAction): TRoute;
begin
  Result := Register(VerbsOf(Methods), Path, PlainAction(Action));
end;

generic function TRouteMethods.Match<A>(const Methods: array of string; const Path: string; Action: specialize TAction1<A>): TRoute;
begin
  Result := Typed([], Path, TMethod(Action), [TClass(A)]).SetVerbs(Methods);
end;

generic function TRouteMethods.Match<A, B>(const Methods: array of string; const Path: string; Action: specialize TAction2<A, B>): TRoute;
begin
  Result := Typed([], Path, TMethod(Action), [TClass(A), TClass(B)]).SetVerbs(Methods);
end;

function TRouteMethods.Fallback(Action: TAction): TRoute;
begin
  Result := Any('/{fallback}', Action).Where('fallback', '.*');
  Result.FFallback := True;
end;

function TRouteMethods.Fallback(Action: TPlainAction): TRoute;
begin
  Result := Any('/{fallback}', Action).Where('fallback', '.*');
  Result.FFallback := True;
end;

function TRouteMethods.Redirect(const Path, Target: string; Status: Integer): TRoute;
var
  A: TRouteAction;
begin
  A := Default(TRouteAction);
  A.Kind := akRedirect;
  Result := Register(AllVerbs, Path, A);
  Result.FTarget := Target;
  Result.FTargetStatus := Status;
end;

function TRouteMethods.PermanentRedirect(const Path, Target: string): TRoute;
begin
  Result := Redirect(Path, Target, 301);
end;

{ ---------- groups ---------- }

{ combines the outer attributes with the inner ones: prefixes and names are concatenated,
  middleware accumulates, the inner domain wins }
function MergeAttr(const Outer, Inner: TGroupAttributes): TGroupAttributes;
var
  I: Integer;
begin
  Result.Prefix := JoinPath(Outer.Prefix, Inner.Prefix);
  Result.NamePrefix := Outer.NamePrefix + Inner.NamePrefix;
  if Inner.Domain <> '' then Result.Domain := Inner.Domain else Result.Domain := Outer.Domain;
  Result.Middleware := Copy(Outer.Middleware);
  PushAll(Result.Middleware, Inner.Middleware);
  Result.Without := Copy(Outer.Without);
  PushAll(Result.Without, Inner.Without);
  Result.Wheres := Copy(Outer.Wheres);
  for I := 0 to High(Inner.Wheres) do
  begin
    SetLength(Result.Wheres, Length(Result.Wheres) + 1);
    Result.Wheres[High(Result.Wheres)] := Inner.Wheres[I];
  end;
  Result.Scoped := Outer.Scoped or Inner.Scoped;
end;

function TRouteRegistrar.Register(Verbs: TVerbs; const Path: string; const Action: TRouteAction): TRoute;
var
  Old: TGroupAttributes;
begin
  Old := Router.FGroup;
  Router.FGroup := MergeAttr(Old, FAttr);
  try
    Result := Router.Register(Verbs, Path, Action);
  finally
    Router.FGroup := Old;
  end;
end;

function TRouteRegistrar.Prefix(const S: string): TRouteRegistrar;
begin
  FAttr.Prefix := JoinPath(FAttr.Prefix, S);
  Result := Self;
end;

function TRouteRegistrar.Name(const S: string): TRouteRegistrar;
begin
  FAttr.NamePrefix := FAttr.NamePrefix + S;
  Result := Self;
end;

function TRouteRegistrar.Middleware(const S: string): TRouteRegistrar;
begin
  Push(FAttr.Middleware, S);
  Result := Self;
end;

function TRouteRegistrar.Middleware(const List: array of string): TRouteRegistrar;
begin
  PushAll(FAttr.Middleware, List);
  Result := Self;
end;

function TRouteRegistrar.Middleware(C: TMiddlewareClass): TRouteRegistrar;
begin
  Result := Middleware(TMiddlewareConfig.Spec(C, []));
end;

function TRouteRegistrar.WithoutMiddleware(const List: array of string): TRouteRegistrar;
begin
  PushAll(FAttr.Without, List);
  Result := Self;
end;

function TRouteRegistrar.Domain(const S: string): TRouteRegistrar;
begin
  FAttr.Domain := LowerCase(S);
  Result := Self;
end;

function TRouteRegistrar.Where(const Param, Pattern: string): TRouteRegistrar;
begin
  SetLength(FAttr.Wheres, Length(FAttr.Wheres) + 1);
  FAttr.Wheres[High(FAttr.Wheres)].Param := Param;
  FAttr.Wheres[High(FAttr.Wheres)].Pattern := Pattern;
  Result := Self;
end;

function TRouteRegistrar.ScopeBindings: TRouteRegistrar;
begin
  FAttr.Scoped := True;
  Result := Self;
end;

procedure TRouteRegistrar.Group(Proc: TRouteGroupProc);
begin
  Router.GroupWith(FAttr, Proc);
end;

function TRouteRegistrar.ApiResource(const Resource: string; C: TResourceControllerClass): TResourceRoutes;
var
  Old: TGroupAttributes;
begin
  Old := Router.FGroup;
  Router.FGroup := MergeAttr(Old, FAttr);
  try
    Result := Router.ApiResource(Resource, C);
  finally
    Router.FGroup := Old;
  end;
end;

function TRouteRegistrar.ApiSingleton(const Resource: string; C: TResourceControllerClass): TResourceRoutes;
var
  Old: TGroupAttributes;
begin
  Old := Router.FGroup;
  Router.FGroup := MergeAttr(Old, FAttr);
  try
    Result := Router.ApiSingleton(Resource, C);
  finally
    Router.FGroup := Old;
  end;
end;

{ ---------- TResourceRoutes ---------- }

function TResourceRoutes.ParamOf(const Part: string): string;
var
  I: Integer;
begin
  for I := 0 to High(FParams) do
    if FParams[I].Resource = Part then Exit(FParams[I].Param);
  Result := StringReplace(Singular(Part), '-', '_', [rfReplaceAll]);
end;

{ recomputes paths and names from the options }
procedure TResourceRoutes.Rebuild;
var
  Parts, Dirs: TStringArray;
  I, K: Integer;
  Full, Own, Lead, Tail, FullName, OwnName, Base, Param: string;
  R: TRoute;
  Member: Boolean;

  function Piece(const Part: string): string;
  var
    X: Integer;
  begin
    Param := ParamOf(Part);
    Result := '{' + Param;
    for X := 0 to High(FFields) do
      if FFields[X].Param = Param then Result := Result + ':' + FFields[X].Field;
    Result := Result + '}';
  end;

begin
  { 'admin/photos.comments': admin is only a prefix }
  Dirs := SplitBy(FResource, '/');
  Lead := '';
  for I := 0 to High(Dirs) - 1 do Lead := JoinPath(Lead, Dirs[I]);
  Parts := SplitBy(Dirs[High(Dirs)], '.');
  Full := '';
  for I := 0 to High(Parts) - 1 do Full := JoinPath(Full, Parts[I] + '/' + Piece(Parts[I]));
  Full := JoinPath(Full, Parts[High(Parts)]);
  Own := Parts[High(Parts)];
  FullName := Dirs[High(Dirs)];
  OwnName := Own;
  if FSingleton then Tail := '' else Tail := '/' + Piece(Own);

  for I := 0 to High(FItems) do
  begin
    R := FItems[I].Route;
    Member := (FItems[I].Action = 'show') or (FItems[I].Action = 'update') or (FItems[I].Action = 'destroy');
    if FShallow and Member then
    begin
      Base := Own;
      R.FName := OwnName;
    end
    else
    begin
      Base := Full;
      R.FName := FullName;
    end;
    if Member then Base := Base + Tail;
    R.FPath := JoinPath(FAttr.Prefix, JoinPath(Lead, Base));
    if FItems[I].Name <> '' then R.FName := FItems[I].Name else R.FName := R.FName + '.' + FItems[I].Action;
    R.FName := FAttr.NamePrefix + R.FName;
    { the models come after the parameters already in the group prefix }
    K := 0;
    for Param in SplitBy(R.FPath, '/') do
      if (Param <> '') and (Param[1] = '{') then Inc(K);
    R.FFirstModel := K - Ord(Member and not FSingleton) - FController.ParentCount;
    if FController.ParentCount = 0 then R.FFirstModel := K - 1;
    if R.FFirstModel < 0 then R.FFirstModel := 0;
  end;
end;

function TResourceRoutes.Each(const Actions: array of string): TFPList;
var
  I, K: Integer;
  Found: Boolean;
  A: string;
begin
  Result := TFPList.Create;
  try
    for K := 0 to High(Actions) do
    begin
      A := LowerCase(Actions[K]);
      if A = 'delete' then A := 'destroy';
      Found := False;
      for I := 0 to High(FItems) do
        if FItems[I].Action = A then
        begin
          Result.Add(FItems[I].Route);
          Found := True;
        end;
      if not Found and not InList(A, ['index', 'store', 'show', 'update', 'destroy']) then
        raise ERouting.CreateFmt('ApiResource %s: unknown action %s', [FResource, Actions[K]]);
    end;
  except
    Result.Free;
    raise;
  end;
end;

function TResourceRoutes.Only(const Actions: array of string): TResourceRoutes;
var
  L: TFPList;
  I: Integer;
begin
  L := Each(Actions);
  try
    for I := 0 to High(FItems) do
      if L.IndexOf(FItems[I].Route) < 0 then FItems[I].Route.FRemoved := True;
  finally
    L.Free;
  end;
  Result := Self;
end;

function TResourceRoutes.Excluding(const Actions: array of string): TResourceRoutes;
var
  L: TFPList;
  I: Integer;
begin
  L := Each(Actions);
  try
    for I := 0 to L.Count - 1 do TRoute(L[I]).FRemoved := True;
  finally
    L.Free;
  end;
  Result := Self;
end;

function TResourceRoutes.Names(const Pairs: array of string): TResourceRoutes;
var
  I, K: Integer;
begin
  if Odd(Length(Pairs)) then raise ERouting.Create('Names expects pairs: action, name');
  for I := 0 to Length(Pairs) div 2 - 1 do
    for K := 0 to High(FItems) do
      if FItems[K].Action = Pairs[I * 2] then FItems[K].Name := Pairs[I * 2 + 1];
  Rebuild;
  Result := Self;
end;

function TResourceRoutes.Names(const BaseName: string): TResourceRoutes;
var
  K: Integer;
begin
  for K := 0 to High(FItems) do FItems[K].Name := BaseName + '.' + FItems[K].Action;
  Rebuild;
  Result := Self;
end;

function TResourceRoutes.Parameters(const Pairs: array of string): TResourceRoutes;
var
  I, N: Integer;
begin
  if Odd(Length(Pairs)) then raise ERouting.Create('Parameters expects pairs: resource, parameter');
  for I := 0 to Length(Pairs) div 2 - 1 do
  begin
    N := Length(FParams);
    SetLength(FParams, N + 1);
    FParams[N].Resource := Pairs[I * 2];
    FParams[N].Param := Pairs[I * 2 + 1];
  end;
  Rebuild;
  Result := Self;
end;

function TResourceRoutes.Shallow: TResourceRoutes;
begin
  if FController.ParentCount > 0 then
    raise ERouting.CreateFmt('ApiResource %s: Shallow removes the parent from the URL; use TApiController instead of TNestedApiController', [FResource]);
  FShallow := True;
  Rebuild;
  Result := Self;
end;

function TResourceRoutes.Scoped(const Fields: array of string): TResourceRoutes;
var
  I, N: Integer;
begin
  if Odd(Length(Fields)) then raise ERouting.Create('Scoped expects pairs: parameter, field');
  for I := 0 to Length(Fields) div 2 - 1 do
  begin
    N := Length(FFields);
    SetLength(FFields, N + 1);
    FFields[N].Param := Fields[I * 2];
    FFields[N].Field := Fields[I * 2 + 1];
  end;
  for I := 0 to High(FItems) do FItems[I].Route.ScopeBindings;
  Rebuild;
  Result := Self;
end;

function TResourceRoutes.Middleware(const List: array of string): TResourceRoutes;
var
  I: Integer;
begin
  for I := 0 to High(FItems) do FItems[I].Route.Middleware(List);
  Result := Self;
end;

function TResourceRoutes.Middleware(const S: string): TResourceRoutes;
begin
  Result := Middleware([S]);
end;

function TResourceRoutes.MiddlewareFor(const Actions, List: array of string): TResourceRoutes;
var
  L: TFPList;
  I: Integer;
begin
  L := Each(Actions);
  try
    for I := 0 to L.Count - 1 do TRoute(L[I]).Middleware(List);
  finally
    L.Free;
  end;
  Result := Self;
end;

function TResourceRoutes.WithoutMiddleware(const List: array of string): TResourceRoutes;
var
  I: Integer;
begin
  for I := 0 to High(FItems) do FItems[I].Route.WithoutMiddleware(List);
  Result := Self;
end;

function TResourceRoutes.WithoutMiddlewareFor(const Actions, List: array of string): TResourceRoutes;
var
  L: TFPList;
  I: Integer;
begin
  L := Each(Actions);
  try
    for I := 0 to L.Count - 1 do TRoute(L[I]).WithoutMiddleware(List);
  finally
    L.Free;
  end;
  Result := Self;
end;

function TResourceRoutes.AuthorizeResource(Model: TClass; const Param: string): TResourceRoutes;
const
  Actions: array[0..4] of string = ('index', 'store', 'show', 'update', 'destroy');
  Abilities: array[0..4] of string = ('viewAny', 'create', 'view', 'update', 'delete');
var
  I, K: Integer;
  P: string;
begin
  if FSingleton then raise ERouting.CreateFmt('%s: ApiSingleton has no model in the URL; use Can on each route', [FResource]);
  P := Param;
  if P = '' then P := ParamOf(Copy(FResource, LastDelimiter('./', FResource) + 1, MaxInt));
  for I := 0 to High(FItems) do
    for K := 0 to 4 do
      if FItems[I].Action = Actions[K] then
        if K < 2 then FItems[I].Route.Can(Abilities[K], Model) else FItems[I].Route.Can(Abilities[K], P);
  Result := Self;
end;

function TResourceRoutes.Where(const Param, Pattern: string): TResourceRoutes;
var
  I: Integer;
begin
  for I := 0 to High(FItems) do FItems[I].Route.Where(Param, Pattern);
  Result := Self;
end;

function TResourceRoutes.WhereNumber(const Param: string): TResourceRoutes;
begin
  Result := Where(Param, '[0-9]+');
end;

function TResourceRoutes.WhereUuid(const Param: string): TResourceRoutes;
var
  I: Integer;
begin
  for I := 0 to High(FItems) do FItems[I].Route.WhereUuid(Param);
  Result := Self;
end;

function TResourceRoutes.Missing(Func: TMissingFunc): TResourceRoutes;
var
  I: Integer;
begin
  for I := 0 to High(FItems) do FItems[I].Route.Missing(Func);
  Result := Self;
end;

function TResourceRoutes.WithTrashed(const Actions: array of string): TResourceRoutes;
var
  L: TFPList;
  I: Integer;
begin
  if Length(Actions) = 0 then Exit(WithTrashed(['show', 'update']));
  L := Each(Actions);
  try
    for I := 0 to L.Count - 1 do TRoute(L[I]).WithTrashed;
  finally
    L.Free;
  end;
  Result := Self;
end;

{ ---------- TMiddlewareConfig ---------- }

class function TMiddlewareConfig.Spec(C: TMiddlewareClass; const Args: array of string): string;
var
  I: Integer;
begin
  Middlewares.Alias(C.ClassName, C);
  Result := C.ClassName;
  for I := 0 to High(Args) do
  begin
    if I = 0 then Result := Result + ':' else Result := Result + ',';
    Result := Result + Args[I];
  end;
end;

procedure TMiddlewareConfig.Alias(const Name: string; C: TMiddlewareClass);
var
  I: Integer;
begin
  for I := 0 to High(FAliases) do
    if FAliases[I].Name = Name then
    begin
      FAliases[I].Cls := C;
      Exit;
    end;
  SetLength(FAliases, Length(FAliases) + 1);
  FAliases[High(FAliases)].Name := Name;
  FAliases[High(FAliases)].Cls := C;
end;

function TMiddlewareConfig.Find(const Name: string): TMiddlewareClass;
var
  I: Integer;
begin
  for I := 0 to High(FAliases) do
    if FAliases[I].Name = Name then Exit(FAliases[I].Cls);
  Result := nil;
end;

procedure TMiddlewareConfig.Append(C: TMiddlewareClass);
begin
  Push(FGlobal, Spec(C, []));
end;

procedure TMiddlewareConfig.Append(const S: string);
begin
  Push(FGlobal, S);
end;

procedure TMiddlewareConfig.Prepend(C: TMiddlewareClass);
begin
  Insert(Spec(C, []), FGlobal, 0);
end;

procedure TMiddlewareConfig.Remove(C: TMiddlewareClass);
var
  I: Integer;
begin
  for I := High(FGlobal) downto 0 do
    if FGlobal[I] = C.ClassName then Delete(FGlobal, I, 1);
end;

procedure TMiddlewareConfig.Replace(Old, New: TMiddlewareClass);
var
  I: Integer;
begin
  for I := 0 to High(FGlobal) do
    if FGlobal[I] = Old.ClassName then FGlobal[I] := Spec(New, []);
end;

function TMiddlewareConfig.GroupIndex(const GroupName: string; MayCreate: Boolean): Integer;
begin
  for Result := 0 to High(FGroups) do
    if FGroups[Result].Name = GroupName then Exit;
  Result := -1;
  if not MayCreate then Exit;
  SetLength(FGroups, Length(FGroups) + 1);
  Result := High(FGroups);
  FGroups[Result].Name := GroupName;
end;

function TMiddlewareConfig.IsGroup(const Name: string): Boolean;
begin
  Result := GroupIndex(Name, False) >= 0;
end;

procedure TMiddlewareConfig.RememberModel(C: TClass);
begin
  if ModelByName(C.ClassName) <> nil then Exit;
  SetLength(FModels, Length(FModels) + 1);
  FModels[High(FModels)] := C;
end;

function TMiddlewareConfig.ModelByName(const AClassName: string): TClass;
var
  I: Integer;
begin
  for I := 0 to High(FModels) do
    if FModels[I].ClassNameIs(AClassName) then Exit(FModels[I]);
  Result := nil;
end;

procedure TMiddlewareConfig.Group(const GroupName: string; const Items: array of string);
var
  I: Integer;
begin
  I := GroupIndex(GroupName, True);
  FGroups[I].Items := nil;
  PushAll(FGroups[I].Items, Items);
end;

procedure TMiddlewareConfig.AppendToGroup(const GroupName: string; const Items: array of string);
var
  I: Integer;
begin
  I := GroupIndex(GroupName, True);
  PushAll(FGroups[I].Items, Items);
end;

procedure TMiddlewareConfig.PrependToGroup(const GroupName: string; const Items: array of string);
var
  I: Integer;
  L: TStringArray;
begin
  I := GroupIndex(GroupName, True);
  L := nil;
  PushAll(L, Items);
  PushAll(L, FGroups[I].Items);
  FGroups[I].Items := L;
end;

procedure TMiddlewareConfig.RemoveFromGroup(const GroupName: string; const Items: array of string);
var
  I, K: Integer;
begin
  I := GroupIndex(GroupName, False);
  if I < 0 then Exit;
  for K := High(FGroups[I].Items) downto 0 do
    if InList(FGroups[I].Items[K], Items) then Delete(FGroups[I].Items, K, 1);
end;

procedure TMiddlewareConfig.Api(const Items: array of string);
begin
  AppendToGroup('api', Items);
end;

procedure TMiddlewareConfig.Priority(const List: array of TMiddlewareClass);
var
  I: Integer;
begin
  FPriority := nil;
  for I := 0 to High(List) do AppendToPriorityList(List[I]);
end;

procedure TMiddlewareConfig.AppendToPriorityList(C: TMiddlewareClass);
begin
  SetLength(FPriority, Length(FPriority) + 1);
  FPriority[High(FPriority)] := C;
end;

procedure TMiddlewareConfig.PrependToPriorityList(Before, C: TMiddlewareClass);
var
  I: Integer;
begin
  for I := 0 to High(FPriority) do
    if FPriority[I] = Before then
    begin
      Insert(C, FPriority, I);
      Exit;
    end;
  AppendToPriorityList(C);
end;

procedure TMiddlewareConfig.ThrottleApi(const Limiter: string);
begin
  PrependToGroup('api', ['throttle:' + Limiter]);
end;

procedure TMiddlewareConfig.TrustProxies(const At: array of string);
begin
  SetTrustedProxies(At);
end;

procedure TMiddlewareConfig.TrimStringsExcept(const Fields: array of string);
begin
  PushAll(TrimExcept, Fields);
end;

function SplitArgs(const S: string; out Name: string): TStringArray;
var
  P: Integer;
begin
  Result := nil;
  P := Pos(':', S);
  if P = 0 then
  begin
    Name := S;
    Exit;
  end;
  Name := Copy(S, 1, P - 1);
  if P < Length(S) then Result := SplitBy(Copy(S, P + 1, MaxInt), ',');
end;

procedure TMiddlewareConfig.Expand(const Spec: string; var List: TMiddlewareSteps; Depth: Integer);
var
  I, G: Integer;
  Item: string;
  Step: TMiddlewareStep;
  Same: Boolean;
  K: Integer;
begin
  if Depth > 10 then raise ERouting.Create('Middleware group that contains itself: ' + Spec);
  G := GroupIndex(Spec, False);
  if G >= 0 then
  begin
    for Item in FGroups[G].Items do Expand(Item, List, Depth + 1);
    Exit;
  end;
  Step := Default(TMiddlewareStep);
  Step.Args := SplitArgs(Spec, Item);
  Step.Cls := Find(Item);
  if Step.Cls = nil then
    raise ERouting.CreateFmt('Middleware not registered: %s (use Middleware.Alias in bootstrap/app.pas)', [Item]);
  if not Step.Cls.Enabled(Step.Args) then Exit;
  { the same middleware with the same arguments runs only once }
  for I := 0 to High(List) do
  begin
    Same := (List[I].Cls = Step.Cls) and (Length(List[I].Args) = Length(Step.Args));
    if Same then
      for K := 0 to High(Step.Args) do Same := Same and (Step.Args[K] = List[I].Args[K]);
    if Same then Exit;
  end;
  if Step.Cls.InheritsFrom(TBeforeMiddleware) then Step.Before := TBeforeMiddlewareClass(Step.Cls)
  else Step.Plan := Container.PlanOf(Step.Cls);
  Step.Terminates := TerminateOf(Step.Cls) <> TerminateOf(TMiddleware);
  { Terminate needs the object }
  if Step.Terminates then
  begin
    Step.Before := nil;
    Step.Plan := Container.PlanOf(Step.Cls);
  end;
  SetLength(List, Length(List) + 1);
  List[High(List)] := Step;
end;

{ without arguments, removes all variants; with arguments, only the exact match }
procedure TMiddlewareConfig.Exclude(const Spec: string; var List: TMiddlewareSteps);
var
  I, G: Integer;
  Name, Item: string;
  C: TMiddlewareClass;
  Args: TStringArray;
begin
  G := GroupIndex(Spec, False);
  if G >= 0 then
  begin
    for Item in FGroups[G].Items do Exclude(Item, List);
    Exit;
  end;
  Args := SplitArgs(Spec, Name);
  C := Find(Name);
  if C = nil then raise ERouting.Create('WithoutMiddleware: middleware not registered: ' + Name);
  for I := High(List) downto 0 do
    if List[I].Cls.InheritsFrom(C) and
      ((Args = nil) or (TMiddlewareConfig.Spec(List[I].Cls, List[I].Args) = TMiddlewareConfig.Spec(List[I].Cls, Args))) then
      Delete(List, I, 1);
end;

{ middleware order: one that is in the priority list and appears
  too late moves before the first one that should come after it }
procedure TMiddlewareConfig.Sort(var List: TMiddlewareSteps);
var
  I, Last, LastRank, R: Integer;
  Step: TMiddlewareStep;
  Moved: Boolean;

  function Rank(C: TMiddlewareClass): Integer;
  begin
    for Result := 0 to High(FPriority) do
      if C.InheritsFrom(FPriority[Result]) then Exit;
    Result := -1;
  end;

begin
  repeat
    Moved := False;
    Last := -1;
    LastRank := -1;
    for I := 0 to High(List) do
    begin
      R := Rank(List[I].Cls);
      if R < 0 then Continue;
      if (Last >= 0) and (R < LastRank) then
      begin
        Step := List[I];
        Delete(List, I, 1);
        Insert(Step, List, Last);
        Moved := True;
        Break;
      end;
      Last := I;
      LastRank := R;
    end;
  until not Moved;
end;

{ ---------- TNode ---------- }

destructor TNode.Destroy;
var
  N: TNode;
begin
  for N in FKids do N.Free;
  FParam.Free;
  inherited Destroy;
end;

{ ---------- TRouter ---------- }

constructor TRouter.Create;

  function Special(Kind: TActionKind): TRoute;
  begin
    Result := TRoute.Create;
    Result.FAction.Kind := Kind;
    Result.FRequestClass := TRequest;
  end;

begin
  FRoot := TNode.Create;
  FNames := TFPHashList.Create;
  FKeep := TFPObjectList.Create(True);
  FPrototypes := TFPList.Create;
  FNotFound := Special(akNotFound);
  FNotAllowed := Special(akNotAllowed);
  FOptions := Special(akOptions);
end;

destructor TRouter.Destroy;
var
  R: TRoute;
  I: Integer;
begin
  for R in FRoutes do R.Free;
  FNotFound.Free;
  FNotAllowed.Free;
  FOptions.Free;
  FRoot.Free;
  FNames.Free;
  FKeep.Free;
  { born without a constructor, they die without a destructor }
  for I := 0 to FPrototypes.Count - 1 do TObject(FPrototypes[I]).FreeInstance;
  FPrototypes.Free;
  inherited Destroy;
end;

function TRouter.Count: Integer;
begin
  Result := Length(FRoutes);
end;

procedure TRouter.Forget(R: TRoute);
var
  I: Integer;
begin
  for I := High(FRoutes) downto 0 do
    if FRoutes[I] = R then
    begin
      System.Delete(FRoutes, I, 1);
      R.Free;
      Exit;
    end;
end;

function TRouter.RouteAt(I: Integer): TRoute;
begin
  Result := FRoutes[I];
end;

function TRouter.Register(Verbs: TVerbs; const Path: string; const Action: TRouteAction): TRoute;
var
  I: Integer;
  W: TWhere;
begin
  Result := TRoute.Create;
  SetLength(FRoutes, Length(FRoutes) + 1);
  FRoutes[High(FRoutes)] := Result;
  if vGet in Verbs then System.Include(Verbs, vHead);
  Result.FVerbs := Verbs;
  Result.FAction := Action;
  Result.FPath := JoinPath(FGroup.Prefix, Path);
  Result.FNamePrefix := FGroup.NamePrefix;
  Result.FDomain := FGroup.Domain;
  Result.FScoped := FGroup.Scoped;
  Result.FMiddleware := Copy(FGroup.Middleware);
  Result.FWithout := Copy(FGroup.Without);
  for I := 0 to High(FGroup.Wheres) do
  begin
    W := TWhere.Create(FGroup.Wheres[I].Param, wkRegex, FGroup.Wheres[I].Pattern, []);
    Result.AddWhere(W);
  end;
end;

function TRouter.NewRegistrar: TRouteRegistrar;
begin
  Result := TRouteRegistrar.Create;
  FKeep.Add(Result);
end;

function TRouter.Prefix(const S: string): TRouteRegistrar;
begin
  Result := NewRegistrar.Prefix(S);
end;

function TRouter.Name(const S: string): TRouteRegistrar;
begin
  Result := NewRegistrar.Name(S);
end;

function TRouter.Middleware(const S: string): TRouteRegistrar;
begin
  Result := NewRegistrar.Middleware(S);
end;

function TRouter.Middleware(const List: array of string): TRouteRegistrar;
begin
  Result := NewRegistrar.Middleware(List);
end;

function TRouter.Middleware(C: TMiddlewareClass): TRouteRegistrar;
begin
  Result := NewRegistrar.Middleware(C);
end;

function TRouter.WithoutMiddleware(const List: array of string): TRouteRegistrar;
begin
  Result := NewRegistrar.WithoutMiddleware(List);
end;

function TRouter.Domain(const S: string): TRouteRegistrar;
begin
  Result := NewRegistrar.Domain(S);
end;

function TRouter.ScopeBindings: TRouteRegistrar;
begin
  Result := NewRegistrar.ScopeBindings;
end;

procedure TRouter.Group(Proc: TRouteGroupProc);
begin
  GroupWith(Default(TGroupAttributes), Proc);
end;

procedure TRouter.GroupWith(const Attr: TGroupAttributes; Proc: TRouteGroupProc);
var
  Old: TGroupAttributes;
begin
  Old := FGroup;
  FGroup := MergeAttr(Old, Attr);
  try
    Proc();
  finally
    FGroup := Old;
  end;
end;

function TRouter.Prototype(C: TControllerClass): TController;
var
  I: Integer;
  Previous: TScope;
begin
  for I := 0 to FPrototypes.Count - 1 do
    if TObject(FPrototypes[I]).ClassType = C then Exit(TController(FPrototypes[I]));
  Previous := SwitchScope(nil);
  try
    Result := TController(C.NewInstance);
  finally
    SwitchScope(Previous);
  end;
  FPrototypes.Add(Result);
end;

generic function TRouter.Controller<T>: T;
begin
  Result := T(MakePrototype(T));
end;

function TRouter.MakePrototype(C: TControllerClass): TController;
begin
  Result := Prototype(C);
end;

function TRouter.ApiResource(const Resource: string; C: TResourceControllerClass): TResourceRoutes;
const
  { index before store etc.: the route:list order }
  Verb: array[0..4] of record Action: string; Verbs: TVerbs; end = (
    (Action: 'index'; Verbs: [vGet]), (Action: 'store'; Verbs: [vPost]), (Action: 'show'; Verbs: [vGet]),
    (Action: 'update'; Verbs: [vPut, vPatch]), (Action: 'destroy'; Verbs: [vDelete]));
var
  List: TResourceActions;
  I, K, N: Integer;
  M: TMethod;
  A: TRouteAction;
begin
  Result := TResourceRoutes.Create;
  FKeep.Add(Result);
  Result.FResource := CleanPath(Resource);
  Result.FAttr := MergeAttr(FGroup, Default(TGroupAttributes));
  Result.FSingleton := C.IsSingleton;
  Result.FController := C;
  if Result.FResource = '' then raise ERouting.Create('ApiResource without a name');
  if (C.ParentCount > 0) and (Pos('.', Resource) = 0) then
    raise ERouting.CreateFmt('ApiResource %s: %s expects a nested resource (''parents.children'')', [Resource, C.ClassName]);
  List := nil;
  TResourceController(Prototype(C)).Describe(List);
  for I := 0 to High(Verb) do
    for K := 0 to High(List) do
      if (List[K].Name = Verb[I].Action) and List[K].Overridden then
      begin
        M.Code := List[K].Code;
        M.Data := Prototype(C);
        A := MethodAction(M, List[K].Args);
        A.Name := List[K].Name;
        N := Length(Result.FItems);
        SetLength(Result.FItems, N + 1);
        Result.FItems[N].Action := List[K].Name;
        Result.FItems[N].Route := Register(Verb[I].Verbs, Resource, A);
      end;
  if Length(Result.FItems) = 0 then
    raise ERouting.CreateFmt('ApiResource %s: %s does not override any action', [Resource, C.ClassName]);
  Result.Rebuild;
end;

function TRouter.ApiSingleton(const Resource: string; C: TResourceControllerClass): TResourceRoutes;
begin
  if not C.IsSingleton then
    raise ERouting.CreateFmt('ApiSingleton %s: %s must inherit from TApiSingletonController', [Resource, C.ClassName]);
  Result := ApiResource(Resource, C);
end;

procedure TRouter.Pattern(const Param, Regex: string);
begin
  SetLength(FPatterns, Length(FPatterns) + 1);
  FPatterns[High(FPatterns)].Param := Param;
  FPatterns[High(FPatterns)].Pattern := Regex;
end;

procedure TRouter.Model(const Param: string; C: TBindableClass);
begin
  SetLength(FBinders, Length(FBinders) + 1);
  FBinders[High(FBinders)].Param := Param;
  FBinders[High(FBinders)].Cls := C;
end;

procedure TRouter.Bind(const Param: string; Func: TBindFunc);
begin
  SetLength(FBinders, Length(FBinders) + 1);
  FBinders[High(FBinders)].Param := Param;
  FBinders[High(FBinders)].Func := Func;
end;

function TRouter.FindByName(const RouteName: string): TRoute;
begin
  Result := TRoute(FNames.Find(RouteName));
end;

function TRouter.Has(const RouteName: string): Boolean;
begin
  Result := FindByName(RouteName) <> nil;
end;

{ ---- building ---- }

procedure TRouter.Insert(R: TRoute);
var
  Node, Kid, N: TNode;
  I: Integer;

  function SameRules(A, B: TRoute): Boolean;
  var
    X: Integer;
  begin
    if (Length(A.FChecks) <> Length(B.FChecks)) or (A.FDomain <> B.FDomain) then Exit(False);
    for X := 0 to High(A.FChecks) do
      if (A.FChecks[X] = nil) <> (B.FChecks[X] = nil) then Exit(False)
      else if (A.FChecks[X] <> nil) and ((A.FChecks[X].FKind <> B.FChecks[X].FKind) or
        (A.FChecks[X].FPattern <> B.FChecks[X].FPattern) or (A.FChecks[X].FKind = wkIn)) then Exit(False);
    Result := True;
  end;

  procedure Attach(Rest: Boolean);
  var
    X: Integer;
    Other: TRoute;
  begin
    if Rest then
    begin
      SetLength(Node.FRest, Length(Node.FRest) + 1);
      Node.FRest[High(Node.FRest)] := R;
      Exit;
    end;
    for X := 0 to High(Node.FRoutes) do
    begin
      Other := Node.FRoutes[X];
      if (Other.FVerbs * R.FVerbs <> []) and SameRules(Other, R) and
         { Any/Redirect after Get on the same path is allowed: the first one wins }
         (R.FVerbs <> AllVerbs) and (Other.FVerbs <> AllVerbs) then
        raise ERouting.CreateFmt('Duplicate route: %s /%s', [VerbList(Other.FVerbs * R.FVerbs), R.FPath]);
    end;
    SetLength(Node.FRoutes, Length(Node.FRoutes) + 1);
    Node.FRoutes[High(Node.FRoutes)] := R;
  end;

begin
  Node := FRoot;
  for I := 0 to High(R.FSegments) do
  begin
    if R.FSegments[I].Optional then Attach(False); { also matches without the parameter }
    if R.FSegments[I].IsRest then
    begin
      Attach(True);
      Exit;
    end;
    Kid := nil;
    if R.FSegments[I].IsParam then
    begin
      if Node.FParam = nil then Node.FParam := TNode.Create;
      Kid := Node.FParam;
    end
    else
    begin
      for N in Node.FKids do
        if N.FPart = R.FSegments[I].Text then Kid := N;
      if Kid = nil then
      begin
        Kid := TNode.Create;
        Kid.FPart := R.FSegments[I].Text;
        SetLength(Node.FKids, Length(Node.FKids) + 1);
        Node.FKids[High(Node.FKids)] := Kid;
      end;
    end;
    Node := Kid;
  end;
  Attach(False);
end;

procedure TRouter.CompileSteps(R: TRoute);
var
  Own, All: TMiddlewareSteps;
  S: string;
  I: Integer;
begin
  Own := nil;
  All := nil;
  for S in Config.FGlobal do Config.Expand(S, All, 0);
  for S in R.FMiddleware do Config.Expand(S, Own, 0);
  if R.FAction.Cls <> nil then
    for S in R.FAction.Cls.Middleware do Config.Expand(S, Own, 0);
  for S in R.FWithout do Config.Exclude(S, Own);
  Config.Sort(Own);
  I := Length(All);
  SetLength(All, I + Length(Own));
  while I < Length(All) do
  begin
    All[I] := Own[I - Length(All) + Length(Own)];
    Inc(I);
  end;
  R.FSteps := All;
end;

procedure TRouter.Prepare;
var
  R: TRoute;
begin
  FRoot.Free;
  FRoot := TNode.Create;
  FNames.Clear;
  Container.CheckAll;
  for R in FRoutes do
  begin
    if R.FRemoved then Continue;
    R.ParsePath;
    R.CompileArgs;
    if R.FAction.Cls <> nil then R.FPlan := Container.PlanOf(R.FAction.Cls);
    CompileSteps(R);
    Insert(R);
    if R.FName <> '' then
    begin
      if FNames.Find(R.FName) <> nil then
        raise ERouting.CreateFmt('Two routes named %s: /%s and /%s', [R.FName, TRoute(FNames.Find(R.FName)).FPath, R.FPath]);
      FNames.Add(R.FName, R);
    end;
  end;
  CompileSteps(FNotFound);
  CompileSteps(FNotAllowed);
  CompileSteps(FOptions);
end;

{ ---- matching: nothing here allocates memory, except for segments with %. The hot routines have no string
  variables or temporaries: each one would cost an exception frame per call ---- }

function TNode.FindEncoded(P: PChar; Len: Integer): TNode;
var
  D: string;
  I: Integer;
begin
  D := UrlDecode(P, Len, False);
  for I := 0 to High(FKids) do
    if FKids[I].FPart = D then Exit(FKids[I]);
  Result := nil;
end;

function HostOf(const M: TRouteMatch): TSlice;
begin
  { pointers to strings that the caller of Dispatch keeps alive }
  Result := RawHost(PAnsiString(@M.Headers)^, PAnsiString(@M.Ip)^);
end;

function TRouter.TryRoute(R: TRoute; Depth: Integer; V: TVerb; var M: TRouteMatch): Boolean;
var
  I: Integer;
begin
  for I := Depth to R.FPathParams - 1 do M.Values[I].P := nil; { missing optional parameters }
  if (R.FHostParts <> nil) and not R.MatchHost(HostOf(M), M.Values) then Exit(False);
  for I := 0 to High(R.FChecks) do
    if (R.FChecks[I] <> nil) and not R.FChecks[I].Test(M.Values[I]) then Exit(False);
  if not (V in R.FVerbs) then
  begin
    if not R.FFallback then M.Allowed := M.Allowed + R.FVerbs;
    Exit(False);
  end;
  M.Route := R;
  M.Count := Length(R.FParams);
  Result := True;
end;

function TRouter.Search(Node: TNode; P: PChar; Depth: Integer; V: TVerb; var M: TRouteMatch): Boolean;
var
  Start: PChar;
  I, Len: Integer;
  N: TNode;
begin
  if P = nil then Exit(False);
  if P^ = '/' then Inc(P);
  { a trailing slash does not change the route }
  Start := P;
  while Start^ = '/' do Inc(Start);
  if Start^ in [#0, '?', '#'] then
  begin
    for I := 0 to High(Node.FRoutes) do
      if TryRoute(Node.FRoutes[I], Depth, V, M) then Exit(True);
    Exit(False);
  end;
  Start := P;
  while not (P^ in [#0, '/', '?', '#']) do Inc(P);
  Len := P - Start;
  if Len > 0 then
  begin
    for I := 0 to High(Node.FKids) do
    begin
      N := Node.FKids[I];
      if (Length(N.FPart) = Len) and (N.FPart[1] = Start^) and
         (CompareByte(Pointer(N.FPart)^, Start^, Len) = 0) then
      begin
        if Search(N, P, Depth, V, M) then Exit(True);
        Break;
      end;
    end;
    { fixed segment written with %XX }
    if (Node.FKids <> nil) and (IndexByte(Start^, Len, Ord('%')) >= 0) then
    begin
      N := Node.FindEncoded(Start, Len);
      if (N <> nil) and Search(N, P, Depth, V, M) then Exit(True);
    end;
    if (Node.FParam <> nil) and (Depth < MaxParams) then
    begin
      M.Values[Depth].P := Start;
      M.Values[Depth].Len := Len;
      if Search(Node.FParam, P, Depth + 1, V, M) then Exit(True);
    end;
  end;
  for I := 0 to High(Node.FRest) do
  begin
    { the catch-all alternative does not hide a 405 }
    if Node.FRest[I].FFallback and (M.Allowed <> []) then Continue;
    while not (P^ in [#0, '?', '#']) do Inc(P);
    M.Values[Depth].P := Start;
    M.Values[Depth].Len := P - Start;
    if TryRoute(Node.FRest[I], Depth + 1, V, M) then Exit(True);
  end;
  Result := False;
end;

function ToResponse(Value: TObject; Request: TRequest): TResponse;
begin
  if Value = nil then Result := Response.NoContent
  else if Value is TResponse then Result := TResponse(Value)
  else if Value is TResponsable then Result := TResponsable(Value).ToResponse(Request)
  else if Value is TBindable then
  begin
    Result := Response.Json(Value, TBindable(Value).ResponseStatus);
    if TBindable(Value).ResponseHeaders <> '' then Result.AppendRawHeaders(TBindable(Value).ResponseHeaders);
  end
  else Result := Response.Json(Value);
end;

{ TRoutePipeline }

procedure RaiseNotAllowed(Request: TRequest);
var
  E: EMethodNotAllowed;
begin
  E := EMethodNotAllowed.Create(405, Trans('http.method_not_allowed',
    ['method', Request.Method, 'path', Request.Path, 'methods', VerbList(Request.Allowed)]));
  E.Headers := 'Allow: ' + VerbList(Request.Allowed);
  raise E;
end;

procedure RaiseNoResponse(M: TMiddleware);
begin
  raise ERouting.Create(M.ClassName + '.Handle returned nil');
end;

function TRoutePipeline.Advance(Request: TRequest; From: Integer): TResponse;
var
  Step: ^TMiddlewareStep;
  M: TMiddleware;
begin
  while From < Length(FRoute.FSteps) do
  begin
    Step := @FRoute.FSteps[From];
    Inc(From);
    if (SkipMiddleware <> nil) and SkipMiddleware(Step^.Cls) then Continue;
    if Step^.Before <> nil then
    begin
      Result := Step^.Before.Before(Request, Step^.Args);
      if Result <> nil then Exit;
      Continue;
    end;
    M := TMiddleware(Step^.Cls.Create);
    M.Attach(Self, From, Step^.Args);
    Container.Inject(M, Step^.Plan);
    if Step^.Terminates then
    begin
      SetLength(FDone, Length(FDone) + 1);
      FDone[High(FDone)] := M;
    end;
    Result := M.Handle(Request, @M.CallNext);
    if Result = nil then RaiseNoResponse(M);
    Exit;
  end;

  if FRoute.FAction.Kind = akNotAllowed then RaiseNotAllowed(Request);
  Result := FRoute.SubstituteBindings(Request);
  if Result <> nil then Exit;
  { after the middleware: without a login, validation never runs }
  if Request is TFormRequest then TFormRequest(Request).ValidateResolved;
  Result := ToResponse(FRoute.Execute(Request), Request);
end;

{ errors become a response here, not only at the end: that way outer middleware can still change it }
function TRoutePipeline.Run(Request: TRequest; From: Integer): TResponse;
begin
  try
    Result := Advance(Request, From);
  except
    on E: Exception do Result := Exceptions.Handle(E, Request);
  end;
end;

procedure TRoutePipeline.TerminateAll(Request: TRequest; Response: TResponse);
var
  I: Integer;
begin
  for I := 0 to High(FDone) do
    try
      FDone[I].Terminate(Request, Response);
    except
      on E: Exception do Exceptions.SafeReport(E);
    end;
end;

{ ---- execution ---- }

procedure TRouter.Dispatch(const Raw: TRawRequest; out D: TDispatched);
begin
  Dispatch(RawUtf8(Raw.Method), RawUtf8(Raw.Url), RawUtf8(Raw.Headers), RawUtf8(Raw.Content), RawUtf8(Raw.Ip), Raw.Https, Raw.User, D);
end;

procedure TRouter.Dispatch(const AMethod, AUrl, AHeaders, AContent, AIp: RawUtf8; Https: Boolean; User: TAuthenticatable; out D: TDispatched);
var
  M: TRouteMatch;
  V: TVerb;
  Known: Boolean;
  Pipe: TRoutePipeline;
  R: TRoute;
begin
  M.Route := nil;
  M.Count := 0;
  M.Allowed := [];
  M.Headers := Pointer(AHeaders);
  M.Ip := Pointer(AIp);
  Known := ParseVerb(PAnsiString(@AMethod)^, V);
  if not Known then
  begin
    { unknown verb: the lookup only tells which ones the route accepts }
    Search(FRoot, PChar(Pointer(AUrl)), 0, vGet, M);
    if M.Route <> nil then M.Allowed := M.Allowed + M.Route.FVerbs;
    M.Route := nil;
    M.Count := 0;
  end
  else
    Search(FRoot, PChar(Pointer(AUrl)), 0, V, M);
  R := M.Route;
  if R = nil then
    if M.Allowed = [] then R := FNotFound
    else if Known and (V = vOptions) then R := FOptions
    else R := FNotAllowed;

  D.Request := R.FRequestClass.Create;
  D.Request.Prepare(AMethod, AUrl, AHeaders, AContent, AIp, V, R, M.Values, M.Count, M.Allowed);
  D.Request.Context(Https, User);
  D.Previous := SwitchRequest(D.Request);
  D.Active := True;
  Pipe := TRoutePipeline.Create;
  Pipe.FRoute := R;
  D.Pipeline := Pipe;
  D.Response := Pipe.Run(D.Request, 0);
  if D.Request.ResponseHeaders <> '' then D.Response.AppendRawHeaders(D.Request.ResponseHeaders);
end;

class function TRouter.NeedsTerminate(const D: TDispatched): Boolean;
begin
  Result := D.Active and (TRoutePipeline(D.Pipeline).FDone <> nil);
end;

procedure TRouter.Finish(var D: TDispatched);
begin
  if not D.Active then Exit;
  D.Active := False;
  if TRoutePipeline(D.Pipeline).FDone = nil then
  begin
    SwitchRequest(D.Previous);
    Exit;
  end;
  try
    TRoutePipeline(D.Pipeline).TerminateAll(D.Request, D.Response);
  finally
    SwitchRequest(D.Previous);
  end;
end;

{ ---------- TUrlGenerator ---------- }

procedure TUrlGenerator.Configure(const Root: string; const Keys: array of string);
var
  I: Integer;
begin
  FRoot := Root;
  while (FRoot <> '') and (FRoot[Length(FRoot)] = '/') do SetLength(FRoot, Length(FRoot) - 1);
  FKeys := nil;
  for I := 0 to High(Keys) do
  begin
    if Keys[I] = '' then Continue;
    SetLength(FKeys, Length(FKeys) + 1);
    if Copy(Keys[I], 1, 7) = 'base64:' then
      FKeys[High(FKeys)] := Base64ToBin(RawUtf8(Copy(Keys[I], 8, MaxInt)))
    else
      FKeys[High(FKeys)] := RawByteString(Keys[I]);
    if Length(FKeys[High(FKeys)]) < 16 then
      raise ERouting.Create('APP_KEY is invalid or too short. Run: clermont key:generate');
  end;
end;

function TUrlGenerator.UrlTo(const Path: string): string;
begin
  if (Pos('://', Path) > 0) or (Copy(Path, 1, 2) = '//') then Exit(Path);
  if (Path = '') or (Path = '/') then Exit(FRoot);
  if Path[1] = '/' then Result := FRoot + Path else Result := FRoot + '/' + Path;
end;

function PairText(const V: TJsonValue): string;
begin
  if (V.AsObject <> nil) and (V.AsObject is TBindable) then Result := TBindable(V.AsObject).GetRouteKey
  else Result := V.AsText;
end;

function TUrlGenerator.Build(const RouteName: string; const Pairs: array of TJsonValue): string;
var
  R: TRoute;
  Used: array of Boolean;
  I, K: Integer;
  Seg: TSegment;
  Q, S: string;

  function Take(const Param: string; out Value: string): Boolean;
  var
    X: Integer;
  begin
    for X := 0 to High(Used) do
      if (Pairs[X * 2].AsText = Param) and not Pairs[X * 2 + 1].IsNull then
      begin
        Used[X] := True;
        Value := PairText(Pairs[X * 2 + 1]);
        Exit(True);
      end;
    Result := False;
  end;

begin
  if Odd(Length(Pairs)) then raise ERouting.Create('Url.Route expects pairs: parameter, value');
  R := Router.FindByName(RouteName);
  if R = nil then raise ERouting.CreateFmt('No route registered with the name: %s', [RouteName]);
  Used := nil;
  SetLength(Used, Length(Pairs) div 2);
  Result := '';
  for I := 0 to High(R.FSegments) do
  begin
    Seg := R.FSegments[I];
    if not Seg.IsParam then Result := Result + '/' + UrlEncode(Seg.Text)
    else if Take(Seg.Text, S) and (S <> '') then
    begin
      S := UrlEncode(S);
      if Seg.IsRest then S := StringReplace(S, '%2F', '/', [rfReplaceAll]);
      Result := Result + '/' + S;
    end
    else if not Seg.Optional then
      raise ERouting.CreateFmt('Url.Route(''%s''): missing parameter %s', [RouteName, Seg.Text])
    else Break;
  end;
  if Result = '' then Result := '/';
  if R.FDomain <> '' then
  begin
    S := R.FDomain;
    for K := R.FPathParams to High(R.FParams) do
    begin
      if not Take(R.FParams[K], Q) then
        raise ERouting.CreateFmt('Url.Route(''%s''): missing parameter %s', [RouteName, R.FParams[K]]);
      S := StringReplace(S, '{' + R.FParams[K] + '}', UrlEncode(Q), []);
    end;
    Result := Copy(FRoot, 1, Pos('://', FRoot) + 2) + S + Result;
  end;
  Q := '';
  for I := 0 to High(Used) do
    if not Used[I] and not Pairs[I * 2 + 1].IsNull then
    begin
      if Q = '' then Q := '?' else Q := Q + '&';
      Q := Q + UrlEncode(Pairs[I * 2].AsText) + '=' + UrlEncode(PairText(Pairs[I * 2 + 1]));
    end;
  Result := Result + Q;
end;

function TUrlGenerator.Path(const RouteName: string; const Pairs: array of TJsonValue): string;
begin
  Result := Build(RouteName, Pairs);
end;

function TUrlGenerator.Route(const RouteName: string): string;
begin
  Result := Route(RouteName, []);
end;

function TUrlGenerator.Route(const RouteName: string; const Pairs: array of TJsonValue): string;
begin
  Result := UrlTo(Build(RouteName, Pairs));
end;

function TUrlGenerator.Sign(const S: string; const Key: RawByteString): string;
var
  D: TSha256Digest;
begin
  HmacSha256(Key, RawByteString(S), D);
  Result := LowerCase(string(Sha256DigestToString(D)));
end;

function TUrlGenerator.Signed(const Url: string): string;
begin
  if FKeys = nil then raise ERouting.Create('Set APP_KEY to use signed URLs: clermont key:generate');
  Result := Url;
  if Pos('?', Url) = 0 then Result := Result + '?' else Result := Result + '&';
  Result := Result + 'signature=' + Sign(Url, FKeys[0]);
end;

procedure CheckReserved(const Pairs: array of TJsonValue);
var
  I: Integer;
begin
  for I := 0 to Length(Pairs) div 2 - 1 do
    if InList(Pairs[I * 2].AsText, ['signature', 'expires']) then
      raise ERouting.Create('signature and expires are reserved in signed URLs');
end;

function TUrlGenerator.SignedRoute(const RouteName: string; const Pairs: array of TJsonValue): string;
begin
  CheckReserved(Pairs);
  Result := Signed(Route(RouteName, Pairs));
end;

function TUrlGenerator.TemporarySignedRoute(const RouteName: string; ExpiresAt: TDateTime; const Pairs: array of TJsonValue): string;
var
  S: string;
begin
  CheckReserved(Pairs);
  S := Route(RouteName, Pairs);
  if Pos('?', S) = 0 then S := S + '?' else S := S + '&';
  Result := Signed(S + 'expires=' + IntToStr(DateTimeToUnix(LocalTimeToUniversal(ExpiresAt))));
end;

function TUrlGenerator.HasValidSignature(Request: TRequest; const Ignore: array of string): Boolean;
var
  Part, Name, Given, Base, Q, Expires: string;
  P, I, Signatures, Expirations: Integer;
  Limit: Int64;
  Valid: Boolean;
begin
  if FKeys = nil then raise ERouting.Create('Set APP_KEY to use signed URLs: clermont key:generate');
  Q := '';
  Given := '';
  Expires := '';
  Signatures := 0;
  Expirations := 0;
  if Request.QueryString <> '' then
    for Part in SplitBy(Request.QueryString, '&') do
    begin
      P := Pos('=', Part);
      if P = 0 then P := Length(Part) + 1;
      Name := UrlDecode(PChar(Part), P - 1, True);
      if Name = 'signature' then
      begin
        Given := Copy(Part, P + 1, MaxInt);
        Inc(Signatures);
        Continue;
      end;
      if Name = 'expires' then
      begin
        Expires := Copy(Part, P + 1, MaxInt);
        Inc(Expirations);
      end
      else if InList(Name, Ignore) then Continue;
      if Q = '' then Q := '?' else Q := Q + '&';
      Q := Q + Part;
    end;
  { repeated: no way to know which one counts }
  if (Signatures <> 1) or (Expirations > 1) then Exit(False);
  { uses app.url, not the Host header, which the client controls. Custom domain: the one from the route }
  Base := FRoot;
  if (Request.CurrentRoute is TRoute) and (TRoute(Request.CurrentRoute).FDomain <> '') then
    Base := Copy(FRoot, 1, Pos('://', FRoot) + 2) + Request.Host;
  if Request.Path = '/' then Base := UrlTo('/') else Base := Base + '/' + Request.Path;
  Valid := False;
  for I := 0 to High(FKeys) do
    if SafeEquals(Sign(Base + Q, FKeys[I]), LowerCase(Given)) then Valid := True;
  if not Valid then Exit(False);
  if Expirations = 0 then Exit(True);
  Result := TryStrToInt64(Expires, Limit) and (Limit > DateTimeToUnix(LocalTimeToUniversal(Now)));
end;

initialization
  Config := TMiddlewareConfig.Create;
  Router := TRouter.Create;
  Urls := TUrlGenerator.Create;

finalization
  Router.Free;
  Urls.Free;
  Config.Free;

end.
