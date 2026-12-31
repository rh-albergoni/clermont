# Queues

Some work is too slow to do while the client waits: sending an invoice, importing a spreadsheet. Put it in a job, and a worker runs it in the background.

The units are `Clermont.Queue` and `Clermont.Queue.Middleware`. With `Clermont.Providers` in your app, everything is already wired up. Create a job with `./clermont make:job SendInvoice`.

## Write a job

A job is a class with its options in `Configure` and its work in `Handle`:

```pascal
TSendInvoice = class(TJob)
published
  property Order: TOrder read FOrder write FOrder;                      { data: only the key goes }
  property Copies: Integer read FCopies write FCopies;                  { data }
  property Invoices: TInvoiceService read FInvoices write FInvoices;    { dependency: injected }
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

initialization
  RegisterJob([TSendInvoice, TReindex, TImport]);
```

### Data or dependency?

Each `published` property is either data, which travels with the job, or a dependency, which the container fills in when the job runs.

- **Dependency**: an interface, a class registered in the container, or a class that inherits from `TInjectable` or `TService`. It isn't saved.
- **Data**: every other `published` property with `read` and `write`. That covers numbers, UTF-8 text, dates, money, booleans, enums, sets, arrays of those types, `TJson`, models, collections of models and plain objects.
- **Models**: only the key is saved. The worker reads the model from the database again, without global scopes and even if it was soft deleted.
- To leave a property out, mark it `stored False`.

A model that goes in a list, or that receives notifications through the queue, needs `RegisterTypes([TOrder, TUser]);`. The `make:model` command already adds it.

### Jobs can run more than once

The guarantee is *at least once*. A job leaves the queue only after it finishes. If the process dies halfway, the job comes back after `retry_after`, so write jobs that can safely run again.

## Dispatch jobs

Create the job, set its options and call `Dispatch`:

```pascal
TSendInvoice.Create(Order).Dispatch;
TSendInvoice.Create(Order, 2).OnQueue('urgent').Delay(60).AfterCommit.Dispatch;
TSendInvoice.Create(Order).DispatchIf(Order.Total > 0);
TSendInvoice.Create(Order).DispatchSync;
Bus.Chain([TSendInvoice.Create(Order), TImport.Create(1)]).CatchDo(ChainBroke).Dispatch;
Bus.Batch([TImport.Create(1), TImport.Create(2)]).Name('Spreadsheet').ThenDo(ImportReady).AllowFailures.Dispatch;
Bus.Bulk([TImport.Create(1), TImport.Create(2)]);
```

Options come **before** `Dispatch`. Pascal has no way to know that the line is over, so `Dispatch(Job).OnQueue(...)` would send the job too early. Without `.Dispatch` at the end, nothing is sent.

`Dispatch` returns the uuid, or `''` if the job is unique and already in the queue.

You can also use `DispatchUnless`, `DispatchAfterResponse`, `BeforeCommit`, `WithoutDelay`, `PrepareForDispatch`, `Queue.Push` and `Queue.Later`.

### Chains and batches

A chain runs its jobs one after the other. A batch runs them in any order and tells you when they're all done.

Register the functions they call at boot, because another process is the one that calls them:

```pascal
Bus.BatchCallback('import.ready', ImportReady);
Bus.ChainCallback('chain.broke', ChainBroke);
Queue.Route(TImport, 'heavy', 'redis');
```

- `ThenDo`, `CatchDo` and `FinallyDo` on a batch also accept a job.
- Inside a job you have `Batch.Cancelled`, `Batch.Add`, `Batch.Cancel`, `PrependToChain` and `AppendToChain`.
- A controller can return `Bus.FindBatch(Id)` directly.
- A batch with no jobs starts out finished and doesn't call the callbacks. In the middle of a chain, the chain moves on.

## Options and control

Set these in `Configure`:

| Option | What it does |
| --- | --- |
| `Tries` | Number of attempts. 0 means no limit |
| `Backoff` | Seconds to wait before each retry |
| `RetryFor` | Seconds during which the job may retry. Takes the place of `Tries` |
| `MaxExceptions` | Exceptions allowed before giving up |
| `Timeout` | Seconds the job may run |
| `FailOnTimeout` | Fail on a timeout instead of retrying |
| `DeleteWhenMissingModels` | Delete the job if its model no longer exists |

### Unique and encrypted jobs

Mark the class with an interface:

```pascal
TReindex = class(TJob, ShouldBeUnique, ShouldBeEncrypted)
```

`ShouldBeUnique` uses `UniqueId` and `UniqueFor`. There's also `ShouldBeUniqueUntilProcessing`.

- The lock lives in the cache, and the worker must be able to see it. With `CACHE_STORE=array`, the dispatch raises an error.
- If the transaction around the dispatch rolls back, the lock goes with it.
- `DispatchSync` always runs the job and ignores the lock.

### Inside Handle

You can call `Release(10)`, `ReleaseUsingBackoff`, `Fail('reason')`, `Delete`, `Attempts` and `Interrupted`. The first four take effect when `Handle` ends, after any transaction left open is rolled back.

Long jobs should check `Interrupted` from time to time:

```pascal
if Interrupted then      { SIGTERM, or the job ran out of time }
begin
  Release;
  Exit;
end;
```

### Middleware

Middleware wraps a job. The framework ships with `TRateLimited`, `TWithoutOverlapping`, `TThrottlesExceptions`, `TSkip`, `TRelease`, `TFailOnException` and `TSkipIfBatchCancelled`. Return the ones you want from the job's `Middleware` function:

```pascal
Result := [TWithoutOverlapping.Create(IntToStr(Order.Id)).ReleaseAfter(60), TRateLimited.Create('tax')];
```

## Run the worker

The worker takes jobs from the queue and runs them:

```bash
./clermont queue:work redis --queue=high,default --workers=8 --tries=3 --timeout=60
```

One process runs several threads, and you can have many processes on many machines. `DB_POOL` must be at least as large as `--workers`.

Other options: `--once`, `--stop-when-empty`, `--max-jobs`, `--max-time`, `--memory`, `--sleep`, `--rest`, `--backoff`, `--force` and `--quiet`.

### Restarts and shutdown

- **Built-in supervisor**: the command starts a child process and replaces it if it crashes or uses too much memory. Turn it off with `--no-supervisor`.
- **SIGTERM** and `queue:restart`: the worker finishes the jobs in progress and exits with 0. Give systemd or Docker more time than your longest job takes.

### When a job times out

A thread can't be killed safely, so this is what happens:

1. The worker takes the job away from the thread.
2. A new process takes over the queue right away.
3. The other jobs in the old process finish.
4. Only then does the stuck job go back to the queue, or fail, and the old process exits.

Until then, whatever the stuck thread does still happens, so set limits on external calls too. `--max-jobs` and `--max-time` start over in the new process.

`retry_after` (in `config/queue.pas`) must be greater than your longest `Timeout`, or the job runs twice.

### Queue commands

| Command | What it does |
| --- | --- |
| `queue:restart` | Tells the workers to finish their jobs and exit |
| `queue:pause`, `queue:continue` | Pause and resume queues |
| `queue:failed` | Lists the failed jobs |
| `queue:retry`, `queue:retry-batch` | Send failed jobs back to the queue |
| `queue:forget`, `queue:flush` | Delete one failed job, or all of them |
| `queue:prune-failed`, `queue:prune-batches` | Delete old records |
| `queue:clear` | Deletes the jobs in a queue |
| `queue:monitor` | Warns you when a queue gets too big |

`queue:restart`, `queue:pause` and `queue:continue` signal the workers through the cache, so use `file`, `database` or `redis`.

## Connections

- `database`: uses the `jobs` table and `SKIP LOCKED`. A `Dispatch` inside a transaction is part of that transaction.
- `redis`: uses a Redis server.
- `sync`: runs the job right away.
- `deferred`: runs it after the response, in the same process.
- `null`: throws the job away.

The job format is specific to Clermont. Another system can't run these jobs, and Clermont can't run jobs from another system.

With this queue, `Mail.Queue` and `Mail.Later` become jobs. Other modules can use `Queue.Handler('name', Proc)` and `Queue.PushCall('name', Text)`.

## Test your jobs

`Queue.Fake` records the jobs instead of sending them, so you can check what was dispatched:

```pascal
Queue.Fake;
Queue.AssertPushed(TSendInvoice, 4);
Queue.AssertPushed(TSendInvoice, ['Copies', 2, 'Order', Order]);
Queue.AssertPushedOn('urgent', TSendInvoice);
Bus.AssertChained([TSendInvoice, TImport]);
Bus.AssertBatched('Spreadsheet', 2);
Queue.Restore;
```

To test a single job without a queue:

```pascal
Job.WithFakeQueueInteractions;
Job.Handle;
Job.AssertReleased(30);
```

`Job.WithFakeBatch` gives the job a fake batch.
