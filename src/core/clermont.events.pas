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
    procedure Add(const ListenerEntry: TListenerEntry);
    function IsFaking(ClassRef: TClass): Boolean;
    procedure Note(Event: TEvent);
    procedure Run(Event: TEvent);
    procedure Enqueue(const ListenerEntry: TListenerEntry; Event: TEvent);
    function Matching(Event: TEventClass): Integer;
  public
    constructor Create;
    destructor Destroy; override;

    { ---- registration, at boot. A listener for a class also hears its descendants ---- }
    procedure Listen(Listener: TListenerClass); overload;
    procedure Listen(Event: TEventClass; Listener: TListenerClass); overload;
    procedure Listen(Event: TEventClass; Proc: TEventProc); overload;
    { 'TOrder*' }
    procedure Listen(const Pattern: string; Proc: TEventProc); overload;
    { Event.Listen<TOrderCreated, TSendEmail> }
    generic procedure Listen<TE, TL>; overload;
    { method of a TSubscriber }
    generic procedure Listen<TE>(Method: specialize TEventMethod<TE>); overload;
    procedure ListenMethod(Event: TEventClass; const Method: TMethod);
    procedure Subscribe(Subscriber: TSubscriberClass);
    { removes all listeners of the event }
    procedure Forget(Event: TEventClass);
    function HasListeners(Event: TEventClass): Boolean;
    { current registrations, and restoring them: used by Clermont.Testing between tests }
    function Snapshot: TListenerEntries;
    procedure RestoreListeners(const List: TListenerEntries);

    { ---- dispatch ---- }
    procedure Dispatch(Event: TEvent); reintroduce;
    { Everything dispatched inside Proc waits for Proc to finish; an exception discards it }
    procedure Defer(Proc: TQueueMethod);

    { ---- tests: records instead of calling the listeners; List = only these events ---- }
    procedure Fake; overload;
    procedure Fake(const List: array of TEventClass); overload;
    procedure Restore;
    procedure AssertDispatched(Event: TEventClass; Times: Integer = -1); overload;
    { AssertDispatched(TOrderCreated, ['Number', 5]) }
    procedure AssertDispatched(Event: TEventClass; const Values: array of TJsonValue); overload;
    procedure AssertDispatchedTimes(Event: TEventClass; Times: Integer);
    procedure AssertNotDispatched(Event: TEventClass);
    procedure AssertNothingDispatched;
    procedure AssertListening(Event: TEventClass; Listener: TListenerClass);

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
  HeldEvent: THeldEvent;
begin
  HeldEvent := THeldEvent(FHolder);
  if HeldEvent <> nil then
  begin
    FHolder := nil;
    HeldEvent.Target := nil;
    try
      HeldEvent.Data := SerializeObject(Self);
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
procedure TEventDispatcher.Add(const ListenerEntry: TListenerEntry);
var
  I: Integer;
  Entries: ^TListenerEntry;
begin
  for I := 0 to High(FEntries) do
  begin
    Entries := @FEntries[I];
    if (Entries^.Event = ListenerEntry.Event) and (Entries^.Pattern = ListenerEntry.Pattern) and (Entries^.Listener = ListenerEntry.Listener) and (Entries^.Proc = ListenerEntry.Proc) and
      (Entries^.Subscriber = ListenerEntry.Subscriber) and (Entries^.Method = ListenerEntry.Method) then Exit;
  end;
  SetLength(FEntries, Length(FEntries) + 1);
  FEntries[High(FEntries)] := ListenerEntry;
end;

procedure TEventDispatcher.Listen(Listener: TListenerClass);
begin
  Listen(Listener.EventClass, Listener);
end;

procedure TEventDispatcher.Listen(Event: TEventClass; Listener: TListenerClass);
var
  ListenerEntry: TListenerEntry;
begin
  if not Event.InheritsFrom(Listener.EventClass) then
    raise EEvent.CreateFmt('%s expects %s, not %s', [Listener.ClassName, Listener.EventClass.ClassName, Event.ClassName]);
  ListenerEntry := Default(TListenerEntry);
  ListenerEntry.Event := Event;
  ListenerEntry.Listener := Listener;
  ListenerEntry.AfterCommit := Listener.GetInterfaceEntry(ShouldQueueAfterCommit) <> nil;
  ListenerEntry.Queued := ListenerEntry.AfterCommit or (Listener.GetInterfaceEntry(ShouldQueue) <> nil);
  if ListenerEntry.Queued then RegisterTypes([Event, Listener]);
  Add(ListenerEntry);
end;

procedure TEventDispatcher.Listen(Event: TEventClass; Proc: TEventProc);
var
  ListenerEntry: TListenerEntry;
begin
  ListenerEntry := Default(TListenerEntry);
  ListenerEntry.Event := Event;
  ListenerEntry.Proc := Proc;
  Add(ListenerEntry);
end;

procedure TEventDispatcher.Listen(const Pattern: string; Proc: TEventProc);
var
  ListenerEntry: TListenerEntry;
begin
  ListenerEntry := Default(TListenerEntry);
  ListenerEntry.Pattern := Pattern;
  ListenerEntry.Proc := Proc;
  Add(ListenerEntry);
end;

generic procedure TEventDispatcher.Listen<TE, TL>;
begin
  Listen(TEventClass(TE), TListenerClass(TL));
end;

generic procedure TEventDispatcher.Listen<TE>(Method: specialize TEventMethod<TE>);
begin
  ListenMethod(TEventClass(TE), TMethod(Method));
end;

procedure TEventDispatcher.ListenMethod(Event: TEventClass; const Method: TMethod);
var
  ListenerEntry: TListenerEntry;
begin
  if (Method.Data = nil) or not (TObject(Method.Data) is TInjectable) then
    raise EEvent.Create('A listener method must belong to a TSubscriber');
  ListenerEntry := Default(TListenerEntry);
  ListenerEntry.Event := Event;
  { stores the class, not the object: each event uses a new one }
  ListenerEntry.Subscriber := TInjectableClass(TObject(Method.Data).ClassType);
  ListenerEntry.Method := Method.Code;
  Add(ListenerEntry);
end;

procedure TEventDispatcher.Subscribe(Subscriber: TSubscriberClass);
var
  NewSubscriber: TSubscriber;
  Previous: TScope;
begin
  Previous := SwitchScope(nil);
  try
    NewSubscriber := TSubscriber(Subscriber.Create);
    try
      NewSubscriber.Subscribe(Self);
    finally
      NewSubscriber.Free;
    end;
  finally
    SwitchScope(Previous);
  end;
end;

procedure TEventDispatcher.Forget(Event: TEventClass);
var
  I, Count: Integer;
begin
  Count := 0;
  for I := 0 to High(FEntries) do
    if FEntries[I].Event <> Event then
    begin
      FEntries[Count] := FEntries[I];
      Inc(Count);
    end;
  SetLength(FEntries, Count);
end;

function Matches(const ListenerEntry: TListenerEntry; ClassRef: TClass): Boolean;
begin
  if ListenerEntry.Event <> nil then Result := ClassRef.InheritsFrom(ListenerEntry.Event)
  else Result := Str.Matches(ListenerEntry.Pattern, ClassRef.ClassName);
end;

function TEventDispatcher.HasListeners(Event: TEventClass): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(FEntries) do
    if Matches(FEntries[I], Event) then Exit(True);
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
  Text: string;
begin
  Result := nil;
  SetLength(Result, Length(FEntries) * 2);
  for I := 0 to High(FEntries) do
  begin
    if FEntries[I].Event <> nil then Result[I * 2] := FEntries[I].Event.ClassName else Result[I * 2] := FEntries[I].Pattern;
    if FEntries[I].Listener <> nil then Text := FEntries[I].Listener.ClassName
    else if FEntries[I].Subscriber <> nil then Text := FEntries[I].Subscriber.ClassName + ' (subscriber)'
    else Text := '(func)';
    if FEntries[I].Queued then Text := Text + ' (queue)';
    Result[I * 2 + 1] := Text;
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
  Event: TEvent;
begin
  Event := Target;
  Target := nil;
  if Event <> nil then
  begin
    Event.FHolder := nil;
    Main.Run(Event);
    Exit;
  end;
  if Data = '' then Exit;
  Event := TEvent(Cls.Create);
  RestoreObject(Event, Data);
  Data := '';
  Main.Run(Event);
end;

{ in the outermost scope of the thread: outlives the transaction }
function Hold(Event: TEvent): THeldEvent;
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
  Result.Cls := TEventClass(Event.ClassType);
  if Event.FHolder <> nil then
  begin
    { the same object dispatched again before the commit: keeps a copy }
    Result.Data := SerializeObject(Event);
    Exit;
  end;
  Result.Target := Event;
  Event.FHolder := Result;
end;

{ event already stored: now, or after the commit if it asks for that }
procedure Release(HeldEvent: THeldEvent);
begin
  if (AfterCommitHook <> nil) and (HeldEvent.Cls.GetInterfaceEntry(ShouldDispatchAfterCommit) <> nil) then AfterCommitHook(@HeldEvent.Run)
  else HeldEvent.Run;
end;

procedure TEventDispatcher.Dispatch(Event: TEvent);
var
  Deferred: PDeferred;
begin
  Scope;
  if IsFaking(Event.ClassType) then
  begin
    Note(Event);
    Exit;
  end;
  Deferred := Deferring;
  if Deferred <> nil then
  begin
    SetLength(Deferred^.Items, Length(Deferred^.Items) + 1);
    Deferred^.Items[High(Deferred^.Items)] := Hold(Event);
    Exit;
  end;
  if (AfterCommitHook <> nil) and (Event.GetInterfaceEntry(ShouldDispatchAfterCommit) <> nil) then Release(Hold(Event))
  else Run(Event);
end;

procedure TEventDispatcher.Defer(Proc: TQueueMethod);
var
  Deferred: TDeferred;
  I: Integer;
begin
  Deferred.Items := nil;
  Deferred.Outer := Deferring;
  Deferring := @Deferred;
  try
    Proc();
  finally
    Deferring := Deferred.Outer;
  end;
  for I := 0 to High(Deferred.Items) do
    if Deferred.Outer <> nil then
    begin
      SetLength(Deferred.Outer^.Items, Length(Deferred.Outer^.Items) + 1);
      Deferred.Outer^.Items[High(Deferred.Outer^.Items)] := Deferred.Items[I];
    end
    else Release(Deferred.Items[I]);
end;

procedure TEventDispatcher.Run(Event: TEvent);
var
  I: Integer;
  Entries: ^TListenerEntry;
  Method: TMethod;
begin
  Event.FStopped := False;
  for I := 0 to High(FEntries) do
  begin
    Entries := @FEntries[I];
    if not Matches(Entries^, Event.ClassType) then Continue;
    if Entries^.Queued then Enqueue(Entries^, Event)
    else if Entries^.Listener <> nil then TListenerBase(Container.MakeClass(Entries^.Listener)).DoHandle(Event)
    else if Entries^.Proc <> nil then Entries^.Proc(Event)
    else
    begin
      Method.Code := Entries^.Method;
      Method.Data := Container.MakeClass(Entries^.Subscriber);
      TPlainMethod(Method)(Event);
    end;
    if Event.FStopped then Exit;
  end;
end;

procedure TEventDispatcher.Enqueue(const ListenerEntry: TListenerEntry; Event: TEvent);
var
  Listener: TListenerBase;
  QueuedListener: TCallQueuedListener;
begin
  Listener := TListenerBase(Container.MakeClass(ListenerEntry.Listener));
  if not Listener.DoShouldQueue(Event) then Exit;
  if LookupType(Event.ClassName) <> Event.ClassType then
    raise EEvent.CreateFmt('%s goes to the queue with %s: register it with RegisterEvent([%0:s])', [Event.ClassName, ListenerEntry.Listener.ClassName]);
  QueuedListener := TCallQueuedListener.Create;
  QueuedListener.CopyOptions(Listener);
  QueuedListener.CopyMarks(ListenerEntry.Listener);
  if ListenerEntry.AfterCommit then QueuedListener.CommitMode := cmAfter;
  QueuedListener.DelaySeconds := Listener.DoDelay(Event);
  QueuedListener.FListenerName := ListenerEntry.Listener.ClassName;
  QueuedListener.FEventName := Event.ClassName;
  QueuedListener.FData := SerializeObject(Event);
  QueuedListener.FUnique := Listener.DoUniqueId(Event);
  QueuedListener.Dispatch;
end;

{ ---------- on the queue ---------- }

procedure TCallQueuedListener.Load;
var
  ClassRef: TClass;
begin
  if FListener <> nil then Exit;
  ClassRef := FindType(FListenerName);
  if not ClassRef.InheritsFrom(TListenerBase) then raise EEvent.Create(FListenerName + ' is not a listener');
  FListener := TListenerBase(Container.MakeClass(ClassRef));
  ClassRef := FindType(FEventName);
  if not ClassRef.InheritsFrom(TEvent) then raise EEvent.Create(FEventName + ' is not an event');
  FEvent := TEvent(TEventClass(ClassRef).Create);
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

function TEventDispatcher.IsFaking(ClassRef: TClass): Boolean;
var
  I: Integer;
begin
  Result := FFaking;
  if not Result or (FFakeOnly = nil) then Exit;
  for I := 0 to High(FFakeOnly) do
    if ClassRef = TClass(FFakeOnly[I]) then Exit;
  Result := False;
end;

procedure TEventDispatcher.Note(Event: TEvent);
var
  Data: string;
begin
  { an event that only exists in memory does not need to be serializable }
  try
    Data := SerializeObject(Event);
  except
    on ESerializer do Data := '{}';
  end;
  EnterCriticalSection(FLock);
  if FSeenCount = Length(FSeen) then SetLength(FSeen, FSeenCount * 2 + 8);
  FSeen[FSeenCount].Cls := TEventClass(Event.ClassType);
  FSeen[FSeenCount].Data := Data;
  Inc(FSeenCount);
  LeaveCriticalSection(FLock);
end;

function TEventDispatcher.Matching(Event: TEventClass): Integer;
var
  I: Integer;
begin
  Expect(FFaking, 'Call Event.Fake first');
  Result := 0;
  for I := 0 to FSeenCount - 1 do
    if FSeen[I].Cls = Event then Inc(Result);
end;

procedure TEventDispatcher.AssertDispatched(Event: TEventClass; Times: Integer);
begin
  if Times >= 0 then AssertDispatchedTimes(Event, Times)
  else Expect(Matching(Event) > 0, Event.ClassName + ' was not dispatched');
end;

procedure TEventDispatcher.AssertDispatched(Event: TEventClass; const Values: array of TJsonValue);
var
  I: Integer;
begin
  AssertDispatched(Event);
  for I := 0 to FSeenCount - 1 do
    if (FSeen[I].Cls = Event) and DataMatches(FSeen[I].Data, Values) then Exit;
  Expect(False, Event.ClassName + ' was dispatched, but not with these values');
end;

procedure TEventDispatcher.AssertDispatchedTimes(Event: TEventClass; Times: Integer);
var
  Count: Integer;
begin
  Count := Matching(Event);
  Expect(Count = Times, Format('%s was dispatched %d time(s), not %d', [Event.ClassName, Count, Times]));
end;

procedure TEventDispatcher.AssertNotDispatched(Event: TEventClass);
begin
  AssertDispatchedTimes(Event, 0);
end;

procedure TEventDispatcher.AssertNothingDispatched;
begin
  Expect(FFaking, 'Call Event.Fake first');
  Expect(FSeenCount = 0, Format('%d event(s) dispatched', [FSeenCount]));
end;

procedure TEventDispatcher.AssertListening(Event: TEventClass; Listener: TListenerClass);
var
  I: Integer;
begin
  for I := 0 to High(FEntries) do
    if (FEntries[I].Listener = Listener) and (FEntries[I].Event = Event) then Exit;
  Expect(False, Listener.ClassName + ' does not listen to ' + Event.ClassName);
end;

{ ---------- queue events ---------- }

const
  JobEvents: array[TQueueEvent] of TEventClass = (TJobProcessing, TJobProcessed, TJobExceptionOccurred, TJobReleased,
    TJobFailed, TJobTimedOut);

procedure OnQueue(Kind: TQueueEvent; Job: TQueuedJob; E: Exception);
var
  JobEvent: TJobEvent;
begin
  if not Main.HasListeners(JobEvents[Kind]) then Exit;
  JobEvent := TJobEvent(JobEvents[Kind].Create);
  JobEvent.Job := Job;
  JobEvent.Error := E;
  Main.Dispatch(JobEvent);
end;

procedure OnQueueBusy(const ConnectionName, QueueName: string; Size: Int64);
var
  Busy: TQueueBusy;
begin
  Busy := TQueueBusy.Create;
  Busy.FConnection := ConnectionName;
  Busy.FQueue := QueueName;
  Busy.FSize := Size;
  Main.Dispatch(Busy);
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
  Items, Cells: TStringArray;
  I: Integer;
begin
  Items := Main.Describe;
  Cells := nil;
  for I := 0 to High(Items) div 2 do
    if (Option('event') = '') or (Pos(LowerCase(Option('event')), LowerCase(Items[I * 2])) > 0) then
    begin
      SetLength(Cells, Length(Cells) + 2);
      Cells[High(Cells) - 1] := Items[I * 2];
      Cells[High(Cells)] := Items[I * 2 + 1];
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
