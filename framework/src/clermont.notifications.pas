{ Notifications:
    TInvoicePaid = class(TNotification, ShouldQueue) ... end;
    function TInvoicePaid.Via(Notifiable: TObject): TStringArray;  begin Result := ['mail', 'database']; end;
    Notify(User, TInvoicePaid.Create(Invoice));
    Notification.Route('mail', 'anna@x.com').Notify(TInvoicePaid.Create(Invoice));
    UnreadNotifications(User).Get
  Each recipient and channel pair becomes a job. }
unit Clermont.Notifications;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Container, Clermont.Queue, Clermont.Mail;

type
  ENotification = class(Exception);

  { Whatever is published goes to the queue under the Clermont.Serializer rules. Mark it with ShouldQueue to queue it.
    Queue options (Tries, Backoff...) go in Configure }
  TNotification = class(TQueueable)
  public
    { uuid; the same on every channel of a recipient }
    Id: string;
    class function HoldsData: Boolean; override;
    { 'mail', 'database' or a channel from Notification.Extend }
    function Via(Notifiable: TObject): TStringArray; virtual; abstract;
    { TMailMessage or a TMailable from the app }
    function ToMail(Notifiable: TObject): TMailable; virtual;
    { content of the data column; defaults to ToArray }
    function ToDatabase(Notifiable: TObject): TJson; virtual;
    function ToArray(Notifiable: TObject): TJson; virtual;
    { type column; defaults to the class name }
    function DatabaseType(Notifiable: TObject): string; virtual;

    { checked at send time, already in the worker }
    function ShouldSend(Notifiable: TObject; const Channel: string): Boolean; virtual;
    procedure AfterSending(Notifiable: TObject; const Channel: string); virtual;
    { per channel; the defaults are DelaySeconds, QueueName and ConnectionName }
    function WithDelay(Notifiable: TObject; const Channel: string): Int64; virtual;
    function ViaQueue(const Channel: string): string; virtual;
    function ViaConnection(const Channel: string): string; virtual;
    function Middleware(Notifiable: TObject; const Channel: string): TJobMiddlewares; virtual;
    { queue, no attempts left }
    procedure Failed(E: Exception); virtual;

    function Delay(Seconds: Int64): TNotification;
    function OnQueue(const Name: string): TNotification;
    function OnConnection(const Name: string): TNotification;
    function AfterCommit: TNotification;
  end;
  TNotificationClass = class of TNotification;

  { Simple message: TMailMessage.Create.Greeting('Hi').Line('Your invoice was paid.').Action('View', Url) }
  TMailMessage = class(TMailable)
  private
    FGreeting, FSalutation, FActionText, FActionUrl, FMailer: string;
    FIntro, FOther: TStringArray;
    FError: Boolean;
    FTitle: string;
  public
    procedure Build; override;
    function Subject(const S: string): TMailMessage; reintroduce;
    function Greeting(const S: string): TMailMessage;
    { plain text: HTML is escaped }
    function Line(const S: string): TMailMessage;
    function LineIf(Condition: Boolean; const S: string): TMailMessage;
    function Action(const S, Url: string): TMailMessage;
    function Salutation(const S: string): TMailMessage;
    { red button }
    function Error: TMailMessage;
    { another mailer from config/mail }
    function Mailer(const Name: string): TMailMessage;
  end;

  { Channel. Published dependencies are injected }
  TNotificationChannel = class(TInjectable)
  public
    procedure Send(Notifiable: TObject; N: TNotification); virtual; abstract;
  end;
  TChannelClass = class of TNotificationChannel;

  { recipient that is not a model }
  TAnonymousNotifiable = class(TManaged)
  private
    FRoutes: TJson;
  public
    constructor Create;
    function Route(const Channel, Value: string): TAnonymousNotifiable;
    procedure Notify(N: TNotification);
    procedure NotifyNow(N: TNotification);
    function RouteFor(const Channel: string): string;
  end;

  { Address of a recipient on a channel ('' = does not receive) }
  TRouteFunc = function(Notifiable: TObject; const Channel: string; N: TNotification): string;

  TNotificationSender = class
  private
    FChannels: array of record Name: string; Cls: TChannelClass; end;
    FRoutes: array of record Cls: TClass; Func: TRouteFunc; end;
    FFaking: Boolean;
    FLock: TRTLCriticalSection;
    FSent: array of record Cls: TNotificationClass; Who, Data: string; end;
    FCount: Integer;
    procedure SendOne(Notifiable: TObject; N: TNotification; Now_: Boolean);
    function Matching(const Who: string; C: TNotificationClass): Integer;
  public
    constructor Create;
    destructor Destroy; override;
    { a model, a collection of models or a TAnonymousNotifiable }
    procedure Send(Notifiable: TObject; N: TNotification);
    { not queued, even with ShouldQueue }
    procedure SendNow(Notifiable: TObject; N: TNotification);
    function Route(const Channel, Value: string): TAnonymousNotifiable;
    procedure Deliver(Notifiable: TObject; N: TNotification; const Channel: string);

    { ---- at boot ---- }
    procedure Extend(const Name: string; C: TChannelClass);
    { how to route notifications for a class and its descendants. Without this, 'mail' uses the published Email property }
    procedure RouteUsing(C: TClass; Func: TRouteFunc);
    function RouteFor(Notifiable: TObject; const Channel: string; N: TNotification): string;

    { ---- tests ---- }
    procedure Fake;
    procedure Restore;
    procedure AssertSentTo(Notifiable: TObject; C: TNotificationClass; Times: Integer = -1); overload;
    { at least one with these values: AssertSentTo(User, TInvoicePaid, ['Number', 5]) }
    procedure AssertSentTo(Notifiable: TObject; C: TNotificationClass; const Values: array of TJsonValue); overload;
    procedure AssertNotSentTo(Notifiable: TObject; C: TNotificationClass);
    procedure AssertSentOnDemand(C: TNotificationClass);
    procedure AssertSentTimes(C: TNotificationClass; Times: Integer);
    procedure AssertCount(Count: Integer);
    procedure AssertNothingSent;
  end;

  { row of the notifications table; can go straight into the response: id, type, data, read_at, created_at }
  TDatabaseNotification = class(TJson)
  public
    function NotificationId: string;
    function NotificationType: string;
    function Data: TJson;
    function IsRead: Boolean;
    procedure MarkAsRead;
    procedure MarkAsUnread;
    procedure Delete;
  end;

  { Notifications(User).Unread.Limit(20).Get. Newest first }
  TNotificationQuery = class(TManaged)
  private
    FWhere: string;
    FParams: array of string;
    FLimit: Integer;
    function Filter(const Sql: string; const Values: array of string): TNotificationQuery;
  public
    function Unread: TNotificationQuery;
    function Read: TNotificationQuery;
    function OfType(const Name: string): TNotificationQuery;
    function Limit(N: Integer): TNotificationQuery;
    { items: TDatabaseNotification }
    function Get: TManagedList;
    { nil if it does not belong to this recipient }
    function Find(const Id: string): TDatabaseNotification;
    function Count: Int64;
    { in a single query; they return how many changed. Limit is ignored }
    function MarkAsRead: Int64;
    function MarkAsUnread: Int64;
    function Delete: Int64;
  end;

  { the job. Public so middleware can use it }
  TSendQueuedNotification = class(TJob)
  private
    FName, FData, FNotifiableName, FNotifiableKey, FRoutes, FChannel, FNotificationId: string;
    FNotification: TNotification;
    FNotifiable: TObject;
    procedure Load;
    procedure LoadNotification;
  public
    function DisplayName: string; override;
    function UniqueId: string; override;
    function Middleware: TJobMiddlewares; override;
    procedure Handle; override;
    procedure Failed(E: Exception); override;
    property Notification: TNotification read FNotification;
    property Notifiable: TObject read FNotifiable;
  published
    property NotificationName: string read FName write FName;
    property Data: string read FData write FData;
    property NotifiableName: string read FNotifiableName write FNotifiableName;
    property NotifiableKey: string read FNotifiableKey write FNotifiableKey;
    property Routes: string read FRoutes write FRoutes;
    property Channel: string read FChannel write FChannel;
    property NotificationId: string read FNotificationId write FNotificationId;
  end;

function Notification: TNotificationSender;
{ notifies one recipient }
procedure Notify(Notifiable: TObject; N: TNotification);
procedure NotifyNow(Notifiable: TObject; N: TNotification);
function Notifications(Notifiable: TObject): TNotificationQuery;
function UnreadNotifications(Notifiable: TObject): TNotificationQuery;
function ReadNotifications(Notifiable: TObject): TNotificationQuery;
{ in the initialization of the unit of each notification with ShouldQueue }
procedure RegisterNotification(const List: array of TNotificationClass);

implementation

uses
  TypInfo, Clermont.Serializer, Clermont.Support, Clermont.Config, Clermont.Db, Clermont.Db.Driver;

type
  TMailChannel = class(TNotificationChannel)
  public
    procedure Send(Notifiable: TObject; N: TNotification); override;
  end;
  TDatabaseChannel = class(TNotificationChannel)
  public
    procedure Send(Notifiable: TObject; N: TNotification); override;
  end;

var
  Main: TNotificationSender;

function Notification: TNotificationSender;
begin
  Result := Main;
end;

procedure Notify(Notifiable: TObject; N: TNotification);
begin
  Main.Send(Notifiable, N);
end;

procedure NotifyNow(Notifiable: TObject; N: TNotification);
begin
  Main.SendNow(Notifiable, N);
end;

procedure RegisterNotification(const List: array of TNotificationClass);
var
  I: Integer;
begin
  for I := 0 to High(List) do RegisterTypes([List[I]]);
end;

procedure Expect(Ok: Boolean; const Msg: string);
begin
  if not Ok then raise EAssertionFailed.Create(Msg);
end;

{ who received it, for the fake }
function WhoIs(Notifiable: TObject): string;
begin
  if Notifiable = nil then raise ENotification.Create('Empty recipient (nil)');
  if Notifiable is TAnonymousNotifiable then Result := '*'
  else if Notifiable is TBindable then Result := Notifiable.ClassName + ':' + ModelKey(TBindable(Notifiable))
  else Result := Notifiable.ClassName + '@' + HexStr(Pointer(Notifiable));
end;

{ ---------- TNotification ---------- }

class function TNotification.HoldsData: Boolean;
begin
  Result := True;
end;

function TNotification.ToMail(Notifiable: TObject): TMailable;
begin
  raise ENotification.Create(ClassName + ' uses the mail channel and has no ToMail');
  Result := nil;
end;

function TNotification.ToArray(Notifiable: TObject): TJson;
begin
  raise ENotification.Create(ClassName + ' uses the database channel and has neither ToArray nor ToDatabase');
  Result := nil;
end;

function TNotification.ToDatabase(Notifiable: TObject): TJson;
begin
  Result := ToArray(Notifiable);
end;

function TNotification.DatabaseType(Notifiable: TObject): string;
begin
  Result := ClassName;
end;

function TNotification.ShouldSend(Notifiable: TObject; const Channel: string): Boolean;
begin
  Result := True;
end;

procedure TNotification.AfterSending(Notifiable: TObject; const Channel: string);
begin
end;

function TNotification.WithDelay(Notifiable: TObject; const Channel: string): Int64;
begin
  Result := DelaySeconds;
end;

function TNotification.ViaQueue(const Channel: string): string;
begin
  Result := QueueName;
end;

function TNotification.ViaConnection(const Channel: string): string;
begin
  Result := ConnectionName;
end;

function TNotification.Middleware(Notifiable: TObject; const Channel: string): TJobMiddlewares;
begin
  Result := nil;
end;

procedure TNotification.Failed(E: Exception);
begin
end;

function TNotification.Delay(Seconds: Int64): TNotification;
begin
  DelaySeconds := Seconds;
  Result := Self;
end;

function TNotification.OnQueue(const Name: string): TNotification;
begin
  QueueName := Name;
  Result := Self;
end;

function TNotification.OnConnection(const Name: string): TNotification;
begin
  ConnectionName := Name;
  Result := Self;
end;

function TNotification.AfterCommit: TNotification;
begin
  CommitMode := cmAfter;
  Result := Self;
end;

{ ---------- TMailMessage ---------- }

procedure Push(var L: TStringArray; const S: string);
begin
  SetLength(L, Length(L) + 1);
  L[High(L)] := S;
end;

function TMailMessage.Subject(const S: string): TMailMessage;
begin
  FTitle := S;
  inherited Subject(S);
  Result := Self;
end;

function TMailMessage.Greeting(const S: string): TMailMessage;
begin
  FGreeting := S;
  Result := Self;
end;

function TMailMessage.Line(const S: string): TMailMessage;
begin
  if FActionText = '' then Push(FIntro, S) else Push(FOther, S);
  Result := Self;
end;

function TMailMessage.LineIf(Condition: Boolean; const S: string): TMailMessage;
begin
  Result := Self;
  if Condition then Line(S);
end;

function TMailMessage.Action(const S, Url: string): TMailMessage;
begin
  { the address becomes a link: only web and email, never javascript: }
  if not Str.StartsWith(LowerCase(Url), ['http://', 'https://', 'mailto:']) then
    raise ENotification.Create('Action: use a full http(s) address');
  FActionText := S;
  FActionUrl := Url;
  Result := Self;
end;

function TMailMessage.Salutation(const S: string): TMailMessage;
begin
  FSalutation := S;
  Result := Self;
end;

function TMailMessage.Error: TMailMessage;
begin
  FError := True;
  Result := Self;
end;

function TMailMessage.Mailer(const Name: string): TMailMessage;
begin
  FMailer := Name;
  Result := Self;
end;

procedure TMailMessage.Build;
const
  Colors: array[Boolean] of string = ('#2d3748', '#e53e3e');
  P = '<p style="font-size:16px;line-height:1.5;margin:0 0 16px">';
var
  H, T, S, AppName: string;
begin
  { if the body was already built with Html or Text, that one wins }
  if (HtmlBody <> '') or (TextBody <> '') then Exit;
  AppName := Config('app.name', 'Clermont');
  H := '';
  T := '';
  if FGreeting <> '' then
  begin
    H := '<h1 style="font-size:18px;margin:0 0 16px">' + Str.EscapeHtml(FGreeting) + '</h1>';
    T := FGreeting + #13#10#13#10;
  end;
  for S in FIntro do
  begin
    H := H + P + Str.EscapeHtml(S) + '</p>';
    T := T + S + #13#10#13#10;
  end;
  if FActionText <> '' then
  begin
    H := H + '<p style="text-align:center;margin:24px 0"><a href="' + Str.EscapeHtml(FActionUrl) + '" style="background:' + Colors[FError] +
      ';color:#fff;padding:10px 18px;border-radius:4px;text-decoration:none;display:inline-block">' + Str.EscapeHtml(FActionText) + '</a></p>';
    T := T + FActionText + ': ' + FActionUrl + #13#10#13#10;
  end;
  for S in FOther do
  begin
    H := H + P + Str.EscapeHtml(S) + '</p>';
    T := T + S + #13#10#13#10;
  end;
  if FSalutation = '' then FSalutation := AppName;
  H := H + P + Str.EscapeHtml(FSalutation) + '</p>';
  T := T + FSalutation + #13#10;
  Html('<!DOCTYPE html><html><body style="background:#edf2f7;margin:0;padding:24px;font-family:Arial,sans-serif;color:#4a5568">' +
    '<div style="max-width:570px;margin:0 auto;background:#fff;padding:32px;border-radius:4px">' + H + '</div></body></html>');
  Text(T);
end;

{ ---------- anonymous recipient ---------- }

constructor TAnonymousNotifiable.Create;
begin
  FRoutes := TJson.New(jkObject);
end;

function TAnonymousNotifiable.Route(const Channel, Value: string): TAnonymousNotifiable;
begin
  if Channel = 'database' then raise ENotification.Create('The database channel needs a model as the recipient');
  FRoutes.Put(Channel, Value);
  Result := Self;
end;

procedure TAnonymousNotifiable.Notify(N: TNotification);
begin
  Main.Send(Self, N);
end;

procedure TAnonymousNotifiable.NotifyNow(N: TNotification);
begin
  Main.SendNow(Self, N);
end;

function TAnonymousNotifiable.RouteFor(const Channel: string): string;
var
  J: TJson;
begin
  Result := '';
  J := FRoutes.Find(Channel);
  if J <> nil then Result := J.AsString;
end;

{ ---------- sending ---------- }

constructor TNotificationSender.Create;
begin
  InitCriticalSection(FLock);
  Extend('mail', TMailChannel);
  Extend('database', TDatabaseChannel);
end;

destructor TNotificationSender.Destroy;
begin
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TNotificationSender.Extend(const Name: string; C: TChannelClass);
var
  I: Integer;
begin
  for I := 0 to High(FChannels) do
    if FChannels[I].Name = Name then
    begin
      FChannels[I].Cls := C;
      Exit;
    end;
  SetLength(FChannels, Length(FChannels) + 1);
  FChannels[High(FChannels)].Name := Name;
  FChannels[High(FChannels)].Cls := C;
end;

procedure TNotificationSender.RouteUsing(C: TClass; Func: TRouteFunc);
begin
  SetLength(FRoutes, Length(FRoutes) + 1);
  FRoutes[High(FRoutes)].Cls := C;
  FRoutes[High(FRoutes)].Func := Func;
end;

function TNotificationSender.RouteFor(Notifiable: TObject; const Channel: string; N: TNotification): string;
var
  I: Integer;
  P: PPropInfo;
begin
  if Notifiable is TAnonymousNotifiable then Exit(TAnonymousNotifiable(Notifiable).RouteFor(Channel));
  for I := High(FRoutes) downto 0 do
    if Notifiable is FRoutes[I].Cls then Exit(FRoutes[I].Func(Notifiable, Channel, N));
  Result := '';
  if (Channel <> 'mail') or (Notifiable.ClassInfo = nil) then Exit;
  P := GetPropInfo(Notifiable, 'Email');
  if (P <> nil) and (P^.PropType^.Kind = tkAString) then Result := GetStrProp(Notifiable, P);
end;

procedure TNotificationSender.Deliver(Notifiable: TObject; N: TNotification; const Channel: string);
var
  I: Integer;
begin
  for I := 0 to High(FChannels) do
    if FChannels[I].Name = Channel then
    begin
      if not N.ShouldSend(Notifiable, Channel) then Exit;
      TNotificationChannel(Container.MakeClass(FChannels[I].Cls)).Send(Notifiable, N);
      N.AfterSending(Notifiable, Channel);
      Exit;
    end;
  raise ENotification.CreateFmt('Channel "%s" does not exist: use Notification.Extend at boot', [Channel]);
end;

procedure TNotificationSender.SendOne(Notifiable: TObject; N: TNotification; Now_: Boolean);
var
  Channel, Who: string;
  Channels: TStringArray;
  J: TSendQueuedNotification;
  Queued: Boolean;
begin
  Who := WhoIs(Notifiable);
  Channels := N.Via(Notifiable);
  if Channels = nil then Exit;
  if FFaking then
  begin
    EnterCriticalSection(FLock);
    try
      if FCount = Length(FSent) then SetLength(FSent, FCount * 2 + 8);
      FSent[FCount].Cls := TNotificationClass(N.ClassType);
      FSent[FCount].Who := Who;
      try
        FSent[FCount].Data := SerializeObject(N);
      except
        on ESerializer do FSent[FCount].Data := '{}';
      end;
      Inc(FCount);
    finally
      LeaveCriticalSection(FLock);
    end;
    Exit;
  end;
  { in creation order: breaks ties between notifications from the same second }
  N.Id := Str.OrderedUuid;
  Queued := not Now_ and ((N.GetInterfaceEntry(ShouldQueue) <> nil) or (N.GetInterfaceEntry(ShouldQueueAfterCommit) <> nil));
  for Channel in Channels do
  begin
    if (Notifiable is TAnonymousNotifiable) and (Channel = 'database') then Continue;
    if not Queued then
    begin
      Container.Inject(N);
      Deliver(Notifiable, N, Channel);
      Continue;
    end;
    if LookupType(N.ClassName) <> N.ClassType then
      raise ENotification.CreateFmt('%s is not registered: call RegisterNotification([%0:s]) in the initialization of the unit', [N.ClassName]);
    J := TSendQueuedNotification.Create;
    J.CopyOptions(N);
    J.CopyMarks(N.ClassType);
    if N.GetInterfaceEntry(ShouldQueueAfterCommit) <> nil then J.CommitMode := cmAfter;
    J.QueueName := N.ViaQueue(Channel);
    J.ConnectionName := N.ViaConnection(Channel);
    J.DelaySeconds := N.WithDelay(Notifiable, Channel);
    J.FName := N.ClassName;
    J.FData := SerializeObject(N);
    J.FChannel := Channel;
    J.FNotificationId := N.Id;
    if Notifiable is TAnonymousNotifiable then J.FRoutes := ObjectToJson(TAnonymousNotifiable(Notifiable).FRoutes)
    else
    begin
      if not (Notifiable is TBindable) then
        raise ENotification.Create('When queued, the recipient must be a model: ' + Notifiable.ClassName);
      if LookupType(Notifiable.ClassName) <> Notifiable.ClassType then
        raise ENotification.CreateFmt('%s is not registered: call RegisterTypes([%0:s]) at boot', [Notifiable.ClassName]);
      J.FNotifiableName := Notifiable.ClassName;
      J.FNotifiableKey := ModelKey(TBindable(Notifiable));
    end;
    J.Dispatch;
  end;
end;

procedure TNotificationSender.Send(Notifiable: TObject; N: TNotification);
var
  I: Integer;
begin
  if Notifiable is TManagedList then
    for I := 0 to TManagedList(Notifiable).Count - 1 do SendOne(TManagedList(Notifiable)[I], N, False)
  else SendOne(Notifiable, N, False);
end;

procedure TNotificationSender.SendNow(Notifiable: TObject; N: TNotification);
var
  I: Integer;
begin
  if Notifiable is TManagedList then
    for I := 0 to TManagedList(Notifiable).Count - 1 do SendOne(TManagedList(Notifiable)[I], N, True)
  else SendOne(Notifiable, N, True);
end;

function TNotificationSender.Route(const Channel, Value: string): TAnonymousNotifiable;
begin
  Result := TAnonymousNotifiable.Create.Route(Channel, Value);
end;

{ ---------- job ---------- }

procedure TSendQueuedNotification.LoadNotification;
var
  C: TClass;
begin
  if FNotification <> nil then Exit;
  C := FindType(FName);
  if not C.InheritsFrom(TNotification) then raise ENotification.Create(FName + ' is not a notification');
  FNotification := TNotification(TNotificationClass(C).Create);
  RestoreObject(FNotification, FData);
  FNotification.Id := FNotificationId;
  Container.Inject(FNotification);
  FNotification.AttachTo(QueuedJob);
end;

procedure TSendQueuedNotification.Load;
var
  C: TClass;
  A: TAnonymousNotifiable;
begin
  LoadNotification;
  if FNotifiable <> nil then Exit;
  if FNotifiableName = '' then
  begin
    A := TAnonymousNotifiable.Create;
    A.FRoutes := ParseJson(FRoutes);
    FNotifiable := A;
    Exit;
  end;
  C := FindType(FNotifiableName);
  if not C.InheritsFrom(TBindable) then raise ENotification.Create(FNotifiableName + ' is not a model');
  FNotifiable := FindModel(TBindableClass(C), FNotifiableKey);
end;

function TSendQueuedNotification.DisplayName: string;
begin
  Result := FName;
end;

function TSendQueuedNotification.UniqueId: string;
begin
  Result := FNotifiableName + ':' + FNotifiableKey + FRoutes + ':' + FChannel;
end;

function TSendQueuedNotification.Middleware: TJobMiddlewares;
begin
  Load;
  Result := FNotification.Middleware(FNotifiable, FChannel);
end;

procedure TSendQueuedNotification.Handle;
begin
  Load;
  Main.Deliver(FNotifiable, FNotification, FChannel);
end;

procedure TSendQueuedNotification.Failed(E: Exception);
begin
  LoadNotification;
  FNotification.Failed(E);
end;

{ ---------- channels ---------- }

procedure TMailChannel.Send(Notifiable: TObject; N: TNotification);
var
  Address: string;
  M: TMailable;
  Msg: TMailMessage;
  Sender: TMailer;
  Name: string;
begin
  Address := Main.RouteFor(Notifiable, 'mail', N);
  M := N.ToMail(Notifiable);
  if M = nil then Exit;
  Sender := Mail;
  if M is TMailMessage then
  begin
    { without an address, this recipient gets no email }
    if Address = '' then Exit;
    Msg := TMailMessage(M);
    if Msg.FTitle = '' then
    begin
      Name := N.ClassName;
      if (Length(Name) > 1) and (Name[1] = 'T') then System.Delete(Name, 1, 1);
      Msg.Subject(Str.Headline(Name));
    end;
    if Msg.FMailer <> '' then Sender := Mail.Mailer(Msg.FMailer);
  end;
  if (Address <> '') and not M.HasTo(Address) then M.ToAddress(Address);
  Sender.Send(M);
end;

procedure TDatabaseChannel.Send(Notifiable: TObject; N: TNotification);
var
  Now_: TDateTime;
begin
  if not (Notifiable is TBindable) then raise ENotification.Create('The database channel needs a model as the recipient');
  Now_ := Carbon.Now.ToDateTime;
  { a job repeated after a crash must not duplicate the notification }
  if Db.Scalar('SELECT COUNT(*) FROM notifications WHERE id = ?', DbParams([N.Id])).AsInt > 0 then Exit;
  Db.Execute('INSERT INTO notifications (id, type, notifiable_type, notifiable_id, data, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
    [N.Id, N.DatabaseType(Notifiable), ModelTypeName(Notifiable.ClassType), ModelKey(TBindable(Notifiable)),
    ObjectToJson(N.ToDatabase(Notifiable)), Now_, Now_]);
end;

{ ---------- reading ---------- }

function Notifications(Notifiable: TObject): TNotificationQuery;
begin
  if not (Notifiable is TBindable) then raise ENotification.Create('Notifications needs a model');
  Result := TNotificationQuery.Create;
  Result.FWhere := 'notifiable_type = ? AND notifiable_id = ?';
  SetLength(Result.FParams, 2);
  Result.FParams[0] := ModelTypeName(Notifiable.ClassType);
  Result.FParams[1] := ModelKey(TBindable(Notifiable));
end;

function UnreadNotifications(Notifiable: TObject): TNotificationQuery;
begin
  Result := Notifications(Notifiable).Unread;
end;

function ReadNotifications(Notifiable: TObject): TNotificationQuery;
begin
  Result := Notifications(Notifiable).Read;
end;

function TNotificationQuery.Filter(const Sql: string; const Values: array of string): TNotificationQuery;
var
  I, N: Integer;
begin
  FWhere := FWhere + ' AND ' + Sql;
  N := Length(FParams);
  SetLength(FParams, N + Length(Values));
  for I := 0 to High(Values) do FParams[N + I] := Values[I];
  Result := Self;
end;

function TNotificationQuery.Unread: TNotificationQuery;
begin
  Result := Filter('read_at IS NULL', []);
end;

function TNotificationQuery.Read: TNotificationQuery;
begin
  Result := Filter('read_at IS NOT NULL', []);
end;

function TNotificationQuery.OfType(const Name: string): TNotificationQuery;
begin
  Result := Filter('type = ?', [Name]);
end;

function TNotificationQuery.Limit(N: Integer): TNotificationQuery;
begin
  if N < 1 then raise ENotification.Create('Limit must be greater than zero');
  FLimit := N;
  Result := Self;
end;

{ the SET parameters come before the WHERE ones }
function Values(const First: array of TDbValue; const Q: TNotificationQuery): TDbValues;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(First) + Length(Q.FParams));
  for I := 0 to High(First) do Result[I] := First[I];
  for I := 0 to High(Q.FParams) do Result[Length(First) + I] := Q.FParams[I];
end;

function TNotificationQuery.Get: TManagedList;
var
  Rows, R: TJson;
  Sql: string;
  N: TDatabaseNotification;

  procedure Date(const Name: string);
  begin
    if R.Find(Name).Kind = jkNull then N.Put(Name, TObject(nil))
    else N.Put(Name, Carbon.Parse(R.Find(Name).AsString).ToDateTime);
  end;

begin
  Sql := 'SELECT id, type, data, read_at, created_at FROM notifications WHERE ' + FWhere + ' ORDER BY created_at DESC, id DESC';
  if FLimit > 0 then Sql := Sql + ' LIMIT ' + IntToStr(FLimit);
  Rows := Db.Select(Sql, Values([], Self));
  Result := TManagedList.Create;
  R := Rows.First;
  while R <> nil do
  begin
    N := TDatabaseNotification.New(jkObject);
    N.Put('id', R.Find('id').AsString);
    N.Put('type', R.Find('type').AsString);
    if R.Find('data').Kind = jkString then N.Add('data', ParseJson(R.Find('data').AsString))
    else N.Add('data', R.Find('data').Clone);
    Date('read_at');
    Date('created_at');
    Result.Add(N);
    R := R.Next;
  end;
end;

function TNotificationQuery.Find(const Id: string): TDatabaseNotification;
var
  L: TManagedList;
begin
  L := Filter('id = ?', [Id]).Get;
  if L.Count = 0 then Result := nil else Result := TDatabaseNotification(L[0]);
end;

function TNotificationQuery.Count: Int64;
begin
  Result := Db.Scalar('SELECT COUNT(*) FROM notifications WHERE ' + FWhere, Values([], Self)).AsInt;
end;

function TNotificationQuery.MarkAsRead: Int64;
var
  T: TDateTime;
begin
  T := Carbon.Now.ToDateTime;
  Result := Db.Execute('UPDATE notifications SET read_at = ?, updated_at = ? WHERE ' + FWhere + ' AND read_at IS NULL', Values([T, T], Self));
end;

function TNotificationQuery.MarkAsUnread: Int64;
begin
  Result := Db.Execute('UPDATE notifications SET read_at = NULL, updated_at = ? WHERE ' + FWhere + ' AND read_at IS NOT NULL',
    Values([Carbon.Now.ToDateTime], Self));
end;

function TNotificationQuery.Delete: Int64;
begin
  Result := Db.Execute('DELETE FROM notifications WHERE ' + FWhere, Values([], Self));
end;

function TDatabaseNotification.NotificationId: string;
begin
  Result := Find('id').AsString;
end;

function TDatabaseNotification.NotificationType: string;
begin
  Result := Find('type').AsString;
end;

function TDatabaseNotification.Data: TJson;
begin
  Result := Find('data');
end;

function TDatabaseNotification.IsRead: Boolean;
begin
  Result := Find('read_at').Kind <> jkNull;
end;

procedure TDatabaseNotification.MarkAsRead;
var
  T: TDateTime;
begin
  if IsRead then Exit;
  T := Carbon.Now.ToDateTime;
  Db.Execute('UPDATE notifications SET read_at = ?, updated_at = ? WHERE id = ?', [T, T, NotificationId]);
  Put('read_at', T);
end;

procedure TDatabaseNotification.MarkAsUnread;
begin
  if not IsRead then Exit;
  Db.Execute('UPDATE notifications SET read_at = NULL, updated_at = ? WHERE id = ?', [Carbon.Now.ToDateTime, NotificationId]);
  Put('read_at', TObject(nil));
end;

procedure TDatabaseNotification.Delete;
begin
  Db.Execute('DELETE FROM notifications WHERE id = ?', [NotificationId]);
end;

{ ---------- tests ---------- }

procedure TNotificationSender.Fake;
begin
  Restore;
  FFaking := True;
end;

procedure TNotificationSender.Restore;
begin
  FFaking := False;
  FSent := nil;
  FCount := 0;
end;

{ Who '' = anyone }
function TNotificationSender.Matching(const Who: string; C: TNotificationClass): Integer;
var
  I: Integer;
begin
  Expect(FFaking, 'Call Notification.Fake first');
  Result := 0;
  for I := 0 to FCount - 1 do
    if (FSent[I].Cls = C) and ((Who = '') or (FSent[I].Who = Who)) then Inc(Result);
end;

procedure TNotificationSender.AssertSentTo(Notifiable: TObject; C: TNotificationClass; Times: Integer);
var
  N: Integer;
begin
  N := Matching(WhoIs(Notifiable), C);
  if Times < 0 then Expect(N > 0, C.ClassName + ' was not sent to ' + WhoIs(Notifiable))
  else Expect(N = Times, Format('%s was sent %d time(s) to %s, not %d', [C.ClassName, N, WhoIs(Notifiable), Times]));
end;

procedure TNotificationSender.AssertSentTo(Notifiable: TObject; C: TNotificationClass; const Values: array of TJsonValue);
var
  I: Integer;
begin
  AssertSentTo(Notifiable, C);
  for I := 0 to FCount - 1 do
    if (FSent[I].Cls = C) and (FSent[I].Who = WhoIs(Notifiable)) and DataMatches(FSent[I].Data, Values) then Exit;
  Expect(False, C.ClassName + ' was sent, but not with these values');
end;

procedure TNotificationSender.AssertNotSentTo(Notifiable: TObject; C: TNotificationClass);
begin
  AssertSentTo(Notifiable, C, 0);
end;

procedure TNotificationSender.AssertSentOnDemand(C: TNotificationClass);
begin
  Expect(Matching('*', C) > 0, C.ClassName + ' was not sent to an anonymous recipient');
end;

procedure TNotificationSender.AssertSentTimes(C: TNotificationClass; Times: Integer);
var
  N: Integer;
begin
  N := Matching('', C);
  Expect(N = Times, Format('%s was sent %d time(s), not %d', [C.ClassName, N, Times]));
end;

procedure TNotificationSender.AssertCount(Count: Integer);
begin
  Expect(FFaking, 'Call Notification.Fake first');
  Expect(FCount = Count, Format('%d notification(s) sent, not %d', [FCount, Count]));
end;

procedure TNotificationSender.AssertNothingSent;
begin
  AssertCount(0);
end;

initialization
  Main := TNotificationSender.Create;
  RegisterJob([TSendQueuedNotification]);

finalization
  FreeAndNil(Main);

end.
