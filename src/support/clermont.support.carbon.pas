{ Carbon and TTimezone: date, time and time zones. In an app, use Clermont.Support, which brings this one }
unit Clermont.Support.Carbon;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils, Clermont.Json, Clermont.Db.Driver;

type
  ECarbon = class(EConvertError);

  { Rules of an IANA time zone, read once from /usr/share/zoneinfo. Lives until the process ends }
  TTimezone = class
  private
    FName: string;
    FTimes: array of Int64;
    FKinds: array of Byte;
    FOffsets: array of Integer;
    FDst: array of Boolean;
    FAbbr: array of string;
    FHasRule: Boolean;
    FRule: record
      Std, Dst: Integer; StdName, DstName: string; HasDst: Boolean;
      Dates: array[0..1] of record Kind: Char; Month, Week, Day: Integer; Time: Integer; end;
    end;
    FFirst: Integer;
    procedure Load(const FileName: string);
    procedure ParseRule(const Text: string);
    function RuleAt(Unix: Int64; out Dst: Boolean): Integer;
    procedure Find(Unix: Int64; out Offset: Integer; out Dst: Boolean; out Abbr: string);
  public
    { seconds east of UTC at that instant }
    function OffsetAt(Unix: Int64): Integer;
    function IsDst(Unix: Int64): Boolean;
    function Abbreviation(Unix: Int64): string;
    { local time -> UTC, with a rule for times that do not exist or occur twice }
    function ToUtc(LocalSeconds: Int64): Int64;
    property Name: string read FName;
  end;

  { Date and time with a time zone. It is a value: each operation returns a new one, nothing to free }
  Carbon = record
  private
    FMs: Int64;       { milliseconds since 1970, UTC }
    FZone: TTimezone; { nil = UTC }
    function LocalMs: Int64;
    class function FromLocal(Ms: Int64; Zone: TTimezone): Carbon; static;
    procedure Decode(out Year, Month, Day, Hour, Minute, Second, Ms: Integer);
    class function Encode(Year, Month, Day, Hour, Minute, Second, Ms: Integer; Zone: TTimezone): Carbon; static;
  public
    { default time zone (APP_TIMEZONE). Call at boot; otherwise, UTC }
    class procedure SetTimezone(const Name: string); static;
    class function DefaultTimezone: TTimezone; static;
    class function Now: Carbon; static; overload;
    class function Now(const Zone: string): Carbon; static; overload;
    class function Today: Carbon; static;
    class function Tomorrow: Carbon; static;
    class function Yesterday: Carbon; static;
    { ISO 8601, 'yyyy-mm-dd hh:nn:ss', 'yyyy-mm-dd', '@unix', now/today/tomorrow/yesterday }
    class function Parse(const Text: string; const Zone: string = ''): Carbon; static;
    class function TryParse(const Text: string; out Value: Carbon; const Zone: string = ''): Boolean; static;
    { letters: CreateFromFormat('d/m/Y H:i', '31/12/2026 10:00') }
    class function CreateFromFormat(const Fmt, Text: string; const Zone: string = ''): Carbon; static;
    class function CreateDate(Year, Month, Day: Integer; Hour: Integer = 0; Minute: Integer = 0; Second: Integer = 0; const Zone: string = ''): Carbon; static;
    class function FromTimestamp(Unix: Int64; const Zone: string = ''): Carbon; static;
    class function FromTimestampMs(Ms: Int64; const Zone: string = ''): Carbon; static;
    { TDateTime already in the default time zone }
    class function FromDateTime(Moment: TDateTime): Carbon; static;

    { freezes the clock: for tests only }
    class procedure SetTestNow(const Moment: Carbon); static; overload;
    class procedure SetTestNow; static; overload;
    class procedure Travel(Seconds: Int64); static;
    class function HasTestNow: Boolean; static;

    function AddYears(Count: Integer = 1): Carbon;
    function AddMonths(Count: Integer = 1): Carbon;
    { Jan 31 + 1 month = Feb 28 (AddMonths gives Mar 3) }
    function AddMonthsNoOverflow(Count: Integer = 1): Carbon;
    function AddWeeks(Count: Integer = 1): Carbon;
    function AddDays(Count: Integer = 1): Carbon;
    function AddHours(Count: Integer = 1): Carbon;
    function AddMinutes(Count: Integer = 1): Carbon;
    function AddSeconds(Count: Int64 = 1): Carbon;
    function AddMilliseconds(Count: Int64): Carbon;
    function SubYears(Count: Integer = 1): Carbon;
    function SubMonths(Count: Integer = 1): Carbon;
    function SubWeeks(Count: Integer = 1): Carbon;
    function SubDays(Count: Integer = 1): Carbon;
    function SubHours(Count: Integer = 1): Carbon;
    function SubMinutes(Count: Integer = 1): Carbon;
    function SubSeconds(Count: Int64 = 1): Carbon;

    function StartOfDay: Carbon;
    function EndOfDay: Carbon;
    function StartOfHour: Carbon;
    function EndOfHour: Carbon;
    { week runs from Monday to Sunday }
    function StartOfWeek: Carbon;
    function EndOfWeek: Carbon;
    function StartOfMonth: Carbon;
    function EndOfMonth: Carbon;
    function StartOfYear: Carbon;
    function EndOfYear: Carbon;

    { Other - Self, truncated integer, negative if Other is earlier }
    function DiffInMilliseconds(const Other: Carbon): Int64;
    function DiffInSeconds(const Other: Carbon): Int64;
    function DiffInMinutes(const Other: Carbon): Int64;
    function DiffInHours(const Other: Carbon): Int64;
    function DiffInDays(const Other: Carbon): Int64;
    function DiffInWeeks(const Other: Carbon): Int64;
    function DiffInMonths(const Other: Carbon): Int64;
    function DiffInYears(const Other: Carbon): Int64;
    function Age: Integer;
    function DiffForHumans(const Locale: string = ''): string; overload;
    function DiffForHumans(const Other: Carbon; const Locale: string = ''): string; overload;
    { default language of DiffForHumans and TranslatedFormat: 'en' or 'pt_BR' }
    class procedure SetLocale(const Locale: string); static;

    function IsPast: Boolean;
    function IsFuture: Boolean;
    function IsToday: Boolean;
    function IsWeekend: Boolean;
    function IsLeapYear: Boolean;
    function IsSameDay(const Other: Carbon): Boolean;
    function Between(const Left, Right: Carbon): Boolean;

    { letters: d m Y H i s... }
    function Format(const Fmt: string): string;
    function TranslatedFormat(const Fmt: string; const Locale: string = ''): string;
    function ToIso8601: string;        { 2026-12-31T03:00:00-03:00 }
    function ToJson: string;           { 2026-12-31T06:00:00.000000Z }
    function ToDateTimeString: string; { 2026-12-31 03:00:00 }
    function ToDateString: string;
    function ToTimeString: string;
    function ToRfc7231: string;        { Thu, 31 Dec 2026 06:00:00 GMT }
    function ToDateTime: TDateTime;
    function Timestamp: Int64;
    function TimestampMs: Int64;

    function Timezone(const Name: string): Carbon;
    function Utc: Carbon;
    function TimezoneName: string;
    function UtcOffset: Integer; { minutes }

    function Year: Integer;
    function Month: Integer;
    function Day: Integer;
    function Hour: Integer;
    function Minute: Integer;
    function Second: Integer;
    { 0 = Sunday }
    function DayOfWeek: Integer;
    function DayOfYear: Integer;
    function DaysInMonth: Integer;

    class operator := (Moment: TDateTime): Carbon;
    class operator := (const Moment: Carbon): TDateTime;
    { Obj(['time', Carbon.Now]) }
    class operator := (const Moment: Carbon): TJsonValue;
    { straight into a query: .Where('created_at', '<', Carbon.Now.SubDays(2)) }
    class operator := (const Moment: Carbon): TDbValue;
    class operator = (const Left, Right: Carbon): Boolean;
    class operator <> (const Left, Right: Carbon): Boolean;
    class operator < (const Left, Right: Carbon): Boolean;
    class operator > (const Left, Right: Carbon): Boolean;
    class operator <= (const Left, Right: Carbon): Boolean;
    class operator >= (const Left, Right: Carbon): Boolean;
  end;

{ loads (once) and keeps the time zone. Accepts 'America/Sao_Paulo', 'UTC', '-03:00' }
function FindTimezone(const Name: string): TTimezone;

implementation

uses
  Math, Clermont.Support.Base;

var
  CarbonLocale: string = 'en';
  ZoneLock: TRTLCriticalSection;
  Zones: array of TTimezone;
  OffsetZones: array[-14 * 60..14 * 60] of TTimezone; { offsets in minutes: +05:30 }
  DefaultZone: TTimezone = nil;

{ ---------- calendar ---------- }

function FloorDiv(Left, Right: Int64): Int64;
begin
  Result := Left div Right;
  if (Left mod Right <> 0) and ((Left < 0) <> (Right < 0)) then Dec(Result);
end;

{ days since 1970-01-01, Gregorian calendar }
function DaysFromCivil(Year, Month, Day: Int64): Int64;
var
  Era, Yoe, Doy, Doe: Int64;
begin
  if Month <= 2 then Dec(Year);
  Era := FloorDiv(Year, 400);
  Yoe := Year - Era * 400;
  Doy := (153 * ((Month + 9) mod 12) + 2) div 5 + Day - 1;
  Doe := Yoe * 365 + Yoe div 4 - Yoe div 100 + Doy;
  Result := Era * 146097 + Doe - 719468;
end;

procedure CivilFromDays(Offset: Int64; out Year, Month, Day: Integer);
var
  Era, Doe, Yoe, Doy, Mp: Int64;
begin
  Inc(Offset, 719468);
  Era := FloorDiv(Offset, 146097);
  Doe := Offset - Era * 146097;
  Yoe := (Doe - Doe div 1460 + Doe div 36524 - Doe div 146096) div 365;
  Doy := Doe - (365 * Yoe + Yoe div 4 - Yoe div 100);
  Mp := (5 * Doy + 2) div 153;
  Day := Doy - (153 * Mp + 2) div 5 + 1;
  if Mp < 10 then Month := Mp + 3 else Month := Mp - 9;
  Year := Yoe + Era * 400;
  if Month <= 2 then Inc(Year);
end;

function LeapYear(Second: Integer): Boolean;
begin
  Result := (Second mod 4 = 0) and ((Second mod 100 <> 0) or (Second mod 400 = 0));
end;

function MonthDays(Year, Month: Integer): Integer;
const
  Days: array[1..12] of Integer = (31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31);
begin
  Result := Days[Month];
  if (Month = 2) and LeapYear(Year) then Result := 29;
end;

{ ---------- time zones ---------- }

function OffsetText(Sec: Integer; Colon: Boolean): string;
begin
  if Sec < 0 then Result := '-' else Result := '+';
  Sec := Abs(Sec) div 60;
  Result := Result + Chr(48 + Sec div 600) + Chr(48 + Sec div 60 mod 10);
  if Colon then Result := Result + ':';
  Result := Result + Chr(48 + Sec mod 60 div 10) + Chr(48 + Sec mod 10);
end;

procedure TTimezone.Load(const FileName: string);
var
  Handle: THandle;
  Text: string;
  Size, Position, Start: Integer;
  TimeCnt, TypeCnt, CharCnt, LeapCnt, IsStd, IsUt: Integer;
  I, Value: Integer;

  function U32(At: Integer): Cardinal;
  begin
    Result := BEtoN(PCardinal(@Text[At + 1])^);
  end;

  procedure Header;
  begin
    if (Start + 44 > Size) or (Copy(Text, Start + 1, 4) <> 'TZif') then
      raise ECarbon.Create('Invalid time zone file: ' + FileName);
    IsUt := U32(Start + 20); IsStd := U32(Start + 24); LeapCnt := U32(Start + 28);
    TimeCnt := U32(Start + 32); TypeCnt := U32(Start + 36); CharCnt := U32(Start + 40);
  end;

begin
  Handle := FileOpen(FileName, fmOpenRead or fmShareDenyNone);
  if Handle = THandle(-1) then raise ECarbon.Create('Unknown time zone: ' + FName);
  try
    Size := FileSeek(Handle, 0, fsFromEnd);
    FileSeek(Handle, 0, fsFromBeginning);
    SetLength(Text, Size);
    if FileRead(Handle, PChar(Text)^, Size) <> Size then raise ECarbon.Create('Failed to read ' + FileName);
  finally
    FileClose(Handle);
  end;
  Start := 0;
  Header;
  if Text[5] < '2' then raise ECarbon.Create('Time zone file is too old: ' + FileName);
  { skips the 32-bit part }
  Start := 44 + TimeCnt * 5 + TypeCnt * 6 + CharCnt + LeapCnt * 8 + IsStd + IsUt;
  Header;
  Position := Start + 44;
  if Position + TimeCnt * 9 + TypeCnt * 6 + CharCnt + LeapCnt * 12 + IsStd + IsUt > Size then
    raise ECarbon.Create('Truncated time zone file: ' + FileName);
  SetLength(FTimes, TimeCnt);
  SetLength(FKinds, TimeCnt);
  SetLength(FOffsets, TypeCnt);
  SetLength(FDst, TypeCnt);
  SetLength(FAbbr, TypeCnt);
  for I := 0 to TimeCnt - 1 do FTimes[I] := Int64(BEtoN(PQWord(@Text[Position + I * 8 + 1])^));
  Inc(Position, TimeCnt * 8);
  for I := 0 to TimeCnt - 1 do FKinds[I] := Ord(Text[Position + I + 1]);
  Inc(Position, TimeCnt);
  FFirst := 0;
  for I := TypeCnt - 1 downto 0 do
  begin
    FOffsets[I] := LongInt(U32(Position + I * 6));
    FDst[I] := Text[Position + I * 6 + 5] <> #0;
    if not FDst[I] then FFirst := I;
    Value := Position + TypeCnt * 6 + Ord(Text[Position + I * 6 + 6]);
    FAbbr[I] := PChar(@Text[Value + 1]);
  end;
  Inc(Position, TypeCnt * 6 + CharCnt + LeapCnt * 12 + IsStd + IsUt);
  { footer: POSIX rule for after the last transition }
  if (Position < Size) and (Text[Position + 1] = #10) then
    ParseRule(Copy(Text, Position + 2, Pos(#10, Copy(Text, Position + 2, MaxInt)) - 1));
end;

procedure TTimezone.ParseRule(const Text: string);
var
  Cursor: PChar;
  I: Integer;

  function Name_: string;
  begin
    Result := '';
    if Cursor^ = '<' then
    begin
      Inc(Cursor);
      while not (Cursor^ in ['>', #0]) do begin Result := Result + Cursor^; Inc(Cursor); end;
      if Cursor^ = '>' then Inc(Cursor);
    end
    else
      while Cursor^ in ['a'..'z', 'A'..'Z'] do begin Result := Result + Cursor^; Inc(Cursor); end;
  end;

  function Num: Integer;
  begin
    Result := 0;
    while Cursor^ in ['0'..'9'] do begin Result := Result * 10 + Ord(Cursor^) - 48; Inc(Cursor); end;
  end;

  function Time_: Integer;
  var
    Neg: Boolean;
  begin
    Neg := Cursor^ = '-';
    if Cursor^ in ['+', '-'] then Inc(Cursor);
    Result := Num * 3600;
    if Cursor^ = ':' then begin Inc(Cursor); Inc(Result, Num * 60); end;
    if Cursor^ = ':' then begin Inc(Cursor); Inc(Result, Num); end;
    if Neg then Result := -Result;
  end;

begin
  if Text = '' then Exit;
  Cursor := PChar(Text);
  FRule.StdName := Name_;
  FRule.Std := -Time_;
  FHasRule := True;
  if Cursor^ = #0 then Exit;
  FRule.DstName := Name_;
  FRule.Dst := FRule.Std + 3600;
  if not (Cursor^ in [',', #0]) then FRule.Dst := -Time_;
  if Cursor^ <> ',' then Exit;
  for I := 0 to 1 do
  begin
    if Cursor^ = ',' then Inc(Cursor);
    FRule.Dates[I].Time := 7200;
    if Cursor^ = 'M' then
    begin
      Inc(Cursor);
      FRule.Dates[I].Kind := 'M';
      FRule.Dates[I].Month := Num;
      if Cursor^ = '.' then Inc(Cursor);
      FRule.Dates[I].Week := Num;
      if Cursor^ = '.' then Inc(Cursor);
      FRule.Dates[I].Day := Num;
    end
    else
    begin
      FRule.Dates[I].Kind := '0';
      if Cursor^ = 'J' then
      begin
        Inc(Cursor);
        FRule.Dates[I].Kind := 'J';
      end;
      FRule.Dates[I].Day := Num;
    end;
    if Cursor^ = '/' then
    begin
      Inc(Cursor);
      FRule.Dates[I].Time := Time_;
    end;
  end;
  FRule.HasDst := True;
end;

function TTimezone.RuleAt(Unix: Int64; out Dst: Boolean): Integer;
var
  Year, Month, Day, I, Width: Integer;
  Numbers: array[0..1] of Int64;
  First: Int64;
begin
  Dst := False;
  Result := FRule.Std;
  if not FRule.HasDst then Exit;
  CivilFromDays(FloorDiv(Unix + FRule.Std, 86400), Year, Month, Day);
  for I := 0 to 1 do
  begin
    case FRule.Dates[I].Kind of
      'M':
        begin
          First := DaysFromCivil(Year, FRule.Dates[I].Month, 1);
          Width := (First + 4) mod 7;
          if Width < 0 then Inc(Width, 7);
          Day := 1 + (FRule.Dates[I].Day - Width + 7) mod 7 + (FRule.Dates[I].Week - 1) * 7;
          while Day > MonthDays(Year, FRule.Dates[I].Month) do Dec(Day, 7);
          Numbers[I] := First + Day - 1;
        end;
      'J':
        begin
          Day := FRule.Dates[I].Day;
          if LeapYear(Year) and (Day >= 60) then Inc(Day);
          Numbers[I] := DaysFromCivil(Year, 1, 1) + Day - 1;
        end;
    else
      Numbers[I] := DaysFromCivil(Year, 1, 1) + FRule.Dates[I].Day;
    end;
    Numbers[I] := Numbers[I] * 86400 + FRule.Dates[I].Time;
  end;
  Numbers[0] := Numbers[0] - FRule.Std;
  Numbers[1] := Numbers[1] - FRule.Dst;
  if Numbers[0] < Numbers[1] then Dst := (Unix >= Numbers[0]) and (Unix < Numbers[1])
  else Dst := (Unix >= Numbers[0]) or (Unix < Numbers[1]); { southern hemisphere }
  if Dst then Result := FRule.Dst;
end;

procedure TTimezone.Find(Unix: Int64; out Offset: Integer; out Dst: Boolean; out Abbr: string);
var
  Lowest, Highest, Middle: Integer;
begin
  if (Length(FTimes) = 0) or (Unix >= FTimes[High(FTimes)]) then
    if FHasRule then
    begin
      Offset := RuleAt(Unix, Dst);
      if Dst then Abbr := FRule.DstName else Abbr := FRule.StdName;
      Exit;
    end;
  if (Length(FTimes) = 0) or (Unix < FTimes[0]) then Middle := FFirst
  else
  begin
    Lowest := 0;
    Highest := High(FTimes);
    while Lowest < Highest do
    begin
      Middle := (Lowest + Highest + 1) div 2;
      if FTimes[Middle] <= Unix then Lowest := Middle else Highest := Middle - 1;
    end;
    Middle := FKinds[Lowest];
  end;
  Offset := FOffsets[Middle];
  Dst := FDst[Middle];
  Abbr := FAbbr[Middle];
end;

function TTimezone.OffsetAt(Unix: Int64): Integer;
var
  Flag: Boolean;
  Text: string;
begin
  if (Self = nil) or ((Length(FTimes) = 0) and not FHasRule) then
    if (Self <> nil) and (Length(FOffsets) > 0) then Exit(FOffsets[0]) else Exit(0);
  Find(Unix, Result, Flag, Text);
end;

function TTimezone.IsDst(Unix: Int64): Boolean;
var
  Offset: Integer;
  Text: string;
begin
  if (Self = nil) or (Length(FOffsets) = 0) then Exit(False);
  Find(Unix, Offset, Result, Text);
end;

function TTimezone.Abbreviation(Unix: Int64): string;
var
  Offset: Integer;
  Flag: Boolean;
begin
  if Self = nil then Exit('UTC');
  Find(Unix, Offset, Flag, Result);
end;

function TTimezone.ToUtc(LocalSeconds: Int64): Int64;
var
  Before, After: Integer;
begin
  if Self = nil then Exit(LocalSeconds);
  Before := OffsetAt(LocalSeconds - 86400);
  After := OffsetAt(LocalSeconds + 86400);
  Result := LocalSeconds - Before;
  if (Before = After) or (OffsetAt(Result) = Before) then
  begin
    { short transition in the middle of the day }
    if OffsetAt(Result) <> Before then Result := LocalSeconds - OffsetAt(Result);
    Exit;
  end;
  if OffsetAt(LocalSeconds - After) = After then Result := LocalSeconds - After;
  { otherwise, a time that does not exist: moves forward by the size of the gap }
end;

function ZoneDir: string;
begin
  Result := GetEnvironmentVariable('TZDIR');
  if Result = '' then Result := '/usr/share/zoneinfo';
end;

function FindTimezone(const Name: string): TTimezone;
var
  I, Off: Integer;
  Timezone: TTimezone;

  function Two(At: Integer): Integer;
  begin
    if not (Name[At] in ['0'..'9']) or not (Name[At + 1] in ['0'..'9']) then raise ECarbon.Create('Invalid time zone');
    Result := (Ord(Name[At]) - 48) * 10 + Ord(Name[At + 1]) - 48;
  end;

begin
  if (Name = '') or (Name = 'UTC') or (Name = 'Z') or (Name = 'GMT') or (Name = '+00:00') then Exit(nil);
  if Name[1] in ['+', '-'] then
  begin
    { +hh:mm, +hhmm or +hh. Separate table of fixed size: dates from outside must not use up the limit for names }
    if not (Length(Name) in [3, 5, 6]) or ((Length(Name) = 6) and (Name[4] <> ':')) then raise ECarbon.Create('Invalid time zone');
    Off := Two(2) * 60;
    if Length(Name) > 3 then
    begin
      I := Two(Length(Name) - 1);
      if I > 59 then raise ECarbon.Create('Invalid time zone');
      Inc(Off, I);
    end;
    if Off > High(OffsetZones) then raise ECarbon.Create('Invalid time zone');
    if Off = 0 then Exit(nil);
    if Name[1] = '-' then Off := -Off;
    EnterCriticalSection(ZoneLock);
    Result := OffsetZones[Off];
    if Result = nil then
    begin
      Result := TTimezone.Create;
      Result.FName := OffsetText(Off * 60, True);
      SetLength(Result.FOffsets, 1);
      SetLength(Result.FDst, 1);
      SetLength(Result.FAbbr, 1);
      Result.FOffsets[0] := Off * 60;
      Result.FAbbr[0] := Result.FName;
      OffsetZones[Off] := Result;
    end;
    LeaveCriticalSection(ZoneLock);
    Exit;
  end;
  EnterCriticalSection(ZoneLock);
  try
    for I := 0 to High(Zones) do
      if Zones[I].FName = Name then Exit(Zones[I]);
    if Length(Zones) > 1000 then raise ECarbon.Create('Too many time zones loaded');
    for I := 1 to Length(Name) do
      if not (Name[I] in ['a'..'z', 'A'..'Z', '0'..'9', '_', '+', '-', '/', ':']) then
        raise ECarbon.Create('Invalid time zone');
    Timezone := TTimezone.Create;
    try
      Timezone.FName := Name;
      { posix/ and right/ are copies (the latter with leap seconds): they are not time zone names }
      if (Name[1] = '/') or (Copy(Name, 1, 6) = 'posix/') or (Copy(Name, 1, 6) = 'right/') or
        DirectoryExists(ZoneDir + '/' + Name) then
        raise ECarbon.Create('Unknown time zone: ' + Name);
      Timezone.Load(ZoneDir + '/' + Name);
    except
      Timezone.Free;
      raise;
    end;
    SetLength(Zones, Length(Zones) + 1);
    Zones[High(Zones)] := Timezone;
    Result := Timezone;
  finally
    LeaveCriticalSection(ZoneLock);
  end;
end;

{ ---------- Carbon ---------- }

function ZoneOr(const Name: string): TTimezone;
begin
  if Name = '' then Result := DefaultZone else Result := FindTimezone(Name);
end;

function Carbon.LocalMs: Int64;
begin
  if FZone = nil then Result := FMs
  else Result := FMs + Int64(FZone.OffsetAt(FloorDiv(FMs, 1000))) * 1000;
end;

class function Carbon.FromLocal(Ms: Int64; Zone: TTimezone): Carbon;
var
  Sec: Int64;
begin
  Sec := FloorDiv(Ms, 1000);
  Result.FZone := Zone;
  Result.FMs := Zone.ToUtc(Sec) * 1000 + (Ms - Sec * 1000);
end;

procedure Carbon.Decode(out Year, Month, Day, Hour, Minute, Second, Ms: Integer);
var
  Lowest, Days: Int64;
  Remainder: Integer;
begin
  Lowest := LocalMs;
  Days := FloorDiv(Lowest, 86400000);
  CivilFromDays(Days, Year, Month, Day);
  Remainder := Lowest - Days * 86400000;
  Ms := Remainder mod 1000;
  Remainder := Remainder div 1000;
  Second := Remainder mod 60;
  Minute := Remainder div 60 mod 60;
  Hour := Remainder div 3600;
end;

{ out-of-range month and day roll forward or back }
class function Carbon.Encode(Year, Month, Day, Hour, Minute, Second, Ms: Integer; Zone: TTimezone): Carbon;
var
  Total: Int64;
begin
  Total := Int64(Year) * 12 + Month - 1;
  Year := FloorDiv(Total, 12);
  Month := Total - Int64(Year) * 12 + 1;
  Result := FromLocal((DaysFromCivil(Year, Month, 1) + Day - 1) * 86400000 +
    (Int64(Hour) * 3600 + Int64(Minute) * 60 + Second) * 1000 + Ms, Zone);
end;

class procedure Carbon.SetTimezone(const Name: string);
begin
  DefaultZone := FindTimezone(Name);
end;

class function Carbon.DefaultTimezone: TTimezone;
begin
  Result := DefaultZone;
end;

class function Carbon.Now: Carbon;
begin
  Result.FMs := ClockMs;
  Result.FZone := DefaultZone;
end;

class function Carbon.Now(const Zone: string): Carbon;
begin
  Result.FMs := ClockMs;
  Result.FZone := FindTimezone(Zone);
end;

class function Carbon.Today: Carbon;
begin
  Result := Now.StartOfDay;
end;

class function Carbon.Tomorrow: Carbon;
begin
  Result := Now.AddDays(1).StartOfDay;
end;

class function Carbon.Yesterday: Carbon;
begin
  Result := Now.SubDays(1).StartOfDay;
end;

class function Carbon.TryParse(const Text: string; out Value: Carbon; const Zone: string): Boolean;
var
  Cursor: PChar;
  Years, Months, Days, Hours, Minutes, Sec, Ms, Index: Integer;
  Part, ZoneText: string;
  Ts: Int64;
  CurrentTimezone: TTimezone;

  function Digits(Count: Integer; out Value: Integer): Boolean;
  var
    K: Integer;
  begin
    Value := 0;
    for K := 1 to Count do
    begin
      if not (Cursor^ in ['0'..'9']) then Exit(False);
      Value := Value * 10 + Ord(Cursor^) - 48;
      Inc(Cursor);
    end;
    Result := True;
  end;

begin
  Result := False;
  Value.FMs := 0;
  Value.FZone := nil;
  Part := Trim(Text);
  if Part = '' then Exit;
  CurrentTimezone := ZoneOr(Zone);
  case LowerCase(Part) of
    'now': begin Value := Now; Value.FZone := CurrentTimezone; Exit(True); end;
    'today': begin Value := Now; Value.FZone := CurrentTimezone; Value := Value.StartOfDay; Exit(True); end;
    'tomorrow': begin Value := Now; Value.FZone := CurrentTimezone; Value := Value.AddDays(1).StartOfDay; Exit(True); end;
    'yesterday': begin Value := Now; Value.FZone := CurrentTimezone; Value := Value.SubDays(1).StartOfDay; Exit(True); end;
  end;
  if Part[1] = '@' then
  begin
    if not TryStrToInt64(Copy(Part, 2, MaxInt), Ts) or (Ts < -253402300799) or (Ts > 253402300799) then Exit;
    Value := FromTimestamp(Ts, 'UTC');
    Exit(True);
  end;
  Cursor := PChar(Part);
  Hours := 0; Minutes := 0; Sec := 0; Ms := 0;
  if not Digits(4, Years) or (Cursor^ <> '-') then Exit;
  Inc(Cursor);
  if not Digits(2, Months) or (Cursor^ <> '-') then Exit;
  Inc(Cursor);
  if not Digits(2, Days) then Exit;
  if (Years < 1) or (Months < 1) or (Months > 12) or (Days < 1) or (Days > MonthDays(Years, Months)) then Exit;
  if Cursor^ in ['T', 't', ' '] then
  begin
    Inc(Cursor);
    if not Digits(2, Hours) or (Cursor^ <> ':') then Exit;
    Inc(Cursor);
    if not Digits(2, Minutes) then Exit;
    if Cursor^ = ':' then
    begin
      Inc(Cursor);
      if not Digits(2, Sec) then Exit;
      if Cursor^ in ['.', ','] then
      begin
        Inc(Cursor);
        Index := 100;
        if not (Cursor^ in ['0'..'9']) then Exit;
        while Cursor^ in ['0'..'9'] do
        begin
          Ms := Ms + (Ord(Cursor^) - 48) * Index;
          Index := Index div 10;
          Inc(Cursor);
        end;
      end;
    end;
    if (Hours > 23) or (Minutes > 59) or (Sec > 59) then Exit;
    if Cursor^ = ' ' then Inc(Cursor);
    ZoneText := Cursor;
    if ZoneText <> '' then
      try
        if (ZoneText = 'z') or (ZoneText = 'Z') then CurrentTimezone := nil
        else CurrentTimezone := FindTimezone(ZoneText);
      except
        on ECarbon do Exit;
      end;
  end
  else if Cursor^ <> #0 then Exit;
  Value := Encode(Years, Months, Days, Hours, Minutes, Sec, Ms, CurrentTimezone);
  Result := True;
end;

class function Carbon.Parse(const Text, Zone: string): Carbon;
begin
  if not TryParse(Text, Result, Zone) then
    raise ECarbon.Create('Invalid date: ' + EscapeControls(Copy(Text, 1, 40)));
end;

class function Carbon.CreateFromFormat(const Fmt, Text, Zone: string): Carbon;
var
  Index, Years, Months, Days, Hours, Minutes, Sec, Value: Integer;
  Cursor: PChar;
  Moment: Carbon;
  Pm, HasPm, HasTime, HasYear, HasMonth, HasDay: Boolean;
  Ts: Int64;
  CurrentTimezone: TTimezone;

  procedure Bad;
  begin
    raise ECarbon.Create('The date does not match the format ' + Fmt);
  end;

  function Num(Min_, Max_: Integer): Integer;
  var
    Slot: Integer;
  begin
    Result := 0;
    Slot := 0;
    while (Cursor^ in ['0'..'9']) and (Slot < Max_) do
    begin
      Result := Result * 10 + Ord(Cursor^) - 48;
      Inc(Cursor);
      Inc(Slot);
    end;
    if Slot < Min_ then Bad;
  end;

begin
  CurrentTimezone := ZoneOr(Zone);
  Moment := Now;
  Moment.FZone := CurrentTimezone;
  Moment.Decode(Years, Months, Days, Hours, Minutes, Sec, Value);
  HasPm := False; Pm := False; HasTime := False; HasYear := False; HasMonth := False; HasDay := False;
  Cursor := PChar(Text);
  Index := 1;
  while Index <= Length(Fmt) do
  begin
    case Fmt[Index] of
      'Y': begin Years := Num(4, 4); HasYear := True; end;
      'y': begin Years := 2000 + Num(2, 2); if Years >= 2070 then Dec(Years, 100); HasYear := True; end;
      'm', 'n': begin Months := Num(1, 2); HasMonth := True; end;
      'd', 'j': begin Days := Num(1, 2); HasDay := True; end;
      'H', 'G', 'h', 'g', 'i', 's':
        begin
          if not HasTime then begin Hours := 0; Minutes := 0; Sec := 0; end;
          HasTime := True;
          case Fmt[Index] of
            'i': Minutes := Num(2, 2);
            's': Sec := Num(2, 2);
          else
            Hours := Num(1, 2);
          end;
        end;
      'A', 'a':
        begin
          HasPm := True;
          Pm := UpCase(Cursor^) = 'P';
          if not (UpCase(Cursor^) in ['A', 'P']) or (UpCase((Cursor + 1)^) <> 'M') then Bad;
          Inc(Cursor, 2);
        end;
      'U':
        begin
          Ts := 0;
          Value := 0;
          while (Cursor^ in ['0'..'9']) and (Value < 12) do
          begin
            Ts := Ts * 10 + Ord(Cursor^) - 48;
            Inc(Cursor);
            Inc(Value);
          end;
          if (Value = 0) or (Cursor^ <> #0) then Bad;
          Exit(FromTimestamp(Ts, 'UTC'));
        end;
      { ! resets everything to 1970-01-01 00:00:00; | only what the format has not read yet }
      '!', '|':
        begin
          if (Fmt[Index] = '!') or not HasYear then Years := 1970;
          if (Fmt[Index] = '!') or not HasMonth then Months := 1;
          if (Fmt[Index] = '!') or not HasDay then Days := 1;
          if (Fmt[Index] = '!') or not HasTime then begin Hours := 0; Minutes := 0; Sec := 0; end;
          HasTime := True;
        end;
      '\':
        begin
          Inc(Index);
          if (Index > Length(Fmt)) or (Cursor^ <> Fmt[Index]) then Bad;
          Inc(Cursor);
        end;
    else
      if Cursor^ <> Fmt[Index] then Bad;
      Inc(Cursor);
    end;
    Inc(Index);
  end;
  if Cursor^ <> #0 then Bad;
  if HasPm then
  begin
    if (Hours < 1) or (Hours > 12) then Bad;
    Hours := Hours mod 12;
    if Pm then Inc(Hours, 12);
  end;
  if (Months < 1) or (Months > 12) or (Hours > 23) or (Minutes > 59) or (Sec > 59) or (Days < 1) then Bad;
  { without a day in the format, today's is used: 'Y-m' with February on the 31st rolls into March; use '!Y-m' }
  if HasDay and (HasMonth or HasYear) and (Days > MonthDays(Years, Months)) then Bad;
  Result := Encode(Years, Months, Days, Hours, Minutes, Sec, 0, CurrentTimezone);
end;

class function Carbon.CreateDate(Year, Month, Day, Hour, Minute, Second: Integer; const Zone: string): Carbon;
begin
  Result := Encode(Year, Month, Day, Hour, Minute, Second, 0, ZoneOr(Zone));
end;

class function Carbon.FromTimestamp(Unix: Int64; const Zone: string): Carbon;
begin
  Result := FromTimestampMs(Unix * 1000, Zone);
end;

class function Carbon.FromTimestampMs(Ms: Int64; const Zone: string): Carbon;
begin
  Result.FMs := Ms;
  Result.FZone := ZoneOr(Zone);
end;

class function Carbon.FromDateTime(Moment: TDateTime): Carbon;
begin
  Result := FromLocal(Round((Moment - 25569) * 86400000), DefaultZone);
end;

class procedure Carbon.SetTestNow(const Moment: Carbon);
begin
  InterlockedExchange64(FrozenMs, Moment.FMs);
  Frozen := True;
end;

class procedure Carbon.SetTestNow;
begin
  Frozen := False;
end;

class procedure Carbon.Travel(Seconds: Int64);
begin
  if not Frozen then SetTestNow(Now);
  InterlockedExchangeAdd64(FrozenMs, Seconds * 1000);
end;

class function Carbon.HasTestNow: Boolean;
begin
  Result := Frozen;
end;

function Carbon.AddMonths(Count: Integer): Carbon;
var
  Years, Months, Days, Hours, Mi, Seconds, Ms: Integer;
begin
  Decode(Years, Months, Days, Hours, Mi, Seconds, Ms);
  Result := Encode(Years, Months + Count, Days, Hours, Mi, Seconds, Ms, FZone);
end;

function Carbon.AddMonthsNoOverflow(Count: Integer): Carbon;
var
  Years, Months, Days, Hours, Mi, Seconds, Ms: Integer;
  Ticks: Int64;
begin
  Decode(Years, Months, Days, Hours, Mi, Seconds, Ms);
  Ticks := Int64(Years) * 12 + Months - 1 + Count;
  Years := FloorDiv(Ticks, 12);
  Months := Ticks - Int64(Years) * 12 + 1;
  Result := Encode(Years, Months, Min(Days, MonthDays(Years, Months)), Hours, Mi, Seconds, Ms, FZone);
end;

function Carbon.AddYears(Count: Integer): Carbon;
begin
  Result := AddMonths(Count * 12);
end;

function Carbon.AddDays(Count: Integer): Carbon;
begin
  Result := FromLocal(LocalMs + Int64(Count) * 86400000, FZone);
end;

function Carbon.AddWeeks(Count: Integer): Carbon;
begin
  Result := AddDays(Count * 7);
end;

function Carbon.AddMilliseconds(Count: Int64): Carbon;
begin
  Result.FMs := FMs + Count;
  Result.FZone := FZone;
end;

function Carbon.AddSeconds(Count: Int64): Carbon;
begin
  Result := AddMilliseconds(Count * 1000);
end;

function Carbon.AddMinutes(Count: Integer): Carbon;
begin
  Result := AddMilliseconds(Int64(Count) * 60000);
end;

function Carbon.AddHours(Count: Integer): Carbon;
begin
  Result := AddMilliseconds(Int64(Count) * 3600000);
end;

function Carbon.SubYears(Count: Integer): Carbon;
begin
  Result := AddYears(-Count);
end;

function Carbon.SubMonths(Count: Integer): Carbon;
begin
  Result := AddMonths(-Count);
end;

function Carbon.SubWeeks(Count: Integer): Carbon;
begin
  Result := AddWeeks(-Count);
end;

function Carbon.SubDays(Count: Integer): Carbon;
begin
  Result := AddDays(-Count);
end;

function Carbon.SubHours(Count: Integer): Carbon;
begin
  Result := AddHours(-Count);
end;

function Carbon.SubMinutes(Count: Integer): Carbon;
begin
  Result := AddMinutes(-Count);
end;

function Carbon.SubSeconds(Count: Int64): Carbon;
begin
  Result := AddSeconds(-Count);
end;

function Carbon.StartOfDay: Carbon;
begin
  Result := FromLocal(FloorDiv(LocalMs, 86400000) * 86400000, FZone);
end;

function Carbon.EndOfDay: Carbon;
begin
  Result := FromLocal(FloorDiv(LocalMs, 86400000) * 86400000 + 86399999, FZone);
end;

function Carbon.StartOfHour: Carbon;
begin
  Result := AddMilliseconds(-(LocalMs - FloorDiv(LocalMs, 3600000) * 3600000));
end;

function Carbon.EndOfHour: Carbon;
begin
  Result := StartOfHour.AddMilliseconds(3599999);
end;

function Carbon.StartOfWeek: Carbon;
begin
  Result := SubDays((DayOfWeek + 6) mod 7).StartOfDay;
end;

function Carbon.EndOfWeek: Carbon;
begin
  Result := StartOfWeek.AddDays(6).EndOfDay;
end;

function Carbon.StartOfMonth: Carbon;
begin
  Result := Encode(Year, Month, 1, 0, 0, 0, 0, FZone);
end;

function Carbon.EndOfMonth: Carbon;
begin
  Result := Encode(Year, Month, DaysInMonth, 23, 59, 59, 999, FZone);
end;

function Carbon.StartOfYear: Carbon;
begin
  Result := Encode(Year, 1, 1, 0, 0, 0, 0, FZone);
end;

function Carbon.EndOfYear: Carbon;
begin
  Result := Encode(Year, 12, 31, 23, 59, 59, 999, FZone);
end;

function Carbon.DiffInMilliseconds(const Other: Carbon): Int64;
begin
  Result := Other.FMs - FMs;
end;

function Carbon.DiffInSeconds(const Other: Carbon): Int64;
begin
  Result := (Other.FMs - FMs) div 1000;
end;

function Carbon.DiffInMinutes(const Other: Carbon): Int64;
begin
  Result := (Other.FMs - FMs) div 60000;
end;

function Carbon.DiffInHours(const Other: Carbon): Int64;
begin
  Result := (Other.FMs - FMs) div 3600000;
end;

function Carbon.DiffInDays(const Other: Carbon): Int64;
var
  Moment: Carbon;
begin
  { calendar days in the time zone of Self: daylight saving time does not affect the count }
  Moment := Other;
  Moment.FZone := FZone;
  Result := (Moment.LocalMs - LocalMs) div 86400000;
end;

function Carbon.DiffInWeeks(const Other: Carbon): Int64;
begin
  Result := DiffInDays(Other) div 7;
end;

function Carbon.DiffInMonths(const Other: Carbon): Int64;
var
  Left, Right: Carbon;
  Neg: Boolean;
begin
  Left := Self;
  Right := Other;
  Right.FZone := FZone;
  Neg := Right.FMs < Left.FMs;
  if Neg then
  begin
    Left := Right;
    Right := Self;
  end;
  Result := (Int64(Right.Year) - Left.Year) * 12 + Right.Month - Left.Month;
  while (Result > 0) and (Left.AddMonthsNoOverflow(Result).FMs > Right.FMs) do Dec(Result);
  if Neg then Result := -Result;
end;

function Carbon.DiffInYears(const Other: Carbon): Int64;
begin
  Result := DiffInMonths(Other) div 12;
end;

function Carbon.Age: Integer;
begin
  Result := DiffInYears(Now);
end;

const
  UnitEn: array[0..6] of TPair = (('second', 'seconds'), ('minute', 'minutes'), ('hour', 'hours'), ('day', 'days'),
    ('week', 'weeks'), ('month', 'months'), ('year', 'years'));
  UnitPt: array[0..6] of TPair = (('segundo', 'segundos'), ('minuto', 'minutos'), ('hora', 'horas'), ('dia', 'dias'),
    ('semana', 'semanas'), ('mês', 'meses'), ('ano', 'anos'));

{ from A to Right, already in order }
function HumanSpan(const Left, Right: Carbon; Pt: Boolean): string;
var
  Count: Int64;
  Value: Integer;
begin
  Value := 6;
  Count := Left.DiffInYears(Right);
  if Count = 0 then begin Value := 5; Count := Left.DiffInMonths(Right); end;
  if Count = 0 then begin Value := 4; Count := Left.DiffInWeeks(Right); end;
  if Count = 0 then begin Value := 3; Count := Left.DiffInDays(Right); end;
  if Count = 0 then begin Value := 2; Count := Left.DiffInHours(Right); end;
  if Count = 0 then begin Value := 1; Count := Left.DiffInMinutes(Right); end;
  if Count = 0 then begin Value := 0; Count := Left.DiffInSeconds(Right); end;
  if Pt then Result := UnitPt[Value][Ord(Count <> 1)] else Result := UnitEn[Value][Ord(Count <> 1)];
  Result := IntToStr(Count) + ' ' + Result;
end;

class procedure Carbon.SetLocale(const Locale: string);
begin
  CarbonLocale := LocaleOr(Locale, 'en');
end;

function Carbon.DiffForHumans(const Locale: string): string;
var
  Moment: Carbon;
  Pt: Boolean;
begin
  Moment := Now;
  Moment.FZone := FZone;
  Pt := Copy(LocaleOr(Locale, CarbonLocale), 1, 2) = 'pt';
  if FMs <= Moment.FMs then
    if Pt then Result := 'há ' + HumanSpan(Self, Moment, True) else Result := HumanSpan(Self, Moment, False) + ' ago'
  else
    if Pt then Result := 'em ' + HumanSpan(Moment, Self, True) else Result := HumanSpan(Moment, Self, False) + ' from now';
end;

function Carbon.DiffForHumans(const Other: Carbon; const Locale: string): string;
var
  Pt: Boolean;
begin
  Pt := Copy(LocaleOr(Locale, CarbonLocale), 1, 2) = 'pt';
  if FMs <= Other.FMs then
  begin
    Result := HumanSpan(Self, Other, Pt);
    if Pt then Result := Result + ' antes' else Result := Result + ' before';
  end
  else
  begin
    Result := HumanSpan(Other, Self, Pt);
    if Pt then Result := Result + ' depois' else Result := Result + ' after';
  end;
end;

function Carbon.IsPast: Boolean;
begin
  Result := FMs < ClockMs;
end;

function Carbon.IsFuture: Boolean;
begin
  Result := FMs > ClockMs;
end;

function Carbon.IsSameDay(const Other: Carbon): Boolean;
var
  Moment: Carbon;
begin
  Moment := Other;
  Moment.FZone := FZone;
  Result := FloorDiv(LocalMs, 86400000) = FloorDiv(Moment.LocalMs, 86400000);
end;

function Carbon.IsToday: Boolean;
begin
  Result := IsSameDay(Now);
end;

function Carbon.IsWeekend: Boolean;
begin
  Result := DayOfWeek in [0, 6];
end;

function Carbon.IsLeapYear: Boolean;
begin
  Result := LeapYear(Year);
end;

function Carbon.Between(const Left, Right: Carbon): Boolean;
begin
  if Left.FMs <= Right.FMs then Result := (FMs >= Left.FMs) and (FMs <= Right.FMs)
  else Result := (FMs >= Right.FMs) and (FMs <= Left.FMs);
end;

const
  DayEn: array[0..6] of string = ('Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday');
  DayPt: array[0..6] of string = ('domingo', 'segunda-feira', 'terça-feira', 'quarta-feira', 'quinta-feira',
    'sexta-feira', 'sábado');
  DayPtShort: array[0..6] of string = ('dom', 'seg', 'ter', 'qua', 'qui', 'sex', 'sáb');
  MonthEn: array[1..12] of string = ('January', 'February', 'March', 'April', 'May', 'June', 'July', 'August',
    'September', 'October', 'November', 'December');
  MonthPt: array[1..12] of string = ('janeiro', 'fevereiro', 'março', 'abril', 'maio', 'junho', 'julho', 'agosto',
    'setembro', 'outubro', 'novembro', 'dezembro');

function DoFormat(const Moment: Carbon; const Fmt: string; Pt: Boolean): string;
var
  Year, Month, Day, Hour, Minute, Second, Ms, Index, Dow, Doy, Wk, Wy, Off: Integer;
  Writer: TJsonWriter;

  procedure Two(Value: Integer);
  begin
    Writer.Ch(Chr(48 + Value div 10));
    Writer.Ch(Chr(48 + Value mod 10));
  end;

  procedure IsoWeek;
  var
    Thu: Int64;
    M2, D2: Integer;
  begin
    { a week belongs to the year of its Thursday }
    Thu := DaysFromCivil(Year, Month, Day) - (Dow + 6) mod 7 + 3;
    CivilFromDays(Thu, Wy, M2, D2);
    Wk := (Thu - DaysFromCivil(Wy, 1, 1)) div 7 + 1;
  end;

begin
  Moment.Decode(Year, Month, Day, Hour, Minute, Second, Ms);
  Dow := Moment.DayOfWeek;
  Off := Moment.UtcOffset * 60;
  InitWriter(Writer, Length(Fmt) * 3 + 16);
  Index := 1;
  while Index <= Length(Fmt) do
  begin
    case Fmt[Index] of
      'Y': begin if Year < 1000 then Writer.Add(StringOfChar('0', 4 - Length(IntToStr(Year)))); Writer.Int(Year); end;
      'y': Two(Year mod 100);
      'm': Two(Month);
      'n': Writer.Int(Month);
      'd': Two(Day);
      'j': Writer.Int(Day);
      'H': Two(Hour);
      'G': Writer.Int(Hour);
      'h': Two((Hour + 11) mod 12 + 1);
      'g': Writer.Int((Hour + 11) mod 12 + 1);
      'i': Two(Minute);
      's': Two(Second);
      'v': begin Writer.Ch(Chr(48 + Ms div 100)); Two(Ms mod 100); end;
      'u': begin Writer.Ch(Chr(48 + Ms div 100)); Two(Ms mod 100); Writer.Add('000'); end;
      'A': if Hour < 12 then Writer.Add('AM') else Writer.Add('PM');
      'a': if Hour < 12 then Writer.Add('am') else Writer.Add('pm');
      'D': if Pt then Writer.Add(DayPtShort[Dow]) else Writer.Add(Copy(DayEn[Dow], 1, 3));
      'l': if Pt then Writer.Add(DayPt[Dow]) else Writer.Add(DayEn[Dow]);
      'w': Writer.Int(Dow);
      'N': Writer.Int((Dow + 6) mod 7 + 1);
      'z':
        begin
          Doy := DaysFromCivil(Year, Month, Day) - DaysFromCivil(Year, 1, 1);
          Writer.Int(Doy);
        end;
      'W': begin IsoWeek; Two(Wk); end;
      'o': begin IsoWeek; Writer.Int(Wy); end;
      't': Writer.Int(MonthDays(Year, Month));
      'L': Writer.Int(Ord(LeapYear(Year)));
      'F': if Pt then Writer.Add(MonthPt[Month]) else Writer.Add(MonthEn[Month]);
      'M': if Pt then Writer.Add(Copy(MonthPt[Month], 1, 3)) else Writer.Add(Copy(MonthEn[Month], 1, 3));
      'S':
        case Day of
          1, 21, 31: Writer.Add('st');
          2, 22: Writer.Add('nd');
          3, 23: Writer.Add('rd');
        else
          Writer.Add('th');
        end;
      'e': Writer.Add(Moment.TimezoneName);
      'T': Writer.Add(Moment.FZone.Abbreviation(Moment.Timestamp));
      'I': Writer.Int(Ord(Moment.FZone.IsDst(Moment.Timestamp)));
      'P': Writer.Add(OffsetText(Off, True));
      'p': if Off = 0 then Writer.Ch('Z') else Writer.Add(OffsetText(Off, True));
      'O': Writer.Add(OffsetText(Off, False));
      'Z': Writer.Int(Off);
      'U': Writer.Int(Moment.Timestamp);
      'c': Writer.Add(DoFormat(Moment, 'Y-m-d\TH:i:sP', False));
      'r': Writer.Add(DoFormat(Moment, 'D, d M Y H:i:s O', False));
      '\':
        begin
          Inc(Index);
          if Index <= Length(Fmt) then Writer.Ch(Fmt[Index]);
        end;
    else
      Writer.Ch(Fmt[Index]);
    end;
    Inc(Index);
  end;
  Result := Writer.Done;
end;

function Carbon.Format(const Fmt: string): string;
begin
  Result := DoFormat(Self, Fmt, False);
end;

function Carbon.TranslatedFormat(const Fmt, Locale: string): string;
begin
  Result := DoFormat(Self, Fmt, Copy(LocaleOr(Locale, CarbonLocale), 1, 2) = 'pt');
end;

function Carbon.ToIso8601: string;
begin
  Result := Format('Y-m-d\TH:i:sP');
end;

function Carbon.ToJson: string;
begin
  Result := Utc.Format('Y-m-d\TH:i:s.u\Z');
end;

function Carbon.ToDateTimeString: string;
begin
  Result := Format('Y-m-d H:i:s');
end;

function Carbon.ToDateString: string;
begin
  Result := Format('Y-m-d');
end;

function Carbon.ToTimeString: string;
begin
  Result := Format('H:i:s');
end;

function Carbon.ToRfc7231: string;
begin
  Result := Utc.Format('D, d M Y H:i:s \G\M\T');
end;

function Carbon.ToDateTime: TDateTime;
begin
  Result := LocalMs / 86400000 + 25569;
end;

function Carbon.Timestamp: Int64;
begin
  Result := FloorDiv(FMs, 1000);
end;

function Carbon.TimestampMs: Int64;
begin
  Result := FMs;
end;

function Carbon.Timezone(const Name: string): Carbon;
begin
  Result.FMs := FMs;
  Result.FZone := FindTimezone(Name);
end;

function Carbon.Utc: Carbon;
begin
  Result.FMs := FMs;
  Result.FZone := nil;
end;

function Carbon.TimezoneName: string;
begin
  if FZone = nil then Result := 'UTC' else Result := FZone.FName;
end;

function Carbon.UtcOffset: Integer;
begin
  Result := FZone.OffsetAt(Timestamp) div 60;
end;

function Carbon.Year: Integer;
var
  Months, Days, Hours, Minutes, Seconds, Ms: Integer;
begin
  Decode(Result, Months, Days, Hours, Minutes, Seconds, Ms);
end;

function Carbon.Month: Integer;
var
  Years, Days, Hours, Minutes, Seconds, Ms: Integer;
begin
  Decode(Years, Result, Days, Hours, Minutes, Seconds, Ms);
end;

function Carbon.Day: Integer;
var
  Years, Months, Hours, Minutes, Seconds, Ms: Integer;
begin
  Decode(Years, Months, Result, Hours, Minutes, Seconds, Ms);
end;

function Carbon.Hour: Integer;
var
  Years, Months, Days, Minutes, Seconds, Ms: Integer;
begin
  Decode(Years, Months, Days, Result, Minutes, Seconds, Ms);
end;

function Carbon.Minute: Integer;
var
  Years, Months, Days, Hours, Seconds, Ms: Integer;
begin
  Decode(Years, Months, Days, Hours, Result, Seconds, Ms);
end;

function Carbon.Second: Integer;
var
  Years, Months, Days, Hours, Minutes, Ms: Integer;
begin
  Decode(Years, Months, Days, Hours, Minutes, Result, Ms);
end;

function Carbon.DayOfWeek: Integer;
begin
  Result := (FloorDiv(LocalMs, 86400000) + 4) mod 7;
  if Result < 0 then Inc(Result, 7);
end;

function Carbon.DayOfYear: Integer;
begin
  Result := FloorDiv(LocalMs, 86400000) - DaysFromCivil(Year, 1, 1) + 1;
end;

function Carbon.DaysInMonth: Integer;
begin
  Result := MonthDays(Year, Month);
end;

class operator Carbon.:= (Moment: TDateTime): Carbon;
begin
  Result := FromDateTime(Moment);
end;

class operator Carbon.:= (const Moment: Carbon): TDateTime;
begin
  Result := Moment.ToDateTime;
end;

class operator Carbon.:= (const Moment: Carbon): TJsonValue;
begin
  Result := Moment.ToDateTime;
end;

class operator Carbon.:= (const Moment: Carbon): TDbValue;
var
  Instant: TDateTime;
begin
  Instant := Moment;
  Result := Instant;
end;

class operator Carbon.= (const Left, Right: Carbon): Boolean;
begin
  Result := Left.FMs = Right.FMs;
end;

class operator Carbon.<> (const Left, Right: Carbon): Boolean;
begin
  Result := Left.FMs <> Right.FMs;
end;

class operator Carbon.< (const Left, Right: Carbon): Boolean;
begin
  Result := Left.FMs < Right.FMs;
end;

class operator Carbon.> (const Left, Right: Carbon): Boolean;
begin
  Result := Left.FMs > Right.FMs;
end;

class operator Carbon.<= (const Left, Right: Carbon): Boolean;
begin
  Result := Left.FMs <= Right.FMs;
end;

class operator Carbon.>= (const Left, Right: Carbon): Boolean;
begin
  Result := Left.FMs >= Right.FMs;
end;

procedure FreeZones;
var
  I: Integer;
begin
  for I := 0 to High(Zones) do Zones[I].Free;
  Zones := nil;
  for I := Low(OffsetZones) to High(OffsetZones) do OffsetZones[I].Free;
end;

initialization
  InitCriticalSection(ZoneLock);

finalization
  FreeZones;
  DoneCriticalSection(ZoneLock);

end.
