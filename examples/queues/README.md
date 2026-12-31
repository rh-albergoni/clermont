# Queues

Slow work that runs in the background. The API answers right away, and a worker does the rest, trying again when something breaks.

## Run it

[Start the Docker environment](../../docs/en/installation.md), or install Free Pascal, mORMot 2 and MySQL and set `MORMOT`. The example finds the framework by itself.

```bash
cd examples/queues
cp .env.example .env
nano .env                       # DB_DATABASE, DB_USERNAME and DB_PASSWORD of an empty database. Skip it with Docker
./clermont key:generate
./clermont migrate
./clermont serve --watch         # http://127.0.0.1:8000
```

Run the worker in another terminal:

```bash
./clermont queue:work
```

Order a report that breaks once before it works. It waits 5 seconds between the attempts:

```bash
URL=http://127.0.0.1:8000/api

curl $URL/reports -H 'Content-Type: application/json' -d '{"title":"Sales","failures":1}'
curl $URL/reports/1
```

With `"failures": 3` the attempts run out. See the failed job and send it back to the queue:

```bash
./clermont queue:failed
./clermont queue:retry all
```

Every request is ready in `requests.http`, for the REST Client extension of VS Code or a JetBrains IDE.

## Where to look

| To see | Open |
|---|---|
| The job, its attempts and what happens when they run out | `app/Jobs/GenerateReport.pas` |
| A route that answers 202 and dispatches the job | `app/Http/Controllers/ReportController.pas` |
| Scheduled tasks | `routes/console.pas` |
| A command | `app/Console/Commands/PruneReports.pas` |
| How to test a job with the real worker | `tests/Feature/ReportTest.pas` |

The scheduler deletes old reports every day. See the list with `./clermont schedule:list`, and leave `./clermont schedule:work` running to try it.

## Test it

```bash
DB_USERNAME=... DB_PASSWORD=... ./clermont test
```

The tests use the `clermont_queues_test` database and delete its tables.
