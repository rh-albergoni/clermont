# Eventos

Um evento diz que algo aconteceu. Os listeners reagem a ele. O código que cria o pedido não precisa saber quem baixa o estoque nem quem escreve para o cliente.

A unit é `Clermont.Events`. Crie as classes com estes comandos:

```bash
./clermont make:event OrderCreated
./clermont make:listener NotifyCustomer --event=OrderCreated --queued
```

## Defina e dispare um evento

O evento leva os dados em propriedades `published`:

```pascal
TOrderCreated = class(TEvent)
published
  property Order: TOrder read FOrder write FOrder;
end;

TOrderCreated.Create(Order).Dispatch;
Event.Dispatch(TOrderCreated.Create(Order));
```

As duas últimas linhas fazem a mesma coisa.

## Escreva listeners

O tipo genérico diz ao framework qual evento o listener quer, e a unit se registra sozinha. Services `published` são injetados.

```pascal
TDeductStock = class(TListener<TOrderCreated>)
TNotifyCustomer = class(TListener<TOrderCreated>, ShouldQueue)

procedure TDeductStock.Handle(Event: TOrderCreated);
begin
  if Event.Order.Total = 0 then Event.StopPropagation;
end;

initialization
  RegisterListener([TDeductStock, TNotifyCustomer]);
```

Você também pode registrar os listeners por conta própria:

- `Event.Listen(TOrderCreated, TDeductStock)`
- `Event.Listen<TOrderCreated, TDeductStock>`
- `Event.Listen(TOrderCreated, Func)`
- `Event.Listen('TOrder*', Func)`

Quem ouve uma classe ouve também as descendentes. Registrar o mesmo listener duas vezes não duplica nada.

### Listeners na fila

Marque o listener com `ShouldQueue` e ele roda no worker. Com `ShouldQueueAfterCommit`, ele espera o commit.

- As opções ficam em `Configure`, como nos [jobs](queues.md).
- Você pode sobrescrever `ShouldBeQueued(Event)`, `WithDelay(Event)`, `Middleware(Event)`, `UniqueId(Event)` e `Failed(Event, E)`.
- `Release`, `Attempts` e os demais funcionam dentro do `Handle`.

### Subscribers

Um subscriber junta vários listeners em uma classe só:

```pascal
procedure TOrderSubscriber.Subscribe(Events: TEventDispatcher);
begin
  Events.Listen<TOrderCreated>(OnCreate);
end;

Event.Subscribe(TOrderSubscriber);
```

## Dispare depois do commit

Declare o evento como `TOrderCreated = class(TEvent, ShouldDispatchAfterCommit)` e ele só sai depois que a transação é confirmada. Um rollback descarta o evento.

`Event.Defer(Method)` segura os eventos até o fim do método.

## Eventos do framework

O framework dispara estes eventos, e você pode ouvir qualquer um deles:

- Fila: `TJobProcessing`, `TJobProcessed`, `TJobExceptionOccurred`, `TJobReleased`, `TJobFailed`, `TJobTimedOut` e `TQueueBusy`.
- Agendador: `TScheduledTaskStarting`, `TScheduledTaskFinished`, `TScheduledTaskFailed` e `TScheduledTaskSkipped`.
- Autenticação: veja [Autenticação](authentication.md).

Rode `./clermont event:list` para ver todos os eventos e seus listeners.

## Teste seus eventos

`Event.Fake` anota os eventos em vez de chamar os listeners:

```pascal
Event.Fake;
Event.AssertDispatched(TOrderCreated, ['Order', Order]);
Event.AssertDispatchedTimes(TOrderCreated, 1);
Event.Restore;
```

Você também tem `AssertNotDispatched`, `AssertNothingDispatched` e `AssertListening`.
