{ Logging to file, stderr and other channels. The request thread only builds the line in a memory buffer;
  one thread per channel writes in batches. Nothing is lost when the program shuts down normally. }
unit Clermont.Log;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils, Classes, Clermont.Scope, Clermont.Json, Clermont.Contracts;

type
  ELog = class(Exception);

  { from least to most severe }
  TLogLevel = (llDebug, llInfo, llNotice, llWarning, llError, llCritical, llAlert, llEmergency);

  TLogConfig = record
    { single, daily, stderr, stdout, stack, null, array, slack, webhook }
    Driver: string;
    { name in place of "production" in production.ERROR; '' = APP_ENV }
    Name: string;
    Level: TLogLevel;
    Path: string;            { single and daily }
    MaxFiles: Integer;       { daily: how many days to keep; 0 = all }
    Permission: Integer;     { &644 }
    Json: Boolean;           { one JSON line per message (default for stdout) }
    Channels: TStringArray;  { stack }
    Url, Username: string;   { slack and webhook }
    { bytes waiting to be written; above this, messages below error are dropped and the count is reported }
    MaxPending: Integer;
  end;

  TLogChannel = class
  private
    FConfig: TLogConfig;
    FKey: string;
    function Merge(const Msg: string; const Pairs: array of const; Json: TJson; out Text, Context: string): Boolean;
  protected
    { Text already without line breaks; Context = JSON object or ''; Extra = shared Context data or '' }
    procedure Deliver(Level: TLogLevel; const Text, Context, Extra: string); virtual; abstract;
    procedure Stop; virtual;
  public
    constructor Create(const Key: string; const Settings: TLogConfig); virtual;
    { writes everything that is waiting before returning }
    procedure Flush; virtual;

    procedure Write(Level: TLogLevel; const Msg: string; const Pairs: array of const); overload;
    procedure Write(Level: TLogLevel; const Msg: string; Context: TJson = nil); overload;
    { Log.Info('Order {id} paid', ['id', Order.Id]) }
    procedure Emergency(const Msg: string; Context: TJson = nil); overload;
    procedure Emergency(const Msg: string; const Pairs: array of const); overload;
    procedure Alert(const Msg: string; Context: TJson = nil); overload;
    procedure Alert(const Msg: string; const Pairs: array of const); overload;
    procedure Critical(const Msg: string; Context: TJson = nil); overload;
    procedure Critical(const Msg: string; const Pairs: array of const); overload;
    procedure Error(const Msg: string; Context: TJson = nil); overload;
    procedure Error(const Msg: string; const Pairs: array of const); overload;
    procedure Warning(const Msg: string; Context: TJson = nil); overload;
    procedure Warning(const Msg: string; const Pairs: array of const); overload;
    procedure Notice(const Msg: string; Context: TJson = nil); overload;
    procedure Notice(const Msg: string; const Pairs: array of const); overload;
    procedure Info(const Msg: string; Context: TJson = nil); overload;
    procedure Info(const Msg: string; const Pairs: array of const); overload;
    procedure Debug(const Msg: string; Context: TJson = nil); overload;
    procedure Debug(const Msg: string; const Pairs: array of const); overload;

    { until the end of the request (scope), in the messages of this channel }
    function WithContext(const Pairs: array of const): TLogChannel;
    { the same for all channels. Outside a scope (at boot), it applies to the whole process }
    procedure ShareContext(const Pairs: array of const);
    function WithoutContext: TLogChannel;

    function Channel(const Key: string): TLogChannel;
    { sends to several channels: Log.Stack(['single', 'slack']).Info(...) }
    function Stack(const Names: array of string): TLogChannel;
    { at boot; replaces the channel if it already exists }
    procedure AddChannel(const Key: string; const Settings: TLogConfig);
    procedure SetDefault(const Key: string);
    { LOG_CHANNEL (stack), LOG_STACK (single), LOG_LEVEL (debug), LOG_DAILY_DAYS (14), LOG_PATH, LOG_SLACK_WEBHOOK_URL,
      LOG_SLACK_USERNAME, APP_ENV }
    procedure ConfigureFromEnv;
    { writes the pending messages of all channels }
    procedure FlushAll;
    { context keys that never show up in the log, besides the usual ones (password, secret, token, authorization...) }
    procedure Hide(const Keys: array of string);
    property Config: TLogConfig read FConfig;
    property Name: string read FKey;
  end;

  { messages in memory, for tests }
  TArrayLogChannel = class(TLogChannel)
  private
    FLock: TRTLCriticalSection;
    FLines: TStringList;
  protected
    procedure Deliver(Level: TLogLevel; const Text, Context, Extra: string); override;
  public
    constructor Create(const Key: string; const Settings: TLogConfig); override;
    destructor Destroy; override;
    { 'INFO: message {context}' }
    function Lines: TStringArray;
    function Has(const Part: string): Boolean;
    procedure Clear;
  end;

  { request data included in every message, after the context }
  Context = class
  public
    class procedure Add(const Key, Value: string); static; overload;
    class procedure Add(const Key: string; Value: Int64); static; overload;
    { stored, but kept out of the log }
    class procedure AddHidden(const Key, Value: string); static;
    class function Get(const Key: string; const Default: string = ''): string; static;
    class function GetHidden(const Key: string; const Default: string = ''): string; static;
    class function Has(const Key: string): Boolean; static;
    class procedure Forget(const Key: string); static;
    { to carry it into a job: Payload := Context.Dehydrate; in the worker, Context.Hydrate(Payload) }
    class function Dehydrate: string; static;
    class procedure Hydrate(const Payload: string); static;
  end;

function Log: TLogChannel;
function DefaultLogConfig(const Driver: string): TLogConfig;
function LogLevelOf(const Name: string): TLogLevel;

implementation

uses
  BaseUnix, Unix, Clermont.Support, Clermont.HttpClient;

const
  O_CLOEXEC = &2000000;
  LevelNames: array[TLogLevel] of string = ('DEBUG', 'INFO', 'NOTICE', 'WARNING', 'ERROR', 'CRITICAL', 'ALERT', 'EMERGENCY');
  LevelCodes: array[TLogLevel] of Integer = (100, 200, 250, 300, 400, 500, 550, 600);
  FlushMs = 200;         { maximum delay of an ordinary message }
  EagerBytes = 256 * 1024;

type
  { writes to a file or descriptor }
  TStreamChannel = class;

  TLogThread = class(TThread)
  private
    FOwner: TLogChannel;
    FEvent: PRTLEvent;
    FSignaled: LongInt;
    FMs: Integer;
  protected
    procedure Execute; override;
  public
    constructor Create(Owner: TLogChannel; Ms: Integer);
    destructor Destroy; override;
    procedure Wake;
  end;

  TDayPart = record
    Day, Text: string;
  end;

  TStreamChannel = class(TLogChannel)
  private
    FLock, FWriteLock: TRTLCriticalSection;
    FBuf: TJsonWriter;
    FSpare: string;
    FDay: string;
    FParts: array of TDayPart;
    FPartBytes: Int64;
    FSecond: Int64;
    FStamp, FIsoHead, FIsoTail: string;
    FDropped: Int64;
    FThread: TLogThread;
    FStopped: Boolean;
    FHandle: THandle;
    FOpenPath: string;
    FInode: TIno;
    FLastFail: Int64;
    procedure NewSecond(Ms: Int64);
    procedure WriteOut(const Day: string; P: PChar; Len: SizeInt);
    function OpenFile(const Day: string): Boolean;
    procedure PruneDays;
  protected
    procedure Deliver(Level: TLogLevel; const Text, Context, Extra: string); override;
    procedure Stop; override;
  public
    constructor Create(const Key: string; const Settings: TLogConfig); override;
    destructor Destroy; override;
    procedure Flush; override;
  end;

  TStackChannel = class(TLogChannel)
  private
    FTargets: array of TLogChannel;
    { Strict = False ignores channels that do not exist yet }
    procedure Bind(Strict: Boolean);
  protected
    procedure Deliver(Level: TLogLevel; const Text, Context, Extra: string); override;
  public
    procedure Flush; override;
  end;

  TNullChannel = class(TLogChannel)
  protected
    procedure Deliver(Level: TLogLevel; const Text, Context, Extra: string); override;
  end;

  TWebhookChannel = class(TLogChannel)
  private
    FLock: TRTLCriticalSection;
    FQueue: TStringList;
    FThread: TLogThread;
    FDeadline: QWord;
  protected
    procedure Deliver(Level: TLogLevel; const Text, Context, Extra: string); override;
    procedure Stop; override;
  public
    constructor Create(const Key: string; const Settings: TLogConfig); override;
    destructor Destroy; override;
    procedure Flush; override;
  end;

  TEntry = record
    Channel: TLogChannel; { nil = all }
    Key, Json, Text: string;
    Hidden, Extra: Boolean;
  end;
  TEntries = array of TEntry;

  { request context; goes away with the scope }
  TLogContext = class(TManaged)
  public
    Items: TEntries;
    Outer: TLogContext;
    destructor Destroy; override;
  end;

threadvar
  Current: TLogContext;

var
  Channels: array of TLogChannel;
  Default_: TLogChannel;
  Shared: TEntries;
  Env: string = 'production';
  Hidden: array of string;
  Closed: Boolean = False;

const
  AlwaysHidden: array[0..20] of string = ('password', 'password_confirmation', 'current_password', 'new_password',
    'secret', 'client_secret', 'token', 'access_token', 'refresh_token', 'remember_token', 'api_key', 'apikey', 'x-api-key',
    'authorization', 'cookie', 'private_key', 'card_number', 'cvv', 'app_key', 'api_token', 'aws_secret_access_key');
  Mask = '"[hidden]"';

function Log: TLogChannel;
begin
  Result := Default_;
end;

function DefaultLogConfig(const Driver: string): TLogConfig;
begin
  Result := Default(TLogConfig);
  Result.Driver := Driver;
  Result.Level := llDebug;
  Result.Path := 'storage/logs/clermont.log';
  Result.MaxFiles := 14;
  Result.Permission := &644;
  Result.Json := Driver = 'stdout';
  Result.MaxPending := 32 * 1024 * 1024;
end;

function LogLevelOf(const Name: string): TLogLevel;
begin
  for Result := Low(TLogLevel) to High(TLogLevel) do
    if CompareText(LevelNames[Result], Name) = 0 then Exit;
  raise ELog.Create('Unknown log level: ' + Name);
end;

{ ---------- context ---------- }

destructor TLogContext.Destroy;
begin
  if Current = Self then Current := Outer;
  inherited Destroy;
end;

function RequestContext: TLogContext;
begin
  Result := Current;
  if Result <> nil then Exit;
  Scope;
  Result := TLogContext.Create;
  Current := Result;
end;

procedure SetEntry(var L: TEntries; const E: TEntry);
var
  I: Integer;
begin
  for I := 0 to High(L) do
    if (L[I].Key = E.Key) and (L[I].Channel = E.Channel) and (L[I].Extra = E.Extra) and (L[I].Hidden = E.Hidden) then
    begin
      L[I] := E;
      Exit;
    end;
  SetLength(L, Length(L) + 1);
  L[High(L)] := E;
end;

function IsHidden(const Key: string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(AlwaysHidden) do
    if (Length(AlwaysHidden[I]) = Length(Key)) and (CompareText(AlwaysHidden[I], Key) = 0) then Exit(True);
  for I := 0 to High(Hidden) do
    if (Length(Hidden[I]) = Length(Key)) and (CompareText(Hidden[I], Key) = 0) then Exit(True);
  Result := False;
end;

{ like TJsonWriter.Obj, hiding secrets at any depth }
procedure SafeJson(var W: TJsonWriter; J: TJson; Depth: Integer);
var
  C: TJson;
begin
  if (J = nil) or not (J.Kind in [jkObject, jkArray]) or (Depth > 60) then
  begin
    if Depth > 60 then W.Null else W.Obj(J, 0);
    Exit;
  end;
  if J.Kind = jkObject then W.Ch('{') else W.Ch('[');
  C := J.First;
  while C <> nil do
  begin
    if C <> J.First then W.Ch(',');
    if J.Kind = jkObject then
    begin
      W.Text(C.Key);
      W.Ch(':');
    end;
    if (J.Kind = jkObject) and IsHidden(C.Key) then W.Add(Mask) else SafeJson(W, C, Depth + 1);
    C := C.Next;
  end;
  if J.Kind = jkObject then W.Ch('}') else W.Ch(']');
end;

procedure SafeValue(var W: TJsonWriter; const Key: string; const V: TVarRec);
begin
  if IsHidden(Key) then W.Add(Mask)
  else if (V.VType = vtObject) and (V.VObject is TJson) then SafeJson(W, TJson(V.VObject), 0)
  else WriteJsonValue(W, V);
end;

procedure StoreContext(var L: TEntries; Channel: TLogChannel; const Pairs: array of const);
var
  I: Integer;
  E: TEntry;
  W: TJsonWriter;
begin
  if Odd(Length(Pairs)) then raise ELog.Create('Provide pairs: key, value');
  I := 0;
  while I < High(Pairs) do
  begin
    E := Default(TEntry);
    E.Channel := Channel;
    E.Key := VarRecToText(Pairs[I]);
    W.Buf := '';
    W.Len := 0;
    SafeValue(W, E.Key, Pairs[I + 1]);
    E.Json := W.Done;
    if IsHidden(E.Key) then E.Text := '[hidden]' else E.Text := VarRecToText(Pairs[I + 1]);
    SetEntry(L, E);
    Inc(I, 2);
  end;
end;

{ ---------- TLogChannel ---------- }

constructor TLogChannel.Create(const Key: string; const Settings: TLogConfig);
begin
  FKey := Key;
  FConfig := Settings;
end;

procedure TLogChannel.Stop;
begin
end;

procedure TLogChannel.Flush;
begin
end;

{ {id} in the message becomes the context value; builds the JSON object of the context. False = invalid pairs }
function TLogChannel.Merge(const Msg: string; const Pairs: array of const; Json: TJson; out Text, Context: string): Boolean;
var
  W: TJsonWriter;
  I, N: Integer;
  First: Boolean;
  Key: string;
  C: TJson;

  function Overridden(const K: string): Boolean;
  var
    J: Integer;
  begin
    J := 0;
    while J < High(Pairs) do
    begin
      if Pairs[J].VType = vtAnsiString then
      begin
        if AnsiString(Pairs[J].VAnsiString) = K then Exit(True);
      end
      else if VarRecToText(Pairs[J]) = K then Exit(True);
      Inc(J, 2);
    end;
    Result := (Json <> nil) and (Json.Find(K) <> nil);
  end;

  procedure AddList(const L: TEntries);
  var
    J: Integer;
  begin
    for J := 0 to High(L) do
      if not L[J].Extra and ((L[J].Channel = nil) or (L[J].Channel = Self)) and not Overridden(L[J].Key) then
      begin
        if First then W.Ch('{') else W.Ch(',');
        First := False;
        W.Text(L[J].Key);
        W.Ch(':');
        W.Add(L[J].Json);
      end;
  end;

  function Lookup(const K: string; out V: string): Boolean;
  var
    J: Integer;
    F: TJson;
  begin
    Result := True;
    J := 0;
    while J < High(Pairs) do
    begin
      if VarRecToText(Pairs[J]) = K then
      begin
        if IsHidden(K) then V := '[hidden]' else V := VarRecToText(Pairs[J + 1]);
        Exit;
      end;
      Inc(J, 2);
    end;
    if Json <> nil then
    begin
      F := Json.Find(K);
      if F <> nil then
      begin
        if IsHidden(K) or (F.Kind in [jkObject, jkArray]) then V := '[' + K + ']' else V := F.AsString;
        Exit;
      end;
    end;
    if Current <> nil then
      for J := 0 to High(Current.Items) do
        if (Current.Items[J].Key = K) and not Current.Items[J].Extra then
        begin
          V := Current.Items[J].Text;
          Exit;
        end;
    Result := False;
  end;

  procedure Interpolate;
  var
    P, E, From: Integer;
    V: string;
  begin
    W.Buf := '';
    W.Len := 0;
    From := 1;
    P := Pos('{', Msg);
    while (P > 0) and (P <= Length(Msg)) do
    begin
      E := P + 1;
      while (E <= Length(Msg)) and not (Msg[E] in ['{', '}']) do Inc(E);
      if (E <= Length(Msg)) and (Msg[E] = '}') and (E - P < 100) and Lookup(Copy(Msg, P + 1, E - P - 1), V) then
      begin
        W.Raw(PChar(Msg) + From - 1, P - From);
        W.Add(V);
        From := E + 1;
        P := From;
      end
      else
        P := E;
      while (P <= Length(Msg)) and (Msg[P] <> '{') do Inc(P);
    end;
    if From = 1 then Exit;
    W.Raw(PChar(Msg) + From - 1, Length(Msg) - From + 1);
    Text := W.Done;
  end;

begin
  Result := not Odd(Length(Pairs));
  Text := Msg;
  Context := '';
  if Pos('{', Msg) > 0 then Interpolate;
  Text := EscapeControls(Text);
  if (High(Pairs) < 0) and ((Json = nil) or (Json.Count = 0)) and (Current = nil) and (Shared = nil) then Exit;
  W.Buf := '';
  W.Len := 0;
  First := True;
  AddList(Shared);
  if Current <> nil then AddList(Current.Items);
  if Json <> nil then
    if Json.Kind = jkObject then
    begin
      C := Json.First;
      while C <> nil do
      begin
        if First then W.Ch('{') else W.Ch(',');
        First := False;
        W.Text(C.Key);
        W.Ch(':');
        if IsHidden(C.Key) then W.Add(Mask) else SafeJson(W, C, 1);
        C := C.Next;
      end;
    end
    else
    begin
      if First then W.Ch('{') else W.Ch(',');
      First := False;
      W.Add('"0":');
      SafeJson(W, Json, 1);
    end;
  I := 0;
  N := High(Pairs);
  while I < N do
  begin
    if First then W.Ch('{') else W.Ch(',');
    First := False;
    if Pairs[I].VType = vtAnsiString then
    begin
      Key := AnsiString(Pairs[I].VAnsiString);
      W.Text(Key);
    end
    else
    begin
      Key := VarRecToText(Pairs[I]);
      W.Text(Key);
    end;
    W.Ch(':');
    SafeValue(W, Key, Pairs[I + 1]);
    Inc(I, 2);
  end;
  if First then Exit;
  W.Ch('}');
  Context := W.Done;
end;

function ExtraJson: string;
var
  W: TJsonWriter;
  I: Integer;
begin
  Result := '';
  if Current = nil then Exit;
  W.Buf := '';
  W.Len := 0;
  for I := 0 to High(Current.Items) do
    if Current.Items[I].Extra and not Current.Items[I].Hidden then
    begin
      if W.Len = 0 then W.Ch('{') else W.Ch(',');
      W.Text(Current.Items[I].Key);
      W.Ch(':');
      W.Add(Current.Items[I].Json);
    end;
  if W.Len = 0 then Exit;
  W.Ch('}');
  Result := W.Done;
end;

procedure TLogChannel.Write(Level: TLogLevel; const Msg: string; const Pairs: array of const);
var
  Text, Ctx: string;
begin
  if (Self = nil) or (Level < FConfig.Level) then Exit;
  { an error while building the log must not take the request down }
  try
    if not Merge(Msg, Pairs, nil, Text, Ctx) then Text := Text + ' [unpaired context]';
  except
    on E: Exception do
    begin
      Text := EscapeControls(Msg);
      Ctx := '{"log_error":' + JsonString(E.Message) + '}';
    end;
  end;
  Deliver(Level, Text, Ctx, ExtraJson);
end;

procedure TLogChannel.Write(Level: TLogLevel; const Msg: string; Context: TJson);
var
  Text, Ctx: string;
begin
  if (Self = nil) or (Level < FConfig.Level) then Exit;
  try
    Merge(Msg, [], Context, Text, Ctx);
  except
    on E: Exception do
    begin
      Text := EscapeControls(Msg);
      Ctx := '{"log_error":' + JsonString(E.Message) + '}';
    end;
  end;
  Deliver(Level, Text, Ctx, ExtraJson);
end;

procedure TLogChannel.Emergency(const Msg: string; Context: TJson);
begin
  Write(llEmergency, Msg, Context);
end;

procedure TLogChannel.Emergency(const Msg: string; const Pairs: array of const);
begin
  Write(llEmergency, Msg, Pairs);
end;

procedure TLogChannel.Alert(const Msg: string; Context: TJson);
begin
  Write(llAlert, Msg, Context);
end;

procedure TLogChannel.Alert(const Msg: string; const Pairs: array of const);
begin
  Write(llAlert, Msg, Pairs);
end;

procedure TLogChannel.Critical(const Msg: string; Context: TJson);
begin
  Write(llCritical, Msg, Context);
end;

procedure TLogChannel.Critical(const Msg: string; const Pairs: array of const);
begin
  Write(llCritical, Msg, Pairs);
end;

procedure TLogChannel.Error(const Msg: string; Context: TJson);
begin
  Write(llError, Msg, Context);
end;

procedure TLogChannel.Error(const Msg: string; const Pairs: array of const);
begin
  Write(llError, Msg, Pairs);
end;

procedure TLogChannel.Warning(const Msg: string; Context: TJson);
begin
  Write(llWarning, Msg, Context);
end;

procedure TLogChannel.Warning(const Msg: string; const Pairs: array of const);
begin
  Write(llWarning, Msg, Pairs);
end;

procedure TLogChannel.Notice(const Msg: string; Context: TJson);
begin
  Write(llNotice, Msg, Context);
end;

procedure TLogChannel.Notice(const Msg: string; const Pairs: array of const);
begin
  Write(llNotice, Msg, Pairs);
end;

procedure TLogChannel.Info(const Msg: string; Context: TJson);
begin
  Write(llInfo, Msg, Context);
end;

procedure TLogChannel.Info(const Msg: string; const Pairs: array of const);
begin
  Write(llInfo, Msg, Pairs);
end;

procedure TLogChannel.Debug(const Msg: string; Context: TJson);
begin
  Write(llDebug, Msg, Context);
end;

procedure TLogChannel.Debug(const Msg: string; const Pairs: array of const);
begin
  Write(llDebug, Msg, Pairs);
end;

function TLogChannel.WithContext(const Pairs: array of const): TLogChannel;
begin
  Result := Self;
  if Self <> nil then StoreContext(RequestContext.Items, Self, Pairs);
end;

procedure TLogChannel.ShareContext(const Pairs: array of const);
begin
  if CurrentScope = nil then StoreContext(Shared, nil, Pairs)
  else StoreContext(RequestContext.Items, nil, Pairs);
end;

function TLogChannel.WithoutContext: TLogChannel;
var
  I, N: Integer;
begin
  Result := Self;
  if Current = nil then Exit;
  N := 0;
  for I := 0 to High(Current.Items) do
    if Current.Items[I].Extra or (Current.Items[I].Channel <> Self) then
    begin
      Current.Items[N] := Current.Items[I];
      Inc(N);
    end;
  SetLength(Current.Items, N);
end;

function FindChannel(const Name: string): TLogChannel;
var
  I: Integer;
begin
  for I := 0 to High(Channels) do
    if Channels[I].FKey = Name then Exit(Channels[I]);
  Result := nil;
end;

function TLogChannel.Channel(const Key: string): TLogChannel;
begin
  if Closed then Exit(nil);
  Result := FindChannel(Key);
  if Result = nil then raise ELog.Create('Log channel not configured: ' + Key);
end;

function TLogChannel.Stack(const Names: array of string): TLogChannel;
var
  C: TLogConfig;
  I: Integer;
begin
  C := DefaultLogConfig('stack');
  SetLength(C.Channels, Length(Names));
  for I := 0 to High(Names) do C.Channels[I] := Names[I];
  Result := TStackChannel.Create('stack:' + string.Join(',', C.Channels), C);
  Scope.Own(Result);
  TStackChannel(Result).Bind(True);
end;

procedure TLogChannel.AddChannel(const Key: string; const Settings: TLogConfig);
var
  C: TLogChannel;
  I: Integer;
begin
  case Settings.Driver of
    'single', 'daily', 'stderr', 'stdout': C := TStreamChannel.Create(Key, Settings);
    'stack': C := TStackChannel.Create(Key, Settings);
    'null': C := TNullChannel.Create(Key, Settings);
    'array': C := TArrayLogChannel.Create(Key, Settings);
    'slack', 'webhook': C := TWebhookChannel.Create(Key, Settings);
  else
    raise ELog.Create('Unknown log driver: ' + Settings.Driver);
  end;
  for I := 0 to High(Channels) do
    if Channels[I].FKey = Key then
    begin
      Channels[I].Stop;
      if Default_ = Channels[I] then Default_ := C;
      Channels[I].Free;
      Channels[I] := C;
      C := nil;
      Break;
    end;
  if C <> nil then
  begin
    SetLength(Channels, Length(Channels) + 1);
    Channels[High(Channels)] := C;
  end;
  { stacks hold the objects: relink them, otherwise the default channel would stay silent until the next SetDefault }
  for I := 0 to High(Channels) do
    if Channels[I] is TStackChannel then TStackChannel(Channels[I]).Bind(False);
end;

procedure TLogChannel.SetDefault(const Key: string);
var
  C: TLogChannel;
  I: Integer;
begin
  C := FindChannel(Key);
  if C = nil then raise ELog.Create('Log channel not configured: ' + Key);
  { links the stacks now: nobody changes them after boot }
  for I := 0 to High(Channels) do
    if Channels[I] is TStackChannel then TStackChannel(Channels[I]).Bind(True);
  Default_ := C;
end;

procedure TLogChannel.ConfigureFromEnv;
var
  C: TLogConfig;
  Level: TLogLevel;
  Path: string;
begin
  Env := EnvStr('APP_ENV', 'production');
  Level := LogLevelOf(EnvStr('LOG_LEVEL', 'debug'));
  Path := EnvStr('LOG_PATH', 'storage/logs/clermont.log');

  C := DefaultLogConfig('single');
  C.Level := Level;
  C.Path := Path;
  AddChannel('single', C);
  C := DefaultLogConfig('daily');
  C.Level := Level;
  C.Path := Path;
  C.MaxFiles := EnvInt('LOG_DAILY_DAYS', 14);
  AddChannel('daily', C);
  C := DefaultLogConfig('stderr');
  C.Level := Level;
  AddChannel('stderr', C);
  C := DefaultLogConfig('stdout');
  C.Level := Level;
  AddChannel('stdout', C);
  AddChannel('null', DefaultLogConfig('null'));
  if EnvStr('LOG_SLACK_WEBHOOK_URL') <> '' then
  begin
    C := DefaultLogConfig('slack');
    C.Level := LogLevelOf(EnvStr('LOG_LEVEL', 'critical'));
    C.Url := EnvStr('LOG_SLACK_WEBHOOK_URL');
    C.Username := EnvStr('LOG_SLACK_USERNAME', 'Clermont Log');
    AddChannel('slack', C);
  end;
  C := DefaultLogConfig('stack');
  C.Channels := EnvStr('LOG_STACK', 'single').Split([',']);
  AddChannel('stack', C);
  SetDefault(EnvStr('LOG_CHANNEL', 'stack'));
end;

procedure TLogChannel.FlushAll;
var
  I: Integer;
begin
  for I := 0 to High(Channels) do Channels[I].Flush;
end;

procedure TLogChannel.Hide(const Keys: array of string);
var
  I: Integer;
begin
  for I := 0 to High(Keys) do
  begin
    SetLength(Hidden, Length(Hidden) + 1);
    Hidden[High(Hidden)] := Keys[I];
  end;
end;

{ ---------- writer thread ---------- }

constructor TLogThread.Create(Owner: TLogChannel; Ms: Integer);
begin
  FOwner := Owner;
  FMs := Ms;
  FEvent := RTLEventCreate;
  inherited Create(False);
end;

destructor TLogThread.Destroy;
begin
  inherited Destroy;
  RTLEventDestroy(FEvent);
end;

procedure TLogThread.Wake;
begin
  if InterlockedExchange(FSignaled, 1) = 0 then RTLEventSetEvent(FEvent);
end;

procedure TLogThread.Execute;
begin
  while not Terminated do
  begin
    RTLEventWaitFor(FEvent, FMs);
    InterlockedExchange(FSignaled, 0);
    try
      FOwner.Flush;
    except
      on Exception do ;
    end;
  end;
  ReleaseThreadScope;
end;

{ ---------- TStreamChannel ---------- }

constructor TStreamChannel.Create(const Key: string; const Settings: TLogConfig);
begin
  inherited Create(Key, Settings);
  InitCriticalSection(FLock);
  InitCriticalSection(FWriteLock);
  FHandle := THandle(-1);
  FSecond := -1;
  if (Settings.Driver = 'single') or (Settings.Driver = 'daily') then
  begin
    if Settings.Path = '' then raise ELog.Create('Log channel without a path: ' + Key);
    FConfig.Path := ExpandFileName(Settings.Path);
  end;
end;

destructor TStreamChannel.Destroy;
begin
  Stop;
  if FOpenPath <> '' then fpClose(FHandle);
  DoneCriticalSection(FLock);
  DoneCriticalSection(FWriteLock);
  inherited Destroy;
end;

procedure TStreamChannel.Stop;
begin
  EnterCriticalSection(FLock);
  FStopped := True;
  LeaveCriticalSection(FLock);
  if FThread <> nil then
  begin
    FThread.Terminate;
    FThread.Wake;
    FThread.WaitFor;
    FreeAndNil(FThread);
  end;
  Flush;
end;

{ holding FLock. The date is formatted only once per second }
procedure TStreamChannel.NewSecond(Ms: Int64);
var
  C: Carbon;
  Day: string;
begin
  FSecond := Ms div 1000;
  C := Carbon.FromTimestamp(FSecond);
  FStamp := '[' + C.ToDateTimeString + '] ';
  if FConfig.Json then
  begin
    FIsoHead := C.Format('Y-m-d\TH:i:s');
    FIsoTail := C.Format('P');
  end;
  if FConfig.Driver <> 'daily' then Exit;
  Day := Copy(FStamp, 2, 10);
  if (Day <> FDay) and (FBuf.Len > 0) then
  begin
    { what is left from yesterday goes to yesterday's file }
    SetLength(FParts, Length(FParts) + 1);
    FParts[High(FParts)].Day := FDay;
    SetString(FParts[High(FParts)].Text, PChar(FBuf.Buf), FBuf.Len);
    Inc(FPartBytes, FBuf.Len);
    FBuf.Len := 0;
  end;
  FDay := Day;
end;

procedure TStreamChannel.Deliver(Level: TLogLevel; const Text, Context, Extra: string);
var
  Ms: Int64;
  Title: string;
  Eager, Direct: Boolean;
begin
  Title := FConfig.Name;
  if Title = '' then Title := Env;
  Ms := ClockMs;
  EnterCriticalSection(FLock);
  try
    if FBuf.Len + FPartBytes > FConfig.MaxPending then
      if (Level < llError) or (FBuf.Len + FPartBytes > Int64(FConfig.MaxPending) * 2) then
      begin
        Inc(FDropped);
        Exit;
      end;
    if Ms div 1000 <> FSecond then NewSecond(Ms);
    if FConfig.Json then
    begin
      FBuf.Add('{"message":');
      FBuf.Text(ValidUtf8(Text));
      FBuf.Add(',"context":');
      if Context = '' then FBuf.Add('{}') else FBuf.Add(ValidUtf8(Context));
      FBuf.Add(',"level":');
      FBuf.Int(LevelCodes[Level]);
      FBuf.Add(',"level_name":"');
      FBuf.Add(LevelNames[Level]);
      FBuf.Add('","channel":');
      FBuf.Text(Title);
      FBuf.Add(',"datetime":"');
      FBuf.Add(FIsoHead);
      FBuf.Ch('.');
      FBuf.Ch(Chr(48 + Ms mod 1000 div 100));
      FBuf.Ch(Chr(48 + Ms mod 100 div 10));
      FBuf.Ch(Chr(48 + Ms mod 10));
      FBuf.Add('000');
      FBuf.Add(FIsoTail);
      FBuf.Add('","extra":');
      if Extra = '' then FBuf.Add('{}') else FBuf.Add(ValidUtf8(Extra));
      FBuf.Add('}'#10);
    end
    else
    begin
      FBuf.Add(FStamp);
      FBuf.Add(Title);
      FBuf.Ch('.');
      FBuf.Add(LevelNames[Level]);
      FBuf.Add(': ');
      FBuf.Add(Text);
      if Context <> '' then
      begin
        FBuf.Ch(' ');
        FBuf.Add(Context);
      end;
      if Extra <> '' then
      begin
        FBuf.Ch(' ');
        FBuf.Add(Extra);
      end;
      FBuf.Ch(#10);
    end;
    Direct := FStopped;
    if not Direct and (FThread = nil) then FThread := TLogThread.Create(Self, FlushMs);
    Eager := (Level >= llError) or (FBuf.Len > EagerBytes);
    { holding the lock: Stop does not free the thread while someone is here }
    if Eager and not Direct then FThread.Wake;
  finally
    LeaveCriticalSection(FLock);
  end;
  if Direct then Flush;
end;

procedure TStreamChannel.Flush;
var
  Parts: array of TDayPart;
  Text, Day: string;
  Len: SizeInt;
  Lost: Int64;
  I: Integer;
begin
  if (FBuf.Len = 0) and (FDropped = 0) and (FParts = nil) then
  begin
    { another thread may be in the middle of writing: Flush promises it is already in the file }
    EnterCriticalSection(FWriteLock);
    LeaveCriticalSection(FWriteLock);
    Exit;
  end;
  EnterCriticalSection(FWriteLock);
  try
    EnterCriticalSection(FLock);
    Parts := FParts;
    FParts := nil;
    FPartBytes := 0;
    Text := FBuf.Buf;
    Len := FBuf.Len;
    Day := FDay;
    FBuf.Buf := FSpare;
    FBuf.Len := 0;
    FSpare := '';
    Lost := FDropped;
    FDropped := 0;
    LeaveCriticalSection(FLock);
    for I := 0 to High(Parts) do WriteOut(Parts[I].Day, PChar(Parts[I].Text), Length(Parts[I].Text));
    WriteOut(Day, PChar(Text), Len);
    if Length(Text) <= 1024 * 1024 then FSpare := Text; { reuses the buffer }
    if Lost > 0 then
    begin
      Text := FStamp + Env + '.WARNING: ' + IntToStr(Lost) + ' log messages dropped: writing could not keep up'#10;
      WriteOut(Day, PChar(Text), Length(Text));
    end;
  finally
    LeaveCriticalSection(FWriteLock);
  end;
end;

function TStreamChannel.OpenFile(const Day: string): Boolean;
var
  Path: string;
  S: TStat;
begin
  Path := FConfig.Path;
  if FConfig.Driver = 'daily' then Path := ChangeFileExt(Path, '') + '-' + Day + ExtractFileExt(Path);
  if FOpenPath <> '' then
  begin
    { logrotate swaps the file: detected through the inode }
    if (FOpenPath = Path) and (fpStat(Path, S) = 0) and (S.st_ino = FInode) then Exit(True);
    fpClose(FHandle);
    FOpenPath := '';
  end;
  FHandle := fpOpen(Path, O_WRONLY or O_CREAT or O_APPEND or O_CLOEXEC, FConfig.Permission);
  if FHandle < 0 then
  begin
    ForceDirectories(ExtractFileDir(Path));
    FHandle := fpOpen(Path, O_WRONLY or O_CREAT or O_APPEND or O_CLOEXEC, FConfig.Permission);
  end;
  Result := FHandle >= 0;
  if not Result then Exit;
  fpFStat(FHandle, S);
  FInode := S.st_ino;
  FOpenPath := Path;
  if FConfig.Driver = 'daily' then PruneDays;
end;

{ keeps the newest MaxFiles; only touches name-YYYY-MM-DD.ext }
procedure TStreamChannel.PruneDays;
var
  R: TSearchRec;
  L: TStringList;
  Base, Ext, D: string;
begin
  if FConfig.MaxFiles <= 0 then Exit;
  Ext := ExtractFileExt(FConfig.Path);
  Base := ChangeFileExt(ExtractFileName(FConfig.Path), '') + '-';
  L := TStringList.Create;
  try
    if FindFirst(ExtractFilePath(FConfig.Path) + Base + '*' + Ext, faAnyFile, R) = 0 then
    try
      repeat
        D := Copy(R.Name, Length(Base) + 1, Length(R.Name) - Length(Base) - Length(Ext));
        if (Length(D) = 10) and Str.Matches('20*-*-*', D) then L.Add(R.Name);
      until FindNext(R) <> 0;
    finally
      FindClose(R);
    end;
    L.Sort;
    while L.Count > FConfig.MaxFiles do
    begin
      fpUnlink(ExtractFilePath(FConfig.Path) + L[0]);
      L.Delete(0);
    end;
  finally
    L.Free;
  end;
end;

procedure TStreamChannel.WriteOut(const Day: string; P: PChar; Len: SizeInt);
var
  H: THandle;
  N: TSSize;
  Msg: string;
begin
  if Len = 0 then Exit;
  case FConfig.Driver of
    'stderr': H := 2;
    'stdout': H := 1;
  else
    if OpenFile(Day) then H := FHandle else H := THandle(-1);
  end;
  if H <> THandle(-1) then
    while Len > 0 do
    begin
      N := fpWrite(H, P^, Len);
      if N > 0 then
      begin
        Inc(P, N);
        Dec(Len, N);
        Continue;
      end;
      if (N < 0) and (fpGetErrno = ESysEINTR) then Continue;
      if (N < 0) and (fpGetErrno = ESysEAGAIN) then
      begin
        Sleep(5);
        Continue;
      end;
      Break;
    end;
  if (Len = 0) or (H = 2) then Exit;
  { disk full or no permission: warns on stderr, at most once a minute, and sends the log there }
  if ClockMs - FLastFail > 60000 then
  begin
    FLastFail := ClockMs;
    Msg := 'Failed to write the log to ' + FConfig.Path + ' (error ' + IntToStr(fpGetErrno) + '). Messages continue here:'#10;
    fpWrite(2, Msg[1], Length(Msg));
  end;
  fpWrite(2, P^, Len);
end;

{ ---------- TStackChannel ---------- }

procedure TStackChannel.Bind(Strict: Boolean);
var
  I: Integer;
  C: TLogChannel;
begin
  FTargets := nil;
  for I := 0 to High(FConfig.Channels) do
  begin
    C := FindChannel(Trim(FConfig.Channels[I]));
    if C = nil then
    begin
      if not Strict then Continue;
      raise ELog.Create('Log channel not configured: ' + FConfig.Channels[I]);
    end;
    if C is TStackChannel then raise ELog.Create('A stack cannot contain another one: ' + C.Name);
    SetLength(FTargets, Length(FTargets) + 1);
    FTargets[High(FTargets)] := C;
  end;
end;

procedure TStackChannel.Deliver(Level: TLogLevel; const Text, Context, Extra: string);
var
  I: Integer;
begin
  for I := 0 to High(FTargets) do
    if Level >= FTargets[I].FConfig.Level then FTargets[I].Deliver(Level, Text, Context, Extra);
end;

procedure TStackChannel.Flush;
var
  I: Integer;
begin
  for I := 0 to High(FTargets) do FTargets[I].Flush;
end;

procedure TNullChannel.Deliver(Level: TLogLevel; const Text, Context, Extra: string);
begin
end;

{ ---------- TArrayLogChannel ---------- }

constructor TArrayLogChannel.Create(const Key: string; const Settings: TLogConfig);
begin
  inherited Create(Key, Settings);
  InitCriticalSection(FLock);
  FLines := TStringList.Create;
end;

destructor TArrayLogChannel.Destroy;
begin
  FLines.Free;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TArrayLogChannel.Deliver(Level: TLogLevel; const Text, Context, Extra: string);
var
  S: string;
begin
  S := LevelNames[Level] + ': ' + Text;
  if Context <> '' then S := S + ' ' + Context;
  if Extra <> '' then S := S + ' ' + Extra;
  EnterCriticalSection(FLock);
  FLines.Add(S);
  LeaveCriticalSection(FLock);
end;

function TArrayLogChannel.Lines: TStringArray;
var
  I: Integer;
begin
  Result := nil;
  EnterCriticalSection(FLock);
  SetLength(Result, FLines.Count);
  for I := 0 to FLines.Count - 1 do
  begin
    Result[I] := FLines[I];
    UniqueString(Result[I]);
  end;
  LeaveCriticalSection(FLock);
end;

function TArrayLogChannel.Has(const Part: string): Boolean;
var
  S: string;
begin
  for S in Lines do
    if Pos(Part, S) > 0 then Exit(True);
  Result := False;
end;

procedure TArrayLogChannel.Clear;
begin
  EnterCriticalSection(FLock);
  FLines.Clear;
  LeaveCriticalSection(FLock);
end;

{ ---------- TWebhookChannel ---------- }

constructor TWebhookChannel.Create(const Key: string; const Settings: TLogConfig);
begin
  inherited Create(Key, Settings);
  if Settings.Url = '' then raise ELog.Create('Log channel without a URL: ' + Key);
  InitCriticalSection(FLock);
  FQueue := TStringList.Create;
end;

destructor TWebhookChannel.Destroy;
begin
  Stop;
  FQueue.Free;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TWebhookChannel.Stop;
begin
  { at shutdown, keeps trying for at most 5 seconds }
  FDeadline := GetTickCount64 + 5000;
  if FThread <> nil then
  begin
    FThread.Terminate;
    FThread.Wake;
    FThread.WaitFor;
    FreeAndNil(FThread);
  end;
  Flush;
end;

procedure TWebhookChannel.Deliver(Level: TLogLevel; const Text, Context, Extra: string);
var
  W: TJsonWriter;
  Title, T: string;
begin
  Title := FConfig.Name;
  if Title = '' then Title := Env;
  W.Buf := '';
  W.Len := 0;
  if FConfig.Driver = 'slack' then
  begin
    T := '*' + Title + '.' + LevelNames[Level] + '*: ' + Text;
    if Context <> '' then T := T + #10'```' + Str.Limit(Context, 2500) + '```';
    { Slack treats & < > as markup: <!channel> must not come from outside text }
    T := StringReplace(T, '&', '&amp;', [rfReplaceAll]);
    T := StringReplace(T, '<', '&lt;', [rfReplaceAll]);
    T := StringReplace(T, '>', '&gt;', [rfReplaceAll]);
    W.Add('{"username":');
    W.Text(FConfig.Username);
    W.Add(',"text":');
    W.Text(ValidUtf8(T));
    W.Ch('}');
  end
  else
  begin
    W.Add('{"message":');
    W.Text(ValidUtf8(Text));
    W.Add(',"context":');
    if Context = '' then W.Add('{}') else W.Add(ValidUtf8(Context));
    W.Add(',"level":');
    W.Int(LevelCodes[Level]);
    W.Add(',"level_name":"' + LevelNames[Level] + '","channel":');
    W.Text(Title);
    W.Add(',"datetime":"' + Carbon.Now.ToIso8601 + '","extra":');
    if Extra = '' then W.Add('{}') else W.Add(ValidUtf8(Extra));
    W.Ch('}');
  end;
  EnterCriticalSection(FLock);
  if FQueue.Count < 1000 then FQueue.Add(W.Done);
  if FDeadline = 0 then
  begin
    if FThread = nil then FThread := TLogThread.Create(Self, 5000);
    FThread.Wake;
  end;
  LeaveCriticalSection(FLock);
end;

procedure TWebhookChannel.Flush;
var
  Body: string;
  R: TRawRequest;
  A: TRawResponse;
  Tries: Integer;
begin
  repeat
    EnterCriticalSection(FLock);
    Body := '';
    if FQueue.Count > 0 then
    begin
      Body := FQueue[0];
      FQueue.Delete(0);
    end;
    LeaveCriticalSection(FLock);
    if Body = '' then Exit;
    for Tries := 1 to 3 do
    begin
      if (FDeadline <> 0) and (GetTickCount64 > FDeadline) then Break;
      R := NewRawRequest('POST', FConfig.Url);
      R.Headers := 'Content-Type: application/json';
      R.Body := Body;
      R.TimeoutMs := 4000;
      R.ConnectTimeoutMs := 3000;
      { the webhook URL is a secret: a failure does not show it anywhere }
      if SendRaw(R, A) and (A.Status < 500) and (A.Status <> 429) then Break;
      if FDeadline = 0 then Sleep(500 * Tries);
    end;
  until False;
end;

{ ---------- Context ---------- }

procedure PutExtra(const Key, Json, Text: string; IsSecret: Boolean);
var
  E: TEntry;
begin
  E := Default(TEntry);
  E.Key := Key;
  E.Json := Json;
  E.Text := Text;
  E.Extra := True;
  E.Hidden := IsSecret;
  SetEntry(RequestContext.Items, E);
end;

function FindExtra(const Key: string; IsSecret: Boolean): Integer;
begin
  if Current = nil then Exit(-1);
  Result := High(Current.Items);
  while (Result >= 0) and not (Current.Items[Result].Extra and (Current.Items[Result].Hidden = IsSecret) and
    (Current.Items[Result].Key = Key)) do Dec(Result);
end;

class procedure Context.Add(const Key, Value: string);
begin
  if IsHidden(Key) then PutExtra(Key, Mask, Value, False) else PutExtra(Key, JsonString(Value), Value, False);
end;

class procedure Context.Add(const Key: string; Value: Int64);
begin
  PutExtra(Key, IntToStr(Value), IntToStr(Value), False);
end;

class procedure Context.AddHidden(const Key, Value: string);
begin
  PutExtra(Key, JsonString(Value), Value, True);
end;

class function Context.Get(const Key, Default: string): string;
var
  I: Integer;
begin
  I := FindExtra(Key, False);
  if I < 0 then Result := Default else Result := Current.Items[I].Text;
end;

class function Context.GetHidden(const Key, Default: string): string;
var
  I: Integer;
begin
  I := FindExtra(Key, True);
  if I < 0 then Result := Default else Result := Current.Items[I].Text;
end;

class function Context.Has(const Key: string): Boolean;
begin
  Result := FindExtra(Key, False) >= 0;
end;

class procedure Context.Forget(const Key: string);
var
  I: Integer;
begin
  I := FindExtra(Key, False);
  if I < 0 then Exit;
  Current.Items[I] := Current.Items[High(Current.Items)];
  SetLength(Current.Items, High(Current.Items));
end;

class function Context.Dehydrate: string;
var
  W: TJsonWriter;
  I: Integer;
  First: Boolean;
begin
  W.Buf := '';
  W.Len := 0;
  W.Ch('[');
  First := True;
  if Current <> nil then
    for I := 0 to High(Current.Items) do
      if Current.Items[I].Extra then
      begin
        if not First then W.Ch(',');
        First := False;
        W.Ch('[');
        W.Text(Current.Items[I].Key);
        W.Ch(',');
        W.Text(Current.Items[I].Text);
        W.Ch(',');
        W.Add(BoolToStr(Current.Items[I].Hidden, 'true', 'false'));
        W.Ch(',');
        W.Add(BoolToStr((Current.Items[I].Json <> '') and (Current.Items[I].Json[1] <> '"'), 'true', 'false'));
        W.Ch(']');
      end;
  W.Ch(']');
  Result := W.Done;
end;

class procedure Context.Hydrate(const Payload: string);
var
  C: TJson;
  N: Int64;
begin
  C := ParseJson(Payload).First;
  while C <> nil do
  begin
    if C[2].AsBool then AddHidden(C[0].AsString, C[1].AsString)
    else if C[3].AsBool and TryStrToInt64(C[1].AsString, N) then Add(C[0].AsString, N)
    else Add(C[0].AsString, C[1].AsString);
    C := C.Next;
  end;
end;

{ ---------- ---------- }

procedure Shutdown;
var
  I: Integer;
begin
  for I := 0 to High(Channels) do Channels[I].Stop;
  Closed := True;
  Default_ := nil;
  for I := 0 to High(Channels) do Channels[I].Free;
  Channels := nil;
end;

procedure Boot;
begin
  SetLength(Channels, 1);
  Channels[0] := TStreamChannel.Create('stderr', DefaultLogConfig('stderr'));
  Default_ := Channels[0];
end;

initialization
  Boot;

finalization
  Shutdown;

end.
