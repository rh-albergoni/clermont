unit StoreUserRequest;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Clermont.Http;

type
  TStoreUserRequest = class(TFormRequest)
  protected
    function Rules: TStringArray; override;
  end;

implementation

function TStoreUserRequest.Rules: TStringArray;
begin
  Result := [
    'name', 'required|string|max:255',
    'email', 'required|string|email|max:255|unique:users,email'];
end;

end.
