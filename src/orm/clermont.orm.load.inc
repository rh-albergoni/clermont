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
function TKeyMap.Slot(const Key: TKey): Integer;
var
  Hash: Cardinal;
  I: Integer;
begin
  if Text then
  begin
    Hash := 5381;
    for I := 1 to Length(Key.Text) do Hash := Cardinal(QWord(Hash) * 33) xor Ord(Key.Text[I]);
    Result := Hash and Mask;
    while (Vals[Result] <> nil) and (Keys[Result].Text <> Key.Text) do Result := (Result + 1) and Mask;
  end
  else
  begin
    {$push}{$q-}{$r-}
    Result := Integer((QWord(Key.Number) * QWord($9E3779B97F4A7C15)) shr 33) and Mask;
    {$pop}
    while (Vals[Result] <> nil) and (Keys[Result].Number <> Key.Number) do Result := (Result + 1) and Mask;
  end;
end;

function KeyFrom(const Value: TDbValue; AsText: Boolean): TKey;
begin
  Result.Number := 0;
  Result.Text := '';
  if AsText then Result.Text := Value.AsText else Result.Number := Value.AsInt;
end;

{ False = null or empty }
function ReadKey(Model: TModelBase; Index: Integer; AsText: Boolean; out Key: TKey): Boolean;
var
  Prop: PModelProp;
begin
  Prop := @Model.Info.Props[Index];
  Key.Text := '';
  if not AsText and Prop^.Direct and (Prop^.Kind = pkInt64) then
  begin
    Key.Number := PInt64(Pointer(Model) + Prop^.Offset)^;
    if Prop^.IsNullable and not PBoolean(Pointer(Model) + Prop^.HasOffset)^ then Key.Number := 0;
  end
  else if Model.IsNullAt(Index) then Key.Number := 0
  else Key := KeyFrom(Model.ValueAt(Index, True), AsText);
  if AsText then Result := Key.Text <> '' else Result := Key.Number <> 0;
end;

{ ---------- loading relations ---------- }

procedure LoadPath(List: TManagedList; Info: TModelInfo; const Item: TIncludeItem; Missing: Boolean); forward;

function SplitPath(const Path: string; out Rest: string): string;
var
  Position: Integer;
begin
  Position := Pos('.', Path);
  if Position = 0 then
  begin
    Rest := '';
    Exit(Path);
  end;
  Result := Copy(Path, 1, Position - 1);
  Rest := Copy(Path, Position + 1, MaxInt);
end;

{ the related records already loaded for the whole list }
procedure Gather(List: TManagedList; Relation: TRelationDef; Out_: TManagedList);
var
  I, J: Integer;
  Related: TObject;
begin
  for I := 0 to List.Count - 1 do
  begin
    Related := TModelBase(List[I]).GetRelated(Relation);
    if Related = nil then Continue;
    if Related is TModelBase then Out_.Add(Related)
    else
      for J := 0 to TManagedList(Related).Count - 1 do Out_.Add(TManagedList(Related)[J]);
  end;
end;

procedure GiveDefaults(List: TManagedList; Relation: TRelationDef);
var
  I: Integer;
  Model, NewModel: TModelBase;
begin
  if not Relation.FDefault then Exit;
  for I := 0 to List.Count - 1 do
  begin
    Model := TModelBase(List[I]);
    if Model.GetRelated(Relation) <> nil then Continue;
    NewModel := Relation.FTarget.Create;
    NewModel.DoFill(Relation.FDefaultPairs, True);
    Model.SetRelated(Relation, NewModel);
  end;
end;

{ one query per owner type }
procedure LoadMorphTo(List: TManagedList; Info: TModelInfo; Relation: TRelationDef; Constraint: TModelQuery);
var
  Types: TStringArray;
  Item: string;
  Cls: TModelClass;
  Other: TModelInfo;
  Part, Found: TManagedList;
  Ids: TDbValues;
  Map: TKeyMap;
  Key: TKey;
  I, Slot: Integer;
  Model: TModelBase;
  Owners: TModelQuery;
  AsText: Boolean;
begin
  Types := nil;
  for I := 0 to List.Count - 1 do
  begin
    Model := TModelBase(List[I]);
    Model.SetRelated(Relation, nil);
    if Model.IsNullAt(Relation.FTypeProp) then Continue;
    Item := Model.ValueAt(Relation.FTypeProp, True).AsText;
    if (Item <> '') and not ListHas(Types, Item) then AddName(Types, Item);
  end;
  for Item in Types do
  begin
    Cls := GetMorphedModel(Item);
    Other := InfoOf(Cls);
    AsText := (Info.Props[Relation.FParentProp].Kind = pkText) or (Other.Props[Other.FKey].Kind = pkText);
    Part := TManagedList.Create;
    Ids := nil;
    Map.Init(List.Count, AsText);
    for I := 0 to List.Count - 1 do
    begin
      Model := TModelBase(List[I]);
      if Model.IsNullAt(Relation.FTypeProp) or (Model.ValueAt(Relation.FTypeProp, True).AsText <> Item) then Continue;
      if not ReadKey(Model, Relation.FParentProp, AsText, Key) then Continue;
      Part.Add(Model);
      Slot := Map.Slot(Key);
      if Map.Vals[Slot] <> nil then Continue;
      Map.Vals[Slot] := Model;
      Map.Keys[Slot] := Key;
      AddParams(Ids, [Model.ValueAt(Relation.FParentProp, True)]);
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
      ReadKey(TModelBase(Found[I]), Other.FKey, AsText, Key);
      Slot := Map.Slot(Key);
      Map.Keys[Slot] := Key;
      Map.Vals[Slot] := Found[I];
    end;
    for I := 0 to Part.Count - 1 do
    begin
      Model := TModelBase(Part[I]);
      ReadKey(Model, Relation.FParentProp, AsText, Key);
      Model.SetRelated(Relation, Map.Vals[Map.Slot(Key)]);
    end;
  end;
end;

{ inverse relation on the child, for Chaperone }
function InverseOf(Relation: TRelationDef): TRelationDef;
begin
  for Result in Relation.FTargetInfo.Relations do
  begin
    if (Relation.FKind in [rkHasMany, rkHasOne]) and (Result.FKind = rkBelongsTo) and SameText(Result.FForeignKey, Relation.FForeignKey) and
       Relation.FOwner.Cls.InheritsFrom(Result.FTarget) then
    begin
      Result.Resolve;
      Exit;
    end;
    if (Relation.FKind in [rkMorphMany, rkMorphOne]) and (Result.FKind = rkMorphTo) and SameText(Result.FMorphId, Relation.FMorphId) then
    begin
      Result.Resolve;
      Exit;
    end;
  end;
  Result := nil;
end;

{ loads a relation for everyone in the list with one query (per block of keys) }
procedure LoadRelated(List: TManagedList; Info: TModelInfo; Relation: TRelationDef; const Item: TIncludeItem);
var
  AsText: Boolean;
  Map, Kids: TKeyMap;
  Index: TKey;
  Ids: TDbValues;
  Found: TManagedList;
  Page: TModelQuery;
  Model, Instance: TModelBase;
  Collection: TModelCollection;
  I, Slot, Count: Integer;
  Match: string;
  Inverse: TRelationDef;

  function ChildKey(Child: TModelBase; out Key: TKey): Boolean;
  begin
    if Relation.HasPivot then
    begin
      Key := KeyFrom(Child.FMore^.Pivot.FValues[0], AsText);
      Exit(True);
    end;
    if Relation.FKind in [rkHasOneThrough, rkHasManyThrough] then
    begin
      Key := KeyFrom(Child.FMore^.Through, AsText);
      Exit(True);
    end;
    Result := ReadKey(Child, Relation.FChildProp, AsText, Key);
  end;

begin
  AsText := Info.Props[Relation.FParentProp].Kind = pkText;
  if not Relation.HasPivot and not (Relation.FKind in [rkHasOneThrough, rkHasManyThrough]) then
    AsText := AsText or (Relation.FTargetInfo.Props[Relation.FChildProp].Kind = pkText);

  { distinct keys }
  Map.Init(List.Count, AsText);
  SetLength(Ids, List.Count);
  Count := 0;
  for I := 0 to List.Count - 1 do
  begin
    Model := TModelBase(List[I]);
    if (Model.FOrig <> nil) and Model.FExists and (Model.FOrig[Relation.FParentProp].State = osNone) then
      Relation.Fail('the query must include the column ' + Info.Props[Relation.FParentProp].Col);
    if not ReadKey(Model, Relation.FParentProp, AsText, Index) then Continue;
    Slot := Map.Slot(Index);
    if Map.Vals[Slot] <> nil then Continue;
    Map.Vals[Slot] := Model;
    Map.Keys[Slot] := Index;
    Ids[Count] := Model.ValueAt(Relation.FParentProp, True);
    Inc(Count);
  end;
  SetLength(Ids, Count);

  Found := TManagedList.Create;
  I := 0;
  while I < Count do
  begin
    if Item.Constraint <> nil then
    begin
      if not Item.Constraint.FInfo.Cls.InheritsFrom(Relation.FTarget) and not Relation.FTarget.InheritsFrom(Item.Constraint.FInfo.Cls) then
        Relation.Fail('the constraint is for ' + Item.Constraint.FInfo.Cls.ClassName);
      Page := TModelQuery(Item.Constraint.CloneCore);
    end
    else
      Page := TModelQuery.CreateFor(Relation.FTarget);
    Page.Enclose;
    if Item.Cols <> nil then
    begin
      Page.DoSelect(Item.Cols, False);
      { without the linking key the children cannot be distributed }
      if not Relation.HasPivot and not (Relation.FKind in [rkHasOneThrough, rkHasManyThrough]) then
        if not HasName(Item.Cols, Relation.FTargetInfo.Props[Relation.FChildProp].Col) then
          Page.DoSelect([Relation.FTargetInfo.Props[Relation.FChildProp].Col], True);
    end;
    Match := Page.Bind(Relation, False);
    Page.FRel := Relation; { name of the pivot in the JSON }
    Page.AddPivotCols(Relation);
    Page.FetchMatching(Match, Copy(Ids, I, KeysPerQuery), Found);
    Inc(I, KeysPerQuery);
  end;

  { distributes }
  { by the children, not the parents: the database matches 'ABC' with 'abc' and may return more distinct keys than parents }
  if Found.Count > Count then Kids.Init(Found.Count, AsText) else Kids.Init(Count, AsText);
  Inverse := nil;
  if Relation.FChaperone then Inverse := InverseOf(Relation);
  for I := 0 to Found.Count - 1 do
  begin
    Instance := TModelBase(Found[I]);
    if not ChildKey(Instance, Index) then Continue;
    Count := Kids.Slot(Index);
    if Relation.Many then
    begin
      if Kids.Vals[Count] = nil then
      begin
        Collection := Relation.FListClass.Create;
        Collection.FItemClass := Relation.FTarget;
        Kids.Vals[Count] := Collection;
        Kids.Keys[Count] := Index;
      end;
      TModelCollection(Kids.Vals[Count]).Add(Instance);
    end
    else if Kids.Vals[Count] = nil then
    begin
      Kids.Vals[Count] := Instance;
      Kids.Keys[Count] := Index;
    end;
  end;
  for I := 0 to List.Count - 1 do
  begin
    Model := TModelBase(List[I]);
    if ReadKey(Model, Relation.FParentProp, AsText, Index) then Model.SetRelated(Relation, Kids.Vals[Kids.Slot(Index)]) else Model.SetRelated(Relation, nil);
    if Relation.Many and (Model.GetRelated(Relation) = nil) then
    begin
      Collection := Relation.FListClass.Create;
      Collection.FItemClass := Relation.FTarget;
      Model.SetRelated(Relation, Collection);
    end;
    if Inverse <> nil then
      if Relation.Many then
        for Count := 0 to TManagedList(Model.GetRelated(Relation)).Count - 1 do
          TModelBase(TManagedList(Model.GetRelated(Relation))[Count]).SetRelated(Inverse, Model)
      else if Model.GetRelated(Relation) <> nil then TModelBase(Model.GetRelated(Relation)).SetRelated(Inverse, Model);
  end;
  GiveDefaults(List, Relation);
end;

{ goes down "a.b.c". Missing = only for those that do not have it yet }
procedure LoadPath(List: TManagedList; Info: TModelInfo; const Item: TIncludeItem; Missing: Boolean);
var
  Relation, Sub: TRelationDef;
  Name, Rest: string;
  Pending_, Next_, Part: TManagedList;
  Inner: TIncludeItem;
  I: Integer;
  Classes: array of TModelClass;
  Model: TModelClass;
  Hit: Boolean;
begin
  if List.Count = 0 then Exit;
  Name := SplitPath(Item.Path, Rest);
  Relation := Info.Relation(Name);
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
      if not TModelBase(List[I]).IsLoaded(Relation) then Pending_.Add(List[I]);
  end
  else
    Pending_ := List;
  if Pending_.Count > 0 then
    if Relation.FKind = rkMorphTo then LoadMorphTo(Pending_, Info, Relation, Inner.Constraint)
    else LoadRelated(Pending_, Info, Relation, Inner);
  if Rest = '' then Exit;

  Next_ := TManagedList.Create;
  Gather(List, Relation, Next_);
  Inner := Item;
  Inner.Path := Rest;
  if Relation.FKind <> rkMorphTo then
  begin
    LoadPath(Next_, Relation.FTargetInfo, Inner, Missing);
    Exit;
  end;
  { owners of different types: goes down into each type that has the relation }
  Classes := nil;
  for I := 0 to Next_.Count - 1 do
  begin
    Hit := False;
    for Model in Classes do Hit := Hit or (Model = Next_[I].ClassType);
    if Hit then Continue;
    SetLength(Classes, Length(Classes) + 1);
    Classes[High(Classes)] := TModelClass(Next_[I].ClassType);
  end;
  for Model in Classes do
  begin
    Sub := InfoOf(Model).FindRelation(SplitPath(Rest, Name));
    if Sub = nil then Continue;
    Part := TManagedList.Create;
    for I := 0 to Next_.Count - 1 do
      if Next_[I].ClassType = Model then Part.Add(Next_[I]);
    LoadPath(Part, InfoOf(Model), Inner, Missing);
  end;
end;

{ 'orders:id,total' }
function ParseInclude(const Text: string; Constraint: TModelQuery): TIncludeItem;
var
  Position: Integer;
  Item: string;
begin
  Result.Constraint := Constraint;
  Result.Cols := nil;
  Position := Pos(':', Text);
  if Position = 0 then Result.Path := Text
  else
  begin
    Result.Path := Copy(Text, 1, Position - 1);
    for Item in Copy(Text, Position + 1, MaxInt).Split([',']) do AddName(Result.Cols, Trim(Item));
  end;
end;

procedure LoadAll(List: TManagedList; Info: TModelInfo; const Relations: array of string; Constraint: TModelQuery; Missing: Boolean);
var
  Relation: string;
begin
  for Relation in Relations do LoadPath(List, Info, ParseInclude(Relation, Constraint), Missing);
end;

procedure TModelBase.DoLoad(const Relations: array of string; Constraint: TModelQuery; Missing: Boolean);
var
  List: TManagedList;
begin
  List := TManagedList.Create;
  List.Add(Self);
  LoadAll(List, Info, Relations, Constraint, Missing);
end;

{ WithCount and friends for records already read }
procedure LoadAggregateFor(List: TManagedList; Info: TModelInfo; const Relation, Col, Fn: string; Constraint: TModelQuery);
var
  Rows: TModelQuery;
  Found: TManagedList;
  Ids: TDbValues;
  Map: TKeyMap;
  Key: TKey;
  AsText: Boolean;
  I, J: Integer;
  Model, Instance: TModelBase;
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
    ReadKey(TModelBase(Found[I]), Info.FKey, AsText, Key);
    J := Map.Slot(Key);
    Map.Keys[J] := Key;
    Map.Vals[J] := Found[I];
  end;
  for I := 0 to List.Count - 1 do
  begin
    Model := TModelBase(List[I]);
    if not ReadKey(Model, Info.FKey, AsText, Key) then Continue;
    Instance := TModelBase(Map.Vals[Map.Slot(Key)]);
    if Instance = nil then Continue;
    if Instance.FMore <> nil then
      for J := 0 to High(Instance.FMore^.Extras) do
        Model.SetExtra(Instance.FMore^.Extras[J].Name, Instance.FMore^.Extras[J].Value, Instance.FMore^.Extras[J].IsBool);
    for J := 0 to High(Info.Props) do
      if Info.Props[J].IsExtra and (Instance.FOrig[J].State <> osNone) then
      begin
        Model.Assign(J, Instance.ValueAt(J, True));
        Model.SnapshotAt(J);
      end;
  end;
end;

procedure TModelBase.DoLoadAggregate(const Relation, Col, Fn: string; Constraint: TModelQuery);
var
  List: TManagedList;
begin
  List := TManagedList.Create;
  List.Add(Self);
  LoadAggregateFor(List, Info, Relation, Col, Fn, Constraint);
end;
