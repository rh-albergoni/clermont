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
function NextCp(var P: PChar; Stop: PChar): Cardinal;
procedure PutCp(var W: TJsonWriter; C: Cardinal);
procedure InitWriter(out W: TJsonWriter; Size: SizeInt);
{ Latin, Greek and Cyrillic }
function UpCp(C: Cardinal): Cardinal;
function LowCp(C: Cardinal): Cardinal;
function IsLetterCp(C: Cardinal): Boolean;
function IsSpaceCp(C: Cardinal): Boolean;
function MapCase(const S: string; Upper: Boolean): string;
{ invalid UTF-8 bytes become '?' }
function ValidUtf8(const S: string): string;
{ line breaks and control characters become \n, \r, \x1b }
function EscapeControls(const S: string): string;
function LastPos(const Search, S: string): Integer;
function InList(const L: array of string; const S: string): Boolean;
function LocaleOr(const L, Default: string): string;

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

{ ---------- small text helpers ---------- }

function LastPos(const Search, S: string): Integer;
begin
  Result := System.Length(S) - System.Length(Search) + 1;
  while (Result > 0) and not CompareMem(@S[Result], PChar(Search), System.Length(Search)) do Dec(Result);
  if Result < 0 then Result := 0;
end;

function InList(const L: array of string; const S: string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(L) do
    if L[I] = S then Exit(True);
  Result := False;
end;

function LocaleOr(const L, Default: string): string;
begin
  Result := L;
  if Result = '' then Result := Default;
  if (Copy(Result, 1, 2) <> 'pt') and (Copy(Result, 1, 2) <> 'en') then
    raise Exception.Create('Unsupported locale: ' + Result);
end;

end.
