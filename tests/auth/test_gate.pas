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
    function Index(R: TRequest): TObject; override;
    function Store(R: TRequest): TObject; override;
    function Show(P: TOrder): TObject; override;
    function Update(R: TRequest; P: TOrder): TObject; override;
    function Delete(P: TOrder): TObject; override;
  end;

  { no policy of its own: uses the TOrder one }
  TChildOrder = class(TOrder);

  TOtherController = class(TController)
  public
    function Publish(P: TOrder): TObject;
    function ByUser(R: TRequest; P: TOrder): TObject;
    function Rule(R: TRequest): TObject;
    function Nothing(R: TRequest): TObject;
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

function TOrderController.Index(R: TRequest): TObject; begin Result := Obj(['action', 'index']); end;
function TOrderController.Store(R: TRequest): TObject; begin Result := Obj(['action', 'store']); end;
function TOrderController.Show(P: TOrder): TObject; begin Result := P; end;
function TOrderController.Update(R: TRequest; P: TOrder): TObject; begin Result := P; end;
function TOrderController.Delete(P: TOrder): TObject; begin Result := nil; end;

function TOtherController.Publish(P: TOrder): TObject;
begin
  Authorize('publish', P);
  Result := P;
end;

function TOtherController.ByUser(R: TRequest; P: TOrder): TObject;
begin
  Result := Obj(['update', R.User.Can('update', P), 'cannot', R.User.Cannot('update', P), 'create', R.User.Can('create', TOrder),
    'move5', R.User.Can('move', [P, 5]), 'move50', R.User.Can('move', [P, 50]), 'any', R.User.CanAny(['update', 'move'], [P, 1])]);
end;

function TOtherController.Rule(R: TRequest): TObject;
begin
  Result := R.Validate(['category', 'required|can:use-category']);
end;

function TOtherController.Nothing(R: TRequest): TObject;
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
  O: TOtherController;
begin
  O := Route.Controller<TOtherController>;
  Route.ApiResource('orders', TOrderController).Middleware('auth').AuthorizeResource(TOrder);
  Route.Get<TOrder>('/orders/{order}/publish', O.Publish).Middleware('auth');
  Route.Get<TRequest, TOrder>('/orders/{order}/can', O.ByUser).Middleware('auth');
  Route.Get<TOrder>('/direct/{order}', O.Publish).Can('update', 'order').Middleware('auth');
  Route.Get('/create', O.Nothing).Can('create', TOrder);
  Route.Get('/create-child', O.Nothing).Can('create', TChildOrder);
  Route.Get('/report', O.Nothing).Can('view-report');
  Route.Get('/wrong/{x}', O.Nothing).Middleware('can:update,y');
  Route.Get('/nomodel/{x}', O.Nothing).Middleware('can:update,x');
  Route.Post('/rule', O.Rule).Middleware('auth');
end;

function Status(const Method, Url, Token: string): Integer;
begin
  Result := Ask(Method, Url, Token).Status;
end;

procedure Direct;
var
  Anna, Beth, Boss: TUser;
  My, Hers: TOrder;
  R: TAccessResponse;
begin
  Anna := TUser.Where('email', 'anna@x.com').First;
  Beth := TUser.Where('email', 'beth@x.com').First;
  Boss := TUser.Where('email', 'boss@x.com').First;
  My := TOrder.New(['user_id', Anna.Id, 'title', 'my']);
  Hers := TOrder.New(['user_id', Beth.Id, 'title', 'hers']);

  T('a guest is always denied', Gate.Denies('update', My) and Gate.Denies('view-report') and Gate.Denies('without-type'));
  T('guest when the policy allows it', Gate.Allows('peek', TOrder));
  T('guest when the gate allows it', Gate.Allows('publicView'));
  Auth.SetUser(Anna);
  T('policy: owner', Gate.Allows('update', My) and Gate.Denies('update', Hers));
  T('policy: class', Gate.Allows('create', TOrder) and Gate.Allows('viewAny', TOrder) and Gate.Allows('view-any', TOrder));
  T('a method not overridden denies', Gate.Denies('delete', My) and Gate.Denies('forceDelete', My));
  T('an unknown ability denies', Gate.Denies('fly') and Gate.Denies('fly', My));
  T('custom ability', Gate.Allows('publish', My));
  R := Gate.Inspect('publish', Hers);
  T('Inspect brings the message and the code', R.Denied and (R.Message = 'This order is not yours.') and (R.Code = 'owner'));
  T('extra arguments and injection in the policy', Gate.Allows('move', [My, 10]) and Gate.Denies('move', [My, 11]));
  T('typed define', Gate.Allows('edit', My) and Gate.Denies('edit', Hers));
  T('policy beats the gate, and the gate covers what the policy lacks', Gate.Allows('only-in-gate', My));
  T('Any, None, Check', Gate.Any(['delete', 'update'], [My]) and Gate.None(['delete', 'fly'], [My]) and
    Gate.Check(['update', 'publish'], [My]) and not Gate.Check(['update', 'delete'], [My]) and not Gate.Check([], [My]));
  T('ForUser', Gate.ForUser(Beth).Allows('update', Hers) and Gate.ForUser(nil).Denies('update', Hers) and (Auth.User = Anna));
  T('policy Before', Gate.ForUser(Boss).Allows('update', Hers) and Gate.ForUser(Boss).Allows('publish', Hers));
  T('policy Before does not invent abilities', Gate.ForUser(Boss).Denies('fly', Hers));
  T('Gate.Before allows and blocks', Gate.ForUser(NewUser('super@x.com')).Allows('fly') and
    Gate.ForUser(NewUser('banned@x.com')).Denies('publicView'));
  R := Gate.Inspect('nested', Hers);
  T('Authorize inside a gate becomes the response', R.Denied and (R.Status = 402) and (R.Message = 'pay'));
  T('Gate.After', Entries > 20, IntToStr(Entries));
  T('a nil model denies', Gate.Denies('update', TOrder(nil)));

  try
    Gate.Authorize('with-reason', Hers);
    T('DenyWithStatus', False);
  except
    on E: EAuthorization do T('DenyWithStatus', (E.Status = 402) and (E.Message = 'pay'));
  end;
  try
    Gate.Allows('update', TOrder);
    T('class where the object is needed', False);
  except
    on E: EGate do T('class where the object is needed', True);
  end;
  try
    Gate.Allows('edit', Beth);
    T('object of another class', False);
  except
    on E: EGate do T('object of another class', True);
  end;
  try
    Gate.ForUser(TCustomer.Create).Allows('update', My);
    T('user of another class does not pass', False);
  except
    on E: EGate do T('user of another class does not pass', True);
  end;
  try
    Gate.Policy(TUser, TOrderPolicy);
    T('policy on the wrong model', False);
  except
    on E: EGate do T('policy on the wrong model', True);
  end;
  try
    Gate.AllowIf(False, 'x');
    T('AllowIf', False);
  except
    on E: EAuthorization do T('AllowIf', E.Status = 403);
  end;
  Auth.Logout;
end;

procedure Http_;
var
  Anna, Beth: TUser;
  A, B, My, Hers: string;
  R: TResponse;
begin
  Anna := TUser.Where('email', 'anna@x.com').First;
  Beth := TUser.Where('email', 'beth@x.com').First;
  A := Anna.CreateToken('t').PlainTextToken;
  B := Beth.CreateToken('t').PlainTextToken;
  My := IntToStr(TOrder.New(['user_id', Anna.Id, 'title', 'm']).Id);
  Hers := IntToStr(TOrder.New(['user_id', Beth.Id, 'title', 'd']).Id);
  T('Can with a child class uses the parent policy', (Status('GET', '/api/create-child', A) = Status('GET', '/api/create', A)) and (Status('GET', '/api/create-child', A) < 300),
    IntToStr(Status('GET', '/api/create-child', A)));
  T('resource: guest 401', Status('GET', '/api/orders', '') = 401);
  T('resource: index and store', (Status('GET', '/api/orders', A) = 200) and (Status('POST', '/api/orders', A) = 200));
  T('resource: show by the owner', Status('GET', '/api/orders/' + My, A) = 200);
  R := Ask('GET', '/api/orders/' + Hers, A);
  T('show from another owner = 404', (R.Status = 404), R.Content);
  T('same as the 404 of one that does not exist', StringReplace(R.Content, Hers, 'N', []) =
    StringReplace(Ask('GET', '/api/orders/98765', A).Content, '98765', 'N', []), R.Content);
  R := Ask('PUT', '/api/orders/' + Hers, A, '{}');
  T('403 in the expected format', (R.Status = 403) and (R.Content = '{"message":"You are not allowed to do this."}'), R.Content);
  T('update by the owner', Status('PUT', '/api/orders/' + My, A) = 200);
  T('destroy without a method in the policy', Status('DELETE', '/api/orders/' + My, A) = 403);
  R := Ask('GET', '/api/orders/' + My + '/publish', B);
  T('Authorize in the controller, with a message', (R.Status = 403) and (Field(R, 'message') = 'This order is not yours.'), R.Content);
  T('Authorize in the controller passes', Status('GET', '/api/orders/' + My + '/publish', A) = 200);
  R := Ask('GET', '/api/orders/' + Hers + '/can', A);
  T('User.Can', R.Content = '{"update":false,"cannot":true,"create":true,"move5":true,"move50":false,"any":true}', R.Content);
  T('Route.Can before auth in the list: the order is fixed', (Status('GET', '/api/direct/' + My, A) = 200) and
    (Status('GET', '/api/direct/' + My, B) = 403) and (Status('GET', '/api/direct/' + My, '') = 401));
  T('Route.Can with a class', (Status('GET', '/api/create', A) = 204) and (Status('GET', '/api/create', '') = 403));
  T('Route.Can without a model', Status('GET', '/api/report', A) = 403);
  T('wrong parameter in can does not allow', Status('GET', '/api/wrong/1', A) = 500);
  T('parameter without a bound model does not allow', Status('GET', '/api/nomodel/1', A) = 403);
  T('can rule', (Ask('POST', '/api/rule', A, '{"category":7}').Status = 200) and
    (Field(Ask('POST', '/api/rule', A, '{"category":8}'), 'errors.category.0') = 'You are not allowed to use this value in category.'));
end;

procedure Measurement;
const
  N = 20000;
var
  U: TUser;
  P: TOrder;
  I: Integer;
  D: Int64;
begin
  U := TUser.Where('email', 'anna@x.com').First;
  P := TOrder.New(['user_id', U.Id, 'title', 'x']);
  D := Micros;
  for I := 1 to N do
  begin
    BeginScope;
    U.Can('update', P);
    EndScope;
  end;
  D := Micros - D;
  WriteLn('      User.Can with a policy: ', D * 1000 div N, ' ns');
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
