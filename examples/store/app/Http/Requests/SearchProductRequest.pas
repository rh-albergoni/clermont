unit SearchProductRequest;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Clermont.Http;

type
  TSearchProductRequest = class(TFormRequest)
  protected
    function Rules: TStringArray; override;
  end;

implementation

uses
  Clermont.Validation;

function TSearchProductRequest.Rules: TStringArray;
begin
  Result := [
    'search', 'nullable|string|max:100',
    'category', 'nullable|string|max:70',
    'price_min', 'nullable|numeric|min:0',
    'price_max', 'nullable|numeric|min:0',
    'available', 'nullable|boolean',
    'sort', 'nullable|' + Rule.InList(['name', '-name', 'price', '-price', 'created_at', '-created_at']),
    'per_page', 'nullable|integer|min:1|max:100'];
end;

end.
