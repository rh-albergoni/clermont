unit TagResource;

{$mode delphi}{$H+}

interface

uses
  Clermont.Json, Clermont.Resources, Tag;

type
  TTagResource = class(TResource<TTag>)
  protected
    function ToArray: TJson; override;
  end;

implementation

function TTagResource.ToArray: TJson;
begin
  Result := Obj(['id', Model.Id, 'name', Model.Name]);
end;

end.
