# Your first CRUD

In this tutorial you build a small bookstore API from an empty folder. It has authors and books, and it stores them in MySQL.

Along the way you meet the pieces you will use every day: migrations, models with a relationship, validation, resources, pagination, middleware and a custom error. Every step was compiled and run as shown.

## Before you start

You need Free Pascal, mORMot 2 and MySQL. If any of them is missing, go through [Installation](installation.md) first and come back.

Then create a database for the project. This example reuses the `store` user from that chapter:

```sql
CREATE DATABASE bookstore;
GRANT ALL ON bookstore.* TO 'store'@'localhost';
```

## Create the project

Run this from the folder that contains `framework`:

```bash
framework/bin/new-project bookstore $MORMOT
cd bookstore
nano .env                       # DB_DATABASE, DB_USERNAME and DB_PASSWORD
```

The second argument is the path to mORMot 2. You can leave it out if the `MORMOT` variable is set.

From here on, run every command inside the `bookstore` folder.

## Generate the files

You rarely start a file from scratch. The `clermont` tool writes the skeleton and you fill in the details:

```bash
./clermont make:model Author -mR
./clermont make:model Book -mR
./clermont make:resource AuthorResource
./clermont make:resource BookResource
```

`-m` adds a migration. `-R` adds a controller and its two requests, one for creating and one for updating.

This is what you have for books. Authors get the same set:

| File | What it does |
|---|---|
| `database/migrations/m..._create_books_table.pas` | creates the table |
| `app/Models/Book.pas` | reads and writes rows |
| `app/Http/Requests/StoreBookRequest.pas` | rules for creating a book |
| `app/Http/Requests/UpdateBookRequest.pas` | rules for updating a book |
| `app/Http/Controllers/BookController.pas` | answers the requests |
| `app/Http/Resources/BookResource.pas` | decides what goes into the JSON |

## Add the columns

A migration describes a table in code. Open the two migrations and add the columns right after `Table.Id;`.

In `create_authors_table`:

```pascal
  Table.Str('name', 120);
  Table.Str('email').Unique;
```

In `create_books_table`:

```pascal
  Table.ForeignId('author_id').Constrained.CascadeOnDelete;
  Table.Str('title', 200);
  Table.Decimal('price', 10, 2);
```

`Constrained` takes the table name from the column: `author_id` points to `authors`. `CascadeOnDelete` deletes the books when their author is deleted.

Table names use the English plural, so `Author` becomes `authors`. To use another name, call `Model.Table('writers')` in the model's `Configure` and write the same name in the migration.

## Fill in the models

A model is a class that represents one row. Each column needs a `published` property, and the compiler checks its name and type for you.

Start with `app/Models/Author.pas`:

```pascal
  TAuthor = class(TModel<TAuthor>)
  private
    FId: Int64;
    FName, FEmail: string;
    FBooks: TModelCollection;
    FCreatedAt, FUpdatedAt: TDateTime;
  protected
    class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Email: string read FEmail write FEmail;
    property Books: TModelCollection read FBooks;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
  end;

implementation

uses
  Book;

class procedure TAuthor.Configure(Model: TModelInfo);
begin
  Model.Fillable(['name', 'email']);
  Model.HasMany('Books', TBook);
end;
```

`Fillable` lists the fields a request is allowed to fill. `HasMany` says that one author has many books.

Now `app/Models/Book.pas`. Add `Author` to the `uses` at the top of the file. Units that start with `Clermont.` belong to the framework and live in `framework/src`. The others, like `Author`, are yours:

```pascal
uses
  Clermont.Orm, Clermont.Serializer, Author;

type
  TBook = class;

  TBook = class(TModel<TBook>)
  private
    FId, FAuthorId: Int64;
    FTitle: string;
    FPrice: Currency;
    FAuthor: TAuthor;
    FCreatedAt, FUpdatedAt: TDateTime;
  protected
    class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property AuthorId: Int64 read FAuthorId write FAuthorId;
    property Title: string read FTitle write FTitle;
    property Price: Currency read FPrice write FPrice;
    property Author: TAuthor read FAuthor;   { belongs to, through author_id }
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
  end;

implementation

class procedure TBook.Configure(Model: TModelInfo);
begin
  Model.Fillable(['author_id', 'title', 'price']);
end;
```

The `Author` property is enough to declare the other side of the relationship. The framework finds it through `author_id`.

**Why the two sides look different.** In Pascal, two units cannot use each other in their `interface` sections. So one side, here `Author`, declares its list as `TModelCollection` and mentions `Book` only in the `implementation`.

Leave the rest of each generated file as it is, including the `initialization` section at the end.

## Set the validation rules

Requests check the input before your controller runs. `Rules` returns pairs: the field, then its rules.

`StoreAuthorRequest.pas`:

```pascal
  Result := [
    'name', 'required|string|max:120',
    'email', 'required|email|unique:authors,email'
  ];
```

`StoreBookRequest.pas`:

```pascal
  Result := [
    'author_id', 'required|integer|exists:authors,id',
    'title', 'required|string|max:200',
    'price', 'required|numeric|min:0'
  ];
```

An update may send only some of the fields. That is what `sometimes` is for: the rules apply only when the field is present.

`UpdateBookRequest.pas`:

```pascal
  Result := [
    'author_id', 'sometimes|required|integer|exists:authors,id',
    'title', 'sometimes|required|string|max:200',
    'price', 'sometimes|required|numeric|min:0'
  ];
```

`UpdateAuthorRequest.pas` has one more detail. When you save an author without changing the email, the `unique` rule must ignore that author's own row. Add `Clermont.Validation` to a `uses` below `implementation`:

```pascal
implementation

uses
  Clermont.Validation;
```

Then write the rules:

```pascal
  Result := [
    'name', 'sometimes|required|string|max:120',
    'email', 'sometimes|required|email|' + Rule.Unique('authors', 'email').Ignore(RouteInt('author'))
  ];
```

`RouteInt('author')` reads the id from the URL, such as the `1` in `/api/authors/1`.

## Shape the JSON

A resource decides which fields the client sees. In `app/Http/Resources/AuthorResource.pas`:

```pascal
function TAuthorResource.ToArray: TJson;
begin
  Result := Obj([
    'id', Model.Id,
    'name', Model.Name,
    'email', Model.Email
  ]);
end;
```

In `BookResource.pas`, the author goes inside the book:

```pascal
implementation

uses
  AuthorResource;

function TBookResource.ToArray: TJson;
begin
  Result := Obj([
    'id', Model.Id,
    'title', Model.Title,
    'price', Model.Price,
    'author', TAuthorResource.Make(WhenLoaded('author'))
  ]);
end;
```

`WhenLoaded` includes the author only if you loaded it. A resource never runs a hidden query.

## Write the controller

The generated controllers already create, list, show, update and delete. Leave `AuthorController` alone.

In `BookController.pas`, change `Index` and `Show` to use the resource and bring the author along:

```pascal
implementation

uses
  BookResource;

function TBookController.Index(Request: TRequest): TObject;
begin
  Result := TBookResource.Collection(
    TBook.Include('author').OrderBy('title').Paginate(Request.Integer('per_page', 10)));
end;

function TBookController.Show(Book: TBook): TObject;
begin
  Book.Load('author');
  Result := TBookResource.Make(Book);
end;
```

- `Include` loads the authors of the whole page at once, not one query per book.
- `Paginate` splits the list into pages. The client picks the size with `per_page`, and the default here is 10.
- `Show` receives the book ready to use. The framework finds it by the id in the URL and answers 404 if it does not exist.

## Register the routes

In `routes/api.pas`, add the two controllers to `uses`:

```pascal
uses
  Clermont.Routing, StatusController, AuthorController, BookController;
```

Then add these lines inside `ApiRoutes`, after `begin`:

```pascal
  Route.ApiResource('authors', TAuthorController);
  Route.ApiResource('books', TBookController);
```

Each `ApiResource` registers five routes: list, create, show, update and delete. All of them get the `/api` prefix.

## Try it out

Create the tables and start the server:

```bash
./clermont migrate
./clermont serve --watch         # recompiles and restarts every time you save
```

In another terminal, create an author:

```bash
curl localhost:8000/api/authors -H 'Content-Type: application/json' -d '{"name":"Jane Austen","email":"jane@example.com"}'
```

The answer is a 201 with the new row:

```json
{"id":1,"name":"Jane Austen","email":"jane@example.com","created_at":"2026-12-31T13:47:32.000000Z","updated_at":"2026-12-31T13:47:32.000000Z"}
```

Now two books. The second one is free, and you will need it later:

```bash
curl localhost:8000/api/books -H 'Content-Type: application/json' -d '{"author_id":1,"title":"Emma","price":19.90}'
curl localhost:8000/api/books -H 'Content-Type: application/json' -d '{"author_id":1,"title":"Persuasion","price":0}'
```

Read one book:

```bash
curl localhost:8000/api/books/1
```

The author comes along, in the shape your resource defined:

```json
{"data":{"id":1,"title":"Emma","price":19.9,"author":{"id":1,"name":"Jane Austen","email":"jane@example.com"}}}
```

Send an empty book to see the validation at work:

```bash
curl localhost:8000/api/books -H 'Content-Type: application/json' -d '{}'
```

Your rules turn into a 422 with one entry per field:

```json
{"message":"author id is required. (and 2 more errors)","errors":{"author_id":["author id is required."],"title":["title is required."],"price":["price is required."]}}
```

Try the rest too:

```bash
curl 'localhost:8000/api/books?per_page=1'                 # one page, with links and totals
curl localhost:8000/api/authors/1 -X PUT -H 'Content-Type: application/json' -d '{"name":"J. Austen"}'
./clermont route:list                                      # every route of the API
```

Forgot a column? Fix the migration and run `./clermont migrate:fresh`. It **deletes all the tables** and creates them again, so use it only during development.

## Protect the routes with a middleware

A middleware runs before the controller and can stop the request. This one asks for a token:

```bash
./clermont make:middleware EnsureTokenIsValid
```

Fill in `Handle` in `app/Http/Middleware/EnsureTokenIsValid.pas`:

```pascal
function TEnsureTokenIsValid.Handle(Request: TRequest; Next: TNext): TResponse;
begin
  if Request.BearerToken <> 'secret' then
    Exit(Response.Json(['message', 'Invalid token'], 401));
  Result := Next(Request).Header('X-Store', 'yes');
end;
```

`Next(Request)` continues to the controller. You can change the response on the way back, as the `X-Store` header does here.

Give the middleware a short name in `bootstrap/app.pas`. Add `EnsureTokenIsValid` to the `uses` there too:

```pascal
procedure ConfigureMiddleware(Middleware: TMiddlewareConfig);
begin
  Middleware.Alias('token', TEnsureTokenIsValid);
end;
```

Now use that name in `routes/api.pas`:

```pascal
  Route.Middleware('token').ApiResource('books', TBookController);
```

Without the token, the books answer 401. With it, they work as before:

```bash
curl localhost:8000/api/books/1
curl localhost:8000/api/books/1 -H 'Authorization: Bearer secret'
```

A fixed token is fine for learning. For a real API, `./clermont install:api` sets up registration, login and tokens per user.

## Return your own error

Say a book with no price is not for sale yet. Create an exception for that:

```bash
./clermont make:exception BookUnavailable
```

The unit is `BookUnavailable` and the class is `EBookUnavailable`, because exceptions start with `E` in Pascal. Add the unit to the `uses` of `BookController.pas` and raise it in `Show`:

```pascal
uses
  BookResource, BookUnavailable;

function TBookController.Show(Book: TBook): TObject;
begin
  if Book.Price = 0 then
    raise EBookUnavailable.Create(409, 'Book unavailable');
  Book.Load('author');
  Result := TBookResource.Make(Book);
end;
```

Ask for the free book:

```bash
curl localhost:8000/api/books/2 -H 'Authorization: Bearer secret'
```

The client gets a 409 with your message:

```json
{"message": "Book unavailable"}
```

While `APP_DEBUG=true`, the response also shows the exception, the file, the line and the call stack. In production, turn it off and only the message goes out.

## Common stumbles

- **`Identifier not found "TBook"`.** A class from another file only shows up after you add its unit to `uses`. The message tells you which one is missing.
- **Unit names.** A name must be unique in the whole project. It cannot be a reserved word (`Type`, `String`) or a Free Pascal unit (`Process`).
- **No `Free` needed.** Objects go away when the request ends. For a class that is not from the framework, such as `TStringList`, call `Scope.Own(List)`.

## Where to go next

- [Routing](routing.md) shows groups, names, parameters and limits.
- [Example store](example-store.md) is a complete API to read and copy from, with login, orders, queues and tests.
- [What is not included, and why](limits.md) saves you from looking for something that does not exist.
