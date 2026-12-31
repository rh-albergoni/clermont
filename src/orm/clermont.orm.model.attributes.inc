{ TModelBase: attributes and JSON. Part of Clermont.Orm }

{ ---- attributes ---- }

procedure TModelBase.SetExtra(const Name: string; const V: TDbValue; IsBool: Boolean);
var
  I: Integer;
  M: PModelMore;
begin
  M := More;
  for I := 0 to High(M^.Extras) do
    if M^.Extras[I].Name = Name then
    begin
      M^.Extras[I].Value := V;
      Exit;
    end;
  I := Length(M^.Extras);
  SetLength(M^.Extras, I + 1);
  M^.Extras[I].Name := Name;
  M^.Extras[I].Value := V;
  M^.Extras[I].IsBool := IsBool;
end;

function AccessorValue(O: TObject; P: PPropInfo): TDbValue;
begin
  case P^.PropType^.Kind of
    tkInteger, tkInt64, tkQWord: Result := GetInt64Prop(O, P);
    tkBool: Result := GetOrdProp(O, P) <> 0;
    tkEnumeration: Result := GetEnumProp(O, P);
    tkFloat:
      if P^.PropType = TypeInfo(TDateTime) then Result := TDateTime(GetFloatProp(O, P))
      else if P^.PropType = TypeInfo(TDate) then Result := TDate(GetFloatProp(O, P))
      else if GetTypeData(P^.PropType)^.FloatType = ftCurr then Result := Currency(GetFloatProp(O, P))
      else Result := Double(GetFloatProp(O, P));
    tkClass:
      begin
        if GetObjectProp(O, P) = nil then Exit(DbNull);
        Result := ObjectToJson(GetObjectProp(O, P));
        Result.Kind := dkJson;
      end;
  else
    Result := string(GetStrProp(O, P));
  end;
end;

function FindAttribute(M: TModelBase; const Name: string; out V: TDbValue): Boolean;
var
  I: Integer;
  R: TRelationDef;
  O: TObject;
begin
  Result := True;
  V := DbNull;
  I := Pos('.', Name);
  if I > 0 then
  begin
    R := M.Info.Relation(Copy(Name, 1, I - 1));
    if R.Many then raise EModel.Create('Path through a to-many relation: ' + Name);
    O := M.GetRelation(R.FName);
    if O <> nil then V := TModelBase(O).GetAttribute(Copy(Name, I + 1, MaxInt));
    Exit;
  end;
  I := M.Info.PropOf(Name);
  if I >= 0 then
  begin
    if M.FInfo.Props[I].IsExtra and (M.FOrig <> nil) and (M.FOrig[I].State = osNone) then Exit(False);
    V := M.ValueAt(I, True);
    Exit;
  end;
  if M.FMore <> nil then
    for I := 0 to High(M.FMore^.Extras) do
      if SameText(M.FMore^.Extras[I].Name, Name) then
      begin
        V := M.FMore^.Extras[I].Value;
        Exit;
      end;
  for I := 0 to High(M.FInfo.Accessors) do
    if SameText(M.FInfo.Accessors[I].Name, Name) or SameText(SnakeCase(M.FInfo.Accessors[I].Name), Name) then
    begin
      V := AccessorValue(M, M.FInfo.Accessors[I].Info);
      Exit;
    end;
  Result := False;
end;

function TModelBase.GetAttribute(const Name: string): TDbValue;
begin
  if not FindAttribute(Self, Name, Result) then
    raise EModel.CreateFmt('%s has no attribute %s', [ClassName, Name]);
end;

function TModelBase.HasAttribute(const Name: string): Boolean;
var
  I: Integer;
  V: TDbValue;
begin
  I := Info.PropOf(Name);
  if (I >= 0) and FExists and (FOrig <> nil) then Exit(FOrig[I].State <> osNone);
  Result := FindAttribute(Self, Name, V);
end;

procedure TModelBase.SetAttribute(const Name: string; const V: TDbValue);
var
  I: Integer;
begin
  I := Info.PropOf(Name);
  if I >= 0 then Assign(I, V) else SetExtra(Name, V, False);
end;

procedure TModelBase.SetNull(const Prop: string);
begin
  Assign(Info.NeedProp(Prop), DbNull);
end;

function TModelBase.IsNull(const Prop: string): Boolean;
begin
  Result := IsNullAt(Info.NeedProp(Prop));
end;

function TModelBase.IsDirty: Boolean;
var
  I: Integer;
begin
  Info;
  for I := 0 to High(FInfo.Props) do
    if IsDirtyAt(I) then Exit(True);
  Result := False;
end;

function TModelBase.IsDirty(const Prop: string): Boolean;
begin
  Result := IsDirtyAt(Info.NeedProp(Prop));
end;

function TModelBase.IsDirty(const Names: array of string): Boolean;
var
  N: string;
begin
  for N in Names do
    if IsDirty(N) then Exit(True);
  Result := False;
end;

function TModelBase.IsClean: Boolean;
begin
  Result := not IsDirty;
end;

function TModelBase.IsClean(const Prop: string): Boolean;
begin
  Result := not IsDirty(Prop);
end;

function TModelBase.WasChanged: Boolean;
begin
  Result := (FMore <> nil) and (FMore^.Changes <> nil);
end;

function TModelBase.WasChanged(const Prop: string): Boolean;
var
  I, K: Integer;
begin
  K := Info.NeedProp(Prop);
  if FMore <> nil then
    for I := 0 to High(FMore^.Changes) do
      if FMore^.Changes[I].Index = K then Exit(True);
  Result := False;
end;

function TModelBase.WasChanged(const Names: array of string): Boolean;
var
  N: string;
begin
  for N in Names do
    if WasChanged(N) then Exit(True);
  Result := False;
end;

function TModelBase.GetChanges: TJson;
var
  I: Integer;
begin
  Result := TJson.New(jkObject);
  if FMore = nil then Exit;
  for I := 0 to High(FMore^.Changes) do
    Result.Add(FInfo.Props[FMore^.Changes[I].Index].Col, ValueToJson(ValueAt(FMore^.Changes[I].Index, True)));
end;

function TModelBase.GetPrevious: TJson;
var
  I: Integer;
begin
  Result := TJson.New(jkObject);
  if FMore = nil then Exit;
  for I := 0 to High(FMore^.Changes) do
    Result.Add(FInfo.Props[FMore^.Changes[I].Index].Col, ValueToJson(FMore^.Changes[I].Before));
end;

function TModelBase.GetDirty: TJson;
var
  I: Integer;
begin
  Result := TJson.New(jkObject);
  Info;
  for I := 0 to High(FInfo.Props) do
    if IsDirtyAt(I) then Result.Add(FInfo.Props[I].Col, ValueToJson(ValueAt(I, True)));
end;

function TModelBase.GetOriginal(const Prop: string): TDbValue;
begin
  Result := OrigAt(Info.NeedProp(Prop));
end;

function TModelBase.GetOriginal: TJson;
var
  I: Integer;
begin
  Result := TJson.New(jkObject);
  Info;
  for I := 0 to High(FInfo.Props) do
    if (FOrig <> nil) and (FOrig[I].State <> osNone) then Result.Add(FInfo.Props[I].Col, ValueToJson(OrigAt(I)));
end;

procedure TModelBase.SyncOriginal;
begin
  Info;
  Snapshot;
end;

function TModelBase.IsSame(Other: TModelBase): Boolean;
begin
  if (Other = nil) or (Other.Info.QTable <> Info.QTable) or (Other.FInfo.Db <> FInfo.Db) then Exit(False);
  if IsNullAt(FInfo.FKey) then Exit(False);
  Result := KeyValue.AsText = Other.KeyValue.AsText;
end;

function TModelBase.IsNot(Other: TModelBase): Boolean;
begin
  Result := not IsSame(Other);
end;

function TModelBase.KeyValue: TDbValue;
begin
  Info.KeyColumn;
  Result := ValueAt(FInfo.FKey);
end;

{ ---- JSON ---- }

function ListHas(const L: TStringArray; const Item: string): Boolean;
var
  N: string;
begin
  for N in L do
    if N = Item then Exit(True);
  Result := False;
end;

function TModelBase.VisibleName(const Snake: string; Hidden: Boolean): Boolean;
begin
  if FMore = nil then Exit(not Hidden);
  if FMore^.ShowOnly then Exit(ListHas(FMore^.Show, Snake));
  if ListHas(FMore^.Show, Snake) then Exit(True);
  Result := not Hidden and not ListHas(FMore^.Hide, Snake);
end;

{ Mode: 0 = MakeHidden, 1 = MakeVisible, 2 = SetVisible, 3 = Append }
procedure TModelBase.DoVisibility(const Names: array of string; Mode: Integer);
var
  M: PModelMore;
  N, C: string;
  I: Integer;
  Kept: TStringArray;

  procedure Drop(var L: TStringArray; const Item: string);
  var
    X: string;
  begin
    Kept := nil;
    for X in L do
      if X <> Item then AddName(Kept, X);
    L := Kept;
  end;

begin
  M := More;
  if Mode = 2 then
  begin
    M^.ShowOnly := True;
    M^.Show := nil;
  end;
  for N in Names do
  begin
    I := Info.PropOf(N);
    if I >= 0 then C := FInfo.Props[I].Col else C := SnakeCase(N);
    case Mode of
      0:
        begin
          Drop(M^.Show, C);
          AddName(M^.Hide, C);
        end;
      1, 2:
        begin
          Drop(M^.Hide, C);
          AddName(M^.Show, C);
        end;
      3:
        begin
          AddName(M^.Append, C);
        end;
    end;
  end;
end;

procedure WriteCastJson(var W: TJsonWriter; O: TObject; P: PModelProp);
var
  N: Int64;
  T: string;
begin
  case P^.Cast of
    ckDecimal:
      begin
        ReadProp(O, P, N, T);
        if P^.Kind = pkDouble then
        begin
          if not (Abs(PDouble(@N)^) < 9e14) then
          begin
            Str(PDouble(@N)^:0:P^.Decimals, T);
            W.Text(T);
            Exit;
          end;
          N := Round(PDouble(@N)^ * 10000);
        end;
        W.Text(FixedMoney(N, P^.Decimals));
        Exit;
      end;
    ckFormat:
      begin
        ReadProp(O, P, N, T);
        W.Text(FormatDateChars(P^.CastArg, PDateTime(@N)^));
        Exit;
      end;
  end;
end;

procedure WriteAccessor(var W: TJsonWriter; O: TObject; Info: PPropInfo);
begin
  WriteValue(W, AccessorValue(O, Info), False);
end;

procedure WritePropJson(var W: TJsonWriter; O: TObject; P: PModelProp; Depth: Integer);
var
  A: Pointer;
begin
  if P^.Cast in [ckDecimal, ckFormat] then
  begin
    WriteCastJson(W, O, P);
    Exit;
  end;
  A := Pointer(O) + P^.Offset;
  if P^.Direct then
    case P^.Kind of
      pkInt32: W.Int(PLongint(A)^);
      pkInt64: W.Int(PInt64(A)^);
      pkText: W.Text(PAnsiString(A)^);
      pkDouble: W.Float(PDouble(A)^);
      pkMoney: W.Money(PInt64(A)^);
      pkDate: W.DateOnly(PDouble(A)^);
      pkDateTime: W.Date(PDouble(A)^);
      pkBool: if OrdAt(A, P^.Size) <> 0 then W.Raw('true', 4) else W.Raw('false', 5);
      pkEnum: W.Text(P^.Names[OrdAt(A, P^.Size)]);
      pkJson: W.Obj(TObject(PPointer(A)^), Depth + 1);
    else
      WriteAccessor(W, O, P^.Info);
    end
  else
    WriteAccessor(W, O, P^.Info);
end;

function TModelBase.WriteJson(var W: TJsonWriter; Depth: Integer): Boolean;
var
  I: Integer;
  P: PModelProp;
  First: Boolean;
  R: TRelationDef;
  L: TStringArray;

  procedure Name(const Prefix: string);
  begin
    if First then First := False else W.Ch(',');
    W.Add(Prefix);
  end;

begin
  Result := True;
  First := True;
  Info;
  W.Ch('{');
  for I := 0 to High(FInfo.Props) do
  begin
    P := @FInfo.Props[I];
    if FMore = nil then
    begin
      if P^.Hidden then Continue;
    end
    else if not VisibleName(P^.Col, P^.Hidden) then Continue;
    if (P^.IsExtra or FExists) and ((FOrig = nil) or (FOrig[I].State = osNone)) then Continue; { not in the Select }
    Name(P^.Prefix);
    if IsNullAt(I) then W.Null else WritePropJson(W, Self, P, Depth);
  end;
  if FMore <> nil then
    for I := 0 to High(FMore^.Extras) do
      if VisibleName(FMore^.Extras[I].Name, False) then
      begin
        Name(JsonString(FMore^.Extras[I].Name) + ':');
        WriteValue(W, FMore^.Extras[I].Value, FMore^.Extras[I].IsBool);
      end;
  if FInfo.Accessors <> nil then
  begin
    L := nil;
    if FMore <> nil then L := FMore^.Append;
    for I := 0 to High(FInfo.Accessors) do
      if (FInfo.Accessors[I].Append or ((L <> nil) and ListHas(L, SnakeCase(FInfo.Accessors[I].Name)))) and
         VisibleName(SnakeCase(FInfo.Accessors[I].Name), FInfo.Accessors[I].Hidden) then
      begin
        Name(FInfo.Accessors[I].Prefix);
        if FInfo.Accessors[I].Info^.PropType^.Kind = tkClass then W.Obj(GetObjectProp(Self, FInfo.Accessors[I].Info), Depth + 1)
        else WriteValue(W, AccessorValue(Self, FInfo.Accessors[I].Info), False);
      end;
  end;
  { in a cycle (customer -> orders -> customer) only the attributes are output }
  if (FLoaded <> 0) and not FWriting then
  begin
    FWriting := True;
    try
      for R in FInfo.Relations do
        if IsLoaded(R) and VisibleName(R.FSnake, R.FHidden) then
        begin
          Name(R.FPrefix);
          W.Obj(GetRelated(R), Depth + 1);
        end;
    finally
      FWriting := False;
    end;
  end;
  if (FMore <> nil) and (FMore^.Pivot <> nil) and VisibleName(FMore^.PivotName, False) then
  begin
    Name(JsonString(FMore^.PivotName) + ':');
    W.Obj(FMore^.Pivot, Depth + 1);
  end;
  W.Ch('}');
end;

function TModelBase.ToJson: string;
begin
  Result := ObjectToJson(Self);
end;

function TModelBase.ToArray: TJson;
begin
  Result := ParseJson(ObjectToJson(Self));
end;

function TModelBase.ResponseStatus: Integer;
begin
  if FCreated_ then Result := 201 else Result := 200;
end;

function TModelBase.Pivot: TPivot;
begin
  if FMore = nil then Result := nil else Result := FMore^.Pivot;
end;
