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
    class operator := (Flag: Boolean): TAccessResponse;
    class operator := (const Access: TAccessResponse): Boolean;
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
    class operator := (Instance: TObject): TGateArg;
    class operator := (ClassRef: TClass): TGateArg;
    class operator := (Value: Int64): TGateArg;
    class operator := (const Value: string): TGateArg;
    class operator := (Flag: Boolean): TGateArg;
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

  { The checks, the same in Gate and in Gate.ForUser(User) }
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
    function FindPolicy(Parent: TClass): TPolicyEntry;
    procedure CallAbility(GateAbility: TGateAbility; User: TAuthenticatable; const Args: TGateArgs; var Access: TAccessResponse);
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
    procedure Policy(Model: TClass; APolicy: TPolicyClass);
    { authenticated users only, before and after everything }
    procedure Before(Proc: TGateBefore);
    procedure After(Proc: TGateAfter);
    { removes everything (tests) }
    procedure Reset;

    function Has(const Ability: string): Boolean;
    function PolicyFor(ClassRef: TClass): TPolicyClass;
    { model class named in a middleware: 'can:create,TOrder' }
    function ModelByName(const AClassName: string): TClass;
    { the same questions for another user. Needs a scope }
    function ForUser(User: TAuthenticatable): TGateChecker;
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
procedure RegisterPolicy(Policy: TPolicyClass);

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

procedure RegisterPolicy(Policy: TPolicyClass);
begin
  Instance.Policy(Policy.ModelClass, Policy);
end;

{ ---------- TAccessResponse ---------- }

class operator TAccessResponse.:= (Flag: Boolean): TAccessResponse;
begin
  if Flag then Result := Allow else Result := Deny;
end;

class operator TAccessResponse.:= (const Access: TAccessResponse): Boolean;
begin
  Result := Access.FState = asAllowed;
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
  Text: string;
begin
  Access := AAccess;
  St := AAccess.FStatus;
  if St = 0 then St := 403;
  Text := AAccess.FMessage;
  if (Text = '') and (St = 404) then Text := NotFoundText;
  if Text = '' then Text := StatusMessage(St);
  inherited Create(St, Text);
end;

{ ---------- TGateArg ---------- }

class operator TGateArg.:= (Instance: TObject): TGateArg;
begin
  Result := Default(TGateArg);
  Result.Obj := Instance;
end;

class operator TGateArg.:= (ClassRef: TClass): TGateArg;
begin
  Result := Default(TGateArg);
  Result.Cls := ClassRef;
end;

class operator TGateArg.:= (Value: Int64): TGateArg;
begin
  Result := Default(TGateArg);
  Result.Int := Value;
  Result.Text := IntToStr(Value);
end;

class operator TGateArg.:= (const Value: string): TGateArg;
begin
  Result := Default(TGateArg);
  Result.Text := Value;
  Result.Int := StrToInt64Def(Value, 0);
end;

class operator TGateArg.:= (Flag: Boolean): TGateArg;
begin
  Result := Default(TGateArg);
  Result.Int := Ord(Flag);
  Result.Text := IntToStr(Ord(Flag));
end;

{ ---------- TPolicyBase ---------- }

{ 'force-delete', 'forceDelete' and 'ForceDelete' are the same thing }
function SameAbility(const Left, Right: string): Boolean;
var
  Index, Slot: Integer;
begin
  Index := 1;
  Slot := 1;
  repeat
    while (Index <= Length(Left)) and (Left[Index] in ['-', '_']) do Inc(Index);
    while (Slot <= Length(Right)) and (Right[Slot] in ['-', '_']) do Inc(Slot);
    if (Index > Length(Left)) or (Slot > Length(Right)) then Exit((Index > Length(Left)) and (Slot > Length(Right)));
    if UpCase(Left[Index]) <> UpCase(Right[Slot]) then Exit(False);
    Inc(Index);
    Inc(Slot);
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
  UserMethod: TUserMethod;
  ModelMethod: TModelMethod;
begin
  UserMethod := @ViewAny; AddMethod('viewAny', TMethod(UserMethod).Code, CodePointer(@TPolicy.ViewAny), 1);
  ModelMethod := @View; AddMethod('view', TMethod(ModelMethod).Code, CodePointer(@TPolicy.View), 2);
  UserMethod := @New; AddMethod('create', TMethod(UserMethod).Code, CodePointer(@TPolicy.New), 1);
  ModelMethod := @Update; AddMethod('update', TMethod(ModelMethod).Code, CodePointer(@TPolicy.Update), 2);
  ModelMethod := @Delete; AddMethod('delete', TMethod(ModelMethod).Code, CodePointer(@TPolicy.Delete), 2);
  ModelMethod := @Restore; AddMethod('restore', TMethod(ModelMethod).Code, CodePointer(@TPolicy.Restore), 2);
  ModelMethod := @ForceDelete; AddMethod('forceDelete', TMethod(ModelMethod).Code, CodePointer(@TPolicy.ForceDelete), 2);
  Abilities;
end;

procedure TPolicy.CallBefore(User: TObject; const AAbility: string; var Access: TAccessResponse);
begin
  if (User <> nil) and not (User is TUser) then WrongArgument('expected another user type, got ' + User.ClassName);
  Before(TUser(User), AAbility, Access);
end;

function TPolicy.CallMethod(const Code: CodePointer; Kind: Integer; User: TObject; const Args: TGateArgs): TAccessResponse;
var
  Method: TMethod;
begin
  if (User <> nil) and not (User is TUser) then WrongArgument('expected another user type, got ' + User.ClassName);
  Method.Code := Code;
  Method.Data := Self;
  if Kind = 1 then Exit(TUserMethod(Method)(TUser(User)));
  if (Args = nil) or (Args[0].Obj = nil) then WrongArgument('this ability needs the object, not just the class');
  if not (Args[0].Obj is TModel) then WrongArgument('object of another class: ' + Args[0].Obj.ClassName);
  if Kind = 2 then Result := TModelMethod(Method)(TUser(User), TModel(Args[0].Obj))
  else Result := TArgsMethod(Method)(TUser(User), TModel(Args[0].Obj), Args);
end;

{ ---------- TGateChecker ---------- }

function OneArg(const Arg: TGateArg): TGateArgs;
begin
  Result := nil;
  SetLength(Result, 1);
  Result[0] := Arg;
end;

function CopyArgs(const Args: array of TGateArg): TGateArgs;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(Args));
  for I := 0 to High(Args) do Result[I] := Args[I];
end;

{ A 404 from here must match the one for a record that does not exist, or it gives away that the record exists }
function NotFoundText(const Args: TGateArgs): string;
var
  Request: TRequest;
  Param, Value: string;
begin
  Result := '';
  if (Args = nil) or not (Args[0].Obj is TBindable) then Exit;
  Value := '';
  Request := CurrentRequest;
  if (Request <> nil) and (Request.CurrentRoute <> nil) then
    for Param in Request.CurrentRoute.ParamNames do
      if Request.BoundModel(Param) = Args[0].Obj then Value := Request.Route(Param);
  if Value = '' then Value := TBindable(Args[0].Obj).GetRouteKey;
  Result := Trans('http.model_not_found', ['model', Copy(Args[0].Obj.ClassName, 2, MaxInt), 'id', Value]);
end;

procedure Require(User: TAuthenticatable; const Ability: string; const Args: TGateArgs);
var
  Access: TAccessResponse;
begin
  Access := Instance.Evaluate(User, Ability, Args);
  if Access.Denied then raise EAuthorization.Create(Access, NotFoundText(Args));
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
function TGate.FindPolicy(Parent: TClass): TPolicyEntry;
var
  I: Integer;
begin
  while Parent <> nil do
  begin
    for I := 0 to High(FPolicies) do
      if FPolicies[I].FModel = Parent then Exit(FPolicies[I]);
    Parent := Parent.ClassParent;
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

procedure TGate.Policy(Model: TClass; APolicy: TPolicyClass);
var
  PolicyEntry: TPolicyEntry;
  Sample: TPolicyBase;
  I: Integer;
  Old: TScope;
begin
  if not Model.InheritsFrom(APolicy.ModelClass) then
    raise EGate.CreateFmt('%s is a policy for %s, not for %s', [APolicy.ClassName, APolicy.ModelClass.ClassName, Model.ClassName]);
  PolicyEntry := nil;
  for I := 0 to High(FPolicies) do
    if FPolicies[I].FModel = Model then PolicyEntry := FPolicies[I];
  if PolicyEntry = nil then
  begin
    PolicyEntry := TPolicyEntry.Create;
    SetLength(FPolicies, Length(FPolicies) + 1);
    FPolicies[High(FPolicies)] := PolicyEntry;
  end;
  PolicyEntry.FModel := Model;
  PolicyEntry.FPolicy := APolicy;
  { just to find out which methods exist }
  Old := SwitchScope(nil);
  try
    Sample := APolicy.Create;
    try
      Sample.Describe;
      SetLength(PolicyEntry.FMethods, Length(Sample.FList));
      for I := 0 to High(Sample.FList) do
      begin
        PolicyEntry.FMethods[I].Name := Sample.FList[I].Name;
        PolicyEntry.FMethods[I].Code := Sample.FList[I].Code;
        PolicyEntry.FMethods[I].Kind := Sample.FList[I].Kind;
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

function TGate.PolicyFor(ClassRef: TClass): TPolicyClass;
var
  PolicyEntry: TPolicyEntry;
begin
  PolicyEntry := FindPolicy(ClassRef);
  if PolicyEntry = nil then Result := nil else Result := PolicyEntry.FPolicy;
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

function TGate.ForUser(User: TAuthenticatable): TGateChecker;
var
  UserGate: TUserGate;
begin
  Scope;
  UserGate := TUserGate.Create;
  UserGate.FUser := User;
  Result := UserGate;
end;

procedure TGate.AllowIf(Condition: Boolean; const Msg: string);
begin
  if not Condition then raise EAuthorization.Create(TAccessResponse.Deny(Msg));
end;

procedure TGate.DenyIf(Condition: Boolean; const Msg: string);
begin
  if Condition then raise EAuthorization.Create(TAccessResponse.Deny(Msg));
end;

procedure TGate.CallAbility(GateAbility: TGateAbility; User: TAuthenticatable; const Args: TGateArgs; var Access: TAccessResponse);
var
  Model: TObject;
begin
  if (User = nil) and not GateAbility.FGuests then Exit;
  if (User <> nil) and not (User is GateAbility.FUser) then
    raise EGate.CreateFmt('Gate %s expects %s, the user is %s', [GateAbility.FName, GateAbility.FUser.ClassName, User.ClassName]);
  Model := nil;
  if GateAbility.FModel <> nil then
  begin
    if Args <> nil then Model := Args[0].Obj;
    if not (Model is GateAbility.FModel) then raise EGate.CreateFmt('Gate %s needs a %s object', [GateAbility.FName, GateAbility.FModel.ClassName]);
  end;
  case GateAbility.FKind of
    gkUser: Access := TAccess1(GateAbility.FCode)(User);
    gkModel: Access := TAccess2(GateAbility.FCode)(User, Model);
    gkArgs: Access := TGateArgsFunc(GateAbility.FCode)(User, Args);
    gkBool: Access := TBool1(GateAbility.FCode)(User);
    gkBoolModel: Access := TBool2(GateAbility.FCode)(User, Model);
  end;
end;

function TGate.Evaluate(User: TAuthenticatable; const Ability: string; const Args: TGateArgs): TAccessResponse;
var
  Access: TAccessResponse;
  PolicyEntry: TPolicyEntry;
  GateAbility: TGateAbility;
  Rules: TPolicyBase;
  ClassRef: TClass;
  I, Number: Integer;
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
      Number := -1;
      PolicyEntry := nil;
      if Args <> nil then
      begin
        ClassRef := Args[0].Cls;
        if Args[0].Obj <> nil then ClassRef := Args[0].Obj.ClassType;
        PolicyEntry := FindPolicy(ClassRef);
        if PolicyEntry <> nil then Number := PolicyEntry.Find(Ability);
      end;
      if Number >= 0 then
      begin
        Scope;
        Rules := TPolicyBase(Container.MakeClass(PolicyEntry.FPolicy));
        if (User <> nil) or Rules.AllowsGuests(Ability) then
        begin
          if User <> nil then Rules.CallBefore(User, Ability, Access);
          if Access.Undecided then Access := Rules.CallMethod(PolicyEntry.FMethods[Number].Code, PolicyEntry.FMethods[Number].Kind, User, Args);
        end;
      end
      else
      begin
        GateAbility := FindAbility(Ability);
        if GateAbility <> nil then CallAbility(GateAbility, User, Args, Access);
      end;
    end;
  except
    { a policy can call Gate.Authorize }
    on Failure: EAuthorization do Access := Failure.Access;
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
  ClassRef: TClass;
  Bindable: TBindable;
  Found: Boolean;
begin
  Result := nil;
  if Params = nil then raise EGate.Create('can middleware without an ability: can:update,order');
  List := nil;
  SetLength(List, Length(Params) - 1);
  for I := 1 to High(Params) do
  begin
    Name := Trim(Params[I]);
    ClassRef := Instance.ModelByName(Name);
    if ClassRef <> nil then
    begin
      List[I - 1] := ClassRef;
      Continue;
    end;
    Found := False;
    for Known in Request.CurrentRoute.ParamNames do Found := Found or (Known = Name);
    if not Found then
      raise EGate.CreateFmt('can:%s,%s: not a route parameter or a model with a policy', [Params[0], Name]);
    Bindable := Request.BoundModel(Name);
    if Bindable <> nil then List[I - 1] := Bindable else List[I - 1] := Request.Route(Name);
  end;
  Require(Request.User(), Params[0], List);
end;

{ 'can:update,TOrder' rule: authorizes with the class and the field value in Args[1] }
function CanRule(const Attribute: string; Value: TJson; const Params: TStringArray): Boolean;
var
  Args: TGateArgs;
  ClassRef: TClass;
begin
  if (Params = nil) or (Value = nil) or (Value.Kind in [jkObject, jkArray, jkNull]) then Exit(False);
  Args := nil;
  if Length(Params) > 1 then
  begin
    ClassRef := Instance.ModelByName(Params[1]);
    if ClassRef = nil then raise EGate.Create('can rule: model without a policy: ' + Params[1]);
    SetLength(Args, 2);
    Args[0] := ClassRef;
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
