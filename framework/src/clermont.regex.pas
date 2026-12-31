{ Regular expressions in linear time (automaton simulation, like RE2): no pattern can hang the server.
  FCL's TRegExpr backtracks and takes 10 s on '^(a+)+$' with 26 letters, so it is not used here.
  Only tells whether it matches; does not capture.

  Pattern with delimiters, as in preg_match: /^[a-z]+$/i
  Accepts: literals  .  [classes]  [^negated]  [[:alpha:]]  \d \w \s \h \D \W \S \H \b \B \A \z  \n \r \t \f \e \xHH \x{HHHH}
          \p{L} \p{Lu} \pL \P{N}...  |  ( )  (?: )  (?<name> )  (?i: )  (?= )  (?! )  * + ? {n} {n,} {n,m} and their lazy versions
  Options: i (ignore case)  m (^ and $ per line)  s (dot matches \n)  x (ignore spaces)  u (\w \d \s and \b in Unicode)  D (ignored)
  Differences from PCRE: characters are always UTF-8, even without /u; $ is only the end of the text (a trailing \n does not pass).
  Not accepted, reported when compiling: references (\1), lookbehind, atomic groups, possessive (a++), recursion. }
unit Clermont.Regex;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, unicodedata, Clermont.Unicode;

type
  ERegex = class(Exception);
  { rmLimit: text with invalid UTF-8 or too large for the pattern; treat it as "did not validate" }
  TRegexResult = (rmNo, rmYes, rmLimit);

  TCharRange = record
    Lo, Hi: Cardinal;
  end;

  TCharSet = record
    Ascii: set of #0..#127; { final result, with negation and case already applied }
    Ranges: array of TCharRange;
    Cats: TCategories;
    Neg, NoCase: Boolean;
  end;

  TRegexOp = (opChar, opSet, opAny, opAnyLine, opSplit, opJump, opBegin, opEnd, opLineBegin, opLineEnd,
    opWord, opNotWord, opAhead, opNotAhead, opMatch);

  { relative jumps: a fragment can be copied or moved without adjustment }
  TRegexInst = record
    Op: TRegexOp;
    X, Y: Integer;
  end;

  { Immutable once created: can be used by several threads }
  TRegex = class
  private
    FProg: array of TRegexInst;
    FCount: Integer;
    FSets: array of TCharSet;
    FUnicode: Boolean;
    { only during compilation }
    FP, FStop: PChar;
    FNoCase, FMulti, FDotAll, FFree: Boolean;
    FDepth: Integer;
    procedure Error(const Msg: string);
    procedure Emit(Op: TRegexOp; X: Integer = 0; Y: Integer = 0);
    procedure Insert(At: Integer; Op: TRegexOp; X, Y: Integer);
    procedure CopyRange(At, Len: Integer);
    procedure EmitChar(C: Cardinal);
    procedure EmitSet(var S: TCharSet);
    procedure Alternation;
    procedure Sequence;
    procedure Atom;
    procedure Group;
    procedure Quantifier(Start: Integer);
    procedure Escape;
    procedure ParseClass;
    function ClassEscape(C: Char; var S: TCharSet): Boolean;
    function EscapedChar(C: Char): Cardinal;
    procedure Category(Negated: Boolean; var S: TCharSet);
    function ReadChar: Cardinal;
    function Flags(P: PChar; Len: Integer; Value: Boolean): Boolean;
    function InSet(const S: TCharSet; C: Cardinal): Boolean;
    function IsWordAt(P, First, Last: PChar; Before: Boolean): Boolean;
    function Run(Start: Integer; P, First, Last: PChar; Anchored: Boolean; var Steps: Integer): TRegexResult;
  public
    constructor Create(const Pattern: string);
    function Match(const S: string): TRegexResult; overload;
    { Budget: steps that can still be spent, across several calls; when it reaches zero, returns rmLimit }
    function Match(const S: string; var Budget: Integer): TRegexResult; overload;
  end;

{ position right after the delimited pattern that starts at P (options included); nil if it does not end }
function EndOfPattern(P: PChar): PChar;

implementation

const
  MaxProgram = 20000;
  MaxDepth = 100;
  { instructions visited per text: about 0.1 s in the worst case }
  MaxSteps = 10 * 1000 * 1000;

function CloseOf(C: Char): Char;
begin
  case C of
    '(': Result := ')';
    '[': Result := ']';
    '{': Result := '}';
    '<': Result := '>';
  else
    Result := C;
  end;
end;

function EndOfPattern(P: PChar): PChar;
var
  Open, Close: Char;
  Level: Integer;
begin
  Result := nil;
  if P^ in [#0..' ', 'a'..'z', 'A'..'Z', '0'..'9', '\'] then Exit;
  Open := P^;
  Close := CloseOf(Open);
  Level := 1;
  Inc(P);
  while P^ <> #0 do
  begin
    if P^ = '\' then
    begin
      Inc(P);
      if P^ = #0 then Exit;
    end
    else if P^ = Close then
    begin
      Dec(Level);
      if Level = 0 then
      begin
        Inc(P);
        while P^ in ['a'..'z', 'A'..'Z'] do Inc(P);
        Exit(P);
      end;
    end
    else if P^ = Open then
      Inc(Level);
    Inc(P);
  end;
end;

{ ---------- compiling ---------- }

procedure AddRange(var S: TCharSet; Lo, Hi: Cardinal);
var
  N: Integer;
begin
  N := Length(S.Ranges);
  SetLength(S.Ranges, N + 1);
  S.Ranges[N].Lo := Lo;
  S.Ranges[N].Hi := Hi;
end;

constructor TRegex.Create(const Pattern: string);
var
  P, Stop: PChar;
begin
  P := PChar(Pattern);
  Stop := EndOfPattern(P);
  if (Stop = nil) or (Stop <> P + Length(Pattern)) then
    raise ERegex.Create('Regular expression without delimiters (use /.../): ' + Pattern);
  FStop := Stop;
  repeat Dec(FStop) until FStop^ = CloseOf(P^);
  if not Flags(FStop + 1, Stop - FStop - 1, True) then
    raise ERegex.Create('Unknown option in regular expression: ' + Pattern);
  if not ValidUtf8(Pattern) then
    raise ERegex.Create('Regular expression with invalid UTF-8');
  FP := P + 1;
  try
    Alternation;
    if FP < FStop then Error('unmatched ")"');
  except
    on E: ERegex do
    begin
      E.Message := E.Message + ' in ' + Pattern;
      raise;
    end;
  end;
  Emit(opMatch);
  SetLength(FProg, FCount);
end;

procedure TRegex.Error(const Msg: string);
begin
  raise ERegex.Create('Regular expression: ' + Msg);
end;

function TRegex.Flags(P: PChar; Len: Integer; Value: Boolean): Boolean;
begin
  Result := False;
  while Len > 0 do
  begin
    case P^ of
      'i': FNoCase := Value;
      'm': FMulti := Value;
      's': FDotAll := Value;
      'x': FFree := Value;
      'u': FUnicode := Value;
      'D': ;
    else
      Exit;
    end;
    Inc(P);
    Dec(Len);
  end;
  Result := True;
end;

procedure TRegex.Emit(Op: TRegexOp; X, Y: Integer);
begin
  Insert(FCount, Op, X, Y);
end;

procedure TRegex.Insert(At: Integer; Op: TRegexOp; X, Y: Integer);
begin
  if FCount >= MaxProgram then Error('too large');
  if FCount = Length(FProg) then SetLength(FProg, FCount * 2 + 32);
  if At < FCount then Move(FProg[At], FProg[At + 1], (FCount - At) * SizeOf(TRegexInst));
  FProg[At].Op := Op;
  FProg[At].X := X;
  FProg[At].Y := Y;
  Inc(FCount);
end;

procedure TRegex.CopyRange(At, Len: Integer);
var
  I: Integer;
begin
  for I := At to At + Len - 1 do Emit(FProg[I].Op, FProg[I].X, FProg[I].Y);
end;

function TRegex.ReadChar: Cardinal;
begin
  if FP >= FStop then Error('ends unexpectedly');
  Result := NextChar(FP, FStop);
end;

procedure TRegex.EmitChar(C: Cardinal);
var
  S: TCharSet;
begin
  if FNoCase and ((UpperChar(C) <> C) or (LowerChar(C) <> C)) then
  begin
    S := Default(TCharSet);
    AddRange(S, C, C);
    EmitSet(S);
  end
  else
    Emit(opChar, Integer(C));
end;

procedure TRegex.EmitSet(var S: TCharSet);
var
  C: Char;
begin
  S.NoCase := FNoCase;
  for C := #0 to #127 do
    if InSet(S, Ord(C) or $80000000) then System.Include(S.Ascii, C);
  SetLength(FSets, Length(FSets) + 1);
  FSets[High(FSets)] := S;
  Emit(opSet, High(FSets));
end;

{ the high bit asks for the full computation, used only to build the ASCII table }
function TRegex.InSet(const S: TCharSet; C: Cardinal): Boolean;
var
  I: Integer;
  U, L: Cardinal;
begin
  if C < 128 then Exit(Chr(C) in S.Ascii);
  C := C and $7FFFFFFF;
  Result := False;
  for I := 0 to High(S.Ranges) do
    if (C >= S.Ranges[I].Lo) and (C <= S.Ranges[I].Hi) then
    begin
      Result := True;
      Break;
    end;
  if not Result and S.NoCase then
  begin
    U := UpperChar(C);
    L := LowerChar(C);
    if (U <> C) or (L <> C) then
      for I := 0 to High(S.Ranges) do
        if ((U >= S.Ranges[I].Lo) and (U <= S.Ranges[I].Hi)) or ((L >= S.Ranges[I].Lo) and (L <= S.Ranges[I].Hi)) then
        begin
          Result := True;
          Break;
        end;
  end;
  if not Result and (S.Cats <> []) then Result := CategoryOf(C) in S.Cats;
  Result := Result <> S.Neg;
end;

procedure TRegex.Alternation;
var
  Start, Len: Integer;
  Jumps: array of Integer;
  I: Integer;
begin
  Inc(FDepth);
  if FDepth > MaxDepth then Error('nested too deeply');
  Jumps := nil;
  Start := FCount;
  Sequence;
  while (FP < FStop) and (FP^ = '|') do
  begin
    Inc(FP);
    Len := FCount - Start;
    Insert(Start, opSplit, 1, Len + 2);
    SetLength(Jumps, Length(Jumps) + 1);
    Jumps[High(Jumps)] := FCount;
    Emit(opJump);
    Start := FCount;
    Sequence;
  end;
  for I := 0 to High(Jumps) do FProg[Jumps[I]].X := FCount - Jumps[I];
  Dec(FDepth);
end;

procedure TRegex.Sequence;
var
  Start: Integer;
begin
  while (FP < FStop) and not (FP^ in ['|', ')']) do
  begin
    if FFree then
    begin
      if FP^ in [#9..#13, ' '] then
      begin
        Inc(FP);
        Continue;
      end;
      if FP^ = '#' then
      begin
        while (FP < FStop) and (FP^ <> #10) do Inc(FP);
        Continue;
      end;
    end;
    Start := FCount;
    Atom;
    Quantifier(Start);
  end;
end;

procedure TRegex.Quantifier(Start: Integer);
var
  Min, Max, Len, I, Finish: Integer;
  Save: PChar;

  function Number: Integer;
  begin
    Result := 0;
    if not (FP^ in ['0'..'9']) then Exit(-1);
    while FP^ in ['0'..'9'] do
    begin
      Result := Result * 10 + Ord(FP^) - 48;
      if Result > 1000 then Error('repetition above 1000');
      Inc(FP);
    end;
  end;

begin
  while FP < FStop do
  begin
    Save := FP;
    case FP^ of
      '*': begin Min := 0; Max := -1; Inc(FP); end;
      '+': begin Min := 1; Max := -1; Inc(FP); end;
      '?': begin Min := 0; Max := 1; Inc(FP); end;
      '{':
        begin
          { without a number, the brace is literal }
          Inc(FP);
          Min := Number;
          Max := Min;
          if (Min >= 0) and (FP^ = ',') then
          begin
            Inc(FP);
            Max := Number;
          end;
          if (Min < 0) or (FP^ <> '}') then
          begin
            FP := Save;
            Exit;
          end;
          Inc(FP);
          if (Max >= 0) and (Max < Min) then Error('reversed repetition range');
        end;
    else
      Exit;
    end;
    if (FP < FStop) and (FP^ = '+') then Error('possessive quantifier not supported');
    if (FP < FStop) and (FP^ = '?') then Inc(FP); { lazy: the answer is the same }
    Len := FCount - Start;
    if Len = 0 then Continue;
    if (Min = 0) and (Max = 0) then
    begin
      FCount := Start;
      Continue;
    end;
    for I := 2 to Min do CopyRange(Start, Len);
    if Max < 0 then
    begin
      if Min = 0 then
      begin
        Insert(Start, opSplit, 1, Len + 2);
        Emit(opJump, -(Len + 1));
      end
      else
        Emit(opSplit, -Len, 1);
    end
    else if Min = 0 then
    begin
      { a? a? a?... each one may skip to the end }
      Finish := Max * (Len + 1);
      Insert(Start, opSplit, 1, Finish);
      for I := 2 to Max do
      begin
        Emit(opSplit, 1, Finish - (I - 1) * (Len + 1));
        CopyRange(Start + 1, Len);
      end;
    end
    else
      for I := Min + 1 to Max do
      begin
        Emit(opSplit, 1, (Max - I + 1) * (Len + 1));
        CopyRange(Start, Len);
      end;
  end;
end;

procedure TRegex.Atom;
begin
  case FP^ of
    '(': Group;
    '[': ParseClass;
    '\': Escape;
    '.':
      begin
        Inc(FP);
        if FDotAll then Emit(opAny) else Emit(opAnyLine);
      end;
    '^':
      begin
        Inc(FP);
        if FMulti then Emit(opLineBegin) else Emit(opBegin);
      end;
    '$':
      begin
        Inc(FP);
        if FMulti then Emit(opLineEnd) else Emit(opEnd);
      end;
    '*', '+', '?': Error('nothing to repeat');
  else
    EmitChar(ReadChar);
  end;
end;

procedure TRegex.Group;
var
  Look, Start: Integer;
  Neg, OldCase, OldMulti, OldAll, OldFree: Boolean;
  P: PChar;
begin
  Inc(FP);
  Look := -1;
  Neg := False;
  OldCase := FNoCase; OldMulti := FMulti; OldAll := FDotAll; OldFree := FFree;
  if (FP < FStop) and (FP^ = '*') then Error('verb (*...) not supported');
  if (FP < FStop) and (FP^ = '?') then
  begin
    Inc(FP);
    case FP^ of
      ':': Inc(FP);
      '=', '!':
        begin
          Neg := FP^ = '!';
          Inc(FP);
          Look := FCount;
          Emit(opAhead);
        end;
      'P', '<', '''':
        begin
          if FP^ = 'P' then Inc(FP);
          if (FP^ = '<') and (FP[1] in ['=', '!']) then Error('lookbehind not supported');
          if not (FP^ in ['<', '''']) then Error('group not supported');
          Inc(FP);
          if not (FP^ in ['a'..'z', 'A'..'Z', '_']) then Error('invalid group name');
          while FP^ in ['a'..'z', 'A'..'Z', '0'..'9', '_'] do Inc(FP);
          if not (FP^ in ['>', '''']) then Error('invalid group name');
          Inc(FP);
        end;
    else
      P := FP;
      while FP^ in ['a'..'z'] do Inc(FP);
      if not Flags(P, FP - P, True) then Error('group not supported');
      if FP^ = '-' then
      begin
        Inc(FP);
        P := FP;
        while FP^ in ['a'..'z'] do Inc(FP);
        if not Flags(P, FP - P, False) then Error('group not supported');
      end;
      if FP^ = ')' then
      begin
        { (?i) applies until the end of the enclosing group }
        Inc(FP);
        Exit;
      end;
      if FP^ <> ':' then Error('group not supported');
      Inc(FP);
    end;
  end;
  Start := FCount;
  Alternation;
  if (FP >= FStop) or (FP^ <> ')') then Error('missing ")"');
  Inc(FP);
  FNoCase := OldCase; FMulti := OldMulti; FDotAll := OldAll; FFree := OldFree;
  if Look >= 0 then
  begin
    Emit(opMatch);
    if Neg then FProg[Look].Op := opNotAhead;
    FProg[Look].X := Start - Look;
    FProg[Look].Y := FCount - Look;
  end;
end;

{ \d \w \s \h and their negations }
function TRegex.ClassEscape(C: Char; var S: TCharSet): Boolean;
var
  T: TCharSet;
  I: Integer;
  Next: Cardinal;
begin
  Result := True;
  T := Default(TCharSet);
  { ranges in ascending order, for negation }
  case C of
    'd', 'D':
      if FUnicode then T.Cats := [UGC_DecimalNumber]
      else AddRange(T, Ord('0'), Ord('9'));
    'w', 'W':
      if FUnicode then
      begin
        T.Cats := catLetter + catMark + catNumber;
        AddRange(T, Ord('_'), Ord('_'));
      end
      else
      begin
        AddRange(T, Ord('0'), Ord('9'));
        AddRange(T, Ord('A'), Ord('Z'));
        AddRange(T, Ord('_'), Ord('_'));
        AddRange(T, Ord('a'), Ord('z'));
      end;
    's', 'S', 'h', 'H':
      begin
        if C in ['s', 'S'] then AddRange(T, 9, 13) else AddRange(T, 9, 9);
        AddRange(T, 32, 32);
        if FUnicode or (C in ['h', 'H']) then
        begin
          if C in ['s', 'S'] then AddRange(T, $85, $85);
          AddRange(T, $A0, $A0);
          AddRange(T, $1680, $1680);
          AddRange(T, $2000, $200A);
          if C in ['s', 'S'] then AddRange(T, $2028, $2029);
          AddRange(T, $202F, $202F);
          AddRange(T, $205F, $205F);
          AddRange(T, $3000, $3000);
        end;
      end;
  else
    Exit(False);
  end;
  if C in ['a'..'z'] then
  begin
    S.Cats := S.Cats + T.Cats;
    for I := 0 to High(T.Ranges) do AddRange(S, T.Ranges[I].Lo, T.Ranges[I].Hi);
  end
  else if T.Cats <> [] then
  begin
    { "_" (connector punctuation) stays out of \W }
    T.Cats := [0..29] - T.Cats;
    if C = 'W' then System.Exclude(T.Cats, UGC_ConnectPunctuation);
    S.Cats := S.Cats + T.Cats;
  end
  else
  begin
    Next := 0;
    for I := 0 to High(T.Ranges) do
    begin
      if T.Ranges[I].Lo > Next then AddRange(S, Next, T.Ranges[I].Lo - 1);
      Next := T.Ranges[I].Hi + 1;
    end;
    AddRange(S, Next, $10FFFF);
  end;
end;

{ FP after \p or \P }
procedure TRegex.Category(Negated: Boolean; var S: TCharSet);
const
  Names: array[0..29] of string[2] = ('Lu', 'Ll', 'Lt', 'Lm', 'Lo', 'Mn', 'Mc', 'Me', 'Nd', 'Nl', 'No', 'Pc', 'Pd',
    'Ps', 'Pe', 'Pi', 'Pf', 'Po', 'Sm', 'Sc', 'Sk', 'So', 'Zs', 'Zl', 'Zp', 'Cc', 'Cf', 'Cs', 'Co', 'Cn');
var
  Name: string;
  I: Integer;
  Cats: TCategories;
begin
  if FP^ = '{' then
  begin
    Inc(FP);
    if FP^ = '^' then
    begin
      Negated := not Negated;
      Inc(FP);
    end;
    Name := '';
    while (FP < FStop) and (FP^ <> '}') do
    begin
      Name := Name + FP^;
      Inc(FP);
    end;
    if FP >= FStop then Error('unterminated \p{');
    Inc(FP);
  end
  else
  begin
    if FP >= FStop then Error('ends unexpectedly');
    Name := FP^;
    Inc(FP);
  end;
  Cats := [];
  for I := 0 to 29 do
    if (Names[I] = Name) or ((Length(Name) = 1) and (Names[I][1] = Name[1])) then System.Include(Cats, I);
  if Name = 'L&' then Cats := [0..2];
  if Cats = [] then Error('unknown category: ' + Name);
  if Negated then Cats := [0..29] - Cats;
  S.Cats := S.Cats + Cats;
end;

{ escape that stands for a single character; FP already past the letter }
function TRegex.EscapedChar(C: Char): Cardinal;
var
  Digits, Max: Integer;
  Braces: Boolean;
begin
  case C of
    'n': Exit(10);
    'r': Exit(13);
    't': Exit(9);
    'f': Exit(12);
    'e': Exit(27);
    'x':
      begin
        Braces := FP^ = '{';
        if Braces then
        begin
          Inc(FP);
          Max := 6;
        end
        else
          Max := 2;
        Result := 0;
        Digits := 0;
        while (Digits < Max) and (FP < FStop) and (FP^ in ['0'..'9', 'a'..'f', 'A'..'F']) do
        begin
          case FP^ of
            '0'..'9': Result := Result * 16 + Ord(FP^) - 48;
            'a'..'f': Result := Result * 16 + Ord(FP^) - 87;
          else
            Result := Result * 16 + Ord(FP^) - 55;
          end;
          Inc(FP);
          Inc(Digits);
        end;
        if (Digits = 0) or (Result > $10FFFF) then Error('invalid \x');
        if Braces then
        begin
          if FP^ <> '}' then Error('unterminated \x{');
          Inc(FP);
        end;
        Exit;
      end;
    '1'..'9': Error('reference \' + C + ' not supported');
    '0', 'a'..'d', 'g'..'m', 'o'..'q', 's', 'u'..'w', 'y', 'z', 'A'..'Z': Error('escape \' + C + ' not supported');
  end;
  { punctuation, or a non-ASCII character }
  Dec(FP);
  Result := NextChar(FP, FStop);
end;

procedure TRegex.Escape;
var
  C: Char;
  S: TCharSet;
begin
  Inc(FP);
  if FP >= FStop then Error('ends with "\"');
  C := FP^;
  Inc(FP);
  S := Default(TCharSet);
  case C of
    'b': Emit(opWord);
    'B': Emit(opNotWord);
    'A': Emit(opBegin);
    'z', 'Z': Emit(opEnd);
    'p', 'P':
      begin
        Category(C = 'P', S);
        EmitSet(S);
      end;
  else
    if ClassEscape(C, S) then EmitSet(S)
    else EmitChar(EscapedChar(C));
  end;
end;

procedure TRegex.ParseClass;
var
  S: TCharSet;
  Lo, Hi: Cardinal;
  First, Single: Boolean;
  C: Char;
  Name: string;
  P: PChar;

  { one item; Single = False if it was already added to the set }
  function Item: Cardinal;
  begin
    Single := True;
    Result := 0;
    if FP^ <> '\' then Exit(ReadChar);
    Inc(FP);
    if FP >= FStop then Error('ends with "\"');
    C := FP^;
    Inc(FP);
    if C = 'b' then Exit(8);
    if C in ['p', 'P'] then
    begin
      Category(C = 'P', S);
      Single := False;
    end
    else if ClassEscape(C, S) then Single := False
    else Result := EscapedChar(C);
  end;

begin
  S := Default(TCharSet);
  Inc(FP);
  if (FP < FStop) and (FP^ = '^') then
  begin
    S.Neg := True;
    Inc(FP);
  end;
  First := True;
  while True do
  begin
    if FP >= FStop then Error('missing "]"');
    if (FP^ = ']') and not First then Break;
    First := False;
    if (FP^ = '[') and (FP + 1 < FStop) and (FP[1] = ':') then
    begin
      P := FP + 2;
      while (P < FStop) and (P^ in ['a'..'z']) do Inc(P);
      if (P + 1 < FStop) and (P^ = ':') and (P[1] = ']') then
      begin
        SetString(Name, FP + 2, P - FP - 2);
        FP := P + 2;
        case Name of
          'digit': AddRange(S, 48, 57);
          'alpha': begin AddRange(S, 65, 90); AddRange(S, 97, 122); end;
          'alnum': begin AddRange(S, 48, 57); AddRange(S, 65, 90); AddRange(S, 97, 122); end;
          'word': begin AddRange(S, 48, 57); AddRange(S, 65, 90); AddRange(S, 97, 122); AddRange(S, 95, 95); end;
          'upper': AddRange(S, 65, 90);
          'lower': AddRange(S, 97, 122);
          'xdigit': begin AddRange(S, 48, 57); AddRange(S, 65, 70); AddRange(S, 97, 102); end;
          'space': begin AddRange(S, 9, 13); AddRange(S, 32, 32); end;
          'punct': begin AddRange(S, 33, 47); AddRange(S, 58, 64); AddRange(S, 91, 96); AddRange(S, 123, 126); end;
        else
          Error('class [:' + Name + ':] unknown');
        end;
        Continue;
      end;
    end;
    Lo := Item;
    if not Single then Continue;
    Hi := Lo;
    if (FP + 1 < FStop) and (FP^ = '-') and (FP[1] <> ']') then
    begin
      Inc(FP);
      Hi := Item;
      if not Single then Error('invalid range');
      if Hi < Lo then Error('reversed range');
    end;
    AddRange(S, Lo, Hi);
  end;
  Inc(FP);
  EmitSet(S);
end;

{ ---------- running ---------- }

function TRegex.IsWordAt(P, First, Last: PChar; Before: Boolean): Boolean;
var
  C: Cardinal;
begin
  if Before then
  begin
    if P = First then Exit(False);
    Dec(P);
    while (P > First) and (Ord(P^) and $C0 = $80) do Dec(P);
  end
  else if P >= Last then
    Exit(False);
  if P^ < #128 then Exit(P^ in ['0'..'9', 'A'..'Z', '_', 'a'..'z']);
  if not FUnicode then Exit(False);
  C := NextChar(P, Last);
  Result := (C <> BadChar) and (CategoryOf(C) in catLetter + catMark + catNumber);
end;

function TRegex.Run(Start: Integer; P, First, Last: PChar; Anchored: Boolean; var Steps: Integer): TRegexResult;
const
  SmallSize = 64;
var
  Small: array[0..SmallSize * 5 - 1] of Integer;
  Big: array of Integer;
  Cur, Nxt, Swap, Stack, Mark: PInteger;
  CurCount, NxtCount, Gen, I, Pc: Integer;
  C: Cardinal;
  At: PChar;
  Ok: Boolean;

  { follows the paths that do not consume a character, at position At }
  function Follow(FromPc: Integer): TRegexResult;
  var
    Top, X: Integer;
    Pass: Boolean;
    R: TRegexResult;
    Inst: ^TRegexInst;
  begin
    Result := rmNo;
    Stack[0] := FromPc;
    Top := 1;
    while Top > 0 do
    begin
      Dec(Top);
      X := Stack[Top];
      if Mark[X] = Gen then Continue;
      Mark[X] := Gen;
      Inc(Steps);
      if Steps > MaxSteps then Exit(rmLimit);
      Inst := @FProg[X];
      Pass := False;
      case Inst^.Op of
        opMatch: Exit(rmYes);
        opJump:
          begin
            Stack[Top] := X + Inst^.X;
            Inc(Top);
          end;
        opSplit:
          begin
            Stack[Top] := X + Inst^.Y;
            Stack[Top + 1] := X + Inst^.X;
            Inc(Top, 2);
          end;
        opBegin: Pass := At = First;
        opEnd: Pass := At = Last;
        opLineBegin: Pass := (At = First) or (At[-1] = #10);
        opLineEnd: Pass := (At = Last) or (At^ = #10);
        opWord: Pass := IsWordAt(At, First, Last, True) <> IsWordAt(At, First, Last, False);
        opNotWord: Pass := IsWordAt(At, First, Last, True) = IsWordAt(At, First, Last, False);
        opAhead, opNotAhead:
          begin
            R := Run(X + Inst^.X, At, First, Last, True, Steps);
            if R = rmLimit then Exit(rmLimit);
            if (R = rmYes) = (Inst^.Op = opAhead) then
            begin
              Stack[Top] := X + Inst^.Y;
              Inc(Top);
            end;
          end;
      else
        Nxt[NxtCount] := X;
        Inc(NxtCount);
      end;
      if Pass then
      begin
        Stack[Top] := X + 1;
        Inc(Top);
      end;
    end;
  end;

begin
  Big := nil;
  { preparing the memory has a cost too: a (?=...) inside a huge pattern does this for every character }
  Inc(Steps, FCount shr 3);
  if FCount <= SmallSize then Cur := @Small[0]
  else
  begin
    SetLength(Big, FCount * 5);
    Cur := @Big[0];
  end;
  Nxt := Cur + FCount;
  Mark := Nxt + FCount;
  Stack := Mark + FCount; { each instruction enters once and pushes at most 2 }
  FillChar(Mark^, FCount * SizeOf(Integer), 0);
  CurCount := 0;
  NxtCount := 0;
  Gen := 1;
  At := P;
  Result := Follow(Start);
  if Result <> rmNo then Exit;
  while At < Last do
  begin
    Swap := Cur; Cur := Nxt; Nxt := Swap;
    CurCount := NxtCount;
    NxtCount := 0;
    if (CurCount = 0) and Anchored then Exit(rmNo);
    C := NextChar(At, Last);
    if C = BadChar then Exit(rmLimit);
    Inc(Gen);
    for I := 0 to CurCount - 1 do
    begin
      Pc := Cur[I];
      case FProg[Pc].Op of
        opChar: Ok := Cardinal(FProg[Pc].X) = C;
        opSet: Ok := InSet(FSets[FProg[Pc].X], C);
        opAny: Ok := True;
      else
        Ok := C <> 10;
      end;
      if Ok then
      begin
        Result := Follow(Pc + 1);
        if Result <> rmNo then Exit;
      end;
    end;
    if not Anchored then
    begin
      Result := Follow(Start);
      if Result <> rmNo then Exit;
    end;
  end;
end;

function TRegex.Match(const S: string): TRegexResult;
var
  Budget: Integer;
begin
  Budget := MaxSteps;
  Result := Match(S, Budget);
end;

function TRegex.Match(const S: string; var Budget: Integer): TRegexResult;
var
  P: PChar;
  Steps, Start: Integer;
begin
  if Budget <= 0 then Exit(rmLimit);
  { Run stops at MaxSteps: start counting from what was already spent }
  Start := MaxSteps - Budget;
  if Start < 0 then Start := 0;
  Steps := Start;
  P := PChar(S);
  Result := Run(0, P, P, P + Length(S), FProg[0].Op = opBegin, Steps);
  Dec(Budget, Steps - Start);
end;

end.
