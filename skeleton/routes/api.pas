{ API routes. They all get the /api prefix and the "api" middleware group. }
unit Api;

{$mode delphi}{$H+}

interface

procedure ApiRoutes;

implementation

uses
  Clermont.Routing, StatusController;

procedure ApiRoutes;
var
  Status: TStatusController;
begin
  Status := Route.Controller<TStatusController>;
  Route.Get('/status', Status.Index).Name('status');
end;

end.
