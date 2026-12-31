{ Implementation of the fluent builders (Rule, Password). Included by Clermont.Validation }

function NumText(Number: Double): string;
begin
  Result := ConstToStrings([Number])[0];
end;

function QuoteList(const Items: array of string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(Items) do
  begin
    if I > 0 then Result := Result + ',';
    Result := Result + QuoteParam(Items[I]);
  end;
end;

{ TDatabaseRule }

function TDatabaseRule.Add(const Column, Value: string): TDatabaseRule;
begin
  Result := Self;
  Result.FWheres := FWheres + ',' + QuoteParam(Column) + ',' + QuoteParam(Value);
end;

function TDatabaseRule.Ignore(Id: Int64; const IdColumn: string): TDatabaseRule;
begin
  if Id = 0 then Exit(Self);
  Result := Ignore(IntToStr(Id), IdColumn);
end;

function TDatabaseRule.Ignore(const Id: string; const IdColumn: string): TDatabaseRule;
begin
  if FKind <> 'unique' then Bad('Ignore only exists on Rule.Unique');
  Result := Self;
  if (Id = '') or (Id = '0') then Exit;
  Result.FIgnore := OpMark + Id;
  Result.FIdColumn := IdColumn;
end;

function TDatabaseRule.Where(const Column, Value: string): TDatabaseRule;
begin
  Result := Add(Column, OpMark + '=' + Value);
end;

function TDatabaseRule.Where(const Column: string; Value: Int64): TDatabaseRule;
begin
  Result := Where(Column, IntToStr(Value));
end;

function TDatabaseRule.Where(const Column: string; Value: Boolean): TDatabaseRule;
begin
  if Value then Result := Where(Column, '1') else Result := Where(Column, '0');
end;

function TDatabaseRule.WhereNot(const Column, Value: string): TDatabaseRule;
begin
  Result := Add(Column, OpMark + '!' + Value);
end;

function TDatabaseRule.WhereNot(const Column: string; Value: Int64): TDatabaseRule;
begin
  Result := WhereNot(Column, IntToStr(Value));
end;

function TDatabaseRule.WhereNull(const Column: string): TDatabaseRule;
begin
  Result := Add(Column, 'NULL');
end;

function TDatabaseRule.WhereNotNull(const Column: string): TDatabaseRule;
begin
  Result := Add(Column, 'NOT_NULL');
end;

function JoinValues(const Values: array of const): string;
var
  Items: TStringArray;
  Item: string;
begin
  if Length(Values) = 0 then Bad('WhereIn with an empty list');
  Items := ConstToStrings(Values);
  for Item in Items do
    if Pos(ListMark, Item) > 0 then Bad('WhereIn: value has a control character');
  Result := string.Join(ListMark, Items);
end;

function TDatabaseRule.WhereIn(const Column: string; const Values: array of const): TDatabaseRule;
begin
  Result := Add(Column, OpMark + 'I' + JoinValues(Values));
end;

function TDatabaseRule.WhereNotIn(const Column: string; const Values: array of const): TDatabaseRule;
begin
  Result := Add(Column, OpMark + 'O' + JoinValues(Values));
end;

function TDatabaseRule.WithoutTrashed(const Column: string): TDatabaseRule;
begin
  Result := WhereNull(Column);
end;

function TDatabaseRule.OnlyTrashed(const Column: string): TDatabaseRule;
begin
  Result := WhereNotNull(Column);
end;

class operator TDatabaseRule.:= (const DatabaseRule: TDatabaseRule): string;
begin
  Result := DatabaseRule.FKind + ':' + QuoteParam(DatabaseRule.FTable) + ',';
  if DatabaseRule.FColumn = '' then Result := Result + 'NULL' else Result := Result + QuoteParam(DatabaseRule.FColumn);
  if DatabaseRule.FKind = 'unique' then
  begin
    if DatabaseRule.FIgnore = '' then Result := Result + ',NULL,"id"'
    else Result := Result + ',' + QuoteParam(DatabaseRule.FIgnore) + ',' + QuoteParam(DatabaseRule.FIdColumn);
  end;
  Result := Result + DatabaseRule.FWheres;
end;

class operator TDatabaseRule.+ (const Text: string; const DatabaseRule: TDatabaseRule): string;
var
  Content: string;
begin
  Content := DatabaseRule;
  Result := Text + Content;
end;

class operator TDatabaseRule.+ (const DatabaseRule: TDatabaseRule; const Text: string): string;
var
  Content: string;
begin
  Content := DatabaseRule;
  Result := Content + Text;
end;

{ TFluentRule }

function TFluentRule.Add(const Name: string): TFluentRule;
begin
  if FText = '' then Result.FText := Name else Result.FText := FText + '|' + Name;
end;

function TFluentRule.AddNumber(const Name: string; Number: Double): TFluentRule;
begin
  Result := Add(Name + ':' + NumText(Number));
end;

function TFluentRule.AddList(const Name: string; const Items: array of string): TFluentRule;
begin
  Result := Add(Name + ':' + QuoteList(Items));
end;

function TFluentRule.Min(Number: Double): TFluentRule;
begin
  Result := AddNumber('min', Number);
end;

function TFluentRule.Max(Number: Double): TFluentRule;
begin
  Result := AddNumber('max', Number);
end;

function TFluentRule.Between(Lowest, Highest: Double): TFluentRule;
begin
  Result := Add('between:' + NumText(Lowest) + ',' + NumText(Highest));
end;

function TFluentRule.Exactly(Number: Double): TFluentRule;
begin
  Result := AddNumber('size', Number);
end;

function AsciiArg(const Name: string; Ascii: Boolean): string;
begin
  if Ascii then Result := Name + ':ascii' else Result := Name;
end;

function TFluentRule.Alpha(OnlyAscii: Boolean): TFluentRule;
begin
  Result := Add(AsciiArg('alpha', OnlyAscii));
end;

function TFluentRule.AlphaDash(OnlyAscii: Boolean): TFluentRule;
begin
  Result := Add(AsciiArg('alpha_dash', OnlyAscii));
end;

function TFluentRule.AlphaNumeric(OnlyAscii: Boolean): TFluentRule;
begin
  Result := Add(AsciiArg('alpha_num', OnlyAscii));
end;

function TFluentRule.Ascii: TFluentRule;
begin
  Result := Add('ascii');
end;

function TFluentRule.Lowercase: TFluentRule;
begin
  Result := Add('lowercase');
end;

function TFluentRule.Uppercase: TFluentRule;
begin
  Result := Add('uppercase');
end;

function TFluentRule.StartsWith(const Items: array of string): TFluentRule;
begin
  Result := AddList('starts_with', Items);
end;

function TFluentRule.EndsWith(const Items: array of string): TFluentRule;
begin
  Result := AddList('ends_with', Items);
end;

function TFluentRule.DoesntStartWith(const Items: array of string): TFluentRule;
begin
  Result := AddList('doesnt_start_with', Items);
end;

function TFluentRule.DoesntEndWith(const Items: array of string): TFluentRule;
begin
  Result := AddList('doesnt_end_with', Items);
end;

function TFluentRule.Decimal(AMin: Integer; AMax: Integer): TFluentRule;
begin
  if AMax < 0 then Result := Add('decimal:' + IntToStr(AMin))
  else Result := Add('decimal:' + IntToStr(AMin) + ',' + IntToStr(AMax));
end;

function TFluentRule.Digits(Value: Integer): TFluentRule;
begin
  Result := Add('digits:' + IntToStr(Value));
end;

function TFluentRule.DigitsBetween(Lowest, Highest: Integer): TFluentRule;
begin
  Result := Add('digits_between:' + IntToStr(Lowest) + ',' + IntToStr(Highest));
end;

function TFluentRule.MultipleOf(Number: Double): TFluentRule;
begin
  Result := AddNumber('multiple_of', Number);
end;

function TFluentRule.GreaterThan(const Field: string): TFluentRule;
begin
  Result := Add('gt:' + QuoteParam(Field));
end;

function TFluentRule.GreaterThanOrEqualTo(const Field: string): TFluentRule;
begin
  Result := Add('gte:' + QuoteParam(Field));
end;

function TFluentRule.LessThan(const Field: string): TFluentRule;
begin
  Result := Add('lt:' + QuoteParam(Field));
end;

function TFluentRule.LessThanOrEqualTo(const Field: string): TFluentRule;
begin
  Result := Add('lte:' + QuoteParam(Field));
end;

function TFluentRule.Same(const Field: string): TFluentRule;
begin
  Result := Add('same:' + QuoteParam(Field));
end;

function TFluentRule.Different(const Field: string): TFluentRule;
begin
  Result := Add('different:' + QuoteParam(Field));
end;

function DateText(Moment: TDateTime): string;
begin
  Result := FormatDateTime('yyyy"-"mm"-"dd hh":"nn":"ss', Moment);
end;

function TFluentRule.After(const Text: string): TFluentRule;
begin
  Result := Add('after:' + QuoteParam(Text));
end;

function TFluentRule.After(Moment: TDateTime): TFluentRule;
begin
  Result := After(DateText(Moment));
end;

function TFluentRule.AfterOrEqual(const Text: string): TFluentRule;
begin
  Result := Add('after_or_equal:' + QuoteParam(Text));
end;

function TFluentRule.AfterOrEqual(Moment: TDateTime): TFluentRule;
begin
  Result := AfterOrEqual(DateText(Moment));
end;

function TFluentRule.Before(const Text: string): TFluentRule;
begin
  Result := Add('before:' + QuoteParam(Text));
end;

function TFluentRule.Before(Moment: TDateTime): TFluentRule;
begin
  Result := Before(DateText(Moment));
end;

function TFluentRule.BeforeOrEqual(const Text: string): TFluentRule;
begin
  Result := Add('before_or_equal:' + QuoteParam(Text));
end;

function TFluentRule.BeforeOrEqual(Moment: TDateTime): TFluentRule;
begin
  Result := BeforeOrEqual(DateText(Moment));
end;

function TFluentRule.AfterToday: TFluentRule;
begin
  Result := Add('after:today');
end;

function TFluentRule.TodayOrAfter: TFluentRule;
begin
  Result := Add('after_or_equal:today');
end;

function TFluentRule.BeforeToday: TFluentRule;
begin
  Result := Add('before:today');
end;

function TFluentRule.TodayOrBefore: TFluentRule;
begin
  Result := Add('before_or_equal:today');
end;

function TFluentRule.Past: TFluentRule;
begin
  Result := Add('before:now');
end;

function TFluentRule.Future: TFluentRule;
begin
  Result := Add('after:now');
end;

class operator TFluentRule.:= (const FluentRule: TFluentRule): string;
begin
  Result := FluentRule.FText;
end;

class operator TFluentRule.+ (const Text: string; const FluentRule: TFluentRule): string;
begin
  Result := Text + FluentRule.FText;
end;

class operator TFluentRule.+ (const FluentRule: TFluentRule; const Text: string): string;
begin
  Result := FluentRule.FText + Text;
end;

{ TDimensionsRule }

function TDimensionsRule.Add(const Name: string; Number: Double): TDimensionsRule;
begin
  if FText = '' then Result.FText := 'dimensions:' + Name + '=' + NumText(Number)
  else Result.FText := FText + ',' + Name + '=' + NumText(Number);
end;

function TDimensionsRule.Width(Value: Integer): TDimensionsRule;
begin
  Result := Add('width', Value);
end;

function TDimensionsRule.Height(Value: Integer): TDimensionsRule;
begin
  Result := Add('height', Value);
end;

function TDimensionsRule.MinWidth(Value: Integer): TDimensionsRule;
begin
  Result := Add('min_width', Value);
end;

function TDimensionsRule.MinHeight(Value: Integer): TDimensionsRule;
begin
  Result := Add('min_height', Value);
end;

function TDimensionsRule.MaxWidth(Value: Integer): TDimensionsRule;
begin
  Result := Add('max_width', Value);
end;

function TDimensionsRule.MaxHeight(Value: Integer): TDimensionsRule;
begin
  Result := Add('max_height', Value);
end;

function TDimensionsRule.Ratio(Number: Double): TDimensionsRule;
begin
  Result := Add('ratio', Number);
end;

function TDimensionsRule.MinRatio(Number: Double): TDimensionsRule;
begin
  Result := Add('min_ratio', Number);
end;

function TDimensionsRule.MaxRatio(Number: Double): TDimensionsRule;
begin
  Result := Add('max_ratio', Number);
end;

function TDimensionsRule.RatioBetween(Lowest, Highest: Double): TDimensionsRule;
begin
  Result := MinRatio(Lowest).MaxRatio(Highest);
end;

class operator TDimensionsRule.:= (const Rule: TDimensionsRule): string;
begin
  Result := Rule.FText;
end;

class operator TDimensionsRule.+ (const Text: string; const Rule: TDimensionsRule): string;
begin
  Result := Text + Rule.FText;
end;

class operator TDimensionsRule.+ (const Rule: TDimensionsRule; const Text: string): string;
begin
  Result := Rule.FText + Text;
end;

{ TEnumRule }

function TEnumRule.Only(const Items: array of Integer): TEnumRule;
var
  I: Integer;
begin
  Result := Self;
  Result.FOnly := nil;
  SetLength(Result.FOnly, Length(Items));
  for I := 0 to High(Items) do Result.FOnly[I] := Items[I];
end;

function TEnumRule.AllExcept(const Items: array of Integer): TEnumRule;
var
  I: Integer;
begin
  Result := Self;
  Result.FExcept := nil;
  SetLength(Result.FExcept, Length(Items));
  for I := 0 to High(Items) do Result.FExcept[I] := Items[I];
end;

function TEnumRule.Text: string;
var
  Data: PTypeData;
  I: Integer;

  function Listed(const Numbers: array of Integer): Boolean;
  var
    K: Integer;
  begin
    for K := 0 to High(Numbers) do
      if Numbers[K] = I then Exit(True);
    Result := False;
  end;

begin
  Data := GetTypeData(FInfo);
  Result := '';
  for I := Data^.MinValue to Data^.MaxValue do
  begin
    if ((FOnly <> nil) and not Listed(FOnly)) or Listed(FExcept) then Continue;
    if Result <> '' then Result := Result + ',';
    Result := Result + GetEnumName(FInfo, I);
  end;
  if Result = '' then Bad('Rule.Enum has no accepted values');
  Result := 'enum:' + Result;
end;

class operator TEnumRule.:= (const EnumRule: TEnumRule): string;
begin
  Result := EnumRule.Text;
end;

class operator TEnumRule.+ (const Value: string; const EnumRule: TEnumRule): string;
begin
  Result := Value + EnumRule.Text;
end;

class operator TEnumRule.+ (const EnumRule: TEnumRule; const Value: string): string;
begin
  Result := EnumRule.Text + Value;
end;

{ TPasswordRule }

function TPasswordRule.Add(const Option: string): TPasswordRule;
begin
  Result := Self;
  if FOptions = '' then Result.FOptions := Option else Result.FOptions := FOptions + ',' + Option;
end;

function TPasswordRule.Max(Value: Integer): TPasswordRule;
begin
  Result := Self;
  Result.FMax := Value;
end;

function TPasswordRule.Letters: TPasswordRule;
begin
  Result := Add('letters');
end;

function TPasswordRule.MixedCase: TPasswordRule;
begin
  Result := Add('mixed');
end;

function TPasswordRule.Numbers: TPasswordRule;
begin
  Result := Add('numbers');
end;

function TPasswordRule.Symbols: TPasswordRule;
begin
  Result := Add('symbols');
end;

function TPasswordRule.Uncompromised(Threshold: Integer): TPasswordRule;
begin
  Result := Add('uncompromised=' + IntToStr(Threshold));
end;

function TPasswordRule.Text: string;
begin
  Result := 'string|min:' + IntToStr(FMin);
  if FMax > 0 then Result := Result + '|max:' + IntToStr(FMax);
  if FOptions <> '' then Result := Result + '|password:' + FOptions;
end;

class operator TPasswordRule.:= (const PasswordRule: TPasswordRule): string;
begin
  Result := PasswordRule.Text;
end;

class operator TPasswordRule.+ (const Value: string; const PasswordRule: TPasswordRule): string;
begin
  Result := Value + PasswordRule.Text;
end;

class operator TPasswordRule.+ (const PasswordRule: TPasswordRule; const Value: string): string;
begin
  Result := PasswordRule.Text + Value;
end;

{ TFileRule }

function Kilobytes(const Size: string): string;
var
  Text: string;
  Number: Extended;
  Code: Integer;
  Scale: Double;
begin
  Text := LowerCase(Trim(Size));
  case Copy(Text, Length(Text) - 1, 2) of
    'kb': Scale := 1;
    'mb': Scale := 1000;
    'gb': Scale := 1000000;
    'tb': Scale := 1000000000;
  else
    Bad('File size without a unit (kb, mb, gb, tb): ' + Size);
  end;
  Val(Trim(Copy(Text, 1, Length(Text) - 2)), Number, Code);
  if Code <> 0 then Bad('Invalid file size: ' + Size);
  Result := IntToStr(Round(Number * Scale));
end;

function TFileRule.Add(const Content: string): TFileRule;
begin
  Result := Self;
  Result.FText := FText + '|' + Content;
end;

function TFileRule.Min(Kb: Integer): TFileRule;
begin
  Result := Self;
  Result.FMin := IntToStr(Kb);
end;

function TFileRule.Min(const Size: string): TFileRule;
begin
  Result := Self;
  Result.FMin := Kilobytes(Size);
end;

function TFileRule.Max(Kb: Integer): TFileRule;
begin
  Result := Self;
  Result.FMax := IntToStr(Kb);
end;

function TFileRule.Max(const Size: string): TFileRule;
begin
  Result := Self;
  Result.FMax := Kilobytes(Size);
end;

function TFileRule.Extensions(const List: array of string): TFileRule;
begin
  Result := Add('extensions:' + QuoteList(List));
end;

function TFileRule.Encoding(const Name: string): TFileRule;
begin
  Result := Add('encoding:' + QuoteParam(Name));
end;

function TFileRule.Dimensions(const Rule: TDimensionsRule): TFileRule;
begin
  Result := Add(Rule.FText);
end;

function TFileRule.Text: string;
begin
  Result := FText;
  if (FMin <> '') and (FMin = FMax) then Result := Result + '|size:' + FMin
  else if (FMin <> '') and (FMax <> '') then Result := Result + '|between:' + FMin + ',' + FMax
  else if FMin <> '' then Result := Result + '|min:' + FMin
  else if FMax <> '' then Result := Result + '|max:' + FMax;
end;

class operator TFileRule.:= (const FileRule: TFileRule): string;
begin
  Result := FileRule.Text;
end;

class operator TFileRule.+ (const Value: string; const FileRule: TFileRule): string;
begin
  Result := Value + FileRule.Text;
end;

class operator TFileRule.+ (const FileRule: TFileRule; const Value: string): string;
begin
  Result := FileRule.Text + Value;
end;

{ TEmailRule }

function TEmailRule.Add(const Mode: string): TEmailRule;
begin
  if FModes = '' then Result.FModes := ':' + Mode else Result.FModes := FModes + ',' + Mode;
end;

function TEmailRule.RfcCompliant(AStrict: Boolean): TEmailRule;
begin
  if AStrict then Result := Add('strict') else Result := Add('rfc');
end;

function TEmailRule.Strict: TEmailRule;
begin
  Result := Add('strict');
end;

function TEmailRule.ValidateMxRecord: TEmailRule;
begin
  Result := Add('dns');
end;

function TEmailRule.WithNativeValidation: TEmailRule;
begin
  Result := Add('filter');
end;

class operator TEmailRule.:= (const EmailRule: TEmailRule): string;
begin
  Result := 'email' + EmailRule.FModes;
end;

class operator TEmailRule.+ (const Text: string; const EmailRule: TEmailRule): string;
begin
  Result := Text + 'email' + EmailRule.FModes;
end;

class operator TEmailRule.+ (const EmailRule: TEmailRule; const Text: string): string;
begin
  Result := 'email' + EmailRule.FModes + Text;
end;

{ Rule }

class function Rule.Unique(const Table: string; const Column: string): TDatabaseRule;
begin
  Result := Default(TDatabaseRule);
  Result.FKind := 'unique';
  Result.FTable := Table;
  Result.FColumn := Column;
end;

class function Rule.Exists(const Table: string; const Column: string): TDatabaseRule;
begin
  Result := Default(TDatabaseRule);
  Result.FKind := 'exists';
  Result.FTable := Table;
  Result.FColumn := Column;
end;

class function Rule.InList(const Values: array of const): string;
begin
  Result := 'in:' + QuoteList(ConstToStrings(Values));
end;

class function Rule.NotInList(const Values: array of const): string;
begin
  Result := 'not_in:' + QuoteList(ConstToStrings(Values));
end;

class function Rule.Contains(const Values: array of const): string;
begin
  Result := 'contains:' + QuoteList(ConstToStrings(Values));
end;

class function Rule.DoesntContain(const Values: array of const): string;
begin
  Result := 'doesnt_contain:' + QuoteList(ConstToStrings(Values));
end;

class function Rule.ArrayKeys(const Keys: array of string): string;
begin
  Result := 'array_keys:' + QuoteList(Keys);
end;

class function Rule.RequiredArrayKeys(const Keys: array of string): string;
begin
  Result := 'required_array_keys:' + QuoteList(Keys);
end;

class function Rule.When(Condition: Boolean; const Rules: string; const ElseRules: string): string;
begin
  if Condition then Result := Rules else Result := ElseRules;
end;

class function Rule.RequiredIf(Condition: Boolean): string;
begin
  Result := When(Condition, 'required');
end;

class function Rule.RequiredUnless(Condition: Boolean): string;
begin
  Result := When(not Condition, 'required');
end;

class function Rule.ExcludeIf(Condition: Boolean): string;
begin
  Result := When(Condition, 'exclude');
end;

class function Rule.ExcludeUnless(Condition: Boolean): string;
begin
  Result := When(not Condition, 'exclude');
end;

class function Rule.ProhibitedIf(Condition: Boolean): string;
begin
  Result := When(Condition, 'prohibited');
end;

class function Rule.ProhibitedUnless(Condition: Boolean): string;
begin
  Result := When(not Condition, 'prohibited');
end;

class function Rule.AnyOf(const Rules: array of string): string;
begin
  Result := 'any_of:' + QuoteList(Rules);
end;

class function Rule.Regex(const Pattern: string): string;
begin
  Result := 'regex:' + Pattern;
end;

class function Rule.NotRegex(const Pattern: string): string;
begin
  Result := 'not_regex:' + Pattern;
end;

class function Rule.Enum(Info: PTypeInfo): TEnumRule;
begin
  if (Info = nil) or (Info^.Kind <> tkEnumeration) then Bad('Rule.Enum expects the TypeInfo of an enumeration');
  Result := Default(TEnumRule);
  Result.FInfo := Info;
end;

class function Rule.Dimensions: TDimensionsRule;
begin
  Result.FText := '';
end;

class function Rule.Str: TFluentRule;
begin
  Result.FText := 'string';
end;

class function Rule.Numeric(Strict: Boolean): TFluentRule;
begin
  if Strict then Result.FText := 'numeric:strict' else Result.FText := 'numeric';
end;

class function Rule.Int(Strict: Boolean): TFluentRule;
begin
  if Strict then Result.FText := 'integer:strict' else Result.FText := 'integer';
end;

class function Rule.List: TFluentRule;
begin
  Result.FText := 'list';
end;

class function Rule.Date(const Format: string): TFluentRule;
begin
  if Format = '' then Result.FText := 'date' else Result.FText := 'date_format:' + QuoteParam(Format);
end;

class function Rule.Email: TEmailRule;
begin
  Result.FModes := '';
end;

class function Rule.AnyFile: TFileRule;
begin
  Result := Default(TFileRule);
  Result.FText := 'file';
end;

class function Rule.FileTypes(const Types: array of string): TFileRule;
var
  Mimes, Exts: TStringArray;
  I: Integer;
begin
  Mimes := nil;
  Exts := nil;
  for I := 0 to High(Types) do
    if Pos('/', Types[I]) > 0 then
    begin
      SetLength(Mimes, Length(Mimes) + 1);
      Mimes[High(Mimes)] := Types[I];
    end
    else
    begin
      SetLength(Exts, Length(Exts) + 1);
      Exts[High(Exts)] := Types[I];
    end;
  Result := AnyFile;
  if Mimes <> nil then Result := Result.Add('mimetypes:' + QuoteList(Mimes));
  if Exts <> nil then Result := Result.Add('mimes:' + QuoteList(Exts));
end;

class function Rule.Image(AllowSvg: Boolean): TFileRule;
begin
  Result := AnyFile;
  if AllowSvg then Result := Result.Add('image:allow_svg') else Result := Result.Add('image');
end;

class function Rule.Use(Obj: TRule): string;
begin
  if Obj.FSerial = 0 then
  begin
    Obj.FSerial := InterlockedIncrement64(NextSerial);
    Obj.FAfter := LiveRules;
    if LiveRules <> nil then LiveRules.FPrior := Obj;
    LiveRules := Obj;
  end;
  Result := '@rule:' + IntToStr(Obj.FSerial);
end;

class function Rule.All(const Rules: array of string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(Rules) do
  begin
    if Rules[I] = '' then Continue;
    if Result <> '' then Result := Result + '|';
    Result := Result + Rules[I];
  end;
end;

{ Password }

class function Password.Min(Size: Integer): TPasswordRule;
begin
  Result := Default(TPasswordRule);
  if Size < 1 then Size := 1;
  Result.FMin := Size;
end;

class procedure Password.SetDefaults(const PasswordRule: TPasswordRule);
begin
  DefaultPassword := PasswordRule.Text;
end;

class function Password.Defaults: string;
begin
  if DefaultPassword = '' then Result := 'string|min:8' else Result := DefaultPassword;
end;
