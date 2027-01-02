# Clermont

A framework for REST APIs in Free Pascal, with folders, commands and conventions ready to use. It is named after the city where Blaise Pascal was born.

You create the project, generate models and controllers with the `clermont` command, and validation, login and queues already work.
What comes out is one native executable, multithreaded, with the HTTP server inside.

```pascal
Route.ApiResource('customers', TCustomerController).AuthorizeResource(TCustomer);

function TCustomerController.Store(Request: TStoreCustomerRequest): TObject;
begin
  Result := TCustomerResource.Make(TCustomer.New(Request.Validated));   { 201 }
end;
```

Routes, container, form requests, ORM, migrations, factories, resources, policies, API tokens, queues, events, scheduler, cache,
mail, files, notifications and tests. REST APIs only: no views and no sessions. Database: SQLite or MySQL 8, with the same code.

**[Read the documentation](https://rh-albergoni.github.io/clermont/)**, in English or Portuguese.

- [Install it and run your first project in 5 minutes](https://rh-albergoni.github.io/clermont/installation.html)
- [Build your first CRUD](https://rh-albergoni.github.io/clermont/first-crud.html)
- [See the examples: seven small apps, from one route to a whole store](examples/README.md)
- [What is not included, and why](https://rh-albergoni.github.io/clermont/limits.html)

| Folder | What is in it |
|---|---|
| `src` | the framework |
| `cli`, `stubs`, `skeleton`, `bin` | the command-line tool, the generators and the new project |
| `docs` | the documentation and its site |
| `tests` | the framework tests |
| `compose.yml`, `docker` | the environment with everything installed |
| `examples` | seven small apps to read, run and copy from |

You need only Docker, on Linux x86-64 or WSL:

```bash
curl -fsSL https://rh-albergoni.github.io/clermont/install.sh | sh   # once
clermont new tasks && cd tasks
./clermont serve --watch                                             # http://127.0.0.1:8000/api/status
```

[Installation](https://rh-albergoni.github.io/clermont/installation.html) continues from there, with autocomplete in VS Code. It also shows how to work without Docker, with Free Pascal 3.2.2 and [mORMot 2](https://github.com/synopse/mORMot2).

## Work on the framework itself

```bash
docker compose up -d --wait         # with MySQL, Redis and what the tests call
docker compose exec app bash        # the tests and the examples run in here
bin/setup-vscode                    # autocomplete, outside the container
```

- If port 8000 is taken, start with `PORT=8001 docker compose up -d --wait`.
- If `id -u` does not print 1000, start with `DOCKER_USER=$(id -u):$(id -g) docker compose up -d --wait`.

[MIT](LICENSE) license.
