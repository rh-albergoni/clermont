unit Auth;

{$mode delphi}{$H+}

interface

implementation

uses
  Clermont.Config, Clermont.Auth, Clermont.Passwords, User;

procedure Load;
begin
  { guard used by "auth" with no argument and by Auth.User }
  Config.Put('auth.defaults.guard', Env('AUTH_GUARD', 'tokens'));
  Config.Put('auth.defaults.passwords', 'users');

  { auth:tokens. With the provider set, it only accepts tokens of that provider's users. Without this line it accepts
    tokens of any provider, and a customer with id 5 gets mixed up with a user with id 5 }
  Config.Put('auth.guards.tokens.driver', 'tokens');
  Config.Put('auth.guards.tokens.provider', 'users');

  { auth:api. Drivers: tokens, jwt (install:api --jwt), basic, token, or your own (Auth.Extend, Auth.ViaRequest) }
  Config.Put('auth.guards.api.driver', 'tokens');
  Config.Put('auth.guards.api.provider', 'users');

  { orm driver with this model. Without a model: auth.providers.x.driver = 'database' and auth.providers.x.table }
  AuthModel('users', TUser);

  { password reset: expiry in minutes and wait between requests in seconds }
  Config.Put('auth.passwords.users.provider', 'users');
  Config.Put('auth.passwords.users.table', 'password_reset_tokens');
  Config.Put('auth.passwords.users.expire', 60);
  Config.Put('auth.passwords.users.throttle', 60);

  { expiry of the email verification link, in minutes }
  Config.Put('auth.verification.expire', 60);
  { how many seconds a password confirmation lasts (password.confirm middleware) }
  Config.Put('auth.password_timeout', EnvInt('AUTH_PASSWORD_TIMEOUT', 10800));

  { where the password reset screen is: FRONTEND_URL/password-reset/CODE?email=... Empty = app.url }
  if Env('FRONTEND_URL') <> '' then Config.Put('app.frontend_url', Env('FRONTEND_URL'));
end;

initialization
  ConfigFile('auth', Load);

end.
