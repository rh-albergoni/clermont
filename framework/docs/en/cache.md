# Cache and rate limiting

Store the result of slow work and reuse it. The same storage also gives you locks and rate limits.

The units are `Clermont.Cache`, `Clermont.Cache.Database` (turns on the `database` driver) and `Clermont.RateLimiter`. There are compiled examples in `framework/tests/examples_infra.pas`.

## Store and read values

| To | Use |
| --- | --- |
| Read and write | `Cache.Get('k', 'x')` / `Cache.Put('k', Value, 60)` / `Cache.Put('k', Value)` |
| Other operations | `Add` `Forever` `Forget` `Flush` `Has` `Missing` `Pull` `Increment` `Touch` |
| Several at once | `Cache.Many(['a','b'])` / `Cache.PutMany(['a', 1, 'b', 'x'], 60)` |
| Read or compute | `Cache.Remember('k', 60, Service.Generate)`, or with an argument, `Cache.Remember('user:' + Id, 60, Load, Id)` |
| Serve the old value while it refreshes | `Cache.Flexible('k', 5, 10, Func)` |
| Group by tag | `Cache.Tags(['a','b']).Put(...)`, `Cache.Tags('a').Flush` (array, redis, null) |
| Choose the store | `Cache.Store('redis')` |

You can store a `string`, an integer, a boolean, a `Double` or a `TJson` (or any object that becomes JSON). `Get` converts the value for you:

```pascal
Cache.Put('name', 'Anna', 600);
Name := Cache.Get('name');          { string }
Total := Cache.Get('total', 0);     { Integer }
Summary := Cache.Remember('summary', 600, Service.Generate); { a new TJson on every read }
```

### Compute a missing value

Pass `Remember` a function or a method with no parameters that returns `TCacheValue`. Any of the types above works as the result:

```pascal
function TCategoryRepository.BuildList: TCacheValue;
begin
  Result := TCategoryResource.Collection(TCategory.OrderBy('name').Get);
end;
```

- **Remember**: if the value is missing, one thread computes it and the others in the same process wait for the result. `CacheNull` isn't stored.
- **Flexible**: a plain function refreshes in the background. A method refreshes before responding, because its object may belong to the request, and only the first caller waits.

## Locks

A lock makes sure only one process does something at a time.

| To | Use |
| --- | --- |
| Take a lock | `Cache.Lock('x', 10).Get(Proc)` / `.Block(5)` |
| Release it in another process | `Cache.RestoreLock(Name, Owner)`. First call `Lock.Detach` and pass `Lock.Owner` to the job |
| Run one at a time | `Cache.WithoutOverlapping('x', Proc)` |

A lock created in a request is released when the request ends, even after an exception.

## Rate limiting

Count how many times something happened and refuse the excess:

```pascal
if not RateLimiter.Attempt('send:' + Id, 5) then Abort(429, '...');

function ApiLimit(Request: TObject): TLimits;   { named limiter }
begin
  Result := [Limit.PerMinute(60).By('ip'), Limit.PerDay(1000).By('account')];
end;
RateLimiter.Define('api', ApiLimit);
```

You also have `TooManyAttempts`, `Hit`, `Increment`, `Remaining`, `AvailableIn` and `Clear`. Counting is an atomic cache operation.

This is what the `throttle` middleware uses, and you can call it yourself:

```pascal
Limit := RateLimiter.Throttle(Key, 60, 60);
Limit := RateLimiter.Throttle('api', RateLimiter.Resolve('api', Request));
```

The result has `Limit.Allowed`, `Limit.Headers` (ready for `EHttp.Headers`), `Limit.RetryAfter` and `Limit.Blocked` (the index of the limit, for `OnExceeded`).

## Drivers

- **array**: memory of the process, in 64 parts with their own locks, up to `CACHE_ARRAY_MB` (64). Each process has its own.
- **file**: shared by the processes on one machine.
- **database**: uses its own connections (`DB_CACHE_POOL`, 4), so a rollback doesn't undo a counter or a lock.
- **redis**: shared by every machine that uses the same server.
- **null**: stores nothing.

Set these in `.env`:

- `CACHE_STORE`: a new project uses `file`. If nothing is set, it's `array`.
- `CACHE_PREFIX`, `CACHE_PATH`, `CACHE_ARRAY_MB` and `CACHE_LIMITER`.
- `REDIS_CACHE_CONNECTION`: `cache` by default.

### Cache tables

The `database` driver needs two tables. Create their migration with `./clermont make:cache-table`. For MySQL, the SQL is also in the constants `CacheTableSql` and `CacheLocksTableSql`.

| Table | Columns |
| --- | --- |
| `cache` | `key` varchar(255) primary key, `value` mediumtext, `expiration` bigint with an index |
| `cache_locks` | `key` varchar(255) primary key, `owner` varchar(255), `expiration` bigint with an index |

Use the `utf8mb4_bin` collation. With the default one, `Key` and `key` would be the same item. To delete expired rows, call `Cache.Prune`.

## Clear the cache

```bash
./clermont cache:clear redis --tags=a,b
./clermont cache:forget key redis
```

The store and the tags are optional. The `array` cache lives in the memory of each process, so you can't clear the server's from the terminal.
