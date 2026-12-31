# Notificações

Uma notificação é um aviso curto para alguém, como "seu pedido foi pago". Você escreve uma vez e escolhe por quais canais ela sai: e-mail, banco ou um canal seu.

A unit é `Clermont.Notifications`. Crie a classe, e também a tabela se for usar o canal `database`:

```bash
./clermont make:notification OrderPaid
./clermont make:notifications-table
```

## Escreva uma notificação

`Via` lista os canais, e há um método para cada formato:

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

`ToMail` também pode devolver um `TMailable` do seu app.

## Envie

Envie para um model ou para um endereço que não está no seu banco:

```pascal
Notify(User, TOrderPaid.Create(5));
Notification.Route('mail', 'guest@example.com').Route('sms', '1998').Notify(TOrderPaid.Create(5));
Notification.Route('sms', '1998').NotifyNow(TOrderPaid.Create(5));
```

`Notify` aceita também uma coleção de models.

### Pela fila

Com `ShouldQueue`, cada destinatário e canal vira um [job](queues.md).

- `Delay`, `OnQueue` e `AfterCommit` são definidos ao criar a notificação.
- `ViaQueue(Channel)`, `ViaConnection`, `WithDelay`, `ShouldSend`, `AfterSending`, `Middleware` e `Failed` podem ser sobrescritos na classe.

## Canais e endereços

O e-mail vai para a propriedade `Email` do model. Para usar outro endereço ou outro canal, faça isto no boot:

```pascal
Notification.Extend('sms', TSmsChannel);
Notification.RouteUsing(TUser, UserRoute);
```

O seu canal é um `TSmsChannel = class(TNotificationChannel)` com um método `Send(Notifiable, Message)`. O endereço vem de `Notification.RouteFor(Notifiable, 'sms', Message)`.

## Leia as notificações do banco

`UnreadNotifications(User).Get` pode ir direto para a resposta.

`Notifications(User)` oferece `.Unread`, `.Read`, `.OfType`, `.Limit`, `.Find(Id)`, `.Count`, `.MarkAsRead`, `.MarkAsUnread` e `.Delete`. O `Find` só acha as notificações desse usuário.

A coluna `type` guarda o nome da classe, ou o que `DatabaseType` devolver.

## Teste suas notificações

`Notification.Fake` anota as notificações em vez de enviar:

```pascal
Notification.Fake;
Notification.AssertSentTo(User, TOrderPaid, ['Number', 5]);
Notification.AssertSentOnDemand(TOrderPaid);
Notification.Restore;
```
