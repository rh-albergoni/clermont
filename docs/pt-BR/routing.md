# Rotas, controllers e middleware

As rotas ficam em `routes/api.pas`. Cada uma liga uma URL a um método de controller, e os middlewares rodam em volta dele.
Há um exemplo completo, compilado junto com o framework, em `docs/examples/http.pas`.

## Definindo rotas

`Route.Controller<T>` devolve um objeto que serve para apontar os métodos. Com ele em mãos, registre as rotas:

```pascal
procedure ApiRoutes;
var
  Orders: TOrderController;
begin
  Orders := Route.Controller<TOrderController>;
  Route.ApiResource('customers', TCustomerController).Only(['index', 'store', 'show']);
  Route.Post<TStoreCustomerRequest, TCustomer>('/customers/{customer}/close', Orders.Close).Name('orders.close').Middleware('role:cashier');
  Route.Prefix('admin').Name('admin.').Middleware(['throttle:api']).Group(AdminRoutes);   { AdminRoutes é uma procedure }
end;
```

| Para | Escreva |
|---|---|
| Criar rota para um método | `Orders := Route.Controller<TOrderController>; Route.Get('/orders', Orders.Index)` |
| Usar um controller de uma ação só | `Route.Post('/x', TPayController)` (método `Invoke`) |
| Criar rota sem controller | uma `function(Request: TRequest): TObject` comum: `Route.Get('/x', Ping)` |
| Receber um form request e um model | `Route.Post<TSellRequest, TProduct>('/products/{product}/sell', Sales.Sell)` |
| Restringir um parâmetro | `.Where('id', '[0-9]+')`, `.WhereNumber('id')`, `.WhereIn(...)` |
| Agrupar rotas | `Route.Prefix('a').Name('a.').Middleware([...]).Group(Routes)`, em que `Routes` é uma procedure |
| Registrar um CRUD inteiro | `Route.ApiResource('photos', TX).Only([...])`, ou `.Excluding([...])` para deixar ações de fora |
| Pôr um CRUD dentro de outro | controller `TNestedApiController<TParent, TModel, TStore, TUpdate>`, ou `.Shallow` com `TApiController` |
| Registrar um recurso único | `Route.ApiSingleton('profile', TX)`, controller `TApiSingletonController<TStore, TUpdate>` |
| Ligar parâmetros a models | `Route.Bind`, `Route.Model`, `.Missing`, `.ScopeBindings`, e leia com `Request.Model<TUser>('user')` |
| Gerar e assinar URLs | `Url.Route('x', ['id', 5])`, `Url.SignedRoute`, `Url.TemporarySignedRoute('x', Now + 1/24, [...])` |

## Como as rotas se comportam

Algumas regras explicam a maioria das surpresas:

- `Route.Controller<T>` devolve um protótipo, que só serve para apontar métodos. A cada requisição nasce outro objeto, com as
  propriedades published injetadas.
- No `TApiController`, só os métodos que você sobrescreve viram rota. A ação `destroy` é o método `Delete`, e o nome da rota
  continua `x.destroy`.
- O model é ligado pelo nome (`{customer}` para `TCustomer`). Se os nomes não baterem, vale a ordem, desde que não haja dúvida.
  Se houver, o app não sobe.
- Um trecho fixo ganha de um parâmetro, não importa qual foi registrado primeiro.
- Rota repetida, nome repetido e middleware desconhecido dão erro ao subir, não na requisição.
- O parâmetro ocupa o trecho inteiro entre as barras, então `/{name}.pdf` não é aceito. `.*` só funciona no último parâmetro.

## Middleware

Um middleware roda código antes e depois do controller. Herde de `TMiddleware` e chame `Next`:

```pascal
function TEnsureUserHasRole.Handle(Request: TRequest; Next: TNext): TResponse;
begin
  if Request.Header('X-Role') <> Arg(0) then Abort(403);
  Result := Next(Request).Header('X-Role-Verified', Arg(0));
end;
```

- Os argumentos passados na rota (`role:cashier`) ficam em `Arg(0)`, `Arg(1)` e assim por diante.
- `Terminate(Request, Response)` roda depois que a resposta foi enviada. Em respostas acima de 8 KB, arquivos e streams, roda logo
  antes do envio.
- Se você só age antes do controller, use `TBeforeMiddleware`. É mais barato porque não cria objeto, mas também não recebe
  injeção.
- Um erro num middleware interno chega aos de fora como resposta pronta.

### Registrando middleware

O registro fica em `bootstrap/app.pas`, com `Middleware.Alias`, `Append`, `Prepend`, `Remove`, `Group`, `Api([...])`, `Priority`,
`TrustProxies([...])` e `ThrottleApi`.

Se o app roda atrás de um proxy, preencha `TRUSTED_PROXIES` no `.env`. O valor `*` confia só em quem conectou, então `Request.Ip` é
o último endereço de `X-Forwarded-For`. Com dois proxies em sequência, liste os endereços ou faixas dos dois.

### Middlewares prontos

Estes rodam sempre: proxies confiáveis, CORS, manutenção, tamanho do corpo, TrimStrings e ConvertEmptyStringsToNull.

Estes você adiciona pelo nome:

| Nome | O que faz |
|---|---|
| `throttle` | limita quantas requisições um cliente pode fazer |
| `signed` | recusa URLs que não foram assinadas por `Url.SignedRoute` |
| `cache.headers:public;max_age=60;etag` | define os cabeçalhos de cache |
| `locale` | escolhe o idioma pelo `Accept-Language` |
| `request.id` | reaproveita ou cria o `X-Request-Id` |
| `security.headers` | adiciona os cabeçalhos de segurança |
| `force.json` | trata toda requisição como se pedisse JSON |
| `max.body:1048576` | limita o tamanho do corpo, em bytes |

### Limite de requisições

`throttle` aceita números ou o nome de um limitador:

- `throttle:60,1` permite 60 requisições por minuto.
- `throttle:10|60,1` permite 10 para visitantes e 60 para usuários logados.
- `throttle:api` usa um limitador criado com `RateLimiter.Define('api', ApiLimit)`.

### Modo de manutenção

`clermont down --with-secret` tira o app do ar e gera um segredo. Para entrar mesmo assim, mande o segredo no cabeçalho
`X-Maintenance-Secret`. Ele não vai em cookie.
