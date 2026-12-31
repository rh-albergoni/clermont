# Logging

Record what happens in your app so you can find out later what went wrong. The unit is `Clermont.Log`.

A line looks like this:

```text
[2026-12-31 03:00:00] production.ERROR: message {"id":5}
```

## Write to the log

```pascal
Log.Info('Order {id} paid', ['id', Order.Id]);
Log.Error('Order failed', ['exception', E]);
Log.WithContext(['request-id', Str.Uuid]);           { until the request ends, on this channel }
Log.ShareContext(['user', 7]);                       { same, on every channel }
Log.Channel('journal').Error('Order failed', ['id', 5]);
Log.Stack(['journal', 'slack']).Warning('Stock low');
Context.Add('trace_id', TraceId);                    { comes after the context }
```

To carry `Context` into a job, use `Context.Dehydrate` and `Context.Hydrate`.

## Channels

A channel is a place where messages go. Add yours at boot with `Log.AddChannel`, before or after `SetDefault`. Any `stack` that names the channel is rebuilt.

The drivers are `single`, `daily`, `stderr`, `stdout` (one JSON object per line), `stack`, `null`, `array` (for tests), `slack` and `webhook`.

## What happens under load

The request only builds the line in memory. One thread per channel writes in batches, up to 200 ms later. Messages at `error` or above are written right away.

- On a normal shutdown, including `Halt`, nothing is lost. With `kill -9` or a power failure, you lose what hasn't been written yet.
- If writing can't keep up (`MaxPending`, 32 MB), messages below `error` are dropped and the log says how many. The request never waits.

## Sensitive data

- Line breaks and control characters in a message become `\n` and `\x1b`, so nobody can forge a log line.
- Keys such as `password`, `secret`, `token` and `authorization` come out as `[hidden]`, at any level of the `TJson`. Add others with `Log.Hide(['cpf'])`.
- This doesn't cover secrets written in the middle of the message.

## Settings

Set these in `.env`:

| Variable | Default |
| --- | --- |
| `LOG_CHANNEL` | `stack` |
| `LOG_STACK` | `single` |
| `LOG_LEVEL` | `debug` |
| `LOG_DAILY_DAYS` | `14` |
| `LOG_PATH` | `storage/logs/clermont.log` |
| `LOG_SLACK_WEBHOOK_URL` | empty |
| `LOG_SLACK_USERNAME` | `Clermont Log` |
| `APP_ENV` | `production` |

`APP_ENV` is the name that shows up in each line. The `.env` of a new project sets `LOG_STACK` to `single,stderr`.
