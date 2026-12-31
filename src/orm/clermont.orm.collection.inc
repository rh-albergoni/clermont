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

function TModelCollection.Model(I: Integer): TModelBase;
begin
  Result := TModelBase(GetItem(I));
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
  V: TDbValue;
begin
  Result := 0;
  for V in Pluck(Col) do Result := Result + V.AsFloat;
end;

function TModelCollection.SumMoney(const Col: string): Currency;
var
  V: TDbValue;
begin
  Result := 0;
  for V in Pluck(Col) do Result := Result + V.AsMoney;
end;

function TModelCollection.Avg(const Col: string): Double;
var
  V: TDbValue;
  N: Integer;
begin
  Result := 0;
  N := 0;
  for V in Pluck(Col) do
    if not V.IsNull then
    begin
      Result := Result + V.AsFloat;
      Inc(N);
    end;
  if N > 0 then Result := Result / N;
end;

function TModelCollection.Min(const Col: string): TDbValue;
var
  V: TDbValue;
begin
  Result := DbNull;
  for V in Pluck(Col) do
    if not V.IsNull and (Result.IsNull or (CompareDbValues(V, Result) < 0)) then Result := V;
end;

function TModelCollection.Max(const Col: string): TDbValue;
var
  V: TDbValue;
begin
  Result := DbNull;
  for V in Pluck(Col) do
    if not V.IsNull and (Result.IsNull or (CompareDbValues(V, Result) > 0)) then Result := V;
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

function TModelCollection.Contains(const Col: string; const V: TDbValue): Boolean;
var
  I: Integer;
begin
  for I := 0 to Count - 1 do
    if CompareDbValues(Model(I).GetAttribute(Col), V) = 0 then Exit(True);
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

procedure TModelCollection.DoWhere(Out_: TModelCollection; const Col, Op: string; const V: TDbValue);
var
  I, C: Integer;
  X: TDbValue;
  Hit: Boolean;
begin
  for I := 0 to Count - 1 do
  begin
    X := Model(I).GetAttribute(Col);
    C := CompareDbValues(X, V);
    case Op of
      '=': Hit := C = 0;
      '<>', '!=': Hit := C <> 0;
      '<': Hit := (C < 0) and not X.IsNull;
      '<=': Hit := (C <= 0) and not X.IsNull;
      '>': Hit := C > 0;
      '>=': Hit := C >= 0;
    else
      raise EModel.Create('Invalid collection operator: ' + Op);
    end;
    if Hit then Out_.Add(Model(I));
  end;
end;

procedure TModelCollection.DoWhereIn(Out_: TModelCollection; const Col: string; const V: array of TDbValue; Negate: Boolean);
var
  I, J: Integer;
  X: TDbValue;
  Hit: Boolean;
begin
  for I := 0 to Count - 1 do
  begin
    X := Model(I).GetAttribute(Col);
    Hit := False;
    for J := 0 to High(V) do Hit := Hit or (CompareDbValues(X, V[J]) = 0);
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
  A, B: array of TPair;
  I, J, K, W, L, M, R: Integer;
  C: Integer;
begin
  if Count < 2 then Exit;
  SetLength(A, Count);
  SetLength(B, Count);
  for I := 0 to Count - 1 do
  begin
    A[I].Obj := FItems[I];
    A[I].Value := Model(I).GetAttribute(Col);
  end;
  W := 1;
  while W < Count do
  begin
    L := 0;
    while L < Count do
    begin
      M := L + W;
      if M > Count then M := Count;
      R := L + 2 * W;
      if R > Count then R := Count;
      I := L;
      J := M;
      for K := L to R - 1 do
      begin
        if I >= M then C := 1
        else if J >= R then C := -1
        else
        begin
          C := CompareDbValues(A[I].Value, A[J].Value);
          if Desc then C := -C;
        end;
        if C <= 0 then
        begin
          B[K] := A[I];
          Inc(I);
        end
        else
        begin
          B[K] := A[J];
          Inc(J);
        end;
      end;
      Inc(L, 2 * W);
    end;
    A := Copy(B);
    W := W * 2;
  end;
  for I := 0 to High(A) do FItems[I] := A[I].Obj;
end;

procedure TModelCollection.DoUnique(Out_: TModelCollection; const Col: string);
var
  Map: TKeyMap;
  K: TKey;
  I, N: Integer;
begin
  Map.Init(Count, True);
  for I := 0 to Count - 1 do
  begin
    if Col = '' then K := KeyFrom(Model(I).KeyValue, True) else K := KeyFrom(Model(I).GetAttribute(Col), True);
    N := Map.Slot(K);
    if Map.Vals[N] <> nil then Continue;
    Map.Keys[N] := K;
    Map.Vals[N] := Model(I);
    Out_.Add(Model(I));
  end;
end;

procedure TModelCollection.DoSlice(Out_: TModelCollection; From, N: Integer);
var
  I: Integer;
begin
  if From < 0 then From := Count + From;
  if From < 0 then From := 0;
  for I := From to Count - 1 do
  begin
    if I - From >= N then Break;
    Out_.Add(Model(I));
  end;
end;

procedure TModelCollection.DoKeys(Out_: TModelCollection; const Keys: array of TDbValue; Negate: Boolean);
var
  I, N: Integer;
  Map: TKeyMap;
  K: TKey;
begin
  Map.Init(Length(Keys), True);
  for I := 0 to High(Keys) do
  begin
    K := KeyFrom(Keys[I], True);
    N := Map.Slot(K);
    Map.Keys[N] := K;
    Map.Vals[N] := Self; { only marks the slot }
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
  I, N, At: Integer;
  V: TDbValue;
  K: TKey;
  Seen: TKeyMap;
begin
  Seen.Init(Count, True);
  for I := 0 to Count - 1 do
  begin
    V := Model(I).GetAttribute(Col);
    K := KeyFrom(V, True);
    At := Seen.Slot(K);
    { stores position + 1 in place of the object }
    if Seen.Vals[At] = nil then
    begin
      Seen.Keys[At] := K;
      Seen.Vals[At] := TObject(PtrUInt(Map.Append(V) + 1));
    end;
    N := PtrUInt(Seen.Vals[At]) - 1;
    if Single_ then Map.FItems[N] := Model(I)
    else
    begin
      if Map.FItems[N] = nil then Map.FItems[N] := NewLike;
      TModelCollection(Map.FItems[N]).Add(Model(I));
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
  L: TModelCollection;
  Map: TKeyMap;
  K: TKey;
  I, N: Integer;
begin
  if Count = 0 then Exit;
  Again := ItemClass.UnguardedQuery;
  Again.DoWhereKeys(ModelKeys, False);
  L := NewLike;
  Again.FetchInto(L);
  Map.Init(L.Count, True);
  for I := 0 to L.Count - 1 do
  begin
    K := KeyFrom(L.Model(I).KeyValue, True);
    N := Map.Slot(K);
    Map.Keys[N] := K;
    Map.Vals[N] := L.Model(I);
  end;
  for I := 0 to Count - 1 do
  begin
    N := Map.Slot(KeyFrom(Model(I).KeyValue, True));
    if Map.Vals[N] <> nil then Out_.Add(Map.Vals[N]);
  end;
end;

{ ---------- TModelMap ---------- }

function TModelMap.IndexOf(const Key: TDbValue): Integer;
var
  T: string;
begin
  T := Key.AsText;
  for Result := 0 to High(FKeys) do
    if FKeys[Result].AsText = T then Exit;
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

function TModelMap.WriteJson(var W: TJsonWriter; Depth: Integer): Boolean;
var
  I: Integer;
begin
  Result := True;
  W.Ch('{');
  for I := 0 to High(FKeys) do
  begin
    if I > 0 then W.Ch(',');
    W.Text(FKeys[I].AsText);
    W.Ch(':');
    W.Obj(FItems[I], Depth + 1);
  end;
  W.Ch('}');
end;
