# Autenticação

Um comando entrega cadastro, login, redefinição de senha e verificação de e-mail, tudo com tokens de API.

## Instalação

```bash
./clermont install:api
./clermont migrate
```

`install:api` cria `config/auth.pas`, `config/tokens.pas`, os controllers, as rotas (`routes/AuthRoutes.pas`) e as migrations que faltarem. Use `--jwt` para incluir também o guard `jwt`.

| Rota | O que faz |
| --- | --- |
| `POST /api/register`, `POST /api/login` | cria a conta / entra. As duas devolvem `user` e `token` |
| `GET /api/user`, `POST /api/logout` | mostra quem é você / apaga o token usado |
| `POST /api/forgot-password`, `POST /api/reset-password` | redefinem a senha |
| `GET /api/email/verify/{id}/{hash}`, `POST /api/email/verification-notification` | verificam o e-mail |

## Como trabalhar com o usuário

Inclua `Clermont.Auth` no seu `uses`.

| Para | Use |
| --- | --- |
| Pegar o usuário atual | `Auth.User<TUser>`, `Request.User<TUser>` (sem tipo: `Auth.User`) |
| Pegar o id do usuário | `Auth.Id` (inteiro, 0 = visitante) ou `Auth.Key` (texto, para UUID) |
| Saber se alguém está logado | `Auth.Check`, `Auth.Guest` |
| Entrar com e-mail e senha | `Auth.Attempt(['email', Email, 'password', PlainPassword, 'active', True])` |
| Validar, entrar e sair | `Auth.Validate`, `Once`, `Login`, `LoginUsingId`, `OnceUsingId`, `Logout` |
| Escolher o guard | `Auth.Guard('api')` |
| Fazer um guard com uma função | `Auth.ViaRequest('key', ByKey)` |
| Usar guard e provider próprios | `Auth.Extend('x', TMyGuard)`, `Auth.ExtendProvider('x', TMyProvider)` |
| Definir o model dos usuários | `AuthModel('users', TUser)` em `config/auth.pas` |
| Proteger rotas com middleware | `auth`, `auth:api,jwt`, `guest`, `auth.basic`, `password.confirm` |

Não há sessão. `Login`, `Attempt` e `Logout` valem até o fim da requisição. Para continuar conectado, o cliente envia um [token](tokens.md). O middleware `guest` responde 403 em vez de redirecionar.

## Login com limite de tentativas

`TLoginRequest` confere a senha e limita as tentativas para você:

```pascal
function TAccountController.Login(Request: TLoginRequest): TObject;
var
  User: TUser;
begin
  Request.Authenticate;   { 422 em "email" se não conferir, ou depois de 5 tentativas por minuto }
  User := Auth.User<TUser>;
  Result := Obj(['token', User.CreateToken('mobile', ['orders:read']).PlainTextToken]);
end;

Route.Post<TLoginRequest>('/login', Account.Login).Middleware('throttle:30,1,login');
Route.Get('/me', Account.Me).Middleware('auth:tokens');
```

- O limite é por conta e IP. `JOSE@x.com` e `josé@x.com` acham a mesma conta no MySQL, por isso contam juntas.
- Outras variações que só o banco considera iguais, como letras de largura dupla e caracteres invisíveis, são recusadas.
- Atrás de um proxy, configure `TRUSTED_PROXIES`. Sem isso, todos os clientes aparecem com o IP do proxy.
- Para trocar `Username`, `MaxAttempts`, `DecaySeconds` ou `GuardName`, herde de `TLoginRequest`.

## O que já vem resolvido

- Uma conta que não existe gasta o mesmo tempo de bcrypt que uma existente.
- Se `BCRYPT_ROUNDS` mudou, o hash é refeito no login (`hashing.rehash_on_login`).
- O usuário só é procurado quando alguém pergunta, uma vez por requisição. Uma rota sem `auth` também reconhece o token se você chamar `Auth.User`.
- `auth` roda antes de buscar os models da URL, então um visitante não descobre quais ids existem.
- `Auth.ConfirmPassword(Password)` funciona junto com o middleware `password.confirm`, que responde 423. A confirmação vale para o token usado e dura `auth.password_timeout`.

## Guard e provider próprios

Este guard reconhece o usuário por uma chave de API. `api_token` é uma coluna que você cria. Ela guarda o sha256 de um valor sorteado, como `Str.Random(40)`. `Sha256Hex` vem de `Clermont.Encryption`.

```pascal
function ByKey(Request: TRequest): TAuthenticatable;
begin
  Result := nil;
  if Request.HasHeader('X-Api-Key') then Result := TUser.Where('api_token', Sha256Hex(Request.Header('X-Api-Key'))).First;
end;

Auth.ViaRequest('key', ByKey);                       { no Boot de um provider }
Config.Put('auth.guards.key.driver', 'key');         { config/auth.pas. Na rota: auth:key }
```

O provider diz de onde vêm os usuários. Herde de `TUserProvider` e implemente `RetrieveById`, `RetrieveByCredentials`, `GetAuthIdentifier`, `GetAuthPassword` e `Handles`.

Se você não tem um model, use o driver `database` (`auth.providers.x.table`). Nesse caso o usuário é um `TGenericUser`, e você lê os dados com `Get('column')`.

## JWT

Se preferir JWT, instale o guard e crie a chave:

```bash
./clermont install:api --jwt
./clermont jwt:secret
```

Escolha HS256, RS256 ou ES256 em `config/jwt.pas` e inclua `Clermont.Jwt` no seu `uses`.

```pascal
Token := Jwt.Attempt(['email', Request.Input('email'), 'password', Request.Input('password')]);   { '' = não conferiu }
Result := Jwt.TokenResponse(Token);                              { access_token, token_type, expires_in }
Result := Jwt.TokenResponse(Jwt.Refresh(Request.BearerToken));   { o antigo deixa de valer. Cada token renova uma vez só }
Jwt.Invalidate(Request.BearerToken);                             { logout }
```

- Só vale o algoritmo da config. `none`, ou RS256 trocado por HS256, é recusado antes mesmo de conferir a assinatura.
- Os tokens revogados ficam no cache. O store `array` se perde ao reiniciar e não vale entre servidores. Em produção, use `JWT_BLACKLIST_STORE=redis` (ou `database`).
- Limpar o cache faz valer de novo os tokens revogados que ainda não venceram.
- Trocar a senha derruba os tokens já emitidos (`jwt.lock_password`).

## Eventos

Para reagir a um login ou a uma tentativa que falhou, inclua `Clermont.Auth.Events` no `uses` do app e chame `Event.Listen` para os eventos que quiser:

- `TLogin`, `TLogout`, `TFailed`, `TLockout`
- `TRegistered`, `TVerified`
- `TPasswordReset`, `TPasswordResetLinkSent`
