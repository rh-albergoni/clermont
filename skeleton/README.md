# My API

Built with [Clermont](https://rh-albergoni.github.io/clermont/). You need only Docker.

```bash
./clermont serve --watch          # http://127.0.0.1:8000/api/status, rebuilds when something changes
./clermont route:list
./clermont make:model Customer -m --api -R
./clermont migrate
./clermont test
./clermont list                   # all commands
```

After cloning this project:

```bash
cp .env.example .env
./clermont key:generate
./clermont migrate
./clermont vscode                 # autocomplete in VS Code
```

To build an API step by step, read [Your first CRUD](https://rh-albergoni.github.io/clermont/first-crud.html).

Production: `./clermont build --release` creates `build/release/app`, which runs on its own (`app serve`) next to `.env`
and the `lang` and `storage` folders.
