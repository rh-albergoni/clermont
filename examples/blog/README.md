# Blog

Posts with an author, comments and tags. Everyone reads, and only the author changes a post.

## Run it

You need the `clermont` command: [Installation](../../docs/en/installation.md). The database is a SQLite file, so there is nothing to configure.

```bash
cd examples/blog
cp .env.example .env
./clermont key:generate
./clermont migrate --seed
./clermont serve --watch         # http://127.0.0.1:8000
```

```bash
URL=http://127.0.0.1:8000/api

curl "$URL/posts?search=pascal"
curl "$URL/posts?tag=pascal"
curl $URL/posts/1
```

The seeder creates `anna@example.com` and `beth@example.com`, both with the password `secret-123`. Log in with one of them to write:

```bash
curl $URL/login -H 'Content-Type: application/json' -d '{"email":"anna@example.com","password":"secret-123"}'
```

Every request is ready in `requests.http`, for the REST Client extension of VS Code or a JetBrains IDE.

## Where to look

| To see | Open |
|---|---|
| Relationships | `app/Models/Post.pas` |
| Search, filter by tag and pagination | `app/Http/Controllers/PostController.pas` |
| Tags that are created when they are missing | `SaveTags`, in the same file |
| Who can change a post | `app/Policies/PostPolicy.pas` |
| Nested JSON without extra queries | `app/Http/Resources/PostResource.pas` |
| Demo data | `database/seeders/DatabaseSeeder.pas` |

## Test it

```bash
./clermont test
```

The tests use a database of their own, `database/testing.sqlite`.
