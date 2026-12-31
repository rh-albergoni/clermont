{ Fake data, for factories and tests. Locales: en_US (default) and pt_BR.
    Fake.Name   Fake.Unique.SafeEmail   Fake.Cpf   Fake.Optional(0.7).PhoneNumber   Fake('en_US').City
  TFaker is a record with no memory of its own: it needs no Free and can be used from several threads.
  Fake.Seed(1234) always repeats the same sequence (on a single thread). }
unit Clermont.Faker;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils;

type
  EFaker = class(Exception);
  TFakerGender = (fgAny, fgMale, fgFemale);
  { inside TFaker, Boolean and Date are methods }
  TFlag = System.Boolean;

  TFaker = record
  private
    FEnglish, FUnique: TFlag;
    FChance: Integer; { 0 = always; otherwise, 1 to 10001: chance of getting a value, in 1/10000, plus 1 }
    function Pick(const Items: array of string): string;
    { on each pass of the repeat: accepts the value, or asks for another because it was already used }
    function Accept(const Method, Value: string; var Tries: Integer): TFlag;
    function Skip: TFlag;
    function Digits(Count: Integer): string;
    function Range(Min, Max: Int64): Int64;
    function RawFirst(Gender: TFakerGender): string;
    function RawLast: string;
    function RawName(Gender: TFakerGender): string;
    function RawUser: string;
    function RawWords(Count: Integer): string;
    function RawSentence(Count: Integer): string;
    function RawParagraph(Count: Integer): string;
    function RawStreet: string;
    function RawPostcode: string;
    function RawPhone(Mobile: TFlag): string;
    function RawCompany: string;
    function RawHex(Count: Integer): string;
  public
    { ---- modifiers ---- }
    { does not repeat values from the same method; Reset forgets the ones already used. Error after 10000 attempts }
    function Unique(Reset: TFlag = False): TFaker;
    { Weight = chance (0 to 1) of getting a value; otherwise you get '' or 0 }
    function Optional(Weight: Double = 0.5): TFaker;
    { sets the seed, for the whole program }
    procedure Seed(Value: Int64);

    { ---- person ---- }
    function Name(Gender: TFakerGender = fgAny): string;
    function FirstName(Gender: TFakerGender = fgAny): string;
    function LastName: string;
    function Title(Gender: TFakerGender = fgAny): string;
    function JobTitle: string;

    { ---- Brazilian documents, with valid check digits ---- }
    function Cpf(Formatted: TFlag = True): string;
    function Cnpj(Formatted: TFlag = True): string;
    { new format, with letters (IN RFB 2.229/2024) }
    function AlphanumericCnpj(Formatted: TFlag = True): string;

    { ---- internet ---- }
    { example.* domains, which never deliver mail }
    function SafeEmail: string;
    function Email: string;
    function FreeEmail: string;
    function CompanyEmail: string;
    function UserName: string;
    function Password(MinLength: Integer = 8; MaxLength: Integer = 20): string;
    function DomainName: string;
    function Url: string;
    function Slug(Words_: Integer = 4): string;
    function Ipv4: string;
    function LocalIpv4: string;
    function Ipv6: string;
    function MacAddress: string;
    function UserAgent: string;

    { ---- contact and address ---- }
    function PhoneNumber: string;
    function CellPhoneNumber: string;
    function Postcode: string;
    { same as Postcode }
    function Cep(Formatted: TFlag = True): string;
    function StreetName: string;
    function BuildingNumber: string;
    function StreetAddress: string;
    function SecondaryAddress: string;
    function Neighborhood: string;
    function City: string;
    function State: string;
    function StateAbbr: string;
    function Country: string;
    function Address: string;
    function Latitude(Min: Double = -90; Max: Double = 90): Double;
    function Longitude(Min: Double = -180; Max: Double = 180): Double;

    function Company: string;

    { ---- lorem text ---- }
    function Word: string;
    function Words(Count: Integer = 3): string;
    function Sentence(NbWords: Integer = 6): string;
    function Sentences(Count: Integer = 3): string;
    function Paragraph(NbSentences: Integer = 3): string;
    { separated by a blank line }
    function Paragraphs(Count: Integer = 3): string;
    { up to MaxChars bytes }
    function Text(MaxChars: Integer = 200): string;

    { ---- numbers ---- }
    function RandomDigit: Integer;
    function RandomDigitNotNull: Integer;
    { with up to NbDigits digits, or exactly NbDigits if Strict }
    function RandomNumber(NbDigits: Integer = 9; Strict: TFlag = False): Int64;
    function NumberBetween(Min: Int64 = 0; Max: Int64 = 2147483647): Int64;
    function RandomFloat(Decimals: Integer = 2; Min: Double = 0; Max: Double = 1000): Double;
    { money with exact cents }
    function Price(Min: Currency = 1; Max: Currency = 1000): Currency;
    { ChanceOfTrue from 0 to 100 }
    function Boolean(ChanceOfTrue: Integer = 50): TFlag;

    { ---- dates ---- }
    function DateTimeBetween(Start, Stop: TDateTime): TDateTime;
    function DateBetween(Start, Stop: TDateTime): TDateTime;
    { from 1970 until now }
    function DateTime: TDateTime;
    { yyyy-mm-dd }
    function Date: string;
    function Time: string;
    function DateTimeThisYear: TDateTime;
    function DateTimeThisMonth: TDateTime;
    function BirthDate(MinAge: Integer = 18; MaxAge: Integer = 80): TDateTime;
    function Year: Integer;
    function MonthName: string;
    function DayOfWeek: string;
    function Timezone: string;

    { ---- choice ---- }
    function RandomElement(const Items: array of string): string; overload;
    function RandomElement(const Numbers: array of Int64): Int64; overload;
    { Count elements without repeats }
    function RandomElements(const Items: array of string; Count: Integer = 1): TStringArray;
    function Shuffle(const Items: array of string): TStringArray;
    function RandomLetter: string;

    { ---- miscellaneous ---- }
    function Uuid: string;
    function Ulid: string;
    function Md5: string;
    function Sha1: string;
    function Sha256: string;
    function HexColor: string;
    function SafeHexColor: string;
    function RgbColor: string;
    function ColorName: string;
    { # becomes a digit, % a nonzero digit }
    function Numerify(const Mask: string = '###'): string;
    { ? becomes a letter }
    function Lexify(const Mask: string = '????'): string;
    function Bothify(const Mask: string = '## ??'): string;
    function FileExtension: string;
    function MimeType: string;
    function CurrencyCode: string;
  end;

{ Empty Locale = FakerLocale }
function Fake(const Locale: string = ''): TFaker;

{ check digits (2) of a 12-position CNPJ, numeric or alphanumeric }
function CnpjCheckDigits(const Base: string): string;
function CpfCheckDigits(const Base: string): string;

var
  { set it at boot. Starts with APP_FAKER_LOCALE }
  FakerLocale: string = 'en_US';

implementation

uses
  Classes, Math;

{$i clermont.faker.data.inc}

const
  MaxTries = 10000;

var
  State_: Int64;
  Lock: TRTLCriticalSection;
  Seen: TStringList; { 'method:value' }

{ splitmix64: the only state is a counter, incremented atomically }
function NextRandom: QWord;
begin
  {$push}{$Q-}{$R-}
  {$ifdef cpu64}
  Result := QWord(InterLockedExchangeAdd64(State_, Int64($9E3779B97F4A7C15))) + QWord($9E3779B97F4A7C15);
  {$else}
  EnterCriticalSection(Lock);
  State_ := State_ + Int64($9E3779B97F4A7C15);
  Result := QWord(State_);
  LeaveCriticalSection(Lock);
  {$endif}
  Result := (Result xor (Result shr 30)) * QWord($BF58476D1CE4E5B9);
  Result := (Result xor (Result shr 27)) * QWord($94D049BB133111EB);
  Result := Result xor (Result shr 31);
  {$pop}
end;

function Roll(Count: QWord): QWord;
begin
  if Count = 0 then Exit(NextRandom);
  Result := NextRandom mod Count;
end;

function Fake(const Locale: string): TFaker;
var
  Line: string;
begin
  Result := Default(TFaker);
  Line := Locale;
  if Line = '' then Line := FakerLocale;
  if SameText(Copy(Line, 1, 2), 'en') then Result.FEnglish := True
  else if not SameText(Copy(Line, 1, 2), 'pt') then raise EFaker.Create('Faker locale without data: ' + Line);
end;

{ ---------- TFaker: base ---------- }

function TFaker.Unique(Reset: TFlag): TFaker;
begin
  if Reset then
  begin
    EnterCriticalSection(Lock);
    Seen.Clear;
    LeaveCriticalSection(Lock);
  end;
  Result := Self;
  Result.FUnique := True;
end;

function TFaker.Optional(Weight: Double): TFaker;
begin
  if (Weight < 0) or (Weight > 1) then raise EFaker.Create('Optional expects a weight from 0 to 1');
  Result := Self;
  Result.FChance := Round(Weight * 10000) + 1;
end;

procedure TFaker.Seed(Value: Int64);
begin
  EnterCriticalSection(Lock);
  State_ := Value;
  Seen.Clear;
  LeaveCriticalSection(Lock);
end;

function TFaker.Skip: TFlag;
begin
  Result := (FChance > 0) and (Int64(Roll(10000)) >= FChance - 1);
end;

function TFaker.Accept(const Method, Value: string; var Tries: Integer): TFlag;
var
  Key: string;
  Index: Integer;
begin
  if not FUnique then Exit(True);
  Key := Method + ':' + Value;
  EnterCriticalSection(Lock);
  try
    Result := not Seen.Find(Key, Index);
    if Result then Seen.Add(Key);
  finally
    LeaveCriticalSection(Lock);
  end;
  if Result then Exit;
  Inc(Tries);
  if Tries >= MaxTries then
    raise EFaker.Create('Unique.' + Method + ': ran out of unique values after ' + IntToStr(MaxTries) + ' attempts');
end;

function TFaker.Pick(const Items: array of string): string;
begin
  Result := Items[Roll(Length(Items))];
end;

{ without unique or optional, for internal use }
function TFaker.Range(Min, Max: Int64): Int64;
begin
  if Max < Min then Exit(Range(Max, Min));
  {$push}{$Q-}{$R-}
  Result := Int64(QWord(Min) + Roll(QWord(Max) - QWord(Min) + 1));
  {$pop}
end;

function TFaker.Digits(Count: Integer): string;
var
  I: Integer;
begin
  Result := '';
  SetLength(Result, Count);
  for I := 1 to Count do Result[I] := Chr(48 + Roll(10));
end;

{ without accents or spaces, for email and slug }
function Ascii(const Text: string): string;
const
  From_: array[0..12] of string = ('á', 'à', 'â', 'ã', 'é', 'ê', 'í', 'ó', 'ô', 'õ', 'ú', 'ç', 'É');
  To_: array[0..12] of string = ('a', 'a', 'a', 'a', 'e', 'e', 'i', 'o', 'o', 'o', 'u', 'c', 'e');
var
  I: Integer;
  Part: string;
begin
  Part := Text;
  for I := 0 to High(From_) do Part := StringReplace(Part, From_[I], To_[I], [rfReplaceAll]);
  Result := '';
  for I := 1 to Length(Part) do
    if Part[I] in ['a'..'z', 'A'..'Z', '0'..'9'] then Result := Result + LowerCase(Part[I]);
end;

{ ---------- values without unique/optional ---------- }

function TFaker.RawFirst(Gender: TFakerGender): string;
begin
  if Gender = fgAny then
    if Roll(2) = 0 then Gender := fgMale else Gender := fgFemale;
  if FEnglish then
    if Gender = fgMale then Result := Pick(EnMale) else Result := Pick(EnFemale)
  else
    if Gender = fgMale then Result := Pick(PtMale) else Result := Pick(PtFemale);
end;

function TFaker.RawLast: string;
begin
  if FEnglish then Result := Pick(EnLast) else Result := Pick(PtLast);
end;

function TFaker.RawName(Gender: TFakerGender): string;
begin
  Result := RawFirst(Gender) + ' ' + RawLast;
  if not FEnglish and (Roll(3) > 0) then Result := Result + ' ' + RawLast;
end;

function TFaker.RawUser: string;
const
  Joins: array[0..2] of string = ('.', '_', '');
begin
  Result := Ascii(RawFirst(fgAny)) + Pick(Joins) + Ascii(RawLast);
  if Roll(4) > 0 then Result := Result + IntToStr(Roll(1000));
end;

function TFaker.RawWords(Count: Integer): string;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to Count do
  begin
    if I > 1 then Result := Result + ' ';
    Result := Result + Pick(Lorem);
  end;
end;

function TFaker.RawSentence(Count: Integer): string;
begin
  { from 60% to 140% of the requested amount, like Faker }
  Count := Integer(Range((Count * 6 + 9) div 10, Count * 14 div 10));
  if Count < 1 then Count := 1;
  Result := RawWords(Count) + '.';
  Result[1] := UpCase(Result[1]);
end;

function TFaker.RawParagraph(Count: Integer): string;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to Count do
  begin
    if I > 1 then Result := Result + ' ';
    Result := Result + RawSentence(6);
  end;
end;

function TFaker.RawStreet: string;
begin
  if FEnglish then Result := RawLast + ' ' + Pick(EnStreet)
  else if Roll(2) = 0 then Result := Pick(PtStreet) + ' ' + RawFirst(fgAny) + ' ' + RawLast
  else Result := Pick(PtStreet) + ' ' + RawLast;
end;

function TFaker.RawPostcode: string;
var
  Content: string;
begin
  if FEnglish then Exit(Digits(5));
  { range used by the Brazilian postal service: 01000-000 to 99999-999 }
  Content := IntToStr(100000000 + 1000000 + Int64(Roll(99000000)));
  Result := Copy(Content, 2, 5) + '-' + Copy(Content, 7, 3);
end;

function TFaker.RawPhone(Mobile: TFlag): string;
begin
  { 555-01xx is the range reserved for fiction in the US }
  if FEnglish then Exit('(' + IntToStr(200 + Roll(800)) + ') 555-01' + Digits(2));
  Result := '(' + Pick(PtDdd) + ') ';
  if Mobile then Result := Result + '9' + IntToStr(6 + Roll(4)) + Digits(3) + '-' + Digits(4)
  else Result := Result + IntToStr(2 + Roll(4)) + Digits(3) + '-' + Digits(4);
end;

function TFaker.RawCompany: string;
begin
  if FEnglish then
  begin
    if Roll(2) = 0 then Exit(RawLast + ' ' + Pick(EnCompany));
    Exit(RawLast + ', ' + RawLast + ' and ' + RawLast);
  end;
  case Roll(3) of
    0: Result := RawLast + ' ' + Pick(PtCompany);
    1: Result := RawLast + ' e ' + RawLast + ' ' + Pick(PtCompany);
  else
    Result := Pick(PtBusiness) + ' ' + RawLast + ' ' + Pick(PtCompany);
  end;
end;

function TFaker.RawHex(Count: Integer): string;
const
  Hex: string = '0123456789abcdef';
var
  I: Integer;
begin
  Result := '';
  SetLength(Result, Count);
  for I := 1 to Count do Result[I] := Hex[1 + Roll(16)];
end;

{ ---------- documents ---------- }

function CpfCheckDigits(const Base: string): string;
var
  Text: string;
  I, K, Sum: Integer;
begin
  if Length(Base) <> 9 then raise EFaker.Create('The CPF base has 9 digits');
  Text := Base;
  for K := 1 to 2 do
  begin
    Sum := 0;
    for I := 1 to Length(Text) do Sum := Sum + (Ord(Text[I]) - 48) * (Length(Text) + 2 - I);
    Sum := Sum * 10 mod 11;
    if Sum = 10 then Sum := 0;
    Text := Text + Chr(48 + Sum);
  end;
  Result := Copy(Text, 10, 2);
end;

function CnpjCheckDigits(const Base: string): string;
var
  Text: string;
  I, K, Sum, Weight: Integer;
begin
  if Length(Base) <> 12 then raise EFaker.Create('The CNPJ base has 12 positions');
  Text := Base;
  for K := 1 to 2 do
  begin
    Sum := 0;
    Weight := 2;
    { a letter is worth its ASCII code minus 48: A = 17 }
    for I := Length(Text) downto 1 do
    begin
      Sum := Sum + (Ord(Text[I]) - 48) * Weight;
      Inc(Weight);
      if Weight > 9 then Weight := 2;
    end;
    Sum := Sum mod 11;
    if Sum < 2 then Text := Text + '0' else Text := Text + Chr(48 + 11 - Sum);
  end;
  Result := Copy(Text, 13, 2);
end;

function AllSame(const Text: string): Boolean;
var
  I: Integer;
begin
  for I := 2 to Length(Text) do
    if Text[I] <> Text[1] then Exit(False);
  Result := True;
end;

function MaskCnpj(const Text: string): string;
begin
  Result := Copy(Text, 1, 2) + '.' + Copy(Text, 3, 3) + '.' + Copy(Text, 6, 3) + '/' + Copy(Text, 9, 4) + '-' + Copy(Text, 13, 2);
end;

{ ---------- public ---------- }

function TFaker.Name(Gender: TFakerGender): string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := RawName(Gender);
  until Accept('Name', Result, Tries);
end;

function TFaker.FirstName(Gender: TFakerGender): string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := RawFirst(Gender);
  until Accept('FirstName', Result, Tries);
end;

function TFaker.LastName: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := RawLast;
  until Accept('LastName', Result, Tries);
end;

function TFaker.Title(Gender: TFakerGender): string;
var
  Tries: Integer;
  FakerGender: TFakerGender;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    FakerGender := Gender;
    if FakerGender = fgAny then
      if Roll(2) = 0 then FakerGender := fgMale else FakerGender := fgFemale;
    if FEnglish then
      if FakerGender = fgMale then Result := 'Mr.' else Result := Pick(EnTitleFemale)
    else
      if FakerGender = fgMale then Result := Pick(PtTitleMale) else Result := Pick(PtTitleFemale);
  until Accept('Title', Result, Tries);
end;

function TFaker.JobTitle: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    if FEnglish then Result := Pick(EnJob) else Result := Pick(PtJob);
    
  until Accept('JobTitle', Result, Tries);
end;

function TFaker.Cpf(Formatted: TFlag): string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    repeat Result := Digits(9) until not AllSame(Result);
    Result := Result + CpfCheckDigits(Result);
    if Formatted then
      Result := Copy(Result, 1, 3) + '.' + Copy(Result, 4, 3) + '.' + Copy(Result, 7, 3) + '-' + Copy(Result, 10, 2);
  until Accept('Cpf', Result, Tries);
end;

function TFaker.Cnpj(Formatted: TFlag): string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    repeat Result := Digits(8) until not AllSame(Result);
    Result := Result + '0001';
    Result := Result + CnpjCheckDigits(Result);
    if Formatted then Result := MaskCnpj(Result);
  until Accept('Cnpj', Result, Tries);
end;

function TFaker.AlphanumericCnpj(Formatted: TFlag): string;
var
  Tries: Integer;
  I: Integer;
  Letter: TFlag;
const
  Chars: string = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ';
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    SetLength(Result, 12);
    Letter := False;
    for I := 1 to 12 do
    begin
      Result[I] := Chars[1 + Roll(36)];
      Letter := Letter or (Result[I] > '9');
    end;
    { without any letters it would be a regular CNPJ }
    if not Letter then Result[1 + Roll(12)] := Chars[11 + Roll(26)];
    Result := Result + CnpjCheckDigits(Result);
    if Formatted then Result := MaskCnpj(Result);
  until Accept('CnpjAlfanumerico', Result, Tries);
end;

function TFaker.SafeEmail: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := RawUser + '@example.' + Pick(SafeTld);
  until Accept('SafeEmail', Result, Tries);
end;

function TFaker.Email: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := RawUser + '@' + Ascii(RawLast) + '.example.' + Pick(SafeTld);
  until Accept('Email', Result, Tries);
end;

function TFaker.FreeEmail: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := RawUser + '@' + Pick(FreeMail);
  until Accept('FreeEmail', Result, Tries);
end;

function TFaker.CompanyEmail: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := RawUser + '@' + Ascii(RawLast) + '.test';
  until Accept('CompanyEmail', Result, Tries);
end;

function TFaker.UserName: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := RawUser;
  until Accept('UserName', Result, Tries);
end;

function TFaker.Password(MinLength: Integer; MaxLength: Integer): string;
var
  Tries: Integer;
  I: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    SetLength(Result, Range(MinLength, MaxLength));
    for I := 1 to Length(Result) do Result[I] := Chr(33 + Roll(94));
  until Accept('Password', Result, Tries);
end;

function TFaker.DomainName: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := Ascii(RawLast) + '.example.' + Pick(SafeTld);
  until Accept('DomainName', Result, Tries);
end;

function TFaker.Url: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := 'https://www.' + Ascii(RawLast) + '.example.' + Pick(SafeTld) + '/' + StringReplace(RawWords(3), ' ', '-', [rfReplaceAll]);
  until Accept('Url', Result, Tries);
end;

function TFaker.Slug(Words_: Integer): string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := StringReplace(RawWords(Words_), ' ', '-', [rfReplaceAll]);
  until Accept('Slug', Result, Tries);
end;

function TFaker.Ipv4: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := IntToStr(1 + Roll(223)) + '.' + IntToStr(Roll(256)) + '.' + IntToStr(Roll(256)) + '.' + IntToStr(1 + Roll(254));
  until Accept('Ipv4', Result, Tries);
end;

function TFaker.LocalIpv4: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := '10.' + IntToStr(Roll(256)) + '.' + IntToStr(Roll(256)) + '.' + IntToStr(1 + Roll(254));
  until Accept('LocalIpv4', Result, Tries);
end;

function TFaker.Ipv6: string;
var
  Tries: Integer;
  I: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := RawHex(4);
    for I := 1 to 7 do Result := Result + ':' + RawHex(4);
  until Accept('Ipv6', Result, Tries);
end;

function TFaker.MacAddress: string;
var
  Tries: Integer;
  I: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := UpperCase(RawHex(2));
    for I := 1 to 5 do Result := Result + ':' + UpperCase(RawHex(2));
  until Accept('MacAddress', Result, Tries);
end;

function TFaker.UserAgent: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := Pick(Agents);
  until Accept('UserAgent', Result, Tries);
end;

function TFaker.PhoneNumber: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := RawPhone(Roll(2) = 0);
  until Accept('PhoneNumber', Result, Tries);
end;

function TFaker.CellPhoneNumber: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := RawPhone(True);
  until Accept('CellPhoneNumber', Result, Tries);
end;

function TFaker.Postcode: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := RawPostcode;
  until Accept('Postcode', Result, Tries);
end;

function TFaker.Cep(Formatted: TFlag): string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := RawPostcode;
    if not Formatted then Result := StringReplace(Result, '-', '', []);
  until Accept('Cep', Result, Tries);
end;

function TFaker.StreetName: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := RawStreet;
  until Accept('StreetName', Result, Tries);
end;

function TFaker.BuildingNumber: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := IntToStr(1 + Roll(9999));
  until Accept('BuildingNumber', Result, Tries);
end;

function TFaker.StreetAddress: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    if FEnglish then Result := IntToStr(1 + Roll(9999)) + ' ' + RawStreet
    else Result := RawStreet + ', ' + IntToStr(1 + Roll(9999));
  until Accept('StreetAddress', Result, Tries);
end;

function TFaker.SecondaryAddress: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    if FEnglish then Result := 'Apt. ' + IntToStr(1 + Roll(999))
    else Result := Pick(PtUnit) + ' ' + IntToStr(1 + Roll(999));
  until Accept('SecondaryAddress', Result, Tries);
end;

function TFaker.Neighborhood: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    if FEnglish then Result := RawLast + ' ' + Pick(EnArea) else Result := Pick(PtArea) + ' ' + RawLast;
    
  until Accept('Neighborhood', Result, Tries);
end;

function TFaker.City: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    if FEnglish then Result := Pick(EnCity) else Result := Pick(PtCity);
    
  until Accept('City', Result, Tries);
end;

function TFaker.State: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    if FEnglish then Result := Pick(EnState) else Result := Pick(PtState);
    
  until Accept('State', Result, Tries);
end;

function TFaker.StateAbbr: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    if FEnglish then Result := Pick(EnStateAbbr) else Result := Pick(PtStateAbbr);
    
  until Accept('StateAbbr', Result, Tries);
end;

function TFaker.Country: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    if FEnglish then Result := Pick(EnCountry) else Result := Pick(PtCountry);
    
  until Accept('Country', Result, Tries);
end;

function TFaker.Address: string;
var
  Tries: Integer;
  Index: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    if FEnglish then
    begin
      Index := Roll(Length(EnCity));
      Result := IntToStr(1 + Roll(9999)) + ' ' + RawStreet + ', ' + EnCity[Index] + ', ' + EnCityState[Index] + ' ' + RawPostcode;
    end
    else
    begin
      Index := Roll(Length(PtCity));
      Result := RawPostcode + ', ' + RawStreet + ', ' + IntToStr(1 + Roll(9999)) + ', ' + Pick(PtArea) + ' ' + RawLast +
        ', ' + PtCity[Index] + ' - ' + PtCityState[Index];
    end;
  until Accept('Address', Result, Tries);
end;

function TFaker.Company: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := RawCompany;
  until Accept('Company', Result, Tries);
end;

function TFaker.Word: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := RawWords(1);
  until Accept('Word', Result, Tries);
end;

function TFaker.Words(Count: Integer): string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := RawWords(Count);
  until Accept('Words', Result, Tries);
end;

function TFaker.Sentence(NbWords: Integer): string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := RawSentence(NbWords);
  until Accept('Sentence', Result, Tries);
end;

function TFaker.Sentences(Count: Integer): string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := RawParagraph(Count);
  until Accept('Sentences', Result, Tries);
end;

function TFaker.Paragraph(NbSentences: Integer): string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := RawParagraph(NbSentences);
  until Accept('Paragraph', Result, Tries);
end;

function TFaker.Paragraphs(Count: Integer): string;
var
  Tries: Integer;
  I: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := RawParagraph(3);
    for I := 2 to Count do Result := Result + LineEnding + LineEnding + RawParagraph(3);
  until Accept('Paragraphs', Result, Tries);
end;

function TFaker.Text(MaxChars: Integer): string;
var
  Tries: Integer;
  Next: string;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    if MaxChars < 5 then raise EFaker.Create('Text needs at least 5 characters');
    Result := RawWords(1);
    repeat
      Next := RawWords(1);
      if Length(Result) + Length(Next) + 2 > MaxChars then Break;
      Result := Result + ' ' + Next;
    until False;
    if Length(Result) >= MaxChars then SetLength(Result, MaxChars - 1);
    Result := Result + '.';
    Result[1] := UpCase(Result[1]);
  until Accept('Text', Result, Tries);
end;

function TFaker.RandomDigit: Integer;
var
  Tries: Integer;
begin
  if Skip then Exit(0);
  Tries := 0;
  repeat
    Result := Roll(10);
  until Accept('RandomDigit', IntToStr(Result), Tries);
end;

function TFaker.RandomDigitNotNull: Integer;
var
  Tries: Integer;
begin
  if Skip then Exit(0);
  Tries := 0;
  repeat
    Result := 1 + Roll(9);
  until Accept('RandomDigitNotNull', IntToStr(Result), Tries);
end;

function TFaker.RandomNumber(NbDigits: Integer; Strict: TFlag): Int64;
var
  Tries: Integer;
  I: Integer;
  Top: Int64;
begin
  if Skip then Exit(0);
  Tries := 0;
  repeat
    if (NbDigits < 1) or (NbDigits > 18) then raise EFaker.Create('RandomNumber accepts 1 to 18 digits');
    Top := 1;
    for I := 1 to NbDigits do Top := Top * 10;
    if Strict and (NbDigits > 1) then Result := Top div 10 + Int64(Roll(Top - Top div 10)) else Result := Roll(Top);
  until Accept('RandomNumber', IntToStr(Result), Tries);
end;

function TFaker.NumberBetween(Min: Int64; Max: Int64): Int64;
var
  Tries: Integer;
begin
  if Skip then Exit(0);
  Tries := 0;
  repeat
    Result := Range(Min, Max);
  until Accept('NumberBetween', IntToStr(Result), Tries);
end;

function TFaker.Year: Integer;
var
  Tries: Integer;
begin
  if Skip then Exit(0);
  Tries := 0;
  repeat
    Result := 1970 + Roll(CurrentYear - 1970 + 1);
  until Accept('Year', IntToStr(Result), Tries);
end;

function TFaker.Date: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := FormatDateTime('yyyy-mm-dd', Roll(Trunc(Now) - 25569 + 1) + 25569);
  until Accept('Date', Result, Tries);
end;

function TFaker.Time: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := FormatDateTime('hh:nn:ss', Roll(86400) / 86400);
  until Accept('Time', Result, Tries);
end;

function TFaker.MonthName: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    if FEnglish then Result := EnMonths[Roll(12)] else Result := PtMonths[Roll(12)];
    
  until Accept('MonthName', Result, Tries);
end;

function TFaker.DayOfWeek: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    if FEnglish then Result := EnDays[Roll(7)] else Result := PtDays[Roll(7)];
    
  until Accept('DayOfWeek', Result, Tries);
end;

function TFaker.Timezone: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := Pick(Zones);
  until Accept('Timezone', Result, Tries);
end;

function TFaker.RandomElement(const Items: array of string): string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    if Length(Items) = 0 then raise EFaker.Create('RandomElement of an empty list');
    Result := Pick(Items);
  until Accept('RandomElement', Result, Tries);
end;

function TFaker.RandomElement(const Numbers: array of Int64): Int64;
var
  Tries: Integer;
begin
  if Skip then Exit(0);
  Tries := 0;
  repeat
    if Length(Numbers) = 0 then raise EFaker.Create('RandomElement of an empty list');
    Result := Numbers[Roll(Length(Numbers))];
  until Accept('RandomElement', IntToStr(Result), Tries);
end;

function TFaker.RandomLetter: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := Chr(97 + Roll(26));
  until Accept('RandomLetter', Result, Tries);
end;

function TFaker.Uuid: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := RawHex(8) + '-' + RawHex(4) + '-4' + RawHex(3) + '-' + Pick(['8', '9', 'a', 'b']) + RawHex(3) + '-' + RawHex(12);
    
  until Accept('Uuid', Result, Tries);
end;

function TFaker.Ulid: string;
var
  Tries: Integer;
  I: Integer;
  Ms: Int64;
const
  Base32: string = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    SetLength(Result, 26);
    Ms := Round((Now - 25569) * 86400000);
    for I := 10 downto 1 do
    begin
      Result[I] := Base32[1 + Ms and 31];
      Ms := Ms shr 5;
    end;
    for I := 11 to 26 do Result[I] := Base32[1 + Roll(32)];
  until Accept('Ulid', Result, Tries);
end;

function TFaker.Md5: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := RawHex(32);
  until Accept('Md5', Result, Tries);
end;

function TFaker.Sha1: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := RawHex(40);
  until Accept('Sha1', Result, Tries);
end;

function TFaker.Sha256: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := RawHex(64);
  until Accept('Sha256', Result, Tries);
end;

function TFaker.HexColor: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := '#' + RawHex(6);
  until Accept('HexColor', Result, Tries);
end;

function TFaker.SafeHexColor: string;
var
  Tries: Integer;
  Left, Right, Column: string;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Left := RawHex(1);
    Right := RawHex(1);
    Column := RawHex(1);
    Result := '#' + Left + Left + Right + Right + Column + Column;
  until Accept('SafeHexColor', Result, Tries);
end;

function TFaker.RgbColor: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := IntToStr(Roll(256)) + ',' + IntToStr(Roll(256)) + ',' + IntToStr(Roll(256));
  until Accept('RgbColor', Result, Tries);
end;

function TFaker.ColorName: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    if FEnglish then Result := Pick(EnColors) else Result := Pick(PtColors);
    
  until Accept('ColorName', Result, Tries);
end;

function TFaker.Numerify(const Mask: string): string;
var
  Tries: Integer;
  I: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := Mask;
    for I := 1 to Length(Result) do
      if Result[I] = '#' then Result[I] := Chr(48 + Roll(10))
      else if Result[I] = '%' then Result[I] := Chr(49 + Roll(9));
  until Accept('Numerify', Result, Tries);
end;

function TFaker.Lexify(const Mask: string): string;
var
  Tries: Integer;
  I: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := Mask;
    for I := 1 to Length(Result) do
      if Result[I] = '?' then Result[I] := Chr(97 + Roll(26));
  until Accept('Lexify', Result, Tries);
end;

function TFaker.Bothify(const Mask: string): string;
var
  Tries: Integer;
  I: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := Mask;
    for I := 1 to Length(Result) do
      case Result[I] of
        '#': Result[I] := Chr(48 + Roll(10));
        '%': Result[I] := Chr(49 + Roll(9));
        '?': Result[I] := Chr(97 + Roll(26));
      end;
  until Accept('Bothify', Result, Tries);
end;

function TFaker.FileExtension: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := Pick(Extensions);
  until Accept('FileExtension', Result, Tries);
end;

function TFaker.MimeType: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := Pick(Mimes);
  until Accept('MimeType', Result, Tries);
end;

function TFaker.CurrencyCode: string;
var
  Tries: Integer;
begin
  if Skip then Exit('');
  Tries := 0;
  repeat
    Result := Pick(Currencies);
  until Accept('CurrencyCode', Result, Tries);
end;

{ ---------- real numbers, dates and lists ---------- }

function TFaker.RandomFloat(Decimals: Integer; Min: Double; Max: Double): Double;
var
  Tries, I: Integer;
  Scale, Left, Right: Int64;
begin
  if Skip then Exit(0);
  if (Decimals < 0) or (Decimals > 9) then raise EFaker.Create('RandomFloat accepts 0 to 9 decimal places');
  Scale := 1;
  for I := 1 to Decimals do Scale := Scale * 10;
  if Min > Max then Exit(RandomFloat(Decimals, Max, Min));
  { 0.29 * 100 gives 28.999...: the slack keeps it from leaving the range }
  Left := Ceil64(Min * Scale - 1e-6);
  Right := Floor64(Max * Scale + 1e-6);
  if Left > Right then raise EFaker.Create('RandomFloat: no value with ' + IntToStr(Decimals) + ' decimal places between the minimum and the maximum');
  Tries := 0;
  repeat
    Result := Range(Left, Right) / Scale;
  until Accept('RandomFloat', FloatToStr(Result), Tries);
end;

function TFaker.Price(Min: Currency; Max: Currency): Currency;
var
  Tries: Integer;
  Left, Right: Int64;
begin
  if Skip then Exit(0);
  { Currency stores 4 decimal places: 100 units = 1 cent }
  Left := PInt64(@Min)^ div 100;
  Right := PInt64(@Max)^ div 100;
  if Left > Right then raise EFaker.Create('Price: the minimum is greater than the maximum');
  Tries := 0;
  repeat
    PInt64(@Result)^ := (Left + Int64(Roll(Right - Left + 1))) * 100;
  until Accept('Price', IntToStr(PInt64(@Result)^), Tries);
end;

function TFaker.Boolean(ChanceOfTrue: Integer): TFlag;
begin
  Result := Int64(Roll(100)) < ChanceOfTrue;
end;

function TFaker.Latitude(Min: Double; Max: Double): Double;
begin
  Result := RandomFloat(6, Min, Max);
end;

function TFaker.Longitude(Min: Double; Max: Double): Double;
begin
  Result := RandomFloat(6, Min, Max);
end;

{ whole seconds: what a DATETIME column stores }
function TFaker.DateTimeBetween(Start, Stop: TDateTime): TDateTime;
var
  Tries: Integer;
  Left, Right, Value: Int64;
begin
  if Skip then Exit(0);
  Left := Round(Start * 86400);
  Right := Round(Stop * 86400);
  if Left > Right then raise EFaker.Create('DateTimeBetween: the start date is after the end date');
  Tries := 0;
  repeat
    Value := Left + Int64(Roll(Right - Left + 1));
    Result := Value / 86400;
  until Accept('DateTimeBetween', IntToStr(Value), Tries);
end;

function TFaker.DateBetween(Start, Stop: TDateTime): TDateTime;
var
  Tries: Integer;
begin
  if Skip then Exit(0);
  if Trunc(Start) > Trunc(Stop) then raise EFaker.Create('DateBetween: the start date is after the end date');
  Tries := 0;
  repeat
    Result := Trunc(Start) + Int64(Roll(Trunc(Stop) - Trunc(Start) + 1));
  until Accept('DateBetween', IntToStr(Trunc(Result)), Tries);
end;

function TFaker.DateTime: TDateTime;
begin
  Result := DateTimeBetween(25569, Now);
end;

function TFaker.DateTimeThisYear: TDateTime;
begin
  Result := DateTimeBetween(EncodeDate(CurrentYear, 1, 1), Now);
end;

function TFaker.DateTimeThisMonth: TDateTime;
var
  Value, Item, Source: System.Word;
begin
  DecodeDate(Now, Value, Item, Source);
  Result := DateTimeBetween(EncodeDate(Value, Item, 1), Now);
end;

function TFaker.BirthDate(MinAge: Integer; MaxAge: Integer): TDateTime;
begin
  Result := DateBetween(IncMonth(SysUtils.Date, -12 * (MaxAge + 1)) + 1, IncMonth(SysUtils.Date, -12 * MinAge));
end;

function TFaker.Shuffle(const Items: array of string): TStringArray;
var
  I, Index: Integer;
  Part: string;
begin
  Result := nil;
  SetLength(Result, Length(Items));
  for I := 0 to High(Items) do Result[I] := Items[I];
  for I := High(Result) downto 1 do
  begin
    Index := Roll(I + 1);
    Part := Result[I];
    Result[I] := Result[Index];
    Result[Index] := Part;
  end;
end;

function TFaker.RandomElements(const Items: array of string; Count: Integer): TStringArray;
begin
  if (Count < 0) or (Count > Length(Items)) then raise EFaker.Create('RandomElements: the list only has ' + IntToStr(Length(Items)) + ' elements');
  Result := Shuffle(Items);
  SetLength(Result, Count);
end;

initialization
  InitCriticalSection(Lock);
  Seen := TStringList.Create;
  Seen.CaseSensitive := True;
  Seen.Sorted := True;
  State_ := Round(Now * 86400000) xor (Int64(GetProcessID) shl 40) xor Int64(PtrUInt(Seen));
  if GetEnvironmentVariable('APP_FAKER_LOCALE') <> '' then FakerLocale := GetEnvironmentVariable('APP_FAKER_LOCALE');

finalization
  Seen.Free;
  DoneCriticalSection(Lock);

end.
