unit Auth;

{$mode delphi}{$H+}

interface

implementation

uses
  Clermont.Config, Clermont.Auth, User;

procedure Load;
begin
  { guard used by "auth" with no argument and by Auth.User }
  Config.Put('auth.defaults.guard', 'tokens');
  Config.Put('auth.guards.tokens.driver', 'tokens');
  Config.Put('auth.guards.tokens.provider', 'users');
  AuthModel('users', TUser);
end;

initialization
  ConfigFile('auth', Load);

end.
