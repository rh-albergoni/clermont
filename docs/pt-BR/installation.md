# Instalação

O Clermont é um framework para criar APIs REST em Free Pascal, com pastas, comandos e convenções prontos para o dia a dia. O que você publica é um executável nativo, com o servidor HTTP dentro. Não há telas, sessão nem nada de navegador.

Este capítulo instala a ferramenta, monta um primeiro projeto e mostra como se escreve o código. Você não precisa saber Pascal.

## Instale

Você precisa de Linux (x86-64) com [Docker](https://docs.docker.com/engine/install). Windows com WSL também serve. Não há mais nada para instalar: o compilador e as bibliotecas vêm em uma imagem Docker.

```bash
curl -fsSL https://rh-albergoni.github.io/clermont/install.sh | sh
```

O comando cria um arquivo, `~/.local/bin/clermont`, e baixa a imagem (uns 110 MB). Isso é feito uma vez por máquina. Para pegar uma versão mais nova do framework, rode `clermont update`.

## Seu primeiro projeto em 5 minutos

Este passeio rápido monta uma lista de tarefas. Para um tutorial mais calmo, passo a passo, vá para [Primeiro CRUD](first-crud.md).

### Crie o projeto

Na pasta em que você guarda os seus projetos:

```bash
clermont new tasks
cd tasks
./clermont serve --watch         # http://127.0.0.1:8000/api/status já responde
```

Isso já é uma API funcionando, com as tabelas criadas. Deixe rodando e abra outro terminal na mesma pasta:

```bash
./clermont make:model Task -m --api -R
```

O comando cria o model, a migration, o controller e os dois form requests. Agora diga ao Clermont quais colunas você quer.

Você nunca precisa entrar em um contêiner. O `./clermont` sobe um, roda o comando nele e o remove no fim. Os arquivos ficam na sua pasta e são do seu usuário.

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

Crie a tabela. O servidor que está rodando recompila sozinho toda vez que você salva:

```bash
./clermont migrate
```

Depois chame a API:

```bash
curl localhost:8000/api/tasks -H 'Content-Type: application/json' -d '{"name":"Learn Pascal"}'
curl localhost:8000/api/tasks -H 'Content-Type: application/json' -d '{}'          # 422, com o motivo
curl localhost:8000/api/tasks/1 -X PUT -H 'Content-Type: application/json' -d '{"done":true}'
curl localhost:8000/api/tasks
```

### O que vem depois

- **Login por token:** `./clermont install:api`.
- **Testes:** rode `./clermont test`.
- **Produção:** `./clermont build --release`. Leve para o servidor `build/release/app`, o `.env` e as pastas `lang/` e `storage/`. Ele precisa do Ubuntu 24.04 ou de outro Linux da mesma época ou mais novo, com `libssl3`, `zlib1g` e, se você usa SQLite, `libsqlite3-0`.

### SQLite ou MySQL

Um projeto novo usa SQLite. O banco é um arquivo, `database/database.sqlite`, e os testes têm outro. Não há nada para configurar.

O seu código é o mesmo com MySQL. Para começar com ele, crie o projeto assim, e o Docker roda um MySQL só para ele:

```bash
clermont new store --mysql
cd store
docker compose up -d --wait
./clermont migrate
```

Para mudar um projeto que já existe, ou usar um MySQL que você já tem, ponha `DB_CONNECTION=mysql` e preencha as outras linhas `DB_*` no `.env` e no `.env.testing`. O SQLite grava uma coisa por vez, então escolha o MySQL quando muita gente grava ao mesmo tempo ou quando a API roda em mais de um servidor. [O que não há](limits.md) lista as poucas diferenças.

## Autocomplete no VS Code

O projeto já vem configurado. Você só instala a extensão:

1. Abra a pasta do projeto no VS Code, e não a que está acima dela.
2. Aceite a sugestão de instalar a [FreePascal Toolkit](https://marketplace.visualstudio.com/items?itemName=coolchyni.fpctoolkit). No Windows com WSL, instale no WSL.
3. Rode **Developer: Reload Window**.

Você ganha sugestões, descrições e ir para a definição (F12). Os arquivos que o editor lê ficam em `~/.clermont` (uns 60 MB).

Se você clonou um projeto feito em outra máquina, rode `./clermont vscode` uma vez.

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

Todo arquivo é uma **unit**, e toda unit tem as mesmas duas metades:

```pascal
unit Greeting;                         // o mesmo nome do arquivo, Greeting.pas

{$mode delphi}{$H+}

interface                              // o que os outros arquivos enxergam

function Greet(const Name: string): string;

implementation                         // como funciona

uses
  Clermont.Support;                    // as importações

function Greet(const Name: string): string;
var
  Clean: string;                       // variáveis são declaradas antes do begin
begin
  Clean := Str.Trim(Name);             // := guarda um valor
  if Clean = '' then                   // = compara
    Result := 'Hello!'                 // Result é o que a função devolve
  else
    Result := 'Hello, ' + Clean + '!';
end;

end.                                   // o arquivo termina com ponto
```

`begin` e `end` fazem o papel das chaves. Um método é declarado na classe, na `interface`, e escrito de novo com o corpo na `implementation`.

Alguns hábitos economizam tempo na primeira semana.

- **Ninguém chama `Free` no app.** Models, coleções, `TJson`, jobs e requests somem no fim da requisição, do job ou do comando. Para uma classe de terceiros, chame `Scope.Own(MyObject)`.
- **Use `//` em comentário que tem chaves dentro.** `{ {"id": 1} }` termina na primeira `}` e o resto vira erro de sintaxe.
- **Atribuição é `:=` e comparação é `=`.** Texto vai entre aspas simples. Para escrever uma aspa dentro dele, dobre: `'it''s'`.
- **Maiúsculas não importam.** `Order` e `order` são o mesmo nome. Um parâmetro chamado `Paid` esconde o valor `paid` de um enumerado.
- **Dois models que se citam** não podem fazer isso os dois na `interface`. [Primeiro CRUD](first-crud.md) mostra a saída.
- **Evite a instrução `with` do Pascal.** Ela esconde de onde vem cada nome. Crie uma variável.
- **Para um `array of string` em um `for`**, declare a lista como constante. `for Word in ['a', 'bcd']` corta os textos.

## Erros do primeiro dia

O compilador para na primeira linha que não entende. A mensagem mostra o arquivo, a linha e a coluna, e muitas vezes o erro está no fim da linha **anterior**.

| Mensagem | O que aconteceu |
|---|---|
| `Syntax error, ";" expected but "identifier ..." found` | falta um `;` no fim da linha anterior |
| `Syntax error, ";" expected but "." found`, na última linha | um `begin` ficou sem `end` |
| `Syntax error, ";" expected but "ELSE" found` | há um `;` logo antes do `else`. Tire |
| `illegal character "'"'"` | texto vai entre aspas simples: `'assim'` |
| `Illegal expression` | muitas vezes é um `=` onde você queria guardar um valor. Use `:=` |
| `Identifier not found "TTask"` | falta a unit no `uses`. Quando a classe é sua, a linha seguinte diz qual incluir |
| `Identifier not found "Total"` | a variável não foi declarada em `var`, antes do `begin` |
| `Incompatible types: got "ShortInt" expected "TObject"` | o valor é de outro tipo. No controller, devolva um model, um resource ou `Obj([...])` |
| `Forward declaration not solved "..."` | o método está na classe, mas falta o corpo dele na `implementation` |
| `Two units are named X` | o nome da unit é único no projeto, mesmo em pastas diferentes. Renomeie uma |
| Uma coluna nova não aparece no JSON | o model precisa de uma propriedade `published` para ela |
| Um campo não é gravado | inclua no `Fillable`, no model, e nas regras do request |

Se o seu código não compilar enquanto o `serve --watch` roda, a versão anterior continua no ar. Corrija, salve, e ele segue.

## Instale sem Docker

O framework também roda com tudo instalado na máquina. O Clermont é testado no Ubuntu 24.04 (x86-64), com Free Pascal 3.2.2 e MySQL 8.0. Outros sistemas não foram testados.

### Compilador, bibliotecas e banco

```bash
sudo apt install fpc zlib1g-dev libssl3 libsqlite3-0 tzdata git
sudo apt install mysql-server      # só se você quiser o MySQL
fpc -iV        # precisa mostrar 3.2.2
```

### mORMot 2

O mORMot 2 cuida da rede, do TLS e da criptografia por baixo do framework. Baixe o Clermont e rode na pasta dele:

```bash
git clone https://github.com/rh-albergoni/clermont
cd clermont
bin/install-mormot            # baixa em ~/mormot2 e mostra duas linhas de export
```

Ponha as duas linhas no fim do `~/.profile` e abra outro terminal.

O comando baixa a versão do mORMot com que o framework foi testado e a prepara para compilar **sem** as bibliotecas estáticas do mORMot. Isso tem dois efeitos:

- Ele usa a zlib do sistema. É por isso que você instalou o `zlib1g-dev`. O servidor de produção precisa da `libz.so.1`.
- CRC32C e SHA-512 usam o código do próprio mORMot, que pode ser mais lento.

> **Com as bibliotecas estáticas**, o caminho que o mORMot recomenda, clone o repositório dele, baixe o `mormot2static.7z` (o link está em `static/README.md`), extraia em `static/` e defina só `MORMOT`. **Isso não foi testado com o framework.**

### Com MySQL: um banco para o app, outro para os testes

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
./clermont migrate
./clermont serve --watch
```

O projeto acha o framework pelo atalho `vendor/clermont`, e então usa o Free Pascal da máquina em vez do Docker. Ele começa com SQLite. Para usar MySQL, ponha `DB_CONNECTION=mysql` e preencha as outras linhas `DB_*` no `.env` e no `.env.testing`.

## Problemas comuns

Procure na primeira coluna a mensagem que apareceu.

| Mensagem | O que fazer |
|---|---|
| `clermont: command not found` | abra outro terminal. Se continuar, ponha `export PATH="$HOME/.local/bin:$PATH"` no fim do `~/.bashrc` ou do `~/.zshrc` |
| `Docker is not answering` | ligue com `sudo systemctl start docker`. Se o Docker disser `permission denied`, rode `sudo usermod -aG docker $USER`, saia da sessão e entre de novo |
| `Could not open 127.0.0.1:8000` | outro programa usa a porta. Ponha `SERVER_PORT=8001` no `.env` |
| `port is already allocated`, com `--mysql` | outro projeto usa a mesma porta do MySQL. Mude `DB_PORT` no `.env` e no `.env.testing` |
| Falta a `APP_KEY` depois de clonar um projeto | `cp .env.example .env` e depois `./clermont key:generate` |
| `Unsupported MySQL login method: sha256_password` | quase sempre é um usuário que não existe. Confira `DB_USERNAME` |
| `database is locked`, `EDbDeadlock` com SQLite | algo está gravando há mais de 5 segundos. Encurte a transação ou use o MySQL |
| Sem Docker: `Object ../../static/x86_64-linux/... not found`, `Error while linking` | faltam as bibliotecas estáticas do mORMot. Volte ao passo do mORMot 2 |
| Sem Docker: `cannot find -lz` | instale o `zlib1g-dev` |
| Sem Docker: `mORMot 2 not found` | defina `MORMOT` ou crie o atalho `vendor/mormot2` |
