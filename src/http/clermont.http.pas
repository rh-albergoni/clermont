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
    Data: PChar;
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
    function HeaderSlice(const Name: string; out Slice: TSlice): Boolean;
    procedure BuildInput;
    procedure BuildQuery;
    procedure DoBuildInput;
    procedure DoBuildQuery;
    procedure ParseMultipart(const Boundary: string);
    procedure Normalize(AJson: TJson);
    function Find(const Name: string): TJson;
    procedure WrongType(const Name, Rule: string);
    procedure SetProp(Obj: TObject; Prop: PPropInfo; const Where: string; AJson: TJson);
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
    procedure SetUser(AUser: TAuthenticatable);
    { only the one given to SetUser, without asking the guards }
    property AssignedUser: TAuthenticatable read FUser;
    { Clermont.Auth state for this request; lives in its scope }
    property AuthState: TManaged read FAuthState write FAuthState;

    { ---- free-form data, for a middleware to pass something along ---- }
    procedure SetAttribute(const Name: string; const Value: TJsonValue);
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
    procedure Context(Https: System.Boolean; AUser: TAuthenticatable);
    function ToRaw: TRawRequest;
    procedure SetBound(Index: LongInt; Obj: TBindable);
    { parameter still encoded; Data = nil if missing }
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

  { Response. The methods return the response itself: Response.Json(Customer, 201).Header('X-A', 'b') }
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
    function JsonText(const Text: string; AStatus: LongInt = 200): TResponse;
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
    function SetContent(const Text: string): TResponse;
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
function SwitchRequest(Request: TRequest): TRequest;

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
function FindHeader(const Headers, Name: string; out Slice: TSlice): System.Boolean;
function UrlDecode(Cursor: PChar; Len: LongInt; Plus: System.Boolean): string;
function UrlEncode(const Text: string): string;
{ * wildcard: 'api/*' matches 'api/x/y' }
function MatchesPattern(const Pattern, Value: string): System.Boolean;
function VerbName(Verb: TVerb): string;
function ParseVerb(const Method: string; out Verb: TVerb): System.Boolean;
{ 'GET, HEAD, POST' }
function VerbList(Verbs: TVerbs): string;
{ compares secrets in constant time }
function SafeEquals(const Left, Right: string): System.Boolean;
{ ISO date; False if invalid }
function ParseIsoDate(const Text: string; out Moment: TDateTime): System.Boolean;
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

function SwitchRequest(Request: TRequest): TRequest;
begin
  Result := Current;
  Current := Request;
  if (Result = nil) and (Request <> nil) and (RequestStarting <> nil) then RequestStarting();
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

function HexDigit(Character: Char): LongInt; inline;
begin
  case Character of
    '0'..'9': Result := Ord(Character) - 48;
    'a'..'f': Result := Ord(Character) - 87;
    'A'..'F': Result := Ord(Character) - 55;
  else
    Result := -1;
  end;
end;

function UrlDecode(Cursor: PChar; Len: LongInt; Plus: System.Boolean): string;
var
  Stop, Scan: PChar;
begin
  Result := '';
  if Len <= 0 then Exit;
  SetLength(Result, Len);
  Scan := PChar(Result);
  Stop := Cursor + Len;
  while Cursor < Stop do
  begin
    if (Cursor^ = '%') and (Cursor + 2 < Stop) and (HexDigit(Cursor[1]) >= 0) and (HexDigit(Cursor[2]) >= 0) then
    begin
      Scan^ := Chr(HexDigit(Cursor[1]) * 16 + HexDigit(Cursor[2]));
      Inc(Cursor, 2);
    end
    else if Plus and (Cursor^ = '+') then Scan^ := ' '
    else Scan^ := Cursor^;
    Inc(Cursor);
    Inc(Scan);
  end;
  SetLength(Result, Scan - PChar(Result));
end;

function UrlEncode(const Text: string): string;
const
  Hex: array[0..15] of Char = '0123456789ABCDEF';
var
  Character: Char;
begin
  Result := '';
  for Character in Text do
    if Character in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_', '.', '~'] then Result := Result + Character
    else Result := Result + '%' + Hex[Ord(Character) shr 4] + Hex[Ord(Character) and 15];
end;

{ text that came encoded in the URL or in a form: it must be UTF-8, or it breaks the JSON }
function DecodeText(Cursor: PChar; Len: LongInt; Plus: System.Boolean): string;
begin
  Result := UrlDecode(Cursor, Len, Plus);
  if (Result <> '') and not IsValidUtf8(RawUtf8(Result)) then Abort(400, Trans('http.invalid_utf8'));
end;

function MatchesPattern(const Pattern, Value: string): System.Boolean;
var
  Cursor, Scan, Star, Back: PChar;
begin
  { scan that backtracks to the last *, without recursion }
  Cursor := PChar(Pattern);
  Scan := PChar(Value);
  Star := nil;
  Back := nil;
  while Scan^ <> #0 do
    if Cursor^ = '*' then
    begin
      Star := Cursor;
      Inc(Cursor);
      Back := Scan;
    end
    else if Cursor^ = Scan^ then
    begin
      Inc(Cursor);
      Inc(Scan);
    end
    else if Star <> nil then
    begin
      Cursor := Star + 1;
      Inc(Back);
      Scan := Back;
    end
    else
      Exit(False);
  while Cursor^ = '*' do Inc(Cursor);
  Result := Cursor^ = #0;
end;

function VerbName(Verb: TVerb): string;
begin
  Result := VerbNames[Verb];
end;

function ParseVerb(const Method: string; out Verb: TVerb): System.Boolean;
begin
  for Verb in TVerb do
    if (Length(Method) = Length(VerbNames[Verb])) and
       (CompareByte(PChar(Method)^, PChar(VerbNames[Verb])^, Length(Method)) = 0) then Exit(True);
  Verb := vGet;
  Result := False;
end;

function VerbList(Verbs: TVerbs): string;
var
  Verb: TVerb;
begin
  Result := '';
  for Verb in Verbs do
  begin
    if Result <> '' then Result := Result + ', ';
    Result := Result + VerbNames[Verb];
  end;
end;

function SafeEquals(const Left, Right: string): System.Boolean;
var
  I, Diff: LongInt;
begin
  Diff := Length(Left) xor Length(Right);
  for I := 1 to Length(Left) do
    if I <= Length(Right) then Diff := Diff or (Ord(Left[I]) xor Ord(Right[I]));
  Result := Diff = 0;
end;

{ UTC to the app time zone (app.timezone; without it, the system one) }
function FromUtc(Moment: TDateTime): TDateTime;
var
  Before, After: LongInt;
begin
  { AppUtcOffset wants the local time, which is what we are looking for: tries the offsets before and after }
  Before := AppUtcOffset(Moment - 1);
  After := AppUtcOffset(Moment + 1);
  Result := Moment + Before / 1440;
  if (Before <> After) and (AppUtcOffset(Result) <> Before) then Result := Moment + After / 1440;
end;

function ParseIsoDate(const Text: string; out Moment: TDateTime): System.Boolean;
var
  Cursor: PChar;
  Year, Month, Day, Hour, Minute, Sec, Ms, OffH, OffM, Digits: LongInt;
  Instant: TDateTime;
  Zone: Char;

  function Number(Count: LongInt; out Value: LongInt): System.Boolean;
  begin
    Value := 0;
    while Count > 0 do
    begin
      if not (Cursor^ in ['0'..'9']) then Exit(False);
      Value := Value * 10 + Ord(Cursor^) - 48;
      Inc(Cursor);
      Dec(Count);
    end;
    Result := True;
  end;

begin
  Moment := 0;
  Result := False;
  Cursor := PChar(Text);
  Hour := 0; Minute := 0; Sec := 0; Ms := 0;
  if not Number(4, Year) or (Cursor^ <> '-') then Exit;
  Inc(Cursor);
  if not Number(2, Month) or (Cursor^ <> '-') then Exit;
  Inc(Cursor);
  if not Number(2, Day) or not TryEncodeDate(Year, Month, Day, Moment) then Exit;
  if Cursor^ = #0 then Exit(True);
  if not (Cursor^ in ['T', 't', ' ']) then Exit;
  Inc(Cursor);
  if not Number(2, Hour) or (Cursor^ <> ':') then Exit;
  Inc(Cursor);
  if not Number(2, Minute) then Exit;
  if Cursor^ = ':' then
  begin
    Inc(Cursor);
    if not Number(2, Sec) then Exit;
    if Cursor^ = '.' then
    begin
      Inc(Cursor);
      Digits := 0;
      while Cursor^ in ['0'..'9'] do
      begin
        if Digits < 3 then Ms := Ms * 10 + Ord(Cursor^) - 48;
        Inc(Digits);
        Inc(Cursor);
      end;
      if Digits = 0 then Exit;
      while Digits < 3 do
      begin
        Ms := Ms * 10;
        Inc(Digits);
      end;
    end;
  end;
  if not TryEncodeTime(Hour, Minute, Sec, Ms, Instant) then Exit;
  Moment := Moment + Instant;
  if Cursor^ = #0 then Exit(True);
  Zone := Cursor^;
  Inc(Cursor);
  if Zone in ['Z', 'z'] then
  begin
    Moment := FromUtc(Moment);
    Exit(Cursor^ = #0);
  end;
  if not (Zone in ['+', '-']) or not Number(2, OffH) then Exit;
  if Cursor^ = ':' then Inc(Cursor);
  if not Number(2, OffM) or (Cursor^ <> #0) or (OffH > 14) or (OffM > 59) then Exit;
  Instant := (OffH * 60 + OffM) / 1440;
  if Zone = '+' then Moment := Moment - Instant else Moment := Moment + Instant;
  Moment := FromUtc(Moment);
  Result := True;
end;

procedure CheckHeader(const Name, Value: string);
var
  Character: Char;
begin
  if Name = '' then raise Exception.Create('Header without a name');
  for Character in Name do
    if not (Character in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_', '.']) then
      raise Exception.Create('Invalid header name');
  { a line break here would allow header injection }
  for Character in Value do
    if Character in [#0..#8, #10..#31, #127] then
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
  Position, Count, Depth: LongInt;
  Last, IsArray: System.Boolean;

  procedure ToObject(Json: TJson);
  var
    Child, Copy: TJson;
    Index: LongInt;
  begin
    { array that received a named key: becomes an object with the indexes as keys }
    Copy := TJson.New(jkObject);
    Index := 0;
    Child := Json.First;
    while Child <> nil do
    begin
      Copy.Put(IntToStr(Index), Child);
      Inc(Index);
      Child := Child.Next;
    end;
    Json.Assign(Copy);
  end;

begin
  Position := Pos('[', Name);
  if (Position <= 1) or (Name[Length(Name)] <> ']') then
  begin
    Root.Put(Name, Value);
    Exit;
  end;
  Node := Root;
  Key := Copy(Name, 1, Position - 1);
  Rest := Copy(Name, Position, MaxInt);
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
    Count := Pos(']', Rest);
    if (Rest[1] <> '[') or (Count = 0) then
    begin
      Root.Put(Name, Value);
      Exit;
    end;
    if (Child = nil) or not (Child.Kind in [jkArray, jkObject]) then
    begin
      if (Count = 2) or (Copy(Rest, 2, Count - 2) = '0') then Child := TJson.New(jkArray)
      else Child := TJson.New(jkObject);
      if IsArray then Node.Add('', Child)
      else
      begin
        Node.Remove(Key);
        Node.Add(Key, Child);
      end;
    end;
    Key := Copy(Rest, 2, Count - 2);
    Rest := Copy(Rest, Count + 1, MaxInt);
    Node := Child;
  until False;
end;

procedure ParseForm(Cursor: PChar; Root: TJson);
var
  Start, Eq: PChar;
  Name, Value: string;
  Count: LongInt;
begin
  Count := 0;
  while not (Cursor^ in [#0, '#']) do
  begin
    Start := Cursor;
    Eq := nil;
    while not (Cursor^ in [#0, '&', '#']) do
    begin
      if (Cursor^ = '=') and (Eq = nil) then Eq := Cursor;
      Inc(Cursor);
    end;
    if Eq = nil then Eq := Cursor;
    Name := DecodeText(Start, Eq - Start, True);
    if Name <> '' then
    begin
      Inc(Count);
      if Count > MaxInputVars then Abort(400, Trans('http.too_many_inputs'));
      if Eq < Cursor then Inc(Eq);
      Value := DecodeText(Eq, Cursor - Eq, True);
      PutField(Root, Name, Value);
    end;
    if Cursor^ = '&' then Inc(Cursor);
  end;
end;

{ value of a header attribute: form-data; name="x"; filename="y" }
function HeaderParam(const Line, Name: string; out Found: System.Boolean): string; overload;
var
  Cursor, Start: PChar;
  Key: string;
begin
  Result := '';
  Found := False;
  Cursor := PChar(Line);
  while not (Cursor^ in [#0, ';']) do Inc(Cursor);
  while Cursor^ = ';' do
  begin
    Inc(Cursor);
    while Cursor^ in [' ', #9] do Inc(Cursor);
    Start := Cursor;
    while not (Cursor^ in [#0, '=', ';']) do Inc(Cursor);
    SetString(Key, Start, Cursor - Start);
    Result := '';
    if Cursor^ = '=' then
    begin
      Inc(Cursor);
      if Cursor^ = '"' then
      begin
        Inc(Cursor);
        while not (Cursor^ in [#0, '"']) do
        begin
          if (Cursor^ = '\') and (Cursor[1] in ['"', '\']) then Inc(Cursor);
          Result := Result + Cursor^;
          Inc(Cursor);
        end;
        if Cursor^ = '"' then Inc(Cursor);
        while not (Cursor^ in [#0, ';']) do Inc(Cursor);
      end
      else
      begin
        Start := Cursor;
        while not (Cursor^ in [#0, ';']) do Inc(Cursor);
        SetString(Result, Start, Cursor - Start);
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
  Cursor, Stop: PChar;
  Index: SizeInt;
begin
  Cursor := PChar(Data) + From;
  Stop := PChar(Data) + Length(Data) - Length(Needle);
  while Cursor <= Stop do
  begin
    Index := IndexByte(Cursor^, Stop - Cursor + 1, Ord(Needle[1]));
    if Index < 0 then Exit(-1);
    Inc(Cursor, Index);
    if CompareByte(Cursor^, Needle[1], Length(Needle)) = 0 then Exit(Cursor - PChar(Data));
    Inc(Cursor);
  end;
  Result := -1;
end;

{ 'photos[]' -> 'photos.', 'docs[id]' -> 'docs.id' }
function DotName(const Text: string): string;
var
  Character: Char;
begin
  Result := '';
  for Character in Text do
    if Character = '[' then Result := Result + '.'
    else if Character <> ']' then Result := Result + Character;
end;

function CleanFileName(const Text: string): string;
var
  Size: LongInt;
  Character: Char;
begin
  { some clients send the full path }
  Size := Length(Text);
  while (Size > 0) and not (Text[Size] in ['/', '\']) do Dec(Size);
  Result := '';
  for Character in Copy(Text, Size + 1, MaxInt) do
    if not (Character in [#0..#31, #127]) then Result := Result + Character;
  if (Result = '.') or (Result = '..') then Result := '';
end;

{ sets a value at 'a.b.c', creating the objects along the path }
procedure PutPath(Root: TJson; const Path: string; Value: TJson);
var
  Position: LongInt;
  Key, Rest: string;
  Child: TJson;
begin
  Rest := Path;
  repeat
    Position := Pos('.', Rest);
    if Position = 0 then
    begin
      Root.Put(Rest, Value);
      Exit;
    end;
    Key := Copy(Rest, 1, Position - 1);
    Rest := Copy(Rest, Position + 1, MaxInt);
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

function ParseIp4(const Text: string; out Value: Cardinal): System.Boolean;
var
  Cursor: PChar;
  I, Count, Digits: LongInt;
begin
  Value := 0;
  Cursor := PChar(Text);
  for I := 1 to 4 do
  begin
    Count := 0;
    Digits := 0;
    while Cursor^ in ['0'..'9'] do
    begin
      Count := Count * 10 + Ord(Cursor^) - 48;
      Inc(Digits);
      Inc(Cursor);
      if Digits > 3 then Exit(False);
    end;
    if (Digits = 0) or (Count > 255) then Exit(False);
    Value := (Value shl 8) or Cardinal(Count);
    if I < 4 then
    begin
      if Cursor^ <> '.' then Exit(False);
      Inc(Cursor);
    end;
  end;
  Result := Cursor^ = #0;
end;

{ strips the port and brackets; '' if it does not look like an IP }
function CleanIp(const Text: string): string;
var
  Position: LongInt;
  Value: Cardinal;
  Character: Char;
begin
  Result := Trim(Text);
  if (Result <> '') and (Result[1] = '[') then
  begin
    Position := Pos(']', Result);
    if Position = 0 then Exit('');
    Result := Copy(Result, 2, Position - 2);
  end
  else if (Pos('.', Result) > 0) and (Pos(':', Result) > 0) and (Pos('::', Result) = 0) then
    Result := Copy(Result, 1, Pos(':', Result) - 1);
  if ParseIp4(Result, Value) then Exit;
  if (Pos(':', Result) = 0) or (Length(Result) > 45) then Exit('');
  for Character in Result do
    if not (Character in ['0'..'9', 'a'..'f', 'A'..'F', ':', '.']) then Exit('');
end;

procedure SetTrustedProxies(const List: array of string);
var
  I, Position, Bits: LongInt;
  Text: string;
begin
  Proxies := nil;
  SetLength(Proxies, Length(List));
  for I := 0 to High(List) do
  begin
    Text := Trim(List[I]);
    Proxies[I].Any := (Text = '*') or (Text = '**');
    if Proxies[I].Any then Continue;
    Bits := 32;
    Position := Pos('/', Text);
    if (Position > 0) and (Pos(':', Text) = 0) then
    begin
      Bits := StrToIntDef(Copy(Text, Position + 1, 9), -1);
      if (Bits < 0) or (Bits > 32) then raise Exception.Create('Invalid trusted proxy: ' + Text);
      Text := Copy(Text, 1, Position - 1);
    end;
    if ParseIp4(Text, Proxies[I].Net) then
    begin
      if Bits = 0 then Proxies[I].Mask := 0 else Proxies[I].Mask := Cardinal($FFFFFFFF) shl (32 - Bits);
      Proxies[I].Net := Proxies[I].Net and Proxies[I].Mask;
    end
    else if (Pos(':', Text) > 0) and (Pos('/', Text) = 0) then Proxies[I].Text := LowerCase(Text)
    else raise Exception.Create('Invalid trusted proxy: ' + Text);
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
  Value: Cardinal;
  Is4: System.Boolean;
begin
  if Length(Proxies) = 0 then Exit(False);
  { IPv4 inside IPv6 }
  if StrLIComp(PChar(Ip), '::ffff:', 7) = 0 then Exit(MatchesProxy(Copy(Ip, 8, MaxInt), AnyToo));
  Is4 := ParseIp4(Ip, Value);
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
    else if Is4 and (Value and Proxies[I].Mask = Proxies[I].Net) then Exit(True);
  end;
  Result := False;
end;

function IsTrustedProxy(const Ip: string): System.Boolean;
begin
  Result := MatchesProxy(Ip, True);
end;

function FindHeader(const Headers, Name: string; out Slice: TSlice): System.Boolean;
var
  Cursor, Stop: PChar;
  Size: LongInt;
begin
  Slice.Data := nil;
  Slice.Len := 0;
  Size := Length(Name);
  Cursor := PChar(Headers);
  while Cursor^ <> #0 do
  begin
    Stop := Cursor;
    while not (Stop^ in [#0, #10, #13]) do Inc(Stop);
    if (Stop - Cursor > Size) and (Cursor[Size] = ':') and (StrLIComp(Cursor, PChar(Name), Size) = 0) then
    begin
      Inc(Cursor, Size + 1);
      while (Cursor < Stop) and (Cursor^ in [' ', #9]) do Inc(Cursor);
      while (Stop > Cursor) and (Stop[-1] in [' ', #9]) do Dec(Stop);
      Slice.Data := Cursor;
      Slice.Len := Stop - Cursor;
      Exit(True);
    end;
    Cursor := Stop;
    while Cursor^ in [#10, #13] do Inc(Cursor);
  end;
  Result := False;
end;

function RawHost(const Headers, Ip: string): TSlice;
var
  I: LongInt;
begin
  Result.Data := nil;
  Result.Len := 0;
  if IsTrustedProxy(Ip) then FindHeader(Headers, 'X-Forwarded-Host', Result);
  if Result.Len = 0 then FindHeader(Headers, 'Host', Result);
  for I := 0 to Result.Len - 1 do
    if Result.Data[I] in [':', ','] then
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

procedure TRequest.Context(Https: System.Boolean; AUser: TAuthenticatable);
begin
  FHttps := Https;
  FUser := AUser;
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

function TrimText(const Text: string): string;
var
  Left, Right: LongInt;

  { invisible spaces that are also trimmed: BOM, NBSP, zero widths, ideographic }
  function BlankAt(Index: LongInt): LongInt;
  begin
    Result := 0;
    if Text[Index] <= ' ' then Exit(1);
    if (Text[Index] = #$C2) and (Index < Right) and (Text[Index + 1] = #$A0) then Exit(2);
    if Index + 2 > Right then Exit;
    if ((Text[Index] = #$EF) and (Text[Index + 1] = #$BB) and (Text[Index + 2] = #$BF)) or
       ((Text[Index] = #$E2) and (Text[Index + 1] = #$80) and (Text[Index + 2] in [#$8B, #$8E, #$8F])) or
       ((Text[Index] = #$E3) and (Text[Index + 1] = #$80) and (Text[Index + 2] = #$80)) then Result := 3;
  end;

var
  Count: LongInt;
begin
  Right := Length(Text);
  if Right = 0 then Exit('');
  if (Text[1] > ' ') and (Text[1] < #$80) and (Text[Right] > ' ') and (Text[Right] < #$80) then Exit(Text);
  Left := 1;
  while Left <= Right do
  begin
    Count := BlankAt(Left);
    if Count = 0 then Break;
    Inc(Left, Count);
  end;
  while Right >= Left do
  begin
    if Text[Right] <= ' ' then
    begin
      Dec(Right);
      Continue;
    end;
    if (Right - 1 >= Left) and (BlankAt(Right - 1) = 2) then Dec(Right, 2)
    else if (Right - 2 >= Left) and (BlankAt(Right - 2) = 3) then Dec(Right, 3)
    else Break;
  end;
  if (Left = 1) and (Right = Length(Text)) then Result := Text else Result := Copy(Text, Left, Right - Left + 1);
end;

procedure TRequest.Normalize(AJson: TJson);
var
  Child: TJson;
  Text: string;
  I: LongInt;
  Skip: System.Boolean;
begin
  Child := AJson.First;
  while Child <> nil do
  begin
    case Child.Kind of
      jkArray, jkObject: Normalize(Child);
      jkString:
        begin
          Text := Child.AsString;
          if FTrim then
          begin
            Skip := False;
            for I := 0 to High(TrimExcept) do
              if Child.Key = TrimExcept[I] then Skip := True;
            if not Skip then
            begin
              Text := TrimText(Text);
              if Length(Text) <> Length(Child.AsString) then Child.SetText(Text);
            end;
          end;
          if FEmptyToNull and (Text = '') then Child.SetNull;
        end;
    end;
    Child := Child.Next;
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
  Cursor: PChar;
  Node: TJson;
begin
  Node := TJson.New(jkObject);
  Cursor := StrScan(PChar(FUrl), '?');
  if Cursor <> nil then ParseForm(Cursor + 1, Node);
  if FTrim or FEmptyToNull then Normalize(Node);
  FQuery := Node;
end;

function TRequest.IsJson: System.Boolean;
var
  Text: string;
begin
  Text := LowerCase(Header('Content-Type'));
  Result := (Pos('/json', Text) > 0) or (Pos('+json', Text) > 0);
end;

procedure TRequest.DoBuildInput;
var
  Slice: TSlice;
  Text, Kind: string;
  Node, Child, Document: TJson;
  Cursor: PChar;
begin
  Node := nil;
  if FContent <> '' then
  begin
    Text := '';
    if HeaderSlice('Content-Type', Slice) then SetString(Text, Slice.Data, Slice.Len);
    Kind := LowerCase(Text);
    { without Content-Type, tries JSON: this is an API }
    if (Kind = '') or (Pos('/json', Kind) > 0) or (Pos('+json', Kind) > 0) then
    begin
      Cursor := PChar(FContent);
      while Cursor^ in [' ', #9, #10, #13] do Inc(Cursor);
      if Cursor < PChar(FContent) + Length(FContent) then
      begin
        try
          Node := ParseJson(FContent);
        except
          on EJsonEncoding do Abort(400, Trans('http.invalid_utf8'));
          on EJson do Abort(400, Trans('http.invalid_json'));
        end;
        if not (Node.Kind in [jkObject, jkArray]) then Abort(400, Trans('http.body_not_object'));
      end;
    end
    else if Pos('application/x-www-form-urlencoded', Kind) = 1 then
    begin
      Node := TJson.New(jkObject);
      { # has no special role in the body }
      ParseForm(PChar(StringReplace(FContent, '#', '%23', [rfReplaceAll])), Node);
    end
    else if Pos('multipart/form-data', Kind) = 1 then
    begin
      FInput := TJson.New(jkObject);
      ParseMultipart(HeaderParam(Text, 'boundary'));
      Node := FInput;
      FInput := nil;
    end;
  end;
  FFilesReady := True;
  if Node = nil then Node := TJson.New(jkObject);
  if FTrim or FEmptyToNull then Normalize(Node);
  { the query fills in what the body lacks; if the key exists in both, the body wins }
  if (Node.Kind = jkObject) and (StrScan(PChar(FUrl), '?') <> nil) then
  begin
    Document := QueryAll;
    Child := Document.First;
    while Child <> nil do
    begin
      if Node.Find(Child.Key) = nil then Node.Add(Child.Key, Child.Clone);
      Child := Child.Next;
    end;
  end;
  FInput := Node;
end;

{ multipart/form-data. Binary safe: works by position, without relying on #0 }
procedure TRequest.ParseMultipart(const Boundary: string);
var
  Mark, Head, Line, Name, FileName, Mime, Disp, Value: string;
  Pos0, HeadEnd, Stop, Parts, NextFile: SizeInt;
  I: LongInt;
  UploadedFile: TUploadedFile;
  HasFileName, Plain: System.Boolean;
  Cursor: PChar;

  procedure Bad;
  begin
    Abort(400, Trans('http.invalid_multipart'));
  end;

  function NextLine: string;
  var
    Start: PChar;
  begin
    Start := Cursor;
    while not (Cursor^ in [#0, #13, #10]) do Inc(Cursor);
    SetString(Result, Start, Cursor - Start);
    while Cursor^ in [#13, #10] do Inc(Cursor);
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
    Cursor := PChar(Head);
    while Cursor^ <> #0 do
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
      UploadedFile := TUploadedFile.Create;
      UploadedFile.Field := DotName(Name);
      if UploadedFile.Field[Length(UploadedFile.Field)] = '.' then
      begin
        NextFile := 0;
        for I := 0 to High(FFiles) do
          if Pos(UploadedFile.Field, FFiles[I].Field) = 1 then Inc(NextFile);
        UploadedFile.Field := UploadedFile.Field + IntToStr(NextFile);
      end;
      UploadedFile.ClientName := FileName;
      UploadedFile.ClientMime := Mime;
      UploadedFile.Content := Value;
      SetLength(FFiles, Length(FFiles) + 1);
      FFiles[High(FFiles)] := UploadedFile;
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
  Node: TJson;
begin
  Result := TJson.New(jkObject);
  for I := 0 to High(Names) do
  begin
    Node := All.Get(Names[I]);
    if Node = nil then Continue;
    if Pos('.', Names[I]) = 0 then Result.Add(Names[I], Node)
    else PutPath(Result, Names[I], Node);
  end;
end;

function TRequest.Excluding(const Names: array of string): TJson;
begin
  Result := All.Excluding(Names);
end;

function TRequest.Input(const Name: string; const Default: string): string;
var
  Node: TJson;
begin
  Node := Find(Name);
  if Node = nil then Result := Default else Result := Node.AsString;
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
  Node: TJson;
begin
  Node := Find(Name);
  if (Node = nil) or ((Node.Kind = jkString) and Node.IsBlank) then Exit(Default);
  if not Node.TryInt(Result) then WrongType(Name, 'integer');
end;

function TRequest.Float(const Name: string; Default: Double): Double;
var
  Node: TJson;
begin
  Node := Find(Name);
  if (Node = nil) or ((Node.Kind = jkString) and Node.IsBlank) then Exit(Default);
  if not Node.TryFloat(Result) then WrongType(Name, 'numeric');
end;

function TRequest.Money(const Name: string; Default: Currency): Currency;
var
  Node: TJson;
  Number: Double;
begin
  Node := Find(Name);
  if (Node = nil) or ((Node.Kind = jkString) and Node.IsBlank) then Exit(Default);
  if not Node.TryFloat(Number) or (Abs(Number) > 9e14) then
  begin
    WrongType(Name, 'numeric');
    Exit(0);
  end;
  Result := Number;
end;

function TRequest.Boolean(const Name: string; Default: System.Boolean): System.Boolean;
var
  Node: TJson;
begin
  Node := Find(Name);
  if Node = nil then Exit(Default);
  case LowerCase(Node.AsString) of
    '1', 'true', 'on', 'yes': Result := True;
  else
    Result := False;
  end;
end;

function TRequest.Date(const Name: string; Default: TDateTime): TDateTime;
var
  Node: TJson;
begin
  Node := Find(Name);
  if (Node = nil) or ((Node.Kind = jkString) and Node.IsBlank) then Exit(Default);
  if (Node.Kind <> jkString) or not ParseIsoDate(Node.AsString, Result) then WrongType(Name, 'date');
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
  Node: TJson;
begin
  Node := Find(Name);
  Result := (Node <> nil) and not ((Node.Kind = jkString) and Node.IsBlank);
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
  Node: TJson;
begin
  Node := QueryAll.Get(Name);
  if (Node = nil) or (Node.Kind = jkNull) then Result := Default else Result := Node.AsString;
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
  Slice: TSlice;
begin
  Slice := FValues[Index];
  if Slice.Data = nil then Exit('');
  Result := DecodeText(Slice.Data, Slice.Len, False);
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
  Cursor, Stop: PChar;
begin
  Cursor := PChar(FUrl);
  while Cursor^ = '/' do Inc(Cursor);
  Stop := Cursor;
  while not (Stop^ in [#0, '?', '#']) do Inc(Stop);
  while (Stop > Cursor) and (Stop[-1] = '/') do Dec(Stop);
  if Stop = Cursor then Exit('/');
  SetString(Result, Cursor, Stop - Cursor);
end;

function TRequest.IsPath(const Pattern: string): System.Boolean;
var
  Piece: string;
begin
  Piece := Path;
  Result := MatchesPattern(Pattern, UrlDecode(PChar(Piece), Length(Piece), False));
end;

function TRequest.QueryString: string;
var
  Cursor: PChar;
begin
  Cursor := StrScan(PChar(FUrl), '?');
  if Cursor = nil then Result := '' else Result := Cursor + 1;
end;

function TRequest.Scheme: string;
begin
  if IsSecure then Result := 'https' else Result := 'http';
end;

{ first value of a comma-separated list }
function FirstOf(const Text: string): string;
var
  Position: LongInt;
begin
  Position := Pos(',', Text);
  if Position = 0 then Result := Trim(Text) else Result := Trim(Copy(Text, 1, Position - 1));
end;

function TRequest.IsSecure: System.Boolean;
var
  Text: string;
begin
  Result := FHttps;
  if not FTrusted then Exit;
  Text := FirstOf(Header('X-Forwarded-Proto'));
  if Text <> '' then Result := CompareText(Text, 'https') = 0;
end;

function TRequest.HttpHost: string;
var
  Character: Char;
begin
  Result := '';
  if FTrusted then Result := FirstOf(Header('X-Forwarded-Host'));
  if Result = '' then Result := Header('Host');
  for Character in Result do
    if not (Character in ['A'..'Z', 'a'..'z', '0'..'9', '.', '-', '_', ':', '[', ']']) then
      Abort(400, Trans('http.invalid_host'));
end;

function TRequest.Host: string;
var
  Position: LongInt;
begin
  Result := LowerCase(HttpHost);
  if (Result <> '') and (Result[1] = '[') then Position := Pos(']:', Result) + 1
  else Position := Pos(':', Result);
  if Position > 1 then SetLength(Result, Position - 1);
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

function TRequest.HeaderSlice(const Name: string; out Slice: TSlice): System.Boolean;
begin
  Result := FindHeader(FHeaders, Name, Slice);
end;

function TRequest.Header(const Name: string; const Default: string): string;
var
  Slice: TSlice;
begin
  if HeaderSlice(Name, Slice) then SetString(Result, Slice.Data, Slice.Len) else Result := Default;
end;

function TRequest.HasHeader(const Name: string): System.Boolean;
var
  Slice: TSlice;
begin
  Result := HeaderSlice(Name, Slice);
end;

function TRequest.BearerToken: string;
var
  Slice: TSlice;
begin
  Result := '';
  if HeaderSlice('Authorization', Slice) and (Slice.Len > 7) and (StrLIComp(Slice.Data, 'Bearer ', 7) = 0) then
  begin
    SetString(Result, Slice.Data + 7, Slice.Len - 7);
    Result := Trim(Result);
  end;
end;

function TRequest.Cookie(const Name: string; const Default: string): string;
var
  Slice: TSlice;
  Cursor, Stop, Start, Eq: PChar;
begin
  Result := Default;
  if not HeaderSlice('Cookie', Slice) then Exit;
  Cursor := Slice.Data;
  Stop := Cursor + Slice.Len;
  while Cursor < Stop do
  begin
    while (Cursor < Stop) and (Cursor^ in [' ', ';']) do Inc(Cursor);
    Start := Cursor;
    Eq := nil;
    while (Cursor < Stop) and (Cursor^ <> ';') do
    begin
      if (Cursor^ = '=') and (Eq = nil) then Eq := Cursor;
      Inc(Cursor);
    end;
    if (Eq <> nil) and (Eq - Start = Length(Name)) and (CompareByte(Start^, PChar(Name)^, Length(Name)) = 0) then
      Exit(DecodeText(Eq + 1, Cursor - Eq - 1, False));
  end;
end;

function TRequest.UserAgent: string;
begin
  Result := Header('User-Agent');
end;

{ from left (client) to right (last hop) }
function TRequest.Ips: TStringArray;
var
  Cursor, Stop, Start: PChar;
  Line, Item: string;
  Size: LongInt;
begin
  Result := nil;
  Size := 0;
  if FTrusted then
  begin
    { X-Forwarded-For may come in more than one line: all of them count, in order }
    Cursor := PChar(FHeaders);
    while Cursor^ <> #0 do
    begin
      Stop := Cursor;
      while not (Stop^ in [#0, #10, #13]) do Inc(Stop);
      if StrLIComp(Cursor, 'X-Forwarded-For:', 16) = 0 then
      begin
        SetString(Line, Cursor + 16, Stop - Cursor - 16);
        Start := PChar(Line);
        while Start^ <> #0 do
        begin
          Item := FirstOf(Start);
          while not (Start^ in [#0, ',']) do Inc(Start);
          if Start^ = ',' then Inc(Start);
          Item := CleanIp(Item);
          if Item = '' then Continue;
          SetLength(Result, Size + 1);
          Result[Size] := Item;
          Inc(Size);
          { absurdly long header: keep the last ones, which are the ones that matter }
          if Size > 64 then
          begin
            Delete(Result, 0, 32);
            Size := Length(Result);
          end;
        end;
      end;
      Cursor := Stop;
      while Cursor^ in [#10, #13] do Inc(Cursor);
    end;
  end;
  SetLength(Result, Size + 1);
  Result[Size] := FRemoteIp;
end;

function TRequest.Ip: string;
var
  Items: TStringArray;
  I: LongInt;
begin
  if not FTrusted then Exit(FRemoteIp);
  Items := Ips;
  { The first one, from right to left, that is not one of our proxies. The last one is the connection, already known to be trusted.
    '*' trusts only that one: the rest of the list is written by the client }
  for I := High(Items) - 1 downto 0 do
    if not MatchesProxy(Items[I], False) then Exit(Items[I]);
  Result := Items[0];
end;

function TRequest.Accepts(const Types: array of string): System.Boolean;
var
  Text, Item: string;
  I, Position: LongInt;
begin
  Text := LowerCase(Header('Accept'));
  if Text = '' then Exit(True);
  while Text <> '' do
  begin
    Position := Pos(',', Text);
    if Position = 0 then Position := Length(Text) + 1;
    Item := Trim(Copy(Text, 1, Position - 1));
    Text := Copy(Text, Position + 1, MaxInt);
    Position := Pos(';', Item);
    if Position > 0 then Item := Trim(Copy(Item, 1, Position - 1));
    if Item = '' then Continue;
    for I := 0 to High(Types) do
      if MatchesPattern(Item, LowerCase(Types[I])) then Exit(True);
  end;
  Result := False;
end;

function TRequest.WantsJson: System.Boolean;
var
  Text: string;
begin
  if FForceJson then Exit(True);
  Text := LowerCase(FirstOf(Header('Accept')));
  Result := (Pos('/json', Text) > 0) or (Pos('+json', Text) > 0);
end;

function TRequest.ExpectsJson: System.Boolean;
var
  Text: string;
begin
  Text := FirstOf(Header('Accept'));
  Result := WantsJson or ((CompareText(Header('X-Requested-With'), 'XMLHttpRequest') = 0) and
    ((Text = '') or (Pos('*/*', Text) = 1)));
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

procedure TRequest.SetUser(AUser: TAuthenticatable);
begin
  FUser := AUser;
end;

procedure TRequest.SetAttribute(const Name: string; const Value: TJsonValue);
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
  FAttributes.Put(Name, Value);
end;

function TRequest.Attribute(const Name: string; const Default: string): string;
var
  Node: TJson;
begin
  Node := nil;
  if FAttributes <> nil then Node := FAttributes.Find(Name);
  if Node = nil then Result := Default else Result := Node.AsString;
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
  Validation: TValidator;
begin
  Validation := TValidator.Make(All, Rules, Messages, []);
  Validation.Files := Files;
  Validation.Validate;
  Result := Validation.Validated;
end;

function TRequest.InputSource: TJson;
begin
  Result := All;
end;

procedure TRequest.SetProp(Obj: TObject; Prop: PPropInfo; const Where: string; AJson: TJson);
var
  Index: Int64;
  Number: Double;
  Moment: TDateTime;
  Child: TObject;
  EnumValue: LongInt;
begin
  case Prop^.PropType^.Kind of
    tkBool: SetOrdProp(Obj, Prop, Ord(AJson.AsBool or (LowerCase(AJson.AsString) = 'on') or (LowerCase(AJson.AsString) = 'yes')));
    tkInteger, tkInt64:
      begin
        if (AJson.Kind = jkString) and AJson.IsBlank then Exit;
        if not AJson.TryInt(Index) then WrongType(Where, 'integer');
        if (Prop^.PropType^.Kind = tkInteger) and
           ((Index < GetTypeData(Prop^.PropType)^.MinValue) or (Index > GetTypeData(Prop^.PropType)^.MaxValue)) and
           (GetTypeData(Prop^.PropType)^.OrdType <> otULong) then
          WrongType(Where, 'integer');
        if Prop^.PropType^.Kind = tkInteger then SetOrdProp(Obj, Prop, Index) else SetInt64Prop(Obj, Prop, Index);
      end;
    tkEnumeration:
      begin
        EnumValue := GetEnumValue(Prop^.PropType, AJson.AsString);
        if EnumValue < 0 then WrongType(Where, 'enum');
        SetOrdProp(Obj, Prop, EnumValue);
      end;
    tkAString:
      begin
        if AJson.Kind in [jkArray, jkObject] then WrongType(Where, 'string');
        SetStrProp(Obj, Prop, AJson.AsString);
      end;
    tkFloat:
      begin
        if (AJson.Kind = jkString) and AJson.IsBlank then Exit;
        if (Prop^.PropType = TypeInfo(TDateTime)) or (Prop^.PropType = TypeInfo(TDate)) then
        begin
          if not ParseIsoDate(AJson.AsString, Moment) then WrongType(Where, 'date');
          SetFloatProp(Obj, Prop, Moment);
        end
        else
        begin
          if not AJson.TryFloat(Number) then WrongType(Where, 'numeric');
          SetFloatProp(Obj, Prop, Number);
        end;
      end;
    tkClass:
      if GetTypeData(Prop^.PropType)^.ClassType.InheritsFrom(TJson) then SetObjectProp(Obj, Prop, AJson)
      else if GetTypeData(Prop^.PropType)^.ClassType.InheritsFrom(TManaged) then
      begin
        if AJson.Kind <> jkObject then WrongType(Where, 'array');
        Child := GetTypeData(Prop^.PropType)^.ClassType.Create;
        SetObjectProp(Obj, Prop, Child);
        Fill(Child, AJson, Where + '.');
      end;
  end;
end;

procedure TRequest.Fill(Obj: TObject; Source: TJson; const Prefix: string);
var
  Props: PPropList;
  I, Count: LongInt;
  Node: TJson;
  Name: string;
begin
  if Obj.ClassInfo = nil then raise Exception.Create(Obj.ClassName + ' has no published properties');
  Props := nil;
  Count := GetPropList(PTypeInfo(Obj.ClassInfo), Props);
  try
    for I := 0 to Count - 1 do
    begin
      if Props^[I]^.SetProc = nil then Continue;
      Name := SnakeCase(Props^[I]^.Name);
      Node := Source.Find(Name);
      if (Node <> nil) and (Node.Kind <> jkNull) then SetProp(Obj, Props^[I], Prefix + Name, Node);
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
  Validation: TValidator;
begin
  PrepareForValidation;
  if not Authorize then FailedAuthorization;
  Validation := TValidator.Make(ValidationData, Rules, [], []);
  { only called if there are errors }
  Validation.MessagesFrom := @Messages;
  Validation.AttributesFrom := @Attributes;
  Validation.Files := Files;
  Validation.StopOnFirstFailure(StopOnFirstFailure);
  Validation.After(@After);
  if Validation.Fails then
  begin
    FailedValidation(Validation);
    Validation.Validate; { an overridden FailedValidation must not let invalid data through }
  end;
  FValidated := Validation.Validated;
  PassedValidation;
end;

function TFormRequest.Validated: TJson;
begin
  if FValidated = nil then raise Exception.Create(ClassName + '.Validated called before validation');
  Result := FValidated;
end;

function TFormRequest.Validated(const Key: string; const Default: string): string;
var
  Node: TJson;
begin
  Node := Safe;
  Node := Node.Get(Key);
  if (Node = nil) or (Node.Kind = jkNull) then Result := Default else Result := Node.AsString;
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

function TResponse.JsonText(const Text: string; AStatus: LongInt): TResponse;
begin
  FStatus := AStatus;
  FContent := Text;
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
function SafeType(const Text: string): string;
begin
  CheckHeader('Content-Type', Text);
  if (Text = '') or (Text[1] = '!') then Result := 'application/octet-stream' else Result := Text;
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
  Character: Char;
  Ascii: string;
begin
  Ascii := '';
  for Character in Name do
    if Character in [' '..'~'] - ['"', '\', '/', '%'] then Ascii := Ascii + Character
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

function TResponse.SetContent(const Text: string): TResponse;
begin
  FContent := Text;
  Result := Self;
end;

{ line of a header inside the text; 0 if there is none }
function FindLine(const Headers, Name: string; out Len: LongInt): LongInt;
var
  Index, Start: LongInt;
begin
  Start := 1;
  Len := 0;
  while Start <= Length(Headers) do
  begin
    Index := Start;
    while (Index <= Length(Headers)) and (Headers[Index] <> #13) do Inc(Index);
    if (Index - Start > Length(Name)) and (Headers[Start + Length(Name)] = ':') and
       (StrLIComp(@Headers[Start], PChar(Name), Length(Name)) = 0) then
    begin
      Len := Index - Start;
      Exit(Start);
    end;
    Start := Index + 2;
  end;
  Result := 0;
end;

function TResponse.GetHeader(const Name: string): string;
var
  Line, Len: LongInt;
begin
  if CompareText(Name, 'Content-Type') = 0 then Exit(FType);
  Line := FindLine(FHeaders, Name, Len);
  if Line = 0 then Result := ''
  else Result := Trim(Copy(FHeaders, Line + Length(Name) + 1, Len - Length(Name) - 1));
end;

function TResponse.WithoutHeader(const Name: string): TResponse;
var
  Line, Len: LongInt;
begin
  Result := Self;
  repeat
    Line := FindLine(FHeaders, Name, Len);
    if Line = 0 then Exit;
    Delete(FHeaders, Line, Len + 2);
    { it was the last line: the line break of the previous one is left over }
    if (Length(FHeaders) >= 2) and (Line > Length(FHeaders)) then SetLength(FHeaders, Length(FHeaders) - 2);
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

function HttpDate(Moment: TDateTime): string;
const
  Days: array[1..7] of string = ('Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat');
  Months: array[1..12] of string = ('Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec');
var
  Year, Month, Day: Word;
begin
  DecodeDate(Moment, Year, Month, Day);
  Result := Days[DayOfWeek(Moment)] + ', ' + FormatDateTime('dd', Moment) + ' ' + Months[Month] + ' ' + FormatDateTime('yyyy hh":"nn":"ss', Moment) + ' GMT';
end;

function TResponse.Cookie(const Name, Value: string; Minutes: Int64; const Path: string; const Domain: string;
  Secure: System.Boolean; HttpOnly: System.Boolean; const SameSite: string): TResponse;
var
  Text: string;
  Character: Char;
begin
  if Name = '' then raise Exception.Create('Cookie without a name');
  for Character in Name do
    if not (Character in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_', '.']) then raise Exception.Create('Invalid cookie name');
  if (Pos(';', Path) > 0) or (Pos(';', Domain) > 0) or (Pos(';', SameSite) > 0) then
    raise Exception.Create('Cookie with ; in an attribute');
  Text := Name + '=' + UrlEncode(Value);
  if Minutes <> 0 then
    Text := Text + '; Expires=' + HttpDate(LocalTimeToUniversal(Now) + Minutes / 1440) + '; Max-Age=' +
      IntToStr(Minutes * 60 * Ord(Minutes > 0));
  if Path <> '' then Text := Text + '; Path=' + Path;
  if Domain <> '' then Text := Text + '; Domain=' + Domain;
  if Secure then Text := Text + '; Secure';
  if HttpOnly then Text := Text + '; HttpOnly';
  if SameSite <> '' then Text := Text + '; SameSite=' + SameSite;
  Result := Header('Set-Cookie', Text, False);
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
