# Uploads

Receive files, keep them private and share one with a link that expires.

## Run it

[Start the Docker environment](../../docs/en/installation.md), or install Free Pascal, mORMot 2 and MySQL and set `MORMOT`. The example finds the framework by itself.

```bash
cd examples/uploads
cp .env.example .env
nano .env                       # DB_DATABASE, DB_USERNAME and DB_PASSWORD of an empty database. Skip it with Docker
./clermont key:generate
./clermont migrate
./clermont serve --watch         # http://127.0.0.1:8000
```

```bash
URL=http://127.0.0.1:8000/api

curl $URL/documents -F file=@photo.png
curl $URL/documents/1/download -o photo.png
curl -X POST $URL/documents/1/share      # a link that works for 10 minutes
```

The files are in `storage/app/private`, out of reach of the browser. The routes are open to keep the example short. In a real app, protect them as the [auth example](../auth/README.md) does.

Every request is ready in `requests.http`, for the REST Client extension of VS Code or a JetBrains IDE.

## Where to look

| To see | Open |
|---|---|
| Which files are accepted | `app/Http/Requests/StoreDocumentRequest.pas` |
| Upload, download, link and delete | `app/Http/Controllers/DocumentController.pas` |
| The route that checks the link | `routes/api.pas` |
| How to test with fake files | `tests/Feature/DocumentTest.pas` |

## Test it

```bash
DB_USERNAME=... DB_PASSWORD=... ./clermont test
```

The tests use the `clermont_uploads_test` database and delete its tables.
