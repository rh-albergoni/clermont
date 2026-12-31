unit SearchPostRequest;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Clermont.Http;

type
  TSearchPostRequest = class(TFormRequest)
  protected
    function Rules: TStringArray; override;
  end;

implementation

function TSearchPostRequest.Rules: TStringArray;
begin
  Result := [
    'search', 'nullable|string|max:100',
    'tag', 'nullable|string|max:50'];
end;

end.
