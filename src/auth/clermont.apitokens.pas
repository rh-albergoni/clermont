{ Personal API tokens, stored in the personal_access_tokens table.
  The token text (id|secret) only exists at creation; the database stores the sha256 of the secret.
  config tokens.*: expiration (minutes), token_prefix, track_last_used_at, last_used_at_interval (seconds) }
unit Clermont.ApiTokens;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Nullable, Clermont.Console, Clermont.Http, Clermont.Orm, Clermont.Auth.Core;

type
  { 403: the token exists, but was not created with the requested ability }
  EMissingAbility = class(EHttp);

  TPersonalAccessToken = class;
  TPersonalAccessToken = class(specialize TModel<TPersonalAccessToken>)
  private
    FId: Int64;
    FTokenableType, FTokenableId, FName, FToken: string;
    FAbilities: TJson;
    FLastUsedAt, FExpiresAt: TNullDateTime;
    FCreatedAt, FUpdatedAt: TDateTime;
  protected
    class procedure Configure(Model: TModelInfo); override;
  public
    { nil if the text does not belong to an existing token. Does not check expiry }
    class function FindToken(const PlainText: string): TPersonalAccessToken;
    function Can(const Ability: string): Boolean;
    function Cant(const Ability: string): Boolean;
    { by the token's own date or by the general tokens.expiration rule }
    function IsExpired: Boolean;
    { token owner; nil if deleted }
    function Tokenable: TAuthenticatable;
    property LastUsedAt: TNullDateTime read FLastUsedAt write FLastUsedAt;
    property ExpiresAt: TNullDateTime read FExpiresAt write FExpiresAt;
  published
    property Id: Int64 read FId write FId;
    property TokenableType: string read FTokenableType write FTokenableType;
    property TokenableId: string read FTokenableId write FTokenableId;
    property Name: string read FName write FName;
    property Token: string read FToken write FToken;
    property Abilities: TJson read FAbilities write FAbilities;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
  end;
  TTokenQuery = specialize TQuery<TPersonalAccessToken>;

  { Result of CreateToken. PlainTextToken cannot be recovered later }
  TNewAccessToken = class(TManaged)
  private
    FAccessToken: TPersonalAccessToken;
    FPlainText: string;
  published
    property AccessToken: TPersonalAccessToken read FAccessToken;
    property PlainTextToken: string read FPlainText;
  end;

  TApiTokensGuard = class(TGuard)
  protected
    function Retrieve(Request: TRequest): TAuthenticatable; override;
  end;

  { Valid = result of the default checks; return the final one }
  TTokenCheckFunc = function(Token: TPersonalAccessToken; Valid: Boolean): Boolean;
  TTokenFromRequest = function(Request: TRequest): string;

  TApiTokens = class
  private
    FExpiration, FInterval: Int64;
    FPrefix: string;
    FTrack: Boolean;
    FCheck: TTokenCheckFunc;
    FFrom: TTokenFromRequest;
  public
    { reads the config. Called at boot }
    procedure Configure;
    { ExpiresAt in the application time zone; 0 = no date of its own }
    function CreateToken(User: TAuthenticatable; const Name: string; const Abilities: array of string;
      ExpiresAt: TDateTime = 0): TNewAccessToken;
    { query of the user's tokens: Tokens(U).Get, Tokens(U).Where('name', 'mobile').Delete, Tokens(U).Delete }
    function Tokens(User: TAuthenticatable): TTokenQuery;
    { new secret: prefix + 40 letters and numbers + crc32b }
    function GenerateTokenString: string;
    { Tests: the next requests belong to this user, with a fake token. ['*'] = all }
    function ActingAs(User: TAuthenticatable; const Abilities: array of string; const Guard: string = 'tokens'): TAuthenticatable;
    { deletes those that expired more than Hours hours ago; returns how many }
    function PruneExpired(Hours: Integer = 24): Int64;
    { extra rule in authentication }
    procedure AuthenticateAccessTokensUsing(Func: TTokenCheckFunc);
    { where the token comes from, instead of Authorization: Bearer }
    procedure GetAccessTokenFromRequestUsing(Func: TTokenFromRequest);
    { minutes; 0 = never expires }
    property Expiration: Int64 read FExpiration write FExpiration;
    { last_used_at is saved at most once every this many seconds; 0 = on every request }
    property LastUsedInterval: Int64 read FInterval write FInterval;
    property TokenPrefix: string read FPrefix write FPrefix;
  end;

  { 'abilities:orders:read,orders:create': all of them are required }
  TCheckAbilities = class(TBeforeMiddleware)
  public
    class function Before(Request: TRequest; const Params: TStringArray): TResponse; override;
  end;
  { 'ability:a,b': any one is enough }
  TCheckForAnyAbility = class(TBeforeMiddleware)
  public
    class function Before(Request: TRequest; const Params: TStringArray): TResponse; override;
  end;

  TPruneExpiredCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

function ApiTokens: TApiTokens;
{ token used by this user in the current request; nil if they logged in some other way }
function CurrentAccessTokenOf(User: TAuthenticatable): TPersonalAccessToken;

implementation

uses
  Clermont.Lang, crc, Clermont.Config, Clermont.Db.Driver, Clermont.Encryption, Clermont.Support;

var
  Instance: TApiTokens;

function ApiTokens: TApiTokens;
begin
  Result := Instance;
end;

function CurrentAccessTokenOf(User: TAuthenticatable): TPersonalAccessToken;
var
  T: TObject;
begin
  T := Auth.CredentialOf(User);
  if T is TPersonalAccessToken then Result := TPersonalAccessToken(T) else Result := nil;
end;

{ ---------- TPersonalAccessToken ---------- }

class procedure TPersonalAccessToken.Configure(Model: TModelInfo);
begin
  Model.Table('personal_access_tokens');
  Model.Fillable(['name', 'token', 'abilities', 'expires_at']);
  Model.Hidden(['token']);
  Model.specialize Nullable<TDateTime>('LastUsedAt', TPersonalAccessToken(nil).FLastUsedAt);
  Model.specialize Nullable<TDateTime>('ExpiresAt', TPersonalAccessToken(nil).FExpiresAt);
end;

class function TPersonalAccessToken.FindToken(const PlainText: string): TPersonalAccessToken;
var
  P, I: Integer;
  Hashed: string;
begin
  Result := nil;
  if (PlainText = '') or (Length(PlainText) > 512) then Exit;
  P := Pos('|', PlainText);
  if P = 0 then
  begin
    { old format, without the id }
    Hashed := Sha256Hex(PlainText);
    Result := Where('token', Hashed).First;
  end
  else
  begin
    if (P = 1) or (P > 20) or (P = Length(PlainText)) then Exit;
    for I := 1 to P - 1 do
      if not (PlainText[I] in ['0'..'9']) then Exit;
    Hashed := Sha256Hex(Copy(PlainText, P + 1, MaxInt));
    Result := Find(Copy(PlainText, 1, P - 1));
  end;
  if (Result <> nil) and not HashEquals(Result.FToken, Hashed) then Result := nil;
end;

function TPersonalAccessToken.Can(const Ability: string): Boolean;
var
  J: TJson;
begin
  Result := False;
  if FAbilities = nil then Exit;
  if FAbilities.Kind <> jkArray then Exit;
  J := FAbilities.First;
  while J <> nil do
  begin
    if (J.Kind = jkString) and ((J.Text = '*') or (J.Text = Ability)) then Exit(True);
    J := J.Next;
  end;
end;

function TPersonalAccessToken.Cant(const Ability: string): Boolean;
begin
  Result := not Can(Ability);
end;

function TPersonalAccessToken.IsExpired: Boolean;
var
  Moment: TDateTime;
begin
  Moment := AppNow();
  if FExpiresAt.HasValue and (FExpiresAt.Value <= Moment) then Exit(True);
  Result := (Instance.FExpiration > 0) and (FCreatedAt <= Moment - Instance.FExpiration / 1440);
end;

function TPersonalAccessToken.Tokenable: TAuthenticatable;
var
  P: TUserProvider;
begin
  P := Auth.ProviderByMorph(FTokenableType);
  if P = nil then Result := nil else Result := P.FindById(FTokenableId);
end;

{ ---------- TApiTokensGuard ---------- }

function TApiTokensGuard.Retrieve(Request: TRequest): TAuthenticatable;
var
  Plain: string;
  T: TPersonalAccessToken;
  P: TUserProvider;
  Valid: Boolean;
  Q: TTokenQuery;
  Moment: TDateTime;
begin
  Result := nil;
  if Instance.FFrom <> nil then Plain := Instance.FFrom(Request) else Plain := Request.BearerToken;
  if Plain = '' then Exit;
  T := TPersonalAccessToken.FindToken(Plain);
  if T = nil then Exit;
  P := Auth.ProviderByMorph(T.FTokenableType);
  Valid := (P <> nil) and not T.IsExpired and (not Restricted or (P = Provider));
  if Instance.FCheck <> nil then Valid := Instance.FCheck(T, Valid);
  if not Valid or (P = nil) then Exit;
  Result := P.FindById(T.FTokenableId);
  if Result = nil then Exit;
  Remember(Result, T, 'token:' + IntToStr(T.FId));

  if not Instance.FTrack then Exit;
  Moment := AppNow();
  if T.FLastUsedAt.HasValue and (Instance.FInterval > 0) and
    (T.FLastUsedAt.Value > Moment - Instance.FInterval / 86400) then Exit;
  Q := TPersonalAccessToken.Query;
  Q.DoWhereKey(T.FId);
  { several requests at once: only the first one saves }
  if Instance.FInterval > 0 then
    if T.FLastUsedAt.HasValue then Q.Where('last_used_at', T.FLastUsedAt.Value) else Q.WhereNull('last_used_at');
  Q.Update(['last_used_at', Moment]);
end;

{ ---------- TApiTokens ---------- }

procedure TApiTokens.Configure;
begin
  FExpiration := ConfigInt('tokens.expiration', 0);
  FPrefix := Config('tokens.token_prefix');
  FTrack := ConfigBool('tokens.track_last_used_at', True);
  FInterval := ConfigInt('tokens.last_used_at_interval', 60);
end;

function TApiTokens.GenerateTokenString: string;
var
  Entropy: string;
begin
  Entropy := Str.Random(40);
  Result := FPrefix + Entropy + LowerCase(HexStr(crc32(0, PByte(Entropy), Length(Entropy)), 8));
end;

function AbilityList(const Abilities: array of string): TJson;
var
  I: Integer;
begin
  Result := TJson.New(jkArray);
  for I := 0 to High(Abilities) do Result.Add('', TJson.New(jkString, Abilities[I]));
end;

function TApiTokens.CreateToken(User: TAuthenticatable; const Name: string; const Abilities: array of string;
  ExpiresAt: TDateTime): TNewAccessToken;
var
  T: TPersonalAccessToken;
  P: TUserProvider;
  Secret, Id: string;
begin
  P := Auth.ProviderOf(User);
  Id := P.GetAuthIdentifier(User);
  if (Id = '') or (Id = '0') then raise EAuth.Create('CreateToken: save the user first');
  Secret := GenerateTokenString;
  T := TPersonalAccessToken.Create;
  T.FTokenableType := P.MorphType;
  T.FTokenableId := Id;
  T.FName := Name;
  T.FToken := Sha256Hex(Secret);
  T.FAbilities := AbilityList(Abilities);
  if ExpiresAt <> 0 then T.FExpiresAt := ExpiresAt;
  if not T.Save then raise EAuth.Create('CreateToken: the save was canceled');
  Result := TNewAccessToken.Create;
  Result.FAccessToken := T;
  Result.FPlainText := IntToStr(T.FId) + '|' + Secret;
end;

function TApiTokens.Tokens(User: TAuthenticatable): TTokenQuery;
var
  P: TUserProvider;
  Id: string;
begin
  P := Auth.ProviderOf(User);
  Id := P.GetAuthIdentifier(User);
  if Id = '' then raise EAuth.Create('Tokens: user has no key');
  Result := TPersonalAccessToken.Where('tokenable_type', P.MorphType).Where('tokenable_id', Id);
end;

function TApiTokens.ActingAs(User: TAuthenticatable; const Abilities: array of string; const Guard: string): TAuthenticatable;
var
  T: TPersonalAccessToken;
  G: TGuard;
begin
  T := TPersonalAccessToken.Create;
  T.FAbilities := AbilityList(Abilities);
  G := Auth.Guard(Guard);
  G.SetUser(User);
  Auth.ShouldUse(G);
  Result := G.User();
  { otherwise the route that returns the user itself would respond with 201 }
  if Result is TModelBase then TModelBase(Result).WasRecentlyCreated := False;
  Auth.SetCredential(Result, T, 'acting');
end;

function TApiTokens.PruneExpired(Hours: Integer): Int64;
var
  Limit: TDateTime;
begin
  if Hours < 0 then raise EAuth.Create('Invalid number of hours');
  Limit := AppNow() - Hours / 24;
  Result := TPersonalAccessToken.Where('expires_at', '<', Limit).Delete;
  if FExpiration > 0 then
    Result := Result + TPersonalAccessToken.Where('created_at', '<', Limit - FExpiration / 1440).Delete;
end;

procedure TApiTokens.AuthenticateAccessTokensUsing(Func: TTokenCheckFunc);
begin
  FCheck := Func;
end;

procedure TApiTokens.GetAccessTokenFromRequestUsing(Func: TTokenFromRequest);
begin
  FFrom := Func;
end;

{ ---------- middleware and command ---------- }

function RequireToken(Request: TRequest): TPersonalAccessToken;
var
  U: TAuthenticatable;
begin
  Result := nil;
  U := Request.User();
  if U <> nil then Result := CurrentAccessTokenOf(U);
  if Result = nil then raise EAuthentication.Create;
end;

procedure MissingAbility;
begin
  raise EMissingAbility.Create(403, Trans('auth.ability'));
end;

class function TCheckAbilities.Before(Request: TRequest; const Params: TStringArray): TResponse;
var
  T: TPersonalAccessToken;
  S: string;
begin
  T := RequireToken(Request);
  for S in Params do
    if T.Cant(Trim(S)) then MissingAbility;
  Result := nil;
end;

class function TCheckForAnyAbility.Before(Request: TRequest; const Params: TStringArray): TResponse;
var
  T: TPersonalAccessToken;
  S: string;
begin
  T := RequireToken(Request);
  for S in Params do
    if T.Can(Trim(S)) then Exit(nil);
  MissingAbility;
  Result := nil;
end;

function TPruneExpiredCommand.Signature: string;
begin
  Result := 'tokens:prune-expired {--hours=24 : Hours an expired token is still kept}';
end;

function TPruneExpiredCommand.Description: string;
begin
  Result := 'Delete tokens that expired more than the given number of hours ago';
end;

function TPruneExpiredCommand.Handle: Integer;
var
  Hours: Int64;
begin
  Hours := OptionInt('hours', 24);
  if (Hours < 0) or (Hours > 1000000) then Fail('Invalid --hours');
  if ApiTokens.Expiration <= 0 then Warn('tokens.expiration is not set: only tokens with their own date count.');
  Info(IntToStr(ApiTokens.PruneExpired(Hours)) + ' token(s) deleted.');
  Result := 0;
end;

initialization
  Instance := TApiTokens.Create;
  Instance.FTrack := True;
  Instance.FInterval := 60;
  Auth.Extend('tokens', TApiTokensGuard);

finalization
  FreeAndNil(Instance);

end.
