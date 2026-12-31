{ API routes. They all get the /api prefix. }
unit Api;

{$mode delphi}{$H+}

interface

procedure ApiRoutes;

implementation

uses
  Clermont.Routing, HelloController;

procedure ApiRoutes;
var
  Hello: THelloController;
begin
  Hello := Route.Controller<THelloController>;
  Route.Get('/hello', Hello.Greet).Name('hello');
end;

end.
