{ Clermont.Faker: valid documents (checked by math written here, without using the framework's), uniqueness,
  fixed seed, ranges and use by several threads. Uses no database. }
program test_faker;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring,{$endif}
  SysUtils, Classes, Clermont.Faker;

const
  Rounds = 3000;

var
  Fails, Total: Integer;

procedure Check(Ok: Boolean; const Name: string);
begin
  Inc(Total);
  if Ok then WriteLn('ok     ', Name)
  else
  begin
    Inc(Fails);
    WriteLn('FAILURE  ', Name);
  end;
end;

function Only(const S: string; const Chars: TSysCharSet): string;
var
  C: Char;
begin
  Result := '';
  for C in S do
    if C in Chars then Result := Result + C;
end;

{ official rule: remainder 0 or 1 gives digit 0; otherwise 11 - remainder }
function Digit(const S: string; const Weights: array of Integer): Char;
var
  I, Sum: Integer;
begin
  Sum := 0;
  for I := 0 to High(Weights) do Sum := Sum + (Ord(S[I + 1]) - Ord('0')) * Weights[I];
  Sum := Sum mod 11;
  if Sum < 2 then Result := '0' else Result := Chr(Ord('0') + 11 - Sum);
end;

function ValidCpf(const S: string): Boolean;
begin
  Result := (Length(S) = 11) and (Digit(S, [10, 9, 8, 7, 6, 5, 4, 3, 2]) = S[10]) and
    (Digit(S, [11, 10, 9, 8, 7, 6, 5, 4, 3, 2]) = S[11]);
end;

function ValidCnpj(const S: string): Boolean;
begin
  Result := (Length(S) = 14) and (Digit(S, [5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2]) = S[13]) and
    (Digit(S, [6, 5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2]) = S[14]);
end;

{ 9 = digit, A = uppercase letter or digit, a = hexadecimal, the rest literal }
function Fits(const S, Mask: string): Boolean;
var
  I: Integer;
begin
  Result := Length(S) = Length(Mask);
  if Result then
    for I := 1 to Length(S) do
      case Mask[I] of
        '9': Result := Result and (S[I] in ['0'..'9']);
        'A': Result := Result and (S[I] in ['0'..'9', 'A'..'Z']);
        'a': Result := Result and (S[I] in ['0'..'9', 'a'..'f']);
      else
        Result := Result and (S[I] = Mask[I]);
      end;
end;

procedure TestDocuments;
var
  I: Integer;
  S: string;
  Cpf, Cnpj, Alpha, Masks, Letters: Boolean;
begin
  { control: the math here accepts known documents and rejects tampered ones }
  Check(ValidCpf('52998224725') and not ValidCpf('52998224724'), 'CPF checker');
  Check(ValidCnpj('11222333000181') and not ValidCnpj('11222333000182'), 'CNPJ checker');
  Check(ValidCnpj('12ABC34501DE35') and not ValidCnpj('12ABC34501DE36'), 'Alphanumeric CNPJ checker (official example)');
  Cpf := True;
  Cnpj := True;
  Alpha := True;
  Masks := True;
  Letters := True;
  for I := 1 to Rounds do
  begin
    S := Fake.Cpf;
    Masks := Masks and Fits(S, '999.999.999-99');
    Cpf := Cpf and ValidCpf(Only(S, ['0'..'9'])) and ValidCpf(Fake.Cpf(False));
    S := Fake.Cnpj;
    Masks := Masks and Fits(S, '99.999.999/9999-99');
    Cnpj := Cnpj and ValidCnpj(Only(S, ['0'..'9'])) and ValidCnpj(Fake.Cnpj(False));
    S := Fake.AlphanumericCnpj;
    Masks := Masks and Fits(S, 'AA.AAA.AAA/AAAA-99');
    S := Only(S, ['0'..'9', 'A'..'Z']);
    Alpha := Alpha and ValidCnpj(S);
    Letters := Letters and (Only(S, ['A'..'Z']) <> '');
  end;
  Check(Cpf, 'valid Cpf');
  Check(Cnpj, 'valid Cnpj');
  Check(Alpha and Letters, 'AlphanumericCnpj valid, always with a letter');
  Check(Masks, 'CPF and CNPJ masks');
end;

procedure TestUnique;
var
  L: TStringList;
  I: Integer;
  S: string;
  Ok: Boolean;
begin
  L := TStringList.Create;
  try
    L.Sorted := True;
    L.Duplicates := dupIgnore;
    Ok := True;
    for I := 1 to 20000 do
    begin
      S := Fake.Unique.SafeEmail;
      L.Add(S);
      Ok := Ok and ((Pos('@example.com', S) > 0) or (Pos('@example.net', S) > 0) or (Pos('@example.org', S) > 0)) and
        (Only(S, ['a'..'z', '0'..'9', '.', '_', '@']) = S);
    end;
    Check(L.Count = 20000, 'Unique.SafeEmail: 20000 without repeating');
    Check(Ok, 'SafeEmail: reserved domain, ASCII only');
    L.Clear;
    for I := 1 to 27 do L.Add(Fake.Unique.StateAbbr);
    Check(L.Count = 27, 'Unique.StateAbbr: all 27 UFs');
  finally
    L.Free;
  end;
  try
    Fake.Unique.StateAbbr;
    Check(False, 'exhausted Unique raises an error');
  except
    on E: EFaker do Check(Pos('StateAbbr', E.Message) > 0, 'exhausted Unique raises an error');
  end;
  Check(Length(Fake.Unique(True).StateAbbr) = 2, 'Unique(True) starts over');
end;

procedure TestSeed;
var
  A, B: string;

  function Sample: string;
  begin
    Result := Fake.Name + Fake.Cpf + Fake.Unique.SafeEmail + IntToStr(Fake.NumberBetween(1, 1000000)) + Fake.Uuid + Fake.Text(80);
  end;

begin
  Fake.Seed(1234);
  A := Sample;
  Fake.Seed(1234);
  B := Sample;
  Check(A = B, 'The same seed repeats the sequence');
  Fake.Seed(1235);
  Check(Sample <> A, 'Another seed changes the sequence');
end;

procedure TestRanges;
var
  I, Empty, Yes, Low_, High_: Integer;
  N: Int64;
  D: TDateTime;
  C: Currency;
  F: Double;
  Ok, Text_, Dates, Phones, Ceps, Ids: Boolean;
  L: TStringArray;
  S: string;
begin
  Ok := True;
  Text_ := True;
  Dates := True;
  Phones := True;
  Ceps := True;
  Ids := True;
  Empty := 0;
  Yes := 0;
  Low_ := 0;
  High_ := 0;
  for I := 1 to Rounds do
  begin
    N := Fake.NumberBetween(-2, 2);
    Ok := Ok and (N >= -2) and (N <= 2);
    if N = -2 then Inc(Low_);
    if N = 2 then Inc(High_);
    N := Fake.RandomNumber(4, True);
    Ok := Ok and (N >= 1000) and (N <= 9999);
    C := Fake.Price(10, 12.5);
    Ok := Ok and (C >= 10) and (C <= 12.5) and (Frac(C * 100) = 0);
    F := Fake.RandomFloat(1, 0, 1);
    Ok := Ok and (F >= 0) and (F <= 1);
    N := Fake.RandomElement([5, 7]);
    Ok := Ok and ((N = 5) or (N = 7));
    S := Fake.Text(5 + I mod 60);
    Text_ := Text_ and (Length(S) <= 5 + I mod 60) and (Length(S) >= 2) and (S[Length(S)] = '.');
    D := Fake.DateTimeBetween(EncodeDate(2024, 1, 1), EncodeDate(2024, 1, 2));
    Dates := Dates and (D >= EncodeDate(2024, 1, 1)) and (D <= EncodeDate(2024, 1, 2));
    D := Fake.BirthDate(18, 60);
    Dates := Dates and (D <= IncMonth(Date, -18 * 12)) and (D > IncMonth(Date, -61 * 12)) and (Frac(D) = 0);
    Phones := Phones and Fits(Fake.CellPhoneNumber, '(99) 99999-9999') and (Length(Fake.PhoneNumber) >= 14);
    Ceps := Ceps and Fits(Fake.Cep, '99999-999') and Fits(Fake.Cep(False), '99999999');
    S := Fake.Uuid;
    Ids := Ids and Fits(S, 'aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa') and (S[20] in ['8', '9', 'a', 'b']) and (Length(Fake.Ulid) = 26) and
      Fits(Fake.HexColor, '#aaaaaa') and Fits(Fake.Md5, StringOfChar('a', 32));
    if Fake.Optional(0.25).Name = '' then Inc(Empty);
    if Fake.Boolean(10) then Inc(Yes);
  end;
  Check(Ok, 'NumberBetween, RandomNumber, Price, RandomFloat and RandomElement in range');
  Check((Low_ > 0) and (High_ > 0), 'NumberBetween includes both ends');
  Check(Text_, 'Text respects the length');
  Check(Dates, 'DateTimeBetween and BirthDate in range');
  Check(Phones, 'Phones');
  Check(Ceps, 'Cep');
  Check(Ids, 'Uuid v4, Ulid, HexColor and Md5');
  Check((Empty > Rounds * 0.70) and (Empty < Rounds * 0.80), 'Optional(0.25): close to 75% empty');
  Check((Yes > Rounds * 0.07) and (Yes < Rounds * 0.13), 'Boolean(10): close to 10%');
  Check((Fake.Optional(0).Name = '') and (Fake.Optional(1).Name <> ''), 'Optional at both ends');
  Check(Fake.NumberBetween(Low(Int64), High(Int64)) <> Fake.NumberBetween(Low(Int64), High(Int64)), 'NumberBetween over the full Int64 range');
  L := Fake.RandomElements(['a', 'b', 'c', 'd'], 3);
  Check((Length(L) = 3) and (L[0] <> L[1]) and (L[1] <> L[2]) and (L[0] <> L[2]), 'RandomElements without repeating');
  Check(Length(Fake.Shuffle(['a', 'b', 'c'])) = 3, 'Shuffle');
  Check(Fits(Fake.Numerify('AB-####'), 'AB-9999') and (Length(Fake.Bothify) = 5) and (Length(Fake.Lexify('??')) = 2), 'Numerify, Bothify and Lexify');
end;

procedure TestAll;
var
  Loc: string;
  F: TFaker;
  Ok: Boolean;

  procedure Say(const Name, Value: string);
  begin
    if Value = '' then
    begin
      Ok := False;
      WriteLn('       empty: ', Name);
    end;
  end;

begin
  for Loc in TStringArray.Create('pt_BR', 'en_US') do
  begin
    F := Fake(Loc);
    Ok := True;
    Say('Name', F.Name);
    Say('FirstName', F.FirstName(fgFemale));
    Say('LastName', F.LastName);
    Say('Title', F.Title);
    Say('JobTitle', F.JobTitle);
    Say('Email', F.Email);
    Say('FreeEmail', F.FreeEmail);
    Say('CompanyEmail', F.CompanyEmail);
    Say('UserName', F.UserName);
    Say('Password', F.Password);
    Say('DomainName', F.DomainName);
    Say('Url', F.Url);
    Say('Slug', F.Slug);
    Say('Ipv4', F.Ipv4);
    Say('LocalIpv4', F.LocalIpv4);
    Say('Ipv6', F.Ipv6);
    Say('MacAddress', F.MacAddress);
    Say('UserAgent', F.UserAgent);
    Say('PhoneNumber', F.PhoneNumber);
    Say('Postcode', F.Postcode);
    Say('StreetName', F.StreetName);
    Say('BuildingNumber', F.BuildingNumber);
    Say('StreetAddress', F.StreetAddress);
    Say('SecondaryAddress', F.SecondaryAddress);
    Say('Neighborhood', F.Neighborhood);
    Say('City', F.City);
    Say('State', F.State);
    Say('StateAbbr', F.StateAbbr);
    Say('Country', F.Country);
    Say('Address', F.Address);
    Say('Company', F.Company);
    Say('Word', F.Word);
    Say('Words', F.Words);
    Say('Sentence', F.Sentence);
    Say('Sentences', F.Sentences);
    Say('Paragraph', F.Paragraph);
    Say('Paragraphs', F.Paragraphs);
    Say('Date', F.Date);
    Say('Time', F.Time);
    Say('MonthName', F.MonthName);
    Say('DayOfWeek', F.DayOfWeek);
    Say('Timezone', F.Timezone);
    Say('RandomLetter', F.RandomLetter);
    Say('Sha1', F.Sha1);
    Say('Sha256', F.Sha256);
    Say('SafeHexColor', F.SafeHexColor);
    Say('RgbColor', F.RgbColor);
    Say('ColorName', F.ColorName);
    Say('FileExtension', F.FileExtension);
    Say('MimeType', F.MimeType);
    Say('CurrencyCode', F.CurrencyCode);
    Say('RandomElement', F.RandomElement(['x', 'yy']));
    Ok := Ok and (F.Year >= 1970) and (F.RandomDigit <= 9) and (F.RandomDigitNotNull >= 1) and (Abs(F.Latitude) <= 90) and
      (Abs(F.Longitude) <= 180) and (F.DateTime <= Now) and (F.DateTimeThisYear <= Now) and (F.DateTimeThisMonth <= Now);
    Check(Ok, 'All methods in ' + Loc);
    WriteLn('       ', F.Name, ' | ', F.Address, ' | ', F.Company, ' | ', F.PhoneNumber);
  end;
  try
    Fake('xx');
    Check(False, 'Locale without data raises an error');
  except
    on E: EFaker do Check(True, 'Locale without data raises an error');
  end;
end;

type
  TWorker = class(TThread)
  public
    Values: TStringArray;
    Failed: Boolean;
    procedure Execute; override;
  end;

procedure TWorker.Execute;
var
  I: Integer;
begin
  SetLength(Values, 4000);
  try
    for I := 0 to High(Values) do
    begin
      Values[I] := Fake.Unique.UserName;
      if Fake.Sentence = '' then Failed := True;
    end;
  except
    Failed := True;
  end;
end;

procedure TestThreads;
var
  T: array[0..3] of TWorker;
  I: Integer;
  S: string;
  L: TStringList;
  Ok: Boolean;
begin
  for I := 0 to 3 do T[I] := TWorker.Create(False);
  L := TStringList.Create;
  L.Sorted := True;
  L.Duplicates := dupIgnore;
  Ok := True;
  for I := 0 to 3 do
  begin
    T[I].WaitFor;
    Ok := Ok and not T[I].Failed;
    for S in T[I].Values do L.Add(S);
    T[I].Free;
  end;
  Check(Ok and (L.Count = 16000), 'Unique in 4 threads: 16000 without repeating');
  L.Free;
end;

begin
  FakerLocale := 'pt_BR';
  TestDocuments;
  TestUnique;
  TestSeed;
  TestRanges;
  TestAll;
  TestThreads;
  WriteLn(Total, ' checks, ', Fails, ' failure(s)');
  if Fails > 0 then ExitCode := 1;
end.
