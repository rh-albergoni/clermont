{ Security review of authentication: only what the other tests did not cover }
program test_auth_rev;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring,{$endif}
  Classes, SysUtils, DateUtils, mormot.core.os, Clermont.Scope, Clermont.Json, Clermont.Nullable, Clermont.Contracts, Clermont.Config, Clermont.Http, Clermont.Routing, Clermont.App,
  Clermont.Db, Clermont.Db.Driver, Clermont.Orm, Clermont.Hash, Clermont.Cache, Clermont.RateLimiter, Clermont.Encryption, Clermont.Mail, Clermont.Auth, Clermont.Auth.Core, Clermont.Auth.Orm,
  Clermont.Gate, Clermont.ApiTokens, Clermont.Jwt, Clermont.Passwords, Clermont.HttpClient, authkit;

type
  { model with soft delete }
  TAccount = class;
  TAccount = class(TModel<TAccount>)
  private
    FId: Int64;
    FEmail, FPassword: string;
    FEmailVerifiedAt: TDateTime;
    FDeletedAt: TNullable<TDateTime>;
  protected
    class procedure Configure(Model: TModelInfo); override;
  public
    property DeletedAt: TNullable<TDateTime> read FDeletedAt write FDeletedAt;
  published
    property Id: Int64 read FId write FId;
    property Email: string read FEmail write FEmail;
    property Password: string read FPassword write FPassword;
    { as in the skeleton model: a plain TDateTime }
    property EmailVerifiedAt: TDateTime read FEmailVerifiedAt write FEmailVerifiedAt;
  end;

  TOrderPolicy = class(TPolicy<TUser, TOrder>)
  end;

  { nested resource: the parent is the user's own row }
  TOwner = class;
  TOwner = class(TModel<TOwner>)
  private
    FId: Int64;
  protected
    class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
  end;
  TOwnerPolicy = class(TPolicy<TUser, TOwner>)
  public
    function View(User: TUser; Owner: TOwner): TAccessResponse; override;
  end;
  { child policy that allows everything: the parent is what blocks }
  TItem = class;
  TItem = class(TOrder)
  end;
  TItemPolicy = class(TPolicy<TUser, TItem>)
  public
    function ViewAny(User: TUser): TAccessResponse; override;
    function View(User: TUser; Item: TItem): TAccessResponse; override;
    function New(User: TUser): TAccessResponse; override;
  end;
  TItemController = class(TNestedApiController<TOwner, TItem, TRequest, TRequest>)
  public
    function Index(ARequest: TRequest; Owner: TOwner): TObject; override;
    function Store(ARequest: TRequest; Owner: TOwner): TObject; override;
    function Show(Owner: TOwner; Item: TItem): TObject; override;
  end;

  TOrderController = class(TApiController<TOrder, TRequest, TRequest>)
  public
    function Index(ARequest: TRequest): TObject; override;
    function Store(ARequest: TRequest): TObject; override;
    function Show(Order: TOrder): TObject; override;
    function Update(ARequest: TRequest; Order: TOrder): TObject; override;
    function Delete(Order: TOrder): TObject; override;
  end;

  TAfterResponse = class(TMiddleware)
  public
    function Handle(Request: TRequest; Next: TNext): TResponse; override;
    procedure Terminate(Request: TRequest; Response: TResponse); override;
  end;

  TNewPasswordRequest = class(TFormRequest)
  protected
    function Rules: TStringArray; override;
  end;

  TCtl = class(TController)
  public
    function Who(ARequest: TRequest): TObject;
    function Explode(ARequest: TRequest): TObject;
    function Flow(ARequest: TRequest): TObject;
    function MyIp(ARequest: TRequest): TObject;
    function LogIn(LoginRequest: TLoginRequest): TObject;
    function NewPassword(PasswordRequest: TNewPasswordRequest): TObject;
  end;

  TCustomer2 = class(TThread)
  public
    Port: Word;
    Anna, Beth: string;
    AnnaId, BethId: string;
    Seed, Errors: Integer;
    procedure Execute; override;
  end;

var
  { Terminate runs after the response: counts how many times it saw the wrong user }
  WrongFinish, RightEnd: LongInt;

class procedure TAccount.Configure(Model: TModelInfo);
begin
  Model.Table('a_accounts');
  Model.Unguarded;
  Model.Hidden(['password']);
  Model.Cast('password', 'hashed');
  Model.WithoutTimestamps;
  Model.Nullable<TDateTime>('DeletedAt', TAccount(nil).FDeletedAt);
  Model.SoftDeletes;
end;

class procedure TOwner.Configure(Model: TModelInfo);
begin
  Model.Table('a_users');
  Model.HasMany('Items', TItem).ForeignKey('user_id');
end;

function TOwnerPolicy.View(User: TUser; Owner: TOwner): TAccessResponse; begin Result := User.Id = Owner.Id; end;
function TItemPolicy.ViewAny(User: TUser): TAccessResponse; begin Result := True; end;
function TItemPolicy.View(User: TUser; Item: TItem): TAccessResponse; begin Result := True; end;
function TItemPolicy.New(User: TUser): TAccessResponse; begin Result := True; end;
function TItemController.Index(ARequest: TRequest; Owner: TOwner): TObject; begin Result := Obj(['a', 'index']); end;
function TItemController.Store(ARequest: TRequest; Owner: TOwner): TObject; begin Result := Obj(['a', 'store']); end;
function TItemController.Show(Owner: TOwner; Item: TItem): TObject; begin Result := Obj(['a', 'show']); end;

function TOrderController.Index(ARequest: TRequest): TObject; begin Result := Obj(['a', 'index']); end;
function TOrderController.Store(ARequest: TRequest): TObject; begin Result := Obj(['a', 'store']); end;
function TOrderController.Show(Order: TOrder): TObject; begin Result := Obj(['a', 'show']); end;
function TOrderController.Update(ARequest: TRequest; Order: TOrder): TObject; begin Result := Obj(['a', 'update']); end;
function TOrderController.Delete(Order: TOrder): TObject; begin Result := Obj(['a', 'delete']); end;

function TAfterResponse.Handle(Request: TRequest; Next: TNext): TResponse;
begin
  Result := Next(Request);
end;

procedure TAfterResponse.Terminate(Request: TRequest; Response: TResponse);
var
  Has: Boolean;
begin
  Has := Auth.User <> nil;
  if Has = (Request.BearerToken <> '') then InterlockedIncrement(RightEnd) else InterlockedIncrement(WrongFinish);
end;

function TNewPasswordRequest.Rules: TStringArray;
begin
  Result := ['password', 'required|string|min:8|bcrypt'];
end;

function TCtl.Who(ARequest: TRequest): TObject; begin Result := Obj(['id', Auth.Key]); end;
function TCtl.Explode(ARequest: TRequest): TObject; begin raise Exception.Create('blew up with ' + Auth.Key); Result := nil; end;
function TCtl.Flow(ARequest: TRequest): TObject; begin Result := Response.Stream(TStringStream.Create('{"id":"' + Auth.Key + '"}'), 'application/json'); end;
function TCtl.MyIp(ARequest: TRequest): TObject; begin Result := Obj(['ip', ARequest.Ip]); end;
function TCtl.LogIn(LoginRequest: TLoginRequest): TObject; begin Result := Obj(['ok', LoginRequest.Authenticate <> nil]); end;
function TCtl.NewPassword(PasswordRequest: TNewPasswordRequest): TObject;
begin
  Result := Obj(['hash', Copy(Hash.Make(PasswordRequest.Input('password')), 1, 4)]);
end;

procedure Routes;
var
  Controller: TCtl;
begin
  Controller := Route.Controller<TCtl>;
  Route.Get('/who', Controller.Who).Middleware(TAfterResponse);
  Route.Get('/explode', Controller.Explode).Middleware(['auth:tokens']).Middleware(TAfterResponse);
  Route.Get('/flow', Controller.Flow).Middleware('auth:tokens');
  Route.Get('/protected', Controller.Who).Middleware('auth:tokens');
  Route.Get('/accounts', Controller.Who).Middleware('auth:accounts');
  Route.Get('/jwt-accounts', Controller.Who).Middleware('auth:jwtaccounts');
  Route.Get('/ip', Controller.MyIp);
  Route.Post<TLoginRequest>('/logIn', Controller.LogIn);
  Route.Post<TNewPasswordRequest>('/new-password', Controller.NewPassword);
  Route.Get('/email/verify/{id}/{hash}', Controller.Who).Name('verification.verify');
  Route.ApiResource('orders', TOrderController).AuthorizeResource(TOrder).Middleware('auth:tokens');
  Route.ApiResource('owners.items', TItemController).Scoped([]).AuthorizeResource(TItem).Middleware(['can:view,owner', 'auth:tokens']);
end;

{ outside the api group: no "bindings" in the list }
procedure LooseResource;
begin
  Route.ApiResource('orders', TOrderController).AuthorizeResource(TOrder).Middleware('auth:tokens').Names('loose');
end;

procedure WithoutGroup;
begin
  Route.Prefix('loose').Group(LooseResource);
end;

procedure TCustomer2.Execute;
var
  I, Index: Integer;
  Url, Token, Wait: string;
  Response: TClientResponse;
begin
  for I := 1 to 120 do
  begin
    BeginScope;
    try
      Index := (I * 7 + Seed) mod 6;
      Token := '';
      Wait := '';
      if Odd(I) then
      begin
        if Odd(I div 2 + Seed) then begin Token := Anna; Wait := AnnaId; end
        else begin Token := Beth; Wait := BethId; end;
      end;
      Url := 'http://127.0.0.1:' + IntToStr(Port) + '/api';
      if (Token <> '') and (Index = 0) then Url := Url + '/explode'
      else if (Token <> '') and (Index = 1) then Url := Url + '/flow'
      else Url := Url + '/who';
      if Token <> '' then Response := Http.Timeout(20).WithToken(Token).Get(Url) else Response := Http.Timeout(20).Get(Url);
      if Copy(Url, Length(Url) - 6, 7) = 'explode' then
      begin
        if Response.Status <> 500 then Inc(Errors);
      end
      else if (Response.Status <> 200) or (Response.Body <> '{"id":"' + Wait + '"}') then Inc(Errors);
    except
      Inc(Errors);
    end;
    EndScope;
  end;
  ReleaseThreadScope;
end;

procedure LeakBetweenRequests;
var
  Server: TServer;
  Customers: array[0..5] of TCustomer2;
  Anna, Beth: TUser;
  I, Errors: Integer;
begin
  Anna := NewUser('t1@x.com');
  Beth := NewUser('t2@x.com');
  Server := StartServer(18931);
  Errors := 0;
  for I := 0 to High(Customers) do
  begin
    Customers[I] := TCustomer2.Create(True);
    Customers[I].Port := 18931;
    Customers[I].Anna := Anna.CreateToken('a').PlainTextToken;
    Customers[I].Beth := Beth.CreateToken('b').PlainTextToken;
    Customers[I].AnnaId := IntToStr(Anna.Id);
    Customers[I].BethId := IntToStr(Beth.Id);
    Customers[I].Seed := I;
  end;
  for I := 0 to High(Customers) do Customers[I].Start;
  for I := 0 to High(Customers) do
  begin
    Customers[I].WaitFor;
    Inc(Errors, Customers[I].Errors);
    Customers[I].Free;
  end;
  ToServer(Server);
  Check('720 requests mixing token, anonymous, exception and stream', Errors = 0, IntToStr(Errors));
  Check('Terminate sees the user of its own request', (WrongFinish = 0) and (RightEnd > 500), Format('%d wrong, %d right', [WrongFinish, RightEnd]));
end;

procedure DeletedAccount;
var
  Account: TAccount;
  Tk, Json, Cod, Link: string;
begin
  Account := TAccount.New(['email', 'some@x.com', 'password', 'secret1']);
  Tk := Account.CreateToken('x').PlainTextToken;
  Json := Jwt.FromUser(Account);
  Cod := Password.Broker('accounts').CreateToken(Account);
  Check('new account does not start out verified', not EmailVerification.HasVerifiedEmail(Account) and not EmailVerification.HasVerifiedEmail(Account.Fresh));
  Check('active account gets in', (Ask('GET', '/api/accounts', Tk).Status = 200) and (Ask('GET', '/api/jwt-accounts', Json).Status = 200) and
    Auth.Guard('accounts').Validate(['email', 'some@x.com', 'password', 'secret1']));
  Account.Delete;
  Check('deleted (soft delete): tokens', Ask('GET', '/api/accounts', Tk).Status = 401);
  Check('  jwt', Ask('GET', '/api/jwt-accounts', Json).Status = 401);
  Check('  password', not Auth.Guard('accounts').Validate(['email', 'some@x.com', 'password', 'secret1']));
  Check('  reset', Password.Broker('accounts').Reset(['email', 'some@x.com', 'token', Cod, 'password', 'nova12345']) = psInvalidUser);
  try
    Link := Jwt.Refresh(Json);
    Check('  jwt refresh', False);
  except
    on E: EJwt do Check('  jwt refresh', E.Reason = jeUser);
  end;
end;

procedure FakeIp;

  function Ip(const Xff: string): string;
  begin
    Result := Field(App.Handle('GET', '/api/ip', '', ['X-Forwarded-For', Xff]), 'ip');
  end;

begin
  { TRUSTED_PROXIES=*: the proxy appends the real address at the end; the start comes from the client }
  Check('* trusts only whoever connected', Ip('6.6.6.6, 200.1.1.1') = '200.1.1.1', Ip('6.6.6.6, 200.1.1.1'));
  Check('* with a single address', Ip('200.1.1.1') = '200.1.1.1', Ip('200.1.1.1'));
  Check('* without a header', Field(Ask('GET', '/api/ip'), 'ip') = '127.0.0.1');
  SetTrustedProxies(['*', '10.0.0.0/8']);
  Check('* and a range: skips the ones in the range', Ip('6.6.6.6, 200.1.1.1, 10.0.0.7') = '200.1.1.1', Ip('6.6.6.6, 200.1.1.1, 10.0.0.7'));
  SetTrustedProxies(['*']);
end;

function LogIn(const Email: string): string;
begin
  Result := Field(Ask('POST', '/api/logIn', '', '{"email":' + JsonString(Email) + ',"password":"wrong"}'), 'errors.email.0');
end;

{ five failures with one variation, the sixth with another: the response must not depend on whether the account exists }
procedure Enumerate(const Name, Variation, Right: string);
var
  I: Integer;
  Exists, Missing: string;
begin
  NewUser('exists' + Right);
  for I := 1 to 5 do LogIn('exists' + Variation);
  Exists := LogIn('exists' + Right);
  for I := 1 to 5 do LogIn('missing1' + Variation);
  Missing := LogIn('missing1' + Right);
  Check('lockout does not reveal the account: ' + Name, Copy(Exists, 1, 12) = Copy(Missing, 1, 12), Exists + ' x ' + Missing);
end;

procedure HugeJwt;
var
  Anna: TUser;
  Payload: TJwtPayload;
  Tk: string;
  Exps: array[0..2] of Int64;
  I: Integer;
begin
  Anna := NewUser('jwt@x.com');
  Exps[0] := High(Int64);
  Exps[1] := High(Int64) - 5;
  Exps[2] := Int64(4000000000000);
  Config.Put('jwt.leeway', 30);
  Jwt.Configure;
  for I := 0 to High(Exps) do
  begin
    Payload := Jwt.Decode(Jwt.FromUser(Anna));
    Payload.Claims.Put('exp', Exps[I]);
    Payload.Claims.Put('jti', 'huge' + IntToStr(I));
    Tk := Jwt.Encode(Payload.Claims);
    Check('a huge exp is valid', Jwt.Verify(Tk, Payload) = jeNone);
    Jwt.Invalidate(Tk);
    Sleep(2100);
    Check('  and the revocation lasts', Jwt.Verify(Tk, Payload) = jeRevoked, IntToStr(Exps[I]));
  end;
  Config.Put('jwt.leeway', 0);
  Jwt.Configure;
end;

procedure PasswordWithZero;
var
  Response: TResponse;
begin
  Response := Ask('POST', '/api/new-password', '', '{"password":"abcdefgh\u0000ij"}');
  Check('zero byte in the password: 422, not 500', (Response.Status = 422) and (Field(Response, 'errors.password.0') <> ''), IntToStr(Response.Status) + ' ' + Response.Content);
  Response := Ask('POST', '/api/new-password', '', '{"password":' + JsonString(StringOfChar('a', 71) + 'é') + '}');
  Check('over 72 bytes: rejected, not silently truncated', Response.Status = 422, Response.Content);
  Check('72 bytes', Ask('POST', '/api/new-password', '', '{"password":"' + StringOfChar('a', 72) + '"}').Status = 200);
  Check('zero byte at login', LogIn('zero@x.com') <> '');
  Check('zero byte does not truncate the password', not Hash.Check('secret'#0'x', Hash.Make('secret')));
end;

procedure Resources;
var
  Anna: TUser;
  Tk, Id, My, His, FromOther: string;

  procedure All(const Base: string);
  begin
    Check(Base + ': empty policy denies all 5 actions and PATCH',
      (Ask('GET', Base, Tk).Status = 403) and (Ask('POST', Base, Tk, '{}').Status = 403) and
      (Ask('GET', Base + '/' + Id, Tk).Status = 403) and (Ask('PUT', Base + '/' + Id, Tk, '{}').Status = 403) and
      (Ask('PATCH', Base + '/' + Id, Tk, '{}').Status = 403) and (Ask('DELETE', Base + '/' + Id, Tk).Status = 403) and
      (Ask('HEAD', Base + '/' + Id, Tk).Status = 403));
  end;

begin
  Anna := NewUser('rec@x.com');
  Tk := Anna.CreateToken('x').PlainTextToken;
  Id := IntToStr(TOrder.New(['user_id', Anna.Id, 'title', 'a']).Id);
  My := '/api/owners/' + IntToStr(Anna.Id) + '/items';
  His := '/api/owners/' + IntToStr(NewUser('rec2@x.com').Id) + '/items';
  FromOther := IntToStr(TOrder.New(['user_id', Anna.Id + 1, 'title', 'b']).Id);
  Check('nested: the owner of the parent passes', (Ask('GET', My, Tk).Status = 200) and (Ask('POST', My, Tk, '{}').Status = 200) and (Ask('GET', My + '/' + Id, Tk).Status = 200),
    Ask('GET', My + '/' + Id, Tk).Content);
  Check('  child of another parent does not show up', Ask('GET', My + '/' + FromOther, Tk).Status = 404);
  Check('  parent policy blocks', (Ask('GET', His, Tk).Status = 403) and (Ask('POST', His, Tk, '{}').Status = 403) and (Ask('GET', His + '/' + FromOther, Tk).Status = 403));
  All('/api/orders');
  All('/loose/orders');
end;

begin
  Prepare;
  BeginScope;
  Db.Execute('DROP TABLE IF EXISTS a_accounts');
  Db.Execute('CREATE TABLE a_accounts (id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY, email VARCHAR(255) NOT NULL, password VARCHAR(255) NOT NULL, ' +
    'email_verified_at TIMESTAMP NULL, deleted_at TIMESTAMP NULL)');
  EndScope;
  AuthModel('accounts', TAccount);
  Config.Put('auth.guards.accounts.driver', 'tokens');
  Config.Put('auth.guards.accounts.provider', 'accounts');
  Config.Put('auth.guards.jwtaccounts.driver', 'jwt');
  Config.Put('auth.guards.jwtaccounts.provider', 'accounts');
  Config.Put('auth.passwords.accounts.provider', 'accounts');
  Config.Put('jwt.secret', StringOfChar('k', 40));
  Config.Put('app.trusted_proxies', '*');
  RegisterPolicy(TOrderPolicy);
  RegisterPolicy(TOwnerPolicy);
  RegisterPolicy(TItemPolicy);
  App.WithRouting(Routes, nil, '/up', 'api', WithoutGroup);
  App.Boot;

  BeginScope;
  FakeIp;
  EndScope;
  BeginScope;
  Enumerate('cashier', '@CASHIER.com', '@cashier.com');
  Enumerate('zero width', #$E2#$80#$8B'@zero.com', '@zero.com');
  Enumerate('invisible hyphen', #$C2#$AD'@hyphen.com', '@hyphen.com');
  Enumerate('full-width letter', '@'#$EF#$BD#$8C'arga.com', '@wide.com');
  NewUser('exists@drop2.com');
  Enumerate('cyrillic', #$D0#$96'@ru.com', #$D0#$98'@ru.com');
  Enumerate('combining accent', #$CC#$81'@accent.com', '@accent.com');
  Enumerate('another similar account', #$27'@similar.com', '@similar.com');
  Check('a variation only the database treats as equal does not get in', Ask('POST', '/api/logIn', '', '{"email":"exists@'#$EF#$BD#$83'aixa.com","password":"secret"}').Status = 422);
  Check('accents and case still get in', Ask('POST', '/api/logIn', '', '{"email":"EXÍSTS@drop2.com","password":"secret"}').Status = 200);
  EndScope;
  BeginScope;
  DeletedAccount;
  EndScope;
  BeginScope;
  HugeJwt;
  EndScope;
  BeginScope;
  PasswordWithZero;
  EndScope;
  BeginScope;
  Resources;
  EndScope;
  BeginScope;
  LeakBetweenRequests;
  EndScope;
  Finish;
end.
