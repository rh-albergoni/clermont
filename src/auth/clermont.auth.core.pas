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
    function WriteJson(var W: TJsonWriter; Depth: Integer): Boolean; override;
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
    { Attempt(['email', X, 'password', Y, 'active', True]). Lasts until the end of the request }
    function Attempt(const Credentials: array of TDbValue): Boolean; overload;
    { only pass validated data: each key becomes a condition }
    function Attempt(Credentials: TJson): Boolean; overload;
    { like Attempt, without the login event }
    function Once(const Credentials: array of TDbValue): Boolean;
    procedure Login(U: TAuthenticatable);
    function LoginUsingId(const AId: TDbValue): TAuthenticatable;
    function OnceUsingId(const AId: TDbValue): Boolean;
    { this request becomes a guest request. Does not delete tokens }
    procedure Logout;
    procedure SetUser(U: TAuthenticatable);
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
    procedure Extend(const Driver: string; C: TGuardClass);
    { driver built from a function }
    procedure ViaRequest(const Driver: string; Func: TRequestUserFunc);
    { user driver }
    procedure ExtendProvider(const Driver: string; C: TUserProviderClass);
    { creates all guards in the config; after that it is read-only. Calling it again rereads the config (tests) }
    procedure Prepare;
    procedure Reset;

    { '' = the current one for this request (the one the auth middleware chose, or auth.defaults.guard) }
    function Guard(const AName: string = ''): TGuard;
    function HasGuard(const AName: string): Boolean;
    { becomes the current guard, only in this request }
    procedure ShouldUse(const AName: string); overload;
    procedure ShouldUse(G: TGuard); overload;
    function Provider(const AName: string = ''): TUserProvider;
    { provider that can handle this user }
    function ProviderOf(U: TAuthenticatable): TUserProvider;
    function ProviderCount: Integer;
    function ProviderAt(I: Integer): TUserProvider;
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
    procedure Login(U: TAuthenticatable);
    function LoginUsingId(const AId: TDbValue): TAuthenticatable;
    function OnceUsingId(const AId: TDbValue): Boolean;
    procedure Logout;
    procedure SetUser(U: TAuthenticatable);

    { ---- token used by the user in this request ---- }
    procedure SetCredential(U: TAuthenticatable; Credential: TObject; const AKey: string);
    function CredentialOf(U: TAuthenticatable): TObject;
    procedure Fire(Event: TAuthEvent; U: TAuthenticatable; const AGuard: string = '');
  end;

var
  { all authentication events (Clermont.Events). Runs on the request thread; U can be nil }
  AuthEventHook: procedure(Event: TAuthEvent; U: TAuthenticatable; const Guard: string) = nil;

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
  R: TRequest;
  Old: TScope;
begin
  R := CurrentRequest;
  if R = nil then
  begin
    if Ambient = nil then
    begin
      Scope;
      Ambient := TAuthState.Create;
    end;
    Exit(Ambient);
  end;
  if R.AuthState <> nil then Exit(TAuthState(R.AuthState));
  { in the request scope, even if the first query comes from an inner scope }
  Old := SwitchScope(R.OwnerScope);
  try
    Result := TAuthState.Create;
  finally
    SwitchScope(Old);
  end;
  Result.Request := R;
  { in-memory request made by a test that has already chosen the user }
  if (R.AssignedUser = nil) and (Ambient <> nil) and Ambient.ActingDone then
  begin
    Result.Acting := Ambient.Acting;
    Result.ActingDone := True;
    Result.Current := Ambient.Current;
    Result.Links := Copy(Ambient.Links);
  end;
  R.AuthState := Result;
end;

{ ---------- EAuthentication ---------- }

constructor EAuthentication.Create(const Msg: string);
begin
  if Msg = '' then inherited Create(401, StatusMessage(401)) else inherited Create(401, Msg);
  HideTrace := True;
end;

{ ---------- credentials ---------- }

procedure AddCredential(var List: TCredentials; const Name: string; const V: TDbValue; var Password: string; var Bad: Boolean);
begin
  if Name = 'password' then
  begin
    if V.Kind <> dkText then Bad := True else Password := V.S;
    Exit;
  end;
  { password_confirmation and the like never become a condition }
  if Pos('password', LowerCase(Name)) > 0 then Exit;
  SetLength(List, Length(List) + 1);
  List[High(List)].Name := Name;
  List[High(List)].Value := V;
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
    AddCredential(Result, Pairs[I * 2].S, Pairs[I * 2 + 1], Password, Bad);
  end;
  if Bad then Password := '';
end;

function ParseCredentials(Data: TJson; out Password: string): TCredentials;
var
  J: TJson;
  Bad: Boolean;
begin
  Result := nil;
  Password := '';
  Bad := False;
  if Data = nil then Exit;
  J := Data.First;
  while J <> nil do
  begin
    { a list, object or null instead of the value: matches nobody }
    if J.Kind in [jkArray, jkObject, jkNull] then
    begin
      Password := '';
      Exit(nil);
    end;
    if J.Kind = jkBool then AddCredential(Result, J.Key, IntToStr(Ord(J.AsBool)), Password, Bad)
    else AddCredential(Result, J.Key, J.AsString, Password, Bad);
    J := J.Next;
  end;
  if Bad then Password := '';
end;

function BasicCredentials(Request: TRequest; out UserName, Password: string): Boolean;
var
  S: string;
  P: Integer;
begin
  UserName := '';
  Password := '';
  S := Request.Header('Authorization');
  if (Length(S) < 7) or (CompareText(Copy(S, 1, 6), 'Basic ') <> 0) then Exit(False);
  S := Str.FromBase64(Trim(Copy(S, 7, MaxInt)));
  P := Pos(':', S);
  if P < 2 then Exit(False);
  UserName := Copy(S, 1, P - 1);
  Password := Copy(S, P + 1, MaxInt);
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
  J: TJson;
begin
  J := FRow.Find(Column);
  if (J = nil) or (J.Kind = jkNull) then Result := '' else Result := J.AsString;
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

function TGenericUser.WriteJson(var W: TJsonWriter; Depth: Integer): Boolean;
begin
  W.Obj(ToArray, Depth);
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
  U: TGenericUser;
begin
  Rows := Db.Select('SELECT * FROM ' + Db.Dialect.Ident(FTable) + ' WHERE ' + Where + ' LIMIT 1', Params);
  if Rows.Count = 0 then Exit(nil);
  U := TGenericUser.Create;
  U.FRow := Rows.First;
  Result := U;
end;

function TDatabaseUserProvider.RetrieveById(const Id: string): TAuthenticatable;
begin
  Result := Load(Db.Dialect.Ident(FKey) + ' = ?', [Id]);
end;

function TDatabaseUserProvider.RetrieveByCredentials(const Credentials: TCredentials): TAuthenticatable;
var
  Where: string;
  P: TDbValues;
  I: Integer;
begin
  if Credentials = nil then Exit(nil);
  Where := '';
  P := nil;
  SetLength(P, Length(Credentials));
  for I := 0 to High(Credentials) do
  begin
    if I > 0 then Where := Where + ' AND ';
    Where := Where + Db.Dialect.Ident(Credentials[I].Name) + ' = ?';
    P[I] := Credentials[I].Value;
  end;
  Result := Load(Where, P);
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
  J: TJson;
begin
  J := (User as TGenericUser).FRow.Find(Column);
  if (J = nil) or (J.Kind = jkNull) then Result := DbNull else Result := J.AsString;
end;

function TDatabaseUserProvider.HasAttribute(User: TAuthenticatable; const Column: string): Boolean;
begin
  Result := (User as TGenericUser).FRow.Find(Column) <> nil;
end;

function TDatabaseUserProvider.UpdateAttributes(User: TAuthenticatable; const Pairs: array of TDbValue; const OldPassword: string): Boolean;
var
  Sets, Where: string;
  P: TDbValues;
  I, N: Integer;
  U: TGenericUser;
begin
  U := User as TGenericUser;
  Sets := '';
  P := nil;
  SetLength(P, Length(Pairs) div 2 + 2);
  N := 0;
  for I := 0 to Length(Pairs) div 2 - 1 do
  begin
    if I > 0 then Sets := Sets + ', ';
    Sets := Sets + Db.Dialect.Ident(Pairs[I * 2].S) + ' = ?';
    P[N] := Pairs[I * 2 + 1];
    Inc(N);
  end;
  Where := Db.Dialect.Ident(FKey) + ' = ?';
  P[N] := U.Get(FKey);
  Inc(N);
  if OldPassword <> '' then
  begin
    Where := Where + ' AND ' + Db.Dialect.Ident(PasswordColumn) + ' = ?';
    P[N] := OldPassword;
    Inc(N);
  end;
  SetLength(P, N);
  Result := Db.Execute('UPDATE ' + Db.Dialect.Ident(FTable) + ' SET ' + Sets + ' WHERE ' + Where, P) > 0;
  if Result then
    for I := 0 to Length(Pairs) div 2 - 1 do
      if Pairs[I * 2 + 1].IsNull then U.FRow.Put(Pairs[I * 2].S, TObject(nil))
      else U.FRow.Put(Pairs[I * 2].S, Pairs[I * 2 + 1].AsText);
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
function Outlives(U: TAuthenticatable; S: TAuthState): Boolean;
var
  Item: TScope;
begin
  if U.OwnerScope = nil then Exit(True);
  Item := S.OwnerScope;
  while Item <> nil do
  begin
    if Item = U.OwnerScope then Exit(True);
    Item := Item.Parent;
  end;
  Result := False;
end;

procedure TGuard.Accept(User: TAuthenticatable; Event: Boolean);
var
  S: TAuthState;
  Old: TScope;
  P: TUserProvider;
begin
  S := State;
  if (User <> nil) and not Outlives(User, S) then
  begin
    P := Auth.ProviderOf(User);
    Old := SwitchScope(S.OwnerScope);
    try
      User := P.FindById(P.GetAuthIdentifier(User));
    finally
      SwitchScope(Old);
    end;
    if User = nil then raise EAuth.Create('User not saved to the database yet');
  end;
  S.Need(FIndex);
  S.Slots[FIndex].User := User;
  S.Slots[FIndex].Done := True;
  if S.Request = nil then
  begin
    { test: the in-memory requests that follow use this user }
    S.Acting := User;
    S.ActingDone := True;
  end;
  if Event and (User <> nil) then Auth.Fire(aeLogin, User, FName);
end;

function TGuard.User: TAuthenticatable;
var
  S: TAuthState;
  Old: TScope;
begin
  S := State;
  S.Need(FIndex);
  if S.Slots[FIndex].Done then Exit(S.Slots[FIndex].User);
  { before looking: a ViaRequest that reads Auth.User does not loop forever }
  S.Slots[FIndex].Done := True;
  Result := nil;
  if S.ActingDone then Result := S.Acting
  else if S.Request <> nil then
    if S.Request.AssignedUser <> nil then Result := S.Request.AssignedUser
    else
    begin
      Old := SwitchScope(S.OwnerScope);
      try
        try
          Result := Retrieve(S.Request);
        except
          { a database that is down must not become "guest" on the next query }
          S.Slots[FIndex].Done := False;
          raise;
        end;
      finally
        SwitchScope(Old);
      end;
    end;
  S.Slots[FIndex].User := Result;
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
  U: TAuthenticatable;
begin
  U := User();
  if U = nil then Exit('');
  if (FProvider <> nil) and FProvider.Handles(U) then Result := FProvider.GetAuthIdentifier(U)
  else Result := Auth.ProviderOf(U).GetAuthIdentifier(U);
end;

function TGuard.Id: Int64;
var
  S: string;
begin
  S := Key;
  if S = '' then Exit(0);
  if not TryStrToInt64(S, Result) then raise EAuth.Create('The user key is not a number: use Auth.Key');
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
  S: TAuthState;
begin
  S := State;
  S.Need(FIndex);
  Result := S.Slots[FIndex].User <> nil;
end;

function TryCredentials(G: TGuard; const Lookup: TCredentials; const Password: string): TAuthenticatable;
var
  S: TAuthState;
  Old: TScope;
  P: TUserProvider;
  Stored: string;
begin
  P := G.Provider;
  if P = nil then raise EAuth.Create('The guard ' + G.Name + ' has no provider to check passwords');
  S := State;
  S.Need(G.FIndex);
  Old := SwitchScope(S.OwnerScope);
  try
    Result := nil;
    if Lookup <> nil then Result := P.RetrieveByCredentials(Lookup);
    S.Slots[G.FIndex].Attempted := Result;
    if not P.ValidateCredentials(Result, Password) then Exit(nil);
    if (Result <> nil) and ConfigBool('hashing.rehash_on_login', True) then
    begin
      Stored := P.GetAuthPassword(Result);
      { conditional on the old hash: does not undo a password change made at this very moment }
      if Hash.NeedsRehash(Stored) then P.UpdateAttributes(Result, [P.PasswordColumn, Hash.Make(Password)], Stored);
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

function DoAttempt(G: TGuard; const Lookup: TCredentials; const Password: string; Event: Boolean): Boolean;
var
  U: TAuthenticatable;
begin
  U := TryCredentials(G, Lookup, Password);
  Result := U <> nil;
  if Result then G.Accept(U, Event)
  else if Event then Auth.Fire(aeFailed, G.LastAttempted, G.Name);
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

procedure TGuard.Login(U: TAuthenticatable);
begin
  if U = nil then raise EAuth.Create('Login without a user');
  Accept(U, True);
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
  U: TAuthenticatable;
begin
  if FProvider = nil then raise EAuth.Create('The guard ' + FName + ' has no provider');
  U := FProvider.FindById(AId.AsText);
  Result := U <> nil;
  if Result then Accept(U, False);
end;

procedure TGuard.Logout;
var
  U: TAuthenticatable;
  S: TAuthState;
begin
  U := User();
  Accept(nil, False);
  S := State;
  if (S.Request <> nil) and (S.Request.AssignedUser <> nil) then S.Request.SetUser(nil);
  if U <> nil then Auth.Fire(aeLogout, U, FName);
end;

procedure TGuard.SetUser(U: TAuthenticatable);
begin
  Accept(U, False);
end;

procedure TGuard.ForgetUser;
var
  S: TAuthState;
begin
  S := State;
  S.Need(FIndex);
  S.Slots[FIndex].User := nil;
  S.Slots[FIndex].Done := False;
  if S.Request = nil then
  begin
    S.Acting := nil;
    S.ActingDone := False;
  end;
end;

function TGuard.LastAttempted: TAuthenticatable;
var
  S: TAuthState;
begin
  S := State;
  S.Need(FIndex);
  Result := S.Slots[FIndex].Attempted;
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
  U: TAuthenticatable;
  S: TAuthState;
  I: Integer;
begin
  Result := '';
  U := User();
  if U = nil then Exit;
  S := State;
  for I := 0 to High(S.Links) do
    if S.Links[I].User = U then Exit(S.Links[I].Key);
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
  C: TCredentials;
begin
  if not BasicCredentials(Request, UserName, Password) then Exit(nil);
  C := nil;
  SetLength(C, 1);
  C[0].Name := Setting('field', 'email');
  C[0].Value := UserName;
  Result := TryCredentials(Self, C, Password);
end;

function TTokenGuard.Retrieve(Request: TRequest): TAuthenticatable;
var
  Token: string;
  C: TCredentials;
  Hashed: Boolean;
begin
  { header only: in the URL the secret would end up in logs }
  Token := Request.BearerToken;
  if (Token = '') or (Provider = nil) then Exit(nil);
  Hashed := IsTrue(Setting('hash', 'true'));
  if Hashed then Token := Sha256Hex(Token);
  C := nil;
  SetLength(C, 1);
  C[0].Name := Setting('storage_key', 'api_token');
  C[0].Value := Token;
  Result := Provider.RetrieveByCredentials(C);
  { the database comparison ignores case and accents; for a sha256 that makes no difference }
  if (Result <> nil) and not Hashed and not SafeEquals(Provider.GetAttribute(Result, C[0].Name).AsText, Token) then Result := nil;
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

procedure TAuthManager.Extend(const Driver: string; C: TGuardClass);
var
  I: Integer;
begin
  I := DriverIndex(Driver);
  if I < 0 then
  begin
    I := Length(FDrivers);
    SetLength(FDrivers, I + 1);
  end;
  FDrivers[I].Name := Driver;
  FDrivers[I].Cls := C;
  FDrivers[I].Func := nil;
end;

procedure TAuthManager.ViaRequest(const Driver: string; Func: TRequestUserFunc);
begin
  Extend(Driver, TCallbackGuard);
  FDrivers[DriverIndex(Driver)].Func := Func;
end;

procedure TAuthManager.ExtendProvider(const Driver: string; C: TUserProviderClass);
begin
  SetLength(FProviderDrivers, Length(FProviderDrivers) + 1);
  FProviderDrivers[High(FProviderDrivers)].Name := Driver;
  FProviderDrivers[High(FProviderDrivers)].Cls := C;
end;

{ 'auth.guards.api.driver' -> 'api' }
function NameIn(const Key, Prefix: string): string;
begin
  Result := Copy(Key, Length(Prefix) + 1, MaxInt);
  if Pos('.', Result) > 0 then SetLength(Result, Pos('.', Result) - 1);
end;

procedure TAuthManager.Prepare;
var
  S: string;
begin
  Reset;
  for S in Config.Keys('auth.providers.') do Provider(NameIn(S, 'auth.providers.'));
  for S in Config.Keys('auth.guards.') do Guard(NameIn(S, 'auth.guards.'));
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
  Driver, P: string;
  I: Integer;
begin
  { auth:tokens works without any configuration }
  Driver := Config('auth.guards.' + AName + '.driver');
  if (Driver = '') and (AName = 'tokens') then Driver := 'tokens';
  if Driver = '' then raise EAuth.Create('Guard not defined in config/auth.pas: ' + AName);
  I := DriverIndex(Driver);
  if I < 0 then raise EAuth.CreateFmt('Unknown driver in guard %s: %s', [AName, Driver]);
  Result := FDrivers[I].Cls.Create(AName);
  try
    if Result is TCallbackGuard then TCallbackGuard(Result).Func := FDrivers[I].Func;
    P := Config('auth.guards.' + AName + '.provider');
    Result.FRestricted := P <> '';
    if (P <> '') or Config.Has('auth.providers.users.driver') then Result.FProvider := Provider(P);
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
  S: TAuthState;
  N: string;
begin
  if (AName = '') and (CurrentScope <> nil) then
  begin
    S := State;
    if S.Current <> nil then Exit(S.Current);
  end;
  N := AName;
  if N = '' then N := FDefault;
  if FFrozen then
  begin
    Result := FindGuard(N);
    if Result = nil then raise EAuth.Create('Guard not defined in config/auth.pas: ' + N);
    Exit;
  end;
  if N = '' then N := Config('auth.defaults.guard', 'tokens');
  EnterCriticalSection(FLock);
  try
    Result := FindGuard(N);
    if Result = nil then Result := MakeGuard(N);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TAuthManager.HasGuard(const AName: string): Boolean;
begin
  Result := (FindGuard(AName) <> nil) or Config.Has('auth.guards.' + AName + '.driver');
end;

procedure TAuthManager.ShouldUse(G: TGuard);
begin
  State.Current := G;
end;

procedure TAuthManager.ShouldUse(const AName: string);
begin
  ShouldUse(Guard(AName));
end;

function TAuthManager.Provider(const AName: string): TUserProvider;
var
  I: Integer;
  N, Driver: string;
begin
  N := AName;
  if N = '' then N := 'users';
  for I := 0 to High(FProviders) do
    if FProviders[I].FName = N then Exit(FProviders[I]);
  if FFrozen then raise EAuth.Create('Provider not defined in config/auth.pas: ' + N);
  Driver := Config('auth.providers.' + N + '.driver');
  if Driver = '' then raise EAuth.Create('Provider not defined in config/auth.pas: ' + N);
  for I := High(FProviderDrivers) downto 0 do
    if FProviderDrivers[I].Name = Driver then
    begin
      Result := FProviderDrivers[I].Cls.Create(N);
      SetLength(FProviders, Length(FProviders) + 1);
      FProviders[High(FProviders)] := Result;
      Exit;
    end;
  raise EAuth.CreateFmt('Unknown driver in provider %s: %s', [N, Driver]);
end;

function TAuthManager.ProviderOf(U: TAuthenticatable): TUserProvider;
var
  I: Integer;
begin
  if U = nil then raise EAuth.Create('The user is nil');
  for I := 0 to High(FProviders) do
    if FProviders[I].Handles(U) then Exit(FProviders[I]);
  raise EAuth.Create('No provider in config/auth.pas works with ' + U.ClassName);
end;

function TAuthManager.ProviderCount: Integer;
begin
  Result := Length(FProviders);
end;

function TAuthManager.ProviderAt(I: Integer): TUserProvider;
begin
  Result := FProviders[I];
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

procedure TAuthManager.Login(U: TAuthenticatable);
begin
  Guard.Login(U);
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

procedure TAuthManager.SetUser(U: TAuthenticatable);
begin
  Guard.SetUser(U);
end;

procedure TAuthManager.SetCredential(U: TAuthenticatable; Credential: TObject; const AKey: string);
var
  S: TAuthState;
  I: Integer;
begin
  S := State;
  I := 0;
  while (I < Length(S.Links)) and (S.Links[I].User <> U) do Inc(I);
  if I = Length(S.Links) then SetLength(S.Links, I + 1);
  S.Links[I].User := U;
  S.Links[I].Credential := Credential;
  S.Links[I].Key := AKey;
end;

function TAuthManager.CredentialOf(U: TAuthenticatable): TObject;
var
  S: TAuthState;
  I: Integer;
begin
  S := State;
  for I := 0 to High(S.Links) do
    if S.Links[I].User = U then Exit(S.Links[I].Credential);
  Result := nil;
end;

procedure TAuthManager.Fire(Event: TAuthEvent; U: TAuthenticatable; const AGuard: string);
begin
  if AuthEventHook <> nil then AuthEventHook(Event, U, AGuard);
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
  G: TGuard;
begin
  try
    G := Manager.Guard(GuardName);
  except
    on E: EAuth do Exit;
  end;
  if User = nil then G.ForgetUser else G.SetUser(User);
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
