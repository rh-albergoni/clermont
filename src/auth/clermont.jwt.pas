{ JWT: 'jwt' guard driver, issuing, refreshing and revoking. HS256, RS256 or ES256: only one, the one in the config.
  The algorithm never comes from the token: an "alg" other than the configured one (including none) is rejected before anything else.
  config jwt.*: secret, algo, private_key, public_key, passphrase, ttl, refresh_ttl (minutes), leeway (seconds),
  issuer, audience, blacklist_enabled, blacklist_store, lock_password. Add Clermont.Jwt to the uses of the app. }
unit Clermont.Jwt;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, mormot.core.base, mormot.crypt.factory,
  Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Console, Clermont.Http, Clermont.Cache, Clermont.Db.Driver, Clermont.Auth.Core;

type
  TJwtError = (jeNone, jeMalformed, jeAlgorithm, jeSignature, jeClaims, jeExpired, jeNotYet, jeRevoked, jeUser);

  { 401 }
  EJwt = class(EAuthentication)
  public
    Reason: TJwtError;
    constructor Create(AReason: TJwtError);
  end;

  TJwtPayload = class(TManaged)
  private
    FClaims: TJson;
    function GetInt(const Name: string): Int64;
  public
    { '' if there is none }
    function Get(const Name: string): string;
    function Id: string;
    function Subject: string;
    function ExpiresAt: Int64;
    function IssuedAt: Int64;
    property Claims: TJson read FClaims;
  end;

  TJwtAlgorithm = (jaHS256, jaRS256, jaES256);

  TJwt = class
  private
    FAlgo: TJwtAlgorithm;
    FSecret, FIssuer, FAudience, FStore, FHeader: string;
    FPrivate: ICryptPrivateKey;
    FPublic: ICryptPublicKey;
    FTtl, FRefreshTtl, FLeeway: Int64;
    FBlacklist, FLockPassword, FReady: Boolean;
    procedure Need;
    function Blacklist: TCacheRepository;
    function Signature(const Data: string): string;
    function CheckSignature(const Data, Sig: string): Boolean;
    function Revoke(P: TJwtPayload): Boolean;
    function Issue(User: TAuthenticatable; const Extra: TJson; OriginalIat: Int64): string;
    function UserOf(P: TJwtPayload; Provider: TUserProvider): TAuthenticatable;
  public
    { reads the config. At boot this happens on its own if jwt.secret or the keys exist }
    procedure Configure;
    { Jwt.FromUser(User, ['role', 'admin']). Reserved claims (sub, exp...) cannot be replaced }
    function FromUser(User: TAuthenticatable): string; overload;
    function FromUser(User: TAuthenticatable; const Claims: array of TJsonValue): string; overload;
    { checks the password in the guard and returns the token; '' if it does not match }
    function Attempt(const Credentials: array of TDbValue; const Guard: string = 'jwt'): string;
    { signs these claims as they are }
    function Encode(Claims: TJson): string;
    { checks everything except the user }
    function Verify(const Token: string; out Payload: TJwtPayload; AllowExpired: Boolean = False): TJwtError;
    { the same, raising EJwt if it is invalid }
    function Decode(const Token: string): TJwtPayload;
    { Exchanges it for a new token; the old one stops working and can only be exchanged once.
      Accepts an expired token, up to refresh_ttl after the login }
    function Refresh(const Token: string): string;
    { logout: the token stops working }
    procedure Invalidate(const Token: string);
    { {"access_token", "token_type", "expires_in"} }
    function TokenResponse(const Token: string): TJson;
    property Ttl: Int64 read FTtl write FTtl;
    property Ready: Boolean read FReady;
  end;

  TJwtGuard = class(TGuard)
  protected
    function Retrieve(Request: TRequest): TAuthenticatable; override;
  end;

  TJwtSecretCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

function Jwt: TJwt;

implementation

uses
  mormot.core.os, mormot.core.buffers, mormot.crypt.ecc256r1, mormot.crypt.ecc, mormot.crypt.rsa,
  Clermont.Config, Clermont.Encryption, Clermont.Support, Clermont.App;

const
  AlgoNames: array[TJwtAlgorithm] of string = ('HS256', 'RS256', 'ES256');
  Reserved: array[0..10] of string = ('iss', 'sub', 'aud', 'exp', 'nbf', 'iat', 'jti', 'prv', 'oat', 'pwh', 'typ');
  RevokedKey = 'jwt:revoked:';

var
  Instance: TJwt;

function Jwt: TJwt;
begin
  Result := Instance;
end;

constructor EJwt.Create(AReason: TJwtError);
begin
  inherited Create;
  Reason := AReason;
end;

function ToBase64Url(const S: string): string;
begin
  Result := BinToBase64uri(RawByteString(S));
end;

{ only the canonical form: no '=', no leftover bits }
function FromBase64Url(const S: string; out Bin: string): Boolean;
var
  R: RawByteString;
begin
  Bin := '';
  if S = '' then Exit(False);
  R := Base64uriToBin(RawUtf8(S));
  Result := (R <> '') and (BinToBase64uri(R) = S);
  if Result then Bin := R;
end;

function IsReserved(const Name: string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Reserved) do
    if Reserved[I] = Name then Exit(True);
  Result := False;
end;

{ ---------- TJwtPayload ---------- }

function TJwtPayload.Get(const Name: string): string;
var
  J: TJson;
begin
  J := FClaims.Find(Name);
  if (J = nil) or (J.Kind = jkNull) then Result := '' else Result := J.AsString;
end;

{ -1 if it is missing or not an integer }
function TJwtPayload.GetInt(const Name: string): Int64;
var
  J: TJson;
begin
  J := FClaims.Find(Name);
  if (J = nil) or (J.Kind <> jkNumber) or not J.TryInt(Result) then Result := -1;
end;

function TJwtPayload.Id: string;
begin
  Result := Get('jti');
end;

function TJwtPayload.Subject: string;
begin
  Result := Get('sub');
end;

function TJwtPayload.ExpiresAt: Int64;
begin
  Result := GetInt('exp');
end;

function TJwtPayload.IssuedAt: Int64;
begin
  Result := GetInt('iat');
end;

{ ---------- TJwt ---------- }

{ the PEM itself, or the path of a file }
function ReadKey(const S: string): string;
begin
  if (S = '') or (Pos('-----BEGIN', S) > 0) then Exit(StringReplace(S, '\n', #10, [rfReplaceAll]));
  Result := S;
  if Pos('file://', Result) = 1 then Delete(Result, 1, 7);
  if (Result <> '') and (Result[1] <> '/') then Result := BasePath(Result);
  if not FileExists(Result) then raise EAuth.Create('JWT key not found: ' + Result);
  Result := StringFromFile(Result);
end;

procedure TJwt.Configure;
const
  Kinds: array[jaRS256..jaES256] of TCryptKeyAlgo = (ckaRsa, ckaEcc256);
var
  S, Pub, Priv: string;
  E, N: RawByteString;
  A: TJwtAlgorithm;
  Found: Boolean;
begin
  FReady := False;
  FPrivate := nil;
  FPublic := nil;
  S := Config('jwt.algo', 'HS256');
  Found := False;
  for A := Low(A) to High(A) do
    if AlgoNames[A] = S then
    begin
      FAlgo := A;
      Found := True;
    end;
  if not Found then raise EAuth.Create('jwt.algo accepts HS256, RS256 or ES256; got ' + S);
  FHeader := ToBase64Url('{"typ":"JWT","alg":"' + AlgoNames[FAlgo] + '"}');
  FTtl := ConfigInt('jwt.ttl', 60);
  FRefreshTtl := ConfigInt('jwt.refresh_ttl', 20160);
  FLeeway := ConfigInt('jwt.leeway', 0);
  FIssuer := Config('jwt.issuer', Config('app.url'));
  FAudience := Config('jwt.audience');
  FStore := Config('jwt.blacklist_store');
  FBlacklist := ConfigBool('jwt.blacklist_enabled', True);
  FLockPassword := ConfigBool('jwt.lock_password', True);
  if FTtl <= 0 then raise EAuth.Create('jwt.ttl must be greater than zero');
  if FBlacklist and (Blacklist.Driver is TNullStore) then
    raise EAuth.Create('The null cache does not store JWT revocations: set jwt.blacklist_store');

  if FAlgo = jaHS256 then
  begin
    FSecret := Config('jwt.secret');
    if Pos('base64:', FSecret) = 1 then FSecret := Str.FromBase64(Copy(FSecret, 8, MaxInt));
    { RFC 7518: the HS256 key has at least 256 bits }
    if Length(FSecret) < 32 then raise EAuth.Create('jwt.secret is missing or shorter than 32 bytes: delete JWT_SECRET from .env and run clermont jwt:secret');
  end
  else
  begin
    Pub := ReadKey(Config('jwt.public_key'));
    Priv := ReadKey(Config('jwt.private_key'));
    if Pub = '' then raise EAuth.Create('jwt.public_key is missing');
    FPublic := CryptPublicKey[Kinds[FAlgo]].Create;
    if not FPublic.Load(Kinds[FAlgo], Pub) then raise EAuth.Create('jwt.public_key is not a valid key for ' + AlgoNames[FAlgo]);
    if (FAlgo = jaRS256) and FPublic.GetParams(E, N) and (Length(N) < 256) then
      raise EAuth.Create('jwt.public_key: use RSA with 2048 bits or more');
    { without the private key, this server only verifies tokens }
    if Priv <> '' then
    begin
      FPrivate := CryptPrivateKey[Kinds[FAlgo]].Create;
      if not FPrivate.Load(Kinds[FAlgo], FPublic, Priv, Config('jwt.passphrase')) then
        raise EAuth.Create('jwt.private_key is invalid, has another passphrase or belongs to another pair');
    end;
  end;
  FReady := True;
end;

function TJwt.Blacklist: TCacheRepository;
begin
  if FStore = '' then Result := Cache else Result := Cache.Store(FStore);
end;

procedure TJwt.Need;
begin
  if not FReady then raise EAuth.Create('JWT is not configured: set JWT_SECRET (clermont jwt:secret) or the keys');
end;

function TJwt.Signature(const Data: string): string;
var
  Der: RawByteString;
  Raw: TEccSignature;
begin
  if FAlgo = jaHS256 then Exit(HashHmacBytes(Data, FSecret));
  if FPrivate = nil then raise EAuth.Create('This server has no jwt.private_key: it only verifies tokens');
  if FAlgo = jaRS256 then Result := FPrivate.Sign(caaRS256, RawByteString(Data))
  else
  begin
    { JWT uses R and S in sequence, not the DER format }
    Result := '';
    Der := FPrivate.Sign(caaES256, RawByteString(Data));
    if (Der <> '') and DerToEcc(Pointer(Der), Length(Der), Raw) then SetString(Result, PChar(@Raw), SizeOf(Raw));
  end;
  if Result = '' then raise EAuth.Create('Failed to sign the JWT');
end;

function TJwt.CheckSignature(const Data, Sig: string): Boolean;
begin
  case FAlgo of
    jaHS256: Result := HashEquals(HashHmacBytes(Data, FSecret), Sig);
    jaRS256: Result := FPublic.Verify(caaRS256, RawByteString(Data), RawByteString(Sig));
  else
    Result := (Length(Sig) = SizeOf(TEccSignature)) and FPublic.Verify(caaES256, RawByteString(Data), RawByteString(Sig));
  end;
end;

function TJwt.Encode(Claims: TJson): string;
begin
  Need;
  Result := FHeader + '.' + ToBase64Url(ObjectToJson(Claims));
  Result := Result + '.' + ToBase64Url(Signature(Result));
end;

function TJwt.Verify(const Token: string; out Payload: TJwtPayload; AllowExpired: Boolean): TJwtError;
var
  A, B: Integer;
  Head, Body, Sig: string;
  J, H: TJson;
  Moment, Limit: Int64;
  Good: Boolean;
  P: TJwtPayload;
begin
  Need;
  Payload := nil;
  if Length(Token) > 8192 then Exit(jeMalformed);
  A := Pos('.', Token);
  B := 0;
  if A > 0 then B := Pos('.', Token, A + 1);
  if (B = 0) or (Pos('.', Token, B + 1) > 0) then Exit(jeMalformed);
  if not FromBase64Url(Copy(Token, B + 1, MaxInt), Sig) then
    if B = Length(Token) then Exit(jeAlgorithm) { without a signature }
    else Exit(jeMalformed);
  { the header of our tokens is always this one; one from another issuer has to be read }
  if Copy(Token, 1, A - 1) <> FHeader then
  begin
    if not FromBase64Url(Copy(Token, 1, A - 1), Head) then Exit(jeMalformed);
    try
      H := ParseJson(Head);
    except
      on EJson do Exit(jeMalformed);
    end;
    if H.Kind <> jkObject then Exit(jeMalformed);
    J := H.Find('alg');
    if (J = nil) or (J.Kind <> jkString) or (J.Text <> AlgoNames[FAlgo]) then Exit(jeAlgorithm);
    { critical extension we do not know (RFC 7515, 4.1.11) }
    if H.Find('crit') <> nil then Exit(jeAlgorithm);
  end;
  if not CheckSignature(Copy(Token, 1, B - 1), Sig) then Exit(jeSignature);

  if not FromBase64Url(Copy(Token, A + 1, B - A - 1), Body) then Exit(jeMalformed);
  try
    J := ParseJson(Body);
  except
    on EJson do Exit(jeMalformed);
  end;
  if J.Kind <> jkObject then Exit(jeMalformed);
  P := TJwtPayload.Create;
  P.FClaims := J;
  Moment := UnixTimeUtc;

  if (P.Subject = '') or (P.Id = '') or (Length(P.Id) > 128) or (P.ExpiresAt < 0) or (P.IssuedAt < 0) then Exit(jeClaims);
  if (FIssuer <> '') and (P.Get('iss') <> FIssuer) then Exit(jeClaims);
  if FAudience <> '' then
  begin
    J := P.FClaims.Find('aud');
    Good := False;
    if (J <> nil) and (J.Kind = jkString) then Good := J.Text = FAudience
    else if (J <> nil) and (J.Kind = jkArray) then
    begin
      J := J.First;
      while J <> nil do
      begin
        Good := Good or ((J.Kind = jkString) and (J.Text = FAudience));
        J := J.Next;
      end;
    end;
    if not Good then Exit(jeClaims);
  end;
  if P.IssuedAt > Moment + FLeeway then Exit(jeNotYet);
  if P.FClaims.Find('nbf') <> nil then
  begin
    Limit := P.GetInt('nbf');
    if Limit < 0 then Exit(jeClaims);
    if Limit > Moment + FLeeway then Exit(jeNotYet);
  end;
  if not AllowExpired and (P.ExpiresAt <= Moment - FLeeway) then Exit(jeExpired);
  if FBlacklist and Blacklist.Has(RevokedKey + P.Id) then Exit(jeRevoked);
  Payload := P;
  Result := jeNone;
end;

function TJwt.Decode(const Token: string): TJwtPayload;
var
  E: TJwtError;
begin
  E := Verify(Token, Result);
  if E <> jeNone then raise EJwt.Create(E);
end;

function KindOf(P: TUserProvider): string;
begin
  Result := Copy(Sha256Hex(P.MorphType), 1, 16);
end;

{ changes when the password changes: a new password invalidates the tokens already issued }
function PasswordMark(P: TUserProvider; User: TAuthenticatable): string;
begin
  Result := Copy(Sha256Hex('jwt' + P.GetAuthPassword(User)), 1, 16);
end;

function TJwt.UserOf(P: TJwtPayload; Provider: TUserProvider): TAuthenticatable;
begin
  Result := nil;
  if (Provider = nil) or not HashEquals(KindOf(Provider), P.Get('prv')) then Exit;
  Result := Provider.FindById(P.Subject);
  if (Result <> nil) and FLockPassword and not HashEquals(PasswordMark(Provider, Result), P.Get('pwh')) then Result := nil;
end;

function TJwt.Issue(User: TAuthenticatable; const Extra: TJson; OriginalIat: Int64): string;
var
  P: TUserProvider;
  C, J: TJson;
  Moment: Int64;
  Id: string;
begin
  Need;
  P := Auth.ProviderOf(User);
  Id := P.GetAuthIdentifier(User);
  if (Id = '') or (Id = '0') then raise EAuth.Create('JWT: save the user first');
  Moment := UnixTimeUtc;
  if OriginalIat = 0 then OriginalIat := Moment;
  C := Obj(['iss', FIssuer, 'sub', Id, 'iat', Moment, 'nbf', Moment, 'exp', Moment + FTtl * 60, 'jti', RandomHex(16),
    'prv', KindOf(P), 'oat', OriginalIat]);
  if FAudience <> '' then C.Put('aud', FAudience);
  if FLockPassword then C.Put('pwh', PasswordMark(P, User));
  if Extra <> nil then
  begin
    J := Extra.First;
    while J <> nil do
    begin
      if IsReserved(J.Key) then raise EAuth.Create('Reserved JWT claim: ' + J.Key);
      C.Attach(J.Key, J.Clone);
      J := J.Next;
    end;
  end;
  Result := Encode(C);
end;

function TJwt.FromUser(User: TAuthenticatable): string;
begin
  Result := Issue(User, nil, 0);
end;

function TJwt.FromUser(User: TAuthenticatable; const Claims: array of TJsonValue): string;
begin
  Result := Issue(User, Obj(Claims), 0);
end;

function TJwt.Attempt(const Credentials: array of TDbValue; const Guard: string): string;
var
  G: TGuard;
begin
  G := Auth.Guard(Guard);
  if G.Attempt(Credentials) then Result := FromUser(G.User()) else Result := '';
end;

{ False if it was already revoked; a single atomic cache operation }
function TJwt.Revoke(P: TJwtPayload): Boolean;
var
  Until_, Origin: Int64;
begin
  if not FBlacklist then Exit(True);
  { until nobody can use or refresh it anymore }
  Origin := P.GetInt('oat');
  Until_ := P.ExpiresAt;
  if Origin + FRefreshTtl * 60 > Until_ then Until_ := Origin + FRefreshTtl * 60;
  Until_ := Until_ + FLeeway - UnixTimeUtc + 1;
  if Until_ < 1 then Until_ := 1;
  Result := Blacklist.Add(RevokedKey + P.Id, 1, Until_);
end;

function TJwt.Refresh(const Token: string): string;
var
  P: TJwtPayload;
  E: TJwtError;
  Origin: Int64;
  U: TAuthenticatable;
  I: Integer;
  Extra: TJson;
  Provider: TUserProvider;
begin
  if not FBlacklist then raise EAuth.Create('Refreshing a JWT requires jwt.blacklist_enabled: without it the old token would still work');
  E := Verify(Token, P, True);
  if E <> jeNone then raise EJwt.Create(E);
  Origin := P.GetInt('oat');
  if (Origin < 0) or (Origin + FRefreshTtl * 60 <= UnixTimeUtc) then raise EJwt.Create(jeExpired);
  U := nil;
  for I := 0 to Auth.ProviderCount - 1 do
  begin
    Provider := Auth.ProviderAt(I);
    if U = nil then U := UserOf(P, Provider);
  end;
  if U = nil then raise EJwt.Create(jeUser);
  if not Revoke(P) then raise EJwt.Create(jeRevoked);
  Extra := P.FClaims.Excluding(Reserved);
  Result := Issue(U, Extra, Origin);
end;

procedure TJwt.Invalidate(const Token: string);
var
  P: TJwtPayload;
begin
  if not FBlacklist then raise EAuth.Create('Revoking a JWT requires jwt.blacklist_enabled');
  if Verify(Token, P, True) = jeNone then Revoke(P);
end;

function TJwt.TokenResponse(const Token: string): TJson;
begin
  Result := Obj(['access_token', Token, 'token_type', 'bearer', 'expires_in', FTtl * 60]);
end;

{ ---------- guard ---------- }

function TJwtGuard.Retrieve(Request: TRequest): TAuthenticatable;
var
  P: TJwtPayload;
  Token: string;
begin
  Result := nil;
  Token := Request.BearerToken;
  if Token = '' then Exit;
  if Instance.Verify(Token, P) <> jeNone then Exit;
  Result := Instance.UserOf(P, Provider);
  if Result <> nil then Remember(Result, P, 'jwt:' + P.Id);
end;

{ ---------- command ---------- }

function TJwtSecretCommand.Signature: string;
begin
  Result := 'jwt:secret {--show : Only show it, without saving} {--force : Replace the existing key; issued tokens stop working}';
end;

function TJwtSecretCommand.Description: string;
begin
  Result := 'Generate the JWT_SECRET key in .env';
end;

function TJwtSecretCommand.Handle: Integer;
var
  FileName, Text, Row, NewKey, Res: string;
  Done, HasOld: Boolean;
begin
  Result := 0;
  NewKey := Str.Random(64);
  if HasOption('show') then
  begin
    Line(NewKey);
    Exit;
  end;
  FileName := BasePath('.env');
  if not FileExists(FileName) then Fail('.env not found in ' + BasePath);
  Text := StringReplace(StringFromFile(FileName), #13#10, #10, [rfReplaceAll]);
  while (Text <> '') and (Text[Length(Text)] = #10) do SetLength(Text, Length(Text) - 1);
  HasOld := False;
  Done := False;
  Res := '';
  for Row in Text.Split([#10]) do
    if Pos('JWT_SECRET=', TrimLeft(Row)) = 1 then
    begin
      HasOld := HasOld or (Trim(Copy(TrimLeft(Row), 12, MaxInt)) <> '');
      if not Done then Res := Res + 'JWT_SECRET=' + NewKey + #10;
      Done := True;
    end
    else
      Res := Res + Row + #10;
  if not Done then Res := Res + 'JWT_SECRET=' + NewKey + #10;
  if HasOld and not HasOption('force') then
    if not Confirm('JWT_SECRET already exists. Replacing it invalidates every issued token. Continue?') then Exit(1);
  if not FileFromString(Res, FileName) then Fail('Could not write ' + FileName);
  Info('JWT_SECRET saved to .env.');
end;

{ ---------- boot ---------- }

type
  TJwtServiceProvider = class(TServiceProvider)
  public
    procedure Register; override;
  end;

procedure ConfigureJwt;
begin
  { with no key yet (before jwt:secret) the app must still start }
  if (Config('jwt.secret') <> '') or (Config('jwt.public_key') <> '') then Instance.Configure;
end;

procedure TJwtServiceProvider.Register;
begin
  Cli.Add(TJwtSecretCommand);
  App.Booted(@ConfigureJwt);
end;

initialization
  Instance := TJwt.Create;
  Auth.Extend('jwt', TJwtGuard);
  App.Provider(TJwtServiceProvider);

finalization
  FreeAndNil(Instance);

end.
