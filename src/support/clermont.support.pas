{ Everyday helpers: Str, Arr, Number and Carbon.
  No per-request state: everything here can be used from several threads. }
unit Clermont.Support;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils, Clermont.Json, Clermont.Support.Str, Clermont.Support.Arr, Clermont.Support.Number, Clermont.Support.Carbon;

type
  { Environment variable reader used by the ConfigureFromEnv of the modules.
    When wiring things up, point it to Env from Clermont.Config. }
  TEnvReader = function(const Name, Default: string): string;

  { each one in its own unit: Clermont.Support.Str, .Arr, .Number and .Carbon }
  Str = Clermont.Support.Str.Str;
  Arr = Clermont.Support.Arr.Arr;
  Number = Clermont.Support.Number.Number;
  Carbon = Clermont.Support.Carbon.Carbon;
  ECarbon = Clermont.Support.Carbon.ECarbon;
  TTimezone = Clermont.Support.Carbon.TTimezone;

var
  { nil = process environment }
  EnvReader: TEnvReader = nil;

function EnvStr(const Name: string; const Default: string = ''): string;
function EnvInt(const Name: string; Default: Int64): Int64;
function EnvBool(const Name: string; Default: Boolean): Boolean;

{ framework clock in ms: honors Carbon.SetTestNow }
function ClockMs: Int64;
{ loads (once) and keeps the time zone. Accepts 'America/Sao_Paulo', 'UTC', '-03:00' }
function FindTimezone(const Name: string): TTimezone;

{ pairs ['key', value, ...] as the body of a JSON object, without the outer braces.
  Values: text, numbers, booleans, nil, TJson and any object Clermont.Json can write }
procedure WriteJsonPairs(var W: TJsonWriter; const Pairs: array of const);
procedure WriteJsonValue(var W: TJsonWriter; const V: TVarRec);
function PairsToJson(const Pairs: array of const): string;
{ text of a pair value, without quotes }
function VarRecToText(const V: TVarRec): string;

{ Idle connection in a pool: has the other side closed it? Does not wait or consume data.
  Tls: there may be unread control data; only a close counts }
function SocketAlive(Handle: THandle; Tls: Boolean): Boolean;

{ False if it is not a number or does not fit in a Double (1e999) }
function TextToFloat(const S: string; out V: Double): Boolean;

{ invalid UTF-8 bytes become '?' }
function ValidUtf8(const S: string): string;
{ line breaks and control characters become \n, \r, \x1b }
function EscapeControls(const S: string): string;

implementation

uses
  BaseUnix, Math, Clermont.Support.Base;

{ ---------- environment and clock ---------- }

function EnvStr(const Name, Default: string): string;
begin
  if EnvReader <> nil then Exit(EnvReader(Name, Default));
  Result := GetEnvironmentVariable(Name);
  if (Result = '') or (Result = 'null') or (Result = '(null)') then Result := Default;
end;

function EnvInt(const Name: string; Default: Int64): Int64;
var
  S: string;
begin
  S := EnvStr(Name);
  if S = '' then Exit(Default);
  if not TryStrToInt64(S, Result) then
    raise EConvertError.Create(Name + ' must be an integer');
end;

function EnvBool(const Name: string; Default: Boolean): Boolean;
var
  S: string;
begin
  S := LowerCase(EnvStr(Name));
  if S = '' then Exit(Default);
  Result := (S = 'true') or (S = '1') or (S = '(true)') or (S = 'on') or (S = 'yes');
end;

function SocketAlive(Handle: THandle; Tls: Boolean): Boolean;
const
  POLLRDHUP = $2000;
var
  P: TPollFd;
  N: Integer;
begin
  P.fd := Handle;
  P.events := POLLIN or POLLRDHUP;
  P.revents := 0;
  repeat
    N := fpPoll(@P, 1, 0);
  until (N >= 0) or (fpGetErrno <> ESysEINTR);
  if N = 0 then Exit(True);
  { closed, failed, or (without TLS) sent something nobody asked for }
  Result := (N > 0) and Tls and (P.revents and (POLLRDHUP or POLLHUP or POLLERR or POLLNVAL) = 0);
end;

function TextToFloat(const S: string; out V: Double): Boolean;
var
  E: Extended;
  Code: Integer;
begin
  V := 0;
  try
    { Val reads as Extended; converting what does not fit in a Double raises a delayed exception }
    Val(S, E, Code);
    Result := (Code = 0) and not IsNan(E) and (Abs(E) <= MaxDouble);
    if Result then V := E;
  except
    on EMathError do Result := False;
  end;
end;

{ ---------- pairs ---------- }

procedure WriteJsonValue(var W: TJsonWriter; const V: TVarRec);
begin
  case V.VType of
    vtInteger: W.Int(V.VInteger);
    vtInt64: W.Int(V.VInt64^);
    vtQWord: W.Add(IntToStr(V.VQWord^));
    vtBoolean: if V.VBoolean then W.Raw('true', 4) else W.Raw('false', 5);
    vtExtended: W.Float(V.VExtended^);
    vtCurrency: W.Money(PInt64(V.VCurrency)^);
    vtChar: W.TextOf(@V.VChar, 1);
    vtString: W.TextOf(@V.VString^[1], System.Length(V.VString^));
    vtAnsiString: W.TextOf(PChar(V.VAnsiString), System.Length(AnsiString(V.VAnsiString)));
    vtPChar: W.TextOf(V.VPChar, StrLen(V.VPChar));
    vtUnicodeString: W.Text(UTF8Encode(UnicodeString(V.VUnicodeString)));
    vtWideString: W.Text(UTF8Encode(WideString(V.VWideString)));
    vtWideChar: W.Text(UTF8Encode(UnicodeString(V.VWideChar)));
    vtPointer: if V.VPointer = nil then W.Null else W.Text('[pointer]');
    vtObject:
      if V.VObject = nil then W.Null
      else if V.VObject is Exception then
        W.Text('[object] (' + V.VObject.ClassName + ': ' + Exception(V.VObject).Message + ')')
      else W.Obj(V.VObject, 0);
    vtClass: W.Text(V.VClass.ClassName);
  else
    raise EJson.Create('Type not accepted in a JSON pair');
  end;
end;

function VarRecToText(const V: TVarRec): string;
var
  W: TJsonWriter;
begin
  case V.VType of
    vtAnsiString: Result := AnsiString(V.VAnsiString);
    vtChar: Result := V.VChar;
    vtString: Result := V.VString^;
    vtPChar: Result := V.VPChar;
    vtUnicodeString: Result := UTF8Encode(UnicodeString(V.VUnicodeString));
    vtWideString: Result := UTF8Encode(WideString(V.VWideString));
    vtPointer: Result := '';
  else
    InitWriter(W, 24);
    WriteJsonValue(W, V);
    Result := W.Done;
    if (V.VType in [vtObject, vtClass, vtWideChar]) and (Result <> '') and (Result[1] = '"') then
      Result := Copy(Result, 2, System.Length(Result) - 2);
  end;
end;

procedure WriteJsonPairs(var W: TJsonWriter; const Pairs: array of const);
var
  I: Integer;
begin
  if Odd(System.Length(Pairs)) then
    raise EJson.Create('Provide pairs: key, value, key, value');
  I := 0;
  while I < High(Pairs) do
  begin
    if I > 0 then W.Ch(',');
    if Pairs[I].VType = vtAnsiString then W.Text(AnsiString(Pairs[I].VAnsiString))
    else W.Text(VarRecToText(Pairs[I]));
    W.Ch(':');
    WriteJsonValue(W, Pairs[I + 1]);
    Inc(I, 2);
  end;
end;

function PairsToJson(const Pairs: array of const): string;
var
  W: TJsonWriter;
begin
  InitWriter(W, 240);
  W.Ch('{');
  WriteJsonPairs(W, Pairs);
  W.Ch('}');
  Result := W.Done;
end;

{ ---------- from the other units ---------- }

function ClockMs: Int64;
begin
  Result := Clermont.Support.Base.ClockMs;
end;

function FindTimezone(const Name: string): TTimezone;
begin
  Result := Clermont.Support.Carbon.FindTimezone(Name);
end;

function ValidUtf8(const S: string): string;
begin
  Result := Clermont.Support.Base.ValidUtf8(S);
end;

function EscapeControls(const S: string): string;
begin
  Result := Clermont.Support.Base.EscapeControls(S);
end;

end.
