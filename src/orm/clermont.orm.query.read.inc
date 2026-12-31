{ TModelQuery: reading and pagination. Part of Clermont.Orm }

{ ---- reading ---- }

procedure Hydrate(Query: TModelQuery; List: TManagedList);
var
  Sink: TModelSink;
  I, From: Integer;
begin
  From := List.Count;
  Sink := TModelSink.Create;
  try
    Sink.Info := Query.FInfo;
    Sink.List := List;
    Sink.Bools := Query.FBools;
    Sink.Rel := Query.FRel;
    Query.Run(Sink);
  finally
    Sink.Free;
  end;
  if List.Count = From then Exit;
  if NoLazyLoading and (List.Count - From > 1) then
    for I := From to List.Count - 1 do TModelBase(List[I]).FFromList := True;
  if Query.FInfo.FHasRetrieved or (Query.FInfo.FObservers <> nil) or (ModelEventHook <> nil) then
    for I := From to List.Count - 1 do TModelBase(List[I]).Fire(evRetrieved);
end;

procedure TModelQuery.RunIncludes(List: TManagedList; From: Integer);
var
  Part: TManagedList;
  I, Depth, Deepest, N: Integer;
  C: Char;
begin
  if (FIncludes = nil) or (List.Count = From) then Exit;
  Part := List;
  if From > 0 then
  begin
    Part := TManagedList.Create;
    for I := From to List.Count - 1 do Part.Add(List[I]);
  end;
  { short paths first: 'orders' with a constraint must come before 'orders.items' }
  Deepest := 0;
  Depth := 0;
  while Depth <= Deepest do
  begin
    for I := 0 to High(FIncludes) do
    begin
      N := 0;
      for C in FIncludes[I].Path do
        if C = '.' then Inc(N);
      if N > Deepest then Deepest := N;
      if N = Depth then LoadPath(Part, FInfo, FIncludes[I], False);
    end;
    Inc(Depth);
  end;
end;

procedure TModelQuery.FetchInto(List: TManagedList);
var
  Saved: string;
  From: Integer;
begin
  From := List.Count;
  Saved := S.Cols;
  try
    if FCrossed then AddPivotCols(FRel);
    Hydrate(Self, List);
  finally
    S.Cols := Saved;
  end;
  RunIncludes(List, From);
end;

{ the related records of several parents. With Limit/Offset, the limit applies to each parent }
procedure TModelQuery.FetchMatching(const Match: string; const Keys: TDbValues; List: TManagedList);
var
  Page: TModelQuery;
  P: TDbValues;
  Order: string;
  From: Integer;
begin
  From := List.Count;
  ApplyScopes;
  DoWhereInExpr('AND', Match, Keys, False);
  { with no order set, by key: stable lists }
  if (S.Order = '') and (FInfo.FKey >= 0) then
    DoOrderRaw(MarkTable + '.' + FInfo.Props[FInfo.FKey].Quoted, []);
  if (S.Limit < 0) and (S.Offset = 0) then
  begin
    Hydrate(Self, List);
    RunIncludes(List, From);
    Exit;
  end;
  Order := S.Order;
  if S.Cols = '' then S.Cols := DefaultCols;
  S.Cols := S.Cols + ', ROW_NUMBER() OVER (PARTITION BY ' + Match + ' ORDER BY ' + Order + ') AS ' + FDb.Dialect.Quote(RowCol);
  AddParams(S.ColsP, S.OrderP);
  Page := TModelQuery.CreateFor(FInfo.Cls);
  Page.FTrashed := tmWith; { already filtered inside }
  Page.FNoScopes := True;
  Page.FBools := FBools;
  Page.FRel := FRel;
  Page.S.Cols := '*';
  Page.Cond('AND', FDb.Dialect.Quote(RowCol) + ' > ' + IntToStr(S.Offset));
  if S.Limit >= 0 then Page.Cond('AND', FDb.Dialect.Quote(RowCol) + ' <= ' + IntToStr(S.Offset + S.Limit));
  Page.DoOrderRaw(FDb.Dialect.Quote(RowCol), []);
  S.Order := '';
  S.OrderP := nil;
  S.Limit := -1;
  S.Offset := 0;
  Page.S.QTable := '(' + Page.Embed(Self, P) + ')';
  Page.S.QAlias := FDb.Dialect.Quote('fw_page');
  Page.S.FromP := P;
  Hydrate(Page, List);
  RunIncludes(List, From);
end;

function TModelQuery.FetchFirst(MustExist: Boolean): TModelBase;
var
  L: TManagedList;
  Old: Int64;
begin
  Old := S.Limit;
  S.Limit := 1;
  L := TManagedList.Create;
  try
    FetchInto(L);
  finally
    S.Limit := Old;
  end;
  Result := nil;
  if L.Count > 0 then Result := TModelBase(L[0])
  else if MustExist then NoRows;
end;

function TModelQuery.FetchKey(const Key: TDbValue; MustExist: Boolean): TModelBase;
var
  Sink: TModelSink;
  L: TManagedList;
  One_: TModelQuery;
begin
  { common case: find by key and nothing else, with the SQL already built }
  if (S.Where = '') and (S.Joins = '') and (S.Cols = '') and (S.Lock = 0) and (S.Group = '') and (S.Unions = '') and
     (FTrashed = tmWithout) and (FIncludes = nil) and (FInfo.FScopes = nil) and not Key.IsNull and (Key.Kind <> dkRaw) and
     (FInfo.FKey >= 0) and (FRel = nil) and (S.Offset = 0) and (S.QAlias = '') then
  begin
    L := TManagedList.Create;
    Sink := TModelSink.Create;
    try
      Sink.Info := FInfo;
      Sink.List := L;
      FDb.Fetch(FInfo.FFindSql, [Key], Sink);
    finally
      Sink.Free;
    end;
    Result := nil;
    if L.Count > 0 then
    begin
      Result := TModelBase(L[0]);
      if FInfo.FHasRetrieved or (FInfo.FObservers <> nil) or (ModelEventHook <> nil) then
        Result.Fire(evRetrieved);
    end
    else if MustExist then NoRows;
    Exit;
  end;
  One_ := TModelQuery(CloneCore);
  One_.Enclose;
  One_.DoWhereKey(Key);
  Result := One_.FetchFirst(MustExist);
end;

function TModelQuery.FetchSole: TModelBase;
var
  L: TManagedList;
  Old: Int64;
begin
  Old := S.Limit;
  S.Limit := 2;
  L := TManagedList.Create;
  try
    FetchInto(L);
  finally
    S.Limit := Old;
  end;
  if L.Count = 0 then NoRows;
  if L.Count > 1 then raise EMultipleRecordsFound.Create('More than one record found');
  Result := TModelBase(L[0]);
end;

function PageSize(M: TModelInfo; N: Integer): Integer;
begin
  if N > 0 then Result := N else Result := M.FPerPage;
end;

{ with no order set, pages could repeat records }
procedure TModelQuery.StableOrder;
begin
  if (S.Order = '') and (FInfo.FKey >= 0) and (S.Group = '') and (S.Unions = '') and not S.Distinct then DoOrder(KeyCol, False);
end;

function TModelQuery.MakePage(PerPage: Integer; Page: Int64; List: TManagedList; out Total: Int64): Int64;
var
  Rows: TModelQuery;
begin
  Result := Page;
  if Result < 1 then Result := 1;
  Rows := TModelQuery(CloneCore);
  Rows.ApplyScopes;
  Total := Rows.Count;
  if Total = 0 then Exit;
  Rows.StableOrder;
  Rows.DoForPage(Result, PageSize(FInfo, PerPage));
  Rows.FetchInto(List);
end;

function TModelQuery.MakeSimple(PerPage: Integer; Page: Int64; List: TManagedList): Boolean;
var
  Rows: TModelQuery;
begin
  PerPage := PageSize(FInfo, PerPage);
  Rows := TModelQuery(CloneCore);
  Rows.ApplyScopes;
  Rows.StableOrder;
  Rows.DoForPage(Page, PerPage);
  Rows.S.Limit := PerPage + 1; { one extra just to know whether there is another page }
  Rows.FetchInto(List);
  Result := List.Count > PerPage;
  if Result then List.Truncate(PerPage);
end;

procedure TModelQuery.MakeCursor(PerPage: Integer; const Cursor: string; List: TManagedList; out Prev, Next: string);
var
  Rows: TModelQuery;
  C: TCursor;
  Names: TStringArray;
  I: Integer;
  More_: Boolean;

  function Encode(Item: TModelBase; ToNext: Boolean): string;
  var
    V: TDbValues;
    K: Integer;
    N: string;
  begin
    SetLength(V, Length(Names));
    for K := 0 to High(Names) do
    begin
      N := Names[K];
      if (FRel <> nil) and (Item.Pivot <> nil) and (Pos(FRel.FTable + '.', N) = 1) then
        V[K] := Item.Pivot[Copy(N, Length(FRel.FTable) + 2, MaxInt)]
      else
        V[K] := Item.GetAttribute(Copy(N, LastDelimiter('.', N) + 1, MaxInt));
    end;
    Result := EncodeCursor(Names, V, ToNext);
  end;

begin
  PerPage := PageSize(FInfo, PerPage);
  Rows := TModelQuery(CloneCore);
  Rows.ApplyScopes;
  SetLength(Names, Rows.OrderedCols);
  for I := 0 to High(Names) do Names[I] := Rows.S.OrderCols[I].Col;
  C := DecodeCursor(Cursor);
  for I := 0 to High(Names) do
    if (C.Values <> nil) and (C.Values.Find(Names[I]) = nil) then C.Values := nil;
  if C.Values <> nil then Rows.CursorWhere(C) else C.PointsToNext := True;
  Rows.S.Limit := PerPage + 1;
  Rows.FetchInto(List);
  More_ := List.Count > PerPage;
  if More_ then List.Truncate(PerPage);
  if not C.PointsToNext then List.Reverse;
  Prev := '';
  Next := '';
  if List.Count = 0 then Exit;
  if (C.Values <> nil) and (C.PointsToNext or More_) then Prev := Encode(TModelBase(List[0]), False);
  if More_ or not C.PointsToNext then Next := Encode(TModelBase(List[List.Count - 1]), True);
end;

function TModelQuery.EachReader(Size: Integer; const Col: string; Desc, ById: Boolean): TChunkReader;
begin
  if Col <> '' then Result := TChunkReader.Create(Self, Size, Col, Desc)
  else if ById or (S.Order = '') then Result := TChunkReader.Create(Self, Size, KeyCol, Desc)
  else Result := TChunkReader.Create(Self, Size, '', False);
end;

{ False = finished. The caller creates List after Next: that is why it comes ready from the batch scope }
function TModelQuery.ReadChunk(Reader: TChunkReader; var List: TManagedList; ListClass: TModelCollectionClass): Boolean;
var
  Part: TQueryCore;
  Last: TDbValue;
begin
  List := nil;
  Part := Reader.Next;
  if Part = nil then Exit(False);
  if ListClass = nil then List := TManagedList.Create
  else
  begin
    List := ListClass.Create;
    TModelCollection(List).FItemClass := FInfo.Cls;
  end;
  TModelQuery(Part).FetchInto(List);
  Last := DbNull;
  if (List.Count > 0) and (Reader.Column <> '') then
    Last := TModelBase(List[List.Count - 1]).GetAttribute(Copy(Reader.Column, LastDelimiter('.', Reader.Column) + 1, MaxInt));
  Reader.Fetched(List.Count, Last);
  Result := List.Count > 0;
end;

function TModelQuery.ToJson: string;
var
  Sink: TModelTextSink;
  L: TModelCollection;
  A: TAccessor;
  Objects: Boolean;
begin
  { relations, accessors, encryption and events need the objects }
  Objects := (FIncludes <> nil) or FCrossed or FInfo.FEncrypted or FInfo.FNeedsObject;
  for A in FInfo.Accessors do Objects := Objects or A.Append;
  if Objects then
  begin
    L := TModelCollection.Create;
    L.FItemClass := FInfo.Cls;
    FetchInto(L);
    Exit(ObjectToJson(L));
  end;
  Sink := TModelTextSink.Create;
  try
    Sink.Info := FInfo;
    Sink.Bools := FBools;
    SetLength(Sink.Writer.Buf, 8192);
    Sink.Writer.Ch('[');
    Run(Sink);
    Sink.Writer.Ch(']');
    Result := Sink.Writer.Done;
  finally
    Sink.Free;
  end;
end;
