# My API

Built with [Clermont](https://rh-albergoni.github.io/clermont/). You need only Docker.

```bash
docker compose up -d --wait
docker compose exec app bash        # from here on, you are inside the container
./clermont migrate
./clermont serve --watch            # http://127.0.0.1:8000, rebuilds when something changes
```

```bash
./clermont route:list
./clermont make:controller CustomerController --model=Customer --requests
./clermont test
./clermont list                     # all commands
```

To build an API step by step, read [Your first CRUD](https://rh-albergoni.github.io/clermont/first-crud.html).

- **After cloning this project:** `cp .env.example .env` before `docker compose up`, and `./clermont key:generate` inside the container.
- **Autocomplete in VS Code:** run `bin/setup-vscode` outside the container and install the FreePascal Toolkit extension.
- **Port 8000 taken:** put `PORT=8001` in `.env`.
