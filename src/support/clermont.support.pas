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
procedure WriteJsonPairs(var Writer: TJsonWriter; const Pairs: array of const);
procedure WriteJsonValue(var Writer: TJsonWriter; const Item: TVarRec);
function PairsToJson(const Pairs: array of const): string;
{ text of a pair value, without quotes }
function VarRecToText(const Item: TVarRec): string;

{ Idle connection in a pool: has the other side closed it? Does not wait or consume data.
  Tls: there may be unread control data; only a close counts }
function SocketAlive(Handle: THandle; Tls: Boolean): Boolean;

{ False if it is not a number or does not fit in a Double (1e999) }
function TextToFloat(const Text: string; out Number: Double): Boolean;

{ invalid UTF-8 bytes become '?' }
function ValidUtf8(const Text: string): string;
{ line breaks and control characters become \n, \r, \x1b }
function EscapeControls(const Text: string): string;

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
  Text: string;
begin
  Text := EnvStr(Name);
  if Text = '' then Exit(Default);
  if not TryStrToInt64(Text, Result) then
    raise EConvertError.Create(Name + ' must be an integer');
end;

function EnvBool(const Name: string; Default: Boolean): Boolean;
var
  Text: string;
begin
  Text := LowerCase(EnvStr(Name));
  if Text = '' then Exit(Default);
  Result := (Text = 'true') or (Text = '1') or (Text = '(true)') or (Text = 'on') or (Text = 'yes');
end;

function SocketAlive(Handle: THandle; Tls: Boolean): Boolean;
const
  POLLRDHUP = $2000;
var
  Poll: TPollFd;
  Count: Integer;
begin
  Poll.fd := Handle;
  Poll.events := POLLIN or POLLRDHUP;
  Poll.revents := 0;
  repeat
    Count := fpPoll(@Poll, 1, 0);
  until (Count >= 0) or (fpGetErrno <> ESysEINTR);
  if Count = 0 then Exit(True);
  { closed, failed, or (without TLS) sent something nobody asked for }
  Result := (Count > 0) and Tls and (Poll.revents and (POLLRDHUP or POLLHUP or POLLERR or POLLNVAL) = 0);
end;

function TextToFloat(const Text: string; out Number: Double): Boolean;
var
  Amount: Extended;
  Code: Integer;
begin
  Number := 0;
  try
    { Val reads as Extended; converting what does not fit in a Double raises a delayed exception }
    Val(Text, Amount, Code);
    Result := (Code = 0) and not IsNan(Amount) and (Abs(Amount) <= MaxDouble);
    if Result then Number := Amount;
  except
    on EMathError do Result := False;
  end;
end;

{ ---------- pairs ---------- }

procedure WriteJsonValue(var Writer: TJsonWriter; const Item: TVarRec);
begin
  case Item.VType of
    vtInteger: Writer.Int(Item.VInteger);
    vtInt64: Writer.Int(Item.VInt64^);
    vtQWord: Writer.Add(IntToStr(Item.VQWord^));
    vtBoolean: if Item.VBoolean then Writer.Raw('true', 4) else Writer.Raw('false', 5);
    vtExtended: Writer.Float(Item.VExtended^);
    vtCurrency: Writer.Money(PInt64(Item.VCurrency)^);
    vtChar: Writer.TextOf(@Item.VChar, 1);
    vtString: Writer.TextOf(@Item.VString^[1], System.Length(Item.VString^));
    vtAnsiString: Writer.TextOf(PChar(Item.VAnsiString), System.Length(AnsiString(Item.VAnsiString)));
    vtPChar: Writer.TextOf(Item.VPChar, StrLen(Item.VPChar));
    vtUnicodeString: Writer.Text(UTF8Encode(UnicodeString(Item.VUnicodeString)));
    vtWideString: Writer.Text(UTF8Encode(WideString(Item.VWideString)));
    vtWideChar: Writer.Text(UTF8Encode(UnicodeString(Item.VWideChar)));
    vtPointer: if Item.VPointer = nil then Writer.Null else Writer.Text('[pointer]');
    vtObject:
      if Item.VObject = nil then Writer.Null
      else if Item.VObject is Exception then
        Writer.Text('[object] (' + Item.VObject.ClassName + ': ' + Exception(Item.VObject).Message + ')')
      else Writer.Obj(Item.VObject, 0);
    vtClass: Writer.Text(Item.VClass.ClassName);
  else
    raise EJson.Create('Type not accepted in a JSON pair');
  end;
end;

function VarRecToText(const Item: TVarRec): string;
var
  Writer: TJsonWriter;
begin
  case Item.VType of
    vtAnsiString: Result := AnsiString(Item.VAnsiString);
    vtChar: Result := Item.VChar;
    vtString: Result := Item.VString^;
    vtPChar: Result := Item.VPChar;
    vtUnicodeString: Result := UTF8Encode(UnicodeString(Item.VUnicodeString));
    vtWideString: Result := UTF8Encode(WideString(Item.VWideString));
    vtPointer: Result := '';
  else
    InitWriter(Writer, 24);
    WriteJsonValue(Writer, Item);
    Result := Writer.Done;
    if (Item.VType in [vtObject, vtClass, vtWideChar]) and (Result <> '') and (Result[1] = '"') then
      Result := Copy(Result, 2, System.Length(Result) - 2);
  end;
end;

procedure WriteJsonPairs(var Writer: TJsonWriter; const Pairs: array of const);
var
  Index: Integer;
begin
  if Odd(System.Length(Pairs)) then
    raise EJson.Create('Provide pairs: key, value, key, value');
  Index := 0;
  while Index < High(Pairs) do
  begin
    if Index > 0 then Writer.Ch(',');
    if Pairs[Index].VType = vtAnsiString then Writer.Text(AnsiString(Pairs[Index].VAnsiString))
    else Writer.Text(VarRecToText(Pairs[Index]));
    Writer.Ch(':');
    WriteJsonValue(Writer, Pairs[Index + 1]);
    Inc(Index, 2);
  end;
end;

function PairsToJson(const Pairs: array of const): string;
var
  Writer: TJsonWriter;
begin
  InitWriter(Writer, 240);
  Writer.Ch('{');
  WriteJsonPairs(Writer, Pairs);
  Writer.Ch('}');
  Result := Writer.Done;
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

function ValidUtf8(const Text: string): string;
begin
  Result := Clermont.Support.Base.ValidUtf8(Text);
end;

function EscapeControls(const Text: string): string;
begin
  Result := Clermont.Support.Base.EscapeControls(Text);
end;

end.
