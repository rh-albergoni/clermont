{ Events and listeners:
    TOrderCreated = class(TEvent) ... published property Order: TOrder ...; end;
    TSendEmail = class(TListener<TOrderCreated>, ShouldQueue)
      procedure Handle(Event: TOrderCreated); override;
    end;
    Event.Listen(TSendEmail);   or RegisterListener([TSendEmail]) in the initialization of the unit
    TOrderCreated.Create(Order).Dispatch;   or Event.Dispatch(...)
  Registration happens at boot; after that it is read-only. }
unit Clermont.Events;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Container, Clermont.Queue;

type
  EEvent = class(Exception);

  { event: only dispatched after the commit; rollback discards it }
  ShouldDispatchAfterCommit = interface ['{6F1C2C52-7D0B-4B61-9A6D-2E5B0A6B1006}'] end;

  { Data about what happened. If a listener goes to the queue, the Clermont.Serializer rules apply to the published properties }
  TEvent = class(TInjectable)
  private
    FStopped: Boolean;
    FHolder: TManaged;
  public
    class function HoldsData: Boolean; override;
    procedure BeforeDestruction; override;
    procedure Dispatch; reintroduce;
    procedure DispatchIf(Condition: Boolean);
    procedure DispatchUnless(Condition: Boolean);
    { the remaining listeners are not called (this is how you stop propagation) }
    procedure StopPropagation;
    property Stopped: Boolean read FStopped;
  end;
  TEventClass = class of TEvent;

  { Base of the listeners. Published dependencies are injected. Queue options go in Configure, as in jobs }
  TListenerBase = class(TQueueable)
  public
    class function EventClass: TEventClass; virtual; abstract;
    { used by the framework; override the ones in TListener<T> }
    procedure DoHandle(Event: TEvent); virtual; abstract;
    function DoShouldQueue(Event: TEvent): Boolean; virtual; abstract;
    procedure DoFailed(Event: TEvent; E: Exception); virtual; abstract;
    function DoMiddleware(Event: TEvent): TJobMiddlewares; virtual; abstract;
    function DoUniqueId(Event: TEvent): string; virtual; abstract;
    function DoDelay(Event: TEvent): Int64; virtual; abstract;
  end;
  TListenerClass = class of TListenerBase;

  { Mark with ShouldQueue (or ShouldQueueAfterCommit) to send it to the queue; ShouldBeUnique and ShouldBeEncrypted also work }
  generic TListener<T> = class(TListenerBase)
  public
    class function EventClass: TEventClass; override;
    procedure DoHandle(Event: TEvent); override;
    function DoShouldQueue(Event: TEvent): Boolean; override;
    procedure DoFailed(Event: TEvent; E: Exception); override;
    function DoMiddleware(Event: TEvent): TJobMiddlewares; override;
    function DoUniqueId(Event: TEvent): string; override;
    function DoDelay(Event: TEvent): Int64; override;

    procedure Handle(Event: T); virtual; abstract;
    { False = not sent to the queue (and not run) }
    function ShouldBeQueued(Event: T): Boolean; virtual;
    { no more attempts }
    procedure Failed(Event: T; E: Exception); virtual;
    function Middleware(Event: T): TJobMiddlewares; virtual;
    function UniqueId(Event: T): string; virtual;
    { seconds; the default is DelaySeconds }
    function WithDelay(Event: T): Int64; virtual;
  end;

  TEventDispatcher = class;

  { Several events in one class:
      procedure TUserSubscriber.Subscribe(Events: TEventDispatcher);
      begin
        Events.Listen<TLogin>(OnLogin);  Events.Listen<TLogout>(OnLogout);
      end;
    One new object per event; published dependencies are injected. }
  TSubscriber = class(TInjectable)
  public
    procedure Subscribe(Events: TEventDispatcher); virtual; abstract;
  end;
  TSubscriberClass = class of TSubscriber;

  TEventProc = procedure(Event: TEvent);
  generic TEventMethod<T> = procedure(Event: T) of object;

  TListenerEntry = record
    Event: TEventClass;
    { name with *, instead of Event }
    Pattern: string;
    Listener: TListenerClass;
    Proc: TEventProc;
    Subscriber: TInjectableClass;
    Method: CodePointer;
    Queued, AfterCommit: Boolean;
  end;
  TListenerEntries = array of TListenerEntry;

  TEventDispatcher = class
  private
    FEntries: TListenerEntries;
    FFaking: Boolean;
    FFakeOnly: array of TEventClass;
    FLock: TRTLCriticalSection;
    FSeen: array of record Cls: TEventClass; Data: string; end;
    FSeenCount: Integer;
    procedure Add(const E: TListenerEntry);
    function IsFaking(C: TClass): Boolean;
    procedure Note(E: TEvent);
    procedure Run(E: TEvent);
    procedure Enqueue(const L: TListenerEntry; E: TEvent);
    function Matching(C: TEventClass): Integer;
  public
    constructor Create;
    destructor Destroy; override;

    { ---- registration, at boot. A listener for a class also hears its descendants ---- }
    procedure Listen(L: TListenerClass); overload;
    procedure Listen(E: TEventClass; L: TListenerClass); overload;
    procedure Listen(E: TEventClass; Proc: TEventProc); overload;
    { 'TOrder*' }
    procedure Listen(const Pattern: string; Proc: TEventProc); overload;
    { Event.Listen<TOrderCreated, TSendEmail> }
    generic procedure Listen<TE, TL>; overload;
    { method of a TSubscriber }
    generic procedure Listen<TE>(Method: specialize TEventMethod<TE>); overload;
    procedure ListenMethod(E: TEventClass; const M: TMethod);
    procedure Subscribe(S: TSubscriberClass);
    { removes all listeners of the event }
    procedure Forget(E: TEventClass);
    function HasListeners(E: TEventClass): Boolean;
    { current registrations, and restoring them: used by Clermont.Testing between tests }
    function Snapshot: TListenerEntries;
    procedure RestoreListeners(const List: TListenerEntries);

    { ---- dispatch ---- }
    procedure Dispatch(E: TEvent); reintroduce;
    { Everything dispatched inside Proc waits for Proc to finish; an exception discards it }
    procedure Defer(Proc: TQueueMethod);

    { ---- tests: records instead of calling the listeners; List = only these events ---- }
    procedure Fake; overload;
    procedure Fake(const List: array of TEventClass); overload;
    procedure Restore;
    procedure AssertDispatched(C: TEventClass; Times: Integer = -1); overload;
    { AssertDispatched(TOrderCreated, ['Number', 5]) }
    procedure AssertDispatched(C: TEventClass; const Values: array of TJsonValue); overload;
    procedure AssertDispatchedTimes(C: TEventClass; Times: Integer);
    procedure AssertNotDispatched(C: TEventClass);
    procedure AssertNothingDispatched;
    procedure AssertListening(E: TEventClass; L: TListenerClass);

    { "event", "listener" rows for event:list }
    function Describe: TStringArray;
  end;

  { ---- events of the framework itself ---- }
  TJobEvent = class(TEvent)
  public
    { only valid during the event }
    Job: TQueuedJob;
    Error: Exception;
  end;
  TJobProcessing = class(TJobEvent) end;
  TJobProcessed = class(TJobEvent) end;
  TJobExceptionOccurred = class(TJobEvent) end;
  TJobReleased = class(TJobEvent) end;
  TJobFailed = class(TJobEvent) end;
  TJobTimedOut = class(TJobEvent) end;
  { queue:monitor found a queue above the limit }
  TQueueBusy = class(TEvent)
  private
    FConnection, FQueue: string;
    FSize: Int64;
  published
    property ConnectionName: string read FConnection write FConnection;
    property QueueName: string read FQueue write FQueue;
    property Size: Int64 read FSize write FSize;
  end;

  { listener run by the queue. Public for the middlewares, which receive the job }
  TCallQueuedListener = class(TJob)
  private
    FListenerName, FEventName, FData, FUnique: string;
    FListener: TListenerBase;
    FEvent: TEvent;
    procedure Load;
  public
    function DisplayName: string; override;
    function UniqueId: string; override;
    function Middleware: TJobMiddlewares; override;
    procedure Handle; override;
    procedure Failed(E: Exception); override;
    property Listener: TListenerBase read FListener;
    property Event: TEvent read FEvent;
  published
    property ListenerName: string read FListenerName write FListenerName;
    property EventName: string read FEventName write FEventName;
    property Data: string read FData write FData;
  end;

function Event: TEventDispatcher;

{ in the initialization of each event unit: only needed if it goes to the queue as a descendant of the event listened to }
procedure RegisterEvent(const List: array of TEventClass);
{ registers it and binds it to the event of TListener<T> }
procedure RegisterListener(const List: array of TListenerClass);
procedure RegisterSubscriber(const List: array of TSubscriberClass);

implementation

uses
  Clermont.Serializer, Clermont.Support, Clermont.Exceptions, Clermont.Console;

type
  { event waiting for the commit or the end of Defer }
  THeldEvent = class(TManaged)
  public
    Target: TEvent;
    Cls: TEventClass;
    Data: string;
    destructor Destroy; override;
    procedure Run;
  end;

  TEventListCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;
  TPlainMethod = procedure(Event: TEvent) of object;

  PDeferred = ^TDeferred;
  TDeferred = record
    Items: array of THeldEvent;
    Outer: PDeferred;
  end;

var
  Main: TEventDispatcher;

threadvar
  Deferring: PDeferred;

function Event: TEventDispatcher;
begin
  Result := Main;
end;

procedure RegisterEvent(const List: array of TEventClass);
var
  I: Integer;
begin
  for I := 0 to High(List) do RegisterTypes([List[I]]);
end;

procedure RegisterListener(const List: array of TListenerClass);
var
  I: Integer;
begin
  for I := 0 to High(List) do Main.Listen(List[I]);
end;

procedure RegisterSubscriber(const List: array of TSubscriberClass);
var
  I: Integer;
begin
  for I := 0 to High(List) do Main.Subscribe(List[I]);
end;

{ ---------- TEvent ---------- }

class function TEvent.HoldsData: Boolean;
begin
  Result := True;
end;

procedure TEvent.Dispatch;
begin
  Main.Dispatch(Self);
end;

procedure TEvent.DispatchIf(Condition: Boolean);
begin
  if Condition then Main.Dispatch(Self);
end;

procedure TEvent.DispatchUnless(Condition: Boolean);
begin
  if not Condition then Main.Dispatch(Self);
end;

procedure TEvent.StopPropagation;
begin
  FStopped := True;
end;

{ The event scope ended before the commit: keeps the data, and an identical event is rebuilt when the listeners are called }
procedure TEvent.BeforeDestruction;
var
  H: THeldEvent;
begin
  H := THeldEvent(FHolder);
  if H <> nil then
  begin
    FHolder := nil;
    H.Target := nil;
    try
      H.Data := SerializeObject(Self);
    except
      on E: Exception do Report(E);
    end;
  end;
  inherited BeforeDestruction;
end;

{ ---------- TListener ---------- }

class function TListener.EventClass: TEventClass;
begin
  Result := TEventClass(T);
end;

procedure TListener.DoHandle(Event: TEvent);
begin
  Handle(T(Event));
end;

function TListener.DoShouldQueue(Event: TEvent): Boolean;
begin
  Result := ShouldBeQueued(T(Event));
end;

procedure TListener.DoFailed(Event: TEvent; E: Exception);
begin
  Failed(T(Event), E);
end;

function TListener.DoMiddleware(Event: TEvent): TJobMiddlewares;
begin
  Result := Middleware(T(Event));
end;

function TListener.DoUniqueId(Event: TEvent): string;
begin
  Result := UniqueId(T(Event));
end;

function TListener.DoDelay(Event: TEvent): Int64;
begin
  Result := WithDelay(T(Event));
end;

function TListener.ShouldBeQueued(Event: T): Boolean;
begin
  Result := True;
end;

procedure TListener.Failed(Event: T; E: Exception);
begin
end;

function TListener.Middleware(Event: T): TJobMiddlewares;
begin
  Result := nil;
end;

function TListener.UniqueId(Event: T): string;
begin
  Result := '';
end;

function TListener.WithDelay(Event: T): Int64;
begin
  Result := DelaySeconds;
end;

{ ---------- registration ---------- }

constructor TEventDispatcher.Create;
begin
  InitCriticalSection(FLock);
end;

destructor TEventDispatcher.Destroy;
begin
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

{ the same pair registered twice (initialization and provider) counts once }
procedure TEventDispatcher.Add(const E: TListenerEntry);
var
  I: Integer;
  X: ^TListenerEntry;
begin
  for I := 0 to High(FEntries) do
  begin
    X := @FEntries[I];
    if (X^.Event = E.Event) and (X^.Pattern = E.Pattern) and (X^.Listener = E.Listener) and (X^.Proc = E.Proc) and
      (X^.Subscriber = E.Subscriber) and (X^.Method = E.Method) then Exit;
  end;
  SetLength(FEntries, Length(FEntries) + 1);
  FEntries[High(FEntries)] := E;
end;

procedure TEventDispatcher.Listen(L: TListenerClass);
begin
  Listen(L.EventClass, L);
end;

procedure TEventDispatcher.Listen(E: TEventClass; L: TListenerClass);
var
  X: TListenerEntry;
begin
  if not E.InheritsFrom(L.EventClass) then
    raise EEvent.CreateFmt('%s expects %s, not %s', [L.ClassName, L.EventClass.ClassName, E.ClassName]);
  X := Default(TListenerEntry);
  X.Event := E;
  X.Listener := L;
  X.AfterCommit := L.GetInterfaceEntry(ShouldQueueAfterCommit) <> nil;
  X.Queued := X.AfterCommit or (L.GetInterfaceEntry(ShouldQueue) <> nil);
  if X.Queued then RegisterTypes([E, L]);
  Add(X);
end;

procedure TEventDispatcher.Listen(E: TEventClass; Proc: TEventProc);
var
  X: TListenerEntry;
begin
  X := Default(TListenerEntry);
  X.Event := E;
  X.Proc := Proc;
  Add(X);
end;

procedure TEventDispatcher.Listen(const Pattern: string; Proc: TEventProc);
var
  X: TListenerEntry;
begin
  X := Default(TListenerEntry);
  X.Pattern := Pattern;
  X.Proc := Proc;
  Add(X);
end;

generic procedure TEventDispatcher.Listen<TE, TL>;
begin
  Listen(TEventClass(TE), TListenerClass(TL));
end;

generic procedure TEventDispatcher.Listen<TE>(Method: specialize TEventMethod<TE>);
begin
  ListenMethod(TEventClass(TE), TMethod(Method));
end;

procedure TEventDispatcher.ListenMethod(E: TEventClass; const M: TMethod);
var
  X: TListenerEntry;
begin
  if (M.Data = nil) or not (TObject(M.Data) is TInjectable) then
    raise EEvent.Create('A listener method must belong to a TSubscriber');
  X := Default(TListenerEntry);
  X.Event := E;
  { stores the class, not the object: each event uses a new one }
  X.Subscriber := TInjectableClass(TObject(M.Data).ClassType);
  X.Method := M.Code;
  Add(X);
end;

procedure TEventDispatcher.Subscribe(S: TSubscriberClass);
var
  O: TSubscriber;
  Previous: TScope;
begin
  Previous := SwitchScope(nil);
  try
    O := TSubscriber(S.Create);
    try
      O.Subscribe(Self);
    finally
      O.Free;
    end;
  finally
    SwitchScope(Previous);
  end;
end;

procedure TEventDispatcher.Forget(E: TEventClass);
var
  I, N: Integer;
begin
  N := 0;
  for I := 0 to High(FEntries) do
    if FEntries[I].Event <> E then
    begin
      FEntries[N] := FEntries[I];
      Inc(N);
    end;
  SetLength(FEntries, N);
end;

function Matches(const L: TListenerEntry; C: TClass): Boolean;
begin
  if L.Event <> nil then Result := C.InheritsFrom(L.Event)
  else Result := Str.Matches(L.Pattern, C.ClassName);
end;

function TEventDispatcher.HasListeners(E: TEventClass): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(FEntries) do
    if Matches(FEntries[I], E) then Exit(True);
  Result := False;
end;

function TEventDispatcher.Snapshot: TListenerEntries;
begin
  Result := Copy(FEntries);
end;

procedure TEventDispatcher.RestoreListeners(const List: TListenerEntries);
begin
  FEntries := Copy(List);
end;

function TEventDispatcher.Describe: TStringArray;
var
  I: Integer;
  S: string;
begin
  Result := nil;
  SetLength(Result, Length(FEntries) * 2);
  for I := 0 to High(FEntries) do
  begin
    if FEntries[I].Event <> nil then Result[I * 2] := FEntries[I].Event.ClassName else Result[I * 2] := FEntries[I].Pattern;
    if FEntries[I].Listener <> nil then S := FEntries[I].Listener.ClassName
    else if FEntries[I].Subscriber <> nil then S := FEntries[I].Subscriber.ClassName + ' (subscriber)'
    else S := '(func)';
    if FEntries[I].Queued then S := S + ' (queue)';
    Result[I * 2 + 1] := S;
  end;
end;

{ ---------- dispatch ---------- }

destructor THeldEvent.Destroy;
begin
  if Target <> nil then Target.FHolder := nil;
  inherited Destroy;
end;

procedure THeldEvent.Run;
var
  E: TEvent;
begin
  E := Target;
  Target := nil;
  if E <> nil then
  begin
    E.FHolder := nil;
    Main.Run(E);
    Exit;
  end;
  if Data = '' then Exit;
  E := TEvent(Cls.Create);
  RestoreObject(E, Data);
  Data := '';
  Main.Run(E);
end;

{ in the outermost scope of the thread: outlives the transaction }
function Hold(E: TEvent): THeldEvent;
var
  Root, Previous: TScope;
begin
  Root := Scope;
  while Root.Parent <> nil do Root := Root.Parent;
  Previous := SwitchScope(Root);
  try
    Result := THeldEvent.Create;
  finally
    SwitchScope(Previous);
  end;
  Result.Cls := TEventClass(E.ClassType);
  if E.FHolder <> nil then
  begin
    { the same object dispatched again before the commit: keeps a copy }
    Result.Data := SerializeObject(E);
    Exit;
  end;
  Result.Target := E;
  E.FHolder := Result;
end;

{ event already stored: now, or after the commit if it asks for that }
procedure Release(H: THeldEvent);
begin
  if (AfterCommitHook <> nil) and (H.Cls.GetInterfaceEntry(ShouldDispatchAfterCommit) <> nil) then AfterCommitHook(@H.Run)
  else H.Run;
end;

procedure TEventDispatcher.Dispatch(E: TEvent);
var
  D: PDeferred;
begin
  Scope;
  if IsFaking(E.ClassType) then
  begin
    Note(E);
    Exit;
  end;
  D := Deferring;
  if D <> nil then
  begin
    SetLength(D^.Items, Length(D^.Items) + 1);
    D^.Items[High(D^.Items)] := Hold(E);
    Exit;
  end;
  if (AfterCommitHook <> nil) and (E.GetInterfaceEntry(ShouldDispatchAfterCommit) <> nil) then Release(Hold(E))
  else Run(E);
end;

procedure TEventDispatcher.Defer(Proc: TQueueMethod);
var
  D: TDeferred;
  I: Integer;
begin
  D.Items := nil;
  D.Outer := Deferring;
  Deferring := @D;
  try
    Proc();
  finally
    Deferring := D.Outer;
  end;
  for I := 0 to High(D.Items) do
    if D.Outer <> nil then
    begin
      SetLength(D.Outer^.Items, Length(D.Outer^.Items) + 1);
      D.Outer^.Items[High(D.Outer^.Items)] := D.Items[I];
    end
    else Release(D.Items[I]);
end;

procedure TEventDispatcher.Run(E: TEvent);
var
  I: Integer;
  L: ^TListenerEntry;
  M: TMethod;
begin
  E.FStopped := False;
  for I := 0 to High(FEntries) do
  begin
    L := @FEntries[I];
    if not Matches(L^, E.ClassType) then Continue;
    if L^.Queued then Enqueue(L^, E)
    else if L^.Listener <> nil then TListenerBase(Container.MakeClass(L^.Listener)).DoHandle(E)
    else if L^.Proc <> nil then L^.Proc(E)
    else
    begin
      M.Code := L^.Method;
      M.Data := Container.MakeClass(L^.Subscriber);
      TPlainMethod(M)(E);
    end;
    if E.FStopped then Exit;
  end;
end;

procedure TEventDispatcher.Enqueue(const L: TListenerEntry; E: TEvent);
var
  X: TListenerBase;
  J: TCallQueuedListener;
begin
  X := TListenerBase(Container.MakeClass(L.Listener));
  if not X.DoShouldQueue(E) then Exit;
  if LookupType(E.ClassName) <> E.ClassType then
    raise EEvent.CreateFmt('%s goes to the queue with %s: register it with RegisterEvent([%0:s])', [E.ClassName, L.Listener.ClassName]);
  J := TCallQueuedListener.Create;
  J.CopyOptions(X);
  J.CopyMarks(L.Listener);
  if L.AfterCommit then J.CommitMode := cmAfter;
  J.DelaySeconds := X.DoDelay(E);
  J.FListenerName := L.Listener.ClassName;
  J.FEventName := E.ClassName;
  J.FData := SerializeObject(E);
  J.FUnique := X.DoUniqueId(E);
  J.Dispatch;
end;

{ ---------- on the queue ---------- }

procedure TCallQueuedListener.Load;
var
  C: TClass;
begin
  if FListener <> nil then Exit;
  C := FindType(FListenerName);
  if not C.InheritsFrom(TListenerBase) then raise EEvent.Create(FListenerName + ' is not a listener');
  FListener := TListenerBase(Container.MakeClass(C));
  C := FindType(FEventName);
  if not C.InheritsFrom(TEvent) then raise EEvent.Create(FEventName + ' is not an event');
  FEvent := TEvent(TEventClass(C).Create);
  RestoreObject(FEvent, FData);
  { Release, Fail, Attempts and Interrupted of the listener refer to this job }
  FListener.AttachTo(QueuedJob);
end;

function TCallQueuedListener.DisplayName: string;
begin
  Result := FListenerName;
end;

function TCallQueuedListener.UniqueId: string;
begin
  Result := FUnique;
end;

function TCallQueuedListener.Middleware: TJobMiddlewares;
begin
  Load;
  Result := FListener.DoMiddleware(FEvent);
end;

procedure TCallQueuedListener.Handle;
begin
  Load;
  FListener.DoHandle(FEvent);
end;

procedure TCallQueuedListener.Failed(E: Exception);
begin
  Load;
  FListener.DoFailed(FEvent, E);
end;

{ ---------- tests ---------- }

procedure Expect(Ok: Boolean; const Msg: string);
begin
  if not Ok then raise EAssertionFailed.Create(Msg);
end;

procedure TEventDispatcher.Fake;
begin
  Fake([]);
end;

procedure TEventDispatcher.Fake(const List: array of TEventClass);
var
  I: Integer;
begin
  Restore;
  SetLength(FFakeOnly, Length(List));
  for I := 0 to High(List) do FFakeOnly[I] := List[I];
  FFaking := True;
end;

procedure TEventDispatcher.Restore;
begin
  FFaking := False;
  FFakeOnly := nil;
  FSeen := nil;
  FSeenCount := 0;
end;

function TEventDispatcher.IsFaking(C: TClass): Boolean;
var
  I: Integer;
begin
  Result := FFaking;
  if not Result or (FFakeOnly = nil) then Exit;
  for I := 0 to High(FFakeOnly) do
    if C = TClass(FFakeOnly[I]) then Exit;
  Result := False;
end;

procedure TEventDispatcher.Note(E: TEvent);
var
  S: string;
begin
  { an event that only exists in memory does not need to be serializable }
  try
    S := SerializeObject(E);
  except
    on ESerializer do S := '{}';
  end;
  EnterCriticalSection(FLock);
  if FSeenCount = Length(FSeen) then SetLength(FSeen, FSeenCount * 2 + 8);
  FSeen[FSeenCount].Cls := TEventClass(E.ClassType);
  FSeen[FSeenCount].Data := S;
  Inc(FSeenCount);
  LeaveCriticalSection(FLock);
end;

function TEventDispatcher.Matching(C: TEventClass): Integer;
var
  I: Integer;
begin
  Expect(FFaking, 'Call Event.Fake first');
  Result := 0;
  for I := 0 to FSeenCount - 1 do
    if FSeen[I].Cls = C then Inc(Result);
end;

procedure TEventDispatcher.AssertDispatched(C: TEventClass; Times: Integer);
begin
  if Times >= 0 then AssertDispatchedTimes(C, Times)
  else Expect(Matching(C) > 0, C.ClassName + ' was not dispatched');
end;

procedure TEventDispatcher.AssertDispatched(C: TEventClass; const Values: array of TJsonValue);
var
  I: Integer;
begin
  AssertDispatched(C);
  for I := 0 to FSeenCount - 1 do
    if (FSeen[I].Cls = C) and DataMatches(FSeen[I].Data, Values) then Exit;
  Expect(False, C.ClassName + ' was dispatched, but not with these values');
end;

procedure TEventDispatcher.AssertDispatchedTimes(C: TEventClass; Times: Integer);
var
  N: Integer;
begin
  N := Matching(C);
  Expect(N = Times, Format('%s was dispatched %d time(s), not %d', [C.ClassName, N, Times]));
end;

procedure TEventDispatcher.AssertNotDispatched(C: TEventClass);
begin
  AssertDispatchedTimes(C, 0);
end;

procedure TEventDispatcher.AssertNothingDispatched;
begin
  Expect(FFaking, 'Call Event.Fake first');
  Expect(FSeenCount = 0, Format('%d event(s) dispatched', [FSeenCount]));
end;

procedure TEventDispatcher.AssertListening(E: TEventClass; L: TListenerClass);
var
  I: Integer;
begin
  for I := 0 to High(FEntries) do
    if (FEntries[I].Listener = L) and (FEntries[I].Event = E) then Exit;
  Expect(False, L.ClassName + ' does not listen to ' + E.ClassName);
end;

{ ---------- queue events ---------- }

const
  JobEvents: array[TQueueEvent] of TEventClass = (TJobProcessing, TJobProcessed, TJobExceptionOccurred, TJobReleased,
    TJobFailed, TJobTimedOut);

procedure OnQueue(Kind: TQueueEvent; Job: TQueuedJob; E: Exception);
var
  X: TJobEvent;
begin
  if not Main.HasListeners(JobEvents[Kind]) then Exit;
  X := TJobEvent(JobEvents[Kind].Create);
  X.Job := Job;
  X.Error := E;
  Main.Dispatch(X);
end;

procedure OnQueueBusy(const ConnectionName, QueueName: string; Size: Int64);
var
  X: TQueueBusy;
begin
  X := TQueueBusy.Create;
  X.FConnection := ConnectionName;
  X.FQueue := QueueName;
  X.FSize := Size;
  Main.Dispatch(X);
end;

function TEventListCommand.Signature: string;
begin
  Result := 'event:list {--event= : Only events with this text in the name}';
end;

function TEventListCommand.Description: string;
begin
  Result := 'List the events and their listeners';
end;

function TEventListCommand.Handle: Integer;
var
  L, Cells: TStringArray;
  I: Integer;
begin
  L := Main.Describe;
  Cells := nil;
  for I := 0 to High(L) div 2 do
    if (Option('event') = '') or (Pos(LowerCase(Option('event')), LowerCase(L[I * 2])) > 0) then
    begin
      SetLength(Cells, Length(Cells) + 2);
      Cells[High(Cells) - 1] := L[I * 2];
      Cells[High(Cells)] := L[I * 2 + 1];
    end;
  if Cells = nil then Info('No events registered') else Table(['Event', 'Listener'], Cells);
  Result := 0;
end;

initialization
  Cli.Add(TEventListCommand);
  Main := TEventDispatcher.Create;
  QueueEventHook := @OnQueue;
  QueueBusyHook := @OnQueueBusy;
  RegisterJob([TCallQueuedListener]);
  RegisterEvent([TQueueBusy]);

finalization
  QueueEventHook := nil;
  QueueBusyHook := nil;
  FreeAndNil(Main);

end.
