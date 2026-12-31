{ API routes. They all get the /api prefix. }
unit Api;

{$mode delphi}{$H+}

interface

procedure ApiRoutes;

implementation

uses
  Clermont.Routing, Clermont.Auth, AuthController, RegisterRequest;

procedure ApiRoutes;
var
  Account: TAuthController;
begin
  Account := Route.Controller<TAuthController>;

  { at most 6 sign-ups and 30 logins per minute from each address }
  Route.Post<TRegisterRequest>('/register', Account.Register).Middleware('throttle:6,1,register').Name('register');
  Route.Post<TLoginRequest>('/login', Account.Login).Middleware('throttle:30,1,login').Name('login');

  { these need a token }
  Route.Get('/user', Account.Me).Middleware('auth:tokens').Name('user');
  Route.Post('/logout', Account.Logout).Middleware('auth:tokens').Name('logout');
end;

end.
