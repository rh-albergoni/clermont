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
mail, files, notifications and tests. REST APIs only: no views and no sessions. Database: MySQL 8.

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

To try it, you need only Docker:

```bash
docker compose up -d --wait
docker compose exec app bash
```

[Installation](https://rh-albergoni.github.io/clermont/installation.html) continues from there, with autocomplete in VS Code. Without Docker, install Free Pascal 3.2.2, [mORMot 2](https://github.com/synopse/mORMot2) and MySQL 8. Tested on Linux x86-64.

[MIT](LICENSE) license.
