{ 5-field cron expressions: minute hour day month day-of-week.
  Accepts *, lists (1,15), ranges (1-5), steps (*/10, 8-18/2), names (JAN, MON), @daily and the like, and for the day:
  L (last day of the month), LW (last weekday), 15W (weekday nearest the 15th), 5L (last Friday), 1#2 (second Monday).
  If both day and day of week are restricted, matching either one is enough, as in cron. }
unit Clermont.Cron;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils, Clermont.Support;

type
  ECron = class(Exception);

  TCron = record
  private
    FMinutes: QWord;
    FHours, FDays, FMonths: LongWord;
    FWeek: Byte;
    FAnyDay, FAnyWeek, FLastDay, FLastWorkday: Boolean;
    FNearest: LongWord;            { bit = day of nW }
    FWeekLast: Byte;               { bit = day of week of nL }
    FWeekNth: array[1..5] of Byte; { day of week of n#k }
    function DayMatches(const Moment: Carbon): Boolean;
  public
    { raises ECron if invalid }
    class function Parse(const Expression: string): TCron; static;
    { in the time zone of Moment }
    function Matches(const Moment: Carbon): Boolean;
    { first matching minute after Moment; False if there is none in the next 8 years (e.g. February 30) }
    function Next(const Moment: Carbon; out When: Carbon): Boolean;
  end;

implementation

const
  MonthNames = 'JAN FEB MAR APR MAY JUN JUL AUG SEP OCT NOV DEC ';
  DayNames = 'SUN MON TUE WED THU FRI SAT ';

function Bad(const Text: string): ECron;
begin
  Result := ECron.Create('Invalid cron expression: ' + Text);
end;

function Number(const Text, Names: string; Base: Integer; const Whole: string): Integer;
var
  Position: Integer;
begin
  if (Text <> '') and (Text[1] in ['0'..'9']) and (Length(Text) <= 2) and TryStrToInt(Text, Result) then Exit;
  Position := 0;
  if (Names <> '') and (Length(Text) = 3) then Position := Pos(UpperCase(Text) + ' ', Names);
  if Position = 0 then raise Bad(Whole);
  Result := (Position - 1) div 4 + Base;
end;

{ one item: *, n, a-b, with /step }
function Mask(const Item: string; Min, Max: Integer; const Names, Whole: string): QWord;
var
  Position, Left, Right, Step, Index: Integer;
  Text: string;
begin
  Text := Item;
  Step := 1;
  Position := Pos('/', Text);
  if Position > 0 then
  begin
    Step := StrToIntDef(Copy(Text, Position + 1, MaxInt), 0);
    if Step < 1 then raise Bad(Whole);
    SetLength(Text, Position - 1);
  end;
  if (Text = '*') or (Text = '?') then
  begin
    Left := Min;
    Right := Max;
  end
  else
  begin
    Index := Pos('-', Text);
    if Index > 0 then
    begin
      Left := Number(Copy(Text, 1, Index - 1), Names, Min, Whole);
      Right := Number(Copy(Text, Index + 1, MaxInt), Names, Min, Whole);
    end
    else
    begin
      Left := Number(Text, Names, Min, Whole);
      { 5/10 = from 5 onward }
      if Position > 0 then Right := Max else Right := Left;
    end;
  end;
  if (Left < Min) or (Right > Max) or (Left > Right) then raise Bad(Whole);
  Result := 0;
  Index := Left;
  while Index <= Right do
  begin
    Result := Result or (QWord(1) shl Index);
    Inc(Index, Step);
  end;
end;

function Items(const Text, Whole: string): TStringArray;
var
  I, From: Integer;
begin
  Result := nil;
  From := 1;
  for I := 1 to Length(Text) + 1 do
    if (I > Length(Text)) or (Text[I] = ',') then
    begin
      if I = From then raise Bad(Whole);
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := Copy(Text, From, I - From);
      From := I + 1;
    end;
end;

class function TCron.Parse(const Expression: string): TCron;
var
  Parts: array[0..4] of string;
  Text, Item, Url: string;
  I, Count, Position, Index: Integer;
  Total: QWord;
begin
  Result := Default(TCron);
  Text := Trim(Expression);
  Url := LowerCase(Text);
  if (Url = '@yearly') or (Url = '@annually') then Text := '0 0 1 1 *'
  else if Url = '@monthly' then Text := '0 0 1 * *'
  else if Url = '@weekly' then Text := '0 0 * * 0'
  else if (Url = '@daily') or (Url = '@midnight') then Text := '0 0 * * *'
  else if Url = '@hourly' then Text := '0 * * * *';
  Count := 0;
  for I := 1 to Length(Text) do
    if Text[I] in [' ', #9] then
    begin
      if (I > 1) and not (Text[I - 1] in [' ', #9]) then Inc(Count);
    end
    else
    begin
      if Count > 4 then raise Bad(Expression);
      Parts[Count] := Parts[Count] + Text[I];
    end;
  if Count <> 4 then raise Bad(Expression);

  for Item in Items(Parts[0], Expression) do Result.FMinutes := Result.FMinutes or Mask(Item, 0, 59, '', Expression);
  for Item in Items(Parts[1], Expression) do Result.FHours := Result.FHours or LongWord(Mask(Item, 0, 23, '', Expression));
  for Item in Items(Parts[3], Expression) do Result.FMonths := Result.FMonths or LongWord(Mask(Item, 1, 12, MonthNames, Expression));

  Result.FAnyDay := (Parts[2] = '*') or (Parts[2] = '?');
  for Item in Items(Parts[2], Expression) do
  begin
    Url := UpperCase(Item);
    if Url = 'L' then Result.FLastDay := True
    else if (Url = 'LW') or (Url = 'WL') then Result.FLastWorkday := True
    else if (Length(Url) > 1) and (Url[Length(Url)] = 'W') then
    begin
      Index := Number(Copy(Url, 1, Length(Url) - 1), '', 1, Expression);
      if (Index < 1) or (Index > 31) then raise Bad(Expression);
      Result.FNearest := Result.FNearest or (LongWord(1) shl Index);
    end
    else Result.FDays := Result.FDays or LongWord(Mask(Item, 1, 31, '', Expression));
  end;

  Result.FAnyWeek := (Parts[4] = '*') or (Parts[4] = '?');
  for Item in Items(Parts[4], Expression) do
  begin
    Url := UpperCase(Item);
    Position := Pos('#', Url);
    if Position > 0 then
    begin
      Index := StrToIntDef(Copy(Url, Position + 1, MaxInt), 0);
      I := Number(Copy(Url, 1, Position - 1), DayNames, 0, Expression);
      if (Index < 1) or (Index > 5) or (I > 7) then raise Bad(Expression);
      Result.FWeekNth[Index] := Result.FWeekNth[Index] or (1 shl (I mod 7));
    end
    else if (Length(Url) > 1) and (Url[Length(Url)] = 'L') then
    begin
      I := Number(Copy(Url, 1, Length(Url) - 1), DayNames, 0, Expression);
      if I > 7 then raise Bad(Expression);
      Result.FWeekLast := Result.FWeekLast or (1 shl (I mod 7));
    end
    else
    begin
      { 7 is also Sunday }
      Total := Mask(Item, 0, 7, DayNames, Expression);
      if Total and $80 <> 0 then Total := (Total or 1) and $7F;
      Result.FWeek := Result.FWeek or Byte(Total);
    end;
  end;
end;

{ weekday nearest Day, without leaving the month }
function Workday(Day, DayOfWeekOfDay, Last: Integer): Integer;
begin
  Result := Day;
  if DayOfWeekOfDay = 6 then
    if Day > 1 then Result := Day - 1 else Result := Day + 2
  else if DayOfWeekOfDay = 0 then
    if Day < Last then Result := Day + 1 else Result := Day - 2;
end;

function TCron.DayMatches(const Moment: Carbon): Boolean;
var
  Days, DayOfWeek, Last, I: Integer;
  ByDay, ByWeek: Boolean;

  function WeekOf(Day: Integer): Integer;
  begin
    Result := (DayOfWeek + (Day - Days) mod 7 + 7) mod 7;
  end;

begin
  Days := Moment.Day;
  DayOfWeek := Moment.DayOfWeek;
  ByDay := FDays and (LongWord(1) shl Days) <> 0;
  if not ByDay and (FLastDay or FLastWorkday or (FNearest <> 0)) then
  begin
    Last := Moment.DaysInMonth;
    ByDay := (FLastDay and (Days = Last)) or (FLastWorkday and (Days = Workday(Last, WeekOf(Last), Last)));
    if FNearest <> 0 then
      for I := 1 to Last do
        if (FNearest and (LongWord(1) shl I) <> 0) and (Days = Workday(I, WeekOf(I), Last)) then ByDay := True;
  end;
  ByWeek := FWeek and (1 shl DayOfWeek) <> 0;
  if not ByWeek and (FWeekLast and (1 shl DayOfWeek) <> 0) then ByWeek := Days + 7 > Moment.DaysInMonth;
  if not ByWeek then ByWeek := FWeekNth[(Days - 1) div 7 + 1] and (1 shl DayOfWeek) <> 0;
  if FAnyDay then Result := ByWeek
  else if FAnyWeek then Result := ByDay
  else Result := ByDay or ByWeek;
end;

function TCron.Matches(const Moment: Carbon): Boolean;
begin
  Result := (FMinutes and (QWord(1) shl Moment.Minute) <> 0) and (FHours and (LongWord(1) shl Moment.Hour) <> 0) and
    (FMonths and (LongWord(1) shl Moment.Month) <> 0) and DayMatches(Moment);
end;

function TCron.Next(const Moment: Carbon; out When: Carbon): Boolean;
var
  Instant, Limit, Jump: Carbon;
begin
  { adds in real time, so daylight saving time does not throw it off }
  Instant := Moment.AddMilliseconds(60000 - Moment.TimestampMs mod 60000);
  Limit := Moment.AddYears(8);
  while Instant <= Limit do
  begin
    if FMonths and (LongWord(1) shl Instant.Month) = 0 then Jump := Instant.StartOfMonth.AddMonths(1).StartOfMonth
    { StartOfDay last: on a day without midnight (daylight saving time) the start is 1:00, and the next day would also come out as 1:00 }
    else if not DayMatches(Instant) then Jump := Instant.StartOfDay.AddDays(1).StartOfDay
    else if FHours and (LongWord(1) shl Instant.Hour) = 0 then Jump := Instant.AddMilliseconds(3600000 - (Instant.Minute * 60 + Instant.Second) * 1000)
    else if FMinutes and (QWord(1) shl Instant.Minute) = 0 then Jump := Instant.AddMilliseconds(60000)
    else
    begin
      When := Instant;
      Exit(True);
    end;
    { a jump that does not move forward (repeated hour) must not hang the loop }
    if Jump <= Instant then Jump := Instant.AddMilliseconds(3600000);
    Instant := Jump;
  end;
  When := Moment;
  Result := False;
end;

end.
