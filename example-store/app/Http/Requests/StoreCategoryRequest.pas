unit StoreCategoryRequest;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Clermont.Http;

type
  TStoreCategoryRequest = class(TFormRequest)
  protected
    function Rules: TStringArray; override;
  end;

implementation

uses
  Clermont.Validation;

function TStoreCategoryRequest.Rules: TStringArray;
begin
  Result := [
    'name', 'required|string|max:60|' + Rule.Unique('categories', 'name')];
end;

end.
