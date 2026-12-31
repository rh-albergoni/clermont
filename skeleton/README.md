# My API

Built with [Clermont](https://rh-albergoni.github.io/clermont/).

Fill in `DB_*` in `.env` and run `./clermont migrate`. To build an API step by step, read `vendor/clermont/docs/en/first-crud.md`.

```
./clermont serve --watch          # starts at http://127.0.0.1:8000 and rebuilds when something changes
curl http://127.0.0.1:8000/api/status
./clermont route:list
./clermont make:controller CustomerController --model=Customer --requests
./clermont list                   # all commands
```

You need Free Pascal 3.2.2. `vendor/clermont` and `vendor/mormot2` are links to the framework and mORMot 2 folders.
On another machine, create them again or set `CLERMONT_HOME` and `MORMOT`.

Production: `./clermont build --release` creates `build/release/app`, which runs on its own (`app serve`) next to `.env`
and the `lang` and `storage` folders.
