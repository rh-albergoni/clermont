unit RegisterRequest;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Clermont.Http;

type
  TRegisterRequest = class(TFormRequest)
  protected
    procedure PrepareForValidation; override;
    function Rules: TStringArray; override;
  end;

implementation

procedure TRegisterRequest.PrepareForValidation;
begin
  if Filled('email') then Merge(['email', LowerCase(Input('email'))]);
end;

function TRegisterRequest.Rules: TStringArray;
begin
  Result := [
    'name', 'required|string|max:255',
    'email', 'required|string|email|max:255|unique:users,email',
    'password', 'required|string|confirmed|min:8|max:72'
  ];
end;

end.
