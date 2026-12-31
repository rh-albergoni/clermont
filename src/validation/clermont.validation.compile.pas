{ Parsing of text rules. Each string literal of the program is read once and kept forever;
  text built at run time ('unique:t,c,15') is read on the spot and discarded: the cache never exceeds the
  number of literals in the program, and reading it takes no lock. }
unit Clermont.Validation.Compile;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Lang, Clermont.Regex, Clermont.Validation.Checks, Clermont.Validation.Dates;

const
  MaxPath = 32;

type
  { developer mistake in writing the rules; becomes a 500, never a 422 }
  EValidationRule = class(Exception);

  TRuleId = (
    rkBail, rkNullable, rkSometimes,
    { implicit: run even when the field is missing or empty }
    rkAccepted, rkAcceptedIf, rkDeclined, rkDeclinedIf, rkFilled,
    rkMissing, rkMissingIf, rkMissingUnless, rkMissingWith, rkMissingWithAll,
    rkPresent, rkPresentIf, rkPresentUnless, rkPresentWith, rkPresentWithAll,
    rkRequired, rkRequiredIf, rkRequiredIfAccepted, rkRequiredIfDeclined, rkRequiredUnless,
    rkRequiredWith, rkRequiredWithAll, rkRequiredWithout, rkRequiredWithoutAll,
    { remove the field from the result }
    rkExclude, rkExcludeIf, rkExcludeUnless, rkExcludeWith, rkExcludeWithout,
    { all others }
    rkActiveUrl, rkAfter, rkAfterOrEqual, rkAlpha, rkAlphaDash, rkAlphaNum, rkAnyOf, rkArray, rkArrayKeys, rkAscii,
    rkBase64, rkBefore, rkBeforeOrEqual, rkBetween, rkBoolean, rkConfirmed, rkContains, rkCurrentPassword, rkDate,
    rkDateEquals, rkDateFormat, rkDecimal, rkDifferent, rkDigits, rkDigitsBetween, rkDimensions, rkDistinct,
    rkDoesntContain, rkDoesntEndWith, rkDoesntStartWith, rkEmail, rkEncoding, rkEndsWith, rkEnum, rkExists,
    rkExtensions, rkFile, rkGt, rkGte, rkHexColor, rkImage, rkIn, rkInArray, rkInArrayKeys, rkInteger, rkIp, rkIpv4,
    rkIpv6, rkJson, rkList, rkLowercase, rkLt, rkLte, rkMacAddress, rkMax, rkMaxDigits, rkMimes, rkMimetypes, rkMin,
    rkMinDigits, rkMultipleOf, rkNotIn, rkNotRegex, rkNumeric, rkPassword, rkProhibited, rkProhibitedIf,
    rkProhibitedIfAccepted, rkProhibitedIfDeclined, rkProhibitedUnless, rkProhibits, rkRegex, rkRequiredArrayKeys,
    rkSame, rkSize, rkStartsWith, rkString, rkTimezone, rkUlid, rkUnique, rkUppercase, rkUrl, rkUuid,
    { app class or function: registered by name, or an object passed directly }
    rkCustom, rkObject);
  TRuleIds = set of TRuleId;

const
  ImplicitRules = [rkAccepted..rkRequiredWithoutAll];
  ExcludeRules = [rkExclude..rkExcludeWithout];
  SizeRules = [rkSize, rkBetween, rkMin, rkMax, rkGt, rkGte, rkLt, rkLte];

type
  { items.*.qty; "\." is a dot in the name. Immutable }
  TFieldPath = class
  public
    Text: string;            { how it is shown to the user }
    Segs: TStringArray;
    Star: array of Boolean;
    Index: array of Integer; { numeric segment; -1 if it is not }
    Stars, LastStar: Integer;
    constructor Create(const Content: string);
  end;

  TNumParam = record
    Text: string;
    Int: Int64;
    IsInt: Boolean;
    Float: Double;
  end;

  TDateParam = record
    Valid, Constant: Boolean;
    Moment: TMoment;
  end;

  TWhereOp = (whEqual, whNot, whNull, whNotNull, whIn, whNotIn);
  TPresenceWhere = record
    Column: string;
    Op: TWhereOp;
    Values: TStringArray;
  end;
  { Query of the unique and exists rules }
  TPresenceQuery = record
    Table, Column: string;
    Values: TStringArray;      { 1 or more; always as an SQL parameter }
    IgnoreId, IgnoreColumn: string;
    HasIgnore: Boolean;
    Wheres: array of TPresenceWhere;
  end;

  TRuleFlag = (rfNumeric, rfArray, rfList, rfPlainArray, rfBail, rfNullable, rfSometimes, rfImplicit, rfBoolean, rfDate, rfSvg);
  TRuleFlags = set of TRuleFlag;

  TRuleSet = class;

  TCompiledRule = class
  public
    Id: TRuleId;
    Name: string;                    { name used in the messages }
    Params: TStringArray;
    Fields: array of TFieldPath;     { parameters that are field names }
    Nums: array of TNumParam;
    When: TDateParam;
    Option: Integer;                 { depends on the rule: strict, version... }
    Regex: TRegex;
    Sets: array of TRuleSet;         { any_of }
    Presence: TPresenceQuery;
    IgnoreField: TFieldPath;         { unique:t,c,[field] }
    Extension: Pointer;
    Serial: Int64;
    destructor Destroy; override;
  end;

  TRuleSet = class
  public
    Rules: array of TCompiledRule;
    Flags: TRuleFlags;
    DateFormat: string;              { first format of date_format }
    constructor Create(const Text: string; Depth: Integer = 0);
    destructor Destroy; override;
  end;

  { app rule registered by name }
  PExtension = ^TExtension;
  TExtension = record
    Name, Message: string;
    RuleClass, Func: Pointer;
    Implicit: Boolean;
    Next: PExtension;
  end;

  { Text -> number, with hashing randomized per process: hostile keys do not cause mass collisions }
  TStringMap = class(TManaged)
  private
    FSlots: array of Integer;
    FHashes: array of Cardinal;
    FCount: Integer;
  public
    Keys: TStringArray;
    Values: array of PtrInt;
    function IndexOf(const Key: string): Integer;
    { position of the key, creating it if needed (Values = 0) }
    function Need(const Key: string): Integer;
    property Count: Integer read FCount;
  end;

{ From the cache if Text is a literal; otherwise creates it, and the scope frees it }
function RulesOf(const Text: string): TRuleSet;
function PathOf(const Text: string): TFieldPath;
procedure RegisterExtension(const Name, Message: string; RuleClass, Func: Pointer; Implicit: Boolean);
function RuleName(Id: TRuleId): string;
{ cache entries, for diagnostics }
function RuleCacheCount: Integer;

{ "value", with doubled quotes: safe as a rule argument }
function QuoteParam(const Text: string): string;

const
  { operator marker in the arguments built by the fluent Rule: never confused with a user value }
  OpMark = #1;
  ListMark = #31;

implementation

const
  RuleNames: array[TRuleId] of string = (
    'bail', 'nullable', 'sometimes',
    'accepted', 'accepted_if', 'declined', 'declined_if', 'filled',
    'missing', 'missing_if', 'missing_unless', 'missing_with', 'missing_with_all',
    'present', 'present_if', 'present_unless', 'present_with', 'present_with_all',
    'required', 'required_if', 'required_if_accepted', 'required_if_declined', 'required_unless',
    'required_with', 'required_with_all', 'required_without', 'required_without_all',
    'exclude', 'exclude_if', 'exclude_unless', 'exclude_with', 'exclude_without',
    'active_url', 'after', 'after_or_equal', 'alpha', 'alpha_dash', 'alpha_num', 'any_of', 'array', 'array_keys', 'ascii',
    'base64', 'before', 'before_or_equal', 'between', 'boolean', 'confirmed', 'contains', 'current_password', 'date',
    'date_equals', 'date_format', 'decimal', 'different', 'digits', 'digits_between', 'dimensions', 'distinct',
    'doesnt_contain', 'doesnt_end_with', 'doesnt_start_with', 'email', 'encoding', 'ends_with', 'enum', 'exists',
    'extensions', 'file', 'gt', 'gte', 'hex_color', 'image', 'in', 'in_array', 'in_array_keys', 'integer', 'ip', 'ipv4',
    'ipv6', 'json', 'list', 'lowercase', 'lt', 'lte', 'mac_address', 'max', 'max_digits', 'mimes', 'mimetypes', 'min',
    'min_digits', 'multiple_of', 'not_in', 'not_regex', 'numeric', 'password', 'prohibited', 'prohibited_if',
    'prohibited_if_accepted', 'prohibited_if_declined', 'prohibited_unless', 'prohibits', 'regex', 'required_array_keys',
    'same', 'size', 'starts_with', 'string', 'timezone', 'ulid', 'unique', 'uppercase', 'url', 'uuid',
    '', '@rule');

  { how many arguments the rule requires }
  Need1 = [rkMissingWith, rkMissingWithAll, rkPresentWith, rkPresentWithAll, rkRequiredIfAccepted, rkRequiredIfDeclined,
    rkRequiredWith, rkRequiredWithAll, rkRequiredWithout, rkRequiredWithoutAll, rkExcludeWith, rkExcludeWithout, rkAfter,
    rkAfterOrEqual, rkAnyOf, rkArrayKeys, rkBefore, rkBeforeOrEqual, rkContains, rkDateEquals, rkDateFormat, rkDecimal,
    rkDifferent, rkDigits, rkDimensions, rkDoesntContain, rkDoesntEndWith, rkDoesntStartWith, rkEncoding, rkEndsWith,
    rkExists, rkExtensions, rkGt, rkGte, rkIn, rkInArray, rkInArrayKeys, rkLt, rkLte, rkMax, rkMaxDigits, rkMimes,
    rkMimetypes, rkMin, rkMinDigits, rkMultipleOf, rkNotIn, rkNotRegex, rkProhibitedIfAccepted, rkProhibitedIfDeclined,
    rkProhibits, rkRegex, rkRequiredArrayKeys, rkSame, rkSize, rkStartsWith, rkUnique, rkObject];
  Need2 = [rkAcceptedIf, rkDeclinedIf, rkMissingIf, rkMissingUnless, rkPresentIf, rkPresentUnless, rkRequiredIf,
    rkRequiredUnless, rkExcludeIf, rkExcludeUnless, rkBetween, rkDigitsBetween, rkProhibitedIf, rkProhibitedUnless];
  { only the first argument is a field name }
  FirstIsField = [rkAcceptedIf, rkDeclinedIf, rkMissingIf, rkMissingUnless, rkPresentIf, rkPresentUnless, rkRequiredIf,
    rkRequiredUnless, rkExcludeIf, rkExcludeUnless, rkProhibitedIf, rkProhibitedUnless, rkExcludeWith, rkRequiredIfAccepted,
    rkRequiredIfDeclined, rkProhibitedIfAccepted, rkProhibitedIfDeclined, rkSame, rkInArray, rkGt, rkGte, rkLt, rkLte,
    rkAfter, rkAfterOrEqual, rkBefore, rkBeforeOrEqual, rkDateEquals, rkConfirmed];
  { all of them are }
  AllAreFields = [rkMissingWith, rkMissingWithAll, rkPresentWith, rkPresentWithAll, rkRequiredWith, rkRequiredWithAll,
    rkRequiredWithout, rkRequiredWithoutAll, rkExcludeWithout, rkDifferent, rkProhibits];
  NumberParams = [rkBetween, rkSize, rkMin, rkMax, rkDigits, rkDigitsBetween, rkMinDigits, rkMaxDigits, rkDecimal, rkMultipleOf];
  MaxAnyOf = 8;

type
  { One list per bucket; it only grows, and a published node never changes }
  PCached = ^TCached;
  TCached = record
    Key: Pointer;
    Text: string;
    Obj: TObject;
    Next: PCached;
  end;
  TLiteralCache = array[0..1023] of PCached;

var
  RuleCache, PathCache: TLiteralCache;
  CacheCount: Integer = 0;
  Extensions: PExtension = nil;
  Lock: TRTLCriticalSection;
  Seed: QWord;
  Sorted: array[0..Ord(High(TRuleId))] of TRuleId; { sorted by name }

procedure Bad(const Msg: string);
begin
  raise EValidationRule.Create(Msg);
end;

function QuoteParam(const Text: string): string;
begin
  Result := '"' + StringReplace(Text, '"', '""', [rfReplaceAll]) + '"';
end;

{ ---------- TStringMap ---------- }

function HashText(const Text: string): Cardinal;
var
  Cursor: PByte;
  Minute: SizeInt;
  Hour, Value: QWord;
begin
  {$push}{$Q-}{$R-}
  Cursor := PByte(Pointer(Text));
  Minute := Length(Text);
  Hour := Seed xor QWord(Minute) * QWord($9E3779B97F4A7C15);
  while Minute > 0 do
  begin
    Value := 0;
    if Minute >= 8 then Value := PQWord(Cursor)^ else Move(Cursor^, Value, Minute);
    Hour := (Hour xor Value) * (Seed or 1);
    Hour := Hour xor (Hour shr 29);
    Hour := Hour * QWord($BF58476D1CE4E5B9);
    Hour := Hour xor (Hour shr 32);
    Inc(Cursor, 8);
    Dec(Minute, 8);
  end;
  Result := Cardinal(Hour);
  {$pop}
end;

function TStringMap.IndexOf(const Key: string): Integer;
var
  Hash, Index: Cardinal;
begin
  if FCount = 0 then Exit(-1);
  Hash := HashText(Key);
  Index := Hash and Cardinal(High(FSlots));
  while FSlots[Index] <> 0 do
  begin
    Result := FSlots[Index] - 1;
    if (FHashes[Result] = Hash) and (Keys[Result] = Key) then Exit;
    Index := (Index + 1) and Cardinal(High(FSlots));
  end;
  Result := -1;
end;

function TStringMap.Need(const Key: string): Integer;
var
  Index: Cardinal;
  K, Size: Integer;
begin
  Result := IndexOf(Key);
  if Result >= 0 then Exit;
  if FCount = Length(Keys) then
  begin
    Size := FCount * 2 + 8;
    SetLength(Keys, Size);
    SetLength(Values, Size);
    SetLength(FHashes, Size);
    FSlots := nil;
    Size := 16;
    while Size < Length(Keys) * 2 do Size := Size * 2;
    SetLength(FSlots, Size);
    for K := 0 to FCount - 1 do
    begin
      Index := FHashes[K] and Cardinal(Size - 1);
      while FSlots[Index] <> 0 do Index := (Index + 1) and Cardinal(Size - 1);
      FSlots[Index] := K + 1;
    end;
  end;
  Result := FCount;
  Keys[Result] := Key;
  FHashes[Result] := HashText(Key);
  Inc(FCount);
  Index := FHashes[Result] and Cardinal(High(FSlots));
  while FSlots[Index] <> 0 do Index := (Index + 1) and Cardinal(High(FSlots));
  FSlots[Index] := FCount;
end;

{ ---------- TFieldPath ---------- }

constructor TFieldPath.Create(const Content: string);
var
  Cursor: PChar;
  Seg: string;
  Count, I: Integer;
  Escaped: Boolean;
  Value: Integer;
begin
  if Content = '' then Bad('Empty field name');
  LastStar := -1;
  Cursor := PChar(Content);
  Count := 0;
  repeat
    Seg := '';
    Escaped := False;
    while not (Cursor^ in [#0, '.']) do
    begin
      if (Cursor^ = '\') and (Cursor[1] in ['.', '*']) then
      begin
        Escaped := True;
        Inc(Cursor);
      end;
      Seg := Seg + Cursor^;
      Inc(Cursor);
    end;
    if Count = MaxPath then Bad('Field with too many levels: ' + Content);
    SetLength(Segs, Count + 1);
    SetLength(Star, Count + 1);
    SetLength(Index, Count + 1);
    Segs[Count] := Seg;
    Star[Count] := (Seg = '*') and not Escaped;
    if Star[Count] then
    begin
      Inc(Stars);
      LastStar := Count;
    end;
    Index[Count] := -1;
    if OnlyDigits(Seg) and (Length(Seg) < 10) and ((Seg = '0') or (Seg[1] <> '0')) then
    begin
      Value := 0;
      for I := 1 to Length(Seg) do Value := Value * 10 + Ord(Seg[I]) - 48;
      Index[Count] := Value;
    end;
    Inc(Count);
    if Cursor^ = #0 then Break;
    Inc(Cursor);
  until False;
  Text := Segs[0];
  for I := 1 to Count - 1 do Text := Text + '.' + Segs[I];
end;

{ ---------- TCompiledRule ---------- }

destructor TCompiledRule.Destroy;
var
  Path: TFieldPath;
  RuleSet: TRuleSet;
begin
  for Path in Fields do Path.Free;
  for RuleSet in Sets do RuleSet.Free;
  IgnoreField.Free;
  Regex.Free;
  inherited Destroy;
end;

function FindRule(const Name: string; out Id: TRuleId): Boolean;
var
  Lowest, Highest, Middle, Code: Integer;
begin
  Lowest := 0;
  Highest := High(Sorted);
  while Lowest <= Highest do
  begin
    Middle := (Lowest + Highest) div 2;
    Code := CompareStr(RuleNames[Sorted[Middle]], Name);
    if Code = 0 then
    begin
      Id := Sorted[Middle];
      Exit(Name <> '');
    end;
    if Code < 0 then Lowest := Middle + 1 else Highest := Middle - 1;
  end;
  Result := False;
end;

function NumberOf(const Rule, Text: string): TNumParam;
var
  Code: Integer;
  Number: Extended;
begin
  Result.Text := Trim(Text);
  if not IsNumberText(Result.Text) then Bad(Rule + ' expects a number: ' + Text);
  Val(Result.Text, Number, Code);
  Result.Float := Number;
  Result.IsInt := (Length(Result.Text) <= 18) and (OnlyDigits(Result.Text) or
    ((Result.Text[1] = '-') and OnlyDigits(Copy(Result.Text, 2, 20))));
  Result.Int := 0;
  if Result.IsInt then Val(Result.Text, Result.Int, Code);
end;

procedure CompileWhere(Rule: TCompiledRule; const Column, Value: string);
var
  PresenceWhere: TPresenceWhere;
  Text: string;
begin
  PresenceWhere := Default(TPresenceWhere);
  PresenceWhere.Column := Column;
  Text := Value;
  if (Text <> '') and (Text[1] = OpMark) then
  begin
    case Copy(Text, 2, 1) of
      '=': PresenceWhere.Op := whEqual;
      '!': PresenceWhere.Op := whNot;
      'I': PresenceWhere.Op := whIn;
      'O': PresenceWhere.Op := whNotIn;
    else
      Bad('Invalid condition in ' + Rule.Name);
    end;
    Delete(Text, 1, 2);
    if PresenceWhere.Op in [whIn, whNotIn] then PresenceWhere.Values := TStringArray(Text.Split([ListMark]))
    else PresenceWhere.Values := [Text];
  end
  else if Text = 'NULL' then PresenceWhere.Op := whNull
  else if Text = 'NOT_NULL' then PresenceWhere.Op := whNotNull
  else if (Text <> '') and (Text[1] = '!') then
  begin
    PresenceWhere.Op := whNot;
    PresenceWhere.Values := [Copy(Text, 2, MaxInt)];
  end
  else
  begin
    PresenceWhere.Op := whEqual;
    PresenceWhere.Values := [Text];
  end;
  SetLength(Rule.Presence.Wheres, Length(Rule.Presence.Wheres) + 1);
  Rule.Presence.Wheres[High(Rule.Presence.Wheres)] := PresenceWhere;
end;

{ unique:table,column,id,id_column,where,value...   exists:table,column,where,value... }
procedure CompilePresence(Rule: TCompiledRule);
var
  Index: Integer;
  Id: string;
begin
  Rule.Presence.Table := Rule.Params[0];
  if (Length(Rule.Params) > 1) and (Rule.Params[1] <> 'NULL') then Rule.Presence.Column := Rule.Params[1];
  Index := 2;
  if Rule.Id = rkUnique then
  begin
    Rule.Presence.IgnoreColumn := 'id';
    if (Length(Rule.Params) > 3) and (Rule.Params[3] <> '') then Rule.Presence.IgnoreColumn := Rule.Params[3];
    if Length(Rule.Params) > 2 then
    begin
      Id := Rule.Params[2];
      if (Id <> '') and (Id[1] = OpMark) then
      begin
        Rule.Presence.HasIgnore := True;
        Rule.Presence.IgnoreId := Copy(Id, 2, MaxInt);
      end
      else if (Length(Id) > 2) and (Id[1] = '[') and (Id[Length(Id)] = ']') then
        Rule.IgnoreField := TFieldPath.Create(Copy(Id, 2, Length(Id) - 2))
      else if (Id <> '') and (LowerCase(Id) <> 'null') then
      begin
        Rule.Presence.HasIgnore := True;
        Rule.Presence.IgnoreId := Id;
      end;
    end;
    Index := 4;
  end;
  if (Length(Rule.Params) > Index) and Odd(Length(Rule.Params) - Index) then Bad(Rule.Name + ': condition without a value');
  while Index < Length(Rule.Params) do
  begin
    CompileWhere(Rule, Rule.Params[Index], Rule.Params[Index + 1]);
    Inc(Index, 2);
  end;
end;

procedure CompileRule(Rule: TCompiledRule; Depth: Integer);
var
  I, Size: Integer;
  M1, M2: TMoment;
  D1, D2: Boolean;
  Param: string;
  Character: Char;
begin
  Size := Length(Rule.Params);
  if ((Rule.Id in Need1) and (Size < 1)) or ((Rule.Id in Need2) and (Size < 2)) then
    Bad('The rule ' + Rule.Name + ' needs more arguments');
  if (Rule.Id in FirstIsField) and (Size > 0) then
  begin
    SetLength(Rule.Fields, 1);
    { gt:5 and after:2026-01-01: the argument may not be a field }
    if Rule.Params[0] <> '' then Rule.Fields[0] := TFieldPath.Create(Rule.Params[0])
    else Bad(Rule.Name + ': empty field name');
  end;
  if Rule.Id in AllAreFields then
  begin
    SetLength(Rule.Fields, Size);
    for I := 0 to Size - 1 do Rule.Fields[I] := TFieldPath.Create(Rule.Params[I]);
  end;
  if (Rule.Id in NumberParams) or ((Rule.Id in [rkGt, rkGte, rkLt, rkLte]) and IsNumberText(Trim(Rule.Params[0]))) then
  begin
    SetLength(Rule.Nums, Size);
    for I := 0 to Size - 1 do Rule.Nums[I] := NumberOf(Rule.Name, Rule.Params[I]);
  end;
  case Rule.Id of
    rkAfter, rkAfterOrEqual, rkBefore, rkBeforeOrEqual, rkDateEquals:
      begin
        { same answer with two different "now" values: it is a fixed date }
        Rule.When.Valid := ParseDate(Rule.Params[0], EncodeDate(2000, 1, 1) + 0.25, M1, D1);
        Rule.When.Constant := ParseDate(Rule.Params[0], EncodeDate(2011, 7, 9) + 0.75, M2, D2) and (M1 = M2);
        Rule.When.Moment := M1;
      end;
    rkDateFormat:
      for Param in Rule.Params do
      begin
        Character := BadDateFormat(Param);
        if Character <> #0 then Bad('date_format: letter "' + Character + '" not supported in ' + Param);
      end;
    rkRegex, rkNotRegex: Rule.Regex := TRegex.Create(Rule.Params[0]);
    rkMultipleOf:
      begin
        { more than 17 digits do not fit the math }
        Param := StringReplace(CanonicalNumber(Rule.Nums[0].Text), '.', '', []);
        if (Param <> '') and (Param[1] = '-') then Delete(Param, 1, 1);
        while (Param <> '') and (Param[Length(Param)] = '0') do SetLength(Param, Length(Param) - 1);
        while (Param <> '') and (Param[1] = '0') do Delete(Param, 1, 1);
        if Length(Param) > 17 then Bad('multiple_of: number has too many digits');
      end;
    rkBoolean, rkInteger, rkNumeric: Rule.Option := Ord((Size > 0) and (Rule.Params[0] = 'strict'));
    rkAlpha, rkAlphaDash, rkAlphaNum: Rule.Option := Ord((Size > 0) and (Rule.Params[0] = 'ascii'));
    rkDistinct:
      for Param in Rule.Params do
        case Param of
          'strict': Rule.Option := Rule.Option or 1;
          'ignore_case': Rule.Option := Rule.Option or 2;
        else
          Bad('distinct: unknown option ' + Param);
        end;
    rkUuid:
      begin
        Rule.Option := -1;
        if Size > 0 then
          case Rule.Params[0] of
            'nil': Rule.Option := 0;
            'max': Rule.Option := 100;
          else
            if not TryStrToInt(Rule.Params[0], Rule.Option) or (Rule.Option < 0) or (Rule.Option > 8) then Bad('uuid: invalid version');
          end;
      end;
    rkEmail:
      { bits: 1 strict, 2 dns, 4 filter }
      for Param in Rule.Params do
        case Param of
          'rfc': ;
          'strict': Rule.Option := Rule.Option or 1;
          'dns': Rule.Option := Rule.Option or 2;
          'filter': Rule.Option := Rule.Option or 4;
        else
          Bad('email: unsupported mode ' + Param);
        end;
    rkEncoding:
      case LowerCase(Rule.Params[0]) of
        'utf-8', 'utf8': Rule.Option := 0;
        'ascii', 'us-ascii': Rule.Option := 1;
        'iso-8859-1', 'latin1': Rule.Option := 2;
        'windows-1252', 'cp1252': Rule.Option := 3;
      else
        Bad('encoding: unsupported encoding ' + Rule.Params[0]);
      end;
    rkTimezone:
      if (Size > 0) and SameText(Rule.Params[0], 'per_country') then Bad('timezone:per_country is not supported');
    rkDimensions:
      for Param in Rule.Params do
      begin
        I := Pos('=', Param);
        case Copy(Param, 1, I - 1) of
          'width', 'height', 'min_width', 'min_height', 'max_width', 'max_height', 'ratio', 'min_ratio', 'max_ratio': ;
        else
          Bad('dimensions: invalid option ' + Param);
        end;
      end;
    rkPassword:
      for Param in Rule.Params do
        case Param of
          'letters', 'mixed', 'numbers', 'symbols', 'uncompromised': ;
        else
          if Copy(Param, 1, 14) = 'uncompromised=' then Rule.Option := StrToInt(Copy(Param, 15, 10))
          else Bad('password: unknown option ' + Param);
        end;
    rkUnique, rkExists: CompilePresence(Rule);
    rkAnyOf:
      begin
        if Depth >= MaxAnyOf then Bad('any_of nested too deeply');
        for I := 0 to Size - 1 do
        begin
          SetLength(Rule.Sets, I + 1);
          Rule.Sets[I] := TRuleSet.Create(Rule.Params[I], Depth + 1);
        end;
      end;
    rkObject:
      if not TryStrToInt64(Rule.Params[0], Rule.Serial) then Bad('invalid @rule');
    rkExtensions, rkMimes, rkMimetypes:
      for I := 0 to Size - 1 do Rule.Params[I] := LowerCase(Rule.Params[I]);
  end;
end;

{ ---------- TRuleSet ---------- }

{ Cursor at the first character after ":"; stops at a "|" outside quotes or at the end }
procedure ReadParams(var Cursor: PChar; Rule: TCompiledRule);
var
  Text: string;
  Start: PChar;

  procedure Piece(Stop: PChar);
  var
    Part: string;
  begin
    SetString(Part, Start, Stop - Start);
    Text := Text + Part;
  end;

begin
  repeat
    Text := '';
    if Cursor^ = '"' then
    begin
      Inc(Cursor);
      Start := Cursor;
      while True do
      begin
        if Cursor^ = #0 then Bad(Rule.Name + ': unclosed quote');
        if Cursor^ = '"' then
        begin
          Piece(Cursor);
          if Cursor[1] <> '"' then Break;
          Text := Text + '"';
          Inc(Cursor, 2);
          Start := Cursor;
          Continue;
        end;
        Inc(Cursor);
      end;
      Inc(Cursor);
    end;
    Start := Cursor;
    while not (Cursor^ in [#0, ',', '|']) do Inc(Cursor);
    if Cursor > Start then Piece(Cursor);
    SetLength(Rule.Params, Length(Rule.Params) + 1);
    Rule.Params[High(Rule.Params)] := Text;
    if Cursor^ <> ',' then Break;
    Inc(Cursor);
  until False;
end;

constructor TRuleSet.Create(const Text: string; Depth: Integer);
var
  Cursor, Start: PChar;
  Name: string;
  Rule: TCompiledRule;
  Id: TRuleId;
  Extension: PExtension;
begin
  Cursor := PChar(Text);
  while Cursor^ <> #0 do
  begin
    Start := Cursor;
    while not (Cursor^ in [#0, '|', ':']) do Inc(Cursor);
    SetString(Name, Start, Cursor - Start);
    Name := LowerCase(Trim(Name));
    if Name = '' then
    begin
      if Cursor^ = ':' then Bad('Rule without a name in "' + Text + '"');
      if Cursor^ = '|' then Inc(Cursor);
      Continue;
    end;
    case Name of
      'int': Name := 'integer';
      'bool': Name := 'boolean';
    end;
    Extension := nil;
    if not FindRule(Name, Id) then
    begin
      Extension := Extensions;
      while (Extension <> nil) and (Extension^.Name <> Name) do Extension := Extension^.Next;
      if Extension = nil then Bad('Unknown validation rule: ' + Name);
      Id := rkCustom;
    end;
    Rule := TCompiledRule.Create;
    SetLength(Rules, Length(Rules) + 1);
    Rules[High(Rules)] := Rule;
    Rule.Id := Id;
    Rule.Name := Name;
    Rule.Extension := Extension;
    if Cursor^ = ':' then
    begin
      Inc(Cursor);
      if Id in [rkRegex, rkNotRegex] then
      begin
        { a "|" inside the pattern does not separate rules }
        Start := Cursor;
        Cursor := EndOfPattern(Cursor);
        if (Cursor = nil) or not (Cursor^ in [#0, '|']) then
          Bad(Name + ': write the pattern between delimiters, like /^[a-z]+$/');
        SetLength(Rule.Params, 1);
        SetString(Rule.Params[0], Start, Cursor - Start);
      end
      else if Cursor^ in [#0, '|'] then
      begin
        if Id in [rkIn, rkNotIn] then Rule.Params := [''];
      end
      else
        ReadParams(Cursor, Rule);
    end;
    if Cursor^ = '|' then Inc(Cursor)
    else if Cursor^ <> #0 then Bad('Malformed rule: ' + Text);
    CompileRule(Rule, Depth);
    case Id of
      rkInteger, rkNumeric, rkDecimal: Include(Flags, rfNumeric);
      rkArray:
        begin
          Include(Flags, rfArray);
          if Rule.Params = nil then Include(Flags, rfPlainArray);
        end;
      rkList: Flags := Flags + [rfList, rfPlainArray];
      rkBail: Include(Flags, rfBail);
      rkNullable: Include(Flags, rfNullable);
      rkSometimes: Include(Flags, rfSometimes);
      rkBoolean: Include(Flags, rfBoolean);
      rkDate: Include(Flags, rfDate);
      rkDateFormat:
        begin
          Include(Flags, rfDate);
          if DateFormat = '' then DateFormat := Rule.Params[0];
        end;
      rkImage: if (Rule.Params <> nil) and (Rule.Params[0] = 'allow_svg') then Include(Flags, rfSvg);
      rkMimes, rkMimetypes: if (Pos('svg', LowerCase(Text)) > 0) then Include(Flags, rfSvg);
    end;
    if Id in ImplicitRules then Include(Flags, rfImplicit);
    { bail, nullable and sometimes only act as flags }
    if Id in [rkBail, rkNullable, rkSometimes] then
    begin
      SetLength(Rules, Length(Rules) - 1);
      Rule.Free;
    end;
  end;
end;

destructor TRuleSet.Destroy;
var
  Rule: TCompiledRule;
begin
  for Rule in Rules do Rule.Free;
  inherited Destroy;
end;

{ ---------- cache ---------- }

function Build(const Text: string; Paths: Boolean): TObject;
begin
  if Paths then Result := TFieldPath.Create(Text) else Result := TRuleSet.Create(Text);
end;

{ checking the content guards against strings with a fake reference count, built outside the RTL }
function FindCached(Cached: PCached; const Text: string): TObject;
begin
  while Cached <> nil do
  begin
    if (Cached^.Key = Pointer(Text)) and (Length(Cached^.Text) = Length(Text)) and
      (CompareByte(Pointer(Cached^.Text)^, Pointer(Text)^, Length(Text)) = 0) then Exit(Cached^.Obj);
    Cached := Cached^.Next;
  end;
  Result := nil;
end;

function AddCached(var Cache: TLiteralCache; const Text: string; Hash: Integer; Paths: Boolean): TObject;
var
  Cached: PCached;
begin
  EnterCriticalSection(Lock);
  try
    Result := FindCached(Cache[Hash], Text);
    if Result <> nil then Exit;
    Result := Build(Text, Paths);
    New(Cached);
    Cached^.Key := Pointer(Text);
    Cached^.Text := Text;
    UniqueString(Cached^.Text);
    Cached^.Obj := Result;
    Cached^.Next := Cache[Hash];
    WriteBarrier;
    Cache[Hash] := Cached;
    Inc(CacheCount);
  finally
    LeaveCriticalSection(Lock);
  end;
end;

function Cached(var Cache: TLiteralCache; const Text: string; Paths: Boolean): TObject;
var
  Last: Integer;
begin
  { only literals have a negative reference count: their address identifies the text while the program runs }
  if (Text = '') or (StringRefCount(Text) >= 0) then
  begin
    Result := Build(Text, Paths);
    Scope.Own(Result);
    Exit;
  end;
  Last := (PtrUInt(Pointer(Text)) shr 3) and High(Cache);
  Result := FindCached(Cache[Last], Text);
  if Result = nil then Result := AddCached(Cache, Text, Last, Paths);
end;

function RulesOf(const Text: string): TRuleSet;
begin
  Result := TRuleSet(Cached(RuleCache, Text, False));
end;

function PathOf(const Text: string): TFieldPath;
begin
  Result := TFieldPath(Cached(PathCache, Text, True));
end;

function RuleName(Id: TRuleId): string;
begin
  Result := RuleNames[Id];
end;

function RuleCacheCount: Integer;
begin
  Result := CacheCount;
end;

procedure RegisterExtension(const Name, Message: string; RuleClass, Func: Pointer; Implicit: Boolean);
var
  Extension: PExtension;
  Character: Char;
  Id: TRuleId;
begin
  if Name = '' then Bad('Rule without a name');
  for Character in Name do
    if not (Character in ['a'..'z', '0'..'9', '_']) then Bad('A rule name must use lowercase letters, numbers and "_": ' + Name);
  if FindRule(Name, Id) then Bad('The framework already has a rule named ' + Name);
  New(Extension);
  Extension^.Name := Name;
  UniqueString(Extension^.Name);
  Extension^.Message := Message;
  UniqueString(Extension^.Message);
  Extension^.RuleClass := RuleClass;
  Extension^.Func := Func;
  Extension^.Implicit := Implicit;
  EnterCriticalSection(Lock);
  Extension^.Next := Extensions;
  WriteBarrier;
  Extensions := Extension;
  LeaveCriticalSection(Lock);
end;

procedure FreeCache(var Cache: TLiteralCache);
var
  I: Integer;
  Cached: PCached;
begin
  for I := 0 to High(Cache) do
    while Cache[I] <> nil do
    begin
      Cached := Cache[I];
      Cache[I] := Cached^.Next;
      Cached^.Obj.Free;
      Dispose(Cached);
    end;
end;

procedure Setup;
var
  Id, RuleId: TRuleId;
  Index: Integer;
  Guid: TGuid;
begin
  { insertion sort: 100 names, once }
  for Id := Low(TRuleId) to High(TRuleId) do
  begin
    Index := Ord(Id);
    while (Index > 0) and (CompareStr(RuleNames[Sorted[Index - 1]], RuleNames[Id]) > 0) do
    begin
      RuleId := Sorted[Index - 1];
      Sorted[Index] := RuleId;
      Dec(Index);
    end;
    Sorted[Index] := Id;
  end;
  CreateGUID(Guid); { reads from /dev/urandom }
  Seed := PQWord(@Guid)^ xor (PQWord(PtrUInt(@Guid) + 8)^ shl 1);
end;

procedure Cleanup;
var
  Extension: PExtension;
begin
  FreeCache(RuleCache);
  FreeCache(PathCache);
  while Extensions <> nil do
  begin
    Extension := Extensions;
    Extensions := Extension^.Next;
    Dispose(Extension);
  end;
end;

initialization
  InitCriticalSection(Lock);
  Setup;

finalization
  Cleanup;
  DoneCriticalSection(Lock);

end.
