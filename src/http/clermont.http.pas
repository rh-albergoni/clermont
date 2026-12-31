{ Request, Response, FormRequest, Abort and the middleware base.
  Knows nothing about the server (Clermont.App) or the routes (Clermont.Routing). }
unit Clermont.Http;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, TypInfo, DateUtils, mormot.core.base, mormot.core.unicode,
  Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Container, Clermont.Lang, Clermont.Validation;

const
  MaxParams = 16;

type
  { so the app does not have to list other units }
  EHttp = Clermont.Contracts.EHttp;
  EValidation = Clermont.Validation.EValidation;
  TValidator = Clermont.Validation.TValidator;
  TStringArray = Clermont.Contracts.TStringArray;
  TBindable = Clermont.Contracts.TBindable;
  TBindableClass = Clermont.Contracts.TBindableClass;
  TAuthenticatable = Clermont.Contracts.TAuthenticatable;
  TUploadedFile = Clermont.Contracts.TUploadedFile;
  TUploadedFiles = Clermont.Contracts.TUploadedFiles;
  TJson = Clermont.Json.TJson;
  TJsonValue = Clermont.Json.TJsonValue;

  { 404 for a route model }
  ERecordNotFound = Clermont.Contracts.ERecordNotFound;
  { 405; fills in Allow }
  EMethodNotAllowed = class(EHttp);

  TSlice = record
    P: PChar;
    Len: Integer;
  end;
  TSlices = array[0..MaxParams - 1] of TSlice;

  TVerb = (vGet, vHead, vPost, vPut, vPatch, vDelete, vOptions, vQuery);
  TVerbs = set of TVerb;

  { What the request needs to know about the route. Implemented by Clermont.Routing.TRoute }
  TRouteInfo = class
  protected
    FName, FPath: string;
    FParams: TStringArray;
  public
    { name given with .Name(...) }
    property RouteName: string read FName;
    { URL pattern: 'api/customers/{customer}' }
    property RoutePath: string read FPath;
    property ParamNames: TStringArray read FParams;
  end;

  TRequest = class;
  TResponse = class;
  TRequestClass = class of TRequest;

  { How the request arrives from the server or from a test }
  TRawRequest = record
    Method, Url, Headers, Content, Ip: string;
    Https: Boolean;
    User: TAuthenticatable;
  end;

  TRequest = class(TManaged)
  private
    FMethod, FUrl, FHeaders, FContent, FRemoteIp, FOutHeaders: string;
    FVerb: TVerb;
    FHttps, FTrusted, FForceJson, FTrim, FEmptyToNull, FBound: Boolean;
    FInput, FQuery: TJson;
    FFiles: TUploadedFiles;
    FFilesReady: Boolean;
    FRoute: TRouteInfo;
    FAllowed: TVerbs;
    FValues: TSlices;
    FModels: array of TBindable;
    FUser: TAuthenticatable;
    FAuthState: TManaged;
    FAttributes: TJson;
    function HeaderSlice(const Name: string; out S: TSlice): Boolean;
    procedure BuildInput;
    procedure BuildQuery;
    procedure DoBuildInput;
    procedure DoBuildQuery;
    procedure ParseMultipart(const Boundary: string);
    procedure Normalize(J: TJson);
    function Find(const Name: string): TJson;
    procedure WrongType(const Name, Rule: string);
    procedure SetProp(Obj: TObject; P: PPropInfo; const Where: string; J: TJson);
    procedure Fill(Obj: TObject; Source: TJson; const Prefix: string);
  public
    { ---- input: body (JSON, form or multipart) plus the query string ----
      Names accept dots: 'items.0.name'. A null value counts as missing, except in Has }
    function All: TJson;
    function Only(const Names: array of string): TJson;
    { everything but these fields ("except" is a reserved word in Pascal) }
    function Excluding(const Names: array of string): TJson;
    { the JSON node itself, or nil }
    function Json(const Key: string): TJson;
    function Input(const Name: string; const Default: string = ''): string;
    function Str(const Name: string; const Default: string = ''): string;
    { value present but of the wrong type = 422 }
    function Integer(const Name: string; Default: Int64 = 0): Int64;
    function Float(const Name: string; Default: Double = 0): Double;
    function Money(const Name: string; Default: Currency = 0): Currency;
    { true for 1, true, on, yes; anything else is false }
    function Boolean(const Name: string; Default: System.Boolean = False): System.Boolean;
    { yyyy-mm-dd[ hh:nn[:ss]], with T, Z or an offset (converted to the app time zone). 0 = missing }
    function Date(const Name: string; Default: TDateTime = 0): TDateTime;
    { list or object; empty if not sent }
    function Collect(const Name: string = ''): TJson;
    function Has(const Name: string): System.Boolean; overload;
    function Has(const Names: array of string): System.Boolean; overload;
    function HasAny(const Names: array of string): System.Boolean;
    { sent and not empty }
    function Filled(const Name: string): System.Boolean; overload;
    function Filled(const Names: array of string): System.Boolean; overload;
    function AnyFilled(const Names: array of string): System.Boolean;
    function Missing(const Name: string): System.Boolean;
    procedure Merge(const Pairs: array of TJsonValue);
    procedure MergeIfMissing(const Pairs: array of TJsonValue);
    { query string only: ?page=2&filter[name]=x }
    function Query(const Name: string; const Default: string = ''): string;
    function QueryInt(const Name: string; Default: Int64 = 0): Int64;
    function QueryAll: TJson;
    { body as received, untouched }
    property Content: string read FContent;

    { ---- files (multipart/form-data) ---- }
    function Files: TUploadedFiles;
    { nil if not sent. 'photos.0' for lists }
    function GetFile(const Name: string): TUploadedFile;
    function HasFile(const Name: string): System.Boolean;

    { ---- route ---- }
    { URL parameter, already decoded; '' if optional and missing }
    function Route(const Name: string): string;
    { not numeric = 404 }
    function RouteInt(const Name: string): Int64;
    { model bound to the parameter (Route.Model, Route.Bind or typed route); nil if there is none }
    function BoundModel(const Name: string): TBindable;
    generic function Model<T: TObject>(const Name: string): T;
    function RouteName: string;
    { accepts a wildcard: 'customers.*' }
    function RouteIs(const Pattern: string): System.Boolean;
    property CurrentRoute: TRouteInfo read FRoute;

    { ---- about the request ---- }
    property Method: string read FMethod;
    function IsMethod(const Name: string): System.Boolean;
    { 'api/customers', without leading or trailing slashes; the root is '/' }
    function Path: string;
    { accepts a wildcard: 'api/*' }
    function IsPath(const Pattern: string): System.Boolean;
    { http://host/path, without and with the query string }
    function Url: string;
    function FullUrl: string;
    { path and query as received }
    property RawUrl: string read FUrl;
    function QueryString: string;
    function Scheme: string;
    function IsSecure: System.Boolean;
    { without and with the port }
    function Host: string;
    function HttpHost: string;
    function Header(const Name: string; const Default: string = ''): string;
    function HasHeader(const Name: string): System.Boolean;
    function BearerToken: string;
    function Cookie(const Name: string; const Default: string = ''): string;
    { client IP. X-Forwarded-For only counts if the connection came from a trusted proxy }
    function Ip: string;
    { from the client to the last proxy }
    function Ips: TStringArray;
    function UserAgent: string;
    function Accepts(const Types: array of string): System.Boolean;
    function WantsJson: System.Boolean;
    function ExpectsJson: System.Boolean;
    function IsJson: System.Boolean;

    { ---- user ---- }
    { user of the current guard (Clermont.Auth), or the one given to SetUser; nil = guest }
    function User: TAuthenticatable; overload;
    { Request.User<TUser>; error if the user is of another class }
    generic function User<T: TObject>: T; overload;
    procedure SetUser(U: TAuthenticatable);
    { only the one given to SetUser, without asking the guards }
    property AssignedUser: TAuthenticatable read FUser;
    { Clermont.Auth state for this request; lives in its scope }
    property AuthState: TManaged read FAuthState write FAuthState;

    { ---- free-form data, for a middleware to pass something along ---- }
    procedure SetAttribute(const Name: string; const V: TJsonValue);
    function Attribute(const Name: string; const Default: string = ''): string;

    { Validates right away (422 on failure) and returns only the fields named in the rules }
    function Validate(const Rules: array of string): TJson; overload;
    function Validate(const Rules, Messages: array of string): TJson; overload;
    { Fills the published properties of Obj from the input: Limit <- 'limit'.
      Wrong type = 422. In a FormRequest it uses only the validated data }
    procedure Bind(Obj: TObject); overload;
    { creates the object in the scope and fills it: Data := Request.Bind<TOrderData> }
    generic function Bind<T: TObject>: T; overload;
    function InputSource: TJson; virtual;

    { ---- used by the framework ---- }
    procedure Prepare(const AMethod, AUrl, AHeaders, AContent, AIp: RawUtf8; AVerb: TVerb; ARoute: TRouteInfo;
      const Values: TSlices; Count: LongInt; AAllowed: TVerbs);
    procedure Context(Https: System.Boolean; U: TAuthenticatable);
    function ToRaw: TRawRequest;
    procedure SetBound(Index: LongInt; Obj: TBindable);
    { parameter still encoded; P = nil if missing }
    function RouteSlice(Index: LongInt): TSlice;
    function RouteValue(Index: LongInt): string;
    { header added to the final response, whatever it is (errors included) }
    procedure AddResponseHeader(const Name, Value: string);
    { lines already validated, built at boot }
    procedure AddRawResponseHeaders(const Lines: string);
    { always responds as if the client had asked for JSON }
    procedure ForceJson;
    procedure CleanInput(ATrim, AEmptyToNull: System.Boolean);
    property Verb: TVerb read FVerb;
    property Allowed: TVerbs read FAllowed;
    property ResponseHeaders: string read FOutHeaders;
    property BindingsResolved: System.Boolean read FBound write FBound;
    { the connection came from a trusted proxy (TrustProxies middleware) }
    property FromTrustedProxy: System.Boolean read FTrusted write FTrusted;
    property RemoteIp: string read FRemoteIp;
  end;

  { Request with its own rules. The controller only runs if Authorize and the rules pass }
  TFormRequest = class(TRequest)
  private
    FValidated: TJson;
  protected
    { False = 403 }
    function Authorize: System.Boolean; virtual;
    { field, rules pairs }
    function Rules: TStringArray; virtual; abstract;
    { 'field.rule', text pairs }
    function Messages: TStringArray; virtual;
    { field, display name pairs }
    function Attributes: TStringArray; virtual;
    { adjusts the input before validation: Merge(['cpf', DigitsOnly(Input('cpf'))]) }
    procedure PrepareForValidation; virtual;
    { checks across fields: Validator.Errors.Add('end', 'must be after the start') }
    procedure After(Validator: TValidator); virtual;
    procedure PassedValidation; virtual;
    procedure FailedValidation(Validator: TValidator); virtual;
    procedure FailedAuthorization; virtual;
    function StopOnFirstFailure: System.Boolean; virtual;
    function ValidationData: TJson; virtual;
  public
    procedure ValidateResolved;
    { only the fields named in Rules }
    function Validated: TJson; overload;
    function Validated(const Key: string; const Default: string = ''): string; overload;
    { same as Validated: Request.Safe.Only(['name']) }
    function Safe: TJson;
    function InputSource: TJson; override;
  end;
  TFormRequestClass = class of TFormRequest;

  { Object that can turn itself into a response (resources, pagination...) }
  TResponsable = class(TManaged)
  public
    function ToResponse(Request: TRequest): TResponse; virtual; abstract;
  end;

  { Response. The methods return the response itself: Response.Json(X, 201).Header('X-A', 'b') }
  TResponse = class(TManaged)
  private
    FStatus: LongInt;
    FContent, FHeaders, FType, FFile: string;
    FStream: TStream;
  public
    destructor Destroy; override;
    function Json(Data: TObject; AStatus: LongInt = 200): TResponse; overload;
    { Response.Json(['message', 'ok'], 201) }
    function Json(const Pairs: array of TJsonValue; AStatus: LongInt = 200): TResponse; overload;
    { ready-made JSON }
    function JsonText(const S: string; AStatus: LongInt = 200): TResponse;
    { plain text, or the given type }
    function Make(const Text: string; AStatus: LongInt = 200; const ContentType: string = 'text/plain; charset=utf-8'): TResponse;
    function NoContent(AStatus: LongInt = 204): TResponse;
    function Redirect(const ToUrl: string; AStatus: LongInt = 302): TResponse;
    { file from disk, sent in chunks by the server. Name = file name suggested to the client }
    function Download(const FileName: string; const Name: string = ''): TResponse;
    { shows the file in the browser instead of downloading it }
    function Inline(const FileName: string): TResponse;
    { The server reads and frees the stream on another thread: use TFileStream, TMemoryStream etc.,
      never something that depends on request objects }
    function Stream(AStream: TStream; const ContentType: string; const DownloadName: string = ''): TResponse;
    function SetStatus(AStatus: LongInt): TResponse;
    { replaces the header if it already exists; Replace = False adds another one }
    function Header(const Name, Value: string; Replace: System.Boolean = True): TResponse;
    { name, value pairs }
    function WithHeaders(const Pairs: array of string): TResponse;
    function WithoutHeader(const Name: string): TResponse;
    { Minutes = 0: until the browser is closed }
    function Cookie(const Name, Value: string; Minutes: Int64 = 0; const Path: string = '/'; const Domain: string = '';
      Secure: System.Boolean = True; HttpOnly: System.Boolean = True; const SameSite: string = 'Lax'): TResponse;
    function WithoutCookie(const Name: string; const Path: string = '/'; const Domain: string = ''): TResponse;
    function GetHeader(const Name: string): string;
    { replaces only the body }
    function SetContent(const S: string): TResponse;
    property Status: LongInt read FStatus;
    property Content: string read FContent;
    property ContentType: string read FType;
    { "Name: value" lines separated by #13#10 }
    property Headers: string read FHeaders;
    { file to send, for Download/Inline }
    property FilePath: string read FFile;
    { used by the server: takes over the stream, which no longer belongs to this response }
    function TakeStream: TStream;
    function IsStream: System.Boolean;
    { used by the framework: adds already validated headers, without replacing existing ones }
    procedure AppendRawHeaders(const Lines: string);
  end;

  TNext = function(Request: TRequest): TResponse of object;

  { Runs the middlewares in sequence (Clermont.Routing) }
  TPipeline = class(TManaged)
  public
    function Run(Request: TRequest; From: LongInt): TResponse; virtual; abstract;
  end;

  { One instance per request; published properties are injected by the container }
  TMiddleware = class(TInjectable)
  private
    FPipe: TPipeline;
    FNextStep: LongInt;
    FArgs: TStringArray;
  public
    { continue: Result := Next(Request). Block: Result := Response.Json([...], 403) or Abort(403) }
    function Handle(Request: TRequest; Next: TNext): TResponse; virtual; abstract;
    { after the response has gone out to the client }
    procedure Terminate(Request: TRequest; Response: TResponse); virtual;
    { 'role:admin,editor' -> ['admin', 'editor'] }
    property Args: TStringArray read FArgs;
    function Arg(Index: LongInt; const Default: string = ''): string;
    { checked at boot: False removes the middleware from the routes (e.g. nothing configured) }
    class function Enabled(const Params: TStringArray): System.Boolean; virtual;
    { used by the pipeline }
    procedure Attach(Pipe: TPipeline; NextStep: LongInt; const AArgs: TStringArray);
    function CallNext(Request: TRequest): TResponse;
  end;
  TMiddlewareClass = class of TMiddleware;

  { Middleware that only acts before the controller. It creates no object, so it is the cheapest kind.
    Gets no injection. To change the response use Request.AddResponseHeader }
  TBeforeMiddleware = class(TMiddleware)
  public
    { nil = continue }
    class function Before(Request: TRequest; const Params: TStringArray): TResponse; virtual; abstract;
    function Handle(Request: TRequest; Next: TNext): TResponse; override;
  end;
  TBeforeMiddlewareClass = class of TBeforeMiddleware;

{ new response, in the request scope }
function Response: TResponse;
{ request in progress on this thread; nil outside of one }
function CurrentRequest: TRequest;
function SwitchRequest(R: TRequest): TRequest;

var
  { when the thread starts serving a request (internal calls to another route do not count) }
  RequestStarting: procedure = nil;

{ stops with a status. Without a message, uses the default one for the status }
procedure Abort(Status: LongInt; const Msg: string = '');
procedure AbortIf(Condition: System.Boolean; Status: LongInt; const Msg: string = '');
procedure AbortUnless(Condition: System.Boolean; Status: LongInt; const Msg: string = '');
{ default message, in English or in the app locale }
function StatusMessage(Status: LongInt): string;

{ requested host, without the port; honors X-Forwarded-Host from a trusted proxy. Points into Headers }
function RawHost(const Headers, Ip: string): TSlice;
{ finds a header in the text, without allocating }
function FindHeader(const Headers, Name: string; out S: TSlice): System.Boolean;
function UrlDecode(P: PChar; Len: LongInt; Plus: System.Boolean): string;
function UrlEncode(const S: string): string;
{ * wildcard: 'api/*' matches 'api/x/y' }
function MatchesPattern(const Pattern, Value: string): System.Boolean;
function VerbName(V: TVerb): string;
function ParseVerb(const Method: string; out V: TVerb): System.Boolean;
{ 'GET, HEAD, POST' }
function VerbList(Verbs: TVerbs): string;
{ compares secrets in constant time }
function SafeEquals(const A, B: string): System.Boolean;
{ ISO date; False if invalid }
function ParseIsoDate(const S: string; out D: TDateTime): System.Boolean;
{ text that can go in a header line }
procedure CheckHeader(const Name, Value: string);

{ Trusted proxies: IPs, ranges ('10.0.0.0/8') or '*'. Only at boot }
procedure SetTrustedProxies(const List: array of string);
function HasTrustedProxies: System.Boolean;
function IsTrustedProxy(const Ip: string): System.Boolean;

var
  { finds the user of a request; set by Clermont.Auth }
  UserResolver: function(Request: TRequest): TAuthenticatable = nil;
  { ActingAs in tests: forces the user on the guard, even outside a request; nil = guest (Clermont.Auth) }
  UserForcer: procedure(User: TAuthenticatable; const GuardName: string) = nil;
  { multipart and form limits; set at boot from the server.* config }
  MaxUploadFiles: LongInt = 20;
  MaxInputVars: LongInt = 1000;
  { fields TrimStrings does not touch }
  TrimExcept: TStringArray;

implementation

threadvar
  Current: TRequest;

const
  VerbNames: array[TVerb] of string = ('GET', 'HEAD', 'POST', 'PUT', 'PATCH', 'DELETE', 'OPTIONS', 'QUERY');

function Response: TResponse;
begin
  Result := TResponse.Create;
  Result.FStatus := 200;
end;

function CurrentRequest: TRequest;
begin
  Result := Current;
end;

function SwitchRequest(R: TRequest): TRequest;
begin
  Result := Current;
  Current := R;
  if (Result = nil) and (R <> nil) and (RequestStarting <> nil) then RequestStarting();
end;

function StatusMessage(Status: LongInt): string;
begin
  if not Lang.Find('http.' + IntToStr(Status), Result) then Result := Trans('http.error', ['status', Status]);
end;

procedure Abort(Status: LongInt; const Msg: string);
begin
  if Msg = '' then raise EHttp.Create(Status, StatusMessage(Status))
  else raise EHttp.Create(Status, Msg);
end;

procedure AbortIf(Condition: System.Boolean; Status: LongInt; const Msg: string);
begin
  if Condition then Abort(Status, Msg);
end;

procedure AbortUnless(Condition: System.Boolean; Status: LongInt; const Msg: string);
begin
  if not Condition then Abort(Status, Msg);
end;

{ ---------- text ---------- }

function HexDigit(C: Char): LongInt; inline;
begin
  case C of
    '0'..'9': Result := Ord(C) - 48;
    'a'..'f': Result := Ord(C) - 87;
    'A'..'F': Result := Ord(C) - 55;
  else
    Result := -1;
  end;
end;

function UrlDecode(P: PChar; Len: LongInt; Plus: System.Boolean): string;
var
  Stop, D: PChar;
begin
  Result := '';
  if Len <= 0 then Exit;
  SetLength(Result, Len);
  D := PChar(Result);
  Stop := P + Len;
  while P < Stop do
  begin
    if (P^ = '%') and (P + 2 < Stop) and (HexDigit(P[1]) >= 0) and (HexDigit(P[2]) >= 0) then
    begin
      D^ := Chr(HexDigit(P[1]) * 16 + HexDigit(P[2]));
      Inc(P, 2);
    end
    else if Plus and (P^ = '+') then D^ := ' '
    else D^ := P^;
    Inc(P);
    Inc(D);
  end;
  SetLength(Result, D - PChar(Result));
end;

function UrlEncode(const S: string): string;
const
  Hex: array[0..15] of Char = '0123456789ABCDEF';
var
  C: Char;
begin
  Result := '';
  for C in S do
    if C in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_', '.', '~'] then Result := Result + C
    else Result := Result + '%' + Hex[Ord(C) shr 4] + Hex[Ord(C) and 15];
end;

{ text that came encoded in the URL or in a form: it must be UTF-8, or it breaks the JSON }
function DecodeText(P: PChar; Len: LongInt; Plus: System.Boolean): string;
begin
  Result := UrlDecode(P, Len, Plus);
  if (Result <> '') and not IsValidUtf8(RawUtf8(Result)) then Abort(400, Trans('http.invalid_utf8'));
end;

function MatchesPattern(const Pattern, Value: string): System.Boolean;
var
  P, V, Star, Back: PChar;
begin
  { scan that backtracks to the last *, without recursion }
  P := PChar(Pattern);
  V := PChar(Value);
  Star := nil;
  Back := nil;
  while V^ <> #0 do
    if P^ = '*' then
    begin
      Star := P;
      Inc(P);
      Back := V;
    end
    else if P^ = V^ then
    begin
      Inc(P);
      Inc(V);
    end
    else if Star <> nil then
    begin
      P := Star + 1;
      Inc(Back);
      V := Back;
    end
    else
      Exit(False);
  while P^ = '*' do Inc(P);
  Result := P^ = #0;
end;

function VerbName(V: TVerb): string;
begin
  Result := VerbNames[V];
end;

function ParseVerb(const Method: string; out V: TVerb): System.Boolean;
begin
  for V in TVerb do
    if (Length(Method) = Length(VerbNames[V])) and
       (CompareByte(PChar(Method)^, PChar(VerbNames[V])^, Length(Method)) = 0) then Exit(True);
  V := vGet;
  Result := False;
end;

function VerbList(Verbs: TVerbs): string;
var
  V: TVerb;
begin
  Result := '';
  for V in Verbs do
  begin
    if Result <> '' then Result := Result + ', ';
    Result := Result + VerbNames[V];
  end;
end;

function SafeEquals(const A, B: string): System.Boolean;
var
  I, Diff: LongInt;
begin
  Diff := Length(A) xor Length(B);
  for I := 1 to Length(A) do
    if I <= Length(B) then Diff := Diff or (Ord(A[I]) xor Ord(B[I]));
  Result := Diff = 0;
end;

{ UTC to the app time zone (app.timezone; without it, the system one) }
function FromUtc(U: TDateTime): TDateTime;
var
  Before, After: LongInt;
begin
  { AppUtcOffset wants the local time, which is what we are looking for: tries the offsets before and after }
  Before := AppUtcOffset(U - 1);
  After := AppUtcOffset(U + 1);
  Result := U + Before / 1440;
  if (Before <> After) and (AppUtcOffset(Result) <> Before) then Result := U + After / 1440;
end;

function ParseIsoDate(const S: string; out D: TDateTime): System.Boolean;
var
  P: PChar;
  Y, M, Day, H, N, Sec, Ms, OffH, OffM, Digits: LongInt;
  T: TDateTime;
  Zone: Char;

  function Number(Count: LongInt; out V: LongInt): System.Boolean;
  begin
    V := 0;
    while Count > 0 do
    begin
      if not (P^ in ['0'..'9']) then Exit(False);
      V := V * 10 + Ord(P^) - 48;
      Inc(P);
      Dec(Count);
    end;
    Result := True;
  end;

begin
  D := 0;
  Result := False;
  P := PChar(S);
  H := 0; N := 0; Sec := 0; Ms := 0;
  if not Number(4, Y) or (P^ <> '-') then Exit;
  Inc(P);
  if not Number(2, M) or (P^ <> '-') then Exit;
  Inc(P);
  if not Number(2, Day) or not TryEncodeDate(Y, M, Day, D) then Exit;
  if P^ = #0 then Exit(True);
  if not (P^ in ['T', 't', ' ']) then Exit;
  Inc(P);
  if not Number(2, H) or (P^ <> ':') then Exit;
  Inc(P);
  if not Number(2, N) then Exit;
  if P^ = ':' then
  begin
    Inc(P);
    if not Number(2, Sec) then Exit;
    if P^ = '.' then
    begin
      Inc(P);
      Digits := 0;
      while P^ in ['0'..'9'] do
      begin
        if Digits < 3 then Ms := Ms * 10 + Ord(P^) - 48;
        Inc(Digits);
        Inc(P);
      end;
      if Digits = 0 then Exit;
      while Digits < 3 do
      begin
        Ms := Ms * 10;
        Inc(Digits);
      end;
    end;
  end;
  if not TryEncodeTime(H, N, Sec, Ms, T) then Exit;
  D := D + T;
  if P^ = #0 then Exit(True);
  Zone := P^;
  Inc(P);
  if Zone in ['Z', 'z'] then
  begin
    D := FromUtc(D);
    Exit(P^ = #0);
  end;
  if not (Zone in ['+', '-']) or not Number(2, OffH) then Exit;
  if P^ = ':' then Inc(P);
  if not Number(2, OffM) or (P^ <> #0) or (OffH > 14) or (OffM > 59) then Exit;
  T := (OffH * 60 + OffM) / 1440;
  if Zone = '+' then D := D - T else D := D + T;
  D := FromUtc(D);
  Result := True;
end;

procedure CheckHeader(const Name, Value: string);
var
  C: Char;
begin
  if Name = '' then raise Exception.Create('Header without a name');
  for C in Name do
    if not (C in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_', '.']) then
      raise Exception.Create('Invalid header name');
  { a line break here would allow header injection }
  for C in Value do
    if C in [#0..#8, #10..#31, #127] then
      raise Exception.Create('Forbidden character in header ' + Name);
  { internal server markers }
  if CompareText(Copy(Name, 1, 7), 'STATIC-') = 0 then
    raise Exception.Create('Reserved header name: ' + Name);
end;

{ ---------- forms and query string ---------- }

{ a[b][]=v goes into Root as {"a":{"b":["v"]}} }
procedure PutField(Root: TJson; const Name, Value: string);
var
  Node, Child: TJson;
  Key, Rest: string;
  P, Q, Depth: LongInt;
  Last, IsArray: System.Boolean;

  procedure ToObject(J: TJson);
  var
    C, Copy: TJson;
    I: LongInt;
  begin
    { array that received a named key: becomes an object with the indexes as keys }
    Copy := TJson.New(jkObject);
    I := 0;
    C := J.First;
    while C <> nil do
    begin
      Copy.Put(IntToStr(I), C);
      Inc(I);
      C := C.Next;
    end;
    J.Assign(Copy);
  end;

begin
  P := Pos('[', Name);
  if (P <= 1) or (Name[Length(Name)] <> ']') then
  begin
    Root.Put(Name, Value);
    Exit;
  end;
  Node := Root;
  Key := Copy(Name, 1, P - 1);
  Rest := Copy(Name, P, MaxInt);
  Depth := 0;
  repeat
    Last := Rest = '';
    if Node.Kind = jkArray then
    begin
      if (Key <> '') and (Key <> IntToStr(Node.Count)) and
         ((Node.Count = 0) or (Key <> IntToStr(Node.Count - 1)) or Last) then ToObject(Node);
    end;
    IsArray := Node.Kind = jkArray;
    if Last then
    begin
      if IsArray then Node.Add('', TJson.New(jkString, Value)) else Node.Put(Key, Value);
      Exit;
    end;
    Inc(Depth);
    if Depth > 16 then Abort(400, Trans('http.input_too_deep'));
    Child := nil;
    if IsArray then
    begin
      if (Key <> '') and (Key = IntToStr(Node.Count - 1)) then Child := Node[Node.Count - 1];
    end
    else
      Child := Node.Find(Key);
    { next level: [] or [0] opens an array; [name], an object }
    Q := Pos(']', Rest);
    if (Rest[1] <> '[') or (Q = 0) then
    begin
      Root.Put(Name, Value);
      Exit;
    end;
    if (Child = nil) or not (Child.Kind in [jkArray, jkObject]) then
    begin
      if (Q = 2) or (Copy(Rest, 2, Q - 2) = '0') then Child := TJson.New(jkArray)
      else Child := TJson.New(jkObject);
      if IsArray then Node.Add('', Child)
      else
      begin
        Node.Remove(Key);
        Node.Add(Key, Child);
      end;
    end;
    Key := Copy(Rest, 2, Q - 2);
    Rest := Copy(Rest, Q + 1, MaxInt);
    Node := Child;
  until False;
end;

procedure ParseForm(P: PChar; Root: TJson);
var
  Start, Eq: PChar;
  Name, Value: string;
  Count: LongInt;
begin
  Count := 0;
  while not (P^ in [#0, '#']) do
  begin
    Start := P;
    Eq := nil;
    while not (P^ in [#0, '&', '#']) do
    begin
      if (P^ = '=') and (Eq = nil) then Eq := P;
      Inc(P);
    end;
    if Eq = nil then Eq := P;
    Name := DecodeText(Start, Eq - Start, True);
    if Name <> '' then
    begin
      Inc(Count);
      if Count > MaxInputVars then Abort(400, Trans('http.too_many_inputs'));
      if Eq < P then Inc(Eq);
      Value := DecodeText(Eq, P - Eq, True);
      PutField(Root, Name, Value);
    end;
    if P^ = '&' then Inc(P);
  end;
end;

{ value of a header attribute: form-data; name="x"; filename="y" }
function HeaderParam(const Line, Name: string; out Found: System.Boolean): string; overload;
var
  P, Start: PChar;
  Key: string;
begin
  Result := '';
  Found := False;
  P := PChar(Line);
  while not (P^ in [#0, ';']) do Inc(P);
  while P^ = ';' do
  begin
    Inc(P);
    while P^ in [' ', #9] do Inc(P);
    Start := P;
    while not (P^ in [#0, '=', ';']) do Inc(P);
    SetString(Key, Start, P - Start);
    Result := '';
    if P^ = '=' then
    begin
      Inc(P);
      if P^ = '"' then
      begin
        Inc(P);
        while not (P^ in [#0, '"']) do
        begin
          if (P^ = '\') and (P[1] in ['"', '\']) then Inc(P);
          Result := Result + P^;
          Inc(P);
        end;
        if P^ = '"' then Inc(P);
        while not (P^ in [#0, ';']) do Inc(P);
      end
      else
      begin
        Start := P;
        while not (P^ in [#0, ';']) do Inc(P);
        SetString(Result, Start, P - Start);
        Result := Trim(Result);
      end;
    end;
    if CompareText(Trim(Key), Name) = 0 then
    begin
      Found := True;
      Exit;
    end;
  end;
  Result := '';
end;

function HeaderParam(const Line, Name: string): string; overload;
var
  Found: System.Boolean;
begin
  Result := HeaderParam(Line, Name, Found);
end;

{ position (0-based) of Needle in Data starting at From; -1 if not found }
function FindBytes(const Data, Needle: string; From: SizeInt): SizeInt;
var
  P, Stop: PChar;
  I: SizeInt;
begin
  P := PChar(Data) + From;
  Stop := PChar(Data) + Length(Data) - Length(Needle);
  while P <= Stop do
  begin
    I := IndexByte(P^, Stop - P + 1, Ord(Needle[1]));
    if I < 0 then Exit(-1);
    Inc(P, I);
    if CompareByte(P^, Needle[1], Length(Needle)) = 0 then Exit(P - PChar(Data));
    Inc(P);
  end;
  Result := -1;
end;

{ 'photos[]' -> 'photos.', 'docs[id]' -> 'docs.id' }
function DotName(const S: string): string;
var
  C: Char;
begin
  Result := '';
  for C in S do
    if C = '[' then Result := Result + '.'
    else if C <> ']' then Result := Result + C;
end;

function CleanFileName(const S: string): string;
var
  I: LongInt;
  C: Char;
begin
  { some clients send the full path }
  I := Length(S);
  while (I > 0) and not (S[I] in ['/', '\']) do Dec(I);
  Result := '';
  for C in Copy(S, I + 1, MaxInt) do
    if not (C in [#0..#31, #127]) then Result := Result + C;
  if (Result = '.') or (Result = '..') then Result := '';
end;

{ sets a value at 'a.b.c', creating the objects along the path }
procedure PutPath(Root: TJson; const Path: string; V: TJson);
var
  P: LongInt;
  Key, Rest: string;
  Child: TJson;
begin
  Rest := Path;
  repeat
    P := Pos('.', Rest);
    if P = 0 then
    begin
      Root.Put(Rest, V);
      Exit;
    end;
    Key := Copy(Rest, 1, P - 1);
    Rest := Copy(Rest, P + 1, MaxInt);
    Child := Root.Find(Key);
    if (Child = nil) or (Child.Kind <> jkObject) then
    begin
      Child := TJson.New(jkObject);
      Root.Remove(Key);
      Root.Add(Key, Child);
    end;
    Root := Child;
  until False;
end;

{ ---------- proxies ---------- }

type
  TProxy = record
    Any: System.Boolean;
    Text: string;         { IPv6 or name: compares the text }
    Net, Mask: Cardinal;  { IPv4 }
  end;

var
  Proxies: array of TProxy;

function ParseIp4(const S: string; out V: Cardinal): System.Boolean;
var
  P: PChar;
  I, N, Digits: LongInt;
begin
  V := 0;
  P := PChar(S);
  for I := 1 to 4 do
  begin
    N := 0;
    Digits := 0;
    while P^ in ['0'..'9'] do
    begin
      N := N * 10 + Ord(P^) - 48;
      Inc(Digits);
      Inc(P);
      if Digits > 3 then Exit(False);
    end;
    if (Digits = 0) or (N > 255) then Exit(False);
    V := (V shl 8) or Cardinal(N);
    if I < 4 then
    begin
      if P^ <> '.' then Exit(False);
      Inc(P);
    end;
  end;
  Result := P^ = #0;
end;

{ strips the port and brackets; '' if it does not look like an IP }
function CleanIp(const S: string): string;
var
  P: LongInt;
  V: Cardinal;
  C: Char;
begin
  Result := Trim(S);
  if (Result <> '') and (Result[1] = '[') then
  begin
    P := Pos(']', Result);
    if P = 0 then Exit('');
    Result := Copy(Result, 2, P - 2);
  end
  else if (Pos('.', Result) > 0) and (Pos(':', Result) > 0) and (Pos('::', Result) = 0) then
    Result := Copy(Result, 1, Pos(':', Result) - 1);
  if ParseIp4(Result, V) then Exit;
  if (Pos(':', Result) = 0) or (Length(Result) > 45) then Exit('');
  for C in Result do
    if not (C in ['0'..'9', 'a'..'f', 'A'..'F', ':', '.']) then Exit('');
end;

procedure SetTrustedProxies(const List: array of string);
var
  I, P, Bits: LongInt;
  S: string;
begin
  Proxies := nil;
  SetLength(Proxies, Length(List));
  for I := 0 to High(List) do
  begin
    S := Trim(List[I]);
    Proxies[I].Any := (S = '*') or (S = '**');
    if Proxies[I].Any then Continue;
    Bits := 32;
    P := Pos('/', S);
    if (P > 0) and (Pos(':', S) = 0) then
    begin
      Bits := StrToIntDef(Copy(S, P + 1, 9), -1);
      if (Bits < 0) or (Bits > 32) then raise Exception.Create('Invalid trusted proxy: ' + S);
      S := Copy(S, 1, P - 1);
    end;
    if ParseIp4(S, Proxies[I].Net) then
    begin
      if Bits = 0 then Proxies[I].Mask := 0 else Proxies[I].Mask := Cardinal($FFFFFFFF) shl (32 - Bits);
      Proxies[I].Net := Proxies[I].Net and Proxies[I].Mask;
    end
    else if (Pos(':', S) > 0) and (Pos('/', S) = 0) then Proxies[I].Text := LowerCase(S)
    else raise Exception.Create('Invalid trusted proxy: ' + S);
  end;
end;

function HasTrustedProxies: System.Boolean;
begin
  Result := Length(Proxies) > 0;
end;

{ AnyToo: '*' also counts }
function MatchesProxy(const Ip: string; AnyToo: System.Boolean): System.Boolean;
var
  I: LongInt;
  V: Cardinal;
  Is4: System.Boolean;
begin
  if Length(Proxies) = 0 then Exit(False);
  { IPv4 inside IPv6 }
  if StrLIComp(PChar(Ip), '::ffff:', 7) = 0 then Exit(MatchesProxy(Copy(Ip, 8, MaxInt), AnyToo));
  Is4 := ParseIp4(Ip, V);
  for I := 0 to High(Proxies) do
  begin
    if Proxies[I].Any then
    begin
      if AnyToo then Exit(True);
      Continue;
    end;
    if Proxies[I].Text <> '' then
    begin
      if not Is4 and (CompareText(Proxies[I].Text, Ip) = 0) then Exit(True);
    end
    else if Is4 and (V and Proxies[I].Mask = Proxies[I].Net) then Exit(True);
  end;
  Result := False;
end;

function IsTrustedProxy(const Ip: string): System.Boolean;
begin
  Result := MatchesProxy(Ip, True);
end;

function FindHeader(const Headers, Name: string; out S: TSlice): System.Boolean;
var
  P, Stop: PChar;
  N: LongInt;
begin
  S.P := nil;
  S.Len := 0;
  N := Length(Name);
  P := PChar(Headers);
  while P^ <> #0 do
  begin
    Stop := P;
    while not (Stop^ in [#0, #10, #13]) do Inc(Stop);
    if (Stop - P > N) and (P[N] = ':') and (StrLIComp(P, PChar(Name), N) = 0) then
    begin
      Inc(P, N + 1);
      while (P < Stop) and (P^ in [' ', #9]) do Inc(P);
      while (Stop > P) and (Stop[-1] in [' ', #9]) do Dec(Stop);
      S.P := P;
      S.Len := Stop - P;
      Exit(True);
    end;
    P := Stop;
    while P^ in [#10, #13] do Inc(P);
  end;
  Result := False;
end;

function RawHost(const Headers, Ip: string): TSlice;
var
  I: LongInt;
begin
  Result.P := nil;
  Result.Len := 0;
  if IsTrustedProxy(Ip) then FindHeader(Headers, 'X-Forwarded-Host', Result);
  if Result.Len = 0 then FindHeader(Headers, 'Host', Result);
  for I := 0 to Result.Len - 1 do
    if Result.P[I] in [':', ','] then
    begin
      Result.Len := I;
      Break;
    end;
end;

{ ---------- TRequest ---------- }

{ The slices in Values point into AUrl and AHeaders: those same strings are kept here.
  RawUtf8 is the server type; the pointer avoids converting between identical string types }
procedure TRequest.Prepare(const AMethod, AUrl, AHeaders, AContent, AIp: RawUtf8; AVerb: TVerb; ARoute: TRouteInfo;
  const Values: TSlices; Count: LongInt; AAllowed: TVerbs);
begin
  PRawUtf8(@FMethod)^ := AMethod;
  PRawUtf8(@FUrl)^ := AUrl;
  PRawUtf8(@FHeaders)^ := AHeaders;
  PRawUtf8(@FContent)^ := AContent;
  PRawUtf8(@FRemoteIp)^ := AIp;
  FVerb := AVerb;
  FRoute := ARoute;
  FAllowed := AAllowed;
  if Count > 0 then Move(Values, FValues, Count * SizeOf(TSlice));
end;

procedure TRequest.Context(Https: System.Boolean; U: TAuthenticatable);
begin
  FHttps := Https;
  FUser := U;
end;

function TRequest.ToRaw: TRawRequest;
begin
  Result.Method := FMethod;
  Result.Url := FUrl;
  Result.Headers := FHeaders;
  Result.Content := FContent;
  Result.Ip := FRemoteIp;
  Result.Https := FHttps;
  Result.User := FUser;
end;

{ ---- input ---- }

function TrimText(const S: string): string;
var
  A, B: LongInt;

  { invisible spaces that are also trimmed: BOM, NBSP, zero widths, ideographic }
  function BlankAt(I: LongInt): LongInt;
  begin
    Result := 0;
    if S[I] <= ' ' then Exit(1);
    if (S[I] = #$C2) and (I < B) and (S[I + 1] = #$A0) then Exit(2);
    if I + 2 > B then Exit;
    if ((S[I] = #$EF) and (S[I + 1] = #$BB) and (S[I + 2] = #$BF)) or
       ((S[I] = #$E2) and (S[I + 1] = #$80) and (S[I + 2] in [#$8B, #$8E, #$8F])) or
       ((S[I] = #$E3) and (S[I + 1] = #$80) and (S[I + 2] = #$80)) then Result := 3;
  end;

var
  N: LongInt;
begin
  B := Length(S);
  if B = 0 then Exit('');
  if (S[1] > ' ') and (S[1] < #$80) and (S[B] > ' ') and (S[B] < #$80) then Exit(S);
  A := 1;
  while A <= B do
  begin
    N := BlankAt(A);
    if N = 0 then Break;
    Inc(A, N);
  end;
  while B >= A do
  begin
    if S[B] <= ' ' then
    begin
      Dec(B);
      Continue;
    end;
    if (B - 1 >= A) and (BlankAt(B - 1) = 2) then Dec(B, 2)
    else if (B - 2 >= A) and (BlankAt(B - 2) = 3) then Dec(B, 3)
    else Break;
  end;
  if (A = 1) and (B = Length(S)) then Result := S else Result := Copy(S, A, B - A + 1);
end;

procedure TRequest.Normalize(J: TJson);
var
  C: TJson;
  S: string;
  I: LongInt;
  Skip: System.Boolean;
begin
  C := J.First;
  while C <> nil do
  begin
    case C.Kind of
      jkArray, jkObject: Normalize(C);
      jkString:
        begin
          S := C.AsString;
          if FTrim then
          begin
            Skip := False;
            for I := 0 to High(TrimExcept) do
              if C.Key = TrimExcept[I] then Skip := True;
            if not Skip then
            begin
              S := TrimText(S);
              if Length(S) <> Length(C.AsString) then C.SetText(S);
            end;
          end;
          if FEmptyToNull and (S = '') then C.SetNull;
        end;
    end;
    C := C.Next;
  end;
end;

procedure TRequest.CleanInput(ATrim, AEmptyToNull: System.Boolean);
var
  Again: System.Boolean;
begin
  Again := (ATrim and not FTrim) or (AEmptyToNull and not FEmptyToNull);
  FTrim := FTrim or ATrim;
  FEmptyToNull := FEmptyToNull or AEmptyToNull;
  { this normally runs before anyone reads the input; if it was already read, cleans it now }
  if Again and (FInput <> nil) then Normalize(FInput);
  if Again and (FQuery <> nil) then Normalize(FQuery);
end;

procedure TRequest.BuildQuery;
var
  Before: TScope;
begin
  { the request keeps the result: it is created in the request scope, not in that of whoever asked first }
  Before := EnterScope;
  try
    DoBuildQuery;
  finally
    SwitchScope(Before);
  end;
end;

procedure TRequest.BuildInput;
var
  Before: TScope;
begin
  Before := EnterScope;
  try
    DoBuildInput;
  finally
    SwitchScope(Before);
  end;
end;

procedure TRequest.DoBuildQuery;
var
  P: PChar;
  Q: TJson;
begin
  Q := TJson.New(jkObject);
  P := StrScan(PChar(FUrl), '?');
  if P <> nil then ParseForm(P + 1, Q);
  if FTrim or FEmptyToNull then Normalize(Q);
  FQuery := Q;
end;

function TRequest.IsJson: System.Boolean;
var
  T: string;
begin
  T := LowerCase(Header('Content-Type'));
  Result := (Pos('/json', T) > 0) or (Pos('+json', T) > 0);
end;

procedure TRequest.DoBuildInput;
var
  S: TSlice;
  T, Kind: string;
  J, C, Q: TJson;
  P: PChar;
begin
  J := nil;
  if FContent <> '' then
  begin
    T := '';
    if HeaderSlice('Content-Type', S) then SetString(T, S.P, S.Len);
    Kind := LowerCase(T);
    { without Content-Type, tries JSON: this is an API }
    if (Kind = '') or (Pos('/json', Kind) > 0) or (Pos('+json', Kind) > 0) then
    begin
      P := PChar(FContent);
      while P^ in [' ', #9, #10, #13] do Inc(P);
      if P < PChar(FContent) + Length(FContent) then
      begin
        try
          J := ParseJson(FContent);
        except
          on EJsonEncoding do Abort(400, Trans('http.invalid_utf8'));
          on EJson do Abort(400, Trans('http.invalid_json'));
        end;
        if not (J.Kind in [jkObject, jkArray]) then Abort(400, Trans('http.body_not_object'));
      end;
    end
    else if Pos('application/x-www-form-urlencoded', Kind) = 1 then
    begin
      J := TJson.New(jkObject);
      { # has no special role in the body }
      ParseForm(PChar(StringReplace(FContent, '#', '%23', [rfReplaceAll])), J);
    end
    else if Pos('multipart/form-data', Kind) = 1 then
    begin
      FInput := TJson.New(jkObject);
      ParseMultipart(HeaderParam(T, 'boundary'));
      J := FInput;
      FInput := nil;
    end;
  end;
  FFilesReady := True;
  if J = nil then J := TJson.New(jkObject);
  if FTrim or FEmptyToNull then Normalize(J);
  { the query fills in what the body lacks; if the key exists in both, the body wins }
  if (J.Kind = jkObject) and (StrScan(PChar(FUrl), '?') <> nil) then
  begin
    Q := QueryAll;
    C := Q.First;
    while C <> nil do
    begin
      if J.Find(C.Key) = nil then J.Add(C.Key, C.Clone);
      C := C.Next;
    end;
  end;
  FInput := J;
end;

{ multipart/form-data. Binary safe: works by position, without relying on #0 }
procedure TRequest.ParseMultipart(const Boundary: string);
var
  Mark, Head, Line, Name, FileName, Mime, Disp, Value: string;
  Pos0, HeadEnd, Stop, Parts, NextFile: SizeInt;
  I: LongInt;
  F: TUploadedFile;
  HasFileName, Plain: System.Boolean;
  P: PChar;

  procedure Bad;
  begin
    Abort(400, Trans('http.invalid_multipart'));
  end;

  function NextLine: string;
  var
    Start: PChar;
  begin
    Start := P;
    while not (P^ in [#0, #13, #10]) do Inc(P);
    SetString(Result, Start, P - Start);
    while P^ in [#13, #10] do Inc(P);
  end;

begin
  if (Boundary = '') or (Length(Boundary) > 200) then Bad;
  Mark := '--' + Boundary;
  Parts := 0;
  Pos0 := FindBytes(FContent, Mark, 0);
  if (Pos0 < 0) or ((Pos0 > 0) and (FContent[Pos0] <> #10)) then Bad;
  Inc(Pos0, Length(Mark));
  Mark := #13#10 + Mark;
  repeat
    if Copy(FContent, Pos0 + 1, 2) = '--' then Exit;
    if Copy(FContent, Pos0 + 1, 2) <> #13#10 then Bad;
    Inc(Pos0, 2);
    Inc(Parts);
    if Parts > MaxInputVars then Abort(400, Trans('http.too_many_inputs'));
    HeadEnd := FindBytes(FContent, #13#10#13#10, Pos0);
    if (HeadEnd < 0) or (HeadEnd - Pos0 > 8192) then Bad;
    Head := Copy(FContent, Pos0 + 1, HeadEnd - Pos0);
    Disp := '';
    Mime := '';
    P := PChar(Head);
    while P^ <> #0 do
    begin
      Line := NextLine;
      if CompareText(Copy(Line, 1, 20), 'Content-Disposition:') = 0 then Disp := Trim(Copy(Line, 21, MaxInt))
      else if CompareText(Copy(Line, 1, 13), 'Content-Type:') = 0 then Mime := Trim(Copy(Line, 14, MaxInt));
    end;
    Name := HeaderParam(Disp, 'name');
    if (Name = '') or (Length(Name) > 500) then Bad;
    FileName := HeaderParam(Disp, 'filename*', HasFileName);
    if CompareText(Copy(FileName, 1, 7), 'UTF-8''''') = 0 then
      FileName := UrlDecode(PChar(FileName) + 7, Length(FileName) - 7, False)
    else
    begin
      FileName := HeaderParam(Disp, 'filename', Plain);
      HasFileName := HasFileName or Plain;
    end;
    if not IsValidUtf8(RawUtf8(Name)) or not IsValidUtf8(RawUtf8(FileName)) then Abort(400, Trans('http.invalid_utf8'));

    Pos0 := HeadEnd + 4;
    { empty body: the boundary starts at the very CRLF that ends the headers }
    Stop := FindBytes(FContent, Mark, Pos0 - 2);
    if Stop < 0 then Bad;
    if Stop < Pos0 then Value := '' else Value := Copy(FContent, Pos0 + 1, Stop - Pos0);
    Pos0 := Stop + Length(Mark);

    if HasFileName then
    begin
      FileName := CleanFileName(FileName);
      { file field left blank }
      if (FileName = '') and (Value = '') then Continue;
      if Length(FFiles) >= MaxUploadFiles then Abort(400, Trans('http.too_many_files'));
      F := TUploadedFile.Create;
      F.Field := DotName(Name);
      if F.Field[Length(F.Field)] = '.' then
      begin
        NextFile := 0;
        for I := 0 to High(FFiles) do
          if Pos(F.Field, FFiles[I].Field) = 1 then Inc(NextFile);
        F.Field := F.Field + IntToStr(NextFile);
      end;
      F.ClientName := FileName;
      F.ClientMime := Mime;
      F.Content := Value;
      SetLength(FFiles, Length(FFiles) + 1);
      FFiles[High(FFiles)] := F;
    end
    else
    begin
      if not IsValidUtf8(RawUtf8(Value)) then Abort(400, Trans('http.invalid_utf8'));
      PutField(FInput, Name, Value);
    end;
  until False;
end;

function TRequest.All: TJson;
begin
  if FInput = nil then BuildInput;
  Result := FInput;
end;

function TRequest.Json(const Key: string): TJson;
begin
  Result := All.Get(Key);
end;

function TRequest.Find(const Name: string): TJson;
begin
  if FInput = nil then BuildInput;
  Result := FInput.Get(Name);
  if (Result <> nil) and (Result.Kind = jkNull) then Result := nil;
end;

function TRequest.Only(const Names: array of string): TJson;
var
  I: LongInt;
  J: TJson;
begin
  Result := TJson.New(jkObject);
  for I := 0 to High(Names) do
  begin
    J := All.Get(Names[I]);
    if J = nil then Continue;
    if Pos('.', Names[I]) = 0 then Result.Add(Names[I], J)
    else PutPath(Result, Names[I], J);
  end;
end;

function TRequest.Excluding(const Names: array of string): TJson;
begin
  Result := All.Excluding(Names);
end;

function TRequest.Input(const Name: string; const Default: string): string;
var
  J: TJson;
begin
  J := Find(Name);
  if J = nil then Result := Default else Result := J.AsString;
end;

function TRequest.Str(const Name: string; const Default: string): string;
begin
  Result := Input(Name, Default);
end;

procedure TRequest.WrongType(const Name, Rule: string);
begin
  raise EValidation.WithMessages([Name, Trans('validation.' + Rule, ['attribute', Name])]);
end;

function TRequest.Integer(const Name: string; Default: Int64): Int64;
var
  J: TJson;
begin
  J := Find(Name);
  if (J = nil) or ((J.Kind = jkString) and J.IsBlank) then Exit(Default);
  if not J.TryInt(Result) then WrongType(Name, 'integer');
end;

function TRequest.Float(const Name: string; Default: Double): Double;
var
  J: TJson;
begin
  J := Find(Name);
  if (J = nil) or ((J.Kind = jkString) and J.IsBlank) then Exit(Default);
  if not J.TryFloat(Result) then WrongType(Name, 'numeric');
end;

function TRequest.Money(const Name: string; Default: Currency): Currency;
var
  J: TJson;
  D: Double;
begin
  J := Find(Name);
  if (J = nil) or ((J.Kind = jkString) and J.IsBlank) then Exit(Default);
  if not J.TryFloat(D) or (Abs(D) > 9e14) then
  begin
    WrongType(Name, 'numeric');
    Exit(0);
  end;
  Result := D;
end;

function TRequest.Boolean(const Name: string; Default: System.Boolean): System.Boolean;
var
  J: TJson;
begin
  J := Find(Name);
  if J = nil then Exit(Default);
  case LowerCase(J.AsString) of
    '1', 'true', 'on', 'yes': Result := True;
  else
    Result := False;
  end;
end;

function TRequest.Date(const Name: string; Default: TDateTime): TDateTime;
var
  J: TJson;
begin
  J := Find(Name);
  if (J = nil) or ((J.Kind = jkString) and J.IsBlank) then Exit(Default);
  if (J.Kind <> jkString) or not ParseIsoDate(J.AsString, Result) then WrongType(Name, 'date');
end;

function TRequest.Collect(const Name: string): TJson;
begin
  if Name = '' then Exit(All);
  Result := Find(Name);
  if Result = nil then Exit(TJson.New(jkArray));
  if not (Result.Kind in [jkArray, jkObject]) then Result := ListOf([Result]);
end;

function TRequest.Has(const Name: string): System.Boolean;
begin
  Result := All.Get(Name) <> nil;
end;

function TRequest.Has(const Names: array of string): System.Boolean;
var
  I: LongInt;
begin
  for I := 0 to High(Names) do
    if not Has(Names[I]) then Exit(False);
  Result := True;
end;

function TRequest.HasAny(const Names: array of string): System.Boolean;
var
  I: LongInt;
begin
  for I := 0 to High(Names) do
    if Has(Names[I]) then Exit(True);
  Result := False;
end;

function TRequest.Filled(const Name: string): System.Boolean;
var
  J: TJson;
begin
  J := Find(Name);
  Result := (J <> nil) and not ((J.Kind = jkString) and J.IsBlank);
end;

function TRequest.Filled(const Names: array of string): System.Boolean;
var
  I: LongInt;
begin
  for I := 0 to High(Names) do
    if not Filled(Names[I]) then Exit(False);
  Result := True;
end;

function TRequest.AnyFilled(const Names: array of string): System.Boolean;
var
  I: LongInt;
begin
  for I := 0 to High(Names) do
    if Filled(Names[I]) then Exit(True);
  Result := False;
end;

function TRequest.Missing(const Name: string): System.Boolean;
begin
  Result := not Has(Name);
end;

procedure TRequest.Merge(const Pairs: array of TJsonValue);
var
  I: LongInt;
begin
  if Odd(Length(Pairs)) then raise Exception.Create('Merge expects pairs: field, value');
  if All.Kind <> jkObject then Abort(400, Trans('http.body_not_object'));
  for I := 0 to Length(Pairs) div 2 - 1 do
    FInput.Put(Pairs[I * 2].AsText, Pairs[I * 2 + 1]);
end;

procedure TRequest.MergeIfMissing(const Pairs: array of TJsonValue);
var
  I: LongInt;
begin
  if Odd(Length(Pairs)) then raise Exception.Create('MergeIfMissing expects pairs: field, value');
  for I := 0 to Length(Pairs) div 2 - 1 do
    if Missing(Pairs[I * 2].AsText) then Merge([Pairs[I * 2], Pairs[I * 2 + 1]]);
end;

function TRequest.QueryAll: TJson;
begin
  if FQuery = nil then BuildQuery;
  Result := FQuery;
end;

function TRequest.Query(const Name: string; const Default: string): string;
var
  J: TJson;
begin
  J := QueryAll.Get(Name);
  if (J = nil) or (J.Kind = jkNull) then Result := Default else Result := J.AsString;
end;

function TRequest.QueryInt(const Name: string; Default: Int64): Int64;
begin
  if not TryStrToInt64(Query(Name), Result) then Result := Default;
end;

function TRequest.Files: TUploadedFiles;
begin
  if not FFilesReady then BuildInput;
  Result := FFiles;
end;

function TRequest.GetFile(const Name: string): TUploadedFile;
var
  I: LongInt;
begin
  Files;
  for I := 0 to High(FFiles) do
    if FFiles[I].Field = Name then Exit(FFiles[I]);
  Result := nil;
end;

function TRequest.HasFile(const Name: string): System.Boolean;
begin
  Result := (GetFile(Name) <> nil) or (GetFile(Name + '.0') <> nil);
end;

{ ---- route ---- }

function TRequest.RouteSlice(Index: LongInt): TSlice;
begin
  Result := FValues[Index];
end;

function TRequest.RouteValue(Index: LongInt): string;
var
  S: TSlice;
begin
  S := FValues[Index];
  if S.P = nil then Exit('');
  Result := DecodeText(S.P, S.Len, False);
end;

function TRequest.Route(const Name: string): string;
var
  I: LongInt;
begin
  if FRoute <> nil then
    for I := 0 to High(FRoute.FParams) do
      if FRoute.FParams[I] = Name then Exit(RouteValue(I));
  raise Exception.Create('The route does not have the parameter ' + Name);
end;

function TRequest.RouteInt(const Name: string): Int64;
begin
  if not TryStrToInt64(Route(Name), Result) then Abort(404);
end;

procedure TRequest.SetBound(Index: LongInt; Obj: TBindable);
begin
  if Index >= Length(FModels) then SetLength(FModels, Length(FRoute.FParams));
  FModels[Index] := Obj;
end;

function TRequest.BoundModel(const Name: string): TBindable;
var
  I: LongInt;
begin
  if FRoute <> nil then
    for I := 0 to High(FModels) do
      if FRoute.FParams[I] = Name then Exit(FModels[I]);
  Result := nil;
end;

generic function TRequest.Model<T>(const Name: string): T;
var
  Found: TObject;
begin
  Found := BoundModel(Name);
  if (Found <> nil) and not (Found is T) then
    raise Exception.Create('Parameter ' + Name + ' is bound to ' + Found.ClassName);
  Result := T(Found);
end;

function TRequest.RouteName: string;
begin
  if FRoute = nil then Result := '' else Result := FRoute.FName;
end;

function TRequest.RouteIs(const Pattern: string): System.Boolean;
begin
  Result := (RouteName <> '') and MatchesPattern(Pattern, RouteName);
end;

{ ---- about the request ---- }

function TRequest.IsMethod(const Name: string): System.Boolean;
begin
  Result := CompareText(FMethod, Name) = 0;
end;

function TRequest.Path: string;
var
  P, Stop: PChar;
begin
  P := PChar(FUrl);
  while P^ = '/' do Inc(P);
  Stop := P;
  while not (Stop^ in [#0, '?', '#']) do Inc(Stop);
  while (Stop > P) and (Stop[-1] = '/') do Dec(Stop);
  if Stop = P then Exit('/');
  SetString(Result, P, Stop - P);
end;

function TRequest.IsPath(const Pattern: string): System.Boolean;
var
  P: string;
begin
  P := Path;
  Result := MatchesPattern(Pattern, UrlDecode(PChar(P), Length(P), False));
end;

function TRequest.QueryString: string;
var
  P: PChar;
begin
  P := StrScan(PChar(FUrl), '?');
  if P = nil then Result := '' else Result := P + 1;
end;

function TRequest.Scheme: string;
begin
  if IsSecure then Result := 'https' else Result := 'http';
end;

{ first value of a comma-separated list }
function FirstOf(const S: string): string;
var
  I: LongInt;
begin
  I := Pos(',', S);
  if I = 0 then Result := Trim(S) else Result := Trim(Copy(S, 1, I - 1));
end;

function TRequest.IsSecure: System.Boolean;
var
  S: string;
begin
  Result := FHttps;
  if not FTrusted then Exit;
  S := FirstOf(Header('X-Forwarded-Proto'));
  if S <> '' then Result := CompareText(S, 'https') = 0;
end;

function TRequest.HttpHost: string;
var
  C: Char;
begin
  Result := '';
  if FTrusted then Result := FirstOf(Header('X-Forwarded-Host'));
  if Result = '' then Result := Header('Host');
  for C in Result do
    if not (C in ['A'..'Z', 'a'..'z', '0'..'9', '.', '-', '_', ':', '[', ']']) then
      Abort(400, Trans('http.invalid_host'));
end;

function TRequest.Host: string;
var
  I: LongInt;
begin
  Result := LowerCase(HttpHost);
  if (Result <> '') and (Result[1] = '[') then I := Pos(']:', Result) + 1
  else I := Pos(':', Result);
  if I > 1 then SetLength(Result, I - 1);
end;

function TRequest.Url: string;
begin
  Result := Scheme + '://' + HttpHost;
  if Path <> '/' then Result := Result + '/' + Path;
end;

function TRequest.FullUrl: string;
begin
  Result := Url;
  if QueryString <> '' then Result := Result + '?' + QueryString;
end;

function TRequest.HeaderSlice(const Name: string; out S: TSlice): System.Boolean;
begin
  Result := FindHeader(FHeaders, Name, S);
end;

function TRequest.Header(const Name: string; const Default: string): string;
var
  S: TSlice;
begin
  if HeaderSlice(Name, S) then SetString(Result, S.P, S.Len) else Result := Default;
end;

function TRequest.HasHeader(const Name: string): System.Boolean;
var
  S: TSlice;
begin
  Result := HeaderSlice(Name, S);
end;

function TRequest.BearerToken: string;
var
  S: TSlice;
begin
  Result := '';
  if HeaderSlice('Authorization', S) and (S.Len > 7) and (StrLIComp(S.P, 'Bearer ', 7) = 0) then
  begin
    SetString(Result, S.P + 7, S.Len - 7);
    Result := Trim(Result);
  end;
end;

function TRequest.Cookie(const Name: string; const Default: string): string;
var
  S: TSlice;
  P, Stop, Start, Eq: PChar;
begin
  Result := Default;
  if not HeaderSlice('Cookie', S) then Exit;
  P := S.P;
  Stop := P + S.Len;
  while P < Stop do
  begin
    while (P < Stop) and (P^ in [' ', ';']) do Inc(P);
    Start := P;
    Eq := nil;
    while (P < Stop) and (P^ <> ';') do
    begin
      if (P^ = '=') and (Eq = nil) then Eq := P;
      Inc(P);
    end;
    if (Eq <> nil) and (Eq - Start = Length(Name)) and (CompareByte(Start^, PChar(Name)^, Length(Name)) = 0) then
      Exit(DecodeText(Eq + 1, P - Eq - 1, False));
  end;
end;

function TRequest.UserAgent: string;
begin
  Result := Header('User-Agent');
end;

{ from left (client) to right (last hop) }
function TRequest.Ips: TStringArray;
var
  P, Stop, Start: PChar;
  Line, Item: string;
  N: LongInt;
begin
  Result := nil;
  N := 0;
  if FTrusted then
  begin
    { X-Forwarded-For may come in more than one line: all of them count, in order }
    P := PChar(FHeaders);
    while P^ <> #0 do
    begin
      Stop := P;
      while not (Stop^ in [#0, #10, #13]) do Inc(Stop);
      if StrLIComp(P, 'X-Forwarded-For:', 16) = 0 then
      begin
        SetString(Line, P + 16, Stop - P - 16);
        Start := PChar(Line);
        while Start^ <> #0 do
        begin
          Item := FirstOf(Start);
          while not (Start^ in [#0, ',']) do Inc(Start);
          if Start^ = ',' then Inc(Start);
          Item := CleanIp(Item);
          if Item = '' then Continue;
          SetLength(Result, N + 1);
          Result[N] := Item;
          Inc(N);
          { absurdly long header: keep the last ones, which are the ones that matter }
          if N > 64 then
          begin
            Delete(Result, 0, 32);
            N := Length(Result);
          end;
        end;
      end;
      P := Stop;
      while P^ in [#10, #13] do Inc(P);
    end;
  end;
  SetLength(Result, N + 1);
  Result[N] := FRemoteIp;
end;

function TRequest.Ip: string;
var
  L: TStringArray;
  I: LongInt;
begin
  if not FTrusted then Exit(FRemoteIp);
  L := Ips;
  { The first one, from right to left, that is not one of our proxies. The last one is the connection, already known to be trusted.
    '*' trusts only that one: the rest of the list is written by the client }
  for I := High(L) - 1 downto 0 do
    if not MatchesProxy(L[I], False) then Exit(L[I]);
  Result := L[0];
end;

function TRequest.Accepts(const Types: array of string): System.Boolean;
var
  A, Item: string;
  I, P: LongInt;
begin
  A := LowerCase(Header('Accept'));
  if A = '' then Exit(True);
  while A <> '' do
  begin
    P := Pos(',', A);
    if P = 0 then P := Length(A) + 1;
    Item := Trim(Copy(A, 1, P - 1));
    A := Copy(A, P + 1, MaxInt);
    P := Pos(';', Item);
    if P > 0 then Item := Trim(Copy(Item, 1, P - 1));
    if Item = '' then Continue;
    for I := 0 to High(Types) do
      if MatchesPattern(Item, LowerCase(Types[I])) then Exit(True);
  end;
  Result := False;
end;

function TRequest.WantsJson: System.Boolean;
var
  A: string;
begin
  if FForceJson then Exit(True);
  A := LowerCase(FirstOf(Header('Accept')));
  Result := (Pos('/json', A) > 0) or (Pos('+json', A) > 0);
end;

function TRequest.ExpectsJson: System.Boolean;
var
  A: string;
begin
  A := FirstOf(Header('Accept'));
  Result := WantsJson or ((CompareText(Header('X-Requested-With'), 'XMLHttpRequest') = 0) and
    ((A = '') or (Pos('*/*', A) = 1)));
end;

{ ---- user and attributes ---- }

function TRequest.User: TAuthenticatable;
begin
  Result := FUser;
  if (Result = nil) and Assigned(UserResolver) then Result := UserResolver(Self);
end;

generic function TRequest.User<T>: T;
var
  Found: TObject;
begin
  Found := User();
  if (Found <> nil) and not (Found is T) then
    raise Exception.Create('The authenticated user is ' + Found.ClassName);
  Result := T(Found);
end;

procedure TRequest.SetUser(U: TAuthenticatable);
begin
  FUser := U;
end;

procedure TRequest.SetAttribute(const Name: string; const V: TJsonValue);
var
  Before: TScope;
begin
  if FAttributes = nil then
  begin
    Before := EnterScope;
    try
      FAttributes := TJson.New(jkObject);
    finally
      SwitchScope(Before);
    end;
  end;
  FAttributes.Put(Name, V);
end;

function TRequest.Attribute(const Name: string; const Default: string): string;
var
  J: TJson;
begin
  J := nil;
  if FAttributes <> nil then J := FAttributes.Find(Name);
  if J = nil then Result := Default else Result := J.AsString;
end;

procedure TRequest.AddResponseHeader(const Name, Value: string);
begin
  CheckHeader(Name, Value);
  if FOutHeaders <> '' then FOutHeaders := FOutHeaders + #13#10;
  FOutHeaders := FOutHeaders + Name + ': ' + Value;
end;

procedure TRequest.AddRawResponseHeaders(const Lines: string);
begin
  if Lines = '' then Exit;
  if FOutHeaders = '' then FOutHeaders := Lines
  else FOutHeaders := FOutHeaders + #13#10 + Lines;
end;

procedure TRequest.ForceJson;
begin
  FForceJson := True;
end;

{ ---- validation and bind ---- }

function TRequest.Validate(const Rules: array of string): TJson;
begin
  Result := Validate(Rules, []);
end;

function TRequest.Validate(const Rules, Messages: array of string): TJson;
var
  V: TValidator;
begin
  V := TValidator.Make(All, Rules, Messages, []);
  V.Files := Files;
  V.Validate;
  Result := V.Validated;
end;

function TRequest.InputSource: TJson;
begin
  Result := All;
end;

procedure TRequest.SetProp(Obj: TObject; P: PPropInfo; const Where: string; J: TJson);
var
  I: Int64;
  D: Double;
  T: TDateTime;
  Child: TObject;
  E: LongInt;
begin
  case P^.PropType^.Kind of
    tkBool: SetOrdProp(Obj, P, Ord(J.AsBool or (LowerCase(J.AsString) = 'on') or (LowerCase(J.AsString) = 'yes')));
    tkInteger, tkInt64:
      begin
        if (J.Kind = jkString) and J.IsBlank then Exit;
        if not J.TryInt(I) then WrongType(Where, 'integer');
        if (P^.PropType^.Kind = tkInteger) and
           ((I < GetTypeData(P^.PropType)^.MinValue) or (I > GetTypeData(P^.PropType)^.MaxValue)) and
           (GetTypeData(P^.PropType)^.OrdType <> otULong) then
          WrongType(Where, 'integer');
        if P^.PropType^.Kind = tkInteger then SetOrdProp(Obj, P, I) else SetInt64Prop(Obj, P, I);
      end;
    tkEnumeration:
      begin
        E := GetEnumValue(P^.PropType, J.AsString);
        if E < 0 then WrongType(Where, 'enum');
        SetOrdProp(Obj, P, E);
      end;
    tkAString:
      begin
        if J.Kind in [jkArray, jkObject] then WrongType(Where, 'string');
        SetStrProp(Obj, P, J.AsString);
      end;
    tkFloat:
      begin
        if (J.Kind = jkString) and J.IsBlank then Exit;
        if (P^.PropType = TypeInfo(TDateTime)) or (P^.PropType = TypeInfo(TDate)) then
        begin
          if not ParseIsoDate(J.AsString, T) then WrongType(Where, 'date');
          SetFloatProp(Obj, P, T);
        end
        else
        begin
          if not J.TryFloat(D) then WrongType(Where, 'numeric');
          SetFloatProp(Obj, P, D);
        end;
      end;
    tkClass:
      if GetTypeData(P^.PropType)^.ClassType.InheritsFrom(TJson) then SetObjectProp(Obj, P, J)
      else if GetTypeData(P^.PropType)^.ClassType.InheritsFrom(TManaged) then
      begin
        if J.Kind <> jkObject then WrongType(Where, 'array');
        Child := GetTypeData(P^.PropType)^.ClassType.Create;
        SetObjectProp(Obj, P, Child);
        Fill(Child, J, Where + '.');
      end;
  end;
end;

procedure TRequest.Fill(Obj: TObject; Source: TJson; const Prefix: string);
var
  Props: PPropList;
  I, N: LongInt;
  J: TJson;
  Name: string;
begin
  if Obj.ClassInfo = nil then raise Exception.Create(Obj.ClassName + ' has no published properties');
  Props := nil;
  N := GetPropList(PTypeInfo(Obj.ClassInfo), Props);
  try
    for I := 0 to N - 1 do
    begin
      if Props^[I]^.SetProc = nil then Continue;
      Name := SnakeCase(Props^[I]^.Name);
      J := Source.Find(Name);
      if (J <> nil) and (J.Kind <> jkNull) then SetProp(Obj, Props^[I], Prefix + Name, J);
    end;
  finally
    if Props <> nil then FreeMem(Props);
  end;
end;

procedure TRequest.Bind(Obj: TObject);
begin
  Fill(Obj, InputSource, '');
end;

generic function TRequest.Bind<T>: T;
begin
  Result := T.Create;
  if not (TObject(Result) is TManaged) then Scope.Own(Result);
  Bind(TObject(Result));
end;

{ ---------- TFormRequest ---------- }

function TFormRequest.Authorize: System.Boolean;
begin
  Result := True;
end;

function TFormRequest.Messages: TStringArray;
begin
  Result := nil;
end;

function TFormRequest.Attributes: TStringArray;
begin
  Result := nil;
end;

procedure TFormRequest.PrepareForValidation;
begin
end;

procedure TFormRequest.After(Validator: TValidator);
begin
end;

procedure TFormRequest.PassedValidation;
begin
end;

procedure TFormRequest.FailedValidation(Validator: TValidator);
begin
  Validator.Validate;
end;

procedure TFormRequest.FailedAuthorization;
begin
  Abort(403);
end;

function TFormRequest.StopOnFirstFailure: System.Boolean;
begin
  Result := False;
end;

function TFormRequest.ValidationData: TJson;
begin
  Result := All;
end;

procedure TFormRequest.ValidateResolved;
var
  V: TValidator;
begin
  PrepareForValidation;
  if not Authorize then FailedAuthorization;
  V := TValidator.Make(ValidationData, Rules, [], []);
  { only called if there are errors }
  V.MessagesFrom := @Messages;
  V.AttributesFrom := @Attributes;
  V.Files := Files;
  V.StopOnFirstFailure(StopOnFirstFailure);
  V.After(@After);
  if V.Fails then
  begin
    FailedValidation(V);
    V.Validate; { an overridden FailedValidation must not let invalid data through }
  end;
  FValidated := V.Validated;
  PassedValidation;
end;

function TFormRequest.Validated: TJson;
begin
  if FValidated = nil then raise Exception.Create(ClassName + '.Validated called before validation');
  Result := FValidated;
end;

function TFormRequest.Validated(const Key: string; const Default: string): string;
var
  J: TJson;
begin
  J := Safe;
  J := J.Get(Key);
  if (J = nil) or (J.Kind = jkNull) then Result := Default else Result := J.AsString;
end;

function TFormRequest.Safe: TJson;
begin
  Result := Validated;
end;

function TFormRequest.InputSource: TJson;
begin
  Result := Validated;
end;

{ ---------- TResponse ---------- }

destructor TResponse.Destroy;
begin
  FStream.Free;
  inherited Destroy;
end;

function TResponse.JsonText(const S: string; AStatus: LongInt): TResponse;
begin
  FStatus := AStatus;
  FContent := S;
  FType := 'application/json';
  Result := Self;
end;

function TResponse.Json(Data: TObject; AStatus: LongInt): TResponse;
begin
  Result := JsonText(ObjectToJson(Data), AStatus);
end;

function TResponse.Json(const Pairs: array of TJsonValue; AStatus: LongInt): TResponse;
begin
  Result := JsonText(ObjectToJson(Obj(Pairs)), AStatus);
end;

{ "!..." is an internal server command (send a file from disk): it must never come from outside }
function SafeType(const S: string): string;
begin
  CheckHeader('Content-Type', S);
  if (S = '') or (S[1] = '!') then Result := 'application/octet-stream' else Result := S;
end;

function TResponse.Make(const Text: string; AStatus: LongInt; const ContentType: string): TResponse;
begin
  FStatus := AStatus;
  FContent := Text;
  FType := SafeType(ContentType);
  Result := Self;
end;

function TResponse.NoContent(AStatus: LongInt): TResponse;
begin
  FStatus := AStatus;
  FContent := '';
  FType := '';
  Result := Self;
end;

function TResponse.Redirect(const ToUrl: string; AStatus: LongInt): TResponse;
begin
  case AStatus of
    201, 301, 302, 303, 307, 308: ;
  else
    raise Exception.Create('Invalid redirect status: ' + IntToStr(AStatus));
  end;
  NoContent(AStatus);
  Result := Header('Location', ToUrl);
end;

function MimeOf(const FileName: string): string;
begin
  case LowerCase(ExtractFileExt(FileName)) of
    '.json': Result := 'application/json';
    '.pdf': Result := 'application/pdf';
    '.txt', '.log': Result := 'text/plain; charset=utf-8';
    '.csv': Result := 'text/csv; charset=utf-8';
    '.xml': Result := 'application/xml';
    '.html', '.htm': Result := 'text/html; charset=utf-8';
    '.png': Result := 'image/png';
    '.jpg', '.jpeg': Result := 'image/jpeg';
    '.gif': Result := 'image/gif';
    '.webp': Result := 'image/webp';
    '.svg': Result := 'image/svg+xml';
    '.zip': Result := 'application/zip';
    '.gz': Result := 'application/gzip';
    '.mp4': Result := 'video/mp4';
    '.mp3': Result := 'audio/mpeg';
    '.xls': Result := 'application/vnd.ms-excel';
    '.xlsx': Result := 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
    '.doc': Result := 'application/msword';
    '.docx': Result := 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
  else
    Result := 'application/octet-stream';
  end;
end;

{ ASCII name for old clients and filename* with the real name }
function Attachment(const Name: string): string;
var
  C: Char;
  Ascii: string;
begin
  Ascii := '';
  for C in Name do
    if C in [' '..'~'] - ['"', '\', '/', '%'] then Ascii := Ascii + C
    else if (Ascii = '') or (Ascii[Length(Ascii)] <> '_') then Ascii := Ascii + '_';
  Result := 'attachment; filename="' + Ascii + '"';
  if Ascii <> Name then Result := Result + '; filename*=UTF-8''''' + UrlEncode(Name);
end;

function TResponse.Inline(const FileName: string): TResponse;
begin
  { ExpandFileName: the server opens the file later, in another thread }
  if not FileExists(FileName) or DirectoryExists(FileName) then
    raise Exception.Create('File not found: ' + FileName);
  FStatus := 200;
  FContent := '';
  FFile := ExpandFileName(FileName);
  FType := MimeOf(FileName);
  Result := Self;
end;

function TResponse.Download(const FileName: string; const Name: string): TResponse;
begin
  Inline(FileName);
  if Name = '' then Result := Header('Content-Disposition', Attachment(ExtractFileName(FileName)))
  else Result := Header('Content-Disposition', Attachment(Name));
end;

function TResponse.Stream(AStream: TStream; const ContentType: string; const DownloadName: string): TResponse;
begin
  FreeAndNil(FStream);
  FStream := AStream;
  FStatus := 200;
  FContent := '';
  FType := SafeType(ContentType);
  if DownloadName <> '' then Header('Content-Disposition', Attachment(DownloadName));
  Result := Self;
end;

function TResponse.TakeStream: TStream;
begin
  Result := FStream;
  FStream := nil;
end;

function TResponse.IsStream: System.Boolean;
begin
  Result := FStream <> nil;
end;

function TResponse.SetStatus(AStatus: LongInt): TResponse;
begin
  if (AStatus < 200) or (AStatus > 599) then raise Exception.Create('Invalid HTTP status: ' + IntToStr(AStatus));
  FStatus := AStatus;
  Result := Self;
end;

function TResponse.SetContent(const S: string): TResponse;
begin
  FContent := S;
  Result := Self;
end;

{ line of a header inside the text; 0 if there is none }
function FindLine(const Headers, Name: string; out Len: LongInt): LongInt;
var
  I, Start: LongInt;
begin
  Start := 1;
  Len := 0;
  while Start <= Length(Headers) do
  begin
    I := Start;
    while (I <= Length(Headers)) and (Headers[I] <> #13) do Inc(I);
    if (I - Start > Length(Name)) and (Headers[Start + Length(Name)] = ':') and
       (StrLIComp(@Headers[Start], PChar(Name), Length(Name)) = 0) then
    begin
      Len := I - Start;
      Exit(Start);
    end;
    Start := I + 2;
  end;
  Result := 0;
end;

function TResponse.GetHeader(const Name: string): string;
var
  I, Len: LongInt;
begin
  if CompareText(Name, 'Content-Type') = 0 then Exit(FType);
  I := FindLine(FHeaders, Name, Len);
  if I = 0 then Result := ''
  else Result := Trim(Copy(FHeaders, I + Length(Name) + 1, Len - Length(Name) - 1));
end;

function TResponse.WithoutHeader(const Name: string): TResponse;
var
  I, Len: LongInt;
begin
  Result := Self;
  repeat
    I := FindLine(FHeaders, Name, Len);
    if I = 0 then Exit;
    Delete(FHeaders, I, Len + 2);
    { it was the last line: the line break of the previous one is left over }
    if (Length(FHeaders) >= 2) and (I > Length(FHeaders)) then SetLength(FHeaders, Length(FHeaders) - 2);
  until False;
end;

procedure TResponse.AppendRawHeaders(const Lines: string);
begin
  if Lines = '' then Exit;
  if FHeaders = '' then FHeaders := Lines
  else FHeaders := FHeaders + #13#10 + Lines;
end;

function TResponse.Header(const Name, Value: string; Replace: System.Boolean): TResponse;
begin
  Result := Self;
  CheckHeader(Name, Value);
  if CompareText(Name, 'Content-Type') = 0 then
  begin
    FType := SafeType(Value);
    Exit;
  end;
  { the server computes it; two different values confuse proxies }
  if (CompareText(Name, 'Content-Length') = 0) or (CompareText(Name, 'Transfer-Encoding') = 0) then Exit;
  if Replace and (FHeaders <> '') then WithoutHeader(Name);
  AppendRawHeaders(Name + ': ' + Value);
end;

function TResponse.WithHeaders(const Pairs: array of string): TResponse;
var
  I: LongInt;
begin
  if Odd(Length(Pairs)) then raise Exception.Create('WithHeaders expects pairs: name, value');
  for I := 0 to Length(Pairs) div 2 - 1 do Header(Pairs[I * 2], Pairs[I * 2 + 1]);
  Result := Self;
end;

function HttpDate(D: TDateTime): string;
const
  Days: array[1..7] of string = ('Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat');
  Months: array[1..12] of string = ('Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec');
var
  Y, M, Day: Word;
begin
  DecodeDate(D, Y, M, Day);
  Result := Days[DayOfWeek(D)] + ', ' + FormatDateTime('dd', D) + ' ' + Months[M] + ' ' + FormatDateTime('yyyy hh":"nn":"ss', D) + ' GMT';
end;

function TResponse.Cookie(const Name, Value: string; Minutes: Int64; const Path: string; const Domain: string;
  Secure: System.Boolean; HttpOnly: System.Boolean; const SameSite: string): TResponse;
var
  S: string;
  C: Char;
begin
  if Name = '' then raise Exception.Create('Cookie without a name');
  for C in Name do
    if not (C in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_', '.']) then raise Exception.Create('Invalid cookie name');
  if (Pos(';', Path) > 0) or (Pos(';', Domain) > 0) or (Pos(';', SameSite) > 0) then
    raise Exception.Create('Cookie with ; in an attribute');
  S := Name + '=' + UrlEncode(Value);
  if Minutes <> 0 then
    S := S + '; Expires=' + HttpDate(LocalTimeToUniversal(Now) + Minutes / 1440) + '; Max-Age=' +
      IntToStr(Minutes * 60 * Ord(Minutes > 0));
  if Path <> '' then S := S + '; Path=' + Path;
  if Domain <> '' then S := S + '; Domain=' + Domain;
  if Secure then S := S + '; Secure';
  if HttpOnly then S := S + '; HttpOnly';
  if SameSite <> '' then S := S + '; SameSite=' + SameSite;
  Result := Header('Set-Cookie', S, False);
end;

function TResponse.WithoutCookie(const Name: string; const Path: string; const Domain: string): TResponse;
begin
  Result := Cookie(Name, '', -5 * 365 * 24 * 60, Path, Domain);
end;

{ ---------- TMiddleware ---------- }

procedure TMiddleware.Terminate(Request: TRequest; Response: TResponse);
begin
end;

class function TMiddleware.Enabled(const Params: TStringArray): System.Boolean;
begin
  Result := True;
end;

procedure TMiddleware.Attach(Pipe: TPipeline; NextStep: LongInt; const AArgs: TStringArray);
begin
  FPipe := Pipe;
  FNextStep := NextStep;
  FArgs := AArgs;
end;

function TMiddleware.CallNext(Request: TRequest): TResponse;
begin
  Result := FPipe.Run(Request, FNextStep);
end;

function TMiddleware.Arg(Index: LongInt; const Default: string): string;
begin
  if (Index >= 0) and (Index < Length(FArgs)) then Result := FArgs[Index] else Result := Default;
end;

function TBeforeMiddleware.Handle(Request: TRequest; Next: TNext): TResponse;
begin
  Result := Before(Request, Args);
  if Result = nil then Result := Next(Request);
end;

initialization
  SetLength(TrimExcept, 3);
  TrimExcept[0] := 'current_password';
  TrimExcept[1] := 'password';
  TrimExcept[2] := 'password_confirmation';

finalization
  TrimExcept := nil;
  Proxies := nil;

end.
