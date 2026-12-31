program bench_scope;
{$mode objfpc}{$H+}
uses {$ifdef unix}cthreads,{$endif} SysUtils, Clermont.Scope;
const Rounds = 200000; Objs = 50;
type
  TA = class Name: string; Id, Quantity: Int64; Next: TObject; end;
  TB = class(TManaged) public Name: string; Id, Quantity: Int64; Next: TObject; end;
  IC = interface procedure Puts(Index: Int64); end;
  TC = class(TInterfacedObject, IC) Name: string; Id, Quantity: Int64; Next: TObject; procedure Puts(Index: Int64); end;
procedure TC.Puts(Index: Int64); begin Id := Index; end;
procedure Manual; var Items: array[1..Objs] of TA; I: Integer;
begin
  FillChar(Items, SizeOf(Items), 0);
  try for I := 1 to Objs do begin Items[I] := TA.Create; Items[I].Id := I; end;
  finally for I := 1 to Objs do Items[I].Free; end;
end;
procedure Nested(Count: Integer); var Value: TA;
begin Value := TA.Create; try Value.Id := Count; if Count > 1 then Nested(Count - 1); finally Value.Free; end; end;
procedure Scope; var Items: array[1..Objs] of TB; I: Integer;
begin BeginScope; for I := 1 to Objs do begin Items[I] := TB.Create; Items[I].Id := I; end; EndScope; end;
procedure Interf; var Items: array[1..Objs] of IC; I: Integer;
begin for I := 1 to Objs do begin Items[I] := TC.Create; Items[I].Puts(I); end; end;
procedure Measure(const Name: string; AProcedure: TProcedure); var Started: QWord; I: Integer;
begin Started := GetTickCount64; for I := 1 to Rounds do AProcedure(); Started := GetTickCount64 - Started;
  WriteLn(Name:28, Started:7, ' ms', (Started * 1e6 / (Rounds * Objs)):8:1, ' ns/obj'); end;
procedure Rec; begin Nested(Objs); end;
var Round: Integer;
begin for Round := 1 to 3 do begin
  Measure('Free manual', @Manual); Measure('try/finally per object', @Rec); Measure('scope', @Scope); Measure('interface', @Interf); end; end.
