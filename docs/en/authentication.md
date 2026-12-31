# Authentication

One command gives you sign-up, login, password reset and email verification, all with API tokens.

## Installing

```bash
./clermont install:api
./clermont migrate
```

`install:api` creates `config/auth.pas`, `config/tokens.pas`, the controllers, the routes (`routes/AuthRoutes.pas`) and any missing migrations. Add `--jwt` to include the `jwt` guard too.

| Route | What it does |
| --- | --- |
| `POST /api/register`, `POST /api/login` | create an account / log in. Both return `user` and `token` |
| `GET /api/user`, `POST /api/logout` | show who you are / delete the token you used |
| `POST /api/forgot-password`, `POST /api/reset-password` | reset the password |
| `GET /api/email/verify/{id}/{hash}`, `POST /api/email/verification-notification` | verify the email |

## Working with the user

Add `Clermont.Auth` to your `uses`.

| To | Use |
| --- | --- |
| Get the current user | `Auth.User<TUser>`, `Request.User<TUser>` (untyped: `Auth.User`) |
| Get the user id | `Auth.Id` (an integer, 0 = guest) or `Auth.Key` (text, for a UUID) |
| Know if someone is logged in | `Auth.Check`, `Auth.Guest` |
| Log in with email and password | `Auth.Attempt(['email', Email, 'password', PlainPassword, 'active', True])` |
| Validate, log in and log out | `Auth.Validate`, `Once`, `Login`, `LoginUsingId`, `OnceUsingId`, `Logout` |
| Choose the guard | `Auth.Guard('api')` |
| Build a guard from a function | `Auth.ViaRequest('key', ByKey)` |
| Use your own guard and provider | `Auth.Extend('x', TMyGuard)`, `Auth.ExtendProvider('x', TMyProvider)` |
| Set the user model | `AuthModel('users', TUser)` in `config/auth.pas` |
| Protect routes with middleware | `auth`, `auth:api,jwt`, `guest`, `auth.basic`, `password.confirm` |

There are no sessions. `Login`, `Attempt` and `Logout` last until the end of the request. To stay logged in, the client sends a [token](tokens.md). The `guest` middleware answers 403 instead of redirecting.

## Login with an attempt limit

`TLoginRequest` checks the password and limits the attempts for you:

```pascal
function TAccountController.Login(Request: TLoginRequest): TObject;
var
  User: TUser;
begin
  Request.Authenticate;   { 422 on "email" if it does not match, or after 5 attempts per minute }
  User := Auth.User<TUser>;
  Result := Obj(['token', User.CreateToken('mobile', ['orders:read']).PlainTextToken]);
end;

Route.Post<TLoginRequest>('/login', Account.Login).Middleware('throttle:30,1,login');
Route.Get('/me', Account.Me).Middleware('auth:tokens');
```

- The limit is per account and IP. `JOSE@x.com` and `josé@x.com` find the same account in MySQL, so they count together.
- Other variations that only the database treats as equal, such as full-width letters and invisible characters, are rejected.
- Behind a proxy, set `TRUSTED_PROXIES`. Without it, every client appears to have the proxy's IP.
- To change `Username`, `MaxAttempts`, `DecaySeconds` or `GuardName`, inherit from `TLoginRequest`.

## What is already taken care of

- An account that doesn't exist costs the same bcrypt time as one that does.
- If `BCRYPT_ROUNDS` changed, the hash is redone at login (`hashing.rehash_on_login`).
- The user is only looked up when someone asks, once per request. A route without `auth` also recognizes the token if you call `Auth.User`.
- `auth` runs before the models in the URL are loaded, so a guest can't find out which ids exist.
- `Auth.ConfirmPassword(Password)` works with the `password.confirm` middleware, which answers 423. The confirmation belongs to the token used and lasts for `auth.password_timeout`.

## Your own guard and provider

This guard recognizes the user by an API key. `api_token` is a column you add. It holds the sha256 of a random value, such as `Str.Random(40)`. `Sha256Hex` comes from `Clermont.Encryption`.

```pascal
function ByKey(Request: TRequest): TAuthenticatable;
begin
  Result := nil;
  if Request.HasHeader('X-Api-Key') then Result := TUser.Where('api_token', Sha256Hex(Request.Header('X-Api-Key'))).First;
end;

Auth.ViaRequest('key', ByKey);                       { in the Boot of a provider }
Config.Put('auth.guards.key.driver', 'key');         { config/auth.pas. On the route: auth:key }
```

A provider says where the users come from. Inherit from `TUserProvider` and implement `RetrieveById`, `RetrieveByCredentials`, `GetAuthIdentifier`, `GetAuthPassword` and `Handles`.

If you have no model, use the `database` driver (`auth.providers.x.table`). The user is then a `TGenericUser`, and you read it with `Get('column')`.

## JWT

If you prefer JWT, install the guard and create the key:

```bash
./clermont install:api --jwt
./clermont jwt:secret
```

Choose HS256, RS256 or ES256 in `config/jwt.pas`, and add `Clermont.Jwt` to your `uses`.

```pascal
Token := Jwt.Attempt(['email', Request.Input('email'), 'password', Request.Input('password')]);   { '' = no match }
Result := Jwt.TokenResponse(Token);                              { access_token, token_type, expires_in }
Result := Jwt.TokenResponse(Jwt.Refresh(Request.BearerToken));   { the old one stops working. Each token refreshes only once }
Jwt.Invalidate(Request.BearerToken);                             { logout }
```

- Only the algorithm in the config is accepted. `none`, or RS256 swapped for HS256, is rejected before the signature is even checked.
- Revoked tokens are kept in the cache. The `array` store is lost on restart and isn't shared between servers. In production, use `JWT_BLACKLIST_STORE=redis` (or `database`).
- Clearing the cache makes revoked tokens that haven't expired valid again.
- Changing the password invalidates the tokens already issued (`jwt.lock_password`).

## Events

To react to a login or a failed attempt, add `Clermont.Auth.Events` to the app's `uses` and call `Event.Listen` for the ones you want:

- `TLogin`, `TLogout`, `TFailed`, `TLockout`
- `TRegistered`, `TVerified`
- `TPasswordReset`, `TPasswordResetLinkSent`
