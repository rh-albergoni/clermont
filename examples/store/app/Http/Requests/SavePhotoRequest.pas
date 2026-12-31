unit SavePhotoRequest;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Clermont.Http;

type
  TSavePhotoRequest = class(TFormRequest)
  protected
    function Rules: TStringArray; override;
  end;

implementation

uses
  Clermont.Validation;

function TSavePhotoRequest.Rules: TStringArray;
begin
  Result := [
    'photo', 'required|' + Rule.Image.Max('1mb').Dimensions(Rule.Dimensions.MaxWidth(4000).MaxHeight(4000))];
end;

end.
