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

function Only(const Text: string; const Chars: TSysCharSet): string;
var
  Character: Char;
begin
  Result := '';
  for Character in Text do
    if Character in Chars then Result := Result + Character;
end;

{ official rule: remainder 0 or 1 gives digit 0; otherwise 11 - remainder }
function Digit(const Text: string; const Weights: array of Integer): Char;
var
  I, Sum: Integer;
begin
  Sum := 0;
  for I := 0 to High(Weights) do Sum := Sum + (Ord(Text[I + 1]) - Ord('0')) * Weights[I];
  Sum := Sum mod 11;
  if Sum < 2 then Result := '0' else Result := Chr(Ord('0') + 11 - Sum);
end;

function ValidCpf(const Text: string): Boolean;
begin
  Result := (Length(Text) = 11) and (Digit(Text, [10, 9, 8, 7, 6, 5, 4, 3, 2]) = Text[10]) and
    (Digit(Text, [11, 10, 9, 8, 7, 6, 5, 4, 3, 2]) = Text[11]);
end;

function ValidCnpj(const Text: string): Boolean;
begin
  Result := (Length(Text) = 14) and (Digit(Text, [5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2]) = Text[13]) and
    (Digit(Text, [6, 5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2]) = Text[14]);
end;

{ 9 = digit, A = uppercase letter or digit, a = hexadecimal, the rest literal }
function Fits(const Text, Mask: string): Boolean;
var
  I: Integer;
begin
  Result := Length(Text) = Length(Mask);
  if Result then
    for I := 1 to Length(Text) do
      case Mask[I] of
        '9': Result := Result and (Text[I] in ['0'..'9']);
        'A': Result := Result and (Text[I] in ['0'..'9', 'A'..'Z']);
        'a': Result := Result and (Text[I] in ['0'..'9', 'a'..'f']);
      else
        Result := Result and (Text[I] = Mask[I]);
      end;
end;

procedure TestDocuments;
var
  I: Integer;
  Text: string;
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
    Text := Fake.Cpf;
    Masks := Masks and Fits(Text, '999.999.999-99');
    Cpf := Cpf and ValidCpf(Only(Text, ['0'..'9'])) and ValidCpf(Fake.Cpf(False));
    Text := Fake.Cnpj;
    Masks := Masks and Fits(Text, '99.999.999/9999-99');
    Cnpj := Cnpj and ValidCnpj(Only(Text, ['0'..'9'])) and ValidCnpj(Fake.Cnpj(False));
    Text := Fake.AlphanumericCnpj;
    Masks := Masks and Fits(Text, 'AA.AAA.AAA/AAAA-99');
    Text := Only(Text, ['0'..'9', 'A'..'Z']);
    Alpha := Alpha and ValidCnpj(Text);
    Letters := Letters and (Only(Text, ['A'..'Z']) <> '');
  end;
  Check(Cpf, 'valid Cpf');
  Check(Cnpj, 'valid Cnpj');
  Check(Alpha and Letters, 'AlphanumericCnpj valid, always with a letter');
  Check(Masks, 'CPF and CNPJ masks');
end;

procedure TestUnique;
var
  Lines: TStringList;
  I: Integer;
  Text: string;
  Ok: Boolean;
begin
  Lines := TStringList.Create;
  try
    Lines.Sorted := True;
    Lines.Duplicates := dupIgnore;
    Ok := True;
    for I := 1 to 20000 do
    begin
      Text := Fake.Unique.SafeEmail;
      Lines.Add(Text);
      Ok := Ok and ((Pos('@example.com', Text) > 0) or (Pos('@example.net', Text) > 0) or (Pos('@example.org', Text) > 0)) and
        (Only(Text, ['a'..'z', '0'..'9', '.', '_', '@']) = Text);
    end;
    Check(Lines.Count = 20000, 'Unique.SafeEmail: 20000 without repeating');
    Check(Ok, 'SafeEmail: reserved domain, ASCII only');
    Lines.Clear;
    for I := 1 to 27 do Lines.Add(Fake.Unique.StateAbbr);
    Check(Lines.Count = 27, 'Unique.StateAbbr: all 27 UFs');
  finally
    Lines.Free;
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
  Left, Right: string;

  function Sample: string;
  begin
    Result := Fake.Name + Fake.Cpf + Fake.Unique.SafeEmail + IntToStr(Fake.NumberBetween(1, 1000000)) + Fake.Uuid + Fake.Text(80);
  end;

begin
  Fake.Seed(1234);
  Left := Sample;
  Fake.Seed(1234);
  Right := Sample;
  Check(Left = Right, 'The same seed repeats the sequence');
  Fake.Seed(1235);
  Check(Sample <> Left, 'Another seed changes the sequence');
end;

procedure TestRanges;
var
  I, Empty, Yes, Low_, High_: Integer;
  Count: Int64;
  BirthDate: TDateTime;
  Price: Currency;
  Number: Double;
  Ok, Text_, Dates, Phones, Ceps, Ids: Boolean;
  Items: TStringArray;
  Uuid: string;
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
    Count := Fake.NumberBetween(-2, 2);
    Ok := Ok and (Count >= -2) and (Count <= 2);
    if Count = -2 then Inc(Low_);
    if Count = 2 then Inc(High_);
    Count := Fake.RandomNumber(4, True);
    Ok := Ok and (Count >= 1000) and (Count <= 9999);
    Price := Fake.Price(10, 12.5);
    Ok := Ok and (Price >= 10) and (Price <= 12.5) and (Frac(Price * 100) = 0);
    Number := Fake.RandomFloat(1, 0, 1);
    Ok := Ok and (Number >= 0) and (Number <= 1);
    Count := Fake.RandomElement([5, 7]);
    Ok := Ok and ((Count = 5) or (Count = 7));
    Uuid := Fake.Text(5 + I mod 60);
    Text_ := Text_ and (Length(Uuid) <= 5 + I mod 60) and (Length(Uuid) >= 2) and (Uuid[Length(Uuid)] = '.');
    BirthDate := Fake.DateTimeBetween(EncodeDate(2024, 1, 1), EncodeDate(2024, 1, 2));
    Dates := Dates and (BirthDate >= EncodeDate(2024, 1, 1)) and (BirthDate <= EncodeDate(2024, 1, 2));
    BirthDate := Fake.BirthDate(18, 60);
    Dates := Dates and (BirthDate <= IncMonth(Date, -18 * 12)) and (BirthDate > IncMonth(Date, -61 * 12)) and (Frac(BirthDate) = 0);
    Phones := Phones and Fits(Fake.CellPhoneNumber, '(99) 99999-9999') and (Length(Fake.PhoneNumber) >= 14);
    Ceps := Ceps and Fits(Fake.Cep, '99999-999') and Fits(Fake.Cep(False), '99999999');
    Uuid := Fake.Uuid;
    Ids := Ids and Fits(Uuid, 'aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa') and (Uuid[20] in ['8', '9', 'a', 'b']) and (Length(Fake.Ulid) = 26) and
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
  Items := Fake.RandomElements(['a', 'b', 'c', 'd'], 3);
  Check((Length(Items) = 3) and (Items[0] <> Items[1]) and (Items[1] <> Items[2]) and (Items[0] <> Items[2]), 'RandomElements without repeating');
  Check(Length(Fake.Shuffle(['a', 'b', 'c'])) = 3, 'Shuffle');
  Check(Fits(Fake.Numerify('AB-####'), 'AB-9999') and (Length(Fake.Bothify) = 5) and (Length(Fake.Lexify('??')) = 2), 'Numerify, Bothify and Lexify');
end;

procedure TestAll;
var
  Loc: string;
  Faker: TFaker;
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
    Faker := Fake(Loc);
    Ok := True;
    Say('Name', Faker.Name);
    Say('FirstName', Faker.FirstName(fgFemale));
    Say('LastName', Faker.LastName);
    Say('Title', Faker.Title);
    Say('JobTitle', Faker.JobTitle);
    Say('Email', Faker.Email);
    Say('FreeEmail', Faker.FreeEmail);
    Say('CompanyEmail', Faker.CompanyEmail);
    Say('UserName', Faker.UserName);
    Say('Password', Faker.Password);
    Say('DomainName', Faker.DomainName);
    Say('Url', Faker.Url);
    Say('Slug', Faker.Slug);
    Say('Ipv4', Faker.Ipv4);
    Say('LocalIpv4', Faker.LocalIpv4);
    Say('Ipv6', Faker.Ipv6);
    Say('MacAddress', Faker.MacAddress);
    Say('UserAgent', Faker.UserAgent);
    Say('PhoneNumber', Faker.PhoneNumber);
    Say('Postcode', Faker.Postcode);
    Say('StreetName', Faker.StreetName);
    Say('BuildingNumber', Faker.BuildingNumber);
    Say('StreetAddress', Faker.StreetAddress);
    Say('SecondaryAddress', Faker.SecondaryAddress);
    Say('Neighborhood', Faker.Neighborhood);
    Say('City', Faker.City);
    Say('State', Faker.State);
    Say('StateAbbr', Faker.StateAbbr);
    Say('Country', Faker.Country);
    Say('Address', Faker.Address);
    Say('Company', Faker.Company);
    Say('Word', Faker.Word);
    Say('Words', Faker.Words);
    Say('Sentence', Faker.Sentence);
    Say('Sentences', Faker.Sentences);
    Say('Paragraph', Faker.Paragraph);
    Say('Paragraphs', Faker.Paragraphs);
    Say('Date', Faker.Date);
    Say('Time', Faker.Time);
    Say('MonthName', Faker.MonthName);
    Say('DayOfWeek', Faker.DayOfWeek);
    Say('Timezone', Faker.Timezone);
    Say('RandomLetter', Faker.RandomLetter);
    Say('Sha1', Faker.Sha1);
    Say('Sha256', Faker.Sha256);
    Say('SafeHexColor', Faker.SafeHexColor);
    Say('RgbColor', Faker.RgbColor);
    Say('ColorName', Faker.ColorName);
    Say('FileExtension', Faker.FileExtension);
    Say('MimeType', Faker.MimeType);
    Say('CurrencyCode', Faker.CurrencyCode);
    Say('RandomElement', Faker.RandomElement(['x', 'yy']));
    Ok := Ok and (Faker.Year >= 1970) and (Faker.RandomDigit <= 9) and (Faker.RandomDigitNotNull >= 1) and (Abs(Faker.Latitude) <= 90) and
      (Abs(Faker.Longitude) <= 180) and (Faker.DateTime <= Now) and (Faker.DateTimeThisYear <= Now) and (Faker.DateTimeThisMonth <= Now);
    Check(Ok, 'All methods in ' + Loc);
    WriteLn('       ', Faker.Name, ' | ', Faker.Address, ' | ', Faker.Company, ' | ', Faker.PhoneNumber);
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
  Workers: array[0..3] of TWorker;
  I: Integer;
  Item: string;
  Lines: TStringList;
  Ok: Boolean;
begin
  for I := 0 to 3 do Workers[I] := TWorker.Create(False);
  Lines := TStringList.Create;
  Lines.Sorted := True;
  Lines.Duplicates := dupIgnore;
  Ok := True;
  for I := 0 to 3 do
  begin
    Workers[I].WaitFor;
    Ok := Ok and not Workers[I].Failed;
    for Item in Workers[I].Values do Lines.Add(Item);
    Workers[I].Free;
  end;
  Check(Ok and (Lines.Count = 16000), 'Unique in 4 threads: 16000 without repeating');
  Lines.Free;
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
