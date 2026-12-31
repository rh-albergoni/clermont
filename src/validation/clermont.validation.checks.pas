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
function IsNumberText(const S: string): Boolean;
{ -1, 0, 1; False if either is not a number or has an exponent above 1000 }
function CompareNumbers(const A, B: string; out Order: Integer): Boolean;
{ 1.50 -> 1.5; 1.0 -> 1; 007 -> 7 (compares values as text) }
function CanonicalNumber(const S: string): string;
{ Step with up to 17 digits }
function IsMultipleOf(const S, Step: string): Boolean;
{ decimal places as written; -1 if it is not a plain number (no exponent) }
function DecimalPlaces(const S: string): Integer;
function OnlyDigits(const S: string): Boolean;

{ ---- text ---- }
function IsBlankText(const S: string): Boolean;
function IsEmail(const S: string; Mode: TEmailMode = emRfc): Boolean;
{ part after the last @ }
function EmailDomain(const S: string): string;
{ empty Schemes = default list (IANA) }
function IsUrl(const S: string; const Schemes: array of string): Boolean;
{ host of a URL; '' if there is none }
function UrlHost(const S: string): string;
function IsIp(const S: string; Kind: TIpKind = ipAny): Boolean;
function IsMacAddress(const S: string): Boolean;
{ Version: -1 any, 0 nil, 1..8, 100 max }
function IsUuid(const S: string; Version: Integer = -1): Boolean;
function IsUlid(const S: string): Boolean;
function IsHexColor(const S: string): Boolean;
{ Group: '' or 'all', or the region (Africa, America, UTC...) }
function IsTimeZone(const S: string; const Group: string = ''): Boolean;
{ all characters in the categories (or, with Dash, also - and _) }
function IsMadeOf(const S: string; Cats: TCategories; Dash: Boolean): Boolean;
function IsAsciiAlpha(const S: string; Digits, Dash: Boolean): Boolean;
function IsLowercase(const S: string): Boolean;
function IsUppercase(const S: string): Boolean;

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

function ScanNumber(P: PChar; out D: TDec; out ExpOk: Boolean): Boolean;
var
  Digits, Exp, Point: Integer;
  Dot, ExpNeg: Boolean;
begin
  D := Default(TDec);
  D.Zero := True;
  ExpOk := True;
  D.Neg := P^ = '-';
  if P^ in ['+', '-'] then Inc(P);
  Digits := 0;
  Dot := False;
  Point := 0; { significant digits before the point (or -zeros after it) }
  while True do
  begin
    case P^ of
      '0'..'9':
        begin
          Inc(Digits);
          if P^ <> '0' then
          begin
            if D.Zero then D.First := P;
            D.Zero := False;
            D.Last := P;
          end;
          if Dot then
          begin
            if D.Zero then Dec(Point);
          end
          else if not D.Zero then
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
    Inc(P);
  end;
  if Digits = 0 then Exit(False);
  Exp := 0;
  if P^ in ['e', 'E'] then
  begin
    Inc(P);
    ExpNeg := P^ = '-';
    if P^ in ['+', '-'] then Inc(P);
    if not (P^ in ['0'..'9']) then Exit(False);
    while P^ in ['0'..'9'] do
    begin
      if Exp <= 1000 then Exp := Exp * 10 + Ord(P^) - 48;
      Inc(P);
    end;
    ExpOk := Exp <= 1000;
    if ExpNeg then Exp := -Exp;
  end;
  D.Mag := Point + Exp;
  Result := P^ = #0;
end;

function IsNumberText(const S: string): Boolean;
var
  D: TDec;
  Ok: Boolean;
begin
  Result := (S <> '') and ScanNumber(PChar(S), D, Ok) and (StrLen(PChar(S)) = SizeUInt(Length(S)));
end;

function CompareNumbers(const A, B: string; out Order: Integer): Boolean;
var
  X, Y: TDec;
  OkX, OkY: Boolean;
  P, Q: PChar;
  Cp, Cq: Char;
begin
  Order := 0;
  if not (ScanNumber(PChar(A), X, OkX) and ScanNumber(PChar(B), Y, OkY) and OkX and OkY) then Exit(False);
  Result := True;
  if X.Zero and Y.Zero then Exit;
  if X.Zero then
  begin
    if Y.Neg then Order := 1 else Order := -1;
    Exit;
  end;
  if Y.Zero or (X.Neg <> Y.Neg) then
  begin
    if X.Neg then Order := -1 else Order := 1;
    Exit;
  end;
  if X.Mag <> Y.Mag then
  begin
    if X.Mag > Y.Mag then Order := 1 else Order := -1;
  end
  else
  begin
    P := X.First;
    Q := Y.First;
    while (P <= X.Last) or (Q <= Y.Last) do
    begin
      if P^ = '.' then Inc(P);
      if Q^ = '.' then Inc(Q);
      if P <= X.Last then Cp := P^ else Cp := '0';
      if Q <= Y.Last then Cq := Q^ else Cq := '0';
      if Cp <> Cq then
      begin
        if Cp > Cq then Order := 1 else Order := -1;
        Break;
      end;
      if P <= X.Last then Inc(P);
      if Q <= Y.Last then Inc(Q);
    end;
  end;
  if X.Neg then Order := -Order;
end;

function CanonicalNumber(const S: string): string;
var
  D: TDec;
  Ok: Boolean;
  P: PChar;
  Digits: string;
  N: Integer;
begin
  if not ScanNumber(PChar(S), D, Ok) or not Ok then Exit(S);
  if D.Zero then Exit('0');
  Digits := '';
  SetLength(Digits, D.Last - D.First + 1);
  N := 0;
  P := D.First;
  while P <= D.Last do
  begin
    if P^ <> '.' then
    begin
      Inc(N);
      Digits[N] := P^;
    end;
    Inc(P);
  end;
  SetLength(Digits, N);
  if D.Mag >= N then Result := Digits + StringOfChar('0', D.Mag - N)
  else if D.Mag > 0 then Result := Copy(Digits, 1, D.Mag) + '.' + Copy(Digits, D.Mag + 1, N)
  else Result := '0.' + StringOfChar('0', -D.Mag) + Digits;
  if D.Neg then Result := '-' + Result;
end;

function IsMultipleOf(const S, Step: string): Boolean;
var
  A, B: TDec;
  OkA, OkB: Boolean;
  M, R: QWord;
  P: PChar;
  N, ScaleA, ScaleB: Integer;
begin
  Result := False;
  if not (ScanNumber(PChar(S), A, OkA) and ScanNumber(PChar(Step), B, OkB) and OkA and OkB) or B.Zero then Exit;
  if A.Zero then Exit(True);
  M := 0;
  N := 0;
  P := B.First;
  while P <= B.Last do
  begin
    if P^ <> '.' then
    begin
      M := M * 10 + Ord(P^) - 48;
      Inc(N);
      if N > 17 then Exit;
    end;
    Inc(P);
  end;
  ScaleB := N - B.Mag; { Step = M x 10^-ScaleB }
  N := 0;
  R := 0;
  P := A.First;
  while P <= A.Last do
  begin
    if P^ <> '.' then
    begin
      R := (R * 10 + Ord(P^) - 48) mod M;
      Inc(N);
    end;
    Inc(P);
  end;
  ScaleA := N - A.Mag;
  { an integer multiple of Step never has more decimal places than Step }
  if ScaleA > ScaleB then Exit;
  for N := ScaleA + 1 to ScaleB do R := R * 10 mod M;
  Result := R = 0;
end;

function DecimalPlaces(const S: string): Integer;
var
  P: PChar;
  Digits: Integer;
begin
  P := PChar(S);
  if P^ in ['+', '-'] then Inc(P);
  Digits := 0;
  while P^ in ['0'..'9'] do begin Inc(P); Inc(Digits); end;
  Result := 0;
  if P^ = '.' then
  begin
    Inc(P);
    while P^ in ['0'..'9'] do begin Inc(P); Inc(Result); end;
  end;
  if (P <> PChar(S) + Length(S)) or (Digits + Result = 0) then Result := -1;
end;

function OnlyDigits(const S: string): Boolean;
var
  C: Char;
begin
  for C in S do
    if not (C in ['0'..'9']) then Exit(False);
  Result := S <> '';
end;

{ ---------- text ---------- }

{ trims spaces, tabs, line breaks and null bytes from both ends }
function IsBlankText(const S: string): Boolean;
var
  C: Char;
begin
  for C in S do
    if not (C in [#0, #9, #10, #11, #13, ' ']) then Exit(False);
  Result := True;
end;

function LocalPart(P, Stop: PChar; Mode: TEmailMode): Boolean;
var
  Start: PChar;
  Dot: Boolean;
begin
  Result := False;
  if P = Stop then Exit;
  if (Mode <> emRfc) and (Stop - P > 64) then Exit;
  Start := P;
  if P^ = '"' then
  begin
    if Mode = emStrict then Exit;
    Inc(P);
    Dec(Stop);
    if (P > Stop) or (Stop^ <> '"') then Exit;
    while P < Stop do
    begin
      if P^ = '\' then
      begin
        Inc(P);
        if P = Stop then Exit;
      end
      else if P^ = '"' then
        Exit;
      if (P^ < ' ') or (P^ = #127) or ((P^ > #127) and (Mode = emFilter)) then Exit;
      Inc(P);
    end;
    Exit(Stop > Start + 1);
  end;
  Dot := True;
  while P < Stop do
  begin
    if P^ = '.' then
    begin
      if Dot then Exit;
      Dot := True;
      Inc(P);
      Continue;
    end;
    Dot := False;
    if P^ > #127 then
    begin
      { letters and marks of any alphabet; no spaces or Unicode control characters }
      if (Mode = emFilter) or (CategoryOf(NextChar(P, Stop)) in catSeparator + [UGC_Control..UGC_Unassigned]) then Exit;
      Continue;
    end;
    if not (P^ in ['a'..'z', 'A'..'Z', '0'..'9', '!', '#', '$', '%', '&', '''', '*', '+', '-', '/', '=', '?', '^', '_',
      '`', '{', '|', '}', '~']) then Exit;
    Inc(P);
  end;
  Result := not Dot;
end;

function DomainPart(P, Stop: PChar; Mode: TEmailMode): Boolean;
var
  Start: PChar;
  Labels: Integer;
  S: string;
begin
  Result := False;
  if (P = Stop) or (Stop - P > 253) then Exit;
  if P^ = '[' then
  begin
    if (Mode <> emRfc) or (Stop[-1] <> ']') then Exit;
    SetString(S, P + 1, Stop - P - 2);
    if LowerCase(Copy(S, 1, 5)) = 'ipv6:' then Exit(IsIp(Copy(S, 6, MaxInt), ip6));
    Exit(IsIp(S, ip4));
  end;
  Labels := 0;
  repeat
    Start := P;
    while (P < Stop) and (P^ <> '.') do
    begin
      if P^ > #127 then
      begin
        if (Mode = emFilter) or not (CategoryOf(NextChar(P, Stop)) in catLetter + catMark + catNumber) then Exit;
        Continue;
      end;
      if not (P^ in ['a'..'z', 'A'..'Z', '0'..'9', '-']) and not ((P^ = '_') and (Mode = emRfc)) then Exit;
      Inc(P);
    end;
    if (P = Start) or (P - Start > 63) or (Start^ = '-') or (P[-1] = '-') then Exit;
    Inc(Labels);
    if P = Stop then Break;
    Inc(P);
  until False;
  if Mode = emFilter then
    Result := (Labels > 1) and not (Start^ in ['0'..'9'])
  else
    Result := True;
end;

function IsEmail(const S: string; Mode: TEmailMode): Boolean;
var
  At: Integer;
  P: PChar;
begin
  if (Length(S) > 254) or (Length(S) < 3) then Exit(False);
  At := Length(S);
  while (At > 0) and (S[At] <> '@') do Dec(At);
  if At = 0 then Exit(False);
  P := PChar(S);
  Result := LocalPart(P, P + At - 1, Mode) and DomainPart(P + At, P + Length(S), Mode);
end;

function EmailDomain(const S: string): string;
var
  At: Integer;
begin
  At := Length(S);
  while (At > 0) and (S[At] <> '@') do Dec(At);
  Result := Copy(S, At + 1, MaxInt);
end;

function InSorted(const List: array of string; const S: string): Boolean;
var
  L, H, M, C: Integer;
begin
  L := 0;
  H := High(List);
  while L <= H do
  begin
    M := (L + H) div 2;
    C := CompareStr(List[M], S);
    if C = 0 then Exit(True);
    if C < 0 then L := M + 1 else H := M - 1;
  end;
  Result := False;
end;

{ host between P and Stop }
function HostOk(P, Stop: PChar): Boolean;
var
  Start: PChar;
  S: string;
  C: Cardinal;
  Labels, I: Integer;
  Ascii, NoSymbol: Boolean;
begin
  Result := False;
  if P = Stop then Exit;
  if P^ = '[' then
  begin
    if Stop[-1] <> ']' then Exit;
    SetString(S, P + 1, Stop - P - 2);
    Exit(IsIp(S, ip6));
  end;
  if Stop[-1] = '.' then Dec(Stop);
  if P = Stop then Exit;
  Labels := 0;
  repeat
    Start := P;
    Ascii := True;
    NoSymbol := True;
    while (P < Stop) and (P^ <> '.') do
      if P^ < #128 then
      begin
        case P^ of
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
        Inc(P);
      end
      else
      begin
        Ascii := False;
        C := NextChar(P, Stop);
        if C = BadChar then Exit;
        I := CategoryOf(C);
        if I in catSymbol then NoSymbol := False
        else if not (I in catLetter + catNumber + catMark) then Exit;
      end;
    if P = Start then Exit;
    Inc(Labels);
    if P = Stop then Break;
    Inc(P);
  until False;
  if Labels = 1 then Exit(Ascii);
  { last label: only letters and digits, or punycode }
  Result := NoSymbol or (Ascii and (Stop - Start > 4) and (StrLIComp(Start, 'xn--', 4) = 0) and
    (IndexByte(Start^, Stop - Start, Ord('_')) < 0));
end;

{ path, query and fragment characters }
function TailOk(P, Stop: PChar): Boolean;
var
  Part: (inPath, inQuery, inFragment);
begin
  Result := False;
  Part := inPath;
  while P < Stop do
  begin
    case P^ of
      '%':
        begin
          if (Stop - P < 3) or not (P[1] in ['0'..'9', 'a'..'f', 'A'..'F']) or not (P[2] in ['0'..'9', 'a'..'f', 'A'..'F']) then
            Exit;
          Inc(P, 2);
        end;
      'a'..'z', 'A'..'Z', '0'..'9', '-', '.', '_', '~', '!', '$', '&', '''', '(', ')', '*', '+', ',', ';', '=', ':', '@', '/': ;
      '?': if Part = inPath then Part := inQuery;
      '[', ']': if Part <> inQuery then Exit;
      '#': if Part = inFragment then Exit else Part := inFragment;
      #128..#255:
        begin
          if not (CategoryOf(NextChar(P, Stop)) in catLetter + catNumber) then Exit;
          Continue;
        end;
    else
      Exit;
    end;
    Inc(P);
  end;
  Result := True;
end;

{ splits scheme and authority; False if there is no "://" }
function SplitUrl(const S: string; out Scheme: string; out Auth, AuthEnd: PChar): Boolean;
var
  P: Integer;
begin
  P := Pos('://', S);
  if P < 2 then Exit(False);
  Scheme := LowerCase(Copy(S, 1, P - 1));
  Auth := PChar(S) + P + 2;
  AuthEnd := Auth;
  while not (AuthEnd^ in [#0, '/', '?', '#']) do Inc(AuthEnd);
  Result := True;
end;

procedure SplitHost(Auth, AuthEnd: PChar; out Host, HostEnd: PChar);
var
  P: PChar;
begin
  Host := Auth;
  P := Auth;
  while P < AuthEnd do
  begin
    if P^ = '@' then Host := P + 1;
    Inc(P);
  end;
  HostEnd := AuthEnd;
  P := AuthEnd;
  while (P > Host) and (P[-1] in ['0'..'9']) do Dec(P);
  if (P > Host) and (P[-1] = ':') and (Host^ <> '[') then HostEnd := P - 1
  else if (P > Host + 1) and (P[-1] = ':') and (P[-2] = ']') then HostEnd := P - 1;
end;

function UserInfoOk(P, Stop: PChar): Boolean;
var
  Start: PChar;
  Colon: Boolean;
begin
  Result := False;
  Colon := False;
  Start := P;
  while P < Stop do
  begin
    case P^ of
      'a'..'z', 'A'..'Z', '0'..'9', '-', '.', '_': ;
      '%':
        begin
          if (Stop - P < 3) or not (P[1] in ['0'..'9', 'a'..'f', 'A'..'F']) or not (P[2] in ['0'..'9', 'a'..'f', 'A'..'F']) then
            Exit;
          Inc(P, 2);
        end;
      ':':
        begin
          if Colon or (P = Start) then Exit;
          Colon := True;
          Start := P + 1;
        end;
      #128..#255:
        begin
          if not (CategoryOf(NextChar(P, Stop)) in catLetter + catNumber) then Exit;
          Continue;
        end;
    else
      Exit;
    end;
    Inc(P);
  end;
  Result := P > Start;
end;

function IsUrl(const S: string; const Schemes: array of string): Boolean;
var
  Scheme: string;
  Auth, AuthEnd, Host, HostEnd: PChar;
  I: Integer;
  Ok: Boolean;
begin
  Result := False;
  if StrLen(PChar(S)) <> SizeUInt(Length(S)) then Exit;
  if not SplitUrl(S, Scheme, Auth, AuthEnd) then Exit;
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
  Result := HostOk(Host, HostEnd) and TailOk(AuthEnd, PChar(S) + Length(S));
end;

function UrlHost(const S: string): string;
var
  Scheme: string;
  Auth, AuthEnd, Host, HostEnd: PChar;
begin
  Result := '';
  if not SplitUrl(S, Scheme, Auth, AuthEnd) then Exit;
  SplitHost(Auth, AuthEnd, Host, HostEnd);
  SetString(Result, Host, HostEnd - Host);
end;

function Ip4At(P, Stop: PChar): Boolean;
var
  Part, V, N: Integer;
begin
  for Part := 1 to 4 do
  begin
    V := 0;
    N := 0;
    while (P < Stop) and (P^ in ['0'..'9']) do
    begin
      { no leading zero: some programs would read it as octal }
      if (N = 1) and (V = 0) then Exit(False);
      V := V * 10 + Ord(P^) - 48;
      Inc(N);
      Inc(P);
      if N > 3 then Exit(False);
    end;
    if (N = 0) or (V > 255) then Exit(False);
    if Part < 4 then
    begin
      if (P >= Stop) or (P^ <> '.') then Exit(False);
      Inc(P);
    end;
  end;
  Result := P = Stop;
end;

function Ip6At(P, Stop: PChar): Boolean;
var
  Groups, N: Integer;
  Gap: Boolean;
  Start: PChar;
begin
  Result := False;
  Groups := 0;
  Gap := False;
  if Stop - P < 2 then Exit;
  if P^ = ':' then
  begin
    if P[1] <> ':' then Exit;
    Gap := True;
    Inc(P, 2);
  end;
  while P < Stop do
  begin
    Start := P;
    N := 0;
    while (P < Stop) and (P^ in ['0'..'9', 'a'..'f', 'A'..'F']) do
    begin
      Inc(P);
      Inc(N);
      if N > 4 then Exit;
    end;
    if (P < Stop) and (P^ = '.') then
    begin
      if not Ip4At(Start, Stop) then Exit;
      Inc(Groups, 2);
      Break;
    end;
    if N = 0 then Exit;
    Inc(Groups);
    if P = Stop then Break;
    if P^ <> ':' then Exit;
    Inc(P);
    if P = Stop then Exit;
    if P^ = ':' then
    begin
      if Gap then Exit;
      Gap := True;
      Inc(P);
    end;
  end;
  Result := (Groups = 8) and not Gap or Gap and (Groups < 8);
end;

function IsIp(const S: string; Kind: TIpKind): Boolean;
var
  P, Stop: PChar;
begin
  P := PChar(S);
  Stop := P + Length(S);
  Result := (Kind <> ip6) and Ip4At(P, Stop);
  if not Result and (Kind <> ip4) then Result := Ip6At(P, Stop);
end;

function IsMacAddress(const S: string): Boolean;
var
  I, Step: Integer;
  Sep: Char;
begin
  Result := False;
  case Length(S) of
    17: begin Step := 3; Sep := S[3]; if not (Sep in ['-', ':']) then Exit; end;
    14: begin Step := 5; Sep := '.'; end;
  else
    Exit;
  end;
  for I := 1 to Length(S) do
    if I mod Step = 0 then
    begin
      if S[I] <> Sep then Exit;
    end
    else if not (S[I] in ['0'..'9', 'a'..'f', 'A'..'F']) then
      Exit;
  Result := True;
end;

function IsUuid(const S: string; Version: Integer): Boolean;
var
  I: Integer;

  function AllAre(C: Char): Boolean;
  var
    K: Integer;
  begin
    for K := 1 to 36 do
      if (S[K] <> '-') and (UpCase(S[K]) <> C) then Exit(False);
    Result := True;
  end;

begin
  Result := False;
  if Length(S) <> 36 then Exit;
  for I := 1 to 36 do
    if I in [9, 14, 19, 24] then
    begin
      if S[I] <> '-' then Exit;
    end
    else if not (S[I] in ['0'..'9', 'a'..'f', 'A'..'F']) then
      Exit;
  case Version of
    -1: Result := True;
    0: Result := AllAre('0');
    100: Result := AllAre('F');
  else
    Result := (S[15] = Chr(48 + Version)) and (S[20] in ['8', '9', 'a', 'b', 'A', 'B']);
  end;
end;

function IsUlid(const S: string): Boolean;
var
  C: Char;
begin
  if (Length(S) <> 26) or (S[1] > '7') then Exit(False);
  for C in S do
    if not (C in ['0'..'9', 'A'..'H', 'J', 'K', 'M', 'N', 'P'..'T', 'V'..'Z', 'a'..'h', 'j', 'k', 'm', 'n', 'p'..'t', 'v'..'z']) then
      Exit(False);
  Result := True;
end;

function IsHexColor(const S: string): Boolean;
var
  I: Integer;
begin
  if not (Length(S) in [4, 5, 7, 9]) or (S[1] <> '#') then Exit(False);
  for I := 2 to Length(S) do
    if not (S[I] in ['0'..'9', 'a'..'f', 'A'..'F']) then Exit(False);
  Result := True;
end;

function IsTimeZone(const S: string; const Group: string): Boolean;
begin
  Result := InSorted(TimeZones, S);
  if Result and (Group <> '') and not SameText(Group, 'all') then
    Result := SameText(Copy(S, 1, Length(Group)), Group) and ((Length(S) = Length(Group)) or (S[Length(Group) + 1] = '/'));
end;

function IsMadeOf(const S: string; Cats: TCategories; Dash: Boolean): Boolean;
var
  P, Stop: PChar;
  C: Cardinal;
begin
  P := PChar(S);
  Stop := P + Length(S);
  if P = Stop then Exit(False);
  while P < Stop do
  begin
    if P^ < #128 then
    begin
      case P^ of
        'a'..'z', 'A'..'Z': if not (UGC_LowercaseLetter in Cats) then Exit(False);
        '0'..'9': if not (UGC_DecimalNumber in Cats) then Exit(False);
        '-', '_': if not Dash then Exit(False);
      else
        Exit(False);
      end;
      Inc(P);
      Continue;
    end;
    C := NextChar(P, Stop);
    if (C = BadChar) or not (CategoryOf(C) in Cats) then Exit(False);
  end;
  Result := True;
end;

function IsAsciiAlpha(const S: string; Digits, Dash: Boolean): Boolean;
var
  C: Char;
begin
  for C in S do
    case C of
      'a'..'z', 'A'..'Z': ;
      '0'..'9': if not Digits then Exit(False);
      '-', '_': if not Dash then Exit(False);
    else
      Exit(False);
    end;
  Result := S <> '';
end;

function IsLowercase(const S: string): Boolean;
var
  P, Stop: PChar;
  C: Cardinal;
begin
  P := PChar(S);
  Stop := P + Length(S);
  while P < Stop do
  begin
    C := NextChar(P, Stop);
    if (C <> BadChar) and (LowerChar(C) <> C) then Exit(False);
  end;
  Result := True;
end;

function IsUppercase(const S: string): Boolean;
var
  P, Stop: PChar;
  C: Cardinal;
begin
  P := PChar(S);
  Stop := P + Length(S);
  while P < Stop do
  begin
    C := NextChar(P, Stop);
    { ß has no single-character uppercase form }
    if (C <> BadChar) and ((UpperChar(C) <> C) or (C = $DF)) then Exit(False);
  end;
  Result := True;
end;

end.
