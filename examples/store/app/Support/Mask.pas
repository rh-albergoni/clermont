unit Mask;

{$mode delphi}{$H+}

interface

{ '529.982.247-25' -> '52998224725'. Letters stay: the new CNPJ is alphanumeric }
function WithoutMask(const Text: string): string;

implementation

uses
  SysUtils;

function WithoutMask(const Text: string): string;
var
  Character: Char;
begin
  Result := '';
  for Character in UpperCase(Text) do
    if Character in ['0'..'9', 'A'..'Z'] then Result := Result + Character;
end;

end.
