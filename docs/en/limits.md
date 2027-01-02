# What is not included, and why

Clermont does not try to do everything. This chapter lists what you may look for and not find, the reason, and what to use instead. Check it before you spend time searching.

Four reasons explain most of the list:

- Free Pascal 3.2.2 has no anonymous functions and no information about methods at run time.
- Everything is compiled into one executable, so there is nothing to discover or cache at startup.
- The supported databases are MySQL 8 and SQLite.
- It is an API framework, with no pages and no sessions.

## Database: migrations, seeders and factories

### Commands

- **`--path` and `--realpath`:** migrations are compiled into the program.
- **`db`, which opens the database client:** it would depend on having the `mysql` client installed.
- **`--seed` together with `--database`:** seeders write through the default connection. The command refuses instead of writing to the wrong database.
- **Commands outside Unix:** not tested. Without terminal detection, confirming in production requires `--force`.

### Migrations

- **PostgreSQL-only modifiers** (`using`, `generatedAs`, `always`, `language`, `online`) and `vector`: MySQL 8 does not have them.
- **`after('x', closure)`, `whenTableHasColumn` and the like:** the language has no closures. Use `.After` on each column and `if Schema.HasColumn`.
- **A migration with its own `Connection`** cannot open a transaction or turn off foreign keys on that other connection, because each thread holds only one. In that case, run it with `--database=x`.
- **MariaDB:** not tested. Invisible columns and SRID have a different syntax there.

### Seeders and factories

- **Seeders** have no dependency injection in `Run`.
- **Factories** have no `lazy`, `insert`, `crossJoinSequence` or `connection`, and no magic methods such as `hasPosts`. Use `Has(TPostFactory.New)`.
- **Faker** speaks only `en_US` (the default) and `pt_BR`.

## Validation

- **`email:spoof` and `email:filter_unicode`:** detecting look-alike characters needs the ICU tables.
- **Comments in an email** (`anna(x)@b.com`) are valid in the RFC, but are rejected here.
- **`timezone:per_country`:** it would mean maintaining a table of countries and time zones.
- **`Rule.forEach`:** not worth it without anonymous functions. `Sometimes` with `Item` covers the common case.
- **`JsonSchema.Rules`:** outside the scope of request validation.
- **`unique` and `exists` with another connection** (`connection.table`) or a model class name: the table name is enough, because these rules use a single database.
- **`where` with a closure in `unique` and `exists`:** use `Where`, `WhereNot`, `WhereIn`, `WhereNull` and so on.
- **`dimensions` with AVIF and HEIC:** the size sits in nested boxes of the file. The rule rejects these formats.
- **`date`:** month names ("31 December 2026") and weekdays ("next monday") are not read.
- **`date_format`:** does not accept `e`, `S`, `z` or `W`.
- **`encoding`:** only utf-8, ascii, iso-8859-1 and windows-1252.
- **DNS lookup and haveibeenpwned:** the hooks exist, but there is no ready-made implementation. There was no network to test one.

## Localization

- **`lang/vendor/package`:** there are no packages.
- **`Lang.Stringable`:** pass the value already converted to text.

## HTTP, routes and the command line

### Routes and controllers

- **A parameter in the middle of a segment** (`/{name}.pdf`, `/user-{id}`): routes match whole segments.
- **`Route.Controller(X).Group` with the method name as text:** methods have no run-time information. Use `Route.Controller<T>`.
- **Controller middleware with `only` and `except`:** a class does not know the name of its own method. Use `.MiddlewareFor` or `.Middleware` on the route.
- **`ScopeBindings` and `WithTrashed`** depend on the model implementing `ResolveChildRouteBinding` and `ResolveSoftDeletableRouteBinding`.
- **`_method` and `X-HTTP-Method-Override`:** they exist for HTML forms.

### The server

- **HTTPS:** the server does not handle it directly. Put nginx or another proxy in front.
- **Pipelining**, which is sending several requests on one connection without waiting for the response: only the first one is answered and the others are dropped. Browsers, nginx and HTTP libraries do not do this. It also means that a request hidden in the body of another never runs.
- **413 responses** come out as plain text. The server refuses before it reads the body, so the middleware does not run, not even CORS.
- **Windows and macOS:** only Linux has been tested. On Windows, use WSL. The Docker image exists only for x86-64.

### The `clermont` tool

- **`make:enum`, `make:class`, `make:cast` and `make:scope`:** an enum is one line in the model and a scope is a method of the model. For a class, use `make:service`.
- **A global `--env=testing` option:** use the variable, as in `APP_ENV=testing ./clermont migrate`.
- **`route:cache` and `config:cache`:** routes and configuration are already built only once, when the process starts.

### Pascal details

- **`Now`** uses the system time zone (the `TZ` variable), not `app.timezone`. For the app's time zone, use `Carbon.Now`.
- **`case text of`** does not exist in `{$mode delphi}`. Use `IndexStr` or a unit in `{$mode objfpc}`.
- **`Obj(['x', nil])`** compiles in `{$mode delphi}`. In `{$mode objfpc}`, write `TObject(nil)`.

## Infrastructure

### Cache, Redis and encryption

- **Cache:** there is no `memo`, `funnel`, `failover`, `rememberWithWarmth`, memcached or dynamodb. Tags do not work in `file` and `database`, and `FlushLocks` does not work in `file`.
- **Stampede protection in `Remember`** works inside one process. With several servers, each one computes the value once. Use `Lock` if that is too expensive.
- **Clock:** the expiry of cache entries, locks and limits uses the system time. If the clock goes back one hour, what was already stored lasts one hour longer.
- **Redis:** no cluster, sentinel, `SUBSCRIBE` or RESP3.
- **Argon2id:** mORMot offers it only with OpenSSL 3.2 or later. The test environment has 3.0, so it could not be tested. `Hash.Check` returns False for these hashes.
- **Encrypting whole objects:** `Crypt.Encrypt` works with text.

### Files, HTTP client, email and log

- **S3:** no multipart upload, so the whole file goes through memory. `Checksum` downloads the file.
- **Storage:** no ftp, sftp, `scoped` or `read-through` disks, and no `download()`, which is an HTTP response.
- **HTTP client:** no digest, cookies between requests, `batch`, HTTP/2, compression or streamed body. A slow DNS can take longer than `ConnectTimeout`.
- **Email:** no DKIM, which you can leave to the outgoing server. No addresses with accents (SMTPUTF8/IDN), no mailgun, ses or postmark through their API, and no several messages per connection.
- **Log:** no `syslog`, `papertrail`, `tap` or `monthly`.

### Text, numbers and dates

- **Str and Number:** no `markdown`, `apa`, `transliterate`, regular expressions, `Number.Spell` or `forHumans`. The only locales are `en` and `pt_BR`.
- **Plurals** cover the common rules and a list of exceptions.
- **Carbon:** no intervals or periods, and no text such as `next monday`. The precision is one millisecond.

## Queries, ORM, pagination and resources

### Queries

- **Closures:** `where(fn)`, `when(fn)` and `with(['x' => fn])` become `WhereGroup`/`EndGroup`, `When(Condition)` and queries passed as arguments. For `findOr` and `firstOr` with a closure, test for nil.
- **`cursor()`** reads the whole result little by little and holds a connection. `Lazy` does the same job in batches, without holding one.
- **`Db`:** no multiple result sets, named parameters or `useWritePdo`. To reach the write server, read inside a transaction.
- **Other databases:** no Vitess, PostgreSQL or SQL Server. The SQL of each database lives in its dialect (`Clermont.Db.MySql` and `Clermont.Db.Sqlite`).
- **`afterQuery`:** not available.

### SQLite

The same migrations, queries and models run on SQLite and on MySQL. The driver fills in what SQLite lacks: text that ignores case and accents, checked types and lengths, date functions, full-text search, upserts, updates with a join and changes to existing columns.

These raise an exception, because SQLite has no way to do them:

- **Geometry columns, spatial indexes, invisible columns and lateral joins.**
- **The `^` operator** in `Where`.
- **Changing a table that others point to, inside a transaction.** Do it outside one.
- **An update with a join that changes the joined table.**

And these work in a different way:

- **One writer at a time.** The others wait up to 5 seconds and then get `EDbDeadlock`. Reading never waits.
- **Full-text search and `like`** read every row. On a large table, use MySQL.
- **Raw SQL goes straight to SQLite.** `5/2` is 2, and `INTERVAL` and `GROUP_CONCAT ... SEPARATOR` do not exist.
- **Decimals** keep about 15 digits.
- **Index names** are unique in the whole database, not per table.
- **Column order (`After`, `First`) and comments** are ignored.
- **Other programs that open the file** do not know the `clermont_ci` collation, so they can show the data but not sort or filter some text columns.
- **Version:** SQLite 3.35 or later. Tested with 3.45.

### Models

- **A pivot with its own model (`using`):** read `Pivot['column']`. There are no events on the pivot.
- **Automatic loading (`automaticallyEagerLoadRelationships`):** use `Include` and `PreventLazyLoading`.
- **Custom casts, `withCasts`, `AsBinary`, vectors and enum collections:** use a property with a getter and a setter.
- **A custom collection per model:** not available.
- **`#[Refreshes]`:** call `Refresh` after you save.
- **Dynamic relationships (`resolveRelationUsing`) and composite primary keys:** not available.
- **A `TNullable` property** must be `public` and registered with `Model.Nullable`, because FPC 3.2 does not publish records.
- **Microseconds (`DATETIME(6)`):** `Db.Table` reads and writes all 6 decimal places. `Now` and the JSON of the models have milliseconds.
- **Ceilings:** 64 relationships per model and 32 named connections.

### Resources

- **JSON:API** (`JsonApiResource`, sparse fieldsets, includes through the URL): out of scope.

## Queues, events, scheduler and notifications

### Queues

- **`Dispatch(Job).OnQueue(...)`:** Pascal does not signal when a statement ends. The options come first: `Job.OnQueue(...).Dispatch`.
- **Closures in queues, batches and chains:** use jobs or registered functions (`Bus.BatchCallback`).
- **Killing the thread of a job that ran out of time:** it is not safe in Pascal. The queues chapter explains the policy.
- **`Interruptible.Interrupted()`:** the job checks `Interrupted`. Another thread does not call it halfway through.
- **Debounced jobs, `CountCrashesAsExceptions` and `Queue.Forward`:** not available. Neither is `dontRetry` in the error handler, for which you can use `TFailOnException`.
- **Connections:** no `sqs`, `beanstalkd`, `background` or `failover`. Failed jobs and batches cannot live in DynamoDB.
- **`queue:listen`:** use `serve --watch` and `queue:work`.
- **Sharing jobs with another system:** the job format belongs to Clermont.
- **Renewing the reservation of a long job:** `retry_after` must be greater than the longest `Timeout`.
- **A batch on the `redis` queue:** the count lives in the database and the job in Redis. If the process dies between the two, the job is counted again. On the `database` queue it is a single transaction.

### Events and scheduler

- **Events:** no `shouldBeDiscovered`, broadcast or `event:cache`, since everything is resolved at compile time. There is no `Defer` for model events, which have their own observers.
- **Scheduler:** no `emailOutputTo` and no `Call` tasks in the background. You cannot use `Schedule` directly on `Cli.Command(...)`. Use `Schedule.Command`.

### Notifications

- **Channels:** no broadcast, Slack or Vonage. Write a channel with `Notification.Extend`.
- **Messages:** no `locale`, views or markdown. The only attachments are the ones in `TMailable`, not in `TMailMessage`.

## Authentication and authorization

- **Sessions, "remember me", `logoutOtherDevices` and cookie-based SPAs:** the API has no sessions. The equivalent is deleting tokens.
- **Caching the API token:** it would save one primary key lookup and delay a revocation made directly in the database.
- **Passkeys, two-factor, OAuth and social login:** not available.
- **JWT:** only HS256, RS256 and ES256, with one key at a time (no `kid` or JWKS). Changing the key invalidates the tokens.
- **Gate:** no `guessPolicyNamesUsing` or `Gate.Resource`. A policy registers itself in its own unit.
- **`password.confirm`:** only with token guards (tokens, jwt).
- **`QUEUE_CONNECTION=sync`:** the password reset email goes out during the request, and the SMTP delay reveals which accounts exist.

## Tests

### What you will not find

- **Coverage (`--coverage`):** FPC does not produce coverage data. There is no `--profile`, `--compact` or `--list-tests` either.
- **Mocking a facade and `partialMock`** (`Cache.Expects(...)`): the language has no dynamic proxies. Write the fake class and use `Mock<T>`. For email, HTTP and files, there are the `Fake` versions.
- **`TSpy`** works only for interfaces, since a class cannot inherit from both `TSpy` and your abstract class.
- **Closures** in `AssertJsonPath`, `Where`, `Travel` and `AssertThrows`: pass a method of the test, or compare afterward.
- **`ExpectsSearch`, console events, `WithoutDeprecationHandling`, sessions and views:** they do not exist here.

### Behavior to keep in mind

- **`Cli('x')` alone does not run.** End with `.Run` or an assertion. Otherwise the test fails and tells you so.
- **`RefreshDatabase` and other threads:** `Http.Pool`, background cache renewal and the like use another connection and do not see the test's transaction. Use `DatabaseTruncation`.
- **Routes, observers, `Db.Listen` listeners and limiters** registered inside a test stay until the process ends. Register them at boot.
- **A cache in `file`, `redis` or `database`** is not cleared between tests. Only `array` is. With `--parallel`, the processes share them. The `.env.testing` file already uses `array`.
- **`UploadedFile.Fake.Image`** does not do WebP, and `Create` does not fake the content of docx, xlsx, mp4 and similar files. Use `CreateWithContent`.
- **`UploadedFile` inside a list:** send one per field, with `'photos[0]'` and `'photos[1]'` as names.
- **`--parallel`** splits by class, not by test, and was only made for Unix.
