{ TModelCollection and TModelMap. Part of Clermont.Orm }

{ ---------- TModelCollection ---------- }

constructor TModelCollection.Create;
begin
  FItemClass := DefaultClass;
end;

class function TModelCollection.DefaultClass: TModelClass;
begin
  Result := nil;
end;

function TModelCollection.ItemClass: TModelClass;
begin
  Result := FItemClass;
  if (Result = nil) and (Count > 0) then Result := TModelClass(Items[0].ClassType);
end;

function TModelCollection.NewLike: TModelCollection;
begin
  Result := TModelCollectionClass(ClassType).Create;
  Result.FItemClass := FItemClass;
end;

function TModelCollection.Model(Index: Integer): TModelBase;
begin
  Result := TModelBase(GetItem(Index));
end;

procedure TModelCollection.DoLoad(const Relations: array of string; Constraint: TModelQuery; Missing: Boolean);
begin
  if Count > 0 then LoadAll(Self, InfoOf(ItemClass), Relations, Constraint, Missing);
end;

procedure TModelCollection.DoLoadAggregate(const Relation, Col, Fn: string; Constraint: TModelQuery);
begin
  if Count > 0 then LoadAggregateFor(Self, InfoOf(ItemClass), Relation, Col, Fn, Constraint);
end;

procedure TModelCollection.DoVisibility(const Names: array of string; Mode: Integer);
var
  I: Integer;
begin
  for I := 0 to Count - 1 do Model(I).DoVisibility(Names, Mode);
end;

function TModelCollection.IsEmpty: Boolean;
begin
  Result := Count = 0;
end;

function TModelCollection.IsNotEmpty: Boolean;
begin
  Result := Count > 0;
end;

function TModelCollection.ModelKeys: TDbValues;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Count);
  for I := 0 to Count - 1 do Result[I] := Model(I).KeyValue;
end;

function TModelCollection.Pluck(const Col: string): TDbValues;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Count);
  for I := 0 to Count - 1 do Result[I] := Model(I).GetAttribute(Col);
end;

function TModelCollection.Pluck(const Col, Key: string): TJson;
var
  I: Integer;
begin
  Result := TJson.New(jkObject);
  for I := 0 to Count - 1 do
    Result.Attach(Model(I).GetAttribute(Key).AsText, ValueToJson(Model(I).GetAttribute(Col)));
end;

function TModelCollection.Implode(const Col, Glue: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to Count - 1 do
  begin
    if I > 0 then Result := Result + Glue;
    Result := Result + Model(I).GetAttribute(Col).AsText;
  end;
end;

function TModelCollection.Sum(const Col: string): Double;
var
  Value: TDbValue;
begin
  Result := 0;
  for Value in Pluck(Col) do Result := Result + Value.AsFloat;
end;

function TModelCollection.SumMoney(const Col: string): Currency;
var
  Value: TDbValue;
begin
  Result := 0;
  for Value in Pluck(Col) do Result := Result + Value.AsMoney;
end;

function TModelCollection.Avg(const Col: string): Double;
var
  Value: TDbValue;
  Total: Integer;
begin
  Result := 0;
  Total := 0;
  for Value in Pluck(Col) do
    if not Value.IsNull then
    begin
      Result := Result + Value.AsFloat;
      Inc(Total);
    end;
  if Total > 0 then Result := Result / Total;
end;

function TModelCollection.Min(const Col: string): TDbValue;
var
  Value: TDbValue;
begin
  Result := DbNull;
  for Value in Pluck(Col) do
    if not Value.IsNull and (Result.IsNull or (CompareDbValues(Value, Result) < 0)) then Result := Value;
end;

function TModelCollection.Max(const Col: string): TDbValue;
var
  Value: TDbValue;
begin
  Result := DbNull;
  for Value in Pluck(Col) do
    if not Value.IsNull and (Result.IsNull or (CompareDbValues(Value, Result) > 0)) then Result := Value;
end;

function TModelCollection.Contains(Model_: TModelBase): Boolean;
var
  I: Integer;
begin
  for I := 0 to Count - 1 do
    if Model(I).IsSame(Model_) then Exit(True);
  Result := False;
end;

function TModelCollection.Contains(const Key: TDbValue): Boolean;
var
  I: Integer;
begin
  for I := 0 to Count - 1 do
    if Model(I).KeyValue.AsText = Key.AsText then Exit(True);
  Result := False;
end;

function TModelCollection.Contains(const Col: string; const Value: TDbValue): Boolean;
var
  I: Integer;
begin
  for I := 0 to Count - 1 do
    if CompareDbValues(Model(I).GetAttribute(Col), Value) = 0 then Exit(True);
  Result := False;
end;

function TModelCollection.ToJson: string;
begin
  Result := ObjectToJson(Self);
end;

function TModelCollection.ToArray: TJson;
begin
  Result := ParseJson(ObjectToJson(Self));
end;

procedure TModelCollection.DoWhere(Out_: TModelCollection; const Col, Op: string; const Value: TDbValue);
var
  I, Code: Integer;
  Attribute: TDbValue;
  Hit: Boolean;
begin
  for I := 0 to Count - 1 do
  begin
    Attribute := Model(I).GetAttribute(Col);
    Code := CompareDbValues(Attribute, Value);
    case Op of
      '=': Hit := Code = 0;
      '<>', '!=': Hit := Code <> 0;
      '<': Hit := (Code < 0) and not Attribute.IsNull;
      '<=': Hit := (Code <= 0) and not Attribute.IsNull;
      '>': Hit := Code > 0;
      '>=': Hit := Code >= 0;
    else
      raise EModel.Create('Invalid collection operator: ' + Op);
    end;
    if Hit then Out_.Add(Model(I));
  end;
end;

procedure TModelCollection.DoWhereIn(Out_: TModelCollection; const Col: string; const Values: array of TDbValue; Negate: Boolean);
var
  I, J: Integer;
  Attribute: TDbValue;
  Hit: Boolean;
begin
  for I := 0 to Count - 1 do
  begin
    Attribute := Model(I).GetAttribute(Col);
    Hit := False;
    for J := 0 to High(Values) do Hit := Hit or (CompareDbValues(Attribute, Values[J]) = 0);
    if Hit <> Negate then Out_.Add(Model(I));
  end;
end;

{ merge sort: stable, and does not reread the attribute on every comparison }
procedure TModelCollection.DoSort(const Col: string; Desc: Boolean);
type
  TPair = record
    Value: TDbValue;
    Obj: TObject;
  end;
var
  Left, Right: array of TPair;
  I, Index, K, Width, Size, Total, Remainder: Integer;
  Code: Integer;
begin
  if Count < 2 then Exit;
  SetLength(Left, Count);
  SetLength(Right, Count);
  for I := 0 to Count - 1 do
  begin
    Left[I].Obj := FItems[I];
    Left[I].Value := Model(I).GetAttribute(Col);
  end;
  Width := 1;
  while Width < Count do
  begin
    Size := 0;
    while Size < Count do
    begin
      Total := Size + Width;
      if Total > Count then Total := Count;
      Remainder := Size + 2 * Width;
      if Remainder > Count then Remainder := Count;
      I := Size;
      Index := Total;
      for K := Size to Remainder - 1 do
      begin
        if I >= Total then Code := 1
        else if Index >= Remainder then Code := -1
        else
        begin
          Code := CompareDbValues(Left[I].Value, Left[Index].Value);
          if Desc then Code := -Code;
        end;
        if Code <= 0 then
        begin
          Right[K] := Left[I];
          Inc(I);
        end
        else
        begin
          Right[K] := Left[Index];
          Inc(Index);
        end;
      end;
      Inc(Size, 2 * Width);
    end;
    Left := Copy(Right);
    Width := Width * 2;
  end;
  for I := 0 to High(Left) do FItems[I] := Left[I].Obj;
end;

procedure TModelCollection.DoUnique(Out_: TModelCollection; const Col: string);
var
  Map: TKeyMap;
  Key: TKey;
  I, Slot: Integer;
begin
  Map.Init(Count, True);
  for I := 0 to Count - 1 do
  begin
    if Col = '' then Key := KeyFrom(Model(I).KeyValue, True) else Key := KeyFrom(Model(I).GetAttribute(Col), True);
    Slot := Map.Slot(Key);
    if Map.Vals[Slot] <> nil then Continue;
    Map.Keys[Slot] := Key;
    Map.Vals[Slot] := Model(I);
    Out_.Add(Model(I));
  end;
end;

procedure TModelCollection.DoSlice(Out_: TModelCollection; From, Value: Integer);
var
  I: Integer;
begin
  if From < 0 then From := Count + From;
  if From < 0 then From := 0;
  for I := From to Count - 1 do
  begin
    if I - From >= Value then Break;
    Out_.Add(Model(I));
  end;
end;

procedure TModelCollection.DoKeys(Out_: TModelCollection; const Keys: array of TDbValue; Negate: Boolean);
var
  I, Slot: Integer;
  Map: TKeyMap;
  Key: TKey;
begin
  Map.Init(Length(Keys), True);
  for I := 0 to High(Keys) do
  begin
    Key := KeyFrom(Keys[I], True);
    Slot := Map.Slot(Key);
    Map.Keys[Slot] := Key;
    Map.Vals[Slot] := Self; { only marks the slot }
  end;
  for I := 0 to Count - 1 do
    if (Map.Vals[Map.Slot(KeyFrom(Model(I).KeyValue, True))] <> nil) <> Negate then Out_.Add(Model(I));
end;

procedure TModelCollection.DoDiff(Out_, Other: TModelCollection; Negate: Boolean);
begin
  DoKeys(Out_, Other.ModelKeys, Negate);
end;

procedure TModelCollection.DoCopy(Out_: TModelCollection; Reverse_: Boolean);
var
  I: Integer;
begin
  if Reverse_ then
    for I := Count - 1 downto 0 do Out_.Add(Model(I))
  else
    for I := 0 to Count - 1 do Out_.Add(Model(I));
end;

procedure TModelCollection.DoGroup(Map: TModelMap; const Col: string; Single_: Boolean);
var
  I, Value, At: Integer;
  Attribute: TDbValue;
  Key: TKey;
  Seen: TKeyMap;
begin
  Seen.Init(Count, True);
  for I := 0 to Count - 1 do
  begin
    Attribute := Model(I).GetAttribute(Col);
    Key := KeyFrom(Attribute, True);
    At := Seen.Slot(Key);
    { stores position + 1 in place of the object }
    if Seen.Vals[At] = nil then
    begin
      Seen.Keys[At] := Key;
      Seen.Vals[At] := TObject(PtrUInt(Map.Append(Attribute) + 1));
    end;
    Value := PtrUInt(Seen.Vals[At]) - 1;
    if Single_ then Map.FItems[Value] := Model(I)
    else
    begin
      if Map.FItems[Value] = nil then Map.FItems[Value] := NewLike;
      TModelCollection(Map.FItems[Value]).Add(Model(I));
    end;
  end;
end;

function TModelCollection.ToQuery: TModelQuery;
begin
  if Count = 0 then raise EModel.Create('ToQuery on an empty collection');
  Result := TModelQuery.CreateFor(ItemClass);
  Result.DoWhereKeys(ModelKeys, False);
end;

procedure TModelCollection.DoFresh(Out_: TModelCollection);
var
  Again: TModelQuery;
  Collection: TModelCollection;
  Map: TKeyMap;
  Key: TKey;
  I, Slot: Integer;
begin
  if Count = 0 then Exit;
  Again := ItemClass.UnguardedQuery;
  Again.DoWhereKeys(ModelKeys, False);
  Collection := NewLike;
  Again.FetchInto(Collection);
  Map.Init(Collection.Count, True);
  for I := 0 to Collection.Count - 1 do
  begin
    Key := KeyFrom(Collection.Model(I).KeyValue, True);
    Slot := Map.Slot(Key);
    Map.Keys[Slot] := Key;
    Map.Vals[Slot] := Collection.Model(I);
  end;
  for I := 0 to Count - 1 do
  begin
    Slot := Map.Slot(KeyFrom(Model(I).KeyValue, True));
    if Map.Vals[Slot] <> nil then Out_.Add(Map.Vals[Slot]);
  end;
end;

{ ---------- TModelMap ---------- }

function TModelMap.IndexOf(const Key: TDbValue): Integer;
var
  Text: string;
begin
  Text := Key.AsText;
  for Result := 0 to High(FKeys) do
    if FKeys[Result].AsText = Text then Exit;
  Result := -1;
end;

function TModelMap.Append(const Key: TDbValue): Integer;
begin
  Result := Length(FKeys);
  SetLength(FKeys, Result + 1);
  SetLength(FItems, Result + 1);
  FKeys[Result] := Key;
end;

function TModelMap.Count: Integer;
begin
  Result := Length(FKeys);
end;

function TModelMap.Has(const Key: TDbValue): Boolean;
begin
  Result := IndexOf(Key) >= 0;
end;

function TModelMap.WriteJson(var Writer: TJsonWriter; Depth: Integer): Boolean;
var
  I: Integer;
begin
  Result := True;
  Writer.Ch('{');
  for I := 0 to High(FKeys) do
  begin
    if I > 0 then Writer.Ch(',');
    Writer.Text(FKeys[I].AsText);
    Writer.Ch(':');
    Writer.Obj(FItems[I], Depth + 1);
  end;
  Writer.Ch('}');
end;
