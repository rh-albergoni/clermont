# Notifications

A new user gets a welcome email and a notification in the database. Both go through the queue.

## Run it

[Start the Docker environment](../../docs/en/installation.md), or install Free Pascal, mORMot 2 and MySQL and set `MORMOT`. The example finds the framework by itself.

```bash
cd examples/notifications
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

Create a user and read the notifications:

```bash
URL=http://127.0.0.1:8000/api

curl $URL/users -H 'Content-Type: application/json' -d '{"name":"Anna","email":"anna@example.com"}'
curl $URL/users/1/notifications
curl -X POST $URL/users/1/notifications/read
```

With `MAIL_MAILER=log`, the email goes to `storage/logs/clermont.log`. To send it for real, use `smtp` and fill in the `MAIL_*` settings.

Every request is ready in `requests.http`, for the REST Client extension of VS Code or a JetBrains IDE.

## Where to look

| To see | Open |
|---|---|
| The notification and its channels | `app/Notifications/Welcome.pas` |
| Where it is sent, and how to read it later | `app/Http/Controllers/UserController.pas` |
| How to test without sending email | `tests/Feature/WelcomeTest.pas` |

## Test it

```bash
DB_USERNAME=... DB_PASSWORD=... ./clermont test
```

The tests use the `clermont_notifications_test` database and delete its tables.
