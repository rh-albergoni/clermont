{ Reads one JSON line at a time and answers with the rewritten JSON, or ERROR }
program test_json;
{$mode objfpc}{$H+}
uses SysUtils, Clermont.Scope, Clermont.Json;
type
  TNum = class(TManaged) private FV: Double; published property Value: Double read FV write FV; end;
var Line: string; Holder: TNum;
begin
  while not Eof do
  begin
    ReadLn(Line);
    BeginScope;
    try
      if (Line <> '') and (Line[1] = '#') then
      begin
        Holder := TNum.Create; if not ParseJson(Copy(Line, 2, 99)).TryFloat(Holder.FV) then raise EJson.Create('x'); WriteLn(ObjectToJson(Holder));
      end
      else WriteLn(ObjectToJson(ParseJson(Line)));
    except on EJson do WriteLn('ERROR'); end;
    EndScope;
  end;
end.
