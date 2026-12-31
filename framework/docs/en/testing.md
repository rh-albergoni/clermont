# Testing

Clermont has its own test tools. You send requests to your API, check the JSON and look at the database, all in one process.

## Run your tests

```text
./clermont make:test CustomerTest          tests/Feature/CustomerTest.pas
./clermont make:test SumTest --unit        tests/Unit/SumTest.pas
./clermont test                            compiles the app with tests/ and runs everything
./clermont test --filter=CustomerTest      regular expression over Tests\Feature\CustomerTest::TestCreatesCustomer
./clermont test tests/Feature/CustomerTest.pas  --testsuite=Unit  --stop-on-failure
./clermont test --parallel -p4             one process per core, or -p of them, each with its own database
./clermont test --leaks                    in debug: repeats each test and fails the ones that leak memory
```

With `--parallel`, the databases are called `name_test_1`, `name_test_2` and so on. `--recreate-databases` creates them again.

The exit code is 0 only if everything passed. A test with no assertions shows `!`, and a skipped one (`MarkTestSkipped`) shows `-`.

### Set up the test database

Before the first run, fill in `DB_*` in `.env.testing` with a database used only for tests. **Its tables are deleted.**

`.env.testing` goes into git. If there's a password, pass it from outside with `DB_PASSWORD=... ./clermont test`. The environment wins over the file.

To protect your data, no connection opens if:

- `APP_ENV` isn't `testing`
- the database name doesn't contain `test`
- it's the same database as in `.env`

## Write a test

Every `published` method that starts with `Test` is a test:

```pascal
TCustomerTest = class(TTestCase)
private
  procedure OneCustomer(Json: TAssertableJson);
public
  function Traits: TTestTraits; override;            { Result := [RefreshDatabase] }
published
  procedure TestCreatesCustomer;
  procedure TestList;
end;

procedure TCustomerTest.TestCreatesCustomer;
begin
  PostJson('/api/customers', ['name', 'Anna'])
    .AssertCreated
    .AssertJsonPath('name', 'Anna')
    .AssertJsonMissingPath('password');
  AssertDatabaseHas('customers', ['name', 'Anna']);
end;

initialization
  RegisterTest(TCustomerTest);
```

- Each test gets a new object and its own scope, so there's no `Free`.
- `SetUp` and `TearDown` must call `inherited`.
- What applies to every test goes in `tests/TestCase.pas`.
- The full example, which compiles, is in `framework/docs/examples/testing.pas`.

### What resets between tests

Everything a test changes goes back to how it was:

- the container, the config and the clock
- fake `Http`, `Mail` and `Storage`, and the messages of the `array` mailer
- the `array` cache, including what the rate limiter counted there
- the locale, the time zone, middleware and event listeners
- the default queue and cache connections
- the database

## What you can do in a test

| To | Use |
| --- | --- |
| Prepare the database | `Traits`: `[RefreshDatabase]`, `[DatabaseMigrations]` or `[DatabaseTruncation]` |
| Fill the database | `function Seeder: TSeederClass; override;`, or `Seed(TXSeeder)` in the middle of a test |
| Send a request | `PostJson(Url, [...])`. Also `Get`, `Put`, `Patch`, `Delete`, `Head`, `Options`, `Json`, `Call` |
| Upload a file | `Post(Url, ['photo', UploadedFile.Fake.Image('a.png', 100, 100).Size(500)])` |
| Set headers and credentials | `WithHeaders(['X-A', '1'])`, `WithToken`, `WithBasicAuth`, `WithCookie` |
| Act as a user | `ActingAs(User, 'api')`, `ActingAsGuest` |
| Turn parts off | `WithoutMiddleware`, `WithoutExceptionHandling` |
| Follow redirects | `FollowingRedirects` |
| Check the JSON | `AssertJson(['paid', True])`: contains these values, with the right type (`1` isn't `'1'`) |
| Check with a method | `AssertJson(OneCustomer)`, a method of the test |
| Check the structure | `AssertJsonStructure(['data.*.{id,name}'])` |
| Read a value from the response | `AssertEquals(1, Response.Json('data.id'))`, `Response.JsonInt('data.id')`, `Response.JsonStr(...)` |
| See the response | `Dump`, `DD`, `DumpHeaders`, `DDHeaders` |
| Check the database | `AssertDatabaseHas(TCustomer, [...])`, or the table name |
| Move the clock | `Travel(5).Days`, `TravelTo`, `TravelBack`, `FreezeTime`, `FreezeSecond` (for `Carbon`, not for `Now`) |
| Expect an exception | `ExpectException(EX)`, `ExpectExceptionMessage`, or `AssertThrows(EX, Method)` |
| Replace a service | `Stub := Mock<TFakePayment>(IPayment)`, with a class you write |

## Fluent JSON

To check a response in detail, write a method that receives the JSON:

```pascal
procedure TCustomerTest.OneCustomer(Json: TAssertableJson);
begin
  Json.WhereType('id', 'integer').Has('name').Missing('password');   { without Etc, any other field fails the test }
end;

procedure TCustomerTest.ListBody(Json: TAssertableJson);
begin
  Json.Has('data', 3, OneCustomer);   { 3 items, and OneCustomer checks the first }
end;
```

You also have `Where`, `WhereNot`, `WhereAll`, `WhereContains`, `HasAll`, `HasAny`, `First` and `Each`.

## Database

`RefreshDatabase` migrates once per run and wraps each test in a transaction that is rolled back at the end. Your app doesn't notice it:

- `BeginTransaction` and `Commit` work as usual, `Db.TransactionLevel` starts at 0 and `AfterCommit` runs on the app's commit.
- If a test creates or alters a table, MySQL commits the transaction. The framework notices, and the next test migrates again.
- Ids don't go back to 1.

`DatabaseTruncation` really writes the data and empties the tables afterward. Use it for code that runs in other threads.

The assertions are `AssertDatabaseHas`, `AssertDatabaseMissing`, `AssertDatabaseCount`, `AssertDatabaseEmpty`, `AssertSoftDeleted`, `AssertNotSoftDeleted`, `AssertModelExists`, `AssertModelMissing` and `ExpectsDatabaseQueryCount(2)`.

## Queue

In a test, `DispatchAfterResponse` runs right after the response, in the same thread and inside the test's transaction. Outside a request, it doesn't run.

To check which jobs were dispatched, see [Queues](queues.md).

## Commands and test doubles

You can test a console command, or put a fake class in place of a service:

```pascal
Cli('greeting').ExpectsQuestion('Your name?', 'Anna').ExpectsOutput('Hi, Anna').AssertExitCode(0);

TFakePayment = class(TSpy, IPayment)
  function Charge(Value: Currency): Boolean;         { begin Called('Charge', [Value]); Result := True; end; }
end;

Stub := Mock<TFakePayment>(IPayment);
PostJson('/api/pay', ['value', 12.5]).AssertJson(['paid', True]);
Stub.AssertCalledWith('Charge', [12.5]);
```

The command runs only on `Run` or on an assertion (`AssertExitCode`, `AssertSuccessful`, `AssertFailed`).

For everything else, there's `Mail.Fake`, `Http.Fake` and `Storage.Fake`.

## If you write framework modules

- `ActingAsHook` (`Clermont.Testing.Http`) is called in `ActingAs` and before each request, already in the request's scope. With `Clermont.Auth` in the app, the default hook makes `Auth.User` work in the body of the test too.
- `AfterEachTest(Proc)` undoes the module's global state, such as `Queue.Fake`. `BeforeEachTest` and `ParallelToken` complete the set.
