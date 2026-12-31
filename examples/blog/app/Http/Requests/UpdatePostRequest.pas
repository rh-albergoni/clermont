unit UpdatePostRequest;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Clermont.Http;

type
  TUpdatePostRequest = class(TFormRequest)
  protected
    function Rules: TStringArray; override;
  end;

implementation

function TUpdatePostRequest.Rules: TStringArray;
begin
  Result := [
    'title', 'sometimes|required|string|max:255',
    'body', 'sometimes|required|string',
    'tags', 'array|max:10',
    'tags.*', 'string|max:50|distinct'];
end;

end.
