{ Authentication routes, called by routes/api.pas }
unit AuthRoutes;

{$mode delphi}{$H+}

interface

procedure RegisterAuthRoutes;

implementation

uses
  Clermont.Routing, Clermont.Auth, AuthController, RegisterRequest, PasswordController, EmailVerificationController;

procedure RegisterAuthRoutes;
var
  Account: TAuthController;
  Passwords: TPasswordController;
  Emails: TEmailVerificationController;
begin
  { the third argument keeps the counters apart: without it, all routes use up the same limit }
  Account := Route.Controller<TAuthController>;
  Passwords := Route.Controller<TPasswordController>;
  Emails := Route.Controller<TEmailVerificationController>;

  Route.Post<TRegisterRequest>('/register', Account.Register).Middleware('throttle:6,1,register').Name('register');
  Route.Post<TLoginRequest>('/login', Account.Login).Middleware('throttle:30,1,login').Name('login');
  Route.Post('/forgot-password', Passwords.Forgot).Middleware('throttle:6,1,forgot').Name('password.email');
  Route.Post('/reset-password', Passwords.Reset).Middleware('throttle:6,1,reset').Name('password.store');
  Route.Get('/email/verify/{id}/{hash}', Emails.Verify).Middleware(['signed', 'throttle:6,1,verify']).Name('verification.verify');

  Route.Get('/user', Account.Me).Middleware('auth:tokens').Name('user');
  Route.Post('/logout', Account.Logout).Middleware('auth:tokens').Name('logout');
  Route.Post('/email/verification-notification', Emails.Send).Middleware(['auth:tokens', 'throttle:6,1,send']).Name('verification.send');
end;

end.
