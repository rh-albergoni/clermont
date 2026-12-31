{ Str: text helpers. In an app, use Clermont.Support, which brings this one }
unit Clermont.Support.Str;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils, Clermont.Json;

type
  { Str::slug() -> Str.Slug(). `is` and `repeat` are reserved: Str.Matches and Str.Times }
  Str = class
  public
    class function After(const Date, Search: string): string; static;
    class function AfterLast(const Text, Search: string): string; static;
    class function Before(const Date, Search: string): string; static;
    class function BeforeLast(const Text, Search: string): string; static;
    class function Between(const Text, FromS, ToS: string): string; static;
    class function BetweenFirst(const Text, FromS, ToS: string): string; static;
    class function Contains(const Text, Needle: string; IgnoreCase: Boolean = False): Boolean; static; overload;
    class function Contains(const Text: string; const Needles: array of string; IgnoreCase: Boolean = False): Boolean; static; overload;
    class function ContainsAll(const Text: string; const Needles: array of string; IgnoreCase: Boolean = False): Boolean; static;
    class function StartsWith(const Text, Needle: string): Boolean; static; overload;
    class function StartsWith(const Text: string; const Needles: array of string): Boolean; static; overload;
    class function EndsWith(const Text, Needle: string): Boolean; static; overload;
    class function EndsWith(const Text: string; const Needles: array of string): Boolean; static; overload;
    { ensures exactly one Cap at the end / one Prefix at the start }
    class function Finish(const Text, Cap: string): string; static;
    class function Start(const Text, Prefix: string): string; static;
    class function ChopStart(const Text, Needle: string): string; static;
    class function ChopEnd(const Text, Needle: string): string; static;

    { without accents; anything with no equivalent is dropped }
    class function Ascii(const Text: string): string; static;
    class function Slug(const Text: string; const Separator: string = '-'): string; static;
    class function Snake(const Text: string; const Delimiter: string = '_'): string; static;
    class function Kebab(const Text: string): string; static;
    class function Studly(const Text: string): string; static;
    class function Camel(const Text: string): string; static;
    class function Title(const Text: string): string; static;
    class function Headline(const Text: string): string; static;
    class function Upper(const Text: string): string; static;
    class function Lower(const Text: string): string; static;
    class function Ucfirst(const Text: string): string; static;
    class function Lcfirst(const Text: string): string; static;

    { count characters, not bytes }
    class function Length(const Text: string): Integer; static;
    { From is 0-based; negative counts from the end }
    class function Substr(const Text: string; From: Integer; Len: Integer = MaxInt): string; static;
    class function Limit(const Text: string; Max: Integer = 100; const Ending: string = '...'): string; static;
    class function Words(const Text: string; Count: Integer = 100; const Ending: string = '...'): string; static;
    class function WordCount(const Text: string): Integer; static;
    class function Mask(const Text, MaskChar: string; Index: Integer; Len: Integer = MaxInt): string; static;
    class function PadLeft(const Text: string; Len: Integer; const Pad: string = ' '): string; static;
    class function PadRight(const Text: string; Len: Integer; const Pad: string = ' '): string; static;
    class function PadBoth(const Text: string; Len: Integer; const Pad: string = ' '): string; static;
    class function Reverse(const Text: string): string; static;
    class function Squish(const Text: string): string; static;
    class function Deduplicate(const Text: string; const Ch: string = ' '): string; static;
    class function Times(const Text: string; Count: Integer): string; static;
    class function Replace(const Search, ReplaceBy, Text: string): string; static;
    class function ReplaceFirst(const Search, ReplaceBy, Text: string): string; static;
    class function ReplaceLast(const Search, ReplaceBy, Text: string): string; static;
    class function Remove(const Search, Text: string): string; static;
    { text that goes inside HTML (emails) }
    class function EscapeHtml(const Text: string): string; static;

    { Str::is: * matches anything }
    class function Matches(const Pattern, Text: string): Boolean; static; overload;
    class function Matches(const Patterns: array of string; const Text: string): Boolean; static; overload;
    class function IsAscii(const Text: string): Boolean; static;
    class function IsJson(const Text: string): Boolean; static;
    class function IsUuid(const Text: string): Boolean; static;
    class function IsUlid(const Text: string): Boolean; static;
    class function IsUrl(const Text: string): Boolean; static;

    { cryptographic generator: suitable for tokens and passwords }
    class function Random(Len: Integer = 16): string; static;
    class function Password(Len: Integer = 32; Symbols: Boolean = True): string; static;
    class function Uuid: string; static;
    { sortable by time, increasing within the process }
    class function Uuid7: string; static;
    class function OrderedUuid: string; static;
    class function Ulid: string; static;

    class function ToBase64(const Text: string): string; static;
    { '' if invalid }
    class function FromBase64(const Text: string): string; static;

    { language of Plural/Singular: 'en' (default) or 'pt'. Call at boot }
    class procedure UseLanguage(const Lang: string); static;
    class function Plural(const Word: string; Count: Integer = 2): string; static; overload;
    class function Plural(const Word, Lang: string): string; static; overload;
    class function Singular(const Word: string): string; static; overload;
    class function Singular(const Word, Lang: string): string; static; overload;
  end;

implementation

uses
  Math, mormot.core.base, mormot.core.buffers, mormot.crypt.core, Clermont.Scope, Clermont.Support.Base;

var
  PluralLang: string = 'en';
  IdLock: TRTLCriticalSection;
  LastUuidMs, LastUlidMs: Int64;
  LastUuidSeq: Integer;
  LastUlid: array[0..9] of Byte;

{ ---------- Str ---------- }

class function Str.After(const Date, Search: string): string;
var
  Position: Integer;
begin
  Position := 0;
  if Search <> '' then Position := Pos(Search, Date);
  if Position = 0 then Result := Date else Result := Copy(Date, Position + System.Length(Search), MaxInt);
end;

class function Str.AfterLast(const Text, Search: string): string;
var
  Position: Integer;
begin
  Position := 0;
  if Search <> '' then Position := LastPos(Search, Text);
  if Position = 0 then Result := Text else Result := Copy(Text, Position + System.Length(Search), MaxInt);
end;

class function Str.Before(const Date, Search: string): string;
var
  Position: Integer;
begin
  Position := 0;
  if Search <> '' then Position := Pos(Search, Date);
  if Position = 0 then Result := Date else Result := Copy(Date, 1, Position - 1);
end;

class function Str.BeforeLast(const Text, Search: string): string;
var
  Position: Integer;
begin
  Position := 0;
  if Search <> '' then Position := LastPos(Search, Text);
  if Position = 0 then Result := Text else Result := Copy(Text, 1, Position - 1);
end;

class function Str.Between(const Text, FromS, ToS: string): string;
begin
  if (FromS = '') or (ToS = '') then Exit(Text);
  Result := BeforeLast(After(Text, FromS), ToS);
end;

class function Str.BetweenFirst(const Text, FromS, ToS: string): string;
begin
  if (FromS = '') or (ToS = '') then Exit(Text);
  Result := Before(After(Text, FromS), ToS);
end;

class function Str.Contains(const Text, Needle: string; IgnoreCase: Boolean): Boolean;
begin
  if Needle = '' then Exit(False);
  if IgnoreCase then Result := Pos(Lower(Needle), Lower(Text)) > 0
  else Result := Pos(Needle, Text) > 0;
end;

class function Str.Contains(const Text: string; const Needles: array of string; IgnoreCase: Boolean): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Needles) do
    if Contains(Text, Needles[I], IgnoreCase) then Exit(True);
  Result := False;
end;

class function Str.ContainsAll(const Text: string; const Needles: array of string; IgnoreCase: Boolean): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Needles) do
    if not Contains(Text, Needles[I], IgnoreCase) then Exit(False);
  Result := True;
end;

class function Str.StartsWith(const Text, Needle: string): Boolean;
begin
  Result := (Needle <> '') and (System.Length(Text) >= System.Length(Needle)) and
    CompareMem(PChar(Text), PChar(Needle), System.Length(Needle));
end;

class function Str.StartsWith(const Text: string; const Needles: array of string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Needles) do
    if StartsWith(Text, Needles[I]) then Exit(True);
  Result := False;
end;

class function Str.EndsWith(const Text, Needle: string): Boolean;
begin
  Result := (Needle <> '') and (System.Length(Text) >= System.Length(Needle)) and
    CompareMem(PChar(Text) + System.Length(Text) - System.Length(Needle), PChar(Needle), System.Length(Needle));
end;

class function Str.EndsWith(const Text: string; const Needles: array of string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Needles) do
    if EndsWith(Text, Needles[I]) then Exit(True);
  Result := False;
end;

class function Str.Finish(const Text, Cap: string): string;
begin
  Result := Text;
  while EndsWith(Result, Cap) do SetLength(Result, System.Length(Result) - System.Length(Cap));
  Result := Result + Cap;
end;

class function Str.Start(const Text, Prefix: string): string;
begin
  Result := Text;
  while StartsWith(Result, Prefix) do Delete(Result, 1, System.Length(Prefix));
  Result := Prefix + Result;
end;

class function Str.ChopStart(const Text, Needle: string): string;
begin
  if StartsWith(Text, Needle) then Result := Copy(Text, System.Length(Needle) + 1, MaxInt) else Result := Text;
end;

class function Str.ChopEnd(const Text, Needle: string): string;
begin
  if EndsWith(Text, Needle) then Result := Copy(Text, 1, System.Length(Text) - System.Length(Needle)) else Result := Text;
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
  Cursor: PChar;
begin
  Cursor := LatinMap;
  for I := Low(Latin) to High(Latin) do
  begin
    Latin[I] := '';
    while Cursor^ <> ' ' do
    begin
      Latin[I] := Latin[I] + Cursor^;
      Inc(Cursor);
    end;
    Inc(Cursor);
  end;
end;

class function Str.Ascii(const Text: string): string;
var
  Cursor, Stop: PChar;
  Writer: TJsonWriter;
  Code: Cardinal;
begin
  if IsAscii(Text) then Exit(Text);
  Cursor := PChar(Text);
  Stop := Cursor + System.Length(Text);
  InitWriter(Writer, System.Length(Text));
  while Cursor < Stop do
  begin
    Code := NextCp(Cursor, Stop);
    case Code of
      0..127: Writer.Ch(Chr(Code));
      $C0..$17F: Writer.Add(Latin[Code]);
      $A0, $2002..$200A, $202F, $3000: Writer.Ch(' ');
      $AA: Writer.Ch('a');
      $BA: Writer.Ch('o');
      $B9: Writer.Ch('1');
      $B2: Writer.Ch('2');
      $B3: Writer.Ch('3');
      $AB, $BB, $201C..$201F: Writer.Ch('"');
      $2018..$201B: Writer.Ch('''');
      $2010..$2015, $2212: Writer.Ch('-');
      $2026: Writer.Add('...');
      $20AC: Writer.Add('EUR');
      $A3: Writer.Add('GBP');
    end;
  end;
  Result := Writer.Done;
end;

class function Str.Slug(const Text, Separator: string): string;
var
  Part, Flip: string;
  I: Integer;
  Gap: Boolean;
  Sep: Char;
begin
  Sep := #0;
  if Separator <> '' then Sep := Separator[1];
  if Separator = '_' then Flip := '-' else Flip := '_';
  Part := StringReplace(Ascii(Text), Flip, Separator, [rfReplaceAll]);
  Part := LowerCase(StringReplace(Part, '@', Separator + 'at' + Separator, [rfReplaceAll]));
  Result := '';
  Gap := False;
  for I := 1 to System.Length(Part) do
    if Part[I] in ['a'..'z', '0'..'9'] then
    begin
      if Gap and (Result <> '') then Result := Result + Separator;
      Gap := False;
      Result := Result + Part[I];
    end
    else if (Part[I] <= ' ') or (Part[I] = Sep) then
      Gap := True;
end;

class function Str.Snake(const Text, Delimiter: string): string;
var
  Cursor, Stop, Scan: PChar;
  Writer: TJsonWriter;
  Code: Cardinal;
  AllLower, WordStart, First: Boolean;
  I: Integer;
begin
  AllLower := Text <> '';
  for I := 1 to System.Length(Text) do
    if not (Text[I] in ['a'..'z']) then AllLower := False;
  if AllLower or (Text = '') then Exit(Text);
  { ucwords without spaces and a separator before each uppercase letter }
  Cursor := PChar(Text);
  Stop := Cursor + System.Length(Text);
  InitWriter(Writer, System.Length(Text) * 2);
  WordStart := True;
  First := True;
  while Cursor < Stop do
  begin
    Scan := Cursor;
    Code := NextCp(Cursor, Stop);
    if IsSpaceCp(Code) then
    begin
      WordStart := True;
      Continue;
    end;
    if WordStart then Code := UpCp(Code);
    WordStart := False;
    if (Code <> $FFFD) and (LowCp(Code) <> Code) then
    begin
      if not First then Writer.Add(Delimiter);
      PutCp(Writer, LowCp(Code));
    end
    else if Code = $FFFD then Writer.Raw(Scan, Cursor - Scan)
    else PutCp(Writer, Code);
    First := False;
  end;
  Result := Writer.Done;
end;

class function Str.Kebab(const Text: string): string;
begin
  Result := Snake(Text, '-');
end;

class function Str.Studly(const Text: string): string;
var
  Cursor, Stop: PChar;
  Writer: TJsonWriter;
  Code: Cardinal;
  Up: Boolean;
begin
  Cursor := PChar(Text);
  Stop := Cursor + System.Length(Text);
  InitWriter(Writer, System.Length(Text));
  Up := True;
  while Cursor < Stop do
  begin
    Code := NextCp(Cursor, Stop);
    if IsSpaceCp(Code) or (Code = Ord('-')) or (Code = Ord('_')) then
    begin
      Up := True;
      Continue;
    end;
    if Up then Code := UpCp(Code);
    Up := False;
    PutCp(Writer, Code);
  end;
  Result := Writer.Done;
end;

class function Str.Camel(const Text: string): string;
begin
  Result := Lcfirst(Studly(Text));
end;

class function Str.Title(const Text: string): string;
var
  Cursor, Stop: PChar;
  Writer: TJsonWriter;
  Code: Cardinal;
  Inside: Boolean;
begin
  Cursor := PChar(Text);
  Stop := Cursor + System.Length(Text);
  InitWriter(Writer, System.Length(Text));
  Inside := False;
  while Cursor < Stop do
  begin
    Code := NextCp(Cursor, Stop);
    if Inside then PutCp(Writer, LowCp(Code)) else PutCp(Writer, UpCp(Code));
    Inside := IsLetterCp(Code) or (Inside and ((Code in [Ord(''''), Ord('.'), Ord(':'), $B7]) or (Code = $2019)));
  end;
  Result := Writer.Done;
end;

class function Str.Headline(const Text: string): string;
var
  Part: string;
begin
  if Pos(' ', Text) > 0 then Part := Text else Part := Snake(Studly(Text), ' ');
  Part := StringReplace(StringReplace(Part, '_', ' ', [rfReplaceAll]), '-', ' ', [rfReplaceAll]);
  Result := Title(Squish(Part));
end;

class function Str.Upper(const Text: string): string;
begin
  Result := MapCase(Text, True);
end;

class function Str.Lower(const Text: string): string;
begin
  Result := MapCase(Text, False);
end;

class function Str.Ucfirst(const Text: string): string;
begin
  Result := Upper(Substr(Text, 0, 1)) + Substr(Text, 1);
end;

class function Str.Lcfirst(const Text: string): string;
begin
  Result := Lower(Substr(Text, 0, 1)) + Substr(Text, 1);
end;

class function Str.Length(const Text: string): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 1 to System.Length(Text) do
    if Ord(Text[I]) and $C0 <> $80 then Inc(Result);
end;

{ byte position (1..) of character Index (0..); System.Length + 1 if past the end }
function ByteIndex(const Text: string; Index: Integer; From: Integer = 1): Integer;
begin
  Result := From;
  while (Index > 0) and (Result <= System.Length(Text)) do
  begin
    Inc(Result);
    while (Result <= System.Length(Text)) and (Ord(Text[Result]) and $C0 = $80) do Inc(Result);
    Dec(Index);
  end;
end;

class function Str.Substr(const Text: string; From, Len: Integer): string;
var
  Total, Left, Right: Integer;
begin
  if (From < 0) or (Len < 0) then
  begin
    Total := Length(Text);
    if From < 0 then From := Max(0, Total + From);
    if Len < 0 then Len := Total - From + Len;
  end;
  if Len <= 0 then Exit('');
  Left := ByteIndex(Text, From);
  Right := ByteIndex(Text, Len, Left);
  Result := Copy(Text, Left, Right - Left);
end;

class function Str.Limit(const Text: string; Max: Integer; const Ending: string): string;
begin
  if (System.Length(Text) <= Max) or (Length(Text) <= Max) then Exit(Text);
  Result := TrimRight(Substr(Text, 0, Max)) + Ending;
end;

class function Str.Words(const Text: string; Count: Integer; const Ending: string): string;
var
  Index: Integer;
begin
  Index := 1;
  while Index <= System.Length(Text) do
  begin
    while (Index <= System.Length(Text)) and (Text[Index] <= ' ') do Inc(Index);
    if Index > System.Length(Text) then Break;
    if Count = 0 then Exit(TrimRight(Copy(Text, 1, Index - 1)) + Ending);
    while (Index <= System.Length(Text)) and (Text[Index] > ' ') do Inc(Index);
    Dec(Count);
  end;
  Result := Text;
end;

class function Str.WordCount(const Text: string): Integer;
var
  I: Integer;
  Inside: Boolean;
begin
  Result := 0;
  Inside := False;
  for I := 1 to System.Length(Text) do
    if Text[I] <= ' ' then Inside := False
    else if not Inside then
    begin
      Inside := True;
      Inc(Result);
    end;
end;

class function Str.Mask(const Text, MaskChar: string; Index, Len: Integer): string;
var
  Total, Count: Integer;
begin
  if MaskChar = '' then Exit(Text);
  Total := Length(Text);
  if Index < 0 then Index := Max(0, Total + Index);
  if Index >= Total then Exit(Text);
  if Len < 0 then Count := Total - Index + Len
  else Count := Min(Len, Total - Index);
  if Count <= 0 then Exit(Text);
  Result := Substr(Text, 0, Index) + Times(Substr(MaskChar, 0, 1), Count) + Substr(Text, Index + Count);
end;

class function Str.PadLeft(const Text: string; Len: Integer; const Pad: string): string;
var
  Count: Integer;
begin
  Count := Len - Length(Text);
  if (Count <= 0) or (Pad = '') then Exit(Text);
  Result := Substr(Times(Pad, Count div Length(Pad) + 1), 0, Count) + Text;
end;

class function Str.PadRight(const Text: string; Len: Integer; const Pad: string): string;
var
  Count: Integer;
begin
  Count := Len - Length(Text);
  if (Count <= 0) or (Pad = '') then Exit(Text);
  Result := Text + Substr(Times(Pad, Count div Length(Pad) + 1), 0, Count);
end;

class function Str.PadBoth(const Text: string; Len: Integer; const Pad: string): string;
var
  Count: Integer;
begin
  Count := Len - Length(Text);
  if Count <= 0 then Exit(Text);
  Result := PadRight(PadLeft(Text, Length(Text) + Count div 2, Pad), Len, Pad);
end;

class function Str.Reverse(const Text: string): string;
var
  Index, Size, Days: Integer;
begin
  Result := '';
  SetLength(Result, System.Length(Text));
  Size := System.Length(Text);
  Days := 1;
  while Size > 0 do
  begin
    Index := Size;
    while (Index > 1) and (Ord(Text[Index]) and $C0 = $80) do Dec(Index);
    Move(Text[Index], Result[Days], Size - Index + 1);
    Inc(Days, Size - Index + 1);
    Size := Index - 1;
  end;
end;

class function Str.Squish(const Text: string): string;
var
  Cursor, Stop, Scan: PChar;
  Writer: TJsonWriter;
  Gap: Boolean;
  Code: Cardinal;
begin
  Cursor := PChar(Text);
  Stop := Cursor + System.Length(Text);
  InitWriter(Writer, System.Length(Text));
  Gap := False;
  while Cursor < Stop do
  begin
    Scan := Cursor;
    Code := NextCp(Cursor, Stop);
    if IsSpaceCp(Code) then
    begin
      Gap := True;
      Continue;
    end;
    if Gap and (Writer.Len > 0) then Writer.Ch(' ');
    Gap := False;
    Writer.Raw(Scan, Cursor - Scan);
  end;
  Result := Writer.Done;
end;

class function Str.Deduplicate(const Text, Ch: string): string;
begin
  Result := Text;
  if Ch = '' then Exit;
  while Pos(Ch + Ch, Result) > 0 do
    Result := StringReplace(Result, Ch + Ch, Ch, [rfReplaceAll]);
end;

class function Str.Times(const Text: string; Count: Integer): string;
var
  I: Integer;
begin
  Result := '';
  if (Count <= 0) or (Text = '') then Exit;
  SetLength(Result, System.Length(Text) * Count);
  for I := 0 to Count - 1 do Move(Text[1], Result[I * System.Length(Text) + 1], System.Length(Text));
end;

class function Str.Replace(const Search, ReplaceBy, Text: string): string;
begin
  if Search = '' then Exit(Text);
  Result := StringReplace(Text, Search, ReplaceBy, [rfReplaceAll]);
end;

class function Str.ReplaceFirst(const Search, ReplaceBy, Text: string): string;
var
  Position: Integer;
begin
  Position := 0;
  if Search <> '' then Position := Pos(Search, Text);
  if Position = 0 then Exit(Text);
  Result := Copy(Text, 1, Position - 1) + ReplaceBy + Copy(Text, Position + System.Length(Search), MaxInt);
end;

class function Str.ReplaceLast(const Search, ReplaceBy, Text: string): string;
var
  Position: Integer;
begin
  Position := 0;
  if Search <> '' then Position := LastPos(Search, Text);
  if Position = 0 then Exit(Text);
  Result := Copy(Text, 1, Position - 1) + ReplaceBy + Copy(Text, Position + System.Length(Search), MaxInt);
end;

class function Str.Remove(const Search, Text: string): string;
begin
  Result := Replace(Search, '', Text);
end;

class function Str.EscapeHtml(const Text: string): string;
var
  Character: Char;
begin
  Result := '';
  for Character in Text do
    case Character of
      '&': Result := Result + '&amp;';
      '<': Result := Result + '&lt;';
      '>': Result := Result + '&gt;';
      '"': Result := Result + '&quot;';
      '''': Result := Result + '&#39;';
    else
      Result := Result + Character;
    end;
end;

class function Str.Matches(const Pattern, Text: string): Boolean;
var
  Position, Ticks, Star, Mark: Integer;
begin
  { greedy matching without recursion: does not blow up with many asterisks }
  Position := 1; Ticks := 1; Star := 0; Mark := 0;
  while Ticks <= System.Length(Text) do
    if (Position <= System.Length(Pattern)) and (Pattern[Position] = '*') then
    begin
      Star := Position;
      Mark := Ticks;
      Inc(Position);
    end
    else if (Position <= System.Length(Pattern)) and (Pattern[Position] = Text[Ticks]) then
    begin
      Inc(Position);
      Inc(Ticks);
    end
    else if Star > 0 then
    begin
      Position := Star + 1;
      Inc(Mark);
      Ticks := Mark;
    end
    else
      Exit(False);
  while (Position <= System.Length(Pattern)) and (Pattern[Position] = '*') do Inc(Position);
  Result := Position > System.Length(Pattern);
end;

class function Str.Matches(const Patterns: array of string; const Text: string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Patterns) do
    if Matches(Patterns[I], Text) then Exit(True);
  Result := False;
end;

class function Str.IsAscii(const Text: string): Boolean;
var
  I: Integer;
begin
  for I := 1 to System.Length(Text) do
    if Text[I] > #127 then Exit(False);
  Result := True;
end;

class function Str.IsJson(const Text: string): Boolean;
begin
  if Text = '' then Exit(False);
  BeginScope;
  try
    try
      ParseJson(Text);
      Result := True;
    except
      on EJson do Result := False;
    end;
  finally
    EndScope;
  end;
end;

class function Str.IsUuid(const Text: string): Boolean;
var
  I: Integer;
begin
  if System.Length(Text) <> 36 then Exit(False);
  for I := 1 to 36 do
    if I in [9, 14, 19, 24] then
    begin
      if Text[I] <> '-' then Exit(False);
    end
    else if not (Text[I] in ['0'..'9', 'a'..'f', 'A'..'F']) then Exit(False);
  Result := True;
end;

class function Str.IsUlid(const Text: string): Boolean;
var
  I: Integer;
begin
  if (System.Length(Text) <> 26) or not (Text[1] in ['0'..'7']) then Exit(False);
  for I := 1 to 26 do
    if not (UpCase(Text[I]) in ['0'..'9', 'A'..'H', 'J', 'K', 'M', 'N', 'P'..'T', 'V'..'Z']) then Exit(False);
  Result := True;
end;

class function Str.IsUrl(const Text: string): Boolean;
var
  Host: string;
  I: Integer;
begin
  Result := False;
  if StartsWith(LowerCase(Copy(Text, 1, 8)), 'https://') then Host := Copy(Text, 9, MaxInt)
  else if StartsWith(LowerCase(Copy(Text, 1, 7)), 'http://') then Host := Copy(Text, 8, MaxInt)
  else Exit;
  for I := 1 to System.Length(Text) do
    if Text[I] in [#0..' ', '"', '<', '>', '\', '`', #127] then Exit;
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
  Buffer: array[0..63] of Byte;
  I, Count: Integer;
begin
  Result := '';
  if Len <= 0 then Exit;
  SetLength(Result, Len);
  Count := 0;
  while Count < Len do
  begin
    TAesPrng.Main.FillRandom(@Buffer, SizeOf(Buffer));
    for I := 0 to High(Buffer) do
      { discards 248..255 to avoid favoring some letters }
      if (Buffer[I] < 248) and (Count < Len) then
      begin
        Inc(Count);
        Result[Count] := Chars[Buffer[I] mod 62];
      end;
  end;
  mormot.core.base.FillZero(Buffer, SizeOf(Buffer));
end;

class function Str.Password(Len: Integer; Symbols: Boolean): string;
const
  Sym: array[0..23] of Char = '~!#$%^&*()-_.,<>?/\{}[]|';
var
  I, Up, Low, Dig, Sy: Integer;
  Code: Byte;
begin
  if Len < 4 then Len := 4;
  { draws again until every kind is present }
  repeat
    Result := Random(Len);
    if Symbols then
      for I := 1 to Len do
      begin
        TAesPrng.Main.FillRandom(@Code, 1);
        if Code < 72 then Result[I] := Sym[Code mod 24];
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

function UuidText(const Bytes: array of Byte): string;
const
  Hex: array[0..15] of Char = '0123456789abcdef';
var
  I, Days: Integer;
begin
  Result := '';
  SetLength(Result, 36);
  Days := 1;
  for I := 0 to 15 do
  begin
    if I in [4, 6, 8, 10] then
    begin
      Result[Days] := '-';
      Inc(Days);
    end;
    Result[Days] := Hex[Bytes[I] shr 4];
    Result[Days + 1] := Hex[Bytes[I] and 15];
    Inc(Days, 2);
  end;
end;

class function Str.Uuid: string;
var
  Buffer: array[0..15] of Byte;
begin
  TAesPrng.Main.FillRandom(@Buffer, SizeOf(Buffer));
  Buffer[6] := Buffer[6] and $0F or $40;
  Buffer[8] := Buffer[8] and $3F or $80;
  Result := UuidText(Buffer);
end;

class function Str.Uuid7: string;
var
  Buffer: array[0..15] of Byte;
  Ms: Int64;
  Seq: Integer;
begin
  TAesPrng.Main.FillRandom(@Buffer, SizeOf(Buffer));
  Ms := ClockMs;
  EnterCriticalSection(IdLock);
  { same ms (or the clock went back): keeps counting from the last one }
  if (Ms > LastUuidMs) or (LastUuidMs - Ms > 10000) then
  begin
    LastUuidMs := Ms;
    LastUuidSeq := (Buffer[6] and 7) shl 8 or Buffer[7];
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
  Buffer[0] := Byte(Ms shr 40); Buffer[1] := Byte(Ms shr 32); Buffer[2] := Byte(Ms shr 24);
  Buffer[3] := Byte(Ms shr 16); Buffer[4] := Byte(Ms shr 8); Buffer[5] := Byte(Ms);
  Buffer[6] := $70 or (Seq shr 8);
  Buffer[7] := Byte(Seq);
  Buffer[8] := Buffer[8] and $3F or $80;
  Result := UuidText(Buffer);
end;

class function Str.OrderedUuid: string;
begin
  Result := Uuid7;
end;

class function Str.Ulid: string;
const
  Base32: array[0..31] of Char = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
var
  Buffer: array[0..9] of Byte;
  Ms: Int64;
  I, Bits, Acc, Days: Integer;
begin
  TAesPrng.Main.FillRandom(@Buffer, SizeOf(Buffer));
  Ms := ClockMs;
  EnterCriticalSection(IdLock);
  if (Ms > LastUlidMs) or (LastUlidMs - Ms > 10000) then
  begin
    LastUlidMs := Ms;
    Buffer[0] := Buffer[0] and $7F; { leaves room for the increments }
    Move(Buffer, LastUlid, SizeOf(Buffer));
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
    Move(LastUlid, Buffer, SizeOf(Buffer));
  end;
  LeaveCriticalSection(IdLock);
  Result := '';
  SetLength(Result, 26);
  for I := 10 downto 1 do
  begin
    Result[I] := Base32[Ms and 31];
    Ms := Ms shr 5;
  end;
  Bits := 0; Acc := 0; Days := 11;
  for I := 0 to 9 do
  begin
    Acc := (Acc shl 8 or Buffer[I]) and $FFFF;
    Inc(Bits, 8);
    while Bits >= 5 do
    begin
      Dec(Bits, 5);
      Result[Days] := Base32[(Acc shr Bits) and 31];
      Inc(Days);
    end;
  end;
end;

class function Str.ToBase64(const Text: string): string;
begin
  Result := BinToBase64(Text);
end;

class function Str.FromBase64(const Text: string): string;
begin
  Result := Base64ToBin(Text);
end;

{ ---------- plural and singular ---------- }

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

function SameCase(const Model, Text: string): string;
begin
  if (System.Length(Model) > 1) and (Model = Str.Upper(Model)) then Result := Str.Upper(Text)
  else if Model <> '' then
    if Str.Substr(Model, 0, 1) <> Str.Lower(Str.Substr(Model, 0, 1)) then Result := Str.Ucfirst(Text) else Result := Text
  else Result := Text;
end;

function InPairs(const Pairs: array of TPair; const Text: string; From: Integer; out Raw: string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Pairs) do
    if Pairs[I][From] = Text then
    begin
      Raw := Pairs[I][1 - From];
      Exit(True);
    end;
  Result := False;
end;

function Cut(const Text: string; Count: Integer; const Add: string): string;
begin
  Result := Copy(Text, 1, System.Length(Text) - Count) + Add;
end;

function HasAccent(const Text: string): Boolean;
begin
  Result := Str.Contains(Text, ['á', 'é', 'í', 'ó', 'ú', 'â', 'ê', 'ô']);
end;

function PluralEn(const Term: string): string;
var
  Size: Integer;
begin
  if InList(EnUncountable, Term) then Exit(Term);
  if InPairs(EnIrregular, Term, 0, Result) then Exit;
  if InPairs(EnIrregular, Term, 1, Result) then Exit(Term);
  Size := System.Length(Term);
  if Str.EndsWith(Term, 'man') and not Str.EndsWith(Term, ['human', 'german', 'roman']) then Exit(Cut(Term, 2, 'en'));
  if Str.EndsWith(Term, ['ss', 'sh', 'ch', 'x', 'z', 'us', 'is', 'as']) then Exit(Term + 'es');
  if Str.EndsWith(Term, 's') then Exit(Term);
  if (Size > 1) and (Term[Size] = 'y') and not (Term[Size - 1] in ['a', 'e', 'i', 'o', 'u']) then Exit(Cut(Term, 1, 'ies'));
  if Str.EndsWith(Term, ['hero', 'potato', 'tomato', 'echo']) then Exit(Term + 'es');
  Result := Term + 's';
end;

function SingularEn(const Term: string): string;
var
  Size: Integer;
begin
  if InList(EnUncountable, Term) then Exit(Term);
  if InPairs(EnIrregular, Term, 1, Result) then Exit;
  if InPairs(EnIrregular, Term, 0, Result) then Exit(Term);
  Size := System.Length(Term);
  if Str.EndsWith(Term, 'men') then Exit(Cut(Term, 2, 'an'));
  if Str.EndsWith(Term, 'ies') and (Size > 4) then Exit(Cut(Term, 3, 'y'));
  if Str.EndsWith(Term, ['ouses', 'auses']) then Exit(Cut(Term, 1, ''));
  if Str.EndsWith(Term, ['sses', 'shes', 'ches', 'xes', 'zzes', 'uses', 'oes']) then Exit(Cut(Term, 2, ''));
  if Str.EndsWith(Term, ['ss', 'us', 'is']) then Exit(Term);
  if Str.EndsWith(Term, 's') then Exit(Cut(Term, 1, ''));
  Result := Term;
end;

function PluralPt(const Term: string): string;
begin
  if InList(PtInvariant, Term) then Exit(Term);
  if InPairs(PtAo, Term, 0, Result) or InPairs(PtIrregular, Term, 0, Result) then Exit;
  if InPairs(PtAo, Term, 1, Result) or InPairs(PtIrregular, Term, 1, Result) then Exit(Term);
  if Str.EndsWith(Term, 'ão') then Exit(Cut(Term, 3, 'ões'));
  if Str.EndsWith(Term, 'ao') then Exit(Cut(Term, 2, 'oes'));
  if Str.EndsWith(Term, 'ês') then Exit(Cut(Term, 3, 'eses'));
  if Str.EndsWith(Term, ['al', 'ul']) then Exit(Cut(Term, 1, 'is'));
  if Str.EndsWith(Term, 'el') then
    if HasAccent(Term) then Exit(Cut(Term, 1, 'is')) else Exit(Cut(Term, 2, 'éis'));
  if Str.EndsWith(Term, 'ol') then
    if HasAccent(Term) then Exit(Cut(Term, 1, 'is')) else Exit(Cut(Term, 2, 'óis'));
  if Str.EndsWith(Term, 'il') then
    if HasAccent(Term) then Exit(Cut(Term, 2, 'eis')) else Exit(Cut(Term, 1, 's'));
  if Str.EndsWith(Term, 'm') then Exit(Cut(Term, 1, 'ns'));
  if Str.EndsWith(Term, ['r', 'z']) then Exit(Term + 'es');
  if Str.EndsWith(Term, ['s', 'x']) then Exit(Term);
  Result := Term + 's';
end;

function SingularPt(const Term: string): string;
var
  Size: Integer;
begin
  if InList(PtInvariant, Term) then Exit(Term);
  if InPairs(PtAo, Term, 1, Result) or InPairs(PtIrregular, Term, 1, Result) then Exit;
  if InPairs(PtAo, Term, 0, Result) or InPairs(PtIrregular, Term, 0, Result) then Exit(Term);
  Size := System.Length(Term);
  if Str.EndsWith(Term, ['ões', 'ães', 'ãos']) then Exit(Cut(Term, 4, 'ão'));
  if Str.EndsWith(Term, 'oes') then Exit(Cut(Term, 3, 'ao'));
  if Str.EndsWith(Term, 'ais') then Exit(Cut(Term, 2, 'l'));
  if Str.EndsWith(Term, 'uis') then Exit(Cut(Term, 2, 'l'));
  if Str.EndsWith(Term, 'éis') then Exit(Cut(Term, 4, 'el'));
  if Str.EndsWith(Term, 'óis') then Exit(Cut(Term, 4, 'ol'));
  if Str.EndsWith(Term, 'eis') then Exit(Cut(Term, 2, 'l'));
  if Str.EndsWith(Term, 'is') then Exit(Cut(Term, 1, 'l'));
  if Str.EndsWith(Term, 'ns') then Exit(Cut(Term, 2, 'm'));
  if Str.EndsWith(Term, 'eses') then Exit(Cut(Term, 4, 'ês'));
  if Str.EndsWith(Term, 'zes') and (Size > 4) then Exit(Cut(Term, 2, ''));
  if Str.EndsWith(Term, 'res') and (Size > 4) and (Term[Size - 3] in ['a', 'e', 'i', 'o', 'u']) then Exit(Cut(Term, 2, ''));
  if Str.EndsWith(Term, 'ês') then Exit(Term);
  if Str.EndsWith(Term, 's') then Exit(Cut(Term, 1, ''));
  Result := Term;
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

initialization
  InitCriticalSection(IdLock);
  BuildLatin;

finalization
  DoneCriticalSection(IdLock);

end.
