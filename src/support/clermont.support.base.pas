{ What Str, Arr, Number and Carbon share: the clock, UTF-8 and small text helpers. In an app, use Clermont.Support }
unit Clermont.Support.Base;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils, Clermont.Json;

type
  TPair = array[0..1] of string;

var
  { clock frozen by Carbon.SetTestNow }
  Frozen: Boolean = False;
  FrozenMs: Int64 = 0;

{ framework clock in ms: honors Carbon.SetTestNow }
function ClockMs: Int64;
{ reads a character and advances; an invalid byte returns $FFFD }
function NextCp(var Cursor: PChar; Stop: PChar): Cardinal;
procedure PutCp(var Writer: TJsonWriter; Code: Cardinal);
procedure InitWriter(out Writer: TJsonWriter; Size: SizeInt);
{ Latin, Greek and Cyrillic }
function UpCp(Code: Cardinal): Cardinal;
function LowCp(Code: Cardinal): Cardinal;
function IsLetterCp(Code: Cardinal): Boolean;
function IsSpaceCp(Code: Cardinal): Boolean;
function MapCase(const Text: string; Upper: Boolean): string;
{ invalid UTF-8 bytes become '?' }
function ValidUtf8(const Text: string): string;
{ line breaks and control characters become \n, \r, \x1b }
function EscapeControls(const Text: string): string;
function LastPos(const Search, Text: string): Integer;
function InList(const Items: array of string; const Text: string): Boolean;
function LocaleOr(const Line, Default: string): string;

implementation

uses
  mormot.core.os;

function ClockMs: Int64;
begin
  if Frozen then Result := InterlockedExchangeAdd64(FrozenMs, 0)
  else Result := UnixMSTimeUtc;
end;

{ ---------- UTF-8 ---------- }

{ reads a character and advances; an invalid byte returns $FFFD }
function NextCp(var Cursor: PChar; Stop: PChar): Cardinal;
var
  Code: Byte;
  Count, I: Integer;
  Scan: PChar;
begin
  Code := Ord(Cursor^);
  Inc(Cursor);
  if Code < $80 then Exit(Code);
  case Code of
    $C2..$DF: begin Count := 1; Result := Code and $1F; end;
    $E0..$EF: begin Count := 2; Result := Code and $0F; end;
    $F0..$F4: begin Count := 3; Result := Code and $07; end;
  else
    Exit($FFFD);
  end;
  if Stop - Cursor < Count then Exit($FFFD);
  Scan := Cursor;
  for I := 1 to Count do
  begin
    if Ord(Scan^) and $C0 <> $80 then Exit($FFFD);
    Result := Result shl 6 or (Ord(Scan^) and $3F);
    Inc(Scan);
  end;
  if ((Count = 2) and ((Result < $800) or ((Result >= $D800) and (Result <= $DFFF)))) or
    ((Count = 3) and ((Result < $10000) or (Result > $10FFFF))) then
    Exit($FFFD);
  Cursor := Scan;
end;

procedure PutCp(var Writer: TJsonWriter; Code: Cardinal);
begin
  if Code < $80 then Writer.Ch(Chr(Code))
  else if Code < $800 then
  begin
    Writer.Ch(Chr($C0 or (Code shr 6)));
    Writer.Ch(Chr($80 or (Code and $3F)));
  end
  else if Code < $10000 then
  begin
    Writer.Ch(Chr($E0 or (Code shr 12)));
    Writer.Ch(Chr($80 or ((Code shr 6) and $3F)));
    Writer.Ch(Chr($80 or (Code and $3F)));
  end
  else
  begin
    Writer.Ch(Chr($F0 or (Code shr 18)));
    Writer.Ch(Chr($80 or ((Code shr 12) and $3F)));
    Writer.Ch(Chr($80 or ((Code shr 6) and $3F)));
    Writer.Ch(Chr($80 or (Code and $3F)));
  end;
end;

procedure InitWriter(out Writer: TJsonWriter; Size: SizeInt);
begin
  Writer.Buf := '';
  Writer.Len := 0;
  SetLength(Writer.Buf, Size + 16);
end;

{ Latin, Greek and Cyrillic }
function UpCp(Code: Cardinal): Cardinal;
begin
  Result := Code;
  case Code of
    Ord('a')..Ord('z'): Result := Code - 32;
    $E0..$F6, $F8..$FE: Result := Code - 32;
    $FF: Result := $178;
    $100..$130, $132..$137, $14A..$177: if Odd(Code) and (Code <> $131) then Result := Code - 1;
    $131: Result := Ord('I');
    $139..$148, $179..$17E: if not Odd(Code) then Result := Code - 1;
    $3B1..$3C1, $3C3..$3C9: Result := Code - 32;
    $3C2: Result := $3A3;
    $430..$44F: Result := Code - 32;
    $450..$45F: Result := Code - 80;
  end;
end;

function LowCp(Code: Cardinal): Cardinal;
begin
  Result := Code;
  case Code of
    Ord('A')..Ord('Z'): Result := Code + 32;
    $C0..$D6, $D8..$DE: Result := Code + 32;
    $178: Result := $FF;
    $130: Result := Ord('i');
    $100..$12F, $132..$137, $14A..$177: if not Odd(Code) then Result := Code + 1;
    $139..$148, $179..$17E: if Odd(Code) then Result := Code + 1;
    $391..$3A1, $3A3..$3A9: Result := Code + 32;
    $410..$42F: Result := Code + 32;
    $400..$40F: Result := Code + 80;
  end;
end;

function IsLetterCp(Code: Cardinal): Boolean;
begin
  case Code of
    Ord('a')..Ord('z'), Ord('A')..Ord('Z'), $AA, $B5, $BA, $C0..$D6, $D8..$F6, $F8..$2AF: Result := True;
  else
    Result := (Code >= $370) and not ((Code >= $2000) and (Code <= $2BFF)) and (Code <> $FFFD);
  end;
end;

function IsSpaceCp(Code: Cardinal): Boolean;
begin
  Result := (Code in [9..13, 32, $85, $A0]) or (Code = $1680) or ((Code >= $2000) and (Code <= $200A)) or
    (Code = $2028) or (Code = $2029) or (Code = $202F) or (Code = $205F) or (Code = $3000);
end;

function MapCase(const Text: string; Upper: Boolean): string;
var
  Cursor, Stop: PChar;
  Writer: TJsonWriter;
  Code: Cardinal;
  Index: Integer;
begin
  { almost always plain ASCII }
  Index := 1;
  while (Index <= System.Length(Text)) and (Text[Index] < #128) do Inc(Index);
  if Index > System.Length(Text) then
    if Upper then Exit(UpperCase(Text)) else Exit(LowerCase(Text));
  Cursor := PChar(Text);
  Stop := Cursor + System.Length(Text);
  InitWriter(Writer, System.Length(Text));
  while Cursor < Stop do
  begin
    Code := NextCp(Cursor, Stop);
    if not Upper then PutCp(Writer, LowCp(Code))
    else if Code = $DF then Writer.Raw('SS', 2)
    else PutCp(Writer, UpCp(Code));
  end;
  Result := Writer.Done;
end;

function ValidUtf8(const Text: string): string;
var
  Cursor, Stop, Scan: PChar;
  Writer: TJsonWriter;
  Code: Cardinal;
  Index: Integer;
begin
  Index := 1;
  while (Index <= System.Length(Text)) and (Text[Index] < #128) do Inc(Index);
  if Index > System.Length(Text) then Exit(Text);
  Cursor := PChar(Text);
  Stop := Cursor + System.Length(Text);
  InitWriter(Writer, System.Length(Text));
  while Cursor < Stop do
  begin
    Scan := Cursor;
    Code := NextCp(Cursor, Stop);
    if (Code = $FFFD) and (Cursor - Scan = 1) then Writer.Ch('?') else Writer.Raw(Scan, Cursor - Scan);
  end;
  Result := Writer.Done;
end;

function EscapeControls(const Text: string): string;
const
  Hex: array[0..15] of Char = '0123456789abcdef';
var
  I: Integer;
  Writer: TJsonWriter;
begin
  I := 1;
  while (I <= System.Length(Text)) and not (Text[I] in [#0..#8, #10..#31, #127]) do Inc(I);
  if I > System.Length(Text) then Exit(Text);
  InitWriter(Writer, System.Length(Text) + 16);
  for I := 1 to System.Length(Text) do
    case Text[I] of
      #10: Writer.Raw('\n', 2);
      #13: Writer.Raw('\r', 2);
      #0..#8, #11, #12, #14..#31, #127:
        begin
          Writer.Raw('\x', 2);
          Writer.Ch(Hex[Ord(Text[I]) shr 4]);
          Writer.Ch(Hex[Ord(Text[I]) and 15]);
        end;
    else
      Writer.Ch(Text[I]);
    end;
  Result := Writer.Done;
end;

{ ---------- small text helpers ---------- }

function LastPos(const Search, Text: string): Integer;
begin
  Result := System.Length(Text) - System.Length(Search) + 1;
  while (Result > 0) and not CompareMem(@Text[Result], PChar(Search), System.Length(Search)) do Dec(Result);
  if Result < 0 then Result := 0;
end;

function InList(const Items: array of string; const Text: string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Items) do
    if Items[I] = Text then Exit(True);
  Result := False;
end;

function LocaleOr(const Line, Default: string): string;
begin
  Result := Line;
  if Result = '' then Result := Default;
  if (Copy(Result, 1, 2) <> 'pt') and (Copy(Result, 1, 2) <> 'en') then
    raise Exception.Create('Unsupported locale: ' + Result);
end;

end.
