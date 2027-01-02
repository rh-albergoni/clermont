# Auth

Sign up, log in and use a token to open a protected route.

## Run it

You need the `clermont` command: [Installation](../../docs/en/installation.md). The database is a SQLite file, so there is nothing to configure.

```bash
cd examples/auth
cp .env.example .env
./clermont key:generate
./clermont migrate
./clermont serve --watch         # http://127.0.0.1:8000
```

```bash
URL=http://127.0.0.1:8000/api
JSON='Content-Type: application/json'

curl $URL/register -H "$JSON" \
  -d '{"name":"Anna","email":"anna@example.com","password":"secret-123","password_confirmation":"secret-123"}'
TOKEN='paste the token here'
curl $URL/user -H "Authorization: Bearer $TOKEN"
```

Every request is ready in `requests.http`, for the REST Client extension of VS Code or a JetBrains IDE. For password reset and email verification, run `./clermont install:api` in a new project or see the [store](../store/README.md).

## Where to look

| To see | Open |
|---|---|
| Public and protected routes | `routes/api.pas` |
| Sign-up, login and logout | `app/Http/Controllers/AuthController.pas` |
| What the sign-up accepts | `app/Http/Requests/RegisterRequest.pas` |
| The password that is saved as a hash and never shown | `app/Models/User.pas` |
| Which model logs in | `config/auth.pas` |

## Test it

```bash
./clermont test
```

The tests use a database of their own, `database/testing.sqlite`.
