{ Events and listeners. Needs DB_* with DB_DATABASE=fw_queue* (deletes jobs and failed_jobs). }
program test_events;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring,{$endif}
  SysUtils, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Container, Clermont.Config, Clermont.App, Clermont.Console, Clermont.Db, Clermont.Db.MySql, Clermont.Schema, Clermont.Cache,
  Clermont.Serializer, Clermont.Queue, Clermont.Queue.Database, Clermont.Queue.Worker, Clermont.Queue.Middleware, Clermont.Queue.Commands, Clermont.Events, Clermont.Auth.Core, Clermont.Auth.Events, Clermont.Exceptions, InfraKit;

type
  TOrderCreated = class(TEvent)
  private
    FNumber: Integer;
    FTotal: Currency;
  public
    constructor Create(ANumber: Integer; ATotal: Currency = 0); reintroduce; overload;
  published
    property Number: Integer read FNumber write FNumber;
    property Total: Currency read FTotal write FTotal;
  end;
  TOrderVip = class(TOrderCreated) end;
  TOrderPaid = class(TOrderCreated, ShouldDispatchAfterCommit) end;
  TOther = class(TEvent) end;

  TCounter = class(TService)
  public
    procedure Sum(const Text: string);
  end;

  TNote = class(TListener<TOrderCreated>)
  private
    FCounter: TCounter;
  public
    procedure Handle(Event: TOrderCreated); override;
  published
    property Counter: TCounter read FCounter write FCounter;
  end;
  TStop = class(TListener<TOrderCreated>)
  public
    procedure Handle(Event: TOrderCreated); override;
  end;
  TAfter = class(TListener<TOrderCreated>)
  public
    procedure Handle(Event: TOrderCreated); override;
  end;
  TPaid = class(TListener<TOrderPaid>)
  public
    procedure Handle(Event: TOrderPaid); override;
  end;

  { queued, with everything that can be configured }
  TQueued = class(TListener<TOrderCreated>, ShouldQueue)
  private
    FCounter: TCounter;
  public
    procedure Configure; override;
    function ShouldBeQueued(Event: TOrderCreated): Boolean; override;
    function WithDelay(Event: TOrderCreated): Int64; override;
    function Middleware(Event: TOrderCreated): TJobMiddlewares; override;
    procedure Handle(Event: TOrderCreated); override;
    procedure Failed(Event: TOrderCreated; E: Exception); override;
  published
    property Counter: TCounter read FCounter write FCounter;
  end;
  TUniqueListener = class(TListener<TOther>, ShouldQueueAfterCommit, ShouldBeUnique)
  public
    procedure Handle(Event: TOther); override;
    function UniqueId(Event: TOther): string; override;
  end;

  TMySubscriber = class(TSubscriber)
  private
    FCounter: TCounter;
  public
    procedure Subscribe(Events: TEventDispatcher); override;
    procedure OnCreate(Event: TOrderVip);
    procedure ToTheOther(Event: TOther);
  published
    property Counter: TCounter read FCounter write FCounter;
  end;

  TDeferrer = class
    procedure Run;
    procedure Breaks;
  end;

var
  Journal: string;
  Lock: TRTLCriticalSection;

procedure Note(const Text: string);
begin
  EnterCriticalSection(Lock);
  Journal := Journal + Text + ' ';
  LeaveCriticalSection(Lock);
end;

function Le: string;
begin
  Result := Trim(Journal);
  Journal := '';
end;

constructor TOrderCreated.Create(ANumber: Integer; ATotal: Currency);
begin
  FNumber := ANumber;
  FTotal := ATotal;
end;

procedure TCounter.Sum(const Text: string);
begin
  Note(Text);
end;

procedure TNote.Handle(Event: TOrderCreated);
begin
  Counter.Sum('note' + IntToStr(Event.Number));
end;

procedure TStop.Handle(Event: TOrderCreated);
begin
  Note('stop');
  if Event.Number = 99 then Event.StopPropagation;
end;

procedure TAfter.Handle(Event: TOrderCreated);
begin
  Note('after');
end;

procedure TPaid.Handle(Event: TOrderPaid);
begin
  Note('paid' + IntToStr(Event.Number) + '=' + CurrToStr(Event.Total));
end;

procedure TQueued.Configure;
begin
  QueueName := 'listeners';
  Tries := 2;
end;

function TQueued.ShouldBeQueued(Event: TOrderCreated): Boolean;
begin
  Result := Event.Total > 0;
end;

function TQueued.WithDelay(Event: TOrderCreated): Int64;
begin
  if Event.Number = 60 then Result := 60 else Result := 0;
end;

function TQueued.Middleware(Event: TOrderCreated): TJobMiddlewares;
begin
  Result := [TSkip.When(Event.Number = 13)];
end;

procedure TQueued.Handle(Event: TOrderCreated);
begin
  Counter.Sum('queue' + IntToStr(Event.Number) + '/' + IntToStr(Attempts) + '/' + Event.ClassName);
  if Event.Number = 7 then raise Exception.Create('seven');
  if (Event.Number = 8) and (Attempts = 1) then Release;
end;

procedure TQueued.Failed(Event: TOrderCreated; E: Exception);
begin
  Note('failed' + IntToStr(Event.Number) + ':' + E.Message);
end;

procedure TUniqueListener.Handle(Event: TOther);
begin
  Note('unique');
end;

function TUniqueListener.UniqueId(Event: TOther): string;
begin
  Result := 'x';
end;

procedure TMySubscriber.Subscribe(Events: TEventDispatcher);
begin
  Events.Listen<TOrderVip>(OnCreate);
  Events.Listen<TOther>(ToTheOther);
end;

procedure TMySubscriber.OnCreate(Event: TOrderVip);
begin
  Counter.Sum('vip' + IntToStr(Event.Number));
end;

procedure TMySubscriber.ToTheOther(Event: TOther);
begin
  Counter.Sum('other');
end;

procedure Func(Event: TEvent);
begin
  Note('func');
end;

procedure Wildcard(Event: TEvent);
begin
  Note('*' + Event.ClassName);
end;

procedure FromQueue(Event: TEvent);
begin
  Note(Event.ClassName + ':' + TJobEvent(Event).Job.Name);
end;

procedure Access(Event: TEvent);
begin
  Note(Event.ClassName + ':' + TAuthenticationEvent(Event).Guard);
end;

procedure Full(Event: TEvent);
begin
  Note('full' + IntToStr(TQueueBusy(Event).Size));
end;

procedure TDeferrer.Run;
begin
  TOrderCreated.Create(1).Dispatch;
  Note('inside');
end;

procedure TDeferrer.Breaks;
begin
  TOrderCreated.Create(1).Dispatch;
  raise EAbort.Create('x');
end;

procedure Reset;
begin
  Event.Forget(TOrderCreated);
  Event.Forget(TOrderVip);
  Event.Forget(TOther);
  Le;
end;

procedure PWrong;
begin
  Event.Listen(TOther, TNote);
end;

procedure PNotFired;
begin
  Event.AssertDispatched(TOther);
end;

procedure PRecord;
begin
  TOrderVip.Create(1, 5).Dispatch;
end;

procedure Work;
var
  WorkerOptions: TWorkerOptions;
begin
  WorkerOptions := DefaultWorkerOptions;
  WorkerOptions.Queues := SplitList('listeners,default');
  WorkerOptions.StopWhenEmpty := True;
  WorkerOptions.Quiet := True;
  RunWorker(WorkerOptions);
end;

procedure Tables;
var
  Table: TBlueprint;
begin
  Schema.DropIfExists('jobs');
  Schema.DropIfExists('failed_jobs');
  Table := Schema.Create('jobs');
  Table.Id;
  Table.Str('queue').Index;
  Table.LongText('payload');
  Table.UnsignedSmallInteger('attempts');
  Table.UnsignedInteger('reserved_at').Nullable;
  Table.UnsignedInteger('available_at');
  Table.UnsignedInteger('created_at');
  Table := Schema.Create('failed_jobs');
  Table.Id;
  Table.Str('uuid').Unique;
  Table.Str('connection');
  Table.Str('queue');
  Table.LongText('payload');
  Table.LongText('exception');
  Table.Timestamp('failed_at').UseCurrent;
end;

procedure InParallel(Index: Integer);
var
  I: Integer;
begin
  for I := 1 to 500 do TOrderCreated.Create(1).Dispatch;
end;

procedure Silence(const Level, Msg: string);
begin
end;

procedure Check;
var
  Deferrer: TDeferrer;
  OrderPaid: TOrderPaid;
  Tx: TTransaction;
  Text: string;
begin
  Event.Listen(TNote);
  Event.Listen<TOrderCreated, TStop>;
  Event.Listen(TOrderCreated, TAfter);
  Event.Listen(TOrderCreated, Func);
  Event.Listen(TNote);
  TOrderCreated.Create(5).Dispatch;
  Same(Le, 'note5 stop after func', 'listeners in order, with injection; a repeated registration counts once');
  Event.Dispatch(TOrderCreated.Create(99));
  Same(Le, 'note99 stop', 'StopPropagation');
  TOrderVip.Create(6).Dispatch;
  Same(Le, 'note6 stop after func', 'listener of the parent class hears the descendant');
  TOrderCreated.Create(1).DispatchIf(False);
  TOrderCreated.Create(1).DispatchUnless(True);
  Same(Le, '', 'DispatchIf and DispatchUnless');
  Raises(PWrong, EEvent, 'listener attached to the wrong event');
  Event.AssertListening(TOrderCreated, TNote);
  Cli.Call('event:list', [], Text);
  Ok((Pos('TOrderCreated', Text) > 0) and (Pos('TAfter', Text) > 0), 'event:list');

  Reset;
  Event.Subscribe(TMySubscriber);
  Event.Listen('TOrder*', Wildcard);
  TOrderVip.Create(3).Dispatch;
  TOther.Create.Dispatch;
  Same(Le, 'vip3 *TOrderVip other', 'subscriber and wildcard');

  Reset;
  Event.Listen(TNote);
  Deferrer := TDeferrer.Create;
  Event.Defer(Deferrer.Run);
  Same(Le, 'inside *TOrderCreated note1', 'Defer');
  try
    Event.Defer(Deferrer.Breaks);
  except
    on EAbort do ;
  end;
  Deferrer.Free;
  Same(Le, '', 'Defer with an exception discards');

  { after the commit }
  Event.Listen(TPaid);
  Event.Forget(TOrderCreated);
  BeginScope;
  Tx := Db.BeginTransaction;
  TOrderPaid.Create(1, 2.5).Dispatch;
  Same(Le, '', 'ShouldDispatchAfterCommit waits');
  Tx.Commit;
  Same(Le, '*TOrderPaid paid1=2.5', 'and fires on commit');
  Tx := Db.BeginTransaction;
  BeginScope;
  TOrderPaid.Create(2, 7).Dispatch;
  EndScope;
  Tx.Commit;
  Same(Le, '*TOrderPaid paid2=7', 'even if the scope of the event is already over');
  Tx := Db.BeginTransaction;
  OrderPaid := TOrderPaid.Create(5);
  OrderPaid.Dispatch;
  OrderPaid.Number := 6;
  OrderPaid.Dispatch;
  Tx.Commit;
  Same(Le, '*TOrderPaid paid6=0 *TOrderPaid paid6=0', 'the same event dispatched twice before the commit');
  Tx := Db.BeginTransaction;
  TOrderPaid.Create(3).Dispatch;
  Tx.Rollback;
  Same(Le, '', 'rollback discards');
  TOrderPaid.Create(4).Dispatch;
  Same(Le, '*TOrderPaid paid4=0', 'without a transaction, right away');
  EndScope;

  { on the queue }
  RegisterListener([TQueued]);
  TOrderCreated.Create(1, 0).Dispatch;
  SameInt(Queue.Size('listeners'), 0, 'ShouldBeQueued = False does not queue');
  TOrderCreated.Create(1, 5).Dispatch;
  Ok((Queue.Size('listeners') = 1) and (Pos('queue1', Journal) = 0), 'ShouldQueue listener goes to its own queue');
  Raises(PRecord, EEvent, 'descendant event without RegisterEvent warns');
  RegisterEvent([TOrderVip]);
  TOrderVip.Create(2, 5).Dispatch;
  Le;
  Work;
  Same(Le, 'queue1/1/TOrderCreated queue2/1/TOrderVip', 'worker rebuilds the event and the listener');
  TOrderCreated.Create(7, 1).Dispatch;
  TOrderCreated.Create(8, 1).Dispatch;
  TOrderCreated.Create(13, 1).Dispatch;
  TOrderCreated.Create(60, 1).Dispatch;
  Le;
  Work;
  Same(Le, 'queue7/1/TOrderCreated queue8/1/TOrderCreated queue7/2/TOrderCreated failed7:seven queue8/2/TOrderCreated',
    'attempts, Failed, Release and middleware of the listener');
  SameInt(Queue.Connection.DelayedSize('listeners'), 1, 'WithDelay');

  Reset;
  RegisterListener([TUniqueListener]);
  BeginScope;
  Tx := Db.BeginTransaction;
  TOther.Create.Dispatch;
  TOther.Create.Dispatch;
  SameInt(Queue.Size, 0, 'ShouldQueueAfterCommit waits');
  Tx.Commit;
  EndScope;
  SameInt(Queue.Size, 1, 'unique listener goes in once');
  Work;
  Same(Le, 'unique', 'and runs');

  { framework events }
  Event.Listen(TJobProcessed, FromQueue);
  Event.Listen(TQueueBusy, Full);
  TOther.Create.Dispatch;
  Work;
  Same(Le, 'unique TJobProcessed:TUniqueListener', 'TJobProcessed');
  Cli.Call('queue:monitor', ['database:listeners', '--max=1'], Text);
  Same(Le, 'full1', 'TQueueBusy');

  Event.Listen(TAuthenticationEvent, Access);
  AuthEventHook(aeLockout, nil, 'api');
  Same(Le, 'TLockout:api', 'authentication events');

  { fake }
  Event.Fake;
  TOrderCreated.Create(5, 2).Dispatch;
  TOrderCreated.Create(6).Dispatch;
  Same(Le, '', 'Event.Fake calls nobody');
  Event.AssertDispatched(TOrderCreated);
  Event.AssertDispatched(TOrderCreated, ['Number', 6]);
  Event.AssertDispatchedTimes(TOrderCreated, 2);
  Event.AssertNotDispatched(TOrderVip);
  Raises(PNotFired, EAssertionFailed, 'AssertDispatched fails when it should');
  Event.Fake([TOther]);
  Event.Listen(TNote);
  TOrderCreated.Create(5).Dispatch;
  TOther.Create.Dispatch;
  Event.AssertDispatched(TOther, 1);
  Same(Le, '*TOrderCreated note5', 'fake for some only');
  Event.Restore;
  Event.Fake;
  Event.AssertNothingDispatched;
  Event.Restore;

  Ok(InThreads(8, InParallel) and (Length(Le) = 4000 * Length('*TOrderCreated note1 ') - 1), '4000 events in 8 threads');
end;

begin
  InitCriticalSection(Lock);
  DefaultFormatSettings.DecimalSeparator := '.';
  Db.ConfigureFromEnv;
  Config.Put('queue.default', 'database');
  Cache.AddStore('file', TFileStore.Create(TempDir('events')));
  App.Boot;
  Cache.SetDefault('file');
  LogHook := Silence;
  BeginScope;
  if Copy(Db.Config.Database, 1, 8) <> 'fw_queue' then raise Exception.Create('Use DB_DATABASE=fw_queue');
  Tables;
  Check;
  EndScope;
  App.Shutdown;
  Finish;
  DoneCriticalSection(Lock);
end.
