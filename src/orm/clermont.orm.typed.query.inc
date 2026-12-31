{ TQuery<T>. Part of Clermont.Orm }

{ ---------- TQuery<T> ---------- }

{$define QFN:=function}
{$define QCLS:=TQuery}
{$define QSELF:=TQuery}
{$define QNEW:=Self}
{$i clermont.fluent.inc}
{$i clermont.fluent.model.inc}

function TQuery.Scope(Proc: TScopeProc): TQuery;
begin
  if not Skipping then Proc(Self);
  Result := Self;
end;

function TQuery.Scope(Proc: TScopeArgsProc; const Args: array of TDbValue): TQuery;
begin
  if not Skipping then Proc(Self, Args);
  Result := Self;
end;

function TQuery.WherePivot(const Col: string; const AValue: TDbValue): TQuery;
begin
  DoWherePivot('AND', Col, '=', AValue);
  Result := Self;
end;

function TQuery.WherePivot(const Col, Op: string; const AValue: TDbValue): TQuery;
begin
  DoWherePivot('AND', Col, Op, AValue);
  Result := Self;
end;

function TQuery.OrWherePivot(const Col, Op: string; const AValue: TDbValue): TQuery;
begin
  DoWherePivot('OR', Col, Op, AValue);
  Result := Self;
end;

function TQuery.WherePivotIn(const Col: string; const Values: array of TDbValue): TQuery;
begin
  DoWherePivotIn(Col, Values, False);
  Result := Self;
end;

function TQuery.WherePivotNotIn(const Col: string; const Values: array of TDbValue): TQuery;
begin
  DoWherePivotIn(Col, Values, True);
  Result := Self;
end;

function TQuery.WherePivotNull(const Col: string): TQuery;
begin
  DoWherePivotNull(Col, False);
  Result := Self;
end;

function TQuery.WherePivotNotNull(const Col: string): TQuery;
begin
  DoWherePivotNull(Col, True);
  Result := Self;
end;

function TQuery.OrderByPivot(const Col: string; const Direction: string): TQuery;
begin
  DoOrderByPivot(Col, Direction);
  Result := Self;
end;

function TQuery.OrderByPivotDesc(const Col: string): TQuery;
begin
  DoOrderByPivot(Col, 'desc');
  Result := Self;
end;

function TQuery.WithPivotValue(const Col: string; const AValue: TDbValue): TQuery;
begin
  DoWithPivotValue(Col, AValue);
  Result := Self;
end;

function TQuery.Clone: TQuery;
begin
  Result := TQuery(CloneCore);
end;

function TQuery.Get: TList;
begin
  Result := TList.Create;
  FetchInto(Result);
end;

function TQuery.FirstWhere(const Col: string; const AValue: TDbValue): T;
begin
  Result := Clone.Where(Col, AValue).First;
end;

function TQuery.FindMany(const Keys: array of TDbValue): TList;
begin
  Result := Clone.WhereKey(Keys).Get;
end;

function TQuery.FindOrNew(const Key: TDbValue): T;
begin
  Result := T(FetchKey(Key, False));
  if Result = nil then Result := Make;
end;

function TQuery.Paginate(PerPage: Integer): TPageOf;
begin
  Result := Paginate(PerPage, CurrentPage);
end;

function TQuery.Paginate(PerPage: Integer; Page: Int64; const PageName: string): TPageOf;
var
  NewList: TList;
  Total: Int64;
begin
  if PerPage < 1 then PerPage := Info.DefaultPerPage;
  NewList := TList.Create;
  Page := MakePage(PerPage, Page, NewList, Total);
  Result := TPageOf.Create(NewList, Total, PerPage, Page, PageName);
end;

function TQuery.SimplePaginate(PerPage: Integer): TSimplePageOf;
begin
  Result := SimplePaginate(PerPage, CurrentPage);
end;

function TQuery.SimplePaginate(PerPage: Integer; Page: Int64; const PageName: string): TSimplePageOf;
var
  NewList: TList;
  More: Boolean;
begin
  if PerPage < 1 then PerPage := Info.DefaultPerPage;
  if Page < 1 then Page := 1;
  NewList := TList.Create;
  More := MakeSimple(PerPage, Page, NewList);
  Result := TSimplePageOf.Create(NewList, PerPage, Page, More, PageName);
end;

function TQuery.CursorPaginate(PerPage: Integer): TCursorPageOf;
begin
  Result := CursorPaginate(PerPage, CurrentCursor);
end;

function TQuery.CursorPaginate(PerPage: Integer; const Cursor: string; const CursorName: string): TCursorPageOf;
var
  NewList: TList;
  Prev, Next: string;
begin
  if PerPage < 1 then PerPage := Info.DefaultPerPage;
  NewList := TList.Create;
  MakeCursor(PerPage, Cursor, NewList, Prev, Next);
  Result := TCursorPageOf.Create(NewList, PerPage, Prev, Next, CursorName);
end;

function TQuery.First: T;
begin
  Result := T(FetchFirst(False));
end;

function TQuery.FirstOrFail: T;
begin
  Result := T(FetchFirst(True));
end;

function TQuery.Sole: T;
begin
  Result := T(FetchSole);
end;

function TQuery.Find(const Key: TDbValue): T;
begin
  Result := T(FetchKey(Key, False));
end;

function TQuery.FindOrFail(const Key: TDbValue): T;
begin
  Result := T(FetchKey(Key, True));
end;

procedure TQuery.Chunk(Size: Integer; Proc: TListProc);
var
  ChunkReader: TChunkReader;
  Entries: TManagedList;
begin
  ChunkReader := EachReader(Size, '', False, False);
  try
    while ReadChunk(ChunkReader, Entries, TList) do Proc(TList(Entries));
  finally
    ChunkReader.Free;
  end;
end;

procedure TQuery.ChunkById(Size: Integer; Proc: TListProc; const Col: string);
var
  ChunkReader: TChunkReader;
  Entries: TManagedList;
begin
  ChunkReader := EachReader(Size, Col, False, True);
  try
    while ReadChunk(ChunkReader, Entries, TList) do Proc(TList(Entries));
  finally
    ChunkReader.Free;
  end;
end;

procedure TQuery.Chunk(Size: Integer; Proc: TListMethod);
var
  ChunkReader: TChunkReader;
  Entries: TManagedList;
begin
  ChunkReader := EachReader(Size, '', False, False);
  try
    while ReadChunk(ChunkReader, Entries, TList) do Proc(TList(Entries));
  finally
    ChunkReader.Free;
  end;
end;

procedure TQuery.ChunkById(Size: Integer; Proc: TListMethod; const Col: string);
var
  ChunkReader: TChunkReader;
  Entries: TManagedList;
begin
  ChunkReader := EachReader(Size, Col, False, True);
  try
    while ReadChunk(ChunkReader, Entries, TList) do Proc(TList(Entries));
  finally
    ChunkReader.Free;
  end;
end;

procedure TQuery.Each(Proc: TItemProc; Size: Integer);
var
  Item: T;
begin
  for Item in Lazy(Size) do Proc(Item);
end;

procedure TQuery.Each(Proc: TItemMethod; Size: Integer);
var
  Item: T;
begin
  for Item in Lazy(Size) do Proc(Item);
end;

function TQuery.Lazy(Size: Integer): TLazyList;
begin
  Result := TLazyList.Create;
  Result.Query := Self;
  Result.Size := Size;
end;

function TQuery.LazyById(Size: Integer; const Col: string): TLazyList;
begin
  Result := Lazy(Size);
  Result.Col := Col;
  Result.ById := True;
end;

function TQuery.LazyByIdDesc(Size: Integer; const Col: string): TLazyList;
begin
  Result := LazyById(Size, Col);
  Result.Desc := True;
end;

function TQuery.Make: T;
begin
  Result := T(MakeModel([], False));
end;

function TQuery.Make(const Pairs: array of TDbValue): T;
begin
  Result := T(MakeModel(Pairs, False));
end;

function TQuery.Make(Data: TJson): T;
begin
  Result := T(MakeModel(JsonToPairs(Data), False));
end;

function TQuery.New(const Pairs: array of TDbValue): T;
begin
  Result := T(CreateModel(Pairs, False));
end;

function TQuery.New(Data: TJson): T;
begin
  Result := T(CreateModel(JsonToPairs(Data), False));
end;

function TQuery.New(const Pairs, PivotPairs: array of TDbValue): T;
begin
  Result := T(CreateWithPivot(Pairs, PivotPairs));
end;

function TQuery.ForceCreate(const Pairs: array of TDbValue): T;
begin
  Result := T(CreateModel(Pairs, True));
end;

function TQuery.FirstOrNew(const Attributes: array of TDbValue): T;
begin
  Result := T(FirstOr(Attributes, [], 0));
end;

function TQuery.FirstOrNew(const Attributes, Values: array of TDbValue): T;
begin
  Result := T(FirstOr(Attributes, Values, 0));
end;

function TQuery.FirstOrCreate(const Attributes: array of TDbValue): T;
begin
  Result := T(FirstOr(Attributes, [], 1));
end;

function TQuery.FirstOrCreate(const Attributes, Values: array of TDbValue): T;
begin
  Result := T(FirstOr(Attributes, Values, 1));
end;

function TQuery.CreateOrFirst(const Attributes: array of TDbValue): T;
begin
  Result := T(FirstOr(Attributes, [], 2));
end;

function TQuery.CreateOrFirst(const Attributes, Values: array of TDbValue): T;
begin
  Result := T(FirstOr(Attributes, Values, 2));
end;

function TQuery.UpdateOrCreate(const Attributes, Values: array of TDbValue): T;
begin
  Result := T(FirstOr(Attributes, Values, 3));
end;

function TQuery.NewQuietly(const Pairs: array of TDbValue): T;
begin
  Result := T(CreateQuietly(Pairs));
end;

function TQuery.NewMany(const Rows: array of TDbValues): TList;
var
  I: Integer;
begin
  Result := TList.Create;
  for I := 0 to High(Rows) do Result.Add(CreateModel(Rows[I], False));
end;
