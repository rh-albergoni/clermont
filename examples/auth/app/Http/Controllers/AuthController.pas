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
    function Me(Request: TRequest): TObject;
    function Logout(Request: TRequest): TObject;
  end;

implementation

uses
  User;

{ the plain token is only shown here: the database keeps just its hash }
function TAuthController.Register(Request: TRegisterRequest): TObject;
var
  User: TUser;
begin
  User := TUser.New(Request.Validated);
  Result := Response.Json(['user', User, 'token', User.CreateToken('api').PlainTextToken], 201);
end;

{ 422 with the message under "email" if the password is wrong or after 5 attempts per minute }
function TAuthController.Login(Request: TLoginRequest): TObject;
var
  User: TUser;
begin
  Request.Authenticate;
  User := Auth.User<TUser>;
  Result := Obj(['user', User, 'token', User.CreateToken('api').PlainTextToken]);
end;

function TAuthController.Me(Request: TRequest): TObject;
begin
  Result := Request.User;
end;

{ deletes only the token of this request; nil answers 204 }
function TAuthController.Logout(Request: TRequest): TObject;
begin
  Request.User.CurrentAccessToken.Delete;
  Result := nil;
end;

end.
