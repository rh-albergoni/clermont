{ Implementation of the fluent builders (Rule, Password). Included by Clermont.Validation }

function NumText(V: Double): string;
begin
  Result := ConstToStrings([V])[0];
end;

function QuoteList(const V: array of string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(V) do
  begin
    if I > 0 then Result := Result + ',';
    Result := Result + QuoteParam(V[I]);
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
  L: TStringArray;
  S: string;
begin
  if Length(Values) = 0 then Bad('WhereIn with an empty list');
  L := ConstToStrings(Values);
  for S in L do
    if Pos(ListMark, S) > 0 then Bad('WhereIn: value has a control character');
  Result := string.Join(ListMark, L);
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

class operator TDatabaseRule.:= (const R: TDatabaseRule): string;
begin
  Result := R.FKind + ':' + QuoteParam(R.FTable) + ',';
  if R.FColumn = '' then Result := Result + 'NULL' else Result := Result + QuoteParam(R.FColumn);
  if R.FKind = 'unique' then
  begin
    if R.FIgnore = '' then Result := Result + ',NULL,"id"'
    else Result := Result + ',' + QuoteParam(R.FIgnore) + ',' + QuoteParam(R.FIdColumn);
  end;
  Result := Result + R.FWheres;
end;

class operator TDatabaseRule.+ (const A: string; const R: TDatabaseRule): string;
var
  S: string;
begin
  S := R;
  Result := A + S;
end;

class operator TDatabaseRule.+ (const R: TDatabaseRule; const A: string): string;
var
  S: string;
begin
  S := R;
  Result := S + A;
end;

{ TFluentRule }

function TFluentRule.Add(const Name: string): TFluentRule;
begin
  if FText = '' then Result.FText := Name else Result.FText := FText + '|' + Name;
end;

function TFluentRule.AddNumber(const Name: string; V: Double): TFluentRule;
begin
  Result := Add(Name + ':' + NumText(V));
end;

function TFluentRule.AddList(const Name: string; const V: array of string): TFluentRule;
begin
  Result := Add(Name + ':' + QuoteList(V));
end;

function TFluentRule.Min(V: Double): TFluentRule;
begin
  Result := AddNumber('min', V);
end;

function TFluentRule.Max(V: Double): TFluentRule;
begin
  Result := AddNumber('max', V);
end;

function TFluentRule.Between(A, B: Double): TFluentRule;
begin
  Result := Add('between:' + NumText(A) + ',' + NumText(B));
end;

function TFluentRule.Exactly(V: Double): TFluentRule;
begin
  Result := AddNumber('size', V);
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

function TFluentRule.StartsWith(const V: array of string): TFluentRule;
begin
  Result := AddList('starts_with', V);
end;

function TFluentRule.EndsWith(const V: array of string): TFluentRule;
begin
  Result := AddList('ends_with', V);
end;

function TFluentRule.DoesntStartWith(const V: array of string): TFluentRule;
begin
  Result := AddList('doesnt_start_with', V);
end;

function TFluentRule.DoesntEndWith(const V: array of string): TFluentRule;
begin
  Result := AddList('doesnt_end_with', V);
end;

function TFluentRule.Decimal(AMin: Integer; AMax: Integer): TFluentRule;
begin
  if AMax < 0 then Result := Add('decimal:' + IntToStr(AMin))
  else Result := Add('decimal:' + IntToStr(AMin) + ',' + IntToStr(AMax));
end;

function TFluentRule.Digits(V: Integer): TFluentRule;
begin
  Result := Add('digits:' + IntToStr(V));
end;

function TFluentRule.DigitsBetween(A, B: Integer): TFluentRule;
begin
  Result := Add('digits_between:' + IntToStr(A) + ',' + IntToStr(B));
end;

function TFluentRule.MultipleOf(V: Double): TFluentRule;
begin
  Result := AddNumber('multiple_of', V);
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

function DateText(D: TDateTime): string;
begin
  Result := FormatDateTime('yyyy"-"mm"-"dd hh":"nn":"ss', D);
end;

function TFluentRule.After(const D: string): TFluentRule;
begin
  Result := Add('after:' + QuoteParam(D));
end;

function TFluentRule.After(D: TDateTime): TFluentRule;
begin
  Result := After(DateText(D));
end;

function TFluentRule.AfterOrEqual(const D: string): TFluentRule;
begin
  Result := Add('after_or_equal:' + QuoteParam(D));
end;

function TFluentRule.AfterOrEqual(D: TDateTime): TFluentRule;
begin
  Result := AfterOrEqual(DateText(D));
end;

function TFluentRule.Before(const D: string): TFluentRule;
begin
  Result := Add('before:' + QuoteParam(D));
end;

function TFluentRule.Before(D: TDateTime): TFluentRule;
begin
  Result := Before(DateText(D));
end;

function TFluentRule.BeforeOrEqual(const D: string): TFluentRule;
begin
  Result := Add('before_or_equal:' + QuoteParam(D));
end;

function TFluentRule.BeforeOrEqual(D: TDateTime): TFluentRule;
begin
  Result := BeforeOrEqual(DateText(D));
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

class operator TFluentRule.:= (const R: TFluentRule): string;
begin
  Result := R.FText;
end;

class operator TFluentRule.+ (const A: string; const R: TFluentRule): string;
begin
  Result := A + R.FText;
end;

class operator TFluentRule.+ (const R: TFluentRule; const A: string): string;
begin
  Result := R.FText + A;
end;

{ TDimensionsRule }

function TDimensionsRule.Add(const Name: string; V: Double): TDimensionsRule;
begin
  if FText = '' then Result.FText := 'dimensions:' + Name + '=' + NumText(V)
  else Result.FText := FText + ',' + Name + '=' + NumText(V);
end;

function TDimensionsRule.Width(V: Integer): TDimensionsRule;
begin
  Result := Add('width', V);
end;

function TDimensionsRule.Height(V: Integer): TDimensionsRule;
begin
  Result := Add('height', V);
end;

function TDimensionsRule.MinWidth(V: Integer): TDimensionsRule;
begin
  Result := Add('min_width', V);
end;

function TDimensionsRule.MinHeight(V: Integer): TDimensionsRule;
begin
  Result := Add('min_height', V);
end;

function TDimensionsRule.MaxWidth(V: Integer): TDimensionsRule;
begin
  Result := Add('max_width', V);
end;

function TDimensionsRule.MaxHeight(V: Integer): TDimensionsRule;
begin
  Result := Add('max_height', V);
end;

function TDimensionsRule.Ratio(V: Double): TDimensionsRule;
begin
  Result := Add('ratio', V);
end;

function TDimensionsRule.MinRatio(V: Double): TDimensionsRule;
begin
  Result := Add('min_ratio', V);
end;

function TDimensionsRule.MaxRatio(V: Double): TDimensionsRule;
begin
  Result := Add('max_ratio', V);
end;

function TDimensionsRule.RatioBetween(A, B: Double): TDimensionsRule;
begin
  Result := MinRatio(A).MaxRatio(B);
end;

class operator TDimensionsRule.:= (const R: TDimensionsRule): string;
begin
  Result := R.FText;
end;

class operator TDimensionsRule.+ (const A: string; const R: TDimensionsRule): string;
begin
  Result := A + R.FText;
end;

class operator TDimensionsRule.+ (const R: TDimensionsRule; const A: string): string;
begin
  Result := R.FText + A;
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
  D: PTypeData;
  I: Integer;

  function Listed(const L: array of Integer): Boolean;
  var
    K: Integer;
  begin
    for K := 0 to High(L) do
      if L[K] = I then Exit(True);
    Result := False;
  end;

begin
  D := GetTypeData(FInfo);
  Result := '';
  for I := D^.MinValue to D^.MaxValue do
  begin
    if ((FOnly <> nil) and not Listed(FOnly)) or Listed(FExcept) then Continue;
    if Result <> '' then Result := Result + ',';
    Result := Result + GetEnumName(FInfo, I);
  end;
  if Result = '' then Bad('Rule.Enum has no accepted values');
  Result := 'enum:' + Result;
end;

class operator TEnumRule.:= (const R: TEnumRule): string;
begin
  Result := R.Text;
end;

class operator TEnumRule.+ (const A: string; const R: TEnumRule): string;
begin
  Result := A + R.Text;
end;

class operator TEnumRule.+ (const R: TEnumRule; const A: string): string;
begin
  Result := R.Text + A;
end;

{ TPasswordRule }

function TPasswordRule.Add(const Option: string): TPasswordRule;
begin
  Result := Self;
  if FOptions = '' then Result.FOptions := Option else Result.FOptions := FOptions + ',' + Option;
end;

function TPasswordRule.Max(V: Integer): TPasswordRule;
begin
  Result := Self;
  Result.FMax := V;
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

class operator TPasswordRule.:= (const R: TPasswordRule): string;
begin
  Result := R.Text;
end;

class operator TPasswordRule.+ (const A: string; const R: TPasswordRule): string;
begin
  Result := A + R.Text;
end;

class operator TPasswordRule.+ (const R: TPasswordRule; const A: string): string;
begin
  Result := R.Text + A;
end;

{ TFileRule }

function Kilobytes(const Size: string): string;
var
  S: string;
  V: Extended;
  Code: Integer;
  Scale: Double;
begin
  S := LowerCase(Trim(Size));
  case Copy(S, Length(S) - 1, 2) of
    'kb': Scale := 1;
    'mb': Scale := 1000;
    'gb': Scale := 1000000;
    'tb': Scale := 1000000000;
  else
    Bad('File size without a unit (kb, mb, gb, tb): ' + Size);
  end;
  Val(Trim(Copy(S, 1, Length(S) - 2)), V, Code);
  if Code <> 0 then Bad('Invalid file size: ' + Size);
  Result := IntToStr(Round(V * Scale));
end;

function TFileRule.Add(const S: string): TFileRule;
begin
  Result := Self;
  Result.FText := FText + '|' + S;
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

function TFileRule.Dimensions(const D: TDimensionsRule): TFileRule;
begin
  Result := Add(D.FText);
end;

function TFileRule.Text: string;
begin
  Result := FText;
  if (FMin <> '') and (FMin = FMax) then Result := Result + '|size:' + FMin
  else if (FMin <> '') and (FMax <> '') then Result := Result + '|between:' + FMin + ',' + FMax
  else if FMin <> '' then Result := Result + '|min:' + FMin
  else if FMax <> '' then Result := Result + '|max:' + FMax;
end;

class operator TFileRule.:= (const R: TFileRule): string;
begin
  Result := R.Text;
end;

class operator TFileRule.+ (const A: string; const R: TFileRule): string;
begin
  Result := A + R.Text;
end;

class operator TFileRule.+ (const R: TFileRule; const A: string): string;
begin
  Result := R.Text + A;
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

class operator TEmailRule.:= (const R: TEmailRule): string;
begin
  Result := 'email' + R.FModes;
end;

class operator TEmailRule.+ (const A: string; const R: TEmailRule): string;
begin
  Result := A + 'email' + R.FModes;
end;

class operator TEmailRule.+ (const R: TEmailRule; const A: string): string;
begin
  Result := 'email' + R.FModes + A;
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

class procedure Password.SetDefaults(const R: TPasswordRule);
begin
  DefaultPassword := R.Text;
end;

class function Password.Defaults: string;
begin
  if DefaultPassword = '' then Result := 'string|min:8' else Result := DefaultPassword;
end;
