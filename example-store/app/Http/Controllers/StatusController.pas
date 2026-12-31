unit StatusController;

{$mode delphi}{$H+}

interface

uses
  Fw.Http, Fw.Json, Fw.Routing;

type
  TStatusController = class(TController)
  published { published: route:list shows the action name }
    function Index(Request: TRequest): TObject;
  end;

implementation

uses
  Fw.Config, Fw.Support;

function TStatusController.Index(Request: TRequest): TObject;
begin
  Result := Obj(['name', Config('app.name'), 'time', Carbon.Now]);
end;

end.
