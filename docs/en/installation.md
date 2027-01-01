# Installation

Clermont is a framework for building REST APIs in Free Pascal, with folders, commands and conventions ready for everyday work. What you ship is a native executable with the HTTP server inside. There are no views, no sessions and nothing else tied to a browser.

This chapter starts the environment, builds a first project and shows how the code is written.

## Start with Docker

This is the easiest way to run the framework, its examples and your own projects. You need only Docker and Git: the compiler, mORMot 2 and MySQL come in the containers, and each example already has its databases.

```bash
git clone https://github.com/rh-albergoni/clermont
cd clermont
docker compose up -d --wait         # the first time takes a few minutes
docker compose exec app bash        # from here on, you are inside the container
```

Inside the container, run any example:

```bash
cd examples/blog
cp .env.example .env
./clermont key:generate
./clermont migrate --seed
./clermont serve --watch            # http://127.0.0.1:8000, open to your machine too
```

You edit the files on your machine, in the editor you like. `--watch` recompiles when you save.

- If port 8000 is taken, start with `PORT=8001 docker compose up -d --wait`.
- On Linux, if `id -u` does not print 1000, start with `DOCKER_USER=$(id -u):$(id -g) docker compose up -d --wait`.
- `docker compose down` stops everything and keeps the data. With `-v`, it deletes the databases too.

### Autocomplete in VS Code

A project made with `new-project` already has this done. In the framework folder, run it once, on your machine and outside the container:

```bash
bin/setup-vscode
```

It copies to `~/.clermont` what the editor needs to read (about 250 MB) and creates `.vscode/settings.json`. There is no need to install Free Pascal. Then:

1. Install the [FreePascal Toolkit](https://marketplace.visualstudio.com/items?itemName=coolchyni.fpctoolkit) extension. On Windows with WSL, install it in WSL.
2. Open the `clermont` folder, or the one of your project, and not the one above it.
3. Run **Developer: Reload Window**.

You get suggestions, descriptions and go to definition (F12). Compiling is still done in the container.

> **F12 may open the wrong `User`.** Several examples have a unit with that name, and the extension may pick the one from another example.

If you prefer to have VS Code itself inside the container, install the Dev Containers extension and choose **Reopen in Container**. In that case you do not need `bin/setup-vscode`.

## Your first project in 5 minutes

This quick tour builds a task list. For a slower, step-by-step tutorial, go to [Your first CRUD](first-crud.md).

### Create the project

In the folder where you keep your projects, on your machine and outside any container:

```bash
clermont/bin/new-project tasks      # the first time takes a few minutes
cd tasks
docker compose up -d --wait
docker compose exec app bash        # from here on, you are inside the container
./clermont make:model Task -m --api -R
```

The project comes with MySQL, a database for the app, another for the tests and [autocomplete](#autocomplete-in-vs-code) set up. The framework is inside the Docker image, so your folder has only your code.

The last command creates the model, the migration, the controller and the two form requests. Now tell Clermont which columns you want.

### Describe the columns

In `database/migrations/m..._create_tasks_table.pas`, after `Table.Id;`:

```pascal
  Table.Str('name');
  Table.Boolean('done').Default(False);
```

In `app/Models/Task.pas`, give each column a property. The compiler then checks the name and the type everywhere you use it:

```pascal
  private
    FName: string;
    FDone: Boolean;
  ...
  published
    property Name: string read FName write FName;
    property Done: Boolean read FDone write FDone;
  ...
  Model.Fillable(['name', 'done']);
```

In `app/Http/Requests/UpdateTaskRequest.pas`:

```pascal
    'name', 'sometimes|required|string|max:255',
    'done', 'boolean'
```

In `routes/api.pas`, add `TaskController` to `uses` and register the routes:

```pascal
  Route.ApiResource('tasks', TTaskController);
```

### Run it

```bash
./clermont migrate
./clermont serve --watch         # recompiles and restarts every time you save a file
```

In another terminal:

```bash
curl localhost:8000/api/tasks -H 'Content-Type: application/json' -d '{"name":"Learn Pascal"}'
curl localhost:8000/api/tasks -H 'Content-Type: application/json' -d '{}'          # 422, with the reason
curl localhost:8000/api/tasks/1 -X PUT -H 'Content-Type: application/json' -d '{"done":true}'
curl localhost:8000/api/tasks
```

### What comes next

- **Token login:** `./clermont install:api`.
- **Tests:** run `./clermont test`.
- **Production:** `./clermont build --release`. Copy `build/release/app`, the `.env` and the `lang/` and `storage/` folders to the server.

## How you write it

Some names differ from what you may expect, almost always because Pascal reserves the obvious word. Keep this table at hand in the first days.

| To | Write | Why |
|---|---|---|
| Load relationships | `TCustomer.Include('orders')` | `with` is a Pascal statement |
| Create and save | `TCustomer.New([...])` | `Create` is the constructor of every class |
| Delete, in a controller or model | `Delete`, `TCustomer.Delete([1])` | `Destroy` is the destructor. The route name is still `x.destroy` |
| Allow creating, in a policy | `New`. The ability is still `'create'` | same reason as above |
| Take everything but a few | `Excluding` (request, routes), `Except_` (collections, `Arr`), `AllExcept` (validation) | `except` belongs to `try` |
| Add text and set columns | `Table.Str`, `Table.SetOf` | `string` and `set` are part of the language |
| Set the email recipient | `Mail.ToAddress` | `to` belongs to `for` |
| Read text and files from the request | `Request.Str`, `GetFile` | `string` and `file` are part of the language |
| Validate lists and files | `Rule.InList`, `Rule.List`, `Rule.FileTypes`/`AnyFile` | reserved words |
| Match a pattern, repeat text, store in a list | `Str.Matches`, `Str.Times`, `Arr.Put` | reserved words |
| Make text safe for HTML | `Str.EscapeHtml(Text)` | keeps out HTML sent by users |
| Pass names and values | `['name', 'Anna', 'age', 5]` | pairs come one after another |
| Use an object or a list as a value | `Obj(['a', 1])`, `ListOf([1, 2])` | both are `TJson` |
| Pass a function | a named procedure or method. In `where`, `.WhereGroup ... .EndGroup` | FPC 3.2.2 has no anonymous functions |
| Route to a method | `Orders := Route.Controller<TOrderController>; Route.Get('/orders', Orders.Index)` | finding a method by its name would lose the compiler check |
| Receive the model of a route | `Route.Get<TCustomer>('/customers/{customer}', Customers.Show)` | parameter types do not exist at run time, so they go between `< >` |
| Receive a service | `property Service: TService read FService write FService;` under `published` | the container only sees `published` members |
| Map the columns of a model | one `published` property per column | types are checked when you compile |
| Read a relationship | only what came through `Include` or `Load` is there | no silent N+1 queries |
| Queue a job | `TJob.Create(...).OnQueue('x').Dispatch` | Pascal does not signal when a statement ends |
| Name a class | `TUser`, `TStoreRequest`, in the units `User` and `StoreRequest`. Exceptions start with `E` | Pascal convention |
| Name a unit | unique in the project. Whatever you use goes in `uses` | Pascal finds units by name |

The rest follows fixed conventions: names of tables and keys, `.env`, validation rules, the format of errors and pagination, middleware, commands, and the queue and token tables.

## Pascal if you come from another language

A few habits save you time in the first week.

- **Nobody calls `Free` in the app.** Models, collections, `TJson`, jobs and requests go away when the request, job or command ends. For a third-party class, call `Scope.Own(MyObject)`.
- **Use `//` for a comment with braces inside.** `{ {"id": 1} }` ends at the first `}` and the rest becomes a syntax error.
- **Assignment is `:=` and comparison is `=`.** Text goes between single quotes. To write a quote inside it, double it: `'it''s'`.
- **Case does not matter.** `Order` and `order` are the same name. A parameter called `Paid` hides the enum value `paid`.
- **Two models that mention each other** cannot both do it in the `interface`. [Your first CRUD](first-crud.md) shows the way out.
- **Avoid the Pascal `with` statement.** It hides where each name comes from. Create a variable.
- **For an `array of string` in a `for`**, declare the list as a constant. `for Word in ['a', 'bcd']` cuts the texts short.

## Install without Docker

The framework also runs with everything installed on the machine. Clermont is tested on Ubuntu 24.04 (x86-64) with Free Pascal 3.2.2 and MySQL 8.0. Other systems have not been tested.

### Compiler, libraries and database

```bash
sudo apt install fpc zlib1g-dev libssl3 tzdata mysql-server git
fpc -iV        # must print 3.2.2
```

### mORMot 2

mORMot 2 handles networking, TLS and cryptography underneath the framework. Run this from the `clermont` folder:

```bash
bin/install-mormot            # downloads to ~/mormot2 and prints two export lines
```

Add the two lines to the end of `~/.profile` and open a new terminal.

The command downloads the mORMot version the framework was tested with and prepares it to compile **without** the mORMot static libraries. That has two effects:

- It uses the system zlib. That is why you installed `zlib1g-dev`. The production server needs `libz.so.1`.
- CRC32C and SHA-512 use mORMot's own code, which can be slower.

> **With the static libraries**, the path mORMot recommends, clone its repository, download `mormot2static.7z` (the link is in `static/README.md`), extract it into `static/` and set only `MORMOT`. **This has not been tested with the framework.**

### One database for the app, another for the tests

```sql
CREATE DATABASE store;
CREATE DATABASE store_test;      -- clermont test DELETES the tables in this one
CREATE USER 'store'@'localhost' IDENTIFIED BY 'choose-a-password';
GRANT ALL ON store.* TO 'store'@'localhost';
GRANT ALL ON `store\_test%`.* TO 'store'@'localhost';
```

The `%` at the end covers the databases `store_test_test_1`, `_2` and so on, created by `clermont test --parallel`.

### Create the project

```bash
bin/new-project store $MORMOT
cd store
nano .env                       # DB_DATABASE, DB_USERNAME and DB_PASSWORD
```

With the mORMot 2 folder in the command, or in the `MORMOT` variable, the project uses the Free Pascal of the machine instead of Docker. For the tests, fill in `DB_*` in `.env.testing` too.

## Common problems

Find the message you got in the first column.

| Message | What to do |
|---|---|
| `Object ../../static/x86_64-linux/... not found`, `Error while linking` | the mORMot static libraries are missing. Go back to the mORMot 2 step |
| `cannot find -lz` | install `zlib1g-dev` |
| `mORMot 2 not found` | set `MORMOT` or create the `vendor/mormot2` symlink |
| `Identifier not found "TCustomer"` | a unit is missing from `uses`. Clermont tells you which one |
| `Unsupported MySQL login method: sha256_password` | almost always a user that does not exist. Check `DB_USERNAME` |
| `Port 8000 ... already allocated` | another program uses the port. Put `PORT=8001` in the project's `.env` and run `docker compose up -d --wait` again |
| `Two units are named X` | a unit name is unique in the project, even across folders. Rename one |
