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

{ Reads one character and advances. Invalid sequence: BadChar, advancing 1 byte. Requires Cursor < Stop. }
function NextChar(var Cursor: PChar; Stop: PChar): Cardinal;
function ValidUtf8(const Text: string): Boolean;
{ characters, not bytes }
function CharCount(const Text: string): SizeInt;
function CategoryOf(Code: Cardinal): Byte;
function UpperChar(Code: Cardinal): Cardinal;
function LowerChar(Code: Cardinal): Cardinal;
function Upper(const Text: string): string;
function Lower(const Text: string): string;
{ first letter only }
function UcFirst(const Text: string): string;

implementation

function NextChar(var Cursor: PChar; Stop: PChar): Cardinal;
var
  Code, Min: Cardinal;
  Count, I: Integer;
begin
  Code := Ord(Cursor^);
  Inc(Cursor);
  if Code < $80 then Exit(Code);
  case Code of
    $C2..$DF: begin Count := 1; Min := $80; Code := Code and $1F; end;
    $E0..$EF: begin Count := 2; Min := $800; Code := Code and $0F; end;
    $F0..$F4: begin Count := 3; Min := $10000; Code := Code and $07; end;
  else
    Exit(BadChar);
  end;
  if Stop - Cursor < Count then Exit(BadChar);
  for I := 0 to Count - 1 do
  begin
    if Ord(Cursor[I]) and $C0 <> $80 then Exit(BadChar);
    Code := Code shl 6 or (Ord(Cursor[I]) and $3F);
  end;
  if (Code < Min) or (Code > $10FFFF) or ((Code >= $D800) and (Code <= $DFFF)) then Exit(BadChar);
  Inc(Cursor, Count);
  Result := Code;
end;

function ValidUtf8(const Text: string): Boolean;
var
  Cursor, Stop: PChar;
begin
  Cursor := PChar(Text);
  Stop := Cursor + Length(Text);
  while Cursor < Stop do
    if Cursor^ < #128 then Inc(Cursor)
    else if NextChar(Cursor, Stop) = BadChar then Exit(False);
  Result := True;
end;

function CharCount(const Text: string): SizeInt;
var
  Cursor, Stop: PChar;
begin
  Result := Length(Text);
  Cursor := PChar(Text);
  Stop := Cursor + Result;
  while Cursor < Stop do
  begin
    Dec(Result, Ord(Ord(Cursor^) and $C0 = $80));
    Inc(Cursor);
  end;
end;

function CategoryOf(Code: Cardinal): Byte;
begin
  if Code > $10FFFF then Exit(UGC_Unassigned);
  Result := GetProps(Code)^.Category;
end;

function UpperChar(Code: Cardinal): Cardinal;
begin
  if Code < 128 then
  begin
    if (Code >= Ord('a')) and (Code <= Ord('z')) then Dec(Code, 32);
    Exit(Code);
  end;
  if Code > $10FFFF then Exit(Code);
  Result := Cardinal(GetProps(Code)^.SimpleUpperCase);
  if Result = 0 then Result := Code;
end;

function LowerChar(Code: Cardinal): Cardinal;
begin
  if Code < 128 then
  begin
    if (Code >= Ord('A')) and (Code <= Ord('Z')) then Inc(Code, 32);
    Exit(Code);
  end;
  if Code > $10FFFF then Exit(Code);
  Result := Cardinal(GetProps(Code)^.SimpleLowerCase);
  if Result = 0 then Result := Code;
end;

function Encode(Cursor: PChar; Code: Cardinal): PChar;
begin
  if Code < $80 then
  begin
    Cursor^ := Chr(Code);
    Exit(Cursor + 1);
  end;
  if Code < $800 then
  begin
    Cursor[0] := Chr($C0 or (Code shr 6));
    Cursor[1] := Chr($80 or (Code and $3F));
    Exit(Cursor + 2);
  end;
  if Code < $10000 then
  begin
    Cursor[0] := Chr($E0 or (Code shr 12));
    Cursor[1] := Chr($80 or ((Code shr 6) and $3F));
    Cursor[2] := Chr($80 or (Code and $3F));
    Exit(Cursor + 3);
  end;
  Cursor[0] := Chr($F0 or (Code shr 18));
  Cursor[1] := Chr($80 or ((Code shr 12) and $3F));
  Cursor[2] := Chr($80 or ((Code shr 6) and $3F));
  Cursor[3] := Chr($80 or (Code and $3F));
  Result := Cursor + 4;
end;

function Convert(const Text: string; ToUpper, OnlyFirst: Boolean): string;
var
  Cursor, Stop, Start, Scan: PChar;
  Code: Cardinal;
begin
  Result := '';
  if Text = '' then Exit;
  { changing case can grow a character (2 -> 3 bytes), never to more than double }
  SetLength(Result, Length(Text) * 2 + 4);
  Scan := PChar(Result);
  Cursor := PChar(Text);
  Stop := Cursor + Length(Text);
  repeat
    Start := Cursor;
    Code := NextChar(Cursor, Stop);
    if Code = BadChar then
    begin
      Scan^ := Start^;
      Inc(Scan);
    end
    else if ToUpper then Scan := Encode(Scan, UpperChar(Code))
    else Scan := Encode(Scan, LowerChar(Code));
  until OnlyFirst or (Cursor >= Stop);
  if Cursor < Stop then
  begin
    Move(Cursor^, Scan^, Stop - Cursor);
    Inc(Scan, Stop - Cursor);
  end;
  SetLength(Result, Scan - PChar(Result));
end;

function Upper(const Text: string): string;
begin
  Result := Convert(Text, True, False);
end;

function Lower(const Text: string): string;
begin
  Result := Convert(Text, False, False);
end;

function UcFirst(const Text: string): string;
begin
  Result := Convert(Text, True, True);
end;

end.
