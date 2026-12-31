{ Brazilian rules. Just add this unit: cpf, cnpj, cpf_or_cnpj, cep, phone_br, mobile_br, uf, plate_br, pix_key.
  Documents are text (a JSON number would lose the leading zero), either bare characters or in the official mask. }
unit Clermont.Validation.BR;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Json, Clermont.Contracts, Clermont.Validation.Checks, Clermont.Validation;

{ 52998224725 or 529.982.247-25 }
function IsCpf(const S: string): Boolean;
{ numeric or alphanumeric (in effect from July 2026): 12ABC34501DE35 or 12.ABC.345/01DE-35, in uppercase }
function IsCnpj(const S: string): Boolean;
{ 01310100 or 01310-100 }
function IsCep(const S: string): Boolean;
{ with area code: 11912345678, (11) 91234-5678, +55 11 3123-4567 }
function IsPhone(const S: string; MobileOnly: Boolean = False): Boolean;
function IsUf(const S: string): Boolean;
{ ABC1234, ABC-1234 or Mercosur ABC1D23, in uppercase }
function IsPlate(const S: string): Boolean;
{ CPF or CNPJ without mask, +55 and phone, email or random key (UUID) }
function IsPixKey(const S: string): Boolean;

implementation

{ removes the mask if it is exactly in place; '' if the format does not match }
function Unmask(const S, Mask: string; Size: Integer): string;
var
  I, N: Integer;
begin
  if Length(S) = Size then Exit(S);
  if Length(S) <> Length(Mask) then Exit('');
  Result := '';
  SetLength(Result, Size);
  N := 0;
  for I := 1 to Length(S) do
    if Mask[I] = '#' then
    begin
      Inc(N);
      Result[N] := S[I];
    end
    else if S[I] <> Mask[I] then
      Exit('');
end;

function AllEqual(const S: string): Boolean;
var
  I: Integer;
begin
  for I := 2 to Length(S) do
    if S[I] <> S[1] then Exit(False);
  Result := True;
end;

{ modulo 11 digit of the first Count characters; weights from 2 to MaxWeight, right to left }
function CheckDigit(const S: string; Count, MaxWeight: Integer): Char;
var
  I, Weight, Sum: Integer;
begin
  Sum := 0;
  Weight := 2;
  for I := Count downto 1 do
  begin
    { letters are worth their ASCII code minus 48: A = 17 }
    Inc(Sum, (Ord(S[I]) - 48) * Weight);
    Inc(Weight);
    if Weight > MaxWeight then Weight := 2;
  end;
  Sum := 11 - Sum mod 11;
  if Sum > 9 then Sum := 0;
  Result := Chr(48 + Sum);
end;

function IsCpf(const S: string): Boolean;
var
  D: string;
begin
  D := Unmask(S, '###.###.###-##', 11);
  Result := OnlyDigits(D) and not AllEqual(D) and (D[10] = CheckDigit(D, 9, 11)) and (D[11] = CheckDigit(D, 10, 11));
end;

function IsCnpj(const S: string): Boolean;
var
  D: string;
  I: Integer;
begin
  D := Unmask(S, '##.###.###/####-##', 14);
  if (D = '') or AllEqual(D) then Exit(False);
  for I := 1 to 12 do
    if not (D[I] in ['0'..'9', 'A'..'Z']) then Exit(False);
  Result := (D[13] = CheckDigit(D, 12, 9)) and (D[14] = CheckDigit(D, 13, 9));
end;

function IsCep(const S: string): Boolean;
var
  D: string;
begin
  D := Unmask(S, '#####-###', 8);
  Result := OnlyDigits(D) and not AllEqual(D);
end;

function IsDdd(const S: string): Boolean;
begin
  case S of
    '11', '12', '13', '14', '15', '16', '17', '18', '19', '21', '22', '24', '27', '28', '31', '32', '33', '34', '35', '37',
    '38', '41', '42', '43', '44', '45', '46', '47', '48', '49', '51', '53', '54', '55', '61', '62', '63', '64', '65', '66',
    '67', '68', '69', '71', '73', '74', '75', '77', '79', '81', '82', '83', '84', '85', '86', '87', '88', '89', '91', '92',
    '93', '94', '95', '96', '97', '98', '99': Result := True;
  else
    Result := False;
  end;
end;

function IsPhone(const S: string; MobileOnly: Boolean): Boolean;
var
  D: string;
  I: Integer;
begin
  Result := False;
  if Length(S) > 20 then Exit;
  D := '';
  for I := 1 to Length(S) do
    case S[I] of
      '0'..'9': D := D + S[I];
      '+': if I > 1 then Exit;
      ' ', '(', ')', '-': ;
    else
      Exit;
    end;
  if (Length(D) in [12, 13]) and (Copy(D, 1, 2) = '55') then Delete(D, 1, 2)
  else if (S <> '') and (S[1] = '+') then Exit;
  if not IsDdd(Copy(D, 1, 2)) then Exit;
  case Length(D) of
    11: Result := D[3] = '9';
    10: Result := not MobileOnly and (D[3] in ['2'..'5']);
  end;
end;

function IsUf(const S: string): Boolean;
begin
  case S of
    'AC', 'AL', 'AM', 'AP', 'BA', 'CE', 'DF', 'ES', 'GO', 'MA', 'MG', 'MS', 'MT', 'PA', 'PB', 'PE', 'PI', 'PR', 'RJ', 'RN',
    'RO', 'RR', 'RS', 'SC', 'SE', 'SP', 'TO': Result := True;
  else
    Result := False;
  end;
end;

function IsPlate(const S: string): Boolean;
var
  D: string;
  I: Integer;
begin
  D := S;
  if (Length(D) = 8) and (D[4] = '-') then
  begin
    { the hyphen only exists in the old format }
    Delete(D, 4, 1);
    if not (D[5] in ['0'..'9']) then Exit(False);
  end;
  if Length(D) <> 7 then Exit(False);
  for I := 1 to 3 do
    if not (D[I] in ['A'..'Z']) then Exit(False);
  Result := (D[4] in ['0'..'9']) and (D[5] in ['0'..'9', 'A'..'J']) and (D[6] in ['0'..'9']) and (D[7] in ['0'..'9']);
end;

function IsPixKey(const S: string): Boolean;
begin
  if S = '' then Exit(False);
  if S[1] = '+' then Exit((Length(S) in [13, 14]) and OnlyDigits(Copy(S, 2, 20)) and IsPhone(S));
  if Pos('@', S) > 0 then Exit((Length(S) <= 77) and IsEmail(S, emFilter));
  case Length(S) of
    11: Result := IsCpf(S);
    14: Result := IsCnpj(S);
    36: Result := IsUuid(S);
  else
    Result := False;
  end;
end;

{ ---- rules ---- }

function RuleCpf(const Attribute: string; Value: TJson; const Params: TStringArray): Boolean;
begin
  Result := (Value.Kind = jkString) and IsCpf(Value.Text);
end;

function RuleCnpj(const Attribute: string; Value: TJson; const Params: TStringArray): Boolean;
begin
  Result := (Value.Kind = jkString) and IsCnpj(Value.Text);
end;

function RuleCpfOrCnpj(const Attribute: string; Value: TJson; const Params: TStringArray): Boolean;
begin
  Result := (Value.Kind = jkString) and (IsCpf(Value.Text) or IsCnpj(Value.Text));
end;

function RuleCep(const Attribute: string; Value: TJson; const Params: TStringArray): Boolean;
begin
  Result := (Value.Kind = jkString) and IsCep(Value.Text);
end;

function RulePhone(const Attribute: string; Value: TJson; const Params: TStringArray): Boolean;
begin
  Result := (Value.Kind = jkString) and IsPhone(Value.Text);
end;

function RuleMobile(const Attribute: string; Value: TJson; const Params: TStringArray): Boolean;
begin
  Result := (Value.Kind = jkString) and IsPhone(Value.Text, True);
end;

function RuleUf(const Attribute: string; Value: TJson; const Params: TStringArray): Boolean;
begin
  Result := (Value.Kind = jkString) and IsUf(Value.Text);
end;

function RulePlate(const Attribute: string; Value: TJson; const Params: TStringArray): Boolean;
begin
  Result := (Value.Kind = jkString) and IsPlate(Value.Text);
end;

function RulePix(const Attribute: string; Value: TJson; const Params: TStringArray): Boolean;
begin
  Result := (Value.Kind = jkString) and IsPixKey(Value.Text);
end;

initialization
  Validator.Extend('cpf', @RuleCpf);
  Validator.Extend('cnpj', @RuleCnpj);
  Validator.Extend('cpf_or_cnpj', @RuleCpfOrCnpj);
  Validator.Extend('cep', @RuleCep);
  Validator.Extend('phone_br', @RulePhone);
  Validator.Extend('mobile_br', @RuleMobile);
  Validator.Extend('uf', @RuleUf);
  Validator.Extend('plate_br', @RulePlate);
  Validator.Extend('pix_key', @RulePix);

end.
