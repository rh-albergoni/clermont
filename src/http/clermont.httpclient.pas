{ HTTP client: Http.WithToken(T).Post(Url, ['name', 'Anna']).Json
  Reuses connections (including TLS). The certificate is always checked, unless WithoutVerifying is used. }
unit Clermont.HttpClient;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils, Classes, Clermont.Scope, Clermont.Json, Clermont.Contracts;

type
  EHttpClient = class(Exception);
  { there was no response: DNS, connection, TLS or timeout }
  EHttpConnection = class(EHttpClient);

  { ---- low level: no scope, works in any thread ---- }
  TRawRequest = record
    Method, Url: string;
    Headers: string; { "Name: value" lines separated by #13#10 }
    Body: string;
    TimeoutMs, ConnectTimeoutMs, MaxRedirects: Integer;
    Insecure: Boolean;
    CaFile, CertFile, KeyFile: string;
    { '' = HTTPS_PROXY/HTTP_PROXY/NO_PROXY variables; 'none' = direct }
    Proxy: string;
    MaxBody: Int64; { 0 = no limit }
  end;
  TRawResponse = record
    Status: Integer;
    Headers, Body: string;
    Url: string;   { after redirects }
    Error: string; { set when there was no response }
  end;

  TClientResponse = class;

  { the server answered with 4xx or 5xx }
  EHttpRequest = class(EHttpClient)
  public
    Status: Integer;
    Body: string;
    { only valid while the request scope is open }
    Response: TClientResponse;
  end;

  { A sent request, as tests see it }
  TClientRequest = class(TManaged)
  private
    FRaw: TRawRequest;
    FData: TJson;
    procedure ReadData;
  public
    function Method: string;
    function Url: string;
    function Body: string;
    function Header(const Name: string): string;
    { Value = '' only checks that it is present }
    function HasHeader(const Name: string; const Value: string = ''): Boolean;
    { JSON or form body; nil if it is neither }
    function Data: TJson;
    { Request['user.name'] }
    function Value(const Path: string): string;
    property Values[const Path: string]: string read Value; default;
  end;

  TClientResponse = class(TManaged)
  private
    FRaw: TRawResponse;
    FJson: TJson;
    FParsed: Boolean;
  public
    constructor Create(const Raw: TRawResponse);
    function Status: Integer;
    function Body: string;
    { nil if the body is not JSON. With a path: Json('data.0.id') }
    function Json: TJson; overload;
    function Json(const Path: string): TJson; overload;
    { text of the field, or Default }
    function Value(const Path: string; const Default: string = ''): string;
    function Header(const Name: string): string;
    function Headers: string;
    function EffectiveUri: string;
    function Ok: Boolean;             { 200 }
    function Created: Boolean;
    function NoContent: Boolean;
    function Unauthorized: Boolean;
    function Forbidden: Boolean;
    function NotFound: Boolean;
    function Conflict: Boolean;
    function UnprocessableEntity: Boolean;
    function TooManyRequests: Boolean;
    function Successful: Boolean;     { 2xx }
    function Redirect: Boolean;
    function Failed: Boolean;         { 4xx or 5xx }
    function ClientError: Boolean;
    function ServerError: Boolean;
    { only in Pool responses: the connection failed, Error says why }
    function ConnectionFailed: Boolean;
    function Error: string;
    { EHttpRequest if it failed (EHttpConnection if there was no response at all); otherwise, the response itself }
    function Throw: TClientResponse;
    function ThrowIf(Condition: Boolean): TClientResponse;
    function ThrowUnless(Condition: Boolean): TClientResponse;
    function ThrowIfStatus(Code: Integer): TClientResponse;
  end;

  { ---- fake responses ---- }
  TFakeResponse = record
    Status: Integer;
    Body, Headers: string;
    Fail: Boolean; { simulates a connection failure }
  end;
  TFakeCallback = function(Request: TClientRequest): TFakeResponse;
  TFakeCallbackMethod = function(Request: TClientRequest): TFakeResponse of object;
  TRequestCheck = function(Request: TClientRequest): Boolean;
  TRequestCheckMethod = function(Request: TClientRequest): Boolean of object;

  { Http.FakeSequence('api.x/*').Push('a').PushStatus(500).WhenEmpty(...) }
  TFakeSequence = class
  private
    FItems: array of TFakeResponse;
    FNext: Integer;
    FHasEmpty: Boolean;
    FEmpty: TFakeResponse;
  public
    function Push(const Body: string; Status: Integer = 200; const Headers: string = ''): TFakeSequence; overload;
    function Push(Body: TJson; Status: Integer = 200): TFakeSequence; overload;
    function PushStatus(Status: Integer): TFakeSequence;
    function PushFailedConnection: TFakeSequence;
    { without this, going past the end raises an error }
    function WhenEmpty(const Response: TFakeResponse): TFakeSequence;
  end;

  TPendingRequest = class;
  TRequestPool = class;

  { decides whether to try again; may change Request (e.g. a new token) before the next attempt }
  TRetryWhen = function(E: Exception; Request: TPendingRequest): Boolean;
  TRetryWhenMethod = function(E: Exception; Request: TPendingRequest): Boolean of object;

  TBodyFormat = (bfJson, bfForm, bfMultipart, bfRaw);

  { Http returns a new one of these on each use }
  TPendingRequest = class(TManaged)
  private
    FRaw: TRawRequest;
    FBase, FQuery, FRawBody, FRawType: string;
    FFormat: TBodyFormat;
    FParts: array of record Name, Content, FileName, Mime: string; end;
    FUrlParams: TStringArray;
    FTries: Integer;
    FDelays: array of Integer;
    FWhen: TRetryWhen;
    FWhenMethod: TRetryWhenMethod;
    FRetryThrow, FThrow: Boolean;
    FPool: TRequestPool;
    FPoolName: string;
    function Expand(const Url: string): string;
    procedure Prepare(const Method, Url, Json, Form: string; HasData: Boolean; out R: TRawRequest);
    function Run(const Method, Url, Json, Form: string; HasData: Boolean): TClientResponse;
    function ShouldRetry(E: Exception): Boolean;
  public
    constructor Create;

    { name, value pairs. Repeating a name replaces its value }
    function WithHeaders(const Pairs: array of string): TPendingRequest;
    function WithHeader(const Name, Value: string): TPendingRequest;
    function WithoutHeader(const Name: string): TPendingRequest;
    function WithToken(const Token: string; const Kind: string = 'Bearer'): TPendingRequest;
    function WithBasicAuth(const User, Password: string): TPendingRequest;
    function WithUserAgent(const Agent: string): TPendingRequest;
    function Accept(const Mime: string): TPendingRequest;
    function AcceptJson: TPendingRequest;
    function AsJson: TPendingRequest;
    function AsForm: TPendingRequest;
    function AsMultipart: TPendingRequest;
    function WithBody(const Content: string; const Mime: string = 'application/json'): TPendingRequest;
    { file in multipart/form-data }
    function Attach(const Name, Content: string; const FileName: string = ''; const Mime: string = ''): TPendingRequest;
    { seconds. Default 30 in total and 10 to connect }
    function Timeout(Seconds: Integer): TPendingRequest;
    function ConnectTimeout(Seconds: Integer): TPendingRequest;
    { tries up to Times times if the connection fails or a 4xx/5xx comes back. Raises at the end, unless ThrowAtEnd = False }
    function Retry(Times: Integer; SleepMs: Integer = 0; ThrowAtEnd: Boolean = True): TPendingRequest; overload;
    function Retry(Times, SleepMs: Integer; When: TRetryWhen; ThrowAtEnd: Boolean = True): TPendingRequest; overload;
    function Retry(Times, SleepMs: Integer; When: TRetryWhenMethod; ThrowAtEnd: Boolean = True): TPendingRequest; overload;
    { a different wait before each new attempt }
    function Retry(const DelaysMs: array of Integer; ThrowAtEnd: Boolean = True): TPendingRequest; overload;
    function BaseUrl(const Url: string): TPendingRequest;
    function WithQueryParameters(const Pairs: array of const): TPendingRequest;
    { replaces {id} in the URL, already encoded }
    function WithUrlParameters(const Pairs: array of string): TPendingRequest;
    function WithoutVerifying: TPendingRequest;
    function WithoutRedirecting: TPendingRequest;
    function MaxRedirects(Count: Integer): TPendingRequest;
    { verify (boolean or CA file), proxy, allow_redirects, timeout, connect_timeout, cert, ssl_key, max_body }
    function WithOptions(const Pairs: array of const): TPendingRequest;
    { raises EHttpRequest if the response is 4xx/5xx }
    function Throw: TPendingRequest;

    function Get(const Url: string): TClientResponse; overload;
    function Get(const Url: string; const Query: array of const): TClientResponse; overload;
    function Head(const Url: string): TClientResponse;
    function Post(const Url: string): TClientResponse; overload;
    function Post(const Url: string; const Data: array of const): TClientResponse; overload;
    function Post(const Url: string; Data: TJson): TClientResponse; overload;
    function Put(const Url: string): TClientResponse; overload;
    function Put(const Url: string; const Data: array of const): TClientResponse; overload;
    function Put(const Url: string; Data: TJson): TClientResponse; overload;
    function Patch(const Url: string): TClientResponse; overload;
    function Patch(const Url: string; const Data: array of const): TClientResponse; overload;
    function Patch(const Url: string; Data: TJson): TClientResponse; overload;
    function Delete(const Url: string): TClientResponse; overload;
    function Delete(const Url: string; const Data: array of const): TClientResponse; overload;
    function Delete(const Url: string; Data: TJson): TClientResponse; overload;
    { any method, with the body from WithBody or Attach }
    function Send(const Method, Url: string): TClientResponse;

    { concurrent requests }
    function Pool: TRequestPool;

    { ---- tests: these apply to the whole program until StopFaking ---- }
    { every request gets an empty 200 }
    procedure Fake; overload;
    { Http.Fake('github.com/*', Http.Response('{"a":1}', 200)) }
    procedure Fake(const Pattern: string; const Response: TFakeResponse); overload;
    procedure Fake(const Pattern, Body: string; Status: Integer = 200); overload;
    procedure Fake(Callback: TFakeCallback); overload;
    procedure Fake(Callback: TFakeCallbackMethod); overload;
    function FakeSequence(const Pattern: string = '*'): TFakeSequence;
    function Response(const Body: string = ''; Status: Integer = 200; const Headers: string = ''): TFakeResponse; overload;
    function Response(Body: TJson; Status: Integer = 200): TFakeResponse; overload;
    function FailedConnection: TFakeResponse;
    { a request with no fake response raises an error instead of going out to the network }
    procedure PreventStrayRequests;
    procedure AllowStrayRequests(const Patterns: array of string);
    procedure StopFaking;
    { raise EAssertionFailed }
    procedure AssertSent(Check: TRequestCheck); overload;
    procedure AssertSent(Check: TRequestCheckMethod); overload;
    procedure AssertSent(const UrlPattern: string); overload;
    procedure AssertNotSent(Check: TRequestCheck); overload;
    procedure AssertNotSent(const UrlPattern: string); overload;
    procedure AssertSentCount(Count: Integer);
    procedure AssertNothingSent;
    { requests recorded since Fake }
    function RecordedCount: Integer;
    function Recorded(Index: Integer): TClientRequest;
  end;

  { P := Http.Pool; P.Add.Get(A); P.Add('b').WithToken(T).Get(B); P.Send(5); P[0].Ok; P.Named('b').Json }
  TRequestPool = class(TManaged)
  private
    FJobs: array of record
      Name: string;
      Raw: TRawRequest;
      Tries: Integer;
      Delays: array of Integer;
      Answer: TRawResponse;
      Response: TClientResponse;
    end;
    FCount, FNext: Integer;
    FSent: Boolean;
    function GetItem(I: Integer): TClientResponse;
    procedure Work;
  public
    { request to build; Get/Post on it only queue it (and return nil) }
    function Add(const Name: string = ''): TPendingRequest;
    { sends everything and waits; at most Concurrency at a time. A connection failure does not raise: see ConnectionFailed }
    function Send(Concurrency: Integer = 10): TRequestPool;
    function Named(const Name: string): TClientResponse;
    property Count: Integer read FCount;
    property Items[I: Integer]: TClientResponse read GetItem; default;
  end;

function Http: TPendingRequest;

function NewRawRequest(const Method, Url: string): TRawRequest;
{ False = there was no response (see Error). Goes through the fake responses }
function SendRaw(const R: TRawRequest; out A: TRawResponse): Boolean;
{ value of a header in a text made of lines; '' if there is none }
function FindHeader(const Headers, Name: string): string;
{ RFC 3986: only letters, digits and -._~ go through }
function UrlEncode(const S: string): string;
function UrlDecode(const S: string): string;
{ a=1&b[c]=2 }
function BuildQuery(const Pairs: array of const): string; overload;
function BuildQuery(Data: TJson): string; overload;

implementation

uses
  mormot.core.base, mormot.net.sock, mormot.net.http, mormot.net.client, mormot.lib.openssl11, Clermont.Support;

const
  IdleSeconds = 20;
  MaxIdle = 64;
  MaxIdlePerHost = 16;
  MaxHeaderBytes = 1024 * 1024;

type
  ETooLong = class(Exception);

  { response body, with time and size limits }
  TBodyStream = class(TStream)
  private
    FText: string;
    FLen: SizeInt;
    FDeadline: QWord;
    FMax: Int64;
  public
    function Read(var Buffer; Count: LongInt): LongInt; override;
    function Write(const Buffer; Count: LongInt): LongInt; override;
    function Seek(const Offset: Int64; Origin: TSeekOrigin): Int64; override;
  end;

  { The mORMot timeout applies to each read: a server that drips one byte at a time would hold the thread.
    It checks GetAborted on every read; the deadline for the whole request and the size limits go here }
  TGuardedSocket = class(THttpClientSocket)
  private
    FDeadline: QWord; { 0 = no limit (connecting) }
    FStart, FMax: Int64;
    FWhy: string;
  protected
    function GetAborted: Boolean; override;
  end;

  TIdle = record
    Key: string;
    Sock: TGuardedSocket;
    Since: QWord;
  end;

  TStub = record
    Pattern: string;
    Response: TFakeResponse;
    Sequence: TFakeSequence;
    Callback: TFakeCallback;
    Method: TFakeCallbackMethod;
  end;

var
  IdleLock: TRTLCriticalSection;
  Idle: array of TIdle;
  FakeLock: TRTLCriticalSection;
  Faking: Boolean = False;
  Prevent: Boolean = False;
  Allowed: TStringArray;
  Stubs: array of TStub;
  Sent: array of TRawRequest;

function Http: TPendingRequest;
begin
  Scope;
  Result := TPendingRequest.Create;
end;

{ ---------- text ---------- }

function UrlEncode(const S: string): string;
const
  Hex: array[0..15] of Char = '0123456789ABCDEF';
var
  I, N: Integer;
begin
  Result := '';
  SetLength(Result, Length(S) * 3);
  N := 0;
  for I := 1 to Length(S) do
    if S[I] in ['A'..'Z', 'a'..'z', '0'..'9', '-', '.', '_', '~'] then
    begin
      Inc(N);
      Result[N] := S[I];
    end
    else
    begin
      Result[N + 1] := '%';
      Result[N + 2] := Hex[Ord(S[I]) shr 4];
      Result[N + 3] := Hex[Ord(S[I]) and 15];
      Inc(N, 3);
    end;
  SetLength(Result, N);
end;

function UrlDecode(const S: string): string;
var
  I, V: Integer;
begin
  Result := '';
  I := 1;
  while I <= Length(S) do
  begin
    if (S[I] = '%') and (I + 2 <= Length(S)) and (S[I + 1] in ['0'..'9', 'a'..'f', 'A'..'F']) and
      TryStrToInt('$' + Copy(S, I + 1, 2), V) then
    begin
      Result := Result + Chr(V);
      Inc(I, 2);
    end
    else if S[I] = '+' then Result := Result + ' '
    else Result := Result + S[I];
    Inc(I);
  end;
end;

procedure AddQuery(var R: string; const Name, Value: string);
begin
  if R <> '' then R := R + '&';
  R := R + Name + '=' + UrlEncode(Value);
end;

procedure QueryInto(var R: string; Data: TJson; const Prefix: string);
var
  C: TJson;
  I: Integer;
  Name: string;
begin
  C := Data.First;
  I := 0;
  while C <> nil do
  begin
    if Data.Kind = jkArray then Name := IntToStr(I) else Name := UrlEncode(C.Key);
    if Prefix <> '' then Name := Prefix + '%5B' + Name + '%5D';
    case C.Kind of
      jkNull: ; { nulls are skipped }
      jkObject, jkArray: QueryInto(R, C, Name);
      jkBool: if C.AsBool then AddQuery(R, Name, '1') else AddQuery(R, Name, '0');
    else
      AddQuery(R, Name, C.AsString);
    end;
    C := C.Next;
    Inc(I);
  end;
end;

function BuildQuery(Data: TJson): string;
begin
  Result := '';
  if Data <> nil then QueryInto(Result, Data, '');
end;

function BuildQuery(const Pairs: array of const): string;
var
  I: Integer;
  Name: string;
begin
  Result := '';
  if Odd(Length(Pairs)) then raise EHttpClient.Create('Provide pairs: name, value');
  I := 0;
  while I < High(Pairs) do
  begin
    Name := UrlEncode(VarRecToText(Pairs[I]));
    case Pairs[I + 1].VType of
      vtPointer: ;
      vtBoolean: if Pairs[I + 1].VBoolean then AddQuery(Result, Name, '1') else AddQuery(Result, Name, '0');
      vtObject:
        if Pairs[I + 1].VObject is TJson then QueryInto(Result, TJson(Pairs[I + 1].VObject), Name)
        else raise EHttpClient.Create('Value not accepted in the query');
    else
      AddQuery(Result, Name, VarRecToText(Pairs[I + 1]));
    end;
    Inc(I, 2);
  end;
end;

{ line with this name: start and end positions (without the #13#10); 0 if there is none }
function LocateHeader(const Headers, Name: string; out Stop: Integer): Integer;
var
  P, E: Integer;
begin
  P := 1;
  while P <= Length(Headers) do
  begin
    E := P;
    while (E <= Length(Headers)) and not (Headers[E] in [#13, #10]) do Inc(E);
    if (E - P > Length(Name)) and (Headers[P + Length(Name)] = ':') and
      (CompareText(Copy(Headers, P, Length(Name)), Name) = 0) then
    begin
      Stop := E;
      Exit(P);
    end;
    P := E;
    while (P <= Length(Headers)) and (Headers[P] in [#13, #10]) do Inc(P);
  end;
  Stop := 0;
  Result := 0;
end;

function FindHeader(const Headers, Name: string): string;
var
  P, E: Integer;
begin
  P := LocateHeader(Headers, Name, E);
  if P = 0 then Result := ''
  else Result := Trim(Copy(Headers, P + Length(Name) + 1, E - P - Length(Name) - 1));
end;

procedure DropHeader(var Headers: string; const Name: string);
var
  P, E: Integer;
begin
  repeat
    P := LocateHeader(Headers, Name, E);
    if P = 0 then Break;
    while (E <= Length(Headers)) and (Headers[E] in [#13, #10]) do Inc(E);
    Delete(Headers, P, E - P);
  until False;
  while (Headers <> '') and (Headers[Length(Headers)] in [#13, #10]) do SetLength(Headers, Length(Headers) - 1);
end;

function TakeHeader(var Headers: string; const Name: string): string;
begin
  Result := FindHeader(Headers, Name);
  DropHeader(Headers, Name);
end;

procedure PutHeader(var Headers: string; const Name, Value: string);
var
  C: Char;
begin
  if Name = '' then raise EHttpClient.Create('Header without a name');
  for C in Name do
    if not (C in ['a'..'z', 'A'..'Z', '0'..'9', '!', '#'..'''', '*', '+', '-', '.', '^', '_', '`', '|', '~']) then
      raise EHttpClient.Create('Invalid header name');
  { keeps an outside value from creating other headers }
  for C in Value do
    if C in [#0..#8, #10..#31, #127] then raise EHttpClient.Create('Invalid value in header ' + Name);
  DropHeader(Headers, Name);
  if Headers <> '' then Headers := Headers + #13#10;
  Headers := Headers + Name + ': ' + Value;
end;

{ ---------- sending ---------- }

function TBodyStream.Read(var Buffer; Count: LongInt): LongInt;
begin
  Result := 0;
end;

function TBodyStream.Seek(const Offset: Int64; Origin: TSeekOrigin): Int64;
begin
  if (Origin = soBeginning) and (Offset <= FLen) then FLen := Offset;
  Result := FLen;
end;

function TBodyStream.Write(const Buffer; Count: LongInt): LongInt;
begin
  { the timeout applies to the whole response, not just between one packet and the next }
  if GetTickCount64 > FDeadline then raise ETooLong.Create('timed out in the middle of the response');
  if (FMax > 0) and (FLen + Count > FMax) then raise ETooLong.Create('the response exceeded the maximum size');
  if FLen + Count > Length(FText) then SetLength(FText, (FLen + Count) + (FLen + Count) div 2 + 1024);
  Move(Buffer, FText[FLen + 1], Count);
  Inc(FLen, Count);
  Result := Count;
end;

function TGuardedSocket.GetAborted: Boolean;
begin
  Result := inherited GetAborted or (FWhy <> '');
  if Result or (FDeadline = 0) then Exit;
  if GetTickCount64 > FDeadline then FWhy := 'timed out in the middle of the response'
  else if not (fBodyRetrieved in fFlags) then
  begin
    if BytesIn - FStart > MaxHeaderBytes then FWhy := 'headers too large';
  end
  else if (FMax > 0) and (BytesIn - FStart > FMax + MaxHeaderBytes * 2) then FWhy := 'the response exceeded the maximum size';
  Result := FWhy <> '';
end;

function TakeIdle(const Key: string): TGuardedSocket;
var
  I, N: Integer;
  Old: array of TGuardedSocket;
begin
  Result := nil;
  Old := nil;
  EnterCriticalSection(IdleLock);
  N := 0;
  for I := 0 to High(Idle) do
    if GetTickCount64 - Idle[I].Since > IdleSeconds * 1000 then
    begin
      SetLength(Old, Length(Old) + 1);
      Old[High(Old)] := Idle[I].Sock;
    end
    else
    begin
      Idle[N] := Idle[I];
      Inc(N);
    end;
  SetLength(Idle, N);
  for I := High(Idle) downto 0 do
    if Idle[I].Key = Key then
    begin
      Result := Idle[I].Sock;
      Idle[I] := Idle[High(Idle)];
      SetLength(Idle, High(Idle));
      Break;
    end;
  LeaveCriticalSection(IdleLock);
  { closing TLS talks to the network: outside the lock }
  for I := 0 to High(Old) do Old[I].Free;
  if (Result <> nil) and not (Result.SockIsDefined and SocketAlive(Result.RawSocket, Result.Secure <> nil)) then FreeAndNil(Result);
end;

procedure GiveBack(const Key: string; S: TGuardedSocket);
var
  I, Same: Integer;
begin
  EnterCriticalSection(IdleLock);
  Same := 0;
  for I := 0 to High(Idle) do
    if Idle[I].Key = Key then Inc(Same);
  if (Length(Idle) < MaxIdle) and (Same < MaxIdlePerHost) then
  begin
    SetLength(Idle, Length(Idle) + 1);
    Idle[High(Idle)].Key := Key;
    Idle[High(Idle)].Sock := S;
    Idle[High(Idle)].Since := GetTickCount64;
    S := nil;
  end;
  LeaveCriticalSection(IdleLock);
  S.Free;
end;

function ParseUrl(const Url: string; out U: TUri; out Error: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  Error := 'Invalid URL';
  for I := 1 to Length(Url) do
    if Url[I] in [#0..' ', #127, '\', '"', '<', '>'] then Exit;
  if (CompareText(Copy(Url, 1, 7), 'http://') <> 0) and (CompareText(Copy(Url, 1, 8), 'https://') <> 0) then
  begin
    Error := 'the URL must start with http:// or https://';
    Exit;
  end;
  if not U.From(Url) or (U.Layer <> nlTcp) then Exit;
  I := Pos('#', U.Address);
  if I > 0 then U.Address := Copy(U.Address, 1, I - 1);
  Error := '';
  Result := True;
end;

function DoOnce(const R: TRawRequest; const U: TUri; Deadline: QWord; out A: TRawResponse): Boolean;
var
  Key, Headers, Mime, Agent: string;
  S: TGuardedSocket;
  O: THttpRequestExtendedOptions;
  B: TBodyStream;
  Reused, Good: Boolean;
  Left: Int64;
  Who: string;
begin
  A := Default(TRawResponse);
  A.Url := R.Url;
  Who := U.Server + ':' + U.Port;
  Key := BoolToStr(U.Https, 'https', 'http') + '|' + Who + '|' + BoolToStr(R.Insecure, 'i', '') + '|' + R.CaFile + '|' +
    R.CertFile + '|' + R.KeyFile + '|' + R.Proxy;
  Headers := R.Headers;
  Mime := TakeHeader(Headers, 'Content-Type');
  Agent := TakeHeader(Headers, 'User-Agent');
  if Agent = '' then Agent := 'FwHttp/1.0';
  B := TBodyStream.Create;
  S := nil;
  try
    B.FMax := R.MaxBody;
    B.FDeadline := Deadline;
    repeat
      S := TakeIdle(Key);
      Reused := S <> nil;
      Left := Int64(Deadline) - Int64(GetTickCount64);
      if Left <= 0 then
      begin
        A.Error := 'Timed out calling ' + Who;
        Exit(False);
      end;
      if S = nil then
      begin
        O.InitDefault;
        O.TLS.IgnoreCertificateErrors := R.Insecure;
        O.TLS.CACertificatesFile := R.CaFile;
        O.TLS.CertificateFile := R.CertFile;
        O.TLS.PrivateKeyFile := R.KeyFile;
        O.Proxy := R.Proxy;
        O.ConnectTimeoutMS := R.ConnectTimeoutMs;
        if (Left < O.ConnectTimeoutMS) or (O.ConnectTimeoutMS <= 0) then O.ConnectTimeoutMS := Left;
        O.SendTimeoutMS := Left;
        O.ReceiveTimeoutMS := Left;
        O.RedirectMax := 0;
        { never repeat on our own after sending: that is up to Retry }
        O.RequestOptions := [hcoNoRetryAfterSend, hcoNoAuthRetry, hcoHeadersUnfiltered];
        try
          S := TGuardedSocket.OpenOptions(U, O);
        except
          on E: Exception do
          begin
            A.Error := 'Failed to connect to ' + Who + ': ' + E.Message;
            Exit(False);
          end;
        end;
        Left := Int64(Deadline) - Int64(GetTickCount64);
        if Left < 1 then Left := 1;
      end;
      S.SendTimeout := Left;
      S.ReceiveTimeout := Left;
      S.UserAgent := Agent;
      B.FLen := 0;
      S.FMax := R.MaxBody;
      S.FStart := S.BytesIn;
      S.FDeadline := Deadline;
      try
        A.Status := S.Request(U.Address, R.Method, 30000, Headers, R.Body, Mime, False, nil, B);
      except
        on E: Exception do
        begin
          A.Error := S.FWhy;
          if A.Error = '' then A.Error := E.Message;
          A.Error := 'Bad response from ' + Who + ': ' + A.Error;
          FreeAndNil(S);
          A.Status := 0;
          Exit(False);
        end;
      end;
      { a response cut short may look complete; and mORMot returns 505 for things that are not even HTTP }
      if (S.FWhy <> '') or ((A.Status = 505) and (Copy(S.Http.CommandResp, 1, 7) <> 'HTTP/1.')) then
      begin
        A.Error := S.FWhy;
        if A.Error = '' then A.Error := 'not an HTTP response';
        A.Error := 'Bad response from ' + Who + ': ' + A.Error;
        FreeAndNil(S);
        A.Status := 0;
        Exit(False);
      end;
      Good := (A.Status >= 200) and (A.Status < 600);
      if Good then Break;
      FreeAndNil(S);
      A.Status := 0;
      { the kept connection died just now. If the method can be repeated, open another one; only once }
      if Reused and (B.FLen = 0) and ((R.Method = 'GET') or (R.Method = 'HEAD') or (R.Method = 'OPTIONS')) and
        (GetTickCount64 + 50 < Deadline) then Continue;
      if GetTickCount64 >= Deadline then A.Error := 'Timed out waiting for the response from ' + Who
      else A.Error := 'The connection to ' + Who + ' dropped before the response';
      Exit(False);
    until False;
    SetString(A.Body, PChar(B.FText), B.FLen);
    A.Headers := S.Headers;
    { a leftover byte would be read as the response to the next request }
    if S.SockIsDefined and not (hfConnectionClose in S.Http.HeaderFlags) and (S.SockInPending(-1) = 0) then
    begin
      S.FDeadline := 0;
      GiveBack(Key, S);
      S := nil;
    end;
    Result := True;
  finally
    S.Free;
    B.Free;
  end;
end;

function DoSend(const Request: TRawRequest; out A: TRawResponse): Boolean;
var
  R: TRawRequest;
  U, N: TUri;
  Deadline: QWord;
  Hops: Integer;
  Where: string;
  Address: RawUtf8;
begin
  R := Request;
  A := Default(TRawResponse);
  A.Url := R.Url;
  if R.TimeoutMs <= 0 then R.TimeoutMs := 30000;
  Deadline := GetTickCount64 + QWord(R.TimeoutMs);
  if not ParseUrl(R.Url, U, A.Error) then Exit(False);
  if U.User <> '' then
  begin
    if FindHeader(R.Headers, 'Authorization') = '' then
      PutHeader(R.Headers, 'Authorization', 'Basic ' + Str.ToBase64(UrlDecode(U.User) + ':' + UrlDecode(U.Password)));
    R.Url := BoolToStr(U.Https, 'https://', 'http://') + U.Server + ':' + U.Port + '/' + U.Address;
  end;
  Hops := 0;
  repeat
    Result := DoOnce(R, U, Deadline, A);
    A.Url := R.Url;
    if not Result or not ((A.Status >= 301) and (A.Status <= 303) or (A.Status = 307) or (A.Status = 308)) then Exit;
    Where := FindHeader(A.Headers, 'Location');
    if (Where = '') or (Hops >= R.MaxRedirects) then Exit;
    Inc(Hops);
    Address := '/' + U.Address;
    N.Clear;
    if not N.FromLocation(Address, U.Server, U.Port, U.Https, Where) or not (N.UriScheme in [usHttp, usHttps]) or
      (N.Layer <> nlTcp) then Exit;
    { never goes from https to http }
    if U.Https and not N.Https then Exit;
    if not N.Same(U.Server, U.Port, U.Https) then
    begin
      { another server does not get the credentials }
      DropHeader(R.Headers, 'Authorization');
      DropHeader(R.Headers, 'Cookie');
      DropHeader(R.Headers, 'X-Api-Key');
    end;
    if ((A.Status <= 302) and (R.Method = 'POST')) or ((A.Status = 303) and (R.Method <> 'HEAD')) then
    begin
      R.Method := 'GET';
      R.Body := '';
      DropHeader(R.Headers, 'Content-Type');
    end;
    R.Url := BoolToStr(N.Https, 'https://', 'http://') + N.Server;
    if N.Port <> BoolToStr(N.Https, '443', '80') then R.Url := R.Url + ':' + N.Port;
    R.Url := R.Url + '/' + N.Address;
    if not ParseUrl(R.Url, U, A.Error) then Exit(False);
  until False;
end;

{ ---------- fake responses ---------- }

{ 'github.com/*' matches any scheme }
function UrlMatches(const Pattern, Url: string): Boolean;
begin
  if (Pattern <> '') and (Pattern[1] = '*') then Result := Str.Matches(Pattern, Url)
  else Result := Str.Matches('*' + Pattern, Url);
end;

function RequestObject(const R: TRawRequest): TClientRequest;
begin
  Result := TClientRequest.Create;
  Result.FRaw := R;
end;

{ True = answered by a fake response }
function AnswerFake(const R: TRawRequest; out A: TRawResponse; out Good: Boolean): Boolean;
var
  I, Hit: Integer;
  F: TFakeResponse;
  Callback: TFakeCallback;
  Method: TFakeCallbackMethod;
  Stray: Boolean;
begin
  Result := False;
  Good := True;
  A := Default(TRawResponse);
  A.Url := R.Url;
  Callback := nil;
  Method := nil;
  F := Default(TFakeResponse);
  EnterCriticalSection(FakeLock);
  try
    if not Faking then Exit;
    Hit := -1;
    for I := 0 to High(Stubs) do
      if UrlMatches(Stubs[I].Pattern, R.Url) then
      begin
        Hit := I;
        Break;
      end;
    if Hit < 0 then
    begin
      Stray := Prevent;
      for I := 0 to High(Allowed) do
        if UrlMatches(Allowed[I], R.Url) then Stray := False;
      if Stray then
        raise EHttpClient.Create('Request without a fake response: ' + R.Method + ' ' + Str.Before(R.Url, '?'));
    end;
    SetLength(Sent, Length(Sent) + 1);
    Sent[High(Sent)] := R;
    if Hit < 0 then Exit;
    if Stubs[Hit].Sequence <> nil then
    begin
      if Stubs[Hit].Sequence.FNext < Length(Stubs[Hit].Sequence.FItems) then
      begin
        F := Stubs[Hit].Sequence.FItems[Stubs[Hit].Sequence.FNext];
        Inc(Stubs[Hit].Sequence.FNext);
      end
      else if Stubs[Hit].Sequence.FHasEmpty then F := Stubs[Hit].Sequence.FEmpty
      else raise EHttpClient.Create('The fake response sequence is empty: ' + Stubs[Hit].Pattern);
    end
    else
    begin
      F := Stubs[Hit].Response;
      Callback := Stubs[Hit].Callback;
      Method := Stubs[Hit].Method;
    end;
  finally
    LeaveCriticalSection(FakeLock);
  end;
  Result := True;
  if Assigned(Callback) or Assigned(Method) then
  begin
    BeginScope;
    try
      if Assigned(Callback) then F := Callback(RequestObject(R)) else F := Method(RequestObject(R));
    finally
      EndScope;
    end;
  end;
  Good := not F.Fail;
  if F.Fail then
  begin
    A.Error := 'Simulated connection failure';
    Exit;
  end;
  A.Status := F.Status;
  A.Body := F.Body;
  A.Headers := F.Headers;
end;

function SendRaw(const R: TRawRequest; out A: TRawResponse): Boolean;
begin
  if Faking and AnswerFake(R, A, Result) then Exit;
  Result := DoSend(R, A);
end;

function NewRawRequest(const Method, Url: string): TRawRequest;
begin
  Result := Default(TRawRequest);
  Result.Method := Method;
  Result.Url := Url;
  Result.TimeoutMs := 30000;
  Result.ConnectTimeoutMs := 10000;
  Result.MaxRedirects := 5;
end;

{ ---------- TClientRequest ---------- }

function TClientRequest.Method: string;
begin
  Result := FRaw.Method;
end;

function TClientRequest.Url: string;
begin
  Result := FRaw.Url;
end;

function TClientRequest.Body: string;
begin
  Result := FRaw.Body;
end;

function TClientRequest.Header(const Name: string): string;
begin
  Result := FindHeader(FRaw.Headers, Name);
end;

function TClientRequest.HasHeader(const Name, Value: string): Boolean;
var
  E: Integer;
begin
  Result := LocateHeader(FRaw.Headers, Name, E) > 0;
  if Result and (Value <> '') then Result := Header(Name) = Value;
end;

function TClientRequest.Data: TJson;
var
  Before: TScope;
begin
  if FData = nil then
  begin
    Before := EnterScope;
    try
      ReadData;
    finally
      SwitchScope(Before);
    end;
  end;
  Result := FData;
end;

procedure TClientRequest.ReadData;
var
  Part, K: string;
begin
  if Pos('json', LowerCase(Header('Content-Type'))) > 0 then
    FData := ParseJson(FRaw.Body)
  else if Pos('x-www-form-urlencoded', LowerCase(Header('Content-Type'))) > 0 then
  begin
    FData := TJson.New(jkObject);
    for Part in FRaw.Body.Split(['&']) do
    begin
      K := UrlDecode(Str.Before(Part, '='));
      K := StringReplace(StringReplace(K, '][', '.', [rfReplaceAll]), '[', '.', [rfReplaceAll]);
      K := StringReplace(K, ']', '', [rfReplaceAll]);
      if K <> '' then Arr.Put(FData, K, UrlDecode(Copy(Part, Pos('=', Part) + 1, MaxInt)));
    end;
  end;
end;

function TClientRequest.Value(const Path: string): string;
begin
  Result := Arr.GetString(Data, Path);
end;

{ ---------- TClientResponse ---------- }

constructor TClientResponse.Create(const Raw: TRawResponse);
begin
  FRaw := Raw;
end;

function TClientResponse.Status: Integer;
begin
  Result := FRaw.Status;
end;

function TClientResponse.Body: string;
begin
  Result := FRaw.Body;
end;

function TClientResponse.Json: TJson;
var
  Before: TScope;
begin
  if not FParsed then
  begin
    FParsed := True;
    Before := EnterScope;
    try
      try
        if FRaw.Body <> '' then FJson := ParseJson(FRaw.Body);
      except
        on EJson do FJson := nil;
      end;
    finally
      SwitchScope(Before);
    end;
  end;
  Result := FJson;
end;

function TClientResponse.Json(const Path: string): TJson;
begin
  Result := Arr.Get(Self.Json(), Path);
end;

function TClientResponse.Value(const Path, Default: string): string;
begin
  Result := Arr.GetString(Json, Path, Default);
end;

function TClientResponse.Header(const Name: string): string;
begin
  Result := FindHeader(FRaw.Headers, Name);
end;

function TClientResponse.Headers: string;
begin
  Result := FRaw.Headers;
end;

function TClientResponse.EffectiveUri: string;
begin
  Result := FRaw.Url;
end;

function TClientResponse.Ok: Boolean;
begin
  Result := FRaw.Status = 200;
end;

function TClientResponse.Created: Boolean;
begin
  Result := FRaw.Status = 201;
end;

function TClientResponse.NoContent: Boolean;
begin
  Result := FRaw.Status = 204;
end;

function TClientResponse.Unauthorized: Boolean;
begin
  Result := FRaw.Status = 401;
end;

function TClientResponse.Forbidden: Boolean;
begin
  Result := FRaw.Status = 403;
end;

function TClientResponse.NotFound: Boolean;
begin
  Result := FRaw.Status = 404;
end;

function TClientResponse.Conflict: Boolean;
begin
  Result := FRaw.Status = 409;
end;

function TClientResponse.UnprocessableEntity: Boolean;
begin
  Result := FRaw.Status = 422;
end;

function TClientResponse.TooManyRequests: Boolean;
begin
  Result := FRaw.Status = 429;
end;

function TClientResponse.Successful: Boolean;
begin
  Result := (FRaw.Status >= 200) and (FRaw.Status < 300);
end;

function TClientResponse.Redirect: Boolean;
begin
  Result := (FRaw.Status >= 300) and (FRaw.Status < 400);
end;

function TClientResponse.Failed: Boolean;
begin
  Result := (FRaw.Status >= 400) or ConnectionFailed;
end;

function TClientResponse.ClientError: Boolean;
begin
  Result := (FRaw.Status >= 400) and (FRaw.Status < 500);
end;

function TClientResponse.ServerError: Boolean;
begin
  Result := FRaw.Status >= 500;
end;

function TClientResponse.ConnectionFailed: Boolean;
begin
  Result := FRaw.Status = 0;
end;

function TClientResponse.Error: string;
begin
  Result := FRaw.Error;
end;

function RequestError(R: TClientResponse): Exception;
var
  E: EHttpRequest;
  M: string;
begin
  if R.ConnectionFailed then Exit(EHttpConnection.Create(R.Error));
  M := 'The HTTP request returned ' + IntToStr(R.Status);
  { short excerpt, on a single line }
  if R.Body <> '' then M := M + ': ' + EscapeControls(Str.Limit(ValidUtf8(Copy(R.Body, 1, 500)), 120));
  E := EHttpRequest.Create(M);
  E.Status := R.Status;
  E.Body := R.Body;
  E.Response := R;
  Result := E;
end;

function TClientResponse.Throw: TClientResponse;
begin
  if Failed then raise RequestError(Self);
  Result := Self;
end;

function TClientResponse.ThrowIf(Condition: Boolean): TClientResponse;
begin
  if Condition then Result := Throw else Result := Self;
end;

function TClientResponse.ThrowUnless(Condition: Boolean): TClientResponse;
begin
  Result := ThrowIf(not Condition);
end;

function TClientResponse.ThrowIfStatus(Code: Integer): TClientResponse;
begin
  if FRaw.Status = Code then raise RequestError(Self);
  Result := Self;
end;

{ ---------- TFakeSequence ---------- }

function FakeOf(const Body: string; Status: Integer; const Headers: string): TFakeResponse;
begin
  Result.Status := Status;
  Result.Body := Body;
  Result.Headers := Headers;
  Result.Fail := False;
end;

function TFakeSequence.Push(const Body: string; Status: Integer; const Headers: string): TFakeSequence;
begin
  EnterCriticalSection(FakeLock);
  SetLength(FItems, Length(FItems) + 1);
  FItems[High(FItems)] := FakeOf(Body, Status, Headers);
  LeaveCriticalSection(FakeLock);
  Result := Self;
end;

function TFakeSequence.Push(Body: TJson; Status: Integer): TFakeSequence;
begin
  Result := Push(Body.AsString, Status, 'Content-Type: application/json');
end;

function TFakeSequence.PushStatus(Status: Integer): TFakeSequence;
begin
  Result := Push('', Status);
end;

function TFakeSequence.PushFailedConnection: TFakeSequence;
begin
  Result := Push('', 0);
  FItems[High(FItems)].Fail := True;
end;

function TFakeSequence.WhenEmpty(const Response: TFakeResponse): TFakeSequence;
begin
  FEmpty := Response;
  FHasEmpty := True;
  Result := Self;
end;

{ ---------- TPendingRequest ---------- }

function ToFloat(const S: string): Double;
var
  Code: Integer;
begin
  Val(S, Result, Code);
  if Code <> 0 then raise EHttpClient.Create('Invalid number in the options');
end;

{ only builds the form when it is going to be used }
function BuildForm(F: TBodyFormat; const Pairs: array of const): string; overload;
begin
  if F in [bfForm, bfMultipart] then Result := BuildQuery(Pairs) else Result := '';
end;

function BuildForm(F: TBodyFormat; Data: TJson): string; overload;
begin
  if F in [bfForm, bfMultipart] then Result := BuildQuery(Data) else Result := '';
end;

constructor TPendingRequest.Create;
begin
  FRaw := NewRawRequest('', '');
  { a huge third-party response must not exhaust the API memory. Change it with WithOptions(['max_body', N]); 0 = no limit }
  FRaw.MaxBody := 64 * 1024 * 1024;
  FTries := 1;
  FRetryThrow := True;
end;

function TPendingRequest.WithHeader(const Name, Value: string): TPendingRequest;
begin
  if CompareText(Name, 'Host') = 0 then raise EHttpClient.Create('The Host header comes from the URL');
  if CompareText(Name, 'Content-Length') = 0 then raise EHttpClient.Create('Content-Length is computed');
  PutHeader(FRaw.Headers, Name, Value);
  Result := Self;
end;

function TPendingRequest.WithHeaders(const Pairs: array of string): TPendingRequest;
var
  I: Integer;
begin
  if Odd(Length(Pairs)) then raise EHttpClient.Create('Provide pairs: name, value');
  I := 0;
  while I < High(Pairs) do
  begin
    WithHeader(Pairs[I], Pairs[I + 1]);
    Inc(I, 2);
  end;
  Result := Self;
end;

function TPendingRequest.WithoutHeader(const Name: string): TPendingRequest;
begin
  DropHeader(FRaw.Headers, Name);
  Result := Self;
end;

function TPendingRequest.WithToken(const Token, Kind: string): TPendingRequest;
begin
  Result := WithHeader('Authorization', Trim(Kind + ' ' + Token));
end;

function TPendingRequest.WithBasicAuth(const User, Password: string): TPendingRequest;
begin
  Result := WithHeader('Authorization', 'Basic ' + Str.ToBase64(User + ':' + Password));
end;

function TPendingRequest.WithUserAgent(const Agent: string): TPendingRequest;
begin
  Result := WithHeader('User-Agent', Agent);
end;

function TPendingRequest.Accept(const Mime: string): TPendingRequest;
begin
  Result := WithHeader('Accept', Mime);
end;

function TPendingRequest.AcceptJson: TPendingRequest;
begin
  Result := Accept('application/json');
end;

function TPendingRequest.AsJson: TPendingRequest;
begin
  FFormat := bfJson;
  Result := Self;
end;

function TPendingRequest.AsForm: TPendingRequest;
begin
  FFormat := bfForm;
  Result := Self;
end;

function TPendingRequest.AsMultipart: TPendingRequest;
begin
  FFormat := bfMultipart;
  Result := Self;
end;

function TPendingRequest.WithBody(const Content, Mime: string): TPendingRequest;
begin
  FFormat := bfRaw;
  FRawBody := Content;
  FRawType := Mime;
  Result := Self;
end;

function TPendingRequest.Attach(const Name, Content, FileName, Mime: string): TPendingRequest;
begin
  SetLength(FParts, Length(FParts) + 1);
  FParts[High(FParts)].Name := Name;
  FParts[High(FParts)].Content := Content;
  FParts[High(FParts)].FileName := FileName;
  FParts[High(FParts)].Mime := Mime;
  Result := AsMultipart;
end;

function TPendingRequest.Timeout(Seconds: Integer): TPendingRequest;
begin
  FRaw.TimeoutMs := Seconds * 1000;
  Result := Self;
end;

function TPendingRequest.ConnectTimeout(Seconds: Integer): TPendingRequest;
begin
  FRaw.ConnectTimeoutMs := Seconds * 1000;
  Result := Self;
end;

function TPendingRequest.Retry(Times, SleepMs: Integer; ThrowAtEnd: Boolean): TPendingRequest;
begin
  if Times < 1 then Times := 1;
  FTries := Times;
  SetLength(FDelays, 1);
  FDelays[0] := SleepMs;
  FRetryThrow := ThrowAtEnd;
  Result := Self;
end;

function TPendingRequest.Retry(Times, SleepMs: Integer; When: TRetryWhen; ThrowAtEnd: Boolean): TPendingRequest;
begin
  Result := Retry(Times, SleepMs, ThrowAtEnd);
  FWhen := When;
end;

function TPendingRequest.Retry(Times, SleepMs: Integer; When: TRetryWhenMethod; ThrowAtEnd: Boolean): TPendingRequest;
begin
  Result := Retry(Times, SleepMs, ThrowAtEnd);
  FWhenMethod := When;
end;

function TPendingRequest.Retry(const DelaysMs: array of Integer; ThrowAtEnd: Boolean): TPendingRequest;
var
  I: Integer;
begin
  Result := Retry(Length(DelaysMs) + 1, 0, ThrowAtEnd);
  if Length(DelaysMs) = 0 then Exit;
  SetLength(FDelays, Length(DelaysMs));
  for I := 0 to High(DelaysMs) do FDelays[I] := DelaysMs[I];
end;

function TPendingRequest.BaseUrl(const Url: string): TPendingRequest;
begin
  FBase := Url;
  while (FBase <> '') and (FBase[Length(FBase)] = '/') do SetLength(FBase, Length(FBase) - 1);
  Result := Self;
end;

function TPendingRequest.WithQueryParameters(const Pairs: array of const): TPendingRequest;
var
  Q: string;
begin
  Q := BuildQuery(Pairs);
  if (FQuery <> '') and (Q <> '') then FQuery := FQuery + '&';
  FQuery := FQuery + Q;
  Result := Self;
end;

function TPendingRequest.WithUrlParameters(const Pairs: array of string): TPendingRequest;
var
  I: Integer;
begin
  if Odd(Length(Pairs)) then raise EHttpClient.Create('Provide pairs: name, value');
  SetLength(FUrlParams, Length(Pairs));
  for I := 0 to High(Pairs) do FUrlParams[I] := Pairs[I];
  Result := Self;
end;

function TPendingRequest.WithoutVerifying: TPendingRequest;
begin
  FRaw.Insecure := True;
  Result := Self;
end;

function TPendingRequest.WithoutRedirecting: TPendingRequest;
begin
  Result := MaxRedirects(0);
end;

function TPendingRequest.MaxRedirects(Count: Integer): TPendingRequest;
begin
  FRaw.MaxRedirects := Count;
  Result := Self;
end;

function TPendingRequest.WithOptions(const Pairs: array of const): TPendingRequest;
var
  I: Integer;
  V: string;
  Off: Boolean;
begin
  if Odd(Length(Pairs)) then raise EHttpClient.Create('Provide pairs: option, value');
  I := 0;
  while I < High(Pairs) do
  begin
    V := VarRecToText(Pairs[I + 1]);
    Off := (Pairs[I + 1].VType = vtBoolean) and not Pairs[I + 1].VBoolean;
    case VarRecToText(Pairs[I]) of
      'verify':
        begin
          FRaw.Insecure := Off;
          if Pairs[I + 1].VType <> vtBoolean then FRaw.CaFile := V;
        end;
      'proxy': if Off or (V = '') then FRaw.Proxy := 'none' else FRaw.Proxy := V;
      'allow_redirects': if Off then FRaw.MaxRedirects := 0;
      'timeout': FRaw.TimeoutMs := Round(ToFloat(V) * 1000);
      'connect_timeout': FRaw.ConnectTimeoutMs := Round(ToFloat(V) * 1000);
      'cert': FRaw.CertFile := V;
      'ssl_key': FRaw.KeyFile := V;
      'max_body': FRaw.MaxBody := StrToInt64(V);
    else
      raise EHttpClient.Create('Unknown option: ' + VarRecToText(Pairs[I]));
    end;
    Inc(I, 2);
  end;
  Result := Self;
end;

function TPendingRequest.Throw: TPendingRequest;
begin
  FThrow := True;
  Result := Self;
end;

function TPendingRequest.Expand(const Url: string): string;
var
  I: Integer;
begin
  Result := Url;
  I := 0;
  while I < High(FUrlParams) do
  begin
    Result := StringReplace(Result, '{+' + FUrlParams[I] + '}', FUrlParams[I + 1], [rfReplaceAll]);
    Result := StringReplace(Result, '{' + FUrlParams[I] + '}', UrlEncode(FUrlParams[I + 1]), [rfReplaceAll]);
    Inc(I, 2);
  end;
  if (FBase <> '') and not Str.StartsWith(LowerCase(Copy(Result, 1, 8)), ['http://', 'https://']) then
  begin
    while (Result <> '') and (Result[1] = '/') do System.Delete(Result, 1, 1);
    if Result = '' then Result := FBase else Result := FBase + '/' + Result;
  end;
  if FQuery <> '' then
    if Pos('?', Result) > 0 then Result := Result + '&' + FQuery else Result := Result + '?' + FQuery;
end;

{ quotes and line breaks in the name must not close the part header }
function PartName(const S: string): string;
begin
  Result := StringReplace(S, '"', '%22', [rfReplaceAll]);
  Result := StringReplace(Result, #13, '%0D', [rfReplaceAll]);
  Result := StringReplace(Result, #10, '%0A', [rfReplaceAll]);
end;

procedure TPendingRequest.Prepare(const Method, Url, Json, Form: string; HasData: Boolean; out R: TRawRequest);
var
  Boundary, B, Part: string;
  I: Integer;
  F: TBodyFormat;
begin
  R := FRaw;
  R.Method := Method;
  R.Url := Expand(Url);
  F := FFormat;
  if (F <> bfRaw) and not HasData and (FParts = nil) then Exit;
  case F of
    bfRaw:
      begin
        R.Body := FRawBody;
        if FindHeader(R.Headers, 'Content-Type') = '' then PutHeader(R.Headers, 'Content-Type', FRawType);
      end;
    bfJson:
      begin
        R.Body := Json;
        if FindHeader(R.Headers, 'Content-Type') = '' then PutHeader(R.Headers, 'Content-Type', 'application/json');
      end;
    bfForm:
      begin
        R.Body := Form;
        PutHeader(R.Headers, 'Content-Type', 'application/x-www-form-urlencoded');
      end;
    bfMultipart:
      begin
        Boundary := 'fw' + Str.Random(30);
        B := '';
        if Form <> '' then
          for Part in Form.Split(['&']) do
            B := B + '--' + Boundary + #13#10'Content-Disposition: form-data; name="' + PartName(UrlDecode(Str.Before(Part, '='))) +
              '"'#13#10#13#10 + UrlDecode(Copy(Part, Pos('=', Part) + 1, MaxInt)) + #13#10;
        for I := 0 to High(FParts) do
        begin
          B := B + '--' + Boundary + #13#10'Content-Disposition: form-data; name="' + PartName(FParts[I].Name) + '"';
          if FParts[I].FileName <> '' then B := B + '; filename="' + PartName(FParts[I].FileName) + '"';
          Part := FParts[I].Mime;
          if (Part = '') and (FParts[I].FileName <> '') then Part := 'application/octet-stream';
          if Part <> '' then B := B + #13#10'Content-Type: ' + PartName(Part);
          B := B + #13#10#13#10 + FParts[I].Content + #13#10;
        end;
        R.Body := B + '--' + Boundary + '--'#13#10;
        PutHeader(R.Headers, 'Content-Type', 'multipart/form-data; boundary=' + Boundary);
      end;
  end;
end;

function TPendingRequest.ShouldRetry(E: Exception): Boolean;
begin
  Result := True;
  if Assigned(FWhen) then Result := FWhen(E, Self)
  else if Assigned(FWhenMethod) then Result := FWhenMethod(E, Self);
end;

function DelayOf(const Delays: array of Integer; Attempt: Integer): Integer;
begin
  if Length(Delays) = 0 then Exit(0);
  if Attempt > Length(Delays) then Attempt := Length(Delays);
  Result := Delays[Attempt - 1];
end;

function TPendingRequest.Run(const Method, Url, Json, Form: string; HasData: Boolean): TClientResponse;
var
  R: TRawRequest;
  A: TRawResponse;
  I, N: Integer;
  E: Exception;
  Again: Boolean;
begin
  if FPool <> nil then
  begin
    if Assigned(FWhen) or Assigned(FWhenMethod) then
      raise EHttpClient.Create('In a Pool, Retry does not accept a condition');
    Prepare(Method, Url, Json, Form, HasData, R);
    N := FPool.FCount;
    if N = Length(FPool.FJobs) then SetLength(FPool.FJobs, N * 2 + 8);
    FPool.FJobs[N].Name := FPoolName;
    FPool.FJobs[N].Raw := R;
    FPool.FJobs[N].Tries := FTries;
    SetLength(FPool.FJobs[N].Delays, Length(FDelays));
    for I := 0 to High(FDelays) do FPool.FJobs[N].Delays[I] := FDelays[I];
    Inc(FPool.FCount);
    Exit(nil);
  end;
  I := 1;
  repeat
    { built on every attempt: the Retry condition may have changed the token }
    Prepare(Method, Url, Json, Form, HasData, R);
    SendRaw(R, A);
    Result := TClientResponse.Create(A);
    if not Result.Failed then Exit;
    if I >= FTries then Break;
    E := RequestError(Result);
    try
      Again := ShouldRetry(E);
    finally
      E.Free;
    end;
    if not Again then Break;
    Sleep(DelayOf(FDelays, I));
    Inc(I);
  until False;
  if Result.ConnectionFailed or FThrow or ((FTries > 1) and FRetryThrow) then raise RequestError(Result);
end;

function TPendingRequest.Get(const Url: string): TClientResponse;
begin
  Result := Run('GET', Url, '', '', False);
end;

function TPendingRequest.Get(const Url: string; const Query: array of const): TClientResponse;
var
  Q: string;
begin
  Q := BuildQuery(Query);
  if Q = '' then Exit(Self.Get(Url));
  if Pos('?', Url) > 0 then Result := Self.Get(Url + '&' + Q) else Result := Self.Get(Url + '?' + Q);
end;

function TPendingRequest.Head(const Url: string): TClientResponse;
begin
  Result := Run('HEAD', Url, '', '', False);
end;

function TPendingRequest.Post(const Url: string): TClientResponse;
begin
  Result := Run('POST', Url, '', '', False);
end;

function TPendingRequest.Post(const Url: string; const Data: array of const): TClientResponse;
begin
  Result := Run('POST', Url, PairsToJson(Data), BuildForm(FFormat, Data), True);
end;

function TPendingRequest.Post(const Url: string; Data: TJson): TClientResponse;
begin
  Result := Run('POST', Url, Data.AsString, BuildForm(FFormat, Data), True);
end;

function TPendingRequest.Put(const Url: string): TClientResponse;
begin
  Result := Run('PUT', Url, '', '', False);
end;

function TPendingRequest.Put(const Url: string; const Data: array of const): TClientResponse;
begin
  Result := Run('PUT', Url, PairsToJson(Data), BuildForm(FFormat, Data), True);
end;

function TPendingRequest.Put(const Url: string; Data: TJson): TClientResponse;
begin
  Result := Run('PUT', Url, Data.AsString, BuildForm(FFormat, Data), True);
end;

function TPendingRequest.Patch(const Url: string): TClientResponse;
begin
  Result := Run('PATCH', Url, '', '', False);
end;

function TPendingRequest.Patch(const Url: string; const Data: array of const): TClientResponse;
begin
  Result := Run('PATCH', Url, PairsToJson(Data), BuildForm(FFormat, Data), True);
end;

function TPendingRequest.Patch(const Url: string; Data: TJson): TClientResponse;
begin
  Result := Run('PATCH', Url, Data.AsString, BuildForm(FFormat, Data), True);
end;

function TPendingRequest.Delete(const Url: string): TClientResponse;
begin
  Result := Run('DELETE', Url, '', '', False);
end;

function TPendingRequest.Delete(const Url: string; const Data: array of const): TClientResponse;
begin
  Result := Run('DELETE', Url, PairsToJson(Data), BuildForm(FFormat, Data), True);
end;

function TPendingRequest.Delete(const Url: string; Data: TJson): TClientResponse;
begin
  Result := Run('DELETE', Url, Data.AsString, BuildForm(FFormat, Data), True);
end;

function TPendingRequest.Send(const Method, Url: string): TClientResponse;
var
  C: Char;
begin
  if Method = '' then raise EHttpClient.Create('Empty HTTP method');
  for C in Method do
    if not (C in ['A'..'Z', '-']) then raise EHttpClient.Create('Invalid HTTP method');
  Result := Run(Method, Url, '', '', False);
end;

function TPendingRequest.Pool: TRequestPool;
begin
  Result := TRequestPool.Create;
end;

{ ---- tests ---- }

procedure AddStub(const S: TStub);
begin
  EnterCriticalSection(FakeLock);
  SetLength(Stubs, Length(Stubs) + 1);
  Stubs[High(Stubs)] := S;
  Faking := True;
  LeaveCriticalSection(FakeLock);
end;

procedure TPendingRequest.Fake;
begin
  Self.Fake('*', '', 200);
end;

procedure TPendingRequest.Fake(const Pattern: string; const Response: TFakeResponse);
var
  S: TStub;
begin
  S := Default(TStub);
  S.Pattern := Pattern;
  S.Response := Response;
  AddStub(S);
end;

procedure TPendingRequest.Fake(const Pattern, Body: string; Status: Integer);
begin
  Self.Fake(Pattern, FakeOf(Body, Status, ''));
end;

procedure TPendingRequest.Fake(Callback: TFakeCallback);
var
  S: TStub;
begin
  S := Default(TStub);
  S.Pattern := '*';
  S.Callback := Callback;
  AddStub(S);
end;

procedure TPendingRequest.Fake(Callback: TFakeCallbackMethod);
var
  S: TStub;
begin
  S := Default(TStub);
  S.Pattern := '*';
  S.Method := Callback;
  AddStub(S);
end;

function TPendingRequest.FakeSequence(const Pattern: string): TFakeSequence;
var
  S: TStub;
begin
  S := Default(TStub);
  S.Pattern := Pattern;
  S.Sequence := TFakeSequence.Create;
  AddStub(S);
  Result := S.Sequence;
end;

function TPendingRequest.Response(const Body: string; Status: Integer; const Headers: string): TFakeResponse;
begin
  Result := FakeOf(Body, Status, Headers);
end;

function TPendingRequest.Response(Body: TJson; Status: Integer): TFakeResponse;
begin
  Result := FakeOf(Body.AsString, Status, 'Content-Type: application/json');
end;

function TPendingRequest.FailedConnection: TFakeResponse;
begin
  Result := FakeOf('', 0, '');
  Result.Fail := True;
end;

procedure TPendingRequest.PreventStrayRequests;
begin
  EnterCriticalSection(FakeLock);
  Prevent := True;
  Faking := True;
  LeaveCriticalSection(FakeLock);
end;

procedure TPendingRequest.AllowStrayRequests(const Patterns: array of string);
var
  I: Integer;
begin
  EnterCriticalSection(FakeLock);
  SetLength(Allowed, Length(Patterns));
  for I := 0 to High(Patterns) do Allowed[I] := Patterns[I];
  LeaveCriticalSection(FakeLock);
end;

procedure ClearFakes;
var
  I: Integer;
begin
  EnterCriticalSection(FakeLock);
  Faking := False;
  Prevent := False;
  Allowed := nil;
  Sent := nil;
  for I := 0 to High(Stubs) do Stubs[I].Sequence.Free;
  Stubs := nil;
  LeaveCriticalSection(FakeLock);
end;

procedure TPendingRequest.StopFaking;
begin
  ClearFakes;
end;

function TPendingRequest.RecordedCount: Integer;
begin
  EnterCriticalSection(FakeLock);
  Result := Length(Sent);
  LeaveCriticalSection(FakeLock);
end;

function TPendingRequest.Recorded(Index: Integer): TClientRequest;
var
  R: TRawRequest;
begin
  EnterCriticalSection(FakeLock);
  try
    if (Index < 0) or (Index > High(Sent)) then raise ERangeError.Create('No such recorded request');
    R := Sent[Index];
  finally
    LeaveCriticalSection(FakeLock);
  end;
  Result := RequestObject(R);
end;

procedure Fail(const Msg: string);
begin
  raise EAssertionFailed.Create(Msg);
end;

procedure TPendingRequest.AssertSent(Check: TRequestCheck);
var
  I: Integer;
begin
  for I := 0 to RecordedCount - 1 do
    if Check(Recorded(I)) then Exit;
  Fail('The expected request was not sent');
end;

procedure TPendingRequest.AssertSent(Check: TRequestCheckMethod);
var
  I: Integer;
begin
  for I := 0 to RecordedCount - 1 do
    if Check(Recorded(I)) then Exit;
  Fail('The expected request was not sent');
end;

procedure TPendingRequest.AssertSent(const UrlPattern: string);
var
  I: Integer;
begin
  for I := 0 to RecordedCount - 1 do
    if UrlMatches(UrlPattern, Recorded(I).Url) then Exit;
  Fail('No request sent to ' + UrlPattern);
end;

procedure TPendingRequest.AssertNotSent(Check: TRequestCheck);
var
  I: Integer;
begin
  for I := 0 to RecordedCount - 1 do
    if Check(Recorded(I)) then Fail('An unexpected request was sent: ' + Recorded(I).Url);
end;

procedure TPendingRequest.AssertNotSent(const UrlPattern: string);
var
  I: Integer;
begin
  for I := 0 to RecordedCount - 1 do
    if UrlMatches(UrlPattern, Recorded(I).Url) then Fail('An unexpected request was sent: ' + Recorded(I).Url);
end;

procedure TPendingRequest.AssertSentCount(Count: Integer);
begin
  if RecordedCount <> Count then Fail(Format('Expected %d requests, got %d', [Count, RecordedCount]));
end;

procedure TPendingRequest.AssertNothingSent;
begin
  AssertSentCount(0);
end;

{ ---------- TRequestPool ---------- }

type
  TPoolWorker = class(TThread)
  public
    Pool: TRequestPool;
    procedure Execute; override;
  end;

procedure TPoolWorker.Execute;
begin
  Pool.Work;
  ReleaseThreadScope;
end;

function TRequestPool.Add(const Name: string): TPendingRequest;
begin
  if FSent then raise EHttpClient.Create('The Pool was already sent');
  Result := TPendingRequest.Create;
  Result.FPool := Self;
  Result.FPoolName := Name;
end;

{ in several threads: each one touches only its own item, and nothing here uses the caller's scope }
procedure TRequestPool.Work;
var
  I, T: Integer;
  Good: Boolean;
begin
  repeat
    I := InterlockedIncrement(FNext) - 1;
    if I >= FCount then Exit;
    for T := 1 to FJobs[I].Tries do
    begin
      try
        Good := SendRaw(FJobs[I].Raw, FJobs[I].Answer) and (FJobs[I].Answer.Status < 400);
      except
        on E: Exception do
        begin
          FJobs[I].Answer := Default(TRawResponse);
          FJobs[I].Answer.Error := E.Message;
          Good := True; { usage error: repeating does not help }
        end;
      end;
      if Good or (T = FJobs[I].Tries) then Break;
      Sleep(DelayOf(FJobs[I].Delays, T));
    end;
  until False;
end;

function TRequestPool.Send(Concurrency: Integer): TRequestPool;
var
  W: array of TPoolWorker;
  I: Integer;
begin
  if FSent then raise EHttpClient.Create('The Pool was already sent');
  FSent := True;
  if Concurrency < 1 then Concurrency := 1;
  if Concurrency > FCount then Concurrency := FCount;
  W := nil;
  SetLength(W, Concurrency - Ord(Concurrency > 0));
  for I := 0 to High(W) do
  begin
    W[I] := TPoolWorker.Create(True);
    W[I].Pool := Self;
    W[I].Start;
  end;
  Work; { this thread works too }
  for I := 0 to High(W) do
  begin
    W[I].WaitFor;
    W[I].Free;
  end;
  for I := 0 to FCount - 1 do FJobs[I].Response := TClientResponse.Create(FJobs[I].Answer);
  Result := Self;
end;

function TRequestPool.GetItem(I: Integer): TClientResponse;
begin
  if (I < 0) or (I >= FCount) or not FSent then raise ERangeError.Create('No such response in the Pool');
  Result := FJobs[I].Response;
end;

function TRequestPool.Named(const Name: string): TClientResponse;
var
  I: Integer;
begin
  for I := 0 to FCount - 1 do
    if FJobs[I].Name = Name then Exit(GetItem(I));
  raise ERangeError.Create('No such response in the Pool: ' + Name);
end;

procedure CloseIdle;
var
  I: Integer;
begin
  for I := 0 to High(Idle) do Idle[I].Sock.Free;
  Idle := nil;
end;

initialization
  InitCriticalSection(IdleLock);
  InitCriticalSection(FakeLock);

finalization
  ClearFakes;
  CloseIdle;
  DoneCriticalSection(IdleLock);
  DoneCriticalSection(FakeLock);

end.
