# Installation

Clermont is a framework for building REST APIs in Free Pascal, with folders, commands and conventions ready for everyday work. What you ship is a native executable with the HTTP server inside. There are no views, no sessions and nothing else tied to a browser.

This chapter installs the tool, builds a first project and shows how the code is written. You do not need to know Pascal.

## Install

You need Linux (x86-64) with [Docker](https://docs.docker.com/engine/install). Windows with WSL works too. There is nothing else to install: the compiler and the libraries come in a Docker image.

```bash
curl -fsSL https://rh-albergoni.github.io/clermont/install.sh | sh
```

It creates one file, `~/.local/bin/clermont`, and downloads the image (about 110 MB). You do this once per machine. To get a newer version of the framework, run `clermont update`.

## Your first project in 5 minutes

This quick tour builds a task list. For a slower, step-by-step tutorial, go to [Your first CRUD](first-crud.md).

### Create the project

In the folder where you keep your projects:

```bash
clermont new tasks
cd tasks
./clermont serve --watch         # http://127.0.0.1:8000/api/status already answers
```

That is a working API, with its tables already created. Leave it running and open another terminal in the same folder:

```bash
./clermont make:model Task -m --api -R
```

It creates the model, the migration, the controller and the two form requests. Now tell Clermont which columns you want.

You never have to enter a container. `./clermont` starts one, runs the command in it and removes it at the end. The files stay in your folder and belong to your user.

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

Create the table. The server that is running recompiles by itself every time you save:

```bash
./clermont migrate
```

Then call the API:

```bash
curl localhost:8000/api/tasks -H 'Content-Type: application/json' -d '{"name":"Learn Pascal"}'
curl localhost:8000/api/tasks -H 'Content-Type: application/json' -d '{}'          # 422, with the reason
curl localhost:8000/api/tasks/1 -X PUT -H 'Content-Type: application/json' -d '{"done":true}'
curl localhost:8000/api/tasks
```

### What comes next

- **Token login:** `./clermont install:api`.
- **Tests:** run `./clermont test`.
- **Production:** `./clermont build --release`. Copy `build/release/app`, the `.env` and the `lang/` and `storage/` folders to the server. It needs Ubuntu 24.04 or another Linux of the same age or newer, with `libssl3`, `zlib1g` and, if you use SQLite, `libsqlite3-0`.

### SQLite or MySQL

A new project uses SQLite. The database is a file, `database/database.sqlite`, and the tests have another one. There is nothing to configure.

Your code is the same with MySQL. To start with it, create the project like this, and Docker runs a MySQL just for it:

```bash
clermont new store --mysql
cd store
docker compose up -d --wait
./clermont migrate
```

To change an existing project, or to use a MySQL you already have, set `DB_CONNECTION=mysql` and the other `DB_*` lines in `.env` and in `.env.testing`. SQLite writes one thing at a time, so choose MySQL when many people write at once or when the API runs on more than one server. [What is not included](limits.md) lists the few differences.

## Autocomplete in VS Code

The project already comes configured. You only install the extension:

1. Open the project folder in VS Code, and not the one above it.
2. Accept the suggestion to install [FreePascal Toolkit](https://marketplace.visualstudio.com/items?itemName=coolchyni.fpctoolkit). On Windows with WSL, install it in WSL.
3. Run **Developer: Reload Window**.

You get suggestions, descriptions and go to definition (F12). The files the editor reads are in `~/.clermont` (about 60 MB).

If you cloned a project made on another machine, run `./clermont vscode` once.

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

Every file is a **unit**, and every unit has the same two halves:

```pascal
unit Greeting;                         // the same name as the file, Greeting.pas

{$mode delphi}{$H+}

interface                              // what other files can see

function Greet(const Name: string): string;

implementation                         // how it works

uses
  Clermont.Support;                    // the imports

function Greet(const Name: string): string;
var
  Clean: string;                       // variables are declared before begin
begin
  Clean := Str.Trim(Name);             // := stores a value
  if Clean = '' then                   // = compares
    Result := 'Hello!'                 // Result is what the function returns
  else
    Result := 'Hello, ' + Clean + '!';
end;

end.                                   // the file ends with a period
```

`begin` and `end` do the job of braces. A method is declared in the class, in the `interface`, and written again with its body in the `implementation`.

A few habits save you time in the first week.

- **Nobody calls `Free` in the app.** Models, collections, `TJson`, jobs and requests go away when the request, job or command ends. For a third-party class, call `Scope.Own(MyObject)`.
- **Use `//` for a comment with braces inside.** `{ {"id": 1} }` ends at the first `}` and the rest becomes a syntax error.
- **Assignment is `:=` and comparison is `=`.** Text goes between single quotes. To write a quote inside it, double it: `'it''s'`.
- **Case does not matter.** `Order` and `order` are the same name. A parameter called `Paid` hides the enum value `paid`.
- **Two models that mention each other** cannot both do it in the `interface`. [Your first CRUD](first-crud.md) shows the way out.
- **Avoid the Pascal `with` statement.** It hides where each name comes from. Create a variable.
- **For an `array of string` in a `for`**, declare the list as a constant. `for Word in ['a', 'bcd']` cuts the texts short.

## Mistakes of the first day

The compiler stops at the first line it does not understand. The message shows the file, the line and the column, and often the mistake is at the end of the line **before**.

| Message | What happened |
|---|---|
| `Syntax error, ";" expected but "identifier ..." found` | a `;` is missing at the end of the previous line |
| `Syntax error, ";" expected but "." found`, on the last line | a `begin` has no `end` |
| `Syntax error, ";" expected but "ELSE" found` | there is a `;` right before `else`. Remove it |
| `illegal character "'"'"` | text goes between single quotes: `'like this'` |
| `Illegal expression` | often a `=` where you wanted to store a value. Use `:=` |
| `Identifier not found "TTask"` | the unit is missing from `uses`. When the class is yours, the next line says which one to add |
| `Identifier not found "Total"` | the variable was not declared in `var`, before `begin` |
| `Incompatible types: got "ShortInt" expected "TObject"` | the value has another type. In a controller, return a model, a resource or `Obj([...])` |
| `Forward declaration not solved "..."` | the method is in the class, but its body is missing from the `implementation` |
| `Two units are named X` | a unit name is unique in the project, even across folders. Rename one |
| A new column does not show up in the JSON | the model needs a `published` property for it |
| A field is not saved | add it to `Fillable`, in the model, and to the rules of the request |

If your code does not compile while `serve --watch` is running, the previous version stays up. Fix it, save, and it continues.

## Install without Docker

The framework also runs with everything installed on the machine. Clermont is tested on Ubuntu 24.04 (x86-64) with Free Pascal 3.2.2 and MySQL 8.0. Other systems have not been tested.

### Compiler, libraries and database

```bash
sudo apt install fpc zlib1g-dev libssl3 libsqlite3-0 tzdata git
sudo apt install mysql-server      # only if you want MySQL
fpc -iV        # must print 3.2.2
```

### mORMot 2

mORMot 2 handles networking, TLS and cryptography underneath the framework. Download Clermont and run this from its folder:

```bash
git clone https://github.com/rh-albergoni/clermont
cd clermont
bin/install-mormot            # downloads to ~/mormot2 and prints two export lines
```

Add the two lines to the end of `~/.profile` and open a new terminal.

The command downloads the mORMot version the framework was tested with and prepares it to compile **without** the mORMot static libraries. That has two effects:

- It uses the system zlib. That is why you installed `zlib1g-dev`. The production server needs `libz.so.1`.
- CRC32C and SHA-512 use mORMot's own code, which can be slower.

> **With the static libraries**, the path mORMot recommends, clone its repository, download `mormot2static.7z` (the link is in `static/README.md`), extract it into `static/` and set only `MORMOT`. **This has not been tested with the framework.**

### With MySQL: one database for the app, another for the tests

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
./clermont migrate
./clermont serve --watch
```

The project finds the framework through the `vendor/clermont` symlink, and then uses the Free Pascal of the machine instead of Docker. It starts with SQLite. For MySQL, set `DB_CONNECTION=mysql` and the other `DB_*` lines in `.env` and `.env.testing`.

## Common problems

Find the message you got in the first column.

| Message | What to do |
|---|---|
| `clermont: command not found` | open a new terminal. If it continues, put `export PATH="$HOME/.local/bin:$PATH"` at the end of `~/.bashrc` or `~/.zshrc` |
| `Docker is not answering` | start it with `sudo systemctl start docker`. If Docker says `permission denied`, run `sudo usermod -aG docker $USER`, log out and back in |
| `Could not open 127.0.0.1:8000` | another program uses the port. Put `SERVER_PORT=8001` in `.env` |
| `port is already allocated`, with `--mysql` | another project uses the same MySQL port. Change `DB_PORT` in `.env` and in `.env.testing` |
| `APP_KEY` missing after cloning a project | `cp .env.example .env` and then `./clermont key:generate` |
| `Unsupported MySQL login method: sha256_password` | almost always a user that does not exist. Check `DB_USERNAME` |
| `database is locked`, `EDbDeadlock` with SQLite | something is writing for more than 5 seconds. Make the transaction shorter, or use MySQL |
| Without Docker: `Object ../../static/x86_64-linux/... not found`, `Error while linking` | the mORMot static libraries are missing. Go back to the mORMot 2 step |
| Without Docker: `cannot find -lz` | install `zlib1g-dev` |
| Without Docker: `mORMot 2 not found` | set `MORMOT` or create the `vendor/mormot2` symlink |
