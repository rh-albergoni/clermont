unit StoreReportRequest;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Clermont.Http;

type
  TStoreReportRequest = class(TFormRequest)
  protected
    function Rules: TStringArray; override;
  end;

implementation

function TStoreReportRequest.Rules: TStringArray;
begin
  Result := [
    'title', 'required|string|max:255',
    'failures', 'integer|min:0|max:10'];
end;

end.
