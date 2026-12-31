unit StoreDocumentRequest;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Clermont.Http;

type
  TStoreDocumentRequest = class(TFormRequest)
  protected
    function Rules: TStringArray; override;
  end;

implementation

uses
  Clermont.Validation;

const
  Kinds: array[0..4] of string = ('pdf', 'png', 'jpg', 'jpeg', 'txt');

{ FileTypes looks at the content and Extensions at the name. Both have to match }
function TStoreDocumentRequest.Rules: TStringArray;
begin
  Result := [
    'file', 'required|' + Rule.FileTypes(Kinds).Extensions(Kinds).Max('5mb')];
end;

end.
