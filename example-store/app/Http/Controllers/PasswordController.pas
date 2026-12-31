unit PasswordController;

{$mode delphi}{$H+}

interface

uses
  Clermont.Http, Clermont.Json, Clermont.Routing, Clermont.Auth;

type
  TPasswordController = class(TController)
  public
    { sends the link; the response is the same whether or not the account exists }
    function Forgot(Request: TRequest): TObject;
    function Reset(Request: TRequest): TObject;
  end;

implementation

uses
  Clermont.Mail, Clermont.Exceptions, Clermont.Lang, Clermont.Passwords, User;

function TPasswordController.Forgot(Request: TRequest): TObject;
begin
  Request.Validate(['email', 'required|string|email']);
  try
    Password.SendResetLink(['email', Request.Input('email')]);
  except
    on E: EMail do Report(E);
  end;
  Result := Obj(['message', Trans('passwords.sent')]);
end;

procedure SavePassword(Account: TAuthenticatable; const NewPassword: string);
var
  User: TUser;
begin
  User := Account as TUser;
  User.Password := NewPassword;
  User.Save;
  { anyone holding a stolen token is logged out too }
  User.Tokens.Delete;
end;

function TPasswordController.Reset(Request: TRequest): TObject;
begin
  Request.Validate([
    'email', 'required|string|email',
    'token', 'required|string',
    'password', 'required|string|confirmed|min:8|max:72'
  ]);
  if Password.Reset(['email', Request.Input('email'), 'token', Request.Input('token'),
    'password', Request.Input('password')], SavePassword) <> psPasswordReset then
    raise EValidation.WithMessages(['email', Trans('passwords.token')]);
  Result := Obj(['message', Trans('passwords.reset')]);
end;

end.
