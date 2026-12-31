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
  Route: TRouteInfo;
begin
  if Request.User <> nil then Exit('user:' + Request.User.ClassName + ':' + Request.User.GetRouteKey);
  Result := '';
  Route := Request.CurrentRoute;
  if Route is TRoute then Result := TRoute(Route).DomainPattern;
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

function PickLimit(const Text: string; Logged: Boolean): Int64;
var
  Position: Integer;
  Part: string;
begin
  Position := Pos('|', Text);
  Part := Text;
  if Position > 0 then
    if Logged then Part := Copy(Text, Position + 1, MaxInt) else Part := Copy(Text, 1, Position - 1);
  if not TryStrToInt64(Part, Result) or (Result < 0) then
    raise ERouting.CreateFmt('throttle:%s: there is no limiter with this name (RateLimiter.Define) and it is not a number', [Text]);
end;

class function TThrottleRequests.Before(Request: TRequest; const Params: TStringArray): TResponse;
var
  Throttle: TThrottleResult;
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
    Throttle := RateLimiter.Throttle(First, Limits);
    if not Throttle.Allowed and (Throttle.Blocked >= 0) and Assigned(Limits[Throttle.Blocked].OnExceeded) then
      Exit(ToResponse(Limits[Throttle.Blocked].OnExceeded(Request, Throttle.Headers), Request));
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
    Throttle := RateLimiter.Throttle(Prefix + Signature(Request), PickLimit(First, Request.User <> nil), Round(Decay * 60));
  end;
  if not Throttle.Allowed then Deny(Throttle.Headers);
  Request.AddRawResponseHeaders(Throttle.Headers);
end;

initialization
  Middlewares.Alias('throttle', TThrottleRequests);
  Middlewares.PrependToPriorityList(TSubstituteBindings, TThrottleRequests);

end.
