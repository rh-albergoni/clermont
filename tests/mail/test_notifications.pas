{ Notifications: email (fake SMTP), database, custom channel, queue and fake. Needs DB_* with DB_DATABASE=fw_queue*. }
program test_notifications;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring,{$endif}
  SysUtils, Classes, Process, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Container, Clermont.Config, Clermont.App, Clermont.Support, Clermont.Db, Clermont.Schema, Clermont.Database,
  Clermont.Orm, Clermont.Mail, Clermont.Serializer, Clermont.Queue, Clermont.Queue.Database, Clermont.Queue.Worker, Clermont.Queue.Middleware, Clermont.Queue.Commands,
  Clermont.Notifications, Clermont.Exceptions, InfraKit;

type
  TUser = class;
  TUser = class(TModel<TUser>)
  private
    FId: Int64;
    FName, FEmail: string;
  protected
    class procedure Configure(M: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Email: string read FEmail write FEmail;
  end;

  TCounter = class(TService)
  end;

  TInvoicePaid = class(TNotification)
  private
    FNumber: Integer;
    FValue: Currency;
  public
    constructor Create(ANumber: Integer; AValue: Currency); reintroduce; overload;
    function Via(Notifiable: TObject): TStringArray; override;
    function ToMail(Notifiable: TObject): TMailable; override;
    function ToArray(Notifiable: TObject): TJson; override;
    procedure AfterSending(Notifiable: TObject; const Channel: string); override;
  published
    property Number: Integer read FNumber write FNumber;
    property Value: Currency read FValue write FValue;
  end;

  TQueued = class(TInvoicePaid, ShouldQueue)
  private
    FCounter: TCounter;
  public
    procedure Configure; override;
    function Via(Notifiable: TObject): TStringArray; override;
    function ViaQueue(const Channel: string): string; override;
    function WithDelay(Notifiable: TObject; const Channel: string): Int64; override;
    function ShouldSend(Notifiable: TObject; const Channel: string): Boolean; override;
    function Middleware(Notifiable: TObject; const Channel: string): TJobMiddlewares; override;
    procedure Failed(E: Exception); override;
  published
    property Counter: TCounter read FCounter write FCounter;
  end;

  TReadyLetter = class(TMailable)
  public
    procedure Build; override;
  end;
  TWithMailable = class(TNotification)
  public
    function Via(Notifiable: TObject): TStringArray; override;
    function ToMail(Notifiable: TObject): TMailable; override;
  end;

  TSms = class(TNotificationChannel)
  private
    FCounter: TCounter;
  public
    procedure Send(Notifiable: TObject; N: TNotification); override;
  published
    property Counter: TCounter read FCounter write FCounter;
  end;

var
  Journal, Dir: string;

procedure Note(const S: string);
begin
  Journal := Journal + S + ' ';
end;

function Le: string;
begin
  Result := Trim(Journal);
  Journal := '';
end;

class procedure TUser.Configure(M: TModelInfo);
begin
  M.Fillable(['name', 'email']);
end;

constructor TInvoicePaid.Create(ANumber: Integer; AValue: Currency);
begin
  FNumber := ANumber;
  FValue := AValue;
end;

function TInvoicePaid.Via(Notifiable: TObject): TStringArray;
begin
  Result := ['mail', 'database', 'sms'];
end;

function TInvoicePaid.ToMail(Notifiable: TObject): TMailable;
begin
  Result := TMailMessage.Create.Greeting('Hello!').Line('Invoice <' + IntToStr(Number) + '> was paid.')
    .LineIf(Value > 0, 'Value: ' + CurrToStr(Value)).Action('View invoice', 'https://x.test/n?a=1&b=2').Line('Thanks');
end;

function TInvoicePaid.ToArray(Notifiable: TObject): TJson;
begin
  Result := Obj(['number', Number, 'value', Value]);
end;

procedure TInvoicePaid.AfterSending(Notifiable: TObject; const Channel: string);
begin
  Note('was:' + Channel);
end;

procedure TQueued.Configure;
begin
  Tries := 2;
end;

function TQueued.Via(Notifiable: TObject): TStringArray;
begin
  if Number = 9 then Result := ['breaks'] else Result := inherited Via(Notifiable);
end;

function TQueued.ViaQueue(const Channel: string): string;
begin
  if Channel = 'mail' then Result := 'emails' else Result := '';
end;

function TQueued.WithDelay(Notifiable: TObject; const Channel: string): Int64;
begin
  if (Number = 60) and (Channel = 'sms') then Result := 60 else Result := 0;
end;

function TQueued.ShouldSend(Notifiable: TObject; const Channel: string): Boolean;
begin
  Result := (Number <> 4) or (Channel <> 'mail');
  if Counter = nil then Note('NO INJECTION');
end;

function TQueued.Middleware(Notifiable: TObject; const Channel: string): TJobMiddlewares;
begin
  Result := [TSkip.When((Number = 5) and (Channel = 'sms'))];
end;

procedure TQueued.Failed(E: Exception);
begin
  Note('failed' + IntToStr(Number) + '/' + IntToStr(Attempts));
end;

procedure TReadyLetter.Build;
begin
  Subject('Letter').Text('letter text');
end;

function TWithMailable.Via(Notifiable: TObject): TStringArray;
begin
  Result := ['mail'];
end;

function TWithMailable.ToMail(Notifiable: TObject): TMailable;
begin
  Result := TReadyLetter.Create;
end;

procedure TSms.Send(Notifiable: TObject; N: TNotification);
begin
  if Counter = nil then Note('NO INJECTION');
  Note('sms:' + Notification.RouteFor(Notifiable, 'sms', N) + ':' + IntToStr(TInvoicePaid(N).Number));
end;

function Route(Notifiable: TObject; const Channel: string; N: TNotification): string;
begin
  if Channel = 'sms' then Result := 'phone-' + TUser(Notifiable).Name else Result := TUser(Notifiable).Email;
end;

function Letter(N: Integer): TJson;
var
  L: TStringList;
begin
  L := TStringList.Create;
  L.LoadFromFile(Dir + '/' + IntToStr(N) + '.json');
  Result := ParseJson(L.Text);
  L.Free;
end;

procedure Work(const Queues: string);
var
  O: TWorkerOptions;
begin
  O := DefaultWorkerOptions;
  O.Queues := SplitList(Queues);
  O.StopWhenEmpty := True;
  O.Quiet := True;
  RunWorker(O);
end;

procedure PLink;
begin
  TMailMessage.Create.Action('x', 'javascript:alert(1)');
end;

procedure PChannel;
begin
  Notification.Route('breaks', 'x').NotifyNow(TQueued.Create(9, 0));
end;

procedure PFake;
begin
  Notification.AssertNothingSent;
end;

procedure Check;
var
  U, V: TUser;
  L: TManagedList;
  D: TDatabaseNotification;
  J: TJson;
begin
  U := TUser.New(['name', 'anna', 'email', 'anna@example.com']);
  V := TUser.New(['name', 'beth', 'email', '']);

  Notify(U, TInvoicePaid.Create(1, 10.5));
  Same(Le, 'was:mail was:database sms::1 was:sms', 'direct delivery through the three channels');
  J := Letter(1);
  Same(J.Get('to.0').AsString + '|' + J.Get('hdr.subject').AsString, 'anna@example.com|Invoice Paid', 'email: recipient and subject from the class');
  Ok((Pos('Invoice &lt;1&gt; was paid', J.Get('parts.1.body').AsString) > 0) and (Pos('a=1&amp;b=2', J.Get('parts.1.body').AsString) > 0) and
    (Pos('Value: 10.5', J.Get('parts.0.body').AsString) > 0), 'email: escaped HTML and text');
  Raises(PLink, ENotification, 'Action rejects javascript:');

  Notification.RouteUsing(TUser, Route);
  Notification.Send(TUser.OrderBy('id').Get, TInvoicePaid.Create(2, 0));
  Same(Le, 'was:mail was:database sms:phone-anna:2 was:sms was:mail was:database sms:phone-beth:2 was:sms', 'collection of models and RouteUsing');
  Ok(FileExists(Dir + '/2.json') and not FileExists(Dir + '/3.json'), 'no address, no email sent');

  { database }
  L := UnreadNotifications(U).Get;
  D := TDatabaseNotification(L[0]);
  Ok((L.Count = 2) and (D.Data.Get('number').AsString = '2') and (D.NotificationType = 'TInvoicePaid') and not D.IsRead, 'UnreadNotifications, newest first');
  Ok((Pos('"data":{"number":2,', ObjectToJson(L)) > 0) and (Pos('"read_at":null', ObjectToJson(L)) > 0), 'list becomes JSON');
  D.MarkAsRead;
  Ok(D.IsRead and (UnreadNotifications(U).Count = 1) and (ReadNotifications(U).Count = 1), 'MarkAsRead on one');
  Ok(Notifications(V).Find(D.NotificationId) = nil, 'Find does not return the one of another user');
  SameInt(UnreadNotifications(U).MarkAsRead, 1, 'MarkAsRead on all');
  SameInt(Notifications(V).Unread.Count, 1, 'without touching the ones of another user');
  SameInt(Notifications(U).MarkAsUnread, 2, 'MarkAsUnread');
  SameInt(Notifications(U).OfType('TInvoicePaid').Limit(1).Get.Count, 1, 'OfType and Limit');
  SameInt(Notifications(U).Delete, 2, 'Delete');

  { on demand }
  Notification.Route('mail', 'guest@example.com').Route('sms', '999').Notify(TInvoicePaid.Create(3, 0));
  Same(Le, 'was:mail sms:999:3 was:sms', 'on demand, without the database channel');
  Same(Letter(3).Get('to.0').AsString, 'guest@example.com', 'on demand: address');
  Notify(U, TWithMailable.Create);
  Same(Letter(4).Get('hdr.subject').AsString + Letter(4).Get('to.0').AsString, 'Letteranna@example.com', 'ToMail with a TMailable from the app');

  { queue }
  Notify(U, TQueued.Create(4, 1));
  Notify(U, TQueued.Create(5, 1));
  Ok((Le = '') and (Queue.Size('emails') = 2) and (Queue.Size = 4), 'one job per channel, each on its own queue');
  Work('emails,default');
  Same(Le, 'was:mail was:database sms:phone-anna:4 was:sms was:database', 'worker: ShouldSend, middleware and injection');
  SameInt(Notifications(U).Count, 2, 'saved by the worker');
  Notification.Route('sms', '777').Notify(TQueued.Create(6, 1));
  Notify(U, TQueued.Create(60, 1));
  SameInt(Queue.Connection.DelayedSize, 1, 'WithDelay per channel');
  Work('default');
  Same(Le, 'sms:777:6 was:sms was:database', 'on demand through the queue');
  Notify(U, TQueued.Create(9, 0));
  Work('default');
  Same(Le, 'failed9/2', 'Failed after the attempts');
  Notification.SendNow(U, TQueued.Create(7, 0));
  Raises(PChannel, ENotification, 'missing channel');
  Ok(Pos('sms:phone-anna:7', Le) > 0, 'SendNow ignores the queue');

  { fake }
  Notification.Fake;
  Notify(U, TQueued.Create(1, 2));
  Notification.Route('mail', 'x@y.z').Notify(TInvoicePaid.Create(1, 2));
  Same(Le, '', 'Notification.Fake does not send');
  Notification.AssertSentTo(U, TQueued, 1);
  Notification.AssertSentTo(U, TQueued, ['Number', 1]);
  Notification.AssertNotSentTo(V, TQueued);
  Notification.AssertSentOnDemand(TInvoicePaid);
  Notification.AssertSentTimes(TInvoicePaid, 1);
  Notification.AssertCount(2);
  Raises(PFake, EAssertionFailed, 'AssertNothingSent fails when it should');
  Notification.Restore;
end;

procedure Tables;
var
  T: TBlueprint;
begin
  Schema.DropIfExists('jobs');
  Schema.DropIfExists('failed_jobs');
  Schema.DropIfExists('notifications');
  Schema.DropIfExists('users');
  T := Schema.Create('jobs');
  T.Id;
  T.Str('queue').Index;
  T.LongText('payload');
  T.UnsignedSmallInteger('attempts');
  T.UnsignedInteger('reserved_at').Nullable;
  T.UnsignedInteger('available_at');
  T.UnsignedInteger('created_at');
  T := Schema.Create('failed_jobs');
  T.Id;
  T.Str('uuid').Unique;
  T.Str('connection');
  T.Str('queue');
  T.LongText('payload');
  T.LongText('exception');
  T.Timestamp('failed_at').UseCurrent;
  { same as stubs/migrations/create_notifications_table.stub }
  T := Schema.Create('notifications');
  T.Uuid('id').Primary;
  T.Str('type');
  T.Morphs('notifiable');
  T.Text('data');
  T.Timestamp('read_at').Nullable;
  T.Timestamps;
  T := Schema.Create('users');
  T.Id;
  T.Str('name');
  T.Str('email').Nullable;
end;

procedure Silence(const Level, Msg: string);
begin
end;

var
  M: TMailConfig;
  S: TProcess;
begin
  DefaultFormatSettings.DecimalSeparator := '.';
  Db.ConfigureFromEnv;
  Config.Put('queue.default', 'database');
  M := DefaultMailConfig('smtp');
  M.Host := '127.0.0.1';
  M.Port := 18326;
  M.Encryption := 'none';
  M.FromAddress := 'app@example.com';
  Mail.AddMailer('smtp', M);
  Mail.SetDefault('smtp');
  RegisterNotification([TQueued]);
  RegisterTypes([TUser]);
  Notification.Extend('sms', TSms);
  App.Boot;
  LogHook := Silence;
  if Copy(Db.Config.Database, 1, 8) <> 'fw_queue' then raise Exception.Create('Use DB_DATABASE=fw_queue');
  Dir := TempDir('notices');
  S := Spawn('/usr/bin/env', ['python3', '-I', FixturesDir + 'smtp.py', '18326', 'pure', Dir]);
  WaitPort(18326);
  BeginScope;
  try
    Tables;
    Check;
  finally
    UnwindScope(nil);
    Stop(S);
  end;
  App.Shutdown;
  Finish;
end.
