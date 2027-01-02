# Command line

`./clermont` is the tool you use all day. It creates files, runs migrations, starts the server, runs the tests and builds the executable for production.

## Create a project

```bash
clermont new store               # runs on Docker, with SQLite
clermont new store --mysql       # with a MySQL just for it
clermont update                  # downloads the latest version of the framework
```

[Installation](installation.md) shows how to get the `clermont` command, and how to work without Docker. For the whole path up to an API with a database, follow [Your first CRUD](first-crud.md).

Inside a project, `clermont` and `./clermont` are the same. With Docker, each command runs in a container that is removed at the end. A variable you set in the terminal is passed on when its name is in `.env.example`, as in `APP_ENV=testing ./clermont migrate`.

The project follows the latest version you downloaded. To stay on one, replace `latest` in the project's `clermont` file with its number.

## Everyday commands

Run these inside the project folder:

```text
./clermont serve --watch       recompiles and restarts when something changes, including .env and lang/
./clermont route:list          --json --path= --name= --method= -v
./clermont make:controller CustomerController --model=Customer --requests
./clermont test                compiles the app with tests/ and runs the tests
./clermont build --release     build/release/app, for production: ./app serve
./clermont build --debug       reports memory leaks and objects used in another thread
./clermont list                every command
```

If your code does not compile while `serve --watch` is running, the previous version stays up.

## What runs where

Some commands run in the tool itself, without compiling your app: `make:*`, `install:api`, `build`, `down`, `up`, `env`, `key:generate`, `lang:publish` and `stub:publish`.

Everything else needs your app. The tool compiles it, only if something changed, and passes the command on. The exit code you get is the app's.

`APP_ENV=production` uses release mode.

## Generators

`make:model` is the one you will use most. With `-a` it creates everything around the model too.

| What for | Generators |
|---|---|
| HTTP | `controller`, `request`, `resource`, `middleware`, `policy`, `rule` |
| Database | `model`, `migration`, `factory`, `seeder`, `observer` |
| Business code | `service`, `repository`, `provider`, `exception`, `command` |
| Background work | `job`, `event`, `listener`, `mail`, `notification` |
| Tests | `test` |

Put `make:` before the name, as in `make:service`. Both `service` and `repository` create a `TService` class, ready for injection, in `app/Services` or `app/Repositories`.

## Your own command

```bash
./clermont make:command SendEmails --command=mail:send
```

The signature declares the arguments and options:

```pascal
function TSendEmails.Signature: string;
begin
  Result := 'mail:send {user} {ids?*} {--F|queue=default : Queue name}';
end;
```

To run a command from inside the app, use `Cli.Call('mail:send', ['1'])`.

## Units that load themselves

You do not need to list every unit in the program. The ones in these folders join on their own:

- `config`
- `app/Providers`, `app/Policies` and `app/Console/Commands`
- `app/Events`, `app/Listeners`, `app/Jobs` and `app/Notifications`
- `database/migrations`, `database/seeders` and `database/factories`

A unit name is unique in the whole project, even across folders.

## Deploy

Copy `build/release/app`, the `.env` and the `lang/` and `storage/` folders to the server.

Without `lang/`, your app's messages come out as their key, such as `store.no_photo`. The framework's own messages are already in the executable.

## Add a generator to the framework

This is for people who work on Clermont itself.

1. Create `stubs/NAME.stub`, with the markers `{{ unit }}` and `{{ class }}`.
2. Write a class like the ones in `cli/tool.make.http.pas`.
3. Add its unit to the `uses` of `cli/tool.pas`.

If you create a new folder whose units register themselves, add a line to `AutoloadFolders` in `cli/tool.project.pas`.
