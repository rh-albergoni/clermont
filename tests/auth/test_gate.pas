{ Gate, policies, Can/Authorize in the controller, can middleware, AuthorizeResource and the can rule }
program test_gate;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring,{$endif}
  Classes, SysUtils, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Container, Clermont.Config, Clermont.Http, Clermont.Routing, Clermont.App, Clermont.Auth, Clermont.Auth.Core,
  Clermont.Gate, Clermont.ApiTokens, authkit;

type
  { dependency injected into the policy }
  TPlan = class(TService)
  public
    function Allow(Total: Int64): Boolean;
  end;

  TOrderPolicy = class(TPolicy<TUser, TOrder>)
  private
    FPlan: TPlan;
  public
    procedure Before(User: TUser; const Ability: string; var Access: TAccessResponse); override;
    function AllowsGuests(const Ability: string): Boolean; override;
    function ViewAny(User: TUser): TAccessResponse; override;
    function View(User: TUser; Order: TOrder): TAccessResponse; override;
    function New(User: TUser): TAccessResponse; override;
    function Update(User: TUser; Order: TOrder): TAccessResponse; override;
    procedure Abilities; override;
    function Publish(User: TUser; Order: TOrder): TAccessResponse;
    function Move(User: TUser; Order: TOrder; const Args: TGateArgs): TAccessResponse;
    function Peek(User: TUser): TAccessResponse;
  published
    property Plan: TPlan read FPlan write FPlan;
  end;

  TOrderController = class(TApiController<TOrder, TRequest, TRequest>)
  public
    function Index(ARequest: TRequest): TObject; override;
    function Store(ARequest: TRequest): TObject; override;
    function Show(Order: TOrder): TObject; override;
    function Update(ARequest: TRequest; Order: TOrder): TObject; override;
    function Delete(Order: TOrder): TObject; override;
  end;

  { no policy of its own: uses the TOrder one }
  TChildOrder = class(TOrder);

  TOtherController = class(TController)
  public
    function Publish(Order: TOrder): TObject;
    function ByUser(ARequest: TRequest; Order: TOrder): TObject;
    function Rule(ARequest: TRequest): TObject;
    function Nothing(ARequest: TRequest): TObject;
  end;

function TPlan.Allow(Total: Int64): Boolean;
begin
  Result := Total <= 10;
end;

procedure TOrderPolicy.Before(User: TUser; const Ability: string; var Access: TAccessResponse);
begin
  if User.Admin then Access := True;
end;

function TOrderPolicy.AllowsGuests(const Ability: string): Boolean;
begin
  Result := Ability = 'peek';
end;

function TOrderPolicy.ViewAny(User: TUser): TAccessResponse;
begin
  Result := True;
end;

function TOrderPolicy.View(User: TUser; Order: TOrder): TAccessResponse;
begin
  if User.Id = Order.UserId then Result := Allow else Result := DenyAsNotFound;
end;

function TOrderPolicy.New(User: TUser): TAccessResponse;
begin
  Result := User.Active;
end;

function TOrderPolicy.Update(User: TUser; Order: TOrder): TAccessResponse;
begin
  Result := User.Id = Order.UserId;
end;

procedure TOrderPolicy.Abilities;
begin
  Ability('publish', Publish);
  Ability('move', Move);
  Ability('peek', Peek);
end;

function TOrderPolicy.Publish(User: TUser; Order: TOrder): TAccessResponse;
begin
  if User.Id = Order.UserId then Result := True else Result := Deny('This order is not yours.', 'owner');
end;

function TOrderPolicy.Move(User: TUser; Order: TOrder; const Args: TGateArgs): TAccessResponse;
begin
  Result := Plan.Allow(Args[1].Int);
end;

function TOrderPolicy.Peek(User: TUser): TAccessResponse;
begin
  Result := User = nil;
end;

function TOrderController.Index(ARequest: TRequest): TObject; begin Result := Obj(['action', 'index']); end;
function TOrderController.Store(ARequest: TRequest): TObject; begin Result := Obj(['action', 'store']); end;
function TOrderController.Show(Order: TOrder): TObject; begin Result := Order; end;
function TOrderController.Update(ARequest: TRequest; Order: TOrder): TObject; begin Result := Order; end;
function TOrderController.Delete(Order: TOrder): TObject; begin Result := nil; end;

function TOtherController.Publish(Order: TOrder): TObject;
begin
  Authorize('publish', Order);
  Result := Order;
end;

function TOtherController.ByUser(ARequest: TRequest; Order: TOrder): TObject;
begin
  Result := Obj(['update', ARequest.User.Can('update', Order), 'cannot', ARequest.User.Cannot('update', Order), 'create', ARequest.User.Can('create', TOrder),
    'move5', ARequest.User.Can('move', [Order, 5]), 'move50', ARequest.User.Can('move', [Order, 50]), 'any', ARequest.User.CanAny(['update', 'move'], [Order, 1])]);
end;

function TOtherController.Rule(ARequest: TRequest): TObject;
begin
  Result := ARequest.Validate(['category', 'required|can:use-category']);
end;

function TOtherController.Nothing(ARequest: TRequest): TObject;
begin
  Result := nil;
end;

{ ---- gates with a function ---- }
function ViewReport(User: TUser): Boolean;
begin
  Result := User.Admin;
end;

function Edit(User: TUser; Order: TOrder): Boolean;
begin
  Result := User.Id = Order.UserId;
end;

function EditWithReason(User: TUser; Order: TOrder): TAccessResponse;
begin
  if User.Id = Order.UserId then Result := True else Result := TAccessResponse.DenyWithStatus(402, 'pay');
end;

function WithoutType(User: TAuthenticatable): Boolean;
begin
  Result := User <> nil;
end;

function PublicView(User: TAuthenticatable): Boolean;
begin
  Result := True;
end;

function UseCategory(User: TAuthenticatable; const Args: TGateArgs): TAccessResponse;
begin
  Result := Args[0].Text = '7';
end;

function Nested(User: TAuthenticatable; const Args: TGateArgs): TAccessResponse;
begin
  Gate.Authorize('with-reason', Args[0].Obj);
  Result := True;
end;

var
  Entries: Integer = 0;

procedure SuperUser(User: TAuthenticatable; const Ability: string; const Args: TGateArgs; var Access: TAccessResponse);
begin
  if TUser(User).Email = 'super@x.com' then Access := True;
  if TUser(User).Email = 'banned@x.com' then Access := False;
end;

procedure Entry(User: TAuthenticatable; const Ability: string; const Args: TGateArgs; const Access: TAccessResponse);
begin
  Inc(Entries);
end;

procedure Routes;
var
  Controller: TOtherController;
begin
  Controller := Route.Controller<TOtherController>;
  Route.ApiResource('orders', TOrderController).Middleware('auth').AuthorizeResource(TOrder);
  Route.Get<TOrder>('/orders/{order}/publish', Controller.Publish).Middleware('auth');
  Route.Get<TRequest, TOrder>('/orders/{order}/can', Controller.ByUser).Middleware('auth');
  Route.Get<TOrder>('/direct/{order}', Controller.Publish).Can('update', 'order').Middleware('auth');
  Route.Get('/create', Controller.Nothing).Can('create', TOrder);
  Route.Get('/create-child', Controller.Nothing).Can('create', TChildOrder);
  Route.Get('/report', Controller.Nothing).Can('view-report');
  Route.Get('/wrong/{x}', Controller.Nothing).Middleware('can:update,y');
  Route.Get('/nomodel/{x}', Controller.Nothing).Middleware('can:update,x');
  Route.Post('/rule', Controller.Rule).Middleware('auth');
end;

function Status(const Method, Url, Token: string): Integer;
begin
  Result := Ask(Method, Url, Token).Status;
end;

procedure Direct;
var
  Anna, Beth, Boss: TUser;
  My, Hers: TOrder;
  Access: TAccessResponse;
begin
  Anna := TUser.Where('email', 'anna@x.com').First;
  Beth := TUser.Where('email', 'beth@x.com').First;
  Boss := TUser.Where('email', 'boss@x.com').First;
  My := TOrder.New(['user_id', Anna.Id, 'title', 'my']);
  Hers := TOrder.New(['user_id', Beth.Id, 'title', 'hers']);

  Check('a guest is always denied', Gate.Denies('update', My) and Gate.Denies('view-report') and Gate.Denies('without-type'));
  Check('guest when the policy allows it', Gate.Allows('peek', TOrder));
  Check('guest when the gate allows it', Gate.Allows('publicView'));
  Auth.SetUser(Anna);
  Check('policy: owner', Gate.Allows('update', My) and Gate.Denies('update', Hers));
  Check('policy: class', Gate.Allows('create', TOrder) and Gate.Allows('viewAny', TOrder) and Gate.Allows('view-any', TOrder));
  Check('a method not overridden denies', Gate.Denies('delete', My) and Gate.Denies('forceDelete', My));
  Check('an unknown ability denies', Gate.Denies('fly') and Gate.Denies('fly', My));
  Check('custom ability', Gate.Allows('publish', My));
  Access := Gate.Inspect('publish', Hers);
  Check('Inspect brings the message and the code', Access.Denied and (Access.Message = 'This order is not yours.') and (Access.Code = 'owner'));
  Check('extra arguments and injection in the policy', Gate.Allows('move', [My, 10]) and Gate.Denies('move', [My, 11]));
  Check('typed define', Gate.Allows('edit', My) and Gate.Denies('edit', Hers));
  Check('policy beats the gate, and the gate covers what the policy lacks', Gate.Allows('only-in-gate', My));
  Check('Any, None, Check', Gate.Any(['delete', 'update'], [My]) and Gate.None(['delete', 'fly'], [My]) and
    Gate.Check(['update', 'publish'], [My]) and not Gate.Check(['update', 'delete'], [My]) and not Gate.Check([], [My]));
  Check('ForUser', Gate.ForUser(Beth).Allows('update', Hers) and Gate.ForUser(nil).Denies('update', Hers) and (Auth.User = Anna));
  Check('policy Before', Gate.ForUser(Boss).Allows('update', Hers) and Gate.ForUser(Boss).Allows('publish', Hers));
  Check('policy Before does not invent abilities', Gate.ForUser(Boss).Denies('fly', Hers));
  Check('Gate.Before allows and blocks', Gate.ForUser(NewUser('super@x.com')).Allows('fly') and
    Gate.ForUser(NewUser('banned@x.com')).Denies('publicView'));
  Access := Gate.Inspect('nested', Hers);
  Check('Authorize inside a gate becomes the response', Access.Denied and (Access.Status = 402) and (Access.Message = 'pay'));
  Check('Gate.After', Entries > 20, IntToStr(Entries));
  Check('a nil model denies', Gate.Denies('update', TOrder(nil)));

  try
    Gate.Authorize('with-reason', Hers);
    Check('DenyWithStatus', False);
  except
    on E: EAuthorization do Check('DenyWithStatus', (E.Status = 402) and (E.Message = 'pay'));
  end;
  try
    Gate.Allows('update', TOrder);
    Check('class where the object is needed', False);
  except
    on E: EGate do Check('class where the object is needed', True);
  end;
  try
    Gate.Allows('edit', Beth);
    Check('object of another class', False);
  except
    on E: EGate do Check('object of another class', True);
  end;
  try
    Gate.ForUser(TCustomer.Create).Allows('update', My);
    Check('user of another class does not pass', False);
  except
    on E: EGate do Check('user of another class does not pass', True);
  end;
  try
    Gate.Policy(TUser, TOrderPolicy);
    Check('policy on the wrong model', False);
  except
    on E: EGate do Check('policy on the wrong model', True);
  end;
  try
    Gate.AllowIf(False, 'x');
    Check('AllowIf', False);
  except
    on E: EAuthorization do Check('AllowIf', E.Status = 403);
  end;
  Auth.Logout;
end;

procedure Http_;
var
  Anna, Beth: TUser;
  Left, Right, My, Hers: string;
  Response: TResponse;
begin
  Anna := TUser.Where('email', 'anna@x.com').First;
  Beth := TUser.Where('email', 'beth@x.com').First;
  Left := Anna.CreateToken('t').PlainTextToken;
  Right := Beth.CreateToken('t').PlainTextToken;
  My := IntToStr(TOrder.New(['user_id', Anna.Id, 'title', 'm']).Id);
  Hers := IntToStr(TOrder.New(['user_id', Beth.Id, 'title', 'd']).Id);
  Check('Can with a child class uses the parent policy', (Status('GET', '/api/create-child', Left) = Status('GET', '/api/create', Left)) and (Status('GET', '/api/create-child', Left) < 300),
    IntToStr(Status('GET', '/api/create-child', Left)));
  Check('resource: guest 401', Status('GET', '/api/orders', '') = 401);
  Check('resource: index and store', (Status('GET', '/api/orders', Left) = 200) and (Status('POST', '/api/orders', Left) = 200));
  Check('resource: show by the owner', Status('GET', '/api/orders/' + My, Left) = 200);
  Response := Ask('GET', '/api/orders/' + Hers, Left);
  Check('show from another owner = 404', (Response.Status = 404), Response.Content);
  Check('same as the 404 of one that does not exist', StringReplace(Response.Content, Hers, 'N', []) =
    StringReplace(Ask('GET', '/api/orders/98765', Left).Content, '98765', 'N', []), Response.Content);
  Response := Ask('PUT', '/api/orders/' + Hers, Left, '{}');
  Check('403 in the expected format', (Response.Status = 403) and (Response.Content = '{"message":"You are not allowed to do this."}'), Response.Content);
  Check('update by the owner', Status('PUT', '/api/orders/' + My, Left) = 200);
  Check('destroy without a method in the policy', Status('DELETE', '/api/orders/' + My, Left) = 403);
  Response := Ask('GET', '/api/orders/' + My + '/publish', Right);
  Check('Authorize in the controller, with a message', (Response.Status = 403) and (Field(Response, 'message') = 'This order is not yours.'), Response.Content);
  Check('Authorize in the controller passes', Status('GET', '/api/orders/' + My + '/publish', Left) = 200);
  Response := Ask('GET', '/api/orders/' + Hers + '/can', Left);
  Check('User.Can', Response.Content = '{"update":false,"cannot":true,"create":true,"move5":true,"move50":false,"any":true}', Response.Content);
  Check('Route.Can before auth in the list: the order is fixed', (Status('GET', '/api/direct/' + My, Left) = 200) and
    (Status('GET', '/api/direct/' + My, Right) = 403) and (Status('GET', '/api/direct/' + My, '') = 401));
  Check('Route.Can with a class', (Status('GET', '/api/create', Left) = 204) and (Status('GET', '/api/create', '') = 403));
  Check('Route.Can without a model', Status('GET', '/api/report', Left) = 403);
  Check('wrong parameter in can does not allow', Status('GET', '/api/wrong/1', Left) = 500);
  Check('parameter without a bound model does not allow', Status('GET', '/api/nomodel/1', Left) = 403);
  Check('can rule', (Ask('POST', '/api/rule', Left, '{"category":7}').Status = 200) and
    (Field(Ask('POST', '/api/rule', Left, '{"category":8}'), 'errors.category.0') = 'You are not allowed to use this value in category.'));
end;

procedure Measurement;
const
  Value = 20000;
var
  User: TUser;
  Order: TOrder;
  I: Integer;
  Days: Int64;
begin
  User := TUser.Where('email', 'anna@x.com').First;
  Order := TOrder.New(['user_id', User.Id, 'title', 'x']);
  Days := Micros;
  for I := 1 to Value do
  begin
    BeginScope;
    User.Can('update', Order);
    EndScope;
  end;
  Days := Micros - Days;
  WriteLn('      User.Can with a policy: ', Days * 1000 div Value, ' ns');
end;

begin
  Prepare;
  App.Scoped(TPlan);
  Gate.Policy(TOrder, TOrderPolicy);
  Gate.Define<TUser>('view-report', ViewReport);
  Gate.Define<TUser, TOrder>('edit', Edit);
  Gate.Define<TUser, TOrder>('only-in-gate', Edit);
  Gate.DefineAccess<TUser, TOrder>('with-reason', EditWithReason);
  Gate.Define('without-type', WithoutType);
  Gate.Define('publicView', PublicView).AllowGuests;
  Gate.Define('use-category', UseCategory);
  Gate.Define('nested', Nested);
  Gate.Before(SuperUser);
  Gate.After(Entry);
  App.WithRouting(Routes);
  App.Boot;
  BeginScope;
  NewUser('anna@x.com');
  NewUser('beth@x.com');
  NewUser('boss@x.com').ForceFill(['admin', True]).Save;
  Direct;
  EndScope;
  BeginScope;
  Http_;
  EndScope;
  BeginScope;
  Measurement;
  EndScope;
  Finish;
end.
