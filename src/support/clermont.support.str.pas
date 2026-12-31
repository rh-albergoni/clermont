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

initialization
  InitCriticalSection(IdLock);
  BuildLatin;

finalization
  DoneCriticalSection(IdLock);

end.
