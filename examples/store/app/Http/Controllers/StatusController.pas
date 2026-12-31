unit StatusController;

{$mode delphi}{$H+}

interface

uses
  Clermont.Http, Clermont.Json, Clermont.Routing;

type
  TStatusController = class(TController)
  published { published: route:list shows the action name }
    function Index(Request: TRequest): TObject;
  end;

implementation

uses
  Clermont.Config, Clermont.Support;

function TStatusController.Index(Request: TRequest): TObject;
begin
  Result := Obj(['name', Config('app.name'), 'time', Carbon.Now]);
end;

end.
