{ Validation, independent of HTTP.

    V := Validator.Make(Data, ['name', 'required|string|max:100',
      'email', 'required|email|' + Rule.Unique('customers').Ignore(Id), 'items.*.qty', 'required|integer|min:1']);
    V.Validate;                 raises EValidation (422) with the messages
    Clean := V.Validated;       only the fields that have rules

  Needs an open scope. One instance per validation, used by one thread. }
unit Clermont.Validation;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils, TypInfo, unicodedata, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Unicode, Clermont.Lang, Clermont.Regex, Clermont.Validation.Checks,
  Clermont.Validation.Dates, Clermont.Validation.Files, Clermont.Validation.Compile;

type
  EValidationRule = Clermont.Validation.Compile.EValidationRule;
  TPresenceQuery = Clermont.Validation.Compile.TPresenceQuery;

  EValidation = class(EHttp)
  public
    { {"field":["message"]} }
    ErrorsJson: string;
    constructor Create(const Msg, AErrorsJson: string);
    { raise EValidation.WithMessages(['email', 'Already registered']); }
    constructor WithMessages(const Pairs: array of string);
  end;

  { Messages per field, in the order they came up }
  TMessageBag = class(TManaged)
  private
    FMap: TStringMap;
    FLists: array of TStringArray;
    FCount: Integer;
  public
    constructor Create;
    procedure Add(const Field, Message: string);
    { '' = the very first one. Accepts a wildcard: 'items.*' }
    function First(const Field: string = ''): string;
    function Get(const Field: string): TStringArray;
    function Has(const Field: string): Boolean;
    function HasAny(const Fields: array of string): Boolean;
    function All: TStringArray;
    function Keys: TStringArray;
    function Any: Boolean;
    function IsEmpty: Boolean;
    function ToJson: string;
    { "first message (and N more errors)" }
    function Summary: string;
    property Count: Integer read FCount;
  end;

  { A file inside the validated data. In JSON it shows up as the original name }
  TUploadedValue = class(TJson)
  public
    UploadedFile: TUploadedFile;
    constructor Make(AFile: TUploadedFile);
  end;

  TValidator = class;

  { Accepts text or a translation key ('validation.cpf') }
  TRuleFail = procedure(const Message: string) of object;

  { App rule:
      procedure TUppercase.Validate(const Attribute: string; Value: TJson; Fail: TRuleFail);
      begin
        if not IsUppercase(Value.AsString) then Fail(':attribute has to be uppercase.');
      end;
    Usage: 'required|' + Rule.Use(TUppercase.Create), or by name, after Validator.Extend('uppercase', TUppercase) }
  TRule = class(TManaged)
  private
    FValidator: TValidator;
    FParams: TStringArray;
    FSerial: Int64;
    FPrior, FAfter: TRule;
  public
    constructor Create; virtual;
    destructor Destroy; override;
    { Value is nil if the field was not sent (only happens in an implicit rule) }
    procedure Validate(const Attribute: string; Value: TJson; Fail: TRuleFail); virtual; abstract;
    { True: runs even when the field is missing or empty }
    class function Implicit: Boolean; virtual;
    { the running validator; Validator.Data has every field }
    property Validator: TValidator read FValidator;
    { arguments: 'cpf:formatted' -> ['formatted'] }
    property Params: TStringArray read FParams;
  end;
  TRuleClass = class of TRule;

  TRuleFunc = function(const Attribute: string; Value: TJson; const Params: TStringArray): Boolean;
  { Item: the list element that holds the field; without a wildcard, the data itself }
  TRuleCondition = function(Input, Item: TJson): Boolean of object;
  TValidatorHook = procedure(Validator: TValidator) of object;
  TTextsFunc = function: TStringArray of object;

  { Validated data, with shortcuts }
  TValidatedInput = class(TManaged)
  private
    FData: TJson;
  public
    function All: TJson;
    { dotted names reach into nested values }
    function Only(const Fields: array of string): TJson;
    function AllExcept(const Fields: array of string): TJson;
    function Has(const Field: string): Boolean;
    { name, value pairs }
    function Merge(const Pairs: array of const): TValidatedInput;
    function Merge(Other: TJson): TValidatedInput;
  end;

  TValidator = class(TManaged)
  private
    type
      TEntry = record
        Path: TFieldPath;
        Rules: TRuleSet;
        Conditional: Boolean;
        Condition: TRuleCondition;
        Overlaps: Boolean;
      end;
      { values of a wildcard pattern, for distinct, in_array, unique and exists }
      TValueSet = class(TManaged)
      public
        Rule: TCompiledRule;
        Path: TFieldPath;
        Map: TStringMap;
        Truthy, Falsy, Nullish, Trues, Falses, Nulls: Integer;
      end;
      TLargeNode = class(TManaged)
      public
        Node: TJson;
        Items: array of TJson;
        Map: TStringMap;
      end;
      TCustomRule = class(TManaged)
      public
        Rule: TCompiledRule;
        Obj: TRule;
      end;
    var
      FData: TJson;
      FFiles: TUploadedFiles;
      FEntries: array of TEntry;
      FEntryCount: Integer;
      FMessages, FAttributes: TStringArray;
      FBag: TMessageBag;
      FAfter: array of TValidatorHook;
      FDone, FRunning, FStopOnFirst, FUnknown: Boolean;
      FExcluded: TStringMap;
      FSets: array of TValueSet;
      FCustom: array of TCustomRule;
      FLarge: array[0..3] of TLargeNode;
      FLargeNext: Integer;
      FQueries, FRegexBudget: Integer;
      { current field }
      FEntry: Integer;
      FPath: TFieldPath;
      FNode: TJson;
      FChain: array[0..MaxPath] of TJson; { [n] = value after n segments; [0] = root }
      FAt: array[0..MaxPath - 1] of Integer; { position of the wildcard in a list }
      FFlags: TRuleFlags;
      FSet: TRuleSet;
      FQuiet, FCustomFailed: Boolean;
      FCustomRule: TCompiledRule;
    procedure SetFiles(const Value: TUploadedFiles);
    procedure AddEntry(const Field, ARules: string);
    procedure FindOverlaps;
    procedure RunAll;
    procedure Run;
    procedure Expand(Seg: Integer);
    procedure Current(Entry: Integer);
    procedure ApplyRules(ASet: TRuleSet; var Failed: Boolean);
    function Check(R: TCompiledRule): Boolean;
    function CheckMore(R: TCompiledRule): Boolean;
    function Overlapping(Entry: Integer; out Failed: Boolean): Boolean;
    function CheckAnyOf(R: TCompiledRule): Boolean;
    function CheckPassword(R: TCompiledRule): Boolean;
    function CheckFile(R: TCompiledRule): Boolean;
    function CheckDimensions(R: TCompiledRule; F: TUploadedFile): Boolean;
    function CheckDates(R: TCompiledRule): Boolean;
    function CheckCompare(R: TCompiledRule): Boolean;
    function CheckCustom(R: TCompiledRule): Boolean;
    function CheckDistinct(R: TCompiledRule): Boolean;
    function CheckInArray(R: TCompiledRule): Boolean;
    function CheckPresence(R: TCompiledRule): Boolean;
    function CheckArrayKeys(R: TCompiledRule): Boolean;
    procedure CustomFail(const Message: string);
    function Step(Node: TJson; const Seg: string; Index: Integer): TJson;
    function Large(Node: TJson): TLargeNode;
    function NewLarge(Node: TJson): TLargeNode;
    function LastOfKey(Parent, Item: TJson): Boolean;
    { value of another field, using the current field's wildcards }
    function Field(P: TFieldPath): TJson;
    function FieldName(P: TFieldPath): string;
    function SegName(I: Integer): string;
    function CurrentName: string;
    function KeyAt(Level: Integer): string;
    function ConcreteMatch(P: TFieldPath): Boolean;
    function IsExcluded: Boolean;
    procedure Exclude;
    function SizeOrder(Node: TJson; const N: TNumParam; out Order: Integer): Boolean;
    function OtherMatches(R: TCompiledRule): Boolean;
    procedure Gather(P: TFieldPath; Seg: Integer; Node: TJson; ASet: TValueSet; Mode: Integer);
    function ValuesOf(R: TCompiledRule; P: TFieldPath; Mode: Integer; out Fresh: Boolean): TValueSet;
    procedure Batch(R: TCompiledRule; ASet: TValueSet; const Q: TPresenceQuery);
    function Ask(const Q: TPresenceQuery): Int64;
    procedure FailRule(R: TCompiledRule; const Key: string);
    function Template(const Key: string; Size: Boolean): string;
    function InlineMessage(const Key: string; out Msg: string): Boolean;
    function Replacements(R: TCompiledRule; const Text: string): TStringArray;
    function Display(const Name, Pattern: string): string;
    function DisplayField(P: TFieldPath): string;
    function DisplayValue(const AField, Value: string): string;
    function SizeType: string;
    procedure CheckUnknown(Node: TJson; const Active: array of Integer; Depth: Integer; const Prefix: string);
    function Build(Node, Parent: TJson; const Active: array of Integer; Depth: Integer): TJson;
    function Copy_(Node: TJson): TJson;
    function IsOut(Node: TJson): Boolean;
    function Expands(E, Seg: Integer; Node, Parent: TJson): Boolean;
    function Applies(E: Integer; Node, Parent: TJson): Boolean;
    function Bag: TMessageBag;
    function Data_: TJson;
  public
    { Rules: field, rules pairs. Messages: 'field.rule' (or just 'rule', or just 'field'), text pairs.
      Attributes: field, name for the messages pairs }
    constructor Make(AData: TJson; const Rules, Messages, Attributes: array of string); overload;
    constructor Make(AData: TJson; const Rules: array of string); overload;
    function StopOnFirstFailure(Value: Boolean = True): TValidator;
    { rejects submitted fields that have no rule }
    function FailOnUnknownFields(Value: Boolean = True): TValidator;
    { runs after the rules, with or without errors: use V.Errors.Add }
    function After(Hook: TValidatorHook): TValidator;
    { rules that only apply if the condition is true }
    function Sometimes(const AField, ARules: string; Condition: TRuleCondition): TValidator; overload;
    function Sometimes(const AFields: array of string; const ARules: string; Condition: TRuleCondition): TValidator; overload;
    function Sometimes(const AField, ARules: string; Condition: Boolean): TValidator; overload;
    function Passes: Boolean;
    function Fails: Boolean;
    function Errors: TMessageBag;
    { raises EValidation if there is any error }
    procedure Validate;
    function Validated: TJson;
    function Safe: TValidatedInput;
    { value of a data field ('customer.name'); nil if it was not sent }
    function GetValue(const AField: string): TJson;
    property Data: TJson read Data_;
    { multipart files; "photos[]" becomes photos.0, photos.1 }
    property Files: TUploadedFiles read FFiles write SetFiles;
    { called only when there is an error, so the texts are not built on every request }
  public
    MessagesFrom, AttributesFrom: TTextsFunc;
  end;

  { Facade }
  Validator = class
  public
    class function Make(Data: TJson; const Rules: array of string): TValidator; static; overload;
    class function Make(Data: TJson; const Rules, Messages: array of string): TValidator; static; overload;
    class function Make(Data: TJson; const Rules, Messages, Attributes: array of string): TValidator; static; overload;
    { validates and returns the clean data }
    class function Validate(Data: TJson; const Rules: array of string): TJson; static;
    { at boot: rule by name }
    class procedure Extend(const Name: string; RuleClass: TRuleClass); static; overload;
    class procedure Extend(const Name: string; Func: TRuleFunc; const Message: string = ''); static; overload;
    { tests: active_url and email:dns accept any well-formed name }
    class procedure FakeDnsLookups(Value: Boolean = True); static;
  end;

  { ---- fluent builders: they become rule text, with quoted arguments ----
    They are records: nothing to free. They concatenate with text: 'required|' + Rule.Unique('customers').Ignore(5) }

  TDatabaseRule = record
  private
    FKind, FTable, FColumn, FIgnore, FIdColumn, FWheres: string;
    function Add(const Column, Value: string): TDatabaseRule;
  public
    { unique only. An empty or 0 Id ignores nothing }
    function Ignore(Id: Int64; const IdColumn: string = 'id'): TDatabaseRule; overload;
    function Ignore(const Id: string; const IdColumn: string = 'id'): TDatabaseRule; overload;
    function Where(const Column, Value: string): TDatabaseRule; overload;
    function Where(const Column: string; Value: Int64): TDatabaseRule; overload;
    function Where(const Column: string; Value: Boolean): TDatabaseRule; overload;
    function WhereNot(const Column, Value: string): TDatabaseRule; overload;
    function WhereNot(const Column: string; Value: Int64): TDatabaseRule; overload;
    function WhereNull(const Column: string): TDatabaseRule;
    function WhereNotNull(const Column: string): TDatabaseRule;
    function WhereIn(const Column: string; const Values: array of const): TDatabaseRule;
    function WhereNotIn(const Column: string; const Values: array of const): TDatabaseRule;
    function WithoutTrashed(const Column: string = 'deleted_at'): TDatabaseRule;
    function OnlyTrashed(const Column: string = 'deleted_at'): TDatabaseRule;
    class operator := (const R: TDatabaseRule): string;
    class operator + (const A: string; const R: TDatabaseRule): string;
    class operator + (const R: TDatabaseRule; const A: string): string;
  end;

  { chained rules: Rule.Str.Min(3).Max(50), Rule.Numeric.Between(1, 9), Rule.Date.After('today') }
  TFluentRule = record
  private
    FText: string;
    function Add(const Name: string): TFluentRule;
    function AddNumber(const Name: string; V: Double): TFluentRule;
    function AddList(const Name: string; const V: array of string): TFluentRule;
  public
    { size: characters, value, items or KB, depending on the type }
    function Min(V: Double): TFluentRule;
    function Max(V: Double): TFluentRule;
    function Between(A, B: Double): TFluentRule;
    function Exactly(V: Double): TFluentRule;
    { strings }
    function Alpha(OnlyAscii: Boolean = False): TFluentRule;
    function AlphaDash(OnlyAscii: Boolean = False): TFluentRule;
    function AlphaNumeric(OnlyAscii: Boolean = False): TFluentRule;
    function Ascii: TFluentRule;
    function Lowercase: TFluentRule;
    function Uppercase: TFluentRule;
    function StartsWith(const V: array of string): TFluentRule;
    function EndsWith(const V: array of string): TFluentRule;
    function DoesntStartWith(const V: array of string): TFluentRule;
    function DoesntEndWith(const V: array of string): TFluentRule;
    { numbers }
    function Decimal(AMin: Integer; AMax: Integer = -1): TFluentRule;
    function Digits(V: Integer): TFluentRule;
    function DigitsBetween(A, B: Integer): TFluentRule;
    function MultipleOf(V: Double): TFluentRule;
    function GreaterThan(const Field: string): TFluentRule;
    function GreaterThanOrEqualTo(const Field: string): TFluentRule;
    function LessThan(const Field: string): TFluentRule;
    function LessThanOrEqualTo(const Field: string): TFluentRule;
    function Same(const Field: string): TFluentRule;
    function Different(const Field: string): TFluentRule;
    { dates: text, another field or today, +7 days... }
    function After(const D: string): TFluentRule; overload;
    function After(D: TDateTime): TFluentRule; overload;
    function AfterOrEqual(const D: string): TFluentRule; overload;
    function AfterOrEqual(D: TDateTime): TFluentRule; overload;
    function Before(const D: string): TFluentRule; overload;
    function Before(D: TDateTime): TFluentRule; overload;
    function BeforeOrEqual(const D: string): TFluentRule; overload;
    function BeforeOrEqual(D: TDateTime): TFluentRule; overload;
    function AfterToday: TFluentRule;
    function TodayOrAfter: TFluentRule;
    function BeforeToday: TFluentRule;
    function TodayOrBefore: TFluentRule;
    function Past: TFluentRule;
    function Future: TFluentRule;
    class operator := (const R: TFluentRule): string;
    class operator + (const A: string; const R: TFluentRule): string;
    class operator + (const R: TFluentRule; const A: string): string;
  end;

  TDimensionsRule = record
  private
    FText: string;
    function Add(const Name: string; V: Double): TDimensionsRule;
  public
    function Width(V: Integer): TDimensionsRule;
    function Height(V: Integer): TDimensionsRule;
    function MinWidth(V: Integer): TDimensionsRule;
    function MinHeight(V: Integer): TDimensionsRule;
    function MaxWidth(V: Integer): TDimensionsRule;
    function MaxHeight(V: Integer): TDimensionsRule;
    { width / height: 3 / 2 }
    function Ratio(V: Double): TDimensionsRule;
    function MinRatio(V: Double): TDimensionsRule;
    function MaxRatio(V: Double): TDimensionsRule;
    function RatioBetween(A, B: Double): TDimensionsRule;
    class operator := (const R: TDimensionsRule): string;
    class operator + (const A: string; const R: TDimensionsRule): string;
    class operator + (const R: TDimensionsRule; const A: string): string;
  end;

  { the value must be the name of an enumeration item, as the framework writes it in JSON }
  TEnumRule = record
  private
    FInfo: PTypeInfo;
    FOnly, FExcept: array of Integer;
    function Text: string;
  public
    { Only([Ord(stActive), Ord(stPending)]) }
    function Only(const Items: array of Integer): TEnumRule;
    function AllExcept(const Items: array of Integer): TEnumRule;
    class operator := (const R: TEnumRule): string;
    class operator + (const A: string; const R: TEnumRule): string;
    class operator + (const R: TEnumRule; const A: string): string;
  end;

  TPasswordRule = record
  private
    FMin, FMax: Integer;
    FOptions: string;
    function Text: string;
    function Add(const Option: string): TPasswordRule;
  public
    function Max(V: Integer): TPasswordRule;
    function Letters: TPasswordRule;
    function MixedCase: TPasswordRule;
    function Numbers: TPasswordRule;
    function Symbols: TPasswordRule;
    { needs the UncompromisedVerifier hook }
    function Uncompromised(Threshold: Integer = 0): TPasswordRule;
    class operator := (const R: TPasswordRule): string;
    class operator + (const A: string; const R: TPasswordRule): string;
    class operator + (const R: TPasswordRule; const A: string): string;
  end;

  { "File" is a reserved word in Pascal: use Rule.FileTypes, Rule.AnyFile or Rule.Image }
  TFileRule = record
  private
    FText, FMin, FMax: string;
    function Text: string;
    function Add(const S: string): TFileRule;
  public
    { KB, or text with a unit: '500kb', '10mb' (1 mb = 1000 KB) }
    function Min(Kb: Integer): TFileRule; overload;
    function Min(const Size: string): TFileRule; overload;
    function Max(Kb: Integer): TFileRule; overload;
    function Max(const Size: string): TFileRule; overload;
    function Extensions(const List: array of string): TFileRule;
    function Encoding(const Name: string): TFileRule;
    function Dimensions(const D: TDimensionsRule): TFileRule;
    class operator := (const R: TFileRule): string;
    class operator + (const A: string; const R: TFileRule): string;
    class operator + (const R: TFileRule; const A: string): string;
  end;

  TEmailRule = record
  private
    FModes: string;
    function Add(const Mode: string): TEmailRule;
  public
    function RfcCompliant(AStrict: Boolean = False): TEmailRule;
    function Strict: TEmailRule;
    { needs the DnsLookup hook }
    function ValidateMxRecord: TEmailRule;
    function WithNativeValidation: TEmailRule;
    class operator := (const R: TEmailRule): string;
    class operator + (const A: string; const R: TEmailRule): string;
    class operator + (const R: TEmailRule; const A: string): string;
  end;

  Rule = class
  public
    { empty column = last segment of the field name }
    class function Unique(const Table: string; const Column: string = ''): TDatabaseRule; static;
    class function Exists(const Table: string; const Column: string = ''): TDatabaseRule; static;
    { "in" is a reserved word }
    class function InList(const Values: array of const): string; static;
    class function NotInList(const Values: array of const): string; static;
    class function Contains(const Values: array of const): string; static;
    class function DoesntContain(const Values: array of const): string; static;
    class function ArrayKeys(const Keys: array of string): string; static;
    class function RequiredArrayKeys(const Keys: array of string): string; static;
    class function RequiredIf(Condition: Boolean): string; static;
    class function RequiredUnless(Condition: Boolean): string; static;
    class function ExcludeIf(Condition: Boolean): string; static;
    class function ExcludeUnless(Condition: Boolean): string; static;
    class function ProhibitedIf(Condition: Boolean): string; static;
    class function ProhibitedUnless(Condition: Boolean): string; static;
    class function When(Condition: Boolean; const Rules: string; const ElseRules: string = ''): string; static;
    { one matching set is enough: Rule.AnyOf(['string|email', 'string|alpha_dash|min:6']) }
    class function AnyOf(const Rules: array of string): string; static;
    { with delimiters: Rule.Regex('/^[a-z|]+$/i') }
    class function Regex(const Pattern: string): string; static;
    class function NotRegex(const Pattern: string): string; static;
    { Rule.Enum(TypeInfo(TStatus)) }
    class function Enum(Info: PTypeInfo): TEnumRule; static;
    class function Dimensions: TDimensionsRule; static;
    class function Str: TFluentRule; static;
    class function Numeric(Strict: Boolean = False): TFluentRule; static;
    class function Int(Strict: Boolean = False): TFluentRule; static;
    class function List: TFluentRule; static;
    class function Date(const Format: string = ''): TFluentRule; static;
    class function Email: TEmailRule; static;
    class function AnyFile: TFileRule; static;
    { extensions or MIME types, checked against the content }
    class function FileTypes(const Types: array of string): TFileRule; static;
    class function Image(AllowSvg: Boolean = False): TFileRule; static;
    { rule object: valid as long as the object lives (in the request scope) }
    class function Use(Obj: TRule): string; static;
    { ['required', Rule.X...] -> a single string }
    class function All(const Rules: array of string): string; static;
  end;

  Password = class
  public
    class function Min(Size: Integer): TPasswordRule; static;
    { default rule of the app. Call SetDefaults at boot only }
    class procedure SetDefaults(const R: TPasswordRule); static;
    class function Defaults: string; static;
  end;

  TDnsKind = (dnsAddress, dnsMail);

var
  { ---- hooks, set at boot ---- }
  { how many distinct values of Column exist among Values. Set by Clermont.Validation.Db }
  PresenceVerifier: function(const Q: TPresenceQuery): Int64 = nil;
  { does the password match the signed-in user's? Guard = the rule argument. Set by the auth module }
  CurrentPasswordVerifier: function(const APassword, Guard: string): Boolean = nil;
  { does the name have an A/AAAA (dnsAddress) or MX (dnsMail) record? }
  DnsLookup: function(const Host: string; Kind: TDnsKind): Boolean = nil;
  { True if the password appeared in leaks at most Threshold times }
  UncompromisedVerifier: function(const APassword: string; Threshold: Integer): Boolean = nil;
  { clock for the date rules; replace it in tests }
  ValidationNow: function: TDateTime = nil;
  { validation stops at this total number of messages: a huge list full of errors does not become a huge response }
  MaxValidationErrors: Integer = 1000;
  { unique/exists queries in one validation; past this the value is rejected }
  MaxPresenceQueries: Integer = 2000;

implementation

const
  { above this size, a list or object gets an index for lookup by position or name }
  LargeSize = 32;
  PresenceChunk = 500;

  { rules a file never passes }
  TextRules = [rkActiveUrl..rkBase64, rkBoolean, rkContains, rkDate, rkDateFormat, rkDecimal, rkDigits, rkDigitsBetween,
    rkDoesntContain..rkEmail, rkEndsWith, rkEnum, rkExists, rkHexColor, rkIn..rkLowercase, rkMacAddress, rkMaxDigits,
    rkMinDigits, rkMultipleOf, rkNotRegex, rkNumeric, rkRegex, rkRequiredArrayKeys, rkStartsWith..rkUuid] - [rkAnyOf];

  { regex steps per validation (about 0.5 s in the worst case) }
  RegexBudget = 50 * 1000 * 1000;
  { a key name sent by the client, in the messages }
  MaxKeyName = 100;

  { comparison modes of the sets }
  smStrict = 1;
  smNoCase = 2;
  smText = 4;

threadvar
  { rules passed through Rule.Use in this thread }
  LiveRules: TRule;

var
  { unique in the process: a string taken to another thread never finds the wrong rule }
  NextSerial: Int64 = 0;
  FakeDns: Boolean = False;
  DefaultPassword: string = '';

procedure Bad(const Msg: string);
begin
  raise EValidationRule.Create(Msg);
end;

{ ---------- values ---------- }

function IsFile(N: TJson): Boolean; inline;
begin
  Result := N.ClassType = TUploadedValue;
end;

function IsNull(N: TJson): Boolean; inline;
begin
  Result := (N = nil) or (N.Kind = jkNull);
end;

function IsContainer(N: TJson): Boolean; inline;
begin
  Result := (N <> nil) and (N.Kind in [jkArray, jkObject]);
end;

{ a number, or numeric text that TryFloat can read }
function IsNumeric(N: TJson): Boolean;
var
  F: Double;
begin
  if (N = nil) or IsFile(N) then Exit(False);
  case N.Kind of
    jkNumber: Result := N.TryFloat(F);
    jkString: Result := (Length(N.Text) < 400) and IsNumberText(N.Text) and N.TryFloat(F);
  else
    Result := False;
  end;
end;

{ value as text }
function TextOf(N: TJson): string;
var
  C: Char;
begin
  if IsNull(N) then Exit('');
  case N.Kind of
    jkBool: if N.Text = 'true' then Result := '1' else Result := '';
    jkNumber:
      begin
        for C in N.Text do
          if C in ['.', 'e', 'E'] then Exit(CanonicalNumber(N.Text));
        Result := N.Text;
      end;
    jkString: Result := N.Text;
  else
    Result := '';
  end;
end;

function Filled(N: TJson): Boolean;
begin
  if N = nil then Exit(False);
  case N.Kind of
    jkNull: Result := False;
    jkString: Result := IsFile(N) or not IsBlankText(N.Text);
    jkArray, jkObject: Result := N.Count > 0;
  else
    Result := True;
  end;
end;

function IsAccepted(N: TJson): Boolean;
begin
  if (N = nil) or IsFile(N) then Exit(False);
  case N.Kind of
    jkBool: Result := N.Text = 'true';
    jkNumber: Result := N.Text = '1';
    jkString: Result := (N.Text = '1') or (N.Text = 'true') or (N.Text = 'on') or (N.Text = 'yes');
  else
    Result := False;
  end;
end;

function IsDeclined(N: TJson): Boolean;
begin
  if (N = nil) or IsFile(N) then Exit(False);
  case N.Kind of
    jkBool: Result := N.Text = 'false';
    jkNumber: Result := N.Text = '0';
    jkString: Result := (N.Text = '0') or (N.Text = 'false') or (N.Text = 'off') or (N.Text = 'no');
  else
    Result := False;
  end;
end;

function IsTruthy(N: TJson): Boolean;
begin
  if IsNull(N) then Exit(False);
  case N.Kind of
    jkBool: Result := N.Text = 'true';
    jkNumber: Result := CanonicalNumber(N.Text) <> '0';
    jkString: Result := IsFile(N) or ((N.Text <> '') and (N.Text <> '0'));
  else
    Result := N.Count > 0;
  end;
end;

{ same type and same value; missing counts as null }
function SameValue(A, B: TJson): Boolean;
var
  X, Y: TJson;
  Order: Integer;

  function IsFloat(const S: string): Boolean;
  var
    C: Char;
  begin
    for C in S do
      if C in ['.', 'e', 'E'] then Exit(True);
    Result := False;
  end;

begin
  if IsNull(A) or IsNull(B) then Exit(IsNull(A) and IsNull(B));
  if (A.Kind <> B.Kind) or (IsFile(A) <> IsFile(B)) then Exit(False);
  if IsFile(A) then Exit(TUploadedValue(A).UploadedFile = TUploadedValue(B).UploadedFile);
  case A.Kind of
    jkNumber:
      Result := (A.Text = B.Text) or
        ((IsFloat(A.Text) = IsFloat(B.Text)) and CompareNumbers(A.Text, B.Text, Order) and (Order = 0));
    jkArray, jkObject:
      begin
        if A.Count <> B.Count then Exit(False);
        X := A.First;
        Y := B.First;
        while X <> nil do
        begin
          if ((A.Kind = jkObject) and (X.Key <> Y.Key)) or not SameValue(X, Y) then Exit(False);
          X := X.Next;
          Y := Y.Next;
        end;
        Result := True;
      end;
  else
    Result := A.Text = B.Text;
  end;
end;

{ equality between a value and a rule argument, regardless of type. Booleans never match: contains:admin rejects [true] }
function LooseText(N: TJson; const S: string): Boolean;
var
  Order: Integer;
begin
  if IsNull(N) then Exit(S = '');
  if N.Kind in [jkBool, jkArray, jkObject] then Exit(False);
  if N.Text = S then Exit(True);
  if (S = '') or not (S[1] in ['0'..'9', '+', '-', '.']) then Exit(False);
  Result := IsNumeric(N) and CompareNumbers(N.Text, S, Order) and (Order = 0);
end;

{ short integer, without going through Val }
function QuickInt(const S: string; out V: Int64): Boolean;
var
  P, Stop: PChar;
begin
  V := 0;
  P := PChar(S);
  Stop := P + Length(S);
  if (P = Stop) or (Stop - P > 18) then Exit(False);
  if P^ = '-' then Inc(P);
  if P = Stop then Exit(False);
  while P < Stop do
  begin
    if not (P^ in ['0'..'9']) then Exit(False);
    V := V * 10 + Ord(P^) - 48;
    Inc(P);
  end;
  if S[1] = '-' then V := -V;
  Result := True;
end;

{ an integer TryInt can read: no spaces, "+", leading zeros or decimal part }
function IsInteger(N: TJson; Strict: Boolean): Boolean;
var
  V: Int64;
  S: string;
begin
  if IsFile(N) or not ((N.Kind = jkNumber) or ((N.Kind = jkString) and not Strict)) then Exit(False);
  if not (QuickInt(N.Text, V) or N.TryInt(V)) then Exit(False);
  S := N.Text;
  Result := (S[1] <> '0') or (Length(S) = 1);
  if Result and (S[1] = '-') then Result := (S = '-0') or (S[2] <> '0');
end;

function CountOf(N: TJson): Integer; inline;
begin
  Result := N.Count;
end;

function NowLocal: TDateTime;
begin
  if ValidationNow <> nil then Result := ValidationNow() else Result := Now;
end;

{ ---------- EValidation ---------- }

constructor EValidation.Create(const Msg, AErrorsJson: string);
begin
  inherited Create(422, Msg);
  ErrorsJson := AErrorsJson;
end;

constructor EValidation.WithMessages(const Pairs: array of string);
var
  B: TMessageBag;
  I: Integer;
begin
  BeginScope;
  try
    B := TMessageBag.Create;
    for I := 0 to Length(Pairs) div 2 - 1 do B.Add(Pairs[I * 2], Pairs[I * 2 + 1]);
    Create(B.Summary, B.ToJson);
  finally
    EndScope;
  end;
end;

{ ---------- TMessageBag ---------- }

constructor TMessageBag.Create;
begin
  FMap := TStringMap.Create;
end;

procedure TMessageBag.Add(const Field, Message: string);
var
  I, N, K: Integer;
begin
  I := FMap.Need(Field);
  if I >= Length(FLists) then SetLength(FLists, I * 2 + 4);
  N := Length(FLists[I]);
  { a field never repeats the same message }
  if N < 50 then
    for K := 0 to N - 1 do
      if FLists[I][K] = Message then Exit;
  SetLength(FLists[I], N + 1);
  FLists[I][N] := Message;
  Inc(FCount);
end;

function TMessageBag.Get(const Field: string): TStringArray;
var
  I, K, N: Integer;
begin
  Result := nil;
  if Pos('*', Field) = 0 then
  begin
    I := FMap.IndexOf(Field);
    if I >= 0 then Result := Copy(FLists[I]);
    Exit;
  end;
  for I := 0 to FMap.Count - 1 do
    if MatchesPattern(Field, FMap.Keys[I]) then
      for K := 0 to High(FLists[I]) do
      begin
        N := Length(Result);
        SetLength(Result, N + 1);
        Result[N] := FLists[I][K];
      end;
end;

function TMessageBag.First(const Field: string): string;
var
  L: TStringArray;
begin
  Result := '';
  if Field = '' then
  begin
    if FCount > 0 then Result := FLists[0][0];
    Exit;
  end;
  L := Get(Field);
  if L <> nil then Result := L[0];
end;

function TMessageBag.Has(const Field: string): Boolean;
begin
  if Pos('*', Field) = 0 then Result := FMap.IndexOf(Field) >= 0
  else Result := Get(Field) <> nil;
end;

function TMessageBag.HasAny(const Fields: array of string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Fields) do
    if Has(Fields[I]) then Exit(True);
  Result := False;
end;

function TMessageBag.All: TStringArray;
var
  I, K, N: Integer;
begin
  Result := nil;
  SetLength(Result, FCount);
  N := 0;
  for I := 0 to FMap.Count - 1 do
    for K := 0 to High(FLists[I]) do
    begin
      Result[N] := FLists[I][K];
      Inc(N);
    end;
end;

function TMessageBag.Keys: TStringArray;
begin
  Result := Copy(FMap.Keys, 0, FMap.Count);
end;

function TMessageBag.Any: Boolean;
begin
  Result := FCount > 0;
end;

function TMessageBag.IsEmpty: Boolean;
begin
  Result := FCount = 0;
end;

function TMessageBag.ToJson: string;
var
  W: TJsonWriter;
  I, K: Integer;
begin
  W.Buf := '';
  W.Len := 0;
  W.Ch('{');
  for I := 0 to FMap.Count - 1 do
  begin
    if I > 0 then W.Ch(',');
    W.Text(FMap.Keys[I]);
    W.Add(':[');
    for K := 0 to High(FLists[I]) do
    begin
      if K > 0 then W.Ch(',');
      W.Text(FLists[I][K]);
    end;
    W.Ch(']');
  end;
  W.Ch('}');
  Result := W.Done;
end;

function TMessageBag.Summary: string;
begin
  if FCount = 0 then Exit(Trans('The given data was invalid.'));
  Result := First;
  if FCount = 2 then Result := Result + ' ' + TransChoice('(and :count more error)', 1)
  else if FCount > 2 then Result := Result + ' ' + TransChoice('(and :count more errors)', FCount - 1);
end;

{ ---------- TUploadedValue, TRule ---------- }

constructor TUploadedValue.Make(AFile: TUploadedFile);
begin
  inherited New(jkString, AFile.ClientName);
  UploadedFile := AFile;
end;

constructor TRule.Create;
begin
end;

destructor TRule.Destroy;
begin
  if FSerial <> 0 then
  begin
    if FPrior <> nil then FPrior.FAfter := FAfter else LiveRules := FAfter;
    if FAfter <> nil then FAfter.FPrior := FPrior;
  end;
  inherited Destroy;
end;

class function TRule.Implicit: Boolean;
begin
  Result := False;
end;

{ ---------- TValidatedInput ---------- }

function CloneJson(N: TJson): TJson;
var
  C: TJson;
begin
  if IsFile(N) then Exit(TUploadedValue.Make(TUploadedValue(N).UploadedFile));
  if not IsContainer(N) then Exit(TJson.New(N.Kind, N.Text));
  Result := TJson.New(N.Kind);
  C := N.First;
  while C <> nil do
  begin
    Result.Add(C.Key, CloneJson(C));
    C := C.Next;
  end;
end;

type
  TPathList = array of TFieldPath;

function PathsOf(const Fields: array of string): TPathList;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(Fields));
  for I := 0 to High(Fields) do Result[I] := PathOf(Fields[I]);
end;

{ Keep: only what the paths name stays; otherwise, what they name goes. Depth = segments already walked }
function Filter(N: TJson; const Paths: TPathList; Depth: Integer; Keep: Boolean): TJson;
var
  C, R: TJson;
  Sub: TPathList;
  P: TFieldPath;
  Whole: Boolean;
  I, Count: Integer;
  Key: string;
begin
  Result := TJson.New(N.Kind);
  C := N.First;
  I := 0;
  while C <> nil do
  begin
    if N.Kind = jkArray then Key := IntToStr(I) else Key := C.Key;
    Sub := nil;
    SetLength(Sub, Length(Paths));
    Count := 0;
    Whole := False;
    for P in Paths do
      if (Length(P.Segs) > Depth) and (P.Segs[Depth] = Key) then
        if Length(P.Segs) = Depth + 1 then Whole := True
        else
        begin
          Sub[Count] := P;
          Inc(Count);
        end;
    SetLength(Sub, Count);
    R := nil;
    if Keep then
    begin
      if Whole then R := CloneJson(C)
      else if (Sub <> nil) and IsContainer(C) then
      begin
        R := Filter(C, Sub, Depth + 1, True);
        if R.Count = 0 then R := nil;
      end;
    end
    else if not Whole then
    begin
      if (Sub <> nil) and IsContainer(C) then R := Filter(C, Sub, Depth + 1, False) else R := CloneJson(C);
    end;
    if R <> nil then Result.Add(Key, R);
    Inc(I);
    C := C.Next;
  end;
end;

function TValidatedInput.All: TJson;
begin
  Result := FData;
end;

function TValidatedInput.Only(const Fields: array of string): TJson;
begin
  Result := Filter(FData, PathsOf(Fields), 0, True);
end;

function TValidatedInput.AllExcept(const Fields: array of string): TJson;
begin
  Result := Filter(FData, PathsOf(Fields), 0, False);
end;

function TValidatedInput.Has(const Field: string): Boolean;
begin
  Result := Only([Field]).Count > 0;
end;

function TValidatedInput.Merge(Other: TJson): TValidatedInput;
var
  C: TJson;
begin
  Result := TValidatedInput.Create;
  { drop what is being replaced; add the new one }
  Result.FData := TJson.New(jkObject);
  C := FData.First;
  while C <> nil do
  begin
    if Other.Find(C.Key) = nil then Result.FData.Add(C.Key, CloneJson(C));
    C := C.Next;
  end;
  C := Other.First;
  while C <> nil do
  begin
    Result.FData.Add(C.Key, CloneJson(C));
    C := C.Next;
  end;
end;

function TValidatedInput.Merge(const Pairs: array of const): TValidatedInput;
var
  O, V: TJson;
  Name: string;
  I: Integer;
begin
  if Odd(Length(Pairs)) then raise EValidationRule.Create('Merge: expected name, value pairs');
  O := TJson.New(jkObject);
  for I := 0 to Length(Pairs) div 2 - 1 do
  begin
    Name := ConstToString(Pairs[I * 2]);
    case Pairs[I * 2 + 1].VType of
      vtInteger, vtInt64, vtQWord, vtExtended, vtCurrency:
        V := TJson.New(jkNumber, ConstToString(Pairs[I * 2 + 1]));
      vtBoolean: if Pairs[I * 2 + 1].VBoolean then V := TJson.New(jkBool, 'true') else V := TJson.New(jkBool, 'false');
      vtPointer: V := TJson.New(jkNull); { nil }
      vtObject:
        if Pairs[I * 2 + 1].VObject is TJson then V := CloneJson(TJson(Pairs[I * 2 + 1].VObject))
        else raise EValidationRule.Create('Merge: value not accepted');
    else
      V := TJson.New(jkString, ConstToString(Pairs[I * 2 + 1]));
    end;
    O.Add(Name, V);
  end;
  Result := Merge(O);
end;

{ ---------- TValidator: setup ---------- }

constructor TValidator.Make(AData: TJson; const Rules, Messages, Attributes: array of string);
var
  I: Integer;
begin
  Make(AData, Rules);
  if Odd(Length(Messages)) then Bad('Messages: expected field.rule, text pairs');
  if Odd(Length(Attributes)) then Bad('Field names: expected field, name pairs');
  SetLength(FMessages, Length(Messages));
  for I := 0 to High(Messages) do FMessages[I] := Messages[I];
  SetLength(FAttributes, Length(Attributes));
  for I := 0 to High(Attributes) do FAttributes[I] := Attributes[I];
end;

constructor TValidator.Make(AData: TJson; const Rules: array of string);
var
  I: Integer;
begin
  Scope; { requires an open scope }
  if Odd(Length(Rules)) then Bad('Validation: expected field, rules pairs');
  if (AData = nil) or not (AData.Kind in [jkObject, jkArray]) then Bad('Validation: the data must be a JSON object');
  FData := AData;
  SetLength(FEntries, Length(Rules) div 2);
  for I := 0 to High(FEntries) do AddEntry(Rules[I * 2], Rules[I * 2 + 1]);
end;

procedure TValidator.AddEntry(const Field, ARules: string);
var
  Before: TScope;
begin
  if FEntryCount = Length(FEntries) then SetLength(FEntries, FEntryCount * 2 + 4);
  Before := EnterScope;
  try
    FEntries[FEntryCount].Path := PathOf(Field);
    FEntries[FEntryCount].Rules := RulesOf(ARules);
  finally
    SwitchScope(Before);
  end;
  Inc(FEntryCount);
  FDone := False;
end;

function TValidator.Data_: TJson;
begin
  Result := FData;
end;

function TValidator.StopOnFirstFailure(Value: Boolean): TValidator;
begin
  FStopOnFirst := Value;
  FDone := False;
  Result := Self;
end;

function TValidator.FailOnUnknownFields(Value: Boolean): TValidator;
begin
  FUnknown := Value;
  FDone := False;
  Result := Self;
end;

function TValidator.After(Hook: TValidatorHook): TValidator;
begin
  SetLength(FAfter, Length(FAfter) + 1);
  FAfter[High(FAfter)] := Hook;
  FDone := False;
  Result := Self;
end;

function TValidator.Sometimes(const AField, ARules: string; Condition: TRuleCondition): TValidator;
begin
  AddEntry(AField, ARules);
  FEntries[FEntryCount - 1].Conditional := True;
  FEntries[FEntryCount - 1].Condition := Condition;
  Result := Self;
end;

function TValidator.Sometimes(const AFields: array of string; const ARules: string; Condition: TRuleCondition): TValidator;
var
  I: Integer;
begin
  for I := 0 to High(AFields) do Sometimes(AFields[I], ARules, Condition);
  Result := Self;
end;

function TValidator.Sometimes(const AField, ARules: string; Condition: Boolean): TValidator;
begin
  if Condition then
  begin
    AddEntry(AField, ARules);
    FEntries[FEntryCount - 1].Overlaps := True;
  end;
  Result := Self;
end;

{ Files go into a copy of the data, at the place the field name points to: photos[], doc[front] }
procedure TValidator.SetFiles(const Value: TUploadedFiles);
var
  F: TUploadedFile;

  procedure Put(F: TUploadedFile);
  var
    P: PChar;
    Node, Next: TJson;
    Seg, NextSeg: string;
    I, N, Level: Integer;
    Last: Boolean;

    { next [segment]; False if there are no more }
    function Read(out S: string): Boolean;
    var
      Start: PChar;
    begin
      Result := P^ = '[';
      if not Result then Exit;
      Inc(P);
      Start := P;
      while not (P^ in [#0, ']']) do Inc(P);
      SetString(S, Start, P - Start);
      if P^ = ']' then Inc(P);
    end;

  begin
    P := PChar(F.Field);
    while not (P^ in [#0, '[']) do Inc(P);
    SetString(Seg, PChar(F.Field), P - PChar(F.Field));
    if Seg = '' then Exit;
    Node := FData;
    Level := 1;
    repeat
      Last := not Read(NextSeg) or (Level = MaxPath);
      Next := nil;
      if Node.Kind = jkObject then Next := Node.Find(Seg)
      else if OnlyDigits(Seg) and TryStrToInt(Seg, N) and (N < Node.Count) then Next := Node.Items[N];
      if Last then
      begin
        { in a list, a repeated index becomes a new item }
        Node.Add(Seg, TUploadedValue.Make(F));
        Exit;
      end;
      if not IsContainer(Next) then
      begin
        I := Ord(jkArray);
        if (NextSeg <> '') and (NextSeg <> '0') then I := Ord(jkObject);
        Next := TJson.New(TJsonKind(I));
        Node.Add(Seg, Next);
      end;
      Node := Next;
      Seg := NextSeg;
      Inc(Level);
    until False;
  end;

begin
  FFiles := Value;
  FDone := False;
  if Length(Value) = 0 then Exit;
  FData := CloneJson(FData);
  for F in Value do Put(F);
end;

{ ---------- TValidator: navigation ---------- }

function TValidator.Large(Node: TJson): TLargeNode;
var
  I: Integer;
  Before: TScope;
begin
  for I := 0 to High(FLarge) do
    if (FLarge[I] <> nil) and (FLarge[I].Node = Node) then Exit(FLarge[I]);
  Before := EnterScope;
  try
    Result := NewLarge(Node);
  finally
    SwitchScope(Before);
  end;
end;

function TValidator.NewLarge(Node: TJson): TLargeNode;
var
  I, K: Integer;
  C: TJson;
begin
  Result := TLargeNode.Create;
  Result.Node := Node;
  SetLength(Result.Items, Node.Count);
  if Node.Kind = jkObject then Result.Map := TStringMap.Create;
  C := Node.First;
  I := 0;
  while C <> nil do
  begin
    Result.Items[I] := C;
    if Result.Map <> nil then
    begin
      { repeated key: the last one wins }
      K := Result.Map.Need(C.Key);
      Result.Map.Values[K] := I;
    end;
    Inc(I);
    C := C.Next;
  end;
  FreeAndNil(FLarge[FLargeNext]);
  FLarge[FLargeNext] := Result;
  FLargeNext := (FLargeNext + 1) and High(FLarge);
end;

function TValidator.Step(Node: TJson; const Seg: string; Index: Integer): TJson;
var
  I: Integer;
  L: TLargeNode;
begin
  Result := nil;
  if Node = nil then Exit;
  case Node.Kind of
    jkObject:
      if Node.Count <= LargeSize then Result := Node.Find(Seg)
      else
      begin
        L := Large(Node);
        I := L.Map.IndexOf(Seg);
        if I >= 0 then Result := L.Items[L.Map.Values[I]];
      end;
    jkArray:
      if (Index >= 0) and (Index < Node.Count) then
        if Node.Count > LargeSize then Result := Large(Node).Items[Index]
        else Result := Node.Items[Index];
  end;
end;

{ JSON with a repeated key: only the last one counts }
function TValidator.LastOfKey(Parent, Item: TJson): Boolean;
begin
  Result := (Parent.Kind <> jkObject) or (Step(Parent, Item.Key, -1) = Item);
end;

function TValidator.SegName(I: Integer): string;
begin
  if not FPath.Star[I] then Result := FPath.Segs[I]
  else if FChain[I].Kind = jkArray then Result := IntToStr(FAt[I])
  else Result := FChain[I + 1].Key;
end;

{ a giant key sent by the client is not repeated in full in every message }
function ShortKey(const S: string): string;
var
  N: Integer;
begin
  if Length(S) <= MaxKeyName then Exit(S);
  N := MaxKeyName;
  while (N > 0) and (Ord(S[N + 1]) and $C0 = $80) do Dec(N);
  Result := Copy(S, 1, N) + '...';
end;

function TValidator.CurrentName: string;
var
  I: Integer;
begin
  if FPath.Stars = 0 then Exit(FPath.Text);
  Result := ShortKey(SegName(0));
  for I := 1 to High(FPath.Segs) do Result := Result + '.' + ShortKey(SegName(I));
end;

{ identity of the value in the data: the node address, without copying names. If missing: the closest node plus the rest of the path }
function NodeKey(Node: TJson): string;
begin
  SetString(Result, PChar(@Node), SizeOf(Node));
end;

function TValidator.KeyAt(Level: Integer): string;
var
  I, K: Integer;
begin
  K := Level;
  while FChain[K] = nil do Dec(K);
  Result := NodeKey(FChain[K]);
  for I := K to Level - 1 do Result := Result + '.' + FPath.Segs[I];
end;

function TValidator.IsExcluded: Boolean;
var
  I: Integer;
begin
  for I := 1 to Length(FPath.Segs) do
    if FExcluded.IndexOf(KeyAt(I)) >= 0 then Exit(True);
  Result := False;
end;

procedure TValidator.Exclude;
begin
  if FExcluded = nil then FExcluded := TStringMap.Create;
  FExcluded.Need(KeyAt(Length(FPath.Segs)));
end;

function TValidator.ConcreteMatch(P: TFieldPath): Boolean;
var
  I: Integer;
begin
  if Length(P.Segs) <> Length(FPath.Segs) then Exit(False);
  for I := 0 to High(P.Segs) do
    if not P.Star[I] and (P.Segs[I] <> SegName(I)) then Exit(False);
  Result := True;
end;

function TValidator.Field(P: TFieldPath): TJson;
var
  I, From, K: Integer;
begin
  From := 0;
  K := -1;
  if P.Stars > 0 then
  begin
    if P.Stars > FPath.Stars then Exit(nil);
    { same start up to the last wildcard (items.*.a and items.*.b): begins at the item already open }
    if P.LastStar < Length(FPath.Segs) then
    begin
      I := 0;
      while (I <= P.LastStar) and (P.Star[I] = FPath.Star[I]) and (P.Segs[I] = FPath.Segs[I]) do Inc(I);
      if I > P.LastStar then From := I;
    end;
  end;
  Result := FChain[From];
  for I := From to High(P.Segs) do
  begin
    if Result = nil then Exit;
    if P.Star[I] then
    begin
      { the nth wildcard takes the nth position of the current field }
      repeat Inc(K) until FPath.Star[K];
      if FChain[K].Kind = jkArray then Result := Step(Result, SegName(K), FAt[K])
      else Result := Step(Result, SegName(K), -1);
    end
    else
      Result := Step(Result, P.Segs[I], P.Index[I]);
  end;
end;

function TValidator.FieldName(P: TFieldPath): string;
var
  I, K: Integer;
begin
  if (P.Stars = 0) or (P.Stars > FPath.Stars) then Exit(P.Text);
  Result := '';
  K := -1;
  for I := 0 to High(P.Segs) do
  begin
    if I > 0 then Result := Result + '.';
    if P.Star[I] then
    begin
      repeat Inc(K) until FPath.Star[K];
      Result := Result + ShortKey(SegName(K));
    end
    else
      Result := Result + P.Segs[I];
  end;
end;

{ ---------- TValidator: execution ---------- }

function Compatible(A, B: TFieldPath): Boolean;
var
  I: Integer;
begin
  if Length(A.Segs) <> Length(B.Segs) then Exit(False);
  for I := 0 to High(A.Segs) do
    if not A.Star[I] and not B.Star[I] and (A.Segs[I] <> B.Segs[I]) then Exit(False);
  Result := True;
end;

{ marks the fields that get rules from more than one line: 'items.*.qty' and 'items.0.qty', or Sometimes }
procedure TValidator.FindOverlaps;
var
  I, K: Integer;
  Needed: Boolean;
begin
  Needed := False;
  for I := 0 to FEntryCount - 1 do
    Needed := Needed or FEntries[I].Conditional or FEntries[I].Overlaps or (FEntries[I].Path.Stars > 0);
  if not Needed then Exit;
  for I := 0 to FEntryCount - 1 do
    for K := I + 1 to FEntryCount - 1 do
      if Compatible(FEntries[I].Path, FEntries[K].Path) then
      begin
        FEntries[I].Overlaps := True;
        FEntries[K].Overlaps := True;
      end;
end;

function TValidator.Passes: Boolean;
var
  Before: TScope;
begin
  if not FDone then
  begin
    { messages, sets and rules are kept in the validator }
    Before := EnterScope;
    try
      RunAll;
    finally
      SwitchScope(Before);
    end;
  end;
  Result := (FBag = nil) or (FBag.Count = 0);
end;

procedure TValidator.RunAll;
var
  H: TValidatorHook;
  Root: array of Integer;
  I: Integer;
begin
  FBag := nil;
  FExcluded := nil;
  FSets := nil;
  FQueries := 0;
  FRegexBudget := RegexBudget;
  FRunning := True;
  try
    Run;
  finally
    FRunning := False;
  end;
  { before the hooks: they read Errors and add to it }
  FDone := True;
  if FUnknown then
  begin
    Root := nil;
    SetLength(Root, FEntryCount);
    for I := 0 to FEntryCount - 1 do Root[I] := I;
    CheckUnknown(FData, Root, 0, '');
  end;
  for H in FAfter do H(Self);
end;

function TValidator.Fails: Boolean;
begin
  Result := not Passes;
end;

function TValidator.Bag: TMessageBag;
var
  Before: TScope;
begin
  if FBag = nil then
  begin
    Before := EnterScope;
    try
      FBag := TMessageBag.Create;
    finally
      SwitchScope(Before);
    end;
  end;
  Result := FBag;
end;

function TValidator.Errors: TMessageBag;
begin
  { inside an app rule, what has failed so far }
  if not FDone and not FRunning then Passes;
  Result := Bag;
end;

procedure TValidator.Validate;
begin
  if not Passes then raise EValidation.Create(FBag.Summary, FBag.ToJson);
end;

procedure TValidator.Run;
var
  I, K: Integer;
  P: TFieldPath;
  Wild, HasWild: Boolean;
begin
  FindOverlaps;
  FChain[0] := FData;
  HasWild := False;
  { fields written out in full first, then the ones with a wildcard }
  for Wild := False to True do
  begin
    if Wild and not HasWild then Exit;
    for I := 0 to FEntryCount - 1 do
    begin
      if (FBag <> nil) and (FBag.Count > 0) and (FStopOnFirst or (FBag.Count >= MaxValidationErrors)) then Exit;
      P := FEntries[I].Path;
      if (P.Stars > 0) <> Wild then
      begin
        HasWild := HasWild or not Wild;
        Continue;
      end;
      FEntry := I;
      FPath := P;
      if not Wild then
      begin
        for K := 0 to High(P.Segs) do FChain[K + 1] := Step(FChain[K], P.Segs[K], P.Index[K]);
        Current(I);
      end
      else
        Expand(0);
    end;
  end;
end;

{ expands the wildcards from segment Seg on }
procedure TValidator.Expand(Seg: Integer);
var
  Parent, C: TJson;
  I: Integer;
begin
  while (Seg <= High(FPath.Segs)) and not FPath.Star[Seg] do
  begin
    FChain[Seg + 1] := Step(FChain[Seg], FPath.Segs[Seg], FPath.Index[Seg]);
    Inc(Seg);
  end;
  if Seg > High(FPath.Segs) then
  begin
    Current(FEntry);
    Exit;
  end;
  Parent := FChain[Seg];
  if not IsContainer(Parent) then Exit;
  C := Parent.First;
  I := 0;
  while C <> nil do
  begin
    if LastOfKey(Parent, C) then
    begin
      FChain[Seg + 1] := C;
      FAt[Seg] := I;
      Expand(Seg + 1);
      if (FBag <> nil) and (FBag.Count > 0) and (FStopOnFirst or (FBag.Count >= MaxValidationErrors)) then Exit;
    end;
    Inc(I);
    C := C.Next;
  end;
end;

{ merges the flags (numeric, nullable, bail...) of the other lines that apply to the same field;
  False = nothing else to check }
function TValidator.Overlapping(Entry: Integer; out Failed: Boolean): Boolean;
var
  I: Integer;
begin
  for I := 0 to FEntryCount - 1 do
    if (I <> Entry) and ConcreteMatch(FEntries[I].Path) and Applies(I, FNode, FChain[High(FPath.Segs)]) then
      FFlags := FFlags + FEntries[I].Rules.Flags;
  Failed := (FBag <> nil) and FBag.Has(CurrentName);
  Result := not (Failed and ((rfBail in FFlags) or (FNode = nil)));
end;

{ applies the rules of line Entry to the current field }
procedure TValidator.Current(Entry: Integer);
var
  Failed: Boolean;
begin
  FNode := FChain[Length(FPath.Segs)];
  if FEntries[Entry].Conditional and not Applies(Entry, FNode, FChain[High(FPath.Segs)]) then Exit;
  if (FExcluded <> nil) and IsExcluded then Exit;
  FFlags := FEntries[Entry].Rules.Flags;
  Failed := False;
  if FEntries[Entry].Overlaps and not Overlapping(Entry, Failed) then Exit;
  ApplyRules(FEntries[Entry].Rules, Failed);
end;

procedure TValidator.ApplyRules(ASet: TRuleSet; var Failed: Boolean);
var
  R: TCompiledRule;
  I: Integer;
  Implicit, Skip, Absent: Boolean;
  Before: TRuleSet;
begin
  Before := FSet;
  FSet := ASet;
  { missing or blank text: only the implicit ones run }
  Absent := (FNode = nil) or ((FNode.Kind = jkString) and not IsFile(FNode) and IsBlankText(FNode.Text));
  Skip := Absent or ((rfNullable in FFlags) and (FNode.Kind = jkNull));
  for I := 0 to High(ASet.Rules) do
  begin
    R := ASet.Rules[I];
    if R.Id in ExcludeRules then
    begin
      if Check(R) then Continue;
      if FQuiet then Failed := True else Exclude;
      Break;
    end;
    case R.Id of
      rkCustom: Implicit := PExtension(R.Extension)^.Implicit;
      rkObject: Implicit := True; { the object decides, in CheckCustom }
      rkPassword: Implicit := False;
    else
      Implicit := R.Id in ImplicitRules;
    end;
    if Skip and not Implicit then Continue;
    if (FNode = nil) and (rfSometimes in FFlags) then Continue;
    if Failed and (R.Id in [rkUnique, rkExists]) then Continue;
    if Check(R) then Continue;
    Failed := True;
    if FQuiet then Break;
    { the ones with more than one message have already added theirs }
    if not (R.Id in [rkPassword, rkCustom, rkObject]) then FailRule(R, R.Name);
    if (rfBail in FFlags) or (R.Id in ImplicitRules) then Break;
  end;
  FSet := Before;
end;

{ ---------- sizes and dependencies ---------- }

function CompareInt(V: Int64; const S: string; out Order: Integer): Boolean;
begin
  Result := CompareNumbers(IntToStr(V), S, Order);
end;

function NumberLength(N: TJson): Integer;
begin
  Result := Length(TextOf(N));
end;

{ compares the size of Node with N; False if they cannot be compared }
function TValidator.SizeOrder(Node: TJson; const N: TNumParam; out Order: Integer): Boolean;
var
  V: Int64;
  F: Double;
begin
  Order := 0;
  Result := True;
  if (rfNumeric in FFlags) and IsNumeric(Node) then
  begin
    if not (N.IsInt and QuickInt(Node.Text, V)) then Exit(CompareNumbers(Node.Text, N.Text, Order));
  end
  else if IsNull(Node) then V := 0
  else if IsContainer(Node) then V := CountOf(Node)
  else if IsFile(Node) then
  begin
    F := TUploadedValue(Node).UploadedFile.Size / 1024;
    if F > N.Float then Order := 1 else if F < N.Float then Order := -1;
    Exit;
  end
  else if Node.Kind = jkString then V := CharCount(Node.Text)
  else if Node.Kind = jkBool then V := Ord(Node.Text = 'true')
  else V := NumberLength(Node);
  if not N.IsInt then Exit(CompareInt(V, N.Text, Order));
  if V > N.Int then Order := 1 else if V < N.Int then Order := -1;
end;

{ is any value from the 2nd argument on the value of the other field? }
function TValidator.OtherMatches(R: TCompiledRule): Boolean;
var
  Other: TJson;
  I, K: Integer;
  S: string;
  AsBool: Boolean;
begin
  Other := Field(R.Fields[0]);
  Result := True;
  AsBool := False;
  for I := 1 to High(R.Params) do
  begin
    S := R.Params[I];
    if IsNull(Other) then
    begin
      if (Length(S) = 4) and (LowerCase(S) = 'null') then Exit;
    end
    else if Other.Kind = jkBool then
    begin
      if S = Other.Text then Exit;
    end
    else
    begin
      if LooseText(Other, S) then Exit;
      { 1 and "1" match true when the other field has the boolean rule }
      if (S = 'true') or (S = 'false') then
      begin
        if not AsBool then
          for K := 0 to FEntryCount - 1 do
            if (rfBoolean in FEntries[K].Rules.Flags) and (FEntries[K].Path.Text = R.Fields[0].Text) then AsBool := True;
        if AsBool and not IsContainer(Other) and (IsTruthy(Other) = (S = 'true')) then Exit;
      end;
    end;
  end;
  Result := False;
end;

{ ---------- sets (distinct, in_array, unique/exists on lists) ---------- }

{ comparison key: values that are equal in the requested mode have the same key }
function SetKey(N: TJson; Mode: Integer): string;
begin
  if IsNull(N) then Exit('n');
  if Mode and smText <> 0 then Exit(TextOf(N));
  if Mode and smNoCase <> 0 then
    if N.Kind in [jkString, jkNumber] then Exit('s' + Lower(TextOf(N)));
  case N.Kind of
    jkBool: Result := 'b' + N.Text;
    jkNumber:
      if (Mode and smStrict = 0) or (Pos('.', N.Text) = 0) and (Pos('e', LowerCase(N.Text)) = 0) then
        Result := '#' + CanonicalNumber(N.Text)
      else
        Result := 'f' + CanonicalNumber(N.Text);
    jkString:
      if IsFile(N) then Result := 'a' + IntToStr(PtrInt(TUploadedValue(N).UploadedFile))
      else if (Mode and smStrict = 0) and IsNumeric(N) then Result := '#' + CanonicalNumber(N.Text)
      else Result := 's' + N.Text;
  else
    Result := 'v';
  end;
end;

procedure TValidator.Gather(P: TFieldPath; Seg: Integer; Node: TJson; ASet: TValueSet; Mode: Integer);
var
  C: TJson;
  I: Integer;
begin
  while (Seg <= High(P.Segs)) and not P.Star[Seg] do
  begin
    Node := Step(Node, P.Segs[Seg], P.Index[Seg]);
    if Node = nil then Exit;
    Inc(Seg);
  end;
  if Seg <= High(P.Segs) then
  begin
    if not IsContainer(Node) then Exit;
    C := Node.First;
    while C <> nil do
    begin
      if LastOfKey(Node, C) then Gather(P, Seg + 1, C, ASet, Mode);
      C := C.Next;
    end;
    Exit;
  end;
  if IsContainer(Node) and (Node.Count > 0) then Exit;
  if Mode and smText <> 0 then
  begin
    if not Filled(Node) or IsFile(Node) then Exit;
  end
  else
  begin
    if IsTruthy(Node) then Inc(ASet.Truthy) else Inc(ASet.Falsy);
    if IsNull(Node) then Inc(ASet.Nulls)
    else if Node.Kind = jkBool then
      if Node.Text = 'true' then Inc(ASet.Trues) else Inc(ASet.Falses);
    if IsNull(Node) or ((Node.Kind in [jkBool, jkNumber, jkArray, jkObject]) and not IsTruthy(Node)) or
      ((Node.Kind = jkString) and (Node.Text = '')) then
      Inc(ASet.Nullish);
  end;
  I := ASet.Map.Need(SetKey(Node, Mode));
  Inc(ASet.Map.Values[I]);
end;

function TValidator.ValuesOf(R: TCompiledRule; P: TFieldPath; Mode: Integer; out Fresh: Boolean): TValueSet;
var
  S: TValueSet;
begin
  Fresh := False;
  { the same rule text can serve several fields }
  for S in FSets do
    if (S.Rule = R) and (S.Path = P) then Exit(S);
  Result := TValueSet.Create;
  Result.Rule := R;
  Result.Path := P;
  Fresh := True;
  Result.Map := TStringMap.Create;
  SetLength(FSets, Length(FSets) + 1);
  FSets[High(FSets)] := Result;
  Gather(P, 0, FData, Result, Mode);
end;

function TValidator.CheckDistinct(R: TCompiledRule): Boolean;
var
  S: TValueSet;
  I: Integer;
  Fresh: Boolean;
begin
  if IsContainer(FNode) and (FNode.Count > 0) then Exit(True);
  S := ValuesOf(R, FPath, R.Option, Fresh);
  I := S.Map.IndexOf(SetKey(FNode, R.Option));
  if (I >= 0) and (S.Map.Values[I] > 1) then Exit(False);
  if R.Option and smStrict <> 0 then Exit(True);
  { loose comparison: true == 1, null == "", false == 0 }
  if not IsNull(FNode) and (FNode.Kind = jkBool) then
  begin
    if FNode.Text = 'true' then Exit(S.Truthy <= 1);
    Exit(S.Falsy <= 1);
  end;
  if IsNull(FNode) then Exit(S.Nullish <= 1);
  if IsTruthy(FNode) then Exit(S.Trues = 0);
  Result := (S.Falses = 0) and ((S.Nulls = 0) or ((FNode.Kind = jkString) and (FNode.Text = '0')));
end;

function TValidator.CheckInArray(R: TCompiledRule): Boolean;
var
  Fresh: Boolean;
begin
  if IsContainer(FNode) then Exit(False);
  Result := ValuesOf(R, R.Fields[0], smStrict, Fresh).Map.IndexOf(SetKey(FNode, smStrict)) >= 0;
end;

function TValidator.Ask(const Q: TPresenceQuery): Int64;
begin
  Inc(FQueries);
  Result := PresenceVerifier(Q);
end;

{ Checks every value of the list at once. Only if something fails does it split in half until it finds the culprits;
  they end up with Values = -1 }
procedure TValidator.Batch(R: TCompiledRule; ASet: TValueSet; const Q: TPresenceQuery);
var
  Sub: TPresenceQuery;

  procedure Test(Lo, Hi: Integer);
  var
    Found: Int64;
    M: Integer;
    Ok: Boolean;
  begin
    if FQueries >= MaxPresenceQueries then Ok := False
    else
    begin
      Sub.Values := Copy(ASet.Map.Keys, Lo, Hi - Lo + 1);
      Found := Ask(Sub);
      if R.Id = rkUnique then Ok := Found = 0 else Ok := Found >= Hi - Lo + 1;
    end;
    if Ok then Exit;
    if (Lo = Hi) or (FQueries >= MaxPresenceQueries) then
    begin
      for M := Lo to Hi do ASet.Map.Values[M] := -1;
      Exit;
    end;
    M := (Lo + Hi) div 2;
    Test(Lo, M);
    Test(M + 1, Hi);
  end;

var
  I, Last: Integer;
begin
  Sub := Q;
  I := 0;
  while I < ASet.Map.Count do
  begin
    Last := I + PresenceChunk - 1;
    if Last >= ASet.Map.Count then Last := ASet.Map.Count - 1;
    Test(I, Last);
    I := Last + 1;
  end;
end;

function TValidator.CheckPresence(R: TCompiledRule): Boolean;
var
  Q: TPresenceQuery;
  Map: TStringMap;
  C, IdNode: TJson;
  S: TValueSet;
  I, Last: Integer;
  Fresh: Boolean;
begin
  if PresenceVerifier = nil then Bad('unique/exists need the Clermont.Validation.Db unit');
  if IsFile(FNode) then Exit(False);
  Q := R.Presence;
  if Q.Column = '' then
  begin
    I := High(FPath.Segs);
    { 'ids.*' -> ids }
    while (I > 0) and FPath.Star[I] do Dec(I);
    Q.Column := FPath.Segs[I];
  end;
  if R.IgnoreField <> nil then
  begin
    IdNode := Field(R.IgnoreField);
    Q.HasIgnore := Filled(IdNode) and not IsContainer(IdNode);
    if Q.HasIgnore then Q.IgnoreId := TextOf(IdNode);
  end;
  if IsNull(FNode) then Exit(R.Id = rkUnique);
  if not IsContainer(FNode) then
  begin
    { list field: one query for all of them }
    if (FPath.Stars > 0) and (FEntries[FEntry].Rules = FSet) and ((R.IgnoreField = nil) or (R.IgnoreField.Stars = 0)) then
    begin
      S := ValuesOf(R, FPath, smText, Fresh);
      if Fresh then Batch(R, S, Q);
      I := S.Map.IndexOf(TextOf(FNode));
      Exit((I >= 0) and (S.Map.Values[I] >= 0));
    end;
    Q.Values := [TextOf(FNode)];
    if R.Id = rkUnique then Result := Ask(Q) = 0 else Result := Ask(Q) > 0;
    Exit;
  end;
  { the field itself is a list: all of them must exist (or none, for unique) }
  if FNode.Count = 0 then Exit(True);
  Map := TStringMap.Create;
  C := FNode.First;
  while C <> nil do
  begin
    if IsContainer(C) or IsNull(C) or IsFile(C) then Exit(False);
    Map.Need(TextOf(C));
    C := C.Next;
  end;
  I := 0;
  while I < Map.Count do
  begin
    if FQueries >= MaxPresenceQueries then Exit(False);
    Last := I + PresenceChunk;
    if Last > Map.Count then Last := Map.Count;
    Q.Values := Copy(Map.Keys, I, Last - I);
    if R.Id = rkUnique then Result := Ask(Q) = 0 else Result := Ask(Q) >= Last - I;
    if not Result then Exit;
    I := Last;
  end;
  Result := True;
end;

{ ---------- rules ---------- }

function InParams(R: TCompiledRule; const S: string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(R.Params) do
    if R.Params[I] = S then Exit(True);
  Result := False;
end;

function CheckEdges(R: TCompiledRule; N: TJson): Boolean;
var
  S: string;
  I: Integer;
  AtStart, Found: Boolean;
begin
  if not (N.Kind in [jkString, jkNumber]) or IsFile(N) then Exit(False);
  S := TextOf(N);
  AtStart := R.Id in [rkStartsWith, rkDoesntStartWith];
  Found := False;
  for I := 0 to High(R.Params) do
  begin
    if (R.Params[I] = '') or (Length(R.Params[I]) > Length(S)) then Continue;
    if AtStart then Found := CompareByte(S[1], R.Params[I][1], Length(R.Params[I])) = 0
    else Found := CompareByte(S[Length(S) - Length(R.Params[I]) + 1], R.Params[I][1], Length(R.Params[I])) = 0;
    if Found then Break;
  end;
  Result := Found = (R.Id in [rkStartsWith, rkEndsWith]);
end;

function CheckIn(R: TCompiledRule; N: TJson; AsList: Boolean): Boolean;
var
  C: TJson;
  I: Integer;
  S: string;
begin
  if R.Id = rkNotIn then
  begin
    if not IsContainer(N) then
    begin
      if N.Kind = jkBool then Exit(not InParams(R, TextOf(N)));
      for I := 0 to High(R.Params) do
        if LooseText(N, R.Params[I]) then Exit(False);
      Exit(True);
    end;
    C := N.First;
    while C <> nil do
    begin
      if not IsContainer(C) and not CheckIn(R, C, False) then Exit(False);
      C := C.Next;
    end;
    Exit(True);
  end;
  if IsContainer(N) then
  begin
    if not AsList then Exit(False);
    C := N.First;
    while C <> nil do
    begin
      if IsContainer(C) or not InParams(R, TextOf(C)) then Exit(False);
      C := C.Next;
    end;
    Exit(True);
  end;
  if IsFile(N) then Exit(False);
  if N.Kind = jkString then Exit(InParams(R, N.Text));
  S := TextOf(N);
  Result := InParams(R, S);
end;

function CheckContains(R: TCompiledRule; N: TJson): Boolean;
var
  I: Integer;
  C: TJson;
  Found: Boolean;
begin
  if not IsContainer(N) then Exit(False);
  for I := 0 to High(R.Params) do
  begin
    Found := False;
    C := N.First;
    while (C <> nil) and not Found do
    begin
      if R.Id = rkContains then Found := LooseText(C, R.Params[I])
      else Found := not IsContainer(C) and (TextOf(C) = R.Params[I]);
      C := C.Next;
    end;
    if Found <> (R.Id = rkContains) then Exit(False);
  end;
  Result := True;
end;

{ the keys of a list are its positions }
function HasKey(N: TJson; const Key: string): Boolean;
var
  I: Integer;
begin
  if N.Kind = jkObject then Exit(N.Find(Key) <> nil);
  Result := OnlyDigits(Key) and TryStrToInt(Key, I) and (I < N.Count);
end;

function TValidator.CheckArrayKeys(R: TCompiledRule): Boolean;
var
  C: TJson;
  I: Integer;
  S: string;
begin
  if not IsContainer(FNode) then Exit(False);
  case R.Id of
    rkArray, rkArrayKeys:
      begin
        if R.Params = nil then Exit(True);
        C := FNode.First;
        I := 0;
        while C <> nil do
        begin
          if FNode.Kind = jkObject then S := C.Key else S := IntToStr(I);
          if not InParams(R, S) then Exit(False);
          Inc(I);
          C := C.Next;
        end;
        Exit(True);
      end;
    rkRequiredArrayKeys:
      begin
        for S in R.Params do
          if not HasKey(FNode, S) then Exit(False);
        Exit(True);
      end;
  end;
  for S in R.Params do
    if HasKey(FNode, S) then Exit(True);
  Result := False;
end;

function CheckEmail(R: TCompiledRule; N: TJson): Boolean;
var
  Domain: string;
begin
  if N.Kind <> jkString then Exit(False);
  if R.Option and 1 <> 0 then Result := IsEmail(N.Text, emStrict)
  else Result := IsEmail(N.Text, emRfc);
  if Result and (R.Option and 4 <> 0) then Result := IsEmail(N.Text, emFilter);
  if Result and (R.Option and 2 <> 0) then
  begin
    Domain := EmailDomain(N.Text);
    if FakeDns then Exit(True);
    if DnsLookup = nil then Bad('email:dns needs the DnsLookup hook');
    Result := DnsLookup(Domain, dnsMail);
  end;
end;

function CheckActiveUrl(N: TJson): Boolean;
var
  Host: string;
begin
  if N.Kind <> jkString then Exit(False);
  Host := UrlHost(N.Text);
  if (Host = '') or (Length(Host) > 253) or IsIp(Host) or (Host[1] = '[') then Exit(False);
  if not IsAsciiAlpha(StringReplace(Host, '.', '', [rfReplaceAll]), True, True) then Exit(False);
  if FakeDns then Exit(True);
  if DnsLookup = nil then Bad('active_url needs the DnsLookup hook');
  Result := DnsLookup(Host, dnsAddress);
end;

function CheckEncoding(R: TCompiledRule; N: TJson): Boolean;
var
  S: string;
  C: Char;
begin
  if IsFile(N) then S := TUploadedValue(N).UploadedFile.Content
  else if N.Kind = jkString then S := N.Text
  else Exit(not IsContainer(N));
  Result := True;
  case R.Option of
    0: Result := ValidUtf8(S);
    1:
      for C in S do
        if C > #127 then Exit(False);
    3:
      for C in S do
        if C in [#$81, #$8D, #$8F, #$90, #$9D] then Exit(False);
  end;
end;

function CheckJson(N: TJson): Boolean;
begin
  if IsFile(N) then Exit(False);
  case N.Kind of
    jkNumber: Exit(True);
    jkBool: Exit(N.Text = 'true');
    jkString: ;
  else
    Exit(False);
  end;
  Result := True;
  BeginScope;
  try
    try
      ParseJson(N.Text);
    except
      on EJson do Result := False;
    end;
  finally
    EndScope;
  end;
end;

function IsBase64(const S: string): Boolean;
var
  I, Pad: Integer;
  C: Char;

  function Value(C: Char): Integer;
  begin
    case C of
      'A'..'Z': Result := Ord(C) - 65;
      'a'..'z': Result := Ord(C) - 71;
      '0'..'9': Result := Ord(C) + 4;
      '+': Result := 62;
      '/': Result := 63;
    else
      Result := -1;
    end;
  end;

begin
  if (S = '') or (Length(S) and 3 <> 0) then Exit(False);
  Pad := 0;
  if S[Length(S)] = '=' then Inc(Pad);
  if S[Length(S) - 1] = '=' then Inc(Pad);
  for I := 1 to Length(S) - Pad do
    if Value(S[I]) < 0 then Exit(False);
  { leftover bits must be zero: there is only one correct way to write it }
  C := S[Length(S) - Pad];
  case Pad of
    1: Result := Value(C) and 3 = 0;
    2: Result := Value(C) and 15 = 0;
  else
    Result := True;
  end;
  if (Pad = 1) and (S[Length(S)] <> '=') then Result := False;
end;

function CheckDigits(R: TCompiledRule; N: TJson): Boolean;
var
  S: string;
  L: Int64;
begin
  if not (N.Kind in [jkString, jkNumber]) or IsFile(N) then Exit(False);
  S := TextOf(N);
  if not OnlyDigits(S) then Exit(False);
  L := Length(S);
  case R.Id of
    rkDigits: Result := L = R.Nums[0].Float;
    rkDigitsBetween: Result := (L >= R.Nums[0].Float) and (L <= R.Nums[1].Float);
    rkMinDigits: Result := L >= R.Nums[0].Float;
  else
    Result := L <= R.Nums[0].Float;
  end;
end;

function TValidator.CheckAnyOf(R: TCompiledRule): Boolean;
var
  S: TRuleSet;
  Before: TRuleFlags;
  WasQuiet, Failed: Boolean;
begin
  Before := FFlags;
  WasQuiet := FQuiet;
  FQuiet := True;
  Result := False;
  for S in R.Sets do
  begin
    FFlags := S.Flags;
    Failed := False;
    ApplyRules(S, Failed);
    if Failed then Continue;
    Result := True;
    Break;
  end;
  FQuiet := WasQuiet;
  FFlags := Before;
end;

function TValidator.CheckPassword(R: TCompiledRule): Boolean;
var
  P, Stop: PChar;
  C: Cardinal;
  Up, Low, Letter, Digit, Symbol: Boolean;
  S: string;

  procedure Need(Ok: Boolean; const Key: string);
  begin
    if Ok then Exit;
    Result := False;
    if not FQuiet then FailRule(R, 'password.' + Key);
  end;

begin
  Result := True;
  if FNode.Kind <> jkString then Exit; { the string rule, which comes along, has already reported it }
  Up := False; Low := False; Letter := False; Digit := False; Symbol := False;
  P := PChar(FNode.Text);
  Stop := P + Length(FNode.Text);
  while P < Stop do
  begin
    C := NextChar(P, Stop);
    if C = BadChar then Continue;
    case CategoryOf(C) of
      UGC_UppercaseLetter: begin Up := True; Letter := True; end;
      UGC_LowercaseLetter: begin Low := True; Letter := True; end;
      UGC_TitlecaseLetter, UGC_ModifierLetter, UGC_OtherLetter: Letter := True;
      UGC_DecimalNumber, UGC_LetterNumber, UGC_OtherNumber: Digit := True;
      UGC_ConnectPunctuation..UGC_ParagraphSeparator: Symbol := True;
    end;
  end;
  for S in R.Params do
    case S of
      'mixed': Need(Up and Low, 'mixed');
      'letters': Need(Letter, 'letters');
      'symbols': Need(Symbol, 'symbols');
      'numbers': Need(Digit, 'numbers');
    end;
  { the external lookup is only worth it if everything else passed }
  if Result and not FQuiet and (FBag <> nil) and FBag.Has(CurrentName) then Exit;
  if not Result then Exit;
  for S in R.Params do
    if Copy(S, 1, 13) = 'uncompromised' then
    begin
      if UncompromisedVerifier = nil then Bad('Uncompromised needs the UncompromisedVerifier hook');
      Need(UncompromisedVerifier(FNode.Text, R.Option), 'uncompromised');
    end;
end;

function TValidator.CheckDimensions(R: TCompiledRule; F: TUploadedFile): Boolean;
var
  W, H: Int64;
  S, Name, Text: string;
  P: Integer;
  V, D, Precision: Double;
  E: Extended;
  Code: Integer;

  function Number(const T: string): Double;
  begin
    Val(Trim(T), E, Code);
    if Code <> 0 then Bad('dimensions: invalid number in ' + S);
    Result := E;
  end;

begin
  if DetectMime(F.Content) = 'image/svg+xml' then Exit(rfSvg in FFlags);
  if not ImageSize(F.Content, W, H) then Exit(False);
  Precision := (W + H) / 2;
  if H > Precision then Precision := H;
  Precision := 1 / (Precision + 1);
  for S in R.Params do
  begin
    P := Pos('=', S);
    Name := Copy(S, 1, P - 1);
    Text := Copy(S, P + 1, MaxInt);
    D := 1;
    P := Pos('/', Text);
    if P > 0 then
    begin
      D := Number(Copy(Text, P + 1, MaxInt));
      if D = 0 then Bad('dimensions: division by zero in ' + S);
      SetLength(Text, P - 1);
    end;
    V := Number(Text) / D;
    case Name of
      'width': Result := W = V;
      'height': Result := H = V;
      'min_width': Result := W >= V;
      'min_height': Result := H >= V;
      'max_width': Result := W <= V;
      'max_height': Result := H <= V;
      'ratio': Result := Abs(V - W / H) <= Precision;
      'min_ratio': Result := V - W / H <= Precision;
    else
      Result := W / H - V <= Precision;
    end;
    if not Result then Exit;
  end;
  Result := True;
end;

function TValidator.CheckFile(R: TCompiledRule): Boolean;
var
  F: TUploadedFile;
  Mime, S, Ext: string;
begin
  if not IsFile(FNode) then Exit(False);
  if R.Id = rkFile then Exit(True);
  F := TUploadedValue(FNode).UploadedFile;
  if R.Id = rkDimensions then Exit(CheckDimensions(R, F));
  Ext := Trim(F.ClientExtension);
  { a script name does not pass, even with image content }
  if not InParams(R, 'php') then
    case Ext of
      'php', 'php3', 'php4', 'php5', 'php7', 'php8', 'phtml', 'phar': Exit(False);
    end;
  if R.Id = rkExtensions then Exit(InParams(R, Ext));
  Mime := DetectMime(F.Content);
  if R.Id = rkImage then
    case Mime of
      'image/jpeg', 'image/png', 'image/gif', 'image/bmp', 'image/webp', 'image/avif', 'image/heic', 'image/heif': Exit(True);
      'image/svg+xml': Exit(InParams(R, 'allow_svg'));
    else
      Exit(False);
    end;
  if R.Id = rkMimetypes then
  begin
    for S in R.Params do
      if (S = Mime) or ((Length(S) > 2) and (Copy(S, Length(S) - 1, 2) = '/*') and
        (Copy(Mime, 1, Length(S) - 1) = Copy(S, 1, Length(S) - 1))) then Exit(True);
    Exit(False);
  end;
  for S in R.Params do
    if ExtensionMatches(S, Mime) then
    begin
      { csv, json, md... are all plain text: the file name decides }
      if (Mime <> 'text/plain') or (S = 'txt') or (S = Ext) then Exit(True);
    end;
  Result := False;
end;

function TValidator.CheckDates(R: TCompiledRule): Boolean;
var
  Value, Limit: TMoment;
  HasValue, HasLimit: Boolean;
  Other: TJson;
  Format, S: string;
  D: Boolean;
  I: Integer;

  function Read(const Format, S: string; out M: TMoment): Boolean;
  begin
    Result := ((Format <> '') and ParseDateFormat(Format, S, M)) or ParseDate(S, NowLocal, M, D);
  end;

begin
  if not (FNode.Kind in [jkString, jkNumber]) or IsFile(FNode) then Exit(False);
  Format := FSet.DateFormat;
  if Format = '' then
    for I := 0 to FEntryCount - 1 do
      if FEntries[I].Overlaps and (FEntries[I].Rules.DateFormat <> '') and ConcreteMatch(FEntries[I].Path) then
        Format := FEntries[I].Rules.DateFormat;
  HasValue := Read(Format, TextOf(FNode), Value);
  { not even a date: the date rule reports it, if present }
  if not HasValue then Exit(rfDate in FFlags);
  Limit := 0;
  HasLimit := False;
  Other := nil;
  if R.When.Constant and (Format = '') then
  begin
    HasLimit := True;
    Limit := R.When.Moment;
  end
  else if (R.Fields[0].Stars = 0) and (R.When.Valid or (Format <> '')) then HasLimit := Read(Format, R.Params[0], Limit);
  if not HasLimit then
  begin
    { not a date: it is another field, which may have its own format }
    Other := Field(R.Fields[0]);
    if IsNull(Other) then Exit((R.Id in [rkAfter, rkAfterOrEqual]) or (Format <> ''));
    if not (Other.Kind in [jkString, jkNumber]) or IsFile(Other) then Exit(False);
    for I := 0 to FEntryCount - 1 do
      if (FEntries[I].Rules.DateFormat <> '') and (FEntries[I].Path.Text = R.Fields[0].Text) then
        Format := FEntries[I].Rules.DateFormat;
    S := TextOf(Other);
    if not Read(Format, S, Limit) then Exit(R.Id in [rkAfter, rkAfterOrEqual]);
  end;
  case R.Id of
    rkAfter: Result := Value > Limit;
    rkAfterOrEqual: Result := Value >= Limit;
    rkBefore: Result := Value < Limit;
    rkBeforeOrEqual: Result := Value <= Limit;
  else
    Result := Value = Limit;
  end;
end;

{ gt, gte, lt, lte: against a number or another field }
function TValidator.CheckCompare(R: TCompiledRule): Boolean;
var
  Other: TJson;
  Order: Integer;
  Before: TRuleFlags;
  N: TNumParam;
  Ok: Boolean;
begin
  Other := Field(R.Fields[0]);
  Before := FFlags;
  if IsNumeric(FNode) then Include(FFlags, rfNumeric);
  Order := 0;
  if R.Nums <> nil then
    Ok := IsNull(Other) and ((IsContainer(FNode) and (FFlags * [rfArray, rfList] <> [])) or
      (not IsNull(FNode) and IsFile(FNode)) or IsNumeric(FNode)) and
      SizeOrder(FNode, R.Nums[0], Order)
  else if (rfNumeric in FFlags) and IsNumeric(FNode) and IsNumeric(Other) then
    Ok := CompareNumbers(FNode.Text, Other.Text, Order)
  else if IsNull(Other) and IsNull(FNode) then
    Ok := True
  else if IsNull(Other) or IsNull(FNode) or (IsContainer(FNode) <> IsContainer(Other)) or (IsFile(FNode) <> IsFile(Other)) or
    (not IsContainer(FNode) and (FNode.Kind <> Other.Kind)) then
    Ok := False
  else
  begin
    { size of the other one, as if it were the argument }
    N := Default(TNumParam);
    N.IsInt := True;
    if (rfNumeric in FFlags) and IsNumeric(Other) then
    begin
      N.Text := Other.Text;
      N.IsInt := QuickInt(N.Text, N.Int);
    end
    else if IsContainer(Other) then N.Int := Other.Count
    else if IsFile(Other) then N.Float := TUploadedValue(Other).UploadedFile.Size / 1024
    else N.Int := CharCount(TextOf(Other));
    if N.Text = '' then N.Text := IntToStr(N.Int);
    Ok := SizeOrder(FNode, N, Order);
  end;
  FFlags := Before;
  if not Ok then Exit(False);
  case R.Id of
    rkGt: Result := Order > 0;
    rkGte: Result := Order >= 0;
    rkLt: Result := Order < 0;
  else
    Result := Order <= 0;
  end;
end;

procedure TValidator.CustomFail(const Message: string);
var
  Text, Line: string;
begin
  FCustomFailed := True;
  if FQuiet then Exit;
  if not InlineMessage(FCustomRule.Name, Text) then
  begin
    Text := Message;
    if (Text <> '') and Lang.Find(Text, Line) then Text := Line;
  end;
  Bag.Add(CurrentName, ReplaceVars(Text, Replacements(FCustomRule, Text)));
end;

function TValidator.CheckCustom(R: TCompiledRule): Boolean;
var
  E: PExtension;
  Obj: TRule;
  C: TCustomRule;
  Outer: Boolean;
  OuterRule: TCompiledRule;
begin
  Obj := nil;
  E := PExtension(R.Extension);
  if R.Id = rkObject then
  begin
    Obj := LiveRules;
    while (Obj <> nil) and (Obj.FSerial <> R.Serial) do Obj := Obj.FAfter;
    if Obj = nil then Bad('The object passed to Rule.Use was already freed, or belongs to another thread');
    if not Obj.Implicit and ((FNode = nil) or ((FNode.Kind = jkString) and not IsFile(FNode) and IsBlankText(FNode.Text)) or
      ((rfNullable in FFlags) and (FNode.Kind = jkNull))) then Exit(True);
  end
  else if E^.Func <> nil then
  begin
    Result := TRuleFunc(E^.Func)(CurrentName, FNode, R.Params);
    if Result or FQuiet then Exit;
    FCustomRule := R;
    if E^.Message <> '' then CustomFail(E^.Message) else CustomFail('validation.' + R.Name);
    Exit(False);
  end
  else
  begin
    { one instance per rule, reused across the items of a list }
    for C in FCustom do
      if C.Rule = R then Obj := C.Obj;
    if Obj = nil then
    begin
      Obj := TRuleClass(E^.RuleClass).Create;
      Obj.FParams := R.Params;
      C := TCustomRule.Create;
      C.Rule := R;
      C.Obj := Obj;
      SetLength(FCustom, Length(FCustom) + 1);
      FCustom[High(FCustom)] := C;
    end;
  end;
  { the rule may use another validator, or this one (Validator.GetValue) }
  Outer := FCustomFailed;
  OuterRule := FCustomRule;
  FCustomFailed := False;
  FCustomRule := R;
  Obj.FValidator := Self;
  Obj.Validate(CurrentName, FNode, @CustomFail);
  Result := not FCustomFailed;
  FCustomFailed := Outer;
  FCustomRule := OuterRule;
end;

{ the most common rules, without local strings (which would cost an exception block per call) }
function TValidator.Check(R: TCompiledRule): Boolean;
var
  N: TJson;
  Order: Integer;
begin
  N := FNode;
  if (R.Id in TextRules) and (N <> nil) and IsFile(N) then Exit(False);
  case R.Id of
    rkRequired: Result := Filled(N);
    rkString: Result := (N.Kind = jkString) and not IsFile(N);
    rkInteger: Result := IsInteger(N, R.Option = 1);
    rkNumeric: Result := ((R.Option = 0) or (N.Kind = jkNumber)) and IsNumeric(N);
    rkBoolean:
      case N.Kind of
        jkBool: Result := True;
        jkNumber, jkString: Result := (R.Option = 0) and ((N.Text = '1') or (N.Text = '0'));
      else
        Result := False;
      end;
    rkMin: Result := SizeOrder(N, R.Nums[0], Order) and (Order >= 0);
    rkMax: Result := SizeOrder(N, R.Nums[0], Order) and (Order <= 0);
    rkSize: Result := SizeOrder(N, R.Nums[0], Order) and (Order = 0);
    rkBetween:
      Result := SizeOrder(N, R.Nums[0], Order) and (Order >= 0) and SizeOrder(N, R.Nums[1], Order) and (Order <= 0);
    rkIn, rkNotIn: Result := CheckIn(R, N, rfArray in FFlags);
    rkEnum: Result := (N.Kind = jkString) and InParams(R, N.Text);
    rkEmail:
      if R.Option = 0 then Result := (N.Kind = jkString) and IsEmail(N.Text, emRfc) else Result := CheckEmail(R, N);
    rkArray: Result := IsContainer(N) and ((R.Params = nil) or CheckArrayKeys(R));
    rkUnique, rkExists: Result := CheckPresence(R);
  else
    Result := CheckMore(R);
  end;
end;

function TValidator.CheckMore(R: TCompiledRule): Boolean;
var
  N, Other: TJson;
  Order, I: Integer;
  F: TFieldPath;
  M: TMoment;
  D: Boolean;
  S: string;

  function AnyField(Want: Boolean; Present: Boolean): Boolean;
  var
    K: Integer;
    V: Boolean;
  begin
    for K := 0 to High(R.Fields) do
    begin
      if Present then V := Field(R.Fields[K]) <> nil else V := Filled(Field(R.Fields[K]));
      if V = Want then Exit(True);
    end;
    Result := False;
  end;

  function MatchRegex: Boolean;
  begin
    if not (N.Kind in [jkString, jkNumber]) or IsFile(N) then Exit(False);
    { rmLimit fails both rules }
    if R.Id = rkRegex then Result := R.Regex.Match(N.Text, FRegexBudget) = rmYes
    else Result := R.Regex.Match(N.Text, FRegexBudget) = rmNo;
  end;

begin
  N := FNode;
  Result := True;
  case R.Id of
    rkAccepted: Result := IsAccepted(N);
    rkAcceptedIf: Result := not OtherMatches(R) or IsAccepted(N);
    rkDeclined: Result := IsDeclined(N);
    rkDeclinedIf: Result := not OtherMatches(R) or IsDeclined(N);
    rkFilled: Result := (N = nil) or Filled(N);
    rkMissing: Result := N = nil;
    rkMissingIf: Result := (N = nil) or not OtherMatches(R);
    rkMissingUnless: Result := (N = nil) or OtherMatches(R);
    rkMissingWith: Result := (N = nil) or not AnyField(True, True);
    rkMissingWithAll: Result := (N = nil) or AnyField(False, True);
    rkPresent: Result := N <> nil;
    rkPresentIf: Result := (N <> nil) or not OtherMatches(R);
    rkPresentUnless: Result := (N <> nil) or OtherMatches(R);
    rkPresentWith: Result := (N <> nil) or not AnyField(True, True);
    rkPresentWithAll: Result := (N <> nil) or AnyField(False, True);
    rkRequiredIf: Result := Filled(N) or (Field(R.Fields[0]) = nil) or not OtherMatches(R);
    rkRequiredIfAccepted: Result := Filled(N) or not IsAccepted(Field(R.Fields[0]));
    rkRequiredIfDeclined: Result := Filled(N) or not IsDeclined(Field(R.Fields[0]));
    rkRequiredUnless: Result := Filled(N) or OtherMatches(R);
    rkRequiredWith: Result := Filled(N) or not AnyField(True, False);
    rkRequiredWithAll: Result := Filled(N) or AnyField(False, False);
    rkRequiredWithout: Result := Filled(N) or not AnyField(False, False);
    rkRequiredWithoutAll: Result := Filled(N) or AnyField(True, False);

    rkExclude: Result := False;
    rkExcludeIf: Result := (Field(R.Fields[0]) = nil) or not OtherMatches(R);
    rkExcludeUnless: Result := OtherMatches(R);
    rkExcludeWith: Result := Field(R.Fields[0]) = nil;
    rkExcludeWithout: Result := not AnyField(False, False);

    rkProhibited: Result := not Filled(N);
    rkProhibitedIf: Result := not Filled(N) or not OtherMatches(R);
    rkProhibitedUnless: Result := not Filled(N) or OtherMatches(R);
    rkProhibitedIfAccepted: Result := not Filled(N) or not IsAccepted(Field(R.Fields[0]));
    rkProhibitedIfDeclined: Result := not Filled(N) or not IsDeclined(Field(R.Fields[0]));
    rkProhibits: Result := not Filled(N) or not AnyField(True, False);

    rkAlpha:
      if (N.Kind <> jkString) or IsFile(N) then Result := False
      else if R.Option = 1 then Result := IsAsciiAlpha(N.Text, False, False)
      else Result := IsMadeOf(N.Text, catLetter + catMark, False);
    rkAlphaDash, rkAlphaNum:
      if not (N.Kind in [jkString, jkNumber]) or IsFile(N) then Result := False
      else if R.Option = 1 then Result := IsAsciiAlpha(TextOf(N), True, R.Id = rkAlphaDash)
      else Result := IsMadeOf(TextOf(N), catLetter + catMark + catNumber, R.Id = rkAlphaDash);
    rkAscii:
      begin
        Result := (N.Kind = jkString) and not IsFile(N);
        if Result then
          for I := 1 to Length(N.Text) do
            if N.Text[I] > #127 then Exit(False);
      end;
    rkArrayKeys, rkRequiredArrayKeys, rkInArrayKeys: Result := CheckArrayKeys(R);
    rkList: Result := (N.Kind = jkArray) or ((N.Kind = jkObject) and (N.Count = 0));
    rkContains, rkDoesntContain: Result := CheckContains(R, N);
    rkStartsWith, rkEndsWith, rkDoesntStartWith, rkDoesntEndWith: Result := CheckEdges(R, N);
    rkBase64: Result := (N.Kind = jkString) and not IsFile(N) and IsBase64(N.Text);

    rkAfter, rkAfterOrEqual, rkBefore, rkBeforeOrEqual, rkDateEquals: Result := CheckDates(R);
    rkDate: Result := (N.Kind = jkString) and not IsFile(N) and ParseDate(N.Text, 0, M, D) and D;
    rkDateFormat:
      begin
        if not (N.Kind in [jkString, jkNumber]) or IsFile(N) then Exit(False);
        S := TextOf(N);
        for I := 0 to High(R.Params) do
          if ParseDateFormat(R.Params[I], S, M) then Exit;
        Result := False;
      end;

    rkSame: Result := SameValue(N, Field(R.Fields[0]));
    rkConfirmed:
      begin
        if R.Fields <> nil then Other := Field(R.Fields[0])
        else
        begin
          I := High(FPath.Segs);
          Other := Step(FChain[I], SegName(I) + '_confirmation', -1);
        end;
        Result := SameValue(N, Other);
      end;
    rkDifferent:
      for F in R.Fields do
      begin
        Other := Field(F);
        if (Other <> nil) and SameValue(N, Other) then Exit(False);
      end;
    rkGt, rkGte, rkLt, rkLte: Result := CheckCompare(R);
    rkDigits, rkDigitsBetween, rkMinDigits, rkMaxDigits: Result := CheckDigits(R, N);
    rkDecimal:
      begin
        if not IsNumeric(N) then Exit(False);
        I := DecimalPlaces(N.Text);
        if I < 0 then Exit(False);
        if Length(R.Nums) = 1 then Result := I = R.Nums[0].Float
        else Result := (I >= R.Nums[0].Float) and (I <= R.Nums[1].Float);
      end;
    rkMultipleOf: Result := IsNumeric(N) and IsMultipleOf(N.Text, R.Nums[0].Text);
    rkDistinct: Result := CheckDistinct(R);
    rkInArray: Result := CheckInArray(R);

    rkRegex, rkNotRegex: Result := MatchRegex;
    rkUrl: Result := (N.Kind = jkString) and not IsFile(N) and IsUrl(N.Text, R.Params);
    rkActiveUrl: Result := not IsFile(N) and CheckActiveUrl(N);
    rkIp: Result := (N.Kind = jkString) and IsIp(N.Text);
    rkIpv4: Result := (N.Kind = jkString) and IsIp(N.Text, ip4);
    rkIpv6: Result := (N.Kind = jkString) and IsIp(N.Text, ip6);
    rkMacAddress: Result := (N.Kind = jkString) and IsMacAddress(N.Text);
    rkUuid: Result := (N.Kind = jkString) and IsUuid(N.Text, R.Option);
    rkUlid: Result := (N.Kind = jkString) and IsUlid(N.Text);
    rkHexColor: Result := (N.Kind = jkString) and IsHexColor(N.Text);
    rkLowercase: Result := (N.Kind = jkString) and not IsFile(N) and IsLowercase(N.Text);
    rkUppercase: Result := (N.Kind = jkString) and not IsFile(N) and IsUppercase(N.Text);
    rkTimezone:
      if N.Kind <> jkString then Result := False
      else if R.Params = nil then Result := IsTimeZone(N.Text)
      else Result := IsTimeZone(N.Text, R.Params[0]);
    rkJson: Result := CheckJson(N);
    rkEncoding: Result := CheckEncoding(R, N);
    rkFile, rkImage, rkMimes, rkMimetypes, rkExtensions, rkDimensions: Result := CheckFile(R);

    rkAnyOf: Result := CheckAnyOf(R);
    rkPassword: Result := CheckPassword(R);
    rkCurrentPassword:
      begin
        if CurrentPasswordVerifier = nil then Bad('current_password needs the authentication module');
        if R.Params <> nil then S := R.Params[0] else S := '';
        Result := (N.Kind = jkString) and not IsFile(N) and CurrentPasswordVerifier(N.Text, S);
      end;
    rkCustom, rkObject: Result := CheckCustom(R);
  end;
end;

{ ---------- messages (only when something fails) ---------- }

{ 'field.rule', then 'rule', then 'field'; all three accept a wildcard }
function TValidator.InlineMessage(const Key: string; out Msg: string): Boolean;
var
  Name: string;

  function Search(const S: string): Boolean;
  var
    I: Integer;
  begin
    for I := 0 to Length(FMessages) div 2 - 1 do
      if (FMessages[I * 2] = S) or ((Pos('*', FMessages[I * 2]) > 0) and MatchesPattern(FMessages[I * 2], S)) then
      begin
        Msg := FMessages[I * 2 + 1];
        Exit(True);
      end;
    Result := False;
  end;

begin
  if MessagesFrom <> nil then
  begin
    FMessages := MessagesFrom();
    MessagesFrom := nil;
    if Odd(Length(FMessages)) then Bad('Messages: expected field.rule, text pairs');
  end;
  if FMessages = nil then Exit(False);
  Name := CurrentName;
  Result := Search(Name + '.' + Key) or Search(Key) or Search(Name);
end;

function TValidator.SizeType: string;
begin
  if rfNumeric in FFlags then Result := 'numeric'
  else if (rfArray in FFlags) or (rfList in FFlags) or IsContainer(FNode) then Result := 'array'
  else if (FNode <> nil) and IsFile(FNode) then Result := 'file'
  else Result := 'string';
end;

function TValidator.Template(const Key: string; Size: Boolean): string;
begin
  if Size and InlineMessage(Key + '.' + SizeType, Result) then Exit;
  if InlineMessage(Key, Result) then Exit;
  if Size and Lang.FindPattern('validation.custom.', CurrentName + '.' + Key + '.' + SizeType, Result) then Exit;
  if Lang.FindPattern('validation.custom.', CurrentName + '.' + Key, Result) then Exit;
  if Size then Result := Trans('validation.' + Key + '.' + SizeType)
  else Result := Trans('validation.' + Key);
end;

function TValidator.Display(const Name, Pattern: string): string;
var
  Found: string;

  function Search(const S: string): Boolean;
  var
    I: Integer;
  begin
    for I := 0 to Length(FAttributes) div 2 - 1 do
      if (FAttributes[I * 2] = S) or ((Pos('*', FAttributes[I * 2]) > 0) and MatchesPattern(FAttributes[I * 2], S)) then
      begin
        Found := FAttributes[I * 2 + 1];
        Exit(True);
      end;
    Result := Lang.FindPattern('validation.attributes.', S, Found);
  end;

begin
  if AttributesFrom <> nil then
  begin
    FAttributes := AttributesFrom();
    AttributesFrom := nil;
    if Odd(Length(FAttributes)) then Bad('Field names: expected field, name pairs');
  end;
  if Search(Name) or ((Pattern <> Name) and Search(Pattern)) then Exit(Found);
  if Pattern <> Name then Exit(Name);
  Result := StringReplace(SnakeCase(Name), '_', ' ', [rfReplaceAll]);
end;

function TValidator.DisplayField(P: TFieldPath): string;
begin
  Result := Display(FieldName(P), P.Text);
end;

function TValidator.DisplayValue(const AField, Value: string): string;
begin
  if not Lang.Find('validation.values.' + AField + '.' + Value, Result) then Result := Value;
end;

function OrdinalText(N: Integer): string;
begin
  Result := IntToStr(N);
  if Copy(Lang.Locale, 1, 2) <> 'en' then Exit(Result + 'º');
  if (N mod 100) in [11..13] then Exit(Result + 'th');
  case N mod 10 of
    1: Result := Result + 'st';
    2: Result := Result + 'nd';
    3: Result := Result + 'rd';
  else
    Result := Result + 'th';
  end;
end;

function TValidator.Replacements(R: TCompiledRule; const Text: string): TStringArray;
var
  N: Integer;
  I, Ordinal: Integer;
  S, Prefix: string;
  Other: TJson;
const
  Words: array[1..10] of string = ('first', 'second', 'third', 'fourth', 'fifth', 'sixth', 'seventh', 'eighth', 'ninth', 'tenth');

  procedure Put(const Name, Text: string);
  begin
    if N + 2 > Length(Result) then SetLength(Result, N * 2 + 16);
    Result[N] := Name;
    Result[N + 1] := Text;
    Inc(N, 2);
  end;

  { value of the other field, as the user knows it }
  function OtherValue: string;
  begin
    Other := Field(R.Fields[0]);
    if IsContainer(Other) then Exit('array');
    if IsNull(Other) then S := 'null' else if Other.Kind = jkBool then S := Other.Text else S := TextOf(Other);
    Result := DisplayValue(FieldName(R.Fields[0]), S);
    if (Result = S) and IsNull(Other) then Result := Trans('empty')
    else if (Result = S) and (Other.Kind = jkBool) then Result := Trans(S);
  end;

  function List(From: Integer; const AField: string): string;
  var
    K: Integer;
  begin
    Result := '';
    for K := From to High(R.Params) do
    begin
      if K > From then Result := Result + ', ';
      if AField = '' then Result := Result + R.Params[K] else Result := Result + DisplayValue(AField, R.Params[K]);
    end;
  end;

  function FieldList: string;
  var
    K: Integer;
  begin
    Result := '';
    for K := 0 to High(R.Fields) do
    begin
      if K > 0 then Result := Result + ' / ';
      Result := Result + DisplayField(R.Fields[K]);
    end;
  end;

  { text of the number of a file or of another field, in gt, lt... }
  function Compared: string;
  begin
    if R.Nums <> nil then Exit(R.Nums[0].Text);
    Other := Field(R.Fields[0]);
    if IsNull(Other) then Exit(DisplayField(R.Fields[0]));
    if IsContainer(Other) then Exit(IntToStr(Other.Count));
    if IsFile(Other) then Exit(ConstToStrings([TUploadedValue(Other).UploadedFile.Size / 1024])[0]);
    if (rfNumeric in FFlags) and IsNumeric(Other) then Exit(TextOf(Other));
    Result := IntToStr(CharCount(TextOf(Other)));
  end;

begin
  Result := nil;
  N := 0;
  { positions of the list items }
  Ordinal := 0;
  for I := 0 to High(FPath.Segs) do
  begin
    if FPath.Star[I] and (FChain[I].Kind = jkArray) then S := IntToStr(FAt[I]) else S := SegName(I);
    if not OnlyDigits(S) or (Length(S) > 9) then Continue;
    Inc(Ordinal);
    if Ordinal > 10 then Break;
    Prefix := Words[Ordinal] + '-';
    Put(Prefix + 'index', S);
    S := IntToStr(StrToInt(S) + 1);
    Put(Prefix + 'position', S);
    if Ordinal = 1 then
    begin
      Put('index', IntToStr(StrToInt(S) - 1));
      Put('position', S);
      Put('ordinal-position', OrdinalText(StrToInt(S)));
    end;
  end;
  { the field name can also mention the position: 'quantity of item :position' }
  S := Display(CurrentName, FPath.Text);
  if N > 0 then S := ReplaceVars(S, Copy(Result, 0, N));
  Put('attribute', S);
  if (FNode <> nil) and not IsContainer(FNode) and (Pos(':input', LowerCase(Text)) > 0) then
    Put('input', DisplayValue(CurrentName, TextOf(FNode)));

  case R.Id of
    rkMin, rkMinDigits: Put('min', R.Nums[0].Text);
    rkMax, rkMaxDigits: Put('max', R.Nums[0].Text);
    rkSize: Put('size', R.Nums[0].Text);
    rkDigits: Put('digits', R.Nums[0].Text);
    rkBetween, rkDigitsBetween:
      begin
        Put('min', R.Nums[0].Text);
        Put('max', R.Nums[1].Text);
      end;
    rkMultipleOf: Put('value', R.Nums[0].Text);
    rkDecimal:
      if Length(R.Nums) > 1 then Put('decimal', R.Nums[0].Text + '-' + R.Nums[1].Text) else Put('decimal', R.Nums[0].Text);
    rkGt, rkGte, rkLt, rkLte: Put('value', Compared);
    rkAcceptedIf, rkDeclinedIf, rkMissingIf, rkPresentIf, rkRequiredIf, rkProhibitedIf:
      begin
        Put('other', DisplayField(R.Fields[0]));
        Put('value', OtherValue);
        Put('values', List(1, FieldName(R.Fields[0])));
      end;
    rkMissingUnless, rkPresentUnless, rkRequiredUnless, rkProhibitedUnless:
      begin
        Put('other', DisplayField(R.Fields[0]));
        Put('value', DisplayValue(FieldName(R.Fields[0]), R.Params[1]));
        Put('values', List(1, FieldName(R.Fields[0])));
      end;
    rkRequiredIfAccepted, rkRequiredIfDeclined, rkProhibitedIfAccepted, rkProhibitedIfDeclined, rkSame, rkDifferent:
      Put('other', DisplayField(R.Fields[0]));
    rkInArray: Put('other', Display(R.Fields[0].Text, R.Fields[0].Text));
    rkProhibits: Put('other', FieldList);
    rkMissingWith, rkMissingWithAll, rkPresentWith, rkPresentWithAll, rkRequiredWith, rkRequiredWithAll, rkRequiredWithout,
    rkRequiredWithoutAll: Put('values', FieldList);
    rkAfter, rkAfterOrEqual, rkBefore, rkBeforeOrEqual, rkDateEquals:
      if R.When.Valid then Put('date', DisplayValue(CurrentName, R.Params[0])) else Put('date', DisplayField(R.Fields[0]));
    rkDateFormat: Put('format', R.Params[0]);
    rkEncoding: Put('encoding', R.Params[0]);
    rkIn, rkNotIn, rkEnum, rkInArrayKeys, rkArrayKeys, rkRequiredArrayKeys, rkStartsWith, rkEndsWith, rkDoesntStartWith,
    rkDoesntEndWith, rkDoesntContain, rkContains, rkArray: Put('values', List(0, CurrentName));
    rkMimes, rkMimetypes, rkExtensions: Put('values', List(0, ''));
    rkDimensions:
      for S in R.Params do Put(Copy(S, 1, Pos('=', S) - 1), Copy(S, Pos('=', S) + 1, MaxInt));
    rkCustom:
      for I := 0 to High(R.Params) do Put('param' + IntToStr(I), R.Params[I]);
  end;
  SetLength(Result, N);
end;

procedure TValidator.FailRule(R: TCompiledRule; const Key: string);
var
  Text: string;
  Before: TRuleFlags;
begin
  Before := FFlags;
  { in gt, lt... a numeric value is enough to get the number message }
  if (R.Id in [rkGt, rkGte, rkLt, rkLte]) and IsNumeric(FNode) then Include(FFlags, rfNumeric);
  Text := Template(Key, R.Id in SizeRules);
  Bag.Add(CurrentName, ReplaceVars(Text, Replacements(R, Text)));
  FFlags := Before;
end;

{ ---------- result ---------- }

procedure TValidator.CheckUnknown(Node: TJson; const Active: array of Integer; Depth: Integer; const Prefix: string);
var
  C: TJson;
  Sub: array of Integer;
  I, Pos_, Count: Integer;
  Key, Name: string;
  Known: Boolean;
  P: TFieldPath;
begin
  C := Node.First;
  Pos_ := 0;
  while C <> nil do
  begin
    if Node.Kind = jkArray then Key := IntToStr(Pos_) else Key := C.Key;
    Name := Prefix + ShortKey(Key);
    Sub := nil;
    SetLength(Sub, Length(Active));
    Count := 0;
    Known := False;
    for I := 0 to High(Active) do
    begin
      P := FEntries[Active[I]].Path;
      if (Length(P.Segs) <= Depth) or not (P.Star[Depth] or (P.Segs[Depth] = Key)) then Continue;
      if Length(P.Segs) = Depth + 1 then Known := True
      else
      begin
        Sub[Count] := Active[I];
        Inc(Count);
      end;
    end;
    { when a child has a rule, its siblings need one too }
    if (Count > 0) and IsContainer(C) then
    begin
      SetLength(Sub, Count);
      CheckUnknown(C, Sub, Depth + 1, Name + '.');
    end
    else if not Known then
    begin
      if Errors.Count >= MaxValidationErrors then Exit;
      Errors.Add(Name, Trans('validation.prohibited', ['attribute', Display(Name, Name)]));
    end;
    Inc(Pos_);
    C := C.Next;
  end;
end;

{ does any P field exist below Node? The whole list is replaced by the children that have rules }
function TValidator.Expands(E, Seg: Integer; Node, Parent: TJson): Boolean;
var
  P: TFieldPath;
  C: TJson;
  Missing: string;
begin
  P := FEntries[E].Path;
  if (P.LastStar < Seg) and not FEntries[E].Conditional and (FExcluded = nil) then Exit(True);
  Missing := '';
  while (Seg <= High(P.Segs)) and not P.Star[Seg] do
  begin
    if Node <> nil then Parent := Node;
    Node := Step(Node, P.Segs[Seg], P.Index[Seg]);
    Inc(Seg);
    if (Node = nil) and (P.LastStar >= Seg) then Exit(False);
    { a field removed by exclude_* does not count, even if missing }
    if FExcluded = nil then Continue;
    if Node = nil then
    begin
      Missing := Missing + '.' + P.Segs[Seg - 1];
      if FExcluded.IndexOf(NodeKey(Parent) + Missing) >= 0 then Exit(False);
    end
    else if IsOut(Node) then
      Exit(False);
  end;
  if Seg > High(P.Segs) then Exit(Applies(E, Node, Parent));
  if not IsContainer(Node) then Exit(False);
  C := Node.First;
  while C <> nil do
  begin
    if not IsOut(C) and Expands(E, Seg + 1, C, Node) then Exit(True);
    C := C.Next;
  end;
  Result := False;
end;

{ the Sometimes condition, if any }
function TValidator.Applies(E: Integer; Node, Parent: TJson): Boolean;
var
  P: TFieldPath;
begin
  if not FEntries[E].Conditional then Exit(True);
  P := FEntries[E].Path;
  if P.Star[High(P.Segs)] then Parent := Node;
  Result := FEntries[E].Condition(FData, Parent);
end;

function TValidator.IsOut(Node: TJson): Boolean;
begin
  Result := (FExcluded <> nil) and (FExcluded.IndexOf(NodeKey(Node)) >= 0);
end;

function TValidator.Copy_(Node: TJson): TJson;
var
  C: TJson;
begin
  if (FExcluded = nil) or not IsContainer(Node) then Exit(CloneJson(Node));
  Result := TJson.New(Node.Kind);
  C := Node.First;
  while C <> nil do
  begin
    if not IsOut(C) then Result.Add(C.Key, Copy_(C));
    C := C.Next;
  end;
end;

{ builds the result by walking the data along with the rules; nil if nothing is left }
function TValidator.Build(Node, Parent: TJson; const Active: array of Integer; Depth: Integer): TJson;
var
  I, K, Count, Index: Integer;
  P: TFieldPath;
  Sub: array of Integer;
  C, R: TJson;
  Key: string;
  Whole, Skip: Boolean;
begin
  Result := nil;
  Whole := False;
  for I := 0 to High(Active) do
  begin
    P := FEntries[Active[I]].Path;
    if (Length(P.Segs) <> Depth) or not Applies(Active[I], Node, Parent) then Continue;
    { "array" alone with validated children: only the children go in }
    Skip := False;
    if (rfPlainArray in FEntries[Active[I]].Rules.Flags) and not IsNull(Node) then
      for K := 0 to High(Active) do
        if (Length(FEntries[Active[K]].Path.Segs) > Depth) and Expands(Active[K], Depth, Node, Parent) then
        begin
          Skip := True;
          Break;
        end;
    if not Skip then Whole := True;
  end;
  if Whole then Exit(Copy_(Node));
  if not IsContainer(Node) then Exit;
  C := Node.First;
  Index := 0;
  while C <> nil do
  begin
    if Node.Kind = jkArray then Key := IntToStr(Index) else Key := C.Key;
    if not IsOut(C) then
    begin
      Sub := nil;
      SetLength(Sub, Length(Active));
      Count := 0;
      for I := 0 to High(Active) do
      begin
        P := FEntries[Active[I]].Path;
        if (Length(P.Segs) > Depth) and (P.Star[Depth] or (P.Segs[Depth] = Key)) then
        begin
          Sub[Count] := Active[I];
          Inc(Count);
        end;
      end;
      if (Count > 0) and LastOfKey(Node, C) then
      begin
        SetLength(Sub, Count);
        R := Build(C, Node, Sub, Depth + 1);
        if R <> nil then
        begin
          if Result = nil then Result := TJson.New(Node.Kind);
          { in a list, Key holds the original position }
          Result.Add(Key, R);
        end;
      end;
    end;
    Inc(Index);
    C := C.Next;
  end;
end;

function TValidator.Validated: TJson;
var
  I: Integer;
  Simple: Boolean;
  N: TJson;
  Active: array of Integer;
begin
  Validate;
  Simple := (FExcluded = nil) and (FData.Kind = jkObject) and (FEntryCount <= LargeSize);
  for I := 0 to FEntryCount - 1 do
    Simple := Simple and (Length(FEntries[I].Path.Segs) = 1) and not FEntries[I].Path.Star[0] and not FEntries[I].Overlaps and
      not FEntries[I].Conditional;
  if Simple then
  begin
    Result := TJson.New(jkObject);
    for I := 0 to FEntryCount - 1 do
    begin
      N := Step(FData, FEntries[I].Path.Segs[0], -1);
      if (N <> nil) and (Result.Find(N.Key) = nil) then Result.Add(N.Key, CloneJson(N));
    end;
    Exit;
  end;
  Active := nil;
  SetLength(Active, FEntryCount);
  for I := 0 to FEntryCount - 1 do Active[I] := I;
  Result := Build(FData, FData, Active, 0);
  if Result = nil then Result := TJson.New(jkObject);
end;

function TValidator.Safe: TValidatedInput;
begin
  Result := TValidatedInput.Create;
  Result.FData := Validated;
end;

function TValidator.GetValue(const AField: string): TJson;
var
  P: TFieldPath;
  I: Integer;
begin
  P := PathOf(AField);
  Result := FData;
  for I := 0 to High(P.Segs) do
  begin
    if Result = nil then Exit;
    Result := Step(Result, P.Segs[I], P.Index[I]);
  end;
end;

{ ---------- Validator ---------- }

class function Validator.Make(Data: TJson; const Rules: array of string): TValidator;
begin
  Result := TValidator.Make(Data, Rules);
end;

class function Validator.Make(Data: TJson; const Rules, Messages: array of string): TValidator;
begin
  Result := TValidator.Make(Data, Rules, Messages, []);
end;

class function Validator.Make(Data: TJson; const Rules, Messages, Attributes: array of string): TValidator;
begin
  Result := TValidator.Make(Data, Rules, Messages, Attributes);
end;

class function Validator.Validate(Data: TJson; const Rules: array of string): TJson;
begin
  Result := TValidator.Make(Data, Rules).Validated;
end;

class procedure Validator.Extend(const Name: string; RuleClass: TRuleClass);
begin
  RegisterExtension(Name, '', Pointer(RuleClass), nil, RuleClass.Implicit);
end;

class procedure Validator.Extend(const Name: string; Func: TRuleFunc; const Message: string);
begin
  RegisterExtension(Name, Message, nil, Pointer(Func), False);
end;

class procedure Validator.FakeDnsLookups(Value: Boolean);
begin
  FakeDns := Value;
end;

{$I clermont.validation.fluent.inc}

end.
