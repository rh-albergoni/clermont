unit UpdateCategoryRequest;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Clermont.Http;

type
  TUpdateCategoryRequest = class(TFormRequest)
  protected
    function Rules: TStringArray; override;
  end;

implementation

uses
  Clermont.Validation;

function TUpdateCategoryRequest.Rules: TStringArray;
begin
  Result := [
    'name', 'required|string|max:60|' + Rule.Unique('categories', 'name').Ignore(RouteInt('category'))];
end;

end.
