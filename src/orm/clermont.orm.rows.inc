{ From the database row to the object. Part of Clermont.Orm }

{ ---------- reading rows ---------- }

function KeyFrom(const V: TDbValue; AsText: Boolean): TKey; forward;

procedure TModelSink.Start(Stmt: TDbStmt);
var
  I: Integer;
  N: string;
begin
  if Stmt.MapKey <> Pointer(Info) then
  begin
    Stmt.ColumnsChanged;
    Map := TRowMap.Create;
    Stmt.Map := Map;
    SetLength(Map.Prop, Length(Stmt.Cols));
    SetLength(Map.Names, Length(Stmt.Cols));
    SetLength(Map.Bools, Length(Stmt.Cols));
    for I := 0 to High(Stmt.Cols) do
    begin
      N := Stmt.Cols[I].Name;
      Map.Names[I] := N;
      Map.Prop[I] := Info.PropOf(N);
      if Map.Prop[I] >= 0 then Continue;
      Map.Prop[I] := mcExtra;
      Map.Bools[I] := ListHas(Bools, N);
      if N = ThroughCol then Map.Prop[I] := mcThrough
      else if N = RowCol then Map.Prop[I] := mcIgnore
      else if Copy(N, 1, 6) = 'pivot_' then
      begin
        Map.Prop[I] := mcPivot;
        AddName(Map.PivotNames, Copy(N, 7, MaxInt));
      end;
    end;
    Stmt.MapKey := Info;
  end;
  Map := TRowMap(Stmt.Map);
end;

procedure AddExtra(M: TModelBase; Map: TRowMap; I: Integer; C: PDbCell; Rel: TRelationDef);
var
  R: PModelMore;
  N: Integer;
begin
  if Map.Prop[I] = mcIgnore then Exit;
  R := M.More;
  case Map.Prop[I] of
    mcExtra: M.SetExtra(Map.Names[I], CellToValue(C), Map.Bools[I]);
    mcThrough: R^.Through := CellToValue(C);
    mcPivot:
      begin
        if R^.Pivot = nil then
        begin
          R^.Pivot := TPivot.Create;
          R^.Pivot.FNames := Map.PivotNames; { shared: nobody modifies it }
          R^.PivotName := 'pivot';
          if Rel <> nil then
          begin
            R^.PivotName := Rel.FPivotName;
            R^.Pivot.FTable := Rel.FTable;
          end;
        end;
        N := Length(R^.Pivot.FValues);
        SetLength(R^.Pivot.FValues, N + 1);
        R^.Pivot.FValues[N] := CellToValue(C);
      end;
  end;
end;

type
  POrig = ^TOrig;

{ The common path of WriteProp + ReadProp, without a local string (which would cost a try/finally per field).
  False = not a simple case }
function StoreDirect(M: Pointer; A: PModelProp; C: PDbCell; O: POrig): Boolean;
var
  P: Pointer;
begin
  Result := False;
  if not A^.Direct or A^.IsNullable then Exit;
  P := M + A^.Offset;
  case A^.Kind of
    pkInt64:
      begin
        if C^.Kind <> dkInt then Exit;
        PInt64(P)^ := C^.I;
        O^.Num := C^.I;
      end;
    pkInt32:
      begin
        if not (C^.Kind in [dkInt, dkUInt]) or (C^.I > High(LongInt)) or (C^.I < Low(LongInt)) then Exit;
        PLongint(P)^ := C^.I;
        O^.Num := C^.I;
      end;
    pkText:
      begin
        if (C^.Kind <> dkText) or (A^.Cast = ckEncrypted) then Exit;
        SetString(O^.Str, C^.P, C^.Len);
        PAnsiString(P)^ := O^.Str;
      end;
    pkMoney:
      begin
        if C^.Kind <> dkDecimal then Exit;
        O^.Num := TextToMoney(C^.P, C^.Len);
        PInt64(P)^ := O^.Num;
      end;
    pkDate, pkDateTime, pkDouble:
      begin
        if not (C^.Kind in [dkDate, dkDateTime, dkFloat]) then Exit;
        PDouble(P)^ := C^.D;
        if C^.D <> 0 then O^.Num := PInt64(@C^.D)^ else O^.Num := 0;
      end;
    pkBool:
      begin
        if C^.Kind <> dkInt then Exit;
        O^.Num := Ord(C^.I <> 0);
        SetOrdAt(P, A^.Size, O^.Num);
      end;
  else
    Exit;
  end;
  O^.State := osValue;
  Result := True;
end;

procedure TModelSink.Row(Cells: PDbCell);
var
  M: TModelBase;
  I, P: Integer;
  O: ^TOrig;
  A: PModelProp;
  C: PDbCell;
begin
  if One <> nil then M := One
  else
  begin
    { FInfo before the constructor: that is how it knows not to set the initial values }
    M := TModelBase(Info.Cls.NewInstance);
    M.FInfo := Info;
    M.Create;
    List.Add(M);
  end;
  SetLength(M.FOrig, Length(Info.Props));
  M.FExists := True;
  C := Cells;
  for I := 0 to High(Map.Prop) do
  begin
    P := Map.Prop[I];
    if P < 0 then AddExtra(M, Map, I, C, Rel)
    else
    begin
      O := @M.FOrig[P];
      A := @Info.Props[P];
      if C^.Kind = dkNull then
      begin
        ClearProp(M, A);
        O^.Num := 0;
        O^.Str := '';
        O^.State := osNull;
      end
      else if not StoreDirect(M, A, C, O) then
      begin
        WriteProp(M, A, C);
        case A^.Kind of
          pkInt64: O^.Num := PInt64(Pointer(M) + A^.Offset)^;
          pkInt32: O^.Num := PLongint(Pointer(M) + A^.Offset)^;
          pkText: if A^.Direct then O^.Str := PAnsiString(Pointer(M) + A^.Offset)^ else O^.Str := GetStrProp(M, A^.Info);
          pkJson: SetString(O^.Str, C^.P, C^.Len);
        else
          ReadProp(M, A, O^.Num, O^.Str);
        end;
        O^.State := osValue;
      end;
    end;
    Inc(C);
  end;
end;

function TModelTextSink.MapKey: Pointer;
begin
  { +1 tells this map apart from the one TModelSink uses for the same SQL }
  Result := Pointer(Info) + 1;
end;

procedure TModelTextSink.Describe(const Col: TDbColumn; var R: TColJson);
var
  I: Integer;
  P: PModelProp;
begin
  I := Info.PropOf(Col.Name);
  if I < 0 then
  begin
    if Col.Name = RowCol then R.Mode := cmSkip
    else if ListHas(Bools, Col.Name) then R.Mode := cmBool
    else if Col.Kind = dkDateTime then R.Mode := cmDateTime;
    Exit;
  end;
  P := @Info.Props[I];
  R.Prefix := P^.Prefix;
  if P^.Hidden then R.Mode := cmSkip
  else if P^.Cast = ckFormat then
  begin
    R.Mode := cmFormat;
    R.Format := P^.CastArg;
  end
  else if P^.Cast = ckDecimal then
  begin
    R.Mode := cmDecimal;
    R.Decimals := P^.Decimals;
  end
  else
    case P^.Kind of
      pkBool: R.Mode := cmBool;
      pkDate: R.Mode := cmDate;
      pkDateTime: R.Mode := cmDateTime;
      pkText: R.Mode := cmText;
      pkEnum:
        begin
          R.Mode := cmEnum;
          R.Names := P^.Names;
        end;
    end;
end;
