unit LoginController;

{$mode delphi}{$H+}

interface

uses
  Clermont.Http, Clermont.Json, Clermont.Routing, Clermont.Auth;

type
  TLoginController = class(TController)
  public
    function Login(Request: TLoginRequest): TObject;
  end;

implementation

uses
  User;

{ just enough to get a token. The auth example has sign-up and logout }
function TLoginController.Login(Request: TLoginRequest): TObject;
begin
  Request.Authenticate;
  Result := Obj(['token', Auth.User<TUser>.CreateToken('api').PlainTextToken]);
end;

end.
