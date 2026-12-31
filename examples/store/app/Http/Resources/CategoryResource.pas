unit CategoryResource;

{$mode delphi}{$H+}

interface

uses
  Clermont.Json, Clermont.Resources, Category;

type
  TCategoryResource = class(TResource<TCategory>)
  protected
    function ToArray: TJson; override;
  end;

implementation

function TCategoryResource.ToArray: TJson;
begin
  Result := Obj([
    'id', Model.Id,
    'name', Model.Name,
    'slug', Model.Slug]);
end;

end.
