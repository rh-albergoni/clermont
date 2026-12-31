{ HTTP client: Http.WithToken(Token).Post(Url, ['name', 'Anna']).Json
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
    procedure Prepare(const Method, Url, Json, Form: string; HasData: Boolean; out RawRequest: TRawRequest);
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

  { Pool := Http.Pool; Pool.Add.Get(Url1); Pool.Add('b').WithToken(Token).Get(Url2); Pool.Send(5); Pool[0].Ok; Pool.Named('b').Json }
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
    function GetItem(Index: Integer): TClientResponse;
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
function SendRaw(const RawRequest: TRawRequest; out Response: TRawResponse): Boolean;
{ value of a header in a text made of lines; '' if there is none }
function FindHeader(const Headers, Name: string): string;
{ RFC 3986: only letters, digits and -._~ go through }
function UrlEncode(const Text: string): string;
function UrlDecode(const Text: string): string;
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

function UrlEncode(const Text: string): string;
const
  Hex: array[0..15] of Char = '0123456789ABCDEF';
var
  I, Count: Integer;
begin
  Result := '';
  SetLength(Result, Length(Text) * 3);
  Count := 0;
  for I := 1 to Length(Text) do
    if Text[I] in ['A'..'Z', 'a'..'z', '0'..'9', '-', '.', '_', '~'] then
    begin
      Inc(Count);
      Result[Count] := Text[I];
    end
    else
    begin
      Result[Count + 1] := '%';
      Result[Count + 2] := Hex[Ord(Text[I]) shr 4];
      Result[Count + 3] := Hex[Ord(Text[I]) and 15];
      Inc(Count, 3);
    end;
  SetLength(Result, Count);
end;

function UrlDecode(const Text: string): string;
var
  Index, Value: Integer;
begin
  Result := '';
  Index := 1;
  while Index <= Length(Text) do
  begin
    if (Text[Index] = '%') and (Index + 2 <= Length(Text)) and (Text[Index + 1] in ['0'..'9', 'a'..'f', 'A'..'F']) and
      TryStrToInt('$' + Copy(Text, Index + 1, 2), Value) then
    begin
      Result := Result + Chr(Value);
      Inc(Index, 2);
    end
    else if Text[Index] = '+' then Result := Result + ' '
    else Result := Result + Text[Index];
    Inc(Index);
  end;
end;

procedure AddQuery(var Raw: string; const Name, Value: string);
begin
  if Raw <> '' then Raw := Raw + '&';
  Raw := Raw + Name + '=' + UrlEncode(Value);
end;

procedure QueryInto(var Raw: string; Data: TJson; const Prefix: string);
var
  Child: TJson;
  Index: Integer;
  Name: string;
begin
  Child := Data.First;
  Index := 0;
  while Child <> nil do
  begin
    if Data.Kind = jkArray then Name := IntToStr(Index) else Name := UrlEncode(Child.Key);
    if Prefix <> '' then Name := Prefix + '%5B' + Name + '%5D';
    case Child.Kind of
      jkNull: ; { nulls are skipped }
      jkObject, jkArray: QueryInto(Raw, Child, Name);
      jkBool: if Child.AsBool then AddQuery(Raw, Name, '1') else AddQuery(Raw, Name, '0');
    else
      AddQuery(Raw, Name, Child.AsString);
    end;
    Child := Child.Next;
    Inc(Index);
  end;
end;

function BuildQuery(Data: TJson): string;
begin
  Result := '';
  if Data <> nil then QueryInto(Result, Data, '');
end;

function BuildQuery(const Pairs: array of const): string;
var
  Index: Integer;
  Name: string;
begin
  Result := '';
  if Odd(Length(Pairs)) then raise EHttpClient.Create('Provide pairs: name, value');
  Index := 0;
  while Index < High(Pairs) do
  begin
    Name := UrlEncode(VarRecToText(Pairs[Index]));
    case Pairs[Index + 1].VType of
      vtPointer: ;
      vtBoolean: if Pairs[Index + 1].VBoolean then AddQuery(Result, Name, '1') else AddQuery(Result, Name, '0');
      vtObject:
        if Pairs[Index + 1].VObject is TJson then QueryInto(Result, TJson(Pairs[Index + 1].VObject), Name)
        else raise EHttpClient.Create('Value not accepted in the query');
    else
      AddQuery(Result, Name, VarRecToText(Pairs[Index + 1]));
    end;
    Inc(Index, 2);
  end;
end;

{ line with this name: start and end positions (without the #13#10); 0 if there is none }
function LocateHeader(const Headers, Name: string; out Stop: Integer): Integer;
var
  Position, Finish: Integer;
begin
  Position := 1;
  while Position <= Length(Headers) do
  begin
    Finish := Position;
    while (Finish <= Length(Headers)) and not (Headers[Finish] in [#13, #10]) do Inc(Finish);
    if (Finish - Position > Length(Name)) and (Headers[Position + Length(Name)] = ':') and
      (CompareText(Copy(Headers, Position, Length(Name)), Name) = 0) then
    begin
      Stop := Finish;
      Exit(Position);
    end;
    Position := Finish;
    while (Position <= Length(Headers)) and (Headers[Position] in [#13, #10]) do Inc(Position);
  end;
  Stop := 0;
  Result := 0;
end;

function FindHeader(const Headers, Name: string): string;
var
  Position, Finish: Integer;
begin
  Position := LocateHeader(Headers, Name, Finish);
  if Position = 0 then Result := ''
  else Result := Trim(Copy(Headers, Position + Length(Name) + 1, Finish - Position - Length(Name) - 1));
end;

procedure DropHeader(var Headers: string; const Name: string);
var
  Position, Finish: Integer;
begin
  repeat
    Position := LocateHeader(Headers, Name, Finish);
    if Position = 0 then Break;
    while (Finish <= Length(Headers)) and (Headers[Finish] in [#13, #10]) do Inc(Finish);
    Delete(Headers, Position, Finish - Position);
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
  Character: Char;
begin
  if Name = '' then raise EHttpClient.Create('Header without a name');
  for Character in Name do
    if not (Character in ['a'..'z', 'A'..'Z', '0'..'9', '!', '#'..'''', '*', '+', '-', '.', '^', '_', '`', '|', '~']) then
      raise EHttpClient.Create('Invalid header name');
  { keeps an outside value from creating other headers }
  for Character in Value do
    if Character in [#0..#8, #10..#31, #127] then raise EHttpClient.Create('Invalid value in header ' + Name);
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
  I, Count: Integer;
  Old: array of TGuardedSocket;
begin
  Result := nil;
  Old := nil;
  EnterCriticalSection(IdleLock);
  Count := 0;
  for I := 0 to High(Idle) do
    if GetTickCount64 - Idle[I].Since > IdleSeconds * 1000 then
    begin
      SetLength(Old, Length(Old) + 1);
      Old[High(Old)] := Idle[I].Sock;
    end
    else
    begin
      Idle[Count] := Idle[I];
      Inc(Count);
    end;
  SetLength(Idle, Count);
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

procedure GiveBack(const Key: string; GuardedSocket: TGuardedSocket);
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
    Idle[High(Idle)].Sock := GuardedSocket;
    Idle[High(Idle)].Since := GetTickCount64;
    GuardedSocket := nil;
  end;
  LeaveCriticalSection(IdleLock);
  GuardedSocket.Free;
end;

function ParseUrl(const Url: string; out Uri: TUri; out Error: string): Boolean;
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
  if not Uri.From(Url) or (Uri.Layer <> nlTcp) then Exit;
  I := Pos('#', Uri.Address);
  if I > 0 then Uri.Address := Copy(Uri.Address, 1, I - 1);
  Error := '';
  Result := True;
end;

function DoOnce(const RawRequest: TRawRequest; const Uri: TUri; Deadline: QWord; out Response: TRawResponse): Boolean;
var
  Key, Headers, Mime, Agent: string;
  GuardedSocket: TGuardedSocket;
  ExtendedOptions: THttpRequestExtendedOptions;
  BodyStream: TBodyStream;
  Reused, Good: Boolean;
  Left: Int64;
  Who: string;
begin
  Response := Default(TRawResponse);
  Response.Url := RawRequest.Url;
  Who := Uri.Server + ':' + Uri.Port;
  Key := BoolToStr(Uri.Https, 'https', 'http') + '|' + Who + '|' + BoolToStr(RawRequest.Insecure, 'i', '') + '|' + RawRequest.CaFile + '|' +
    RawRequest.CertFile + '|' + RawRequest.KeyFile + '|' + RawRequest.Proxy;
  Headers := RawRequest.Headers;
  Mime := TakeHeader(Headers, 'Content-Type');
  Agent := TakeHeader(Headers, 'User-Agent');
  if Agent = '' then Agent := 'FwHttp/1.0';
  BodyStream := TBodyStream.Create;
  GuardedSocket := nil;
  try
    BodyStream.FMax := RawRequest.MaxBody;
    BodyStream.FDeadline := Deadline;
    repeat
      GuardedSocket := TakeIdle(Key);
      Reused := GuardedSocket <> nil;
      Left := Int64(Deadline) - Int64(GetTickCount64);
      if Left <= 0 then
      begin
        Response.Error := 'Timed out calling ' + Who;
        Exit(False);
      end;
      if GuardedSocket = nil then
      begin
        ExtendedOptions.InitDefault;
        ExtendedOptions.TLS.IgnoreCertificateErrors := RawRequest.Insecure;
        ExtendedOptions.TLS.CACertificatesFile := RawRequest.CaFile;
        ExtendedOptions.TLS.CertificateFile := RawRequest.CertFile;
        ExtendedOptions.TLS.PrivateKeyFile := RawRequest.KeyFile;
        ExtendedOptions.Proxy := RawRequest.Proxy;
        ExtendedOptions.ConnectTimeoutMS := RawRequest.ConnectTimeoutMs;
        if (Left < ExtendedOptions.ConnectTimeoutMS) or (ExtendedOptions.ConnectTimeoutMS <= 0) then ExtendedOptions.ConnectTimeoutMS := Left;
        ExtendedOptions.SendTimeoutMS := Left;
        ExtendedOptions.ReceiveTimeoutMS := Left;
        ExtendedOptions.RedirectMax := 0;
        { never repeat on our own after sending: that is up to Retry }
        ExtendedOptions.RequestOptions := [hcoNoRetryAfterSend, hcoNoAuthRetry, hcoHeadersUnfiltered];
        try
          GuardedSocket := TGuardedSocket.OpenOptions(Uri, ExtendedOptions);
        except
          on E: Exception do
          begin
            Response.Error := 'Failed to connect to ' + Who + ': ' + E.Message;
            Exit(False);
          end;
        end;
        Left := Int64(Deadline) - Int64(GetTickCount64);
        if Left < 1 then Left := 1;
      end;
      GuardedSocket.SendTimeout := Left;
      GuardedSocket.ReceiveTimeout := Left;
      GuardedSocket.UserAgent := Agent;
      BodyStream.FLen := 0;
      GuardedSocket.FMax := RawRequest.MaxBody;
      GuardedSocket.FStart := GuardedSocket.BytesIn;
      GuardedSocket.FDeadline := Deadline;
      try
        Response.Status := GuardedSocket.Request(Uri.Address, RawRequest.Method, 30000, Headers, RawRequest.Body, Mime, False, nil, BodyStream);
      except
        on E: Exception do
        begin
          Response.Error := GuardedSocket.FWhy;
          if Response.Error = '' then Response.Error := E.Message;
          Response.Error := 'Bad response from ' + Who + ': ' + Response.Error;
          FreeAndNil(GuardedSocket);
          Response.Status := 0;
          Exit(False);
        end;
      end;
      { a response cut short may look complete; and mORMot returns 505 for things that are not even HTTP }
      if (GuardedSocket.FWhy <> '') or ((Response.Status = 505) and (Copy(GuardedSocket.Http.CommandResp, 1, 7) <> 'HTTP/1.')) then
      begin
        Response.Error := GuardedSocket.FWhy;
        if Response.Error = '' then Response.Error := 'not an HTTP response';
        Response.Error := 'Bad response from ' + Who + ': ' + Response.Error;
        FreeAndNil(GuardedSocket);
        Response.Status := 0;
        Exit(False);
      end;
      Good := (Response.Status >= 200) and (Response.Status < 600);
      if Good then Break;
      FreeAndNil(GuardedSocket);
      Response.Status := 0;
      { the kept connection died just now. If the method can be repeated, open another one; only once }
      if Reused and (BodyStream.FLen = 0) and ((RawRequest.Method = 'GET') or (RawRequest.Method = 'HEAD') or (RawRequest.Method = 'OPTIONS')) and
        (GetTickCount64 + 50 < Deadline) then Continue;
      if GetTickCount64 >= Deadline then Response.Error := 'Timed out waiting for the response from ' + Who
      else Response.Error := 'The connection to ' + Who + ' dropped before the response';
      Exit(False);
    until False;
    SetString(Response.Body, PChar(BodyStream.FText), BodyStream.FLen);
    Response.Headers := GuardedSocket.Headers;
    { a leftover byte would be read as the response to the next request }
    if GuardedSocket.SockIsDefined and not (hfConnectionClose in GuardedSocket.Http.HeaderFlags) and (GuardedSocket.SockInPending(-1) = 0) then
    begin
      GuardedSocket.FDeadline := 0;
      GiveBack(Key, GuardedSocket);
      GuardedSocket := nil;
    end;
    Result := True;
  finally
    GuardedSocket.Free;
    BodyStream.Free;
  end;
end;

function DoSend(const Request: TRawRequest; out Response: TRawResponse): Boolean;
var
  RawRequest: TRawRequest;
  Uri, CurrentUri: TUri;
  Deadline: QWord;
  Hops: Integer;
  Where: string;
  Address: RawUtf8;
begin
  RawRequest := Request;
  Response := Default(TRawResponse);
  Response.Url := RawRequest.Url;
  if RawRequest.TimeoutMs <= 0 then RawRequest.TimeoutMs := 30000;
  Deadline := GetTickCount64 + QWord(RawRequest.TimeoutMs);
  if not ParseUrl(RawRequest.Url, Uri, Response.Error) then Exit(False);
  if Uri.User <> '' then
  begin
    if FindHeader(RawRequest.Headers, 'Authorization') = '' then
      PutHeader(RawRequest.Headers, 'Authorization', 'Basic ' + Str.ToBase64(UrlDecode(Uri.User) + ':' + UrlDecode(Uri.Password)));
    RawRequest.Url := BoolToStr(Uri.Https, 'https://', 'http://') + Uri.Server + ':' + Uri.Port + '/' + Uri.Address;
  end;
  Hops := 0;
  repeat
    Result := DoOnce(RawRequest, Uri, Deadline, Response);
    Response.Url := RawRequest.Url;
    if not Result or not ((Response.Status >= 301) and (Response.Status <= 303) or (Response.Status = 307) or (Response.Status = 308)) then Exit;
    Where := FindHeader(Response.Headers, 'Location');
    if (Where = '') or (Hops >= RawRequest.MaxRedirects) then Exit;
    Inc(Hops);
    Address := '/' + Uri.Address;
    CurrentUri.Clear;
    if not CurrentUri.FromLocation(Address, Uri.Server, Uri.Port, Uri.Https, Where) or not (CurrentUri.UriScheme in [usHttp, usHttps]) or
      (CurrentUri.Layer <> nlTcp) then Exit;
    { never goes from https to http }
    if Uri.Https and not CurrentUri.Https then Exit;
    if not CurrentUri.Same(Uri.Server, Uri.Port, Uri.Https) then
    begin
      { another server does not get the credentials }
      DropHeader(RawRequest.Headers, 'Authorization');
      DropHeader(RawRequest.Headers, 'Cookie');
      DropHeader(RawRequest.Headers, 'X-Api-Key');
    end;
    if ((Response.Status <= 302) and (RawRequest.Method = 'POST')) or ((Response.Status = 303) and (RawRequest.Method <> 'HEAD')) then
    begin
      RawRequest.Method := 'GET';
      RawRequest.Body := '';
      DropHeader(RawRequest.Headers, 'Content-Type');
    end;
    RawRequest.Url := BoolToStr(CurrentUri.Https, 'https://', 'http://') + CurrentUri.Server;
    if CurrentUri.Port <> BoolToStr(CurrentUri.Https, '443', '80') then RawRequest.Url := RawRequest.Url + ':' + CurrentUri.Port;
    RawRequest.Url := RawRequest.Url + '/' + CurrentUri.Address;
    if not ParseUrl(RawRequest.Url, Uri, Response.Error) then Exit(False);
  until False;
end;

{ ---------- fake responses ---------- }

{ 'github.com/*' matches any scheme }
function UrlMatches(const Pattern, Url: string): Boolean;
begin
  if (Pattern <> '') and (Pattern[1] = '*') then Result := Str.Matches(Pattern, Url)
  else Result := Str.Matches('*' + Pattern, Url);
end;

function RequestObject(const RawRequest: TRawRequest): TClientRequest;
begin
  Result := TClientRequest.Create;
  Result.FRaw := RawRequest;
end;

{ True = answered by a fake response }
function AnswerFake(const RawRequest: TRawRequest; out Response: TRawResponse; out Good: Boolean): Boolean;
var
  I, Hit: Integer;
  FakeResponse: TFakeResponse;
  Callback: TFakeCallback;
  Method: TFakeCallbackMethod;
  Stray: Boolean;
begin
  Result := False;
  Good := True;
  Response := Default(TRawResponse);
  Response.Url := RawRequest.Url;
  Callback := nil;
  Method := nil;
  FakeResponse := Default(TFakeResponse);
  EnterCriticalSection(FakeLock);
  try
    if not Faking then Exit;
    Hit := -1;
    for I := 0 to High(Stubs) do
      if UrlMatches(Stubs[I].Pattern, RawRequest.Url) then
      begin
        Hit := I;
        Break;
      end;
    if Hit < 0 then
    begin
      Stray := Prevent;
      for I := 0 to High(Allowed) do
        if UrlMatches(Allowed[I], RawRequest.Url) then Stray := False;
      if Stray then
        raise EHttpClient.Create('Request without a fake response: ' + RawRequest.Method + ' ' + Str.Before(RawRequest.Url, '?'));
    end;
    SetLength(Sent, Length(Sent) + 1);
    Sent[High(Sent)] := RawRequest;
    if Hit < 0 then Exit;
    if Stubs[Hit].Sequence <> nil then
    begin
      if Stubs[Hit].Sequence.FNext < Length(Stubs[Hit].Sequence.FItems) then
      begin
        FakeResponse := Stubs[Hit].Sequence.FItems[Stubs[Hit].Sequence.FNext];
        Inc(Stubs[Hit].Sequence.FNext);
      end
      else if Stubs[Hit].Sequence.FHasEmpty then FakeResponse := Stubs[Hit].Sequence.FEmpty
      else raise EHttpClient.Create('The fake response sequence is empty: ' + Stubs[Hit].Pattern);
    end
    else
    begin
      FakeResponse := Stubs[Hit].Response;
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
      if Assigned(Callback) then FakeResponse := Callback(RequestObject(RawRequest)) else FakeResponse := Method(RequestObject(RawRequest));
    finally
      EndScope;
    end;
  end;
  Good := not FakeResponse.Fail;
  if FakeResponse.Fail then
  begin
    Response.Error := 'Simulated connection failure';
    Exit;
  end;
  Response.Status := FakeResponse.Status;
  Response.Body := FakeResponse.Body;
  Response.Headers := FakeResponse.Headers;
end;

function SendRaw(const RawRequest: TRawRequest; out Response: TRawResponse): Boolean;
begin
  if Faking and AnswerFake(RawRequest, Response, Result) then Exit;
  Result := DoSend(RawRequest, Response);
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
  Finish: Integer;
begin
  Result := LocateHeader(FRaw.Headers, Name, Finish) > 0;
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
  Part, Key: string;
begin
  if Pos('json', LowerCase(Header('Content-Type'))) > 0 then
    FData := ParseJson(FRaw.Body)
  else if Pos('x-www-form-urlencoded', LowerCase(Header('Content-Type'))) > 0 then
  begin
    FData := TJson.New(jkObject);
    for Part in FRaw.Body.Split(['&']) do
    begin
      Key := UrlDecode(Str.Before(Part, '='));
      Key := StringReplace(StringReplace(Key, '][', '.', [rfReplaceAll]), '[', '.', [rfReplaceAll]);
      Key := StringReplace(Key, ']', '', [rfReplaceAll]);
      if Key <> '' then Arr.Put(FData, Key, UrlDecode(Copy(Part, Pos('=', Part) + 1, MaxInt)));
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

function RequestError(Response: TClientResponse): Exception;
var
  E: EHttpRequest;
  Text: string;
begin
  if Response.ConnectionFailed then Exit(EHttpConnection.Create(Response.Error));
  Text := 'The HTTP request returned ' + IntToStr(Response.Status);
  { short excerpt, on a single line }
  if Response.Body <> '' then Text := Text + ': ' + EscapeControls(Str.Limit(ValidUtf8(Copy(Response.Body, 1, 500)), 120));
  E := EHttpRequest.Create(Text);
  E.Status := Response.Status;
  E.Body := Response.Body;
  E.Response := Response;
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

function ToFloat(const Text: string): Double;
var
  Code: Integer;
begin
  Val(Text, Result, Code);
  if Code <> 0 then raise EHttpClient.Create('Invalid number in the options');
end;

{ only builds the form when it is going to be used }
function BuildForm(BodyFormat: TBodyFormat; const Pairs: array of const): string; overload;
begin
  if BodyFormat in [bfForm, bfMultipart] then Result := BuildQuery(Pairs) else Result := '';
end;

function BuildForm(BodyFormat: TBodyFormat; Data: TJson): string; overload;
begin
  if BodyFormat in [bfForm, bfMultipart] then Result := BuildQuery(Data) else Result := '';
end;

constructor TPendingRequest.Create;
begin
  FRaw := NewRawRequest('', '');
  { a huge third-party response must not exhaust the API memory. Change it with WithOptions(['max_body', Bytes]); 0 = no limit }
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
  Index: Integer;
begin
  if Odd(Length(Pairs)) then raise EHttpClient.Create('Provide pairs: name, value');
  Index := 0;
  while Index < High(Pairs) do
  begin
    WithHeader(Pairs[Index], Pairs[Index + 1]);
    Inc(Index, 2);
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
  Query: string;
begin
  Query := BuildQuery(Pairs);
  if (FQuery <> '') and (Query <> '') then FQuery := FQuery + '&';
  FQuery := FQuery + Query;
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
  Index: Integer;
  FileName: string;
  Off: Boolean;
begin
  if Odd(Length(Pairs)) then raise EHttpClient.Create('Provide pairs: option, value');
  Index := 0;
  while Index < High(Pairs) do
  begin
    FileName := VarRecToText(Pairs[Index + 1]);
    Off := (Pairs[Index + 1].VType = vtBoolean) and not Pairs[Index + 1].VBoolean;
    case VarRecToText(Pairs[Index]) of
      'verify':
        begin
          FRaw.Insecure := Off;
          if Pairs[Index + 1].VType <> vtBoolean then FRaw.CaFile := FileName;
        end;
      'proxy': if Off or (FileName = '') then FRaw.Proxy := 'none' else FRaw.Proxy := FileName;
      'allow_redirects': if Off then FRaw.MaxRedirects := 0;
      'timeout': FRaw.TimeoutMs := Round(ToFloat(FileName) * 1000);
      'connect_timeout': FRaw.ConnectTimeoutMs := Round(ToFloat(FileName) * 1000);
      'cert': FRaw.CertFile := FileName;
      'ssl_key': FRaw.KeyFile := FileName;
      'max_body': FRaw.MaxBody := StrToInt64(FileName);
    else
      raise EHttpClient.Create('Unknown option: ' + VarRecToText(Pairs[Index]));
    end;
    Inc(Index, 2);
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
  Index: Integer;
begin
  Result := Url;
  Index := 0;
  while Index < High(FUrlParams) do
  begin
    Result := StringReplace(Result, '{+' + FUrlParams[Index] + '}', FUrlParams[Index + 1], [rfReplaceAll]);
    Result := StringReplace(Result, '{' + FUrlParams[Index] + '}', UrlEncode(FUrlParams[Index + 1]), [rfReplaceAll]);
    Inc(Index, 2);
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
function PartName(const Text: string): string;
begin
  Result := StringReplace(Text, '"', '%22', [rfReplaceAll]);
  Result := StringReplace(Result, #13, '%0D', [rfReplaceAll]);
  Result := StringReplace(Result, #10, '%0A', [rfReplaceAll]);
end;

procedure TPendingRequest.Prepare(const Method, Url, Json, Form: string; HasData: Boolean; out RawRequest: TRawRequest);
var
  Boundary, Base, Part: string;
  I: Integer;
  BodyFormat: TBodyFormat;
begin
  RawRequest := FRaw;
  RawRequest.Method := Method;
  RawRequest.Url := Expand(Url);
  BodyFormat := FFormat;
  if (BodyFormat <> bfRaw) and not HasData and (FParts = nil) then Exit;
  case BodyFormat of
    bfRaw:
      begin
        RawRequest.Body := FRawBody;
        if FindHeader(RawRequest.Headers, 'Content-Type') = '' then PutHeader(RawRequest.Headers, 'Content-Type', FRawType);
      end;
    bfJson:
      begin
        RawRequest.Body := Json;
        if FindHeader(RawRequest.Headers, 'Content-Type') = '' then PutHeader(RawRequest.Headers, 'Content-Type', 'application/json');
      end;
    bfForm:
      begin
        RawRequest.Body := Form;
        PutHeader(RawRequest.Headers, 'Content-Type', 'application/x-www-form-urlencoded');
      end;
    bfMultipart:
      begin
        Boundary := 'fw' + Str.Random(30);
        Base := '';
        if Form <> '' then
          for Part in Form.Split(['&']) do
            Base := Base + '--' + Boundary + #13#10'Content-Disposition: form-data; name="' + PartName(UrlDecode(Str.Before(Part, '='))) +
              '"'#13#10#13#10 + UrlDecode(Copy(Part, Pos('=', Part) + 1, MaxInt)) + #13#10;
        for I := 0 to High(FParts) do
        begin
          Base := Base + '--' + Boundary + #13#10'Content-Disposition: form-data; name="' + PartName(FParts[I].Name) + '"';
          if FParts[I].FileName <> '' then Base := Base + '; filename="' + PartName(FParts[I].FileName) + '"';
          Part := FParts[I].Mime;
          if (Part = '') and (FParts[I].FileName <> '') then Part := 'application/octet-stream';
          if Part <> '' then Base := Base + #13#10'Content-Type: ' + PartName(Part);
          Base := Base + #13#10#13#10 + FParts[I].Content + #13#10;
        end;
        RawRequest.Body := Base + '--' + Boundary + '--'#13#10;
        PutHeader(RawRequest.Headers, 'Content-Type', 'multipart/form-data; boundary=' + Boundary);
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
  RawRequest: TRawRequest;
  Answer: TRawResponse;
  I, Count: Integer;
  E: Exception;
  Again: Boolean;
begin
  if FPool <> nil then
  begin
    if Assigned(FWhen) or Assigned(FWhenMethod) then
      raise EHttpClient.Create('In a Pool, Retry does not accept a condition');
    Prepare(Method, Url, Json, Form, HasData, RawRequest);
    Count := FPool.FCount;
    if Count = Length(FPool.FJobs) then SetLength(FPool.FJobs, Count * 2 + 8);
    FPool.FJobs[Count].Name := FPoolName;
    FPool.FJobs[Count].Raw := RawRequest;
    FPool.FJobs[Count].Tries := FTries;
    SetLength(FPool.FJobs[Count].Delays, Length(FDelays));
    for I := 0 to High(FDelays) do FPool.FJobs[Count].Delays[I] := FDelays[I];
    Inc(FPool.FCount);
    Exit(nil);
  end;
  I := 1;
  repeat
    { built on every attempt: the Retry condition may have changed the token }
    Prepare(Method, Url, Json, Form, HasData, RawRequest);
    SendRaw(RawRequest, Answer);
    Result := TClientResponse.Create(Answer);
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
  Text: string;
begin
  Text := BuildQuery(Query);
  if Text = '' then Exit(Self.Get(Url));
  if Pos('?', Url) > 0 then Result := Self.Get(Url + '&' + Text) else Result := Self.Get(Url + '?' + Text);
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
  Character: Char;
begin
  if Method = '' then raise EHttpClient.Create('Empty HTTP method');
  for Character in Method do
    if not (Character in ['A'..'Z', '-']) then raise EHttpClient.Create('Invalid HTTP method');
  Result := Run(Method, Url, '', '', False);
end;

function TPendingRequest.Pool: TRequestPool;
begin
  Result := TRequestPool.Create;
end;

{ ---- tests ---- }

procedure AddStub(const Stub: TStub);
begin
  EnterCriticalSection(FakeLock);
  SetLength(Stubs, Length(Stubs) + 1);
  Stubs[High(Stubs)] := Stub;
  Faking := True;
  LeaveCriticalSection(FakeLock);
end;

procedure TPendingRequest.Fake;
begin
  Self.Fake('*', '', 200);
end;

procedure TPendingRequest.Fake(const Pattern: string; const Response: TFakeResponse);
var
  Stub: TStub;
begin
  Stub := Default(TStub);
  Stub.Pattern := Pattern;
  Stub.Response := Response;
  AddStub(Stub);
end;

procedure TPendingRequest.Fake(const Pattern, Body: string; Status: Integer);
begin
  Self.Fake(Pattern, FakeOf(Body, Status, ''));
end;

procedure TPendingRequest.Fake(Callback: TFakeCallback);
var
  Stub: TStub;
begin
  Stub := Default(TStub);
  Stub.Pattern := '*';
  Stub.Callback := Callback;
  AddStub(Stub);
end;

procedure TPendingRequest.Fake(Callback: TFakeCallbackMethod);
var
  Stub: TStub;
begin
  Stub := Default(TStub);
  Stub.Pattern := '*';
  Stub.Method := Callback;
  AddStub(Stub);
end;

function TPendingRequest.FakeSequence(const Pattern: string): TFakeSequence;
var
  Stub: TStub;
begin
  Stub := Default(TStub);
  Stub.Pattern := Pattern;
  Stub.Sequence := TFakeSequence.Create;
  AddStub(Stub);
  Result := Stub.Sequence;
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
  RawRequest: TRawRequest;
begin
  EnterCriticalSection(FakeLock);
  try
    if (Index < 0) or (Index > High(Sent)) then raise ERangeError.Create('No such recorded request');
    RawRequest := Sent[Index];
  finally
    LeaveCriticalSection(FakeLock);
  end;
  Result := RequestObject(RawRequest);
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
  Index, Ticks: Integer;
  Good: Boolean;
begin
  repeat
    Index := InterlockedIncrement(FNext) - 1;
    if Index >= FCount then Exit;
    for Ticks := 1 to FJobs[Index].Tries do
    begin
      try
        Good := SendRaw(FJobs[Index].Raw, FJobs[Index].Answer) and (FJobs[Index].Answer.Status < 400);
      except
        on E: Exception do
        begin
          FJobs[Index].Answer := Default(TRawResponse);
          FJobs[Index].Answer.Error := E.Message;
          Good := True; { usage error: repeating does not help }
        end;
      end;
      if Good or (Ticks = FJobs[Index].Tries) then Break;
      Sleep(DelayOf(FJobs[Index].Delays, Ticks));
    end;
  until False;
end;

function TRequestPool.Send(Concurrency: Integer): TRequestPool;
var
  PoolWorkers: array of TPoolWorker;
  I: Integer;
begin
  if FSent then raise EHttpClient.Create('The Pool was already sent');
  FSent := True;
  if Concurrency < 1 then Concurrency := 1;
  if Concurrency > FCount then Concurrency := FCount;
  PoolWorkers := nil;
  SetLength(PoolWorkers, Concurrency - Ord(Concurrency > 0));
  for I := 0 to High(PoolWorkers) do
  begin
    PoolWorkers[I] := TPoolWorker.Create(True);
    PoolWorkers[I].Pool := Self;
    PoolWorkers[I].Start;
  end;
  Work; { this thread works too }
  for I := 0 to High(PoolWorkers) do
  begin
    PoolWorkers[I].WaitFor;
    PoolWorkers[I].Free;
  end;
  for I := 0 to FCount - 1 do FJobs[I].Response := TClientResponse.Create(FJobs[I].Answer);
  Result := Self;
end;

function TRequestPool.GetItem(Index: Integer): TClientResponse;
begin
  if (Index < 0) or (Index >= FCount) or not FSent then raise ERangeError.Create('No such response in the Pool');
  Result := FJobs[Index].Response;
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
