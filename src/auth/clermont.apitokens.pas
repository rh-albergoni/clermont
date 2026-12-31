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
    { query of the user's tokens: Tokens(User).Get, Tokens(User).Where('name', 'mobile').Delete, Tokens(User).Delete }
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
  Instance: TObject;
begin
  Instance := Auth.CredentialOf(User);
  if Instance is TPersonalAccessToken then Result := TPersonalAccessToken(Instance) else Result := nil;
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
  Position, I: Integer;
  Hashed: string;
begin
  Result := nil;
  if (PlainText = '') or (Length(PlainText) > 512) then Exit;
  Position := Pos('|', PlainText);
  if Position = 0 then
  begin
    { old format, without the id }
    Hashed := Sha256Hex(PlainText);
    Result := Where('token', Hashed).First;
  end
  else
  begin
    if (Position = 1) or (Position > 20) or (Position = Length(PlainText)) then Exit;
    for I := 1 to Position - 1 do
      if not (PlainText[I] in ['0'..'9']) then Exit;
    Hashed := Sha256Hex(Copy(PlainText, Position + 1, MaxInt));
    Result := Find(Copy(PlainText, 1, Position - 1));
  end;
  if (Result <> nil) and not HashEquals(Result.FToken, Hashed) then Result := nil;
end;

function TPersonalAccessToken.Can(const Ability: string): Boolean;
var
  Json: TJson;
begin
  Result := False;
  if FAbilities = nil then Exit;
  if FAbilities.Kind <> jkArray then Exit;
  Json := FAbilities.First;
  while Json <> nil do
  begin
    if (Json.Kind = jkString) and ((Json.Text = '*') or (Json.Text = Ability)) then Exit(True);
    Json := Json.Next;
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
  Provider: TUserProvider;
begin
  Provider := Auth.ProviderByMorph(FTokenableType);
  if Provider = nil then Result := nil else Result := Provider.FindById(FTokenableId);
end;

{ ---------- TApiTokensGuard ---------- }

function TApiTokensGuard.Retrieve(Request: TRequest): TAuthenticatable;
var
  Plain: string;
  Token: TPersonalAccessToken;
  Source: TUserProvider;
  Valid: Boolean;
  TokenQuery: TTokenQuery;
  Moment: TDateTime;
begin
  Result := nil;
  if Instance.FFrom <> nil then Plain := Instance.FFrom(Request) else Plain := Request.BearerToken;
  if Plain = '' then Exit;
  Token := TPersonalAccessToken.FindToken(Plain);
  if Token = nil then Exit;
  Source := Auth.ProviderByMorph(Token.FTokenableType);
  Valid := (Source <> nil) and not Token.IsExpired and (not Restricted or (Source = Provider));
  if Instance.FCheck <> nil then Valid := Instance.FCheck(Token, Valid);
  if not Valid or (Source = nil) then Exit;
  Result := Source.FindById(Token.FTokenableId);
  if Result = nil then Exit;
  Remember(Result, Token, 'token:' + IntToStr(Token.FId));

  if not Instance.FTrack then Exit;
  Moment := AppNow();
  if Token.FLastUsedAt.HasValue and (Instance.FInterval > 0) and
    (Token.FLastUsedAt.Value > Moment - Instance.FInterval / 86400) then Exit;
  TokenQuery := TPersonalAccessToken.Query;
  TokenQuery.DoWhereKey(Token.FId);
  { several requests at once: only the first one saves }
  if Instance.FInterval > 0 then
    if Token.FLastUsedAt.HasValue then TokenQuery.Where('last_used_at', Token.FLastUsedAt.Value) else TokenQuery.WhereNull('last_used_at');
  TokenQuery.Update(['last_used_at', Moment]);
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
  Token: TPersonalAccessToken;
  Provider: TUserProvider;
  Secret, Id: string;
begin
  Provider := Auth.ProviderOf(User);
  Id := Provider.GetAuthIdentifier(User);
  if (Id = '') or (Id = '0') then raise EAuth.Create('CreateToken: save the user first');
  Secret := GenerateTokenString;
  Token := TPersonalAccessToken.Create;
  Token.FTokenableType := Provider.MorphType;
  Token.FTokenableId := Id;
  Token.FName := Name;
  Token.FToken := Sha256Hex(Secret);
  Token.FAbilities := AbilityList(Abilities);
  if ExpiresAt <> 0 then Token.FExpiresAt := ExpiresAt;
  if not Token.Save then raise EAuth.Create('CreateToken: the save was canceled');
  Result := TNewAccessToken.Create;
  Result.FAccessToken := Token;
  Result.FPlainText := IntToStr(Token.FId) + '|' + Secret;
end;

function TApiTokens.Tokens(User: TAuthenticatable): TTokenQuery;
var
  Provider: TUserProvider;
  Id: string;
begin
  Provider := Auth.ProviderOf(User);
  Id := Provider.GetAuthIdentifier(User);
  if Id = '' then raise EAuth.Create('Tokens: user has no key');
  Result := TPersonalAccessToken.Where('tokenable_type', Provider.MorphType).Where('tokenable_id', Id);
end;

function TApiTokens.ActingAs(User: TAuthenticatable; const Abilities: array of string; const Guard: string): TAuthenticatable;
var
  Token: TPersonalAccessToken;
  Checker: TGuard;
begin
  Token := TPersonalAccessToken.Create;
  Token.FAbilities := AbilityList(Abilities);
  Checker := Auth.Guard(Guard);
  Checker.SetUser(User);
  Auth.ShouldUse(Checker);
  Result := Checker.User();
  { otherwise the route that returns the user itself would respond with 201 }
  if Result is TModelBase then TModelBase(Result).WasRecentlyCreated := False;
  Auth.SetCredential(Result, Token, 'acting');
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
  User: TAuthenticatable;
begin
  Result := nil;
  User := Request.User();
  if User <> nil then Result := CurrentAccessTokenOf(User);
  if Result = nil then raise EAuthentication.Create;
end;

procedure MissingAbility;
begin
  raise EMissingAbility.Create(403, Trans('auth.ability'));
end;

class function TCheckAbilities.Before(Request: TRequest; const Params: TStringArray): TResponse;
var
  Token: TPersonalAccessToken;
  Date: string;
begin
  Token := RequireToken(Request);
  for Date in Params do
    if Token.Cant(Trim(Date)) then MissingAbility;
  Result := nil;
end;

class function TCheckForAnyAbility.Before(Request: TRequest; const Params: TStringArray): TResponse;
var
  Token: TPersonalAccessToken;
  Date: string;
begin
  Token := RequireToken(Request);
  for Date in Params do
    if Token.Can(Trim(Date)) then Exit(nil);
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
