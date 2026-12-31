# API tokens

A token keeps a client logged in between requests. Each one can have its own abilities and expiry, and you can revoke it whenever you want.

Tokens look like `id|secret` (sha256, crc32b) and live in the `personal_access_tokens` table.

## Creating and revoking

| To | Use |
| --- | --- |
| Create a token | `User.CreateToken('mobile', ['orders:read']).PlainTextToken` |
| Set an expiry | `User.CreateToken(Name, Abilities, AppNow() + 7)` |
| Revoke tokens | `User.Tokens.Delete`, `User.Tokens.Where('id', Id).Delete` |
| Revoke the current token | `Request.User.CurrentAccessToken.Delete` |
| Check an ability | `User.TokenCan('x')`, `User.TokenCant('x')` |
| Protect routes with middleware | `auth:tokens`, `abilities:a,b` (all of them), `ability:a,b` (any one) |
| Log in during tests | `ApiTokens.ActingAs(User, ['*'])` |
| Add your own rules, at boot | `ApiTokens.AuthenticateAccessTokensUsing`, `ApiTokens.GetAccessTokenFromRequestUsing` |
| Delete the expired ones | `tokens:prune-expired --hours=24` |

Here is a route that requires an ability, and a logout that revokes the token:

```pascal
Route.Get('/reading', Account.Me).Middleware(['auth:tokens', 'abilities:orders:read']);

function TAccountController.Logout(Request: TRequest): TObject;
begin
  Request.User.CurrentAccessToken.Delete;
  Result := nil;
end;
```

## Configuration

These options are in `config/tokens.pas`:

| Option | What it does |
| --- | --- |
| `expiration` | minutes until any token expires |
| `token_prefix` | text placed before the secret |
| `track_last_used_at` | whether to save the date of last use |
| `last_used_at_interval` | seconds between one save of that date and the next |

## Good to know

- **`last_used_at` is saved at most once every 60 seconds per token**, not on every request. The date can be up to 1 minute behind. Set `last_used_at_interval = 0` to save it every time.
- **Tokens aren't cached.** Each request does two primary key lookups, about 60 µs in total on the test machine. A cache would save one of them, but a token deleted directly in the database would keep working for a while.
- **`auth.guards.tokens.provider` is already set to `users`**, so tokens from another model are rejected. Remove the line if several models share the guard. In that case check the class, because customer 5 is not user 5.
- **To read tokens another app created in the same database**, map the type stored in `tokenable_type` to your model: `MorphMap('user', TUser)`.
- **There is no cookie authentication for SPAs**, because there are no sessions.
