{ Authorization: Gate, policies, Can/Authorize and the can middleware. Register at boot; read-only after that.
  When in doubt the answer is always no: unknown ability, guest or policy without the method. }
unit Clermont.Gate;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils, Clermont.Scope, Clermont.Contracts, Clermont.Container, Clermont.Http, Clermont.Routing, Clermont.Auth.Core;

type
  { programming error (wrong type, unregistered policy): becomes a 500 }
  EGate = class(Exception);

  { Response of a policy. A Boolean works directly:  Result := User.Id = Order.UserId; }
  TAccessResponse = record
  private
    FState: (asUndecided, asAllowed, asDenied);
    FMessage, FCode: string;
    FStatus: Integer;
  public
    class operator := (V: Boolean): TAccessResponse;
    class operator := (const V: TAccessResponse): Boolean;
    class function Allow(const Msg: string = ''; const Code: string = ''): TAccessResponse; static;
    { 403 with this message }
    class function Deny(const Msg: string = ''; const Code: string = ''): TAccessResponse; static;
    class function DenyWithStatus(Status: Integer; const Msg: string = ''; const Code: string = ''): TAccessResponse; static;
    { 404: whoever cannot see it does not even learn that it exists }
    class function DenyAsNotFound(const Msg: string = ''; const Code: string = ''): TAccessResponse; static;
    function Allowed: Boolean;
    function Denied: Boolean;
    { nobody has answered yet (only in Before) }
    function Undecided: Boolean;
    property Message: string read FMessage;
    property Code: string read FCode;
    { 0 = the default, 403 }
    property Status: Integer read FStatus;
    { raises EAuthorization if denied }
    procedure Authorize;
  end;

  { 403 as JSON, or the requested status }
  EAuthorization = class(EHttp)
  public
    Access: TAccessResponse;
    constructor Create(const AAccess: TAccessResponse; const NotFoundText: string = '');
  end;

  { argument of an ability: model, class, text or number }
  TGateArg = record
    Obj: TObject;
    Cls: TClass;
    Text: string;
    Int: Int64;
    class operator := (V: TObject): TGateArg;
    class operator := (V: TClass): TGateArg;
    class operator := (V: Int64): TGateArg;
    class operator := (const V: string): TGateArg;
    class operator := (V: Boolean): TGateArg;
  end;
  TGateArgs = array of TGateArg;

  TPolicyBase = class(TInjectable)
  private
    FList: array of record Name: string; Code: CodePointer; Kind: Integer; end;
  protected
    procedure AddMethod(const Name: string; Code, Base: CodePointer; Kind: Integer);
    procedure WrongArgument(const What: string);
    class function Allow(const Msg: string = ''; const Code: string = ''): TAccessResponse;
    class function Deny(const Msg: string = ''; const Code: string = ''): TAccessResponse;
    class function DenyWithStatus(Status: Integer; const Msg: string = ''; const Code: string = ''): TAccessResponse;
    class function DenyAsNotFound(const Msg: string = ''; const Code: string = ''): TAccessResponse;
  public
    { True: the ability is also checked for guests, with User = nil }
    function AllowsGuests(const Ability: string): Boolean; virtual;
    { ---- used by Gate ---- }
    class function ModelClass: TClass; virtual; abstract;
    procedure Describe; virtual; abstract;
    procedure CallBefore(User: TObject; const Ability: string; var Access: TAccessResponse); virtual; abstract;
    function CallMethod(const Code: CodePointer; Kind: Integer; User: TObject; const Args: TGateArgs): TAccessResponse; virtual; abstract;
  end;
  TPolicyClass = class of TPolicyBase;

  { TOrderPolicy = class(TPolicy<TUser, TOrder>). Override only what the application allows: everything else is denied.
    One instance per check, created by the container: published properties are injected }
  generic TPolicy<TUser, TModel: TObject> = class(TPolicyBase)
  public
    type
      TUserMethod = function(User: TUser): TAccessResponse of object;
      TModelMethod = function(User: TUser; Model: TModel): TAccessResponse of object;
      { Args[0] is the model itself; the extras start at 1 }
      TArgsMethod = function(User: TUser; Model: TModel; const Args: TGateArgs): TAccessResponse of object;
    { Before any method of this policy: if User.Admin then Access := True. If you leave Access alone, the check goes on }
    procedure Before(User: TUser; const Ability: string; var Access: TAccessResponse); virtual;
    function ViewAny(User: TUser): TAccessResponse; virtual;
    function View(User: TUser; Model: TModel): TAccessResponse; virtual;
    { 'create' ability }
    function New(User: TUser): TAccessResponse; virtual;
    function Update(User: TUser; Model: TModel): TAccessResponse; virtual;
    function Delete(User: TUser; Model: TModel): TAccessResponse; virtual;
    function Restore(User: TUser; Model: TModel): TAccessResponse; virtual;
    function ForceDelete(User: TUser; Model: TModel): TAccessResponse; virtual;
    { register your own abilities here: Ability('publish', Publish) }
    procedure Abilities; virtual;
    procedure Ability(const Name: string; Method: TUserMethod); overload;
    procedure Ability(const Name: string; Method: TModelMethod); overload;
    procedure Ability(const Name: string; Method: TArgsMethod); overload;
    class function ModelClass: TClass; override;
    procedure Describe; override;
    procedure CallBefore(User: TObject; const AAbility: string; var Access: TAccessResponse); override;
    function CallMethod(const Code: CodePointer; Kind: Integer; User: TObject; const Args: TGateArgs): TAccessResponse; override;
  end;

  TGateFunc = function(User: TAuthenticatable): Boolean;
  TGateArgsFunc = function(User: TAuthenticatable; const Args: TGateArgs): TAccessResponse;
  generic TGateFunc1<U> = function(User: U): Boolean;
  generic TGateFunc2<U, M> = function(User: U; Model: M): Boolean;
  generic TGateAccess1<U> = function(User: U): TAccessResponse;
  generic TGateAccess2<U, M> = function(User: U; Model: M): TAccessResponse;

  { change Access to decide; if you leave it alone, the check goes on }
  TGateBefore = procedure(User: TAuthenticatable; const Ability: string; const Args: TGateArgs; var Access: TAccessResponse);
  { once decided, Access no longer changes }
  TGateAfter = procedure(User: TAuthenticatable; const Ability: string; const Args: TGateArgs; const Access: TAccessResponse);

  TGateAbility = class
  private
    FName: string;
    FCode: CodePointer;
    FKind: Integer;
    FUser, FModel: TClass;
    FGuests: Boolean;
  public
    { also checks for guests, with User = nil }
    function AllowGuests: TGateAbility;
  end;

  { The checks, the same in Gate and in Gate.ForUser(U) }
  TGateChecker = class(TManaged)
  protected
    function Who: TAuthenticatable; virtual; abstract;
  public
    function Inspect(const Ability: string): TAccessResponse; overload;
    function Inspect(const Ability: string; Model: TObject): TAccessResponse; overload;
    { action with no record yet: Gate.Allows('create', TOrder) }
    function Inspect(const Ability: string; Model: TClass): TAccessResponse; overload;
    { with extra data: Gate.Allows('move', [Order, 5]) }
    function Inspect(const Ability: string; const Args: array of TGateArg): TAccessResponse; overload;
    function Allows(const Ability: string): Boolean; overload;
    function Allows(const Ability: string; Model: TObject): Boolean; overload;
    function Allows(const Ability: string; Model: TClass): Boolean; overload;
    function Allows(const Ability: string; const Args: array of TGateArg): Boolean; overload;
    function Denies(const Ability: string): Boolean; overload;
    function Denies(const Ability: string; Model: TObject): Boolean; overload;
    function Denies(const Ability: string; Model: TClass): Boolean; overload;
    function Denies(const Ability: string; const Args: array of TGateArg): Boolean; overload;
    { raises 403 (or the status of the response) if denied }
    procedure Authorize(const Ability: string); overload;
    procedure Authorize(const Ability: string; Model: TObject); overload;
    procedure Authorize(const Ability: string; Model: TClass); overload;
    procedure Authorize(const Ability: string; const Args: array of TGateArg); overload;
    { at least one / all / none: Gate.Any(['update', 'delete'], [Order]) }
    function Any(const Abilities: array of string; const Args: array of TGateArg): Boolean;
    function Check(const Abilities: array of string; const Args: array of TGateArg): Boolean;
    function None(const Abilities: array of string; const Args: array of TGateArg): Boolean;
  end;

  TPolicyEntry = class
  private
    FModel: TClass;
    FPolicy: TPolicyClass;
    FMethods: array of record Name: string; Code: CodePointer; Kind: Integer; end;
    function Find(const Ability: string): Integer;
  end;

  TGate = class(TGateChecker)
  private
    FAbilities: array of TGateAbility;
    FPolicies: array of TPolicyEntry;
    FBefore: array of TGateBefore;
    FAfter: array of TGateAfter;
    function FindAbility(const Name: string): TGateAbility;
    function FindPolicy(C: TClass): TPolicyEntry;
    procedure CallAbility(A: TGateAbility; User: TAuthenticatable; const Args: TGateArgs; var Access: TAccessResponse);
  protected
    function Who: TAuthenticatable; override;
  public
    destructor Destroy; override;
    { ---- registration (boot) ---- }
    { used by the generic versions }
    function Add(const Ability: string; Code: CodePointer; Kind: Integer; UserClass, Model: TClass): TGateAbility;
    { function ViewReport(User: TAuthenticatable): Boolean }
    function Define(const Ability: string; Func: TGateFunc): TGateAbility; overload;
    function Define(const Ability: string; Func: TGateArgsFunc): TGateAbility; overload;
    { Gate.Define<TUser>('view-report', ViewReport) }
    generic function Define<U: TObject>(const Ability: string; Func: specialize TGateFunc1<U>): TGateAbility; overload;
    { Gate.Define<TUser, TOrder>('edit', CanEdit) }
    generic function Define<U, M: TObject>(const Ability: string; Func: specialize TGateFunc2<U, M>): TGateAbility; overload;
    { the same, with functions that return TAccessResponse }
    generic function DefineAccess<U: TObject>(const Ability: string; Func: specialize TGateAccess1<U>): TGateAbility; overload;
    generic function DefineAccess<U, M: TObject>(const Ability: string; Func: specialize TGateAccess2<U, M>): TGateAbility; overload;
    { Gate.Policy(TOrder, TOrderPolicy). Also applies to child classes of TOrder }
    procedure Policy(Model: TClass; P: TPolicyClass);
    { authenticated users only, before and after everything }
    procedure Before(Proc: TGateBefore);
    procedure After(Proc: TGateAfter);
    { removes everything (tests) }
    procedure Reset;

    function Has(const Ability: string): Boolean;
    function PolicyFor(C: TClass): TPolicyClass;
    { model class named in a middleware: 'can:create,TOrder' }
    function ModelByName(const AClassName: string): TClass;
    { the same questions for another user. Needs a scope }
    function ForUser(U: TAuthenticatable): TGateChecker;
    procedure AllowIf(Condition: Boolean; const Msg: string = '');
    procedure DenyIf(Condition: Boolean; const Msg: string = '');
    { the check itself; the result is never Undecided }
    function Evaluate(User: TAuthenticatable; const Ability: string; const Args: TGateArgs): TAccessResponse;
  end;

  { In the controller: Authorize('update', Order) }
  TControllerAuthorization = class helper for TController
    procedure Authorize(const Ability: string); overload;
    procedure Authorize(const Ability: string; Model: TObject); overload;
    procedure Authorize(const Ability: string; Model: TClass); overload;
    procedure Authorize(const Ability: string; const Args: array of TGateArg); overload;
  end;

  { 'can:update,order': the model already bound to the route. 'can:create,TOrder': the class }
  TAuthorizeMiddleware = class(TBeforeMiddleware)
  public
    class function Before(Request: TRequest; const Params: TStringArray): TResponse; override;
  end;

function Gate: TGate;
{ in the initialization of the policy unit: the policy itself says which model it is for }
procedure RegisterPolicy(P: TPolicyClass);

implementation

uses
  Clermont.Lang, Clermont.Json, Clermont.Validation;

const
  { function shapes; policies use the first three }
  gkUser = 1;
  gkModel = 2;
  gkArgs = 3;
  gkBool = 10;
  gkBoolModel = 11;

type
  TUserGate = class(TGateChecker)
  protected
    FUser: TAuthenticatable;
    function Who: TAuthenticatable; override;
  end;

  { an object is a pointer: one signature works for any class }
  TBool1 = function(User: TObject): Boolean;
  TBool2 = function(User, Model: TObject): Boolean;
  TAccess1 = function(User: TObject): TAccessResponse;
  TAccess2 = function(User, Model: TObject): TAccessResponse;

var
  Instance: TGate;

function Gate: TGate;
begin
  Result := Instance;
end;

procedure RegisterPolicy(P: TPolicyClass);
begin
  Instance.Policy(P.ModelClass, P);
end;

{ ---------- TAccessResponse ---------- }

class operator TAccessResponse.:= (V: Boolean): TAccessResponse;
begin
  if V then Result := Allow else Result := Deny;
end;

class operator TAccessResponse.:= (const V: TAccessResponse): Boolean;
begin
  Result := V.FState = asAllowed;
end;

class function TAccessResponse.Allow(const Msg: string; const Code: string): TAccessResponse;
begin
  Result.FState := asAllowed;
  Result.FMessage := Msg;
  Result.FCode := Code;
  Result.FStatus := 0;
end;

class function TAccessResponse.Deny(const Msg: string; const Code: string): TAccessResponse;
begin
  Result.FState := asDenied;
  Result.FMessage := Msg;
  Result.FCode := Code;
  Result.FStatus := 0;
end;

class function TAccessResponse.DenyWithStatus(Status: Integer; const Msg: string; const Code: string): TAccessResponse;
begin
  Result := Deny(Msg, Code);
  Result.FStatus := Status;
end;

class function TAccessResponse.DenyAsNotFound(const Msg: string; const Code: string): TAccessResponse;
begin
  Result := DenyWithStatus(404, Msg, Code);
end;

function TAccessResponse.Allowed: Boolean;
begin
  Result := FState = asAllowed;
end;

function TAccessResponse.Denied: Boolean;
begin
  Result := FState <> asAllowed;
end;

function TAccessResponse.Undecided: Boolean;
begin
  Result := FState = asUndecided;
end;

procedure TAccessResponse.Authorize;
begin
  if Denied then raise EAuthorization.Create(Self);
end;

constructor EAuthorization.Create(const AAccess: TAccessResponse; const NotFoundText: string);
var
  St: Integer;
  S: string;
begin
  Access := AAccess;
  St := AAccess.FStatus;
  if St = 0 then St := 403;
  S := AAccess.FMessage;
  if (S = '') and (St = 404) then S := NotFoundText;
  if S = '' then S := StatusMessage(St);
  inherited Create(St, S);
end;

{ ---------- TGateArg ---------- }

class operator TGateArg.:= (V: TObject): TGateArg;
begin
  Result := Default(TGateArg);
  Result.Obj := V;
end;

class operator TGateArg.:= (V: TClass): TGateArg;
begin
  Result := Default(TGateArg);
  Result.Cls := V;
end;

class operator TGateArg.:= (V: Int64): TGateArg;
begin
  Result := Default(TGateArg);
  Result.Int := V;
  Result.Text := IntToStr(V);
end;

class operator TGateArg.:= (const V: string): TGateArg;
begin
  Result := Default(TGateArg);
  Result.Text := V;
  Result.Int := StrToInt64Def(V, 0);
end;

class operator TGateArg.:= (V: Boolean): TGateArg;
begin
  Result := Default(TGateArg);
  Result.Int := Ord(V);
  Result.Text := IntToStr(Ord(V));
end;

{ ---------- TPolicyBase ---------- }

{ 'force-delete', 'forceDelete' and 'ForceDelete' are the same thing }
function SameAbility(const A, B: string): Boolean;
var
  I, J: Integer;
begin
  I := 1;
  J := 1;
  repeat
    while (I <= Length(A)) and (A[I] in ['-', '_']) do Inc(I);
    while (J <= Length(B)) and (B[J] in ['-', '_']) do Inc(J);
    if (I > Length(A)) or (J > Length(B)) then Exit((I > Length(A)) and (J > Length(B)));
    if UpCase(A[I]) <> UpCase(B[J]) then Exit(False);
    Inc(I);
    Inc(J);
  until False;
end;

procedure TPolicyBase.AddMethod(const Name: string; Code, Base: CodePointer; Kind: Integer);
begin
  { not overridden: the policy does not have this method }
  if Code = Base then Exit;
  SetLength(FList, Length(FList) + 1);
  FList[High(FList)].Name := Name;
  FList[High(FList)].Code := Code;
  FList[High(FList)].Kind := Kind;
end;

procedure TPolicyBase.WrongArgument(const What: string);
begin
  raise EGate.CreateFmt('%s: %s', [ClassName, What]);
end;

function TPolicyBase.AllowsGuests(const Ability: string): Boolean;
begin
  Result := False;
end;

class function TPolicyBase.Allow(const Msg: string; const Code: string): TAccessResponse;
begin
  Result := TAccessResponse.Allow(Msg, Code);
end;

class function TPolicyBase.Deny(const Msg: string; const Code: string): TAccessResponse;
begin
  Result := TAccessResponse.Deny(Msg, Code);
end;

class function TPolicyBase.DenyWithStatus(Status: Integer; const Msg: string; const Code: string): TAccessResponse;
begin
  Result := TAccessResponse.DenyWithStatus(Status, Msg, Code);
end;

class function TPolicyBase.DenyAsNotFound(const Msg: string; const Code: string): TAccessResponse;
begin
  Result := TAccessResponse.DenyAsNotFound(Msg, Code);
end;

{ ---------- TPolicy ---------- }

procedure TPolicy.Before(User: TUser; const Ability: string; var Access: TAccessResponse);
begin
end;

function TPolicy.ViewAny(User: TUser): TAccessResponse;
begin
  Result := False;
end;

function TPolicy.View(User: TUser; Model: TModel): TAccessResponse;
begin
  Result := False;
end;

function TPolicy.New(User: TUser): TAccessResponse;
begin
  Result := False;
end;

function TPolicy.Update(User: TUser; Model: TModel): TAccessResponse;
begin
  Result := False;
end;

function TPolicy.Delete(User: TUser; Model: TModel): TAccessResponse;
begin
  Result := False;
end;

function TPolicy.Restore(User: TUser; Model: TModel): TAccessResponse;
begin
  Result := False;
end;

function TPolicy.ForceDelete(User: TUser; Model: TModel): TAccessResponse;
begin
  Result := False;
end;

procedure TPolicy.Abilities;
begin
end;

procedure TPolicy.Ability(const Name: string; Method: TUserMethod);
begin
  AddMethod(Name, TMethod(Method).Code, nil, 1);
end;

procedure TPolicy.Ability(const Name: string; Method: TModelMethod);
begin
  AddMethod(Name, TMethod(Method).Code, nil, 2);
end;

procedure TPolicy.Ability(const Name: string; Method: TArgsMethod);
begin
  AddMethod(Name, TMethod(Method).Code, nil, 3);
end;

class function TPolicy.ModelClass: TClass;
begin
  Result := TModel;
end;

procedure TPolicy.Describe;
var
  U: TUserMethod;
  M: TModelMethod;
begin
  U := @ViewAny; AddMethod('viewAny', TMethod(U).Code, CodePointer(@TPolicy.ViewAny), 1);
  M := @View; AddMethod('view', TMethod(M).Code, CodePointer(@TPolicy.View), 2);
  U := @New; AddMethod('create', TMethod(U).Code, CodePointer(@TPolicy.New), 1);
  M := @Update; AddMethod('update', TMethod(M).Code, CodePointer(@TPolicy.Update), 2);
  M := @Delete; AddMethod('delete', TMethod(M).Code, CodePointer(@TPolicy.Delete), 2);
  M := @Restore; AddMethod('restore', TMethod(M).Code, CodePointer(@TPolicy.Restore), 2);
  M := @ForceDelete; AddMethod('forceDelete', TMethod(M).Code, CodePointer(@TPolicy.ForceDelete), 2);
  Abilities;
end;

procedure TPolicy.CallBefore(User: TObject; const AAbility: string; var Access: TAccessResponse);
begin
  if (User <> nil) and not (User is TUser) then WrongArgument('expected another user type, got ' + User.ClassName);
  Before(TUser(User), AAbility, Access);
end;

function TPolicy.CallMethod(const Code: CodePointer; Kind: Integer; User: TObject; const Args: TGateArgs): TAccessResponse;
var
  M: TMethod;
begin
  if (User <> nil) and not (User is TUser) then WrongArgument('expected another user type, got ' + User.ClassName);
  M.Code := Code;
  M.Data := Self;
  if Kind = 1 then Exit(TUserMethod(M)(TUser(User)));
  if (Args = nil) or (Args[0].Obj = nil) then WrongArgument('this ability needs the object, not just the class');
  if not (Args[0].Obj is TModel) then WrongArgument('object of another class: ' + Args[0].Obj.ClassName);
  if Kind = 2 then Result := TModelMethod(M)(TUser(User), TModel(Args[0].Obj))
  else Result := TArgsMethod(M)(TUser(User), TModel(Args[0].Obj), Args);
end;

{ ---------- TGateChecker ---------- }

function OneArg(const V: TGateArg): TGateArgs;
begin
  Result := nil;
  SetLength(Result, 1);
  Result[0] := V;
end;

function CopyArgs(const A: array of TGateArg): TGateArgs;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(A));
  for I := 0 to High(A) do Result[I] := A[I];
end;

{ A 404 from here must match the one for a record that does not exist, or it gives away that the record exists }
function NotFoundText(const Args: TGateArgs): string;
var
  R: TRequest;
  Param, Value: string;
begin
  Result := '';
  if (Args = nil) or not (Args[0].Obj is TBindable) then Exit;
  Value := '';
  R := CurrentRequest;
  if (R <> nil) and (R.CurrentRoute <> nil) then
    for Param in R.CurrentRoute.ParamNames do
      if R.BoundModel(Param) = Args[0].Obj then Value := R.Route(Param);
  if Value = '' then Value := TBindable(Args[0].Obj).GetRouteKey;
  Result := Trans('http.model_not_found', ['model', Copy(Args[0].Obj.ClassName, 2, MaxInt), 'id', Value]);
end;

procedure Require(User: TAuthenticatable; const Ability: string; const Args: TGateArgs);
var
  R: TAccessResponse;
begin
  R := Instance.Evaluate(User, Ability, Args);
  if R.Denied then raise EAuthorization.Create(R, NotFoundText(Args));
end;

function TGateChecker.Inspect(const Ability: string): TAccessResponse;
begin
  Result := Instance.Evaluate(Who, Ability, nil);
end;

function TGateChecker.Inspect(const Ability: string; Model: TObject): TAccessResponse;
begin
  Result := Instance.Evaluate(Who, Ability, OneArg(Model));
end;

function TGateChecker.Inspect(const Ability: string; Model: TClass): TAccessResponse;
begin
  Result := Instance.Evaluate(Who, Ability, OneArg(Model));
end;

function TGateChecker.Inspect(const Ability: string; const Args: array of TGateArg): TAccessResponse;
begin
  Result := Instance.Evaluate(Who, Ability, CopyArgs(Args));
end;

function TGateChecker.Allows(const Ability: string): Boolean;
begin
  Result := Inspect(Ability).Allowed;
end;

function TGateChecker.Allows(const Ability: string; Model: TObject): Boolean;
begin
  Result := Inspect(Ability, Model).Allowed;
end;

function TGateChecker.Allows(const Ability: string; Model: TClass): Boolean;
begin
  Result := Inspect(Ability, Model).Allowed;
end;

function TGateChecker.Allows(const Ability: string; const Args: array of TGateArg): Boolean;
begin
  Result := Inspect(Ability, Args).Allowed;
end;

function TGateChecker.Denies(const Ability: string): Boolean;
begin
  Result := not Allows(Ability);
end;

function TGateChecker.Denies(const Ability: string; Model: TObject): Boolean;
begin
  Result := not Allows(Ability, Model);
end;

function TGateChecker.Denies(const Ability: string; Model: TClass): Boolean;
begin
  Result := not Allows(Ability, Model);
end;

function TGateChecker.Denies(const Ability: string; const Args: array of TGateArg): Boolean;
begin
  Result := not Allows(Ability, Args);
end;

procedure TGateChecker.Authorize(const Ability: string);
begin
  Require(Who, Ability, nil);
end;

procedure TGateChecker.Authorize(const Ability: string; Model: TObject);
begin
  Require(Who, Ability, OneArg(Model));
end;

procedure TGateChecker.Authorize(const Ability: string; Model: TClass);
begin
  Require(Who, Ability, OneArg(Model));
end;

procedure TGateChecker.Authorize(const Ability: string; const Args: array of TGateArg);
begin
  Require(Who, Ability, CopyArgs(Args));
end;

function TGateChecker.Any(const Abilities: array of string; const Args: array of TGateArg): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Abilities) do
    if Allows(Abilities[I], Args) then Exit(True);
  Result := False;
end;

function TGateChecker.Check(const Abilities: array of string; const Args: array of TGateArg): Boolean;
var
  I: Integer;
begin
  { an empty list authorizes nothing }
  Result := Length(Abilities) > 0;
  for I := 0 to High(Abilities) do
    if Denies(Abilities[I], Args) then Exit(False);
end;

function TGateChecker.None(const Abilities: array of string; const Args: array of TGateArg): Boolean;
begin
  Result := not Any(Abilities, Args);
end;

function TUserGate.Who: TAuthenticatable;
begin
  Result := FUser;
end;

{ ---------- TGate ---------- }

function TGateAbility.AllowGuests: TGateAbility;
begin
  FGuests := True;
  Result := Self;
end;

function TPolicyEntry.Find(const Ability: string): Integer;
begin
  Result := High(FMethods);
  while (Result >= 0) and not SameAbility(FMethods[Result].Name, Ability) do Dec(Result);
end;

destructor TGate.Destroy;
begin
  Reset;
  inherited Destroy;
end;

procedure TGate.Reset;
var
  I: Integer;
begin
  for I := 0 to High(FAbilities) do FAbilities[I].Free;
  FAbilities := nil;
  for I := 0 to High(FPolicies) do FPolicies[I].Free;
  FPolicies := nil;
  FBefore := nil;
  FAfter := nil;
end;

function TGate.Who: TAuthenticatable;
begin
  Result := Auth.User();
end;

function TGate.FindAbility(const Name: string): TGateAbility;
var
  I: Integer;
begin
  for I := 0 to High(FAbilities) do
    if FAbilities[I].FName = Name then Exit(FAbilities[I]);
  Result := nil;
end;

{ the class itself or its nearest ancestor that has a policy }
function TGate.FindPolicy(C: TClass): TPolicyEntry;
var
  I: Integer;
begin
  while C <> nil do
  begin
    for I := 0 to High(FPolicies) do
      if FPolicies[I].FModel = C then Exit(FPolicies[I]);
    C := C.ClassParent;
  end;
  Result := nil;
end;

function TGate.Add(const Ability: string; Code: CodePointer; Kind: Integer; UserClass, Model: TClass): TGateAbility;
begin
  if Code = nil then raise EGate.Create('Gate.Define without a function: ' + Ability);
  Result := FindAbility(Ability);
  if Result = nil then
  begin
    Result := TGateAbility.Create;
    SetLength(FAbilities, Length(FAbilities) + 1);
    FAbilities[High(FAbilities)] := Result;
  end;
  Result.FName := Ability;
  Result.FCode := Code;
  Result.FKind := Kind;
  Result.FUser := UserClass;
  Result.FModel := Model;
  Result.FGuests := False;
end;

function TGate.Define(const Ability: string; Func: TGateFunc): TGateAbility;
begin
  Result := Add(Ability, CodePointer(Func), gkBool, TAuthenticatable, nil);
end;

function TGate.Define(const Ability: string; Func: TGateArgsFunc): TGateAbility;
begin
  Result := Add(Ability, CodePointer(Func), gkArgs, TAuthenticatable, nil);
end;

generic function TGate.Define<U>(const Ability: string; Func: specialize TGateFunc1<U>): TGateAbility;
begin
  Result := Add(Ability, CodePointer(Func), 10, U, nil);
end;

generic function TGate.Define<U, M>(const Ability: string; Func: specialize TGateFunc2<U, M>): TGateAbility;
begin
  Result := Add(Ability, CodePointer(Func), 11, U, M);
end;

generic function TGate.DefineAccess<U>(const Ability: string; Func: specialize TGateAccess1<U>): TGateAbility;
begin
  Result := Add(Ability, CodePointer(Func), 1, U, nil);
end;

generic function TGate.DefineAccess<U, M>(const Ability: string; Func: specialize TGateAccess2<U, M>): TGateAbility;
begin
  Result := Add(Ability, CodePointer(Func), 2, U, M);
end;

procedure TGate.Policy(Model: TClass; P: TPolicyClass);
var
  E: TPolicyEntry;
  Sample: TPolicyBase;
  I: Integer;
  Old: TScope;
begin
  if not Model.InheritsFrom(P.ModelClass) then
    raise EGate.CreateFmt('%s is a policy for %s, not for %s', [P.ClassName, P.ModelClass.ClassName, Model.ClassName]);
  E := nil;
  for I := 0 to High(FPolicies) do
    if FPolicies[I].FModel = Model then E := FPolicies[I];
  if E = nil then
  begin
    E := TPolicyEntry.Create;
    SetLength(FPolicies, Length(FPolicies) + 1);
    FPolicies[High(FPolicies)] := E;
  end;
  E.FModel := Model;
  E.FPolicy := P;
  { just to find out which methods exist }
  Old := SwitchScope(nil);
  try
    Sample := P.Create;
    try
      Sample.Describe;
      SetLength(E.FMethods, Length(Sample.FList));
      for I := 0 to High(Sample.FList) do
      begin
        E.FMethods[I].Name := Sample.FList[I].Name;
        E.FMethods[I].Code := Sample.FList[I].Code;
        E.FMethods[I].Kind := Sample.FList[I].Kind;
      end;
    finally
      Sample.Free;
    end;
  finally
    SwitchScope(Old);
  end;
end;

procedure TGate.Before(Proc: TGateBefore);
begin
  SetLength(FBefore, Length(FBefore) + 1);
  FBefore[High(FBefore)] := Proc;
end;

procedure TGate.After(Proc: TGateAfter);
begin
  SetLength(FAfter, Length(FAfter) + 1);
  FAfter[High(FAfter)] := Proc;
end;

function TGate.Has(const Ability: string): Boolean;
begin
  Result := FindAbility(Ability) <> nil;
end;

function TGate.PolicyFor(C: TClass): TPolicyClass;
var
  E: TPolicyEntry;
begin
  E := FindPolicy(C);
  if E = nil then Result := nil else Result := E.FPolicy;
end;

function TGate.ModelByName(const AClassName: string): TClass;
var
  I: Integer;
begin
  for I := 0 to High(FPolicies) do
    if FPolicies[I].FModel.ClassNameIs(AClassName) then Exit(FPolicies[I].FModel);
  { no policy of its own: FindPolicy uses the one from the parent class }
  Result := Middlewares.ModelByName(AClassName);
end;

function TGate.ForUser(U: TAuthenticatable): TGateChecker;
var
  G: TUserGate;
begin
  Scope;
  G := TUserGate.Create;
  G.FUser := U;
  Result := G;
end;

procedure TGate.AllowIf(Condition: Boolean; const Msg: string);
begin
  if not Condition then raise EAuthorization.Create(TAccessResponse.Deny(Msg));
end;

procedure TGate.DenyIf(Condition: Boolean; const Msg: string);
begin
  if Condition then raise EAuthorization.Create(TAccessResponse.Deny(Msg));
end;

procedure TGate.CallAbility(A: TGateAbility; User: TAuthenticatable; const Args: TGateArgs; var Access: TAccessResponse);
var
  Model: TObject;
begin
  if (User = nil) and not A.FGuests then Exit;
  if (User <> nil) and not (User is A.FUser) then
    raise EGate.CreateFmt('Gate %s expects %s, the user is %s', [A.FName, A.FUser.ClassName, User.ClassName]);
  Model := nil;
  if A.FModel <> nil then
  begin
    if Args <> nil then Model := Args[0].Obj;
    if not (Model is A.FModel) then raise EGate.CreateFmt('Gate %s needs a %s object', [A.FName, A.FModel.ClassName]);
  end;
  case A.FKind of
    gkUser: Access := TAccess1(A.FCode)(User);
    gkModel: Access := TAccess2(A.FCode)(User, Model);
    gkArgs: Access := TGateArgsFunc(A.FCode)(User, Args);
    gkBool: Access := TBool1(A.FCode)(User);
    gkBoolModel: Access := TBool2(A.FCode)(User, Model);
  end;
end;

function TGate.Evaluate(User: TAuthenticatable; const Ability: string; const Args: TGateArgs): TAccessResponse;
var
  Access: TAccessResponse;
  E: TPolicyEntry;
  A: TGateAbility;
  P: TPolicyBase;
  C: TClass;
  I, M: Integer;
begin
  Access := Default(TAccessResponse);
  try
    if User <> nil then
      for I := 0 to High(FBefore) do
      begin
        FBefore[I](User, Ability, Args, Access);
        if not Access.Undecided then Break;
      end;

    if Access.Undecided then
    begin
      M := -1;
      E := nil;
      if Args <> nil then
      begin
        C := Args[0].Cls;
        if Args[0].Obj <> nil then C := Args[0].Obj.ClassType;
        E := FindPolicy(C);
        if E <> nil then M := E.Find(Ability);
      end;
      if M >= 0 then
      begin
        Scope;
        P := TPolicyBase(Container.MakeClass(E.FPolicy));
        if (User <> nil) or P.AllowsGuests(Ability) then
        begin
          if User <> nil then P.CallBefore(User, Ability, Access);
          if Access.Undecided then Access := P.CallMethod(E.FMethods[M].Code, E.FMethods[M].Kind, User, Args);
        end;
      end
      else
      begin
        A := FindAbility(Ability);
        if A <> nil then CallAbility(A, User, Args, Access);
      end;
    end;
  except
    { a policy can call Gate.Authorize }
    on X: EAuthorization do Access := X.Access;
  end;
  if Access.Undecided then Access := TAccessResponse.Deny;
  if User <> nil then
    for I := 0 to High(FAfter) do FAfter[I](User, Ability, Args, Access);
  Result := Access;
end;

{ ---------- controller and middleware ---------- }

procedure TControllerAuthorization.Authorize(const Ability: string);
begin
  Instance.Authorize(Ability);
end;

procedure TControllerAuthorization.Authorize(const Ability: string; Model: TObject);
begin
  Instance.Authorize(Ability, Model);
end;

procedure TControllerAuthorization.Authorize(const Ability: string; Model: TClass);
begin
  Instance.Authorize(Ability, Model);
end;

procedure TControllerAuthorization.Authorize(const Ability: string; const Args: array of TGateArg);
begin
  Instance.Authorize(Ability, Args);
end;

class function TAuthorizeMiddleware.Before(Request: TRequest; const Params: TStringArray): TResponse;
var
  List: TGateArgs;
  I: Integer;
  Name, Known: string;
  C: TClass;
  M: TBindable;
  Found: Boolean;
begin
  Result := nil;
  if Params = nil then raise EGate.Create('can middleware without an ability: can:update,order');
  List := nil;
  SetLength(List, Length(Params) - 1);
  for I := 1 to High(Params) do
  begin
    Name := Trim(Params[I]);
    C := Instance.ModelByName(Name);
    if C <> nil then
    begin
      List[I - 1] := C;
      Continue;
    end;
    Found := False;
    for Known in Request.CurrentRoute.ParamNames do Found := Found or (Known = Name);
    if not Found then
      raise EGate.CreateFmt('can:%s,%s: not a route parameter or a model with a policy', [Params[0], Name]);
    M := Request.BoundModel(Name);
    if M <> nil then List[I - 1] := M else List[I - 1] := Request.Route(Name);
  end;
  Require(Request.User(), Params[0], List);
end;

{ 'can:update,TOrder' rule: authorizes with the class and the field value in Args[1] }
function CanRule(const Attribute: string; Value: TJson; const Params: TStringArray): Boolean;
var
  Args: TGateArgs;
  C: TClass;
begin
  if (Params = nil) or (Value = nil) or (Value.Kind in [jkObject, jkArray, jkNull]) then Exit(False);
  Args := nil;
  if Length(Params) > 1 then
  begin
    C := Instance.ModelByName(Params[1]);
    if C = nil then raise EGate.Create('can rule: model without a policy: ' + Params[1]);
    SetLength(Args, 2);
    Args[0] := C;
  end
  else
    SetLength(Args, 1);
  Args[High(Args)] := Value.AsString;
  Result := Instance.Evaluate(Auth.User(), Params[0], Args).Allowed;
end;

procedure MakeInstance;
var
  Old: TScope;
begin
  Old := SwitchScope(nil);
  try
    Instance := TGate.Create;
  finally
    SwitchScope(Old);
  end;
end;

initialization
  MakeInstance;
  Validator.Extend('can', @CanRule);

finalization
  FreeAndNil(Instance);

end.
