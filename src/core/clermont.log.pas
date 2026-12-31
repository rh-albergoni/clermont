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
    procedure WriteOut(const Day: string; Cursor: PChar; Len: SizeInt);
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

procedure SetEntry(var Entries: TEntries; const Entry: TEntry);
var
  I: Integer;
begin
  for I := 0 to High(Entries) do
    if (Entries[I].Key = Entry.Key) and (Entries[I].Channel = Entry.Channel) and (Entries[I].Extra = Entry.Extra) and (Entries[I].Hidden = Entry.Hidden) then
    begin
      Entries[I] := Entry;
      Exit;
    end;
  SetLength(Entries, Length(Entries) + 1);
  Entries[High(Entries)] := Entry;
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
procedure SafeJson(var Writer: TJsonWriter; Json: TJson; Depth: Integer);
var
  Child: TJson;
begin
  if (Json = nil) or not (Json.Kind in [jkObject, jkArray]) or (Depth > 60) then
  begin
    if Depth > 60 then Writer.Null else Writer.Obj(Json, 0);
    Exit;
  end;
  if Json.Kind = jkObject then Writer.Ch('{') else Writer.Ch('[');
  Child := Json.First;
  while Child <> nil do
  begin
    if Child <> Json.First then Writer.Ch(',');
    if Json.Kind = jkObject then
    begin
      Writer.Text(Child.Key);
      Writer.Ch(':');
    end;
    if (Json.Kind = jkObject) and IsHidden(Child.Key) then Writer.Add(Mask) else SafeJson(Writer, Child, Depth + 1);
    Child := Child.Next;
  end;
  if Json.Kind = jkObject then Writer.Ch('}') else Writer.Ch(']');
end;

procedure SafeValue(var Writer: TJsonWriter; const Key: string; const Item: TVarRec);
begin
  if IsHidden(Key) then Writer.Add(Mask)
  else if (Item.VType = vtObject) and (Item.VObject is TJson) then SafeJson(Writer, TJson(Item.VObject), 0)
  else WriteJsonValue(Writer, Item);
end;

procedure StoreContext(var Entries: TEntries; Channel: TLogChannel; const Pairs: array of const);
var
  Index: Integer;
  Entry: TEntry;
  Writer: TJsonWriter;
begin
  if Odd(Length(Pairs)) then raise ELog.Create('Provide pairs: key, value');
  Index := 0;
  while Index < High(Pairs) do
  begin
    Entry := Default(TEntry);
    Entry.Channel := Channel;
    Entry.Key := VarRecToText(Pairs[Index]);
    Writer.Buf := '';
    Writer.Len := 0;
    SafeValue(Writer, Entry.Key, Pairs[Index + 1]);
    Entry.Json := Writer.Done;
    if IsHidden(Entry.Key) then Entry.Text := '[hidden]' else Entry.Text := VarRecToText(Pairs[Index + 1]);
    SetEntry(Entries, Entry);
    Inc(Index, 2);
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
  Writer: TJsonWriter;
  Index, Last: Integer;
  First: Boolean;
  Key: string;
  Child: TJson;

  function Overridden(const Key: string): Boolean;
  var
    Slot: Integer;
  begin
    Slot := 0;
    while Slot < High(Pairs) do
    begin
      if Pairs[Slot].VType = vtAnsiString then
      begin
        if AnsiString(Pairs[Slot].VAnsiString) = Key then Exit(True);
      end
      else if VarRecToText(Pairs[Slot]) = Key then Exit(True);
      Inc(Slot, 2);
    end;
    Result := (Json <> nil) and (Json.Find(Key) <> nil);
  end;

  procedure AddList(const Entries: TEntries);
  var
    J: Integer;
  begin
    for J := 0 to High(Entries) do
      if not Entries[J].Extra and ((Entries[J].Channel = nil) or (Entries[J].Channel = Self)) and not Overridden(Entries[J].Key) then
      begin
        if First then Writer.Ch('{') else Writer.Ch(',');
        First := False;
        Writer.Text(Entries[J].Key);
        Writer.Ch(':');
        Writer.Add(Entries[J].Json);
      end;
  end;

  function Lookup(const Key: string; out Value: string): Boolean;
  var
    J: Integer;
    Node: TJson;
  begin
    Result := True;
    J := 0;
    while J < High(Pairs) do
    begin
      if VarRecToText(Pairs[J]) = Key then
      begin
        if IsHidden(Key) then Value := '[hidden]' else Value := VarRecToText(Pairs[J + 1]);
        Exit;
      end;
      Inc(J, 2);
    end;
    if Json <> nil then
    begin
      Node := Json.Find(Key);
      if Node <> nil then
      begin
        if IsHidden(Key) or (Node.Kind in [jkObject, jkArray]) then Value := '[' + Key + ']' else Value := Node.AsString;
        Exit;
      end;
    end;
    if Current <> nil then
      for J := 0 to High(Current.Items) do
        if (Current.Items[J].Key = Key) and not Current.Items[J].Extra then
        begin
          Value := Current.Items[J].Text;
          Exit;
        end;
    Result := False;
  end;

  procedure Interpolate;
  var
    Position, Finish, From: Integer;
    Value: string;
  begin
    Writer.Buf := '';
    Writer.Len := 0;
    From := 1;
    Position := Pos('{', Msg);
    while (Position > 0) and (Position <= Length(Msg)) do
    begin
      Finish := Position + 1;
      while (Finish <= Length(Msg)) and not (Msg[Finish] in ['{', '}']) do Inc(Finish);
      if (Finish <= Length(Msg)) and (Msg[Finish] = '}') and (Finish - Position < 100) and Lookup(Copy(Msg, Position + 1, Finish - Position - 1), Value) then
      begin
        Writer.Raw(PChar(Msg) + From - 1, Position - From);
        Writer.Add(Value);
        From := Finish + 1;
        Position := From;
      end
      else
        Position := Finish;
      while (Position <= Length(Msg)) and (Msg[Position] <> '{') do Inc(Position);
    end;
    if From = 1 then Exit;
    Writer.Raw(PChar(Msg) + From - 1, Length(Msg) - From + 1);
    Text := Writer.Done;
  end;

begin
  Result := not Odd(Length(Pairs));
  Text := Msg;
  Context := '';
  if Pos('{', Msg) > 0 then Interpolate;
  Text := EscapeControls(Text);
  if (High(Pairs) < 0) and ((Json = nil) or (Json.Count = 0)) and (Current = nil) and (Shared = nil) then Exit;
  Writer.Buf := '';
  Writer.Len := 0;
  First := True;
  AddList(Shared);
  if Current <> nil then AddList(Current.Items);
  if Json <> nil then
    if Json.Kind = jkObject then
    begin
      Child := Json.First;
      while Child <> nil do
      begin
        if First then Writer.Ch('{') else Writer.Ch(',');
        First := False;
        Writer.Text(Child.Key);
        Writer.Ch(':');
        if IsHidden(Child.Key) then Writer.Add(Mask) else SafeJson(Writer, Child, 1);
        Child := Child.Next;
      end;
    end
    else
    begin
      if First then Writer.Ch('{') else Writer.Ch(',');
      First := False;
      Writer.Add('"0":');
      SafeJson(Writer, Json, 1);
    end;
  Index := 0;
  Last := High(Pairs);
  while Index < Last do
  begin
    if First then Writer.Ch('{') else Writer.Ch(',');
    First := False;
    if Pairs[Index].VType = vtAnsiString then
    begin
      Key := AnsiString(Pairs[Index].VAnsiString);
      Writer.Text(Key);
    end
    else
    begin
      Key := VarRecToText(Pairs[Index]);
      Writer.Text(Key);
    end;
    Writer.Ch(':');
    SafeValue(Writer, Key, Pairs[Index + 1]);
    Inc(Index, 2);
  end;
  if First then Exit;
  Writer.Ch('}');
  Context := Writer.Done;
end;

function ExtraJson: string;
var
  Writer: TJsonWriter;
  I: Integer;
begin
  Result := '';
  if Current = nil then Exit;
  Writer.Buf := '';
  Writer.Len := 0;
  for I := 0 to High(Current.Items) do
    if Current.Items[I].Extra and not Current.Items[I].Hidden then
    begin
      if Writer.Len = 0 then Writer.Ch('{') else Writer.Ch(',');
      Writer.Text(Current.Items[I].Key);
      Writer.Ch(':');
      Writer.Add(Current.Items[I].Json);
    end;
  if Writer.Len = 0 then Exit;
  Writer.Ch('}');
  Result := Writer.Done;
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
  I, Count: Integer;
begin
  Result := Self;
  if Current = nil then Exit;
  Count := 0;
  for I := 0 to High(Current.Items) do
    if Current.Items[I].Extra or (Current.Items[I].Channel <> Self) then
    begin
      Current.Items[Count] := Current.Items[I];
      Inc(Count);
    end;
  SetLength(Current.Items, Count);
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
  Settings: TLogConfig;
  I: Integer;
begin
  Settings := DefaultLogConfig('stack');
  SetLength(Settings.Channels, Length(Names));
  for I := 0 to High(Names) do Settings.Channels[I] := Names[I];
  Result := TStackChannel.Create('stack:' + string.Join(',', Settings.Channels), Settings);
  Scope.Own(Result);
  TStackChannel(Result).Bind(True);
end;

procedure TLogChannel.AddChannel(const Key: string; const Settings: TLogConfig);
var
  LogChannel: TLogChannel;
  I: Integer;
begin
  case Settings.Driver of
    'single', 'daily', 'stderr', 'stdout': LogChannel := TStreamChannel.Create(Key, Settings);
    'stack': LogChannel := TStackChannel.Create(Key, Settings);
    'null': LogChannel := TNullChannel.Create(Key, Settings);
    'array': LogChannel := TArrayLogChannel.Create(Key, Settings);
    'slack', 'webhook': LogChannel := TWebhookChannel.Create(Key, Settings);
  else
    raise ELog.Create('Unknown log driver: ' + Settings.Driver);
  end;
  for I := 0 to High(Channels) do
    if Channels[I].FKey = Key then
    begin
      Channels[I].Stop;
      if Default_ = Channels[I] then Default_ := LogChannel;
      Channels[I].Free;
      Channels[I] := LogChannel;
      LogChannel := nil;
      Break;
    end;
  if LogChannel <> nil then
  begin
    SetLength(Channels, Length(Channels) + 1);
    Channels[High(Channels)] := LogChannel;
  end;
  { stacks hold the objects: relink them, otherwise the default channel would stay silent until the next SetDefault }
  for I := 0 to High(Channels) do
    if Channels[I] is TStackChannel then TStackChannel(Channels[I]).Bind(False);
end;

procedure TLogChannel.SetDefault(const Key: string);
var
  LogChannel: TLogChannel;
  I: Integer;
begin
  LogChannel := FindChannel(Key);
  if LogChannel = nil then raise ELog.Create('Log channel not configured: ' + Key);
  { links the stacks now: nobody changes them after boot }
  for I := 0 to High(Channels) do
    if Channels[I] is TStackChannel then TStackChannel(Channels[I]).Bind(True);
  Default_ := LogChannel;
end;

procedure TLogChannel.ConfigureFromEnv;
var
  Settings: TLogConfig;
  Level: TLogLevel;
  Path: string;
begin
  Env := EnvStr('APP_ENV', 'production');
  Level := LogLevelOf(EnvStr('LOG_LEVEL', 'debug'));
  Path := EnvStr('LOG_PATH', 'storage/logs/clermont.log');

  Settings := DefaultLogConfig('single');
  Settings.Level := Level;
  Settings.Path := Path;
  AddChannel('single', Settings);
  Settings := DefaultLogConfig('daily');
  Settings.Level := Level;
  Settings.Path := Path;
  Settings.MaxFiles := EnvInt('LOG_DAILY_DAYS', 14);
  AddChannel('daily', Settings);
  Settings := DefaultLogConfig('stderr');
  Settings.Level := Level;
  AddChannel('stderr', Settings);
  Settings := DefaultLogConfig('stdout');
  Settings.Level := Level;
  AddChannel('stdout', Settings);
  AddChannel('null', DefaultLogConfig('null'));
  if EnvStr('LOG_SLACK_WEBHOOK_URL') <> '' then
  begin
    Settings := DefaultLogConfig('slack');
    Settings.Level := LogLevelOf(EnvStr('LOG_LEVEL', 'critical'));
    Settings.Url := EnvStr('LOG_SLACK_WEBHOOK_URL');
    Settings.Username := EnvStr('LOG_SLACK_USERNAME', 'Clermont Log');
    AddChannel('slack', Settings);
  end;
  Settings := DefaultLogConfig('stack');
  Settings.Channels := EnvStr('LOG_STACK', 'single').Split([',']);
  AddChannel('stack', Settings);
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
  Moment: Carbon;
  Day: string;
begin
  FSecond := Ms div 1000;
  Moment := Carbon.FromTimestamp(FSecond);
  FStamp := '[' + Moment.ToDateTimeString + '] ';
  if FConfig.Json then
  begin
    FIsoHead := Moment.Format('Y-m-d\TH:i:s');
    FIsoTail := Moment.Format('P');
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
  ModelInfo: TStat;
begin
  Path := FConfig.Path;
  if FConfig.Driver = 'daily' then Path := ChangeFileExt(Path, '') + '-' + Day + ExtractFileExt(Path);
  if FOpenPath <> '' then
  begin
    { logrotate swaps the file: detected through the inode }
    if (FOpenPath = Path) and (fpStat(Path, ModelInfo) = 0) and (ModelInfo.st_ino = FInode) then Exit(True);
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
  fpFStat(FHandle, ModelInfo);
  FInode := ModelInfo.st_ino;
  FOpenPath := Path;
  if FConfig.Driver = 'daily' then PruneDays;
end;

{ keeps the newest MaxFiles; only touches name-YYYY-MM-DD.ext }
procedure TStreamChannel.PruneDays;
var
  Entry: TSearchRec;
  Lines: TStringList;
  Base, Ext, Text: string;
begin
  if FConfig.MaxFiles <= 0 then Exit;
  Ext := ExtractFileExt(FConfig.Path);
  Base := ChangeFileExt(ExtractFileName(FConfig.Path), '') + '-';
  Lines := TStringList.Create;
  try
    if FindFirst(ExtractFilePath(FConfig.Path) + Base + '*' + Ext, faAnyFile, Entry) = 0 then
    try
      repeat
        Text := Copy(Entry.Name, Length(Base) + 1, Length(Entry.Name) - Length(Base) - Length(Ext));
        if (Length(Text) = 10) and Str.Matches('20*-*-*', Text) then Lines.Add(Entry.Name);
      until FindNext(Entry) <> 0;
    finally
      FindClose(Entry);
    end;
    Lines.Sort;
    while Lines.Count > FConfig.MaxFiles do
    begin
      fpUnlink(ExtractFilePath(FConfig.Path) + Lines[0]);
      Lines.Delete(0);
    end;
  finally
    Lines.Free;
  end;
end;

procedure TStreamChannel.WriteOut(const Day: string; Cursor: PChar; Len: SizeInt);
var
  Handle: THandle;
  Written: TSSize;
  Msg: string;
begin
  if Len = 0 then Exit;
  case FConfig.Driver of
    'stderr': Handle := 2;
    'stdout': Handle := 1;
  else
    if OpenFile(Day) then Handle := FHandle else Handle := THandle(-1);
  end;
  if Handle <> THandle(-1) then
    while Len > 0 do
    begin
      Written := fpWrite(Handle, Cursor^, Len);
      if Written > 0 then
      begin
        Inc(Cursor, Written);
        Dec(Len, Written);
        Continue;
      end;
      if (Written < 0) and (fpGetErrno = ESysEINTR) then Continue;
      if (Written < 0) and (fpGetErrno = ESysEAGAIN) then
      begin
        Sleep(5);
        Continue;
      end;
      Break;
    end;
  if (Len = 0) or (Handle = 2) then Exit;
  { disk full or no permission: warns on stderr, at most once a minute, and sends the log there }
  if ClockMs - FLastFail > 60000 then
  begin
    FLastFail := ClockMs;
    Msg := 'Failed to write the log to ' + FConfig.Path + ' (error ' + IntToStr(fpGetErrno) + '). Messages continue here:'#10;
    fpWrite(2, Msg[1], Length(Msg));
  end;
  fpWrite(2, Cursor^, Len);
end;

{ ---------- TStackChannel ---------- }

procedure TStackChannel.Bind(Strict: Boolean);
var
  I: Integer;
  LogChannel: TLogChannel;
begin
  FTargets := nil;
  for I := 0 to High(FConfig.Channels) do
  begin
    LogChannel := FindChannel(Trim(FConfig.Channels[I]));
    if LogChannel = nil then
    begin
      if not Strict then Continue;
      raise ELog.Create('Log channel not configured: ' + FConfig.Channels[I]);
    end;
    if LogChannel is TStackChannel then raise ELog.Create('A stack cannot contain another one: ' + LogChannel.Name);
    SetLength(FTargets, Length(FTargets) + 1);
    FTargets[High(FTargets)] := LogChannel;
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
  Content: string;
begin
  Content := LevelNames[Level] + ': ' + Text;
  if Context <> '' then Content := Content + ' ' + Context;
  if Extra <> '' then Content := Content + ' ' + Extra;
  EnterCriticalSection(FLock);
  FLines.Add(Content);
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
  Line: string;
begin
  for Line in Lines do
    if Pos(Part, Line) > 0 then Exit(True);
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
  Writer: TJsonWriter;
  Title, Part: string;
begin
  Title := FConfig.Name;
  if Title = '' then Title := Env;
  Writer.Buf := '';
  Writer.Len := 0;
  if FConfig.Driver = 'slack' then
  begin
    Part := '*' + Title + '.' + LevelNames[Level] + '*: ' + Text;
    if Context <> '' then Part := Part + #10'```' + Str.Limit(Context, 2500) + '```';
    { Slack treats & < > as markup: <!channel> must not come from outside text }
    Part := StringReplace(Part, '&', '&amp;', [rfReplaceAll]);
    Part := StringReplace(Part, '<', '&lt;', [rfReplaceAll]);
    Part := StringReplace(Part, '>', '&gt;', [rfReplaceAll]);
    Writer.Add('{"username":');
    Writer.Text(FConfig.Username);
    Writer.Add(',"text":');
    Writer.Text(ValidUtf8(Part));
    Writer.Ch('}');
  end
  else
  begin
    Writer.Add('{"message":');
    Writer.Text(ValidUtf8(Text));
    Writer.Add(',"context":');
    if Context = '' then Writer.Add('{}') else Writer.Add(ValidUtf8(Context));
    Writer.Add(',"level":');
    Writer.Int(LevelCodes[Level]);
    Writer.Add(',"level_name":"' + LevelNames[Level] + '","channel":');
    Writer.Text(Title);
    Writer.Add(',"datetime":"' + Carbon.Now.ToIso8601 + '","extra":');
    if Extra = '' then Writer.Add('{}') else Writer.Add(ValidUtf8(Extra));
    Writer.Ch('}');
  end;
  EnterCriticalSection(FLock);
  if FQueue.Count < 1000 then FQueue.Add(Writer.Done);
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
  RawRequest: TRawRequest;
  Response: TRawResponse;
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
      RawRequest := NewRawRequest('POST', FConfig.Url);
      RawRequest.Headers := 'Content-Type: application/json';
      RawRequest.Body := Body;
      RawRequest.TimeoutMs := 4000;
      RawRequest.ConnectTimeoutMs := 3000;
      { the webhook URL is a secret: a failure does not show it anywhere }
      if SendRaw(RawRequest, Response) and (Response.Status < 500) and (Response.Status <> 429) then Break;
      if FDeadline = 0 then Sleep(500 * Tries);
    end;
  until False;
end;

{ ---------- Context ---------- }

procedure PutExtra(const Key, Json, Text: string; IsSecret: Boolean);
var
  Entry: TEntry;
begin
  Entry := Default(TEntry);
  Entry.Key := Key;
  Entry.Json := Json;
  Entry.Text := Text;
  Entry.Extra := True;
  Entry.Hidden := IsSecret;
  SetEntry(RequestContext.Items, Entry);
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
  Extra: Integer;
begin
  Extra := FindExtra(Key, False);
  if Extra < 0 then Result := Default else Result := Current.Items[Extra].Text;
end;

class function Context.GetHidden(const Key, Default: string): string;
var
  Extra: Integer;
begin
  Extra := FindExtra(Key, True);
  if Extra < 0 then Result := Default else Result := Current.Items[Extra].Text;
end;

class function Context.Has(const Key: string): Boolean;
begin
  Result := FindExtra(Key, False) >= 0;
end;

class procedure Context.Forget(const Key: string);
var
  Extra: Integer;
begin
  Extra := FindExtra(Key, False);
  if Extra < 0 then Exit;
  Current.Items[Extra] := Current.Items[High(Current.Items)];
  SetLength(Current.Items, High(Current.Items));
end;

class function Context.Dehydrate: string;
var
  Writer: TJsonWriter;
  I: Integer;
  First: Boolean;
begin
  Writer.Buf := '';
  Writer.Len := 0;
  Writer.Ch('[');
  First := True;
  if Current <> nil then
    for I := 0 to High(Current.Items) do
      if Current.Items[I].Extra then
      begin
        if not First then Writer.Ch(',');
        First := False;
        Writer.Ch('[');
        Writer.Text(Current.Items[I].Key);
        Writer.Ch(',');
        Writer.Text(Current.Items[I].Text);
        Writer.Ch(',');
        Writer.Add(BoolToStr(Current.Items[I].Hidden, 'true', 'false'));
        Writer.Ch(',');
        Writer.Add(BoolToStr((Current.Items[I].Json <> '') and (Current.Items[I].Json[1] <> '"'), 'true', 'false'));
        Writer.Ch(']');
      end;
  Writer.Ch(']');
  Result := Writer.Done;
end;

class procedure Context.Hydrate(const Payload: string);
var
  Child: TJson;
  Count: Int64;
begin
  Child := ParseJson(Payload).First;
  while Child <> nil do
  begin
    if Child[2].AsBool then AddHidden(Child[0].AsString, Child[1].AsString)
    else if Child[3].AsBool and TryStrToInt64(Child[1].AsString, Count) then Add(Child[0].AsString, Count)
    else Add(Child[0].AsString, Child[1].AsString);
    Child := Child.Next;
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
