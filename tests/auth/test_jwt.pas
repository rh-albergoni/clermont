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
    function Me(ARequest: TRequest): TObject;
    function Login(ARequest: TRequest): TObject;
    function Renew(ARequest: TRequest): TObject;
    function LogOut(ARequest: TRequest): TObject;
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

function TC.Me(ARequest: TRequest): TObject;
begin
  Result := ARequest.User;
end;

function TC.Login(ARequest: TRequest): TObject;
var
  Token: string;
begin
  Token := Jwt.Attempt(['email', ARequest.Input('email'), 'password', ARequest.Input('password')]);
  if Token = '' then Abort(401);
  Result := Jwt.TokenResponse(Token);
end;

function TC.Renew(ARequest: TRequest): TObject;
begin
  Result := Jwt.TokenResponse(Jwt.Refresh(ARequest.BearerToken));
end;

function TC.LogOut(ARequest: TRequest): TObject;
begin
  Jwt.Invalidate(ARequest.BearerToken);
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
  Payload: TJwtPayload;
begin
  for I := 1 to 150 do
  begin
    BeginScope;
    if (Jwt.Verify(Token, Payload) <> jeNone) or (Payload.Subject <> Owner) then Inc(Wrong);
    if Jwt.Verify(Copy(Token, 1, Length(Token) - 10) + 'AAAAAAAAAA', Payload) = jeNone then Inc(Wrong);
    EndScope;
  end;
  ReleaseThreadScope;
end;

procedure Routes;
var
  Value: TC;
begin
  Value := Route.Controller<TC>;
  Route.Get('/me', Value.Me).Middleware('auth:jwt');
  Route.Get('/customers', Value.Me).Middleware('auth:jwt-customers');
  Route.Post('/login', Value.Login);
  Route.Post('/renew', Value.Renew);
  Route.Post('/logOut', Value.LogOut).Middleware('auth:jwt');
end;

function Status(const Token: string; const Url: string = '/api/me'): Integer;
begin
  Result := Ask('GET', Url, Token).Status;
end;

function B64(const Text: string): string;
begin
  Result := BinToBase64uri(RawByteString(Text));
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
  Json: TJson;
  I: Integer;
begin
  Json := ParseJson(Base64uriToBin(RawUtf8(Token.Split(['.'])[1])));
  for I := 0 to Length(Pairs) div 2 - 1 do
    if Pairs[I * 2 + 1].IsNull then Json.Remove(Pairs[I * 2].AsText) else Json.Put(Pairs[I * 2].AsText, Pairs[I * 2 + 1]);
  Result := Jwt.Encode(Json);
end;

function Reason(const Token: string): TJwtError;
var
  Payload: TJwtPayload;
begin
  Result := Jwt.Verify(Token, Payload);
end;

function FixturesDir: string;
begin
  Result := GetEnvironmentVariable('FIXTURES');
  if Result = '' then Result := ExtractFilePath(ExpandFileName({$I %FILE%})) + '../fixtures/';
  { FILE is relative to the folder fpc ran in }
  if not DirectoryExists(Result) then Result := ExpandFileName('tests/fixtures/');
end;

{ fixtures/jwt.py: verifies and signs without using the framework }
function External(const Args: array of string): string;
var
  Process: TProcess;
  Arg: string;
begin
  Process := TProcess.Create(nil);
  try
    Process.Executable := '/usr/bin/python3';
    Process.Parameters.Add(FixturesDir + 'jwt.py');
    for Arg in Args do Process.Parameters.Add(Arg);
    Process.Options := [poUsePipes, poWaitOnExit];
    Process.Execute;
    SetLength(Result, Process.Output.NumBytesAvailable);
    if Result <> '' then Process.Output.Read(Result[1], Length(Result));
  finally
    Process.Free;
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
  Response: TResponse;
  AccessToken: string;
  Payload: TJwtPayload;
begin
  Anna := TUser.Where('email', 'anna@x.com').First;
  Response := Ask('POST', '/api/login', '', '{"email":"anna@x.com","password":"secret"}');
  AccessToken := Field(Response, 'access_token');
  Check('login', (Response.Status = 200) and (Field(Response, 'token_type') = 'bearer') and (Field(Response, 'expires_in') = '3600'), Response.Content);
  Check('wrong password', Ask('POST', '/api/login', '', '{"email":"anna@x.com","password":"x"}').Status = 401);
  Check('auth:jwt', Field(Ask('GET', '/api/me', AccessToken), 'email') = 'anna@x.com');
  Response := Ask('GET', '/api/me', 'x.y.z');
  Check('401 in the expected format', (Response.Status = 401) and (Response.Content = '{"message":"You need to sign in."}'), Response.Content);
  Payload := Jwt.Decode(Jwt.FromUser(Anna, ['role', 'manager']));
  Check('custom claim', (Payload.Get('role') = 'manager') and (Payload.Subject = IntToStr(Anna.Id)));
  try
    Jwt.FromUser(Anna, ['sub', 99]);
    Check('reserved claim', False);
  except
    on E: EAuth do Check('reserved claim', True);
  end;
end;

{ signature verified by another library, both ways }
procedure Interoperate(const Algo: string);
var
  Text, Key, Publish: string;
  Workers: array[0..5] of TVerify;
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
  Text := Jwt.FromUser(TUser.Where('email', 'anna@x.com').First);
  Check(Algo + ': openssl verifies ours', External(['verify', Text, Algo, Publish]) = 'ok');
  Check(Algo + ': accepted by the API', Status(Text) = 200);
  Check(Algo + ': we verify the one from openssl', Status(External(['sign', Text, Algo, Key])) = 200);
  Wrong := 0;
  for I := 0 to 5 do
  begin
    Workers[I] := TVerify.Create(True);
    Workers[I].Owner := IntToStr(I + 1);
    Workers[I].Token := Com(Text, ['sub', IntToStr(I + 1), 'jti', 'j' + IntToStr(I)]);
  end;
  for I := 0 to 5 do Workers[I].Start;
  for I := 0 to 5 do
  begin
    Workers[I].WaitFor;
    Inc(Wrong, Workers[I].Wrong);
    Workers[I].Free;
  end;
  Check(Algo + ': 1800 verifications in 6 threads', Wrong = 0, IntToStr(Wrong));
  Check(Algo + ': body altered', Reason(StringReplace(Text, '.', '.x', [])) in [jeSignature, jeMalformed]);
end;

procedure Forged;
var
  Anna, Beth: TUser;
  Left, Right, Body, Pub, Item, Hdr: string;
  Pa, Pb: TStringArray;
  I, Passed: Integer;
  Der: RawByteString;
begin
  Configure('HS256');
  Anna := TUser.Where('email', 'anna@x.com').First;
  Beth := TUser.Where('email', 'beth@x.com').First;
  Left := Jwt.FromUser(Anna);
  Right := Jwt.FromUser(Beth);
  Pa := TStringArray(Left.Split(['.']));
  Pb := TStringArray(Right.Split(['.']));
  Body := Base64uriToBin(RawUtf8(Pa[1]));

  for Item in TStringArray.Create('none', 'None', 'NONE', 'nOnE', '') do
  begin
    Hdr := B64('{"typ":"JWT","alg":"' + Item + '"}');
    Check('alg "' + Item + '"', (Status(Hdr + '.' + Pa[1] + '.') = 401) and (Status(Hdr + '.' + Pa[1]) = 401) and
      (Status(Hdr + '.' + Pa[1] + '.' + Pa[2]) = 401) and (Reason(Hdr + '.' + Pa[1] + '.') = jeAlgorithm));
  end;
  Check('no alg', Reason(Forge('{"typ":"JWT"}', Body, Secret)) = jeAlgorithm);
  Check('alg that is not text', Reason(Forge('{"alg":["HS256"]}', Body, Secret)) = jeAlgorithm);
  Check('another HMAC', Reason(Forge('{"alg":"HS512"}', Body, Secret)) = jeAlgorithm);
  Check('unknown crit', Reason(Forge('{"alg":"HS256","crit":["x"]}', Body, Secret)) = jeAlgorithm);
  Check('control: the same forgery with the right key passes', Reason(Forge('{"alg":"HS256"}', Body, Secret)) = jeNone);
  Check('wrong key', Reason(Forge('{"alg":"HS256"}', Body, Secret + 'x')) = jeSignature);
  Check('empty key', Reason(Forge('{"alg":"HS256"}', Body, '')) = jeSignature);
  Check('body of one with the signature of the other', Reason(Pa[0] + '.' + Pb[1] + '.' + Pa[2]) = jeSignature);
  Check('user changed in the body', Reason(Pa[0] + '.' + B64(StringReplace(Body, '"sub":"' + IntToStr(Anna.Id) + '"', '"sub":"' + IntToStr(Beth.Id) + '"', [])) + '.' + Pa[2]) = jeSignature);
  Passed := 0;
  for I := 1 to Length(Left) do
  begin
    Item := Left;
    if Item[I] = 'A' then Item[I] := 'B' else Item[I] := 'A';
    if Reason(Item) = jeNone then Inc(Passed);
  end;
  Check('no swapped letter passes', Passed = 0, IntToStr(Passed));
  Check('truncated signature', (Reason(Copy(Left, 1, Length(Left) - 4)) <> jeNone) and (Reason(Left + '=') <> jeNone) and (Reason(Left + '.x') = jeMalformed));
  Check('junk', (Reason('') = jeMalformed) and (Reason('..') <> jeNone) and (Reason('a.b.c') <> jeNone) and (Reason(StringOfChar('a', 100000)) = jeMalformed));

  { algorithm confusion: the RS256 public key used as the HS256 secret }
  Configure('RS256');
  Pub := StringFromFile(Folder + '/RS256.pub');
  Left := Jwt.FromUser(Anna);
  Body := Base64uriToBin(RawUtf8(Left.Split(['.'])[1]));
  Check('HS256 signed with the public key', (Reason(Forge('{"typ":"JWT","alg":"HS256"}', Body, Pub)) = jeAlgorithm) and
    (Reason(Forge('{"typ":"JWT","alg":"RS256"}', Body, Pub)) = jeSignature) and
    (Reason(Forge('{"typ":"JWT","alg":"HS256"}', Body, Trim(Pub))) = jeAlgorithm));
  Check('HS256 with the right secret on an RS256 server', Status(Pa[0] + '.' + Pa[1] + '.' + Pa[2]) = 401);
  Configure('ES256');
  Left := Jwt.FromUser(Anna);
  Der := StringOfChar(#0, 64);
  Check('ES256 with a zeroed signature', Reason(Copy(Left, 1, LastDelimiter('.', Left)) + B64(Der)) = jeSignature);
  Check('ES256 in DER is not accepted', Reason(Copy(Left, 1, LastDelimiter('.', Left)) + B64(#$30#6#2#1#1#2#1#1)) = jeSignature);
  Configure('HS256');
end;

procedure Claims;
var
  Text: string;
  Anna: TUser;
  Cli: TCustomer;
  Current: Int64;
begin
  Anna := TUser.Where('email', 'anna@x.com').First;
  Text := Jwt.FromUser(Anna);
  Current := UnixTimeUtc;
  Check('expired', (Reason(Com(Text, ['exp', Current - 1])) = jeExpired) and (Status(Com(Text, ['exp', Current - 1])) = 401));
  Check('expires this very second', Reason(Com(Text, ['exp', Current])) = jeExpired);
  Check('no exp, exp as text or negative', (Reason(Com(Text, ['exp', nil])) = jeClaims) and (Reason(Com(Text, ['exp', '9999999999'])) = jeClaims) and (Reason(Com(Text, ['exp', -5])) = jeClaims));
  Check('nbf in the future', (Reason(Com(Text, ['nbf', Current + 100])) = jeNotYet) and (Reason(Com(Text, ['nbf', 'x'])) = jeClaims));
  Check('iat in the future', Reason(Com(Text, ['iat', Current + 100])) = jeNotYet);
  Check('another issuer', (Reason(Com(Text, ['iss', 'http://other'])) = jeClaims) and (Reason(Com(Text, ['iss', nil])) = jeClaims));
  Check('no jti or no sub', (Reason(Com(Text, ['jti', nil])) = jeClaims) and (Reason(Com(Text, ['sub', nil])) = jeClaims));
  Check('missing user', Status(Com(Text, ['sub', '99999'])) = 401);
  Config.Put('jwt.leeway', 30);
  Jwt.Configure;
  Check('leeway', (Reason(Com(Text, ['exp', Current - 10])) = jeNone) and (Reason(Com(Text, ['exp', Current - 60])) = jeExpired));
  Config.Put('jwt.leeway', 0);
  Config.Put('jwt.audience', 'app');
  Jwt.Configure;
  Check('aud', (Reason(Text) = jeClaims) and (Reason(Jwt.FromUser(Anna)) = jeNone) and (Reason(Com(Text, ['aud', 'other'])) = jeClaims) and
    (Reason(Com(Text, ['aud', ListOf(['x', 'app'])])) = jeNone));
  Config.Put('jwt.audience', '');
  Jwt.Configure;

  Cli := TCustomer.ForceCreate(['id', Anna.Id, 'email', 'c@x.com', 'password', 'x']);
  Check('a customer token does not get in as a user', (Status(Jwt.FromUser(Cli)) = 401) and (Status(Jwt.FromUser(Cli), '/api/customers') = 200) and
    (Status(Text, '/api/customers') = 401));
  Anna := NewUser('swap@x.com');
  Text := Jwt.FromUser(Anna);
  Check('changing the password invalidates the tokens', Status(Text) = 200);
  Anna.Password := 'fresh';
  Anna.Save;
  Check('  after the change', Status(Text) = 401);
end;

procedure Renewal;
var
  Anna: TUser;
  Left, Right: string;
  Workers: array[0..5] of TRenew;
  I, RightList: Integer;
  Current: Int64;
begin
  Anna := TUser.Where('email', 'anna@x.com').First;
  Current := UnixTimeUtc;
  Left := Jwt.FromUser(Anna, ['role', 'x']);
  Right := Field(Ask('POST', '/api/renew', Left), 'access_token');
  Check('renew', (Right <> '') and (Right <> Left) and (Status(Right) = 200) and (Jwt.Decode(Right).Get('role') = 'x'));
  Check('the old one stops working', (Status(Left) = 401) and (Reason(Left) = jeRevoked));
  Check('and does not refresh again', Ask('POST', '/api/renew', Left).Status = 401);
  Left := Jwt.FromUser(Anna);
  Check('refreshes an expired one within the window', Ask('POST', '/api/renew', Com(Left, ['exp', Current - 100])).Status = 200);
  Left := Jwt.FromUser(Anna);
  Check('does not refresh after refresh_ttl', Ask('POST', '/api/renew', Com(Left, ['oat', Current - 20161 * 60])).Status = 401);
  Check('the window counts from login, not from the refresh', Jwt.Decode(Jwt.Refresh(Com(Left, ['oat', Current - 600]))).Get('oat') = IntToStr(Current - 600));
  Check('logout', (Ask('POST', '/api/logOut', Right).Status = 204) and (Status(Right) = 401) and (Ask('POST', '/api/renew', Right).Status = 401));
  Check('refresh with a forged token', Ask('POST', '/api/renew', 'a.b.c').Status = 401);

  Left := Jwt.FromUser(Anna);
  for I := 0 to 5 do
  begin
    Workers[I] := TRenew.Create(True);
    Workers[I].Token := Left;
  end;
  for I := 0 to 5 do Workers[I].Start;
  RightList := 0;
  for I := 0 to 5 do
  begin
    Workers[I].WaitFor;
    Inc(RightList, Workers[I].RightList);
    Workers[I].Free;
  end;
  Check('6 refreshes at once: only one succeeds', RightList = 1, IntToStr(RightList));
end;

procedure Refuse(const Name, Key, Value: string);
var
  Before: string;
begin
  Before := Config(Key);
  Config.Put(Key, Value);
  try
    Jwt.Configure;
    Check(Name, False);
  except
    on E: EAuth do Check(Name, (Value = '') or (Pos(Value, E.Message) = 0) or (Length(Value) < 8), E.Message);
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
    Check('without the private key it does not issue', False);
  except
    on E: EAuth do Check('without the private key it does not issue', True);
  end;
  Configure('HS256');

  SetBasePath(Folder);
  FileFromString('APP_NAME=x'#10'JWT_SECRET='#10'OTHER=1'#10, Folder + '/.env');
  Check('jwt:secret', Cli.Call('jwt:secret', []) = 0);
  Text := StringFromFile(Folder + '/.env');
  Check('  writes to .env without touching the rest', (Pos('APP_NAME=x'#10'JWT_SECRET=', Text) = 1) and (Pos(#10'OTHER=1'#10, Text) > 0) and (Length(Text) = 11 + 11 + 64 + 1 + 8), Text);
  Cli.Call('jwt:secret', []);
  Check('  does not replace without --force', StringFromFile(Folder + '/.env') = Text);
  Check('  replaces with --force', (Cli.Call('jwt:secret', ['--force']) = 0) and (StringFromFile(Folder + '/.env') <> Text));
end;

procedure Bench;
var
  Algo, Text: string;
  I: Integer;
  Days: Int64;
  Payload: TJwtPayload;
  Anna: TUser;
begin
  Anna := TUser.Where('email', 'anna@x.com').First;
  for Algo in TStringArray.Create('HS256', 'RS256', 'ES256') do
  begin
    Configure(Algo);
    Days := Micros;
    for I := 1 to 200 do begin BeginScope; Text := Jwt.FromUser(Anna); EndScope; end;
    Write('      ', Algo, ': issue ', (Micros - Days) div 200, ' us, verify ');
    Days := Micros;
    for I := 1 to 1000 do begin BeginScope; Jwt.Verify(Text, Payload); EndScope; end;
    Write((Micros - Days) / 1000:0:1, ' us, request auth:jwt ');
    Days := Micros;
    for I := 1 to 1000 do begin BeginScope; Ask('GET', '/api/me', Text); EndScope; end;
    WriteLn((Micros - Days) / 1000:0:1, ' us');
  end;
end;

procedure Keys;
var
  Text: string;
begin
  Folder := IncludeTrailingPathDelimiter(GetTempDir) + 'fw_jwt_' + IntToStr(GetProcessID);
  ForceDirectories(Folder);
  Process.RunCommand('sh', ['-c', 'cd "$0" && exec 2>/dev/null; openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out RS256.key && openssl pkey -in RS256.key -pubout -out RS256.pub && ' +
    'openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:1024 -out weak.key && openssl pkey -in weak.key -pubout -out weak.pub && ' +
    'openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out ES256.key && openssl pkey -in ES256.key -pubout -out ES256.pub && ' +
    'openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out other.key', Folder], Text);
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
