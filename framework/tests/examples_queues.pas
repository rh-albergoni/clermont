{ Examples from docs/en/queues.md, events.md, scheduling.md and notifications.md: every line of the docs is here, compiled
  and run. Uses the sync connection and no database. }
program examples_queues;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring,{$endif}
  SysUtils, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Container, Clermont.Config, Clermont.App, Clermont.Console, Clermont.Cache, Clermont.RateLimiter, Clermont.Mail, Clermont.Serializer,
  Clermont.Queue, Clermont.Queue.Database, Clermont.Queue.Middleware, Clermont.Queue.Commands, Clermont.Events, Clermont.Schedule, Clermont.Notifications, InfraKit;

type
  TOrder = class(TBindable)
  private
    FId: Int64;
    FTotal: Currency;
  public
    function GetRouteKey: string; override;
    class function ResolveSoftDeletableRouteBinding(const Value, Field: string): TBindable; override;
  published
    property Id: Int64 read FId write FId;
    property Total: Currency read FTotal write FTotal;
  end;
  TUser = class(TOrder)
  private
    FEmail: string;
  published
    property Email: string read FEmail write FEmail;
  end;

  TInvoiceService = class(TService)
  public
    procedure Send(Order: TOrder);
  end;

  { queues.md }
  TSendInvoice = class(TJob)
  private
    FOrder: TOrder;
    FCopies: Integer;
    FInvoices: TInvoiceService;
  public
    constructor Create(AOrder: TOrder; ACopies: Integer = 1); reintroduce; overload;
    procedure Configure; override;
    procedure Handle; override;
    procedure Failed(E: Exception); override;
    function Middleware: TJobMiddlewares; override;
  published
    property Order: TOrder read FOrder write FOrder;        { data: only the key goes }
    property Copies: Integer read FCopies write FCopies;        { data }
    property Invoices: TInvoiceService read FInvoices write FInvoices;      { dependency: injected }
  end;

  TReindex = class(TJob, ShouldBeUnique, ShouldBeEncrypted)
  private
    FProductId: Int64;
  public
    procedure Configure; override;
    function UniqueId: string; override;
    procedure Handle; override;
  published
    property ProductId: Int64 read FProductId write FProductId;
  end;

  TImport = class(TJob)
  private
    FPart: Integer;
  public
    constructor Create(APart: Integer); reintroduce; overload;
    procedure Handle; override;
  published
    property Part: Integer read FPart write FPart;
  end;

  { events.md }
  TOrderCreated = class(TEvent)
  private
    FOrder: TOrder;
  public
    constructor Create(AOrder: TOrder); reintroduce; overload;
  published
    property Order: TOrder read FOrder write FOrder;
  end;
  TDeductStock = class(TListener<TOrderCreated>)
  public
    procedure Handle(Event: TOrderCreated); override;
  end;
  TNotifyCustomer = class(TListener<TOrderCreated>, ShouldQueue)
  public
    procedure Configure; override;
    function ShouldBeQueued(Event: TOrderCreated): Boolean; override;
    procedure Handle(Event: TOrderCreated); override;
  end;
  TOrderSubscriber = class(TSubscriber)
  public
    procedure Subscribe(Events: TEventDispatcher); override;
    procedure OnCreate(Event: TOrderCreated);
  end;

  { notifications.md }
  TOrderPaid = class(TNotification, ShouldQueue)
  private
    FNumber: Integer;
  public
    constructor Create(ANumber: Integer); reintroduce; overload;
    function Via(Notifiable: TObject): TStringArray; override;
    function ToMail(Notifiable: TObject): TMailable; override;
    function ToArray(Notifiable: TObject): TJson; override;
  published
    property Number: Integer read FNumber write FNumber;
  end;
  TSmsChannel = class(TNotificationChannel)
  public
    procedure Send(Notifiable: TObject; Message: TNotification); override;
  end;

var
  Journal: string;

procedure Note(const Text: string);
begin
  Journal := Journal + Text + ' ';
end;

function TOrder.GetRouteKey: string;
begin
  Result := IntToStr(FId);
end;

class function TOrder.ResolveSoftDeletableRouteBinding(const Value, Field: string): TBindable;
var
  Order: TOrder;
begin
  Order := TOrder(Self.Create);
  Order.Id := StrToInt(Value);
  Order.Total := 100;
  Result := Order;
end;

procedure TInvoiceService.Send(Order: TOrder);
begin
  Note('invoice' + IntToStr(Order.Id));
end;

constructor TSendInvoice.Create(AOrder: TOrder; ACopies: Integer);
begin
  FOrder := AOrder;
  FCopies := ACopies;
end;

procedure TSendInvoice.Configure;
begin
  QueueName := 'invoices';
  Tries := 5;
  Backoff := [10, 60, 300];
  Timeout := 30;
end;

procedure TSendInvoice.Handle;
begin
  Invoices.Send(Order);
end;

procedure TSendInvoice.Failed(E: Exception);
begin
  Note('failed');
end;

function TSendInvoice.Middleware: TJobMiddlewares;
begin
  Result := [TWithoutOverlapping.Create(IntToStr(Order.Id)).ReleaseAfter(60), TRateLimited.Create('tax')];
end;

procedure TReindex.Configure;
begin
  UniqueFor := 3600;
end;

function TReindex.UniqueId: string;
begin
  Result := IntToStr(ProductId);
end;

procedure TReindex.Handle;
begin
end;

constructor TImport.Create(APart: Integer);
begin
  FPart := APart;
end;

procedure TImport.Handle;
begin
  if Interrupted then
  begin
    Release;
    Exit;
  end;
  Note('part' + IntToStr(Part));
end;

constructor TOrderCreated.Create(AOrder: TOrder);
begin
  FOrder := AOrder;
end;

procedure TDeductStock.Handle(Event: TOrderCreated);
begin
  Note('stock');
  if Event.Order.Total = 0 then Event.StopPropagation;
end;

procedure TNotifyCustomer.Configure;
begin
  QueueName := 'notices';
  Tries := 3;
end;

function TNotifyCustomer.ShouldBeQueued(Event: TOrderCreated): Boolean;
begin
  Result := Event.Order.Total >= 50;
end;

procedure TNotifyCustomer.Handle(Event: TOrderCreated);
begin
  Note('notify' + IntToStr(Event.Order.Id));
end;

procedure TOrderSubscriber.Subscribe(Events: TEventDispatcher);
begin
  Events.Listen<TOrderCreated>(OnCreate);
end;

procedure TOrderSubscriber.OnCreate(Event: TOrderCreated);
begin
  Note('subscriber');
end;

constructor TOrderPaid.Create(ANumber: Integer);
begin
  FNumber := ANumber;
end;

function TOrderPaid.Via(Notifiable: TObject): TStringArray;
begin
  Result := ['mail', 'database', 'sms'];
end;

function TOrderPaid.ToMail(Notifiable: TObject): TMailable;
begin
  Result := TMailMessage.Create
    .Subject('Order paid')
    .Line('Order ' + IntToStr(Number) + ' was paid.')
    .Action('View order', 'https://store.com/orders/' + IntToStr(Number));
end;

function TOrderPaid.ToArray(Notifiable: TObject): TJson;
begin
  Result := Obj(['number', Number]);
end;

procedure TSmsChannel.Send(Notifiable: TObject; Message: TNotification);
var
  Phone: string;
begin
  Phone := Notification.RouteFor(Notifiable, 'sms', Message);
  Note('sms:' + Phone);
end;

function SefazLimit(Job: TObject): TLimits;
begin
  Result := [Limit.PerMinute(30).By('tax')];
end;

procedure ImportReady(Batch: TBatch; E: Exception);
begin
  Note(Batch.Name);
end;

procedure ChainBroke(E: Exception);
begin
  Note(E.Message);
end;

function UserRoute(Notifiable: TObject; const Channel: string; Message: TNotification): string;
begin
  if Channel = 'sms' then Result := '1999' else Result := TUser(Notifiable).Email;
end;

{ provider }
procedure NoBoot;
begin
  RateLimiter.Define('tax', SefazLimit);
  Bus.BatchCallback('import.ready', ImportReady);
  Bus.ChainCallback('chain.broke', ChainBroke);
  Queue.Route(TImport, 'heavy', 'redis');
  Event.Subscribe(TOrderSubscriber);
  Notification.Extend('sms', TSmsChannel);
  Notification.RouteUsing(TUser, UserRoute);
end;

function MonthClosed: Boolean;
begin
  Result := True;
end;

procedure CleanTemporaryFiles;
begin
  Note('clear');
end;

procedure Daily;
begin
  Schedule.Command('emails:send --force');
  Schedule.Command('emails:prune');
end;

procedure Planner;
begin
  Schedule.Command('report:generate --month').MonthlyOn(1, '6:00').When(MonthClosed);
  Schedule.Command('emails:send').Weekdays.Hourly.Between('8:00', '18:00').Timezone('America/Sao_Paulo');
  Schedule.Job(TImport).EveryFiveMinutes.WithoutOverlapping;
  Schedule.Call(CleanTemporaryFiles).Name('clear temporary files').Daily.OnOneServer;
  Schedule.Exec('pg_dump store > /backup/store.sql').DailyAt('3:00').RunInBackground.PingOnFailure('https://hc.example.com/x');
  Schedule.Command('queue:watcher').EveryTenSeconds.RunInBackground;
  Schedule.Shared.Daily.OnOneServer.Group(Daily);
end;

procedure Examples;
var
  Order: TOrder;
  User: TUser;
begin
  Order := TOrder.Create;
  Order.Id := 7;
  Order.Total := 100;
  User := TUser.Create;
  User.Id := 1;
  User.Email := 'anna@example.com';

  Queue.Fake;
  TSendInvoice.Create(Order).Dispatch;
  TSendInvoice.Create(Order, 2).OnQueue('urgent').Delay(60).AfterCommit.Dispatch;
  TSendInvoice.Create(Order).DispatchIf(Order.Total > 0);
  Bus.Chain([TSendInvoice.Create(Order), TImport.Create(1)]).CatchDo(ChainBroke).Dispatch;
  Bus.Batch([TImport.Create(1), TImport.Create(2)]).Name('Spreadsheet').ThenDo(ImportReady).AllowFailures.Dispatch;
  Bus.Bulk([TImport.Create(1), TImport.Create(2)]);
  Queue.AssertPushed(TSendInvoice, 4);
  Queue.AssertPushed(TSendInvoice, ['Copies', 2, 'Order', Order]);
  Queue.AssertPushedOn('urgent', TSendInvoice);
  Bus.AssertChained([TSendInvoice, TImport]);
  Bus.AssertBatched('Spreadsheet', 2);
  Queue.Restore;

  TSendInvoice.Create(Order).DispatchSync;
  Same(Trim(Journal), 'invoice7', 'job on sync');
  Journal := '';

  TOrderCreated.Create(Order).Dispatch;
  Event.Dispatch(TOrderCreated.Create(Order));
  Same(Trim(Journal), 'stock notify7 subscriber stock notify7 subscriber', 'events');
  Journal := '';
  Event.Fake;
  TOrderCreated.Create(Order).Dispatch;
  Event.AssertDispatched(TOrderCreated, ['Order', Order]);
  Event.AssertDispatchedTimes(TOrderCreated, 1);
  Event.Restore;

  Notification.Fake;
  Notify(User, TOrderPaid.Create(5));
  Notification.Route('mail', 'guest@example.com').Route('sms', '1998').Notify(TOrderPaid.Create(5));
  Notification.AssertSentTo(User, TOrderPaid, ['Number', 5]);
  Notification.AssertSentOnDemand(TOrderPaid);
  Notification.Restore;
  Notification.Route('sms', '1998').NotifyNow(TOrderPaid.Create(5));
  Same(Trim(Journal), 'sms:1998', 'notification');

  Planner;
  SameInt(Schedule.Count, 8, 'planner');
  Same(Schedule.Item(0).Expression, '0 6 1 * *', 'expression');
end;

begin
  RegisterJob([TSendInvoice, TReindex, TImport]);
  RegisterListener([TDeductStock, TNotifyCustomer]);
  RegisterNotification([TOrderPaid]);
  RegisterTypes([TOrder, TUser]);
  Config.Put('queue.default', 'sync');
  Config.Put('queue.connections.redis.driver', 'null');
  App.Booted(NoBoot);
  App.Boot;
  BeginScope;
  Examples;
  EndScope;
  App.Shutdown;
  Finish;
end.
