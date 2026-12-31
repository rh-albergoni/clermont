{ JWT: HS256, RS256 and ES256 (checked with openssl), expiry, refresh, revocation and forged tokens.
  Uses python3 and openssl. "test_jwt bench" measures each algorithm }
program test_jwt;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring,{$endif}
  Classes, SysUtils, Process, DateUtils, mormot.core.os, mormot.core.base, mormot.core.buffers,
  Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Config, Clermont.Cache, Clermont.Encryption, Clermont.Console, Clermont.Http, Clermont.Routing,
  Clermont.App, Clermont.Auth, Clermont.Auth.Core, Clermont.Jwt, authkit;

const
  Secret = '0123456789abcdef0123456789abcdef0123456789abcdef';

type
  TC = class(TController)
  public
    function Me(R: TRequest): TObject;
    function Login(R: TRequest): TObject;
    function Renew(R: TRequest): TObject;
    function LogOut(R: TRequest): TObject;
  end;

  TRenew = class(TThread)
  public
    Token: string;
    RightList: Integer;
    procedure Execute; override;
  end;

  { verifies tokens of different users at the same time, with the same key }
  TVerify = class(TThread)
  public
    Token, Owner: string;
    Wrong: Integer;
    procedure Execute; override;
  end;

var
  Folder: string;
  Kickoff: LongInt = 0;

function TC.Me(R: TRequest): TObject;
begin
  Result := R.User;
end;

function TC.Login(R: TRequest): TObject;
var
  Token: string;
begin
  Token := Jwt.Attempt(['email', R.Input('email'), 'password', R.Input('password')]);
  if Token = '' then Abort(401);
  Result := Jwt.TokenResponse(Token);
end;

function TC.Renew(R: TRequest): TObject;
begin
  Result := Jwt.TokenResponse(Jwt.Refresh(R.BearerToken));
end;

function TC.LogOut(R: TRequest): TObject;
begin
  Jwt.Invalidate(R.BearerToken);
  Result := nil;
end;

procedure TRenew.Execute;
begin
  InterlockedIncrement(Kickoff);
  while Kickoff < 6 do Sleep(0);
  BeginScope;
  try
    Jwt.Refresh(Token);
    RightList := 1;
  except
    on E: EJwt do RightList := 0;
  end;
  EndScope;
  ReleaseThreadScope;
end;

procedure TVerify.Execute;
var
  I: Integer;
  P: TJwtPayload;
begin
  for I := 1 to 150 do
  begin
    BeginScope;
    if (Jwt.Verify(Token, P) <> jeNone) or (P.Subject <> Owner) then Inc(Wrong);
    if Jwt.Verify(Copy(Token, 1, Length(Token) - 10) + 'AAAAAAAAAA', P) = jeNone then Inc(Wrong);
    EndScope;
  end;
  ReleaseThreadScope;
end;

procedure Routes;
var
  C: TC;
begin
  C := Route.Controller<TC>;
  Route.Get('/me', C.Me).Middleware('auth:jwt');
  Route.Get('/customers', C.Me).Middleware('auth:jwt-customers');
  Route.Post('/login', C.Login);
  Route.Post('/renew', C.Renew);
  Route.Post('/logOut', C.LogOut).Middleware('auth:jwt');
end;

function Status(const Token: string; const Url: string = '/api/me'): Integer;
begin
  Result := Ask('GET', Url, Token).Status;
end;

function B64(const S: string): string;
begin
  Result := BinToBase64uri(RawByteString(S));
end;

{ token made by hand, with whatever header and claims the attacker wants }
function Forge(const Header, Body, Key: string): string;
begin
  Result := B64(Header) + '.' + B64(Body);
  Result := Result + '.' + B64(HashHmacBytes(Result, Key));
end;

{ replaces claims and signs with the right key: only to test the check of each one }
function Com(const Token: string; const Pairs: array of TJsonValue): string;
var
  J: TJson;
  I: Integer;
begin
  J := ParseJson(Base64uriToBin(RawUtf8(Token.Split(['.'])[1])));
  for I := 0 to Length(Pairs) div 2 - 1 do
    if Pairs[I * 2 + 1].IsNull then J.Remove(Pairs[I * 2].AsText) else J.Put(Pairs[I * 2].AsText, Pairs[I * 2 + 1]);
  Result := Jwt.Encode(J);
end;

function Reason(const Token: string): TJwtError;
var
  P: TJwtPayload;
begin
  Result := Jwt.Verify(Token, P);
end;

function SupportDir: string;
begin
  Result := GetEnvironmentVariable('SUPPORT');
  if Result = '' then Result := ExtractFilePath(ExpandFileName({$I %FILE%})) + 'support/';
  { FILE is relative to the folder fpc ran in }
  if not DirectoryExists(Result) then Result := ExpandFileName('framework/tests/support/');
end;

{ support/jwt.py: verifies and signs without using the framework }
function External(const Args: array of string): string;
var
  P: TProcess;
  S: string;
begin
  P := TProcess.Create(nil);
  try
    P.Executable := '/usr/bin/python3';
    P.Parameters.Add(SupportDir + 'jwt.py');
    for S in Args do P.Parameters.Add(S);
    P.Options := [poUsePipes, poWaitOnExit];
    P.Execute;
    SetLength(Result, P.Output.NumBytesAvailable);
    if Result <> '' then P.Output.Read(Result[1], Length(Result));
  finally
    P.Free;
  end;
  Result := Trim(Result);
end;

procedure Configure(const Algo: string);
begin
  Config.Put('jwt.algo', Algo);
  Config.Put('jwt.secret', Secret);
  Config.Put('jwt.public_key', '');
  Config.Put('jwt.private_key', '');
  if Algo <> 'HS256' then
  begin
    Config.Put('jwt.public_key', Folder + '/' + Algo + '.pub');
    Config.Put('jwt.private_key', Folder + '/' + Algo + '.key');
  end;
  Jwt.Configure;
end;

procedure Basic;
var
  Anna: TUser;
  R: TResponse;
  A: string;
  P: TJwtPayload;
begin
  Anna := TUser.Where('email', 'anna@x.com').First;
  R := Ask('POST', '/api/login', '', '{"email":"anna@x.com","password":"secret"}');
  A := Field(R, 'access_token');
  T('login', (R.Status = 200) and (Field(R, 'token_type') = 'bearer') and (Field(R, 'expires_in') = '3600'), R.Content);
  T('wrong password', Ask('POST', '/api/login', '', '{"email":"anna@x.com","password":"x"}').Status = 401);
  T('auth:jwt', Field(Ask('GET', '/api/me', A), 'email') = 'anna@x.com');
  R := Ask('GET', '/api/me', 'x.y.z');
  T('401 in the expected format', (R.Status = 401) and (R.Content = '{"message":"You need to sign in."}'), R.Content);
  P := Jwt.Decode(Jwt.FromUser(Anna, ['role', 'manager']));
  T('custom claim', (P.Get('role') = 'manager') and (P.Subject = IntToStr(Anna.Id)));
  try
    Jwt.FromUser(Anna, ['sub', 99]);
    T('reserved claim', False);
  except
    on E: EAuth do T('reserved claim', True);
  end;
end;

{ signature verified by another library, both ways }
procedure Interoperate(const Algo: string);
var
  A, Key, Publish: string;
  L: array[0..5] of TVerify;
  I, Wrong: Integer;
begin
  Configure(Algo);
  Key := Secret;
  Publish := Secret;
  if Algo <> 'HS256' then
  begin
    Key := Folder + '/' + Algo + '.key';
    Publish := Folder + '/' + Algo + '.pub';
  end;
  A := Jwt.FromUser(TUser.Where('email', 'anna@x.com').First);
  T(Algo + ': openssl verifies ours', External(['verify', A, Algo, Publish]) = 'ok');
  T(Algo + ': accepted by the API', Status(A) = 200);
  T(Algo + ': we verify the one from openssl', Status(External(['sign', A, Algo, Key])) = 200);
  Wrong := 0;
  for I := 0 to 5 do
  begin
    L[I] := TVerify.Create(True);
    L[I].Owner := IntToStr(I + 1);
    L[I].Token := Com(A, ['sub', IntToStr(I + 1), 'jti', 'j' + IntToStr(I)]);
  end;
  for I := 0 to 5 do L[I].Start;
  for I := 0 to 5 do
  begin
    L[I].WaitFor;
    Inc(Wrong, L[I].Wrong);
    L[I].Free;
  end;
  T(Algo + ': 1800 verifications in 6 threads', Wrong = 0, IntToStr(Wrong));
  T(Algo + ': body altered', Reason(StringReplace(A, '.', '.x', [])) in [jeSignature, jeMalformed]);
end;

procedure Forged;
var
  Anna, Beth: TUser;
  A, B, Body, Pub, X, Hdr: string;
  Pa, Pb: TStringArray;
  I, Passed: Integer;
  Der: RawByteString;
begin
  Configure('HS256');
  Anna := TUser.Where('email', 'anna@x.com').First;
  Beth := TUser.Where('email', 'beth@x.com').First;
  A := Jwt.FromUser(Anna);
  B := Jwt.FromUser(Beth);
  Pa := TStringArray(A.Split(['.']));
  Pb := TStringArray(B.Split(['.']));
  Body := Base64uriToBin(RawUtf8(Pa[1]));

  for X in TStringArray.Create('none', 'None', 'NONE', 'nOnE', '') do
  begin
    Hdr := B64('{"typ":"JWT","alg":"' + X + '"}');
    T('alg "' + X + '"', (Status(Hdr + '.' + Pa[1] + '.') = 401) and (Status(Hdr + '.' + Pa[1]) = 401) and
      (Status(Hdr + '.' + Pa[1] + '.' + Pa[2]) = 401) and (Reason(Hdr + '.' + Pa[1] + '.') = jeAlgorithm));
  end;
  T('no alg', Reason(Forge('{"typ":"JWT"}', Body, Secret)) = jeAlgorithm);
  T('alg that is not text', Reason(Forge('{"alg":["HS256"]}', Body, Secret)) = jeAlgorithm);
  T('another HMAC', Reason(Forge('{"alg":"HS512"}', Body, Secret)) = jeAlgorithm);
  T('unknown crit', Reason(Forge('{"alg":"HS256","crit":["x"]}', Body, Secret)) = jeAlgorithm);
  T('control: the same forgery with the right key passes', Reason(Forge('{"alg":"HS256"}', Body, Secret)) = jeNone);
  T('wrong key', Reason(Forge('{"alg":"HS256"}', Body, Secret + 'x')) = jeSignature);
  T('empty key', Reason(Forge('{"alg":"HS256"}', Body, '')) = jeSignature);
  T('body of one with the signature of the other', Reason(Pa[0] + '.' + Pb[1] + '.' + Pa[2]) = jeSignature);
  T('user changed in the body', Reason(Pa[0] + '.' + B64(StringReplace(Body, '"sub":"' + IntToStr(Anna.Id) + '"', '"sub":"' + IntToStr(Beth.Id) + '"', [])) + '.' + Pa[2]) = jeSignature);
  Passed := 0;
  for I := 1 to Length(A) do
  begin
    X := A;
    if X[I] = 'A' then X[I] := 'B' else X[I] := 'A';
    if Reason(X) = jeNone then Inc(Passed);
  end;
  T('no swapped letter passes', Passed = 0, IntToStr(Passed));
  T('truncated signature', (Reason(Copy(A, 1, Length(A) - 4)) <> jeNone) and (Reason(A + '=') <> jeNone) and (Reason(A + '.x') = jeMalformed));
  T('junk', (Reason('') = jeMalformed) and (Reason('..') <> jeNone) and (Reason('a.b.c') <> jeNone) and (Reason(StringOfChar('a', 100000)) = jeMalformed));

  { algorithm confusion: the RS256 public key used as the HS256 secret }
  Configure('RS256');
  Pub := StringFromFile(Folder + '/RS256.pub');
  A := Jwt.FromUser(Anna);
  Body := Base64uriToBin(RawUtf8(A.Split(['.'])[1]));
  T('HS256 signed with the public key', (Reason(Forge('{"typ":"JWT","alg":"HS256"}', Body, Pub)) = jeAlgorithm) and
    (Reason(Forge('{"typ":"JWT","alg":"RS256"}', Body, Pub)) = jeSignature) and
    (Reason(Forge('{"typ":"JWT","alg":"HS256"}', Body, Trim(Pub))) = jeAlgorithm));
  T('HS256 with the right secret on an RS256 server', Status(Pa[0] + '.' + Pa[1] + '.' + Pa[2]) = 401);
  Configure('ES256');
  A := Jwt.FromUser(Anna);
  Der := StringOfChar(#0, 64);
  T('ES256 with a zeroed signature', Reason(Copy(A, 1, LastDelimiter('.', A)) + B64(Der)) = jeSignature);
  T('ES256 in DER is not accepted', Reason(Copy(A, 1, LastDelimiter('.', A)) + B64(#$30#6#2#1#1#2#1#1)) = jeSignature);
  Configure('HS256');
end;

procedure Claims;
var
  A: string;
  Anna: TUser;
  Cli: TCustomer;
  Current: Int64;
begin
  Anna := TUser.Where('email', 'anna@x.com').First;
  A := Jwt.FromUser(Anna);
  Current := UnixTimeUtc;
  T('expired', (Reason(Com(A, ['exp', Current - 1])) = jeExpired) and (Status(Com(A, ['exp', Current - 1])) = 401));
  T('expires this very second', Reason(Com(A, ['exp', Current])) = jeExpired);
  T('no exp, exp as text or negative', (Reason(Com(A, ['exp', nil])) = jeClaims) and (Reason(Com(A, ['exp', '9999999999'])) = jeClaims) and (Reason(Com(A, ['exp', -5])) = jeClaims));
  T('nbf in the future', (Reason(Com(A, ['nbf', Current + 100])) = jeNotYet) and (Reason(Com(A, ['nbf', 'x'])) = jeClaims));
  T('iat in the future', Reason(Com(A, ['iat', Current + 100])) = jeNotYet);
  T('another issuer', (Reason(Com(A, ['iss', 'http://other'])) = jeClaims) and (Reason(Com(A, ['iss', nil])) = jeClaims));
  T('no jti or no sub', (Reason(Com(A, ['jti', nil])) = jeClaims) and (Reason(Com(A, ['sub', nil])) = jeClaims));
  T('missing user', Status(Com(A, ['sub', '99999'])) = 401);
  Config.Put('jwt.leeway', 30);
  Jwt.Configure;
  T('leeway', (Reason(Com(A, ['exp', Current - 10])) = jeNone) and (Reason(Com(A, ['exp', Current - 60])) = jeExpired));
  Config.Put('jwt.leeway', 0);
  Config.Put('jwt.audience', 'app');
  Jwt.Configure;
  T('aud', (Reason(A) = jeClaims) and (Reason(Jwt.FromUser(Anna)) = jeNone) and (Reason(Com(A, ['aud', 'other'])) = jeClaims) and
    (Reason(Com(A, ['aud', ListOf(['x', 'app'])])) = jeNone));
  Config.Put('jwt.audience', '');
  Jwt.Configure;

  Cli := TCustomer.ForceCreate(['id', Anna.Id, 'email', 'c@x.com', 'password', 'x']);
  T('a customer token does not get in as a user', (Status(Jwt.FromUser(Cli)) = 401) and (Status(Jwt.FromUser(Cli), '/api/customers') = 200) and
    (Status(A, '/api/customers') = 401));
  Anna := NewUser('swap@x.com');
  A := Jwt.FromUser(Anna);
  T('changing the password invalidates the tokens', Status(A) = 200);
  Anna.Password := 'fresh';
  Anna.Save;
  T('  after the change', Status(A) = 401);
end;

procedure Renewal;
var
  Anna: TUser;
  A, B: string;
  L: array[0..5] of TRenew;
  I, RightList: Integer;
  Current: Int64;
begin
  Anna := TUser.Where('email', 'anna@x.com').First;
  Current := UnixTimeUtc;
  A := Jwt.FromUser(Anna, ['role', 'x']);
  B := Field(Ask('POST', '/api/renew', A), 'access_token');
  T('renew', (B <> '') and (B <> A) and (Status(B) = 200) and (Jwt.Decode(B).Get('role') = 'x'));
  T('the old one stops working', (Status(A) = 401) and (Reason(A) = jeRevoked));
  T('and does not refresh again', Ask('POST', '/api/renew', A).Status = 401);
  A := Jwt.FromUser(Anna);
  T('refreshes an expired one within the window', Ask('POST', '/api/renew', Com(A, ['exp', Current - 100])).Status = 200);
  A := Jwt.FromUser(Anna);
  T('does not refresh after refresh_ttl', Ask('POST', '/api/renew', Com(A, ['oat', Current - 20161 * 60])).Status = 401);
  T('the window counts from login, not from the refresh', Jwt.Decode(Jwt.Refresh(Com(A, ['oat', Current - 600]))).Get('oat') = IntToStr(Current - 600));
  T('logout', (Ask('POST', '/api/logOut', B).Status = 204) and (Status(B) = 401) and (Ask('POST', '/api/renew', B).Status = 401));
  T('refresh with a forged token', Ask('POST', '/api/renew', 'a.b.c').Status = 401);

  A := Jwt.FromUser(Anna);
  for I := 0 to 5 do
  begin
    L[I] := TRenew.Create(True);
    L[I].Token := A;
  end;
  for I := 0 to 5 do L[I].Start;
  RightList := 0;
  for I := 0 to 5 do
  begin
    L[I].WaitFor;
    Inc(RightList, L[I].RightList);
    L[I].Free;
  end;
  T('6 refreshes at once: only one succeeds', RightList = 1, IntToStr(RightList));
end;

procedure Refuse(const Name, Key, Value: string);
var
  Before: string;
begin
  Before := Config(Key);
  Config.Put(Key, Value);
  try
    Jwt.Configure;
    T(Name, False);
  except
    on E: EAuth do T(Name, (Value = '') or (Pos(Value, E.Message) = 0) or (Length(Value) < 8), E.Message);
  end;
  Config.Put(Key, Before);
end;

procedure Configuration;
var
  Text: string;
begin
  Refuse('short secret', 'jwt.secret', 'too-short-for-hs256');
  Refuse('unknown algorithm', 'jwt.algo', 'none');
  Refuse('null cache does not keep revocations', 'jwt.blacklist_store', 'null');
  Configure('ES256');
  Refuse('key of another type', 'jwt.public_key', Folder + '/RS256.pub');
  Refuse('private key from another pair', 'jwt.private_key', Folder + '/other.key');
  Configure('RS256');
  Refuse('1024-bit RSA', 'jwt.public_key', Folder + '/weak.pub');

  Config.Put('jwt.private_key', '');
  Jwt.Configure;
  try
    Jwt.FromUser(TUser.Where('email', 'anna@x.com').First);
    T('without the private key it does not issue', False);
  except
    on E: EAuth do T('without the private key it does not issue', True);
  end;
  Configure('HS256');

  SetBasePath(Folder);
  FileFromString('APP_NAME=x'#10'JWT_SECRET='#10'OTHER=1'#10, Folder + '/.env');
  T('jwt:secret', Cli.Call('jwt:secret', []) = 0);
  Text := StringFromFile(Folder + '/.env');
  T('  writes to .env without touching the rest', (Pos('APP_NAME=x'#10'JWT_SECRET=', Text) = 1) and (Pos(#10'OTHER=1'#10, Text) > 0) and (Length(Text) = 11 + 11 + 64 + 1 + 8), Text);
  Cli.Call('jwt:secret', []);
  T('  does not replace without --force', StringFromFile(Folder + '/.env') = Text);
  T('  replaces with --force', (Cli.Call('jwt:secret', ['--force']) = 0) and (StringFromFile(Folder + '/.env') <> Text));
end;

procedure Bench;
var
  Algo, A: string;
  I: Integer;
  D: Int64;
  P: TJwtPayload;
  Anna: TUser;
begin
  Anna := TUser.Where('email', 'anna@x.com').First;
  for Algo in TStringArray.Create('HS256', 'RS256', 'ES256') do
  begin
    Configure(Algo);
    D := Micros;
    for I := 1 to 200 do begin BeginScope; A := Jwt.FromUser(Anna); EndScope; end;
    Write('      ', Algo, ': issue ', (Micros - D) div 200, ' us, verify ');
    D := Micros;
    for I := 1 to 1000 do begin BeginScope; Jwt.Verify(A, P); EndScope; end;
    Write((Micros - D) / 1000:0:1, ' us, request auth:jwt ');
    D := Micros;
    for I := 1 to 1000 do begin BeginScope; Ask('GET', '/api/me', A); EndScope; end;
    WriteLn((Micros - D) / 1000:0:1, ' us');
  end;
end;

procedure Keys;
var
  S: string;
begin
  Folder := IncludeTrailingPathDelimiter(GetTempDir) + 'fw_jwt_' + IntToStr(GetProcessID);
  ForceDirectories(Folder);
  Process.RunCommand('sh', ['-c', 'cd "$0" && exec 2>/dev/null; openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out RS256.key && openssl pkey -in RS256.key -pubout -out RS256.pub && ' +
    'openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:1024 -out weak.key && openssl pkey -in weak.key -pubout -out weak.pub && ' +
    'openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out ES256.key && openssl pkey -in ES256.key -pubout -out ES256.pub && ' +
    'openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out other.key', Folder], S);
end;

begin
  Keys;
  Prepare;
  Config.Put('auth.guards.jwt.driver', 'jwt');
  Config.Put('auth.guards.jwt.provider', 'users');
  Config.Put('auth.guards.jwt-customers.driver', 'jwt');
  Config.Put('auth.guards.jwt-customers.provider', 'customers');
  Config.Put('jwt.secret', Secret);
  App.WithRouting(Routes);
  App.Boot;
  BeginScope;
  NewUser('anna@x.com');
  NewUser('beth@x.com');
  if ParamStr(1) = 'bench' then Bench
  else
  begin
    Basic;
    Interoperate('HS256');
    Interoperate('RS256');
    Interoperate('ES256');
    Forged;
    Claims;
    Renewal;
    Configuration;
  end;
  EndScope;
  Finish;
end.
