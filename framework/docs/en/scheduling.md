# Task scheduling

Keep your recurring tasks in code, next to the rest of the app. The server needs a single cron line.

## Define tasks

The unit is `Clermont.Schedule`, and the tasks go in `routes/console.pas`:

```pascal
Schedule.Command('report:generate --month').MonthlyOn(1, '6:00').When(MonthClosed);
Schedule.Command('emails:send').Weekdays.Hourly.Between('8:00', '18:00').Timezone('America/Sao_Paulo');
Schedule.Job(TImport).EveryFiveMinutes.WithoutOverlapping;
Schedule.Call(CleanTemporaryFiles).Name('clear temporary').Daily.OnOneServer;
Schedule.Exec('pg_dump store > /backup/store.sql').DailyAt('3:00').RunInBackground.PingOnFailure('https://hc.example.com/x');
Schedule.Command('queue:watcher').EveryTenSeconds.RunInBackground;
Schedule.Shared.Daily.OnOneServer.Group(Daily);
```

### When a task runs

- Besides the ready-made frequencies, `Cron('...')` also accepts `L`, `LW`, `15W`, `5L`, `1#2` and `@daily`.
- `When` and `Skip` take a function, which is called every time.
- `Between` includes both ends.
- In a time zone with daylight saving time, an hour that doesn't exist is skipped. An hour that repeats runs twice.

### How a task runs

- `Command` runs inside `schedule:run`. With `RunInBackground`, it runs in another process.
- `SendOutputTo` and `AppendOutputTo` save the output to a file.
- `Before` takes a `procedure`. `After`, `OnSuccess` and `OnFailure` take a `procedure` or a `procedure(const Output: string)`.

### Locks

`WithoutOverlapping` and `OnOneServer` use the cache, and the other processes must be able to see it. Use `file` on a single machine, and `database` or `redis` on several. With `array`, the command warns you that the lock has no effect.

## Run the scheduler

On the server, add one line to cron, or keep a `schedule:work` process running:

```text
* * * * * /path/to/app schedule:run >> /dev/null 2>&1
```

If you have tasks that run every few seconds, `schedule:run` stays up until the minute ends. When you deploy, call `schedule:interrupt`.

These commands help you day to day:

| Command | What it does |
| --- | --- |
| `schedule:list` | Lists the tasks |
| `schedule:test --name=x` | Runs a task now. Part of the name is enough, as long as only one task has it |
| `schedule:pause`, `schedule:continue` | Pause and resume the scheduler |
| `schedule:clear-cache` | Releases the locks |

## Test your schedule

Freeze the clock with `Carbon.SetTestNow` and call `Schedule.Run`.
