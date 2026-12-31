{ Format checks used by the validation rules. Pure functions, no state: they work anywhere. }
unit Clermont.Validation.Checks;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, unicodedata, Clermont.Unicode;

type
  TEmailMode = (emRfc, emStrict, emFilter);
  TIpKind = (ipAny, ip4, ip6);

{ ---- numbers as text, with exact precision (they never go through Double) ---- }

{ [+-]digits[.digits][e[+-]n], no spaces }
function IsNumberText(const Text: string): Boolean;
{ -1, 0, 1; False if either is not a number or has an exponent above 1000 }
function CompareNumbers(const Left, Right: string; out Order: Integer): Boolean;
{ 1.50 -> 1.5; 1.0 -> 1; 007 -> 7 (compares values as text) }
function CanonicalNumber(const Text: string): string;
{ Step with up to 17 digits }
function IsMultipleOf(const Text, Step: string): Boolean;
{ decimal places as written; -1 if it is not a plain number (no exponent) }
function DecimalPlaces(const Text: string): Integer;
function OnlyDigits(const Text: string): Boolean;

{ ---- text ---- }
function IsBlankText(const Text: string): Boolean;
function IsEmail(const Text: string; Mode: TEmailMode = emRfc): Boolean;
{ part after the last @ }
function EmailDomain(const Text: string): string;
{ empty Schemes = default list (IANA) }
function IsUrl(const Text: string; const Schemes: array of string): Boolean;
{ host of a URL; '' if there is none }
function UrlHost(const Text: string): string;
function IsIp(const Text: string; Kind: TIpKind = ipAny): Boolean;
function IsMacAddress(const Text: string): Boolean;
{ Version: -1 any, 0 nil, 1..8, 100 max }
function IsUuid(const Text: string; Version: Integer = -1): Boolean;
function IsUlid(const Text: string): Boolean;
function IsHexColor(const Text: string): Boolean;
{ Group: '' or 'all', or the region (Africa, America, UTC...) }
function IsTimeZone(const Text: string; const Group: string = ''): Boolean;
{ all characters in the categories (or, with Dash, also - and _) }
function IsMadeOf(const Text: string; Cats: TCategories; Dash: Boolean): Boolean;
function IsAsciiAlpha(const Text: string; Digits, Dash: Boolean): Boolean;
function IsLowercase(const Text: string): Boolean;
function IsUppercase(const Text: string): Boolean;

implementation

{$I clermont.validation.lists.inc}

{ ---------- numbers ---------- }

type
  { 0.d1d2d3... x 10^Mag. First..Last spans from the first to the last nonzero digit }
  TDec = record
    Neg, Zero: Boolean;
    First, Last: PChar;
    Mag: Integer;
  end;

function ScanNumber(Cursor: PChar; out Decimal: TDec; out ExpOk: Boolean): Boolean;
var
  Digits, Exp, Point: Integer;
  Dot, ExpNeg: Boolean;
begin
  Decimal := Default(TDec);
  Decimal.Zero := True;
  ExpOk := True;
  Decimal.Neg := Cursor^ = '-';
  if Cursor^ in ['+', '-'] then Inc(Cursor);
  Digits := 0;
  Dot := False;
  Point := 0; { significant digits before the point (or -zeros after it) }
  while True do
  begin
    case Cursor^ of
      '0'..'9':
        begin
          Inc(Digits);
          if Cursor^ <> '0' then
          begin
            if Decimal.Zero then Decimal.First := Cursor;
            Decimal.Zero := False;
            Decimal.Last := Cursor;
          end;
          if Dot then
          begin
            if Decimal.Zero then Dec(Point);
          end
          else if not Decimal.Zero then
            Inc(Point);
        end;
      '.':
        begin
          if Dot then Exit(False);
          Dot := True;
        end;
    else
      Break;
    end;
    Inc(Cursor);
  end;
  if Digits = 0 then Exit(False);
  Exp := 0;
  if Cursor^ in ['e', 'E'] then
  begin
    Inc(Cursor);
    ExpNeg := Cursor^ = '-';
    if Cursor^ in ['+', '-'] then Inc(Cursor);
    if not (Cursor^ in ['0'..'9']) then Exit(False);
    while Cursor^ in ['0'..'9'] do
    begin
      if Exp <= 1000 then Exp := Exp * 10 + Ord(Cursor^) - 48;
      Inc(Cursor);
    end;
    ExpOk := Exp <= 1000;
    if ExpNeg then Exp := -Exp;
  end;
  Decimal.Mag := Point + Exp;
  Result := Cursor^ = #0;
end;

function IsNumberText(const Text: string): Boolean;
var
  Decimal: TDec;
  Ok: Boolean;
begin
  Result := (Text <> '') and ScanNumber(PChar(Text), Decimal, Ok) and (StrLen(PChar(Text)) = SizeUInt(Length(Text)));
end;

function CompareNumbers(const Left, Right: string; out Order: Integer): Boolean;
var
  Decimal, CurrentDecimal: TDec;
  OkX, OkY: Boolean;
  Cursor, Scan: PChar;
  Cp, Cq: Char;
begin
  Order := 0;
  if not (ScanNumber(PChar(Left), Decimal, OkX) and ScanNumber(PChar(Right), CurrentDecimal, OkY) and OkX and OkY) then Exit(False);
  Result := True;
  if Decimal.Zero and CurrentDecimal.Zero then Exit;
  if Decimal.Zero then
  begin
    if CurrentDecimal.Neg then Order := 1 else Order := -1;
    Exit;
  end;
  if CurrentDecimal.Zero or (Decimal.Neg <> CurrentDecimal.Neg) then
  begin
    if Decimal.Neg then Order := -1 else Order := 1;
    Exit;
  end;
  if Decimal.Mag <> CurrentDecimal.Mag then
  begin
    if Decimal.Mag > CurrentDecimal.Mag then Order := 1 else Order := -1;
  end
  else
  begin
    Cursor := Decimal.First;
    Scan := CurrentDecimal.First;
    while (Cursor <= Decimal.Last) or (Scan <= CurrentDecimal.Last) do
    begin
      if Cursor^ = '.' then Inc(Cursor);
      if Scan^ = '.' then Inc(Scan);
      if Cursor <= Decimal.Last then Cp := Cursor^ else Cp := '0';
      if Scan <= CurrentDecimal.Last then Cq := Scan^ else Cq := '0';
      if Cp <> Cq then
      begin
        if Cp > Cq then Order := 1 else Order := -1;
        Break;
      end;
      if Cursor <= Decimal.Last then Inc(Cursor);
      if Scan <= CurrentDecimal.Last then Inc(Scan);
    end;
  end;
  if Decimal.Neg then Order := -Order;
end;

function CanonicalNumber(const Text: string): string;
var
  Decimal: TDec;
  Ok: Boolean;
  Cursor: PChar;
  Digits: string;
  Count: Integer;
begin
  if not ScanNumber(PChar(Text), Decimal, Ok) or not Ok then Exit(Text);
  if Decimal.Zero then Exit('0');
  Digits := '';
  SetLength(Digits, Decimal.Last - Decimal.First + 1);
  Count := 0;
  Cursor := Decimal.First;
  while Cursor <= Decimal.Last do
  begin
    if Cursor^ <> '.' then
    begin
      Inc(Count);
      Digits[Count] := Cursor^;
    end;
    Inc(Cursor);
  end;
  SetLength(Digits, Count);
  if Decimal.Mag >= Count then Result := Digits + StringOfChar('0', Decimal.Mag - Count)
  else if Decimal.Mag > 0 then Result := Copy(Digits, 1, Decimal.Mag) + '.' + Copy(Digits, Decimal.Mag + 1, Count)
  else Result := '0.' + StringOfChar('0', -Decimal.Mag) + Digits;
  if Decimal.Neg then Result := '-' + Result;
end;

function IsMultipleOf(const Text, Step: string): Boolean;
var
  Left, Right: TDec;
  OkA, OkB: Boolean;
  Number, Remainder: QWord;
  Cursor: PChar;
  Count, ScaleA, ScaleB: Integer;
begin
  Result := False;
  if not (ScanNumber(PChar(Text), Left, OkA) and ScanNumber(PChar(Step), Right, OkB) and OkA and OkB) or Right.Zero then Exit;
  if Left.Zero then Exit(True);
  Number := 0;
  Count := 0;
  Cursor := Right.First;
  while Cursor <= Right.Last do
  begin
    if Cursor^ <> '.' then
    begin
      Number := Number * 10 + Ord(Cursor^) - 48;
      Inc(Count);
      if Count > 17 then Exit;
    end;
    Inc(Cursor);
  end;
  ScaleB := Count - Right.Mag; { Step = M x 10^-ScaleB }
  Count := 0;
  Remainder := 0;
  Cursor := Left.First;
  while Cursor <= Left.Last do
  begin
    if Cursor^ <> '.' then
    begin
      Remainder := (Remainder * 10 + Ord(Cursor^) - 48) mod Number;
      Inc(Count);
    end;
    Inc(Cursor);
  end;
  ScaleA := Count - Left.Mag;
  { an integer multiple of Step never has more decimal places than Step }
  if ScaleA > ScaleB then Exit;
  for Count := ScaleA + 1 to ScaleB do Remainder := Remainder * 10 mod Number;
  Result := Remainder = 0;
end;

function DecimalPlaces(const Text: string): Integer;
var
  Cursor: PChar;
  Digits: Integer;
begin
  Cursor := PChar(Text);
  if Cursor^ in ['+', '-'] then Inc(Cursor);
  Digits := 0;
  while Cursor^ in ['0'..'9'] do begin Inc(Cursor); Inc(Digits); end;
  Result := 0;
  if Cursor^ = '.' then
  begin
    Inc(Cursor);
    while Cursor^ in ['0'..'9'] do begin Inc(Cursor); Inc(Result); end;
  end;
  if (Cursor <> PChar(Text) + Length(Text)) or (Digits + Result = 0) then Result := -1;
end;

function OnlyDigits(const Text: string): Boolean;
var
  Character: Char;
begin
  for Character in Text do
    if not (Character in ['0'..'9']) then Exit(False);
  Result := Text <> '';
end;

{ ---------- text ---------- }

{ trims spaces, tabs, line breaks and null bytes from both ends }
function IsBlankText(const Text: string): Boolean;
var
  Character: Char;
begin
  for Character in Text do
    if not (Character in [#0, #9, #10, #11, #13, ' ']) then Exit(False);
  Result := True;
end;

function LocalPart(Cursor, Stop: PChar; Mode: TEmailMode): Boolean;
var
  Start: PChar;
  Dot: Boolean;
begin
  Result := False;
  if Cursor = Stop then Exit;
  if (Mode <> emRfc) and (Stop - Cursor > 64) then Exit;
  Start := Cursor;
  if Cursor^ = '"' then
  begin
    if Mode = emStrict then Exit;
    Inc(Cursor);
    Dec(Stop);
    if (Cursor > Stop) or (Stop^ <> '"') then Exit;
    while Cursor < Stop do
    begin
      if Cursor^ = '\' then
      begin
        Inc(Cursor);
        if Cursor = Stop then Exit;
      end
      else if Cursor^ = '"' then
        Exit;
      if (Cursor^ < ' ') or (Cursor^ = #127) or ((Cursor^ > #127) and (Mode = emFilter)) then Exit;
      Inc(Cursor);
    end;
    Exit(Stop > Start + 1);
  end;
  Dot := True;
  while Cursor < Stop do
  begin
    if Cursor^ = '.' then
    begin
      if Dot then Exit;
      Dot := True;
      Inc(Cursor);
      Continue;
    end;
    Dot := False;
    if Cursor^ > #127 then
    begin
      { letters and marks of any alphabet; no spaces or Unicode control characters }
      if (Mode = emFilter) or (CategoryOf(NextChar(Cursor, Stop)) in catSeparator + [UGC_Control..UGC_Unassigned]) then Exit;
      Continue;
    end;
    if not (Cursor^ in ['a'..'z', 'A'..'Z', '0'..'9', '!', '#', '$', '%', '&', '''', '*', '+', '-', '/', '=', '?', '^', '_',
      '`', '{', '|', '}', '~']) then Exit;
    Inc(Cursor);
  end;
  Result := not Dot;
end;

function DomainPart(Cursor, Stop: PChar; Mode: TEmailMode): Boolean;
var
  Start: PChar;
  Labels: Integer;
  Text: string;
begin
  Result := False;
  if (Cursor = Stop) or (Stop - Cursor > 253) then Exit;
  if Cursor^ = '[' then
  begin
    if (Mode <> emRfc) or (Stop[-1] <> ']') then Exit;
    SetString(Text, Cursor + 1, Stop - Cursor - 2);
    if LowerCase(Copy(Text, 1, 5)) = 'ipv6:' then Exit(IsIp(Copy(Text, 6, MaxInt), ip6));
    Exit(IsIp(Text, ip4));
  end;
  Labels := 0;
  repeat
    Start := Cursor;
    while (Cursor < Stop) and (Cursor^ <> '.') do
    begin
      if Cursor^ > #127 then
      begin
        if (Mode = emFilter) or not (CategoryOf(NextChar(Cursor, Stop)) in catLetter + catMark + catNumber) then Exit;
        Continue;
      end;
      if not (Cursor^ in ['a'..'z', 'A'..'Z', '0'..'9', '-']) and not ((Cursor^ = '_') and (Mode = emRfc)) then Exit;
      Inc(Cursor);
    end;
    if (Cursor = Start) or (Cursor - Start > 63) or (Start^ = '-') or (Cursor[-1] = '-') then Exit;
    Inc(Labels);
    if Cursor = Stop then Break;
    Inc(Cursor);
  until False;
  if Mode = emFilter then
    Result := (Labels > 1) and not (Start^ in ['0'..'9'])
  else
    Result := True;
end;

function IsEmail(const Text: string; Mode: TEmailMode): Boolean;
var
  At: Integer;
  Cursor: PChar;
begin
  if (Length(Text) > 254) or (Length(Text) < 3) then Exit(False);
  At := Length(Text);
  while (At > 0) and (Text[At] <> '@') do Dec(At);
  if At = 0 then Exit(False);
  Cursor := PChar(Text);
  Result := LocalPart(Cursor, Cursor + At - 1, Mode) and DomainPart(Cursor + At, Cursor + Length(Text), Mode);
end;

function EmailDomain(const Text: string): string;
var
  At: Integer;
begin
  At := Length(Text);
  while (At > 0) and (Text[At] <> '@') do Dec(At);
  Result := Copy(Text, At + 1, MaxInt);
end;

function InSorted(const List: array of string; const Text: string): Boolean;
var
  Lowest, Highest, Middle, Code: Integer;
begin
  Lowest := 0;
  Highest := High(List);
  while Lowest <= Highest do
  begin
    Middle := (Lowest + Highest) div 2;
    Code := CompareStr(List[Middle], Text);
    if Code = 0 then Exit(True);
    if Code < 0 then Lowest := Middle + 1 else Highest := Middle - 1;
  end;
  Result := False;
end;

{ host between Cursor and Stop }
function HostOk(Cursor, Stop: PChar): Boolean;
var
  Start: PChar;
  Text: string;
  Code: Cardinal;
  Labels, Index: Integer;
  Ascii, NoSymbol: Boolean;
begin
  Result := False;
  if Cursor = Stop then Exit;
  if Cursor^ = '[' then
  begin
    if Stop[-1] <> ']' then Exit;
    SetString(Text, Cursor + 1, Stop - Cursor - 2);
    Exit(IsIp(Text, ip6));
  end;
  if Stop[-1] = '.' then Dec(Stop);
  if Cursor = Stop then Exit;
  Labels := 0;
  repeat
    Start := Cursor;
    Ascii := True;
    NoSymbol := True;
    while (Cursor < Stop) and (Cursor^ <> '.') do
      if Cursor^ < #128 then
      begin
        case Cursor^ of
          'a'..'z', 'A'..'Z', '0'..'9': ;
          '-', '_': NoSymbol := False;
          '$', '+', '<', '=', '>', '^', '`', '|', '~':
            begin
              NoSymbol := False;
              Ascii := False;
            end;
        else
          Exit;
        end;
        Inc(Cursor);
      end
      else
      begin
        Ascii := False;
        Code := NextChar(Cursor, Stop);
        if Code = BadChar then Exit;
        Index := CategoryOf(Code);
        if Index in catSymbol then NoSymbol := False
        else if not (Index in catLetter + catNumber + catMark) then Exit;
      end;
    if Cursor = Start then Exit;
    Inc(Labels);
    if Cursor = Stop then Break;
    Inc(Cursor);
  until False;
  if Labels = 1 then Exit(Ascii);
  { last label: only letters and digits, or punycode }
  Result := NoSymbol or (Ascii and (Stop - Start > 4) and (StrLIComp(Start, 'xn--', 4) = 0) and
    (IndexByte(Start^, Stop - Start, Ord('_')) < 0));
end;

{ path, query and fragment characters }
function TailOk(Cursor, Stop: PChar): Boolean;
var
  Part: (inPath, inQuery, inFragment);
begin
  Result := False;
  Part := inPath;
  while Cursor < Stop do
  begin
    case Cursor^ of
      '%':
        begin
          if (Stop - Cursor < 3) or not (Cursor[1] in ['0'..'9', 'a'..'f', 'A'..'F']) or not (Cursor[2] in ['0'..'9', 'a'..'f', 'A'..'F']) then
            Exit;
          Inc(Cursor, 2);
        end;
      'a'..'z', 'A'..'Z', '0'..'9', '-', '.', '_', '~', '!', '$', '&', '''', '(', ')', '*', '+', ',', ';', '=', ':', '@', '/': ;
      '?': if Part = inPath then Part := inQuery;
      '[', ']': if Part <> inQuery then Exit;
      '#': if Part = inFragment then Exit else Part := inFragment;
      #128..#255:
        begin
          if not (CategoryOf(NextChar(Cursor, Stop)) in catLetter + catNumber) then Exit;
          Continue;
        end;
    else
      Exit;
    end;
    Inc(Cursor);
  end;
  Result := True;
end;

{ splits scheme and authority; False if there is no "://" }
function SplitUrl(const Text: string; out Scheme: string; out Auth, AuthEnd: PChar): Boolean;
var
  Position: Integer;
begin
  Position := Pos('://', Text);
  if Position < 2 then Exit(False);
  Scheme := LowerCase(Copy(Text, 1, Position - 1));
  Auth := PChar(Text) + Position + 2;
  AuthEnd := Auth;
  while not (AuthEnd^ in [#0, '/', '?', '#']) do Inc(AuthEnd);
  Result := True;
end;

procedure SplitHost(Auth, AuthEnd: PChar; out Host, HostEnd: PChar);
var
  Cursor: PChar;
begin
  Host := Auth;
  Cursor := Auth;
  while Cursor < AuthEnd do
  begin
    if Cursor^ = '@' then Host := Cursor + 1;
    Inc(Cursor);
  end;
  HostEnd := AuthEnd;
  Cursor := AuthEnd;
  while (Cursor > Host) and (Cursor[-1] in ['0'..'9']) do Dec(Cursor);
  if (Cursor > Host) and (Cursor[-1] = ':') and (Host^ <> '[') then HostEnd := Cursor - 1
  else if (Cursor > Host + 1) and (Cursor[-1] = ':') and (Cursor[-2] = ']') then HostEnd := Cursor - 1;
end;

function UserInfoOk(Cursor, Stop: PChar): Boolean;
var
  Start: PChar;
  Colon: Boolean;
begin
  Result := False;
  Colon := False;
  Start := Cursor;
  while Cursor < Stop do
  begin
    case Cursor^ of
      'a'..'z', 'A'..'Z', '0'..'9', '-', '.', '_': ;
      '%':
        begin
          if (Stop - Cursor < 3) or not (Cursor[1] in ['0'..'9', 'a'..'f', 'A'..'F']) or not (Cursor[2] in ['0'..'9', 'a'..'f', 'A'..'F']) then
            Exit;
          Inc(Cursor, 2);
        end;
      ':':
        begin
          if Colon or (Cursor = Start) then Exit;
          Colon := True;
          Start := Cursor + 1;
        end;
      #128..#255:
        begin
          if not (CategoryOf(NextChar(Cursor, Stop)) in catLetter + catNumber) then Exit;
          Continue;
        end;
    else
      Exit;
    end;
    Inc(Cursor);
  end;
  Result := Cursor > Start;
end;

function IsUrl(const Text: string; const Schemes: array of string): Boolean;
var
  Scheme: string;
  Auth, AuthEnd, Host, HostEnd: PChar;
  I: Integer;
  Ok: Boolean;
begin
  Result := False;
  if StrLen(PChar(Text)) <> SizeUInt(Length(Text)) then Exit;
  if not SplitUrl(Text, Scheme, Auth, AuthEnd) then Exit;
  if Length(Schemes) = 0 then Ok := InSorted(UrlSchemes, Scheme)
  else
  begin
    Ok := False;
    for I := 0 to High(Schemes) do
      if LowerCase(Schemes[I]) = Scheme then Ok := True;
  end;
  if not Ok then Exit;
  SplitHost(Auth, AuthEnd, Host, HostEnd);
  { ":" only with a port }
  if (HostEnd < AuthEnd) and (AuthEnd - HostEnd < 2) then Exit;
  if (Host > Auth) and not UserInfoOk(Auth, Host - 1) then Exit;
  Result := HostOk(Host, HostEnd) and TailOk(AuthEnd, PChar(Text) + Length(Text));
end;

function UrlHost(const Text: string): string;
var
  Scheme: string;
  Auth, AuthEnd, Host, HostEnd: PChar;
begin
  Result := '';
  if not SplitUrl(Text, Scheme, Auth, AuthEnd) then Exit;
  SplitHost(Auth, AuthEnd, Host, HostEnd);
  SetString(Result, Host, HostEnd - Host);
end;

function Ip4At(Cursor, Stop: PChar): Boolean;
var
  Part, Value, Count: Integer;
begin
  for Part := 1 to 4 do
  begin
    Value := 0;
    Count := 0;
    while (Cursor < Stop) and (Cursor^ in ['0'..'9']) do
    begin
      { no leading zero: some programs would read it as octal }
      if (Count = 1) and (Value = 0) then Exit(False);
      Value := Value * 10 + Ord(Cursor^) - 48;
      Inc(Count);
      Inc(Cursor);
      if Count > 3 then Exit(False);
    end;
    if (Count = 0) or (Value > 255) then Exit(False);
    if Part < 4 then
    begin
      if (Cursor >= Stop) or (Cursor^ <> '.') then Exit(False);
      Inc(Cursor);
    end;
  end;
  Result := Cursor = Stop;
end;

function Ip6At(Cursor, Stop: PChar): Boolean;
var
  Groups, Count: Integer;
  Gap: Boolean;
  Start: PChar;
begin
  Result := False;
  Groups := 0;
  Gap := False;
  if Stop - Cursor < 2 then Exit;
  if Cursor^ = ':' then
  begin
    if Cursor[1] <> ':' then Exit;
    Gap := True;
    Inc(Cursor, 2);
  end;
  while Cursor < Stop do
  begin
    Start := Cursor;
    Count := 0;
    while (Cursor < Stop) and (Cursor^ in ['0'..'9', 'a'..'f', 'A'..'F']) do
    begin
      Inc(Cursor);
      Inc(Count);
      if Count > 4 then Exit;
    end;
    if (Cursor < Stop) and (Cursor^ = '.') then
    begin
      if not Ip4At(Start, Stop) then Exit;
      Inc(Groups, 2);
      Break;
    end;
    if Count = 0 then Exit;
    Inc(Groups);
    if Cursor = Stop then Break;
    if Cursor^ <> ':' then Exit;
    Inc(Cursor);
    if Cursor = Stop then Exit;
    if Cursor^ = ':' then
    begin
      if Gap then Exit;
      Gap := True;
      Inc(Cursor);
    end;
  end;
  Result := (Groups = 8) and not Gap or Gap and (Groups < 8);
end;

function IsIp(const Text: string; Kind: TIpKind): Boolean;
var
  Cursor, Stop: PChar;
begin
  Cursor := PChar(Text);
  Stop := Cursor + Length(Text);
  Result := (Kind <> ip6) and Ip4At(Cursor, Stop);
  if not Result and (Kind <> ip4) then Result := Ip6At(Cursor, Stop);
end;

function IsMacAddress(const Text: string): Boolean;
var
  I, Step: Integer;
  Sep: Char;
begin
  Result := False;
  case Length(Text) of
    17: begin Step := 3; Sep := Text[3]; if not (Sep in ['-', ':']) then Exit; end;
    14: begin Step := 5; Sep := '.'; end;
  else
    Exit;
  end;
  for I := 1 to Length(Text) do
    if I mod Step = 0 then
    begin
      if Text[I] <> Sep then Exit;
    end
    else if not (Text[I] in ['0'..'9', 'a'..'f', 'A'..'F']) then
      Exit;
  Result := True;
end;

function IsUuid(const Text: string; Version: Integer): Boolean;
var
  I: Integer;

  function AllAre(Character: Char): Boolean;
  var
    K: Integer;
  begin
    for K := 1 to 36 do
      if (Text[K] <> '-') and (UpCase(Text[K]) <> Character) then Exit(False);
    Result := True;
  end;

begin
  Result := False;
  if Length(Text) <> 36 then Exit;
  for I := 1 to 36 do
    if I in [9, 14, 19, 24] then
    begin
      if Text[I] <> '-' then Exit;
    end
    else if not (Text[I] in ['0'..'9', 'a'..'f', 'A'..'F']) then
      Exit;
  case Version of
    -1: Result := True;
    0: Result := AllAre('0');
    100: Result := AllAre('F');
  else
    Result := (Text[15] = Chr(48 + Version)) and (Text[20] in ['8', '9', 'a', 'b', 'A', 'B']);
  end;
end;

function IsUlid(const Text: string): Boolean;
var
  Character: Char;
begin
  if (Length(Text) <> 26) or (Text[1] > '7') then Exit(False);
  for Character in Text do
    if not (Character in ['0'..'9', 'A'..'H', 'J', 'K', 'M', 'N', 'P'..'T', 'V'..'Z', 'a'..'h', 'j', 'k', 'm', 'n', 'p'..'t', 'v'..'z']) then
      Exit(False);
  Result := True;
end;

function IsHexColor(const Text: string): Boolean;
var
  I: Integer;
begin
  if not (Length(Text) in [4, 5, 7, 9]) or (Text[1] <> '#') then Exit(False);
  for I := 2 to Length(Text) do
    if not (Text[I] in ['0'..'9', 'a'..'f', 'A'..'F']) then Exit(False);
  Result := True;
end;

function IsTimeZone(const Text: string; const Group: string): Boolean;
begin
  Result := InSorted(TimeZones, Text);
  if Result and (Group <> '') and not SameText(Group, 'all') then
    Result := SameText(Copy(Text, 1, Length(Group)), Group) and ((Length(Text) = Length(Group)) or (Text[Length(Group) + 1] = '/'));
end;

function IsMadeOf(const Text: string; Cats: TCategories; Dash: Boolean): Boolean;
var
  Cursor, Stop: PChar;
  Code: Cardinal;
begin
  Cursor := PChar(Text);
  Stop := Cursor + Length(Text);
  if Cursor = Stop then Exit(False);
  while Cursor < Stop do
  begin
    if Cursor^ < #128 then
    begin
      case Cursor^ of
        'a'..'z', 'A'..'Z': if not (UGC_LowercaseLetter in Cats) then Exit(False);
        '0'..'9': if not (UGC_DecimalNumber in Cats) then Exit(False);
        '-', '_': if not Dash then Exit(False);
      else
        Exit(False);
      end;
      Inc(Cursor);
      Continue;
    end;
    Code := NextChar(Cursor, Stop);
    if (Code = BadChar) or not (CategoryOf(Code) in Cats) then Exit(False);
  end;
  Result := True;
end;

function IsAsciiAlpha(const Text: string; Digits, Dash: Boolean): Boolean;
var
  Character: Char;
begin
  for Character in Text do
    case Character of
      'a'..'z', 'A'..'Z': ;
      '0'..'9': if not Digits then Exit(False);
      '-', '_': if not Dash then Exit(False);
    else
      Exit(False);
    end;
  Result := Text <> '';
end;

function IsLowercase(const Text: string): Boolean;
var
  Cursor, Stop: PChar;
  Code: Cardinal;
begin
  Cursor := PChar(Text);
  Stop := Cursor + Length(Text);
  while Cursor < Stop do
  begin
    Code := NextChar(Cursor, Stop);
    if (Code <> BadChar) and (LowerChar(Code) <> Code) then Exit(False);
  end;
  Result := True;
end;

function IsUppercase(const Text: string): Boolean;
var
  Cursor, Stop: PChar;
  Code: Cardinal;
begin
  Cursor := PChar(Text);
  Stop := Cursor + Length(Text);
  while Cursor < Stop do
  begin
    Code := NextChar(Cursor, Stop);
    { ß has no single-character uppercase form }
    if (Code <> BadChar) and ((UpperChar(Code) <> Code) or (Code = $DF)) then Exit(False);
  end;
  Result := True;
end;

end.
