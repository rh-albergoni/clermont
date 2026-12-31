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
    function Login(R: TLoginRequest): TObject;
    function Me(R: TRequest): TObject;
    function Unguarded(R: TRequest): TObject;
    function LogOut(R: TRequest): TObject;
    function Confirm(R: TRequest): TObject;
    function Dangerous(R: TRequest): TObject;
    function ChangePassword(R: TRequest): TObject;
    function Internal(R: TRequest): TObject;
    procedure InsideTransaction;
  end;
  TShow = class(TController)
  public
    function Show(P: TOrder): TObject;
  end;

  TLoad = class(TThread)
  public
    Token, Expected: string;
    Rounds, Wrong, Others: Integer;
    procedure Execute; override;
  end;

function TAuthController.Login(R: TLoginRequest): TObject;
begin
  R.Authenticate;
  Result := Obj(['id', Auth.Id, 'token', Auth.User<TUser>.CreateToken('test').PlainTextToken]);
end;

function TAuthController.Me(R: TRequest): TObject;
var
  U: TUser;
begin
  { every way of asking must agree }
  U := R.User<TUser>;
  if (U <> Auth.User) or (Auth.Id <> U.Id) then Abort(500, 'mismatch');
  Sleep(Random(3));
  if Auth.User<TUser>.Email <> R.Query('email') then Abort(500, 'mix');
  Result := R.User<TUser>;
end;

function TAuthController.Unguarded(R: TRequest): TObject;
begin
  Result := Obj(['guest', Auth.Guest, 'id', Auth.Id, 'user', R.User <> nil]);
end;

function TAuthController.LogOut(R: TRequest): TObject;
begin
  Auth.Logout;
  Result := Obj(['guest', Auth.Guest, 'request', R.User = nil]);
end;

function TAuthController.Confirm(R: TRequest): TObject;
begin
  if not Auth.ConfirmPassword(R.Input('password')) then Abort(422, 'wrong password');
  Result := nil;
end;

function TAuthController.Dangerous(R: TRequest): TObject;
begin
  Result := Obj(['ok', True]);
end;

function TAuthController.ChangePassword(R: TRequest): TObject;
begin
  Result := R.Validate(['current', 'required|current_password']);
end;

procedure TAuthController.InsideTransaction;
begin
  { object from a scope that ends soon: the current user must not point to it }
  Auth.Login(TUser.Where('email', 'beth@x.com').First);
end;

function TAuthController.Internal(R: TRequest): TObject;
begin
  Db.Transaction(InsideTransaction);
  Result := Obj(['email', Auth.User<TUser>.Email]);
end;

function TShow.Show(P: TOrder): TObject;
begin
  Result := P;
end;

procedure TLoad.Execute;
var
  I: Integer;
  R: TClientResponse;
begin
  for I := 1 to Rounds do
  begin
    BeginScope;
    try
      { half with a token, half without, on the same server threads }
      R := Http.WithToken(Token).Timeout(20).Get('http://127.0.0.1:18401/api/me?email=' + Expected);
      if (R.Status <> 200) or (R.Value('email') <> Expected) then Inc(Wrong);
      R := Http.Timeout(20).Get('http://127.0.0.1:18401/api/unguarded');
      if (R.Status <> 200) or (R.Value('guest') <> 'true') then Inc(Others);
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
  C: TAuthController;
  M: TShow;
begin
  C := Route.Controller<TAuthController>;
  M := Route.Controller<TShow>;
  Route.Post<TLoginRequest>('/login', C.Login).Middleware('guest');
  Route.Get('/me', C.Me).Middleware('auth:tokens');
  Route.Get('/api-guard', C.Unguarded).Middleware('auth:api');
  Route.Get('/default', C.Unguarded).Middleware('auth');
  Route.Get('/unguarded', C.Unguarded);
  Route.Get('/logOut', C.LogOut).Middleware('auth');
  Route.Get('/basic', C.Unguarded).Middleware('auth.basic');
  Route.Get('/key', C.Unguarded).Middleware('auth:key,tokens');
  Route.Get('/column', C.Unguarded).Middleware('auth:column');
  Route.Get('/raw', C.Unguarded).Middleware('auth:raw');
  Route.Post('/confirm', C.Confirm).Middleware('auth');
  Route.Post('/dangerous', C.Dangerous).Middleware(['auth', 'password.confirm']);
  Route.Post('/password', C.ChangePassword).Middleware('auth');
  Route.Get('/internal', C.Internal);
  Route.Get<TOrder>('/orders/{order}', M.Show).Middleware('auth');
end;

function Basic(const User, Password: string; const Url: string = '/api/basic'): TResponse;
begin
  Result := App.Handle('GET', Url, '', ['Authorization', 'Basic ' + Str.ToBase64(User + ':' + Password)]);
end;

procedure Login;
var
  R: TResponse;
  Anna, Beth: TUser;
  I: Integer;
  Token, Stale, BethKey: string;
begin
  Anna := NewUser('anna@x.com');
  Beth := NewUser('beth@x.com', 'other');
  T('hashed cast saves bcrypt', Hash.Check('secret', Anna.Password));
  T('expensive hash from outside becomes text',
    Hash.Info(NewUser('z@x.com', '$2y$31$abcdefghijklmnopqrstuuABCDEFGHIJKLMNOPQRSTUVWXYZ01234').Password).Rounds = 4);

  R := Ask('POST', '/api/login', '', '{"email":"anna@x.com","password":"secret"}');
  Token := Field(R, 'token');
  T('correct login', (R.Status = 200) and (Field(R, 'id') = IntToStr(Anna.Id)) and (Pos('|', Token) > 0), R.Content);
  T('guest rejects anyone already signed in', Ask('POST', '/api/login', Token, '{}').Status = 403);
  R := Ask('POST', '/api/login', '', '{"email":"anna@x.com","password":"wrong"}');
  T('wrong password = 422 on email', (R.Status = 422) and (Field(R, 'errors.email.0') = 'Wrong e-mail or password.'), R.Content);
  R := Ask('POST', '/api/login', '', '{"email":"no@x.com","password":"wrong"}');
  T('an account that does not exist answers the same', (R.Status = 422) and (Field(R, 'errors.email.0') = 'Wrong e-mail or password.'), R.Content);
  T('number in place of the email', Ask('POST', '/api/login', '', '{"email":0,"password":"secret"}').Status = 422);
  T('list in place of the password', Ask('POST', '/api/login', '', '{"email":"anna@x.com","password":["secret"]}').Status = 422);

  { limit per account, not per text: uppercase and accents reach the same account }
  BethKey := 'login:users:beth@x.com|127.0.0.1';
  for I := 1 to 5 do
    case I mod 3 of
      0: Ask('POST', '/api/login', '', '{"email":"BETH@x.com","password":"x"}');
      1: Ask('POST', '/api/login', '', '{"email":"béth@x.com","password":"x"}');
      2: Ask('POST', '/api/login', '', '{"email":"beth@x.com","password":"x"}');
    end;
  T('variations count together', RateLimiter.Attempts(BethKey) = 5, IntToStr(RateLimiter.Attempts(BethKey)));
  R := Ask('POST', '/api/login', '', '{"email":"beth@x.com","password":"other"}');
  T('sixth attempt blocked, even with the right password', (R.Status = 422) and (Pos('Too many sign-in attempts', Field(R, 'errors.email.0')) = 1), R.Content);
  { nonexistent account: the same variations also count together, otherwise the difference would tell which accounts exist }
  for I := 1 to 5 do
    if Odd(I) then Ask('POST', '/api/login', '', '{"email":"SOMEONE@x.com","password":"x"}')
    else Ask('POST', '/api/login', '', '{"email":"someöne@x.com","password":"x"}');
  T('a missing account locks the same way', Pos('Too many sign-in attempts', Field(Ask('POST', '/api/login', '', '{"email":"someone@x.com","password":"x"}'), 'errors.email.0')) = 1);
  T('another account stays unlocked', Ask('POST', '/api/login', '', '{"email":"anna@x.com","password":"secret"}').Status = 200);
  RateLimiter.Clear(BethKey);

  Stale := Anna.Password;
  Hash.Configure(5);
  T('Validate checks', Auth.Validate(['email', 'anna@x.com', 'password', 'secret']));
  Hash.Configure(4);
  Anna := Anna.Fresh;
  T('rehash when the cost changes', (Anna.Password <> Stale) and (Hash.Info(Anna.Password).Rounds = 5) and Hash.Check('secret', Anna.Password), Anna.Password);
  T('extra condition', Auth.Validate(['email', 'anna@x.com', 'password', 'secret', 'active', True]) and
    not Auth.Validate(['email', 'anna@x.com', 'password', 'secret', 'active', False]));
  T('with no condition at all nobody gets in', not Auth.Validate(['password', 'secret']));
  T('empty password does not get in', not Auth.Validate(['email', 'anna@x.com', 'password', '']));
end;

procedure Outside;
var
  U: TUser;
begin
  { outside a request: commands and tests }
  BeginScope;
  T('starts as guest', Auth.Guest and (Auth.Id = 0) and (Auth.User = nil));
  T('Attempt', Auth.Attempt(['email', 'anna@x.com', 'password', 'secret']) and Auth.Check and (Auth.User<TUser>.Email = 'anna@x.com'));
  T('in-memory request inherits the test user', Field(Ask('GET', '/api/default'), 'guest') = 'false');
  Auth.Logout;
  T('Logout', Auth.Guest);
  T('LoginUsingId', (Auth.LoginUsingId(1) <> nil) and (Auth.Id = 1));
  Auth.Logout;
  T('missing OnceUsingId', not Auth.OnceUsingId(999999) and Auth.Guest);
  T('id with junk does not become a number', Auth.LoginUsingId('1abc') = nil);
  U := TUser.Find(2);
  Auth.SetUser(U);
  T('SetUser', Auth.User = U);
  try
    Auth.User<TOrder>;
    T('User<T> checks the class', False);
  except
    on E: EAuth do T('User<T> checks the class', True);
  end;
  EndScope;
  BeginScope;
  T('end of scope forgets the user', Auth.Guest);
  T('and so do the requests', Ask('GET', '/api/default').Status = 401);
  EndScope;
end;

procedure Guards;
var
  R: TResponse;
  Anna, Other: TUser;
  Token, Json: string;
  P: TOrder;
begin
  Anna := TUser.Where('email', 'anna@x.com').First;
  Token := Anna.CreateToken('x').PlainTextToken;
  R := Ask('GET', '/api/me?email=anna@x.com');
  T('401 in the expected format', (R.Status = 401) and (R.Content = '{"message":"You need to sign in."}'), R.Content);
  R := Ask('GET', '/api/me?email=anna@x.com', Token);
  T('auth:tokens', (R.Status = 200) and (Field(R, 'email') = 'anna@x.com'), R.Content);
  T('password left out of the JSON', Pos('password', R.Content) = 0, R.Content);
  T('auth:api', Ask('GET', '/api/api-guard', Token).Status = 200);
  R := Ask('GET', '/api/unguarded', Token);
  T('route without auth also recognizes the token', (Field(R, 'guest') = 'false') and (Field(R, 'user') = 'true'), R.Content);
  R := Ask('GET', '/api/logOut', Token);
  T('Logout applies to the request', (Field(R, 'guest') = 'true') and (Field(R, 'request') = 'true'), R.Content);
  T('and does not delete the token', Ask('GET', '/api/api-guard', Token).Status = 200);
  R := Ask('GET', '/api/internal');
  T('Login with an object from an inner scope', Field(R, 'email') = 'beth@x.com', R.Content);

  R := Basic('anna@x.com', 'secret');
  T('correct basic', (R.Status = 200) and (Field(R, 'guest') = 'false'), R.Content);
  R := Basic('anna@x.com', 'wrong');
  T('wrong basic', (R.Status = 401) and (Pos('Basic realm=', R.GetHeader('WWW-Authenticate')) = 1), R.Content + R.Headers);
  T('basic without a header', Ask('GET', '/api/basic').Status = 401);
  T('basic with broken base64', App.Handle('GET', '/api/basic', '', ['Authorization', 'Basic ###']).Status = 401);

  T('ViaRequest', Field(App.Handle('GET', '/api/key', '', ['X-Key', 'abc']), 'guest') = 'false');
  T('second guard in the list', Ask('GET', '/api/key', Token).Status = 200);
  T('neither of them', Ask('GET', '/api/key', 'x').Status = 401);

  Db.Execute('UPDATE a_users SET api_token = ? WHERE id = ?', [Sha256Hex('my-key'), Anna.Id]);
  T('driver token', Ask('GET', '/api/column', 'my-key').Status = 200);
  T('token driver, wrong token', Ask('GET', '/api/column', 'my-keY').Status = 401);

  { database provider, without a model }
  R := Basic('anna@x.com', 'secret', '/api/raw');
  T('basic driver with the database provider', (R.Status = 200) and (Field(R, 'id') = IntToStr(Anna.Id)), R.Content);
  Json := ObjectToJson(Auth.Provider('raw').FindById(IntToStr(Anna.Id)));
  T('JSON of the generic user without secrets', (Pos('password', Json) = 0) and (Pos('remember_token', Json) = 0) and (Pos('anna@x.com', Json) > 0), Json);

  { a guest gets 401 whether the record exists or not }
  P := TOrder.New(['user_id', Anna.Id, 'title', 'a']);
  T('401 before looking up the model', (Ask('GET', '/api/orders/' + IntToStr(P.Id)).Status = 401) and (Ask('GET', '/api/orders/99999').Status = 401));
  T('404 only for signed-in users', Ask('GET', '/api/orders/99999', Token).Status = 404);

  { password confirmation: per token }
  Other := TUser.Where('email', 'beth@x.com').First;
  T('423 without confirming', Ask('POST', '/api/dangerous', Token).Status = 423);
  T('wrong password does not confirm', (Ask('POST', '/api/confirm', Token, '{"password":"x"}').Status = 422) and (Ask('POST', '/api/dangerous', Token).Status = 423));
  T('confirm', (Ask('POST', '/api/confirm', Token, '{"password":"secret"}').Status = 204) and (Ask('POST', '/api/dangerous', Token).Status = 200));
  T('another token of the same user does not inherit it', Ask('POST', '/api/dangerous', Anna.CreateToken('y').PlainTextToken).Status = 423);
  T('nor another user', Ask('POST', '/api/dangerous', Other.CreateToken('y').PlainTextToken).Status = 423);
  T('current_password rule', (Ask('POST', '/api/password', Token, '{"current":"secret"}').Status = 200) and
    (Ask('POST', '/api/password', Token, '{"current":"x"}').Status = 422));
end;

procedure Time;
const
  N = 6;
var
  A, B, I: Int64;
begin
  { at production cost the difference disappears inside bcrypt }
  Hash.Configure(10);
  NewUser('time@x.com', 'secret');
  A := Micros;
  for I := 1 to N do Auth.Validate(['email', 'time@x.com', 'password', 'wrong']);
  A := Micros - A;
  B := Micros;
  for I := 1 to N do Auth.Validate(['email', 'nobody@x.com', 'password', 'wrong']);
  B := Micros - B;
  Hash.Configure(4);
  WriteLn('      account exists: ', A div N, ' us, does not exist: ', B div N, ' us');
  T('similar time for a user that does not exist', Abs(A - B) * 100 div A < 40, IntToStr(A) + ' x ' + IntToStr(B));
end;

procedure Parallel;
const
  N = 12;
var
  S: TServer;
  L: array[0..N - 1] of TLoad;
  I, Wrong, Others: Integer;
  U: TUser;
begin
  S := StartServer(18401);
  BeginScope;
  for I := 0 to N - 1 do
  begin
    U := NewUser('p' + IntToStr(I) + '@x.com');
    L[I] := TLoad.Create(True);
    L[I].Token := U.CreateToken('load').PlainTextToken;
    L[I].Expected := U.Email;
    L[I].Rounds := 80;
  end;
  EndScope;
  for I := 0 to N - 1 do L[I].Start;
  Wrong := 0;
  Others := 0;
  for I := 0 to N - 1 do
  begin
    L[I].WaitFor;
    Inc(Wrong, L[I].Wrong);
    Inc(Others, L[I].Others);
    L[I].Free;
  end;
  T('12 clients, 960 requests: each one sees only itself', Wrong = 0, IntToStr(Wrong));
  T('960 anonymous requests on the same threads: always guest', Others = 0, IntToStr(Others));
  ToServer(S);
end;

procedure BootError(const Name, Snippet: string);
begin
  try
    Auth.Reset;
    Auth.Prepare;
    T(Name, False, 'no error');
  except
    on E: EAuth do T(Name, Pos(Snippet, E.Message) > 0, E.Message);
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
    T('missing guard', False);
  except
    on E: EAuth do T('missing guard', True);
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
