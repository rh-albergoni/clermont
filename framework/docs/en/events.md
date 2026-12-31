# Events

An event says that something happened. Listeners react to it. The code that creates an order doesn't need to know who updates the stock or who writes to the customer.

The unit is `Clermont.Events`. Create the classes with these commands:

```bash
./clermont make:event OrderCreated
./clermont make:listener NotifyCustomer --event=OrderCreated --queued
```

## Define and dispatch an event

An event carries its data in `published` properties:

```pascal
TOrderCreated = class(TEvent)
published
  property Order: TOrder read FOrder write FOrder;
end;

TOrderCreated.Create(Order).Dispatch;
Event.Dispatch(TOrderCreated.Create(Order));
```

The last two lines do the same thing.

## Write listeners

The generic type tells the framework which event the listener wants, and the unit registers itself. `published` services are injected.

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

You can also register listeners yourself:

- `Event.Listen(TOrderCreated, TDeductStock)`
- `Event.Listen<TOrderCreated, TDeductStock>`
- `Event.Listen(TOrderCreated, Func)`
- `Event.Listen('TOrder*', Func)`

A listener for a class also hears its descendants. Registering the same listener twice doesn't duplicate it.

### Queued listeners

Mark the listener with `ShouldQueue` and it runs in the worker. With `ShouldQueueAfterCommit`, it waits for the commit.

- Set the options in `Configure`, just like in [jobs](queues.md).
- You can override `ShouldBeQueued(Event)`, `WithDelay(Event)`, `Middleware(Event)`, `UniqueId(Event)` and `Failed(Event, E)`.
- `Release`, `Attempts` and the rest work inside `Handle`.

### Subscribers

A subscriber groups several listeners in one class:

```pascal
procedure TOrderSubscriber.Subscribe(Events: TEventDispatcher);
begin
  Events.Listen<TOrderCreated>(OnCreate);
end;

Event.Subscribe(TOrderSubscriber);
```

## Dispatch after the commit

Declare the event as `TOrderCreated = class(TEvent, ShouldDispatchAfterCommit)` and it goes out only after the transaction commits. A rollback discards it.

`Event.Defer(Method)` holds the events back until the method ends.

## Framework events

The framework dispatches these events, and you can listen to any of them:

- Queue: `TJobProcessing`, `TJobProcessed`, `TJobExceptionOccurred`, `TJobReleased`, `TJobFailed`, `TJobTimedOut` and `TQueueBusy`.
- Scheduler: `TScheduledTaskStarting`, `TScheduledTaskFinished`, `TScheduledTaskFailed` and `TScheduledTaskSkipped`.
- Authentication: see [Authentication](authentication.md).

Run `./clermont event:list` to see every event and its listeners.

## Test your events

`Event.Fake` records the events instead of calling the listeners:

```pascal
Event.Fake;
Event.AssertDispatched(TOrderCreated, ['Order', Order]);
Event.AssertDispatchedTimes(TOrderCreated, 1);
Event.Restore;
```

You also have `AssertNotDispatched`, `AssertNothingDispatched` and `AssertListening`.
