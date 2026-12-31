{ Authentication: just add Clermont.Auth to uses. Brings Auth, the user methods (Can, CreateToken, TokenCan...),
  API tokens, and the auth, guest, auth.basic, can, abilities, ability and password.confirm middleware. }
unit Clermont.Auth;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Contracts, Clermont.Http, Clermont.Auth.Core, Clermont.Auth.Orm, Clermont.Gate, Clermont.ApiTokens;

type
  TAuthManager = Clermont.Auth.Core.TAuthManager;
  TGuard = Clermont.Auth.Core.TGuard;
  TUserProvider = Clermont.Auth.Core.TUserProvider;
  TGenericUser = Clermont.Auth.Core.TGenericUser;
  TCredentials = Clermont.Auth.Core.TCredentials;
  EAuth = Clermont.Auth.Core.EAuth;
  EAuthentication = Clermont.Auth.Core.EAuthentication;
  TAuthenticatable = Clermont.Contracts.TAuthenticatable;
  TPersonalAccessToken = Clermont.ApiTokens.TPersonalAccessToken;
  TNewAccessToken = Clermont.ApiTokens.TNewAccessToken;

  { methods added to the user: User.Can('update', Order), User.CreateToken('mobile', ['orders:read']) }
  TUserMethods = class helper for TBindable
    { ---- authorization (Gate) ---- }
    function Can(const Ability: string): Boolean; overload;
    function Can(const Ability: string; Model: TObject): Boolean; overload;
    function Can(const Ability: string; Model: TClass): Boolean; overload;
    function Can(const Ability: string; const Args: array of TGateArg): Boolean; overload;
    function Cannot(const Ability: string): Boolean; overload;
    function Cannot(const Ability: string; Model: TObject): Boolean; overload;
    function Cannot(const Ability: string; Model: TClass): Boolean; overload;
    function Cannot(const Ability: string; const Args: array of TGateArg): Boolean; overload;
    { at least one }
    function CanAny(const Abilities: array of string; const Args: array of TGateArg): Boolean;
    { ---- API tokens ---- }
    { with all abilities }
    function CreateToken(const TokenName: string): TNewAccessToken; overload;
    function CreateToken(const TokenName: string; const Abilities: array of string; ExpiresAt: TDateTime = 0): TNewAccessToken; overload;
    { User.Tokens.Get; User.Tokens.Delete revokes all; User.Tokens.Where('id', 5).Delete, just one }
    function Tokens: TTokenQuery;
    { token of this request; nil if the user logged in some other way }
    function CurrentAccessToken: TPersonalAccessToken;
    function TokenCan(const Ability: string): Boolean;
    function TokenCant(const Ability: string): Boolean;
  end;

  { Password confirmation without a session: applies to the token used, for auth.password_timeout seconds }
  TAuthConfirmation = class helper for TAuthManager
    { False = wrong password. 429 after 5 attempts per minute }
    function ConfirmPassword(const Password: string): Boolean;
    { Seconds = 0: the time set in the config }
    function PasswordConfirmed(Seconds: Int64 = 0): Boolean;
  end;

  { Login with an attempt limit, ready to use:
      function TLoginController.Store(Request: TLoginRequest): TObject;
      begin
        User := Request.Authenticate; ... }
  TLoginRequest = class(TFormRequest)
  protected
    function Rules: TStringArray; override;
    { field that identifies the account }
    function Username: string; virtual;
    { '' = the default guard }
    function GuardName: string; virtual;
    function MaxAttempts: Integer; virtual;
    function DecaySeconds: Integer; virtual;
  public
    { 422 if the credentials do not match or if there were too many attempts for this account from this IP }
    function Authenticate: TAuthenticatable;
  end;

  { 'auth', 'auth:api', 'auth:tokens,jwt': the first guard that recognizes the user becomes the current one }
  TAuthenticate = class(TBeforeMiddleware)
  public
    class function Enabled(const Params: TStringArray): Boolean; override;
    class function Before(Request: TRequest; const Params: TStringArray): TResponse; override;
  end;
  { 'guest': 403 if already authenticated }
  TRedirectIfAuthenticated = class(TBeforeMiddleware)
  public
    class function Enabled(const Params: TStringArray): Boolean; override;
    class function Before(Request: TRequest; const Params: TStringArray): TResponse; override;
  end;
  { 'auth.basic' or 'auth.basic:guard,field' }
  TAuthenticateWithBasicAuth = class(TBeforeMiddleware)
  public
    class function Before(Request: TRequest; const Params: TStringArray): TResponse; override;
  end;
  { 'password.confirm' or 'password.confirm:seconds': 423 if the password was not confirmed recently }
  TRequirePassword = class(TBeforeMiddleware)
  public
    class function Before(Request: TRequest; const Params: TStringArray): TResponse; override;
  end;

function Auth: TAuthManager;
{ config/auth.pas: AuthModel('users', TUser) }
procedure AuthModel(const Provider: string; Model: TBindableClass);

implementation

uses
  Clermont.Lang, Clermont.Json, mormot.core.os, Clermont.Config, Clermont.Console, Clermont.Cache, Clermont.RateLimiter, Clermont.Orm, Clermont.Routing, Clermont.Middleware, Clermont.Validation, Clermont.Support, Clermont.App;

function Auth: TAuthManager;
begin
  Result := Clermont.Auth.Core.Auth;
end;

procedure AuthModel(const Provider: string; Model: TBindableClass);
begin
  if not Model.InheritsFrom(TModelBase) then raise EAuth.Create('AuthModel expects a model: ' + Model.ClassName);
  Clermont.Auth.Orm.AuthModel(Provider, TModelClass(Model));
end;

{ ---------- TUserMethods ---------- }

function TUserMethods.Can(const Ability: string): Boolean;
begin
  Result := Gate.Evaluate(Self, Ability, nil).Allowed;
end;

function TUserMethods.Can(const Ability: string; Model: TObject): Boolean;
begin
  Result := Can(Ability, [Model]);
end;

function TUserMethods.Can(const Ability: string; Model: TClass): Boolean;
begin
  Result := Can(Ability, [Model]);
end;

function TUserMethods.Can(const Ability: string; const Args: array of TGateArg): Boolean;
var
  List: TGateArgs;
  I: Integer;
begin
  List := nil;
  SetLength(List, Length(Args));
  for I := 0 to High(Args) do List[I] := Args[I];
  Result := Gate.Evaluate(Self, Ability, List).Allowed;
end;

function TUserMethods.Cannot(const Ability: string): Boolean;
begin
  Result := not Can(Ability);
end;

function TUserMethods.Cannot(const Ability: string; Model: TObject): Boolean;
begin
  Result := not Can(Ability, Model);
end;

function TUserMethods.Cannot(const Ability: string; Model: TClass): Boolean;
begin
  Result := not Can(Ability, Model);
end;

function TUserMethods.Cannot(const Ability: string; const Args: array of TGateArg): Boolean;
begin
  Result := not Can(Ability, Args);
end;

function TUserMethods.CanAny(const Abilities: array of string; const Args: array of TGateArg): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Abilities) do
    if Can(Abilities[I], Args) then Exit(True);
  Result := False;
end;

function TUserMethods.CreateToken(const TokenName: string): TNewAccessToken;
begin
  Result := ApiTokens.CreateToken(Self, TokenName, ['*']);
end;

function TUserMethods.CreateToken(const TokenName: string; const Abilities: array of string; ExpiresAt: TDateTime): TNewAccessToken;
begin
  Result := ApiTokens.CreateToken(Self, TokenName, Abilities, ExpiresAt);
end;

function TUserMethods.Tokens: TTokenQuery;
begin
  Result := ApiTokens.Tokens(Self);
end;

function TUserMethods.CurrentAccessToken: TPersonalAccessToken;
begin
  Result := CurrentAccessTokenOf(Self);
end;

function TUserMethods.TokenCan(const Ability: string): Boolean;
var
  Token: TPersonalAccessToken;
begin
  Token := CurrentAccessTokenOf(Self);
  Result := (Token <> nil) and Token.Can(Ability);
end;

function TUserMethods.TokenCant(const Ability: string): Boolean;
begin
  Result := not TokenCan(Ability);
end;

{ ---------- password confirmation ---------- }

function ConfirmationKey: string;
var
  Guard: TGuard;
  Key: string;
begin
  Guard := Auth.Guard;
  if Guard.Guest then raise EAuthentication.Create;
  Key := Guard.CredentialKey;
  if Key = '' then
    raise EAuth.Create('Password confirmation needs a guard with tokens (tokens or jwt); the current one is ' + Guard.Name);
  Result := 'auth:confirmed:' + Guard.Name + ':' + Key;
end;

procedure TooMany(const Key: string);
var
  E: EHttp;
begin
  E := EHttp.Create(429, StatusMessage(429));
  E.Headers := 'Retry-After: ' + IntToStr(RateLimiter.AvailableIn(Key));
  raise E;
end;

function TAuthConfirmation.ConfirmPassword(const Password: string): Boolean;
var
  Key, Attempts: string;
  User: TAuthenticatable;
  Provider: TUserProvider;
begin
  Key := ConfirmationKey;
  User := Self.User();
  Provider := Self.ProviderOf(User);
  Attempts := 'confirm-password:' + Provider.Name + ':' + Provider.GetAuthIdentifier(User);
  if not RateLimiter.Attempt(Attempts, 5, 60) then TooMany(Attempts);
  Result := Provider.ValidateCredentials(User, Password);
  if not Result then Exit;
  RateLimiter.Clear(Attempts);
  Cache.Put(Key, UnixTimeUtc, ConfigInt('auth.password_timeout', 10800));
end;

function TAuthConfirmation.PasswordConfirmed(Seconds: Int64): Boolean;
var
  Value: TCacheValue;
begin
  Result := Cache.TryGet(ConfirmationKey, Value);
  if Result and (Seconds > 0) then Result := UnixTimeUtc - Value.AsInt < Seconds;
end;

{ ---------- TLoginRequest ---------- }

function TLoginRequest.Username: string;
begin
  Result := 'email';
end;

function TLoginRequest.GuardName: string;
begin
  Result := '';
end;

function TLoginRequest.MaxAttempts: Integer;
begin
  Result := 5;
end;

function TLoginRequest.DecaySeconds: Integer;
begin
  Result := 60;
end;

function TLoginRequest.Rules: TStringArray;
begin
  Result := [Username, 'required|string|max:255', 'password', 'required|string|max:1024',
    { token name, for the controller }
    'device_name', 'nullable|string|max:255'];
end;

{ lowercase and without accents; anything with no ASCII equivalent stays as is }
function AccountText(const Text: string): string;
var
  Index, Count: Integer;
  One, Plain: string;
begin
  Result := '';
  Index := 1;
  while Index <= Length(Text) do
  begin
    Count := 1;
    while (Index + Count <= Length(Text)) and (Ord(Text[Index + Count]) and $C0 = $80) do Inc(Count);
    One := Copy(Text, Index, Count);
    Plain := Clermont.Support.Str.Ascii(One);
    if Plain = '' then Plain := One;
    Result := Result + Plain;
    Inc(Index, Count);
  end;
  Result := Clermont.Support.Str.Lower(Result);
end;

function TLoginRequest.Authenticate: TAuthenticatable;
var
  Guard: TGuard;
  Account, Key, Secret: string;
  Person: TAuthenticatable;
  Lookup: TCredentials;
begin
  Guard := Auth.Guard(GuardName);
  if Guard.Provider = nil then raise EAuth.Create('Login without auth.providers.users in the config');
  { To the database, "JOSE" and "jose" with an accent are the same account, and each variation would get new attempts:
    they count together. Others that only the database treats as equal (full-width letters, invisible characters) are not
    covered. The count never depends on whether the account exists: if it did, the lockout would reveal which ones do }
  Account := AccountText(Str(Username));
  Secret := Str('password');
  Lookup := nil;
  SetLength(Lookup, 1);
  Lookup[0].Name := Username;
  Lookup[0].Value := Str(Username);
  Person := Guard.Provider.RetrieveByCredentials(Lookup);
  if Person <> nil then
    if not Guard.Provider.HasAttribute(Person, Username) then Account := 'id:' + Guard.Provider.GetAuthIdentifier(Person)
    { without the password, Attempt refuses while taking the same time }
    else if AccountText(Guard.Provider.GetAttribute(Person, Username).AsText) <> Account then Secret := '';
  Key := 'login:' + Guard.Provider.Name + ':' + Account + '|' + Ip;
  { counts before checking: simultaneous attempts do not exceed the limit }
  if not RateLimiter.Attempt(Key, MaxAttempts, DecaySeconds) then
  begin
    Auth.Fire(aeLockout, Person, Guard.Name);
    raise EValidation.WithMessages([Username, StringReplace(
      Trans('auth.throttle'),
      ':seconds', IntToStr(RateLimiter.AvailableIn(Key)), [])]);
  end;
  if not Guard.Attempt([Username, Str(Username), 'password', Secret]) then
    raise EValidation.WithMessages([Username, Trans('auth.failed')]);
  RateLimiter.Clear(Key);
  Result := Guard.User();
end;

{ ---------- middleware ---------- }

{ a typo in the guard name shows up at boot, not on the first request }
procedure CheckGuards(const Params: TStringArray);
var
  Param: string;
begin
  for Param in Params do Auth.Guard(Param);
end;

class function TAuthenticate.Enabled(const Params: TStringArray): Boolean;
begin
  CheckGuards(Params);
  Result := True;
end;

class function TAuthenticate.Before(Request: TRequest; const Params: TStringArray): TResponse;
var
  I: Integer;
  Guard: TGuard;
begin
  Result := nil;
  if Params = nil then
  begin
    if Auth.Guard.Check then Exit;
  end
  else
    for I := 0 to High(Params) do
    begin
      Guard := Auth.Guard(Params[I]);
      if Guard.Check then
      begin
        Auth.ShouldUse(Guard);
        Exit;
      end;
    end;
  raise EAuthentication.Create;
end;

class function TRedirectIfAuthenticated.Enabled(const Params: TStringArray): Boolean;
begin
  CheckGuards(Params);
  Result := True;
end;

class function TRedirectIfAuthenticated.Before(Request: TRequest; const Params: TStringArray): TResponse;
var
  I: Integer;
  Inside: Boolean;
begin
  Inside := (Params = nil) and Auth.Guard.Check;
  for I := 0 to High(Params) do Inside := Inside or Auth.Guard(Params[I]).Check;
  if Inside then Abort(403, Trans('auth.already'));
  Result := nil;
end;

class function TAuthenticateWithBasicAuth.Before(Request: TRequest; const Params: TStringArray): TResponse;
var
  Guard: TGuard;
  Field: string;
begin
  Field := 'email';
  if Length(Params) > 1 then Field := Params[1];
  if Params = nil then Guard := Auth.Guard else Guard := Auth.Guard(Params[0]);
  Guard.Basic(Field);
  Auth.ShouldUse(Guard);
  Result := nil;
end;

class function TRequirePassword.Before(Request: TRequest; const Params: TStringArray): TResponse;
var
  Seconds: Int64;
begin
  Seconds := 0;
  if Params <> nil then Seconds := StrToInt64(Params[0]);
  if not Auth.PasswordConfirmed(Seconds) then
    Abort(423, Trans('auth.confirm'));
  Result := nil;
end;

{ current_password rule }
function VerifyCurrentPassword(const APassword, AGuard: string): Boolean;
var
  Guard: TGuard;
  User: TAuthenticatable;
begin
  Guard := Auth.Guard(AGuard);
  User := Guard.User();
  Result := (User <> nil) and Auth.ProviderOf(User).ValidateCredentials(User, APassword);
end;

{ bcrypt rule: the algorithm ignores anything past 72 bytes and does not accept the zero byte }
function BcryptRule(const Attribute: string; Value: TJson; const Params: TStringArray): Boolean;
begin
  Result := (Value <> nil) and (Value.Kind = jkString) and (Length(Value.Text) <= 72) and (Pos(#0, Value.Text) = 0);
end;

{ ---------- boot ---------- }

type
  TAuthServiceProvider = class(TServiceProvider)
  public
    procedure Register; override;
    procedure Boot; override;
  end;

procedure PrepareAuth;
begin
  Auth.Prepare;
end;

procedure TAuthServiceProvider.Register;
var
  Config: TMiddlewareConfig;
begin
  Config := Middlewares;
  Config.Alias('auth', TAuthenticate);
  Config.Alias('guest', TRedirectIfAuthenticated);
  Config.Alias('auth.basic', TAuthenticateWithBasicAuth);
  Config.Alias('password.confirm', TRequirePassword);
  Config.Alias('can', TAuthorizeMiddleware);
  Config.Alias('abilities', TCheckAbilities);
  Config.Alias('ability', TCheckForAnyAbility);
  { who it is, then the models, then whether it is allowed: a guest does not find out which ids exist }
  Config.PrependToPriorityList(TSubstituteBindings, TAuthenticateWithBasicAuth);
  Config.PrependToPriorityList(TSubstituteBindings, TAuthenticate);
  Config.AppendToPriorityList(TAuthorizeMiddleware);
  CurrentPasswordVerifier := @VerifyCurrentPassword;
  ApiTokens.Configure;
  Cli.Add(TPruneExpiredCommand);
  { after the app's providers, which may register drivers }
  App.Booted(@PrepareAuth);
end;

procedure TAuthServiceProvider.Boot;
begin
  ApiTokens.Configure;
end;

initialization
  Validator.Extend('bcrypt', @BcryptRule);
  App.Provider(TAuthServiceProvider);

end.
