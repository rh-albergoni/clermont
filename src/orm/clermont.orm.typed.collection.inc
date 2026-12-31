{ TCollection<T> and TLazy<T>. Part of Clermont.Orm }

{ ---------- TCollection<T> ---------- }

function TCollection.TEnum.MoveNext: Boolean;
begin
  Inc(Index);
  Result := Index < List.Count;
end;

function TCollection.TEnum.GetCurrent: T;
begin
  Result := T(List.Items[Index]);
end;

function TCollection.TGroups.At(Index: Integer): TCollection;
begin
  Result := TCollection(FItems[Index]);
end;

function TCollection.TGroups.Get(const Key: TDbValue): TCollection;
var
  Position: Integer;
begin
  Position := IndexOf(Key);
  if Position < 0 then Result := nil else Result := TCollection(FItems[Position]);
end;

function TCollection.TKeyed.At(Index: Integer): T;
begin
  Result := T(FItems[Index]);
end;

function TCollection.TKeyed.Get(const Key: TDbValue): T;
var
  Position: Integer;
begin
  Position := IndexOf(Key);
  if Position < 0 then Result := nil else Result := T(FItems[Position]);
end;

class function TCollection.DefaultClass: TModelClass;
begin
  Result := TModelClass(Pointer(T));
end;

function TCollection.At(Index: Integer): T;
begin
  Result := T(GetItem(Index));
end;

function TCollection.GetEnumerator: TEnum;
begin
  Result.List := Self;
  Result.Index := -1;
end;

function TCollection.First: T;
begin
  if Count = 0 then Result := nil else Result := T(GetItem(0));
end;

function TCollection.Last: T;
begin
  if Count = 0 then Result := nil else Result := T(GetItem(Count - 1));
end;

function TCollection.Find(const Key: TDbValue): T;
var
  I: Integer;
begin
  for I := 0 to Count - 1 do
    if Model(I).KeyValue.AsText = Key.AsText then Exit(T(GetItem(I)));
  Result := nil;
end;

function TCollection.FindOrFail(const Key: TDbValue): T;
begin
  Result := Find(Key);
  if Result = nil then raise EModelNotFound.Create(404, 'Record not found');
end;

function TCollection.FirstWhere(const Col: string; const Value: TDbValue): T;
begin
  Result := Where(Col, Value).First;
end;

function TCollection.Push(Item: T): TCollection;
begin
  Add(Item);
  Result := Self;
end;

function TCollection.First(Test: TTest): T;
var
  I: Integer;
begin
  for I := 0 to Count - 1 do
    if Test(T(GetItem(I))) then Exit(T(GetItem(I)));
  Result := nil;
end;

function TCollection.Filter(Test: TTest): TCollection;
var
  I: Integer;
begin
  Result := TCollection(NewLike);
  for I := 0 to Count - 1 do
    if Test(T(GetItem(I))) then Result.Add(GetItem(I));
end;

function TCollection.Reject(Test: TTest): TCollection;
var
  I: Integer;
begin
  Result := TCollection(NewLike);
  for I := 0 to Count - 1 do
    if not Test(T(GetItem(I))) then Result.Add(GetItem(I));
end;

function TCollection.First(Test: TTestMethod): T;
var
  I: Integer;
begin
  for I := 0 to Count - 1 do
    if Test(T(GetItem(I))) then Exit(T(GetItem(I)));
  Result := nil;
end;

function TCollection.Filter(Test: TTestMethod): TCollection;
var
  I: Integer;
begin
  Result := TCollection(NewLike);
  for I := 0 to Count - 1 do
    if Test(T(GetItem(I))) then Result.Add(GetItem(I));
end;

function TCollection.Reject(Test: TTestMethod): TCollection;
var
  I: Integer;
begin
  Result := TCollection(NewLike);
  for I := 0 to Count - 1 do
    if not Test(T(GetItem(I))) then Result.Add(GetItem(I));
end;

function TCollection.Each(Visit: TVisit): TCollection;
var
  I: Integer;
begin
  for I := 0 to Count - 1 do Visit(T(GetItem(I)));
  Result := Self;
end;

function TCollection.Each(Visit: TVisitMethod): TCollection;
var
  I: Integer;
begin
  for I := 0 to Count - 1 do Visit(T(GetItem(I)));
  Result := Self;
end;

function TCollection.Map(Func: TMapFunc): TDbValues;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Count);
  for I := 0 to Count - 1 do Result[I] := Func(T(GetItem(I)));
end;

function TCollection.Map(Func: TMapMethod): TDbValues;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Count);
  for I := 0 to Count - 1 do Result[I] := Func(T(GetItem(I)));
end;

function TCollection.Map(Func: TJsonFunc): TJson;
var
  I: Integer;
begin
  Result := TJson.New(jkArray);
  for I := 0 to Count - 1 do Result.Add('', Func(T(GetItem(I))));
end;

function TCollection.Map(Func: TJsonMethod): TJson;
var
  I: Integer;
begin
  Result := TJson.New(jkArray);
  for I := 0 to Count - 1 do Result.Add('', Func(T(GetItem(I))));
end;

function TCollection.Where(const Col: string; const Value: TDbValue): TCollection;
begin
  Result := TCollection(NewLike);
  DoWhere(Result, Col, '=', Value);
end;

function TCollection.Where(const Col, Op: string; const Value: TDbValue): TCollection;
begin
  Result := TCollection(NewLike);
  DoWhere(Result, Col, Op, Value);
end;

function TCollection.WhereIn(const Col: string; const Values: array of TDbValue): TCollection;
begin
  Result := TCollection(NewLike);
  DoWhereIn(Result, Col, Values, False);
end;

function TCollection.WhereNotIn(const Col: string; const Values: array of TDbValue): TCollection;
begin
  Result := TCollection(NewLike);
  DoWhereIn(Result, Col, Values, True);
end;

function TCollection.WhereNull(const Col: string): TCollection;
begin
  Result := TCollection(NewLike);
  DoWhere(Result, Col, '=', DbNull);
end;

function TCollection.WhereNotNull(const Col: string): TCollection;
begin
  Result := TCollection(NewLike);
  DoWhere(Result, Col, '<>', DbNull);
end;

function TCollection.SortBy(const Col: string): TCollection;
begin
  Result := TCollection(NewLike);
  DoCopy(Result, False);
  Result.DoSort(Col, False);
end;

function TCollection.SortByDesc(const Col: string): TCollection;
begin
  Result := TCollection(NewLike);
  DoCopy(Result, False);
  Result.DoSort(Col, True);
end;

function TCollection.Unique(const Col: string): TCollection;
begin
  Result := TCollection(NewLike);
  DoUnique(Result, Col);
end;

function TCollection.Take(Value: Integer): TCollection;
begin
  Result := TCollection(NewLike);
  if Value < 0 then DoSlice(Result, Value, -Value) else DoSlice(Result, 0, Value);
end;

function TCollection.Skip(Value: Integer): TCollection;
begin
  Result := TCollection(NewLike);
  DoSlice(Result, Value, Count);
end;

function TCollection.Slice(From, Value: Integer): TCollection;
begin
  Result := TCollection(NewLike);
  DoSlice(Result, From, Value);
end;

function TCollection.Reverse: TCollection;
begin
  Result := TCollection(NewLike);
  DoCopy(Result, True);
end;

function TCollection.Merge(Other: TCollection): TCollection;
begin
  Result := TCollection(NewLike);
  DoKeys(Result, Other.ModelKeys, True);
  Other.DoCopy(Result, False);
end;

function TCollection.Diff(Other: TCollection): TCollection;
begin
  Result := TCollection(NewLike);
  DoDiff(Result, Other, True);
end;

function TCollection.Intersect(Other: TCollection): TCollection;
begin
  Result := TCollection(NewLike);
  DoDiff(Result, Other, False);
end;

function TCollection.Only(const Keys: array of TDbValue): TCollection;
begin
  Result := TCollection(NewLike);
  DoKeys(Result, Keys, False);
end;

function TCollection.Except_(const Keys: array of TDbValue): TCollection;
begin
  Result := TCollection(NewLike);
  DoKeys(Result, Keys, True);
end;

function TCollection.Fresh: TCollection;
begin
  Result := TCollection(NewLike);
  DoFresh(Result);
end;

function TCollection.GroupBy(const Col: string): TGroups;
begin
  Result := TGroups.Create;
  DoGroup(Result, Col, False);
end;

function TCollection.KeyBy(const Col: string): TKeyed;
begin
  Result := TKeyed.Create;
  DoGroup(Result, Col, True);
end;

function TCollection.Chunk(Size: Integer): TChunks;
var
  Value: Integer;
begin
  Result := nil;
  if Size < 1 then raise EModel.Create('Chunk size must be greater than zero');
  Value := 0;
  while Value < Count do
  begin
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)] := Slice(Value, Size);
    Inc(Value, Size);
  end;
end;

function TCollection.Load(const Relation: string): TCollection;
begin
  DoLoad([Relation], nil, False);
  Result := Self;
end;

function TCollection.Load(const Relations: array of string): TCollection;
begin
  DoLoad(Relations, nil, False);
  Result := Self;
end;

function TCollection.Load(const Relation: string; Constraint: TModelQuery): TCollection;
begin
  DoLoad([Relation], Constraint, False);
  Result := Self;
end;

function TCollection.LoadMissing(const Relation: string): TCollection;
begin
  DoLoad([Relation], nil, True);
  Result := Self;
end;

function TCollection.LoadMissing(const Relations: array of string): TCollection;
begin
  DoLoad(Relations, nil, True);
  Result := Self;
end;

function TCollection.LoadCount(const Relation: string; Constraint: TModelQuery): TCollection;
begin
  DoLoadAggregate(Relation, '*', 'count', Constraint);
  Result := Self;
end;

function TCollection.LoadSum(const Relation, Col: string; Constraint: TModelQuery): TCollection;
begin
  DoLoadAggregate(Relation, Col, 'sum', Constraint);
  Result := Self;
end;

function TCollection.LoadAvg(const Relation, Col: string; Constraint: TModelQuery): TCollection;
begin
  DoLoadAggregate(Relation, Col, 'avg', Constraint);
  Result := Self;
end;

function TCollection.LoadMin(const Relation, Col: string; Constraint: TModelQuery): TCollection;
begin
  DoLoadAggregate(Relation, Col, 'min', Constraint);
  Result := Self;
end;

function TCollection.LoadMax(const Relation, Col: string; Constraint: TModelQuery): TCollection;
begin
  DoLoadAggregate(Relation, Col, 'max', Constraint);
  Result := Self;
end;

function TCollection.LoadExists(const Relation: string; Constraint: TModelQuery): TCollection;
begin
  DoLoadAggregate(Relation, '*', 'exists', Constraint);
  Result := Self;
end;

function TCollection.MakeHidden(const Names: array of string): TCollection;
begin
  DoVisibility(Names, 0);
  Result := Self;
end;

function TCollection.MakeVisible(const Names: array of string): TCollection;
begin
  DoVisibility(Names, 1);
  Result := Self;
end;

function TCollection.Append(const Names: array of string): TCollection;
begin
  DoVisibility(Names, 3);
  Result := Self;
end;

function TModel.Load(const Relation: string): T;
begin
  DoLoad([Relation], nil, False);
  Result := T(Pointer(Self));
end;

function TModel.Load(const Relations: array of string): T;
begin
  DoLoad(Relations, nil, False);
  Result := T(Pointer(Self));
end;

function TModel.Load(const Relation: string; Constraint: TModelQuery): T;
begin
  DoLoad([Relation], Constraint, False);
  Result := T(Pointer(Self));
end;

function TModel.LoadMissing(const Relation: string): T;
begin
  DoLoad([Relation], nil, True);
  Result := T(Pointer(Self));
end;

function TModel.LoadMissing(const Relations: array of string): T;
begin
  DoLoad(Relations, nil, True);
  Result := T(Pointer(Self));
end;

function TModel.LoadCount(const Relation: string; Constraint: TModelQuery): T;
begin
  DoLoadAggregate(Relation, '*', 'count', Constraint);
  Result := T(Pointer(Self));
end;

function TModel.LoadSum(const Relation, Col: string; Constraint: TModelQuery): T;
begin
  DoLoadAggregate(Relation, Col, 'sum', Constraint);
  Result := T(Pointer(Self));
end;

function TModel.LoadAvg(const Relation, Col: string; Constraint: TModelQuery): T;
begin
  DoLoadAggregate(Relation, Col, 'avg', Constraint);
  Result := T(Pointer(Self));
end;

function TModel.LoadMin(const Relation, Col: string; Constraint: TModelQuery): T;
begin
  DoLoadAggregate(Relation, Col, 'min', Constraint);
  Result := T(Pointer(Self));
end;

function TModel.LoadMax(const Relation, Col: string; Constraint: TModelQuery): T;
begin
  DoLoadAggregate(Relation, Col, 'max', Constraint);
  Result := T(Pointer(Self));
end;

function TModel.LoadExists(const Relation: string; Constraint: TModelQuery): T;
begin
  DoLoadAggregate(Relation, '*', 'exists', Constraint);
  Result := T(Pointer(Self));
end;

function TModel.MakeHidden(const Names: array of string): T;
begin
  DoVisibility(Names, 0);
  Result := T(Pointer(Self));
end;

function TModel.MakeVisible(const Names: array of string): T;
begin
  DoVisibility(Names, 1);
  Result := T(Pointer(Self));
end;

function TModel.Append(const Names: array of string): T;
begin
  DoVisibility(Names, 3);
  Result := T(Pointer(Self));
end;

function TPage.Items: TList;
begin
  Result := TList(ItemList);
end;

function TSimplePage.Items: TList;
begin
  Result := TList(ItemList);
end;

function TCursorPage.Items: TList;
begin
  Result := TList(ItemList);
end;

{ ---------- TLazy<T> ---------- }

constructor TLazyEnum.Create(AQuery: TModelQuery; AReader: TChunkReader);
begin
  FQuery := AQuery;
  FReader := AReader;
end;

destructor TLazyEnum.Destroy;
begin
  FReader.Free;
  inherited Destroy;
end;

function TLazyEnum.GetCurrent: T;
begin
  Result := T(FList[FIndex]);
end;

function TLazyEnum.MoveNext: Boolean;
begin
  Inc(FIndex);
  if (FList <> nil) and (FIndex < FList.Count) then Exit(True);
  FIndex := 0;
  Result := FQuery.ReadChunk(FReader, FList, nil);
end;

function TLazy.GetEnumerator: TEnum;
begin
  Result := TEnum.Create(Query, Query.EachReader(Size, Col, Desc, ById));
end;
