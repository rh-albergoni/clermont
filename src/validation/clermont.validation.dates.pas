{ Dates for the validation rules: free-form and format-based parsing.
  Instants in microseconds since 1970 (UTC). A date without a time zone uses the server time zone. }
unit Clermont.Validation.Dates;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, DateUtils;

type
  TMoment = Int64;

{ Accepts: 2026-12-31, 2026/12/31, 12/31/2026 (month first), 31-12-2026, 31.12.2026, 2026-12;
  time 10:30[:15[.5]] after a space or T, with Z, UTC, GMT or -03:00; @timestamp;
  now, today, midnight, noon, tomorrow, yesterday; +7 days, -18 years, 2 weeks ago, next month, last year.
  HasDate: a date is written out (day, month, year), which the "date" rule requires.
  Base: the "now" for relative dates (local time). }
function ParseDate(const S: string; Base: TDateTime; out M: TMoment; out HasDate: Boolean): Boolean;

{ Format letters: d j m n M F D l Y y H G h g i s v u A a P p O T U, literals and \x.
  Checks the length, the leading zeros and whether the day exists. }
function ParseDateFormat(const Format, S: string; out M: TMoment): Boolean;
{ unsupported letter in the format, or #0 }
function BadDateFormat(const Format: string): Char;
{ instant of a local date }
function MomentOf(Local: TDateTime): TMoment;

implementation

const
  Second = Int64(1000000);
  Day = 86400 * Second;
  Months: array[1..12] of string = ('January', 'February', 'March', 'April', 'May', 'June', 'July', 'August',
    'September', 'October', 'November', 'December');
  Days: array[0..6] of string = ('Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday');

{ days since 1970-01-01, Gregorian calendar }
function DaysFromCivil(Y, M, D: Int64): Int64;
var
  Was, Yoe, Doy: Int64;
begin
  if M <= 2 then Dec(Y);
  if Y >= 0 then Was := Y div 400 else Was := (Y - 399) div 400;
  Yoe := Y - Was * 400;
  if M > 2 then Doy := (153 * (M - 3) + 2) div 5 + D - 1
  else Doy := (153 * (M + 9) + 2) div 5 + D - 1;
  Result := Was * 146097 + Yoe * 365 + Yoe div 4 - Yoe div 100 + Doy - 719468;
end;

function DaysIn(Y, M: Integer): Integer;
begin
  Result := 31;
  case M of
    4, 6, 9, 11: Result := 30;
    2: if IsLeapYear(Word(Y)) then Result := 29 else Result := 28;
  end;
end;

function ValidDay(Y, M, D: Integer): Boolean;
begin
  Result := (Y >= 0) and (Y <= 9999) and (M >= 1) and (M <= 12) and (D >= 1) and (D <= DaysIn(Y, M));
end;

function LocalOffset: Int64;
begin
  Result := Int64(GetLocalTimeOffset) * 60 * Second;
end;

function MomentOf(Local: TDateTime): TMoment;
var
  Y, M, D: Word;
begin
  DecodeDate(Local, Y, M, D);
  Result := DaysFromCivil(Y, M, D) * Day + Int64(MilliSecondOfTheDay(Local)) * 1000 + LocalOffset;
end;

function ParseDate(const S: string; Base: TDateTime; out M: TMoment; out HasDate: Boolean): Boolean;
var
  T: string;
  P: PChar;
  Y, Mo, D: Int64;          { written-out date }
  Time, Offset: Int64;
  AddY, AddM, AddD, AddT: Int64;
  TimeSet, ZoneSet: Boolean;
  Yy, Mm, Dd: Word;
  Word_: string;

  procedure SetTime(V: Int64);
  begin
    Time := V;
    TimeSet := True;
  end;

  function Digits(Min, Max: Integer; out V: Int64): Boolean;
  var
    N: Integer;
  begin
    V := 0;
    N := 0;
    while (P^ in ['0'..'9']) and (N < Max) do
    begin
      V := V * 10 + Ord(P^) - 48;
      Inc(P);
      Inc(N);
    end;
    Result := (N >= Min) and not (P^ in ['0'..'9']);
  end;

  { time zone right after the time }
  function Zone: Boolean;
  var
    H, N: Int64;
    Neg: Boolean;
    Q: PChar;
  begin
    Result := True;
    Q := P;
    while Q^ = ' ' do Inc(Q);
    if (Q^ = 'z') and not (Q[1] in ['a'..'z']) then
    begin
      P := Q + 1;
      ZoneSet := True;
    end
    else if ((StrLComp(Q, 'utc', 3) = 0) or (StrLComp(Q, 'gmt', 3) = 0)) and not (Q[3] in ['a'..'z', '+', '-']) then
    begin
      P := Q + 3;
      ZoneSet := True;
    end
    else if (P^ in ['+', '-']) and (P[1] in ['0'..'9']) and (P[2] in ['0'..'9']) then
    begin
      Neg := P^ = '-';
      H := (Ord(P[1]) - 48) * 10 + Ord(P[2]) - 48;
      Inc(P, 3);
      if P^ = ':' then Inc(P);
      N := 0;
      if P^ in ['0'..'9'] then
        if not Digits(2, 2, N) then Exit(False);
      if (H > 14) or (N > 59) then Exit(False);
      Offset := (H * 60 + N) * 60 * Second;
      { local = UTC + offset }
      if not Neg then Offset := -Offset;
      ZoneSet := True;
    end;
  end;

  { hour already read; P at the ":" }
  function Clock(H: Int64): Boolean;
  var
    N, Sec, Frac, Scale: Int64;
  begin
    Inc(P);
    if TimeSet or not Digits(2, 2, N) then Exit(False);
    Sec := 0;
    Frac := 0;
    if P^ = ':' then
    begin
      Inc(P);
      if not Digits(2, 2, Sec) then Exit(False);
      if P^ in ['.', ','] then
      begin
        Inc(P);
        if not (P^ in ['0'..'9']) then Exit(False);
        Scale := 100000;
        while P^ in ['0'..'9'] do
        begin
          Inc(Frac, (Ord(P^) - 48) * Scale);
          Scale := Scale div 10;
          Inc(P);
        end;
      end;
    end;
    if (H > 23) or (N > 59) or (Sec > 59) then Exit(False);
    SetTime(((H * 60 + N) * 60 + Sec) * Second + Frac);
    Result := Zone;
  end;

  function DateIs(AY, AM, AD: Int64): Boolean;
  begin
    Result := not HasDate and ValidDay(AY, AM, AD);
    Y := AY;
    Mo := AM;
    D := AD;
    HasDate := True;
    if not TimeSet then Time := 0;
  end;

  function ReadWord: string;
  var
    Q: PChar;
  begin
    Q := P;
    while P^ in ['a'..'z'] do Inc(P);
    SetString(Result, Q, P - Q);
  end;

  function Relative(N: Int64; const U: string): Boolean;
  begin
    Result := True;
    { the limit prevents overflow }
    if Abs(N) > 1000000 then Exit(False);
    case U of
      'sec', 'secs', 'second', 'seconds': Inc(AddT, N * Second);
      'min', 'mins', 'minute', 'minutes': Inc(AddT, N * 60 * Second);
      'hour', 'hours': Inc(AddT, N * 3600 * Second);
      'day', 'days': Inc(AddD, N);
      'week', 'weeks': Inc(AddD, N * 7);
      'fortnight', 'fortnights': Inc(AddD, N * 14);
      'month', 'months': Inc(AddM, N);
      'year', 'years': Inc(AddY, N);
    else
      Result := False;
    end;
  end;

  function NumberItem: Boolean;
  var
    A, B, C: Int64;
    Sep: Char;
    Start: PChar;
    Neg, Signed: Boolean;
  begin
    Result := False;
    Neg := False;
    Signed := P^ in ['+', '-'];
    while P^ in ['+', '-'] do
    begin
      if P^ = '-' then Neg := not Neg;
      Inc(P);
    end;
    Start := P;
    if not Digits(1, 9, A) then Exit;
    if not Signed then
    begin
      Sep := P^;
      if Sep = ':' then
      begin
        if P - Start > 2 then Exit;
        Exit(Clock(A));
      end;
      if (Sep in ['-', '/', '.']) and (P[1] in ['0'..'9']) then
      begin
        if P - Start = 4 then
        begin
          { year first }
          if Sep = '.' then Exit;
          Inc(P);
          if not Digits(1, 2, B) then Exit;
          if P^ <> Sep then Exit((Sep = '-') and DateIs(A, B, 1));
          Inc(P);
          { 2026-12-31T10:00 }
          if not Digits(1, 2, C) or not DateIs(A, B, C) then Exit;
        end
        else
        begin
          if P - Start > 2 then Exit;
          Inc(P);
          if not Digits(1, 2, B) or (P^ <> Sep) then Exit;
          Inc(P);
          if not Digits(4, 4, C) then Exit;
          if Sep = '/' then Result := DateIs(C, A, B) else Result := DateIs(C, B, A);
          if not Result then Exit;
        end;
        if (P^ = 't') and (P[1] in ['0'..'9']) then
        begin
          Inc(P);
          if not Digits(2, 2, A) or (P^ <> ':') then Exit(False);
          Exit(Clock(A));
        end;
        Exit(True);
      end;
    end;
    while P^ = ' ' do Inc(P);
    Word_ := ReadWord;
    if Neg then A := -A;
    Result := (Word_ <> '') and Relative(A, Word_);
  end;

begin
  M := 0;
  HasDate := False;
  if (S = '') or (Length(S) > 100) or (StrLen(PChar(S)) <> SizeUInt(Length(S))) then Exit(False);
  T := LowerCase(Trim(S));
  P := PChar(T);
  AddY := 0; AddM := 0; AddD := 0; AddT := 0;
  Offset := 0;
  TimeSet := False;
  ZoneSet := False;
  if P^ = '@' then
  begin
    Inc(P);
    AddY := 1;
    if P^ = '-' then
    begin
      AddY := -1;
      Inc(P);
    end;
    Result := Digits(1, 12, M) and (P^ = #0);
    M := M * AddY * Second;
    Exit;
  end;
  DecodeDate(Base, Yy, Mm, Dd);
  Y := Yy; Mo := Mm; D := Dd;
  Time := Int64(MilliSecondOfTheDay(Base)) * 1000;
  Result := False;
  while P^ <> #0 do
  begin
    case P^ of
      ' ', #9, ',': Inc(P);
      '0'..'9', '+', '-': if not NumberItem then Exit;
      'a'..'z':
        begin
          Word_ := ReadWord;
          case Word_ of
            'now': ;
            'today', 'midnight': SetTime(0);
            'noon': SetTime(12 * 3600 * Second);
            'tomorrow': begin SetTime(0); Inc(AddD); end;
            'yesterday': begin SetTime(0); Dec(AddD); end;
            'ago':
              begin
                AddY := -AddY; AddM := -AddM; AddD := -AddD; AddT := -AddT;
              end;
            'next', 'last', 'previous':
              begin
                while P^ = ' ' do Inc(P);
                if Word_ = 'next' then
                begin
                  if not Relative(1, ReadWord) then Exit;
                end
                else if not Relative(-1, ReadWord) then
                  Exit;
              end;
          else
            Exit;
          end;
        end;
    else
      Exit;
    end;
  end;
  { months overflow into the year; extra days roll into the next month }
  Mo := Mo - 1 + AddM;
  Y := Y + AddY + Mo div 12;
  Mo := Mo mod 12;
  if Mo < 0 then
  begin
    Inc(Mo, 12);
    Dec(Y);
  end;
  if (Y < -9999) or (Y > 99999) then Exit;
  M := (DaysFromCivil(Y, Mo + 1, D) + AddD) * Day + Time + AddT;
  if ZoneSet then Inc(M, Offset) else Inc(M, LocalOffset);
  Result := True;
end;

function BadDateFormat(const Format: string): Char;
var
  I: Integer;
begin
  I := 1;
  while I <= Length(Format) do
  begin
    if Format[I] = '\' then Inc(I)
    else if (Format[I] in ['a'..'z', 'A'..'Z']) and
      not (Format[I] in ['d', 'j', 'm', 'n', 'M', 'F', 'D', 'l', 'Y', 'y', 'H', 'G', 'h', 'g', 'i', 's', 'v', 'u', 'A', 'a',
        'P', 'p', 'O', 'T', 'U']) then
      Exit(Format[I]);
    Inc(I);
  end;
  Result := #0;
end;

function ParseDateFormat(const Format, S: string; out M: TMoment): Boolean;
var
  F, P: PChar;
  Y, Mo, D, H, N, Sec, Frac, Offset: Int64;
  WeekDay, Half, I: Integer;
  HasZone, Neg, Unix: Boolean;
  Start: PChar;
  V: Int64;

  function Fixed(Len: Integer; out X: Int64): Boolean;
  var
    K: Integer;
  begin
    X := 0;
    for K := 1 to Len do
    begin
      if not (P^ in ['0'..'9']) then Exit(False);
      X := X * 10 + Ord(P^) - 48;
      Inc(P);
    end;
    Result := True;
  end;

  { no leading zero, up to 2 digits }
  function Loose(out X: Int64): Boolean;
  begin
    X := 0;
    if not (P^ in ['0'..'9']) then Exit(False);
    X := Ord(P^) - 48;
    Inc(P);
    if (P^ in ['0'..'9']) and (X > 0) then
    begin
      X := X * 10 + Ord(P^) - 48;
      Inc(P);
    end;
    Result := True;
  end;

  function Name(const List: array of string; Short: Boolean): Integer;
  var
    K, L: Integer;
  begin
    for K := 0 to High(List) do
    begin
      L := Length(List[K]);
      if Short then L := 3;
      if StrLComp(P, PChar(List[K]), L) = 0 then
      begin
        Inc(P, L);
        Exit(K);
      end;
    end;
    Result := -1;
  end;

begin
  Result := False;
  M := 0;
  if StrLen(PChar(S)) <> SizeUInt(Length(S)) then Exit;
  Y := 1970; Mo := 1; D := 1; H := 0; N := 0; Sec := 0; Frac := 0; Offset := 0;
  WeekDay := -1;
  Half := -1;
  HasZone := False;
  Unix := False;
  F := PChar(Format);
  P := PChar(S);
  while F^ <> #0 do
  begin
    case F^ of
      'd': if not Fixed(2, D) then Exit;
      'j': if not Loose(D) then Exit;
      'm': if not Fixed(2, Mo) then Exit;
      'n': if not Loose(Mo) then Exit;
      'M', 'F':
        begin
          I := Name(Months, F^ = 'M');
          if I < 0 then Exit;
          Mo := I + 1;
        end;
      'D', 'l':
        begin
          WeekDay := Name(Days, F^ = 'D');
          if WeekDay < 0 then Exit;
        end;
      'Y': if not Fixed(4, Y) then Exit;
      'y':
        begin
          if not Fixed(2, Y) then Exit;
          if Y < 70 then Inc(Y, 2000) else Inc(Y, 1900);
        end;
      'H': if not Fixed(2, H) or (H > 23) then Exit;
      'G': if not Loose(H) or (H > 23) then Exit;
      'h', 'g':
        begin
          if F^ = 'h' then
          begin
            if not Fixed(2, H) then Exit;
          end
          else if not Loose(H) then
            Exit;
          if (H < 1) or (H > 12) then Exit;
          if Half < 0 then Half := 0;
        end;
      'i': if not Fixed(2, N) or (N > 59) then Exit;
      's': if not Fixed(2, Sec) or (Sec > 59) then Exit;
      'v':
        begin
          if not Fixed(3, Frac) then Exit;
          Frac := Frac * 1000;
        end;
      'u': if not Fixed(6, Frac) then Exit;
      'A', 'a':
        begin
          if (P^ = 'A') and (F^ = 'A') and (P[1] = 'M') or (P^ = 'a') and (F^ = 'a') and (P[1] = 'm') then Half := 1
          else if (P^ = 'P') and (F^ = 'A') and (P[1] = 'M') or (P^ = 'p') and (F^ = 'a') and (P[1] = 'm') then Half := 2
          else Exit;
          Inc(P, 2);
        end;
      'P', 'p', 'O', 'T':
        begin
          HasZone := True;
          if (P^ = 'Z') and (F^ in ['p', 'T']) then Inc(P)
          else if (F^ = 'T') and ((StrLComp(P, 'UTC', 3) = 0) or (StrLComp(P, 'GMT', 3) = 0)) then Inc(P, 3)
          else
          begin
            if not (P^ in ['+', '-']) then Exit;
            Neg := P^ = '-';
            Inc(P);
            if not Fixed(2, V) or (V > 14) then Exit;
            Offset := V * 60;
            if F^ <> 'O' then
            begin
              if P^ <> ':' then Exit;
              Inc(P);
            end;
            if not Fixed(2, V) or (V > 59) then Exit;
            Offset := (Offset + V) * 60 * Second;
            if not Neg then Offset := -Offset;
          end;
        end;
      'U':
        begin
          Neg := P^ = '-';
          if Neg then Inc(P);
          Start := P;
          V := 0;
          while (P^ in ['0'..'9']) and (P - Start < 12) do
          begin
            V := V * 10 + Ord(P^) - 48;
            Inc(P);
          end;
          if (P = Start) or ((Start^ = '0') and (P - Start > 1)) then Exit;
          if Neg then V := -V;
          M := V * Second;
          Unix := True;
        end;
      '\':
        begin
          Inc(F);
          if (F^ = #0) or (P^ <> F^) then Exit;
          Inc(P);
        end;
    else
      if P^ <> F^ then Exit;
      Inc(P);
    end;
    Inc(F);
  end;
  if P^ <> #0 then Exit;
  if Unix then Exit(True);
  if not ValidDay(Y, Mo, D) then Exit;
  { 12 AM = 0h; 12 PM = 12h }
  if Half >= 0 then
  begin
    if H = 12 then H := 0;
    if Half = 2 then Inc(H, 12);
  end;
  V := DaysFromCivil(Y, Mo, D);
  if (WeekDay >= 0) and ((((V + 4) mod 7) + 7) mod 7 <> WeekDay) then Exit;
  M := V * Day + ((H * 60 + N) * 60 + Sec) * Second + Frac;
  if HasZone then Inc(M, Offset) else Inc(M, LocalOffset);
  Result := True;
end;

end.
