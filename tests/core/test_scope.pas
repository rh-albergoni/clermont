program test_scope;
{$mode objfpc}{$H+}
uses {$ifdef unix}cthreads,{$endif} SysUtils, Classes, Contnrs, Clermont.Scope;
var
  Alive: Integer = 0; Failures: Integer = 0; I: Integer;
type
  TItem = class(TManaged) public
    Name: string;
    constructor Create(const Title: string);
    destructor Destroy; override;
  end;
  TOwner = class(TManaged) public
    Child, Received: TItem;
    constructor Create(Item: TItem);
    destructor Destroy; override;
  end;
  TBreakOnCreate = class(TItem) public constructor Create; end;
  TBreakOnDestroy = class(TItem) public destructor Destroy; override; end;
  TBig = class(TManaged) public Buf: array[0..99999] of Byte; end;
constructor TItem.Create(const Title: string); begin Name := Title + IntToStr(Random(9)); Inc(Alive); end;
destructor TItem.Destroy; begin Dec(Alive); inherited; end;
constructor TOwner.Create(Item: TItem); begin Child := TItem.Create('child'); Received := Item; end;
destructor TOwner.Destroy; begin Child.Free; Received.Free; inherited; end;
constructor TBreakOnCreate.Create; begin inherited Create('x'); raise Exception.Create('ctor'); end;
destructor TBreakOnDestroy.Destroy; begin inherited; raise Exception.Create('dtor'); end;

procedure Ok(Condition: Boolean; const Name: string);
begin
  if Condition then WriteLn('ok    ', Name) else begin WriteLn('FAILURE ', Name); Inc(Failures); end;
end;
var
  It: TItem; List: TStringList; OL: TObjectList; Caught: Boolean; Big: TBig; Parent: TScope;
begin
  BeginScope; for I := 1 to 1000 do TItem.Create('a'); Ok(Alive = 1000, 'creates 1000'); EndScope;
  Ok(Alive = 0, 'frees 1000 without Free');
  BeginScope; TOwner.Create(TItem.Create('before')); EndScope;
  Ok(Alive = 0, 'an owner that calls Free on its children does not free them twice');
  BeginScope; It := TItem.Create('b'); It.Free; Ok(Alive = 0, 'early manual Free'); It.Free; EndScope;
  Ok(Alive = 0, 'a repeated manual Free does no harm');
  BeginScope; Caught := False; try TBreakOnCreate.Create; except Caught := True; end; EndScope;
  Ok(Caught and (Alive = 0), 'exception in the constructor');
  BeginScope; TItem.Create('c'); TBreakOnDestroy.Create('d'); TItem.Create('e');
  Caught := False; try EndScope; except on EScope do Caught := True; end;
  Ok(Caught and (Alive = 0) and (CurrentScope = nil), 'exception in a destructor does not stop the cleanup');
  BeginScope; List := TStringList.Create; Scope.Own(List); List.Add('hi');
  OL := TObjectList.Create(True); Scope.Own(OL); OL.Add(TItem.Create('f')); EndScope;
  Ok(Alive = 0, 'Own of TStringList and TObjectList with managed items');
  BeginScope; Parent := Scope; TItem.Create('parent');
  for I := 1 to 1000 do begin BeginScope; TItem.Create('batch'); EndScope; end;
  Ok((Alive = 1) and (Scope = Parent), 'subscope frees in batches');
  BeginScope; TItem.Create('orphan'); BeginScope; TItem.Create('orphan2'); UnwindScope(nil);
  Ok(Alive = 0, 'forgotten subscope is closed by the parent');
  BeginScope; Big := TBig.Create; FillChar(Big.Buf, SizeOf(Big.Buf), 7); TItem.Create('g'); EndScope;
  Ok(Alive = 0, 'object larger than the block');
  It := TItem.Create('unguarded'); Ok(not It.InScope, 'outside the scope it is a regular object'); It.Free;
  WriteLn(Failures, ' failure(s)'); if Failures > 0 then Halt(1);
end.
