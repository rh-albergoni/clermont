{ Reads one JSON line at a time and answers with the rewritten JSON, or ERROR }
program test_json;
{$mode objfpc}{$H+}
uses SysUtils, Clermont.Scope, Clermont.Json;
type
  TNum = class(TManaged) private FV: Double; published property V: Double read FV write FV; end;
var L: string; N: TNum;
begin
  while not Eof do
  begin
    ReadLn(L);
    BeginScope;
    try
      if (L <> '') and (L[1] = '#') then
      begin
        N := TNum.Create; if not ParseJson(Copy(L, 2, 99)).TryFloat(N.FV) then raise EJson.Create('x'); WriteLn(ObjectToJson(N));
      end
      else WriteLn(ObjectToJson(ParseJson(L)));
    except on EJson do WriteLn('ERROR'); end;
    EndScope;
  end;
end.
