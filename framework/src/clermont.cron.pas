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
    function DayMatches(const T: Carbon): Boolean;
  public
    { raises ECron if invalid }
    class function Parse(const Expression: string): TCron; static;
    { in the time zone of T }
    function Matches(const T: Carbon): Boolean;
    { first matching minute after T; False if there is none in the next 8 years (e.g. February 30) }
    function Next(const T: Carbon; out When: Carbon): Boolean;
  end;

implementation

const
  MonthNames = 'JAN FEB MAR APR MAY JUN JUL AUG SEP OCT NOV DEC ';
  DayNames = 'SUN MON TUE WED THU FRI SAT ';

function Bad(const S: string): ECron;
begin
  Result := ECron.Create('Invalid cron expression: ' + S);
end;

function Number(const S, Names: string; Base: Integer; const Whole: string): Integer;
var
  P: Integer;
begin
  if (S <> '') and (S[1] in ['0'..'9']) and (Length(S) <= 2) and TryStrToInt(S, Result) then Exit;
  P := 0;
  if (Names <> '') and (Length(S) = 3) then P := Pos(UpperCase(S) + ' ', Names);
  if P = 0 then raise Bad(Whole);
  Result := (P - 1) div 4 + Base;
end;

{ one item: *, n, a-b, with /step }
function Mask(const Item: string; Min, Max: Integer; const Names, Whole: string): QWord;
var
  P, A, B, Step, I: Integer;
  S: string;
begin
  S := Item;
  Step := 1;
  P := Pos('/', S);
  if P > 0 then
  begin
    Step := StrToIntDef(Copy(S, P + 1, MaxInt), 0);
    if Step < 1 then raise Bad(Whole);
    SetLength(S, P - 1);
  end;
  if (S = '*') or (S = '?') then
  begin
    A := Min;
    B := Max;
  end
  else
  begin
    I := Pos('-', S);
    if I > 0 then
    begin
      A := Number(Copy(S, 1, I - 1), Names, Min, Whole);
      B := Number(Copy(S, I + 1, MaxInt), Names, Min, Whole);
    end
    else
    begin
      A := Number(S, Names, Min, Whole);
      { 5/10 = from 5 onward }
      if P > 0 then B := Max else B := A;
    end;
  end;
  if (A < Min) or (B > Max) or (A > B) then raise Bad(Whole);
  Result := 0;
  I := A;
  while I <= B do
  begin
    Result := Result or (QWord(1) shl I);
    Inc(I, Step);
  end;
end;

function Items(const S, Whole: string): TStringArray;
var
  I, From: Integer;
begin
  Result := nil;
  From := 1;
  for I := 1 to Length(S) + 1 do
    if (I > Length(S)) or (S[I] = ',') then
    begin
      if I = From then raise Bad(Whole);
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := Copy(S, From, I - From);
      From := I + 1;
    end;
end;

class function TCron.Parse(const Expression: string): TCron;
var
  F: array[0..4] of string;
  S, Item, U: string;
  I, N, P, K: Integer;
  M: QWord;
begin
  Result := Default(TCron);
  S := Trim(Expression);
  U := LowerCase(S);
  if (U = '@yearly') or (U = '@annually') then S := '0 0 1 1 *'
  else if U = '@monthly' then S := '0 0 1 * *'
  else if U = '@weekly' then S := '0 0 * * 0'
  else if (U = '@daily') or (U = '@midnight') then S := '0 0 * * *'
  else if U = '@hourly' then S := '0 * * * *';
  N := 0;
  for I := 1 to Length(S) do
    if S[I] in [' ', #9] then
    begin
      if (I > 1) and not (S[I - 1] in [' ', #9]) then Inc(N);
    end
    else
    begin
      if N > 4 then raise Bad(Expression);
      F[N] := F[N] + S[I];
    end;
  if N <> 4 then raise Bad(Expression);

  for Item in Items(F[0], Expression) do Result.FMinutes := Result.FMinutes or Mask(Item, 0, 59, '', Expression);
  for Item in Items(F[1], Expression) do Result.FHours := Result.FHours or LongWord(Mask(Item, 0, 23, '', Expression));
  for Item in Items(F[3], Expression) do Result.FMonths := Result.FMonths or LongWord(Mask(Item, 1, 12, MonthNames, Expression));

  Result.FAnyDay := (F[2] = '*') or (F[2] = '?');
  for Item in Items(F[2], Expression) do
  begin
    U := UpperCase(Item);
    if U = 'L' then Result.FLastDay := True
    else if (U = 'LW') or (U = 'WL') then Result.FLastWorkday := True
    else if (Length(U) > 1) and (U[Length(U)] = 'W') then
    begin
      K := Number(Copy(U, 1, Length(U) - 1), '', 1, Expression);
      if (K < 1) or (K > 31) then raise Bad(Expression);
      Result.FNearest := Result.FNearest or (LongWord(1) shl K);
    end
    else Result.FDays := Result.FDays or LongWord(Mask(Item, 1, 31, '', Expression));
  end;

  Result.FAnyWeek := (F[4] = '*') or (F[4] = '?');
  for Item in Items(F[4], Expression) do
  begin
    U := UpperCase(Item);
    P := Pos('#', U);
    if P > 0 then
    begin
      K := StrToIntDef(Copy(U, P + 1, MaxInt), 0);
      I := Number(Copy(U, 1, P - 1), DayNames, 0, Expression);
      if (K < 1) or (K > 5) or (I > 7) then raise Bad(Expression);
      Result.FWeekNth[K] := Result.FWeekNth[K] or (1 shl (I mod 7));
    end
    else if (Length(U) > 1) and (U[Length(U)] = 'L') then
    begin
      I := Number(Copy(U, 1, Length(U) - 1), DayNames, 0, Expression);
      if I > 7 then raise Bad(Expression);
      Result.FWeekLast := Result.FWeekLast or (1 shl (I mod 7));
    end
    else
    begin
      { 7 is also Sunday }
      M := Mask(Item, 0, 7, DayNames, Expression);
      if M and $80 <> 0 then M := (M or 1) and $7F;
      Result.FWeek := Result.FWeek or Byte(M);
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

function TCron.DayMatches(const T: Carbon): Boolean;
var
  D, W, Last, I: Integer;
  ByDay, ByWeek: Boolean;

  function WeekOf(Day: Integer): Integer;
  begin
    Result := (W + (Day - D) mod 7 + 7) mod 7;
  end;

begin
  D := T.Day;
  W := T.DayOfWeek;
  ByDay := FDays and (LongWord(1) shl D) <> 0;
  if not ByDay and (FLastDay or FLastWorkday or (FNearest <> 0)) then
  begin
    Last := T.DaysInMonth;
    ByDay := (FLastDay and (D = Last)) or (FLastWorkday and (D = Workday(Last, WeekOf(Last), Last)));
    if FNearest <> 0 then
      for I := 1 to Last do
        if (FNearest and (LongWord(1) shl I) <> 0) and (D = Workday(I, WeekOf(I), Last)) then ByDay := True;
  end;
  ByWeek := FWeek and (1 shl W) <> 0;
  if not ByWeek and (FWeekLast and (1 shl W) <> 0) then ByWeek := D + 7 > T.DaysInMonth;
  if not ByWeek then ByWeek := FWeekNth[(D - 1) div 7 + 1] and (1 shl W) <> 0;
  if FAnyDay then Result := ByWeek
  else if FAnyWeek then Result := ByDay
  else Result := ByDay or ByWeek;
end;

function TCron.Matches(const T: Carbon): Boolean;
begin
  Result := (FMinutes and (QWord(1) shl T.Minute) <> 0) and (FHours and (LongWord(1) shl T.Hour) <> 0) and
    (FMonths and (LongWord(1) shl T.Month) <> 0) and DayMatches(T);
end;

function TCron.Next(const T: Carbon; out When: Carbon): Boolean;
var
  C, Limit, Jump: Carbon;
begin
  { adds in real time, so daylight saving time does not throw it off }
  C := T.AddMilliseconds(60000 - T.TimestampMs mod 60000);
  Limit := T.AddYears(8);
  while C <= Limit do
  begin
    if FMonths and (LongWord(1) shl C.Month) = 0 then Jump := C.StartOfMonth.AddMonths(1).StartOfMonth
    { StartOfDay last: on a day without midnight (daylight saving time) the start is 1:00, and the next day would also come out as 1:00 }
    else if not DayMatches(C) then Jump := C.StartOfDay.AddDays(1).StartOfDay
    else if FHours and (LongWord(1) shl C.Hour) = 0 then Jump := C.AddMilliseconds(3600000 - (C.Minute * 60 + C.Second) * 1000)
    else if FMinutes and (QWord(1) shl C.Minute) = 0 then Jump := C.AddMilliseconds(60000)
    else
    begin
      When := C;
      Exit(True);
    end;
    { a jump that does not move forward (repeated hour) must not hang the loop }
    if Jump <= C then Jump := C.AddMilliseconds(3600000);
    C := Jump;
  end;
  When := T;
  Result := False;
end;

end.
