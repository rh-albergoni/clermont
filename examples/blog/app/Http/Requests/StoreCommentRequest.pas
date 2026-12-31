unit StoreCommentRequest;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Clermont.Http;

type
  TStoreCommentRequest = class(TFormRequest)
  protected
    function Rules: TStringArray; override;
  end;

implementation

function TStoreCommentRequest.Rules: TStringArray;
begin
  Result := [
    'body', 'required|string|max:2000'];
end;

end.
