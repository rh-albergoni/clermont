# Primeiro CRUD

Neste tutorial você monta a API de uma pequena livraria, partindo de uma pasta vazia. Ela tem autores e livros, guardados no MySQL.

No caminho você conhece as peças que vai usar todo dia: migrations, models com relação, validação, resources, paginação, middleware e um erro próprio. Cada passo foi compilado e executado como está aqui.

## Antes de começar

Você precisa do Free Pascal, do mORMot 2 e do MySQL. Se faltar algum, passe primeiro pela [Instalação](installation.md) e volte para cá.

Depois crie um banco para o projeto. Este exemplo aproveita o usuário `store` daquele capítulo:

```sql
CREATE DATABASE bookstore;
GRANT ALL ON bookstore.* TO 'store'@'localhost';
```

## Crie o projeto

Rode na pasta que contém `framework`:

```bash
framework/bin/new-project bookstore $MORMOT
cd bookstore
nano .env                       # DB_DATABASE, DB_USERNAME e DB_PASSWORD
```

O segundo argumento é o caminho do mORMot 2. Se a variável `MORMOT` já estiver definida, pode deixar de fora.

Daqui em diante, rode todos os comandos dentro da pasta `bookstore`.

## Gere os arquivos

Quase nunca você começa um arquivo do zero. A ferramenta `clermont` escreve o esqueleto e você completa os detalhes:

```bash
./clermont make:model Author -mR
./clermont make:model Book -mR
./clermont make:resource AuthorResource
./clermont make:resource BookResource
```

`-m` cria também a migration. `-R` cria o controller e os dois requests, um para criar e outro para atualizar.

Isto é o que você tem para os livros. Os autores ganham o mesmo conjunto:

| Arquivo | O que faz |
|---|---|
| `database/migrations/m..._create_books_table.pas` | cria a tabela |
| `app/Models/Book.pas` | lê e grava as linhas |
| `app/Http/Requests/StoreBookRequest.pas` | regras para criar um livro |
| `app/Http/Requests/UpdateBookRequest.pas` | regras para atualizar um livro |
| `app/Http/Controllers/BookController.pas` | responde às requisições |
| `app/Http/Resources/BookResource.pas` | decide o que vai no JSON |

## Adicione as colunas

Uma migration descreve a tabela em código. Abra as duas migrations e adicione as colunas logo depois de `Table.Id;`.

Em `create_authors_table`:

```pascal
  Table.Str('name', 120);
  Table.Str('email').Unique;
```

Em `create_books_table`:

```pascal
  Table.ForeignId('author_id').Constrained.CascadeOnDelete;
  Table.Str('title', 200);
  Table.Decimal('price', 10, 2);
```

`Constrained` descobre a tabela pelo nome da coluna: `author_id` aponta para `authors`. `CascadeOnDelete` apaga os livros quando o autor é apagado.

O nome da tabela segue o plural do inglês, então `Author` vira `authors`. Para usar outro nome, chame `Model.Table('writers')` no `Configure` do model e escreva o mesmo nome na migration.

## Complete os models

Um model é uma classe que representa uma linha da tabela. Cada coluna precisa de uma propriedade `published`, e o compilador confere o nome e o tipo para você.

Comece por `app/Models/Author.pas`:

```pascal
  TAuthor = class(TModel<TAuthor>)
  private
    FId: Int64;
    FName, FEmail: string;
    FBooks: TModelCollection;
    FCreatedAt, FUpdatedAt: TDateTime;
  protected
    class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Email: string read FEmail write FEmail;
    property Books: TModelCollection read FBooks;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
  end;

implementation

uses
  Book;

class procedure TAuthor.Configure(Model: TModelInfo);
begin
  Model.Fillable(['name', 'email']);
  Model.HasMany('Books', TBook);
end;
```

`Fillable` lista os campos que uma requisição pode preencher. `HasMany` diz que um autor tem vários livros.

Agora `app/Models/Book.pas`. Coloque `Author` no `uses` do começo do arquivo. As units que começam com `Clermont.` são do framework e ficam em `framework/src`. As outras, como `Author`, são suas:

```pascal
uses
  Clermont.Orm, Clermont.Serializer, Author;

type
  TBook = class;

  TBook = class(TModel<TBook>)
  private
    FId, FAuthorId: Int64;
    FTitle: string;
    FPrice: Currency;
    FAuthor: TAuthor;
    FCreatedAt, FUpdatedAt: TDateTime;
  protected
    class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property AuthorId: Int64 read FAuthorId write FAuthorId;
    property Title: string read FTitle write FTitle;
    property Price: Currency read FPrice write FPrice;
    property Author: TAuthor read FAuthor;   { pertence a, por author_id }
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
  end;

implementation

class procedure TBook.Configure(Model: TModelInfo);
begin
  Model.Fillable(['author_id', 'title', 'price']);
end;
```

A propriedade `Author` já basta para declarar o outro lado da relação. O framework chega até ela por `author_id`.

**Por que os dois lados são diferentes.** Em Pascal, duas units não podem usar uma à outra na `interface`. Por isso um dos lados, aqui `Author`, declara a lista como `TModelCollection` e só cita `Book` na `implementation`.

Deixe o resto de cada arquivo gerado como está, inclusive a seção `initialization` no fim.

## Defina as regras de validação

Os requests conferem os dados antes de o controller rodar. `Rules` devolve pares: o campo e, em seguida, as regras dele.

`StoreAuthorRequest.pas`:

```pascal
  Result := [
    'name', 'required|string|max:120',
    'email', 'required|email|unique:authors,email'
  ];
```

`StoreBookRequest.pas`:

```pascal
  Result := [
    'author_id', 'required|integer|exists:authors,id',
    'title', 'required|string|max:200',
    'price', 'required|numeric|min:0'
  ];
```

Uma atualização pode mandar só alguns campos. É para isso que serve o `sometimes`: as regras só valem quando o campo vem.

`UpdateBookRequest.pas`:

```pascal
  Result := [
    'author_id', 'sometimes|required|integer|exists:authors,id',
    'title', 'sometimes|required|string|max:200',
    'price', 'sometimes|required|numeric|min:0'
  ];
```

`UpdateAuthorRequest.pas` tem um detalhe a mais. Ao salvar um autor sem trocar o e-mail, a regra `unique` precisa ignorar a linha dele mesmo. Coloque `Clermont.Validation` em um `uses` abaixo de `implementation`:

```pascal
implementation

uses
  Clermont.Validation;
```

Depois escreva as regras:

```pascal
  Result := [
    'name', 'sometimes|required|string|max:120',
    'email', 'sometimes|required|email|' + Rule.Unique('authors', 'email').Ignore(RouteInt('author'))
  ];
```

`RouteInt('author')` lê o id que está na URL, como o `1` em `/api/authors/1`.

## Dê forma ao JSON

O resource decide quais campos o cliente vê. Em `app/Http/Resources/AuthorResource.pas`:

```pascal
function TAuthorResource.ToArray: TJson;
begin
  Result := Obj([
    'id', Model.Id,
    'name', Model.Name,
    'email', Model.Email
  ]);
end;
```

Em `BookResource.pas`, o autor vai dentro do livro:

```pascal
implementation

uses
  AuthorResource;

function TBookResource.ToArray: TJson;
begin
  Result := Obj([
    'id', Model.Id,
    'title', Model.Title,
    'price', Model.Price,
    'author', TAuthorResource.Make(WhenLoaded('author'))
  ]);
end;
```

`WhenLoaded` só inclui o autor se você o carregou. Um resource nunca faz uma consulta escondida.

## Escreva o controller

Os controllers gerados já criam, listam, mostram, atualizam e apagam. Não precisa mexer no `AuthorController`.

Em `BookController.pas`, mude `Index` e `Show` para usar o resource e trazer o autor junto:

```pascal
implementation

uses
  BookResource;

function TBookController.Index(Request: TRequest): TObject;
begin
  Result := TBookResource.Collection(
    TBook.Include('author').OrderBy('title').Paginate(Request.Integer('per_page', 10)));
end;

function TBookController.Show(Book: TBook): TObject;
begin
  Book.Load('author');
  Result := TBookResource.Make(Book);
end;
```

- `Include` carrega de uma vez os autores da página inteira, em vez de uma consulta por livro.
- `Paginate` divide a lista em páginas. O cliente escolhe o tamanho com `per_page`, e aqui o padrão é 10.
- `Show` recebe o livro pronto para usar. O framework busca pelo id da URL e responde 404 se ele não existir.

## Registre as rotas

Em `routes/api.pas`, coloque os dois controllers no `uses`:

```pascal
uses
  Clermont.Routing, StatusController, AuthorController, BookController;
```

Depois adicione estas linhas dentro de `ApiRoutes`, logo após o `begin`:

```pascal
  Route.ApiResource('authors', TAuthorController);
  Route.ApiResource('books', TBookController);
```

Cada `ApiResource` registra cinco rotas: listar, criar, mostrar, atualizar e apagar. Todas ganham o prefixo `/api`.

## Veja funcionando

Crie as tabelas e suba o servidor:

```bash
./clermont migrate
./clermont serve --watch         # recompila e reinicia toda vez que você salva
```

Em outro terminal, crie um autor:

```bash
curl localhost:8000/api/authors -H 'Content-Type: application/json' -d '{"name":"Jane Austen","email":"jane@example.com"}'
```

A resposta é um 201 com a linha nova:

```json
{"id":1,"name":"Jane Austen","email":"jane@example.com","created_at":"2026-12-31T13:47:32.000000Z","updated_at":"2026-12-31T13:47:32.000000Z"}
```

Agora dois livros. O segundo é de graça, e você vai precisar dele mais adiante:

```bash
curl localhost:8000/api/books -H 'Content-Type: application/json' -d '{"author_id":1,"title":"Emma","price":19.90}'
curl localhost:8000/api/books -H 'Content-Type: application/json' -d '{"author_id":1,"title":"Persuasion","price":0}'
```

Leia um livro:

```bash
curl localhost:8000/api/books/1
```

O autor vem junto, no formato que o seu resource definiu:

```json
{"data":{"id":1,"title":"Emma","price":19.9,"author":{"id":1,"name":"Jane Austen","email":"jane@example.com"}}}
```

Mande um livro vazio para ver a validação agir:

```bash
curl localhost:8000/api/books -H 'Content-Type: application/json' -d '{}'
```

As suas regras viram um 422 com uma entrada por campo:

```json
{"message":"author id is required. (and 2 more errors)","errors":{"author_id":["author id is required."],"title":["title is required."],"price":["price is required."]}}
```

Experimente o resto também:

```bash
curl 'localhost:8000/api/books?per_page=1'                 # uma página, com links e totais
curl localhost:8000/api/authors/1 -X PUT -H 'Content-Type: application/json' -d '{"name":"J. Austen"}'
./clermont route:list                                      # todas as rotas da API
```

Esqueceu uma coluna? Corrija a migration e rode `./clermont migrate:fresh`. Ele **apaga todas as tabelas** e cria de novo, então use só durante o desenvolvimento.

## Proteja as rotas com um middleware

Um middleware roda antes do controller e pode barrar a requisição. Este pede um token:

```bash
./clermont make:middleware EnsureTokenIsValid
```

Complete o `Handle` em `app/Http/Middleware/EnsureTokenIsValid.pas`:

```pascal
function TEnsureTokenIsValid.Handle(Request: TRequest; Next: TNext): TResponse;
begin
  if Request.BearerToken <> 'secret' then
    Exit(Response.Json(['message', 'Invalid token'], 401));
  Result := Next(Request).Header('X-Store', 'yes');
end;
```

`Next(Request)` segue para o controller. Na volta você pode mudar a resposta, como faz aqui o cabeçalho `X-Store`.

Dê um apelido ao middleware em `bootstrap/app.pas`. Coloque também `EnsureTokenIsValid` no `uses` de lá:

```pascal
procedure ConfigureMiddleware(Middleware: TMiddlewareConfig);
begin
  Middleware.Alias('token', TEnsureTokenIsValid);
end;
```

Agora use esse apelido em `routes/api.pas`:

```pascal
  Route.Middleware('token').ApiResource('books', TBookController);
```

Sem o token, os livros respondem 401. Com ele, funcionam como antes:

```bash
curl localhost:8000/api/books/1
curl localhost:8000/api/books/1 -H 'Authorization: Bearer secret'
```

Um token fixo serve para aprender. Em uma API de verdade, `./clermont install:api` prepara cadastro, login e tokens por usuário.

## Devolva um erro seu

Digamos que um livro sem preço ainda não está à venda. Crie uma exceção para isso:

```bash
./clermont make:exception BookUnavailable
```

A unit é `BookUnavailable` e a classe é `EBookUnavailable`, porque em Pascal as exceções começam com `E`. Coloque a unit no `uses` de `BookController.pas` e lance a exceção no `Show`:

```pascal
uses
  BookResource, BookUnavailable;

function TBookController.Show(Book: TBook): TObject;
begin
  if Book.Price = 0 then
    raise EBookUnavailable.Create(409, 'Book unavailable');
  Book.Load('author');
  Result := TBookResource.Make(Book);
end;
```

Peça o livro de graça:

```bash
curl localhost:8000/api/books/2 -H 'Authorization: Bearer secret'
```

O cliente recebe um 409 com a sua mensagem:

```json
{"message": "Book unavailable"}
```

Com `APP_DEBUG=true`, a resposta mostra também a exceção, o arquivo, a linha e a pilha de chamadas. Em produção, desligue essa opção e só a mensagem sai.

## Tropeços comuns

- **`Identifier not found "TBook"`.** Uma classe de outro arquivo só aparece depois que você coloca a unit dela no `uses`. A mensagem diz qual está faltando.
- **Nome de unit.** O nome é único no projeto inteiro. Não pode ser palavra reservada (`Type`, `String`) nem unit do Free Pascal (`Process`).
- **Não precisa de `Free`.** Os objetos somem quando a requisição termina. Para uma classe que não é do framework, como `TStringList`, chame `Scope.Own(List)`.

## Próximos passos

- [Rotas](routing.md) mostra grupos, nomes, parâmetros e limites.
- [Loja de exemplo](example-store.md) é uma API completa para ler e copiar, com login, pedidos, filas e testes.
- [O que não há, e por quê](limits.md) evita que você procure algo que não existe.
