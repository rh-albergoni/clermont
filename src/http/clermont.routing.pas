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
    function Invoke(ARequest: TRequest): TObject; virtual;
    { middleware for all actions: Result := ['auth:tokens'] }
    class function Middleware: TStringArray; virtual;
    property Request: TRequest read FRequest;
  end;
  TControllerClass = class of TController;

  TAction = function(Request: TRequest): TObject of object;
  TPlainAction = function(Request: TRequest): TObject;
  generic TAction1<A> = function(First: A): TObject of object;
  generic TAction2<A, B> = function(First: A; Second: B): TObject of object;
  generic TAction3<A, B, C> = function(First: A; Second: B; Third: C): TObject of object;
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
    function Index(ARequest: TRequest): TObject; virtual;
    function Store(AStore: TStore): TObject; virtual;
    function Show(Model: TModel): TObject; virtual;
    function Update(AUpdate: TUpdate; Model: TModel): TObject; virtual;
    { deletes; the route is named x.destroy }
    function Delete(Model: TModel): TObject; virtual;
    procedure Describe(var List: TResourceActions); override;
  end;

  { Resource inside another: Route.ApiResource('customers.addresses', ...) }
  generic TNestedApiController<TParent, TModel, TStore, TUpdate: TObject> = class(TResourceController)
  public
    function Index(ARequest: TRequest; Parent: TParent): TObject; virtual;
    function Store(AStore: TStore; Parent: TParent): TObject; virtual;
    function Show(Parent: TParent; Model: TModel): TObject; virtual;
    function Update(AUpdate: TUpdate; Parent: TParent; Model: TModel): TObject; virtual;
    function Delete(Parent: TParent; Model: TModel): TObject; virtual;
    procedure Describe(var List: TResourceActions); override;
    class function ParentCount: Integer; override;
  end;

  { Single resource, with no id in the URL (profile, settings): Route.ApiSingleton('profile', ...) }
  generic TApiSingletonController<TStore, TUpdate: TObject> = class(TResourceController)
  public
    function Show(ARequest: TRequest): TObject; virtual;
    function Store(AStore: TStore): TObject; virtual;
    function Update(AUpdate: TUpdate): TObject; virtual;
    function Delete(ARequest: TRequest): TObject; virtual;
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
    function TestText(Cursor: PChar; Len: Integer): Boolean;
  public
    constructor Create(const Param: string; Kind: TWhereKind; const Pattern: string; const List: array of string);
    destructor Destroy; override;
    function Test(const Slice: TSlice): Boolean;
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
    procedure AddWhere(Condition: TWhere);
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
    function Name(const Text: string): TRoute;
    { 'auth', 'throttle:60,1', group name }
    function Middleware(const Text: string): TRoute; overload;
    function Middleware(const List: array of string): TRoute; overload;
    function Middleware(AMiddleware: TMiddlewareClass): TRoute; overload;
    function Middleware(AMiddleware: TMiddlewareClass; const Args: array of string): TRoute; overload;
    function WithoutMiddleware(const List: array of string): TRoute; overload;
    function WithoutMiddleware(AMiddleware: TMiddlewareClass): TRoute; overload;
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
    function Domain(const Text: string): TRoute;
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
    function Typed(Verbs: TVerbs; const Path: string; const Method: TMethod; const Args: array of TClass): TRoute;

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

    function ApiResource(const Resource: string; Controller: TResourceControllerClass): TResourceRoutes; virtual; abstract;
    function ApiSingleton(const Resource: string; Controller: TResourceControllerClass): TResourceRoutes; virtual; abstract;
  end;

  { Result of Route.Prefix(...), Route.Middleware(...) etc. }
  TRouteRegistrar = class(TRouteMethods)
  private
    FAttr: TGroupAttributes;
  public
    function Register(Verbs: TVerbs; const Path: string; const Action: TRouteAction): TRoute; override;
    function Prefix(const Text: string): TRouteRegistrar;
    { name prefix: 'admin.' }
    function Name(const Text: string): TRouteRegistrar;
    function Middleware(const Text: string): TRouteRegistrar; overload;
    function Middleware(const List: array of string): TRouteRegistrar; overload;
    function Middleware(AMiddleware: TMiddlewareClass): TRouteRegistrar; overload;
    function WithoutMiddleware(const List: array of string): TRouteRegistrar;
    { 'api.example.com' or '{account}.example.com' }
    function Domain(const Text: string): TRouteRegistrar;
    function Where(const Param, Pattern: string): TRouteRegistrar;
    function ScopeBindings: TRouteRegistrar;
    { Proc registers the group's routes }
    procedure Group(Proc: TRouteGroupProc);
    function ApiResource(const Resource: string; Controller: TResourceControllerClass): TResourceRoutes; override;
    function ApiSingleton(const Resource: string; Controller: TResourceControllerClass): TResourceRoutes; override;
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
    function Middleware(const Name: string): TResourceRoutes; overload;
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
    procedure Alias(const Name: string; Middleware: TMiddlewareClass);
    function Find(const Name: string): TMiddlewareClass;
    { text that represents the class in the lists }
    class function Spec(Middleware: TMiddlewareClass; const Args: array of string): string;
    { ---- global: run on every request, even those that return 404 ---- }
    procedure Append(Middleware: TMiddlewareClass); overload;
    procedure Append(const Text: string); overload;
    procedure Prepend(Middleware: TMiddlewareClass);
    procedure Remove(Middleware: TMiddlewareClass);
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
    procedure AppendToPriorityList(Middleware: TMiddlewareClass);
    { goes right before Before; if that is not in the list, at the end }
    procedure PrependToPriorityList(Before, Middleware: TMiddlewareClass);
    { limits the api group: ThrottleApi uses the 'api' limiter; ThrottleApi('60,1') also works }
    procedure ThrottleApi(const Limiter: string = 'api');
    { IPs or ranges of the proxies, or '*' }
    procedure TrustProxies(const At: array of string);
    { fields that must not be trimmed, besides passwords }
    procedure TrimStringsExcept(const Fields: array of string);
    function IsGroup(const Name: string): Boolean;
    { class used in .Can('create', TX): the middleware list only stores the name }
    procedure RememberModel(ClassRef: TClass);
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
    function FindEncoded(Cursor: PChar; Len: Integer): TNode;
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
    function Search(Node: TNode; Cursor: PChar; Depth: Integer; Verb: TVerb; var RouteMatch: TRouteMatch): Boolean;
    function TryRoute(Route: TRoute; Depth: Integer; Verb: TVerb; var RouteMatch: TRouteMatch): Boolean;
    procedure Insert(Route: TRoute);
    procedure CompileSteps(Route: TRoute);
    function NewRegistrar: TRouteRegistrar;
    function Prototype(AController: TControllerClass): TController;
    procedure GroupWith(const Attr: TGroupAttributes; Proc: TRouteGroupProc);
  public
    constructor Create;
    destructor Destroy; override;
    function Register(Verbs: TVerbs; const Path: string; const Action: TRouteAction): TRoute; override;
    function Prefix(const Text: string): TRouteRegistrar;
    function Name(const Text: string): TRouteRegistrar;
    function Middleware(const Text: string): TRouteRegistrar; overload;
    function Middleware(const List: array of string): TRouteRegistrar; overload;
    function Middleware(AMiddleware: TMiddlewareClass): TRouteRegistrar; overload;
    function WithoutMiddleware(const List: array of string): TRouteRegistrar;
    function Domain(const Text: string): TRouteRegistrar;
    function ScopeBindings: TRouteRegistrar;
    procedure Group(Proc: TRouteGroupProc);
    { Object used only to point to the methods: Controller := Route.Controller<TStatusController>;
      Route.Get('/status', Controller.Index). The constructor does not run; each request creates a new one }
    generic function Controller<T: TController>: T;
    function MakePrototype(AController: TControllerClass): TController;
    function ApiResource(const Resource: string; AController: TResourceControllerClass): TResourceRoutes; override;
    function ApiSingleton(const Resource: string; AController: TResourceControllerClass): TResourceRoutes; override;
    { rule for every parameter with this name }
    procedure Pattern(const Param, Regex: string);
    { binds the parameter to the model in any route; read it with Request.Model<TUser>('user') }
    procedure Model(const Param: string; Bindable: TBindableClass);
    procedure Bind(const Param: string; Func: TBindFunc);
    function Has(const RouteName: string): Boolean;
    function FindByName(const RouteName: string): TRoute;

    { at boot: builds the tree, resolves middleware and reports errors. Can be repeated }
    procedure Prepare;
    { Runs it. Requires an open scope; the response lives in it }
    procedure Dispatch(const Raw: TRawRequest; out Dispatched: TDispatched); overload;
    { used by the server: no copies }
    procedure Dispatch(const AMethod, AUrl, AHeaders, AContent, AIp: RawUtf8; Https: Boolean; User: TAuthenticatable; out Dispatched: TDispatched); overload;
    { runs the Terminate methods, if any }
    procedure Finish(var Dispatched: TDispatched);
    class function NeedsTerminate(const Dispatched: TDispatched): Boolean;
    function Count: Integer;
    function RouteAt(Index: Integer): TRoute;
    { removes a registered route (tests). Call Prepare afterwards }
    procedure Forget(Route: TRoute);
  end;

  { ---- URLs ---- }
  TUrlGenerator = class
  private
    FRoot: string;
    FKeys: array of RawByteString;
    function Build(const RouteName: string; const Pairs: array of TJsonValue): string;
    function Sign(const Text: string; const Key: RawByteString): string;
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
  SkipMiddleware: function(Middleware: TMiddlewareClass): Boolean = nil;

function Route: TRouter;
function Url: TUrlGenerator;
function Middlewares: TMiddlewareConfig;

{ applies the conversion rule for the controller's return value }
function ToResponse(Value: TObject; Request: TRequest): TResponse;
{ 'customers' -> 'customer'; simple suffix rules }
function Singular(const Text: string): string;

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

procedure Push(var Items: TStringArray; const Text: string);
begin
  SetLength(Items, Length(Items) + 1);
  Items[High(Items)] := Text;
end;

procedure PushAll(var Items: TStringArray; const List: array of string);
var
  I: Integer;
begin
  for I := 0 to High(List) do Push(Items, List[I]);
end;

function InList(const Text: string; const List: array of string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(List) do
    if CompareText(List[I], Text) = 0 then Exit(True);
  Result := False;
end;

{ no leading, trailing or repeated slashes }
function CleanPath(const Text: string): string;
var
  Character: Char;
begin
  Result := '';
  for Character in Text do
    if (Character <> '/') or ((Result <> '') and (Result[Length(Result)] <> '/')) then Result := Result + Character;
  if (Result <> '') and (Result[Length(Result)] = '/') then SetLength(Result, Length(Result) - 1);
end;

function JoinPath(const Left, Right: string): string;
begin
  Result := CleanPath(Left + '/' + Right);
end;

function SplitBy(const Text: string; Sep: Char): TStringArray;
var
  I, Start: Integer;
begin
  Result := nil;
  Start := 1;
  for I := 1 to Length(Text) + 1 do
    if (I > Length(Text)) or (Text[I] = Sep) then
    begin
      Push(Result, Copy(Text, Start, I - Start));
      Start := I + 1;
    end;
end;

{ address of a class's virtual method, without creating an object: all it takes is something whose
  first field points to the VMT }
function TerminateOf(Middleware: TMiddlewareClass): CodePointer;
type
  TTerminate = procedure(Request: TRequest; Response: TResponse) of object;
var
  Fake: Pointer;
  Terminating: TTerminate;
begin
  Fake := Pointer(Middleware);
  Terminating := @TMiddleware(@Fake).Terminate;
  Result := TMethod(Terminating).Code;
end;

function Singular(const Text: string): string;

  function Ends(const Suffix: string): Boolean;
  begin
    Result := (Length(Text) > Length(Suffix) + 1) and (Copy(Text, Length(Text) - Length(Suffix) + 1, MaxInt) = Suffix);
  end;

  function Cut(Count: Integer; const Add: string): string;
  begin
    Result := Copy(Text, 1, Length(Text) - Count) + Add;
  end;

begin
  if Ends('ies') then Result := Cut(3, 'y')                        { categories }
  else if Ends('sses') or Ends('shes') or Ends('ches') or Ends('xes') then Result := Cut(2, '')
  else if Ends('ss') or Ends('us') or Ends('is') then Result := Text  { address, status, analysis }
  else if Ends('s') then Result := Cut(1, '')
  else Result := Text;
end;

function VerbsOf(const Methods: array of string): TVerbs;
var
  I: Integer;
  Verb: TVerb;
begin
  Result := [];
  for I := 0 to High(Methods) do
  begin
    if not ParseVerb(UpperCase(Methods[I]), Verb) then raise ERouting.Create('Unknown HTTP verb: ' + Methods[I]);
    Include(Result, Verb);
  end;
end;

{$i clermont.routing.controllers.inc}
{$i clermont.routing.route.inc}
{$i clermont.routing.groups.inc}
{$i clermont.routing.resources.inc}
{$i clermont.routing.middleware.inc}
{$i clermont.routing.router.inc}
{$i clermont.routing.url.inc}

initialization
  Config := TMiddlewareConfig.Create;
  Router := TRouter.Create;
  Urls := TUrlGenerator.Create;

finalization
  Router.Free;
  Urls.Free;
  Config.Free;

end.
