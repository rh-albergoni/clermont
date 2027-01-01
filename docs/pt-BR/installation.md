# Instalação

O Clermont é um framework para criar APIs REST em Free Pascal, com pastas, comandos e convenções prontos para o dia a dia. O que você publica é um executável nativo, com o servidor HTTP dentro. Não há telas, sessão nem nada de navegador.

Este capítulo sobe o ambiente, monta um primeiro projeto e mostra como se escreve o código.

## Comece com Docker

É o jeito mais fácil de rodar o framework, os exemplos e os seus próprios projetos. Você só precisa do Docker e do Git: o compilador, o mORMot 2 e o MySQL vêm nos contêineres, e cada exemplo já tem os bancos criados.

```bash
git clone https://github.com/rh-albergoni/clermont
cd clermont
docker compose up -d --wait         # a primeira vez leva alguns minutos
docker compose exec app bash        # daqui em diante, você está dentro do contêiner
```

Dentro do contêiner, rode qualquer exemplo:

```bash
cd examples/blog
cp .env.example .env
./clermont key:generate
./clermont migrate --seed
./clermont serve --watch            # http://127.0.0.1:8000, aberto também para a sua máquina
```

Você edita os arquivos na sua máquina, no editor que preferir. O `--watch` recompila quando você salva.

- Se a porta 8000 estiver ocupada, suba com `PORT=8001 docker compose up -d --wait`.
- No Linux, se `id -u` não mostrar 1000, suba com `DOCKER_USER=$(id -u):$(id -g) docker compose up -d --wait`.
- `docker compose down` desliga tudo e guarda os dados. Com `-v`, ele apaga os bancos também.

### Autocomplete no VS Code

Um projeto criado com `new-project` já vem com isso pronto. Na pasta do framework, rode uma vez, na sua máquina e fora do contêiner:

```bash
bin/setup-vscode
```

O comando copia para `~/.clermont` o que o editor precisa ler (uns 250 MB) e cria o `.vscode/settings.json`. Não é preciso instalar o Free Pascal. Depois:

1. Instale a extensão [FreePascal Toolkit](https://marketplace.visualstudio.com/items?itemName=coolchyni.fpctoolkit). No Windows com WSL, instale no WSL.
2. Abra a pasta `clermont`, ou a do seu projeto, e não a que está acima dela.
3. Rode **Developer: Reload Window**.

Você ganha sugestões, descrições e ir para a definição (F12). Compilar continua sendo no contêiner.

> **O F12 pode abrir o `User` errado.** Vários exemplos têm uma unit com esse nome, e a extensão pode escolher a de outro exemplo.

Se preferir o próprio VS Code dentro do contêiner, instale a extensão Dev Containers e escolha **Reopen in Container**. Nesse caso, você não precisa do `bin/setup-vscode`.

## Seu primeiro projeto em 5 minutos

Este passeio rápido monta uma lista de tarefas. Para um tutorial mais calmo, passo a passo, vá para [Primeiro CRUD](first-crud.md).

### Crie o projeto

Na pasta em que você guarda os seus projetos, na sua máquina e fora de qualquer contêiner:

```bash
clermont/bin/new-project tasks      # a primeira vez leva alguns minutos
cd tasks
docker compose up -d --wait
docker compose exec app bash        # daqui em diante, você está dentro do contêiner
./clermont make:model Task -m --api -R
```

O projeto já vem com o MySQL, um banco para o app, outro para os testes e o [autocomplete](#autocomplete-in-vs-code) configurado. O framework fica dentro da imagem Docker, então a sua pasta tem só o seu código.

O último comando cria o model, a migration, o controller e os dois form requests. Agora diga ao Clermont quais colunas você quer.

### Descreva as colunas

Em `database/migrations/m..._create_tasks_table.pas`, depois de `Table.Id;`:

```pascal
  Table.Str('name');
  Table.Boolean('done').Default(False);
```

Em `app/Models/Task.pas`, dê uma propriedade a cada coluna. Assim o compilador confere o nome e o tipo em todo lugar em que você usar:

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

Em `app/Http/Requests/UpdateTaskRequest.pas`:

```pascal
    'name', 'sometimes|required|string|max:255',
    'done', 'boolean'
```

Em `routes/api.pas`, coloque `TaskController` no `uses` e registre as rotas:

```pascal
  Route.ApiResource('tasks', TTaskController);
```

### Rode

```bash
./clermont migrate
./clermont serve --watch         # recompila e reinicia toda vez que você salva um arquivo
```

Em outro terminal:

```bash
curl localhost:8000/api/tasks -H 'Content-Type: application/json' -d '{"name":"Learn Pascal"}'
curl localhost:8000/api/tasks -H 'Content-Type: application/json' -d '{}'          # 422, com o motivo
curl localhost:8000/api/tasks/1 -X PUT -H 'Content-Type: application/json' -d '{"done":true}'
curl localhost:8000/api/tasks
```

### O que vem depois

- **Login por token:** `./clermont install:api`.
- **Testes:** rode `./clermont test`.
- **Produção:** `./clermont build --release`. Leve para o servidor `build/release/app`, o `.env` e as pastas `lang/` e `storage/`.

## Como se escreve

Alguns nomes são diferentes do que você talvez espere, quase sempre porque o Pascal reserva a palavra óbvia. Deixe esta tabela por perto nos primeiros dias.

| Para | Escreva | Por quê |
|---|---|---|
| Carregar relações | `TCustomer.Include('orders')` | `with` é uma instrução do Pascal |
| Criar e gravar | `TCustomer.New([...])` | `Create` é o construtor de toda classe |
| Apagar, no controller ou no model | `Delete`, `TCustomer.Delete([1])` | `Destroy` é o destrutor. O nome da rota continua `x.destroy` |
| Permitir criar, na policy | `New`. A habilidade continua `'create'` | mesmo motivo de cima |
| Pegar tudo, menos alguns | `Excluding` (request, rotas), `Except_` (coleções, `Arr`), `AllExcept` (validação) | `except` faz parte do `try` |
| Adicionar colunas de texto e de conjunto | `Table.Str`, `Table.SetOf` | `string` e `set` são da linguagem |
| Definir o destinatário do e-mail | `Mail.ToAddress` | `to` é do `for` |
| Ler texto e arquivo da requisição | `Request.Str`, `GetFile` | `string` e `file` são da linguagem |
| Validar listas e arquivos | `Rule.InList`, `Rule.List`, `Rule.FileTypes`/`AnyFile` | palavras reservadas |
| Comparar com um padrão, repetir texto, gravar em lista | `Str.Matches`, `Str.Times`, `Arr.Put` | palavras reservadas |
| Deixar um texto seguro para HTML | `Str.EscapeHtml(Text)` | barra HTML enviado pelo usuário |
| Passar nomes e valores | `['name', 'Anna', 'age', 5]` | os pares vêm em sequência |
| Usar um objeto ou uma lista como valor | `Obj(['a', 1])`, `ListOf([1, 2])` | os dois são `TJson` |
| Passar uma função | procedure ou método com nome. Em `where`, `.WhereGroup ... .EndGroup` | o FPC 3.2.2 não tem função anônima |
| Apontar a rota para um método | `Orders := Route.Controller<TOrderController>; Route.Get('/orders', Orders.Index)` | achar o método pelo nome perderia a conferência do compilador |
| Receber o model da rota | `Route.Get<TCustomer>('/customers/{customer}', Customers.Show)` | o tipo dos parâmetros não existe em tempo de execução, por isso vai entre `< >` |
| Receber um serviço | `property Service: TService read FService write FService;` em `published` | o container só enxerga o que é `published` |
| Mapear as colunas do model | uma propriedade `published` por coluna | os tipos são conferidos ao compilar |
| Ler uma relação | só está lá o que veio por `Include` ou `Load` | nada de N+1 sem aviso |
| Mandar um job para a fila | `TJob.Create(...).OnQueue('x').Dispatch` | o Pascal não avisa quando a instrução termina |
| Dar nome a uma classe | `TUser`, `TStoreRequest`, nas units `User` e `StoreRequest`. Exceções começam com `E` | convenção do Pascal |
| Dar nome a uma unit | único no projeto. O que você usar vai no `uses` | o Pascal acha as units pelo nome |

O resto segue convenções fixas: nomes de tabelas e chaves, `.env`, regras de validação, formato dos erros e da paginação, middlewares, comandos e as tabelas de filas e de tokens.

## Pascal para quem vem de outra linguagem

Alguns hábitos economizam tempo na primeira semana.

- **Ninguém chama `Free` no app.** Models, coleções, `TJson`, jobs e requests somem no fim da requisição, do job ou do comando. Para uma classe de terceiros, chame `Scope.Own(MyObject)`.
- **Use `//` em comentário que tem chaves dentro.** `{ {"id": 1} }` termina na primeira `}` e o resto vira erro de sintaxe.
- **Atribuição é `:=` e comparação é `=`.** Texto vai entre aspas simples. Para escrever uma aspa dentro dele, dobre: `'it''s'`.
- **Maiúsculas não importam.** `Order` e `order` são o mesmo nome. Um parâmetro chamado `Paid` esconde o valor `paid` de um enumerado.
- **Dois models que se citam** não podem fazer isso os dois na `interface`. [Primeiro CRUD](first-crud.md) mostra a saída.
- **Evite a instrução `with` do Pascal.** Ela esconde de onde vem cada nome. Crie uma variável.
- **Para um `array of string` em um `for`**, declare a lista como constante. `for Word in ['a', 'bcd']` corta os textos.

## Instale sem Docker

O framework também roda com tudo instalado na máquina. O Clermont é testado no Ubuntu 24.04 (x86-64), com Free Pascal 3.2.2 e MySQL 8.0. Outros sistemas não foram testados.

### Compilador, bibliotecas e banco

```bash
sudo apt install fpc zlib1g-dev libssl3 tzdata mysql-server git
fpc -iV        # precisa mostrar 3.2.2
```

### mORMot 2

O mORMot 2 cuida da rede, do TLS e da criptografia por baixo do framework. Rode na pasta `clermont`:

```bash
bin/install-mormot            # baixa em ~/mormot2 e mostra duas linhas de export
```

Ponha as duas linhas no fim do `~/.profile` e abra outro terminal.

O comando baixa a versão do mORMot com que o framework foi testado e a prepara para compilar **sem** as bibliotecas estáticas do mORMot. Isso tem dois efeitos:

- Ele usa a zlib do sistema. É por isso que você instalou o `zlib1g-dev`. O servidor de produção precisa da `libz.so.1`.
- CRC32C e SHA-512 usam o código do próprio mORMot, que pode ser mais lento.

> **Com as bibliotecas estáticas**, o caminho que o mORMot recomenda, clone o repositório dele, baixe o `mormot2static.7z` (o link está em `static/README.md`), extraia em `static/` e defina só `MORMOT`. **Isso não foi testado com o framework.**

### Um banco para o app, outro para os testes

```sql
CREATE DATABASE store;
CREATE DATABASE store_test;      -- o clermont test APAGA as tabelas deste
CREATE USER 'store'@'localhost' IDENTIFIED BY 'choose-a-password';
GRANT ALL ON store.* TO 'store'@'localhost';
GRANT ALL ON `store\_test%`.* TO 'store'@'localhost';
```

O `%` no fim cobre os bancos `store_test_test_1`, `_2` e assim por diante, criados pelo `clermont test --parallel`.

### Crie o projeto

```bash
bin/new-project store $MORMOT
cd store
nano .env                       # DB_DATABASE, DB_USERNAME e DB_PASSWORD
```

Com a pasta do mORMot 2 no comando, ou na variável `MORMOT`, o projeto usa o Free Pascal da máquina em vez do Docker. Para os testes, preencha `DB_*` também no `.env.testing`.

## Problemas comuns

Procure na primeira coluna a mensagem que apareceu.

| Mensagem | O que fazer |
|---|---|
| `Object ../../static/x86_64-linux/... not found`, `Error while linking` | faltam as bibliotecas estáticas do mORMot. Volte ao passo do mORMot 2 |
| `cannot find -lz` | instale o `zlib1g-dev` |
| `mORMot 2 not found` | defina `MORMOT` ou crie o atalho `vendor/mormot2` |
| `Identifier not found "TCustomer"` | falta uma unit no `uses`. O Clermont diz qual é |
| `Unsupported MySQL login method: sha256_password` | quase sempre é um usuário que não existe. Confira `DB_USERNAME` |
| `Port 8000 ... already allocated` | outro programa usa a porta. Ponha `PORT=8001` no `.env` do projeto e rode `docker compose up -d --wait` de novo |
| `Two units are named X` | o nome da unit é único no projeto, mesmo em pastas diferentes. Renomeie uma |
