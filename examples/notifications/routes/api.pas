{ API routes. They all get the /api prefix. }
unit Api;

{$mode delphi}{$H+}

interface

procedure ApiRoutes;

implementation

uses
  Clermont.Routing, UserController, StoreUserRequest, User;

procedure ApiRoutes;
var
  Users: TUserController;
begin
  Users := Route.Controller<TUserController>;
  Route.Post<TStoreUserRequest>('/users', Users.Store).Name('users.store');

  { a real app would take the user from the token, as the auth example does }
  Route.Get<TUser>('/users/{user}/notifications', Users.Unread).Name('notifications.index');
  Route.Post<TUser>('/users/{user}/notifications/read', Users.MarkAsRead).Name('notifications.read');
end;

end.
