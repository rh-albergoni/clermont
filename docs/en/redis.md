# Redis

The unit `Clermont.Redis` has the framework's own Redis client (RESP2), with a connection pool. There is nothing to install on the
application server.

## Using Redis

Once the connection is set in `.env`, call `Redis` anywhere in your app:

| To | Write |
| --- | --- |
| Read and write | `Redis.Get('k')`, `Redis.TryGet('k', Value)` / `Redis.Put('k', 'v', 60)` (`set` is a reserved word) |
| Run any command | `Redis.Command(['LRANGE', 'k', '0', '-1']).AsStrings` (without the prefix) |
| Send several commands at once | `Replies := Redis.Pipeline.Put('a', '1').Incr('b').Execute` / `Redis.Transaction...Execute` |
| Run a Lua script | `Redis.Eval(Script, [Keys], [Args])` (uses EVALSHA) |
| Use another connection | `Redis.Connection('x')`, created with `AddConnection` |

There are also methods for keys, hashes, lists (`BLPop` waits for an item), sets, sorted sets and `Publish`.

## Refused commands and errors

`Command` and `Pipeline` refuse `SELECT`, `MULTI`, `WATCH`, `SUBSCRIBE` and others that change the connection. The connection goes back
to the pool, and the next request would inherit that state. Use `Transaction` instead, or `AddConnection` for another database.

A command that was sent is **never** repeated automatically, so one INCR never counts twice. Only the connection attempt is retried.

The errors are `ERedis` (the server rejected the command), `ERedisLost` (no connection, or it dropped) and `ERedisBusy` (no free connection in the pool).

## Configuration

Set these in `.env`:

| Variable | What it sets |
| --- | --- |
| `REDIS_URL` | everything in one address, instead of `REDIS_HOST` |
| `REDIS_HOST` | server, or a socket such as `/path/redis.sock` |
| `REDIS_PORT`, `REDIS_USERNAME`, `REDIS_PASSWORD` | port and login |
| `REDIS_DB`, `REDIS_CACHE_DB` | main database and cache database |
| `REDIS_PREFIX` | prefix of the keys |
| `REDIS_TLS` | `require` or `insecure`, which does not verify the certificate |
| `REDIS_CA_FILE` | certificate authority file |
| `REDIS_POOL` | number of connections |
| `REDIS_MAX_RETRIES`, `REDIS_BACKOFF_BASE` | connection retries and the wait between them |
