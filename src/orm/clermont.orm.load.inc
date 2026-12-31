{ Loading relations and aggregates for a list of models. Part of Clermont.Orm }

{ ---------- key map ---------- }

procedure TKeyMap.Init(Count: Integer; AText: Boolean);
var
  Size: Integer;
begin
  Text := AText;
  Size := 16;
  while Size < Count * 2 do Size := Size * 2;
  Keys := nil;
  Vals := nil;
  SetLength(Keys, Size);
  SetLength(Vals, Size);
  Mask := Size - 1;
end;

{ position of the key or of the slot where it would go }
function TKeyMap.Slot(const K: TKey): Integer;
var
  H: Cardinal;
  I: Integer;
begin
  if Text then
  begin
    H := 5381;
    for I := 1 to Length(K.T) do H := Cardinal(QWord(H) * 33) xor Ord(K.T[I]);
    Result := H and Mask;
    while (Vals[Result] <> nil) and (Keys[Result].T <> K.T) do Result := (Result + 1) and Mask;
  end
  else
  begin
    {$push}{$q-}{$r-}
    Result := Integer((QWord(K.N) * QWord($9E3779B97F4A7C15)) shr 33) and Mask;
    {$pop}
    while (Vals[Result] <> nil) and (Keys[Result].N <> K.N) do Result := (Result + 1) and Mask;
  end;
end;

function KeyFrom(const V: TDbValue; AsText: Boolean): TKey;
begin
  Result.N := 0;
  Result.T := '';
  if AsText then Result.T := V.AsText else Result.N := V.AsInt;
end;

{ False = null or empty }
function ReadKey(M: TModelBase; Index: Integer; AsText: Boolean; out K: TKey): Boolean;
var
  P: PModelProp;
begin
  P := @M.Info.Props[Index];
  K.T := '';
  if not AsText and P^.Direct and (P^.Kind = pkInt64) then
  begin
    K.N := PInt64(Pointer(M) + P^.Offset)^;
    if P^.IsNullable and not PBoolean(Pointer(M) + P^.HasOffset)^ then K.N := 0;
  end
  else if M.IsNullAt(Index) then K.N := 0
  else K := KeyFrom(M.ValueAt(Index, True), AsText);
  if AsText then Result := K.T <> '' else Result := K.N <> 0;
end;

{ ---------- loading relations ---------- }

procedure LoadPath(List: TManagedList; Info: TModelInfo; const Item: TIncludeItem; Missing: Boolean); forward;

function SplitPath(const Path: string; out Rest: string): string;
var
  I: Integer;
begin
  I := Pos('.', Path);
  if I = 0 then
  begin
    Rest := '';
    Exit(Path);
  end;
  Result := Copy(Path, 1, I - 1);
  Rest := Copy(Path, I + 1, MaxInt);
end;

{ the related records already loaded for the whole list }
procedure Gather(List: TManagedList; R: TRelationDef; Out_: TManagedList);
var
  I, J: Integer;
  O: TObject;
begin
  for I := 0 to List.Count - 1 do
  begin
    O := TModelBase(List[I]).GetRelated(R);
    if O = nil then Continue;
    if O is TModelBase then Out_.Add(O)
    else
      for J := 0 to TManagedList(O).Count - 1 do Out_.Add(TManagedList(O)[J]);
  end;
end;

procedure GiveDefaults(List: TManagedList; R: TRelationDef);
var
  I: Integer;
  M, D: TModelBase;
begin
  if not R.FDefault then Exit;
  for I := 0 to List.Count - 1 do
  begin
    M := TModelBase(List[I]);
    if M.GetRelated(R) <> nil then Continue;
    D := R.FTarget.Create;
    D.DoFill(R.FDefaultPairs, True);
    M.SetRelated(R, D);
  end;
end;

{ one query per owner type }
procedure LoadMorphTo(List: TManagedList; Info: TModelInfo; R: TRelationDef; Constraint: TModelQuery);
var
  Types: TStringArray;
  T: string;
  Cls: TModelClass;
  Other: TModelInfo;
  Part, Found: TManagedList;
  Ids: TDbValues;
  Map: TKeyMap;
  K: TKey;
  I, N: Integer;
  M: TModelBase;
  Owners: TModelQuery;
  AsText: Boolean;
begin
  Types := nil;
  for I := 0 to List.Count - 1 do
  begin
    M := TModelBase(List[I]);
    M.SetRelated(R, nil);
    if M.IsNullAt(R.FTypeProp) then Continue;
    T := M.ValueAt(R.FTypeProp, True).AsText;
    if (T <> '') and not ListHas(Types, T) then AddName(Types, T);
  end;
  for T in Types do
  begin
    Cls := GetMorphedModel(T);
    Other := InfoOf(Cls);
    AsText := (Info.Props[R.FParentProp].Kind = pkText) or (Other.Props[Other.FKey].Kind = pkText);
    Part := TManagedList.Create;
    Ids := nil;
    Map.Init(List.Count, AsText);
    for I := 0 to List.Count - 1 do
    begin
      M := TModelBase(List[I]);
      if M.IsNullAt(R.FTypeProp) or (M.ValueAt(R.FTypeProp, True).AsText <> T) then Continue;
      if not ReadKey(M, R.FParentProp, AsText, K) then Continue;
      Part.Add(M);
      N := Map.Slot(K);
      if Map.Vals[N] <> nil then Continue;
      Map.Vals[N] := M;
      Map.Keys[N] := K;
      AddParams(Ids, [M.ValueAt(R.FParentProp, True)]);
    end;
    Found := TManagedList.Create;
    I := 0;
    while I < Length(Ids) do
    begin
      if (Constraint <> nil) and Constraint.FInfo.Cls.InheritsFrom(Cls) then Owners := TModelQuery(Constraint.CloneCore)
      else Owners := TModelQuery.CreateFor(Cls);
      Owners.Enclose;
      Owners.DoWhereIn('AND', Other.KeyColumn, Copy(Ids, I, KeysPerQuery), False);
      Owners.FetchInto(Found);
      Inc(I, KeysPerQuery);
    end;
    Map.Init(Found.Count, AsText);
    for I := 0 to Found.Count - 1 do
    begin
      ReadKey(TModelBase(Found[I]), Other.FKey, AsText, K);
      N := Map.Slot(K);
      Map.Keys[N] := K;
      Map.Vals[N] := Found[I];
    end;
    for I := 0 to Part.Count - 1 do
    begin
      M := TModelBase(Part[I]);
      ReadKey(M, R.FParentProp, AsText, K);
      M.SetRelated(R, Map.Vals[Map.Slot(K)]);
    end;
  end;
end;

{ inverse relation on the child, for Chaperone }
function InverseOf(R: TRelationDef): TRelationDef;
begin
  for Result in R.FTargetInfo.Relations do
  begin
    if (R.FKind in [rkHasMany, rkHasOne]) and (Result.FKind = rkBelongsTo) and SameText(Result.FForeignKey, R.FForeignKey) and
       R.FOwner.Cls.InheritsFrom(Result.FTarget) then
    begin
      Result.Resolve;
      Exit;
    end;
    if (R.FKind in [rkMorphMany, rkMorphOne]) and (Result.FKind = rkMorphTo) and SameText(Result.FMorphId, R.FMorphId) then
    begin
      Result.Resolve;
      Exit;
    end;
  end;
  Result := nil;
end;

{ loads a relation for everyone in the list with one query (per block of keys) }
procedure LoadRelated(List: TManagedList; Info: TModelInfo; R: TRelationDef; const Item: TIncludeItem);
var
  AsText: Boolean;
  Map, Kids: TKeyMap;
  K: TKey;
  Ids: TDbValues;
  Found: TManagedList;
  Page: TModelQuery;
  M, C: TModelBase;
  L: TModelCollection;
  I, J, N: Integer;
  Match: string;
  Inverse: TRelationDef;

  function ChildKey(Child: TModelBase; out Key: TKey): Boolean;
  begin
    if R.HasPivot then
    begin
      Key := KeyFrom(Child.FMore^.Pivot.FValues[0], AsText);
      Exit(True);
    end;
    if R.FKind in [rkHasOneThrough, rkHasManyThrough] then
    begin
      Key := KeyFrom(Child.FMore^.Through, AsText);
      Exit(True);
    end;
    Result := ReadKey(Child, R.FChildProp, AsText, Key);
  end;

begin
  AsText := Info.Props[R.FParentProp].Kind = pkText;
  if not R.HasPivot and not (R.FKind in [rkHasOneThrough, rkHasManyThrough]) then
    AsText := AsText or (R.FTargetInfo.Props[R.FChildProp].Kind = pkText);

  { distinct keys }
  Map.Init(List.Count, AsText);
  SetLength(Ids, List.Count);
  N := 0;
  for I := 0 to List.Count - 1 do
  begin
    M := TModelBase(List[I]);
    if (M.FOrig <> nil) and M.FExists and (M.FOrig[R.FParentProp].State = osNone) then
      R.Fail('the query must include the column ' + Info.Props[R.FParentProp].Col);
    if not ReadKey(M, R.FParentProp, AsText, K) then Continue;
    J := Map.Slot(K);
    if Map.Vals[J] <> nil then Continue;
    Map.Vals[J] := M;
    Map.Keys[J] := K;
    Ids[N] := M.ValueAt(R.FParentProp, True);
    Inc(N);
  end;
  SetLength(Ids, N);

  Found := TManagedList.Create;
  I := 0;
  while I < N do
  begin
    if Item.Constraint <> nil then
    begin
      if not Item.Constraint.FInfo.Cls.InheritsFrom(R.FTarget) and not R.FTarget.InheritsFrom(Item.Constraint.FInfo.Cls) then
        R.Fail('the constraint is for ' + Item.Constraint.FInfo.Cls.ClassName);
      Page := TModelQuery(Item.Constraint.CloneCore);
    end
    else
      Page := TModelQuery.CreateFor(R.FTarget);
    Page.Enclose;
    if Item.Cols <> nil then
    begin
      Page.DoSelect(Item.Cols, False);
      { without the linking key the children cannot be distributed }
      if not R.HasPivot and not (R.FKind in [rkHasOneThrough, rkHasManyThrough]) then
        if not HasName(Item.Cols, R.FTargetInfo.Props[R.FChildProp].Col) then
          Page.DoSelect([R.FTargetInfo.Props[R.FChildProp].Col], True);
    end;
    Match := Page.Bind(R, False);
    Page.FRel := R; { name of the pivot in the JSON }
    Page.AddPivotCols(R);
    Page.FetchMatching(Match, Copy(Ids, I, KeysPerQuery), Found);
    Inc(I, KeysPerQuery);
  end;

  { distributes }
  { by the children, not the parents: the database matches 'ABC' with 'abc' and may return more distinct keys than parents }
  if Found.Count > N then Kids.Init(Found.Count, AsText) else Kids.Init(N, AsText);
  Inverse := nil;
  if R.FChaperone then Inverse := InverseOf(R);
  for I := 0 to Found.Count - 1 do
  begin
    C := TModelBase(Found[I]);
    if not ChildKey(C, K) then Continue;
    N := Kids.Slot(K);
    if R.Many then
    begin
      if Kids.Vals[N] = nil then
      begin
        L := R.FListClass.Create;
        L.FItemClass := R.FTarget;
        Kids.Vals[N] := L;
        Kids.Keys[N] := K;
      end;
      TModelCollection(Kids.Vals[N]).Add(C);
    end
    else if Kids.Vals[N] = nil then
    begin
      Kids.Vals[N] := C;
      Kids.Keys[N] := K;
    end;
  end;
  for I := 0 to List.Count - 1 do
  begin
    M := TModelBase(List[I]);
    if ReadKey(M, R.FParentProp, AsText, K) then M.SetRelated(R, Kids.Vals[Kids.Slot(K)]) else M.SetRelated(R, nil);
    if R.Many and (M.GetRelated(R) = nil) then
    begin
      L := R.FListClass.Create;
      L.FItemClass := R.FTarget;
      M.SetRelated(R, L);
    end;
    if Inverse <> nil then
      if R.Many then
        for N := 0 to TManagedList(M.GetRelated(R)).Count - 1 do
          TModelBase(TManagedList(M.GetRelated(R))[N]).SetRelated(Inverse, M)
      else if M.GetRelated(R) <> nil then TModelBase(M.GetRelated(R)).SetRelated(Inverse, M);
  end;
  GiveDefaults(List, R);
end;

{ goes down "a.b.c". Missing = only for those that do not have it yet }
procedure LoadPath(List: TManagedList; Info: TModelInfo; const Item: TIncludeItem; Missing: Boolean);
var
  R, Sub: TRelationDef;
  Name, Rest: string;
  Pending_, Next_, Part: TManagedList;
  Inner: TIncludeItem;
  I: Integer;
  Classes: array of TModelClass;
  C: TModelClass;
  Hit: Boolean;
begin
  if List.Count = 0 then Exit;
  Name := SplitPath(Item.Path, Rest);
  R := Info.Relation(Name);
  Inner := Item;
  if Rest <> '' then
  begin
    { the ones along the way do not get the constraint, which belongs to the last one }
    Inner.Cols := nil;
    Inner.Constraint := nil;
  end;
  if Missing or (Rest <> '') then
  begin
    Pending_ := TManagedList.Create;
    for I := 0 to List.Count - 1 do
      if not TModelBase(List[I]).IsLoaded(R) then Pending_.Add(List[I]);
  end
  else
    Pending_ := List;
  if Pending_.Count > 0 then
    if R.FKind = rkMorphTo then LoadMorphTo(Pending_, Info, R, Inner.Constraint)
    else LoadRelated(Pending_, Info, R, Inner);
  if Rest = '' then Exit;

  Next_ := TManagedList.Create;
  Gather(List, R, Next_);
  Inner := Item;
  Inner.Path := Rest;
  if R.FKind <> rkMorphTo then
  begin
    LoadPath(Next_, R.FTargetInfo, Inner, Missing);
    Exit;
  end;
  { owners of different types: goes down into each type that has the relation }
  Classes := nil;
  for I := 0 to Next_.Count - 1 do
  begin
    Hit := False;
    for C in Classes do Hit := Hit or (C = Next_[I].ClassType);
    if Hit then Continue;
    SetLength(Classes, Length(Classes) + 1);
    Classes[High(Classes)] := TModelClass(Next_[I].ClassType);
  end;
  for C in Classes do
  begin
    Sub := InfoOf(C).FindRelation(SplitPath(Rest, Name));
    if Sub = nil then Continue;
    Part := TManagedList.Create;
    for I := 0 to Next_.Count - 1 do
      if Next_[I].ClassType = C then Part.Add(Next_[I]);
    LoadPath(Part, InfoOf(C), Inner, Missing);
  end;
end;

{ 'orders:id,total' }
function ParseInclude(const S: string; Constraint: TModelQuery): TIncludeItem;
var
  I: Integer;
  C: string;
begin
  Result.Constraint := Constraint;
  Result.Cols := nil;
  I := Pos(':', S);
  if I = 0 then Result.Path := S
  else
  begin
    Result.Path := Copy(S, 1, I - 1);
    for C in Copy(S, I + 1, MaxInt).Split([',']) do AddName(Result.Cols, Trim(C));
  end;
end;

procedure LoadAll(List: TManagedList; Info: TModelInfo; const Relations: array of string; Constraint: TModelQuery; Missing: Boolean);
var
  N: string;
begin
  for N in Relations do LoadPath(List, Info, ParseInclude(N, Constraint), Missing);
end;

procedure TModelBase.DoLoad(const Relations: array of string; Constraint: TModelQuery; Missing: Boolean);
var
  L: TManagedList;
begin
  L := TManagedList.Create;
  L.Add(Self);
  LoadAll(L, Info, Relations, Constraint, Missing);
end;

{ WithCount and friends for records already read }
procedure LoadAggregateFor(List: TManagedList; Info: TModelInfo; const Relation, Col, Fn: string; Constraint: TModelQuery);
var
  Rows: TModelQuery;
  Found: TManagedList;
  Ids: TDbValues;
  Map: TKeyMap;
  K: TKey;
  AsText: Boolean;
  I, J: Integer;
  M, F: TModelBase;
begin
  if List.Count = 0 then Exit;
  Info.KeyColumn;
  AsText := Info.Props[Info.FKey].Kind = pkText;
  SetLength(Ids, List.Count);
  for I := 0 to List.Count - 1 do Ids[I] := TModelBase(List[I]).KeyValue;
  Found := TManagedList.Create;
  I := 0;
  while I < Length(Ids) do
  begin
    Rows := Info.Cls.UnguardedQuery;
    Rows.DoSelect([Info.KeyColumn], False);
    Rows.DoAggregate(Relation, Col, Fn, Constraint);
    Rows.DoWhereIn('AND', Info.KeyColumn, Copy(Ids, I, KeysPerQuery), False);
    Rows.FetchInto(Found);
    Inc(I, KeysPerQuery);
  end;
  Map.Init(Found.Count, AsText);
  for I := 0 to Found.Count - 1 do
  begin
    ReadKey(TModelBase(Found[I]), Info.FKey, AsText, K);
    J := Map.Slot(K);
    Map.Keys[J] := K;
    Map.Vals[J] := Found[I];
  end;
  for I := 0 to List.Count - 1 do
  begin
    M := TModelBase(List[I]);
    if not ReadKey(M, Info.FKey, AsText, K) then Continue;
    F := TModelBase(Map.Vals[Map.Slot(K)]);
    if F = nil then Continue;
    if F.FMore <> nil then
      for J := 0 to High(F.FMore^.Extras) do
        M.SetExtra(F.FMore^.Extras[J].Name, F.FMore^.Extras[J].Value, F.FMore^.Extras[J].IsBool);
    for J := 0 to High(Info.Props) do
      if Info.Props[J].IsExtra and (F.FOrig[J].State <> osNone) then
      begin
        M.Assign(J, F.ValueAt(J, True));
        M.SnapshotAt(J);
      end;
  end;
end;

procedure TModelBase.DoLoadAggregate(const Relation, Col, Fn: string; Constraint: TModelQuery);
var
  L: TManagedList;
begin
  L := TManagedList.Create;
  L.Add(Self);
  LoadAggregateFor(L, Info, Relation, Col, Fn, Constraint);
end;
