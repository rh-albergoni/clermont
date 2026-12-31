{ From the database row to the object. Part of Clermont.Orm }

{ ---------- reading rows ---------- }

function KeyFrom(const Value: TDbValue; AsText: Boolean): TKey; forward;

procedure TModelSink.Start(Stmt: TDbStmt);
var
  I: Integer;
  Name: string;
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
      Name := Stmt.Cols[I].Name;
      Map.Names[I] := Name;
      Map.Prop[I] := Info.PropOf(Name);
      if Map.Prop[I] >= 0 then Continue;
      Map.Prop[I] := mcExtra;
      Map.Bools[I] := ListHas(Bools, Name);
      if Name = ThroughCol then Map.Prop[I] := mcThrough
      else if Name = RowCol then Map.Prop[I] := mcIgnore
      else if Copy(Name, 1, 6) = 'pivot_' then
      begin
        Map.Prop[I] := mcPivot;
        AddName(Map.PivotNames, Copy(Name, 7, MaxInt));
      end;
    end;
    Stmt.MapKey := Info;
  end;
  Map := TRowMap(Stmt.Map);
end;

procedure AddExtra(Model: TModelBase; Map: TRowMap; Index: Integer; Cell: PDbCell; Rel: TRelationDef);
var
  More: PModelMore;
  Size: Integer;
begin
  if Map.Prop[Index] = mcIgnore then Exit;
  More := Model.More;
  case Map.Prop[Index] of
    mcExtra: Model.SetExtra(Map.Names[Index], CellToValue(Cell), Map.Bools[Index]);
    mcThrough: More^.Through := CellToValue(Cell);
    mcPivot:
      begin
        if More^.Pivot = nil then
        begin
          More^.Pivot := TPivot.Create;
          More^.Pivot.FNames := Map.PivotNames; { shared: nobody modifies it }
          More^.PivotName := 'pivot';
          if Rel <> nil then
          begin
            More^.PivotName := Rel.FPivotName;
            More^.Pivot.FTable := Rel.FTable;
          end;
        end;
        Size := Length(More^.Pivot.FValues);
        SetLength(More^.Pivot.FValues, Size + 1);
        More^.Pivot.FValues[Size] := CellToValue(Cell);
      end;
  end;
end;

type
  POrig = ^TOrig;

{ The common path of WriteProp + ReadProp, without a local string (which would cost a try/finally per field).
  False = not a simple case }
function StoreDirect(Address: Pointer; Prop: PModelProp; Cell: PDbCell; Original: POrig): Boolean;
var
  Data: Pointer;
begin
  Result := False;
  if not Prop^.Direct or Prop^.IsNullable then Exit;
  Data := Address + Prop^.Offset;
  case Prop^.Kind of
    pkInt64:
      begin
        if Cell^.Kind <> dkInt then Exit;
        PInt64(Data)^ := Cell^.Int;
        Original^.Num := Cell^.Int;
      end;
    pkInt32:
      begin
        if not (Cell^.Kind in [dkInt, dkUInt]) or (Cell^.Int > High(LongInt)) or (Cell^.Int < Low(LongInt)) then Exit;
        PLongint(Data)^ := Cell^.Int;
        Original^.Num := Cell^.Int;
      end;
    pkText:
      begin
        if (Cell^.Kind <> dkText) or (Prop^.Cast = ckEncrypted) then Exit;
        SetString(Original^.Str, Cell^.Data, Cell^.Len);
        PAnsiString(Data)^ := Original^.Str;
      end;
    pkMoney:
      begin
        if Cell^.Kind <> dkDecimal then Exit;
        Original^.Num := TextToMoney(Cell^.Data, Cell^.Len);
        PInt64(Data)^ := Original^.Num;
      end;
    pkDate, pkDateTime, pkDouble:
      begin
        if not (Cell^.Kind in [dkDate, dkDateTime, dkFloat]) then Exit;
        PDouble(Data)^ := Cell^.Float;
        if Cell^.Float <> 0 then Original^.Num := PInt64(@Cell^.Float)^ else Original^.Num := 0;
      end;
    pkBool:
      begin
        if Cell^.Kind <> dkInt then Exit;
        Original^.Num := Ord(Cell^.Int <> 0);
        SetOrdAt(Data, Prop^.Size, Original^.Num);
      end;
  else
    Exit;
  end;
  Original^.State := osValue;
  Result := True;
end;

procedure TModelSink.Row(Cells: PDbCell);
var
  Model: TModelBase;
  I, Prop: Integer;
  Original: ^TOrig;
  Props: PModelProp;
  Cell: PDbCell;
begin
  if One <> nil then Model := One
  else
  begin
    { FInfo before the constructor: that is how it knows not to set the initial values }
    Model := TModelBase(Info.Cls.NewInstance);
    Model.FInfo := Info;
    Model.Create;
    List.Add(Model);
  end;
  SetLength(Model.FOrig, Length(Info.Props));
  Model.FExists := True;
  Cell := Cells;
  for I := 0 to High(Map.Prop) do
  begin
    Prop := Map.Prop[I];
    if Prop < 0 then AddExtra(Model, Map, I, Cell, Rel)
    else
    begin
      Original := @Model.FOrig[Prop];
      Props := @Info.Props[Prop];
      if Cell^.Kind = dkNull then
      begin
        ClearProp(Model, Props);
        Original^.Num := 0;
        Original^.Str := '';
        Original^.State := osNull;
      end
      else if not StoreDirect(Model, Props, Cell, Original) then
      begin
        WriteProp(Model, Props, Cell);
        case Props^.Kind of
          pkInt64: Original^.Num := PInt64(Pointer(Model) + Props^.Offset)^;
          pkInt32: Original^.Num := PLongint(Pointer(Model) + Props^.Offset)^;
          pkText: if Props^.Direct then Original^.Str := PAnsiString(Pointer(Model) + Props^.Offset)^ else Original^.Str := GetStrProp(Model, Props^.Info);
          pkJson: SetString(Original^.Str, Cell^.Data, Cell^.Len);
        else
          ReadProp(Model, Props, Original^.Num, Original^.Str);
        end;
        Original^.State := osValue;
      end;
    end;
    Inc(Cell);
  end;
end;

function TModelTextSink.MapKey: Pointer;
begin
  { +1 tells this map apart from the one TModelSink uses for the same SQL }
  Result := Pointer(Info) + 1;
end;

procedure TModelTextSink.Describe(const Col: TDbColumn; var ColumnJson: TColJson);
var
  Index: Integer;
  Prop: PModelProp;
begin
  Index := Info.PropOf(Col.Name);
  if Index < 0 then
  begin
    if Col.Name = RowCol then ColumnJson.Mode := cmSkip
    else if ListHas(Bools, Col.Name) then ColumnJson.Mode := cmBool
    else if Col.Kind = dkDateTime then ColumnJson.Mode := cmDateTime;
    Exit;
  end;
  Prop := @Info.Props[Index];
  ColumnJson.Prefix := Prop^.Prefix;
  if Prop^.Hidden then ColumnJson.Mode := cmSkip
  else if Prop^.Cast = ckFormat then
  begin
    ColumnJson.Mode := cmFormat;
    ColumnJson.Format := Prop^.CastArg;
  end
  else if Prop^.Cast = ckDecimal then
  begin
    ColumnJson.Mode := cmDecimal;
    ColumnJson.Decimals := Prop^.Decimals;
  end
  else
    case Prop^.Kind of
      pkBool: ColumnJson.Mode := cmBool;
      pkDate: ColumnJson.Mode := cmDate;
      pkDateTime: ColumnJson.Mode := cmDateTime;
      pkText: ColumnJson.Mode := cmText;
      pkEnum:
        begin
          ColumnJson.Mode := cmEnum;
          ColumnJson.Names := Prop^.Names;
        end;
    end;
end;
