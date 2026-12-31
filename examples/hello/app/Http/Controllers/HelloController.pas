unit HelloController;

{$mode delphi}{$H+}

interface

uses
  Clermont.Http, Clermont.Json, Clermont.Routing;

type
  THelloController = class(TController)
  public
    function Greet(Request: TRequest): TObject;
  end;

implementation

{ whatever the method returns becomes the response, in JSON }
function THelloController.Greet(Request: TRequest): TObject;
begin
  Result := Obj(['message', 'Hello, ' + Request.Query('name', 'world') + '!']);
end;

end.
