# Requisições, respostas e erros

Todo método de controller recebe uma requisição e devolve um objeto. O framework transforma esse objeto na resposta.
Para ver tudo funcionando junto, do projeto vazio à API, leia [Seu primeiro CRUD](first-crud.md).

## Requisições

`Request` dá acesso ao corpo, à query string, à rota, aos cabeçalhos e aos arquivos:

| Para | Escreva |
|---|---|
| Ler um campo | `Request.Input('items.0.name', 'x')` |
| Ler já com o tipo | `Str Integer Float Money Boolean Date Collect` |
| Filtrar e testar campos | `Only Excluding Has Filled Merge(['a', 1])` |
| Ler query string, rota e cabeçalhos | `Query Route Header BearerToken Ip` |
| Ler um arquivo enviado | `GetFile('photo')`, `HasFile` |
| Pegar o usuário logado | `Request.User` |
| Validar | `Request.Validate(['name', 'required'])` devolve os dados validados |
| Preencher um objeto | `Data := Request.Bind<TData>` preenche as propriedades published |

## Respostas

Devolva o que você tiver. O tipo decide a resposta:

| Você devolve | O cliente recebe |
|---|---|
| um `TResponse` | essa resposta, sem mudanças |
| `nil` | 204 |
| um model | JSON, com status 201 se acabou de ser criado |
| um `TResponsable` | o resultado de `ToResponse` |
| qualquer outra coisa | JSON com status 200 |

Quando precisar de mais controle, monte a resposta você mesmo:

| Para | Escreva |
|---|---|
| Enviar JSON | `Response.Json(['a', 1], 201)` |
| Enviar outra coisa | `NoContent Header Cookie Download Inline Redirect` |
| Interromper com erro | `Abort AbortIf AbortUnless` |

`Obj(['a', 1])` e `ListOf([1, 2])` montam JSON. Nas datas use `Carbon.Now`, que segue o fuso do app, e não `Now`.

`Response.Stream(Content, ContentType)` é um caso à parte: o servidor lê e libera o stream em outra thread. Nunca passe algo que dependa da
requisição.

## Lendo um TJson

`Request.Validated`, `All`, `Only`, `Db.Table(...).Get` e as respostas do cliente HTTP são todos `TJson`:

```pascal
for Item in Request.Validated.Get('items') do      { lista ou objeto, nada se a chave não veio }
  Total := Total + Item.Get('quantity').AsInt;
Name := Data.Get('customer.name').AsString;        { Get devolve nil se não existir. Item.Key é o nome do campo }
```

Também há `AsBool`, `TryFloat`, `Count` e `Data[0]`. Para dinheiro vindo da requisição, use `Request.Money('price')`.

## Form requests

Um form request tira a validação de dentro do controller. Crie um com `clermont make:request StoreCustomerRequest`.
Ele herda de `TFormRequest`, então tudo de `Request` vale lá dentro:

| Para | Escreva |
|---|---|
| Definir permissão, regras e textos | `Authorize`, `Rules`, `Messages`, `Attributes` |
| Agir antes e depois de validar | `PrepareForValidation`, `PassedValidation`, `After(Validator)` |
| Ler os dados validados | `Request.Validated` (um `TJson` que serve direto em `TCustomer.New`), `Request.Safe` |
| Exigir valor único, ignorando o registro atual | `Rule.Unique('customers', 'email').Ignore(RouteInt('customer'))` |

O tipo do request vai na rota (`Route.Post<TSellRequest>(...)`) ou no `TApiController<TModel, TStore, TUpdate>`.

O `Index` de um `TApiController` recebe sempre um `TRequest` comum. Para validar os filtros de uma listagem, dê outro nome ao método e
registre `Route.Get<TFindRequest>('/products', Products.Find)`.

## Regras de entrada que vale saber

- JSON quebrado, UTF-8 inválido ou corpo que não é objeto nem lista devolve 400.
- `Integer('x')` com texto que não é número devolve 422. Um valor `null` usa o padrão que você informou.
- Se uma chave se repete no JSON, vale a última. `Merge` funciona do mesmo jeito.
- Data com fuso é convertida para o fuso do app (`app.timezone`).

## Erros

Os erros saem como `{"message": ...}`, no idioma do app. Os textos são as chaves `http.*` em `lang/`. Rode `clermont lang:publish`
para ter uma cópia que você pode editar.

Com `APP_DEBUG=true` a resposta traz também `exception`, `file`, `line` e `trace`. Arquivo e linha só aparecem nos modos de compilação
dev e debug.

O tratamento dos erros se ajusta em `bootstrap/app.pas`:

| Para | Escreva |
|---|---|
| Montar a resposta de uma classe de erro | `Exceptions.Render(EMyError, Func)` |
| Cuidar do log de uma classe de erro | `Exceptions.Report(EMyError, Func)`, em que devolver False impede o log |
| Nunca registrar algumas classes | `Exceptions.DontReport([...])` |

No meio do seu código, `Report(E)` registra o erro e segue em frente.
