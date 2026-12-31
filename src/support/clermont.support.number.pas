{ Number: numbers, money and file sizes as text. In an app, use Clermont.Support, which brings this one }
unit Clermont.Support.Number;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils, Math, Clermont.Json;

type
  { Locale: 'en' or 'pt_BR'. ICU format, with the non-breaking space of "R$ 1,00" }
  Number = class
  public
    class procedure UseLocale(const Locale: string); static;
    class procedure UseCurrency(const Code: string); static;
    { Precision < 0: up to 3 decimals, no trailing zeros }
    class function Format(Value: Double; Precision: Integer = -1; const Locale: string = ''): string; static;
    class function Currency(Value: System.Currency; const Code: string = ''; const Locale: string = ''): string; static;
    class function Percentage(Value: Double; Precision: Integer = 0; const Locale: string = ''): string; static;
    class function FileSize(Bytes: Int64; Precision: Integer = 0; const Locale: string = ''): string; static;
    class function Abbreviate(Value: Double; Precision: Integer = 0): string; static;
    class function Ordinal(Value: Int64; const Locale: string = ''): string; static;
    class function Clamp(Value, Min, Max: Double): Double; static;
  end;

implementation

uses
  Clermont.Support.Base;

var
  NumberLocale: string = 'en';
  NumberCurrency: string = 'USD';

{ ---------- Number ---------- }

{ shortest decimal text that reads back as the same Double, without exponent: '-1234.5' }
function ShortestDecimal(V: Double): string;
var
  Digits, Exp, Code: Integer;
  Back: Double;
  S, Mant: string;
  Neg: Boolean;
begin
  for Digits := 15 to 17 do
  begin
    S := FloatToStrF(V, ffExponent, Digits, 1, DefaultFormatSettings);
    S := StringReplace(S, DefaultFormatSettings.DecimalSeparator, '.', []);
    Val(S, Back, Code);
    if Back = V then Break;
  end;
  Neg := S[1] = '-';
  if Neg then Delete(S, 1, 1);
  Code := Pos('E', S);
  Exp := StrToInt(StringReplace(Copy(S, Code + 1, MaxInt), '+', '', []));
  Mant := StringReplace(Copy(S, 1, Code - 1), '.', '', []);
  while (Length(Mant) > 1) and (Mant[Length(Mant)] = '0') do SetLength(Mant, Length(Mant) - 1);
  if Exp < 0 then Result := '0.' + StringOfChar('0', -Exp - 1) + Mant
  else if Exp + 1 >= Length(Mant) then Result := Mant + StringOfChar('0', Exp + 1 - Length(Mant))
  else Result := Copy(Mant, 1, Exp + 1) + '.' + Copy(Mant, Exp + 2, MaxInt);
  if Neg then Result := '-' + Result;
end;

{ rounds like ICU (half to even) and groups the thousands }
function FormatDecimal(const Text: string; MinDec, MaxDec: Integer; const Locale: string): string;
var
  S, I, F: string;
  Neg, Up: Boolean;
  P, N: Integer;
  Group, Point: Char;
begin
  S := Text;
  Neg := (S <> '') and (S[1] = '-');
  if Neg then Delete(S, 1, 1);
  P := Pos('.', S);
  if P = 0 then P := Length(S) + 1;
  I := Copy(S, 1, P - 1);
  F := Copy(S, P + 1, MaxInt);
  if Length(F) > MaxDec then
  begin
    N := Length(I) + MaxDec;
    S := I + Copy(F, 1, MaxDec);
    Up := F[MaxDec + 1] > '5';
    if F[MaxDec + 1] = '5' then
    begin
      P := MaxDec + 2;
      while (P <= Length(F)) and (F[P] = '0') do Inc(P);
      Up := (P <= Length(F)) or Odd(Ord(S[N]));
    end;
    P := N;
    while Up and (P > 0) do
      if S[P] = '9' then
      begin
        S[P] := '0';
        Dec(P);
      end
      else
      begin
        Inc(S[P]);
        Up := False;
      end;
    if Up then
    begin
      S := '1' + S;
      Inc(N);
    end;
    I := Copy(S, 1, N - MaxDec);
    F := Copy(S, N - MaxDec + 1, MaxInt);
  end;
  while (Length(F) > MinDec) and (F[Length(F)] = '0') do SetLength(F, Length(F) - 1);
  while Length(F) < MinDec do F := F + '0';
  if Copy(Locale, 1, 2) = 'pt' then begin Group := '.'; Point := ','; end
  else begin Group := ','; Point := '.'; end;
  P := Length(I) - 2;
  while P > 1 do
  begin
    Insert(Group, I, P);
    Dec(P, 3);
  end;
  Result := I;
  if F <> '' then Result := Result + Point + F;
  if Neg then Result := '-' + Result;
end;

class procedure Number.UseLocale(const Locale: string);
begin
  NumberLocale := LocaleOr(Locale, 'en');
end;

class procedure Number.UseCurrency(const Code: string);
begin
  NumberCurrency := UpperCase(Code);
end;

function NotFinite(V: Double; out S: string): Boolean;
begin
  Result := True;
  if IsNan(V) then S := 'NaN'
  else if IsInfinite(V) then
    if V > 0 then S := '∞' else S := '-∞'
  else Result := False;
end;

class function Number.Format(Value: Double; Precision: Integer; const Locale: string): string;
begin
  if NotFinite(Value, Result) then Exit;
  if Precision < 0 then Result := FormatDecimal(ShortestDecimal(Value), 0, 3, LocaleOr(Locale, NumberLocale))
  else Result := FormatDecimal(ShortestDecimal(Value), Precision, Precision, LocaleOr(Locale, NumberLocale));
end;

class function Number.Currency(Value: System.Currency; const Code, Locale: string): string;
const
  Nbsp = #$C2#$A0;
var
  C, L, Sym, S: string;
  W: TJsonWriter;
  Dec_: Integer;
  Neg, Pt: Boolean;
begin
  L := LocaleOr(Locale, NumberLocale);
  Pt := Copy(L, 1, 2) = 'pt';
  C := UpperCase(Code);
  if C = '' then C := NumberCurrency;
  case C of
    'BRL': Sym := 'R$';
    'USD': if Pt then Sym := 'US$' else Sym := '$';
    'EUR': Sym := '€';
    'GBP': Sym := '£';
    'JPY': if Pt then Sym := 'JP¥' else Sym := '¥';
  else
    Sym := C;
  end;
  Dec_ := 2;
  if (C = 'JPY') or (C = 'CLP') or (C = 'PYG') or (C = 'KRW') then Dec_ := 0;
  InitWriter(W, 32);
  W.Money(PInt64(@Value)^);
  S := FormatDecimal(W.Done, Dec_, Dec_, L);
  Neg := S[1] = '-';
  if Neg then Delete(S, 1, 1);
  if Pt or (Sym = C) then Sym := Sym + Nbsp;
  Result := Sym + S;
  if Neg then Result := '-' + Result;
end;

class function Number.Percentage(Value: Double; Precision: Integer; const Locale: string): string;
begin
  if NotFinite(Value, Result) then Exit;
  Result := FormatDecimal(ShortestDecimal(Value), Precision, Precision, LocaleOr(Locale, NumberLocale)) + '%';
end;

class function Number.FileSize(Bytes: Int64; Precision: Integer; const Locale: string): string;
const
  Units: array[0..6] of string = ('B', 'KB', 'MB', 'GB', 'TB', 'PB', 'EB');
var
  V: Double;
  I: Integer;
begin
  V := Bytes;
  I := 0;
  while (I < High(Units)) and (V / 1024 > 0.9) do
  begin
    V := V / 1024;
    Inc(I);
  end;
  Result := Format(V, Precision, Locale) + ' ' + Units[I];
end;

class function Number.Abbreviate(Value: Double; Precision: Integer): string;
const
  Units: array[0..5] of string = ('', 'K', 'M', 'B', 'T', 'Q');
var
  I: Integer;
  V: Double;
begin
  if NotFinite(Value, Result) then Exit;
  V := Abs(Value);
  I := 0;
  while (V >= 1000) and (I < High(Units)) do
  begin
    V := V / 1000;
    Inc(I);
  end;
  if Value < 0 then V := -V;
  Result := Format(V, Precision, 'en') + Units[I];
end;

class function Number.Ordinal(Value: Int64; const Locale: string): string;
var
  N: Int64;
begin
  Result := FormatDecimal(IntToStr(Value), 0, 0, LocaleOr(Locale, NumberLocale));
  if Copy(LocaleOr(Locale, NumberLocale), 1, 2) = 'pt' then Exit(Result + 'º');
  N := Abs(Value) mod 100;
  if (N >= 11) and (N <= 13) then Exit(Result + 'th');
  case N mod 10 of
    1: Result := Result + 'st';
    2: Result := Result + 'nd';
    3: Result := Result + 'rd';
  else
    Result := Result + 'th';
  end;
end;

class function Number.Clamp(Value, Min, Max: Double): Double;
begin
  Result := Value;
  if Result < Min then Result := Min;
  if Result > Max then Result := Max;
end;

end.
