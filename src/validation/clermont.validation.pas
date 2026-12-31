{ Validation, independent of HTTP.

    Validation := Validator.Make(Data, ['name', 'required|string|max:100',
      'email', 'required|email|' + Rule.Unique('customers').Ignore(Id), 'items.*.qty', 'required|integer|min:1']);
    Validation.Validate;                 raises EValidation (422) with the messages
    Clean := Validation.Validated;       only the fields that have rules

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
    function Check(ARule: TCompiledRule): Boolean;
    function CheckMore(ARule: TCompiledRule): Boolean;
    function Overlapping(Entry: Integer; out Failed: Boolean): Boolean;
    function CheckAnyOf(ARule: TCompiledRule): Boolean;
    function CheckPassword(ARule: TCompiledRule): Boolean;
    function CheckFile(ARule: TCompiledRule): Boolean;
    function CheckDimensions(ARule: TCompiledRule; UploadedFile: TUploadedFile): Boolean;
    function CheckDates(ARule: TCompiledRule): Boolean;
    function CheckCompare(ARule: TCompiledRule): Boolean;
    function CheckCustom(CustomRule: TCompiledRule): Boolean;
    function CheckDistinct(ARule: TCompiledRule): Boolean;
    function CheckInArray(ARule: TCompiledRule): Boolean;
    function CheckPresence(ARule: TCompiledRule): Boolean;
    function CheckArrayKeys(ARule: TCompiledRule): Boolean;
    procedure CustomFail(const Message: string);
    function Step(Node: TJson; const Seg: string; Index: Integer): TJson;
    function Large(Node: TJson): TLargeNode;
    function NewLarge(Node: TJson): TLargeNode;
    function LastOfKey(Parent, Item: TJson): Boolean;
    { value of another field, using the current field's wildcards }
    function Field(APath: TFieldPath): TJson;
    function FieldName(APath: TFieldPath): string;
    function SegName(Index: Integer): string;
    function CurrentName: string;
    function KeyAt(Level: Integer): string;
    function ConcreteMatch(APath: TFieldPath): Boolean;
    function IsExcluded: Boolean;
    procedure Exclude;
    function SizeOrder(Node: TJson; const Operand: TNumParam; out Order: Integer): Boolean;
    function OtherMatches(ARule: TCompiledRule): Boolean;
    procedure Gather(APath: TFieldPath; Seg: Integer; Node: TJson; ASet: TValueSet; Mode: Integer);
    function ValuesOf(ARule: TCompiledRule; APath: TFieldPath; Mode: Integer; out Fresh: Boolean): TValueSet;
    procedure Batch(ARule: TCompiledRule; ASet: TValueSet; const PresenceQuery: TPresenceQuery);
    function Ask(const PresenceQuery: TPresenceQuery): Int64;
    procedure FailRule(ARule: TCompiledRule; const Key: string);
    function Template(const Key: string; Size: Boolean): string;
    function InlineMessage(const Key: string; out Msg: string): Boolean;
    function Replacements(ARule: TCompiledRule; const Text: string): TStringArray;
    function Display(const Name, Pattern: string): string;
    function DisplayField(APath: TFieldPath): string;
    function DisplayValue(const AField, Value: string): string;
    function SizeType: string;
    procedure CheckUnknown(Node: TJson; const Active: array of Integer; Depth: Integer; const Prefix: string);
    function Build(Node, Parent: TJson; const Active: array of Integer; Depth: Integer): TJson;
    function Copy_(Node: TJson): TJson;
    function IsOut(Node: TJson): Boolean;
    function Expands(EntryIndex, Seg: Integer; Node, Parent: TJson): Boolean;
    function Applies(EntryIndex: Integer; Node, Parent: TJson): Boolean;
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
    { runs after the rules, with or without errors: use Validation.Errors.Add }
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
    class operator := (const DatabaseRule: TDatabaseRule): string;
    class operator + (const Text: string; const DatabaseRule: TDatabaseRule): string;
    class operator + (const DatabaseRule: TDatabaseRule; const Text: string): string;
  end;

  { chained rules: Rule.Str.Min(3).Max(50), Rule.Numeric.Between(1, 9), Rule.Date.After('today') }
  TFluentRule = record
  private
    FText: string;
    function Add(const Name: string): TFluentRule;
    function AddNumber(const Name: string; Number: Double): TFluentRule;
    function AddList(const Name: string; const Items: array of string): TFluentRule;
  public
    { size: characters, value, items or KB, depending on the type }
    function Min(Number: Double): TFluentRule;
    function Max(Number: Double): TFluentRule;
    function Between(Lowest, Highest: Double): TFluentRule;
    function Exactly(Number: Double): TFluentRule;
    { strings }
    function Alpha(OnlyAscii: Boolean = False): TFluentRule;
    function AlphaDash(OnlyAscii: Boolean = False): TFluentRule;
    function AlphaNumeric(OnlyAscii: Boolean = False): TFluentRule;
    function Ascii: TFluentRule;
    function Lowercase: TFluentRule;
    function Uppercase: TFluentRule;
    function StartsWith(const Items: array of string): TFluentRule;
    function EndsWith(const Items: array of string): TFluentRule;
    function DoesntStartWith(const Items: array of string): TFluentRule;
    function DoesntEndWith(const Items: array of string): TFluentRule;
    { numbers }
    function Decimal(AMin: Integer; AMax: Integer = -1): TFluentRule;
    function Digits(Value: Integer): TFluentRule;
    function DigitsBetween(Lowest, Highest: Integer): TFluentRule;
    function MultipleOf(Number: Double): TFluentRule;
    function GreaterThan(const Field: string): TFluentRule;
    function GreaterThanOrEqualTo(const Field: string): TFluentRule;
    function LessThan(const Field: string): TFluentRule;
    function LessThanOrEqualTo(const Field: string): TFluentRule;
    function Same(const Field: string): TFluentRule;
    function Different(const Field: string): TFluentRule;
    { dates: text, another field or today, +7 days... }
    function After(const Text: string): TFluentRule; overload;
    function After(Moment: TDateTime): TFluentRule; overload;
    function AfterOrEqual(const Text: string): TFluentRule; overload;
    function AfterOrEqual(Moment: TDateTime): TFluentRule; overload;
    function Before(const Text: string): TFluentRule; overload;
    function Before(Moment: TDateTime): TFluentRule; overload;
    function BeforeOrEqual(const Text: string): TFluentRule; overload;
    function BeforeOrEqual(Moment: TDateTime): TFluentRule; overload;
    function AfterToday: TFluentRule;
    function TodayOrAfter: TFluentRule;
    function BeforeToday: TFluentRule;
    function TodayOrBefore: TFluentRule;
    function Past: TFluentRule;
    function Future: TFluentRule;
    class operator := (const FluentRule: TFluentRule): string;
    class operator + (const Text: string; const FluentRule: TFluentRule): string;
    class operator + (const FluentRule: TFluentRule; const Text: string): string;
  end;

  TDimensionsRule = record
  private
    FText: string;
    function Add(const Name: string; Number: Double): TDimensionsRule;
  public
    function Width(Value: Integer): TDimensionsRule;
    function Height(Value: Integer): TDimensionsRule;
    function MinWidth(Value: Integer): TDimensionsRule;
    function MinHeight(Value: Integer): TDimensionsRule;
    function MaxWidth(Value: Integer): TDimensionsRule;
    function MaxHeight(Value: Integer): TDimensionsRule;
    { width / height: 3 / 2 }
    function Ratio(Number: Double): TDimensionsRule;
    function MinRatio(Number: Double): TDimensionsRule;
    function MaxRatio(Number: Double): TDimensionsRule;
    function RatioBetween(Lowest, Highest: Double): TDimensionsRule;
    class operator := (const Rule: TDimensionsRule): string;
    class operator + (const Text: string; const Rule: TDimensionsRule): string;
    class operator + (const Rule: TDimensionsRule; const Text: string): string;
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
    class operator := (const EnumRule: TEnumRule): string;
    class operator + (const Value: string; const EnumRule: TEnumRule): string;
    class operator + (const EnumRule: TEnumRule; const Value: string): string;
  end;

  TPasswordRule = record
  private
    FMin, FMax: Integer;
    FOptions: string;
    function Text: string;
    function Add(const Option: string): TPasswordRule;
  public
    function Max(Value: Integer): TPasswordRule;
    function Letters: TPasswordRule;
    function MixedCase: TPasswordRule;
    function Numbers: TPasswordRule;
    function Symbols: TPasswordRule;
    { needs the UncompromisedVerifier hook }
    function Uncompromised(Threshold: Integer = 0): TPasswordRule;
    class operator := (const PasswordRule: TPasswordRule): string;
    class operator + (const Value: string; const PasswordRule: TPasswordRule): string;
    class operator + (const PasswordRule: TPasswordRule; const Value: string): string;
  end;

  { "File" is a reserved word in Pascal: use Rule.FileTypes, Rule.AnyFile or Rule.Image }
  TFileRule = record
  private
    FText, FMin, FMax: string;
    function Text: string;
    function Add(const Content: string): TFileRule;
  public
    { KB, or text with a unit: '500kb', '10mb' (1 mb = 1000 KB) }
    function Min(Kb: Integer): TFileRule; overload;
    function Min(const Size: string): TFileRule; overload;
    function Max(Kb: Integer): TFileRule; overload;
    function Max(const Size: string): TFileRule; overload;
    function Extensions(const List: array of string): TFileRule;
    function Encoding(const Name: string): TFileRule;
    function Dimensions(const Rule: TDimensionsRule): TFileRule;
    class operator := (const FileRule: TFileRule): string;
    class operator + (const Value: string; const FileRule: TFileRule): string;
    class operator + (const FileRule: TFileRule; const Value: string): string;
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
    class operator := (const EmailRule: TEmailRule): string;
    class operator + (const Text: string; const EmailRule: TEmailRule): string;
    class operator + (const EmailRule: TEmailRule; const Text: string): string;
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
    class procedure SetDefaults(const PasswordRule: TPasswordRule); static;
    class function Defaults: string; static;
  end;

  TDnsKind = (dnsAddress, dnsMail);

var
  { ---- hooks, set at boot ---- }
  { how many distinct values of Column exist among Values. Set by Clermont.Validation.Db }
  PresenceVerifier: function(const PresenceQuery: TPresenceQuery): Int64 = nil;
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

function IsFile(Node: TJson): Boolean; inline;
begin
  Result := Node.ClassType = TUploadedValue;
end;

function IsNull(Node: TJson): Boolean; inline;
begin
  Result := (Node = nil) or (Node.Kind = jkNull);
end;

function IsContainer(Node: TJson): Boolean; inline;
begin
  Result := (Node <> nil) and (Node.Kind in [jkArray, jkObject]);
end;

{ a number, or numeric text that TryFloat can read }
function IsNumeric(Node: TJson): Boolean;
var
  Number: Double;
begin
  if (Node = nil) or IsFile(Node) then Exit(False);
  case Node.Kind of
    jkNumber: Result := Node.TryFloat(Number);
    jkString: Result := (Length(Node.Text) < 400) and IsNumberText(Node.Text) and Node.TryFloat(Number);
  else
    Result := False;
  end;
end;

{ value as text }
function TextOf(Node: TJson): string;
var
  Character: Char;
begin
  if IsNull(Node) then Exit('');
  case Node.Kind of
    jkBool: if Node.Text = 'true' then Result := '1' else Result := '';
    jkNumber:
      begin
        for Character in Node.Text do
          if Character in ['.', 'e', 'E'] then Exit(CanonicalNumber(Node.Text));
        Result := Node.Text;
      end;
    jkString: Result := Node.Text;
  else
    Result := '';
  end;
end;

function Filled(Node: TJson): Boolean;
begin
  if Node = nil then Exit(False);
  case Node.Kind of
    jkNull: Result := False;
    jkString: Result := IsFile(Node) or not IsBlankText(Node.Text);
    jkArray, jkObject: Result := Node.Count > 0;
  else
    Result := True;
  end;
end;

function IsAccepted(Node: TJson): Boolean;
begin
  if (Node = nil) or IsFile(Node) then Exit(False);
  case Node.Kind of
    jkBool: Result := Node.Text = 'true';
    jkNumber: Result := Node.Text = '1';
    jkString: Result := (Node.Text = '1') or (Node.Text = 'true') or (Node.Text = 'on') or (Node.Text = 'yes');
  else
    Result := False;
  end;
end;

function IsDeclined(Node: TJson): Boolean;
begin
  if (Node = nil) or IsFile(Node) then Exit(False);
  case Node.Kind of
    jkBool: Result := Node.Text = 'false';
    jkNumber: Result := Node.Text = '0';
    jkString: Result := (Node.Text = '0') or (Node.Text = 'false') or (Node.Text = 'off') or (Node.Text = 'no');
  else
    Result := False;
  end;
end;

function IsTruthy(Node: TJson): Boolean;
begin
  if IsNull(Node) then Exit(False);
  case Node.Kind of
    jkBool: Result := Node.Text = 'true';
    jkNumber: Result := CanonicalNumber(Node.Text) <> '0';
    jkString: Result := IsFile(Node) or ((Node.Text <> '') and (Node.Text <> '0'));
  else
    Result := Node.Count > 0;
  end;
end;

{ same type and same value; missing counts as null }
function SameValue(Left, Right: TJson): Boolean;
var
  Json, Node: TJson;
  Order: Integer;

  function IsFloat(const Text: string): Boolean;
  var
    Character: Char;
  begin
    for Character in Text do
      if Character in ['.', 'e', 'E'] then Exit(True);
    Result := False;
  end;

begin
  if IsNull(Left) or IsNull(Right) then Exit(IsNull(Left) and IsNull(Right));
  if (Left.Kind <> Right.Kind) or (IsFile(Left) <> IsFile(Right)) then Exit(False);
  if IsFile(Left) then Exit(TUploadedValue(Left).UploadedFile = TUploadedValue(Right).UploadedFile);
  case Left.Kind of
    jkNumber:
      Result := (Left.Text = Right.Text) or
        ((IsFloat(Left.Text) = IsFloat(Right.Text)) and CompareNumbers(Left.Text, Right.Text, Order) and (Order = 0));
    jkArray, jkObject:
      begin
        if Left.Count <> Right.Count then Exit(False);
        Json := Left.First;
        Node := Right.First;
        while Json <> nil do
        begin
          if ((Left.Kind = jkObject) and (Json.Key <> Node.Key)) or not SameValue(Json, Node) then Exit(False);
          Json := Json.Next;
          Node := Node.Next;
        end;
        Result := True;
      end;
  else
    Result := Left.Text = Right.Text;
  end;
end;

{ equality between a value and a rule argument, regardless of type. Booleans never match: contains:admin rejects [true] }
function LooseText(Node: TJson; const Text: string): Boolean;
var
  Order: Integer;
begin
  if IsNull(Node) then Exit(Text = '');
  if Node.Kind in [jkBool, jkArray, jkObject] then Exit(False);
  if Node.Text = Text then Exit(True);
  if (Text = '') or not (Text[1] in ['0'..'9', '+', '-', '.']) then Exit(False);
  Result := IsNumeric(Node) and CompareNumbers(Node.Text, Text, Order) and (Order = 0);
end;

{ short integer, without going through Val }
function QuickInt(const Text: string; out Value: Int64): Boolean;
var
  Cursor, Stop: PChar;
begin
  Value := 0;
  Cursor := PChar(Text);
  Stop := Cursor + Length(Text);
  if (Cursor = Stop) or (Stop - Cursor > 18) then Exit(False);
  if Cursor^ = '-' then Inc(Cursor);
  if Cursor = Stop then Exit(False);
  while Cursor < Stop do
  begin
    if not (Cursor^ in ['0'..'9']) then Exit(False);
    Value := Value * 10 + Ord(Cursor^) - 48;
    Inc(Cursor);
  end;
  if Text[1] = '-' then Value := -Value;
  Result := True;
end;

{ an integer TryInt can read: no spaces, "+", leading zeros or decimal part }
function IsInteger(Node: TJson; Strict: Boolean): Boolean;
var
  Value: Int64;
  Text: string;
begin
  if IsFile(Node) or not ((Node.Kind = jkNumber) or ((Node.Kind = jkString) and not Strict)) then Exit(False);
  if not (QuickInt(Node.Text, Value) or Node.TryInt(Value)) then Exit(False);
  Text := Node.Text;
  Result := (Text[1] <> '0') or (Length(Text) = 1);
  if Result and (Text[1] = '-') then Result := (Text = '-0') or (Text[2] <> '0');
end;

function CountOf(Node: TJson): Integer; inline;
begin
  Result := Node.Count;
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
  MessageBag: TMessageBag;
  I: Integer;
begin
  BeginScope;
  try
    MessageBag := TMessageBag.Create;
    for I := 0 to Length(Pairs) div 2 - 1 do MessageBag.Add(Pairs[I * 2], Pairs[I * 2 + 1]);
    Create(MessageBag.Summary, MessageBag.ToJson);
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
  Index, Size, K: Integer;
begin
  Index := FMap.Need(Field);
  if Index >= Length(FLists) then SetLength(FLists, Index * 2 + 4);
  Size := Length(FLists[Index]);
  { a field never repeats the same message }
  if Size < 50 then
    for K := 0 to Size - 1 do
      if FLists[Index][K] = Message then Exit;
  SetLength(FLists[Index], Size + 1);
  FLists[Index][Size] := Message;
  Inc(FCount);
end;

function TMessageBag.Get(const Field: string): TStringArray;
var
  I, K, Size: Integer;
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
        Size := Length(Result);
        SetLength(Result, Size + 1);
        Result[Size] := FLists[I][K];
      end;
end;

function TMessageBag.First(const Field: string): string;
var
  Items: TStringArray;
begin
  Result := '';
  if Field = '' then
  begin
    if FCount > 0 then Result := FLists[0][0];
    Exit;
  end;
  Items := Get(Field);
  if Items <> nil then Result := Items[0];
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
  I, K, Number: Integer;
begin
  Result := nil;
  SetLength(Result, FCount);
  Number := 0;
  for I := 0 to FMap.Count - 1 do
    for K := 0 to High(FLists[I]) do
    begin
      Result[Number] := FLists[I][K];
      Inc(Number);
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
  Writer: TJsonWriter;
  I, K: Integer;
begin
  Writer.Buf := '';
  Writer.Len := 0;
  Writer.Ch('{');
  for I := 0 to FMap.Count - 1 do
  begin
    if I > 0 then Writer.Ch(',');
    Writer.Text(FMap.Keys[I]);
    Writer.Add(':[');
    for K := 0 to High(FLists[I]) do
    begin
      if K > 0 then Writer.Ch(',');
      Writer.Text(FLists[I][K]);
    end;
    Writer.Ch(']');
  end;
  Writer.Ch('}');
  Result := Writer.Done;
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

function CloneJson(Node: TJson): TJson;
var
  Child: TJson;
begin
  if IsFile(Node) then Exit(TUploadedValue.Make(TUploadedValue(Node).UploadedFile));
  if not IsContainer(Node) then Exit(TJson.New(Node.Kind, Node.Text));
  Result := TJson.New(Node.Kind);
  Child := Node.First;
  while Child <> nil do
  begin
    Result.Add(Child.Key, CloneJson(Child));
    Child := Child.Next;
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
function Filter(Node: TJson; const Paths: TPathList; Depth: Integer; Keep: Boolean): TJson;
var
  Child, Root: TJson;
  Sub: TPathList;
  Path: TFieldPath;
  Whole: Boolean;
  Index, Count: Integer;
  Key: string;
begin
  Result := TJson.New(Node.Kind);
  Child := Node.First;
  Index := 0;
  while Child <> nil do
  begin
    if Node.Kind = jkArray then Key := IntToStr(Index) else Key := Child.Key;
    Sub := nil;
    SetLength(Sub, Length(Paths));
    Count := 0;
    Whole := False;
    for Path in Paths do
      if (Length(Path.Segs) > Depth) and (Path.Segs[Depth] = Key) then
        if Length(Path.Segs) = Depth + 1 then Whole := True
        else
        begin
          Sub[Count] := Path;
          Inc(Count);
        end;
    SetLength(Sub, Count);
    Root := nil;
    if Keep then
    begin
      if Whole then Root := CloneJson(Child)
      else if (Sub <> nil) and IsContainer(Child) then
      begin
        Root := Filter(Child, Sub, Depth + 1, True);
        if Root.Count = 0 then Root := nil;
      end;
    end
    else if not Whole then
    begin
      if (Sub <> nil) and IsContainer(Child) then Root := Filter(Child, Sub, Depth + 1, False) else Root := CloneJson(Child);
    end;
    if Root <> nil then Result.Add(Key, Root);
    Inc(Index);
    Child := Child.Next;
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
  Child: TJson;
begin
  Result := TValidatedInput.Create;
  { drop what is being replaced; add the new one }
  Result.FData := TJson.New(jkObject);
  Child := FData.First;
  while Child <> nil do
  begin
    if Other.Find(Child.Key) = nil then Result.FData.Add(Child.Key, CloneJson(Child));
    Child := Child.Next;
  end;
  Child := Other.First;
  while Child <> nil do
  begin
    Result.FData.Add(Child.Key, CloneJson(Child));
    Child := Child.Next;
  end;
end;

function TValidatedInput.Merge(const Pairs: array of const): TValidatedInput;
var
  Json, Value: TJson;
  Name: string;
  I: Integer;
begin
  if Odd(Length(Pairs)) then raise EValidationRule.Create('Merge: expected name, value pairs');
  Json := TJson.New(jkObject);
  for I := 0 to Length(Pairs) div 2 - 1 do
  begin
    Name := ConstToString(Pairs[I * 2]);
    case Pairs[I * 2 + 1].VType of
      vtInteger, vtInt64, vtQWord, vtExtended, vtCurrency:
        Value := TJson.New(jkNumber, ConstToString(Pairs[I * 2 + 1]));
      vtBoolean: if Pairs[I * 2 + 1].VBoolean then Value := TJson.New(jkBool, 'true') else Value := TJson.New(jkBool, 'false');
      vtPointer: Value := TJson.New(jkNull); { nil }
      vtObject:
        if Pairs[I * 2 + 1].VObject is TJson then Value := CloneJson(TJson(Pairs[I * 2 + 1].VObject))
        else raise EValidationRule.Create('Merge: value not accepted');
    else
      Value := TJson.New(jkString, ConstToString(Pairs[I * 2 + 1]));
    end;
    Json.Add(Name, Value);
  end;
  Result := Merge(Json);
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
  UploadedFile: TUploadedFile;

  procedure Put(AUploadedFile: TUploadedFile);
  var
    Cursor: PChar;
    Node, Next: TJson;
    Seg, NextSeg: string;
    Index, Count, Level: Integer;
    Last: Boolean;

    { next [segment]; False if there are no more }
    function Read(out Text: string): Boolean;
    var
      Start: PChar;
    begin
      Result := Cursor^ = '[';
      if not Result then Exit;
      Inc(Cursor);
      Start := Cursor;
      while not (Cursor^ in [#0, ']']) do Inc(Cursor);
      SetString(Text, Start, Cursor - Start);
      if Cursor^ = ']' then Inc(Cursor);
    end;

  begin
    Cursor := PChar(AUploadedFile.Field);
    while not (Cursor^ in [#0, '[']) do Inc(Cursor);
    SetString(Seg, PChar(AUploadedFile.Field), Cursor - PChar(AUploadedFile.Field));
    if Seg = '' then Exit;
    Node := FData;
    Level := 1;
    repeat
      Last := not Read(NextSeg) or (Level = MaxPath);
      Next := nil;
      if Node.Kind = jkObject then Next := Node.Find(Seg)
      else if OnlyDigits(Seg) and TryStrToInt(Seg, Count) and (Count < Node.Count) then Next := Node.Items[Count];
      if Last then
      begin
        { in a list, a repeated index becomes a new item }
        Node.Add(Seg, TUploadedValue.Make(AUploadedFile));
        Exit;
      end;
      if not IsContainer(Next) then
      begin
        Index := Ord(jkArray);
        if (NextSeg <> '') and (NextSeg <> '0') then Index := Ord(jkObject);
        Next := TJson.New(TJsonKind(Index));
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
  for UploadedFile in Value do Put(UploadedFile);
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
  Index, Slot: Integer;
  Child: TJson;
begin
  Result := TLargeNode.Create;
  Result.Node := Node;
  SetLength(Result.Items, Node.Count);
  if Node.Kind = jkObject then Result.Map := TStringMap.Create;
  Child := Node.First;
  Index := 0;
  while Child <> nil do
  begin
    Result.Items[Index] := Child;
    if Result.Map <> nil then
    begin
      { repeated key: the last one wins }
      Slot := Result.Map.Need(Child.Key);
      Result.Map.Values[Slot] := Index;
    end;
    Inc(Index);
    Child := Child.Next;
  end;
  FreeAndNil(FLarge[FLargeNext]);
  FLarge[FLargeNext] := Result;
  FLargeNext := (FLargeNext + 1) and High(FLarge);
end;

function TValidator.Step(Node: TJson; const Seg: string; Index: Integer): TJson;
var
  Position: Integer;
  LargeNode: TLargeNode;
begin
  Result := nil;
  if Node = nil then Exit;
  case Node.Kind of
    jkObject:
      if Node.Count <= LargeSize then Result := Node.Find(Seg)
      else
      begin
        LargeNode := Large(Node);
        Position := LargeNode.Map.IndexOf(Seg);
        if Position >= 0 then Result := LargeNode.Items[LargeNode.Map.Values[Position]];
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

function TValidator.SegName(Index: Integer): string;
begin
  if not FPath.Star[Index] then Result := FPath.Segs[Index]
  else if FChain[Index].Kind = jkArray then Result := IntToStr(FAt[Index])
  else Result := FChain[Index + 1].Key;
end;

{ a giant key sent by the client is not repeated in full in every message }
function ShortKey(const Text: string): string;
var
  Count: Integer;
begin
  if Length(Text) <= MaxKeyName then Exit(Text);
  Count := MaxKeyName;
  while (Count > 0) and (Ord(Text[Count + 1]) and $C0 = $80) do Dec(Count);
  Result := Copy(Text, 1, Count) + '...';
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
  I, Index: Integer;
begin
  Index := Level;
  while FChain[Index] = nil do Dec(Index);
  Result := NodeKey(FChain[Index]);
  for I := Index to Level - 1 do Result := Result + '.' + FPath.Segs[I];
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

function TValidator.ConcreteMatch(APath: TFieldPath): Boolean;
var
  I: Integer;
begin
  if Length(APath.Segs) <> Length(FPath.Segs) then Exit(False);
  for I := 0 to High(APath.Segs) do
    if not APath.Star[I] and (APath.Segs[I] <> SegName(I)) then Exit(False);
  Result := True;
end;

function TValidator.Field(APath: TFieldPath): TJson;
var
  I, From, Index: Integer;
begin
  From := 0;
  Index := -1;
  if APath.Stars > 0 then
  begin
    if APath.Stars > FPath.Stars then Exit(nil);
    { same start up to the last wildcard (items.*.a and items.*.b): begins at the item already open }
    if APath.LastStar < Length(FPath.Segs) then
    begin
      I := 0;
      while (I <= APath.LastStar) and (APath.Star[I] = FPath.Star[I]) and (APath.Segs[I] = FPath.Segs[I]) do Inc(I);
      if I > APath.LastStar then From := I;
    end;
  end;
  Result := FChain[From];
  for I := From to High(APath.Segs) do
  begin
    if Result = nil then Exit;
    if APath.Star[I] then
    begin
      { the nth wildcard takes the nth position of the current field }
      repeat Inc(Index) until FPath.Star[Index];
      if FChain[Index].Kind = jkArray then Result := Step(Result, SegName(Index), FAt[Index])
      else Result := Step(Result, SegName(Index), -1);
    end
    else
      Result := Step(Result, APath.Segs[I], APath.Index[I]);
  end;
end;

function TValidator.FieldName(APath: TFieldPath): string;
var
  I, Index: Integer;
begin
  if (APath.Stars = 0) or (APath.Stars > FPath.Stars) then Exit(APath.Text);
  Result := '';
  Index := -1;
  for I := 0 to High(APath.Segs) do
  begin
    if I > 0 then Result := Result + '.';
    if APath.Star[I] then
    begin
      repeat Inc(Index) until FPath.Star[Index];
      Result := Result + ShortKey(SegName(Index));
    end
    else
      Result := Result + APath.Segs[I];
  end;
end;

{ ---------- TValidator: execution ---------- }

function Compatible(Left, Right: TFieldPath): Boolean;
var
  I: Integer;
begin
  if Length(Left.Segs) <> Length(Right.Segs) then Exit(False);
  for I := 0 to High(Left.Segs) do
    if not Left.Star[I] and not Right.Star[I] and (Left.Segs[I] <> Right.Segs[I]) then Exit(False);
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
  ValidatorHook: TValidatorHook;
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
  for ValidatorHook in FAfter do ValidatorHook(Self);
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
  FieldPath: TFieldPath;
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
      FieldPath := FEntries[I].Path;
      if (FieldPath.Stars > 0) <> Wild then
      begin
        HasWild := HasWild or not Wild;
        Continue;
      end;
      FEntry := I;
      FPath := FieldPath;
      if not Wild then
      begin
        for K := 0 to High(FieldPath.Segs) do FChain[K + 1] := Step(FChain[K], FieldPath.Segs[K], FieldPath.Index[K]);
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
  Parent, Child: TJson;
  Index: Integer;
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
  Child := Parent.First;
  Index := 0;
  while Child <> nil do
  begin
    if LastOfKey(Parent, Child) then
    begin
      FChain[Seg + 1] := Child;
      FAt[Seg] := Index;
      Expand(Seg + 1);
      if (FBag <> nil) and (FBag.Count > 0) and (FStopOnFirst or (FBag.Count >= MaxValidationErrors)) then Exit;
    end;
    Inc(Index);
    Child := Child.Next;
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
  Rules: TCompiledRule;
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
    Rules := ASet.Rules[I];
    if Rules.Id in ExcludeRules then
    begin
      if Check(Rules) then Continue;
      if FQuiet then Failed := True else Exclude;
      Break;
    end;
    case Rules.Id of
      rkCustom: Implicit := PExtension(Rules.Extension)^.Implicit;
      rkObject: Implicit := True; { the object decides, in CheckCustom }
      rkPassword: Implicit := False;
    else
      Implicit := Rules.Id in ImplicitRules;
    end;
    if Skip and not Implicit then Continue;
    if (FNode = nil) and (rfSometimes in FFlags) then Continue;
    if Failed and (Rules.Id in [rkUnique, rkExists]) then Continue;
    if Check(Rules) then Continue;
    Failed := True;
    if FQuiet then Break;
    { the ones with more than one message have already added theirs }
    if not (Rules.Id in [rkPassword, rkCustom, rkObject]) then FailRule(Rules, Rules.Name);
    if (rfBail in FFlags) or (Rules.Id in ImplicitRules) then Break;
  end;
  FSet := Before;
end;

{ ---------- sizes and dependencies ---------- }

function CompareInt(Value: Int64; const Text: string; out Order: Integer): Boolean;
begin
  Result := CompareNumbers(IntToStr(Value), Text, Order);
end;

function NumberLength(Node: TJson): Integer;
begin
  Result := Length(TextOf(Node));
end;

{ compares the size of Node with Operand; False if they cannot be compared }
function TValidator.SizeOrder(Node: TJson; const Operand: TNumParam; out Order: Integer): Boolean;
var
  Value: Int64;
  Number: Double;
begin
  Order := 0;
  Result := True;
  if (rfNumeric in FFlags) and IsNumeric(Node) then
  begin
    if not (Operand.IsInt and QuickInt(Node.Text, Value)) then Exit(CompareNumbers(Node.Text, Operand.Text, Order));
  end
  else if IsNull(Node) then Value := 0
  else if IsContainer(Node) then Value := CountOf(Node)
  else if IsFile(Node) then
  begin
    Number := TUploadedValue(Node).UploadedFile.Size / 1024;
    if Number > Operand.Float then Order := 1 else if Number < Operand.Float then Order := -1;
    Exit;
  end
  else if Node.Kind = jkString then Value := CharCount(Node.Text)
  else if Node.Kind = jkBool then Value := Ord(Node.Text = 'true')
  else Value := NumberLength(Node);
  if not Operand.IsInt then Exit(CompareInt(Value, Operand.Text, Order));
  if Value > Operand.Int then Order := 1 else if Value < Operand.Int then Order := -1;
end;

{ is any value from the 2nd argument on the value of the other field? }
function TValidator.OtherMatches(ARule: TCompiledRule): Boolean;
var
  Other: TJson;
  I, K: Integer;
  Params: string;
  AsBool: Boolean;
begin
  Other := Field(ARule.Fields[0]);
  Result := True;
  AsBool := False;
  for I := 1 to High(ARule.Params) do
  begin
    Params := ARule.Params[I];
    if IsNull(Other) then
    begin
      if (Length(Params) = 4) and (LowerCase(Params) = 'null') then Exit;
    end
    else if Other.Kind = jkBool then
    begin
      if Params = Other.Text then Exit;
    end
    else
    begin
      if LooseText(Other, Params) then Exit;
      { 1 and "1" match true when the other field has the boolean rule }
      if (Params = 'true') or (Params = 'false') then
      begin
        if not AsBool then
          for K := 0 to FEntryCount - 1 do
            if (rfBoolean in FEntries[K].Rules.Flags) and (FEntries[K].Path.Text = ARule.Fields[0].Text) then AsBool := True;
        if AsBool and not IsContainer(Other) and (IsTruthy(Other) = (Params = 'true')) then Exit;
      end;
    end;
  end;
  Result := False;
end;

{ ---------- sets (distinct, in_array, unique/exists on lists) ---------- }

{ comparison key: values that are equal in the requested mode have the same key }
function SetKey(Node: TJson; Mode: Integer): string;
begin
  if IsNull(Node) then Exit('n');
  if Mode and smText <> 0 then Exit(TextOf(Node));
  if Mode and smNoCase <> 0 then
    if Node.Kind in [jkString, jkNumber] then Exit('s' + Lower(TextOf(Node)));
  case Node.Kind of
    jkBool: Result := 'b' + Node.Text;
    jkNumber:
      if (Mode and smStrict = 0) or (Pos('.', Node.Text) = 0) and (Pos('e', LowerCase(Node.Text)) = 0) then
        Result := '#' + CanonicalNumber(Node.Text)
      else
        Result := 'f' + CanonicalNumber(Node.Text);
    jkString:
      if IsFile(Node) then Result := 'a' + IntToStr(PtrInt(TUploadedValue(Node).UploadedFile))
      else if (Mode and smStrict = 0) and IsNumeric(Node) then Result := '#' + CanonicalNumber(Node.Text)
      else Result := 's' + Node.Text;
  else
    Result := 'v';
  end;
end;

procedure TValidator.Gather(APath: TFieldPath; Seg: Integer; Node: TJson; ASet: TValueSet; Mode: Integer);
var
  Child: TJson;
  Index: Integer;
begin
  while (Seg <= High(APath.Segs)) and not APath.Star[Seg] do
  begin
    Node := Step(Node, APath.Segs[Seg], APath.Index[Seg]);
    if Node = nil then Exit;
    Inc(Seg);
  end;
  if Seg <= High(APath.Segs) then
  begin
    if not IsContainer(Node) then Exit;
    Child := Node.First;
    while Child <> nil do
    begin
      if LastOfKey(Node, Child) then Gather(APath, Seg + 1, Child, ASet, Mode);
      Child := Child.Next;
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
  Index := ASet.Map.Need(SetKey(Node, Mode));
  Inc(ASet.Map.Values[Index]);
end;

function TValidator.ValuesOf(ARule: TCompiledRule; APath: TFieldPath; Mode: Integer; out Fresh: Boolean): TValueSet;
var
  ValueSet: TValueSet;
begin
  Fresh := False;
  { the same rule text can serve several fields }
  for ValueSet in FSets do
    if (ValueSet.Rule = ARule) and (ValueSet.Path = APath) then Exit(ValueSet);
  Result := TValueSet.Create;
  Result.Rule := ARule;
  Result.Path := APath;
  Fresh := True;
  Result.Map := TStringMap.Create;
  SetLength(FSets, Length(FSets) + 1);
  FSets[High(FSets)] := Result;
  Gather(APath, 0, FData, Result, Mode);
end;

function TValidator.CheckDistinct(ARule: TCompiledRule): Boolean;
var
  ValueSet: TValueSet;
  Position: Integer;
  Fresh: Boolean;
begin
  if IsContainer(FNode) and (FNode.Count > 0) then Exit(True);
  ValueSet := ValuesOf(ARule, FPath, ARule.Option, Fresh);
  Position := ValueSet.Map.IndexOf(SetKey(FNode, ARule.Option));
  if (Position >= 0) and (ValueSet.Map.Values[Position] > 1) then Exit(False);
  if ARule.Option and smStrict <> 0 then Exit(True);
  { loose comparison: true == 1, null == "", false == 0 }
  if not IsNull(FNode) and (FNode.Kind = jkBool) then
  begin
    if FNode.Text = 'true' then Exit(ValueSet.Truthy <= 1);
    Exit(ValueSet.Falsy <= 1);
  end;
  if IsNull(FNode) then Exit(ValueSet.Nullish <= 1);
  if IsTruthy(FNode) then Exit(ValueSet.Trues = 0);
  Result := (ValueSet.Falses = 0) and ((ValueSet.Nulls = 0) or ((FNode.Kind = jkString) and (FNode.Text = '0')));
end;

function TValidator.CheckInArray(ARule: TCompiledRule): Boolean;
var
  Fresh: Boolean;
begin
  if IsContainer(FNode) then Exit(False);
  Result := ValuesOf(ARule, ARule.Fields[0], smStrict, Fresh).Map.IndexOf(SetKey(FNode, smStrict)) >= 0;
end;

function TValidator.Ask(const PresenceQuery: TPresenceQuery): Int64;
begin
  Inc(FQueries);
  Result := PresenceVerifier(PresenceQuery);
end;

{ Checks every value of the list at once. Only if something fails does it split in half until it finds the culprits;
  they end up with Values = -1 }
procedure TValidator.Batch(ARule: TCompiledRule; ASet: TValueSet; const PresenceQuery: TPresenceQuery);
var
  Sub: TPresenceQuery;

  procedure Test(Lo, Hi: Integer);
  var
    Found: Int64;
    Number: Integer;
    Ok: Boolean;
  begin
    if FQueries >= MaxPresenceQueries then Ok := False
    else
    begin
      Sub.Values := Copy(ASet.Map.Keys, Lo, Hi - Lo + 1);
      Found := Ask(Sub);
      if ARule.Id = rkUnique then Ok := Found = 0 else Ok := Found >= Hi - Lo + 1;
    end;
    if Ok then Exit;
    if (Lo = Hi) or (FQueries >= MaxPresenceQueries) then
    begin
      for Number := Lo to Hi do ASet.Map.Values[Number] := -1;
      Exit;
    end;
    Number := (Lo + Hi) div 2;
    Test(Lo, Number);
    Test(Number + 1, Hi);
  end;

var
  Index, Last: Integer;
begin
  Sub := PresenceQuery;
  Index := 0;
  while Index < ASet.Map.Count do
  begin
    Last := Index + PresenceChunk - 1;
    if Last >= ASet.Map.Count then Last := ASet.Map.Count - 1;
    Test(Index, Last);
    Index := Last + 1;
  end;
end;

function TValidator.CheckPresence(ARule: TCompiledRule): Boolean;
var
  PresenceQuery: TPresenceQuery;
  Map: TStringMap;
  Child, IdNode: TJson;
  ValueSet: TValueSet;
  Position, Last: Integer;
  Fresh: Boolean;
begin
  if PresenceVerifier = nil then Bad('unique/exists need the Clermont.Validation.Db unit');
  if IsFile(FNode) then Exit(False);
  PresenceQuery := ARule.Presence;
  if PresenceQuery.Column = '' then
  begin
    Position := High(FPath.Segs);
    { 'ids.*' -> ids }
    while (Position > 0) and FPath.Star[Position] do Dec(Position);
    PresenceQuery.Column := FPath.Segs[Position];
  end;
  if ARule.IgnoreField <> nil then
  begin
    IdNode := Field(ARule.IgnoreField);
    PresenceQuery.HasIgnore := Filled(IdNode) and not IsContainer(IdNode);
    if PresenceQuery.HasIgnore then PresenceQuery.IgnoreId := TextOf(IdNode);
  end;
  if IsNull(FNode) then Exit(ARule.Id = rkUnique);
  if not IsContainer(FNode) then
  begin
    { list field: one query for all of them }
    if (FPath.Stars > 0) and (FEntries[FEntry].Rules = FSet) and ((ARule.IgnoreField = nil) or (ARule.IgnoreField.Stars = 0)) then
    begin
      ValueSet := ValuesOf(ARule, FPath, smText, Fresh);
      if Fresh then Batch(ARule, ValueSet, PresenceQuery);
      Position := ValueSet.Map.IndexOf(TextOf(FNode));
      Exit((Position >= 0) and (ValueSet.Map.Values[Position] >= 0));
    end;
    PresenceQuery.Values := [TextOf(FNode)];
    if ARule.Id = rkUnique then Result := Ask(PresenceQuery) = 0 else Result := Ask(PresenceQuery) > 0;
    Exit;
  end;
  { the field itself is a list: all of them must exist (or none, for unique) }
  if FNode.Count = 0 then Exit(True);
  Map := TStringMap.Create;
  Child := FNode.First;
  while Child <> nil do
  begin
    if IsContainer(Child) or IsNull(Child) or IsFile(Child) then Exit(False);
    Map.Need(TextOf(Child));
    Child := Child.Next;
  end;
  Position := 0;
  while Position < Map.Count do
  begin
    if FQueries >= MaxPresenceQueries then Exit(False);
    Last := Position + PresenceChunk;
    if Last > Map.Count then Last := Map.Count;
    PresenceQuery.Values := Copy(Map.Keys, Position, Last - Position);
    if ARule.Id = rkUnique then Result := Ask(PresenceQuery) = 0 else Result := Ask(PresenceQuery) >= Last - Position;
    if not Result then Exit;
    Position := Last;
  end;
  Result := True;
end;

{ ---------- rules ---------- }

function InParams(Rule: TCompiledRule; const Text: string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Rule.Params) do
    if Rule.Params[I] = Text then Exit(True);
  Result := False;
end;

function CheckEdges(Rule: TCompiledRule; Node: TJson): Boolean;
var
  Text: string;
  I: Integer;
  AtStart, Found: Boolean;
begin
  if not (Node.Kind in [jkString, jkNumber]) or IsFile(Node) then Exit(False);
  Text := TextOf(Node);
  AtStart := Rule.Id in [rkStartsWith, rkDoesntStartWith];
  Found := False;
  for I := 0 to High(Rule.Params) do
  begin
    if (Rule.Params[I] = '') or (Length(Rule.Params[I]) > Length(Text)) then Continue;
    if AtStart then Found := CompareByte(Text[1], Rule.Params[I][1], Length(Rule.Params[I])) = 0
    else Found := CompareByte(Text[Length(Text) - Length(Rule.Params[I]) + 1], Rule.Params[I][1], Length(Rule.Params[I])) = 0;
    if Found then Break;
  end;
  Result := Found = (Rule.Id in [rkStartsWith, rkEndsWith]);
end;

function CheckIn(Rule: TCompiledRule; Node: TJson; AsList: Boolean): Boolean;
var
  Child: TJson;
  I: Integer;
  Text: string;
begin
  if Rule.Id = rkNotIn then
  begin
    if not IsContainer(Node) then
    begin
      if Node.Kind = jkBool then Exit(not InParams(Rule, TextOf(Node)));
      for I := 0 to High(Rule.Params) do
        if LooseText(Node, Rule.Params[I]) then Exit(False);
      Exit(True);
    end;
    Child := Node.First;
    while Child <> nil do
    begin
      if not IsContainer(Child) and not CheckIn(Rule, Child, False) then Exit(False);
      Child := Child.Next;
    end;
    Exit(True);
  end;
  if IsContainer(Node) then
  begin
    if not AsList then Exit(False);
    Child := Node.First;
    while Child <> nil do
    begin
      if IsContainer(Child) or not InParams(Rule, TextOf(Child)) then Exit(False);
      Child := Child.Next;
    end;
    Exit(True);
  end;
  if IsFile(Node) then Exit(False);
  if Node.Kind = jkString then Exit(InParams(Rule, Node.Text));
  Text := TextOf(Node);
  Result := InParams(Rule, Text);
end;

function CheckContains(Rule: TCompiledRule; Node: TJson): Boolean;
var
  I: Integer;
  Child: TJson;
  Found: Boolean;
begin
  if not IsContainer(Node) then Exit(False);
  for I := 0 to High(Rule.Params) do
  begin
    Found := False;
    Child := Node.First;
    while (Child <> nil) and not Found do
    begin
      if Rule.Id = rkContains then Found := LooseText(Child, Rule.Params[I])
      else Found := not IsContainer(Child) and (TextOf(Child) = Rule.Params[I]);
      Child := Child.Next;
    end;
    if Found <> (Rule.Id = rkContains) then Exit(False);
  end;
  Result := True;
end;

{ the keys of a list are its positions }
function HasKey(Node: TJson; const Key: string): Boolean;
var
  Index: Integer;
begin
  if Node.Kind = jkObject then Exit(Node.Find(Key) <> nil);
  Result := OnlyDigits(Key) and TryStrToInt(Key, Index) and (Index < Node.Count);
end;

function TValidator.CheckArrayKeys(ARule: TCompiledRule): Boolean;
var
  Child: TJson;
  Index: Integer;
  Key: string;
begin
  if not IsContainer(FNode) then Exit(False);
  case ARule.Id of
    rkArray, rkArrayKeys:
      begin
        if ARule.Params = nil then Exit(True);
        Child := FNode.First;
        Index := 0;
        while Child <> nil do
        begin
          if FNode.Kind = jkObject then Key := Child.Key else Key := IntToStr(Index);
          if not InParams(ARule, Key) then Exit(False);
          Inc(Index);
          Child := Child.Next;
        end;
        Exit(True);
      end;
    rkRequiredArrayKeys:
      begin
        for Key in ARule.Params do
          if not HasKey(FNode, Key) then Exit(False);
        Exit(True);
      end;
  end;
  for Key in ARule.Params do
    if HasKey(FNode, Key) then Exit(True);
  Result := False;
end;

function CheckEmail(Rule: TCompiledRule; Node: TJson): Boolean;
var
  Domain: string;
begin
  if Node.Kind <> jkString then Exit(False);
  if Rule.Option and 1 <> 0 then Result := IsEmail(Node.Text, emStrict)
  else Result := IsEmail(Node.Text, emRfc);
  if Result and (Rule.Option and 4 <> 0) then Result := IsEmail(Node.Text, emFilter);
  if Result and (Rule.Option and 2 <> 0) then
  begin
    Domain := EmailDomain(Node.Text);
    if FakeDns then Exit(True);
    if DnsLookup = nil then Bad('email:dns needs the DnsLookup hook');
    Result := DnsLookup(Domain, dnsMail);
  end;
end;

function CheckActiveUrl(Node: TJson): Boolean;
var
  Host: string;
begin
  if Node.Kind <> jkString then Exit(False);
  Host := UrlHost(Node.Text);
  if (Host = '') or (Length(Host) > 253) or IsIp(Host) or (Host[1] = '[') then Exit(False);
  if not IsAsciiAlpha(StringReplace(Host, '.', '', [rfReplaceAll]), True, True) then Exit(False);
  if FakeDns then Exit(True);
  if DnsLookup = nil then Bad('active_url needs the DnsLookup hook');
  Result := DnsLookup(Host, dnsAddress);
end;

function CheckEncoding(Rule: TCompiledRule; Node: TJson): Boolean;
var
  Content: string;
  Character: Char;
begin
  if IsFile(Node) then Content := TUploadedValue(Node).UploadedFile.Content
  else if Node.Kind = jkString then Content := Node.Text
  else Exit(not IsContainer(Node));
  Result := True;
  case Rule.Option of
    0: Result := ValidUtf8(Content);
    1:
      for Character in Content do
        if Character > #127 then Exit(False);
    3:
      for Character in Content do
        if Character in [#$81, #$8D, #$8F, #$90, #$9D] then Exit(False);
  end;
end;

function CheckJson(Node: TJson): Boolean;
begin
  if IsFile(Node) then Exit(False);
  case Node.Kind of
    jkNumber: Exit(True);
    jkBool: Exit(Node.Text = 'true');
    jkString: ;
  else
    Exit(False);
  end;
  Result := True;
  BeginScope;
  try
    try
      ParseJson(Node.Text);
    except
      on EJson do Result := False;
    end;
  finally
    EndScope;
  end;
end;

function IsBase64(const Text: string): Boolean;
var
  I, Pad: Integer;
  Character: Char;

  function Value(ACharacter: Char): Integer;
  begin
    case ACharacter of
      'A'..'Z': Result := Ord(ACharacter) - 65;
      'a'..'z': Result := Ord(ACharacter) - 71;
      '0'..'9': Result := Ord(ACharacter) + 4;
      '+': Result := 62;
      '/': Result := 63;
    else
      Result := -1;
    end;
  end;

begin
  if (Text = '') or (Length(Text) and 3 <> 0) then Exit(False);
  Pad := 0;
  if Text[Length(Text)] = '=' then Inc(Pad);
  if Text[Length(Text) - 1] = '=' then Inc(Pad);
  for I := 1 to Length(Text) - Pad do
    if Value(Text[I]) < 0 then Exit(False);
  { leftover bits must be zero: there is only one correct way to write it }
  Character := Text[Length(Text) - Pad];
  case Pad of
    1: Result := Value(Character) and 3 = 0;
    2: Result := Value(Character) and 15 = 0;
  else
    Result := True;
  end;
  if (Pad = 1) and (Text[Length(Text)] <> '=') then Result := False;
end;

function CheckDigits(Rule: TCompiledRule; Node: TJson): Boolean;
var
  Text: string;
  Size: Int64;
begin
  if not (Node.Kind in [jkString, jkNumber]) or IsFile(Node) then Exit(False);
  Text := TextOf(Node);
  if not OnlyDigits(Text) then Exit(False);
  Size := Length(Text);
  case Rule.Id of
    rkDigits: Result := Size = Rule.Nums[0].Float;
    rkDigitsBetween: Result := (Size >= Rule.Nums[0].Float) and (Size <= Rule.Nums[1].Float);
    rkMinDigits: Result := Size >= Rule.Nums[0].Float;
  else
    Result := Size <= Rule.Nums[0].Float;
  end;
end;

function TValidator.CheckAnyOf(ARule: TCompiledRule): Boolean;
var
  RuleSet: TRuleSet;
  Before: TRuleFlags;
  WasQuiet, Failed: Boolean;
begin
  Before := FFlags;
  WasQuiet := FQuiet;
  FQuiet := True;
  Result := False;
  for RuleSet in ARule.Sets do
  begin
    FFlags := RuleSet.Flags;
    Failed := False;
    ApplyRules(RuleSet, Failed);
    if Failed then Continue;
    Result := True;
    Break;
  end;
  FQuiet := WasQuiet;
  FFlags := Before;
end;

function TValidator.CheckPassword(ARule: TCompiledRule): Boolean;
var
  Cursor, Stop: PChar;
  Code: Cardinal;
  Up, Low, Letter, Digit, Symbol: Boolean;
  Param: string;

  procedure Need(Ok: Boolean; const Key: string);
  begin
    if Ok then Exit;
    Result := False;
    if not FQuiet then FailRule(ARule, 'password.' + Key);
  end;

begin
  Result := True;
  if FNode.Kind <> jkString then Exit; { the string rule, which comes along, has already reported it }
  Up := False; Low := False; Letter := False; Digit := False; Symbol := False;
  Cursor := PChar(FNode.Text);
  Stop := Cursor + Length(FNode.Text);
  while Cursor < Stop do
  begin
    Code := NextChar(Cursor, Stop);
    if Code = BadChar then Continue;
    case CategoryOf(Code) of
      UGC_UppercaseLetter: begin Up := True; Letter := True; end;
      UGC_LowercaseLetter: begin Low := True; Letter := True; end;
      UGC_TitlecaseLetter, UGC_ModifierLetter, UGC_OtherLetter: Letter := True;
      UGC_DecimalNumber, UGC_LetterNumber, UGC_OtherNumber: Digit := True;
      UGC_ConnectPunctuation..UGC_ParagraphSeparator: Symbol := True;
    end;
  end;
  for Param in ARule.Params do
    case Param of
      'mixed': Need(Up and Low, 'mixed');
      'letters': Need(Letter, 'letters');
      'symbols': Need(Symbol, 'symbols');
      'numbers': Need(Digit, 'numbers');
    end;
  { the external lookup is only worth it if everything else passed }
  if Result and not FQuiet and (FBag <> nil) and FBag.Has(CurrentName) then Exit;
  if not Result then Exit;
  for Param in ARule.Params do
    if Copy(Param, 1, 13) = 'uncompromised' then
    begin
      if UncompromisedVerifier = nil then Bad('Uncompromised needs the UncompromisedVerifier hook');
      Need(UncompromisedVerifier(FNode.Text, ARule.Option), 'uncompromised');
    end;
end;

function TValidator.CheckDimensions(ARule: TCompiledRule; UploadedFile: TUploadedFile): Boolean;
var
  Width, Hash: Int64;
  Param, Name, Text: string;
  Position: Integer;
  Amount, Factor, Precision: Double;
  CurrentNumber: Extended;
  Code: Integer;

  function Number(const Text: string): Double;
  begin
    Val(Trim(Text), CurrentNumber, Code);
    if Code <> 0 then Bad('dimensions: invalid number in ' + Param);
    Result := CurrentNumber;
  end;

begin
  if DetectMime(UploadedFile.Content) = 'image/svg+xml' then Exit(rfSvg in FFlags);
  if not ImageSize(UploadedFile.Content, Width, Hash) then Exit(False);
  Precision := (Width + Hash) / 2;
  if Hash > Precision then Precision := Hash;
  Precision := 1 / (Precision + 1);
  for Param in ARule.Params do
  begin
    Position := Pos('=', Param);
    Name := Copy(Param, 1, Position - 1);
    Text := Copy(Param, Position + 1, MaxInt);
    Factor := 1;
    Position := Pos('/', Text);
    if Position > 0 then
    begin
      Factor := Number(Copy(Text, Position + 1, MaxInt));
      if Factor = 0 then Bad('dimensions: division by zero in ' + Param);
      SetLength(Text, Position - 1);
    end;
    Amount := Number(Text) / Factor;
    case Name of
      'width': Result := Width = Amount;
      'height': Result := Hash = Amount;
      'min_width': Result := Width >= Amount;
      'min_height': Result := Hash >= Amount;
      'max_width': Result := Width <= Amount;
      'max_height': Result := Hash <= Amount;
      'ratio': Result := Abs(Amount - Width / Hash) <= Precision;
      'min_ratio': Result := Amount - Width / Hash <= Precision;
    else
      Result := Width / Hash - Amount <= Precision;
    end;
    if not Result then Exit;
  end;
  Result := True;
end;

function TValidator.CheckFile(ARule: TCompiledRule): Boolean;
var
  UploadedFile: TUploadedFile;
  Mime, Param, Ext: string;
begin
  if not IsFile(FNode) then Exit(False);
  if ARule.Id = rkFile then Exit(True);
  UploadedFile := TUploadedValue(FNode).UploadedFile;
  if ARule.Id = rkDimensions then Exit(CheckDimensions(ARule, UploadedFile));
  Ext := Trim(UploadedFile.ClientExtension);
  { a script name does not pass, even with image content }
  if not InParams(ARule, 'php') then
    case Ext of
      'php', 'php3', 'php4', 'php5', 'php7', 'php8', 'phtml', 'phar': Exit(False);
    end;
  if ARule.Id = rkExtensions then Exit(InParams(ARule, Ext));
  Mime := DetectMime(UploadedFile.Content);
  if ARule.Id = rkImage then
    case Mime of
      'image/jpeg', 'image/png', 'image/gif', 'image/bmp', 'image/webp', 'image/avif', 'image/heic', 'image/heif': Exit(True);
      'image/svg+xml': Exit(InParams(ARule, 'allow_svg'));
    else
      Exit(False);
    end;
  if ARule.Id = rkMimetypes then
  begin
    for Param in ARule.Params do
      if (Param = Mime) or ((Length(Param) > 2) and (Copy(Param, Length(Param) - 1, 2) = '/*') and
        (Copy(Mime, 1, Length(Param) - 1) = Copy(Param, 1, Length(Param) - 1))) then Exit(True);
    Exit(False);
  end;
  for Param in ARule.Params do
    if ExtensionMatches(Param, Mime) then
    begin
      { csv, json, md... are all plain text: the file name decides }
      if (Mime <> 'text/plain') or (Param = 'txt') or (Param = Ext) then Exit(True);
    end;
  Result := False;
end;

function TValidator.CheckDates(ARule: TCompiledRule): Boolean;
var
  Value, Limit: TMoment;
  HasValue, HasLimit: Boolean;
  Other: TJson;
  Format, Text: string;
  Flag: Boolean;
  I: Integer;

  function Read(const Format, Content: string; out Moment: TMoment): Boolean;
  begin
    Result := ((Format <> '') and ParseDateFormat(Format, Content, Moment)) or ParseDate(Content, NowLocal, Moment, Flag);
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
  if ARule.When.Constant and (Format = '') then
  begin
    HasLimit := True;
    Limit := ARule.When.Moment;
  end
  else if (ARule.Fields[0].Stars = 0) and (ARule.When.Valid or (Format <> '')) then HasLimit := Read(Format, ARule.Params[0], Limit);
  if not HasLimit then
  begin
    { not a date: it is another field, which may have its own format }
    Other := Field(ARule.Fields[0]);
    if IsNull(Other) then Exit((ARule.Id in [rkAfter, rkAfterOrEqual]) or (Format <> ''));
    if not (Other.Kind in [jkString, jkNumber]) or IsFile(Other) then Exit(False);
    for I := 0 to FEntryCount - 1 do
      if (FEntries[I].Rules.DateFormat <> '') and (FEntries[I].Path.Text = ARule.Fields[0].Text) then
        Format := FEntries[I].Rules.DateFormat;
    Text := TextOf(Other);
    if not Read(Format, Text, Limit) then Exit(ARule.Id in [rkAfter, rkAfterOrEqual]);
  end;
  case ARule.Id of
    rkAfter: Result := Value > Limit;
    rkAfterOrEqual: Result := Value >= Limit;
    rkBefore: Result := Value < Limit;
    rkBeforeOrEqual: Result := Value <= Limit;
  else
    Result := Value = Limit;
  end;
end;

{ gt, gte, lt, lte: against a number or another field }
function TValidator.CheckCompare(ARule: TCompiledRule): Boolean;
var
  Other: TJson;
  Order: Integer;
  Before: TRuleFlags;
  Operand: TNumParam;
  Ok: Boolean;
begin
  Other := Field(ARule.Fields[0]);
  Before := FFlags;
  if IsNumeric(FNode) then Include(FFlags, rfNumeric);
  Order := 0;
  if ARule.Nums <> nil then
    Ok := IsNull(Other) and ((IsContainer(FNode) and (FFlags * [rfArray, rfList] <> [])) or
      (not IsNull(FNode) and IsFile(FNode)) or IsNumeric(FNode)) and
      SizeOrder(FNode, ARule.Nums[0], Order)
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
    Operand := Default(TNumParam);
    Operand.IsInt := True;
    if (rfNumeric in FFlags) and IsNumeric(Other) then
    begin
      Operand.Text := Other.Text;
      Operand.IsInt := QuickInt(Operand.Text, Operand.Int);
    end
    else if IsContainer(Other) then Operand.Int := Other.Count
    else if IsFile(Other) then Operand.Float := TUploadedValue(Other).UploadedFile.Size / 1024
    else Operand.Int := CharCount(TextOf(Other));
    if Operand.Text = '' then Operand.Text := IntToStr(Operand.Int);
    Ok := SizeOrder(FNode, Operand, Order);
  end;
  FFlags := Before;
  if not Ok then Exit(False);
  case ARule.Id of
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

function TValidator.CheckCustom(CustomRule: TCompiledRule): Boolean;
var
  Extension: PExtension;
  Obj: TRule;
  NewCustomRule: TCustomRule;
  Outer: Boolean;
  OuterRule: TCompiledRule;
begin
  Obj := nil;
  Extension := PExtension(CustomRule.Extension);
  if CustomRule.Id = rkObject then
  begin
    Obj := LiveRules;
    while (Obj <> nil) and (Obj.FSerial <> CustomRule.Serial) do Obj := Obj.FAfter;
    if Obj = nil then Bad('The object passed to Rule.Use was already freed, or belongs to another thread');
    if not Obj.Implicit and ((FNode = nil) or ((FNode.Kind = jkString) and not IsFile(FNode) and IsBlankText(FNode.Text)) or
      ((rfNullable in FFlags) and (FNode.Kind = jkNull))) then Exit(True);
  end
  else if Extension^.Func <> nil then
  begin
    Result := TRuleFunc(Extension^.Func)(CurrentName, FNode, CustomRule.Params);
    if Result or FQuiet then Exit;
    FCustomRule := CustomRule;
    if Extension^.Message <> '' then CustomFail(Extension^.Message) else CustomFail('validation.' + CustomRule.Name);
    Exit(False);
  end
  else
  begin
    { one instance per rule, reused across the items of a list }
    for NewCustomRule in FCustom do
      if NewCustomRule.Rule = CustomRule then Obj := NewCustomRule.Obj;
    if Obj = nil then
    begin
      Obj := TRuleClass(Extension^.RuleClass).Create;
      Obj.FParams := CustomRule.Params;
      NewCustomRule := TCustomRule.Create;
      NewCustomRule.Rule := CustomRule;
      NewCustomRule.Obj := Obj;
      SetLength(FCustom, Length(FCustom) + 1);
      FCustom[High(FCustom)] := NewCustomRule;
    end;
  end;
  { the rule may use another validator, or this one (Validator.GetValue) }
  Outer := FCustomFailed;
  OuterRule := FCustomRule;
  FCustomFailed := False;
  FCustomRule := CustomRule;
  Obj.FValidator := Self;
  Obj.Validate(CurrentName, FNode, @CustomFail);
  Result := not FCustomFailed;
  FCustomFailed := Outer;
  FCustomRule := OuterRule;
end;

{ the most common rules, without local strings (which would cost an exception block per call) }
function TValidator.Check(ARule: TCompiledRule): Boolean;
var
  Node: TJson;
  Order: Integer;
begin
  Node := FNode;
  if (ARule.Id in TextRules) and (Node <> nil) and IsFile(Node) then Exit(False);
  case ARule.Id of
    rkRequired: Result := Filled(Node);
    rkString: Result := (Node.Kind = jkString) and not IsFile(Node);
    rkInteger: Result := IsInteger(Node, ARule.Option = 1);
    rkNumeric: Result := ((ARule.Option = 0) or (Node.Kind = jkNumber)) and IsNumeric(Node);
    rkBoolean:
      case Node.Kind of
        jkBool: Result := True;
        jkNumber, jkString: Result := (ARule.Option = 0) and ((Node.Text = '1') or (Node.Text = '0'));
      else
        Result := False;
      end;
    rkMin: Result := SizeOrder(Node, ARule.Nums[0], Order) and (Order >= 0);
    rkMax: Result := SizeOrder(Node, ARule.Nums[0], Order) and (Order <= 0);
    rkSize: Result := SizeOrder(Node, ARule.Nums[0], Order) and (Order = 0);
    rkBetween:
      Result := SizeOrder(Node, ARule.Nums[0], Order) and (Order >= 0) and SizeOrder(Node, ARule.Nums[1], Order) and (Order <= 0);
    rkIn, rkNotIn: Result := CheckIn(ARule, Node, rfArray in FFlags);
    rkEnum: Result := (Node.Kind = jkString) and InParams(ARule, Node.Text);
    rkEmail:
      if ARule.Option = 0 then Result := (Node.Kind = jkString) and IsEmail(Node.Text, emRfc) else Result := CheckEmail(ARule, Node);
    rkArray: Result := IsContainer(Node) and ((ARule.Params = nil) or CheckArrayKeys(ARule));
    rkUnique, rkExists: Result := CheckPresence(ARule);
  else
    Result := CheckMore(ARule);
  end;
end;

function TValidator.CheckMore(ARule: TCompiledRule): Boolean;
var
  Node, Other: TJson;
  Order, I: Integer;
  FieldPath: TFieldPath;
  Moment: TMoment;
  Flag: Boolean;
  Params: string;

  function AnyField(Want: Boolean; Present: Boolean): Boolean;
  var
    K: Integer;
    Active: Boolean;
  begin
    for K := 0 to High(ARule.Fields) do
    begin
      if Present then Active := Field(ARule.Fields[K]) <> nil else Active := Filled(Field(ARule.Fields[K]));
      if Active = Want then Exit(True);
    end;
    Result := False;
  end;

  function MatchRegex: Boolean;
  begin
    if not (Node.Kind in [jkString, jkNumber]) or IsFile(Node) then Exit(False);
    { rmLimit fails both rules }
    if ARule.Id = rkRegex then Result := ARule.Regex.Match(Node.Text, FRegexBudget) = rmYes
    else Result := ARule.Regex.Match(Node.Text, FRegexBudget) = rmNo;
  end;

begin
  Node := FNode;
  Result := True;
  case ARule.Id of
    rkAccepted: Result := IsAccepted(Node);
    rkAcceptedIf: Result := not OtherMatches(ARule) or IsAccepted(Node);
    rkDeclined: Result := IsDeclined(Node);
    rkDeclinedIf: Result := not OtherMatches(ARule) or IsDeclined(Node);
    rkFilled: Result := (Node = nil) or Filled(Node);
    rkMissing: Result := Node = nil;
    rkMissingIf: Result := (Node = nil) or not OtherMatches(ARule);
    rkMissingUnless: Result := (Node = nil) or OtherMatches(ARule);
    rkMissingWith: Result := (Node = nil) or not AnyField(True, True);
    rkMissingWithAll: Result := (Node = nil) or AnyField(False, True);
    rkPresent: Result := Node <> nil;
    rkPresentIf: Result := (Node <> nil) or not OtherMatches(ARule);
    rkPresentUnless: Result := (Node <> nil) or OtherMatches(ARule);
    rkPresentWith: Result := (Node <> nil) or not AnyField(True, True);
    rkPresentWithAll: Result := (Node <> nil) or AnyField(False, True);
    rkRequiredIf: Result := Filled(Node) or (Field(ARule.Fields[0]) = nil) or not OtherMatches(ARule);
    rkRequiredIfAccepted: Result := Filled(Node) or not IsAccepted(Field(ARule.Fields[0]));
    rkRequiredIfDeclined: Result := Filled(Node) or not IsDeclined(Field(ARule.Fields[0]));
    rkRequiredUnless: Result := Filled(Node) or OtherMatches(ARule);
    rkRequiredWith: Result := Filled(Node) or not AnyField(True, False);
    rkRequiredWithAll: Result := Filled(Node) or AnyField(False, False);
    rkRequiredWithout: Result := Filled(Node) or not AnyField(False, False);
    rkRequiredWithoutAll: Result := Filled(Node) or AnyField(True, False);

    rkExclude: Result := False;
    rkExcludeIf: Result := (Field(ARule.Fields[0]) = nil) or not OtherMatches(ARule);
    rkExcludeUnless: Result := OtherMatches(ARule);
    rkExcludeWith: Result := Field(ARule.Fields[0]) = nil;
    rkExcludeWithout: Result := not AnyField(False, False);

    rkProhibited: Result := not Filled(Node);
    rkProhibitedIf: Result := not Filled(Node) or not OtherMatches(ARule);
    rkProhibitedUnless: Result := not Filled(Node) or OtherMatches(ARule);
    rkProhibitedIfAccepted: Result := not Filled(Node) or not IsAccepted(Field(ARule.Fields[0]));
    rkProhibitedIfDeclined: Result := not Filled(Node) or not IsDeclined(Field(ARule.Fields[0]));
    rkProhibits: Result := not Filled(Node) or not AnyField(True, False);

    rkAlpha:
      if (Node.Kind <> jkString) or IsFile(Node) then Result := False
      else if ARule.Option = 1 then Result := IsAsciiAlpha(Node.Text, False, False)
      else Result := IsMadeOf(Node.Text, catLetter + catMark, False);
    rkAlphaDash, rkAlphaNum:
      if not (Node.Kind in [jkString, jkNumber]) or IsFile(Node) then Result := False
      else if ARule.Option = 1 then Result := IsAsciiAlpha(TextOf(Node), True, ARule.Id = rkAlphaDash)
      else Result := IsMadeOf(TextOf(Node), catLetter + catMark + catNumber, ARule.Id = rkAlphaDash);
    rkAscii:
      begin
        Result := (Node.Kind = jkString) and not IsFile(Node);
        if Result then
          for I := 1 to Length(Node.Text) do
            if Node.Text[I] > #127 then Exit(False);
      end;
    rkArrayKeys, rkRequiredArrayKeys, rkInArrayKeys: Result := CheckArrayKeys(ARule);
    rkList: Result := (Node.Kind = jkArray) or ((Node.Kind = jkObject) and (Node.Count = 0));
    rkContains, rkDoesntContain: Result := CheckContains(ARule, Node);
    rkStartsWith, rkEndsWith, rkDoesntStartWith, rkDoesntEndWith: Result := CheckEdges(ARule, Node);
    rkBase64: Result := (Node.Kind = jkString) and not IsFile(Node) and IsBase64(Node.Text);

    rkAfter, rkAfterOrEqual, rkBefore, rkBeforeOrEqual, rkDateEquals: Result := CheckDates(ARule);
    rkDate: Result := (Node.Kind = jkString) and not IsFile(Node) and ParseDate(Node.Text, 0, Moment, Flag) and Flag;
    rkDateFormat:
      begin
        if not (Node.Kind in [jkString, jkNumber]) or IsFile(Node) then Exit(False);
        Params := TextOf(Node);
        for I := 0 to High(ARule.Params) do
          if ParseDateFormat(ARule.Params[I], Params, Moment) then Exit;
        Result := False;
      end;

    rkSame: Result := SameValue(Node, Field(ARule.Fields[0]));
    rkConfirmed:
      begin
        if ARule.Fields <> nil then Other := Field(ARule.Fields[0])
        else
        begin
          I := High(FPath.Segs);
          Other := Step(FChain[I], SegName(I) + '_confirmation', -1);
        end;
        Result := SameValue(Node, Other);
      end;
    rkDifferent:
      for FieldPath in ARule.Fields do
      begin
        Other := Field(FieldPath);
        if (Other <> nil) and SameValue(Node, Other) then Exit(False);
      end;
    rkGt, rkGte, rkLt, rkLte: Result := CheckCompare(ARule);
    rkDigits, rkDigitsBetween, rkMinDigits, rkMaxDigits: Result := CheckDigits(ARule, Node);
    rkDecimal:
      begin
        if not IsNumeric(Node) then Exit(False);
        I := DecimalPlaces(Node.Text);
        if I < 0 then Exit(False);
        if Length(ARule.Nums) = 1 then Result := I = ARule.Nums[0].Float
        else Result := (I >= ARule.Nums[0].Float) and (I <= ARule.Nums[1].Float);
      end;
    rkMultipleOf: Result := IsNumeric(Node) and IsMultipleOf(Node.Text, ARule.Nums[0].Text);
    rkDistinct: Result := CheckDistinct(ARule);
    rkInArray: Result := CheckInArray(ARule);

    rkRegex, rkNotRegex: Result := MatchRegex;
    rkUrl: Result := (Node.Kind = jkString) and not IsFile(Node) and IsUrl(Node.Text, ARule.Params);
    rkActiveUrl: Result := not IsFile(Node) and CheckActiveUrl(Node);
    rkIp: Result := (Node.Kind = jkString) and IsIp(Node.Text);
    rkIpv4: Result := (Node.Kind = jkString) and IsIp(Node.Text, ip4);
    rkIpv6: Result := (Node.Kind = jkString) and IsIp(Node.Text, ip6);
    rkMacAddress: Result := (Node.Kind = jkString) and IsMacAddress(Node.Text);
    rkUuid: Result := (Node.Kind = jkString) and IsUuid(Node.Text, ARule.Option);
    rkUlid: Result := (Node.Kind = jkString) and IsUlid(Node.Text);
    rkHexColor: Result := (Node.Kind = jkString) and IsHexColor(Node.Text);
    rkLowercase: Result := (Node.Kind = jkString) and not IsFile(Node) and IsLowercase(Node.Text);
    rkUppercase: Result := (Node.Kind = jkString) and not IsFile(Node) and IsUppercase(Node.Text);
    rkTimezone:
      if Node.Kind <> jkString then Result := False
      else if ARule.Params = nil then Result := IsTimeZone(Node.Text)
      else Result := IsTimeZone(Node.Text, ARule.Params[0]);
    rkJson: Result := CheckJson(Node);
    rkEncoding: Result := CheckEncoding(ARule, Node);
    rkFile, rkImage, rkMimes, rkMimetypes, rkExtensions, rkDimensions: Result := CheckFile(ARule);

    rkAnyOf: Result := CheckAnyOf(ARule);
    rkPassword: Result := CheckPassword(ARule);
    rkCurrentPassword:
      begin
        if CurrentPasswordVerifier = nil then Bad('current_password needs the authentication module');
        if ARule.Params <> nil then Params := ARule.Params[0] else Params := '';
        Result := (Node.Kind = jkString) and not IsFile(Node) and CurrentPasswordVerifier(Node.Text, Params);
      end;
    rkCustom, rkObject: Result := CheckCustom(ARule);
  end;
end;

{ ---------- messages (only when something fails) ---------- }

{ 'field.rule', then 'rule', then 'field'; all three accept a wildcard }
function TValidator.InlineMessage(const Key: string; out Msg: string): Boolean;
var
  Name: string;

  function Search(const Text: string): Boolean;
  var
    I: Integer;
  begin
    for I := 0 to Length(FMessages) div 2 - 1 do
      if (FMessages[I * 2] = Text) or ((Pos('*', FMessages[I * 2]) > 0) and MatchesPattern(FMessages[I * 2], Text)) then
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

  function Search(const Text: string): Boolean;
  var
    I: Integer;
  begin
    for I := 0 to Length(FAttributes) div 2 - 1 do
      if (FAttributes[I * 2] = Text) or ((Pos('*', FAttributes[I * 2]) > 0) and MatchesPattern(FAttributes[I * 2], Text)) then
      begin
        Found := FAttributes[I * 2 + 1];
        Exit(True);
      end;
    Result := Lang.FindPattern('validation.attributes.', Text, Found);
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

function TValidator.DisplayField(APath: TFieldPath): string;
begin
  Result := Display(FieldName(APath), APath.Text);
end;

function TValidator.DisplayValue(const AField, Value: string): string;
begin
  if not Lang.Find('validation.values.' + AField + '.' + Value, Result) then Result := Value;
end;

function OrdinalText(Count: Integer): string;
begin
  Result := IntToStr(Count);
  if Copy(Lang.Locale, 1, 2) <> 'en' then Exit(Result + 'º');
  if (Count mod 100) in [11..13] then Exit(Result + 'th');
  case Count mod 10 of
    1: Result := Result + 'st';
    2: Result := Result + 'nd';
    3: Result := Result + 'rd';
  else
    Result := Result + 'th';
  end;
end;

function TValidator.Replacements(ARule: TCompiledRule; const Text: string): TStringArray;
var
  Count: Integer;
  I, Ordinal: Integer;
  Param, Prefix: string;
  Other: TJson;
const
  Words: array[1..10] of string = ('first', 'second', 'third', 'fourth', 'fifth', 'sixth', 'seventh', 'eighth', 'ninth', 'tenth');

  procedure Put(const Name, Text: string);
  begin
    if Count + 2 > Length(Result) then SetLength(Result, Count * 2 + 16);
    Result[Count] := Name;
    Result[Count + 1] := Text;
    Inc(Count, 2);
  end;

  { value of the other field, as the user knows it }
  function OtherValue: string;
  begin
    Other := Field(ARule.Fields[0]);
    if IsContainer(Other) then Exit('array');
    if IsNull(Other) then Param := 'null' else if Other.Kind = jkBool then Param := Other.Text else Param := TextOf(Other);
    Result := DisplayValue(FieldName(ARule.Fields[0]), Param);
    if (Result = Param) and IsNull(Other) then Result := Trans('empty')
    else if (Result = Param) and (Other.Kind = jkBool) then Result := Trans(Param);
  end;

  function List(From: Integer; const AField: string): string;
  var
    K: Integer;
  begin
    Result := '';
    for K := From to High(ARule.Params) do
    begin
      if K > From then Result := Result + ', ';
      if AField = '' then Result := Result + ARule.Params[K] else Result := Result + DisplayValue(AField, ARule.Params[K]);
    end;
  end;

  function FieldList: string;
  var
    K: Integer;
  begin
    Result := '';
    for K := 0 to High(ARule.Fields) do
    begin
      if K > 0 then Result := Result + ' / ';
      Result := Result + DisplayField(ARule.Fields[K]);
    end;
  end;

  { text of the number of a file or of another field, in gt, lt... }
  function Compared: string;
  begin
    if ARule.Nums <> nil then Exit(ARule.Nums[0].Text);
    Other := Field(ARule.Fields[0]);
    if IsNull(Other) then Exit(DisplayField(ARule.Fields[0]));
    if IsContainer(Other) then Exit(IntToStr(Other.Count));
    if IsFile(Other) then Exit(ConstToStrings([TUploadedValue(Other).UploadedFile.Size / 1024])[0]);
    if (rfNumeric in FFlags) and IsNumeric(Other) then Exit(TextOf(Other));
    Result := IntToStr(CharCount(TextOf(Other)));
  end;

begin
  Result := nil;
  Count := 0;
  { positions of the list items }
  Ordinal := 0;
  for I := 0 to High(FPath.Segs) do
  begin
    if FPath.Star[I] and (FChain[I].Kind = jkArray) then Param := IntToStr(FAt[I]) else Param := SegName(I);
    if not OnlyDigits(Param) or (Length(Param) > 9) then Continue;
    Inc(Ordinal);
    if Ordinal > 10 then Break;
    Prefix := Words[Ordinal] + '-';
    Put(Prefix + 'index', Param);
    Param := IntToStr(StrToInt(Param) + 1);
    Put(Prefix + 'position', Param);
    if Ordinal = 1 then
    begin
      Put('index', IntToStr(StrToInt(Param) - 1));
      Put('position', Param);
      Put('ordinal-position', OrdinalText(StrToInt(Param)));
    end;
  end;
  { the field name can also mention the position: 'quantity of item :position' }
  Param := Display(CurrentName, FPath.Text);
  if Count > 0 then Param := ReplaceVars(Param, Copy(Result, 0, Count));
  Put('attribute', Param);
  if (FNode <> nil) and not IsContainer(FNode) and (Pos(':input', LowerCase(Text)) > 0) then
    Put('input', DisplayValue(CurrentName, TextOf(FNode)));

  case ARule.Id of
    rkMin, rkMinDigits: Put('min', ARule.Nums[0].Text);
    rkMax, rkMaxDigits: Put('max', ARule.Nums[0].Text);
    rkSize: Put('size', ARule.Nums[0].Text);
    rkDigits: Put('digits', ARule.Nums[0].Text);
    rkBetween, rkDigitsBetween:
      begin
        Put('min', ARule.Nums[0].Text);
        Put('max', ARule.Nums[1].Text);
      end;
    rkMultipleOf: Put('value', ARule.Nums[0].Text);
    rkDecimal:
      if Length(ARule.Nums) > 1 then Put('decimal', ARule.Nums[0].Text + '-' + ARule.Nums[1].Text) else Put('decimal', ARule.Nums[0].Text);
    rkGt, rkGte, rkLt, rkLte: Put('value', Compared);
    rkAcceptedIf, rkDeclinedIf, rkMissingIf, rkPresentIf, rkRequiredIf, rkProhibitedIf:
      begin
        Put('other', DisplayField(ARule.Fields[0]));
        Put('value', OtherValue);
        Put('values', List(1, FieldName(ARule.Fields[0])));
      end;
    rkMissingUnless, rkPresentUnless, rkRequiredUnless, rkProhibitedUnless:
      begin
        Put('other', DisplayField(ARule.Fields[0]));
        Put('value', DisplayValue(FieldName(ARule.Fields[0]), ARule.Params[1]));
        Put('values', List(1, FieldName(ARule.Fields[0])));
      end;
    rkRequiredIfAccepted, rkRequiredIfDeclined, rkProhibitedIfAccepted, rkProhibitedIfDeclined, rkSame, rkDifferent:
      Put('other', DisplayField(ARule.Fields[0]));
    rkInArray: Put('other', Display(ARule.Fields[0].Text, ARule.Fields[0].Text));
    rkProhibits: Put('other', FieldList);
    rkMissingWith, rkMissingWithAll, rkPresentWith, rkPresentWithAll, rkRequiredWith, rkRequiredWithAll, rkRequiredWithout,
    rkRequiredWithoutAll: Put('values', FieldList);
    rkAfter, rkAfterOrEqual, rkBefore, rkBeforeOrEqual, rkDateEquals:
      if ARule.When.Valid then Put('date', DisplayValue(CurrentName, ARule.Params[0])) else Put('date', DisplayField(ARule.Fields[0]));
    rkDateFormat: Put('format', ARule.Params[0]);
    rkEncoding: Put('encoding', ARule.Params[0]);
    rkIn, rkNotIn, rkEnum, rkInArrayKeys, rkArrayKeys, rkRequiredArrayKeys, rkStartsWith, rkEndsWith, rkDoesntStartWith,
    rkDoesntEndWith, rkDoesntContain, rkContains, rkArray: Put('values', List(0, CurrentName));
    rkMimes, rkMimetypes, rkExtensions: Put('values', List(0, ''));
    rkDimensions:
      for Param in ARule.Params do Put(Copy(Param, 1, Pos('=', Param) - 1), Copy(Param, Pos('=', Param) + 1, MaxInt));
    rkCustom:
      for I := 0 to High(ARule.Params) do Put('param' + IntToStr(I), ARule.Params[I]);
  end;
  SetLength(Result, Count);
end;

procedure TValidator.FailRule(ARule: TCompiledRule; const Key: string);
var
  Text: string;
  Before: TRuleFlags;
begin
  Before := FFlags;
  { in gt, lt... a numeric value is enough to get the number message }
  if (ARule.Id in [rkGt, rkGte, rkLt, rkLte]) and IsNumeric(FNode) then Include(FFlags, rfNumeric);
  Text := Template(Key, ARule.Id in SizeRules);
  Bag.Add(CurrentName, ReplaceVars(Text, Replacements(ARule, Text)));
  FFlags := Before;
end;

{ ---------- result ---------- }

procedure TValidator.CheckUnknown(Node: TJson; const Active: array of Integer; Depth: Integer; const Prefix: string);
var
  Child: TJson;
  Sub: array of Integer;
  I, Pos_, Count: Integer;
  Key, Name: string;
  Known: Boolean;
  FieldPath: TFieldPath;
begin
  Child := Node.First;
  Pos_ := 0;
  while Child <> nil do
  begin
    if Node.Kind = jkArray then Key := IntToStr(Pos_) else Key := Child.Key;
    Name := Prefix + ShortKey(Key);
    Sub := nil;
    SetLength(Sub, Length(Active));
    Count := 0;
    Known := False;
    for I := 0 to High(Active) do
    begin
      FieldPath := FEntries[Active[I]].Path;
      if (Length(FieldPath.Segs) <= Depth) or not (FieldPath.Star[Depth] or (FieldPath.Segs[Depth] = Key)) then Continue;
      if Length(FieldPath.Segs) = Depth + 1 then Known := True
      else
      begin
        Sub[Count] := Active[I];
        Inc(Count);
      end;
    end;
    { when a child has a rule, its siblings need one too }
    if (Count > 0) and IsContainer(Child) then
    begin
      SetLength(Sub, Count);
      CheckUnknown(Child, Sub, Depth + 1, Name + '.');
    end
    else if not Known then
    begin
      if Errors.Count >= MaxValidationErrors then Exit;
      Errors.Add(Name, Trans('validation.prohibited', ['attribute', Display(Name, Name)]));
    end;
    Inc(Pos_);
    Child := Child.Next;
  end;
end;

{ does any FieldPath field exist below Node? The whole list is replaced by the children that have rules }
function TValidator.Expands(EntryIndex, Seg: Integer; Node, Parent: TJson): Boolean;
var
  FieldPath: TFieldPath;
  Child: TJson;
  Missing: string;
begin
  FieldPath := FEntries[EntryIndex].Path;
  if (FieldPath.LastStar < Seg) and not FEntries[EntryIndex].Conditional and (FExcluded = nil) then Exit(True);
  Missing := '';
  while (Seg <= High(FieldPath.Segs)) and not FieldPath.Star[Seg] do
  begin
    if Node <> nil then Parent := Node;
    Node := Step(Node, FieldPath.Segs[Seg], FieldPath.Index[Seg]);
    Inc(Seg);
    if (Node = nil) and (FieldPath.LastStar >= Seg) then Exit(False);
    { a field removed by exclude_* does not count, even if missing }
    if FExcluded = nil then Continue;
    if Node = nil then
    begin
      Missing := Missing + '.' + FieldPath.Segs[Seg - 1];
      if FExcluded.IndexOf(NodeKey(Parent) + Missing) >= 0 then Exit(False);
    end
    else if IsOut(Node) then
      Exit(False);
  end;
  if Seg > High(FieldPath.Segs) then Exit(Applies(EntryIndex, Node, Parent));
  if not IsContainer(Node) then Exit(False);
  Child := Node.First;
  while Child <> nil do
  begin
    if not IsOut(Child) and Expands(EntryIndex, Seg + 1, Child, Node) then Exit(True);
    Child := Child.Next;
  end;
  Result := False;
end;

{ the Sometimes condition, if any }
function TValidator.Applies(EntryIndex: Integer; Node, Parent: TJson): Boolean;
var
  FieldPath: TFieldPath;
begin
  if not FEntries[EntryIndex].Conditional then Exit(True);
  FieldPath := FEntries[EntryIndex].Path;
  if FieldPath.Star[High(FieldPath.Segs)] then Parent := Node;
  Result := FEntries[EntryIndex].Condition(FData, Parent);
end;

function TValidator.IsOut(Node: TJson): Boolean;
begin
  Result := (FExcluded <> nil) and (FExcluded.IndexOf(NodeKey(Node)) >= 0);
end;

function TValidator.Copy_(Node: TJson): TJson;
var
  Child: TJson;
begin
  if (FExcluded = nil) or not IsContainer(Node) then Exit(CloneJson(Node));
  Result := TJson.New(Node.Kind);
  Child := Node.First;
  while Child <> nil do
  begin
    if not IsOut(Child) then Result.Add(Child.Key, Copy_(Child));
    Child := Child.Next;
  end;
end;

{ builds the result by walking the data along with the rules; nil if nothing is left }
function TValidator.Build(Node, Parent: TJson; const Active: array of Integer; Depth: Integer): TJson;
var
  I, K, Count, Index: Integer;
  FieldPath: TFieldPath;
  Sub: array of Integer;
  Child, Root: TJson;
  Key: string;
  Whole, Skip: Boolean;
begin
  Result := nil;
  Whole := False;
  for I := 0 to High(Active) do
  begin
    FieldPath := FEntries[Active[I]].Path;
    if (Length(FieldPath.Segs) <> Depth) or not Applies(Active[I], Node, Parent) then Continue;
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
  Child := Node.First;
  Index := 0;
  while Child <> nil do
  begin
    if Node.Kind = jkArray then Key := IntToStr(Index) else Key := Child.Key;
    if not IsOut(Child) then
    begin
      Sub := nil;
      SetLength(Sub, Length(Active));
      Count := 0;
      for I := 0 to High(Active) do
      begin
        FieldPath := FEntries[Active[I]].Path;
        if (Length(FieldPath.Segs) > Depth) and (FieldPath.Star[Depth] or (FieldPath.Segs[Depth] = Key)) then
        begin
          Sub[Count] := Active[I];
          Inc(Count);
        end;
      end;
      if (Count > 0) and LastOfKey(Node, Child) then
      begin
        SetLength(Sub, Count);
        Root := Build(Child, Node, Sub, Depth + 1);
        if Root <> nil then
        begin
          if Result = nil then Result := TJson.New(Node.Kind);
          { in a list, Key holds the original position }
          Result.Add(Key, Root);
        end;
      end;
    end;
    Inc(Index);
    Child := Child.Next;
  end;
end;

function TValidator.Validated: TJson;
var
  I: Integer;
  Simple: Boolean;
  Node: TJson;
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
      Node := Step(FData, FEntries[I].Path.Segs[0], -1);
      if (Node <> nil) and (Result.Find(Node.Key) = nil) then Result.Add(Node.Key, CloneJson(Node));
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
  FieldPath: TFieldPath;
  I: Integer;
begin
  FieldPath := PathOf(AField);
  Result := FData;
  for I := 0 to High(FieldPath.Segs) do
  begin
    if Result = nil then Exit;
    Result := Step(Result, FieldPath.Segs[I], FieldPath.Index[I]);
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
