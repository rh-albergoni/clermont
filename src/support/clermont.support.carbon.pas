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
    procedure ParseRule(const S: string);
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
    procedure Decode(out Y, M, D, H, N, S, Ms: Integer);
    class function Encode(Y, M, D, H, N, S, Ms: Integer; Zone: TTimezone): Carbon; static;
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
    class function Parse(const S: string; const Zone: string = ''): Carbon; static;
    class function TryParse(const S: string; out Value: Carbon; const Zone: string = ''): Boolean; static;
    { letters: CreateFromFormat('d/m/Y H:i', '31/12/2026 10:00') }
    class function CreateFromFormat(const Fmt, S: string; const Zone: string = ''): Carbon; static;
    class function CreateDate(Y, M, D: Integer; H: Integer = 0; N: Integer = 0; S: Integer = 0; const Zone: string = ''): Carbon; static;
    class function FromTimestamp(Unix: Int64; const Zone: string = ''): Carbon; static;
    class function FromTimestampMs(Ms: Int64; const Zone: string = ''): Carbon; static;
    { TDateTime already in the default time zone }
    class function FromDateTime(V: TDateTime): Carbon; static;

    { freezes the clock: for tests only }
    class procedure SetTestNow(const V: Carbon); static; overload;
    class procedure SetTestNow; static; overload;
    class procedure Travel(Seconds: Int64); static;
    class function HasTestNow: Boolean; static;

    function AddYears(N: Integer = 1): Carbon;
    function AddMonths(N: Integer = 1): Carbon;
    { Jan 31 + 1 month = Feb 28 (AddMonths gives Mar 3) }
    function AddMonthsNoOverflow(N: Integer = 1): Carbon;
    function AddWeeks(N: Integer = 1): Carbon;
    function AddDays(N: Integer = 1): Carbon;
    function AddHours(N: Integer = 1): Carbon;
    function AddMinutes(N: Integer = 1): Carbon;
    function AddSeconds(N: Int64 = 1): Carbon;
    function AddMilliseconds(N: Int64): Carbon;
    function SubYears(N: Integer = 1): Carbon;
    function SubMonths(N: Integer = 1): Carbon;
    function SubWeeks(N: Integer = 1): Carbon;
    function SubDays(N: Integer = 1): Carbon;
    function SubHours(N: Integer = 1): Carbon;
    function SubMinutes(N: Integer = 1): Carbon;
    function SubSeconds(N: Int64 = 1): Carbon;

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
    function Between(const A, B: Carbon): Boolean;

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

    class operator := (V: TDateTime): Carbon;
    class operator := (const V: Carbon): TDateTime;
    { Obj(['time', Carbon.Now]) }
    class operator := (const V: Carbon): TJsonValue;
    { straight into a query: .Where('created_at', '<', Carbon.Now.SubDays(2)) }
    class operator := (const V: Carbon): TDbValue;
    class operator = (const A, B: Carbon): Boolean;
    class operator <> (const A, B: Carbon): Boolean;
    class operator < (const A, B: Carbon): Boolean;
    class operator > (const A, B: Carbon): Boolean;
    class operator <= (const A, B: Carbon): Boolean;
    class operator >= (const A, B: Carbon): Boolean;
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

function FloorDiv(A, B: Int64): Int64;
begin
  Result := A div B;
  if (A mod B <> 0) and ((A < 0) <> (B < 0)) then Dec(Result);
end;

{ days since 1970-01-01, Gregorian calendar }
function DaysFromCivil(Y, M, D: Int64): Int64;
var
  Was, Yoe, Doy, Doe: Int64;
begin
  if M <= 2 then Dec(Y);
  Was := FloorDiv(Y, 400);
  Yoe := Y - Was * 400;
  Doy := (153 * ((M + 9) mod 12) + 2) div 5 + D - 1;
  Doe := Yoe * 365 + Yoe div 4 - Yoe div 100 + Doy;
  Result := Was * 146097 + Doe - 719468;
end;

procedure CivilFromDays(Z: Int64; out Y, M, D: Integer);
var
  Was, Doe, Yoe, Doy, Mp: Int64;
begin
  Inc(Z, 719468);
  Was := FloorDiv(Z, 146097);
  Doe := Z - Was * 146097;
  Yoe := (Doe - Doe div 1460 + Doe div 36524 - Doe div 146096) div 365;
  Doy := Doe - (365 * Yoe + Yoe div 4 - Yoe div 100);
  Mp := (5 * Doy + 2) div 153;
  D := Doy - (153 * Mp + 2) div 5 + 1;
  if Mp < 10 then M := Mp + 3 else M := Mp - 9;
  Y := Yoe + Was * 400;
  if M <= 2 then Inc(Y);
end;

function LeapYear(Y: Integer): Boolean;
begin
  Result := (Y mod 4 = 0) and ((Y mod 100 <> 0) or (Y mod 400 = 0));
end;

function MonthDays(Y, M: Integer): Integer;
const
  D: array[1..12] of Integer = (31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31);
begin
  Result := D[M];
  if (M = 2) and LeapYear(Y) then Result := 29;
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
  F: THandle;
  S: string;
  Size, P, Start: Integer;
  TimeCnt, TypeCnt, CharCnt, LeapCnt, IsStd, IsUt: Integer;
  I, A: Integer;

  function U32(At: Integer): Cardinal;
  begin
    Result := BEtoN(PCardinal(@S[At + 1])^);
  end;

  procedure Header;
  begin
    if (Start + 44 > Size) or (Copy(S, Start + 1, 4) <> 'TZif') then
      raise ECarbon.Create('Invalid time zone file: ' + FileName);
    IsUt := U32(Start + 20); IsStd := U32(Start + 24); LeapCnt := U32(Start + 28);
    TimeCnt := U32(Start + 32); TypeCnt := U32(Start + 36); CharCnt := U32(Start + 40);
  end;

begin
  F := FileOpen(FileName, fmOpenRead or fmShareDenyNone);
  if F = THandle(-1) then raise ECarbon.Create('Unknown time zone: ' + FName);
  try
    Size := FileSeek(F, 0, fsFromEnd);
    FileSeek(F, 0, fsFromBeginning);
    SetLength(S, Size);
    if FileRead(F, PChar(S)^, Size) <> Size then raise ECarbon.Create('Failed to read ' + FileName);
  finally
    FileClose(F);
  end;
  Start := 0;
  Header;
  if S[5] < '2' then raise ECarbon.Create('Time zone file is too old: ' + FileName);
  { skips the 32-bit part }
  Start := 44 + TimeCnt * 5 + TypeCnt * 6 + CharCnt + LeapCnt * 8 + IsStd + IsUt;
  Header;
  P := Start + 44;
  if P + TimeCnt * 9 + TypeCnt * 6 + CharCnt + LeapCnt * 12 + IsStd + IsUt > Size then
    raise ECarbon.Create('Truncated time zone file: ' + FileName);
  SetLength(FTimes, TimeCnt);
  SetLength(FKinds, TimeCnt);
  SetLength(FOffsets, TypeCnt);
  SetLength(FDst, TypeCnt);
  SetLength(FAbbr, TypeCnt);
  for I := 0 to TimeCnt - 1 do FTimes[I] := Int64(BEtoN(PQWord(@S[P + I * 8 + 1])^));
  Inc(P, TimeCnt * 8);
  for I := 0 to TimeCnt - 1 do FKinds[I] := Ord(S[P + I + 1]);
  Inc(P, TimeCnt);
  FFirst := 0;
  for I := TypeCnt - 1 downto 0 do
  begin
    FOffsets[I] := LongInt(U32(P + I * 6));
    FDst[I] := S[P + I * 6 + 5] <> #0;
    if not FDst[I] then FFirst := I;
    A := P + TypeCnt * 6 + Ord(S[P + I * 6 + 6]);
    FAbbr[I] := PChar(@S[A + 1]);
  end;
  Inc(P, TypeCnt * 6 + CharCnt + LeapCnt * 12 + IsStd + IsUt);
  { footer: POSIX rule for after the last transition }
  if (P < Size) and (S[P + 1] = #10) then
    ParseRule(Copy(S, P + 2, Pos(#10, Copy(S, P + 2, MaxInt)) - 1));
end;

procedure TTimezone.ParseRule(const S: string);
var
  P: PChar;
  I: Integer;

  function Name_: string;
  begin
    Result := '';
    if P^ = '<' then
    begin
      Inc(P);
      while not (P^ in ['>', #0]) do begin Result := Result + P^; Inc(P); end;
      if P^ = '>' then Inc(P);
    end
    else
      while P^ in ['a'..'z', 'A'..'Z'] do begin Result := Result + P^; Inc(P); end;
  end;

  function Num: Integer;
  begin
    Result := 0;
    while P^ in ['0'..'9'] do begin Result := Result * 10 + Ord(P^) - 48; Inc(P); end;
  end;

  function Time_: Integer;
  var
    Neg: Boolean;
  begin
    Neg := P^ = '-';
    if P^ in ['+', '-'] then Inc(P);
    Result := Num * 3600;
    if P^ = ':' then begin Inc(P); Inc(Result, Num * 60); end;
    if P^ = ':' then begin Inc(P); Inc(Result, Num); end;
    if Neg then Result := -Result;
  end;

begin
  if S = '' then Exit;
  P := PChar(S);
  FRule.StdName := Name_;
  FRule.Std := -Time_;
  FHasRule := True;
  if P^ = #0 then Exit;
  FRule.DstName := Name_;
  FRule.Dst := FRule.Std + 3600;
  if not (P^ in [',', #0]) then FRule.Dst := -Time_;
  if P^ <> ',' then Exit;
  for I := 0 to 1 do
  begin
    if P^ = ',' then Inc(P);
    FRule.Dates[I].Time := 7200;
    if P^ = 'M' then
    begin
      Inc(P);
      FRule.Dates[I].Kind := 'M';
      FRule.Dates[I].Month := Num;
      if P^ = '.' then Inc(P);
      FRule.Dates[I].Week := Num;
      if P^ = '.' then Inc(P);
      FRule.Dates[I].Day := Num;
    end
    else
    begin
      FRule.Dates[I].Kind := '0';
      if P^ = 'J' then
      begin
        Inc(P);
        FRule.Dates[I].Kind := 'J';
      end;
      FRule.Dates[I].Day := Num;
    end;
    if P^ = '/' then
    begin
      Inc(P);
      FRule.Dates[I].Time := Time_;
    end;
  end;
  FRule.HasDst := True;
end;

function TTimezone.RuleAt(Unix: Int64; out Dst: Boolean): Integer;
var
  Y, M, D, I, W: Integer;
  T: array[0..1] of Int64;
  First: Int64;
begin
  Dst := False;
  Result := FRule.Std;
  if not FRule.HasDst then Exit;
  CivilFromDays(FloorDiv(Unix + FRule.Std, 86400), Y, M, D);
  for I := 0 to 1 do
  begin
    case FRule.Dates[I].Kind of
      'M':
        begin
          First := DaysFromCivil(Y, FRule.Dates[I].Month, 1);
          W := (First + 4) mod 7;
          if W < 0 then Inc(W, 7);
          D := 1 + (FRule.Dates[I].Day - W + 7) mod 7 + (FRule.Dates[I].Week - 1) * 7;
          while D > MonthDays(Y, FRule.Dates[I].Month) do Dec(D, 7);
          T[I] := First + D - 1;
        end;
      'J':
        begin
          D := FRule.Dates[I].Day;
          if LeapYear(Y) and (D >= 60) then Inc(D);
          T[I] := DaysFromCivil(Y, 1, 1) + D - 1;
        end;
    else
      T[I] := DaysFromCivil(Y, 1, 1) + FRule.Dates[I].Day;
    end;
    T[I] := T[I] * 86400 + FRule.Dates[I].Time;
  end;
  T[0] := T[0] - FRule.Std;
  T[1] := T[1] - FRule.Dst;
  if T[0] < T[1] then Dst := (Unix >= T[0]) and (Unix < T[1])
  else Dst := (Unix >= T[0]) or (Unix < T[1]); { southern hemisphere }
  if Dst then Result := FRule.Dst;
end;

procedure TTimezone.Find(Unix: Int64; out Offset: Integer; out Dst: Boolean; out Abbr: string);
var
  L, H, M: Integer;
begin
  if (Length(FTimes) = 0) or (Unix >= FTimes[High(FTimes)]) then
    if FHasRule then
    begin
      Offset := RuleAt(Unix, Dst);
      if Dst then Abbr := FRule.DstName else Abbr := FRule.StdName;
      Exit;
    end;
  if (Length(FTimes) = 0) or (Unix < FTimes[0]) then M := FFirst
  else
  begin
    L := 0;
    H := High(FTimes);
    while L < H do
    begin
      M := (L + H + 1) div 2;
      if FTimes[M] <= Unix then L := M else H := M - 1;
    end;
    M := FKinds[L];
  end;
  Offset := FOffsets[M];
  Dst := FDst[M];
  Abbr := FAbbr[M];
end;

function TTimezone.OffsetAt(Unix: Int64): Integer;
var
  D: Boolean;
  A: string;
begin
  if (Self = nil) or ((Length(FTimes) = 0) and not FHasRule) then
    if (Self <> nil) and (Length(FOffsets) > 0) then Exit(FOffsets[0]) else Exit(0);
  Find(Unix, Result, D, A);
end;

function TTimezone.IsDst(Unix: Int64): Boolean;
var
  O: Integer;
  A: string;
begin
  if (Self = nil) or (Length(FOffsets) = 0) then Exit(False);
  Find(Unix, O, Result, A);
end;

function TTimezone.Abbreviation(Unix: Int64): string;
var
  O: Integer;
  D: Boolean;
begin
  if Self = nil then Exit('UTC');
  Find(Unix, O, D, Result);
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
  Z: TTimezone;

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
    Z := TTimezone.Create;
    try
      Z.FName := Name;
      { posix/ and right/ are copies (the latter with leap seconds): they are not time zone names }
      if (Name[1] = '/') or (Copy(Name, 1, 6) = 'posix/') or (Copy(Name, 1, 6) = 'right/') or
        DirectoryExists(ZoneDir + '/' + Name) then
        raise ECarbon.Create('Unknown time zone: ' + Name);
      Z.Load(ZoneDir + '/' + Name);
    except
      Z.Free;
      raise;
    end;
    SetLength(Zones, Length(Zones) + 1);
    Zones[High(Zones)] := Z;
    Result := Z;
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

procedure Carbon.Decode(out Y, M, D, H, N, S, Ms: Integer);
var
  L, Days: Int64;
  R: Integer;
begin
  L := LocalMs;
  Days := FloorDiv(L, 86400000);
  CivilFromDays(Days, Y, M, D);
  R := L - Days * 86400000;
  Ms := R mod 1000;
  R := R div 1000;
  S := R mod 60;
  N := R div 60 mod 60;
  H := R div 3600;
end;

{ out-of-range month and day roll forward or back }
class function Carbon.Encode(Y, M, D, H, N, S, Ms: Integer; Zone: TTimezone): Carbon;
var
  Total: Int64;
begin
  Total := Int64(Y) * 12 + M - 1;
  Y := FloorDiv(Total, 12);
  M := Total - Int64(Y) * 12 + 1;
  Result := FromLocal((DaysFromCivil(Y, M, 1) + D - 1) * 86400000 +
    (Int64(H) * 3600 + Int64(N) * 60 + S) * 1000 + Ms, Zone);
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

class function Carbon.TryParse(const S: string; out Value: Carbon; const Zone: string): Boolean;
var
  P: PChar;
  Y, M, D, H, N, Sec, Ms, I: Integer;
  T, ZoneText: string;
  Ts: Int64;
  Z: TTimezone;

  function Digits(Count: Integer; out V: Integer): Boolean;
  var
    K: Integer;
  begin
    V := 0;
    for K := 1 to Count do
    begin
      if not (P^ in ['0'..'9']) then Exit(False);
      V := V * 10 + Ord(P^) - 48;
      Inc(P);
    end;
    Result := True;
  end;

begin
  Result := False;
  Value.FMs := 0;
  Value.FZone := nil;
  T := Trim(S);
  if T = '' then Exit;
  Z := ZoneOr(Zone);
  case LowerCase(T) of
    'now': begin Value := Now; Value.FZone := Z; Exit(True); end;
    'today': begin Value := Now; Value.FZone := Z; Value := Value.StartOfDay; Exit(True); end;
    'tomorrow': begin Value := Now; Value.FZone := Z; Value := Value.AddDays(1).StartOfDay; Exit(True); end;
    'yesterday': begin Value := Now; Value.FZone := Z; Value := Value.SubDays(1).StartOfDay; Exit(True); end;
  end;
  if T[1] = '@' then
  begin
    if not TryStrToInt64(Copy(T, 2, MaxInt), Ts) or (Ts < -253402300799) or (Ts > 253402300799) then Exit;
    Value := FromTimestamp(Ts, 'UTC');
    Exit(True);
  end;
  P := PChar(T);
  H := 0; N := 0; Sec := 0; Ms := 0;
  if not Digits(4, Y) or (P^ <> '-') then Exit;
  Inc(P);
  if not Digits(2, M) or (P^ <> '-') then Exit;
  Inc(P);
  if not Digits(2, D) then Exit;
  if (Y < 1) or (M < 1) or (M > 12) or (D < 1) or (D > MonthDays(Y, M)) then Exit;
  if P^ in ['T', 't', ' '] then
  begin
    Inc(P);
    if not Digits(2, H) or (P^ <> ':') then Exit;
    Inc(P);
    if not Digits(2, N) then Exit;
    if P^ = ':' then
    begin
      Inc(P);
      if not Digits(2, Sec) then Exit;
      if P^ in ['.', ','] then
      begin
        Inc(P);
        I := 100;
        if not (P^ in ['0'..'9']) then Exit;
        while P^ in ['0'..'9'] do
        begin
          Ms := Ms + (Ord(P^) - 48) * I;
          I := I div 10;
          Inc(P);
        end;
      end;
    end;
    if (H > 23) or (N > 59) or (Sec > 59) then Exit;
    if P^ = ' ' then Inc(P);
    ZoneText := P;
    if ZoneText <> '' then
      try
        if (ZoneText = 'z') or (ZoneText = 'Z') then Z := nil
        else Z := FindTimezone(ZoneText);
      except
        on ECarbon do Exit;
      end;
  end
  else if P^ <> #0 then Exit;
  Value := Encode(Y, M, D, H, N, Sec, Ms, Z);
  Result := True;
end;

class function Carbon.Parse(const S, Zone: string): Carbon;
begin
  if not TryParse(S, Result, Zone) then
    raise ECarbon.Create('Invalid date: ' + EscapeControls(Copy(S, 1, 40)));
end;

class function Carbon.CreateFromFormat(const Fmt, S, Zone: string): Carbon;
var
  I, Y, M, D, H, N, Sec, V: Integer;
  P: PChar;
  C: Carbon;
  Pm, HasPm, HasTime, HasYear, HasMonth, HasDay: Boolean;
  Ts: Int64;
  Z: TTimezone;

  procedure Bad;
  begin
    raise ECarbon.Create('The date does not match the format ' + Fmt);
  end;

  function Num(Min_, Max_: Integer): Integer;
  var
    K: Integer;
  begin
    Result := 0;
    K := 0;
    while (P^ in ['0'..'9']) and (K < Max_) do
    begin
      Result := Result * 10 + Ord(P^) - 48;
      Inc(P);
      Inc(K);
    end;
    if K < Min_ then Bad;
  end;

begin
  Z := ZoneOr(Zone);
  C := Now;
  C.FZone := Z;
  C.Decode(Y, M, D, H, N, Sec, V);
  HasPm := False; Pm := False; HasTime := False; HasYear := False; HasMonth := False; HasDay := False;
  P := PChar(S);
  I := 1;
  while I <= Length(Fmt) do
  begin
    case Fmt[I] of
      'Y': begin Y := Num(4, 4); HasYear := True; end;
      'y': begin Y := 2000 + Num(2, 2); if Y >= 2070 then Dec(Y, 100); HasYear := True; end;
      'm', 'n': begin M := Num(1, 2); HasMonth := True; end;
      'd', 'j': begin D := Num(1, 2); HasDay := True; end;
      'H', 'G', 'h', 'g', 'i', 's':
        begin
          if not HasTime then begin H := 0; N := 0; Sec := 0; end;
          HasTime := True;
          case Fmt[I] of
            'i': N := Num(2, 2);
            's': Sec := Num(2, 2);
          else
            H := Num(1, 2);
          end;
        end;
      'A', 'a':
        begin
          HasPm := True;
          Pm := UpCase(P^) = 'P';
          if not (UpCase(P^) in ['A', 'P']) or (UpCase((P + 1)^) <> 'M') then Bad;
          Inc(P, 2);
        end;
      'U':
        begin
          Ts := 0;
          V := 0;
          while (P^ in ['0'..'9']) and (V < 12) do
          begin
            Ts := Ts * 10 + Ord(P^) - 48;
            Inc(P);
            Inc(V);
          end;
          if (V = 0) or (P^ <> #0) then Bad;
          Exit(FromTimestamp(Ts, 'UTC'));
        end;
      { ! resets everything to 1970-01-01 00:00:00; | only what the format has not read yet }
      '!', '|':
        begin
          if (Fmt[I] = '!') or not HasYear then Y := 1970;
          if (Fmt[I] = '!') or not HasMonth then M := 1;
          if (Fmt[I] = '!') or not HasDay then D := 1;
          if (Fmt[I] = '!') or not HasTime then begin H := 0; N := 0; Sec := 0; end;
          HasTime := True;
        end;
      '\':
        begin
          Inc(I);
          if (I > Length(Fmt)) or (P^ <> Fmt[I]) then Bad;
          Inc(P);
        end;
    else
      if P^ <> Fmt[I] then Bad;
      Inc(P);
    end;
    Inc(I);
  end;
  if P^ <> #0 then Bad;
  if HasPm then
  begin
    if (H < 1) or (H > 12) then Bad;
    H := H mod 12;
    if Pm then Inc(H, 12);
  end;
  if (M < 1) or (M > 12) or (H > 23) or (N > 59) or (Sec > 59) or (D < 1) then Bad;
  { without a day in the format, today's is used: 'Y-m' with February on the 31st rolls into March; use '!Y-m' }
  if HasDay and (HasMonth or HasYear) and (D > MonthDays(Y, M)) then Bad;
  Result := Encode(Y, M, D, H, N, Sec, 0, Z);
end;

class function Carbon.CreateDate(Y, M, D, H, N, S: Integer; const Zone: string): Carbon;
begin
  Result := Encode(Y, M, D, H, N, S, 0, ZoneOr(Zone));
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

class function Carbon.FromDateTime(V: TDateTime): Carbon;
begin
  Result := FromLocal(Round((V - 25569) * 86400000), DefaultZone);
end;

class procedure Carbon.SetTestNow(const V: Carbon);
begin
  InterlockedExchange64(FrozenMs, V.FMs);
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

function Carbon.AddMonths(N: Integer): Carbon;
var
  Y, M, D, H, Mi, S, Ms: Integer;
begin
  Decode(Y, M, D, H, Mi, S, Ms);
  Result := Encode(Y, M + N, D, H, Mi, S, Ms, FZone);
end;

function Carbon.AddMonthsNoOverflow(N: Integer): Carbon;
var
  Y, M, D, H, Mi, S, Ms: Integer;
  T: Int64;
begin
  Decode(Y, M, D, H, Mi, S, Ms);
  T := Int64(Y) * 12 + M - 1 + N;
  Y := FloorDiv(T, 12);
  M := T - Int64(Y) * 12 + 1;
  Result := Encode(Y, M, Min(D, MonthDays(Y, M)), H, Mi, S, Ms, FZone);
end;

function Carbon.AddYears(N: Integer): Carbon;
begin
  Result := AddMonths(N * 12);
end;

function Carbon.AddDays(N: Integer): Carbon;
begin
  Result := FromLocal(LocalMs + Int64(N) * 86400000, FZone);
end;

function Carbon.AddWeeks(N: Integer): Carbon;
begin
  Result := AddDays(N * 7);
end;

function Carbon.AddMilliseconds(N: Int64): Carbon;
begin
  Result.FMs := FMs + N;
  Result.FZone := FZone;
end;

function Carbon.AddSeconds(N: Int64): Carbon;
begin
  Result := AddMilliseconds(N * 1000);
end;

function Carbon.AddMinutes(N: Integer): Carbon;
begin
  Result := AddMilliseconds(Int64(N) * 60000);
end;

function Carbon.AddHours(N: Integer): Carbon;
begin
  Result := AddMilliseconds(Int64(N) * 3600000);
end;

function Carbon.SubYears(N: Integer): Carbon;
begin
  Result := AddYears(-N);
end;

function Carbon.SubMonths(N: Integer): Carbon;
begin
  Result := AddMonths(-N);
end;

function Carbon.SubWeeks(N: Integer): Carbon;
begin
  Result := AddWeeks(-N);
end;

function Carbon.SubDays(N: Integer): Carbon;
begin
  Result := AddDays(-N);
end;

function Carbon.SubHours(N: Integer): Carbon;
begin
  Result := AddHours(-N);
end;

function Carbon.SubMinutes(N: Integer): Carbon;
begin
  Result := AddMinutes(-N);
end;

function Carbon.SubSeconds(N: Int64): Carbon;
begin
  Result := AddSeconds(-N);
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
  O: Carbon;
begin
  { calendar days in the time zone of Self: daylight saving time does not affect the count }
  O := Other;
  O.FZone := FZone;
  Result := (O.LocalMs - LocalMs) div 86400000;
end;

function Carbon.DiffInWeeks(const Other: Carbon): Int64;
begin
  Result := DiffInDays(Other) div 7;
end;

function Carbon.DiffInMonths(const Other: Carbon): Int64;
var
  A, B: Carbon;
  Neg: Boolean;
begin
  A := Self;
  B := Other;
  B.FZone := FZone;
  Neg := B.FMs < A.FMs;
  if Neg then
  begin
    A := B;
    B := Self;
  end;
  Result := (Int64(B.Year) - A.Year) * 12 + B.Month - A.Month;
  while (Result > 0) and (A.AddMonthsNoOverflow(Result).FMs > B.FMs) do Dec(Result);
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

{ from A to B, already in order }
function HumanSpan(const A, B: Carbon; Pt: Boolean): string;
var
  N: Int64;
  U: Integer;
begin
  U := 6;
  N := A.DiffInYears(B);
  if N = 0 then begin U := 5; N := A.DiffInMonths(B); end;
  if N = 0 then begin U := 4; N := A.DiffInWeeks(B); end;
  if N = 0 then begin U := 3; N := A.DiffInDays(B); end;
  if N = 0 then begin U := 2; N := A.DiffInHours(B); end;
  if N = 0 then begin U := 1; N := A.DiffInMinutes(B); end;
  if N = 0 then begin U := 0; N := A.DiffInSeconds(B); end;
  if Pt then Result := UnitPt[U][Ord(N <> 1)] else Result := UnitEn[U][Ord(N <> 1)];
  Result := IntToStr(N) + ' ' + Result;
end;

class procedure Carbon.SetLocale(const Locale: string);
begin
  CarbonLocale := LocaleOr(Locale, 'en');
end;

function Carbon.DiffForHumans(const Locale: string): string;
var
  N: Carbon;
  Pt: Boolean;
begin
  N := Now;
  N.FZone := FZone;
  Pt := Copy(LocaleOr(Locale, CarbonLocale), 1, 2) = 'pt';
  if FMs <= N.FMs then
    if Pt then Result := 'há ' + HumanSpan(Self, N, True) else Result := HumanSpan(Self, N, False) + ' ago'
  else
    if Pt then Result := 'em ' + HumanSpan(N, Self, True) else Result := HumanSpan(N, Self, False) + ' from now';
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
  O: Carbon;
begin
  O := Other;
  O.FZone := FZone;
  Result := FloorDiv(LocalMs, 86400000) = FloorDiv(O.LocalMs, 86400000);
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

function Carbon.Between(const A, B: Carbon): Boolean;
begin
  if A.FMs <= B.FMs then Result := (FMs >= A.FMs) and (FMs <= B.FMs)
  else Result := (FMs >= B.FMs) and (FMs <= A.FMs);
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

function DoFormat(const C: Carbon; const Fmt: string; Pt: Boolean): string;
var
  Y, M, D, H, N, S, Ms, I, Dow, Doy, Wk, Wy, Off: Integer;
  W: TJsonWriter;

  procedure Two(V: Integer);
  begin
    W.Ch(Chr(48 + V div 10));
    W.Ch(Chr(48 + V mod 10));
  end;

  procedure IsoWeek;
  var
    Thu: Int64;
    M2, D2: Integer;
  begin
    { a week belongs to the year of its Thursday }
    Thu := DaysFromCivil(Y, M, D) - (Dow + 6) mod 7 + 3;
    CivilFromDays(Thu, Wy, M2, D2);
    Wk := (Thu - DaysFromCivil(Wy, 1, 1)) div 7 + 1;
  end;

begin
  C.Decode(Y, M, D, H, N, S, Ms);
  Dow := C.DayOfWeek;
  Off := C.UtcOffset * 60;
  InitWriter(W, Length(Fmt) * 3 + 16);
  I := 1;
  while I <= Length(Fmt) do
  begin
    case Fmt[I] of
      'Y': begin if Y < 1000 then W.Add(StringOfChar('0', 4 - Length(IntToStr(Y)))); W.Int(Y); end;
      'y': Two(Y mod 100);
      'm': Two(M);
      'n': W.Int(M);
      'd': Two(D);
      'j': W.Int(D);
      'H': Two(H);
      'G': W.Int(H);
      'h': Two((H + 11) mod 12 + 1);
      'g': W.Int((H + 11) mod 12 + 1);
      'i': Two(N);
      's': Two(S);
      'v': begin W.Ch(Chr(48 + Ms div 100)); Two(Ms mod 100); end;
      'u': begin W.Ch(Chr(48 + Ms div 100)); Two(Ms mod 100); W.Add('000'); end;
      'A': if H < 12 then W.Add('AM') else W.Add('PM');
      'a': if H < 12 then W.Add('am') else W.Add('pm');
      'D': if Pt then W.Add(DayPtShort[Dow]) else W.Add(Copy(DayEn[Dow], 1, 3));
      'l': if Pt then W.Add(DayPt[Dow]) else W.Add(DayEn[Dow]);
      'w': W.Int(Dow);
      'N': W.Int((Dow + 6) mod 7 + 1);
      'z':
        begin
          Doy := DaysFromCivil(Y, M, D) - DaysFromCivil(Y, 1, 1);
          W.Int(Doy);
        end;
      'W': begin IsoWeek; Two(Wk); end;
      'o': begin IsoWeek; W.Int(Wy); end;
      't': W.Int(MonthDays(Y, M));
      'L': W.Int(Ord(LeapYear(Y)));
      'F': if Pt then W.Add(MonthPt[M]) else W.Add(MonthEn[M]);
      'M': if Pt then W.Add(Copy(MonthPt[M], 1, 3)) else W.Add(Copy(MonthEn[M], 1, 3));
      'S':
        case D of
          1, 21, 31: W.Add('st');
          2, 22: W.Add('nd');
          3, 23: W.Add('rd');
        else
          W.Add('th');
        end;
      'e': W.Add(C.TimezoneName);
      'T': W.Add(C.FZone.Abbreviation(C.Timestamp));
      'I': W.Int(Ord(C.FZone.IsDst(C.Timestamp)));
      'P': W.Add(OffsetText(Off, True));
      'p': if Off = 0 then W.Ch('Z') else W.Add(OffsetText(Off, True));
      'O': W.Add(OffsetText(Off, False));
      'Z': W.Int(Off);
      'U': W.Int(C.Timestamp);
      'c': W.Add(DoFormat(C, 'Y-m-d\TH:i:sP', False));
      'r': W.Add(DoFormat(C, 'D, d M Y H:i:s O', False));
      '\':
        begin
          Inc(I);
          if I <= Length(Fmt) then W.Ch(Fmt[I]);
        end;
    else
      W.Ch(Fmt[I]);
    end;
    Inc(I);
  end;
  Result := W.Done;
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
  M, D, H, N, S, Ms: Integer;
begin
  Decode(Result, M, D, H, N, S, Ms);
end;

function Carbon.Month: Integer;
var
  Y, D, H, N, S, Ms: Integer;
begin
  Decode(Y, Result, D, H, N, S, Ms);
end;

function Carbon.Day: Integer;
var
  Y, M, H, N, S, Ms: Integer;
begin
  Decode(Y, M, Result, H, N, S, Ms);
end;

function Carbon.Hour: Integer;
var
  Y, M, D, N, S, Ms: Integer;
begin
  Decode(Y, M, D, Result, N, S, Ms);
end;

function Carbon.Minute: Integer;
var
  Y, M, D, H, S, Ms: Integer;
begin
  Decode(Y, M, D, H, Result, S, Ms);
end;

function Carbon.Second: Integer;
var
  Y, M, D, H, N, Ms: Integer;
begin
  Decode(Y, M, D, H, N, Result, Ms);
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

class operator Carbon.:= (V: TDateTime): Carbon;
begin
  Result := FromDateTime(V);
end;

class operator Carbon.:= (const V: Carbon): TDateTime;
begin
  Result := V.ToDateTime;
end;

class operator Carbon.:= (const V: Carbon): TJsonValue;
begin
  Result := V.ToDateTime;
end;

class operator Carbon.:= (const V: Carbon): TDbValue;
var
  D: TDateTime;
begin
  D := V;
  Result := D;
end;

class operator Carbon.= (const A, B: Carbon): Boolean;
begin
  Result := A.FMs = B.FMs;
end;

class operator Carbon.<> (const A, B: Carbon): Boolean;
begin
  Result := A.FMs <> B.FMs;
end;

class operator Carbon.< (const A, B: Carbon): Boolean;
begin
  Result := A.FMs < B.FMs;
end;

class operator Carbon.> (const A, B: Carbon): Boolean;
begin
  Result := A.FMs > B.FMs;
end;

class operator Carbon.<= (const A, B: Carbon): Boolean;
begin
  Result := A.FMs <= B.FMs;
end;

class operator Carbon.>= (const A, B: Carbon): Boolean;
begin
  Result := A.FMs >= B.FMs;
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
