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
function ParseDate(const Text: string; Base: TDateTime; out Moment: TMoment; out HasDate: Boolean): Boolean;

{ Format letters: d j m n M F D l Y y H G h g i s v u A a P p O T U, literals and \x.
  Checks the length, the leading zeros and whether the day exists. }
function ParseDateFormat(const Format, Text: string; out Moment: TMoment): Boolean;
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
function DaysFromCivil(Year, Month, Day: Int64): Int64;
var
  Era, Yoe, Doy: Int64;
begin
  if Month <= 2 then Dec(Year);
  if Year >= 0 then Era := Year div 400 else Era := (Year - 399) div 400;
  Yoe := Year - Era * 400;
  if Month > 2 then Doy := (153 * (Month - 3) + 2) div 5 + Day - 1
  else Doy := (153 * (Month + 9) + 2) div 5 + Day - 1;
  Result := Era * 146097 + Yoe * 365 + Yoe div 4 - Yoe div 100 + Doy - 719468;
end;

function DaysIn(Year, Month: Integer): Integer;
begin
  Result := 31;
  case Month of
    4, 6, 9, 11: Result := 30;
    2: if IsLeapYear(Word(Year)) then Result := 29 else Result := 28;
  end;
end;

function ValidDay(Year, Month, Day: Integer): Boolean;
begin
  Result := (Year >= 0) and (Year <= 9999) and (Month >= 1) and (Month <= 12) and (Day >= 1) and (Day <= DaysIn(Year, Month));
end;

function LocalOffset: Int64;
begin
  Result := Int64(GetLocalTimeOffset) * 60 * Second;
end;

function MomentOf(Local: TDateTime): TMoment;
var
  Year, Month, Days: Word;
begin
  DecodeDate(Local, Year, Month, Days);
  Result := DaysFromCivil(Year, Month, Days) * Day + Int64(MilliSecondOfTheDay(Local)) * 1000 + LocalOffset;
end;

function ParseDate(const Text: string; Base: TDateTime; out Moment: TMoment; out HasDate: Boolean): Boolean;
var
  Part: string;
  Cursor: PChar;
  Year, Mo, Days: Int64;          { written-out date }
  Time, Offset: Int64;
  AddY, AddM, AddD, AddT: Int64;
  TimeSet, ZoneSet: Boolean;
  Yy, Mm, Dd: Word;
  Word_: string;

  procedure SetTime(Value: Int64);
  begin
    Time := Value;
    TimeSet := True;
  end;

  function Digits(Min, Max: Integer; out Value: Int64): Boolean;
  var
    Count: Integer;
  begin
    Value := 0;
    Count := 0;
    while (Cursor^ in ['0'..'9']) and (Count < Max) do
    begin
      Value := Value * 10 + Ord(Cursor^) - 48;
      Inc(Cursor);
      Inc(Count);
    end;
    Result := (Count >= Min) and not (Cursor^ in ['0'..'9']);
  end;

  { time zone right after the time }
  function Zone: Boolean;
  var
    Hour, Minute: Int64;
    Neg: Boolean;
    Scan: PChar;
  begin
    Result := True;
    Scan := Cursor;
    while Scan^ = ' ' do Inc(Scan);
    if (Scan^ = 'z') and not (Scan[1] in ['a'..'z']) then
    begin
      Cursor := Scan + 1;
      ZoneSet := True;
    end
    else if ((StrLComp(Scan, 'utc', 3) = 0) or (StrLComp(Scan, 'gmt', 3) = 0)) and not (Scan[3] in ['a'..'z', '+', '-']) then
    begin
      Cursor := Scan + 3;
      ZoneSet := True;
    end
    else if (Cursor^ in ['+', '-']) and (Cursor[1] in ['0'..'9']) and (Cursor[2] in ['0'..'9']) then
    begin
      Neg := Cursor^ = '-';
      Hour := (Ord(Cursor[1]) - 48) * 10 + Ord(Cursor[2]) - 48;
      Inc(Cursor, 3);
      if Cursor^ = ':' then Inc(Cursor);
      Minute := 0;
      if Cursor^ in ['0'..'9'] then
        if not Digits(2, 2, Minute) then Exit(False);
      if (Hour > 14) or (Minute > 59) then Exit(False);
      Offset := (Hour * 60 + Minute) * 60 * Second;
      { local = UTC + offset }
      if not Neg then Offset := -Offset;
      ZoneSet := True;
    end;
  end;

  { hour already read; Position at the ":" }
  function Clock(Hour: Int64): Boolean;
  var
    Minute, Sec, Frac, Scale: Int64;
  begin
    Inc(Cursor);
    if TimeSet or not Digits(2, 2, Minute) then Exit(False);
    Sec := 0;
    Frac := 0;
    if Cursor^ = ':' then
    begin
      Inc(Cursor);
      if not Digits(2, 2, Sec) then Exit(False);
      if Cursor^ in ['.', ','] then
      begin
        Inc(Cursor);
        if not (Cursor^ in ['0'..'9']) then Exit(False);
        Scale := 100000;
        while Cursor^ in ['0'..'9'] do
        begin
          Inc(Frac, (Ord(Cursor^) - 48) * Scale);
          Scale := Scale div 10;
          Inc(Cursor);
        end;
      end;
    end;
    if (Hour > 23) or (Minute > 59) or (Sec > 59) then Exit(False);
    SetTime(((Hour * 60 + Minute) * 60 + Sec) * Second + Frac);
    Result := Zone;
  end;

  function DateIs(AY, AM, AD: Int64): Boolean;
  begin
    Result := not HasDate and ValidDay(AY, AM, AD);
    Year := AY;
    Mo := AM;
    Days := AD;
    HasDate := True;
    if not TimeSet then Time := 0;
  end;

  function ReadWord: string;
  var
    Scan: PChar;
  begin
    Scan := Cursor;
    while Cursor^ in ['a'..'z'] do Inc(Cursor);
    SetString(Result, Scan, Cursor - Scan);
  end;

  function Relative(Count: Int64; const Url: string): Boolean;
  begin
    Result := True;
    { the limit prevents overflow }
    if Abs(Count) > 1000000 then Exit(False);
    case Url of
      'sec', 'secs', 'second', 'seconds': Inc(AddT, Count * Second);
      'min', 'mins', 'minute', 'minutes': Inc(AddT, Count * 60 * Second);
      'hour', 'hours': Inc(AddT, Count * 3600 * Second);
      'day', 'days': Inc(AddD, Count);
      'week', 'weeks': Inc(AddD, Count * 7);
      'fortnight', 'fortnights': Inc(AddD, Count * 14);
      'month', 'months': Inc(AddM, Count);
      'year', 'years': Inc(AddY, Count);
    else
      Result := False;
    end;
  end;

  function NumberItem: Boolean;
  var
    Left, Right, Code: Int64;
    Sep: Char;
    Start: PChar;
    Neg, Signed: Boolean;
  begin
    Result := False;
    Neg := False;
    Signed := Cursor^ in ['+', '-'];
    while Cursor^ in ['+', '-'] do
    begin
      if Cursor^ = '-' then Neg := not Neg;
      Inc(Cursor);
    end;
    Start := Cursor;
    if not Digits(1, 9, Left) then Exit;
    if not Signed then
    begin
      Sep := Cursor^;
      if Sep = ':' then
      begin
        if Cursor - Start > 2 then Exit;
        Exit(Clock(Left));
      end;
      if (Sep in ['-', '/', '.']) and (Cursor[1] in ['0'..'9']) then
      begin
        if Cursor - Start = 4 then
        begin
          { year first }
          if Sep = '.' then Exit;
          Inc(Cursor);
          if not Digits(1, 2, Right) then Exit;
          if Cursor^ <> Sep then Exit((Sep = '-') and DateIs(Left, Right, 1));
          Inc(Cursor);
          { 2026-12-31T10:00 }
          if not Digits(1, 2, Code) or not DateIs(Left, Right, Code) then Exit;
        end
        else
        begin
          if Cursor - Start > 2 then Exit;
          Inc(Cursor);
          if not Digits(1, 2, Right) or (Cursor^ <> Sep) then Exit;
          Inc(Cursor);
          if not Digits(4, 4, Code) then Exit;
          if Sep = '/' then Result := DateIs(Code, Left, Right) else Result := DateIs(Code, Right, Left);
          if not Result then Exit;
        end;
        if (Cursor^ = 't') and (Cursor[1] in ['0'..'9']) then
        begin
          Inc(Cursor);
          if not Digits(2, 2, Left) or (Cursor^ <> ':') then Exit(False);
          Exit(Clock(Left));
        end;
        Exit(True);
      end;
    end;
    while Cursor^ = ' ' do Inc(Cursor);
    Word_ := ReadWord;
    if Neg then Left := -Left;
    Result := (Word_ <> '') and Relative(Left, Word_);
  end;

begin
  Moment := 0;
  HasDate := False;
  if (Text = '') or (Length(Text) > 100) or (StrLen(PChar(Text)) <> SizeUInt(Length(Text))) then Exit(False);
  Part := LowerCase(Trim(Text));
  Cursor := PChar(Part);
  AddY := 0; AddM := 0; AddD := 0; AddT := 0;
  Offset := 0;
  TimeSet := False;
  ZoneSet := False;
  if Cursor^ = '@' then
  begin
    Inc(Cursor);
    AddY := 1;
    if Cursor^ = '-' then
    begin
      AddY := -1;
      Inc(Cursor);
    end;
    Result := Digits(1, 12, Moment) and (Cursor^ = #0);
    Moment := Moment * AddY * Second;
    Exit;
  end;
  DecodeDate(Base, Yy, Mm, Dd);
  Year := Yy; Mo := Mm; Days := Dd;
  Time := Int64(MilliSecondOfTheDay(Base)) * 1000;
  Result := False;
  while Cursor^ <> #0 do
  begin
    case Cursor^ of
      ' ', #9, ',': Inc(Cursor);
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
                while Cursor^ = ' ' do Inc(Cursor);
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
  Year := Year + AddY + Mo div 12;
  Mo := Mo mod 12;
  if Mo < 0 then
  begin
    Inc(Mo, 12);
    Dec(Year);
  end;
  if (Year < -9999) or (Year > 99999) then Exit;
  Moment := (DaysFromCivil(Year, Mo + 1, Days) + AddD) * Day + Time + AddT;
  if ZoneSet then Inc(Moment, Offset) else Inc(Moment, LocalOffset);
  Result := True;
end;

function BadDateFormat(const Format: string): Char;
var
  Index: Integer;
begin
  Index := 1;
  while Index <= Length(Format) do
  begin
    if Format[Index] = '\' then Inc(Index)
    else if (Format[Index] in ['a'..'z', 'A'..'Z']) and
      not (Format[Index] in ['d', 'j', 'm', 'n', 'M', 'F', 'D', 'l', 'Y', 'y', 'H', 'G', 'h', 'g', 'i', 's', 'v', 'u', 'A', 'a',
        'P', 'p', 'O', 'T', 'U']) then
      Exit(Format[Index]);
    Inc(Index);
  end;
  Result := #0;
end;

function ParseDateFormat(const Format, Text: string; out Moment: TMoment): Boolean;
var
  Cursor, Scan: PChar;
  Year, Mo, Depth, Hour, Minute, Sec, Frac, Offset: Int64;
  WeekDay, Half, Index: Integer;
  HasZone, Neg, Unix: Boolean;
  Start: PChar;
  Value: Int64;

  function Fixed(Len: Integer; out First: Int64): Boolean;
  var
    K: Integer;
  begin
    First := 0;
    for K := 1 to Len do
    begin
      if not (Scan^ in ['0'..'9']) then Exit(False);
      First := First * 10 + Ord(Scan^) - 48;
      Inc(Scan);
    end;
    Result := True;
  end;

  { no leading zero, up to 2 digits }
  function Loose(out First: Int64): Boolean;
  begin
    First := 0;
    if not (Scan^ in ['0'..'9']) then Exit(False);
    First := Ord(Scan^) - 48;
    Inc(Scan);
    if (Scan^ in ['0'..'9']) and (First > 0) then
    begin
      First := First * 10 + Ord(Scan^) - 48;
      Inc(Scan);
    end;
    Result := True;
  end;

  function Name(const List: array of string; Short: Boolean): Integer;
  var
    K, Size: Integer;
  begin
    for K := 0 to High(List) do
    begin
      Size := Length(List[K]);
      if Short then Size := 3;
      if StrLComp(Scan, PChar(List[K]), Size) = 0 then
      begin
        Inc(Scan, Size);
        Exit(K);
      end;
    end;
    Result := -1;
  end;

begin
  Result := False;
  Moment := 0;
  if StrLen(PChar(Text)) <> SizeUInt(Length(Text)) then Exit;
  Year := 1970; Mo := 1; Depth := 1; Hour := 0; Minute := 0; Sec := 0; Frac := 0; Offset := 0;
  WeekDay := -1;
  Half := -1;
  HasZone := False;
  Unix := False;
  Cursor := PChar(Format);
  Scan := PChar(Text);
  while Cursor^ <> #0 do
  begin
    case Cursor^ of
      'd': if not Fixed(2, Depth) then Exit;
      'j': if not Loose(Depth) then Exit;
      'm': if not Fixed(2, Mo) then Exit;
      'n': if not Loose(Mo) then Exit;
      'M', 'F':
        begin
          Index := Name(Months, Cursor^ = 'M');
          if Index < 0 then Exit;
          Mo := Index + 1;
        end;
      'D', 'l':
        begin
          WeekDay := Name(Days, Cursor^ = 'D');
          if WeekDay < 0 then Exit;
        end;
      'Y': if not Fixed(4, Year) then Exit;
      'y':
        begin
          if not Fixed(2, Year) then Exit;
          if Year < 70 then Inc(Year, 2000) else Inc(Year, 1900);
        end;
      'H': if not Fixed(2, Hour) or (Hour > 23) then Exit;
      'G': if not Loose(Hour) or (Hour > 23) then Exit;
      'h', 'g':
        begin
          if Cursor^ = 'h' then
          begin
            if not Fixed(2, Hour) then Exit;
          end
          else if not Loose(Hour) then
            Exit;
          if (Hour < 1) or (Hour > 12) then Exit;
          if Half < 0 then Half := 0;
        end;
      'i': if not Fixed(2, Minute) or (Minute > 59) then Exit;
      's': if not Fixed(2, Sec) or (Sec > 59) then Exit;
      'v':
        begin
          if not Fixed(3, Frac) then Exit;
          Frac := Frac * 1000;
        end;
      'u': if not Fixed(6, Frac) then Exit;
      'A', 'a':
        begin
          if (Scan^ = 'A') and (Cursor^ = 'A') and (Scan[1] = 'M') or (Scan^ = 'a') and (Cursor^ = 'a') and (Scan[1] = 'm') then Half := 1
          else if (Scan^ = 'P') and (Cursor^ = 'A') and (Scan[1] = 'M') or (Scan^ = 'p') and (Cursor^ = 'a') and (Scan[1] = 'm') then Half := 2
          else Exit;
          Inc(Scan, 2);
        end;
      'P', 'p', 'O', 'T':
        begin
          HasZone := True;
          if (Scan^ = 'Z') and (Cursor^ in ['p', 'T']) then Inc(Scan)
          else if (Cursor^ = 'T') and ((StrLComp(Scan, 'UTC', 3) = 0) or (StrLComp(Scan, 'GMT', 3) = 0)) then Inc(Scan, 3)
          else
          begin
            if not (Scan^ in ['+', '-']) then Exit;
            Neg := Scan^ = '-';
            Inc(Scan);
            if not Fixed(2, Value) or (Value > 14) then Exit;
            Offset := Value * 60;
            if Cursor^ <> 'O' then
            begin
              if Scan^ <> ':' then Exit;
              Inc(Scan);
            end;
            if not Fixed(2, Value) or (Value > 59) then Exit;
            Offset := (Offset + Value) * 60 * Second;
            if not Neg then Offset := -Offset;
          end;
        end;
      'U':
        begin
          Neg := Scan^ = '-';
          if Neg then Inc(Scan);
          Start := Scan;
          Value := 0;
          while (Scan^ in ['0'..'9']) and (Scan - Start < 12) do
          begin
            Value := Value * 10 + Ord(Scan^) - 48;
            Inc(Scan);
          end;
          if (Scan = Start) or ((Start^ = '0') and (Scan - Start > 1)) then Exit;
          if Neg then Value := -Value;
          Moment := Value * Second;
          Unix := True;
        end;
      '\':
        begin
          Inc(Cursor);
          if (Cursor^ = #0) or (Scan^ <> Cursor^) then Exit;
          Inc(Scan);
        end;
    else
      if Scan^ <> Cursor^ then Exit;
      Inc(Scan);
    end;
    Inc(Cursor);
  end;
  if Scan^ <> #0 then Exit;
  if Unix then Exit(True);
  if not ValidDay(Year, Mo, Depth) then Exit;
  { 12 AM = 0h; 12 PM = 12h }
  if Half >= 0 then
  begin
    if Hour = 12 then Hour := 0;
    if Half = 2 then Inc(Hour, 12);
  end;
  Value := DaysFromCivil(Year, Mo, Depth);
  if (WeekDay >= 0) and ((((Value + 4) mod 7) + 7) mod 7 <> WeekDay) then Exit;
  Moment := Value * Day + ((Hour * 60 + Minute) * 60 + Sec) * Second + Frac;
  if HasZone then Inc(Moment, Offset) else Inc(Moment, LocalOffset);
  Result := True;
end;

end.
