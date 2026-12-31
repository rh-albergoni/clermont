{ Everyday helpers: Str, Arr, Number and Carbon.
  No per-request state: everything here can be used from several threads. }
unit Clermont.Support;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils, Math, Clermont.Scope, Clermont.Json, Clermont.Db.Driver;

type
  { Environment variable reader used by the ConfigureFromEnv of the modules.
    When wiring things up, point it to Env from Clermont.Config. }
  TEnvReader = function(const Name, Default: string): string;

  { Str::slug() -> Str.Slug(). `is` and `repeat` are reserved: Str.Matches and Str.Times }
  Str = class
  public
    class function After(const S, Search: string): string; static;
    class function AfterLast(const S, Search: string): string; static;
    class function Before(const S, Search: string): string; static;
    class function BeforeLast(const S, Search: string): string; static;
    class function Between(const S, FromS, ToS: string): string; static;
    class function BetweenFirst(const S, FromS, ToS: string): string; static;
    class function Contains(const S, Needle: string; IgnoreCase: Boolean = False): Boolean; static; overload;
    class function Contains(const S: string; const Needles: array of string; IgnoreCase: Boolean = False): Boolean; static; overload;
    class function ContainsAll(const S: string; const Needles: array of string; IgnoreCase: Boolean = False): Boolean; static;
    class function StartsWith(const S, Needle: string): Boolean; static; overload;
    class function StartsWith(const S: string; const Needles: array of string): Boolean; static; overload;
    class function EndsWith(const S, Needle: string): Boolean; static; overload;
    class function EndsWith(const S: string; const Needles: array of string): Boolean; static; overload;
    { ensures exactly one Cap at the end / one Prefix at the start }
    class function Finish(const S, Cap: string): string; static;
    class function Start(const S, Prefix: string): string; static;
    class function ChopStart(const S, Needle: string): string; static;
    class function ChopEnd(const S, Needle: string): string; static;

    { without accents; anything with no equivalent is dropped }
    class function Ascii(const S: string): string; static;
    class function Slug(const S: string; const Separator: string = '-'): string; static;
    class function Snake(const S: string; const Delimiter: string = '_'): string; static;
    class function Kebab(const S: string): string; static;
    class function Studly(const S: string): string; static;
    class function Camel(const S: string): string; static;
    class function Title(const S: string): string; static;
    class function Headline(const S: string): string; static;
    class function Upper(const S: string): string; static;
    class function Lower(const S: string): string; static;
    class function Ucfirst(const S: string): string; static;
    class function Lcfirst(const S: string): string; static;

    { count characters, not bytes }
    class function Length(const S: string): Integer; static;
    { From is 0-based; negative counts from the end }
    class function Substr(const S: string; From: Integer; Len: Integer = MaxInt): string; static;
    class function Limit(const S: string; Max: Integer = 100; const Ending: string = '...'): string; static;
    class function Words(const S: string; Count: Integer = 100; const Ending: string = '...'): string; static;
    class function WordCount(const S: string): Integer; static;
    class function Mask(const S, MaskChar: string; Index: Integer; Len: Integer = MaxInt): string; static;
    class function PadLeft(const S: string; Len: Integer; const Pad: string = ' '): string; static;
    class function PadRight(const S: string; Len: Integer; const Pad: string = ' '): string; static;
    class function PadBoth(const S: string; Len: Integer; const Pad: string = ' '): string; static;
    class function Reverse(const S: string): string; static;
    class function Squish(const S: string): string; static;
    class function Deduplicate(const S: string; const Ch: string = ' '): string; static;
    class function Times(const S: string; Count: Integer): string; static;
    class function Replace(const Search, ReplaceBy, S: string): string; static;
    class function ReplaceFirst(const Search, ReplaceBy, S: string): string; static;
    class function ReplaceLast(const Search, ReplaceBy, S: string): string; static;
    class function Remove(const Search, S: string): string; static;
    { text that goes inside HTML (emails) }
    class function EscapeHtml(const S: string): string; static;

    { Str::is: * matches anything }
    class function Matches(const Pattern, S: string): Boolean; static; overload;
    class function Matches(const Patterns: array of string; const S: string): Boolean; static; overload;
    class function IsAscii(const S: string): Boolean; static;
    class function IsJson(const S: string): Boolean; static;
    class function IsUuid(const S: string): Boolean; static;
    class function IsUlid(const S: string): Boolean; static;
    class function IsUrl(const S: string): Boolean; static;

    { cryptographic generator: suitable for tokens and passwords }
    class function Random(Len: Integer = 16): string; static;
    class function Password(Len: Integer = 32; Symbols: Boolean = True): string; static;
    class function Uuid: string; static;
    { sortable by time, increasing within the process }
    class function Uuid7: string; static;
    class function OrderedUuid: string; static;
    class function Ulid: string; static;

    class function ToBase64(const S: string): string; static;
    { '' if invalid }
    class function FromBase64(const S: string): string; static;

    { language of Plural/Singular: 'en' (default) or 'pt'. Call at boot }
    class procedure UseLanguage(const Lang: string); static;
    class function Plural(const Word: string; Count: Integer = 2): string; static; overload;
    class function Plural(const Word, Lang: string): string; static; overload;
    class function Singular(const Word: string): string; static; overload;
    class function Singular(const Word, Lang: string): string; static; overload;
  end;

  { Lists and objects in TJson. Dotted paths; a number accesses a list item: 'items.0.name' }
  Arr = class
  public
    { nil if it does not exist }
    class function Get(Data: TJson; const Path: string): TJson; static;
    class function GetString(Data: TJson; const Path: string; const Default: string = ''): string; static;
    class function GetInt(Data: TJson; const Path: string; Default: Int64 = 0): Int64; static;
    class function GetFloat(Data: TJson; const Path: string; Default: Double = 0): Double; static;
    class function GetBool(Data: TJson; const Path: string; Default: Boolean = False): Boolean; static;
    class function Has(Data: TJson; const Path: string): Boolean; static;
    class function HasAny(Data: TJson; const Paths: array of string): Boolean; static;
    { Arr::set. Creates the missing levels. Data takes ownership of Value }
    class procedure Put(Data: TJson; const Path: string; Value: TJson); static; overload;
    class procedure Put(Data: TJson; const Path, Value: string); static; overload;
    class procedure Put(Data: TJson; const Path: string; Value: Int64); static; overload;
    class procedure Forget(Data: TJson; const Path: string); static;
    { new copies }
    class function Only(Data: TJson; const Keys: array of string): TJson; static;
    class function Except_(Data: TJson; const Keys: array of string): TJson; static;
    { values of each item: Pluck(list, 'user.name') }
    class function Pluck(Data: TJson; const Path: string): TJson; static;
    { nested <-> dotted keys }
    class function Dot(Data: TJson): TJson; static;
    class function Undot(Data: TJson): TJson; static;
    class function First(Data: TJson): TJson; static;
    class function Last(Data: TJson): TJson; static;
    { data_get with wildcard: DataGet(J, 'items.*.name') returns a list }
    class function DataGet(Data: TJson; const Path: string): TJson; static;
  end;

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

  ECarbon = class(EConvertError);

  { Rules of an IANA time zone, read once from /usr/share/zoneinfo. Lives until the process ends }
  TTimezone = class
  private
    FName: string;
    FTimes: array of Int64;
    FKinds: array of Byte;
    FOffsets: array of Integer;
    FDst: array of Boolean;
    FAbbr: array of string;
    FHasRule: Boolean;
    FRule: record
      Std, Dst: Integer; StdName, DstName: string; HasDst: Boolean;
      Dates: array[0..1] of record Kind: Char; Month, Week, Day: Integer; Time: Integer; end;
    end;
    FFirst: Integer;
    procedure Load(const FileName: string);
    procedure ParseRule(const S: string);
    function RuleAt(Unix: Int64; out Dst: Boolean): Integer;
    procedure Find(Unix: Int64; out Offset: Integer; out Dst: Boolean; out Abbr: string);
  public
    { seconds east of UTC at that instant }
    function OffsetAt(Unix: Int64): Integer;
    function IsDst(Unix: Int64): Boolean;
    function Abbreviation(Unix: Int64): string;
    { local time -> UTC, with a rule for times that do not exist or occur twice }
    function ToUtc(LocalSeconds: Int64): Int64;
    property Name: string read FName;
  end;

  { Date and time with a time zone. It is a value: each operation returns a new one, nothing to free }
  Carbon = record
  private
    FMs: Int64;       { milliseconds since 1970, UTC }
    FZone: TTimezone; { nil = UTC }
    function LocalMs: Int64;
    class function FromLocal(Ms: Int64; Zone: TTimezone): Carbon; static;
    procedure Decode(out Y, M, D, H, N, S, Ms: Integer);
    class function Encode(Y, M, D, H, N, S, Ms: Integer; Zone: TTimezone): Carbon; static;
  public
    { default time zone (APP_TIMEZONE). Call at boot; otherwise, UTC }
    class procedure SetTimezone(const Name: string); static;
    class function DefaultTimezone: TTimezone; static;
    class function Now: Carbon; static; overload;
    class function Now(const Zone: string): Carbon; static; overload;
    class function Today: Carbon; static;
    class function Tomorrow: Carbon; static;
    class function Yesterday: Carbon; static;
    { ISO 8601, 'yyyy-mm-dd hh:nn:ss', 'yyyy-mm-dd', '@unix', now/today/tomorrow/yesterday }
    class function Parse(const S: string; const Zone: string = ''): Carbon; static;
    class function TryParse(const S: string; out Value: Carbon; const Zone: string = ''): Boolean; static;
    { letters: CreateFromFormat('d/m/Y H:i', '31/12/2026 10:00') }
    class function CreateFromFormat(const Fmt, S: string; const Zone: string = ''): Carbon; static;
    class function CreateDate(Y, M, D: Integer; H: Integer = 0; N: Integer = 0; S: Integer = 0; const Zone: string = ''): Carbon; static;
    class function FromTimestamp(Unix: Int64; const Zone: string = ''): Carbon; static;
    class function FromTimestampMs(Ms: Int64; const Zone: string = ''): Carbon; static;
    { TDateTime already in the default time zone }
    class function FromDateTime(V: TDateTime): Carbon; static;

    { freezes the clock: for tests only }
    class procedure SetTestNow(const V: Carbon); static; overload;
    class procedure SetTestNow; static; overload;
    class procedure Travel(Seconds: Int64); static;
    class function HasTestNow: Boolean; static;

    function AddYears(N: Integer = 1): Carbon;
    function AddMonths(N: Integer = 1): Carbon;
    { Jan 31 + 1 month = Feb 28 (AddMonths gives Mar 3) }
    function AddMonthsNoOverflow(N: Integer = 1): Carbon;
    function AddWeeks(N: Integer = 1): Carbon;
    function AddDays(N: Integer = 1): Carbon;
    function AddHours(N: Integer = 1): Carbon;
    function AddMinutes(N: Integer = 1): Carbon;
    function AddSeconds(N: Int64 = 1): Carbon;
    function AddMilliseconds(N: Int64): Carbon;
    function SubYears(N: Integer = 1): Carbon;
    function SubMonths(N: Integer = 1): Carbon;
    function SubWeeks(N: Integer = 1): Carbon;
    function SubDays(N: Integer = 1): Carbon;
    function SubHours(N: Integer = 1): Carbon;
    function SubMinutes(N: Integer = 1): Carbon;
    function SubSeconds(N: Int64 = 1): Carbon;

    function StartOfDay: Carbon;
    function EndOfDay: Carbon;
    function StartOfHour: Carbon;
    function EndOfHour: Carbon;
    { week runs from Monday to Sunday }
    function StartOfWeek: Carbon;
    function EndOfWeek: Carbon;
    function StartOfMonth: Carbon;
    function EndOfMonth: Carbon;
    function StartOfYear: Carbon;
    function EndOfYear: Carbon;

    { Other - Self, truncated integer, negative if Other is earlier }
    function DiffInMilliseconds(const Other: Carbon): Int64;
    function DiffInSeconds(const Other: Carbon): Int64;
    function DiffInMinutes(const Other: Carbon): Int64;
    function DiffInHours(const Other: Carbon): Int64;
    function DiffInDays(const Other: Carbon): Int64;
    function DiffInWeeks(const Other: Carbon): Int64;
    function DiffInMonths(const Other: Carbon): Int64;
    function DiffInYears(const Other: Carbon): Int64;
    function Age: Integer;
    function DiffForHumans(const Locale: string = ''): string; overload;
    function DiffForHumans(const Other: Carbon; const Locale: string = ''): string; overload;
    { default language of DiffForHumans and TranslatedFormat: 'en' or 'pt_BR' }
    class procedure SetLocale(const Locale: string); static;

    function IsPast: Boolean;
    function IsFuture: Boolean;
    function IsToday: Boolean;
    function IsWeekend: Boolean;
    function IsLeapYear: Boolean;
    function IsSameDay(const Other: Carbon): Boolean;
    function Between(const A, B: Carbon): Boolean;

    { letters: d m Y H i s... }
    function Format(const Fmt: string): string;
    function TranslatedFormat(const Fmt: string; const Locale: string = ''): string;
    function ToIso8601: string;        { 2026-12-31T03:00:00-03:00 }
    function ToJson: string;           { 2026-12-31T06:00:00.000000Z }
    function ToDateTimeString: string; { 2026-12-31 03:00:00 }
    function ToDateString: string;
    function ToTimeString: string;
    function ToRfc7231: string;        { Thu, 31 Dec 2026 06:00:00 GMT }
    function ToDateTime: TDateTime;
    function Timestamp: Int64;
    function TimestampMs: Int64;

    function Timezone(const Name: string): Carbon;
    function Utc: Carbon;
    function TimezoneName: string;
    function UtcOffset: Integer; { minutes }

    function Year: Integer;
    function Month: Integer;
    function Day: Integer;
    function Hour: Integer;
    function Minute: Integer;
    function Second: Integer;
    { 0 = Sunday }
    function DayOfWeek: Integer;
    function DayOfYear: Integer;
    function DaysInMonth: Integer;

    class operator := (V: TDateTime): Carbon;
    class operator := (const V: Carbon): TDateTime;
    { Obj(['time', Carbon.Now]) }
    class operator := (const V: Carbon): TJsonValue;
    { straight into a query: .Where('created_at', '<', Carbon.Now.SubDays(2)) }
    class operator := (const V: Carbon): TDbValue;
    class operator = (const A, B: Carbon): Boolean;
    class operator <> (const A, B: Carbon): Boolean;
    class operator < (const A, B: Carbon): Boolean;
    class operator > (const A, B: Carbon): Boolean;
    class operator <= (const A, B: Carbon): Boolean;
    class operator >= (const A, B: Carbon): Boolean;
  end;

var
  { nil = process environment }
  EnvReader: TEnvReader = nil;

function EnvStr(const Name: string; const Default: string = ''): string;
function EnvInt(const Name: string; Default: Int64): Int64;
function EnvBool(const Name: string; Default: Boolean): Boolean;

{ framework clock in ms: honors Carbon.SetTestNow }
function ClockMs: Int64;
{ loads (once) and keeps the time zone. Accepts 'America/Sao_Paulo', 'UTC', '-03:00' }
function FindTimezone(const Name: string): TTimezone;

{ pairs ['key', value, ...] as the body of a JSON object, without the outer braces.
  Values: text, numbers, booleans, nil, TJson and any object Clermont.Json can write }
procedure WriteJsonPairs(var W: TJsonWriter; const Pairs: array of const);
procedure WriteJsonValue(var W: TJsonWriter; const V: TVarRec);
function PairsToJson(const Pairs: array of const): string;
{ text of a pair value, without quotes }
function VarRecToText(const V: TVarRec): string;

{ Idle connection in a pool: has the other side closed it? Does not wait or consume data.
  Tls: there may be unread control data; only a close counts }
function SocketAlive(Handle: THandle; Tls: Boolean): Boolean;

{ False if it is not a number or does not fit in a Double (1e999) }
function TextToFloat(const S: string; out V: Double): Boolean;

{ invalid UTF-8 bytes become '?' }
function ValidUtf8(const S: string): string;
{ line breaks and control characters become \n, \r, \x1b }
function EscapeControls(const S: string): string;

implementation

uses
  BaseUnix, mormot.core.base, mormot.core.os, mormot.core.buffers, mormot.crypt.core;

var
  PluralLang: string = 'en';
  NumberLocale: string = 'en';
  NumberCurrency: string = 'USD';
  CarbonLocale: string = 'en';
  Frozen: Boolean = False;
  FrozenMs: Int64 = 0;
  ZoneLock: TRTLCriticalSection;
  Zones: array of TTimezone;
  OffsetZones: array[-14 * 60..14 * 60] of TTimezone; { offsets in minutes: +05:30 }
  DefaultZone: TTimezone = nil;
  IdLock: TRTLCriticalSection;
  LastUuidMs, LastUlidMs: Int64;
  LastUuidSeq: Integer;
  LastUlid: array[0..9] of Byte;

{ ---------- environment and clock ---------- }

function EnvStr(const Name, Default: string): string;
begin
  if EnvReader <> nil then Exit(EnvReader(Name, Default));
  Result := GetEnvironmentVariable(Name);
  if (Result = '') or (Result = 'null') or (Result = '(null)') then Result := Default;
end;

function EnvInt(const Name: string; Default: Int64): Int64;
var
  S: string;
begin
  S := EnvStr(Name);
  if S = '' then Exit(Default);
  if not TryStrToInt64(S, Result) then
    raise EConvertError.Create(Name + ' must be an integer');
end;

function EnvBool(const Name: string; Default: Boolean): Boolean;
var
  S: string;
begin
  S := LowerCase(EnvStr(Name));
  if S = '' then Exit(Default);
  Result := (S = 'true') or (S = '1') or (S = '(true)') or (S = 'on') or (S = 'yes');
end;

function ClockMs: Int64;
begin
  if Frozen then Result := InterlockedExchangeAdd64(FrozenMs, 0)
  else Result := UnixMSTimeUtc;
end;

function SocketAlive(Handle: THandle; Tls: Boolean): Boolean;
const
  POLLRDHUP = $2000;
var
  P: TPollFd;
  N: Integer;
begin
  P.fd := Handle;
  P.events := POLLIN or POLLRDHUP;
  P.revents := 0;
  repeat
    N := fpPoll(@P, 1, 0);
  until (N >= 0) or (fpGetErrno <> ESysEINTR);
  if N = 0 then Exit(True);
  { closed, failed, or (without TLS) sent something nobody asked for }
  Result := (N > 0) and Tls and (P.revents and (POLLRDHUP or POLLHUP or POLLERR or POLLNVAL) = 0);
end;

function TextToFloat(const S: string; out V: Double): Boolean;
var
  E: Extended;
  Code: Integer;
begin
  V := 0;
  try
    { Val reads as Extended; converting what does not fit in a Double raises a delayed exception }
    Val(S, E, Code);
    Result := (Code = 0) and not IsNan(E) and (Abs(E) <= MaxDouble);
    if Result then V := E;
  except
    on EMathError do Result := False;
  end;
end;

{ ---------- UTF-8 ---------- }

{ reads a character and advances; an invalid byte returns $FFFD }
function NextCp(var P: PChar; Stop: PChar): Cardinal;
var
  B: Byte;
  N, I: Integer;
  Q: PChar;
begin
  B := Ord(P^);
  Inc(P);
  if B < $80 then Exit(B);
  case B of
    $C2..$DF: begin N := 1; Result := B and $1F; end;
    $E0..$EF: begin N := 2; Result := B and $0F; end;
    $F0..$F4: begin N := 3; Result := B and $07; end;
  else
    Exit($FFFD);
  end;
  if Stop - P < N then Exit($FFFD);
  Q := P;
  for I := 1 to N do
  begin
    if Ord(Q^) and $C0 <> $80 then Exit($FFFD);
    Result := Result shl 6 or (Ord(Q^) and $3F);
    Inc(Q);
  end;
  if ((N = 2) and ((Result < $800) or ((Result >= $D800) and (Result <= $DFFF)))) or
    ((N = 3) and ((Result < $10000) or (Result > $10FFFF))) then
    Exit($FFFD);
  P := Q;
end;

procedure PutCp(var W: TJsonWriter; C: Cardinal);
begin
  if C < $80 then W.Ch(Chr(C))
  else if C < $800 then
  begin
    W.Ch(Chr($C0 or (C shr 6)));
    W.Ch(Chr($80 or (C and $3F)));
  end
  else if C < $10000 then
  begin
    W.Ch(Chr($E0 or (C shr 12)));
    W.Ch(Chr($80 or ((C shr 6) and $3F)));
    W.Ch(Chr($80 or (C and $3F)));
  end
  else
  begin
    W.Ch(Chr($F0 or (C shr 18)));
    W.Ch(Chr($80 or ((C shr 12) and $3F)));
    W.Ch(Chr($80 or ((C shr 6) and $3F)));
    W.Ch(Chr($80 or (C and $3F)));
  end;
end;

procedure InitWriter(out W: TJsonWriter; Size: SizeInt);
begin
  W.Buf := '';
  W.Len := 0;
  SetLength(W.Buf, Size + 16);
end;

{ Latin, Greek and Cyrillic }
function UpCp(C: Cardinal): Cardinal;
begin
  Result := C;
  case C of
    Ord('a')..Ord('z'): Result := C - 32;
    $E0..$F6, $F8..$FE: Result := C - 32;
    $FF: Result := $178;
    $100..$130, $132..$137, $14A..$177: if Odd(C) and (C <> $131) then Result := C - 1;
    $131: Result := Ord('I');
    $139..$148, $179..$17E: if not Odd(C) then Result := C - 1;
    $3B1..$3C1, $3C3..$3C9: Result := C - 32;
    $3C2: Result := $3A3;
    $430..$44F: Result := C - 32;
    $450..$45F: Result := C - 80;
  end;
end;

function LowCp(C: Cardinal): Cardinal;
begin
  Result := C;
  case C of
    Ord('A')..Ord('Z'): Result := C + 32;
    $C0..$D6, $D8..$DE: Result := C + 32;
    $178: Result := $FF;
    $130: Result := Ord('i');
    $100..$12F, $132..$137, $14A..$177: if not Odd(C) then Result := C + 1;
    $139..$148, $179..$17E: if Odd(C) then Result := C + 1;
    $391..$3A1, $3A3..$3A9: Result := C + 32;
    $410..$42F: Result := C + 32;
    $400..$40F: Result := C + 80;
  end;
end;

function IsLetterCp(C: Cardinal): Boolean;
begin
  case C of
    Ord('a')..Ord('z'), Ord('A')..Ord('Z'), $AA, $B5, $BA, $C0..$D6, $D8..$F6, $F8..$2AF: Result := True;
  else
    Result := (C >= $370) and not ((C >= $2000) and (C <= $2BFF)) and (C <> $FFFD);
  end;
end;

function IsSpaceCp(C: Cardinal): Boolean;
begin
  Result := (C in [9..13, 32, $85, $A0]) or (C = $1680) or ((C >= $2000) and (C <= $200A)) or
    (C = $2028) or (C = $2029) or (C = $202F) or (C = $205F) or (C = $3000);
end;

function MapCase(const S: string; Upper: Boolean): string;
var
  P, Stop: PChar;
  W: TJsonWriter;
  C: Cardinal;
  I: Integer;
begin
  { almost always plain ASCII }
  I := 1;
  while (I <= System.Length(S)) and (S[I] < #128) do Inc(I);
  if I > System.Length(S) then
    if Upper then Exit(UpperCase(S)) else Exit(LowerCase(S));
  P := PChar(S);
  Stop := P + System.Length(S);
  InitWriter(W, System.Length(S));
  while P < Stop do
  begin
    C := NextCp(P, Stop);
    if not Upper then PutCp(W, LowCp(C))
    else if C = $DF then W.Raw('SS', 2)
    else PutCp(W, UpCp(C));
  end;
  Result := W.Done;
end;

function ValidUtf8(const S: string): string;
var
  P, Stop, Q: PChar;
  W: TJsonWriter;
  C: Cardinal;
  I: Integer;
begin
  I := 1;
  while (I <= System.Length(S)) and (S[I] < #128) do Inc(I);
  if I > System.Length(S) then Exit(S);
  P := PChar(S);
  Stop := P + System.Length(S);
  InitWriter(W, System.Length(S));
  while P < Stop do
  begin
    Q := P;
    C := NextCp(P, Stop);
    if (C = $FFFD) and (P - Q = 1) then W.Ch('?') else W.Raw(Q, P - Q);
  end;
  Result := W.Done;
end;

function EscapeControls(const S: string): string;
const
  Hex: array[0..15] of Char = '0123456789abcdef';
var
  I: Integer;
  W: TJsonWriter;
begin
  I := 1;
  while (I <= System.Length(S)) and not (S[I] in [#0..#8, #10..#31, #127]) do Inc(I);
  if I > System.Length(S) then Exit(S);
  InitWriter(W, System.Length(S) + 16);
  for I := 1 to System.Length(S) do
    case S[I] of
      #10: W.Raw('\n', 2);
      #13: W.Raw('\r', 2);
      #0..#8, #11, #12, #14..#31, #127:
        begin
          W.Raw('\x', 2);
          W.Ch(Hex[Ord(S[I]) shr 4]);
          W.Ch(Hex[Ord(S[I]) and 15]);
        end;
    else
      W.Ch(S[I]);
    end;
  Result := W.Done;
end;

{ ---------- pairs ---------- }

procedure WriteJsonValue(var W: TJsonWriter; const V: TVarRec);
begin
  case V.VType of
    vtInteger: W.Int(V.VInteger);
    vtInt64: W.Int(V.VInt64^);
    vtQWord: W.Add(IntToStr(V.VQWord^));
    vtBoolean: if V.VBoolean then W.Raw('true', 4) else W.Raw('false', 5);
    vtExtended: W.Float(V.VExtended^);
    vtCurrency: W.Money(PInt64(V.VCurrency)^);
    vtChar: W.TextOf(@V.VChar, 1);
    vtString: W.TextOf(@V.VString^[1], System.Length(V.VString^));
    vtAnsiString: W.TextOf(PChar(V.VAnsiString), System.Length(AnsiString(V.VAnsiString)));
    vtPChar: W.TextOf(V.VPChar, StrLen(V.VPChar));
    vtUnicodeString: W.Text(UTF8Encode(UnicodeString(V.VUnicodeString)));
    vtWideString: W.Text(UTF8Encode(WideString(V.VWideString)));
    vtWideChar: W.Text(UTF8Encode(UnicodeString(V.VWideChar)));
    vtPointer: if V.VPointer = nil then W.Null else W.Text('[pointer]');
    vtObject:
      if V.VObject = nil then W.Null
      else if V.VObject is Exception then
        W.Text('[object] (' + V.VObject.ClassName + ': ' + Exception(V.VObject).Message + ')')
      else W.Obj(V.VObject, 0);
    vtClass: W.Text(V.VClass.ClassName);
  else
    raise EJson.Create('Type not accepted in a JSON pair');
  end;
end;

function VarRecToText(const V: TVarRec): string;
var
  W: TJsonWriter;
begin
  case V.VType of
    vtAnsiString: Result := AnsiString(V.VAnsiString);
    vtChar: Result := V.VChar;
    vtString: Result := V.VString^;
    vtPChar: Result := V.VPChar;
    vtUnicodeString: Result := UTF8Encode(UnicodeString(V.VUnicodeString));
    vtWideString: Result := UTF8Encode(WideString(V.VWideString));
    vtPointer: Result := '';
  else
    InitWriter(W, 24);
    WriteJsonValue(W, V);
    Result := W.Done;
    if (V.VType in [vtObject, vtClass, vtWideChar]) and (Result <> '') and (Result[1] = '"') then
      Result := Copy(Result, 2, System.Length(Result) - 2);
  end;
end;

procedure WriteJsonPairs(var W: TJsonWriter; const Pairs: array of const);
var
  I: Integer;
begin
  if Odd(System.Length(Pairs)) then
    raise EJson.Create('Provide pairs: key, value, key, value');
  I := 0;
  while I < High(Pairs) do
  begin
    if I > 0 then W.Ch(',');
    if Pairs[I].VType = vtAnsiString then W.Text(AnsiString(Pairs[I].VAnsiString))
    else W.Text(VarRecToText(Pairs[I]));
    W.Ch(':');
    WriteJsonValue(W, Pairs[I + 1]);
    Inc(I, 2);
  end;
end;

function PairsToJson(const Pairs: array of const): string;
var
  W: TJsonWriter;
begin
  InitWriter(W, 240);
  W.Ch('{');
  WriteJsonPairs(W, Pairs);
  W.Ch('}');
  Result := W.Done;
end;

{ ---------- Str ---------- }

function LastPos(const Search, S: string): Integer;
begin
  Result := System.Length(S) - System.Length(Search) + 1;
  while (Result > 0) and not CompareMem(@S[Result], PChar(Search), System.Length(Search)) do Dec(Result);
  if Result < 0 then Result := 0;
end;

class function Str.After(const S, Search: string): string;
var
  P: Integer;
begin
  P := 0;
  if Search <> '' then P := Pos(Search, S);
  if P = 0 then Result := S else Result := Copy(S, P + System.Length(Search), MaxInt);
end;

class function Str.AfterLast(const S, Search: string): string;
var
  P: Integer;
begin
  P := 0;
  if Search <> '' then P := LastPos(Search, S);
  if P = 0 then Result := S else Result := Copy(S, P + System.Length(Search), MaxInt);
end;

class function Str.Before(const S, Search: string): string;
var
  P: Integer;
begin
  P := 0;
  if Search <> '' then P := Pos(Search, S);
  if P = 0 then Result := S else Result := Copy(S, 1, P - 1);
end;

class function Str.BeforeLast(const S, Search: string): string;
var
  P: Integer;
begin
  P := 0;
  if Search <> '' then P := LastPos(Search, S);
  if P = 0 then Result := S else Result := Copy(S, 1, P - 1);
end;

class function Str.Between(const S, FromS, ToS: string): string;
begin
  if (FromS = '') or (ToS = '') then Exit(S);
  Result := BeforeLast(After(S, FromS), ToS);
end;

class function Str.BetweenFirst(const S, FromS, ToS: string): string;
begin
  if (FromS = '') or (ToS = '') then Exit(S);
  Result := Before(After(S, FromS), ToS);
end;

class function Str.Contains(const S, Needle: string; IgnoreCase: Boolean): Boolean;
begin
  if Needle = '' then Exit(False);
  if IgnoreCase then Result := Pos(Lower(Needle), Lower(S)) > 0
  else Result := Pos(Needle, S) > 0;
end;

class function Str.Contains(const S: string; const Needles: array of string; IgnoreCase: Boolean): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Needles) do
    if Contains(S, Needles[I], IgnoreCase) then Exit(True);
  Result := False;
end;

class function Str.ContainsAll(const S: string; const Needles: array of string; IgnoreCase: Boolean): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Needles) do
    if not Contains(S, Needles[I], IgnoreCase) then Exit(False);
  Result := True;
end;

class function Str.StartsWith(const S, Needle: string): Boolean;
begin
  Result := (Needle <> '') and (System.Length(S) >= System.Length(Needle)) and
    CompareMem(PChar(S), PChar(Needle), System.Length(Needle));
end;

class function Str.StartsWith(const S: string; const Needles: array of string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Needles) do
    if StartsWith(S, Needles[I]) then Exit(True);
  Result := False;
end;

class function Str.EndsWith(const S, Needle: string): Boolean;
begin
  Result := (Needle <> '') and (System.Length(S) >= System.Length(Needle)) and
    CompareMem(PChar(S) + System.Length(S) - System.Length(Needle), PChar(Needle), System.Length(Needle));
end;

class function Str.EndsWith(const S: string; const Needles: array of string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Needles) do
    if EndsWith(S, Needles[I]) then Exit(True);
  Result := False;
end;

class function Str.Finish(const S, Cap: string): string;
begin
  Result := S;
  while EndsWith(Result, Cap) do SetLength(Result, System.Length(Result) - System.Length(Cap));
  Result := Result + Cap;
end;

class function Str.Start(const S, Prefix: string): string;
begin
  Result := S;
  while StartsWith(Result, Prefix) do Delete(Result, 1, System.Length(Prefix));
  Result := Prefix + Result;
end;

class function Str.ChopStart(const S, Needle: string): string;
begin
  if StartsWith(S, Needle) then Result := Copy(S, System.Length(Needle) + 1, MaxInt) else Result := S;
end;

class function Str.ChopEnd(const S, Needle: string): string;
begin
  if EndsWith(S, Needle) then Result := Copy(S, 1, System.Length(S) - System.Length(Needle)) else Result := S;
end;

const
  { U+00C0..U+017F, separated by spaces; '-' = no equivalent }
  LatinMap: PChar =
    'A A A A A A AE C E E E E I I I I D N O O O O O x O U U U U Y TH ss ' +
    'a a a a a a ae c e e e e i i i i d n o o o o o / o u u u u y th y ' +
    'A a A a A a C c C c C c C c D d D d E e E e E e E e E e G g G g G g G g ' +
    'H h H h I i I i I i I i I i IJ ij J j K k k L l L l L l L l L l N n N n N n n N n ' +
    'O o O o O o OE oe R r R r R r S s S s S s S s T t T t T t U u U u U u U u U u U u ' +
    'W w Y y Y Z z Z z Z z s ';

var
  Latin: array[$C0..$17F] of string[2];

procedure BuildLatin;
var
  I: Integer;
  P: PChar;
begin
  P := LatinMap;
  for I := Low(Latin) to High(Latin) do
  begin
    Latin[I] := '';
    while P^ <> ' ' do
    begin
      Latin[I] := Latin[I] + P^;
      Inc(P);
    end;
    Inc(P);
  end;
end;

class function Str.Ascii(const S: string): string;
var
  P, Stop: PChar;
  W: TJsonWriter;
  C: Cardinal;
begin
  if IsAscii(S) then Exit(S);
  P := PChar(S);
  Stop := P + System.Length(S);
  InitWriter(W, System.Length(S));
  while P < Stop do
  begin
    C := NextCp(P, Stop);
    case C of
      0..127: W.Ch(Chr(C));
      $C0..$17F: W.Add(Latin[C]);
      $A0, $2002..$200A, $202F, $3000: W.Ch(' ');
      $AA: W.Ch('a');
      $BA: W.Ch('o');
      $B9: W.Ch('1');
      $B2: W.Ch('2');
      $B3: W.Ch('3');
      $AB, $BB, $201C..$201F: W.Ch('"');
      $2018..$201B: W.Ch('''');
      $2010..$2015, $2212: W.Ch('-');
      $2026: W.Add('...');
      $20AC: W.Add('EUR');
      $A3: W.Add('GBP');
    end;
  end;
  Result := W.Done;
end;

class function Str.Slug(const S, Separator: string): string;
var
  T, Flip: string;
  I: Integer;
  Gap: Boolean;
  Sep: Char;
begin
  Sep := #0;
  if Separator <> '' then Sep := Separator[1];
  if Separator = '_' then Flip := '-' else Flip := '_';
  T := StringReplace(Ascii(S), Flip, Separator, [rfReplaceAll]);
  T := LowerCase(StringReplace(T, '@', Separator + 'at' + Separator, [rfReplaceAll]));
  Result := '';
  Gap := False;
  for I := 1 to System.Length(T) do
    if T[I] in ['a'..'z', '0'..'9'] then
    begin
      if Gap and (Result <> '') then Result := Result + Separator;
      Gap := False;
      Result := Result + T[I];
    end
    else if (T[I] <= ' ') or (T[I] = Sep) then
      Gap := True;
end;

class function Str.Snake(const S, Delimiter: string): string;
var
  P, Stop, Q: PChar;
  W: TJsonWriter;
  C: Cardinal;
  AllLower, WordStart, First: Boolean;
  I: Integer;
begin
  AllLower := S <> '';
  for I := 1 to System.Length(S) do
    if not (S[I] in ['a'..'z']) then AllLower := False;
  if AllLower or (S = '') then Exit(S);
  { ucwords without spaces and a separator before each uppercase letter }
  P := PChar(S);
  Stop := P + System.Length(S);
  InitWriter(W, System.Length(S) * 2);
  WordStart := True;
  First := True;
  while P < Stop do
  begin
    Q := P;
    C := NextCp(P, Stop);
    if IsSpaceCp(C) then
    begin
      WordStart := True;
      Continue;
    end;
    if WordStart then C := UpCp(C);
    WordStart := False;
    if (C <> $FFFD) and (LowCp(C) <> C) then
    begin
      if not First then W.Add(Delimiter);
      PutCp(W, LowCp(C));
    end
    else if C = $FFFD then W.Raw(Q, P - Q)
    else PutCp(W, C);
    First := False;
  end;
  Result := W.Done;
end;

class function Str.Kebab(const S: string): string;
begin
  Result := Snake(S, '-');
end;

class function Str.Studly(const S: string): string;
var
  P, Stop: PChar;
  W: TJsonWriter;
  C: Cardinal;
  Up: Boolean;
begin
  P := PChar(S);
  Stop := P + System.Length(S);
  InitWriter(W, System.Length(S));
  Up := True;
  while P < Stop do
  begin
    C := NextCp(P, Stop);
    if IsSpaceCp(C) or (C = Ord('-')) or (C = Ord('_')) then
    begin
      Up := True;
      Continue;
    end;
    if Up then C := UpCp(C);
    Up := False;
    PutCp(W, C);
  end;
  Result := W.Done;
end;

class function Str.Camel(const S: string): string;
begin
  Result := Lcfirst(Studly(S));
end;

class function Str.Title(const S: string): string;
var
  P, Stop: PChar;
  W: TJsonWriter;
  C: Cardinal;
  Inside: Boolean;
begin
  P := PChar(S);
  Stop := P + System.Length(S);
  InitWriter(W, System.Length(S));
  Inside := False;
  while P < Stop do
  begin
    C := NextCp(P, Stop);
    if Inside then PutCp(W, LowCp(C)) else PutCp(W, UpCp(C));
    Inside := IsLetterCp(C) or (Inside and ((C in [Ord(''''), Ord('.'), Ord(':'), $B7]) or (C = $2019)));
  end;
  Result := W.Done;
end;

class function Str.Headline(const S: string): string;
var
  T: string;
begin
  if Pos(' ', S) > 0 then T := S else T := Snake(Studly(S), ' ');
  T := StringReplace(StringReplace(T, '_', ' ', [rfReplaceAll]), '-', ' ', [rfReplaceAll]);
  Result := Title(Squish(T));
end;

class function Str.Upper(const S: string): string;
begin
  Result := MapCase(S, True);
end;

class function Str.Lower(const S: string): string;
begin
  Result := MapCase(S, False);
end;

class function Str.Ucfirst(const S: string): string;
begin
  Result := Upper(Substr(S, 0, 1)) + Substr(S, 1);
end;

class function Str.Lcfirst(const S: string): string;
begin
  Result := Lower(Substr(S, 0, 1)) + Substr(S, 1);
end;

class function Str.Length(const S: string): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 1 to System.Length(S) do
    if Ord(S[I]) and $C0 <> $80 then Inc(Result);
end;

{ byte position (1..) of character Index (0..); System.Length + 1 if past the end }
function ByteIndex(const S: string; Index: Integer; From: Integer = 1): Integer;
begin
  Result := From;
  while (Index > 0) and (Result <= System.Length(S)) do
  begin
    Inc(Result);
    while (Result <= System.Length(S)) and (Ord(S[Result]) and $C0 = $80) do Inc(Result);
    Dec(Index);
  end;
end;

class function Str.Substr(const S: string; From, Len: Integer): string;
var
  Total, A, B: Integer;
begin
  if (From < 0) or (Len < 0) then
  begin
    Total := Length(S);
    if From < 0 then From := Max(0, Total + From);
    if Len < 0 then Len := Total - From + Len;
  end;
  if Len <= 0 then Exit('');
  A := ByteIndex(S, From);
  B := ByteIndex(S, Len, A);
  Result := Copy(S, A, B - A);
end;

class function Str.Limit(const S: string; Max: Integer; const Ending: string): string;
begin
  if (System.Length(S) <= Max) or (Length(S) <= Max) then Exit(S);
  Result := TrimRight(Substr(S, 0, Max)) + Ending;
end;

class function Str.Words(const S: string; Count: Integer; const Ending: string): string;
var
  I: Integer;
begin
  I := 1;
  while I <= System.Length(S) do
  begin
    while (I <= System.Length(S)) and (S[I] <= ' ') do Inc(I);
    if I > System.Length(S) then Break;
    if Count = 0 then Exit(TrimRight(Copy(S, 1, I - 1)) + Ending);
    while (I <= System.Length(S)) and (S[I] > ' ') do Inc(I);
    Dec(Count);
  end;
  Result := S;
end;

class function Str.WordCount(const S: string): Integer;
var
  I: Integer;
  Inside: Boolean;
begin
  Result := 0;
  Inside := False;
  for I := 1 to System.Length(S) do
    if S[I] <= ' ' then Inside := False
    else if not Inside then
    begin
      Inside := True;
      Inc(Result);
    end;
end;

class function Str.Mask(const S, MaskChar: string; Index, Len: Integer): string;
var
  Total, N: Integer;
begin
  if MaskChar = '' then Exit(S);
  Total := Length(S);
  if Index < 0 then Index := Max(0, Total + Index);
  if Index >= Total then Exit(S);
  if Len < 0 then N := Total - Index + Len
  else N := Min(Len, Total - Index);
  if N <= 0 then Exit(S);
  Result := Substr(S, 0, Index) + Times(Substr(MaskChar, 0, 1), N) + Substr(S, Index + N);
end;

class function Str.PadLeft(const S: string; Len: Integer; const Pad: string): string;
var
  N: Integer;
begin
  N := Len - Length(S);
  if (N <= 0) or (Pad = '') then Exit(S);
  Result := Substr(Times(Pad, N div Length(Pad) + 1), 0, N) + S;
end;

class function Str.PadRight(const S: string; Len: Integer; const Pad: string): string;
var
  N: Integer;
begin
  N := Len - Length(S);
  if (N <= 0) or (Pad = '') then Exit(S);
  Result := S + Substr(Times(Pad, N div Length(Pad) + 1), 0, N);
end;

class function Str.PadBoth(const S: string; Len: Integer; const Pad: string): string;
var
  N: Integer;
begin
  N := Len - Length(S);
  if N <= 0 then Exit(S);
  Result := PadRight(PadLeft(S, Length(S) + N div 2, Pad), Len, Pad);
end;

class function Str.Reverse(const S: string): string;
var
  I, E, D: Integer;
begin
  Result := '';
  SetLength(Result, System.Length(S));
  E := System.Length(S);
  D := 1;
  while E > 0 do
  begin
    I := E;
    while (I > 1) and (Ord(S[I]) and $C0 = $80) do Dec(I);
    Move(S[I], Result[D], E - I + 1);
    Inc(D, E - I + 1);
    E := I - 1;
  end;
end;

class function Str.Squish(const S: string): string;
var
  P, Stop, Q: PChar;
  W: TJsonWriter;
  Gap: Boolean;
  C: Cardinal;
begin
  P := PChar(S);
  Stop := P + System.Length(S);
  InitWriter(W, System.Length(S));
  Gap := False;
  while P < Stop do
  begin
    Q := P;
    C := NextCp(P, Stop);
    if IsSpaceCp(C) then
    begin
      Gap := True;
      Continue;
    end;
    if Gap and (W.Len > 0) then W.Ch(' ');
    Gap := False;
    W.Raw(Q, P - Q);
  end;
  Result := W.Done;
end;

class function Str.Deduplicate(const S, Ch: string): string;
begin
  Result := S;
  if Ch = '' then Exit;
  while Pos(Ch + Ch, Result) > 0 do
    Result := StringReplace(Result, Ch + Ch, Ch, [rfReplaceAll]);
end;

class function Str.Times(const S: string; Count: Integer): string;
var
  I: Integer;
begin
  Result := '';
  if (Count <= 0) or (S = '') then Exit;
  SetLength(Result, System.Length(S) * Count);
  for I := 0 to Count - 1 do Move(S[1], Result[I * System.Length(S) + 1], System.Length(S));
end;

class function Str.Replace(const Search, ReplaceBy, S: string): string;
begin
  if Search = '' then Exit(S);
  Result := StringReplace(S, Search, ReplaceBy, [rfReplaceAll]);
end;

class function Str.ReplaceFirst(const Search, ReplaceBy, S: string): string;
var
  P: Integer;
begin
  P := 0;
  if Search <> '' then P := Pos(Search, S);
  if P = 0 then Exit(S);
  Result := Copy(S, 1, P - 1) + ReplaceBy + Copy(S, P + System.Length(Search), MaxInt);
end;

class function Str.ReplaceLast(const Search, ReplaceBy, S: string): string;
var
  P: Integer;
begin
  P := 0;
  if Search <> '' then P := LastPos(Search, S);
  if P = 0 then Exit(S);
  Result := Copy(S, 1, P - 1) + ReplaceBy + Copy(S, P + System.Length(Search), MaxInt);
end;

class function Str.Remove(const Search, S: string): string;
begin
  Result := Replace(Search, '', S);
end;

class function Str.EscapeHtml(const S: string): string;
var
  C: Char;
begin
  Result := '';
  for C in S do
    case C of
      '&': Result := Result + '&amp;';
      '<': Result := Result + '&lt;';
      '>': Result := Result + '&gt;';
      '"': Result := Result + '&quot;';
      '''': Result := Result + '&#39;';
    else
      Result := Result + C;
    end;
end;

class function Str.Matches(const Pattern, S: string): Boolean;
var
  P, T, Star, Mark: Integer;
begin
  { greedy matching without recursion: does not blow up with many asterisks }
  P := 1; T := 1; Star := 0; Mark := 0;
  while T <= System.Length(S) do
    if (P <= System.Length(Pattern)) and (Pattern[P] = '*') then
    begin
      Star := P;
      Mark := T;
      Inc(P);
    end
    else if (P <= System.Length(Pattern)) and (Pattern[P] = S[T]) then
    begin
      Inc(P);
      Inc(T);
    end
    else if Star > 0 then
    begin
      P := Star + 1;
      Inc(Mark);
      T := Mark;
    end
    else
      Exit(False);
  while (P <= System.Length(Pattern)) and (Pattern[P] = '*') do Inc(P);
  Result := P > System.Length(Pattern);
end;

class function Str.Matches(const Patterns: array of string; const S: string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Patterns) do
    if Matches(Patterns[I], S) then Exit(True);
  Result := False;
end;

class function Str.IsAscii(const S: string): Boolean;
var
  I: Integer;
begin
  for I := 1 to System.Length(S) do
    if S[I] > #127 then Exit(False);
  Result := True;
end;

class function Str.IsJson(const S: string): Boolean;
begin
  if S = '' then Exit(False);
  BeginScope;
  try
    try
      ParseJson(S);
      Result := True;
    except
      on EJson do Result := False;
    end;
  finally
    EndScope;
  end;
end;

class function Str.IsUuid(const S: string): Boolean;
var
  I: Integer;
begin
  if System.Length(S) <> 36 then Exit(False);
  for I := 1 to 36 do
    if I in [9, 14, 19, 24] then
    begin
      if S[I] <> '-' then Exit(False);
    end
    else if not (S[I] in ['0'..'9', 'a'..'f', 'A'..'F']) then Exit(False);
  Result := True;
end;

class function Str.IsUlid(const S: string): Boolean;
var
  I: Integer;
begin
  if (System.Length(S) <> 26) or not (S[1] in ['0'..'7']) then Exit(False);
  for I := 1 to 26 do
    if not (UpCase(S[I]) in ['0'..'9', 'A'..'H', 'J', 'K', 'M', 'N', 'P'..'T', 'V'..'Z']) then Exit(False);
  Result := True;
end;

class function Str.IsUrl(const S: string): Boolean;
var
  Host: string;
  I: Integer;
begin
  Result := False;
  if StartsWith(LowerCase(Copy(S, 1, 8)), 'https://') then Host := Copy(S, 9, MaxInt)
  else if StartsWith(LowerCase(Copy(S, 1, 7)), 'http://') then Host := Copy(S, 8, MaxInt)
  else Exit;
  for I := 1 to System.Length(S) do
    if S[I] in [#0..' ', '"', '<', '>', '\', '`', #127] then Exit;
  I := 1;
  while (I <= System.Length(Host)) and not (Host[I] in ['/', '?', '#']) do Inc(I);
  Host := AfterLast(Copy(Host, 1, I - 1), '@');
  if (Host = '') or (Host[1] in ['.', ':', '-']) then Exit;
  Result := Pos('..', Host) = 0;
end;

class function Str.Random(Len: Integer): string;
const
  Chars: array[0..61] of Char = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
var
  B: array[0..63] of Byte;
  I, N: Integer;
begin
  Result := '';
  if Len <= 0 then Exit;
  SetLength(Result, Len);
  N := 0;
  while N < Len do
  begin
    TAesPrng.Main.FillRandom(@B, SizeOf(B));
    for I := 0 to High(B) do
      { discards 248..255 to avoid favoring some letters }
      if (B[I] < 248) and (N < Len) then
      begin
        Inc(N);
        Result[N] := Chars[B[I] mod 62];
      end;
  end;
  mormot.core.base.FillZero(B, SizeOf(B));
end;

class function Str.Password(Len: Integer; Symbols: Boolean): string;
const
  Sym: array[0..23] of Char = '~!#$%^&*()-_.,<>?/\{}[]|';
var
  I, Up, Low, Dig, Sy: Integer;
  B: Byte;
begin
  if Len < 4 then Len := 4;
  { draws again until every kind is present }
  repeat
    Result := Random(Len);
    if Symbols then
      for I := 1 to Len do
      begin
        TAesPrng.Main.FillRandom(@B, 1);
        if B < 72 then Result[I] := Sym[B mod 24];
      end;
    Up := 0; Low := 0; Dig := 0; Sy := 0;
    for I := 1 to Len do
      case Result[I] of
        'A'..'Z': Inc(Up);
        'a'..'z': Inc(Low);
        '0'..'9': Inc(Dig);
      else
        Inc(Sy);
      end;
  until (Up > 0) and (Low > 0) and (Dig > 0) and (not Symbols or (Sy > 0));
end;

function UuidText(const B: array of Byte): string;
const
  Hex: array[0..15] of Char = '0123456789abcdef';
var
  I, D: Integer;
begin
  Result := '';
  SetLength(Result, 36);
  D := 1;
  for I := 0 to 15 do
  begin
    if I in [4, 6, 8, 10] then
    begin
      Result[D] := '-';
      Inc(D);
    end;
    Result[D] := Hex[B[I] shr 4];
    Result[D + 1] := Hex[B[I] and 15];
    Inc(D, 2);
  end;
end;

class function Str.Uuid: string;
var
  B: array[0..15] of Byte;
begin
  TAesPrng.Main.FillRandom(@B, SizeOf(B));
  B[6] := B[6] and $0F or $40;
  B[8] := B[8] and $3F or $80;
  Result := UuidText(B);
end;

class function Str.Uuid7: string;
var
  B: array[0..15] of Byte;
  Ms: Int64;
  Seq: Integer;
begin
  TAesPrng.Main.FillRandom(@B, SizeOf(B));
  Ms := ClockMs;
  EnterCriticalSection(IdLock);
  { same ms (or the clock went back): keeps counting from the last one }
  if (Ms > LastUuidMs) or (LastUuidMs - Ms > 10000) then
  begin
    LastUuidMs := Ms;
    LastUuidSeq := (B[6] and 7) shl 8 or B[7];
  end
  else
  begin
    Inc(LastUuidSeq);
    if LastUuidSeq > $FFF then
    begin
      Inc(LastUuidMs);
      LastUuidSeq := 0;
    end;
  end;
  Ms := LastUuidMs;
  Seq := LastUuidSeq;
  LeaveCriticalSection(IdLock);
  B[0] := Byte(Ms shr 40); B[1] := Byte(Ms shr 32); B[2] := Byte(Ms shr 24);
  B[3] := Byte(Ms shr 16); B[4] := Byte(Ms shr 8); B[5] := Byte(Ms);
  B[6] := $70 or (Seq shr 8);
  B[7] := Byte(Seq);
  B[8] := B[8] and $3F or $80;
  Result := UuidText(B);
end;

class function Str.OrderedUuid: string;
begin
  Result := Uuid7;
end;

class function Str.Ulid: string;
const
  Base32: array[0..31] of Char = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
var
  R: array[0..9] of Byte;
  Ms: Int64;
  I, Bits, Acc, D: Integer;
begin
  TAesPrng.Main.FillRandom(@R, SizeOf(R));
  Ms := ClockMs;
  EnterCriticalSection(IdLock);
  if (Ms > LastUlidMs) or (LastUlidMs - Ms > 10000) then
  begin
    LastUlidMs := Ms;
    R[0] := R[0] and $7F; { leaves room for the increments }
    Move(R, LastUlid, SizeOf(R));
  end
  else
  begin
    Ms := LastUlidMs;
    I := 9;
    while I >= 0 do
    begin
      LastUlid[I] := Byte(LastUlid[I] + 1);
      if LastUlid[I] <> 0 then Break;
      Dec(I);
    end;
    Move(LastUlid, R, SizeOf(R));
  end;
  LeaveCriticalSection(IdLock);
  Result := '';
  SetLength(Result, 26);
  for I := 10 downto 1 do
  begin
    Result[I] := Base32[Ms and 31];
    Ms := Ms shr 5;
  end;
  Bits := 0; Acc := 0; D := 11;
  for I := 0 to 9 do
  begin
    Acc := (Acc shl 8 or R[I]) and $FFFF;
    Inc(Bits, 8);
    while Bits >= 5 do
    begin
      Dec(Bits, 5);
      Result[D] := Base32[(Acc shr Bits) and 31];
      Inc(D);
    end;
  end;
end;

class function Str.ToBase64(const S: string): string;
begin
  Result := BinToBase64(S);
end;

class function Str.FromBase64(const S: string): string;
begin
  Result := Base64ToBin(S);
end;

{ ---------- plural and singular ---------- }

type
  TPair = array[0..1] of string;

const
  EnIrregular: array[0..29] of TPair = (
    ('person', 'people'), ('man', 'men'), ('child', 'children'), ('foot', 'feet'), ('tooth', 'teeth'),
    ('goose', 'geese'), ('mouse', 'mice'), ('ox', 'oxen'), ('quiz', 'quizzes'), ('datum', 'data'),
    ('medium', 'media'), ('criterion', 'criteria'), ('phenomenon', 'phenomena'), ('index', 'indices'),
    ('matrix', 'matrices'), ('vertex', 'vertices'), ('analysis', 'analyses'), ('basis', 'bases'),
    ('crisis', 'crises'), ('thesis', 'theses'), ('leaf', 'leaves'), ('life', 'lives'), ('knife', 'knives'),
    ('wife', 'wives'), ('half', 'halves'), ('shelf', 'shelves'), ('cookie', 'cookies'), ('movie', 'movies'),
    ('move', 'moves'), ('cache', 'caches'));
  EnUncountable: array[0..19] of string = ('equipment', 'information', 'rice', 'money', 'species', 'series',
    'fish', 'sheep', 'deer', 'news', 'metadata', 'feedback', 'software', 'hardware', 'staff', 'police',
    'traffic', 'jedi', 'aircraft', 'evidence');
  { words in -ao whose plural is not -oes, with and without the accent }
  PtAo: array[0..37] of TPair = (
    ('mão', 'mãos'), ('irmão', 'irmãos'), ('cidadão', 'cidadãos'), ('cristão', 'cristãos'), ('órgão', 'órgãos'),
    ('órfão', 'órfãos'), ('grão', 'grãos'), ('chão', 'chãos'), ('vão', 'vãos'), ('bênção', 'bênçãos'),
    ('sótão', 'sótãos'), ('pagão', 'pagãos'), ('artesão', 'artesãos'), ('pão', 'pães'), ('cão', 'cães'),
    ('alemão', 'alemães'), ('capitão', 'capitães'), ('escrivão', 'escrivães'), ('tabelião', 'tabeliães'),
    ('mao', 'maos'), ('irmao', 'irmaos'), ('cidadao', 'cidadaos'), ('cristao', 'cristaos'), ('orgao', 'orgaos'),
    ('orfao', 'orfaos'), ('grao', 'graos'), ('chao', 'chaos'), ('vao', 'vaos'), ('bencao', 'bencaos'),
    ('sotao', 'sotaos'), ('pagao', 'pagaos'), ('artesao', 'artesaos'), ('pao', 'paes'), ('cao', 'caes'),
    ('alemao', 'alemaes'), ('capitao', 'capitaes'), ('escrivao', 'escrivaes'), ('tabeliao', 'tabeliaes'));
  PtIrregular: array[0..20] of TPair = (
    ('mal', 'males'), ('cônsul', 'cônsules'), ('caráter', 'caracteres'), ('gás', 'gases'), ('país', 'países'),
    ('pais', 'paises'), ('mês', 'meses'), ('mes', 'meses'), ('deus', 'deuses'), ('hífen', 'hifens'),
    ('álcool', 'álcoois'), ('fóssil', 'fósseis'), ('útil', 'úteis'), ('fácil', 'fáceis'),
    ('difícil', 'difíceis'), ('réptil', 'répteis'), ('projétil', 'projéteis'), ('árvore', 'árvores'),
    ('hectare', 'hectares'), ('mil', 'mil'), ('ás', 'ases'));
  PtInvariant: array[0..15] of string = ('lápis', 'ônibus', 'pires', 'tênis', 'vírus', 'atlas', 'tórax', 'látex',
    'status', 'bônus', 'campus', 'lapis', 'onibus', 'tenis', 'virus', 'bonus');

function SameCase(const Model, S: string): string;
begin
  if (System.Length(Model) > 1) and (Model = Str.Upper(Model)) then Result := Str.Upper(S)
  else if Model <> '' then
    if Str.Substr(Model, 0, 1) <> Str.Lower(Str.Substr(Model, 0, 1)) then Result := Str.Ucfirst(S) else Result := S
  else Result := S;
end;

function InList(const L: array of string; const S: string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(L) do
    if L[I] = S then Exit(True);
  Result := False;
end;

function InPairs(const L: array of TPair; const S: string; From: Integer; out R: string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(L) do
    if L[I][From] = S then
    begin
      R := L[I][1 - From];
      Exit(True);
    end;
  Result := False;
end;

function Cut(const S: string; N: Integer; const Add: string): string;
begin
  Result := Copy(S, 1, System.Length(S) - N) + Add;
end;

function HasAccent(const S: string): Boolean;
begin
  Result := Str.Contains(S, ['á', 'é', 'í', 'ó', 'ú', 'â', 'ê', 'ô']);
end;

function PluralEn(const W: string): string;
var
  N: Integer;
begin
  if InList(EnUncountable, W) then Exit(W);
  if InPairs(EnIrregular, W, 0, Result) then Exit;
  if InPairs(EnIrregular, W, 1, Result) then Exit(W);
  N := System.Length(W);
  if Str.EndsWith(W, 'man') and not Str.EndsWith(W, ['human', 'german', 'roman']) then Exit(Cut(W, 2, 'en'));
  if Str.EndsWith(W, ['ss', 'sh', 'ch', 'x', 'z', 'us', 'is', 'as']) then Exit(W + 'es');
  if Str.EndsWith(W, 's') then Exit(W);
  if (N > 1) and (W[N] = 'y') and not (W[N - 1] in ['a', 'e', 'i', 'o', 'u']) then Exit(Cut(W, 1, 'ies'));
  if Str.EndsWith(W, ['hero', 'potato', 'tomato', 'echo']) then Exit(W + 'es');
  Result := W + 's';
end;

function SingularEn(const W: string): string;
var
  N: Integer;
begin
  if InList(EnUncountable, W) then Exit(W);
  if InPairs(EnIrregular, W, 1, Result) then Exit;
  if InPairs(EnIrregular, W, 0, Result) then Exit(W);
  N := System.Length(W);
  if Str.EndsWith(W, 'men') then Exit(Cut(W, 2, 'an'));
  if Str.EndsWith(W, 'ies') and (N > 4) then Exit(Cut(W, 3, 'y'));
  if Str.EndsWith(W, ['ouses', 'auses']) then Exit(Cut(W, 1, ''));
  if Str.EndsWith(W, ['sses', 'shes', 'ches', 'xes', 'zzes', 'uses', 'oes']) then Exit(Cut(W, 2, ''));
  if Str.EndsWith(W, ['ss', 'us', 'is']) then Exit(W);
  if Str.EndsWith(W, 's') then Exit(Cut(W, 1, ''));
  Result := W;
end;

function PluralPt(const W: string): string;
begin
  if InList(PtInvariant, W) then Exit(W);
  if InPairs(PtAo, W, 0, Result) or InPairs(PtIrregular, W, 0, Result) then Exit;
  if InPairs(PtAo, W, 1, Result) or InPairs(PtIrregular, W, 1, Result) then Exit(W);
  if Str.EndsWith(W, 'ão') then Exit(Cut(W, 3, 'ões'));
  if Str.EndsWith(W, 'ao') then Exit(Cut(W, 2, 'oes'));
  if Str.EndsWith(W, 'ês') then Exit(Cut(W, 3, 'eses'));
  if Str.EndsWith(W, ['al', 'ul']) then Exit(Cut(W, 1, 'is'));
  if Str.EndsWith(W, 'el') then
    if HasAccent(W) then Exit(Cut(W, 1, 'is')) else Exit(Cut(W, 2, 'éis'));
  if Str.EndsWith(W, 'ol') then
    if HasAccent(W) then Exit(Cut(W, 1, 'is')) else Exit(Cut(W, 2, 'óis'));
  if Str.EndsWith(W, 'il') then
    if HasAccent(W) then Exit(Cut(W, 2, 'eis')) else Exit(Cut(W, 1, 's'));
  if Str.EndsWith(W, 'm') then Exit(Cut(W, 1, 'ns'));
  if Str.EndsWith(W, ['r', 'z']) then Exit(W + 'es');
  if Str.EndsWith(W, ['s', 'x']) then Exit(W);
  Result := W + 's';
end;

function SingularPt(const W: string): string;
var
  N: Integer;
begin
  if InList(PtInvariant, W) then Exit(W);
  if InPairs(PtAo, W, 1, Result) or InPairs(PtIrregular, W, 1, Result) then Exit;
  if InPairs(PtAo, W, 0, Result) or InPairs(PtIrregular, W, 0, Result) then Exit(W);
  N := System.Length(W);
  if Str.EndsWith(W, ['ões', 'ães', 'ãos']) then Exit(Cut(W, 4, 'ão'));
  if Str.EndsWith(W, 'oes') then Exit(Cut(W, 3, 'ao'));
  if Str.EndsWith(W, 'ais') then Exit(Cut(W, 2, 'l'));
  if Str.EndsWith(W, 'uis') then Exit(Cut(W, 2, 'l'));
  if Str.EndsWith(W, 'éis') then Exit(Cut(W, 4, 'el'));
  if Str.EndsWith(W, 'óis') then Exit(Cut(W, 4, 'ol'));
  if Str.EndsWith(W, 'eis') then Exit(Cut(W, 2, 'l'));
  if Str.EndsWith(W, 'is') then Exit(Cut(W, 1, 'l'));
  if Str.EndsWith(W, 'ns') then Exit(Cut(W, 2, 'm'));
  if Str.EndsWith(W, 'eses') then Exit(Cut(W, 4, 'ês'));
  if Str.EndsWith(W, 'zes') and (N > 4) then Exit(Cut(W, 2, ''));
  if Str.EndsWith(W, 'res') and (N > 4) and (W[N - 3] in ['a', 'e', 'i', 'o', 'u']) then Exit(Cut(W, 2, ''));
  if Str.EndsWith(W, 'ês') then Exit(W);
  if Str.EndsWith(W, 's') then Exit(Cut(W, 1, ''));
  Result := W;
end;

class procedure Str.UseLanguage(const Lang: string);
begin
  if (Lang <> 'en') and (Lang <> 'pt') and (Lang <> 'pt_BR') then
    raise Exception.Create('Language without plural rules: ' + Lang);
  PluralLang := Lang;
end;

class function Str.Plural(const Word, Lang: string): string;
begin
  if Copy(Lang, 1, 2) = 'pt' then Result := PluralPt(Lower(Word)) else Result := PluralEn(Lower(Word));
  Result := SameCase(Word, Result);
end;

class function Str.Plural(const Word: string; Count: Integer): string;
begin
  if Abs(Count) = 1 then Result := Word else Result := Plural(Word, PluralLang);
end;

class function Str.Singular(const Word, Lang: string): string;
begin
  if Copy(Lang, 1, 2) = 'pt' then Result := SingularPt(Lower(Word)) else Result := SingularEn(Lower(Word));
  Result := SameCase(Word, Result);
end;

class function Str.Singular(const Word: string): string;
begin
  Result := Singular(Word, PluralLang);
end;

{ ---------- Arr ---------- }

function NextPart(const Path: string; var P: Integer; out Part: string): Boolean;
var
  E: Integer;
begin
  Result := P <= Length(Path);
  if not Result then Exit;
  E := P;
  while (E <= Length(Path)) and (Path[E] <> '.') do Inc(E);
  Part := Copy(Path, P, E - P);
  P := E + 1;
end;

function Child(Data: TJson; const Part: string): TJson;
var
  I, Code: Integer;
begin
  Result := nil;
  if Data = nil then Exit;
  if Data.Kind = jkObject then Exit(Data.Find(Part));
  if Data.Kind <> jkArray then Exit;
  Val(Part, I, Code);
  if (Code = 0) and (I >= 0) and (I < Data.Count) then Result := Data[I];
end;

class function Arr.Get(Data: TJson; const Path: string): TJson;
var
  P: Integer;
  Part: string;
begin
  if Path = '' then Exit(Data);
  if Data = nil then Exit(nil);
  { a key that contains a dot takes precedence }
  if Data.Kind = jkObject then
  begin
    Result := Data.Find(Path);
    if Result <> nil then Exit;
  end;
  Result := Data;
  P := 1;
  while (Result <> nil) and NextPart(Path, P, Part) do Result := Child(Result, Part);
end;

class function Arr.GetString(Data: TJson; const Path, Default: string): string;
var
  J: TJson;
begin
  J := Get(Data, Path);
  if (J = nil) or (J.Kind = jkNull) then Result := Default else Result := J.AsString;
end;

class function Arr.GetInt(Data: TJson; const Path: string; Default: Int64): Int64;
var
  J: TJson;
begin
  J := Get(Data, Path);
  if (J = nil) or not J.TryInt(Result) then Result := Default;
end;

class function Arr.GetFloat(Data: TJson; const Path: string; Default: Double): Double;
var
  J: TJson;
begin
  J := Get(Data, Path);
  if (J = nil) or not J.TryFloat(Result) then Result := Default;
end;

class function Arr.GetBool(Data: TJson; const Path: string; Default: Boolean): Boolean;
var
  J: TJson;
begin
  J := Get(Data, Path);
  if (J = nil) or (J.Kind = jkNull) then Result := Default else Result := J.AsBool;
end;

class function Arr.Has(Data: TJson; const Path: string): Boolean;
begin
  Result := (Path <> '') and (Get(Data, Path) <> nil);
end;

class function Arr.HasAny(Data: TJson; const Paths: array of string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Paths) do
    if Has(Data, Paths[I]) then Exit(True);
  Result := False;
end;

class procedure Arr.Put(Data: TJson; const Path: string; Value: TJson);
var
  P: Integer;
  Part: string;
  Next: TJson;
begin
  P := 1;
  if not NextPart(Path, P, Part) then
    raise EJson.Create('Provide the path of the value');
  while P <= Length(Path) do
  begin
    Next := Child(Data, Part);
    if (Next = nil) or not (Next.Kind in [jkObject, jkArray]) then
    begin
      Next := TJson.New(jkObject);
      Data.Attach(Part, Next);
    end;
    Data := Next;
    NextPart(Path, P, Part);
  end;
  Data.Attach(Part, Value);
end;

class procedure Arr.Put(Data: TJson; const Path, Value: string);
begin
  Put(Data, Path, TJson.New(jkString, Value));
end;

class procedure Arr.Put(Data: TJson; const Path: string; Value: Int64);
begin
  Put(Data, Path, TJson.New(jkNumber, IntToStr(Value)));
end;

class procedure Arr.Forget(Data: TJson; const Path: string);
var
  At: Integer;
  Parent: TJson;
begin
  if (Data.Kind = jkObject) and (Data.Find(Path) <> nil) then
  begin
    Data.Remove(Path);
    Exit;
  end;
  At := LastPos('.', Path);
  if At = 0 then Parent := Data else Parent := Get(Data, Copy(Path, 1, At - 1));
  if Parent <> nil then Parent.Remove(Copy(Path, At + 1, MaxInt));
end;

class function Arr.Only(Data: TJson; const Keys: array of string): TJson;
var
  C: TJson;
begin
  Result := TJson.New(jkObject);
  C := Data.First;
  while C <> nil do
  begin
    if InList(Keys, C.Key) then Result.Attach(C.Key, C.Clone);
    C := C.Next;
  end;
end;

class function Arr.Except_(Data: TJson; const Keys: array of string): TJson;
var
  I: Integer;
begin
  Result := Data.Clone;
  for I := 0 to High(Keys) do Forget(Result, Keys[I]);
end;

class function Arr.Pluck(Data: TJson; const Path: string): TJson;
var
  C, V: TJson;
begin
  Result := TJson.New(jkArray);
  C := Data.First;
  while C <> nil do
  begin
    V := Get(C, Path);
    if V = nil then Result.Add('', TJson.New(jkNull)) else Result.Add('', V.Clone);
    C := C.Next;
  end;
end;

procedure DotInto(Data, Target: TJson; const Prefix: string);
var
  C: TJson;
  I: Integer;
  Name: string;
begin
  C := Data.First;
  I := 0;
  while C <> nil do
  begin
    if Data.Kind = jkArray then Name := Prefix + IntToStr(I) else Name := Prefix + C.Key;
    if (C.Kind in [jkObject, jkArray]) and (C.Count > 0) then DotInto(C, Target, Name + '.')
    else Target.Attach(Name, C.Clone);
    C := C.Next;
    Inc(I);
  end;
end;

class function Arr.Dot(Data: TJson): TJson;
begin
  Result := TJson.New(jkObject);
  DotInto(Data, Result, '');
end;

class function Arr.Undot(Data: TJson): TJson;
var
  C: TJson;
begin
  Result := TJson.New(jkObject);
  C := Data.First;
  while C <> nil do
  begin
    Put(Result, C.Key, C.Clone);
    C := C.Next;
  end;
end;

class function Arr.First(Data: TJson): TJson;
begin
  Result := Data.First;
end;

class function Arr.Last(Data: TJson): TJson;
begin
  if Data.Count = 0 then Result := nil else Result := Data[Data.Count - 1];
end;

procedure Collect(Data: TJson; const Path: string; P: Integer; Target: TJson);
var
  Part: string;
  C: TJson;
begin
  while (Data <> nil) and NextPart(Path, P, Part) do
    if Part = '*' then
    begin
      if not (Data.Kind in [jkArray, jkObject]) then Exit;
      C := Data.First;
      while C <> nil do
      begin
        Collect(C, Path, P, Target);
        C := C.Next;
      end;
      Exit;
    end
    else
      Data := Child(Data, Part);
  if Data = nil then Target.Add('', TJson.New(jkNull)) else Target.Add('', Data.Clone);
end;

class function Arr.DataGet(Data: TJson; const Path: string): TJson;
begin
  if Pos('*', Path) = 0 then Exit(Get(Data, Path));
  Result := TJson.New(jkArray);
  Collect(Data, Path, 1, Result);
end;

{ ---------- Number ---------- }

{ shortest decimal text that reads back as the same Double, without exponent: '-1234.5' }
function ShortestDecimal(V: Double): string;
var
  Digits, Exp, Code: Integer;
  Back: Double;
  S, Mant: string;
  Neg: Boolean;
begin
  for Digits := 15 to 17 do
  begin
    S := FloatToStrF(V, ffExponent, Digits, 1, DefaultFormatSettings);
    S := StringReplace(S, DefaultFormatSettings.DecimalSeparator, '.', []);
    Val(S, Back, Code);
    if Back = V then Break;
  end;
  Neg := S[1] = '-';
  if Neg then Delete(S, 1, 1);
  Code := Pos('E', S);
  Exp := StrToInt(StringReplace(Copy(S, Code + 1, MaxInt), '+', '', []));
  Mant := StringReplace(Copy(S, 1, Code - 1), '.', '', []);
  while (Length(Mant) > 1) and (Mant[Length(Mant)] = '0') do SetLength(Mant, Length(Mant) - 1);
  if Exp < 0 then Result := '0.' + StringOfChar('0', -Exp - 1) + Mant
  else if Exp + 1 >= Length(Mant) then Result := Mant + StringOfChar('0', Exp + 1 - Length(Mant))
  else Result := Copy(Mant, 1, Exp + 1) + '.' + Copy(Mant, Exp + 2, MaxInt);
  if Neg then Result := '-' + Result;
end;

{ rounds like ICU (half to even) and groups the thousands }
function FormatDecimal(const Text: string; MinDec, MaxDec: Integer; const Locale: string): string;
var
  S, I, F: string;
  Neg, Up: Boolean;
  P, N: Integer;
  Group, Point: Char;
begin
  S := Text;
  Neg := (S <> '') and (S[1] = '-');
  if Neg then Delete(S, 1, 1);
  P := Pos('.', S);
  if P = 0 then P := Length(S) + 1;
  I := Copy(S, 1, P - 1);
  F := Copy(S, P + 1, MaxInt);
  if Length(F) > MaxDec then
  begin
    N := Length(I) + MaxDec;
    S := I + Copy(F, 1, MaxDec);
    Up := F[MaxDec + 1] > '5';
    if F[MaxDec + 1] = '5' then
    begin
      P := MaxDec + 2;
      while (P <= Length(F)) and (F[P] = '0') do Inc(P);
      Up := (P <= Length(F)) or Odd(Ord(S[N]));
    end;
    P := N;
    while Up and (P > 0) do
      if S[P] = '9' then
      begin
        S[P] := '0';
        Dec(P);
      end
      else
      begin
        Inc(S[P]);
        Up := False;
      end;
    if Up then
    begin
      S := '1' + S;
      Inc(N);
    end;
    I := Copy(S, 1, N - MaxDec);
    F := Copy(S, N - MaxDec + 1, MaxInt);
  end;
  while (Length(F) > MinDec) and (F[Length(F)] = '0') do SetLength(F, Length(F) - 1);
  while Length(F) < MinDec do F := F + '0';
  if Copy(Locale, 1, 2) = 'pt' then begin Group := '.'; Point := ','; end
  else begin Group := ','; Point := '.'; end;
  P := Length(I) - 2;
  while P > 1 do
  begin
    Insert(Group, I, P);
    Dec(P, 3);
  end;
  Result := I;
  if F <> '' then Result := Result + Point + F;
  if Neg then Result := '-' + Result;
end;

function LocaleOr(const L, Default: string): string;
begin
  Result := L;
  if Result = '' then Result := Default;
  if (Copy(Result, 1, 2) <> 'pt') and (Copy(Result, 1, 2) <> 'en') then
    raise Exception.Create('Unsupported locale: ' + Result);
end;

class procedure Number.UseLocale(const Locale: string);
begin
  NumberLocale := LocaleOr(Locale, 'en');
end;

class procedure Number.UseCurrency(const Code: string);
begin
  NumberCurrency := UpperCase(Code);
end;

function NotFinite(V: Double; out S: string): Boolean;
begin
  Result := True;
  if IsNan(V) then S := 'NaN'
  else if IsInfinite(V) then
    if V > 0 then S := '∞' else S := '-∞'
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
  C, L, Sym, S: string;
  W: TJsonWriter;
  Dec_: Integer;
  Neg, Pt: Boolean;
begin
  L := LocaleOr(Locale, NumberLocale);
  Pt := Copy(L, 1, 2) = 'pt';
  C := UpperCase(Code);
  if C = '' then C := NumberCurrency;
  case C of
    'BRL': Sym := 'R$';
    'USD': if Pt then Sym := 'US$' else Sym := '$';
    'EUR': Sym := '€';
    'GBP': Sym := '£';
    'JPY': if Pt then Sym := 'JP¥' else Sym := '¥';
  else
    Sym := C;
  end;
  Dec_ := 2;
  if (C = 'JPY') or (C = 'CLP') or (C = 'PYG') or (C = 'KRW') then Dec_ := 0;
  InitWriter(W, 32);
  W.Money(PInt64(@Value)^);
  S := FormatDecimal(W.Done, Dec_, Dec_, L);
  Neg := S[1] = '-';
  if Neg then Delete(S, 1, 1);
  if Pt or (Sym = C) then Sym := Sym + Nbsp;
  Result := Sym + S;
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
  V: Double;
  I: Integer;
begin
  V := Bytes;
  I := 0;
  while (I < High(Units)) and (V / 1024 > 0.9) do
  begin
    V := V / 1024;
    Inc(I);
  end;
  Result := Format(V, Precision, Locale) + ' ' + Units[I];
end;

class function Number.Abbreviate(Value: Double; Precision: Integer): string;
const
  Units: array[0..5] of string = ('', 'K', 'M', 'B', 'T', 'Q');
var
  I: Integer;
  V: Double;
begin
  if NotFinite(Value, Result) then Exit;
  V := Abs(Value);
  I := 0;
  while (V >= 1000) and (I < High(Units)) do
  begin
    V := V / 1000;
    Inc(I);
  end;
  if Value < 0 then V := -V;
  Result := Format(V, Precision, 'en') + Units[I];
end;

class function Number.Ordinal(Value: Int64; const Locale: string): string;
var
  N: Int64;
begin
  Result := FormatDecimal(IntToStr(Value), 0, 0, LocaleOr(Locale, NumberLocale));
  if Copy(LocaleOr(Locale, NumberLocale), 1, 2) = 'pt' then Exit(Result + 'º');
  N := Abs(Value) mod 100;
  if (N >= 11) and (N <= 13) then Exit(Result + 'th');
  case N mod 10 of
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

{ ---------- calendar ---------- }

function FloorDiv(A, B: Int64): Int64;
begin
  Result := A div B;
  if (A mod B <> 0) and ((A < 0) <> (B < 0)) then Dec(Result);
end;

{ days since 1970-01-01, Gregorian calendar }
function DaysFromCivil(Y, M, D: Int64): Int64;
var
  Was, Yoe, Doy, Doe: Int64;
begin
  if M <= 2 then Dec(Y);
  Was := FloorDiv(Y, 400);
  Yoe := Y - Was * 400;
  Doy := (153 * ((M + 9) mod 12) + 2) div 5 + D - 1;
  Doe := Yoe * 365 + Yoe div 4 - Yoe div 100 + Doy;
  Result := Was * 146097 + Doe - 719468;
end;

procedure CivilFromDays(Z: Int64; out Y, M, D: Integer);
var
  Was, Doe, Yoe, Doy, Mp: Int64;
begin
  Inc(Z, 719468);
  Was := FloorDiv(Z, 146097);
  Doe := Z - Was * 146097;
  Yoe := (Doe - Doe div 1460 + Doe div 36524 - Doe div 146096) div 365;
  Doy := Doe - (365 * Yoe + Yoe div 4 - Yoe div 100);
  Mp := (5 * Doy + 2) div 153;
  D := Doy - (153 * Mp + 2) div 5 + 1;
  if Mp < 10 then M := Mp + 3 else M := Mp - 9;
  Y := Yoe + Was * 400;
  if M <= 2 then Inc(Y);
end;

function LeapYear(Y: Integer): Boolean;
begin
  Result := (Y mod 4 = 0) and ((Y mod 100 <> 0) or (Y mod 400 = 0));
end;

function MonthDays(Y, M: Integer): Integer;
const
  D: array[1..12] of Integer = (31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31);
begin
  Result := D[M];
  if (M = 2) and LeapYear(Y) then Result := 29;
end;

{ ---------- time zones ---------- }

function OffsetText(Sec: Integer; Colon: Boolean): string;
begin
  if Sec < 0 then Result := '-' else Result := '+';
  Sec := Abs(Sec) div 60;
  Result := Result + Chr(48 + Sec div 600) + Chr(48 + Sec div 60 mod 10);
  if Colon then Result := Result + ':';
  Result := Result + Chr(48 + Sec mod 60 div 10) + Chr(48 + Sec mod 10);
end;

procedure TTimezone.Load(const FileName: string);
var
  F: THandle;
  S: string;
  Size, P, Start: Integer;
  TimeCnt, TypeCnt, CharCnt, LeapCnt, IsStd, IsUt: Integer;
  I, A: Integer;

  function U32(At: Integer): Cardinal;
  begin
    Result := BEtoN(PCardinal(@S[At + 1])^);
  end;

  procedure Header;
  begin
    if (Start + 44 > Size) or (Copy(S, Start + 1, 4) <> 'TZif') then
      raise ECarbon.Create('Invalid time zone file: ' + FileName);
    IsUt := U32(Start + 20); IsStd := U32(Start + 24); LeapCnt := U32(Start + 28);
    TimeCnt := U32(Start + 32); TypeCnt := U32(Start + 36); CharCnt := U32(Start + 40);
  end;

begin
  F := FileOpen(FileName, fmOpenRead or fmShareDenyNone);
  if F = THandle(-1) then raise ECarbon.Create('Unknown time zone: ' + FName);
  try
    Size := FileSeek(F, 0, fsFromEnd);
    FileSeek(F, 0, fsFromBeginning);
    SetLength(S, Size);
    if FileRead(F, PChar(S)^, Size) <> Size then raise ECarbon.Create('Failed to read ' + FileName);
  finally
    FileClose(F);
  end;
  Start := 0;
  Header;
  if S[5] < '2' then raise ECarbon.Create('Time zone file is too old: ' + FileName);
  { skips the 32-bit part }
  Start := 44 + TimeCnt * 5 + TypeCnt * 6 + CharCnt + LeapCnt * 8 + IsStd + IsUt;
  Header;
  P := Start + 44;
  if P + TimeCnt * 9 + TypeCnt * 6 + CharCnt + LeapCnt * 12 + IsStd + IsUt > Size then
    raise ECarbon.Create('Truncated time zone file: ' + FileName);
  SetLength(FTimes, TimeCnt);
  SetLength(FKinds, TimeCnt);
  SetLength(FOffsets, TypeCnt);
  SetLength(FDst, TypeCnt);
  SetLength(FAbbr, TypeCnt);
  for I := 0 to TimeCnt - 1 do FTimes[I] := Int64(BEtoN(PQWord(@S[P + I * 8 + 1])^));
  Inc(P, TimeCnt * 8);
  for I := 0 to TimeCnt - 1 do FKinds[I] := Ord(S[P + I + 1]);
  Inc(P, TimeCnt);
  FFirst := 0;
  for I := TypeCnt - 1 downto 0 do
  begin
    FOffsets[I] := LongInt(U32(P + I * 6));
    FDst[I] := S[P + I * 6 + 5] <> #0;
    if not FDst[I] then FFirst := I;
    A := P + TypeCnt * 6 + Ord(S[P + I * 6 + 6]);
    FAbbr[I] := PChar(@S[A + 1]);
  end;
  Inc(P, TypeCnt * 6 + CharCnt + LeapCnt * 12 + IsStd + IsUt);
  { footer: POSIX rule for after the last transition }
  if (P < Size) and (S[P + 1] = #10) then
    ParseRule(Copy(S, P + 2, Pos(#10, Copy(S, P + 2, MaxInt)) - 1));
end;

procedure TTimezone.ParseRule(const S: string);
var
  P: PChar;
  I: Integer;

  function Name_: string;
  begin
    Result := '';
    if P^ = '<' then
    begin
      Inc(P);
      while not (P^ in ['>', #0]) do begin Result := Result + P^; Inc(P); end;
      if P^ = '>' then Inc(P);
    end
    else
      while P^ in ['a'..'z', 'A'..'Z'] do begin Result := Result + P^; Inc(P); end;
  end;

  function Num: Integer;
  begin
    Result := 0;
    while P^ in ['0'..'9'] do begin Result := Result * 10 + Ord(P^) - 48; Inc(P); end;
  end;

  function Time_: Integer;
  var
    Neg: Boolean;
  begin
    Neg := P^ = '-';
    if P^ in ['+', '-'] then Inc(P);
    Result := Num * 3600;
    if P^ = ':' then begin Inc(P); Inc(Result, Num * 60); end;
    if P^ = ':' then begin Inc(P); Inc(Result, Num); end;
    if Neg then Result := -Result;
  end;

begin
  if S = '' then Exit;
  P := PChar(S);
  FRule.StdName := Name_;
  FRule.Std := -Time_;
  FHasRule := True;
  if P^ = #0 then Exit;
  FRule.DstName := Name_;
  FRule.Dst := FRule.Std + 3600;
  if not (P^ in [',', #0]) then FRule.Dst := -Time_;
  if P^ <> ',' then Exit;
  for I := 0 to 1 do
  begin
    if P^ = ',' then Inc(P);
    FRule.Dates[I].Time := 7200;
    if P^ = 'M' then
    begin
      Inc(P);
      FRule.Dates[I].Kind := 'M';
      FRule.Dates[I].Month := Num;
      if P^ = '.' then Inc(P);
      FRule.Dates[I].Week := Num;
      if P^ = '.' then Inc(P);
      FRule.Dates[I].Day := Num;
    end
    else
    begin
      FRule.Dates[I].Kind := '0';
      if P^ = 'J' then
      begin
        Inc(P);
        FRule.Dates[I].Kind := 'J';
      end;
      FRule.Dates[I].Day := Num;
    end;
    if P^ = '/' then
    begin
      Inc(P);
      FRule.Dates[I].Time := Time_;
    end;
  end;
  FRule.HasDst := True;
end;

function TTimezone.RuleAt(Unix: Int64; out Dst: Boolean): Integer;
var
  Y, M, D, I, W: Integer;
  T: array[0..1] of Int64;
  First: Int64;
begin
  Dst := False;
  Result := FRule.Std;
  if not FRule.HasDst then Exit;
  CivilFromDays(FloorDiv(Unix + FRule.Std, 86400), Y, M, D);
  for I := 0 to 1 do
  begin
    case FRule.Dates[I].Kind of
      'M':
        begin
          First := DaysFromCivil(Y, FRule.Dates[I].Month, 1);
          W := (First + 4) mod 7;
          if W < 0 then Inc(W, 7);
          D := 1 + (FRule.Dates[I].Day - W + 7) mod 7 + (FRule.Dates[I].Week - 1) * 7;
          while D > MonthDays(Y, FRule.Dates[I].Month) do Dec(D, 7);
          T[I] := First + D - 1;
        end;
      'J':
        begin
          D := FRule.Dates[I].Day;
          if LeapYear(Y) and (D >= 60) then Inc(D);
          T[I] := DaysFromCivil(Y, 1, 1) + D - 1;
        end;
    else
      T[I] := DaysFromCivil(Y, 1, 1) + FRule.Dates[I].Day;
    end;
    T[I] := T[I] * 86400 + FRule.Dates[I].Time;
  end;
  T[0] := T[0] - FRule.Std;
  T[1] := T[1] - FRule.Dst;
  if T[0] < T[1] then Dst := (Unix >= T[0]) and (Unix < T[1])
  else Dst := (Unix >= T[0]) or (Unix < T[1]); { southern hemisphere }
  if Dst then Result := FRule.Dst;
end;

procedure TTimezone.Find(Unix: Int64; out Offset: Integer; out Dst: Boolean; out Abbr: string);
var
  L, H, M: Integer;
begin
  if (Length(FTimes) = 0) or (Unix >= FTimes[High(FTimes)]) then
    if FHasRule then
    begin
      Offset := RuleAt(Unix, Dst);
      if Dst then Abbr := FRule.DstName else Abbr := FRule.StdName;
      Exit;
    end;
  if (Length(FTimes) = 0) or (Unix < FTimes[0]) then M := FFirst
  else
  begin
    L := 0;
    H := High(FTimes);
    while L < H do
    begin
      M := (L + H + 1) div 2;
      if FTimes[M] <= Unix then L := M else H := M - 1;
    end;
    M := FKinds[L];
  end;
  Offset := FOffsets[M];
  Dst := FDst[M];
  Abbr := FAbbr[M];
end;

function TTimezone.OffsetAt(Unix: Int64): Integer;
var
  D: Boolean;
  A: string;
begin
  if (Self = nil) or ((Length(FTimes) = 0) and not FHasRule) then
    if (Self <> nil) and (Length(FOffsets) > 0) then Exit(FOffsets[0]) else Exit(0);
  Find(Unix, Result, D, A);
end;

function TTimezone.IsDst(Unix: Int64): Boolean;
var
  O: Integer;
  A: string;
begin
  if (Self = nil) or (Length(FOffsets) = 0) then Exit(False);
  Find(Unix, O, Result, A);
end;

function TTimezone.Abbreviation(Unix: Int64): string;
var
  O: Integer;
  D: Boolean;
begin
  if Self = nil then Exit('UTC');
  Find(Unix, O, D, Result);
end;

function TTimezone.ToUtc(LocalSeconds: Int64): Int64;
var
  Before, After: Integer;
begin
  if Self = nil then Exit(LocalSeconds);
  Before := OffsetAt(LocalSeconds - 86400);
  After := OffsetAt(LocalSeconds + 86400);
  Result := LocalSeconds - Before;
  if (Before = After) or (OffsetAt(Result) = Before) then
  begin
    { short transition in the middle of the day }
    if OffsetAt(Result) <> Before then Result := LocalSeconds - OffsetAt(Result);
    Exit;
  end;
  if OffsetAt(LocalSeconds - After) = After then Result := LocalSeconds - After;
  { otherwise, a time that does not exist: moves forward by the size of the gap }
end;

function ZoneDir: string;
begin
  Result := GetEnvironmentVariable('TZDIR');
  if Result = '' then Result := '/usr/share/zoneinfo';
end;

function FindTimezone(const Name: string): TTimezone;
var
  I, Off: Integer;
  Z: TTimezone;

  function Two(At: Integer): Integer;
  begin
    if not (Name[At] in ['0'..'9']) or not (Name[At + 1] in ['0'..'9']) then raise ECarbon.Create('Invalid time zone');
    Result := (Ord(Name[At]) - 48) * 10 + Ord(Name[At + 1]) - 48;
  end;

begin
  if (Name = '') or (Name = 'UTC') or (Name = 'Z') or (Name = 'GMT') or (Name = '+00:00') then Exit(nil);
  if Name[1] in ['+', '-'] then
  begin
    { +hh:mm, +hhmm or +hh. Separate table of fixed size: dates from outside must not use up the limit for names }
    if not (Length(Name) in [3, 5, 6]) or ((Length(Name) = 6) and (Name[4] <> ':')) then raise ECarbon.Create('Invalid time zone');
    Off := Two(2) * 60;
    if Length(Name) > 3 then
    begin
      I := Two(Length(Name) - 1);
      if I > 59 then raise ECarbon.Create('Invalid time zone');
      Inc(Off, I);
    end;
    if Off > High(OffsetZones) then raise ECarbon.Create('Invalid time zone');
    if Off = 0 then Exit(nil);
    if Name[1] = '-' then Off := -Off;
    EnterCriticalSection(ZoneLock);
    Result := OffsetZones[Off];
    if Result = nil then
    begin
      Result := TTimezone.Create;
      Result.FName := OffsetText(Off * 60, True);
      SetLength(Result.FOffsets, 1);
      SetLength(Result.FDst, 1);
      SetLength(Result.FAbbr, 1);
      Result.FOffsets[0] := Off * 60;
      Result.FAbbr[0] := Result.FName;
      OffsetZones[Off] := Result;
    end;
    LeaveCriticalSection(ZoneLock);
    Exit;
  end;
  EnterCriticalSection(ZoneLock);
  try
    for I := 0 to High(Zones) do
      if Zones[I].FName = Name then Exit(Zones[I]);
    if Length(Zones) > 1000 then raise ECarbon.Create('Too many time zones loaded');
    for I := 1 to Length(Name) do
      if not (Name[I] in ['a'..'z', 'A'..'Z', '0'..'9', '_', '+', '-', '/', ':']) then
        raise ECarbon.Create('Invalid time zone');
    Z := TTimezone.Create;
    try
      Z.FName := Name;
      { posix/ and right/ are copies (the latter with leap seconds): they are not time zone names }
      if (Name[1] = '/') or (Copy(Name, 1, 6) = 'posix/') or (Copy(Name, 1, 6) = 'right/') or
        DirectoryExists(ZoneDir + '/' + Name) then
        raise ECarbon.Create('Unknown time zone: ' + Name);
      Z.Load(ZoneDir + '/' + Name);
    except
      Z.Free;
      raise;
    end;
    SetLength(Zones, Length(Zones) + 1);
    Zones[High(Zones)] := Z;
    Result := Z;
  finally
    LeaveCriticalSection(ZoneLock);
  end;
end;

{ ---------- Carbon ---------- }

function ZoneOr(const Name: string): TTimezone;
begin
  if Name = '' then Result := DefaultZone else Result := FindTimezone(Name);
end;

function Carbon.LocalMs: Int64;
begin
  if FZone = nil then Result := FMs
  else Result := FMs + Int64(FZone.OffsetAt(FloorDiv(FMs, 1000))) * 1000;
end;

class function Carbon.FromLocal(Ms: Int64; Zone: TTimezone): Carbon;
var
  Sec: Int64;
begin
  Sec := FloorDiv(Ms, 1000);
  Result.FZone := Zone;
  Result.FMs := Zone.ToUtc(Sec) * 1000 + (Ms - Sec * 1000);
end;

procedure Carbon.Decode(out Y, M, D, H, N, S, Ms: Integer);
var
  L, Days: Int64;
  R: Integer;
begin
  L := LocalMs;
  Days := FloorDiv(L, 86400000);
  CivilFromDays(Days, Y, M, D);
  R := L - Days * 86400000;
  Ms := R mod 1000;
  R := R div 1000;
  S := R mod 60;
  N := R div 60 mod 60;
  H := R div 3600;
end;

{ out-of-range month and day roll forward or back }
class function Carbon.Encode(Y, M, D, H, N, S, Ms: Integer; Zone: TTimezone): Carbon;
var
  Total: Int64;
begin
  Total := Int64(Y) * 12 + M - 1;
  Y := FloorDiv(Total, 12);
  M := Total - Int64(Y) * 12 + 1;
  Result := FromLocal((DaysFromCivil(Y, M, 1) + D - 1) * 86400000 +
    (Int64(H) * 3600 + Int64(N) * 60 + S) * 1000 + Ms, Zone);
end;

class procedure Carbon.SetTimezone(const Name: string);
begin
  DefaultZone := FindTimezone(Name);
end;

class function Carbon.DefaultTimezone: TTimezone;
begin
  Result := DefaultZone;
end;

class function Carbon.Now: Carbon;
begin
  Result.FMs := ClockMs;
  Result.FZone := DefaultZone;
end;

class function Carbon.Now(const Zone: string): Carbon;
begin
  Result.FMs := ClockMs;
  Result.FZone := FindTimezone(Zone);
end;

class function Carbon.Today: Carbon;
begin
  Result := Now.StartOfDay;
end;

class function Carbon.Tomorrow: Carbon;
begin
  Result := Now.AddDays(1).StartOfDay;
end;

class function Carbon.Yesterday: Carbon;
begin
  Result := Now.SubDays(1).StartOfDay;
end;

class function Carbon.TryParse(const S: string; out Value: Carbon; const Zone: string): Boolean;
var
  P: PChar;
  Y, M, D, H, N, Sec, Ms, I: Integer;
  T, ZoneText: string;
  Ts: Int64;
  Z: TTimezone;

  function Digits(Count: Integer; out V: Integer): Boolean;
  var
    K: Integer;
  begin
    V := 0;
    for K := 1 to Count do
    begin
      if not (P^ in ['0'..'9']) then Exit(False);
      V := V * 10 + Ord(P^) - 48;
      Inc(P);
    end;
    Result := True;
  end;

begin
  Result := False;
  Value.FMs := 0;
  Value.FZone := nil;
  T := Trim(S);
  if T = '' then Exit;
  Z := ZoneOr(Zone);
  case LowerCase(T) of
    'now': begin Value := Now; Value.FZone := Z; Exit(True); end;
    'today': begin Value := Now; Value.FZone := Z; Value := Value.StartOfDay; Exit(True); end;
    'tomorrow': begin Value := Now; Value.FZone := Z; Value := Value.AddDays(1).StartOfDay; Exit(True); end;
    'yesterday': begin Value := Now; Value.FZone := Z; Value := Value.SubDays(1).StartOfDay; Exit(True); end;
  end;
  if T[1] = '@' then
  begin
    if not TryStrToInt64(Copy(T, 2, MaxInt), Ts) or (Ts < -253402300799) or (Ts > 253402300799) then Exit;
    Value := FromTimestamp(Ts, 'UTC');
    Exit(True);
  end;
  P := PChar(T);
  H := 0; N := 0; Sec := 0; Ms := 0;
  if not Digits(4, Y) or (P^ <> '-') then Exit;
  Inc(P);
  if not Digits(2, M) or (P^ <> '-') then Exit;
  Inc(P);
  if not Digits(2, D) then Exit;
  if (Y < 1) or (M < 1) or (M > 12) or (D < 1) or (D > MonthDays(Y, M)) then Exit;
  if P^ in ['T', 't', ' '] then
  begin
    Inc(P);
    if not Digits(2, H) or (P^ <> ':') then Exit;
    Inc(P);
    if not Digits(2, N) then Exit;
    if P^ = ':' then
    begin
      Inc(P);
      if not Digits(2, Sec) then Exit;
      if P^ in ['.', ','] then
      begin
        Inc(P);
        I := 100;
        if not (P^ in ['0'..'9']) then Exit;
        while P^ in ['0'..'9'] do
        begin
          Ms := Ms + (Ord(P^) - 48) * I;
          I := I div 10;
          Inc(P);
        end;
      end;
    end;
    if (H > 23) or (N > 59) or (Sec > 59) then Exit;
    if P^ = ' ' then Inc(P);
    ZoneText := P;
    if ZoneText <> '' then
      try
        if (ZoneText = 'z') or (ZoneText = 'Z') then Z := nil
        else Z := FindTimezone(ZoneText);
      except
        on ECarbon do Exit;
      end;
  end
  else if P^ <> #0 then Exit;
  Value := Encode(Y, M, D, H, N, Sec, Ms, Z);
  Result := True;
end;

class function Carbon.Parse(const S, Zone: string): Carbon;
begin
  if not TryParse(S, Result, Zone) then
    raise ECarbon.Create('Invalid date: ' + EscapeControls(Copy(S, 1, 40)));
end;

class function Carbon.CreateFromFormat(const Fmt, S, Zone: string): Carbon;
var
  I, Y, M, D, H, N, Sec, V: Integer;
  P: PChar;
  C: Carbon;
  Pm, HasPm, HasTime, HasYear, HasMonth, HasDay: Boolean;
  Ts: Int64;
  Z: TTimezone;

  procedure Bad;
  begin
    raise ECarbon.Create('The date does not match the format ' + Fmt);
  end;

  function Num(Min_, Max_: Integer): Integer;
  var
    K: Integer;
  begin
    Result := 0;
    K := 0;
    while (P^ in ['0'..'9']) and (K < Max_) do
    begin
      Result := Result * 10 + Ord(P^) - 48;
      Inc(P);
      Inc(K);
    end;
    if K < Min_ then Bad;
  end;

begin
  Z := ZoneOr(Zone);
  C := Now;
  C.FZone := Z;
  C.Decode(Y, M, D, H, N, Sec, V);
  HasPm := False; Pm := False; HasTime := False; HasYear := False; HasMonth := False; HasDay := False;
  P := PChar(S);
  I := 1;
  while I <= Length(Fmt) do
  begin
    case Fmt[I] of
      'Y': begin Y := Num(4, 4); HasYear := True; end;
      'y': begin Y := 2000 + Num(2, 2); if Y >= 2070 then Dec(Y, 100); HasYear := True; end;
      'm', 'n': begin M := Num(1, 2); HasMonth := True; end;
      'd', 'j': begin D := Num(1, 2); HasDay := True; end;
      'H', 'G', 'h', 'g', 'i', 's':
        begin
          if not HasTime then begin H := 0; N := 0; Sec := 0; end;
          HasTime := True;
          case Fmt[I] of
            'i': N := Num(2, 2);
            's': Sec := Num(2, 2);
          else
            H := Num(1, 2);
          end;
        end;
      'A', 'a':
        begin
          HasPm := True;
          Pm := UpCase(P^) = 'P';
          if not (UpCase(P^) in ['A', 'P']) or (UpCase((P + 1)^) <> 'M') then Bad;
          Inc(P, 2);
        end;
      'U':
        begin
          Ts := 0;
          V := 0;
          while (P^ in ['0'..'9']) and (V < 12) do
          begin
            Ts := Ts * 10 + Ord(P^) - 48;
            Inc(P);
            Inc(V);
          end;
          if (V = 0) or (P^ <> #0) then Bad;
          Exit(FromTimestamp(Ts, 'UTC'));
        end;
      { ! resets everything to 1970-01-01 00:00:00; | only what the format has not read yet }
      '!', '|':
        begin
          if (Fmt[I] = '!') or not HasYear then Y := 1970;
          if (Fmt[I] = '!') or not HasMonth then M := 1;
          if (Fmt[I] = '!') or not HasDay then D := 1;
          if (Fmt[I] = '!') or not HasTime then begin H := 0; N := 0; Sec := 0; end;
          HasTime := True;
        end;
      '\':
        begin
          Inc(I);
          if (I > Length(Fmt)) or (P^ <> Fmt[I]) then Bad;
          Inc(P);
        end;
    else
      if P^ <> Fmt[I] then Bad;
      Inc(P);
    end;
    Inc(I);
  end;
  if P^ <> #0 then Bad;
  if HasPm then
  begin
    if (H < 1) or (H > 12) then Bad;
    H := H mod 12;
    if Pm then Inc(H, 12);
  end;
  if (M < 1) or (M > 12) or (H > 23) or (N > 59) or (Sec > 59) or (D < 1) then Bad;
  { without a day in the format, today's is used: 'Y-m' with February on the 31st rolls into March; use '!Y-m' }
  if HasDay and (HasMonth or HasYear) and (D > MonthDays(Y, M)) then Bad;
  Result := Encode(Y, M, D, H, N, Sec, 0, Z);
end;

class function Carbon.CreateDate(Y, M, D, H, N, S: Integer; const Zone: string): Carbon;
begin
  Result := Encode(Y, M, D, H, N, S, 0, ZoneOr(Zone));
end;

class function Carbon.FromTimestamp(Unix: Int64; const Zone: string): Carbon;
begin
  Result := FromTimestampMs(Unix * 1000, Zone);
end;

class function Carbon.FromTimestampMs(Ms: Int64; const Zone: string): Carbon;
begin
  Result.FMs := Ms;
  Result.FZone := ZoneOr(Zone);
end;

class function Carbon.FromDateTime(V: TDateTime): Carbon;
begin
  Result := FromLocal(Round((V - 25569) * 86400000), DefaultZone);
end;

class procedure Carbon.SetTestNow(const V: Carbon);
begin
  InterlockedExchange64(FrozenMs, V.FMs);
  Frozen := True;
end;

class procedure Carbon.SetTestNow;
begin
  Frozen := False;
end;

class procedure Carbon.Travel(Seconds: Int64);
begin
  if not Frozen then SetTestNow(Now);
  InterlockedExchangeAdd64(FrozenMs, Seconds * 1000);
end;

class function Carbon.HasTestNow: Boolean;
begin
  Result := Frozen;
end;

function Carbon.AddMonths(N: Integer): Carbon;
var
  Y, M, D, H, Mi, S, Ms: Integer;
begin
  Decode(Y, M, D, H, Mi, S, Ms);
  Result := Encode(Y, M + N, D, H, Mi, S, Ms, FZone);
end;

function Carbon.AddMonthsNoOverflow(N: Integer): Carbon;
var
  Y, M, D, H, Mi, S, Ms: Integer;
  T: Int64;
begin
  Decode(Y, M, D, H, Mi, S, Ms);
  T := Int64(Y) * 12 + M - 1 + N;
  Y := FloorDiv(T, 12);
  M := T - Int64(Y) * 12 + 1;
  Result := Encode(Y, M, Min(D, MonthDays(Y, M)), H, Mi, S, Ms, FZone);
end;

function Carbon.AddYears(N: Integer): Carbon;
begin
  Result := AddMonths(N * 12);
end;

function Carbon.AddDays(N: Integer): Carbon;
begin
  Result := FromLocal(LocalMs + Int64(N) * 86400000, FZone);
end;

function Carbon.AddWeeks(N: Integer): Carbon;
begin
  Result := AddDays(N * 7);
end;

function Carbon.AddMilliseconds(N: Int64): Carbon;
begin
  Result.FMs := FMs + N;
  Result.FZone := FZone;
end;

function Carbon.AddSeconds(N: Int64): Carbon;
begin
  Result := AddMilliseconds(N * 1000);
end;

function Carbon.AddMinutes(N: Integer): Carbon;
begin
  Result := AddMilliseconds(Int64(N) * 60000);
end;

function Carbon.AddHours(N: Integer): Carbon;
begin
  Result := AddMilliseconds(Int64(N) * 3600000);
end;

function Carbon.SubYears(N: Integer): Carbon;
begin
  Result := AddYears(-N);
end;

function Carbon.SubMonths(N: Integer): Carbon;
begin
  Result := AddMonths(-N);
end;

function Carbon.SubWeeks(N: Integer): Carbon;
begin
  Result := AddWeeks(-N);
end;

function Carbon.SubDays(N: Integer): Carbon;
begin
  Result := AddDays(-N);
end;

function Carbon.SubHours(N: Integer): Carbon;
begin
  Result := AddHours(-N);
end;

function Carbon.SubMinutes(N: Integer): Carbon;
begin
  Result := AddMinutes(-N);
end;

function Carbon.SubSeconds(N: Int64): Carbon;
begin
  Result := AddSeconds(-N);
end;

function Carbon.StartOfDay: Carbon;
begin
  Result := FromLocal(FloorDiv(LocalMs, 86400000) * 86400000, FZone);
end;

function Carbon.EndOfDay: Carbon;
begin
  Result := FromLocal(FloorDiv(LocalMs, 86400000) * 86400000 + 86399999, FZone);
end;

function Carbon.StartOfHour: Carbon;
begin
  Result := AddMilliseconds(-(LocalMs - FloorDiv(LocalMs, 3600000) * 3600000));
end;

function Carbon.EndOfHour: Carbon;
begin
  Result := StartOfHour.AddMilliseconds(3599999);
end;

function Carbon.StartOfWeek: Carbon;
begin
  Result := SubDays((DayOfWeek + 6) mod 7).StartOfDay;
end;

function Carbon.EndOfWeek: Carbon;
begin
  Result := StartOfWeek.AddDays(6).EndOfDay;
end;

function Carbon.StartOfMonth: Carbon;
begin
  Result := Encode(Year, Month, 1, 0, 0, 0, 0, FZone);
end;

function Carbon.EndOfMonth: Carbon;
begin
  Result := Encode(Year, Month, DaysInMonth, 23, 59, 59, 999, FZone);
end;

function Carbon.StartOfYear: Carbon;
begin
  Result := Encode(Year, 1, 1, 0, 0, 0, 0, FZone);
end;

function Carbon.EndOfYear: Carbon;
begin
  Result := Encode(Year, 12, 31, 23, 59, 59, 999, FZone);
end;

function Carbon.DiffInMilliseconds(const Other: Carbon): Int64;
begin
  Result := Other.FMs - FMs;
end;

function Carbon.DiffInSeconds(const Other: Carbon): Int64;
begin
  Result := (Other.FMs - FMs) div 1000;
end;

function Carbon.DiffInMinutes(const Other: Carbon): Int64;
begin
  Result := (Other.FMs - FMs) div 60000;
end;

function Carbon.DiffInHours(const Other: Carbon): Int64;
begin
  Result := (Other.FMs - FMs) div 3600000;
end;

function Carbon.DiffInDays(const Other: Carbon): Int64;
var
  O: Carbon;
begin
  { calendar days in the time zone of Self: daylight saving time does not affect the count }
  O := Other;
  O.FZone := FZone;
  Result := (O.LocalMs - LocalMs) div 86400000;
end;

function Carbon.DiffInWeeks(const Other: Carbon): Int64;
begin
  Result := DiffInDays(Other) div 7;
end;

function Carbon.DiffInMonths(const Other: Carbon): Int64;
var
  A, B: Carbon;
  Neg: Boolean;
begin
  A := Self;
  B := Other;
  B.FZone := FZone;
  Neg := B.FMs < A.FMs;
  if Neg then
  begin
    A := B;
    B := Self;
  end;
  Result := (Int64(B.Year) - A.Year) * 12 + B.Month - A.Month;
  while (Result > 0) and (A.AddMonthsNoOverflow(Result).FMs > B.FMs) do Dec(Result);
  if Neg then Result := -Result;
end;

function Carbon.DiffInYears(const Other: Carbon): Int64;
begin
  Result := DiffInMonths(Other) div 12;
end;

function Carbon.Age: Integer;
begin
  Result := DiffInYears(Now);
end;

const
  UnitEn: array[0..6] of TPair = (('second', 'seconds'), ('minute', 'minutes'), ('hour', 'hours'), ('day', 'days'),
    ('week', 'weeks'), ('month', 'months'), ('year', 'years'));
  UnitPt: array[0..6] of TPair = (('segundo', 'segundos'), ('minuto', 'minutos'), ('hora', 'horas'), ('dia', 'dias'),
    ('semana', 'semanas'), ('mês', 'meses'), ('ano', 'anos'));

{ from A to B, already in order }
function HumanSpan(const A, B: Carbon; Pt: Boolean): string;
var
  N: Int64;
  U: Integer;
begin
  U := 6;
  N := A.DiffInYears(B);
  if N = 0 then begin U := 5; N := A.DiffInMonths(B); end;
  if N = 0 then begin U := 4; N := A.DiffInWeeks(B); end;
  if N = 0 then begin U := 3; N := A.DiffInDays(B); end;
  if N = 0 then begin U := 2; N := A.DiffInHours(B); end;
  if N = 0 then begin U := 1; N := A.DiffInMinutes(B); end;
  if N = 0 then begin U := 0; N := A.DiffInSeconds(B); end;
  if Pt then Result := UnitPt[U][Ord(N <> 1)] else Result := UnitEn[U][Ord(N <> 1)];
  Result := IntToStr(N) + ' ' + Result;
end;

class procedure Carbon.SetLocale(const Locale: string);
begin
  CarbonLocale := LocaleOr(Locale, 'en');
end;

function Carbon.DiffForHumans(const Locale: string): string;
var
  N: Carbon;
  Pt: Boolean;
begin
  N := Now;
  N.FZone := FZone;
  Pt := Copy(LocaleOr(Locale, CarbonLocale), 1, 2) = 'pt';
  if FMs <= N.FMs then
    if Pt then Result := 'há ' + HumanSpan(Self, N, True) else Result := HumanSpan(Self, N, False) + ' ago'
  else
    if Pt then Result := 'em ' + HumanSpan(N, Self, True) else Result := HumanSpan(N, Self, False) + ' from now';
end;

function Carbon.DiffForHumans(const Other: Carbon; const Locale: string): string;
var
  Pt: Boolean;
begin
  Pt := Copy(LocaleOr(Locale, CarbonLocale), 1, 2) = 'pt';
  if FMs <= Other.FMs then
  begin
    Result := HumanSpan(Self, Other, Pt);
    if Pt then Result := Result + ' antes' else Result := Result + ' before';
  end
  else
  begin
    Result := HumanSpan(Other, Self, Pt);
    if Pt then Result := Result + ' depois' else Result := Result + ' after';
  end;
end;

function Carbon.IsPast: Boolean;
begin
  Result := FMs < ClockMs;
end;

function Carbon.IsFuture: Boolean;
begin
  Result := FMs > ClockMs;
end;

function Carbon.IsSameDay(const Other: Carbon): Boolean;
var
  O: Carbon;
begin
  O := Other;
  O.FZone := FZone;
  Result := FloorDiv(LocalMs, 86400000) = FloorDiv(O.LocalMs, 86400000);
end;

function Carbon.IsToday: Boolean;
begin
  Result := IsSameDay(Now);
end;

function Carbon.IsWeekend: Boolean;
begin
  Result := DayOfWeek in [0, 6];
end;

function Carbon.IsLeapYear: Boolean;
begin
  Result := LeapYear(Year);
end;

function Carbon.Between(const A, B: Carbon): Boolean;
begin
  if A.FMs <= B.FMs then Result := (FMs >= A.FMs) and (FMs <= B.FMs)
  else Result := (FMs >= B.FMs) and (FMs <= A.FMs);
end;

const
  DayEn: array[0..6] of string = ('Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday');
  DayPt: array[0..6] of string = ('domingo', 'segunda-feira', 'terça-feira', 'quarta-feira', 'quinta-feira',
    'sexta-feira', 'sábado');
  DayPtShort: array[0..6] of string = ('dom', 'seg', 'ter', 'qua', 'qui', 'sex', 'sáb');
  MonthEn: array[1..12] of string = ('January', 'February', 'March', 'April', 'May', 'June', 'July', 'August',
    'September', 'October', 'November', 'December');
  MonthPt: array[1..12] of string = ('janeiro', 'fevereiro', 'março', 'abril', 'maio', 'junho', 'julho', 'agosto',
    'setembro', 'outubro', 'novembro', 'dezembro');

function DoFormat(const C: Carbon; const Fmt: string; Pt: Boolean): string;
var
  Y, M, D, H, N, S, Ms, I, Dow, Doy, Wk, Wy, Off: Integer;
  W: TJsonWriter;

  procedure Two(V: Integer);
  begin
    W.Ch(Chr(48 + V div 10));
    W.Ch(Chr(48 + V mod 10));
  end;

  procedure IsoWeek;
  var
    Thu: Int64;
    M2, D2: Integer;
  begin
    { a week belongs to the year of its Thursday }
    Thu := DaysFromCivil(Y, M, D) - (Dow + 6) mod 7 + 3;
    CivilFromDays(Thu, Wy, M2, D2);
    Wk := (Thu - DaysFromCivil(Wy, 1, 1)) div 7 + 1;
  end;

begin
  C.Decode(Y, M, D, H, N, S, Ms);
  Dow := C.DayOfWeek;
  Off := C.UtcOffset * 60;
  InitWriter(W, Length(Fmt) * 3 + 16);
  I := 1;
  while I <= Length(Fmt) do
  begin
    case Fmt[I] of
      'Y': begin if Y < 1000 then W.Add(StringOfChar('0', 4 - Length(IntToStr(Y)))); W.Int(Y); end;
      'y': Two(Y mod 100);
      'm': Two(M);
      'n': W.Int(M);
      'd': Two(D);
      'j': W.Int(D);
      'H': Two(H);
      'G': W.Int(H);
      'h': Two((H + 11) mod 12 + 1);
      'g': W.Int((H + 11) mod 12 + 1);
      'i': Two(N);
      's': Two(S);
      'v': begin W.Ch(Chr(48 + Ms div 100)); Two(Ms mod 100); end;
      'u': begin W.Ch(Chr(48 + Ms div 100)); Two(Ms mod 100); W.Add('000'); end;
      'A': if H < 12 then W.Add('AM') else W.Add('PM');
      'a': if H < 12 then W.Add('am') else W.Add('pm');
      'D': if Pt then W.Add(DayPtShort[Dow]) else W.Add(Copy(DayEn[Dow], 1, 3));
      'l': if Pt then W.Add(DayPt[Dow]) else W.Add(DayEn[Dow]);
      'w': W.Int(Dow);
      'N': W.Int((Dow + 6) mod 7 + 1);
      'z':
        begin
          Doy := DaysFromCivil(Y, M, D) - DaysFromCivil(Y, 1, 1);
          W.Int(Doy);
        end;
      'W': begin IsoWeek; Two(Wk); end;
      'o': begin IsoWeek; W.Int(Wy); end;
      't': W.Int(MonthDays(Y, M));
      'L': W.Int(Ord(LeapYear(Y)));
      'F': if Pt then W.Add(MonthPt[M]) else W.Add(MonthEn[M]);
      'M': if Pt then W.Add(Copy(MonthPt[M], 1, 3)) else W.Add(Copy(MonthEn[M], 1, 3));
      'S':
        case D of
          1, 21, 31: W.Add('st');
          2, 22: W.Add('nd');
          3, 23: W.Add('rd');
        else
          W.Add('th');
        end;
      'e': W.Add(C.TimezoneName);
      'T': W.Add(C.FZone.Abbreviation(C.Timestamp));
      'I': W.Int(Ord(C.FZone.IsDst(C.Timestamp)));
      'P': W.Add(OffsetText(Off, True));
      'p': if Off = 0 then W.Ch('Z') else W.Add(OffsetText(Off, True));
      'O': W.Add(OffsetText(Off, False));
      'Z': W.Int(Off);
      'U': W.Int(C.Timestamp);
      'c': W.Add(DoFormat(C, 'Y-m-d\TH:i:sP', False));
      'r': W.Add(DoFormat(C, 'D, d M Y H:i:s O', False));
      '\':
        begin
          Inc(I);
          if I <= Length(Fmt) then W.Ch(Fmt[I]);
        end;
    else
      W.Ch(Fmt[I]);
    end;
    Inc(I);
  end;
  Result := W.Done;
end;

function Carbon.Format(const Fmt: string): string;
begin
  Result := DoFormat(Self, Fmt, False);
end;

function Carbon.TranslatedFormat(const Fmt, Locale: string): string;
begin
  Result := DoFormat(Self, Fmt, Copy(LocaleOr(Locale, CarbonLocale), 1, 2) = 'pt');
end;

function Carbon.ToIso8601: string;
begin
  Result := Format('Y-m-d\TH:i:sP');
end;

function Carbon.ToJson: string;
begin
  Result := Utc.Format('Y-m-d\TH:i:s.u\Z');
end;

function Carbon.ToDateTimeString: string;
begin
  Result := Format('Y-m-d H:i:s');
end;

function Carbon.ToDateString: string;
begin
  Result := Format('Y-m-d');
end;

function Carbon.ToTimeString: string;
begin
  Result := Format('H:i:s');
end;

function Carbon.ToRfc7231: string;
begin
  Result := Utc.Format('D, d M Y H:i:s \G\M\T');
end;

function Carbon.ToDateTime: TDateTime;
begin
  Result := LocalMs / 86400000 + 25569;
end;

function Carbon.Timestamp: Int64;
begin
  Result := FloorDiv(FMs, 1000);
end;

function Carbon.TimestampMs: Int64;
begin
  Result := FMs;
end;

function Carbon.Timezone(const Name: string): Carbon;
begin
  Result.FMs := FMs;
  Result.FZone := FindTimezone(Name);
end;

function Carbon.Utc: Carbon;
begin
  Result.FMs := FMs;
  Result.FZone := nil;
end;

function Carbon.TimezoneName: string;
begin
  if FZone = nil then Result := 'UTC' else Result := FZone.FName;
end;

function Carbon.UtcOffset: Integer;
begin
  Result := FZone.OffsetAt(Timestamp) div 60;
end;

function Carbon.Year: Integer;
var
  M, D, H, N, S, Ms: Integer;
begin
  Decode(Result, M, D, H, N, S, Ms);
end;

function Carbon.Month: Integer;
var
  Y, D, H, N, S, Ms: Integer;
begin
  Decode(Y, Result, D, H, N, S, Ms);
end;

function Carbon.Day: Integer;
var
  Y, M, H, N, S, Ms: Integer;
begin
  Decode(Y, M, Result, H, N, S, Ms);
end;

function Carbon.Hour: Integer;
var
  Y, M, D, N, S, Ms: Integer;
begin
  Decode(Y, M, D, Result, N, S, Ms);
end;

function Carbon.Minute: Integer;
var
  Y, M, D, H, S, Ms: Integer;
begin
  Decode(Y, M, D, H, Result, S, Ms);
end;

function Carbon.Second: Integer;
var
  Y, M, D, H, N, Ms: Integer;
begin
  Decode(Y, M, D, H, N, Result, Ms);
end;

function Carbon.DayOfWeek: Integer;
begin
  Result := (FloorDiv(LocalMs, 86400000) + 4) mod 7;
  if Result < 0 then Inc(Result, 7);
end;

function Carbon.DayOfYear: Integer;
begin
  Result := FloorDiv(LocalMs, 86400000) - DaysFromCivil(Year, 1, 1) + 1;
end;

function Carbon.DaysInMonth: Integer;
begin
  Result := MonthDays(Year, Month);
end;

class operator Carbon.:= (V: TDateTime): Carbon;
begin
  Result := FromDateTime(V);
end;

class operator Carbon.:= (const V: Carbon): TDateTime;
begin
  Result := V.ToDateTime;
end;

class operator Carbon.:= (const V: Carbon): TJsonValue;
begin
  Result := V.ToDateTime;
end;

class operator Carbon.:= (const V: Carbon): TDbValue;
var
  D: TDateTime;
begin
  D := V;
  Result := D;
end;

class operator Carbon.= (const A, B: Carbon): Boolean;
begin
  Result := A.FMs = B.FMs;
end;

class operator Carbon.<> (const A, B: Carbon): Boolean;
begin
  Result := A.FMs <> B.FMs;
end;

class operator Carbon.< (const A, B: Carbon): Boolean;
begin
  Result := A.FMs < B.FMs;
end;

class operator Carbon.> (const A, B: Carbon): Boolean;
begin
  Result := A.FMs > B.FMs;
end;

class operator Carbon.<= (const A, B: Carbon): Boolean;
begin
  Result := A.FMs <= B.FMs;
end;

class operator Carbon.>= (const A, B: Carbon): Boolean;
begin
  Result := A.FMs >= B.FMs;
end;

procedure FreeZones;
var
  I: Integer;
begin
  for I := 0 to High(Zones) do Zones[I].Free;
  Zones := nil;
  for I := Low(OffsetZones) to High(OffsetZones) do OffsetZones[I].Free;
end;

initialization
  InitCriticalSection(ZoneLock);
  InitCriticalSection(IdLock);
  BuildLatin;

finalization
  FreeZones;
  DoneCriticalSection(ZoneLock);
  DoneCriticalSection(IdLock);

end.
