unit AuthController;

{$mode delphi}{$H+}

interface

uses
  Clermont.Http, Clermont.Json, Clermont.Routing, Clermont.Auth, RegisterRequest;

type
  TAuthController = class(TController)
  public
    function Register(Request: TRegisterRequest): TObject;
    function Login(Request: TLoginRequest): TObject;
    function Logout(Request: TRequest): TObject;
    function Me(Request: TRequest): TObject;
  end;

implementation

uses
  Clermont.Mail, Clermont.Exceptions, Clermont.Passwords, User;

function TAuthController.Register(Request: TRegisterRequest): TObject;
var
  User: TUser;
begin
  User := TUser.New(Request.Validated);
  try
    EmailVerification.SendNotification(User);
  except
    { the account already exists: the email can be requested again }
    on E: EMail do Report(E);
  end;
  Result := Response.Json(['user', User, 'token', User.CreateToken('api').PlainTextToken], 201);
end;

{ 422 with the message under "email" if the password is wrong or after 5 attempts per minute }
function TAuthController.Login(Request: TLoginRequest): TObject;
var
  User: TUser;
begin
  Request.Authenticate;
  User := Auth.User<TUser>;
  Result := Obj(['user', User, 'token', User.CreateToken(Request.Input('device_name', 'api')).PlainTextToken]);
end;

{ deletes only the token of this request; to log out everywhere: Request.User.Tokens.Delete }
function TAuthController.Logout(Request: TRequest): TObject;
begin
  Request.User.CurrentAccessToken.Delete;
  Result := nil;
end;

function TAuthController.Me(Request: TRequest): TObject;
begin
  Result := Request.User;
end;

end.
