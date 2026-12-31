# Examples

The `examples` folder has seven small apps, ready to read, run and copy from. Each one is a complete project with its own tests, so you see the feature working and not just a piece of it.

## Where to start

Start with `hello` to see how the parts fit together. Then go straight to the one that looks like what you need.

| Example | What it shows |
|---|---|
| [`hello`](hello/README.md) | one route that answers in JSON, with no database |
| [`auth`](auth/README.md) | sign-up, login, tokens and a protected route |
| [`blog`](blog/README.md) | posts, comments and tags: relationships, search, pagination and who can change what |
| [`queues`](queues/README.md) | a job, retries, a failure and a scheduled task |
| [`notifications`](notifications/README.md) | a welcome email and a notification in the database, sent through the queue |
| [`uploads`](uploads/README.md) | file validation, download and a link that expires |
| [`store`](store/README.md) | everything together: login, catalog, orders, stock, queues and tests |

## Run any of them

With Docker, run `docker compose up -d --wait` and `docker compose exec app bash` in the root folder. The databases already exist, so skip the `nano` line.

Without Docker, install Free Pascal, mORMot 2 and MySQL first, and set `MORMOT`. `hello` does not need MySQL. [Installation](../docs/en/installation.md) shows both ways.

```bash
cd examples/blog
cp .env.example .env
nano .env                       # DB_DATABASE, DB_USERNAME and DB_PASSWORD of an empty database
./clermont key:generate
./clermont migrate --seed
./clermont serve --watch         # http://127.0.0.1:8000
```

`--seed` fills in the demo data of `blog` and `store`. The other examples start empty, so there you run only `./clermont migrate`.

- `requests.http` has every request ready to send, for the REST Client extension of VS Code or a JetBrains IDE.
- `queues`, `notifications` and `store` need the worker in another terminal: `./clermont queue:work`.
- `./clermont route:list` lists the routes.

The example finds the framework in `../..` by itself. If you copy it somewhere else, set `CLERMONT_HOME` or create the `vendor/clermont` symlink.

## Run the tests

Each example has a test database of its own, set in `.env.testing`. Its tables are deleted on every run.

```bash
DB_USERNAME=... DB_PASSWORD=... ./clermont test
```

## Store

The store is the complete example: a small shop with token login, customers, products with photos, and orders that take items out of stock. Use this table as an index when you want to see how something is done.

| To see | Open |
|---|---|
| Public routes, routes with a token, a policy or a limit | `routes/api.pas` |
| A controller that only receives and answers | `app/Http/Controllers/CustomerController.pas` |
| A form request, Brazilian rules, `unique` that ignores its own row | `app/Http/Requests/UpdateCustomerRequest.pas` |
| Search with filters and pagination | `app/Http/Requests/SearchProductRequest.pas` and `app/Repositories/ProductRepository.pas` |
| A transaction, the stock lock and a business rule | `app/Services/OrderService.pas` |
| Many-to-many, soft delete and scopes | `app/Models/Product.pas` |
| Two models that mention each other | `app/Models/Category.pas` and `app/Models/Product.pas` |
| JSON output with conditional fields | `app/Http/Resources/` |
| Who can do what | `app/Policies/OrderPolicy.pas` |
| An event after the commit and a queued listener | `app/Events/OrderCreated.pas` and `app/Listeners/SendOrderConfirmation.pas` |
| Email | `app/Mail/OrderConfirmed.pas` |
| A job that tries again, with a replaceable interface | `app/Jobs/RequestPickup.pas` and `app/Services/CarrierService.pas` |
| A cache that clears itself | `app/Repositories/CategoryRepository.pas` and `app/Observers/CategoryObserver.pas` |
| File upload and download | `app/Http/Controllers/ProductPhotoController.pas` |
| A custom error (409) | `app/Exceptions/InsufficientStockException.pas` and `bootstrap/app.pas` |
| Rate limits, Gate and interface bindings | `app/Providers/AppServiceProvider.pas` |
| Commands and the scheduler | `app/Console/Commands/` and `routes/console.pas` |
| The app's messages | `lang/` |
| Test data | `database/factories/` and `database/seeders/` |

### Never sell more than you have

`TOrderService.Place` opens a transaction and reads the products with `SELECT ... FOR UPDATE`. A second sale of the same product waits for the first one to finish, then reads the new stock.

Locks are always requested in id order. That way, two orders with the same products do not block each other. The unsigned column in the database is the last barrier.

### Try again when a service fails

Paying an order puts `TRequestPickup` in the queue. With an empty `CARRIER_URL`, the carrier is a fake one that always works.

To watch the retries, point `CARRIER_URL` to an address that does not answer. Then follow `queue:work` and `queue:failed`.
