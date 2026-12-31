# Example store

The `examples/store` folder is a complete API for a small shop. It has token login, customers, categories, products with photos, and orders that take items out of stock. The code is short on purpose, so you can read it and copy from it.

## Run it

[Start the Docker environment](../../docs/en/installation.md), or install Free Pascal, mORMot 2 and MySQL and set `MORMOT`.

The example finds the framework in `../..` by itself. If you copy it somewhere else, set `CLERMONT_HOME` or create the `vendor/clermont` symlink.

```bash
cd examples/store
cp .env.example .env
nano .env                       # DB_DATABASE, DB_USERNAME and DB_PASSWORD of an empty database. Skip it with Docker
./clermont key:generate
./clermont migrate --seed
./clermont serve --watch         # http://127.0.0.1:8000
```

Run the queue and the scheduler in two other terminals:

```bash
./clermont queue:work --queue=emails,default
./clermont schedule:work         # in production, one cron line with schedule:run
```

The seeder creates two accounts, both with the password `store-password`:

| Account | What it can do |
|---|---|
| `admin@store.test` | changes the catalog and sees everything |
| `seller@store.test` | sees only its own orders |

These accounts are for development. Do not take them to production.

## Use it

The product search is public:

```bash
URL=http://127.0.0.1:8000/api
JSON='Content-Type: application/json'

curl "$URL/products?search=mug&price_max=300&available=1&sort=-price&per_page=5"
```

For the rest, log in and keep the token:

```bash
curl $URL/login -H "$JSON" -d '{"email":"admin@store.test","password":"store-password"}'
TOKEN='paste the token here'
AUTH="Authorization: Bearer $TOKEN"
```

Create a customer and a product:

```bash
curl $URL/customers -H "$AUTH" -H "$JSON" \
  -d '{"name":"John Miller","email":"john@example.com","document":"529.982.247-25","uf":"SP"}'

curl $URL/products -H "$AUTH" -H "$JSON" \
  -d '{"name":"Blue vase","sku":"VASE-1","price":19.90,"stock":10,"categories":[1]}'
```

The customer has Brazilian fields as an example of country-specific rules. `document` takes a CPF or CNPJ, the tax ID of a person or company, and `uf` is the state.

Upload a photo and download it again:

```bash
curl $URL/products/1/photo -H "$AUTH" -F photo=@vase.png
curl $URL/products/1/photo -o photo.png
```

Sell, then pay one order and cancel another:

```bash
curl $URL/orders -H "$AUTH" -H "$JSON" \
  -d '{"customer_id":1,"items":[{"product_id":1,"quantity":1}]}'
curl -X POST $URL/orders/1/pay -H "$AUTH"
curl -X POST $URL/orders/2/cancel -H "$AUTH"
```

Selling more than there is in stock answers 409:

```json
{"message": "Not enough stock of Blue vase. Available: 10.", "error": "insufficient_stock", "product_id": 42, "requested": 11, "available": 10}
```

Every route is in `examples/store/requests.http`, ready for the REST Client extension of VS Code or a JetBrains IDE. You can also list them with `./clermont route:list`.

[Where to find things](../README.md#store) has an index of the code and two ideas worth copying.

## Run the tests

```bash
DB_USERNAME=store DB_PASSWORD=... ./clermont test          # store_test database, whose tables are DELETED
./clermont test --filter=OrderTest
./clermont test --leaks                                    # fails a test that leaks memory
```

The database is set in `.env.testing`, which goes into git. That is why the password comes from outside.

## Deploy it

```bash
./clermont build --release
```

Copy `build/release/app`, the `.env` and the `lang/` and `storage/` folders to the server. In the `.env`, set `APP_ENV=production` and `APP_DEBUG=false`.

On the server:

```bash
./app migrate --force
./app serve
./app queue:work --queue=emails,default
./app schedule:run               # every minute, from cron
```

Put nginx in front of it, with HTTPS.
