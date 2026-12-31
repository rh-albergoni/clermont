# Tokens de API

O token mantém o cliente conectado entre uma requisição e outra. Cada um pode ter suas permissões e sua validade, e você revoga quando quiser.

Os tokens têm o formato `id|secret` (sha256, crc32b) e ficam na tabela `personal_access_tokens`.

## Como criar e revogar

| Para | Use |
| --- | --- |
| Criar um token | `User.CreateToken('mobile', ['orders:read']).PlainTextToken` |
| Definir a validade | `User.CreateToken(Name, Abilities, AppNow() + 7)` |
| Revogar tokens | `User.Tokens.Delete`, `User.Tokens.Where('id', Id).Delete` |
| Revogar o token atual | `Request.User.CurrentAccessToken.Delete` |
| Conferir uma permissão | `User.TokenCan('x')`, `User.TokenCant('x')` |
| Proteger rotas com middleware | `auth:tokens`, `abilities:a,b` (todas), `ability:a,b` (qualquer uma) |
| Entrar nos testes | `ApiTokens.ActingAs(User, ['*'])` |
| Criar regras próprias, no boot | `ApiTokens.AuthenticateAccessTokensUsing`, `ApiTokens.GetAccessTokenFromRequestUsing` |
| Apagar os vencidos | `tokens:prune-expired --hours=24` |

Veja uma rota que exige uma permissão e um logout que revoga o token:

```pascal
Route.Get('/reading', Account.Me).Middleware(['auth:tokens', 'abilities:orders:read']);

function TAccountController.Logout(Request: TRequest): TObject;
begin
  Request.User.CurrentAccessToken.Delete;
  Result := nil;
end;
```

## Configuração

Estas opções ficam em `config/tokens.pas`:

| Opção | O que faz |
| --- | --- |
| `expiration` | minutos até qualquer token vencer |
| `token_prefix` | texto colocado antes do segredo |
| `track_last_used_at` | se a data do último uso deve ser gravada |
| `last_used_at_interval` | segundos entre uma gravação dessa data e a próxima |

## Bom saber

- **`last_used_at` é gravado no máximo uma vez a cada 60 segundos por token**, e não em toda requisição. A data pode estar até 1 minuto atrasada. Use `last_used_at_interval = 0` para gravar sempre.
- **Os tokens não ficam em cache.** Cada requisição faz duas buscas por chave primária, cerca de 60 µs somados na máquina de teste. Um cache pouparia uma delas, mas um token apagado direto no banco continuaria valendo por um tempo.
- **`auth.guards.tokens.provider` já vem como `users`**, então tokens de outro model são recusados. Tire a linha se vários models usam o mesmo guard. Nesse caso confira a classe, porque o cliente 5 não é o usuário 5.
- **Para ler tokens criados por outro app no mesmo banco**, ligue o tipo gravado em `tokenable_type` ao seu model: `MorphMap('user', TUser)`.
- **Não existe autenticação de SPA por cookie**, porque não há sessão.
