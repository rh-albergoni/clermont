unit StorePostRequest;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Clermont.Http;

type
  TStorePostRequest = class(TFormRequest)
  protected
    function Rules: TStringArray; override;
  end;

implementation

function TStorePostRequest.Rules: TStringArray;
begin
  Result := [
    'title', 'required|string|max:255',
    'body', 'required|string',
    'tags', 'array|max:10',
    'tags.*', 'string|max:50|distinct'];
end;

end.
