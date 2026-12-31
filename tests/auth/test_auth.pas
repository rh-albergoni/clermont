{ Guards, providers, Attempt, Basic, login throttling, password confirmation and isolation between requests.
  Needs the MySQL in the DB_* variables. Uses port 18401. }
program test_auth;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring,{$endif}
  Classes, SysUtils, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Config, Clermont.Db, Clermont.Db.Driver, Clermont.Orm, Clermont.Hash, Clermont.Http, Clermont.Routing,
  Clermont.RateLimiter, Clermont.HttpClient, Clermont.Encryption, Clermont.Support, Clermont.App, Clermont.Auth, Clermont.Auth.Core, authkit;

type
  TAuthController = class(TController)
  public
    function Login(LoginRequest: TLoginRequest): TObject;
    function Me(ARequest: TRequest): TObject;
    function Unguarded(ARequest: TRequest): TObject;
    function LogOut(ARequest: TRequest): TObject;
    function Confirm(ARequest: TRequest): TObject;
    function Dangerous(ARequest: TRequest): TObject;
    function ChangePassword(ARequest: TRequest): TObject;
    function Internal(ARequest: TRequest): TObject;
    procedure InsideTransaction;
  end;
  TShow = class(TController)
  public
    function Show(Order: TOrder): TObject;
  end;

  TLoad = class(TThread)
  public
    Token, Expected: string;
    Rounds, Wrong, Others: Integer;
    procedure Execute; override;
  end;

function TAuthController.Login(LoginRequest: TLoginRequest): TObject;
begin
  LoginRequest.Authenticate;
  Result := Obj(['id', Auth.Id, 'token', Auth.User<TUser>.CreateToken('test').PlainTextToken]);
end;

function TAuthController.Me(ARequest: TRequest): TObject;
var
  User: TUser;
begin
  { every way of asking must agree }
  User := ARequest.User<TUser>;
  if (User <> Auth.User) or (Auth.Id <> User.Id) then Abort(500, 'mismatch');
  Sleep(Random(3));
  if Auth.User<TUser>.Email <> ARequest.Query('email') then Abort(500, 'mix');
  Result := ARequest.User<TUser>;
end;

function TAuthController.Unguarded(ARequest: TRequest): TObject;
begin
  Result := Obj(['guest', Auth.Guest, 'id', Auth.Id, 'user', ARequest.User <> nil]);
end;

function TAuthController.LogOut(ARequest: TRequest): TObject;
begin
  Auth.Logout;
  Result := Obj(['guest', Auth.Guest, 'request', ARequest.User = nil]);
end;

function TAuthController.Confirm(ARequest: TRequest): TObject;
begin
  if not Auth.ConfirmPassword(ARequest.Input('password')) then Abort(422, 'wrong password');
  Result := nil;
end;

function TAuthController.Dangerous(ARequest: TRequest): TObject;
begin
  Result := Obj(['ok', True]);
end;

function TAuthController.ChangePassword(ARequest: TRequest): TObject;
begin
  Result := ARequest.Validate(['current', 'required|current_password']);
end;

procedure TAuthController.InsideTransaction;
begin
  { object from a scope that ends soon: the current user must not point to it }
  Auth.Login(TUser.Where('email', 'beth@x.com').First);
end;

function TAuthController.Internal(ARequest: TRequest): TObject;
begin
  Db.Transaction(InsideTransaction);
  Result := Obj(['email', Auth.User<TUser>.Email]);
end;

function TShow.Show(Order: TOrder): TObject;
begin
  Result := Order;
end;

procedure TLoad.Execute;
var
  I: Integer;
  Response: TClientResponse;
begin
  for I := 1 to Rounds do
  begin
    BeginScope;
    try
      { half with a token, half without, on the same server threads }
      Response := Http.WithToken(Token).Timeout(20).Get('http://127.0.0.1:18401/api/me?email=' + Expected);
      if (Response.Status <> 200) or (Response.Value('email') <> Expected) then Inc(Wrong);
      Response := Http.Timeout(20).Get('http://127.0.0.1:18401/api/unguarded');
      if (Response.Status <> 200) or (Response.Value('guest') <> 'true') then Inc(Others);
    except
      on E: Exception do Inc(Wrong);
    end;
    EndScope;
  end;
  ReleaseThreadScope;
end;

function ByHeader(Request: TRequest): TAuthenticatable;
begin
  Result := nil;
  if Request.Header('X-Key') = 'abc' then Result := TUser.Where('email', 'anna@x.com').First;
end;

procedure Routes;
var
  Controller: TAuthController;
  Invokable: TShow;
begin
  Controller := Route.Controller<TAuthController>;
  Invokable := Route.Controller<TShow>;
  Route.Post<TLoginRequest>('/login', Controller.Login).Middleware('guest');
  Route.Get('/me', Controller.Me).Middleware('auth:tokens');
  Route.Get('/api-guard', Controller.Unguarded).Middleware('auth:api');
  Route.Get('/default', Controller.Unguarded).Middleware('auth');
  Route.Get('/unguarded', Controller.Unguarded);
  Route.Get('/logOut', Controller.LogOut).Middleware('auth');
  Route.Get('/basic', Controller.Unguarded).Middleware('auth.basic');
  Route.Get('/key', Controller.Unguarded).Middleware('auth:key,tokens');
  Route.Get('/column', Controller.Unguarded).Middleware('auth:column');
  Route.Get('/raw', Controller.Unguarded).Middleware('auth:raw');
  Route.Post('/confirm', Controller.Confirm).Middleware('auth');
  Route.Post('/dangerous', Controller.Dangerous).Middleware(['auth', 'password.confirm']);
  Route.Post('/password', Controller.ChangePassword).Middleware('auth');
  Route.Get('/internal', Controller.Internal);
  Route.Get<TOrder>('/orders/{order}', Invokable.Show).Middleware('auth');
end;

function Basic(const User, Password: string; const Url: string = '/api/basic'): TResponse;
begin
  Result := App.Handle('GET', Url, '', ['Authorization', 'Basic ' + Str.ToBase64(User + ':' + Password)]);
end;

procedure Login;
var
  Response: TResponse;
  Anna, Beth: TUser;
  I: Integer;
  Token, Stale, BethKey: string;
begin
  Anna := NewUser('anna@x.com');
  Beth := NewUser('beth@x.com', 'other');
  Check('hashed cast saves bcrypt', Hash.Check('secret', Anna.Password));
  Check('expensive hash from outside becomes text',
    Hash.Info(NewUser('z@x.com', '$2y$31$abcdefghijklmnopqrstuuABCDEFGHIJKLMNOPQRSTUVWXYZ01234').Password).Rounds = 4);

  Response := Ask('POST', '/api/login', '', '{"email":"anna@x.com","password":"secret"}');
  Token := Field(Response, 'token');
  Check('correct login', (Response.Status = 200) and (Field(Response, 'id') = IntToStr(Anna.Id)) and (Pos('|', Token) > 0), Response.Content);
  Check('guest rejects anyone already signed in', Ask('POST', '/api/login', Token, '{}').Status = 403);
  Response := Ask('POST', '/api/login', '', '{"email":"anna@x.com","password":"wrong"}');
  Check('wrong password = 422 on email', (Response.Status = 422) and (Field(Response, 'errors.email.0') = 'Wrong e-mail or password.'), Response.Content);
  Response := Ask('POST', '/api/login', '', '{"email":"no@x.com","password":"wrong"}');
  Check('an account that does not exist answers the same', (Response.Status = 422) and (Field(Response, 'errors.email.0') = 'Wrong e-mail or password.'), Response.Content);
  Check('number in place of the email', Ask('POST', '/api/login', '', '{"email":0,"password":"secret"}').Status = 422);
  Check('list in place of the password', Ask('POST', '/api/login', '', '{"email":"anna@x.com","password":["secret"]}').Status = 422);

  { limit per account, not per text: uppercase and accents reach the same account }
  BethKey := 'login:users:beth@x.com|127.0.0.1';
  for I := 1 to 5 do
    case I mod 3 of
      0: Ask('POST', '/api/login', '', '{"email":"BETH@x.com","password":"x"}');
      1: Ask('POST', '/api/login', '', '{"email":"béth@x.com","password":"x"}');
      2: Ask('POST', '/api/login', '', '{"email":"beth@x.com","password":"x"}');
    end;
  Check('variations count together', RateLimiter.Attempts(BethKey) = 5, IntToStr(RateLimiter.Attempts(BethKey)));
  Response := Ask('POST', '/api/login', '', '{"email":"beth@x.com","password":"other"}');
  Check('sixth attempt blocked, even with the right password', (Response.Status = 422) and (Pos('Too many sign-in attempts', Field(Response, 'errors.email.0')) = 1), Response.Content);
  { nonexistent account: the same variations also count together, otherwise the difference would tell which accounts exist }
  for I := 1 to 5 do
    if Odd(I) then Ask('POST', '/api/login', '', '{"email":"SOMEONE@x.com","password":"x"}')
    else Ask('POST', '/api/login', '', '{"email":"someöne@x.com","password":"x"}');
  Check('a missing account locks the same way', Pos('Too many sign-in attempts', Field(Ask('POST', '/api/login', '', '{"email":"someone@x.com","password":"x"}'), 'errors.email.0')) = 1);
  Check('another account stays unlocked', Ask('POST', '/api/login', '', '{"email":"anna@x.com","password":"secret"}').Status = 200);
  RateLimiter.Clear(BethKey);

  Stale := Anna.Password;
  Hash.Configure(5);
  Check('Validate checks', Auth.Validate(['email', 'anna@x.com', 'password', 'secret']));
  Hash.Configure(4);
  Anna := Anna.Fresh;
  Check('rehash when the cost changes', (Anna.Password <> Stale) and (Hash.Info(Anna.Password).Rounds = 5) and Hash.Check('secret', Anna.Password), Anna.Password);
  Check('extra condition', Auth.Validate(['email', 'anna@x.com', 'password', 'secret', 'active', True]) and
    not Auth.Validate(['email', 'anna@x.com', 'password', 'secret', 'active', False]));
  Check('with no condition at all nobody gets in', not Auth.Validate(['password', 'secret']));
  Check('empty password does not get in', not Auth.Validate(['email', 'anna@x.com', 'password', '']));
end;

procedure Outside;
var
  User: TUser;
begin
  { outside a request: commands and tests }
  BeginScope;
  Check('starts as guest', Auth.Guest and (Auth.Id = 0) and (Auth.User = nil));
  Check('Attempt', Auth.Attempt(['email', 'anna@x.com', 'password', 'secret']) and Auth.Check and (Auth.User<TUser>.Email = 'anna@x.com'));
  Check('in-memory request inherits the test user', Field(Ask('GET', '/api/default'), 'guest') = 'false');
  Auth.Logout;
  Check('Logout', Auth.Guest);
  Check('LoginUsingId', (Auth.LoginUsingId(1) <> nil) and (Auth.Id = 1));
  Auth.Logout;
  Check('missing OnceUsingId', not Auth.OnceUsingId(999999) and Auth.Guest);
  Check('id with junk does not become a number', Auth.LoginUsingId('1abc') = nil);
  User := TUser.Find(2);
  Auth.SetUser(User);
  Check('SetUser', Auth.User = User);
  try
    Auth.User<TOrder>;
    Check('User<T> checks the class', False);
  except
    on E: EAuth do Check('User<T> checks the class', True);
  end;
  EndScope;
  BeginScope;
  Check('end of scope forgets the user', Auth.Guest);
  Check('and so do the requests', Ask('GET', '/api/default').Status = 401);
  EndScope;
end;

procedure Guards;
var
  Response: TResponse;
  Anna, Other: TUser;
  Token, Json: string;
  Order: TOrder;
begin
  Anna := TUser.Where('email', 'anna@x.com').First;
  Token := Anna.CreateToken('x').PlainTextToken;
  Response := Ask('GET', '/api/me?email=anna@x.com');
  Check('401 in the expected format', (Response.Status = 401) and (Response.Content = '{"message":"You need to sign in."}'), Response.Content);
  Response := Ask('GET', '/api/me?email=anna@x.com', Token);
  Check('auth:tokens', (Response.Status = 200) and (Field(Response, 'email') = 'anna@x.com'), Response.Content);
  Check('password left out of the JSON', Pos('password', Response.Content) = 0, Response.Content);
  Check('auth:api', Ask('GET', '/api/api-guard', Token).Status = 200);
  Response := Ask('GET', '/api/unguarded', Token);
  Check('route without auth also recognizes the token', (Field(Response, 'guest') = 'false') and (Field(Response, 'user') = 'true'), Response.Content);
  Response := Ask('GET', '/api/logOut', Token);
  Check('Logout applies to the request', (Field(Response, 'guest') = 'true') and (Field(Response, 'request') = 'true'), Response.Content);
  Check('and does not delete the token', Ask('GET', '/api/api-guard', Token).Status = 200);
  Response := Ask('GET', '/api/internal');
  Check('Login with an object from an inner scope', Field(Response, 'email') = 'beth@x.com', Response.Content);

  Response := Basic('anna@x.com', 'secret');
  Check('correct basic', (Response.Status = 200) and (Field(Response, 'guest') = 'false'), Response.Content);
  Response := Basic('anna@x.com', 'wrong');
  Check('wrong basic', (Response.Status = 401) and (Pos('Basic realm=', Response.GetHeader('WWW-Authenticate')) = 1), Response.Content + Response.Headers);
  Check('basic without a header', Ask('GET', '/api/basic').Status = 401);
  Check('basic with broken base64', App.Handle('GET', '/api/basic', '', ['Authorization', 'Basic ###']).Status = 401);

  Check('ViaRequest', Field(App.Handle('GET', '/api/key', '', ['X-Key', 'abc']), 'guest') = 'false');
  Check('second guard in the list', Ask('GET', '/api/key', Token).Status = 200);
  Check('neither of them', Ask('GET', '/api/key', 'x').Status = 401);

  Db.Execute('UPDATE a_users SET api_token = ? WHERE id = ?', [Sha256Hex('my-key'), Anna.Id]);
  Check('driver token', Ask('GET', '/api/column', 'my-key').Status = 200);
  Check('token driver, wrong token', Ask('GET', '/api/column', 'my-keY').Status = 401);

  { database provider, without a model }
  Response := Basic('anna@x.com', 'secret', '/api/raw');
  Check('basic driver with the database provider', (Response.Status = 200) and (Field(Response, 'id') = IntToStr(Anna.Id)), Response.Content);
  Json := ObjectToJson(Auth.Provider('raw').FindById(IntToStr(Anna.Id)));
  Check('JSON of the generic user without secrets', (Pos('password', Json) = 0) and (Pos('remember_token', Json) = 0) and (Pos('anna@x.com', Json) > 0), Json);

  { a guest gets 401 whether the record exists or not }
  Order := TOrder.New(['user_id', Anna.Id, 'title', 'a']);
  Check('401 before looking up the model', (Ask('GET', '/api/orders/' + IntToStr(Order.Id)).Status = 401) and (Ask('GET', '/api/orders/99999').Status = 401));
  Check('404 only for signed-in users', Ask('GET', '/api/orders/99999', Token).Status = 404);

  { password confirmation: per token }
  Other := TUser.Where('email', 'beth@x.com').First;
  Check('423 without confirming', Ask('POST', '/api/dangerous', Token).Status = 423);
  Check('wrong password does not confirm', (Ask('POST', '/api/confirm', Token, '{"password":"x"}').Status = 422) and (Ask('POST', '/api/dangerous', Token).Status = 423));
  Check('confirm', (Ask('POST', '/api/confirm', Token, '{"password":"secret"}').Status = 204) and (Ask('POST', '/api/dangerous', Token).Status = 200));
  Check('another token of the same user does not inherit it', Ask('POST', '/api/dangerous', Anna.CreateToken('y').PlainTextToken).Status = 423);
  Check('nor another user', Ask('POST', '/api/dangerous', Other.CreateToken('y').PlainTextToken).Status = 423);
  Check('current_password rule', (Ask('POST', '/api/password', Token, '{"current":"secret"}').Status = 200) and
    (Ask('POST', '/api/password', Token, '{"current":"x"}').Status = 422));
end;

procedure Time;
const
  Value = 6;
var
  Left, Right, I: Int64;
begin
  { at production cost the difference disappears inside bcrypt }
  Hash.Configure(10);
  NewUser('time@x.com', 'secret');
  Left := Micros;
  for I := 1 to Value do Auth.Validate(['email', 'time@x.com', 'password', 'wrong']);
  Left := Micros - Left;
  Right := Micros;
  for I := 1 to Value do Auth.Validate(['email', 'nobody@x.com', 'password', 'wrong']);
  Right := Micros - Right;
  Hash.Configure(4);
  WriteLn('      account exists: ', Left div Value, ' us, does not exist: ', Right div Value, ' us');
  Check('similar time for a user that does not exist', Abs(Left - Right) * 100 div Left < 40, IntToStr(Left) + ' x ' + IntToStr(Right));
end;

procedure Parallel;
const
  Value = 12;
var
  Server: TServer;
  Workers: array[0..Value - 1] of TLoad;
  I, Wrong, Others: Integer;
  User: TUser;
begin
  Server := StartServer(18401);
  BeginScope;
  for I := 0 to Value - 1 do
  begin
    User := NewUser('p' + IntToStr(I) + '@x.com');
    Workers[I] := TLoad.Create(True);
    Workers[I].Token := User.CreateToken('load').PlainTextToken;
    Workers[I].Expected := User.Email;
    Workers[I].Rounds := 80;
  end;
  EndScope;
  for I := 0 to Value - 1 do Workers[I].Start;
  Wrong := 0;
  Others := 0;
  for I := 0 to Value - 1 do
  begin
    Workers[I].WaitFor;
    Inc(Wrong, Workers[I].Wrong);
    Inc(Others, Workers[I].Others);
    Workers[I].Free;
  end;
  Check('12 clients, 960 requests: each one sees only itself', Wrong = 0, IntToStr(Wrong));
  Check('960 anonymous requests on the same threads: always guest', Others = 0, IntToStr(Others));
  ToServer(Server);
end;

procedure BootError(const Name, Snippet: string);
begin
  try
    Auth.Reset;
    Auth.Prepare;
    Check(Name, False, 'no error');
  except
    on E: EAuth do Check(Name, Pos(Snippet, E.Message) > 0, E.Message);
  end;
end;

procedure Configuration;
begin
  Config.Put('auth.guards.bad.driver', 'nothing');
  BootError('unknown driver is reported at boot', 'bad');
  Config.Put('auth.guards.bad.driver', 'tokens');
  Config.Put('auth.guards.bad.provider', 'nothing');
  BootError('unknown provider too', 'nothing');
  Config.Put('auth.guards.bad.provider', 'users');
  Auth.Reset;
  Auth.Prepare;
  try
    Auth.Guard('xyz');
    Check('missing guard', False);
  except
    on E: EAuth do Check('missing guard', True);
  end;
end;

begin
  Prepare;
  Config.Put('auth.guards.key.driver', 'by-header');
  Config.Put('auth.guards.column.driver', 'token');
  Config.Put('auth.guards.column.provider', 'users');
  Config.Put('auth.providers.raw.driver', 'database');
  Config.Put('auth.providers.raw.table', 'a_users');
  Config.Put('auth.guards.raw.driver', 'basic');
  Config.Put('auth.guards.raw.provider', 'raw');
  Auth.ViaRequest('by-header', ByHeader);
  App.WithRouting(Routes);
  App.Boot;
  BeginScope;
  Login;
  EndScope;
  Outside;
  BeginScope;
  Guards;
  Time;
  EndScope;
  Parallel;
  BeginScope;
  Configuration;
  EndScope;
  Finish;
end.
