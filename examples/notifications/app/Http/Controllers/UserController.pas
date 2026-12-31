unit UserController;

{$mode delphi}{$H+}

interface

uses
  Clermont.Http, Clermont.Json, Clermont.Routing, User, StoreUserRequest;

type
  TUserController = class(TController)
  public
    function Store(Request: TStoreUserRequest): TObject;
    function Unread(User: TUser): TObject;
    function MarkAsRead(User: TUser): TObject;
  end;

implementation

uses
  Clermont.Notifications, Welcome;

function TUserController.Store(Request: TStoreUserRequest): TObject;
var
  User: TUser;
begin
  User := TUser.New(Request.Validated);
  Notify(User, TWelcome.Create);
  Result := Response.Json(User, 201);
end;

function TUserController.Unread(User: TUser): TObject;
begin
  Result := UnreadNotifications(User).Get;
end;

function TUserController.MarkAsRead(User: TUser): TObject;
begin
  Result := Obj(['marked', UnreadNotifications(User).MarkAsRead]);
end;

end.
