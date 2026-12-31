{ TModelBase: attributes and JSON. Part of Clermont.Orm }

{ ---- attributes ---- }

procedure TModelBase.SetExtra(const Name: string; const Value: TDbValue; IsBool: Boolean);
var
  I: Integer;
  CurrentMore: PModelMore;
begin
  CurrentMore := More;
  for I := 0 to High(CurrentMore^.Extras) do
    if CurrentMore^.Extras[I].Name = Name then
    begin
      CurrentMore^.Extras[I].Value := Value;
      Exit;
    end;
  I := Length(CurrentMore^.Extras);
  SetLength(CurrentMore^.Extras, I + 1);
  CurrentMore^.Extras[I].Name := Name;
  CurrentMore^.Extras[I].Value := Value;
  CurrentMore^.Extras[I].IsBool := IsBool;
end;

function AccessorValue(Instance: TObject; Prop: PPropInfo): TDbValue;
begin
  case Prop^.PropType^.Kind of
    tkInteger, tkInt64, tkQWord: Result := GetInt64Prop(Instance, Prop);
    tkBool: Result := GetOrdProp(Instance, Prop) <> 0;
    tkEnumeration: Result := GetEnumProp(Instance, Prop);
    tkFloat:
      if Prop^.PropType = TypeInfo(TDateTime) then Result := TDateTime(GetFloatProp(Instance, Prop))
      else if Prop^.PropType = TypeInfo(TDate) then Result := TDate(GetFloatProp(Instance, Prop))
      else if GetTypeData(Prop^.PropType)^.FloatType = ftCurr then Result := Currency(GetFloatProp(Instance, Prop))
      else Result := Double(GetFloatProp(Instance, Prop));
    tkClass:
      begin
        if GetObjectProp(Instance, Prop) = nil then Exit(DbNull);
        Result := ObjectToJson(GetObjectProp(Instance, Prop));
        Result.Kind := dkJson;
      end;
  else
    Result := string(GetStrProp(Instance, Prop));
  end;
end;

function FindAttribute(Model: TModelBase; const Name: string; out Attribute: TDbValue): Boolean;
var
  I: Integer;
  Relation: TRelationDef;
  Instance: TObject;
begin
  Result := True;
  Attribute := DbNull;
  I := Pos('.', Name);
  if I > 0 then
  begin
    Relation := Model.Info.Relation(Copy(Name, 1, I - 1));
    if Relation.Many then raise EModel.Create('Path through a to-many relation: ' + Name);
    Instance := Model.GetRelation(Relation.FName);
    if Instance <> nil then Attribute := TModelBase(Instance).GetAttribute(Copy(Name, I + 1, MaxInt));
    Exit;
  end;
  I := Model.Info.PropOf(Name);
  if I >= 0 then
  begin
    if Model.FInfo.Props[I].IsExtra and (Model.FOrig <> nil) and (Model.FOrig[I].State = osNone) then Exit(False);
    Attribute := Model.ValueAt(I, True);
    Exit;
  end;
  if Model.FMore <> nil then
    for I := 0 to High(Model.FMore^.Extras) do
      if SameText(Model.FMore^.Extras[I].Name, Name) then
      begin
        Attribute := Model.FMore^.Extras[I].Value;
        Exit;
      end;
  for I := 0 to High(Model.FInfo.Accessors) do
    if SameText(Model.FInfo.Accessors[I].Name, Name) or SameText(SnakeCase(Model.FInfo.Accessors[I].Name), Name) then
    begin
      Attribute := AccessorValue(Model, Model.FInfo.Accessors[I].Info);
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
  Index: Integer;
  Value: TDbValue;
begin
  Index := Info.PropOf(Name);
  if (Index >= 0) and FExists and (FOrig <> nil) then Exit(FOrig[Index].State <> osNone);
  Result := FindAttribute(Self, Name, Value);
end;

procedure TModelBase.SetAttribute(const Name: string; const Value: TDbValue);
var
  Index: Integer;
begin
  Index := Info.PropOf(Name);
  if Index >= 0 then Assign(Index, Value) else SetExtra(Name, Value, False);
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
  Name: string;
begin
  for Name in Names do
    if IsDirty(Name) then Exit(True);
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
  I, Index: Integer;
begin
  Index := Info.NeedProp(Prop);
  if FMore <> nil then
    for I := 0 to High(FMore^.Changes) do
      if FMore^.Changes[I].Index = Index then Exit(True);
  Result := False;
end;

function TModelBase.WasChanged(const Names: array of string): Boolean;
var
  Name: string;
begin
  for Name in Names do
    if WasChanged(Name) then Exit(True);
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

function ListHas(const Items: TStringArray; const Item: string): Boolean;
var
  Name: string;
begin
  for Name in Items do
    if Name = Item then Exit(True);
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
  CurrentMore: PModelMore;
  Name, Column: string;
  Index: Integer;
  Kept: TStringArray;

  procedure Drop(var Items: TStringArray; const Item: string);
  var
    Text: string;
  begin
    Kept := nil;
    for Text in Items do
      if Text <> Item then AddName(Kept, Text);
    Items := Kept;
  end;

begin
  CurrentMore := More;
  if Mode = 2 then
  begin
    CurrentMore^.ShowOnly := True;
    CurrentMore^.Show := nil;
  end;
  for Name in Names do
  begin
    Index := Info.PropOf(Name);
    if Index >= 0 then Column := FInfo.Props[Index].Col else Column := SnakeCase(Name);
    case Mode of
      0:
        begin
          Drop(CurrentMore^.Show, Column);
          AddName(CurrentMore^.Hide, Column);
        end;
      1, 2:
        begin
          Drop(CurrentMore^.Hide, Column);
          AddName(CurrentMore^.Show, Column);
        end;
      3:
        begin
          AddName(CurrentMore^.Append, Column);
        end;
    end;
  end;
end;

procedure WriteCastJson(var Writer: TJsonWriter; Instance: TObject; Prop: PModelProp);
var
  Rounded: Int64;
  Text: string;
begin
  case Prop^.Cast of
    ckDecimal:
      begin
        ReadProp(Instance, Prop, Rounded, Text);
        if Prop^.Kind = pkDouble then
        begin
          if not (Abs(PDouble(@Rounded)^) < 9e14) then
          begin
            Str(PDouble(@Rounded)^:0:Prop^.Decimals, Text);
            Writer.Text(Text);
            Exit;
          end;
          Rounded := Round(PDouble(@Rounded)^ * 10000);
        end;
        Writer.Text(FixedMoney(Rounded, Prop^.Decimals));
        Exit;
      end;
    ckFormat:
      begin
        ReadProp(Instance, Prop, Rounded, Text);
        Writer.Text(FormatDateChars(Prop^.CastArg, PDateTime(@Rounded)^));
        Exit;
      end;
  end;
end;

procedure WriteAccessor(var Writer: TJsonWriter; Instance: TObject; Info: PPropInfo);
begin
  WriteValue(Writer, AccessorValue(Instance, Info), False);
end;

procedure WritePropJson(var Writer: TJsonWriter; Instance: TObject; Prop: PModelProp; Depth: Integer);
var
  Address: Pointer;
begin
  if Prop^.Cast in [ckDecimal, ckFormat] then
  begin
    WriteCastJson(Writer, Instance, Prop);
    Exit;
  end;
  Address := Pointer(Instance) + Prop^.Offset;
  if Prop^.Direct then
    case Prop^.Kind of
      pkInt32: Writer.Int(PLongint(Address)^);
      pkInt64: Writer.Int(PInt64(Address)^);
      pkText: Writer.Text(PAnsiString(Address)^);
      pkDouble: Writer.Float(PDouble(Address)^);
      pkMoney: Writer.Money(PInt64(Address)^);
      pkDate: Writer.DateOnly(PDouble(Address)^);
      pkDateTime: Writer.Date(PDouble(Address)^);
      pkBool: if OrdAt(Address, Prop^.Size) <> 0 then Writer.Raw('true', 4) else Writer.Raw('false', 5);
      pkEnum: Writer.Text(Prop^.Names[OrdAt(Address, Prop^.Size)]);
      pkJson: Writer.Obj(TObject(PPointer(Address)^), Depth + 1);
    else
      WriteAccessor(Writer, Instance, Prop^.Info);
    end
  else
    WriteAccessor(Writer, Instance, Prop^.Info);
end;

function TModelBase.WriteJson(var Writer: TJsonWriter; Depth: Integer): Boolean;
var
  I: Integer;
  Prop: PModelProp;
  First: Boolean;
  Relation: TRelationDef;
  Items: TStringArray;

  procedure Name(const Prefix: string);
  begin
    if First then First := False else Writer.Ch(',');
    Writer.Add(Prefix);
  end;

begin
  Result := True;
  First := True;
  Info;
  Writer.Ch('{');
  for I := 0 to High(FInfo.Props) do
  begin
    Prop := @FInfo.Props[I];
    if FMore = nil then
    begin
      if Prop^.Hidden then Continue;
    end
    else if not VisibleName(Prop^.Col, Prop^.Hidden) then Continue;
    if (Prop^.IsExtra or FExists) and ((FOrig = nil) or (FOrig[I].State = osNone)) then Continue; { not in the Select }
    Name(Prop^.Prefix);
    if IsNullAt(I) then Writer.Null else WritePropJson(Writer, Self, Prop, Depth);
  end;
  if FMore <> nil then
    for I := 0 to High(FMore^.Extras) do
      if VisibleName(FMore^.Extras[I].Name, False) then
      begin
        Name(JsonString(FMore^.Extras[I].Name) + ':');
        WriteValue(Writer, FMore^.Extras[I].Value, FMore^.Extras[I].IsBool);
      end;
  if FInfo.Accessors <> nil then
  begin
    Items := nil;
    if FMore <> nil then Items := FMore^.Append;
    for I := 0 to High(FInfo.Accessors) do
      if (FInfo.Accessors[I].Append or ((Items <> nil) and ListHas(Items, SnakeCase(FInfo.Accessors[I].Name)))) and
         VisibleName(SnakeCase(FInfo.Accessors[I].Name), FInfo.Accessors[I].Hidden) then
      begin
        Name(FInfo.Accessors[I].Prefix);
        if FInfo.Accessors[I].Info^.PropType^.Kind = tkClass then Writer.Obj(GetObjectProp(Self, FInfo.Accessors[I].Info), Depth + 1)
        else WriteValue(Writer, AccessorValue(Self, FInfo.Accessors[I].Info), False);
      end;
  end;
  { in a cycle (customer -> orders -> customer) only the attributes are output }
  if (FLoaded <> 0) and not FWriting then
  begin
    FWriting := True;
    try
      for Relation in FInfo.Relations do
        if IsLoaded(Relation) and VisibleName(Relation.FSnake, Relation.FHidden) then
        begin
          Name(Relation.FPrefix);
          Writer.Obj(GetRelated(Relation), Depth + 1);
        end;
    finally
      FWriting := False;
    end;
  end;
  if (FMore <> nil) and (FMore^.Pivot <> nil) and VisibleName(FMore^.PivotName, False) then
  begin
    Name(JsonString(FMore^.PivotName) + ':');
    Writer.Obj(FMore^.Pivot, Depth + 1);
  end;
  Writer.Ch('}');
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
