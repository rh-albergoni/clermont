# Notifications

A notification is a short message to someone, such as "your order was paid". You write it once and choose the channels it goes through: email, database or one of your own.

The unit is `Clermont.Notifications`. Create the class, and the table if you use the `database` channel:

```bash
./clermont make:notification OrderPaid
./clermont make:notifications-table
```

## Write a notification

`Via` lists the channels, and there's one method for each format:

```pascal
TOrderPaid = class(TNotification, ShouldQueue)
published
  property Number: Integer read FNumber write FNumber;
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
```

`ToMail` can also return one of your own `TMailable` classes.

## Send it

Send to a model, or to an address that isn't in your database:

```pascal
Notify(User, TOrderPaid.Create(5));
Notification.Route('mail', 'guest@example.com').Route('sms', '1998').Notify(TOrderPaid.Create(5));
Notification.Route('sms', '1998').NotifyNow(TOrderPaid.Create(5));
```

`Notify` also accepts a collection of models.

### Through the queue

With `ShouldQueue`, each recipient and channel becomes a [job](queues.md).

- Set `Delay`, `OnQueue` and `AfterCommit` when you create the notification.
- Override `ViaQueue(Channel)`, `ViaConnection`, `WithDelay`, `ShouldSend`, `AfterSending`, `Middleware` and `Failed` in the class.

## Channels and addresses

Email goes to the model's `Email` property. To use another address or add another channel, do this at boot:

```pascal
Notification.Extend('sms', TSmsChannel);
Notification.RouteUsing(TUser, UserRoute);
```

Your channel is a `TSmsChannel = class(TNotificationChannel)` with a `Send(Notifiable, Message)` method. It gets the address from `Notification.RouteFor(Notifiable, 'sms', Message)`.

## Read notifications from the database

`UnreadNotifications(User).Get` can go straight into the response.

`Notifications(User)` gives you `.Unread`, `.Read`, `.OfType`, `.Limit`, `.Find(Id)`, `.Count`, `.MarkAsRead`, `.MarkAsUnread` and `.Delete`. `Find` only finds notifications that belong to that user.

The `type` column stores the class name, or whatever `DatabaseType` returns.

## Test your notifications

`Notification.Fake` records the notifications instead of sending them:

```pascal
Notification.Fake;
Notification.AssertSentTo(User, TOrderPaid, ['Number', 5]);
Notification.AssertSentOnDemand(TOrderPaid);
Notification.Restore;
```
