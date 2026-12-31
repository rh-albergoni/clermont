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
    class procedure Configure(M: TModelInfo); override;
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
    class procedure Configure(M: TModelInfo); override;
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
    function View(User: TUser; P: TItem): TAccessResponse; override;
    function New(User: TUser): TAccessResponse; override;
  end;
  TItemController = class(TNestedApiController<TOwner, TItem, TRequest, TRequest>)
  public
    function Index(R: TRequest; D: TOwner): TObject; override;
    function Store(R: TRequest; D: TOwner): TObject; override;
    function Show(D: TOwner; P: TItem): TObject; override;
  end;

  TOrderController = class(TApiController<TOrder, TRequest, TRequest>)
  public
    function Index(R: TRequest): TObject; override;
    function Store(R: TRequest): TObject; override;
    function Show(P: TOrder): TObject; override;
    function Update(R: TRequest; P: TOrder): TObject; override;
    function Delete(P: TOrder): TObject; override;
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
    function Who(R: TRequest): TObject;
    function Explode(R: TRequest): TObject;
    function Flow(R: TRequest): TObject;
    function MyIp(R: TRequest): TObject;
    function LogIn(R: TLoginRequest): TObject;
    function NewPassword(R: TNewPasswordRequest): TObject;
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

class procedure TAccount.Configure(M: TModelInfo);
begin
  M.Table('a_accounts');
  M.Unguarded;
  M.Hidden(['password']);
  M.Cast('password', 'hashed');
  M.WithoutTimestamps;
  M.Nullable<TDateTime>('DeletedAt', TAccount(nil).FDeletedAt);
  M.SoftDeletes;
end;

class procedure TOwner.Configure(M: TModelInfo);
begin
  M.Table('a_users');
  M.HasMany('Items', TItem).ForeignKey('user_id');
end;

function TOwnerPolicy.View(User: TUser; Owner: TOwner): TAccessResponse; begin Result := User.Id = Owner.Id; end;
function TItemPolicy.ViewAny(User: TUser): TAccessResponse; begin Result := True; end;
function TItemPolicy.View(User: TUser; P: TItem): TAccessResponse; begin Result := True; end;
function TItemPolicy.New(User: TUser): TAccessResponse; begin Result := True; end;
function TItemController.Index(R: TRequest; D: TOwner): TObject; begin Result := Obj(['a', 'index']); end;
function TItemController.Store(R: TRequest; D: TOwner): TObject; begin Result := Obj(['a', 'store']); end;
function TItemController.Show(D: TOwner; P: TItem): TObject; begin Result := Obj(['a', 'show']); end;

function TOrderController.Index(R: TRequest): TObject; begin Result := Obj(['a', 'index']); end;
function TOrderController.Store(R: TRequest): TObject; begin Result := Obj(['a', 'store']); end;
function TOrderController.Show(P: TOrder): TObject; begin Result := Obj(['a', 'show']); end;
function TOrderController.Update(R: TRequest; P: TOrder): TObject; begin Result := Obj(['a', 'update']); end;
function TOrderController.Delete(P: TOrder): TObject; begin Result := Obj(['a', 'delete']); end;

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

function TCtl.Who(R: TRequest): TObject; begin Result := Obj(['id', Auth.Key]); end;
function TCtl.Explode(R: TRequest): TObject; begin raise Exception.Create('blew up with ' + Auth.Key); Result := nil; end;
function TCtl.Flow(R: TRequest): TObject; begin Result := Response.Stream(TStringStream.Create('{"id":"' + Auth.Key + '"}'), 'application/json'); end;
function TCtl.MyIp(R: TRequest): TObject; begin Result := Obj(['ip', R.Ip]); end;
function TCtl.LogIn(R: TLoginRequest): TObject; begin Result := Obj(['ok', R.Authenticate <> nil]); end;
function TCtl.NewPassword(R: TNewPasswordRequest): TObject;
begin
  Result := Obj(['hash', Copy(Hash.Make(R.Input('password')), 1, 4)]);
end;

procedure Routes;
var
  C: TCtl;
begin
  C := Route.Controller<TCtl>;
  Route.Get('/who', C.Who).Middleware(TAfterResponse);
  Route.Get('/explode', C.Explode).Middleware(['auth:tokens']).Middleware(TAfterResponse);
  Route.Get('/flow', C.Flow).Middleware('auth:tokens');
  Route.Get('/protected', C.Who).Middleware('auth:tokens');
  Route.Get('/accounts', C.Who).Middleware('auth:accounts');
  Route.Get('/jwt-accounts', C.Who).Middleware('auth:jwtaccounts');
  Route.Get('/ip', C.MyIp);
  Route.Post<TLoginRequest>('/logIn', C.LogIn);
  Route.Post<TNewPasswordRequest>('/new-password', C.NewPassword);
  Route.Get('/email/verify/{id}/{hash}', C.Who).Name('verification.verify');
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
  I, K: Integer;
  Url, Token, Wait: string;
  R: TClientResponse;
begin
  for I := 1 to 120 do
  begin
    BeginScope;
    try
      K := (I * 7 + Seed) mod 6;
      Token := '';
      Wait := '';
      if Odd(I) then
      begin
        if Odd(I div 2 + Seed) then begin Token := Anna; Wait := AnnaId; end
        else begin Token := Beth; Wait := BethId; end;
      end;
      Url := 'http://127.0.0.1:' + IntToStr(Port) + '/api';
      if (Token <> '') and (K = 0) then Url := Url + '/explode'
      else if (Token <> '') and (K = 1) then Url := Url + '/flow'
      else Url := Url + '/who';
      if Token <> '' then R := Http.Timeout(20).WithToken(Token).Get(Url) else R := Http.Timeout(20).Get(Url);
      if Copy(Url, Length(Url) - 6, 7) = 'explode' then
      begin
        if R.Status <> 500 then Inc(Errors);
      end
      else if (R.Status <> 200) or (R.Body <> '{"id":"' + Wait + '"}') then Inc(Errors);
    except
      Inc(Errors);
    end;
    EndScope;
  end;
  ReleaseThreadScope;
end;

procedure LeakBetweenRequests;
var
  S: TServer;
  C: array[0..5] of TCustomer2;
  Anna, Beth: TUser;
  I, Errors: Integer;
begin
  Anna := NewUser('t1@x.com');
  Beth := NewUser('t2@x.com');
  S := StartServer(18931);
  Errors := 0;
  for I := 0 to High(C) do
  begin
    C[I] := TCustomer2.Create(True);
    C[I].Port := 18931;
    C[I].Anna := Anna.CreateToken('a').PlainTextToken;
    C[I].Beth := Beth.CreateToken('b').PlainTextToken;
    C[I].AnnaId := IntToStr(Anna.Id);
    C[I].BethId := IntToStr(Beth.Id);
    C[I].Seed := I;
  end;
  for I := 0 to High(C) do C[I].Start;
  for I := 0 to High(C) do
  begin
    C[I].WaitFor;
    Inc(Errors, C[I].Errors);
    C[I].Free;
  end;
  ToServer(S);
  T('720 requests mixing token, anonymous, exception and stream', Errors = 0, IntToStr(Errors));
  T('Terminate sees the user of its own request', (WrongFinish = 0) and (RightEnd > 500), Format('%d wrong, %d right', [WrongFinish, RightEnd]));
end;

procedure DeletedAccount;
var
  C: TAccount;
  Tk, J, Cod, Link: string;
begin
  C := TAccount.New(['email', 'some@x.com', 'password', 'secret1']);
  Tk := C.CreateToken('x').PlainTextToken;
  J := Jwt.FromUser(C);
  Cod := Password.Broker('accounts').CreateToken(C);
  T('new account does not start out verified', not EmailVerification.HasVerifiedEmail(C) and not EmailVerification.HasVerifiedEmail(C.Fresh));
  T('active account gets in', (Ask('GET', '/api/accounts', Tk).Status = 200) and (Ask('GET', '/api/jwt-accounts', J).Status = 200) and
    Auth.Guard('accounts').Validate(['email', 'some@x.com', 'password', 'secret1']));
  C.Delete;
  T('deleted (soft delete): tokens', Ask('GET', '/api/accounts', Tk).Status = 401);
  T('  jwt', Ask('GET', '/api/jwt-accounts', J).Status = 401);
  T('  password', not Auth.Guard('accounts').Validate(['email', 'some@x.com', 'password', 'secret1']));
  T('  reset', Password.Broker('accounts').Reset(['email', 'some@x.com', 'token', Cod, 'password', 'nova12345']) = psInvalidUser);
  try
    Link := Jwt.Refresh(J);
    T('  jwt refresh', False);
  except
    on E: EJwt do T('  jwt refresh', E.Reason = jeUser);
  end;
end;

procedure FakeIp;

  function Ip(const Xff: string): string;
  begin
    Result := Field(App.Handle('GET', '/api/ip', '', ['X-Forwarded-For', Xff]), 'ip');
  end;

begin
  { TRUSTED_PROXIES=*: the proxy appends the real address at the end; the start comes from the client }
  T('* trusts only whoever connected', Ip('6.6.6.6, 200.1.1.1') = '200.1.1.1', Ip('6.6.6.6, 200.1.1.1'));
  T('* with a single address', Ip('200.1.1.1') = '200.1.1.1', Ip('200.1.1.1'));
  T('* without a header', Field(Ask('GET', '/api/ip'), 'ip') = '127.0.0.1');
  SetTrustedProxies(['*', '10.0.0.0/8']);
  T('* and a range: skips the ones in the range', Ip('6.6.6.6, 200.1.1.1, 10.0.0.7') = '200.1.1.1', Ip('6.6.6.6, 200.1.1.1, 10.0.0.7'));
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
  T('lockout does not reveal the account: ' + Name, Copy(Exists, 1, 12) = Copy(Missing, 1, 12), Exists + ' x ' + Missing);
end;

procedure HugeJwt;
var
  Anna: TUser;
  P: TJwtPayload;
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
    P := Jwt.Decode(Jwt.FromUser(Anna));
    P.Claims.Put('exp', Exps[I]);
    P.Claims.Put('jti', 'huge' + IntToStr(I));
    Tk := Jwt.Encode(P.Claims);
    T('a huge exp is valid', Jwt.Verify(Tk, P) = jeNone);
    Jwt.Invalidate(Tk);
    Sleep(2100);
    T('  and the revocation lasts', Jwt.Verify(Tk, P) = jeRevoked, IntToStr(Exps[I]));
  end;
  Config.Put('jwt.leeway', 0);
  Jwt.Configure;
end;

procedure PasswordWithZero;
var
  R: TResponse;
begin
  R := Ask('POST', '/api/new-password', '', '{"password":"abcdefgh\u0000ij"}');
  T('zero byte in the password: 422, not 500', (R.Status = 422) and (Field(R, 'errors.password.0') <> ''), IntToStr(R.Status) + ' ' + R.Content);
  R := Ask('POST', '/api/new-password', '', '{"password":' + JsonString(StringOfChar('a', 71) + 'é') + '}');
  T('over 72 bytes: rejected, not silently truncated', R.Status = 422, R.Content);
  T('72 bytes', Ask('POST', '/api/new-password', '', '{"password":"' + StringOfChar('a', 72) + '"}').Status = 200);
  T('zero byte at login', LogIn('zero@x.com') <> '');
  T('zero byte does not truncate the password', not Hash.Check('secret'#0'x', Hash.Make('secret')));
end;

procedure Resources;
var
  Anna: TUser;
  Tk, Id, My, His, FromOther: string;

  procedure All(const Base: string);
  begin
    T(Base + ': empty policy denies all 5 actions and PATCH',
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
  T('nested: the owner of the parent passes', (Ask('GET', My, Tk).Status = 200) and (Ask('POST', My, Tk, '{}').Status = 200) and (Ask('GET', My + '/' + Id, Tk).Status = 200),
    Ask('GET', My + '/' + Id, Tk).Content);
  T('  child of another parent does not show up', Ask('GET', My + '/' + FromOther, Tk).Status = 404);
  T('  parent policy blocks', (Ask('GET', His, Tk).Status = 403) and (Ask('POST', His, Tk, '{}').Status = 403) and (Ask('GET', His + '/' + FromOther, Tk).Status = 403));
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
  T('a variation only the database treats as equal does not get in', Ask('POST', '/api/logIn', '', '{"email":"exists@'#$EF#$BD#$83'aixa.com","password":"secret"}').Status = 422);
  T('accents and case still get in', Ask('POST', '/api/logIn', '', '{"email":"EXÍSTS@drop2.com","password":"secret"}').Status = 200);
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
