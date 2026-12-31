# Cliente HTTP

Use o cliente para chamar outras APIs a partir do seu app. A unit é `Clermont.HttpClient`.

## Envie uma requisição

`Http` cria uma requisição nova a cada uso e precisa de um escopo:

```pascal
Id := Http.WithToken(Token).AcceptJson.Timeout(5).Retry(3, 100, OnlyFive)
  .Post('https://api.example.com/users', ['name', 'Anna']).Throw.Value('user.id');
```

`OnlyFive` é uma função sua que decide se vale tentar de novo.

### Várias ao mesmo tempo

Um pool envia muitas requisições de uma vez. Aqui, no máximo 5 ao mesmo tempo:

```pascal
Pool := Http.Pool;
Pool.Add.Get('https://api.example.com/1');
Pool.Add('two').Get('https://api.example.com/2');
Pool.Send(5);
if Pool[0].Ok and Pool.Named('two').Ok then ...
```

### Métodos da requisição e da resposta

Para montar a requisição:

- **Cabeçalhos e login**: `WithHeaders`, `WithToken`, `WithBasicAuth`, `Accept`, `AcceptJson`
- **Corpo**: `AsForm`, `AsJson`, `Attach`, `WithBody`
- **Tempo e novas tentativas**: `Timeout`, `ConnectTimeout`, `Retry`
- **URL**: `BaseUrl`, `WithQueryParameters`, `WithUrlParameters`
- **Conexão**: `WithoutVerifying`, `WithoutRedirecting`, `WithOptions(['verify', CA, 'proxy', Proxy, 'max_body', Bytes])`

Para ler a resposta:

- **Conteúdo**: `Status`, `Body`, `Json`, `Json('a.0.b')`, `Value('a.b')`, `Header`
- **Resultado**: `Ok`, `Successful`, `Failed`, `ClientError`, `ServerError`
- **Erros**: `Throw`, `ThrowIf`

## Erros e limites

- Um 4xx ou 5xx só gera `EHttpRequest` com `Throw` ou quando as tentativas do `Retry` acabam. Se não houver resposta nenhuma, vem `EHttpConnection`.
- `Timeout` (30 s) vale para a resposta inteira, mesmo que o servidor mande um byte por vez.
- Os cabeçalhos podem ter até 1 MB e a resposta até 64 MB. Mude o segundo limite com `WithOptions(['max_body', Bytes])`. O valor 0 tira o limite.
- As conexões ficam abertas por 20 s para serem usadas de novo.

## Segurança

- O TLS é sempre conferido, tanto o certificado quanto o nome, a não ser que você chame `WithoutVerifying`.
- Ao redirecionar para outro servidor, `Authorization` e `Cookie` não vão junto. O cliente nunca passa de https para http.
- Se a URL vem de um usuário, valide o destino antes. O cliente alcança a sua rede interna.

## Teste sem usar a rede

Crie respostas falsas e depois confira o que foi enviado:

- `Http.Fake('api.x/*', '{"a":1}')` responde às URLs que combinam. `Http.Fake` sozinho responde 200 a tudo.
- `Http.FakeSequence('x/*').Push(...).PushStatus(500)` dá uma resposta diferente a cada vez.
- `Http.PreventStrayRequests` gera erro em qualquer requisição sem resposta falsa.
- `Http.AssertSent(...)`, `AssertNotSent`, `AssertSentCount` e `Http.Recorded(0)` conferem as requisições.
- `Http.StopFaking` volta ao normal.
