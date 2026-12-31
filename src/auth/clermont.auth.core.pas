{ Guards, user providers and the Auth object. The app uses Clermont.Auth, which re-exports everything here.
  Guards and providers are unique in the process and read-only after boot. What changes (who the user is)
  is kept in one TAuthState per request, in its scope: nothing leaks from one request to another. }
unit Clermont.Auth.Core;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Config, Clermont.Http, Clermont.Db.Driver;

type
  { config or usage error: becomes a 500 }
  EAuth = class(Exception);
  { 401 }
  EAuthentication = class(EHttp)
  public
    constructor Create(const Msg: string = '');
  end;

  TCredential = record
    Name: string;
    Value: TDbValue;
  end;
  TCredentials = array of TCredential;

  TAuthEvent = (aeLogin, aeLogout, aeFailed, aeLockout, aeRegistered, aePasswordReset, aeResetLinkSent, aeVerified);

  { Where users come from. A custom one needs RetrieveById, RetrieveByCredentials, GetAuthIdentifier,
    GetAuthPassword and Handles; UpdateAttributes only if there is rehash, password reset or email verification }
  TUserProvider = class
  private
    FName: string;
  protected
    { auth.providers.<name>.<Key> }
    function Setting(const Key: string; const Default: string = ''): string;
  public
    constructor Create(const AName: string); virtual;
    function RetrieveById(const Id: string): TAuthenticatable; virtual; abstract;
    { without the password: it never gets here }
    function RetrieveByCredentials(const Credentials: TCredentials): TAuthenticatable; virtual; abstract;
    function GetAuthIdentifier(User: TAuthenticatable): string; virtual; abstract;
    { stored hash }
    function GetAuthPassword(User: TAuthenticatable): string; virtual; abstract;
    { is this object a user of this provider? }
    function Handles(User: TAuthenticatable): Boolean; virtual; abstract;
    { value of a column; null if it does not exist }
    function GetAttribute(User: TAuthenticatable; const Column: string): TDbValue; virtual;
    { does the table have the column? }
    function HasAttribute(User: TAuthenticatable; const Column: string): Boolean; virtual;
    { Saves to the database and to the object. With OldPassword, only if the stored password is still that one.
      False = nothing was saved }
    function UpdateAttributes(User: TAuthenticatable; const Pairs: array of TDbValue;
      const OldPassword: string = ''): Boolean; virtual;
    { type stored in tokenable_type }
    function MorphType: string; virtual;
    function PasswordColumn: string; virtual;
    { the check takes the same time even with no user or no stored password }
    function ValidateCredentials(User: TAuthenticatable; const Password: string): Boolean; virtual;
    { like RetrieveById, but rejects what the database "rounded" ('5abc' finding 5) }
    function FindById(const Id: string): TAuthenticatable;
    property Name: string read FName;
  end;
  TUserProviderClass = class of TUserProvider;

  { row of the users table, without a model }
  TGenericUser = class(TBindable)
  private
    FRow: TJson;
  public
    { null or missing = '' }
    function Get(const Column: string): string;
    function GetInt(const Column: string): Int64;
    property Row: TJson read FRow;
    function GetRouteKey: string; override;
    { without password or remember_token }
    function ToArray: TJson;
    function WriteJson(var Writer: TJsonWriter; Depth: Integer): Boolean; override;
  end;

  { database driver: auth.providers.<name>.table }
  TDatabaseUserProvider = class(TUserProvider)
  private
    FTable, FKey: string;
    function Load(const Where: string; const Params: array of TDbValue): TAuthenticatable;
  public
    constructor Create(const AName: string); override;
    function RetrieveById(const Id: string): TAuthenticatable; override;
    function RetrieveByCredentials(const Credentials: TCredentials): TAuthenticatable; override;
    function GetAuthIdentifier(User: TAuthenticatable): string; override;
    function GetAuthPassword(User: TAuthenticatable): string; override;
    function Handles(User: TAuthenticatable): Boolean; override;
    function GetAttribute(User: TAuthenticatable; const Column: string): TDbValue; override;
    function HasAttribute(User: TAuthenticatable; const Column: string): Boolean; override;
    function UpdateAttributes(User: TAuthenticatable; const Pairs: array of TDbValue; const OldPassword: string = ''): Boolean; override;
    function MorphType: string; override;
  end;

  TGuard = class
  private
    FName: string;
    FIndex: Integer;
    FProvider: TUserProvider;
    FRestricted: Boolean;
  protected
    { who owns this request; nil = guest. Called at most once per request }
    function Retrieve(Request: TRequest): TAuthenticatable; virtual; abstract;
    { auth.guards.<name>.<Key> }
    function Setting(const Key: string; const Default: string = ''): string;
    { keeps the credential (token) that identified the user }
    procedure Remember(User: TAuthenticatable; Credential: TObject; const Key: string);
    procedure Accept(User: TAuthenticatable; Event: Boolean);
  public
    constructor Create(const AName: string); virtual;
    function User: TAuthenticatable; overload;
    generic function User<T: TObject>: T; overload;
    { 0 = guest }
    function Id: Int64;
    { text key (UUID...); '' = guest }
    function Key: string;
    function Check: Boolean;
    function Guest: Boolean;
    { already resolved, without querying }
    function HasUser: Boolean;
    { checks without logging in }
    function Validate(const Credentials: array of TDbValue): Boolean; overload;
    function Validate(Credentials: TJson): Boolean; overload;
    { Attempt(['email', Email, 'password', Password, 'active', True]). Lasts until the end of the request }
    function Attempt(const Credentials: array of TDbValue): Boolean; overload;
    { only pass validated data: each key becomes a condition }
    function Attempt(Credentials: TJson): Boolean; overload;
    { like Attempt, without the login event }
    function Once(const Credentials: array of TDbValue): Boolean;
    procedure Login(AUser: TAuthenticatable);
    function LoginUsingId(const AId: TDbValue): TAuthenticatable;
    function OnceUsingId(const AId: TDbValue): Boolean;
    { this request becomes a guest request. Does not delete tokens }
    procedure Logout;
    procedure SetUser(AUser: TAuthenticatable);
    { no new query now: the next User call resolves it again }
    procedure ForgetUser;
    { user of the last attempt, even with the wrong password }
    function LastAttempted: TAuthenticatable;
    { username and password from the Authorization: Basic header; 401 if they do not match }
    procedure Basic(const Field: string = 'email');
    { identifies the token used; '' if the guard does not work with tokens. Used in password confirmation }
    function CredentialKey: string;
    property Name: string read FName;
    property Provider: TUserProvider read FProvider;
    { the config set the provider: only accepts its users }
    property Restricted: Boolean read FRestricted;
  end;
  TGuardClass = class of TGuard;

  { identifies the user from the request; nil = guest }
  TRequestUserFunc = function(Request: TRequest): TAuthenticatable;

  TAuthManager = class
  private
    FGuards: array of TGuard;
    FProviders: array of TUserProvider;
    FDrivers: array of record Name: string; Cls: TGuardClass; Func: TRequestUserFunc; end;
    FProviderDrivers: array of record Name: string; Cls: TUserProviderClass; end;
    FLock: TRTLCriticalSection;
    FFrozen: Boolean;
    FDefault: string;
    function FindGuard(const AName: string): TGuard;
    function DriverIndex(const AName: string): Integer;
    function MakeGuard(const AName: string): TGuard;
  public
    constructor Create;
    destructor Destroy; override;
    { ---- configuration (boot) ---- }
    { new driver: Auth.Extend('jwt', TJwtGuard) }
    procedure Extend(const Driver: string; ClassRef: TGuardClass);
    { driver built from a function }
    procedure ViaRequest(const Driver: string; Func: TRequestUserFunc);
    { user driver }
    procedure ExtendProvider(const Driver: string; UserProvider: TUserProviderClass);
    { creates all guards in the config; after that it is read-only. Calling it again rereads the config (tests) }
    procedure Prepare;
    procedure Reset;

    { '' = the current one for this request (the one the auth middleware chose, or auth.defaults.guard) }
    function Guard(const AName: string = ''): TGuard;
    function HasGuard(const AName: string): Boolean;
    { becomes the current guard, only in this request }
    procedure ShouldUse(const AName: string); overload;
    procedure ShouldUse(Current: TGuard); overload;
    function Provider(const AName: string = ''): TUserProvider;
    { provider that can handle this user }
    function ProviderOf(AUser: TAuthenticatable): TUserProvider;
    function ProviderCount: Integer;
    function ProviderAt(Index: Integer): TUserProvider;
    { provider with this MorphType; nil if none }
    function ProviderByMorph(const AType: string): TUserProvider;

    { ---- shortcuts to the current guard ---- }
    function User: TAuthenticatable; overload;
    { Auth.User<TUser> }
    generic function User<T: TObject>: T; overload;
    function Id: Int64;
    function Key: string;
    function Check: Boolean;
    function Guest: Boolean;
    function HasUser: Boolean;
    function Validate(const Credentials: array of TDbValue): Boolean;
    function Attempt(const Credentials: array of TDbValue): Boolean; overload;
    function Attempt(Credentials: TJson): Boolean; overload;
    function Once(const Credentials: array of TDbValue): Boolean;
    procedure Login(AUser: TAuthenticatable);
    function LoginUsingId(const AId: TDbValue): TAuthenticatable;
    function OnceUsingId(const AId: TDbValue): Boolean;
    procedure Logout;
    procedure SetUser(AUser: TAuthenticatable);

    { ---- token used by the user in this request ---- }
    procedure SetCredential(AUser: TAuthenticatable; Credential: TObject; const AKey: string);
    function CredentialOf(AUser: TAuthenticatable): TObject;
    procedure Fire(Event: TAuthEvent; AUser: TAuthenticatable; const AGuard: string = '');
  end;

var
  { all authentication events (Clermont.Events). Runs on the request thread; User can be nil }
  AuthEventHook: procedure(Event: TAuthEvent; User: TAuthenticatable; const Guard: string) = nil;

function Auth: TAuthManager;
{ separates the password from the conditions; JSON values become text: a number never matches a text column }
function ParseCredentials(const Pairs: array of TDbValue; out Password: string): TCredentials; overload;
function ParseCredentials(Data: TJson; out Password: string): TCredentials; overload;
{ user:password from Authorization: Basic }
function BasicCredentials(Request: TRequest; out UserName, Password: string): Boolean;

implementation

uses
  Clermont.Lang, Clermont.Hash, Clermont.Db, Clermont.Encryption, Clermont.Support;

type
  TAuthSlot = record
    User, Attempted: TAuthenticatable;
    Done: Boolean;
  end;
  TAuthLink = record
    User: TAuthenticatable;
    Credential: TObject;
    Key: string;
  end;

  TAuthState = class(TManaged)
  public
    Request: TRequest;
    { user forced by a test (SetUser outside a request): applies to any guard }
    Acting: TAuthenticatable;
    ActingDone: Boolean;
    Current: TGuard;
    Slots: array of TAuthSlot;
    Links: array of TAuthLink;
    destructor Destroy; override;
    procedure Need(Index: Integer);
  end;

var
  Manager: TAuthManager;

threadvar
  { state outside a request: commands, queues and tests. Dies with the scope it was created in }
  Ambient: TAuthState;

function Auth: TAuthManager;
begin
  Result := Manager;
end;

destructor TAuthState.Destroy;
begin
  if Ambient = Self then Ambient := nil;
  inherited Destroy;
end;

procedure TAuthState.Need(Index: Integer);
begin
  if Index >= Length(Slots) then SetLength(Slots, Index + 4);
end;

function State: TAuthState;
var
  Request: TRequest;
  Old: TScope;
begin
  Request := CurrentRequest;
  if Request = nil then
  begin
    if Ambient = nil then
    begin
      Scope;
      Ambient := TAuthState.Create;
    end;
    Exit(Ambient);
  end;
  if Request.AuthState <> nil then Exit(TAuthState(Request.AuthState));
  { in the request scope, even if the first query comes from an inner scope }
  Old := SwitchScope(Request.OwnerScope);
  try
    Result := TAuthState.Create;
  finally
    SwitchScope(Old);
  end;
  Result.Request := Request;
  { in-memory request made by a test that has already chosen the user }
  if (Request.AssignedUser = nil) and (Ambient <> nil) and Ambient.ActingDone then
  begin
    Result.Acting := Ambient.Acting;
    Result.ActingDone := True;
    Result.Current := Ambient.Current;
    Result.Links := Copy(Ambient.Links);
  end;
  Request.AuthState := Result;
end;

{ ---------- EAuthentication ---------- }

constructor EAuthentication.Create(const Msg: string);
begin
  if Msg = '' then inherited Create(401, StatusMessage(401)) else inherited Create(401, Msg);
  HideTrace := True;
end;

{ ---------- credentials ---------- }

procedure AddCredential(var List: TCredentials; const Name: string; const Value: TDbValue; var Password: string; var Bad: Boolean);
begin
  if Name = 'password' then
  begin
    if Value.Kind <> dkText then Bad := True else Password := Value.Text;
    Exit;
  end;
  { password_confirmation and the like never become a condition }
  if Pos('password', LowerCase(Name)) > 0 then Exit;
  SetLength(List, Length(List) + 1);
  List[High(List)].Name := Name;
  List[High(List)].Value := Value;
end;

function ParseCredentials(const Pairs: array of TDbValue; out Password: string): TCredentials;
var
  I: Integer;
  Bad: Boolean;
begin
  Result := nil;
  Password := '';
  Bad := False;
  if Odd(Length(Pairs)) then raise EAuth.Create('Credentials in pairs: [''email'', X, ''password'', Y]');
  for I := 0 to Length(Pairs) div 2 - 1 do
  begin
    if Pairs[I * 2].Kind <> dkText then raise EAuth.Create('Credentials in pairs: [''email'', X, ''password'', Y]');
    AddCredential(Result, Pairs[I * 2].Text, Pairs[I * 2 + 1], Password, Bad);
  end;
  if Bad then Password := '';
end;

function ParseCredentials(Data: TJson; out Password: string): TCredentials;
var
  Json: TJson;
  Bad: Boolean;
begin
  Result := nil;
  Password := '';
  Bad := False;
  if Data = nil then Exit;
  Json := Data.First;
  while Json <> nil do
  begin
    { a list, object or null instead of the value: matches nobody }
    if Json.Kind in [jkArray, jkObject, jkNull] then
    begin
      Password := '';
      Exit(nil);
    end;
    if Json.Kind = jkBool then AddCredential(Result, Json.Key, IntToStr(Ord(Json.AsBool)), Password, Bad)
    else AddCredential(Result, Json.Key, Json.AsString, Password, Bad);
    Json := Json.Next;
  end;
  if Bad then Password := '';
end;

function BasicCredentials(Request: TRequest; out UserName, Password: string): Boolean;
var
  Header: string;
  Position: Integer;
begin
  UserName := '';
  Password := '';
  Header := Request.Header('Authorization');
  if (Length(Header) < 7) or (CompareText(Copy(Header, 1, 6), 'Basic ') <> 0) then Exit(False);
  Header := Str.FromBase64(Trim(Copy(Header, 7, MaxInt)));
  Position := Pos(':', Header);
  if Position < 2 then Exit(False);
  UserName := Copy(Header, 1, Position - 1);
  Password := Copy(Header, Position + 1, MaxInt);
  Result := True;
end;

{ ---------- TUserProvider ---------- }

constructor TUserProvider.Create(const AName: string);
begin
  FName := AName;
end;

function TUserProvider.Setting(const Key: string; const Default: string): string;
begin
  Result := Config('auth.providers.' + FName + '.' + Key, Default);
end;

function TUserProvider.GetAttribute(User: TAuthenticatable; const Column: string): TDbValue;
begin
  raise EAuth.Create(ClassName + ' does not implement GetAttribute');
  Result := DbNull;
end;

function TUserProvider.HasAttribute(User: TAuthenticatable; const Column: string): Boolean;
begin
  Result := False;
end;

function TUserProvider.UpdateAttributes(User: TAuthenticatable; const Pairs: array of TDbValue; const OldPassword: string): Boolean;
begin
  Result := False;
end;

function TUserProvider.MorphType: string;
begin
  Result := Setting('morph_type', FName);
end;

function TUserProvider.PasswordColumn: string;
begin
  Result := Setting('password_column', 'password');
end;

{ well-formed hash, of no password at all, with the current cost: checking against it takes as long as a real one }
procedure WasteTime(const Password: string);
var
  Cost: string;
begin
  Cost := IntToStr(Hash.Rounds);
  if Length(Cost) = 1 then Cost := '0' + Cost;
  Hash.Check(Password, '$2y$' + Cost + '$abcdefghijklmnopqrstuuABCDEFGHIJKLMNOPQRSTUVWXYZ01234');
end;

function TUserProvider.ValidateCredentials(User: TAuthenticatable; const Password: string): Boolean;
var
  Stored: string;
begin
  Stored := '';
  if User <> nil then Stored := GetAuthPassword(User);
  if Hash.Info(Stored).AlgoName <> 'bcrypt' then
  begin
    WasteTime(Password);
    Exit(False);
  end;
  Result := Hash.Check(Password, Stored) and (Password <> '');
end;

function TUserProvider.FindById(const Id: string): TAuthenticatable;
begin
  if (Id = '') or (Length(Id) > 255) then Exit(nil);
  Result := RetrieveById(Id);
  if (Result <> nil) and (GetAuthIdentifier(Result) <> Id) then Result := nil;
end;

{ ---------- TGenericUser ---------- }

function TGenericUser.Get(const Column: string): string;
var
  Json: TJson;
begin
  Json := FRow.Find(Column);
  if (Json = nil) or (Json.Kind = jkNull) then Result := '' else Result := Json.AsString;
end;

function TGenericUser.GetInt(const Column: string): Int64;
begin
  Result := StrToInt64Def(Get(Column), 0);
end;

function TGenericUser.GetRouteKey: string;
begin
  Result := Get('id');
end;

function TGenericUser.ToArray: TJson;
begin
  Result := FRow.Excluding(['password', 'remember_token']);
end;

function TGenericUser.WriteJson(var Writer: TJsonWriter; Depth: Integer): Boolean;
begin
  Writer.Obj(ToArray, Depth);
  Result := True;
end;

{ ---------- TDatabaseUserProvider ---------- }

constructor TDatabaseUserProvider.Create(const AName: string);
begin
  inherited Create(AName);
  FTable := Setting('table', 'users');
  FKey := Setting('key', 'id');
end;

function TDatabaseUserProvider.Load(const Where: string; const Params: array of TDbValue): TAuthenticatable;
var
  Rows: TJson;
  GenericUser: TGenericUser;
begin
  Rows := Db.Select('SELECT * FROM ' + Db.Dialect.Ident(FTable) + ' WHERE ' + Where + ' LIMIT 1', Params);
  if Rows.Count = 0 then Exit(nil);
  GenericUser := TGenericUser.Create;
  GenericUser.FRow := Rows.First;
  Result := GenericUser;
end;

function TDatabaseUserProvider.RetrieveById(const Id: string): TAuthenticatable;
begin
  Result := Load(Db.Dialect.Ident(FKey) + ' = ?', [Id]);
end;

function TDatabaseUserProvider.RetrieveByCredentials(const Credentials: TCredentials): TAuthenticatable;
var
  Where: string;
  Params: TDbValues;
  I: Integer;
begin
  if Credentials = nil then Exit(nil);
  Where := '';
  Params := nil;
  SetLength(Params, Length(Credentials));
  for I := 0 to High(Credentials) do
  begin
    if I > 0 then Where := Where + ' AND ';
    Where := Where + Db.Dialect.Ident(Credentials[I].Name) + ' = ?';
    Params[I] := Credentials[I].Value;
  end;
  Result := Load(Where, Params);
end;

function TDatabaseUserProvider.GetAuthIdentifier(User: TAuthenticatable): string;
begin
  Result := (User as TGenericUser).Get(FKey);
end;

function TDatabaseUserProvider.GetAuthPassword(User: TAuthenticatable): string;
begin
  Result := (User as TGenericUser).Get(PasswordColumn);
end;

function TDatabaseUserProvider.Handles(User: TAuthenticatable): Boolean;
begin
  Result := User is TGenericUser;
end;

function TDatabaseUserProvider.GetAttribute(User: TAuthenticatable; const Column: string): TDbValue;
var
  Json: TJson;
begin
  Json := (User as TGenericUser).FRow.Find(Column);
  if (Json = nil) or (Json.Kind = jkNull) then Result := DbNull else Result := Json.AsString;
end;

function TDatabaseUserProvider.HasAttribute(User: TAuthenticatable; const Column: string): Boolean;
begin
  Result := (User as TGenericUser).FRow.Find(Column) <> nil;
end;

function TDatabaseUserProvider.UpdateAttributes(User: TAuthenticatable; const Pairs: array of TDbValue; const OldPassword: string): Boolean;
var
  Sets, Where: string;
  Params: TDbValues;
  I, Count: Integer;
  GenericUser: TGenericUser;
begin
  GenericUser := User as TGenericUser;
  Sets := '';
  Params := nil;
  SetLength(Params, Length(Pairs) div 2 + 2);
  Count := 0;
  for I := 0 to Length(Pairs) div 2 - 1 do
  begin
    if I > 0 then Sets := Sets + ', ';
    Sets := Sets + Db.Dialect.Ident(Pairs[I * 2].Text) + ' = ?';
    Params[Count] := Pairs[I * 2 + 1];
    Inc(Count);
  end;
  Where := Db.Dialect.Ident(FKey) + ' = ?';
  Params[Count] := GenericUser.Get(FKey);
  Inc(Count);
  if OldPassword <> '' then
  begin
    Where := Where + ' AND ' + Db.Dialect.Ident(PasswordColumn) + ' = ?';
    Params[Count] := OldPassword;
    Inc(Count);
  end;
  SetLength(Params, Count);
  Result := Db.Execute('UPDATE ' + Db.Dialect.Ident(FTable) + ' SET ' + Sets + ' WHERE ' + Where, Params) > 0;
  if Result then
    for I := 0 to Length(Pairs) div 2 - 1 do
      if Pairs[I * 2 + 1].IsNull then GenericUser.FRow.Put(Pairs[I * 2].Text, TObject(nil))
      else GenericUser.FRow.Put(Pairs[I * 2].Text, Pairs[I * 2 + 1].AsText);
end;

function TDatabaseUserProvider.MorphType: string;
begin
  Result := Setting('morph_type', FTable);
end;

{ ---------- TGuard ---------- }

constructor TGuard.Create(const AName: string);
begin
  FName := AName;
end;

function TGuard.Setting(const Key: string; const Default: string): string;
begin
  Result := Config('auth.guards.' + FName + '.' + Key, Default);
end;

{ does the object live as long as the request? (created in an inner scope, it is gone before the request ends) }
function Outlives(User: TAuthenticatable; AuthState: TAuthState): Boolean;
var
  Item: TScope;
begin
  if User.OwnerScope = nil then Exit(True);
  Item := AuthState.OwnerScope;
  while Item <> nil do
  begin
    if Item = User.OwnerScope then Exit(True);
    Item := Item.Parent;
  end;
  Result := False;
end;

procedure TGuard.Accept(User: TAuthenticatable; Event: Boolean);
var
  AuthState: TAuthState;
  Old: TScope;
  Source: TUserProvider;
begin
  AuthState := State;
  if (User <> nil) and not Outlives(User, AuthState) then
  begin
    Source := Auth.ProviderOf(User);
    Old := SwitchScope(AuthState.OwnerScope);
    try
      User := Source.FindById(Source.GetAuthIdentifier(User));
    finally
      SwitchScope(Old);
    end;
    if User = nil then raise EAuth.Create('User not saved to the database yet');
  end;
  AuthState.Need(FIndex);
  AuthState.Slots[FIndex].User := User;
  AuthState.Slots[FIndex].Done := True;
  if AuthState.Request = nil then
  begin
    { test: the in-memory requests that follow use this user }
    AuthState.Acting := User;
    AuthState.ActingDone := True;
  end;
  if Event and (User <> nil) then Auth.Fire(aeLogin, User, FName);
end;

function TGuard.User: TAuthenticatable;
var
  AuthState: TAuthState;
  Old: TScope;
begin
  AuthState := State;
  AuthState.Need(FIndex);
  if AuthState.Slots[FIndex].Done then Exit(AuthState.Slots[FIndex].User);
  { before looking: a ViaRequest that reads Auth.User does not loop forever }
  AuthState.Slots[FIndex].Done := True;
  Result := nil;
  if AuthState.ActingDone then Result := AuthState.Acting
  else if AuthState.Request <> nil then
    if AuthState.Request.AssignedUser <> nil then Result := AuthState.Request.AssignedUser
    else
    begin
      Old := SwitchScope(AuthState.OwnerScope);
      try
        try
          Result := Retrieve(AuthState.Request);
        except
          { a database that is down must not become "guest" on the next query }
          AuthState.Slots[FIndex].Done := False;
          raise;
        end;
      finally
        SwitchScope(Old);
      end;
    end;
  AuthState.Slots[FIndex].User := Result;
end;

generic function TGuard.User<T>: T;
var
  Found: TObject;
begin
  Found := User();
  if (Found <> nil) and not (Found is T) then
    raise EAuth.Create('The authenticated user is ' + Found.ClassName);
  Result := T(Found);
end;

function TGuard.Key: string;
var
  Account: TAuthenticatable;
begin
  Account := User();
  if Account = nil then Exit('');
  if (FProvider <> nil) and FProvider.Handles(Account) then Result := FProvider.GetAuthIdentifier(Account)
  else Result := Auth.ProviderOf(Account).GetAuthIdentifier(Account);
end;

function TGuard.Id: Int64;
var
  Text: string;
begin
  Text := Key;
  if Text = '' then Exit(0);
  if not TryStrToInt64(Text, Result) then raise EAuth.Create('The user key is not a number: use Auth.Key');
end;

function TGuard.Check: Boolean;
begin
  Result := User() <> nil;
end;

function TGuard.Guest: Boolean;
begin
  Result := User() = nil;
end;

function TGuard.HasUser: Boolean;
var
  AuthState: TAuthState;
begin
  AuthState := State;
  AuthState.Need(FIndex);
  Result := AuthState.Slots[FIndex].User <> nil;
end;

function TryCredentials(Guard: TGuard; const Lookup: TCredentials; const Password: string): TAuthenticatable;
var
  AuthState: TAuthState;
  Old: TScope;
  Provider: TUserProvider;
  Stored: string;
begin
  Provider := Guard.Provider;
  if Provider = nil then raise EAuth.Create('The guard ' + Guard.Name + ' has no provider to check passwords');
  AuthState := State;
  AuthState.Need(Guard.FIndex);
  Old := SwitchScope(AuthState.OwnerScope);
  try
    Result := nil;
    if Lookup <> nil then Result := Provider.RetrieveByCredentials(Lookup);
    AuthState.Slots[Guard.FIndex].Attempted := Result;
    if not Provider.ValidateCredentials(Result, Password) then Exit(nil);
    if (Result <> nil) and ConfigBool('hashing.rehash_on_login', True) then
    begin
      Stored := Provider.GetAuthPassword(Result);
      { conditional on the old hash: does not undo a password change made at this very moment }
      if Hash.NeedsRehash(Stored) then Provider.UpdateAttributes(Result, [Provider.PasswordColumn, Hash.Make(Password)], Stored);
    end;
  finally
    SwitchScope(Old);
  end;
end;

function TGuard.Validate(const Credentials: array of TDbValue): Boolean;
var
  Lookup: TCredentials;
  Password: string;
begin
  Lookup := ParseCredentials(Credentials, Password);
  Result := TryCredentials(Self, Lookup, Password) <> nil;
end;

function TGuard.Validate(Credentials: TJson): Boolean;
var
  Lookup: TCredentials;
  Password: string;
begin
  Lookup := ParseCredentials(Credentials, Password);
  Result := TryCredentials(Self, Lookup, Password) <> nil;
end;

function DoAttempt(Guard: TGuard; const Lookup: TCredentials; const Password: string; Event: Boolean): Boolean;
var
  User: TAuthenticatable;
begin
  User := TryCredentials(Guard, Lookup, Password);
  Result := User <> nil;
  if Result then Guard.Accept(User, Event)
  else if Event then Auth.Fire(aeFailed, Guard.LastAttempted, Guard.Name);
end;

function TGuard.Attempt(const Credentials: array of TDbValue): Boolean;
var
  Lookup: TCredentials;
  Password: string;
begin
  Lookup := ParseCredentials(Credentials, Password);
  Result := DoAttempt(Self, Lookup, Password, True);
end;

function TGuard.Attempt(Credentials: TJson): Boolean;
var
  Lookup: TCredentials;
  Password: string;
begin
  Lookup := ParseCredentials(Credentials, Password);
  Result := DoAttempt(Self, Lookup, Password, True);
end;

function TGuard.Once(const Credentials: array of TDbValue): Boolean;
var
  Lookup: TCredentials;
  Password: string;
begin
  Lookup := ParseCredentials(Credentials, Password);
  Result := DoAttempt(Self, Lookup, Password, False);
end;

procedure TGuard.Login(AUser: TAuthenticatable);
begin
  if AUser = nil then raise EAuth.Create('Login without a user');
  Accept(AUser, True);
end;

function TGuard.LoginUsingId(const AId: TDbValue): TAuthenticatable;
begin
  if FProvider = nil then raise EAuth.Create('The guard ' + FName + ' has no provider');
  Result := FProvider.FindById(AId.AsText);
  if Result <> nil then
  begin
    Accept(Result, True);
    Result := User();
  end;
end;

function TGuard.OnceUsingId(const AId: TDbValue): Boolean;
var
  Account: TAuthenticatable;
begin
  if FProvider = nil then raise EAuth.Create('The guard ' + FName + ' has no provider');
  Account := FProvider.FindById(AId.AsText);
  Result := Account <> nil;
  if Result then Accept(Account, False);
end;

procedure TGuard.Logout;
var
  Account: TAuthenticatable;
  AuthState: TAuthState;
begin
  Account := User();
  Accept(nil, False);
  AuthState := State;
  if (AuthState.Request <> nil) and (AuthState.Request.AssignedUser <> nil) then AuthState.Request.SetUser(nil);
  if Account <> nil then Auth.Fire(aeLogout, Account, FName);
end;

procedure TGuard.SetUser(AUser: TAuthenticatable);
begin
  Accept(AUser, False);
end;

procedure TGuard.ForgetUser;
var
  AuthState: TAuthState;
begin
  AuthState := State;
  AuthState.Need(FIndex);
  AuthState.Slots[FIndex].User := nil;
  AuthState.Slots[FIndex].Done := False;
  if AuthState.Request = nil then
  begin
    AuthState.Acting := nil;
    AuthState.ActingDone := False;
  end;
end;

function TGuard.LastAttempted: TAuthenticatable;
var
  AuthState: TAuthState;
begin
  AuthState := State;
  AuthState.Need(FIndex);
  Result := AuthState.Slots[FIndex].Attempted;
end;

procedure TGuard.Basic(const Field: string);
var
  UserName, Password: string;
  E: EAuthentication;
begin
  if Check then Exit;
  if (CurrentRequest <> nil) and BasicCredentials(CurrentRequest, UserName, Password) and
    Once([Field, UserName, 'password', Password]) then Exit;
  E := EAuthentication.Create(Trans('auth.failed'));
  E.Headers := 'WWW-Authenticate: Basic realm="api", charset="UTF-8"';
  raise E;
end;

procedure TGuard.Remember(User: TAuthenticatable; Credential: TObject; const Key: string);
begin
  Auth.SetCredential(User, Credential, Key);
end;

function TGuard.CredentialKey: string;
var
  Account: TAuthenticatable;
  AuthState: TAuthState;
  I: Integer;
begin
  Result := '';
  Account := User();
  if Account = nil then Exit;
  AuthState := State;
  for I := 0 to High(AuthState.Links) do
    if AuthState.Links[I].User = Account then Exit(AuthState.Links[I].Key);
end;

{ ---------- simple drivers ---------- }

type
  { Auth.ViaRequest }
  TCallbackGuard = class(TGuard)
  public
    Func: TRequestUserFunc;
    function Retrieve(Request: TRequest): TAuthenticatable; override;
  end;

  { basic driver: Authorization: Basic on every request }
  TBasicGuard = class(TGuard)
  public
    function Retrieve(Request: TRequest): TAuthenticatable; override;
  end;

  { token driver: api_token column. With hash=true the column stores the sha256 }
  TTokenGuard = class(TGuard)
  public
    function Retrieve(Request: TRequest): TAuthenticatable; override;
  end;

function TCallbackGuard.Retrieve(Request: TRequest): TAuthenticatable;
begin
  Result := Func(Request);
end;

function TBasicGuard.Retrieve(Request: TRequest): TAuthenticatable;
var
  UserName, Password: string;
  Credentials: TCredentials;
begin
  if not BasicCredentials(Request, UserName, Password) then Exit(nil);
  Credentials := nil;
  SetLength(Credentials, 1);
  Credentials[0].Name := Setting('field', 'email');
  Credentials[0].Value := UserName;
  Result := TryCredentials(Self, Credentials, Password);
end;

function TTokenGuard.Retrieve(Request: TRequest): TAuthenticatable;
var
  Token: string;
  Credentials: TCredentials;
  Hashed: Boolean;
begin
  { header only: in the URL the secret would end up in logs }
  Token := Request.BearerToken;
  if (Token = '') or (Provider = nil) then Exit(nil);
  Hashed := IsTrue(Setting('hash', 'true'));
  if Hashed then Token := Sha256Hex(Token);
  Credentials := nil;
  SetLength(Credentials, 1);
  Credentials[0].Name := Setting('storage_key', 'api_token');
  Credentials[0].Value := Token;
  Result := Provider.RetrieveByCredentials(Credentials);
  { the database comparison ignores case and accents; for a sha256 that makes no difference }
  if (Result <> nil) and not Hashed and not SafeEquals(Provider.GetAttribute(Result, Credentials[0].Name).AsText, Token) then Result := nil;
end;

{ ---------- TAuthManager ---------- }

constructor TAuthManager.Create;
begin
  InitCriticalSection(FLock);
  Extend('basic', TBasicGuard);
  Extend('token', TTokenGuard);
  ExtendProvider('database', TDatabaseUserProvider);
end;

destructor TAuthManager.Destroy;
begin
  Reset;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TAuthManager.Reset;
var
  I: Integer;
begin
  FFrozen := False;
  for I := 0 to High(FGuards) do FGuards[I].Free;
  FGuards := nil;
  for I := 0 to High(FProviders) do FProviders[I].Free;
  FProviders := nil;
  FDefault := '';
end;

function TAuthManager.DriverIndex(const AName: string): Integer;
begin
  Result := High(FDrivers);
  while (Result >= 0) and (FDrivers[Result].Name <> AName) do Dec(Result);
end;

procedure TAuthManager.Extend(const Driver: string; ClassRef: TGuardClass);
var
  Size: Integer;
begin
  Size := DriverIndex(Driver);
  if Size < 0 then
  begin
    Size := Length(FDrivers);
    SetLength(FDrivers, Size + 1);
  end;
  FDrivers[Size].Name := Driver;
  FDrivers[Size].Cls := ClassRef;
  FDrivers[Size].Func := nil;
end;

procedure TAuthManager.ViaRequest(const Driver: string; Func: TRequestUserFunc);
begin
  Extend(Driver, TCallbackGuard);
  FDrivers[DriverIndex(Driver)].Func := Func;
end;

procedure TAuthManager.ExtendProvider(const Driver: string; UserProvider: TUserProviderClass);
begin
  SetLength(FProviderDrivers, Length(FProviderDrivers) + 1);
  FProviderDrivers[High(FProviderDrivers)].Name := Driver;
  FProviderDrivers[High(FProviderDrivers)].Cls := UserProvider;
end;

{ 'auth.guards.api.driver' -> 'api' }
function NameIn(const Key, Prefix: string): string;
begin
  Result := Copy(Key, Length(Prefix) + 1, MaxInt);
  if Pos('.', Result) > 0 then SetLength(Result, Pos('.', Result) - 1);
end;

procedure TAuthManager.Prepare;
var
  Item: string;
begin
  Reset;
  for Item in Config.Keys('auth.providers.') do Provider(NameIn(Item, 'auth.providers.'));
  for Item in Config.Keys('auth.guards.') do Guard(NameIn(Item, 'auth.guards.'));
  FDefault := Config('auth.defaults.guard', 'tokens');
  Guard(FDefault);
  if DriverIndex('tokens') >= 0 then Guard('tokens');
  FFrozen := True;
end;

function TAuthManager.FindGuard(const AName: string): TGuard;
var
  I: Integer;
begin
  for I := 0 to High(FGuards) do
    if FGuards[I].FName = AName then Exit(FGuards[I]);
  Result := nil;
end;

function TAuthManager.MakeGuard(const AName: string): TGuard;
var
  Driver, Path: string;
  Index: Integer;
begin
  { auth:tokens works without any configuration }
  Driver := Config('auth.guards.' + AName + '.driver');
  if (Driver = '') and (AName = 'tokens') then Driver := 'tokens';
  if Driver = '' then raise EAuth.Create('Guard not defined in config/auth.pas: ' + AName);
  Index := DriverIndex(Driver);
  if Index < 0 then raise EAuth.CreateFmt('Unknown driver in guard %s: %s', [AName, Driver]);
  Result := FDrivers[Index].Cls.Create(AName);
  try
    if Result is TCallbackGuard then TCallbackGuard(Result).Func := FDrivers[Index].Func;
    Path := Config('auth.guards.' + AName + '.provider');
    Result.FRestricted := Path <> '';
    if (Path <> '') or Config.Has('auth.providers.users.driver') then Result.FProvider := Provider(Path);
    Result.FIndex := Length(FGuards);
    SetLength(FGuards, Length(FGuards) + 1);
    FGuards[High(FGuards)] := Result;
  except
    Result.Free;
    raise;
  end;
end;

function TAuthManager.Guard(const AName: string): TGuard;
var
  AuthState: TAuthState;
  Name: string;
begin
  if (AName = '') and (CurrentScope <> nil) then
  begin
    AuthState := State;
    if AuthState.Current <> nil then Exit(AuthState.Current);
  end;
  Name := AName;
  if Name = '' then Name := FDefault;
  if FFrozen then
  begin
    Result := FindGuard(Name);
    if Result = nil then raise EAuth.Create('Guard not defined in config/auth.pas: ' + Name);
    Exit;
  end;
  if Name = '' then Name := Config('auth.defaults.guard', 'tokens');
  EnterCriticalSection(FLock);
  try
    Result := FindGuard(Name);
    if Result = nil then Result := MakeGuard(Name);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TAuthManager.HasGuard(const AName: string): Boolean;
begin
  Result := (FindGuard(AName) <> nil) or Config.Has('auth.guards.' + AName + '.driver');
end;

procedure TAuthManager.ShouldUse(Current: TGuard);
begin
  State.Current := Current;
end;

procedure TAuthManager.ShouldUse(const AName: string);
begin
  ShouldUse(Guard(AName));
end;

function TAuthManager.Provider(const AName: string): TUserProvider;
var
  I: Integer;
  Name, Driver: string;
begin
  Name := AName;
  if Name = '' then Name := 'users';
  for I := 0 to High(FProviders) do
    if FProviders[I].FName = Name then Exit(FProviders[I]);
  if FFrozen then raise EAuth.Create('Provider not defined in config/auth.pas: ' + Name);
  Driver := Config('auth.providers.' + Name + '.driver');
  if Driver = '' then raise EAuth.Create('Provider not defined in config/auth.pas: ' + Name);
  for I := High(FProviderDrivers) downto 0 do
    if FProviderDrivers[I].Name = Driver then
    begin
      Result := FProviderDrivers[I].Cls.Create(Name);
      SetLength(FProviders, Length(FProviders) + 1);
      FProviders[High(FProviders)] := Result;
      Exit;
    end;
  raise EAuth.CreateFmt('Unknown driver in provider %s: %s', [Name, Driver]);
end;

function TAuthManager.ProviderOf(AUser: TAuthenticatable): TUserProvider;
var
  I: Integer;
begin
  if AUser = nil then raise EAuth.Create('The user is nil');
  for I := 0 to High(FProviders) do
    if FProviders[I].Handles(AUser) then Exit(FProviders[I]);
  raise EAuth.Create('No provider in config/auth.pas works with ' + AUser.ClassName);
end;

function TAuthManager.ProviderCount: Integer;
begin
  Result := Length(FProviders);
end;

function TAuthManager.ProviderAt(Index: Integer): TUserProvider;
begin
  Result := FProviders[Index];
end;

function TAuthManager.ProviderByMorph(const AType: string): TUserProvider;
var
  I: Integer;
begin
  for I := 0 to High(FProviders) do
    if FProviders[I].MorphType = AType then Exit(FProviders[I]);
  Result := nil;
end;

function TAuthManager.User: TAuthenticatable;
begin
  Result := Guard.User();
end;

generic function TAuthManager.User<T>: T;
var
  Found: TObject;
begin
  Found := User();
  if (Found <> nil) and not (Found is T) then
    raise EAuth.Create('The authenticated user is ' + Found.ClassName);
  Result := T(Found);
end;

function TAuthManager.Id: Int64;
begin
  Result := Guard.Id;
end;

function TAuthManager.Key: string;
begin
  Result := Guard.Key;
end;

function TAuthManager.Check: Boolean;
begin
  Result := Guard.Check;
end;

function TAuthManager.Guest: Boolean;
begin
  Result := Guard.Guest;
end;

function TAuthManager.HasUser: Boolean;
begin
  Result := Guard.HasUser;
end;

function TAuthManager.Validate(const Credentials: array of TDbValue): Boolean;
begin
  Result := Guard.Validate(Credentials);
end;

function TAuthManager.Attempt(const Credentials: array of TDbValue): Boolean;
begin
  Result := Guard.Attempt(Credentials);
end;

function TAuthManager.Attempt(Credentials: TJson): Boolean;
begin
  Result := Guard.Attempt(Credentials);
end;

function TAuthManager.Once(const Credentials: array of TDbValue): Boolean;
begin
  Result := Guard.Once(Credentials);
end;

procedure TAuthManager.Login(AUser: TAuthenticatable);
begin
  Guard.Login(AUser);
end;

function TAuthManager.LoginUsingId(const AId: TDbValue): TAuthenticatable;
begin
  Result := Guard.LoginUsingId(AId);
end;

function TAuthManager.OnceUsingId(const AId: TDbValue): Boolean;
begin
  Result := Guard.OnceUsingId(AId);
end;

procedure TAuthManager.Logout;
begin
  Guard.Logout;
end;

procedure TAuthManager.SetUser(AUser: TAuthenticatable);
begin
  Guard.SetUser(AUser);
end;

procedure TAuthManager.SetCredential(AUser: TAuthenticatable; Credential: TObject; const AKey: string);
var
  AuthState: TAuthState;
  Index: Integer;
begin
  AuthState := State;
  Index := 0;
  while (Index < Length(AuthState.Links)) and (AuthState.Links[Index].User <> AUser) do Inc(Index);
  if Index = Length(AuthState.Links) then SetLength(AuthState.Links, Index + 1);
  AuthState.Links[Index].User := AUser;
  AuthState.Links[Index].Credential := Credential;
  AuthState.Links[Index].Key := AKey;
end;

function TAuthManager.CredentialOf(AUser: TAuthenticatable): TObject;
var
  AuthState: TAuthState;
  I: Integer;
begin
  AuthState := State;
  for I := 0 to High(AuthState.Links) do
    if AuthState.Links[I].User = AUser then Exit(AuthState.Links[I].Credential);
  Result := nil;
end;

procedure TAuthManager.Fire(Event: TAuthEvent; AUser: TAuthenticatable; const AGuard: string);
begin
  if AuthEventHook <> nil then AuthEventHook(Event, AUser, AGuard);
end;

function ResolveUser(Request: TRequest): TAuthenticatable;
begin
  { only the request in progress has state }
  if Request <> CurrentRequest then Exit(nil);
  Result := Manager.User();
end;

{ ActingAs from the tests. A guard the app does not have stays only in Request.User }
procedure ForceUser(User: TAuthenticatable; const GuardName: string);
var
  Guard: TGuard;
begin
  try
    Guard := Manager.Guard(GuardName);
  except
    on E: EAuth do Exit;
  end;
  if User = nil then Guard.ForgetUser else Guard.SetUser(User);
end;

initialization
  Manager := TAuthManager.Create;
  UserResolver := @ResolveUser;
  UserForcer := @ForceUser;

finalization
  UserResolver := nil;
  UserForcer := nil;
  FreeAndNil(Manager);

end.
