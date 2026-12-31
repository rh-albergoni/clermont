{ Throttle middleware: 'throttle:60,1' (60 per minute), 'throttle:10|60,1' (guest|user) or
  'throttle:api' (limiter created with RateLimiter.Define). }
unit Clermont.Throttle;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Contracts, Clermont.Http, Clermont.Routing, Clermont.Middleware, Clermont.RateLimiter;

type
  TThrottleRequests = class(TBeforeMiddleware)
  public
    class function Before(Request: TRequest; const Params: TStringArray): TResponse; override;
  end;

implementation

{ logged-in user, or domain and IP }
function Signature(Request: TRequest): string;
var
  R: TRouteInfo;
begin
  if Request.User <> nil then Exit('user:' + Request.User.ClassName + ':' + Request.User.GetRouteKey);
  Result := '';
  R := Request.CurrentRoute;
  if R is TRoute then Result := TRoute(R).DomainPattern;
  Result := Result + '|' + Request.Ip;
end;

procedure Deny(const Headers: string);
var
  E: EHttp;
begin
  E := EHttp.Create(429, StatusMessage(429));
  E.Headers := Headers;
  raise E;
end;

function PickLimit(const S: string; Logged: Boolean): Int64;
var
  P: Integer;
  Part: string;
begin
  P := Pos('|', S);
  Part := S;
  if P > 0 then
    if Logged then Part := Copy(S, P + 1, MaxInt) else Part := Copy(S, 1, P - 1);
  if not TryStrToInt64(Part, Result) or (Result < 0) then
    raise ERouting.CreateFmt('throttle:%s: there is no limiter with this name (RateLimiter.Define) and it is not a number', [S]);
end;

class function TThrottleRequests.Before(Request: TRequest; const Params: TStringArray): TResponse;
var
  R: TThrottleResult;
  Limits: TLimits;
  Decay: Double;
  Prefix, First: string;
  Fmt: TFormatSettings;
begin
  Result := nil;
  First := '60';
  if Length(Params) > 0 then First := Params[0];
  if RateLimiter.Has(First) then
  begin
    Limits := RateLimiter.Resolve(First, Request);
    if Length(Limits) = 0 then Exit;
    R := RateLimiter.Throttle(First, Limits);
    if not R.Allowed and (R.Blocked >= 0) and Assigned(Limits[R.Blocked].OnExceeded) then
      Exit(ToResponse(Limits[R.Blocked].OnExceeded(Request, R.Headers), Request));
  end
  else
  begin
    { minutes; accepts 0.5 }
    Decay := 1;
    if Length(Params) > 1 then
    begin
      Fmt := DefaultFormatSettings;
      Fmt.DecimalSeparator := '.';
      if not TryStrToFloat(Params[1], Decay, Fmt) or (Decay <= 0) then
        raise ERouting.Create('throttle: invalid time: ' + Params[1]);
    end;
    Prefix := '';
    if Length(Params) > 2 then Prefix := Params[2];
    R := RateLimiter.Throttle(Prefix + Signature(Request), PickLimit(First, Request.User <> nil), Round(Decay * 60));
  end;
  if not R.Allowed then Deny(R.Headers);
  Request.AddRawResponseHeaders(R.Headers);
end;

initialization
  Middlewares.Alias('throttle', TThrottleRequests);
  Middlewares.PrependToPriorityList(TSubstituteBindings, TThrottleRequests);

end.
