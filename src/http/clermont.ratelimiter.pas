{ RateLimiter and the rule of the throttle middleware, on top of the cache.
  Counting is an atomic cache operation: two simultaneous requests never get the same slot. }
unit Clermont.RateLimiter;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils, Clermont.Contracts, Clermont.Cache;

type
  { Custom response when the limit is exceeded. Request is the TRequest; Headers is already in the EHttp.Headers format.
    Returns the TResponse. (TObject so this unit does not depend on HTTP) }
  TLimitResponse = function(Request: TObject; const Headers: string): TObject;

  { Limit.PerMinute(60).By(Ip) }
  Limit = record
    Key: string;
    MaxAttempts, DecaySeconds: Int64;
    Unlimited: Boolean;
    OnExceeded: TLimitResponse;
    class function PerSecond(Max: Int64; Seconds: Int64 = 1): Limit; static;
    class function PerMinute(Max: Int64; Minutes: Int64 = 1): Limit; static;
    { the order of the parameters matters }
    class function PerMinutes(Minutes, Max: Int64): Limit; static;
    class function PerHour(Max: Int64; Hours: Int64 = 1): Limit; static;
    class function PerDay(Max: Int64; Days: Int64 = 1): Limit; static;
    class function None: Limit; static;
    function By(const AKey: string): Limit;
    function Response(Callback: TLimitResponse): Limit;
  end;
  TLimits = array of Limit;

  { named limiter. Request is the TRequest }
  TLimiterFunc = function(Request: TObject): TLimits;
  TLimiterMethod = function(Request: TObject): TLimits of object;
  TRateProc = procedure of object;

  TThrottleResult = record
    Allowed: Boolean;
    MaxAttempts, Remaining: Int64;
    { only when denied }
    RetryAfter, ResetAt: Int64;
    { X-RateLimit-*, and Retry-After when denied; lines separated by #13#10 }
    Headers: string;
    { limit that denied it; -1 if allowed }
    Blocked: Integer;
  end;

  TRateLimiter = class
  private
    FStore: TCacheRepository;
    FNames: array of record
      Name: string; Plain: TLimiterFunc; Method: TLimiterMethod;
    end;
    function Driver: TCacheStore;
    function IndexOf(const Name: string): Integer;
  public
    { cache used for counting; '' = the default. CACHE_LIMITER }
    procedure UseStore(const Name: string);
    procedure ConfigureFromEnv;

    { counts and runs; False (without running) if the limit is used up }
    function Attempt(const Key: string; MaxAttempts: Int64; Proc: TRateProc; DecaySeconds: Int64 = 60): Boolean; overload;
    { only counts }
    function Attempt(const Key: string; MaxAttempts: Int64; DecaySeconds: Int64 = 60): Boolean; overload;
    function TooManyAttempts(const Key: string; MaxAttempts: Int64): Boolean;
    function Hit(const Key: string; DecaySeconds: Int64 = 60): Int64;
    function Increment(const Key: string; DecaySeconds: Int64 = 60; Amount: Int64 = 1): Int64;
    function Attempts(const Key: string): Int64;
    function Remaining(const Key: string; MaxAttempts: Int64): Int64;
    { seconds until the window resets }
    function AvailableIn(const Key: string): Int64;
    procedure Clear(const Key: string);

    { RateLimiter::for (reserved word). At boot }
    procedure Define(const Name: string; Func: TLimiterFunc); overload;
    procedure Define(const Name: string; Func: TLimiterMethod); overload;
    function Has(const Name: string): Boolean;
    { limits of the named limiter for this request }
    function Resolve(const Name: string; Request: TObject): TLimits;

    { rule for throttle:60,1 }
    function Throttle(const Key: string; MaxAttempts, DecaySeconds: Int64): TThrottleResult; overload;
    { rule for throttle:api. Every limit must have a free slot; if one denies, the others do not count }
    function Throttle(const Name: string; const Limits: TLimits): TThrottleResult; overload;
  end;

function RateLimiter: TRateLimiter;

implementation

uses
  Clermont.Support;

const
  Prefix = 'limiter:';

var
  Instance: TRateLimiter;

function RateLimiter: TRateLimiter;
begin
  Result := Instance;
end;

{ Limit }

class function Limit.PerSecond(Max, Seconds: Int64): Limit;
begin
  if (Max < 0) or (Seconds < 1) then raise Exception.Create('Invalid limit');
  Result := Default(Limit);
  Result.MaxAttempts := Max;
  Result.DecaySeconds := Seconds;
end;

class function Limit.PerMinute(Max, Minutes: Int64): Limit;
begin
  Result := PerSecond(Max, Minutes * 60);
end;

class function Limit.PerMinutes(Minutes, Max: Int64): Limit;
begin
  Result := PerSecond(Max, Minutes * 60);
end;

class function Limit.PerHour(Max, Hours: Int64): Limit;
begin
  Result := PerSecond(Max, Hours * 3600);
end;

class function Limit.PerDay(Max, Days: Int64): Limit;
begin
  Result := PerSecond(Max, Days * 86400);
end;

class function Limit.None: Limit;
begin
  Result := Default(Limit);
  Result.Unlimited := True;
end;

function Limit.By(const AKey: string): Limit;
begin
  Result := Self;
  Result.Key := AKey;
end;

function Limit.Response(Callback: TLimitResponse): Limit;
begin
  Result := Self;
  Result.OnExceeded := Callback;
end;

{ TRateLimiter }

procedure TRateLimiter.UseStore(const Name: string);
begin
  if Name = '' then FStore := nil else FStore := Cache.Store(Name);
end;

procedure TRateLimiter.ConfigureFromEnv;
begin
  UseStore(EnvStr('CACHE_LIMITER'));
end;

function TRateLimiter.Driver: TCacheStore;
begin
  if FStore = nil then Result := Cache.Driver else Result := FStore.Driver;
end;

function TRateLimiter.Increment(const Key: string; DecaySeconds, Amount: Int64): Int64;
var
  Reset: Int64;
begin
  Driver.Hit(Prefix + Key, Amount, 0, DecaySeconds, Result, Reset);
end;

function TRateLimiter.Hit(const Key: string; DecaySeconds: Int64): Int64;
begin
  Result := Increment(Key, DecaySeconds, 1);
end;

function TRateLimiter.Attempts(const Key: string): Int64;
var
  Reset: Int64;
begin
  Driver.Peek(Prefix + Key, Result, Reset);
end;

function TRateLimiter.TooManyAttempts(const Key: string; MaxAttempts: Int64): Boolean;
begin
  Result := Attempts(Key) >= MaxAttempts;
end;

function TRateLimiter.Remaining(const Key: string; MaxAttempts: Int64): Int64;
begin
  Result := MaxAttempts - Attempts(Key);
  if Result < 0 then Result := 0;
end;

function CeilSeconds(Ms: Int64): Int64;
begin
  if Ms <= 0 then Exit(0);
  Result := (Ms + 999) div 1000;
end;

function TRateLimiter.AvailableIn(const Key: string): Int64;
var
  Total, Reset: Int64;
begin
  Driver.Peek(Prefix + Key, Total, Reset);
  Result := CeilSeconds(Reset);
end;

procedure TRateLimiter.Clear(const Key: string);
begin
  Driver.Forget(Prefix + Key);
end;

function TRateLimiter.Attempt(const Key: string; MaxAttempts, DecaySeconds: Int64): Boolean;
var
  Total, Reset: Int64;
begin
  { Max = 0 in the cache means no limit }
  if MaxAttempts <= 0 then Exit(False);
  Result := Driver.Hit(Prefix + Key, 1, MaxAttempts, DecaySeconds, Total, Reset);
end;

function TRateLimiter.Attempt(const Key: string; MaxAttempts: Int64; Proc: TRateProc; DecaySeconds: Int64): Boolean;
begin
  Result := Attempt(Key, MaxAttempts, DecaySeconds);
  if Result then Proc();
end;

function TRateLimiter.IndexOf(const Name: string): Integer;
begin
  Result := High(FNames);
  while (Result >= 0) and (FNames[Result].Name <> Name) do Dec(Result);
end;

procedure TRateLimiter.Define(const Name: string; Func: TLimiterFunc);
var
  Position: Integer;
begin
  Position := IndexOf(Name);
  if Position < 0 then
  begin
    Position := Length(FNames);
    SetLength(FNames, Position + 1);
  end;
  FNames[Position].Name := Name;
  FNames[Position].Plain := Func;
  FNames[Position].Method := nil;
end;

procedure TRateLimiter.Define(const Name: string; Func: TLimiterMethod);
begin
  Define(Name, TLimiterFunc(nil));
  FNames[IndexOf(Name)].Method := Func;
end;

function TRateLimiter.Has(const Name: string): Boolean;
begin
  Result := IndexOf(Name) >= 0;
end;

function TRateLimiter.Resolve(const Name: string; Request: TObject): TLimits;
var
  Position: Integer;
begin
  Position := IndexOf(Name);
  if Position < 0 then raise Exception.Create('Limiter not defined: ' + Name);
  if Assigned(FNames[Position].Method) then Result := FNames[Position].Method(Request)
  else Result := FNames[Position].Plain(Request);
end;

function TRateLimiter.Throttle(const Name: string; const Limits: TLimits): TThrottleResult;
var
  I, J: Integer;
  Total, Reset, Left: Int64;
  Keys: TStringArray;
  CacheStore: TCacheStore;
begin
  Result := Default(TThrottleResult);
  Result.Allowed := True;
  Result.Blocked := -1;
  Result.Remaining := High(Int64);
  CacheStore := Driver;
  Keys := nil;
  SetLength(Keys, Length(Limits));
  for I := 0 to High(Limits) do
  begin
    if Limits[I].Unlimited then Continue;
    Keys[I] := Prefix + Name + ':' + Limits[I].Key;
    { two limits with the same key (e.g. per minute and per day) are counted separately }
    for J := 0 to I - 1 do
      if Keys[J] = Keys[I] then
      begin
        Keys[I] := Keys[I] + ':' + IntToStr(Limits[I].MaxAttempts) + '/' + IntToStr(Limits[I].DecaySeconds);
        Break;
      end;
    Result.Allowed := (Limits[I].MaxAttempts > 0) and
      CacheStore.Hit(Keys[I], 1, Limits[I].MaxAttempts, Limits[I].DecaySeconds, Total, Reset);
    if not Result.Allowed then
    begin
      for J := 0 to I - 1 do
        if Keys[J] <> '' then CacheStore.Hit(Keys[J], -1, 0, Limits[J].DecaySeconds, Total, Left);
      if Limits[I].MaxAttempts <= 0 then Reset := Limits[I].DecaySeconds * 1000;
      Result.Blocked := I;
      Result.MaxAttempts := Limits[I].MaxAttempts;
      Result.Remaining := 0;
      Result.RetryAfter := CeilSeconds(Reset);
      if Result.RetryAfter < 1 then Result.RetryAfter := 1;
      Result.ResetAt := ClockMs div 1000 + Result.RetryAfter;
      Result.Headers := 'X-RateLimit-Limit: ' + IntToStr(Result.MaxAttempts) + #13#10'X-RateLimit-Remaining: 0'#13#10 +
        'Retry-After: ' + IntToStr(Result.RetryAfter) + #13#10'X-RateLimit-Reset: ' + IntToStr(Result.ResetAt);
      Exit;
    end;
    { shows the tightest limit }
    if Limits[I].MaxAttempts - Total < Result.Remaining then
    begin
      Result.Remaining := Limits[I].MaxAttempts - Total;
      Result.MaxAttempts := Limits[I].MaxAttempts;
    end;
  end;
  if Result.Remaining = High(Int64) then
    Result.Remaining := 0 { no limit: no headers }
  else
    Result.Headers := 'X-RateLimit-Limit: ' + IntToStr(Result.MaxAttempts) + #13#10'X-RateLimit-Remaining: ' + IntToStr(Result.Remaining);
end;

function TRateLimiter.Throttle(const Key: string; MaxAttempts, DecaySeconds: Int64): TThrottleResult;
var
  Limits: TLimits;
begin
  Limits := nil;
  SetLength(Limits, 1);
  Limits[0] := Limit.PerSecond(MaxAttempts, DecaySeconds).By(Key);
  Result := Throttle('throttle', Limits);
end;

initialization
  Instance := TRateLimiter.Create;

finalization
  FreeAndNil(Instance);

end.
