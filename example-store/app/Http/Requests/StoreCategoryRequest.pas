unit StoreCategoryRequest;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Fw.Http;

type
  TStoreCategoryRequest = class(TFormRequest)
  protected
    function Rules: TStringArray; override;
  end;

implementation

uses
  Fw.Validation;

function TStoreCategoryRequest.Rules: TStringArray;
begin
  Result := [
    'name', 'required|string|max:60|' + Rule.Unique('categories', 'name')];
end;

end.
