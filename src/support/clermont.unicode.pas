{ UTF-8 and Unicode categories, with no allocation. The tables are the RTL ones (read-only). }
unit Clermont.Unicode;

{$mode objfpc}{$H+}

interface

uses
  unicodedata;

const
  BadChar = Cardinal($FFFFFFFF);

type
  TCategories = set of 0..29;

const
  catLetter = [UGC_UppercaseLetter, UGC_LowercaseLetter, UGC_TitlecaseLetter, UGC_ModifierLetter, UGC_OtherLetter];
  catMark = [UGC_NonSpacingMark, UGC_CombiningMark, UGC_EnclosingMark];
  catNumber = [UGC_DecimalNumber, UGC_LetterNumber, UGC_OtherNumber];
  catPunctuation = [UGC_ConnectPunctuation..UGC_OtherPunctuation];
  catSymbol = [UGC_MathSymbol..UGC_OtherSymbol];
  catSeparator = [UGC_SpaceSeparator, UGC_LineSeparator, UGC_ParagraphSeparator];

{ Reads one character and advances. Invalid sequence: BadChar, advancing 1 byte. Requires P < Stop. }
function NextChar(var P: PChar; Stop: PChar): Cardinal;
function ValidUtf8(const S: string): Boolean;
{ characters, not bytes }
function CharCount(const S: string): SizeInt;
function CategoryOf(C: Cardinal): Byte;
function UpperChar(C: Cardinal): Cardinal;
function LowerChar(C: Cardinal): Cardinal;
function Upper(const S: string): string;
function Lower(const S: string): string;
{ first letter only }
function UcFirst(const S: string): string;

implementation

function NextChar(var P: PChar; Stop: PChar): Cardinal;
var
  C, Min: Cardinal;
  N, I: Integer;
begin
  C := Ord(P^);
  Inc(P);
  if C < $80 then Exit(C);
  case C of
    $C2..$DF: begin N := 1; Min := $80; C := C and $1F; end;
    $E0..$EF: begin N := 2; Min := $800; C := C and $0F; end;
    $F0..$F4: begin N := 3; Min := $10000; C := C and $07; end;
  else
    Exit(BadChar);
  end;
  if Stop - P < N then Exit(BadChar);
  for I := 0 to N - 1 do
  begin
    if Ord(P[I]) and $C0 <> $80 then Exit(BadChar);
    C := C shl 6 or (Ord(P[I]) and $3F);
  end;
  if (C < Min) or (C > $10FFFF) or ((C >= $D800) and (C <= $DFFF)) then Exit(BadChar);
  Inc(P, N);
  Result := C;
end;

function ValidUtf8(const S: string): Boolean;
var
  P, Stop: PChar;
begin
  P := PChar(S);
  Stop := P + Length(S);
  while P < Stop do
    if P^ < #128 then Inc(P)
    else if NextChar(P, Stop) = BadChar then Exit(False);
  Result := True;
end;

function CharCount(const S: string): SizeInt;
var
  P, Stop: PChar;
begin
  Result := Length(S);
  P := PChar(S);
  Stop := P + Result;
  while P < Stop do
  begin
    Dec(Result, Ord(Ord(P^) and $C0 = $80));
    Inc(P);
  end;
end;

function CategoryOf(C: Cardinal): Byte;
begin
  if C > $10FFFF then Exit(UGC_Unassigned);
  Result := GetProps(C)^.Category;
end;

function UpperChar(C: Cardinal): Cardinal;
begin
  if C < 128 then
  begin
    if (C >= Ord('a')) and (C <= Ord('z')) then Dec(C, 32);
    Exit(C);
  end;
  if C > $10FFFF then Exit(C);
  Result := Cardinal(GetProps(C)^.SimpleUpperCase);
  if Result = 0 then Result := C;
end;

function LowerChar(C: Cardinal): Cardinal;
begin
  if C < 128 then
  begin
    if (C >= Ord('A')) and (C <= Ord('Z')) then Inc(C, 32);
    Exit(C);
  end;
  if C > $10FFFF then Exit(C);
  Result := Cardinal(GetProps(C)^.SimpleLowerCase);
  if Result = 0 then Result := C;
end;

function Encode(D: PChar; C: Cardinal): PChar;
begin
  if C < $80 then
  begin
    D^ := Chr(C);
    Exit(D + 1);
  end;
  if C < $800 then
  begin
    D[0] := Chr($C0 or (C shr 6));
    D[1] := Chr($80 or (C and $3F));
    Exit(D + 2);
  end;
  if C < $10000 then
  begin
    D[0] := Chr($E0 or (C shr 12));
    D[1] := Chr($80 or ((C shr 6) and $3F));
    D[2] := Chr($80 or (C and $3F));
    Exit(D + 3);
  end;
  D[0] := Chr($F0 or (C shr 18));
  D[1] := Chr($80 or ((C shr 12) and $3F));
  D[2] := Chr($80 or ((C shr 6) and $3F));
  D[3] := Chr($80 or (C and $3F));
  Result := D + 4;
end;

function Convert(const S: string; ToUpper, OnlyFirst: Boolean): string;
var
  P, Stop, Start, D: PChar;
  C: Cardinal;
begin
  Result := '';
  if S = '' then Exit;
  { changing case can grow a character (2 -> 3 bytes), never to more than double }
  SetLength(Result, Length(S) * 2 + 4);
  D := PChar(Result);
  P := PChar(S);
  Stop := P + Length(S);
  repeat
    Start := P;
    C := NextChar(P, Stop);
    if C = BadChar then
    begin
      D^ := Start^;
      Inc(D);
    end
    else if ToUpper then D := Encode(D, UpperChar(C))
    else D := Encode(D, LowerChar(C));
  until OnlyFirst or (P >= Stop);
  if P < Stop then
  begin
    Move(P^, D^, Stop - P);
    Inc(D, Stop - P);
  end;
  SetLength(Result, D - PChar(Result));
end;

function Upper(const S: string): string;
begin
  Result := Convert(S, True, False);
end;

function Lower(const S: string): string;
begin
  Result := Convert(S, False, False);
end;

function UcFirst(const S: string): string;
begin
  Result := Convert(S, True, True);
end;

end.
