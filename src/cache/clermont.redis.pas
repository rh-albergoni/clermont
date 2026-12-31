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
    procedure Put(const Text: string);
    procedure Fill;
    function ReadLine: string;
    function ReadReply(Depth: Integer): TRedisReply;
    function StillOpen: Boolean;
  public
    Broken: Boolean;
    constructor Create(const Settings: TRedisConfig);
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
    procedure Release(AConnection: TRedisConn);
    procedure Leave(Conn: TRedisConn);
    function Connect: TRedisConn;
    function FullKey(const Key: string): string;
    function WithKeys(const Cmd: string; const Names: array of string): TStringArray;
    function KeyValues(const Cmd, Key: string; const Values: array of string): TRedisReply;
    function Blocking(const Cmd: string; const Names: array of string; Seconds: Integer; out Key, Value: string): Boolean;
  public
    constructor Create;
    destructor Destroy; override;
    { call at boot }
    procedure Configure(const Settings: TRedisConfig);
    { REDIS_URL or REDIS_HOST, REDIS_PORT, REDIS_USERNAME, REDIS_PASSWORD, REDIS_DB, REDIS_PREFIX, REDIS_TLS, REDIS_POOL }
    procedure ConfigureFromEnv;
    procedure Disconnect;
    { another connection configured with AddConnection }
    function Connection(const Name: string): TRedis;
    { already configured; the registry takes ownership }
    procedure AddConnection(const Name: string; const Settings: TRedisConfig);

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
procedure ParseRedisUrl(const Url: string; var Settings: TRedisConfig);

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

function UrlDecode(const Text: string): string;
var
  Index, Value: Integer;
begin
  Result := '';
  Index := 1;
  while Index <= Length(Text) do
  begin
    if (Text[Index] = '%') and TryStrToInt('$' + Copy(Text, Index + 1, 2), Value) then
    begin
      Result := Result + Chr(Value);
      Inc(Index, 2);
    end
    else
      Result := Result + Text[Index];
    Inc(Index);
  end;
end;

procedure ParseRedisUrl(const Url: string; var Settings: TRedisConfig);
var
  Host, Auth: string;
  Position: Integer;
begin
  Host := Url;
  Position := Pos('://', Host);
  if Position = 0 then raise ERedis.Create('Invalid REDIS_URL');
  case LowerCase(Copy(Host, 1, Position - 1)) of
    'rediss', 'tls': if Settings.Tls = '' then Settings.Tls := 'require';
    'redis', 'tcp': ;
  else
    raise ERedis.Create('Invalid REDIS_URL');
  end;
  Host := Copy(Host, Position + 3, MaxInt);
  Position := Pos('?', Host);
  if Position > 0 then
  begin
    if Copy(Host, Position + 1, 9) = 'database=' then Settings.Database := StrToInt(Copy(Host, Position + 10, MaxInt));
    Host := Copy(Host, 1, Position - 1);
  end;
  Position := Pos('/', Host);
  if Position > 0 then
  begin
    if Position < Length(Host) then Settings.Database := StrToInt(Copy(Host, Position + 1, MaxInt));
    Host := Copy(Host, 1, Position - 1);
  end;
  Position := LastDelimiter('@', Host);
  if Position > 0 then
  begin
    Auth := Copy(Host, 1, Position - 1);
    Host := Copy(Host, Position + 1, MaxInt);
    Position := Pos(':', Auth);
    if Position > 0 then
    begin
      Settings.Username := UrlDecode(Copy(Auth, 1, Position - 1));
      Settings.Password := UrlDecode(Copy(Auth, Position + 1, MaxInt));
    end
    else
      Settings.Password := UrlDecode(Auth);
  end;
  Position := LastDelimiter(':', Host);
  if (Position > 0) and (Host[Length(Host)] <> ']') then
  begin
    Settings.Port := StrToInt(Copy(Host, Position + 1, MaxInt));
    Host := Copy(Host, 1, Position - 1);
  end;
  if Host <> '' then Settings.Host := Host;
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

constructor TRedisConn.Create(const Settings: TRedisConfig);
var
  Reply: TRedisReply;

  procedure Check(const What: string);
  begin
    if Reply.Kind = rkError then raise ERedis.Create('Redis refused ' + What + ': ' + Reply.Text);
  end;

begin
  Broken := True;
  try
    if (Settings.Host <> '') and (Settings.Host[1] = '/') then
      FSock := TCrtSocket.Open(Settings.Host, '', nlUnix, Settings.ConnectTimeoutMs)
    else
      FSock := TCrtSocket.Open(Settings.Host, IntToStr(Settings.Port), nlTcp, Settings.ConnectTimeoutMs);
    FSock.SendTimeout := Settings.TimeoutMs;
    FSock.ReceiveTimeout := Settings.TimeoutMs;
    if Settings.Tls <> '' then
    begin
      if (Settings.Tls <> 'require') and (Settings.Tls <> 'insecure') then
        raise ERedis.Create('Invalid TLS option for Redis: ' + Settings.Tls);
      FSock.TLS.IgnoreCertificateErrors := Settings.Tls = 'insecure';
      FSock.TLS.CACertificatesFile := Settings.CaFile;
      FSock.DoTlsAfter(cstaConnect);
      FTls := True;
    end;
  except
    on E: ERedis do raise;
    on E: Exception do raise ERedisLost.Create('Failed to connect to Redis at ' + Settings.Host + ': ' + E.Message);
  end;
  Broken := False;
  if Settings.Password <> '' then
  begin
    if Settings.Username <> '' then Reply := Call(['AUTH', Settings.Username, Settings.Password])
    else Reply := Call(['AUTH', Settings.Password]);
    Check('the authentication');
  end;
  if Settings.Database <> 0 then
  begin
    Reply := Call(['SELECT', IntToStr(Settings.Database)]);
    Check('database ' + IntToStr(Settings.Database));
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

procedure TRedisConn.Put(const Text: string);
begin
  if FOutLen + Length(Text) > Length(FOut) then SetLength(FOut, (FOutLen + Length(Text)) * 2 + 256);
  if Text <> '' then Move(Text[1], FOut[FOutLen + 1], Length(Text));
  Inc(FOutLen, Length(Text));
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
  Count: Integer;
begin
  Count := FOutLen;
  FOutLen := 0;
  if not FSock.TrySndLow(Pointer(FOut), Count) then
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
  Index: Integer;
  Part: string;
begin
  Result := '';
  repeat
    if FPos >= FLen then Fill;
    Index := FPos;
    while (Index < FLen) and (FIn[Index] <> #10) do Inc(Index);
    SetString(Part, PChar(@FIn[FPos]), Index - FPos);
    Result := Result + Part;
    FPos := Index + 1;
    if Length(Result) > 1024 * 1024 then
    begin
      Broken := True;
      raise ERedisLost.Create('Invalid reply from Redis');
    end;
  until Index < FLen;
  if (Result <> '') and (Result[Length(Result)] = #13) then SetLength(Result, Length(Result) - 1);
end;

function TRedisConn.ReadReply(Depth: Integer): TRedisReply;
var
  Line: string;
  Count, Got, Index: Int64;
  Character: Char;

  procedure Bad;
  begin
    Broken := True;
    raise ERedisLost.Create('Invalid reply from Redis');
  end;

begin
  Result := Default(TRedisReply);
  Line := ReadLine;
  if (Line = '') or (Depth > 32) then Bad;
  Character := Line[1];
  Delete(Line, 1, 1);
  Count := 0;
  if (Character in [':', '$', '*']) and not TryStrToInt64(Line, Count) then Bad;
  case Character of
    '+':
      begin
        Result.Kind := rkString;
        Result.Text := Line;
      end;
    '-':
      begin
        Result.Kind := rkError;
        Result.Text := Line;
      end;
    ':':
      begin
        Result.Kind := rkInt;
        Result.Int := Count;
      end;
    '$':
      begin
        if Count < 0 then Exit;
        if Count > 1024 * 1024 * 1024 then Bad;
        Result.Kind := rkString;
        SetLength(Result.Text, Count);
        Got := 0;
        while Got < Count do
        begin
          if FPos >= FLen then Fill;
          Index := FLen - FPos;
          if Index > Count - Got then Index := Count - Got;
          Move(FIn[FPos], Result.Text[Got + 1], Index);
          Inc(Got, Index);
          Inc(FPos, Index);
        end;
        if ReadLine <> '' then Bad;
      end;
    '*':
      begin
        if Count < 0 then Exit;
        Result.Kind := rkArray;
        { grows as data arrives: a bogus size does not allocate everything at once }
        Index := 0;
        while Index < Count do
        begin
          if Index = Length(Result.Items) then
          begin
            Got := Index * 2 + 16;
            if Got > Count then Got := Count;
            SetLength(Result.Items, Got);
          end;
          Result.Items[Index] := ReadReply(Depth + 1);
          Inc(Index);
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

procedure TRedis.Configure(const Settings: TRedisConfig);
begin
  if FOpen > FIdleCount then raise ERedis.Create('Configure Redis before using it');
  Disconnect;
  FConfig := Settings;
  if FConfig.MaxConns < 1 then FConfig.MaxConns := 1;
  SetLength(FIdle, FConfig.MaxConns);
  FConfigured := True;
end;

procedure TRedis.ConfigureFromEnv;
var
  Settings: TRedisConfig;
begin
  Settings := DefaultRedisConfig;
  Settings.Host := EnvStr('REDIS_HOST', Settings.Host);
  Settings.Port := EnvInt('REDIS_PORT', Settings.Port);
  Settings.Username := EnvStr('REDIS_USERNAME');
  Settings.Password := EnvStr('REDIS_PASSWORD');
  Settings.Database := EnvInt('REDIS_DB', 0);
  Settings.Tls := EnvStr('REDIS_TLS');
  if EnvStr('REDIS_SCHEME') = 'tls' then Settings.Tls := 'require';
  Settings.CaFile := EnvStr('REDIS_CA_FILE');
  Settings.MaxConns := EnvInt('REDIS_POOL', Settings.MaxConns);
  Settings.MaxRetries := EnvInt('REDIS_MAX_RETRIES', Settings.MaxRetries);
  Settings.BackoffMs := EnvInt('REDIS_BACKOFF_BASE', Settings.BackoffMs);
  Settings.Prefix := EnvStr('REDIS_PREFIX', Str.Slug(EnvStr('APP_NAME', 'clermont')) + '-database-');
  if EnvStr('REDIS_URL') <> '' then ParseRedisUrl(EnvStr('REDIS_URL'), Settings);
  Configure(Settings);
  { the cache lives in another database }
  Settings.Database := EnvInt('REDIS_CACHE_DB', 1);
  AddConnection('cache', Settings);
end;

procedure TRedis.AddConnection(const Name: string; const Settings: TRedisConfig);
var
  I: Integer;
begin
  for I := 0 to High(Others) do
    if Others[I].Name = Name then
    begin
      Others[I].Redis.Configure(Settings);
      Exit;
    end;
  SetLength(Others, Length(Others) + 1);
  Others[High(Others)].Name := Name;
  Others[High(Others)].Redis := TRedis.Create;
  Others[High(Others)].Redis.Configure(Settings);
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
  Idle: TRedisConn;
begin
  repeat
    Idle := nil;
    EnterCriticalSection(FLock);
    if FIdleCount > 0 then
    begin
      Dec(FIdleCount);
      Idle := FIdle[FIdleCount];
      Dec(FOpen);
    end;
    LeaveCriticalSection(FLock);
    Idle.Free;
  until Idle = nil;
end;

function TRedis.Connect: TRedisConn;
var
  Index, Wait: Integer;
begin
  Index := 0;
  Wait := FConfig.BackoffMs;
  repeat
    Result := nil;
    try
      Exit(TRedisConn.Create(FConfig));
    except
      on E: ERedisLost do
        if Index >= FConfig.MaxRetries then raise;
    end;
    Sleep(Wait div 2 + Random(Wait div 2 + 1));
    if Wait < 1000 then Wait := Wait * 2;
    Inc(Index);
  until False;
end;

{ a slot opened up: it goes to whoever has waited longest }
procedure TRedis.Leave(Conn: TRedisConn);
var
  RedisWaiter: PRedisWaiter;
begin
  EnterCriticalSection(FLock);
  RedisWaiter := FFirst;
  if RedisWaiter <> nil then
  begin
    FFirst := RedisWaiter^.Next;
    if FFirst = nil then FLast := nil;
    RedisWaiter^.Conn := Conn;
    RedisWaiter^.Granted := True;
    RTLEventSetEvent(RedisWaiter^.Event);
  end
  else if Conn <> nil then
  begin
    FIdle[FIdleCount] := Conn;
    Inc(FIdleCount);
  end
  else
    Dec(FOpen);
  LeaveCriticalSection(FLock);
end;

procedure TRedis.Release(AConnection: TRedisConn);
begin
  if AConnection.Broken then FreeAndNil(AConnection);
  Leave(AConnection);
end;

function TRedis.Acquire: TRedisConn;
var
  RedisWaiter: TRedisWaiter;
  CurrentRedisWaiter, Before: PRedisWaiter;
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
    RedisWaiter := Default(TRedisWaiter);
    RedisWaiter.Event := RTLEventCreate;
    if FLast = nil then FFirst := @RedisWaiter else FLast^.Next := @RedisWaiter;
    FLast := @RedisWaiter;
    LeaveCriticalSection(FLock);
    RTLEventWaitFor(RedisWaiter.Event, FConfig.PoolTimeoutMs);
    EnterCriticalSection(FLock);
    if not RedisWaiter.Granted then
    begin
      Before := nil;
      CurrentRedisWaiter := FFirst;
      while CurrentRedisWaiter <> @RedisWaiter do
      begin
        Before := CurrentRedisWaiter;
        CurrentRedisWaiter := CurrentRedisWaiter^.Next;
      end;
      if Before = nil then FFirst := RedisWaiter.Next else Before^.Next := RedisWaiter.Next;
      if FLast = @RedisWaiter then FLast := Before;
    end;
    LeaveCriticalSection(FLock);
    RTLEventDestroy(RedisWaiter.Event);
    if not RedisWaiter.Granted then raise ERedisBusy.Create('All Redis connections are busy');
    Result := RedisWaiter.Conn;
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
  Conn: TRedisConn;
begin
  CheckCommand(Args);
  Conn := Acquire;
  try
    Result := Conn.Call(Args);
  finally
    Release(Conn);
  end;
  { only the command name: the values may be secret }
  if Result.Kind = rkError then raise ERedis.Create(Args[0] + ': ' + Result.Text);
end;

function TRedis.FullKey(const Key: string): string;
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
  for I := 0 to High(Names) do Result[I + 1] := FullKey(Names[I]);
end;

function TRedis.KeyValues(const Cmd, Key: string; const Values: array of string): TRedisReply;
var
  Items: TStringArray;
  I: Integer;
begin
  Items := nil;
  SetLength(Items, Length(Values) + 2);
  Items[0] := Cmd;
  Items[1] := FullKey(Key);
  for I := 0 to High(Values) do Items[I + 2] := Values[I];
  Result := Command(Items);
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
  Items: TStringArray;
  Conn: TRedisConn;
  I: Integer;
begin
  Items := nil;
  SetLength(Items, 3 + Length(Names) + Length(Args));
  Items[0] := 'EVALSHA';
  Items[1] := Sha1(Script);
  Items[2] := IntToStr(Length(Names));
  for I := 0 to High(Names) do Items[3 + I] := FullKey(Names[I]);
  for I := 0 to High(Args) do Items[3 + Length(Names) + I] := Args[I];
  Conn := Acquire;
  try
    Result := Conn.Call(Items);
    { the script did not even start: safe to send again }
    if (Result.Kind = rkError) and (Copy(Result.Text, 1, 8) = 'NOSCRIPT') then
    begin
      Items[0] := 'EVAL';
      Items[1] := Script;
      Result := Conn.Call(Items);
    end;
  finally
    Release(Conn);
  end;
  if Result.Kind = rkError then raise ERedis.Create('EVAL: ' + Result.Text);
end;

function TRedis.Ping: Boolean;
begin
  Result := Command(['PING']).Text = 'PONG';
end;

function TRedis.TryGet(const Key: string; out Value: string): Boolean;
var
  Reply: TRedisReply;
begin
  Reply := Command(['GET', FullKey(Key)]);
  Result := not Reply.IsNull;
  Value := Reply.Text;
end;

function TRedis.Get(const Key: string): string;
begin
  TryGet(Key, Result);
end;

procedure TRedis.Put(const Key, Value: string; Seconds: Int64);
begin
  if Seconds > 0 then Command(['SET', FullKey(Key), Value, 'EX', IntToStr(Seconds)])
  else Command(['SET', FullKey(Key), Value]);
end;

function TRedis.SetNx(const Key, Value: string; Seconds: Int64): Boolean;
begin
  if Seconds > 0 then Result := not Command(['SET', FullKey(Key), Value, 'EX', IntToStr(Seconds), 'NX']).IsNull
  else Result := not Command(['SET', FullKey(Key), Value, 'NX']).IsNull;
end;

function TRedis.GetDel(const Key: string; out Value: string): Boolean;
var
  Reply: TRedisReply;
begin
  Reply := Eval('local v = redis.call(''GET'', KEYS[1]) if v then redis.call(''DEL'', KEYS[1]) end return v', [Key], []);
  Result := not Reply.IsNull;
  Value := Reply.Text;
end;

function TRedis.MGet(const Names: array of string): TRedisReply;
begin
  Result := Command(WithKeys('MGET', Names));
end;

function TRedis.Del(const Key: string): Int64;
begin
  Result := Command(['DEL', FullKey(Key)]).Int;
end;

function TRedis.Del(const Names: array of string): Int64;
begin
  if Length(Names) = 0 then Exit(0);
  Result := Command(WithKeys('DEL', Names)).Int;
end;

function TRedis.Exists(const Key: string): Boolean;
begin
  Result := Command(['EXISTS', FullKey(Key)]).Int > 0;
end;

function TRedis.Expire(const Key: string; Seconds: Int64): Boolean;
begin
  Result := Command(['EXPIRE', FullKey(Key), IntToStr(Seconds)]).Int = 1;
end;

function TRedis.Persist(const Key: string): Boolean;
begin
  Result := Command(['PERSIST', FullKey(Key)]).Int = 1;
end;

function TRedis.Ttl(const Key: string): Int64;
begin
  Result := Command(['TTL', FullKey(Key)]).Int;
end;

function TRedis.Incr(const Key: string; By: Int64): Int64;
begin
  Result := Command(['INCRBY', FullKey(Key), IntToStr(By)]).Int;
end;

function TRedis.Decr(const Key: string; By: Int64): Int64;
begin
  Result := Command(['DECRBY', FullKey(Key), IntToStr(By)]).Int;
end;

{ the prefix goes into the SCAN pattern as plain text }
function EscapeGlob(const Text: string): string;
var
  Character: Char;
begin
  Result := '';
  for Character in Text do
  begin
    if Character in ['*', '?', '[', ']', '\', '^', '-'] then Result := Result + '\';
    Result := Result + Character;
  end;
end;

function TRedis.Keys(const Pattern: string): TStringArray;
var
  Cursor: string;
  Reply: TRedisReply;
  I, Count: Integer;
begin
  Result := nil;
  Count := 0;
  Cursor := '0';
  repeat
    Reply := Command(['SCAN', Cursor, 'MATCH', EscapeGlob(FConfig.Prefix) + Pattern, 'COUNT', '1000']);
    Cursor := Reply.Items[0].Text;
    for I := 0 to High(Reply.Items[1].Items) do
    begin
      if Count = Length(Result) then SetLength(Result, Count * 2 + 64);
      Result[Count] := Copy(Reply.Items[1].Items[I].Text, Length(FConfig.Prefix) + 1, MaxInt);
      Inc(Count);
    end;
  until Cursor = '0';
  SetLength(Result, Count);
end;

procedure TRedis.FlushDb;
begin
  Command(['FLUSHDB']);
end;

function TRedis.HGet(const Key, Field: string): string;
begin
  Result := Command(['HGET', FullKey(Key), Field]).Text;
end;

function TRedis.HSet(const Key, Field, Value: string): Int64;
begin
  Result := Command(['HSET', FullKey(Key), Field, Value]).Int;
end;

function TRedis.HGetAll(const Key: string): TStringArray;
begin
  Result := Command(['HGETALL', FullKey(Key)]).AsStrings;
end;

function TRedis.HDel(const Key: string; const Fields: array of string): Int64;
begin
  Result := KeyValues('HDEL', Key, Fields).Int;
end;

function TRedis.HExists(const Key, Field: string): Boolean;
begin
  Result := Command(['HEXISTS', FullKey(Key), Field]).Int = 1;
end;

function TRedis.HIncrBy(const Key, Field: string; By: Int64): Int64;
begin
  Result := Command(['HINCRBY', FullKey(Key), Field, IntToStr(By)]).Int;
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
  Reply: TRedisReply;
begin
  Reply := Command(['LPOP', FullKey(Key)]);
  Value := Reply.Text;
  Result := not Reply.IsNull;
end;

function TRedis.RPop(const Key: string; out Value: string): Boolean;
var
  Reply: TRedisReply;
begin
  Reply := Command(['RPOP', FullKey(Key)]);
  Value := Reply.Text;
  Result := not Reply.IsNull;
end;

function TRedis.Blocking(const Cmd: string; const Names: array of string; Seconds: Integer; out Key, Value: string): Boolean;
var
  Items: TStringArray;
  Conn: TRedisConn;
  Reply: TRedisReply;
begin
  Key := '';
  Value := '';
  if Seconds < 1 then raise ERedis.Create('Specify how many seconds to wait');
  Items := WithKeys(Cmd, Names);
  SetLength(Items, Length(Items) + 1);
  Items[High(Items)] := IntToStr(Seconds);
  Conn := Acquire;
  try
    Conn.FSock.ReceiveTimeout := Seconds * 1000 + FConfig.TimeoutMs;
    Reply := Conn.Call(Items);
    Conn.FSock.ReceiveTimeout := FConfig.TimeoutMs;
  finally
    Release(Conn);
  end;
  if Reply.Kind = rkError then raise ERedis.Create(Cmd + ': ' + Reply.Text);
  Result := Length(Reply.Items) = 2;
  if not Result then Exit;
  Key := Copy(Reply.Items[0].Text, Length(FConfig.Prefix) + 1, MaxInt);
  Value := Reply.Items[1].Text;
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
  Result := Command(['LRANGE', FullKey(Key), IntToStr(Start), IntToStr(Stop)]).AsStrings;
end;

function TRedis.LLen(const Key: string): Int64;
begin
  Result := Command(['LLEN', FullKey(Key)]).Int;
end;

function TRedis.LRem(const Key: string; Count: Int64; const Value: string): Int64;
begin
  Result := Command(['LREM', FullKey(Key), IntToStr(Count), Value]).Int;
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
  Result := Command(['SMEMBERS', FullKey(Key)]).AsStrings;
end;

function TRedis.SIsMember(const Key, Member: string): Boolean;
begin
  Result := Command(['SISMEMBER', FullKey(Key), Member]).Int = 1;
end;

function TRedis.SCard(const Key: string): Int64;
begin
  Result := Command(['SCARD', FullKey(Key)]).Int;
end;

function ScoreText(Number: Double): string;
var
  Settings: TFormatSettings;
begin
  Settings := DefaultFormatSettings;
  Settings.DecimalSeparator := '.';
  Result := FloatToStrF(Number, ffGeneral, 17, 0, Settings);
end;

function TRedis.ZAdd(const Key: string; Score: Double; const Member: string): Int64;
begin
  Result := Command(['ZADD', FullKey(Key), ScoreText(Score), Member]).Int;
end;

function TRedis.ZRem(const Key: string; const Members: array of string): Int64;
begin
  Result := KeyValues('ZREM', Key, Members).Int;
end;

function TRedis.ZRange(const Key: string; Start, Stop: Int64): TStringArray;
begin
  Result := Command(['ZRANGE', FullKey(Key), IntToStr(Start), IntToStr(Stop)]).AsStrings;
end;

function TRedis.ZRangeByScore(const Key, Min, Max: string; Limit: Integer): TStringArray;
begin
  if Limit > 0 then
    Result := Command(['ZRANGEBYSCORE', FullKey(Key), Min, Max, 'LIMIT', '0', IntToStr(Limit)]).AsStrings
  else
    Result := Command(['ZRANGEBYSCORE', FullKey(Key), Min, Max]).AsStrings;
end;

function TRedis.ZRemRangeByScore(const Key, Min, Max: string): Int64;
begin
  Result := Command(['ZREMRANGEBYSCORE', FullKey(Key), Min, Max]).Int;
end;

function TRedis.ZCard(const Key: string): Int64;
begin
  Result := Command(['ZCARD', FullKey(Key)]).Int;
end;

function TRedis.ZScore(const Key, Member: string; out Score: Double): Boolean;
var
  Reply: TRedisReply;
  Code: Integer;
begin
  Reply := Command(['ZSCORE', FullKey(Key), Member]);
  Score := 0;
  Result := not Reply.IsNull;
  if Result then Val(Reply.Text, Score, Code);
end;

function TRedis.Publish(const Channel, Message: string): Int64;
begin
  Result := Command(['PUBLISH', FullKey(Channel), Message]).Int;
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
  Result := FRedis.FullKey(Name);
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
  Connection: TRedisConn;
  I: Integer;
  Reply: TRedisReply;
  Failed: string;
begin
  Result := nil;
  if FCount = 0 then Exit;
  Failed := '';
  SetLength(Result, FCount);
  Connection := FRedis.Acquire;
  try
    Connection.Broken := True;
    if FMulti then Connection.Add(['MULTI']);
    for I := 0 to FCount - 1 do Connection.Add(FCommands[I]);
    if FMulti then Connection.Add(['EXEC']);
    Connection.Send;
    if FMulti then Reply := Connection.ReadReply(0);
    for I := 0 to FCount - 1 do
    begin
      Result[I] := Connection.ReadReply(0);
      if (Result[I].Kind = rkError) and (Failed = '') then Failed := FCommands[I][0] + ': ' + Result[I].Text;
    end;
    if FMulti then
    begin
      Reply := Connection.ReadReply(0);
      if (Reply.Kind = rkArray) and (Length(Reply.Items) = FCount) then
        for I := 0 to FCount - 1 do
        begin
          Result[I] := Reply.Items[I];
          if (Result[I].Kind = rkError) and (Failed = '') then Failed := FCommands[I][0] + ': ' + Result[I].Text;
        end
      else if Failed = '' then Failed := 'EXEC: ' + Reply.Text;
    end;
    Connection.Broken := False;
  finally
    FRedis.Release(Connection);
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
