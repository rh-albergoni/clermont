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
    constructor Create(const S: string);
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
    constructor Create(const S: string; Depth: Integer = 0);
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

{ From the cache if S is a literal; otherwise creates it, and the scope frees it }
function RulesOf(const S: string): TRuleSet;
function PathOf(const S: string): TFieldPath;
procedure RegisterExtension(const Name, Message: string; RuleClass, Func: Pointer; Implicit: Boolean);
function RuleName(Id: TRuleId): string;
{ cache entries, for diagnostics }
function RuleCacheCount: Integer;

{ "value", with doubled quotes: safe as a rule argument }
function QuoteParam(const S: string): string;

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

function QuoteParam(const S: string): string;
begin
  Result := '"' + StringReplace(S, '"', '""', [rfReplaceAll]) + '"';
end;

{ ---------- TStringMap ---------- }

function HashText(const S: string): Cardinal;
var
  P: PByte;
  N: SizeInt;
  H, V: QWord;
begin
  {$push}{$Q-}{$R-}
  P := PByte(Pointer(S));
  N := Length(S);
  H := Seed xor QWord(N) * QWord($9E3779B97F4A7C15);
  while N > 0 do
  begin
    V := 0;
    if N >= 8 then V := PQWord(P)^ else Move(P^, V, N);
    H := (H xor V) * (Seed or 1);
    H := H xor (H shr 29);
    H := H * QWord($BF58476D1CE4E5B9);
    H := H xor (H shr 32);
    Inc(P, 8);
    Dec(N, 8);
  end;
  Result := Cardinal(H);
  {$pop}
end;

function TStringMap.IndexOf(const Key: string): Integer;
var
  H, I: Cardinal;
begin
  if FCount = 0 then Exit(-1);
  H := HashText(Key);
  I := H and Cardinal(High(FSlots));
  while FSlots[I] <> 0 do
  begin
    Result := FSlots[I] - 1;
    if (FHashes[Result] = H) and (Keys[Result] = Key) then Exit;
    I := (I + 1) and Cardinal(High(FSlots));
  end;
  Result := -1;
end;

function TStringMap.Need(const Key: string): Integer;
var
  I: Cardinal;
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
      I := FHashes[K] and Cardinal(Size - 1);
      while FSlots[I] <> 0 do I := (I + 1) and Cardinal(Size - 1);
      FSlots[I] := K + 1;
    end;
  end;
  Result := FCount;
  Keys[Result] := Key;
  FHashes[Result] := HashText(Key);
  Inc(FCount);
  I := FHashes[Result] and Cardinal(High(FSlots));
  while FSlots[I] <> 0 do I := (I + 1) and Cardinal(High(FSlots));
  FSlots[I] := FCount;
end;

{ ---------- TFieldPath ---------- }

constructor TFieldPath.Create(const S: string);
var
  P: PChar;
  Seg: string;
  N, I: Integer;
  Escaped: Boolean;
  V: Integer;
begin
  if S = '' then Bad('Empty field name');
  LastStar := -1;
  P := PChar(S);
  N := 0;
  repeat
    Seg := '';
    Escaped := False;
    while not (P^ in [#0, '.']) do
    begin
      if (P^ = '\') and (P[1] in ['.', '*']) then
      begin
        Escaped := True;
        Inc(P);
      end;
      Seg := Seg + P^;
      Inc(P);
    end;
    if N = MaxPath then Bad('Field with too many levels: ' + S);
    SetLength(Segs, N + 1);
    SetLength(Star, N + 1);
    SetLength(Index, N + 1);
    Segs[N] := Seg;
    Star[N] := (Seg = '*') and not Escaped;
    if Star[N] then
    begin
      Inc(Stars);
      LastStar := N;
    end;
    Index[N] := -1;
    if OnlyDigits(Seg) and (Length(Seg) < 10) and ((Seg = '0') or (Seg[1] <> '0')) then
    begin
      V := 0;
      for I := 1 to Length(Seg) do V := V * 10 + Ord(Seg[I]) - 48;
      Index[N] := V;
    end;
    Inc(N);
    if P^ = #0 then Break;
    Inc(P);
  until False;
  Text := Segs[0];
  for I := 1 to N - 1 do Text := Text + '.' + Segs[I];
end;

{ ---------- TCompiledRule ---------- }

destructor TCompiledRule.Destroy;
var
  F: TFieldPath;
  S: TRuleSet;
begin
  for F in Fields do F.Free;
  for S in Sets do S.Free;
  IgnoreField.Free;
  Regex.Free;
  inherited Destroy;
end;

function FindRule(const Name: string; out Id: TRuleId): Boolean;
var
  L, H, M, C: Integer;
begin
  L := 0;
  H := High(Sorted);
  while L <= H do
  begin
    M := (L + H) div 2;
    C := CompareStr(RuleNames[Sorted[M]], Name);
    if C = 0 then
    begin
      Id := Sorted[M];
      Exit(Name <> '');
    end;
    if C < 0 then L := M + 1 else H := M - 1;
  end;
  Result := False;
end;

function NumberOf(const Rule, S: string): TNumParam;
var
  Code: Integer;
  E: Extended;
begin
  Result.Text := Trim(S);
  if not IsNumberText(Result.Text) then Bad(Rule + ' expects a number: ' + S);
  Val(Result.Text, E, Code);
  Result.Float := E;
  Result.IsInt := (Length(Result.Text) <= 18) and (OnlyDigits(Result.Text) or
    ((Result.Text[1] = '-') and OnlyDigits(Copy(Result.Text, 2, 20))));
  Result.Int := 0;
  if Result.IsInt then Val(Result.Text, Result.Int, Code);
end;

procedure CompileWhere(R: TCompiledRule; const Column, Value: string);
var
  W: TPresenceWhere;
  V: string;
begin
  W := Default(TPresenceWhere);
  W.Column := Column;
  V := Value;
  if (V <> '') and (V[1] = OpMark) then
  begin
    case Copy(V, 2, 1) of
      '=': W.Op := whEqual;
      '!': W.Op := whNot;
      'I': W.Op := whIn;
      'O': W.Op := whNotIn;
    else
      Bad('Invalid condition in ' + R.Name);
    end;
    Delete(V, 1, 2);
    if W.Op in [whIn, whNotIn] then W.Values := TStringArray(V.Split([ListMark]))
    else W.Values := [V];
  end
  else if V = 'NULL' then W.Op := whNull
  else if V = 'NOT_NULL' then W.Op := whNotNull
  else if (V <> '') and (V[1] = '!') then
  begin
    W.Op := whNot;
    W.Values := [Copy(V, 2, MaxInt)];
  end
  else
  begin
    W.Op := whEqual;
    W.Values := [V];
  end;
  SetLength(R.Presence.Wheres, Length(R.Presence.Wheres) + 1);
  R.Presence.Wheres[High(R.Presence.Wheres)] := W;
end;

{ unique:table,column,id,id_column,where,value...   exists:table,column,where,value... }
procedure CompilePresence(R: TCompiledRule);
var
  I: Integer;
  Id: string;
begin
  R.Presence.Table := R.Params[0];
  if (Length(R.Params) > 1) and (R.Params[1] <> 'NULL') then R.Presence.Column := R.Params[1];
  I := 2;
  if R.Id = rkUnique then
  begin
    R.Presence.IgnoreColumn := 'id';
    if (Length(R.Params) > 3) and (R.Params[3] <> '') then R.Presence.IgnoreColumn := R.Params[3];
    if Length(R.Params) > 2 then
    begin
      Id := R.Params[2];
      if (Id <> '') and (Id[1] = OpMark) then
      begin
        R.Presence.HasIgnore := True;
        R.Presence.IgnoreId := Copy(Id, 2, MaxInt);
      end
      else if (Length(Id) > 2) and (Id[1] = '[') and (Id[Length(Id)] = ']') then
        R.IgnoreField := TFieldPath.Create(Copy(Id, 2, Length(Id) - 2))
      else if (Id <> '') and (LowerCase(Id) <> 'null') then
      begin
        R.Presence.HasIgnore := True;
        R.Presence.IgnoreId := Id;
      end;
    end;
    I := 4;
  end;
  if (Length(R.Params) > I) and Odd(Length(R.Params) - I) then Bad(R.Name + ': condition without a value');
  while I < Length(R.Params) do
  begin
    CompileWhere(R, R.Params[I], R.Params[I + 1]);
    Inc(I, 2);
  end;
end;

procedure CompileRule(R: TCompiledRule; Depth: Integer);
var
  I, N: Integer;
  M1, M2: TMoment;
  D1, D2: Boolean;
  S: string;
  C: Char;
begin
  N := Length(R.Params);
  if ((R.Id in Need1) and (N < 1)) or ((R.Id in Need2) and (N < 2)) then
    Bad('The rule ' + R.Name + ' needs more arguments');
  if (R.Id in FirstIsField) and (N > 0) then
  begin
    SetLength(R.Fields, 1);
    { gt:5 and after:2026-01-01: the argument may not be a field }
    if R.Params[0] <> '' then R.Fields[0] := TFieldPath.Create(R.Params[0])
    else Bad(R.Name + ': empty field name');
  end;
  if R.Id in AllAreFields then
  begin
    SetLength(R.Fields, N);
    for I := 0 to N - 1 do R.Fields[I] := TFieldPath.Create(R.Params[I]);
  end;
  if (R.Id in NumberParams) or ((R.Id in [rkGt, rkGte, rkLt, rkLte]) and IsNumberText(Trim(R.Params[0]))) then
  begin
    SetLength(R.Nums, N);
    for I := 0 to N - 1 do R.Nums[I] := NumberOf(R.Name, R.Params[I]);
  end;
  case R.Id of
    rkAfter, rkAfterOrEqual, rkBefore, rkBeforeOrEqual, rkDateEquals:
      begin
        { same answer with two different "now" values: it is a fixed date }
        R.When.Valid := ParseDate(R.Params[0], EncodeDate(2000, 1, 1) + 0.25, M1, D1);
        R.When.Constant := ParseDate(R.Params[0], EncodeDate(2011, 7, 9) + 0.75, M2, D2) and (M1 = M2);
        R.When.Moment := M1;
      end;
    rkDateFormat:
      for S in R.Params do
      begin
        C := BadDateFormat(S);
        if C <> #0 then Bad('date_format: letter "' + C + '" not supported in ' + S);
      end;
    rkRegex, rkNotRegex: R.Regex := TRegex.Create(R.Params[0]);
    rkMultipleOf:
      begin
        { more than 17 digits do not fit the math }
        S := StringReplace(CanonicalNumber(R.Nums[0].Text), '.', '', []);
        if (S <> '') and (S[1] = '-') then Delete(S, 1, 1);
        while (S <> '') and (S[Length(S)] = '0') do SetLength(S, Length(S) - 1);
        while (S <> '') and (S[1] = '0') do Delete(S, 1, 1);
        if Length(S) > 17 then Bad('multiple_of: number has too many digits');
      end;
    rkBoolean, rkInteger, rkNumeric: R.Option := Ord((N > 0) and (R.Params[0] = 'strict'));
    rkAlpha, rkAlphaDash, rkAlphaNum: R.Option := Ord((N > 0) and (R.Params[0] = 'ascii'));
    rkDistinct:
      for S in R.Params do
        case S of
          'strict': R.Option := R.Option or 1;
          'ignore_case': R.Option := R.Option or 2;
        else
          Bad('distinct: unknown option ' + S);
        end;
    rkUuid:
      begin
        R.Option := -1;
        if N > 0 then
          case R.Params[0] of
            'nil': R.Option := 0;
            'max': R.Option := 100;
          else
            if not TryStrToInt(R.Params[0], R.Option) or (R.Option < 0) or (R.Option > 8) then Bad('uuid: invalid version');
          end;
      end;
    rkEmail:
      { bits: 1 strict, 2 dns, 4 filter }
      for S in R.Params do
        case S of
          'rfc': ;
          'strict': R.Option := R.Option or 1;
          'dns': R.Option := R.Option or 2;
          'filter': R.Option := R.Option or 4;
        else
          Bad('email: unsupported mode ' + S);
        end;
    rkEncoding:
      case LowerCase(R.Params[0]) of
        'utf-8', 'utf8': R.Option := 0;
        'ascii', 'us-ascii': R.Option := 1;
        'iso-8859-1', 'latin1': R.Option := 2;
        'windows-1252', 'cp1252': R.Option := 3;
      else
        Bad('encoding: unsupported encoding ' + R.Params[0]);
      end;
    rkTimezone:
      if (N > 0) and SameText(R.Params[0], 'per_country') then Bad('timezone:per_country is not supported');
    rkDimensions:
      for S in R.Params do
      begin
        I := Pos('=', S);
        case Copy(S, 1, I - 1) of
          'width', 'height', 'min_width', 'min_height', 'max_width', 'max_height', 'ratio', 'min_ratio', 'max_ratio': ;
        else
          Bad('dimensions: invalid option ' + S);
        end;
      end;
    rkPassword:
      for S in R.Params do
        case S of
          'letters', 'mixed', 'numbers', 'symbols', 'uncompromised': ;
        else
          if Copy(S, 1, 14) = 'uncompromised=' then R.Option := StrToInt(Copy(S, 15, 10))
          else Bad('password: unknown option ' + S);
        end;
    rkUnique, rkExists: CompilePresence(R);
    rkAnyOf:
      begin
        if Depth >= MaxAnyOf then Bad('any_of nested too deeply');
        for I := 0 to N - 1 do
        begin
          SetLength(R.Sets, I + 1);
          R.Sets[I] := TRuleSet.Create(R.Params[I], Depth + 1);
        end;
      end;
    rkObject:
      if not TryStrToInt64(R.Params[0], R.Serial) then Bad('invalid @rule');
    rkExtensions, rkMimes, rkMimetypes:
      for I := 0 to N - 1 do R.Params[I] := LowerCase(R.Params[I]);
  end;
end;

{ ---------- TRuleSet ---------- }

{ P at the first character after ":"; stops at a "|" outside quotes or at the end }
procedure ReadParams(var P: PChar; R: TCompiledRule);
var
  S: string;
  Start: PChar;

  procedure Piece(Stop: PChar);
  var
    T: string;
  begin
    SetString(T, Start, Stop - Start);
    S := S + T;
  end;

begin
  repeat
    S := '';
    if P^ = '"' then
    begin
      Inc(P);
      Start := P;
      while True do
      begin
        if P^ = #0 then Bad(R.Name + ': unclosed quote');
        if P^ = '"' then
        begin
          Piece(P);
          if P[1] <> '"' then Break;
          S := S + '"';
          Inc(P, 2);
          Start := P;
          Continue;
        end;
        Inc(P);
      end;
      Inc(P);
    end;
    Start := P;
    while not (P^ in [#0, ',', '|']) do Inc(P);
    if P > Start then Piece(P);
    SetLength(R.Params, Length(R.Params) + 1);
    R.Params[High(R.Params)] := S;
    if P^ <> ',' then Break;
    Inc(P);
  until False;
end;

constructor TRuleSet.Create(const S: string; Depth: Integer);
var
  P, Start: PChar;
  Name: string;
  R: TCompiledRule;
  Id: TRuleId;
  E: PExtension;
begin
  P := PChar(S);
  while P^ <> #0 do
  begin
    Start := P;
    while not (P^ in [#0, '|', ':']) do Inc(P);
    SetString(Name, Start, P - Start);
    Name := LowerCase(Trim(Name));
    if Name = '' then
    begin
      if P^ = ':' then Bad('Rule without a name in "' + S + '"');
      if P^ = '|' then Inc(P);
      Continue;
    end;
    case Name of
      'int': Name := 'integer';
      'bool': Name := 'boolean';
    end;
    E := nil;
    if not FindRule(Name, Id) then
    begin
      E := Extensions;
      while (E <> nil) and (E^.Name <> Name) do E := E^.Next;
      if E = nil then Bad('Unknown validation rule: ' + Name);
      Id := rkCustom;
    end;
    R := TCompiledRule.Create;
    SetLength(Rules, Length(Rules) + 1);
    Rules[High(Rules)] := R;
    R.Id := Id;
    R.Name := Name;
    R.Extension := E;
    if P^ = ':' then
    begin
      Inc(P);
      if Id in [rkRegex, rkNotRegex] then
      begin
        { a "|" inside the pattern does not separate rules }
        Start := P;
        P := EndOfPattern(P);
        if (P = nil) or not (P^ in [#0, '|']) then
          Bad(Name + ': write the pattern between delimiters, like /^[a-z]+$/');
        SetLength(R.Params, 1);
        SetString(R.Params[0], Start, P - Start);
      end
      else if P^ in [#0, '|'] then
      begin
        if Id in [rkIn, rkNotIn] then R.Params := [''];
      end
      else
        ReadParams(P, R);
    end;
    if P^ = '|' then Inc(P)
    else if P^ <> #0 then Bad('Malformed rule: ' + S);
    CompileRule(R, Depth);
    case Id of
      rkInteger, rkNumeric, rkDecimal: Include(Flags, rfNumeric);
      rkArray:
        begin
          Include(Flags, rfArray);
          if R.Params = nil then Include(Flags, rfPlainArray);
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
          if DateFormat = '' then DateFormat := R.Params[0];
        end;
      rkImage: if (R.Params <> nil) and (R.Params[0] = 'allow_svg') then Include(Flags, rfSvg);
      rkMimes, rkMimetypes: if (Pos('svg', LowerCase(S)) > 0) then Include(Flags, rfSvg);
    end;
    if Id in ImplicitRules then Include(Flags, rfImplicit);
    { bail, nullable and sometimes only act as flags }
    if Id in [rkBail, rkNullable, rkSometimes] then
    begin
      SetLength(Rules, Length(Rules) - 1);
      R.Free;
    end;
  end;
end;

destructor TRuleSet.Destroy;
var
  R: TCompiledRule;
begin
  for R in Rules do R.Free;
  inherited Destroy;
end;

{ ---------- cache ---------- }

function Build(const S: string; Paths: Boolean): TObject;
begin
  if Paths then Result := TFieldPath.Create(S) else Result := TRuleSet.Create(S);
end;

{ checking the content guards against strings with a fake reference count, built outside the RTL }
function FindCached(N: PCached; const S: string): TObject;
begin
  while N <> nil do
  begin
    if (N^.Key = Pointer(S)) and (Length(N^.Text) = Length(S)) and
      (CompareByte(Pointer(N^.Text)^, Pointer(S)^, Length(S)) = 0) then Exit(N^.Obj);
    N := N^.Next;
  end;
  Result := nil;
end;

function AddCached(var Cache: TLiteralCache; const S: string; H: Integer; Paths: Boolean): TObject;
var
  N: PCached;
begin
  EnterCriticalSection(Lock);
  try
    Result := FindCached(Cache[H], S);
    if Result <> nil then Exit;
    Result := Build(S, Paths);
    New(N);
    N^.Key := Pointer(S);
    N^.Text := S;
    UniqueString(N^.Text);
    N^.Obj := Result;
    N^.Next := Cache[H];
    WriteBarrier;
    Cache[H] := N;
    Inc(CacheCount);
  finally
    LeaveCriticalSection(Lock);
  end;
end;

function Cached(var Cache: TLiteralCache; const S: string; Paths: Boolean): TObject;
var
  H: Integer;
begin
  { only literals have a negative reference count: their address identifies the text while the program runs }
  if (S = '') or (StringRefCount(S) >= 0) then
  begin
    Result := Build(S, Paths);
    Scope.Own(Result);
    Exit;
  end;
  H := (PtrUInt(Pointer(S)) shr 3) and High(Cache);
  Result := FindCached(Cache[H], S);
  if Result = nil then Result := AddCached(Cache, S, H, Paths);
end;

function RulesOf(const S: string): TRuleSet;
begin
  Result := TRuleSet(Cached(RuleCache, S, False));
end;

function PathOf(const S: string): TFieldPath;
begin
  Result := TFieldPath(Cached(PathCache, S, True));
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
  E: PExtension;
  C: Char;
  Id: TRuleId;
begin
  if Name = '' then Bad('Rule without a name');
  for C in Name do
    if not (C in ['a'..'z', '0'..'9', '_']) then Bad('A rule name must use lowercase letters, numbers and "_": ' + Name);
  if FindRule(Name, Id) then Bad('The framework already has a rule named ' + Name);
  New(E);
  E^.Name := Name;
  UniqueString(E^.Name);
  E^.Message := Message;
  UniqueString(E^.Message);
  E^.RuleClass := RuleClass;
  E^.Func := Func;
  E^.Implicit := Implicit;
  EnterCriticalSection(Lock);
  E^.Next := Extensions;
  WriteBarrier;
  Extensions := E;
  LeaveCriticalSection(Lock);
end;

procedure FreeCache(var Cache: TLiteralCache);
var
  I: Integer;
  N: PCached;
begin
  for I := 0 to High(Cache) do
    while Cache[I] <> nil do
    begin
      N := Cache[I];
      Cache[I] := N^.Next;
      N^.Obj.Free;
      Dispose(N);
    end;
end;

procedure Setup;
var
  Id, T: TRuleId;
  I: Integer;
  G: TGuid;
begin
  { insertion sort: 100 names, once }
  for Id := Low(TRuleId) to High(TRuleId) do
  begin
    I := Ord(Id);
    while (I > 0) and (CompareStr(RuleNames[Sorted[I - 1]], RuleNames[Id]) > 0) do
    begin
      T := Sorted[I - 1];
      Sorted[I] := T;
      Dec(I);
    end;
    Sorted[I] := Id;
  end;
  CreateGUID(G); { reads from /dev/urandom }
  Seed := PQWord(@G)^ xor (PQWord(PtrUInt(@G) + 8)^ shl 1);
end;

procedure Cleanup;
var
  E: PExtension;
begin
  FreeCache(RuleCache);
  FreeCache(PathCache);
  while Extensions <> nil do
  begin
    E := Extensions;
    Extensions := E^.Next;
    Dispose(E);
  end;
end;

initialization
  InitCriticalSection(Lock);
  Setup;

finalization
  Cleanup;
  DoneCriticalSection(Lock);

end.
