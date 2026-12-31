# Hello

The smallest app: one route that answers in JSON, with no database. Start here.

## Run it

[Start the Docker environment](../../docs/en/installation.md), or install Free Pascal and mORMot 2 and set `MORMOT`. The example finds the framework by itself.

```bash
cd examples/hello
cp .env.example .env
./clermont key:generate
./clermont serve --watch         # http://127.0.0.1:8000
```

```bash
curl "http://127.0.0.1:8000/api/hello?name=Anna"
# {"message":"Hello, Anna!"}
```

With `--watch`, change the greeting and save: the server rebuilds and restarts by itself.

## Where to look

| To see | Open |
|---|---|
| The route | `routes/api.pas` |
| What it answers | `app/Http/Controllers/HelloController.pas` |
| Where the app starts | `bootstrap/app.pas` |
| How to test a route | `tests/Feature/HelloTest.pas` |

## Test it

```bash
./clermont test
```
