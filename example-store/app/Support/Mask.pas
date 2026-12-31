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
  C: Char;
begin
  Result := '';
  for C in UpperCase(Text) do
    if C in ['0'..'9', 'A'..'Z'] then Result := Result + C;
end;

end.
