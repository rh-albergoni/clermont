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
function ShortestDecimal(Number: Double): string;
var
  Digits, Exp, Code: Integer;
  Back: Double;
  Text, Mant: string;
  Neg: Boolean;
begin
  for Digits := 15 to 17 do
  begin
    Text := FloatToStrF(Number, ffExponent, Digits, 1, DefaultFormatSettings);
    Text := StringReplace(Text, DefaultFormatSettings.DecimalSeparator, '.', []);
    Val(Text, Back, Code);
    if Back = Number then Break;
  end;
  Neg := Text[1] = '-';
  if Neg then Delete(Text, 1, 1);
  Code := Pos('E', Text);
  Exp := StrToInt(StringReplace(Copy(Text, Code + 1, MaxInt), '+', '', []));
  Mant := StringReplace(Copy(Text, 1, Code - 1), '.', '', []);
  while (Length(Mant) > 1) and (Mant[Length(Mant)] = '0') do SetLength(Mant, Length(Mant) - 1);
  if Exp < 0 then Result := '0.' + StringOfChar('0', -Exp - 1) + Mant
  else if Exp + 1 >= Length(Mant) then Result := Mant + StringOfChar('0', Exp + 1 - Length(Mant))
  else Result := Copy(Mant, 1, Exp + 1) + '.' + Copy(Mant, Exp + 2, MaxInt);
  if Neg then Result := '-' + Result;
end;

{ rounds like ICU (half to even) and groups the thousands }
function FormatDecimal(const Text: string; MinDec, MaxDec: Integer; const Locale: string): string;
var
  Content, Other, FileName: string;
  Neg, Up: Boolean;
  Position, Count: Integer;
  Group, Point: Char;
begin
  Content := Text;
  Neg := (Content <> '') and (Content[1] = '-');
  if Neg then Delete(Content, 1, 1);
  Position := Pos('.', Content);
  if Position = 0 then Position := Length(Content) + 1;
  Other := Copy(Content, 1, Position - 1);
  FileName := Copy(Content, Position + 1, MaxInt);
  if Length(FileName) > MaxDec then
  begin
    Count := Length(Other) + MaxDec;
    Content := Other + Copy(FileName, 1, MaxDec);
    Up := FileName[MaxDec + 1] > '5';
    if FileName[MaxDec + 1] = '5' then
    begin
      Position := MaxDec + 2;
      while (Position <= Length(FileName)) and (FileName[Position] = '0') do Inc(Position);
      Up := (Position <= Length(FileName)) or Odd(Ord(Content[Count]));
    end;
    Position := Count;
    while Up and (Position > 0) do
      if Content[Position] = '9' then
      begin
        Content[Position] := '0';
        Dec(Position);
      end
      else
      begin
        Inc(Content[Position]);
        Up := False;
      end;
    if Up then
    begin
      Content := '1' + Content;
      Inc(Count);
    end;
    Other := Copy(Content, 1, Count - MaxDec);
    FileName := Copy(Content, Count - MaxDec + 1, MaxInt);
  end;
  while (Length(FileName) > MinDec) and (FileName[Length(FileName)] = '0') do SetLength(FileName, Length(FileName) - 1);
  while Length(FileName) < MinDec do FileName := FileName + '0';
  if Copy(Locale, 1, 2) = 'pt' then begin Group := '.'; Point := ','; end
  else begin Group := ','; Point := '.'; end;
  Position := Length(Other) - 2;
  while Position > 1 do
  begin
    Insert(Group, Other, Position);
    Dec(Position, 3);
  end;
  Result := Other;
  if FileName <> '' then Result := Result + Point + FileName;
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

function NotFinite(Number: Double; out Text: string): Boolean;
begin
  Result := True;
  if IsNan(Number) then Text := 'NaN'
  else if IsInfinite(Number) then
    if Number > 0 then Text := '∞' else Text := '-∞'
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
  Column, Line, Sym, Text: string;
  Writer: TJsonWriter;
  Dec_: Integer;
  Neg, Pt: Boolean;
begin
  Line := LocaleOr(Locale, NumberLocale);
  Pt := Copy(Line, 1, 2) = 'pt';
  Column := UpperCase(Code);
  if Column = '' then Column := NumberCurrency;
  case Column of
    'BRL': Sym := 'R$';
    'USD': if Pt then Sym := 'US$' else Sym := '$';
    'EUR': Sym := '€';
    'GBP': Sym := '£';
    'JPY': if Pt then Sym := 'JP¥' else Sym := '¥';
  else
    Sym := Column;
  end;
  Dec_ := 2;
  if (Column = 'JPY') or (Column = 'CLP') or (Column = 'PYG') or (Column = 'KRW') then Dec_ := 0;
  InitWriter(Writer, 32);
  Writer.Money(PInt64(@Value)^);
  Text := FormatDecimal(Writer.Done, Dec_, Dec_, Line);
  Neg := Text[1] = '-';
  if Neg then Delete(Text, 1, 1);
  if Pt or (Sym = Column) then Sym := Sym + Nbsp;
  Result := Sym + Text;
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
  Amount: Double;
  Index: Integer;
begin
  Amount := Bytes;
  Index := 0;
  while (Index < High(Units)) and (Amount / 1024 > 0.9) do
  begin
    Amount := Amount / 1024;
    Inc(Index);
  end;
  Result := Format(Amount, Precision, Locale) + ' ' + Units[Index];
end;

class function Number.Abbreviate(Value: Double; Precision: Integer): string;
const
  Units: array[0..5] of string = ('', 'K', 'M', 'B', 'T', 'Q');
var
  Index: Integer;
  Amount: Double;
begin
  if NotFinite(Value, Result) then Exit;
  Amount := Abs(Value);
  Index := 0;
  while (Amount >= 1000) and (Index < High(Units)) do
  begin
    Amount := Amount / 1000;
    Inc(Index);
  end;
  if Value < 0 then Amount := -Amount;
  Result := Format(Amount, Precision, 'en') + Units[Index];
end;

class function Number.Ordinal(Value: Int64; const Locale: string): string;
var
  Count: Int64;
begin
  Result := FormatDecimal(IntToStr(Value), 0, 0, LocaleOr(Locale, NumberLocale));
  if Copy(LocaleOr(Locale, NumberLocale), 1, 2) = 'pt' then Exit(Result + 'º');
  Count := Abs(Value) mod 100;
  if (Count >= 11) and (Count <= 13) then Exit(Result + 'th');
  case Count mod 10 of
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
