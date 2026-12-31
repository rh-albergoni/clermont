program bench_scope;
{$mode objfpc}{$H+}
uses {$ifdef unix}cthreads,{$endif} SysUtils, Clermont.Scope;
const Rounds = 200000; Objs = 50;
type
  TA = class Name: string; Id, Q: Int64; Next: TObject; end;
  TB = class(TManaged) public Name: string; Id, Q: Int64; Next: TObject; end;
  IC = interface procedure Puts(I: Int64); end;
  TC = class(TInterfacedObject, IC) Name: string; Id, Q: Int64; Next: TObject; procedure Puts(I: Int64); end;
procedure TC.Puts(I: Int64); begin Id := I; end;
procedure Manual; var A: array[1..Objs] of TA; I: Integer;
begin
  FillChar(A, SizeOf(A), 0);
  try for I := 1 to Objs do begin A[I] := TA.Create; A[I].Id := I; end;
  finally for I := 1 to Objs do A[I].Free; end;
end;
procedure Nested(N: Integer); var X: TA;
begin X := TA.Create; try X.Id := N; if N > 1 then Nested(N - 1); finally X.Free; end; end;
procedure Scope; var A: array[1..Objs] of TB; I: Integer;
begin BeginScope; for I := 1 to Objs do begin A[I] := TB.Create; A[I].Id := I; end; EndScope; end;
procedure Interf; var A: array[1..Objs] of IC; I: Integer;
begin for I := 1 to Objs do begin A[I] := TC.Create; A[I].Puts(I); end; end;
procedure Measure(const N: string; P: TProcedure); var T: QWord; I: Integer;
begin T := GetTickCount64; for I := 1 to Rounds do P(); T := GetTickCount64 - T;
  WriteLn(N:28, T:7, ' ms', (T * 1e6 / (Rounds * Objs)):8:1, ' ns/obj'); end;
procedure Rec; begin Nested(Objs); end;
var R: Integer;
begin for R := 1 to 3 do begin
  Measure('Free manual', @Manual); Measure('try/finally per object', @Rec); Measure('scope', @Scope); Measure('interface', @Interf); end; end.
