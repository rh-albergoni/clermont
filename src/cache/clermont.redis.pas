{ Redis client (RESP2) with connection pool, pipeline, Lua scripts and TLS.
  A command that was sent is never retried automatically: one INCR must not count twice. Only connecting is retried. }
unit Clermont.Redis;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils, mormot.net.sock, Clermont.Scope, Clermont.Contracts;

type
  ERedis = class(Exception);      { the server rejected the command }
  ERedisLost = class(ERedis);     { no connection, or it dropped }
  ERedisBusy = class(ERedis);     { pool full for longer than the wait time }

  TRedisConfig = record
    { name, IP or unix socket path (/run/redis/redis.sock) }
    Host, Username, Password, Prefix: string;
    Port: Word;
    Database: Integer;
    { '' = no TLS; 'require' = verifies the certificate; 'insecure' = does not verify it }
    Tls, CaFile: string;
    ConnectTimeoutMs, TimeoutMs: Integer;
    MaxConns, PoolTimeoutMs: Integer;
    { connection retries, with increasing backoff }
    MaxRetries, BackoffMs: Integer;
  end;

  TRedisKind = (rkNull, rkInt, rkString, rkError, rkArray);
  TRedisReply = record
    Kind: TRedisKind;
    Int: Int64;
    Text: string;
    Items: array of TRedisReply;
    function IsNull: Boolean;
    function AsString: string;
    function AsInt: Int64;
    function AsBool: Boolean;
    function AsStrings: TStringArray;
  end;
  TRedisReplies = array of TRedisReply;

  TRedisConn = class
  private
    FSock: TCrtSocket;
    FIn: array[0..16383] of Char;
    FPos, FLen: Integer;
    FOut: string;
    FOutLen: Integer;
    FTls: Boolean;
    procedure Put(const S: string);
    procedure Fill;
    function ReadLine: string;
    function ReadReply(Depth: Integer): TRedisReply;
    function StillOpen: Boolean;
  public
    Broken: Boolean;
    constructor Create(const C: TRedisConfig);
    destructor Destroy; override;
    procedure Add(const Args: array of string);
    procedure Send;
    function Call(const Args: array of string): TRedisReply;
  end;

  TRedisPipeline = class;

  PRedisWaiter = ^TRedisWaiter;
  TRedisWaiter = record
    Event: PRTLEvent;
    Conn: TRedisConn;
    Granted: Boolean;
    Next: PRedisWaiter;
  end;

  TRedis = class
  private
    FConfig: TRedisConfig;
    FLock: TRTLCriticalSection;
    FIdle: array of TRedisConn;
    FIdleCount, FOpen: Integer;
    FFirst, FLast: PRedisWaiter;
    FConfigured: Boolean;
    function Acquire: TRedisConn;
    procedure Release(C: TRedisConn);
    procedure Leave(C: TRedisConn);
    function Connect: TRedisConn;
    function K(const Key: string): string;
    function WithKeys(const Cmd: string; const Names: array of string): TStringArray;
    function KeyValues(const Cmd, Key: string; const Values: array of string): TRedisReply;
    function Blocking(const Cmd: string; const Names: array of string; Seconds: Integer; out Key, Value: string): Boolean;
  public
    constructor Create;
    destructor Destroy; override;
    { call at boot }
    procedure Configure(const C: TRedisConfig);
    { REDIS_URL or REDIS_HOST, REDIS_PORT, REDIS_USERNAME, REDIS_PASSWORD, REDIS_DB, REDIS_PREFIX, REDIS_TLS, REDIS_POOL }
    procedure ConfigureFromEnv;
    procedure Disconnect;
    { another connection configured with AddConnection }
    function Connection(const Name: string): TRedis;
    { already configured; the registry takes ownership }
    procedure AddConnection(const Name: string; const C: TRedisConfig);

    { any command, exactly as written (no prefix): Redis.Command(['LRANGE', 'list', '0', '-1']) }
    function Command(const Args: array of string): TRedisReply;
    { collects commands and sends them all at once. Needs a scope }
    function Pipeline: TRedisPipeline;
    { same, between MULTI and EXEC }
    function Transaction: TRedisPipeline;
    { EVALSHA with fallback to EVAL. Use KEYS and ARGV; the keys get the prefix }
    function Eval(const Script: string; const Names, Args: array of string): TRedisReply;

    function Ping: Boolean;
    function Get(const Key: string): string;
    function TryGet(const Key: string; out Value: string): Boolean;
    { `set` is reserved }
    procedure Put(const Key, Value: string; Seconds: Int64 = 0);
    function SetNx(const Key, Value: string; Seconds: Int64 = 0): Boolean;
    function GetDel(const Key: string; out Value: string): Boolean;
    function MGet(const Names: array of string): TRedisReply;
    function Del(const Key: string): Int64; overload;
    function Del(const Names: array of string): Int64; overload;
    function Exists(const Key: string): Boolean;
    function Expire(const Key: string; Seconds: Int64): Boolean;
    function Persist(const Key: string): Boolean;
    { -1 = no expiry, -2 = does not exist }
    function Ttl(const Key: string): Int64;
    function Incr(const Key: string; By: Int64 = 1): Int64;
    function Decr(const Key: string; By: Int64 = 1): Int64;
    { keys matching the pattern, using SCAN and without the prefix }
    function Keys(const Pattern: string): TStringArray;
    procedure FlushDb;

    function HGet(const Key, Field: string): string;
    function HSet(const Key, Field, Value: string): Int64;
    { [field, value, field, value...] }
    function HGetAll(const Key: string): TStringArray;
    function HDel(const Key: string; const Fields: array of string): Int64;
    function HExists(const Key, Field: string): Boolean;
    function HIncrBy(const Key, Field: string; By: Int64): Int64;

    function LPush(const Key: string; const Values: array of string): Int64;
    function RPush(const Key: string; const Values: array of string): Int64;
    function LPop(const Key: string; out Value: string): Boolean;
    function RPop(const Key: string; out Value: string): Boolean;
    { waits up to Seconds for an item }
    function BLPop(const Names: array of string; Seconds: Integer; out Key, Value: string): Boolean;
    function BRPop(const Names: array of string; Seconds: Integer; out Key, Value: string): Boolean;
    function LRange(const Key: string; Start, Stop: Int64): TStringArray;
    function LLen(const Key: string): Int64;
    function LRem(const Key: string; Count: Int64; const Value: string): Int64;

    function SAdd(const Key: string; const Members: array of string): Int64;
    function SRem(const Key: string; const Members: array of string): Int64;
    function SMembers(const Key: string): TStringArray;
    function SIsMember(const Key, Member: string): Boolean;
    function SCard(const Key: string): Int64;

    function ZAdd(const Key: string; Score: Double; const Member: string): Int64;
    function ZRem(const Key: string; const Members: array of string): Int64;
    function ZRange(const Key: string; Start, Stop: Int64): TStringArray;
    { Min and Max as in Redis: '-inf', '(10', '20' }
    function ZRangeByScore(const Key, Min, Max: string; Limit: Integer = 0): TStringArray;
    function ZRemRangeByScore(const Key, Min, Max: string): Int64;
    function ZCard(const Key: string): Int64;
    function ZScore(const Key, Member: string; out Score: Double): Boolean;

    function Publish(const Channel, Message: string): Int64;

    property Config: TRedisConfig read FConfig;
    property OpenConnections: Integer read FOpen;
  end;

  TRedisPipeline = class(TManaged)
  private
    FRedis: TRedis;
    FMulti: Boolean;
    FCommands: array of TStringArray;
    FCount: Integer;
  public
    { no prefix, like TRedis.Command. Key() applies the prefix }
    function Command(const Args: array of string): TRedisPipeline;
    function Key(const Name: string): string;
    function Put(const Name, Value: string; Seconds: Int64 = 0): TRedisPipeline;
    function Get(const Name: string): TRedisPipeline;
    function Del(const Name: string): TRedisPipeline;
    function Incr(const Name: string; By: Int64 = 1): TRedisPipeline;
    function Expire(const Name: string; Seconds: Int64): TRedisPipeline;
    { one reply per command; ERedis if any failed }
    function Execute: TRedisReplies;
    property Count: Integer read FCount;
  end;

function Redis: TRedis;
function DefaultRedisConfig: TRedisConfig;
{ redis://user:password@host:6379/0 and rediss:// (TLS) }
procedure ParseRedisUrl(const Url: string; var C: TRedisConfig);

implementation

uses
  mormot.core.base, mormot.crypt.core, mormot.lib.openssl11, Clermont.Support;

type
  TNamed = record
    Name: string;
    Redis: TRedis;
  end;

var
  Instance: TRedis;
  Others: array of TNamed;

function Redis: TRedis;
begin
  Result := Instance;
end;

function DefaultRedisConfig: TRedisConfig;
begin
  Result := Default(TRedisConfig);
  Result.Host := '127.0.0.1';
  Result.Port := 6379;
  Result.ConnectTimeoutMs := 5000;
  Result.TimeoutMs := 10000;
  Result.MaxConns := 16;
  Result.PoolTimeoutMs := 5000;
  Result.MaxRetries := 3;
  Result.BackoffMs := 100;
end;

function UrlDecode(const S: string): string;
var
  I, V: Integer;
begin
  Result := '';
  I := 1;
  while I <= Length(S) do
  begin
    if (S[I] = '%') and TryStrToInt('$' + Copy(S, I + 1, 2), V) then
    begin
      Result := Result + Chr(V);
      Inc(I, 2);
    end
    else
      Result := Result + S[I];
    Inc(I);
  end;
end;

procedure ParseRedisUrl(const Url: string; var C: TRedisConfig);
var
  S, Auth: string;
  P: Integer;
begin
  S := Url;
  P := Pos('://', S);
  if P = 0 then raise ERedis.Create('Invalid REDIS_URL');
  case LowerCase(Copy(S, 1, P - 1)) of
    'rediss', 'tls': if C.Tls = '' then C.Tls := 'require';
    'redis', 'tcp': ;
  else
    raise ERedis.Create('Invalid REDIS_URL');
  end;
  S := Copy(S, P + 3, MaxInt);
  P := Pos('?', S);
  if P > 0 then
  begin
    if Copy(S, P + 1, 9) = 'database=' then C.Database := StrToInt(Copy(S, P + 10, MaxInt));
    S := Copy(S, 1, P - 1);
  end;
  P := Pos('/', S);
  if P > 0 then
  begin
    if P < Length(S) then C.Database := StrToInt(Copy(S, P + 1, MaxInt));
    S := Copy(S, 1, P - 1);
  end;
  P := LastDelimiter('@', S);
  if P > 0 then
  begin
    Auth := Copy(S, 1, P - 1);
    S := Copy(S, P + 1, MaxInt);
    P := Pos(':', Auth);
    if P > 0 then
    begin
      C.Username := UrlDecode(Copy(Auth, 1, P - 1));
      C.Password := UrlDecode(Copy(Auth, P + 1, MaxInt));
    end
    else
      C.Password := UrlDecode(Auth);
  end;
  P := LastDelimiter(':', S);
  if (P > 0) and (S[Length(S)] <> ']') then
  begin
    C.Port := StrToInt(Copy(S, P + 1, MaxInt));
    S := Copy(S, 1, P - 1);
  end;
  if S <> '' then C.Host := S;
end;

{ TRedisReply }

function TRedisReply.IsNull: Boolean;
begin
  Result := Kind = rkNull;
end;

function TRedisReply.AsString: string;
begin
  if Kind = rkInt then Result := IntToStr(Int) else Result := Text;
end;

function TRedisReply.AsInt: Int64;
begin
  if Kind = rkInt then Result := Int
  else if not TryStrToInt64(Text, Result) then Result := 0;
end;

function TRedisReply.AsBool: Boolean;
begin
  Result := ((Kind = rkInt) and (Int <> 0)) or ((Kind = rkString) and (Text <> '') and (Text <> '0'));
end;

function TRedisReply.AsStrings: TStringArray;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(Items));
  for I := 0 to High(Items) do Result[I] := Items[I].AsString;
end;

{ TRedisConn }

constructor TRedisConn.Create(const C: TRedisConfig);
var
  R: TRedisReply;

  procedure Check(const What: string);
  begin
    if R.Kind = rkError then raise ERedis.Create('Redis refused ' + What + ': ' + R.Text);
  end;

begin
  Broken := True;
  try
    if (C.Host <> '') and (C.Host[1] = '/') then
      FSock := TCrtSocket.Open(C.Host, '', nlUnix, C.ConnectTimeoutMs)
    else
      FSock := TCrtSocket.Open(C.Host, IntToStr(C.Port), nlTcp, C.ConnectTimeoutMs);
    FSock.SendTimeout := C.TimeoutMs;
    FSock.ReceiveTimeout := C.TimeoutMs;
    if C.Tls <> '' then
    begin
      if (C.Tls <> 'require') and (C.Tls <> 'insecure') then
        raise ERedis.Create('Invalid TLS option for Redis: ' + C.Tls);
      FSock.TLS.IgnoreCertificateErrors := C.Tls = 'insecure';
      FSock.TLS.CACertificatesFile := C.CaFile;
      FSock.DoTlsAfter(cstaConnect);
      FTls := True;
    end;
  except
    on E: ERedis do raise;
    on E: Exception do raise ERedisLost.Create('Failed to connect to Redis at ' + C.Host + ': ' + E.Message);
  end;
  Broken := False;
  if C.Password <> '' then
  begin
    if C.Username <> '' then R := Call(['AUTH', C.Username, C.Password])
    else R := Call(['AUTH', C.Password]);
    Check('the authentication');
  end;
  if C.Database <> 0 then
  begin
    R := Call(['SELECT', IntToStr(C.Database)]);
    Check('database ' + IntToStr(C.Database));
  end;
end;

destructor TRedisConn.Destroy;
begin
  FSock.Free;
  inherited Destroy;
end;

function TRedisConn.StillOpen: Boolean;
begin
  { leftover byte in the buffer = a reply nobody read }
  Result := FSock.SockIsDefined and (FPos >= FLen) and SocketAlive(FSock.RawSocket, FTls);
end;

procedure TRedisConn.Put(const S: string);
begin
  if FOutLen + Length(S) > Length(FOut) then SetLength(FOut, (FOutLen + Length(S)) * 2 + 256);
  if S <> '' then Move(S[1], FOut[FOutLen + 1], Length(S));
  Inc(FOutLen, Length(S));
end;

procedure TRedisConn.Add(const Args: array of string);
var
  I: Integer;
begin
  Put('*' + IntToStr(Length(Args)) + #13#10);
  for I := 0 to High(Args) do
  begin
    Put('$' + IntToStr(Length(Args[I])) + #13#10);
    Put(Args[I]);
    Put(#13#10);
  end;
end;

procedure TRedisConn.Send;
var
  N: Integer;
begin
  N := FOutLen;
  FOutLen := 0;
  if not FSock.TrySndLow(Pointer(FOut), N) then
  begin
    Broken := True;
    raise ERedisLost.Create('The Redis connection dropped while sending');
  end;
  { does not hold on to the memory (or secrets) of a large command }
  if Length(FOut) > 65536 then FOut := '';
end;

procedure TRedisConn.Fill;
begin
  FPos := 0;
  FLen := SizeOf(FIn);
  if not FSock.TrySockRecv(@FIn, FLen, True) or (FLen <= 0) then
  begin
    FLen := 0;
    Broken := True;
    raise ERedisLost.Create('The Redis connection dropped or took too long to respond');
  end;
end;

function TRedisConn.ReadLine: string;
var
  I: Integer;
  Part: string;
begin
  Result := '';
  repeat
    if FPos >= FLen then Fill;
    I := FPos;
    while (I < FLen) and (FIn[I] <> #10) do Inc(I);
    SetString(Part, PChar(@FIn[FPos]), I - FPos);
    Result := Result + Part;
    FPos := I + 1;
    if Length(Result) > 1024 * 1024 then
    begin
      Broken := True;
      raise ERedisLost.Create('Invalid reply from Redis');
    end;
  until I < FLen;
  if (Result <> '') and (Result[Length(Result)] = #13) then SetLength(Result, Length(Result) - 1);
end;

function TRedisConn.ReadReply(Depth: Integer): TRedisReply;
var
  L: string;
  N, Got, I: Int64;
  C: Char;

  procedure Bad;
  begin
    Broken := True;
    raise ERedisLost.Create('Invalid reply from Redis');
  end;

begin
  Result := Default(TRedisReply);
  L := ReadLine;
  if (L = '') or (Depth > 32) then Bad;
  C := L[1];
  Delete(L, 1, 1);
  N := 0;
  if (C in [':', '$', '*']) and not TryStrToInt64(L, N) then Bad;
  case C of
    '+':
      begin
        Result.Kind := rkString;
        Result.Text := L;
      end;
    '-':
      begin
        Result.Kind := rkError;
        Result.Text := L;
      end;
    ':':
      begin
        Result.Kind := rkInt;
        Result.Int := N;
      end;
    '$':
      begin
        if N < 0 then Exit;
        if N > 1024 * 1024 * 1024 then Bad;
        Result.Kind := rkString;
        SetLength(Result.Text, N);
        Got := 0;
        while Got < N do
        begin
          if FPos >= FLen then Fill;
          I := FLen - FPos;
          if I > N - Got then I := N - Got;
          Move(FIn[FPos], Result.Text[Got + 1], I);
          Inc(Got, I);
          Inc(FPos, I);
        end;
        if ReadLine <> '' then Bad;
      end;
    '*':
      begin
        if N < 0 then Exit;
        Result.Kind := rkArray;
        { grows as data arrives: a bogus size does not allocate everything at once }
        I := 0;
        while I < N do
        begin
          if I = Length(Result.Items) then
          begin
            Got := I * 2 + 16;
            if Got > N then Got := N;
            SetLength(Result.Items, Got);
          end;
          Result.Items[I] := ReadReply(Depth + 1);
          Inc(I);
        end;
      end;
  else
    Bad;
  end;
end;

function TRedisConn.Call(const Args: array of string): TRedisReply;
begin
  { any exit halfway through leaves the connection out of sync }
  Broken := True;
  Add(Args);
  Send;
  Result := ReadReply(0);
  Broken := False;
end;

{ TRedis }

constructor TRedis.Create;
begin
  InitCriticalSection(FLock);
end;

destructor TRedis.Destroy;
begin
  Disconnect;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TRedis.Configure(const C: TRedisConfig);
begin
  if FOpen > FIdleCount then raise ERedis.Create('Configure Redis before using it');
  Disconnect;
  FConfig := C;
  if FConfig.MaxConns < 1 then FConfig.MaxConns := 1;
  SetLength(FIdle, FConfig.MaxConns);
  FConfigured := True;
end;

procedure TRedis.ConfigureFromEnv;
var
  C: TRedisConfig;
begin
  C := DefaultRedisConfig;
  C.Host := EnvStr('REDIS_HOST', C.Host);
  C.Port := EnvInt('REDIS_PORT', C.Port);
  C.Username := EnvStr('REDIS_USERNAME');
  C.Password := EnvStr('REDIS_PASSWORD');
  C.Database := EnvInt('REDIS_DB', 0);
  C.Tls := EnvStr('REDIS_TLS');
  if EnvStr('REDIS_SCHEME') = 'tls' then C.Tls := 'require';
  C.CaFile := EnvStr('REDIS_CA_FILE');
  C.MaxConns := EnvInt('REDIS_POOL', C.MaxConns);
  C.MaxRetries := EnvInt('REDIS_MAX_RETRIES', C.MaxRetries);
  C.BackoffMs := EnvInt('REDIS_BACKOFF_BASE', C.BackoffMs);
  C.Prefix := EnvStr('REDIS_PREFIX', Str.Slug(EnvStr('APP_NAME', 'clermont')) + '-database-');
  if EnvStr('REDIS_URL') <> '' then ParseRedisUrl(EnvStr('REDIS_URL'), C);
  Configure(C);
  { the cache lives in another database }
  C.Database := EnvInt('REDIS_CACHE_DB', 1);
  AddConnection('cache', C);
end;

procedure TRedis.AddConnection(const Name: string; const C: TRedisConfig);
var
  I: Integer;
begin
  for I := 0 to High(Others) do
    if Others[I].Name = Name then
    begin
      Others[I].Redis.Configure(C);
      Exit;
    end;
  SetLength(Others, Length(Others) + 1);
  Others[High(Others)].Name := Name;
  Others[High(Others)].Redis := TRedis.Create;
  Others[High(Others)].Redis.Configure(C);
end;

function TRedis.Connection(const Name: string): TRedis;
var
  I: Integer;
begin
  if (Name = '') or (Name = 'default') then Exit(Instance);
  for I := 0 to High(Others) do
    if Others[I].Name = Name then Exit(Others[I].Redis);
  raise ERedis.Create('Redis connection not configured: ' + Name);
end;

procedure TRedis.Disconnect;
var
  C: TRedisConn;
begin
  repeat
    C := nil;
    EnterCriticalSection(FLock);
    if FIdleCount > 0 then
    begin
      Dec(FIdleCount);
      C := FIdle[FIdleCount];
      Dec(FOpen);
    end;
    LeaveCriticalSection(FLock);
    C.Free;
  until C = nil;
end;

function TRedis.Connect: TRedisConn;
var
  I, Wait: Integer;
begin
  I := 0;
  Wait := FConfig.BackoffMs;
  repeat
    Result := nil;
    try
      Exit(TRedisConn.Create(FConfig));
    except
      on E: ERedisLost do
        if I >= FConfig.MaxRetries then raise;
    end;
    Sleep(Wait div 2 + Random(Wait div 2 + 1));
    if Wait < 1000 then Wait := Wait * 2;
    Inc(I);
  until False;
end;

{ a slot opened up: it goes to whoever has waited longest }
procedure TRedis.Leave(C: TRedisConn);
var
  W: PRedisWaiter;
begin
  EnterCriticalSection(FLock);
  W := FFirst;
  if W <> nil then
  begin
    FFirst := W^.Next;
    if FFirst = nil then FLast := nil;
    W^.Conn := C;
    W^.Granted := True;
    RTLEventSetEvent(W^.Event);
  end
  else if C <> nil then
  begin
    FIdle[FIdleCount] := C;
    Inc(FIdleCount);
  end
  else
    Dec(FOpen);
  LeaveCriticalSection(FLock);
end;

procedure TRedis.Release(C: TRedisConn);
begin
  if C.Broken then FreeAndNil(C);
  Leave(C);
end;

function TRedis.Acquire: TRedisConn;
var
  W: TRedisWaiter;
  P, Before: PRedisWaiter;
begin
  if not FConfigured then raise ERedis.Create('Redis is not configured: call Redis.ConfigureFromEnv');
  Result := nil;
  EnterCriticalSection(FLock);
  if FIdleCount > 0 then
  begin
    Dec(FIdleCount);
    Result := FIdle[FIdleCount];
    LeaveCriticalSection(FLock);
  end
  else if FOpen < FConfig.MaxConns then
  begin
    Inc(FOpen);
    LeaveCriticalSection(FLock);
  end
  else
  begin
    W := Default(TRedisWaiter);
    W.Event := RTLEventCreate;
    if FLast = nil then FFirst := @W else FLast^.Next := @W;
    FLast := @W;
    LeaveCriticalSection(FLock);
    RTLEventWaitFor(W.Event, FConfig.PoolTimeoutMs);
    EnterCriticalSection(FLock);
    if not W.Granted then
    begin
      Before := nil;
      P := FFirst;
      while P <> @W do
      begin
        Before := P;
        P := P^.Next;
      end;
      if Before = nil then FFirst := W.Next else Before^.Next := W.Next;
      if FLast = @W then FLast := Before;
    end;
    LeaveCriticalSection(FLock);
    RTLEventDestroy(W.Event);
    if not W.Granted then raise ERedisBusy.Create('All Redis connections are busy');
    Result := W.Conn;
  end;
  if (Result <> nil) and not Result.StillOpen then FreeAndNil(Result);
  if Result = nil then
    try
      Result := Connect;
    except
      Leave(nil);
      raise;
    end;
end;

{ These change the state of the connection, which goes back to the pool: the next request would write to another database, or
  inside a MULTI that never ends }
procedure CheckCommand(const Args: array of string);
begin
  if Length(Args) = 0 then raise ERedis.Create('Empty command');
  if Length(Args[0]) < 4 then Exit; { GET, SET, DEL... }
  case UpperCase(Args[0]) of
    'MULTI', 'EXEC', 'DISCARD', 'WATCH', 'UNWATCH', 'SELECT', 'SUBSCRIBE', 'PSUBSCRIBE', 'SSUBSCRIBE', 'MONITOR', 'AUTH',
    'HELLO', 'RESET', 'QUIT':
      raise ERedis.Create(Args[0] + ' changes the shared connection: use Transaction, or another connection (AddConnection)');
  end;
end;

function TRedis.Command(const Args: array of string): TRedisReply;
var
  C: TRedisConn;
begin
  CheckCommand(Args);
  C := Acquire;
  try
    Result := C.Call(Args);
  finally
    Release(C);
  end;
  { only the command name: the values may be secret }
  if Result.Kind = rkError then raise ERedis.Create(Args[0] + ': ' + Result.Text);
end;

function TRedis.K(const Key: string): string;
begin
  Result := FConfig.Prefix + Key;
end;

function TRedis.WithKeys(const Cmd: string; const Names: array of string): TStringArray;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(Names) + 1);
  Result[0] := Cmd;
  for I := 0 to High(Names) do Result[I + 1] := K(Names[I]);
end;

function TRedis.KeyValues(const Cmd, Key: string; const Values: array of string): TRedisReply;
var
  A: TStringArray;
  I: Integer;
begin
  A := nil;
  SetLength(A, Length(Values) + 2);
  A[0] := Cmd;
  A[1] := K(Key);
  for I := 0 to High(Values) do A[I + 2] := Values[I];
  Result := Command(A);
end;

function TRedis.Pipeline: TRedisPipeline;
begin
  Scope;
  Result := TRedisPipeline.Create;
  Result.FRedis := Self;
end;

function TRedis.Transaction: TRedisPipeline;
begin
  Result := Pipeline;
  Result.FMulti := True;
end;

function TRedis.Eval(const Script: string; const Names, Args: array of string): TRedisReply;
var
  A: TStringArray;
  C: TRedisConn;
  I: Integer;
begin
  A := nil;
  SetLength(A, 3 + Length(Names) + Length(Args));
  A[0] := 'EVALSHA';
  A[1] := Sha1(Script);
  A[2] := IntToStr(Length(Names));
  for I := 0 to High(Names) do A[3 + I] := K(Names[I]);
  for I := 0 to High(Args) do A[3 + Length(Names) + I] := Args[I];
  C := Acquire;
  try
    Result := C.Call(A);
    { the script did not even start: safe to send again }
    if (Result.Kind = rkError) and (Copy(Result.Text, 1, 8) = 'NOSCRIPT') then
    begin
      A[0] := 'EVAL';
      A[1] := Script;
      Result := C.Call(A);
    end;
  finally
    Release(C);
  end;
  if Result.Kind = rkError then raise ERedis.Create('EVAL: ' + Result.Text);
end;

function TRedis.Ping: Boolean;
begin
  Result := Command(['PING']).Text = 'PONG';
end;

function TRedis.TryGet(const Key: string; out Value: string): Boolean;
var
  R: TRedisReply;
begin
  R := Command(['GET', K(Key)]);
  Result := not R.IsNull;
  Value := R.Text;
end;

function TRedis.Get(const Key: string): string;
begin
  TryGet(Key, Result);
end;

procedure TRedis.Put(const Key, Value: string; Seconds: Int64);
begin
  if Seconds > 0 then Command(['SET', K(Key), Value, 'EX', IntToStr(Seconds)])
  else Command(['SET', K(Key), Value]);
end;

function TRedis.SetNx(const Key, Value: string; Seconds: Int64): Boolean;
begin
  if Seconds > 0 then Result := not Command(['SET', K(Key), Value, 'EX', IntToStr(Seconds), 'NX']).IsNull
  else Result := not Command(['SET', K(Key), Value, 'NX']).IsNull;
end;

function TRedis.GetDel(const Key: string; out Value: string): Boolean;
var
  R: TRedisReply;
begin
  R := Eval('local v = redis.call(''GET'', KEYS[1]) if v then redis.call(''DEL'', KEYS[1]) end return v', [Key], []);
  Result := not R.IsNull;
  Value := R.Text;
end;

function TRedis.MGet(const Names: array of string): TRedisReply;
begin
  Result := Command(WithKeys('MGET', Names));
end;

function TRedis.Del(const Key: string): Int64;
begin
  Result := Command(['DEL', K(Key)]).Int;
end;

function TRedis.Del(const Names: array of string): Int64;
begin
  if Length(Names) = 0 then Exit(0);
  Result := Command(WithKeys('DEL', Names)).Int;
end;

function TRedis.Exists(const Key: string): Boolean;
begin
  Result := Command(['EXISTS', K(Key)]).Int > 0;
end;

function TRedis.Expire(const Key: string; Seconds: Int64): Boolean;
begin
  Result := Command(['EXPIRE', K(Key), IntToStr(Seconds)]).Int = 1;
end;

function TRedis.Persist(const Key: string): Boolean;
begin
  Result := Command(['PERSIST', K(Key)]).Int = 1;
end;

function TRedis.Ttl(const Key: string): Int64;
begin
  Result := Command(['TTL', K(Key)]).Int;
end;

function TRedis.Incr(const Key: string; By: Int64): Int64;
begin
  Result := Command(['INCRBY', K(Key), IntToStr(By)]).Int;
end;

function TRedis.Decr(const Key: string; By: Int64): Int64;
begin
  Result := Command(['DECRBY', K(Key), IntToStr(By)]).Int;
end;

{ the prefix goes into the SCAN pattern as plain text }
function EscapeGlob(const S: string): string;
var
  C: Char;
begin
  Result := '';
  for C in S do
  begin
    if C in ['*', '?', '[', ']', '\', '^', '-'] then Result := Result + '\';
    Result := Result + C;
  end;
end;

function TRedis.Keys(const Pattern: string): TStringArray;
var
  Cursor: string;
  R: TRedisReply;
  I, N: Integer;
begin
  Result := nil;
  N := 0;
  Cursor := '0';
  repeat
    R := Command(['SCAN', Cursor, 'MATCH', EscapeGlob(FConfig.Prefix) + Pattern, 'COUNT', '1000']);
    Cursor := R.Items[0].Text;
    for I := 0 to High(R.Items[1].Items) do
    begin
      if N = Length(Result) then SetLength(Result, N * 2 + 64);
      Result[N] := Copy(R.Items[1].Items[I].Text, Length(FConfig.Prefix) + 1, MaxInt);
      Inc(N);
    end;
  until Cursor = '0';
  SetLength(Result, N);
end;

procedure TRedis.FlushDb;
begin
  Command(['FLUSHDB']);
end;

function TRedis.HGet(const Key, Field: string): string;
begin
  Result := Command(['HGET', K(Key), Field]).Text;
end;

function TRedis.HSet(const Key, Field, Value: string): Int64;
begin
  Result := Command(['HSET', K(Key), Field, Value]).Int;
end;

function TRedis.HGetAll(const Key: string): TStringArray;
begin
  Result := Command(['HGETALL', K(Key)]).AsStrings;
end;

function TRedis.HDel(const Key: string; const Fields: array of string): Int64;
begin
  Result := KeyValues('HDEL', Key, Fields).Int;
end;

function TRedis.HExists(const Key, Field: string): Boolean;
begin
  Result := Command(['HEXISTS', K(Key), Field]).Int = 1;
end;

function TRedis.HIncrBy(const Key, Field: string; By: Int64): Int64;
begin
  Result := Command(['HINCRBY', K(Key), Field, IntToStr(By)]).Int;
end;

function TRedis.LPush(const Key: string; const Values: array of string): Int64;
begin
  Result := KeyValues('LPUSH', Key, Values).Int;
end;

function TRedis.RPush(const Key: string; const Values: array of string): Int64;
begin
  Result := KeyValues('RPUSH', Key, Values).Int;
end;

function TRedis.LPop(const Key: string; out Value: string): Boolean;
var
  R: TRedisReply;
begin
  R := Command(['LPOP', K(Key)]);
  Value := R.Text;
  Result := not R.IsNull;
end;

function TRedis.RPop(const Key: string; out Value: string): Boolean;
var
  R: TRedisReply;
begin
  R := Command(['RPOP', K(Key)]);
  Value := R.Text;
  Result := not R.IsNull;
end;

function TRedis.Blocking(const Cmd: string; const Names: array of string; Seconds: Integer; out Key, Value: string): Boolean;
var
  A: TStringArray;
  C: TRedisConn;
  R: TRedisReply;
begin
  Key := '';
  Value := '';
  if Seconds < 1 then raise ERedis.Create('Specify how many seconds to wait');
  A := WithKeys(Cmd, Names);
  SetLength(A, Length(A) + 1);
  A[High(A)] := IntToStr(Seconds);
  C := Acquire;
  try
    C.FSock.ReceiveTimeout := Seconds * 1000 + FConfig.TimeoutMs;
    R := C.Call(A);
    C.FSock.ReceiveTimeout := FConfig.TimeoutMs;
  finally
    Release(C);
  end;
  if R.Kind = rkError then raise ERedis.Create(Cmd + ': ' + R.Text);
  Result := Length(R.Items) = 2;
  if not Result then Exit;
  Key := Copy(R.Items[0].Text, Length(FConfig.Prefix) + 1, MaxInt);
  Value := R.Items[1].Text;
end;

function TRedis.BLPop(const Names: array of string; Seconds: Integer; out Key, Value: string): Boolean;
begin
  Result := Blocking('BLPOP', Names, Seconds, Key, Value);
end;

function TRedis.BRPop(const Names: array of string; Seconds: Integer; out Key, Value: string): Boolean;
begin
  Result := Blocking('BRPOP', Names, Seconds, Key, Value);
end;

function TRedis.LRange(const Key: string; Start, Stop: Int64): TStringArray;
begin
  Result := Command(['LRANGE', K(Key), IntToStr(Start), IntToStr(Stop)]).AsStrings;
end;

function TRedis.LLen(const Key: string): Int64;
begin
  Result := Command(['LLEN', K(Key)]).Int;
end;

function TRedis.LRem(const Key: string; Count: Int64; const Value: string): Int64;
begin
  Result := Command(['LREM', K(Key), IntToStr(Count), Value]).Int;
end;

function TRedis.SAdd(const Key: string; const Members: array of string): Int64;
begin
  Result := KeyValues('SADD', Key, Members).Int;
end;

function TRedis.SRem(const Key: string; const Members: array of string): Int64;
begin
  Result := KeyValues('SREM', Key, Members).Int;
end;

function TRedis.SMembers(const Key: string): TStringArray;
begin
  Result := Command(['SMEMBERS', K(Key)]).AsStrings;
end;

function TRedis.SIsMember(const Key, Member: string): Boolean;
begin
  Result := Command(['SISMEMBER', K(Key), Member]).Int = 1;
end;

function TRedis.SCard(const Key: string): Int64;
begin
  Result := Command(['SCARD', K(Key)]).Int;
end;

function ScoreText(V: Double): string;
var
  F: TFormatSettings;
begin
  F := DefaultFormatSettings;
  F.DecimalSeparator := '.';
  Result := FloatToStrF(V, ffGeneral, 17, 0, F);
end;

function TRedis.ZAdd(const Key: string; Score: Double; const Member: string): Int64;
begin
  Result := Command(['ZADD', K(Key), ScoreText(Score), Member]).Int;
end;

function TRedis.ZRem(const Key: string; const Members: array of string): Int64;
begin
  Result := KeyValues('ZREM', Key, Members).Int;
end;

function TRedis.ZRange(const Key: string; Start, Stop: Int64): TStringArray;
begin
  Result := Command(['ZRANGE', K(Key), IntToStr(Start), IntToStr(Stop)]).AsStrings;
end;

function TRedis.ZRangeByScore(const Key, Min, Max: string; Limit: Integer): TStringArray;
begin
  if Limit > 0 then
    Result := Command(['ZRANGEBYSCORE', K(Key), Min, Max, 'LIMIT', '0', IntToStr(Limit)]).AsStrings
  else
    Result := Command(['ZRANGEBYSCORE', K(Key), Min, Max]).AsStrings;
end;

function TRedis.ZRemRangeByScore(const Key, Min, Max: string): Int64;
begin
  Result := Command(['ZREMRANGEBYSCORE', K(Key), Min, Max]).Int;
end;

function TRedis.ZCard(const Key: string): Int64;
begin
  Result := Command(['ZCARD', K(Key)]).Int;
end;

function TRedis.ZScore(const Key, Member: string; out Score: Double): Boolean;
var
  R: TRedisReply;
  Code: Integer;
begin
  R := Command(['ZSCORE', K(Key), Member]);
  Score := 0;
  Result := not R.IsNull;
  if Result then Val(R.Text, Score, Code);
end;

function TRedis.Publish(const Channel, Message: string): Int64;
begin
  Result := Command(['PUBLISH', K(Channel), Message]).Int;
end;

{ TRedisPipeline }

function TRedisPipeline.Command(const Args: array of string): TRedisPipeline;
var
  I: Integer;
begin
  CheckCommand(Args);
  if FCount = Length(FCommands) then SetLength(FCommands, FCount * 2 + 8);
  SetLength(FCommands[FCount], Length(Args));
  for I := 0 to High(Args) do FCommands[FCount][I] := Args[I];
  Inc(FCount);
  Result := Self;
end;

function TRedisPipeline.Key(const Name: string): string;
begin
  Result := FRedis.K(Name);
end;

function TRedisPipeline.Put(const Name, Value: string; Seconds: Int64): TRedisPipeline;
begin
  if Seconds > 0 then Result := Command(['SET', Key(Name), Value, 'EX', IntToStr(Seconds)])
  else Result := Command(['SET', Key(Name), Value]);
end;

function TRedisPipeline.Get(const Name: string): TRedisPipeline;
begin
  Result := Command(['GET', Key(Name)]);
end;

function TRedisPipeline.Del(const Name: string): TRedisPipeline;
begin
  Result := Command(['DEL', Key(Name)]);
end;

function TRedisPipeline.Incr(const Name: string; By: Int64): TRedisPipeline;
begin
  Result := Command(['INCRBY', Key(Name), IntToStr(By)]);
end;

function TRedisPipeline.Expire(const Name: string; Seconds: Int64): TRedisPipeline;
begin
  Result := Command(['EXPIRE', Key(Name), IntToStr(Seconds)]);
end;

function TRedisPipeline.Execute: TRedisReplies;
var
  C: TRedisConn;
  I: Integer;
  R: TRedisReply;
  Failed: string;
begin
  Result := nil;
  if FCount = 0 then Exit;
  Failed := '';
  SetLength(Result, FCount);
  C := FRedis.Acquire;
  try
    C.Broken := True;
    if FMulti then C.Add(['MULTI']);
    for I := 0 to FCount - 1 do C.Add(FCommands[I]);
    if FMulti then C.Add(['EXEC']);
    C.Send;
    if FMulti then R := C.ReadReply(0);
    for I := 0 to FCount - 1 do
    begin
      Result[I] := C.ReadReply(0);
      if (Result[I].Kind = rkError) and (Failed = '') then Failed := FCommands[I][0] + ': ' + Result[I].Text;
    end;
    if FMulti then
    begin
      R := C.ReadReply(0);
      if (R.Kind = rkArray) and (Length(R.Items) = FCount) then
        for I := 0 to FCount - 1 do
        begin
          Result[I] := R.Items[I];
          if (Result[I].Kind = rkError) and (Failed = '') then Failed := FCommands[I][0] + ': ' + Result[I].Text;
        end
      else if Failed = '' then Failed := 'EXEC: ' + R.Text;
    end;
    C.Broken := False;
  finally
    FRedis.Release(C);
    FCommands := nil;
    FCount := 0;
  end;
  if Failed <> '' then raise ERedis.Create(Failed);
end;

procedure FreeAll;
var
  I: Integer;
begin
  for I := 0 to High(Others) do Others[I].Redis.Free;
  Others := nil;
  FreeAndNil(Instance);
end;

initialization
  Instance := TRedis.Create;

finalization
  FreeAll;

end.
