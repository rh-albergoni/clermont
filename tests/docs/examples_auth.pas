{ The examples from docs/en/authentication.md, tokens.md, authorization.md and passwords.md, compiled and run }
program examples_auth;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring,{$endif}
  SysUtils, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Config, Clermont.Db, Clermont.Db.Driver, Clermont.Orm, Clermont.Http, Clermont.Routing, Clermont.RateLimiter, Clermont.App,
  Clermont.Throttle, Clermont.Encryption, Clermont.Mail, Clermont.Auth, Clermont.Auth.Core, Clermont.Gate, Clermont.ApiTokens, Clermont.Jwt, Clermont.Passwords, authkit;

type
  { ---- authorization.md ---- }
  TOrderPolicy = class(TPolicy<TUser, TOrder>)
  public
    procedure Before(User: TUser; const Ability: string; var Access: TAccessResponse); override;
    function ViewAny(User: TUser): TAccessResponse; override;
    function View(User: TUser; Order: TOrder): TAccessResponse; override;
    function New(User: TUser): TAccessResponse; override;
    function Update(User: TUser; Order: TOrder): TAccessResponse; override;
    procedure Abilities; override;
    function Publish(User: TUser; Order: TOrder): TAccessResponse;
    function Move(User: TUser; Order: TOrder; const Args: TGateArgs): TAccessResponse;
  end;

  TOrderController = class(TApiController<TOrder, TRequest, TRequest>)
  public
    function Index(Request: TRequest): TObject; override;
    function Show(Order: TOrder): TObject; override;
  end;

  TAccountController = class(TController)
  public
    function Login(Request: TLoginRequest): TObject;
    function Logout(Request: TRequest): TObject;
    function Me(Request: TRequest): TObject;
    function Publish(Order: TOrder): TObject;
    function LoginJwt(Request: TRequest): TObject;
    function RenewJwt(Request: TRequest): TObject;
  end;

  { ---- authentication.md: custom provider ---- }
  TDirectory = class(TUserProvider)
  public
    function RetrieveById(const Id: string): TAuthenticatable; override;
    function RetrieveByCredentials(const Credentials: TCredentials): TAuthenticatable; override;
    function GetAuthIdentifier(User: TAuthenticatable): string; override;
    function GetAuthPassword(User: TAuthenticatable): string; override;
    function Handles(User: TAuthenticatable): Boolean; override;
  end;

procedure TOrderPolicy.Before(User: TUser; const Ability: string; var Access: TAccessResponse);
begin
  if User.Admin then Access := True;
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
end;

function TOrderPolicy.Publish(User: TUser; Order: TOrder): TAccessResponse;
begin
  if User.Id = Order.UserId then Result := True else Result := Deny('This order is not yours.');
end;

function TOrderPolicy.Move(User: TUser; Order: TOrder; const Args: TGateArgs): TAccessResponse;
begin
  Result := Args[1].Int <> 7;
end;

function TOrderController.Index(Request: TRequest): TObject;
begin
  Result := TOrder.Where('user_id', Auth.Id).Get;
end;

function TOrderController.Show(Order: TOrder): TObject;
begin
  Result := Order;
end;

function TAccountController.Login(Request: TLoginRequest): TObject;
var
  User: TUser;
begin
  Request.Authenticate;
  User := Auth.User<TUser>;
  Result := Obj(['token', User.CreateToken('mobile', ['orders:read']).PlainTextToken]);
end;

function TAccountController.Logout(Request: TRequest): TObject;
begin
  Request.User.CurrentAccessToken.Delete;
  Result := nil;
end;

function TAccountController.Me(Request: TRequest): TObject;
begin
  Result := Request.User<TUser>;
end;

function TAccountController.Publish(Order: TOrder): TObject;
begin
  Authorize('publish', Order);
  Result := Order;
end;

function TAccountController.LoginJwt(Request: TRequest): TObject;
var
  Token: string;
begin
  Token := Jwt.Attempt(['email', Request.Input('email'), 'password', Request.Input('password')]);
  if Token = '' then Abort(401);
  Result := Jwt.TokenResponse(Token);
end;

function TAccountController.RenewJwt(Request: TRequest): TObject;
begin
  Result := Jwt.TokenResponse(Jwt.Refresh(Request.BearerToken));
end;

function TDirectory.RetrieveById(const Id: string): TAuthenticatable;
begin
  Result := TCustomer.Find(Id);
end;

function TDirectory.RetrieveByCredentials(const Credentials: TCredentials): TAuthenticatable;
begin
  Result := TCustomer.Where('email', Credentials[0].Value).First;
end;

function TDirectory.GetAuthIdentifier(User: TAuthenticatable): string;
begin
  Result := IntToStr(TCustomer(User).Id);
end;

function TDirectory.GetAuthPassword(User: TAuthenticatable): string;
begin
  Result := TCustomer(User).Password;
end;

function TDirectory.Handles(User: TAuthenticatable): Boolean;
begin
  Result := User is TCustomer;
end;

function ByKey(Request: TRequest): TAuthenticatable;
begin
  Result := nil;
  if Request.HasHeader('X-Api-Key') then Result := TUser.Where('api_token', Sha256Hex(Request.Header('X-Api-Key'))).First;
end;

function ViewReport(User: TUser): Boolean;
begin
  Result := User.Admin;
end;

function ScreenAddress(User: TAuthenticatable; const Token: string): string;
begin
  Result := 'https://app.example.com/new-password?code=' + Token;
end;

procedure Routes;
var
  Account: TAccountController;
begin
  Account := Route.Controller<TAccountController>;
  Route.Post<TLoginRequest>('/login', Account.Login).Middleware('throttle:30,1,login');
  Route.Get('/me', Account.Me).Middleware('auth:tokens');
  Route.Post('/logout', Account.Logout).Middleware('auth:tokens');
  Route.Get('/reading', Account.Me).Middleware(['auth:tokens', 'abilities:orders:read']);
  Route.Get('/key', Account.Me).Middleware('auth:key');
  Route.Get<TOrder>('/orders/{order}/publish', Account.Publish).Middleware('auth');
  Route.Get<TOrder>('/orders/{order}/direct', Account.Publish).Middleware('auth').Can('update', 'order');
  Route.ApiResource('orders', TOrderController).Middleware('auth').AuthorizeResource(TOrder);
  Route.Post('/jwt/login', Account.LoginJwt);
  Route.Post('/jwt/renew', Account.RenewJwt);
  Route.Get('/jwt/me', Account.Me).Middleware('auth:jwt');
end;

procedure Execute;
var
  Anna: TUser;
  Order: TOrder;
  Reply: TResponse;
  Token: string;
  Response: TAccessResponse;
begin
  Anna := NewUser('anna@x.com');
  Order := TOrder.New(['user_id', Anna.Id, 'title', 'a']);
  Token := Field(Ask('POST', '/api/login', '', '{"email":"anna@x.com","password":"secret"}'), 'token');
  Check('login and me', Field(Ask('GET', '/api/me', Token), 'email') = 'anna@x.com');
  Check('ability', Ask('GET', '/api/reading', Token).Status = 200);
  Db.Execute('UPDATE a_users SET api_token = ? WHERE email = ?', [Sha256Hex('anna-key'), 'anna@x.com']);
  Check('ViaRequest', App.Handle('GET', '/api/key', '', ['X-Api-Key', 'anna-key']).Status = 200);
  Check('  a wrong key or the email does not get in', (App.Handle('GET', '/api/key', '', ['X-Api-Key', 'anna@x.com']).Status = 401) and
    (App.Handle('GET', '/api/key', '', ['X-Api-Key', '']).Status = 401));
  Check('resource', (Ask('GET', '/api/orders', Token).Status = 200) and (Ask('GET', '/api/orders/' + IntToStr(Order.Id), Token).Status = 200));
  Check('Authorize', Ask('GET', '/api/orders/' + IntToStr(Order.Id) + '/publish', Token).Status = 200);
  Check('Can', Ask('GET', '/api/orders/' + IntToStr(Order.Id) + '/direct', Token).Status = 200);
  Reply := Ask('POST', '/api/jwt/login', '', '{"email":"anna@x.com","password":"secret"}');
  Reply := Ask('POST', '/api/jwt/renew', Field(Reply, 'access_token'));
  Check('jwt', Ask('GET', '/api/jwt/me', Field(Reply, 'access_token')).Status = 200);
  Check('logout', (Ask('POST', '/api/logout', Token).Status = 204) and (Ask('GET', '/api/me', Token).Status = 401));
  TCustomer.New(['email', 'dir@x.com', 'password', Anna.Password]);
  Check('custom provider', Auth.Guard('directory').Validate(['email', 'dir@x.com', 'password', 'secret']));

  Auth.SetUser(Anna);
  Response := Gate.Inspect('update', Order);
  Check('Gate', Response.Allowed and Gate.Denies('view-report') and Anna.Can('move', [Order, 3]) and Anna.Can('create', TOrder) and
    Gate.ForUser(Anna).Allows('update', Order));
  Auth.Logout;

  ApiTokens.ActingAs(Anna, ['orders:read']);
  Check('ActingAs', Ask('GET', '/api/reading').Status = 200);
  Check('forgot password', Password.SendResetLink(['email', 'anna@x.com']) = psResetLinkSent);
end;

begin
  Prepare;
  Config.Put('auth.guards.key.driver', 'key');
  Config.Put('auth.guards.jwt.driver', 'jwt');
  Config.Put('auth.guards.jwt.provider', 'users');
  Config.Put('auth.providers.directory.driver', 'directory');
  Config.Put('auth.guards.directory.driver', 'basic');
  Config.Put('auth.guards.directory.provider', 'directory');
  Config.Put('jwt.secret', '0123456789abcdef0123456789abcdef');
  Auth.ViaRequest('key', ByKey);
  Auth.ExtendProvider('directory', TDirectory);
  Gate.Policy(TOrder, TOrderPolicy);
  Gate.Define<TUser>('view-report', ViewReport);
  ResetUrlUsing := ScreenAddress;
  App.WithRouting(Routes);
  App.Boot;
  Mail.Fake;
  BeginScope;
  Execute;
  EndScope;
  Mail.Unfake;
  Finish;
end.
