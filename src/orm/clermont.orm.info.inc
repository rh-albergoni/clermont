{ TModelInfo: what is known about each model class. Part of Clermont.Orm }

{ ---------- TModelInfo ---------- }

destructor TModelInfo.Destroy;
var
  Definition: TRelationDef;
begin
  for Definition in Relations do Definition.Free;
  inherited Destroy;
end;

function TModelInfo.PropOf(const NameOrCol: string): Integer;
begin
  for Result := 0 to High(Props) do
    if Props[Result].Col = NameOrCol then Exit;
  for Result := 0 to High(Props) do
    if SameText(Props[Result].Name, NameOrCol) or SameText(Props[Result].Col, NameOrCol) then Exit;
  Result := -1;
end;

function TModelInfo.NeedProp(const Name: string): Integer;
begin
  Result := PropOf(Name);
  if Result < 0 then raise EModel.CreateFmt('%s has no property %s', [Cls.ClassName, Name]);
end;

function TModelInfo.FindRelation(const Name: string): TRelationDef;
begin
  for Result in Relations do
    if SameText(Result.FName, Name) or SameText(Result.FSnake, Name) then Exit;
  Result := nil;
end;

function TModelInfo.Relation(const Name: string): TRelationDef;
begin
  Result := FindRelation(Name);
  if Result = nil then raise EModel.CreateFmt('%s has no relation %s', [Cls.ClassName, Name]);
  Result.Resolve;
end;

function TModelInfo.UsesSoftDeletes: Boolean;
begin
  Result := FDeleted >= 0;
end;

function TModelInfo.KeyColumn: string;
begin
  if FKey < 0 then raise EModel.Create(Cls.ClassName + ' has no primary key');
  Result := Props[FKey].Col;
end;

function TModelInfo.KeyType: string;
begin
  if Props[NeedProp(KeyColumn)].Kind <> pkText then Result := 'int'
  else if FUlid then Result := 'ulid'
  else Result := 'uuid';
end;

function TModelInfo.DeletedAtColumn: string;
begin
  if FDeleted < 0 then raise EModel.Create(Cls.ClassName + ' does not use soft delete');
  Result := Props[FDeleted].Col;
end;

procedure TModelInfo.Pend(const Names: array of string; Op: Integer);
var
  Name: string;
begin
  for Name in Names do
  begin
    SetLength(FPending, Length(FPending) + 1);
    FPending[High(FPending)].Name := Name;
    Integer(FPending[High(FPending)].Op) := Op;
  end;
end;

procedure TModelInfo.Table(const Name: string);
begin
  TableName := Name;
end;

procedure TModelInfo.Connection(const Name: string);
begin
  FConnection := Name;
end;

procedure TModelInfo.PrimaryKey(const Prop: string);
begin
  FKeyName := Prop;
end;

procedure TModelInfo.WithoutIncrementing;
begin
  FIncrementing := False;
end;

procedure TModelInfo.HasUuids;
begin
  HasUuids([FKeyName]);
end;

procedure TModelInfo.HasUuids(const Names: array of string);
var
  Name: string;
begin
  for Name in Names do AddName(FUniqueNames, Name);
end;

procedure TModelInfo.HasUlids;
begin
  FUlid := True;
  HasUuids;
end;

procedure TModelInfo.HasUlids(const Names: array of string);
begin
  FUlid := True;
  HasUuids(Names);
end;

procedure TModelInfo.Column(const Prop, Col: string);
begin
  Pend([Prop], Ord(poColumn));
  FPending[High(FPending)].Arg := Col;
end;

procedure TModelInfo.Timestamps(const CreatedProp, UpdatedProp: string);
begin
  FCreatedName := CreatedProp;
  FUpdatedName := UpdatedProp;
end;

procedure TModelInfo.WithoutTimestamps;
begin
  FTimestamps := False;
end;

procedure TModelInfo.SoftDeletes(const Prop: string);
begin
  FDeletedName := Prop;
end;

procedure TModelInfo.Fillable(const Names: array of string);
begin
  FFillableSet := True;
  Pend(Names, Ord(poFillable));
end;

procedure TModelInfo.Guarded(const Names: array of string);
begin
  FUnguarded := True;
  Pend(Names, Ord(poGuarded));
end;

procedure TModelInfo.Unguarded;
begin
  FUnguarded := True;
end;

procedure TModelInfo.Hidden(const Names: array of string);
begin
  Pend(Names, Ord(poHidden));
end;

procedure TModelInfo.Visible(const Names: array of string);
begin
  FVisibleSet := True;
  Pend(Names, Ord(poVisible));
end;

procedure TModelInfo.Appends(const Names: array of string);
begin
  Pend(Names, Ord(poAppend));
end;

procedure TModelInfo.Cast(const Prop, Kind: string);
begin
  Pend([Prop], Ord(poCast));
  FPending[High(FPending)].Arg := Kind;
end;

procedure TModelInfo.Casts(const Pairs: array of string);
var
  I: Integer;
begin
  if Odd(Length(Pairs)) then raise EModel.Create('Casts expects pairs: property, type');
  for I := 0 to High(Pairs) div 2 do Cast(Pairs[I * 2], Pairs[I * 2 + 1]);
end;

procedure TModelInfo.Default(const Prop: string; const Value: TDbValue);
begin
  Pend([Prop], Ord(poDefault));
  FPending[High(FPending)].Value := Value;
end;

procedure TModelInfo.DateFormat(const Format: string);
begin
  FDateFormat := Format;
end;

procedure TModelInfo.Aggregate(const Prop: string);
begin
  Pend([Prop], Ord(poExtra));
end;

procedure TModelInfo.Touches(const Relations_: array of string);
var
  Name: string;
begin
  for Name in Relations_ do AddName(FTouches, Name);
end;

procedure TModelInfo.Include(const Relations_: array of string);
var
  Name: string;
begin
  for Name in Relations_ do AddName(FIncludes, Name);
end;

procedure TModelInfo.PerPage(Count: Integer);
begin
  FPerPage := Count;
end;

procedure TModelInfo.RouteKey(const Prop: string);
begin
  FRouteKey := Prop;
end;

procedure TModelInfo.GlobalScope(const Name: string; Proc: CodePointer);
begin
  SetLength(FScopes, Length(FScopes) + 1);
  FScopes[High(FScopes)].Name := Name;
  FScopes[High(FScopes)].Proc := Proc;
end;

function EnumNames(Info: PTypeInfo): TStringArray;
var
  Data: PTypeData;
  I: Integer;
begin
  Data := GetTypeData(Info);
  Result := nil;
  if Data^.MinValue <> 0 then raise EModel.Create('Enum must start at zero: ' + Info^.Name);
  SetLength(Result, Data^.MaxValue + 1);
  for I := 0 to Data^.MaxValue do Result[I] := GetEnumName(Info, I);
end;

{ Field arrives as TClass(nil).FField: the address is the position of the field itself }
procedure TModelInfo.AddNullable(const Prop: string; T_: PTypeInfo; Size: Integer; Offset: Pointer);
var
  CurrentProp: TModelProp;
  Index, J: Integer;
begin
  if PtrUInt(Offset) > 1 shl 20 then
    raise EModel.CreateFmt('Use Model.Nullable<Type>(''%s'', %s(nil).F%s)', [Prop, Cls.ClassName, Prop]);
  if PropOf(Prop) >= 0 then raise EModel.Create('Duplicate property: ' + Prop);
  CurrentProp := System.Default(TModelProp);
  CurrentProp.Name := Prop;
  CurrentProp.Col := SnakeCase(Prop);
  case T_^.Kind of
    tkInt64, tkQWord: CurrentProp.Kind := pkInt64;
    tkInteger:
      if GetTypeData(T_)^.OrdType = otSLong then CurrentProp.Kind := pkInt32
      else raise EModel.CreateFmt('%s.%s: use TNullable<Integer> or <Int64>', [Cls.ClassName, Prop]);
    tkBool: CurrentProp.Kind := pkBool;
    tkAString: CurrentProp.Kind := pkText;
    tkEnumeration:
      begin
        CurrentProp.Kind := pkEnum;
        CurrentProp.Names := EnumNames(T_);
      end;
    tkFloat:
      if T_ = TypeInfo(TDateTime) then CurrentProp.Kind := pkDateTime
      else if T_ = TypeInfo(TDate) then CurrentProp.Kind := pkDate
      else if GetTypeData(T_)^.FloatType = ftCurr then CurrentProp.Kind := pkMoney
      else if GetTypeData(T_)^.FloatType = ftDouble then CurrentProp.Kind := pkDouble
      else raise EModel.CreateFmt('%s.%s: use TNullable<Double> or <Currency>', [Cls.ClassName, Prop]);
  else
    raise EModel.CreateFmt('%s.%s: type not supported in TNullable', [Cls.ClassName, Prop]);
  end;
  CurrentProp.Size := Size;
  CurrentProp.Direct := True;
  CurrentProp.IsNullable := True;
  CurrentProp.Offset := PtrUInt(Offset);
  CurrentProp.HasOffset := CurrentProp.Offset + PtrUInt(Size); { FHas comes right after FValue }
  { goes in the order in which the field was declared }
  Index := 0;
  while (Index < Length(Props)) and (not Props[Index].Direct or (Props[Index].Offset < CurrentProp.Offset)) do Inc(Index);
  SetLength(Props, Length(Props) + 1);
  for J := High(Props) downto Index + 1 do Props[J] := Props[J - 1];
  Props[Index] := CurrentProp;
end;

generic procedure TModelInfo.Nullable<T>(const Prop: string; var Field: specialize TNullable<T>);
begin
  AddNullable(Prop, TypeInfo(T), SizeOf(T), @Field);
end;

function TModelInfo.AddRelation(const Name: string; Kind: TRelationKind; ATarget: TModelClass): TRelationDef;
begin
  Result := FindRelation(Name);
  if Result = nil then
  begin
    if Length(Relations) >= 64 then raise EModel.Create('Too many relations in ' + Cls.ClassName);
    Result := TRelationDef.Create;
    SetLength(Relations, Length(Relations) + 1);
    Relations[High(Relations)] := Result;
    Result.FOwner := Self;
    Result.FIndex := High(Relations);
    Result.FName := Name;
    Result.FSnake := SnakeCase(Name);
    Result.FPrefix := JsonString(Result.FSnake) + ':';
    Result.FOffset := -1;
    Result.FListClass := TModelCollection;
    Result.FPivotName := 'pivot';
  end;
  Result.FAuto := False;
  Result.FKind := Kind;
  if ATarget <> nil then
  begin
    if (Result.FTarget <> nil) and (Result.FOffset >= 0) and not ATarget.InheritsFrom(Result.FTarget) then
      Result.Fail('the property is of type ' + Result.FTarget.ClassName + ', not ' + ATarget.ClassName);
    Result.FTarget := ATarget;
  end;
end;

function TModelInfo.HasOne(const Name: string; Target: TModelClass): TRelationDef;
begin
  Result := AddRelation(Name, rkHasOne, Target);
end;

function TModelInfo.HasMany(const Name: string; Target: TModelClass): TRelationDef;
begin
  Result := AddRelation(Name, rkHasMany, Target);
end;

function TModelInfo.BelongsTo(const Name: string; Target: TModelClass): TRelationDef;
begin
  Result := AddRelation(Name, rkBelongsTo, Target);
end;

function TModelInfo.BelongsToMany(const Name: string; Target: TModelClass): TRelationDef;
begin
  Result := AddRelation(Name, rkBelongsToMany, Target);
end;

function TModelInfo.HasOneThrough(const Name: string; Target, Through: TModelClass): TRelationDef;
begin
  Result := AddRelation(Name, rkHasOneThrough, Target);
  Result.FThrough := Through;
end;

function TModelInfo.HasManyThrough(const Name: string; Target, Through: TModelClass): TRelationDef;
begin
  Result := AddRelation(Name, rkHasManyThrough, Target);
  Result.FThrough := Through;
end;

procedure SetMorph(Relation: TRelationDef; const Morph: string);
begin
  Relation.FMorphName := Morph;
  Relation.FMorphType := Morph + '_type';
  Relation.FMorphId := Morph + '_id';
end;

function TModelInfo.MorphOne(const Name: string; Target: TModelClass; const Morph: string): TRelationDef;
begin
  Result := AddRelation(Name, rkMorphOne, Target);
  SetMorph(Result, Morph);
end;

function TModelInfo.MorphMany(const Name: string; Target: TModelClass; const Morph: string): TRelationDef;
begin
  Result := AddRelation(Name, rkMorphMany, Target);
  SetMorph(Result, Morph);
end;

function TModelInfo.MorphTo(const Name: string; const Morph: string): TRelationDef;
begin
  Result := AddRelation(Name, rkMorphTo, nil);
  if Morph = '' then SetMorph(Result, Result.FSnake) else SetMorph(Result, Morph);
end;

function TModelInfo.MorphToMany(const Name: string; Target: TModelClass; const Morph: string): TRelationDef;
begin
  Result := AddRelation(Name, rkMorphToMany, Target);
  SetMorph(Result, Morph);
end;

function TModelInfo.MorphedByMany(const Name: string; Target: TModelClass; const Morph: string): TRelationDef;
begin
  Result := AddRelation(Name, rkMorphedByMany, Target);
  SetMorph(Result, Morph);
end;

procedure ParseCast(Prop: PModelProp; const Kind, Where: string);
var
  Name, Arg: string;
  Position: Integer;
begin
  Position := Pos(':', Kind);
  if Position = 0 then
  begin
    Name := LowerCase(Kind);
    Arg := '';
  end
  else
  begin
    Name := LowerCase(Copy(Kind, 1, Position - 1));
    Arg := Copy(Kind, Position + 1, MaxInt);
  end;
  if (Name = 'hashed') or (Name = 'encrypted') then
  begin
    if Prop^.Kind <> pkText then raise EModel.Create(Where + ': ' + Name + ' only applies to text');
    if Name = 'hashed' then Prop^.Cast := ckHashed else Prop^.Cast := ckEncrypted;
  end
  else if Name = 'decimal' then
  begin
    if not (Prop^.Kind in [pkMoney, pkDouble]) then raise EModel.Create(Where + ': decimal needs Currency or Double');
    Prop^.Cast := ckDecimal;
    Prop^.Decimals := StrToIntDef(Arg, 2);
    if (Prop^.Decimals < 0) or (Prop^.Decimals > 4) then raise EModel.Create(Where + ': decimal accepts 0 to 4 decimal places');
  end
  else if ((Name = 'date') or (Name = 'datetime')) and (Prop^.Kind in [pkDate, pkDateTime]) then
  begin
    if Arg = '' then Exit;
    Prop^.Cast := ckFormat;
    Prop^.CastArg := Arg;
  end
  else
    { integer, boolean, string, array, object, json, enum... are already the property type }
    raise EModel.CreateFmt('%s: unknown cast %s. The property type already handles simple casts', [Where, Kind]);
end;

{ resolves what depends on Configure }
procedure TModelInfo.Finish;
var
  I, J, Index: Integer;
  Dialect: TDbDialect;
  Definition: TRelationDef;
  UniqueName: string;
  Hit: Boolean;

  function Need(const Name: string): Integer;
  begin
    if Name = '' then Result := -1 else Result := NeedProp(Name);
  end;

begin
  Db := Clermont.Db.Db.Connection(FConnection);
  Dialect := Db.Dialect;
  QTable := QuoteName(Dialect, TableName);
  for I := 0 to High(FPending) do
    if FPending[I].Op = poColumn then Props[NeedProp(FPending[I].Name)].Col := FPending[I].Arg;

  if FTimestamps then
  begin
    if (FCreatedName = '') and (PropOf('created_at') >= 0) then FCreatedName := 'created_at';
    if (FUpdatedName = '') and (PropOf('updated_at') >= 0) then FUpdatedName := 'updated_at';
  end
  else
  begin
    FCreatedName := '';
    FUpdatedName := '';
  end;
  if PropOf(FKeyName) >= 0 then FKey := PropOf(FKeyName)
  else if FKeyName = 'id' then FKey := -1
  else NeedProp(FKeyName);
  FCreated := Need(FCreatedName);
  FUpdated := Need(FUpdatedName);
  FDeleted := Need(FDeletedName);
  if (FKey >= 0) and (Props[FKey].Kind = pkText) then FIncrementing := False;

  for I := 0 to High(Props) do
  begin
    Props[I].Fillable := FUnguarded;
    Props[I].Hidden := FVisibleSet;
    if (Props[I].Kind = pkDateTime) and (FDateFormat <> '') then
    begin
      Props[I].Cast := ckFormat;
      Props[I].CastArg := FDateFormat;
    end;
  end;
  for I := 0 to High(Accessors) do Accessors[I].Hidden := FVisibleSet;
  for Definition in Relations do Definition.FHidden := FVisibleSet;

  for I := 0 to High(FPending) do
  begin
    UniqueName := FPending[I].Name;
    Index := PropOf(UniqueName);
    case FPending[I].Op of
      poFillable: Props[NeedProp(UniqueName)].Fillable := True;
      poGuarded:
        if UniqueName = '*' then
        begin
          FFillableSet := False;
          FUnguarded := False;
          for J := 0 to High(Props) do Props[J].Fillable := False;
        end
        else
          Props[NeedProp(UniqueName)].Fillable := False;
      poCast: ParseCast(@Props[NeedProp(UniqueName)], FPending[I].Arg, Cls.ClassName + '.' + UniqueName);
      poExtra: Props[NeedProp(UniqueName)].IsExtra := True;
      poDefault:
        begin
          SetLength(FDefaults, Length(FDefaults) + 1);
          FDefaults[High(FDefaults)] := FPending[I];
          NeedProp(UniqueName);
        end;
      poHidden, poVisible, poAppend:
        begin
          Hit := False;
          if Index >= 0 then
          begin
            Hit := FPending[I].Op <> poAppend;
            if Hit then Props[Index].Hidden := FPending[I].Op = poHidden;
          end;
          for J := 0 to High(Accessors) do
            if SameText(Accessors[J].Name, UniqueName) or SameText(SnakeCase(Accessors[J].Name), UniqueName) then
            begin
              Hit := True;
              if FPending[I].Op = poAppend then Accessors[J].Append := True
              else Accessors[J].Hidden := FPending[I].Op = poHidden;
            end;
          Definition := FindRelation(UniqueName);
          if (Definition <> nil) and (FPending[I].Op <> poAppend) then
          begin
            Hit := True;
            Definition.FHidden := FPending[I].Op = poHidden;
          end;
          if not Hit then raise EModel.CreateFmt('%s has no %s', [Cls.ClassName, UniqueName]);
        end;
    end;
  end;
  FPending := nil;

  for UniqueName in FUniqueNames do
  begin
    I := NeedProp(UniqueName);
    if Props[I].Kind <> pkText then raise EModel.CreateFmt('%s.%s: UUID and ULID need string', [Cls.ClassName, UniqueName]);
    SetLength(FUnique, Length(FUnique) + 1);
    FUnique[High(FUnique)] := I;
  end;

  SelectCols := '';
  for I := 0 to High(Props) do
  begin
    Props[I].Quoted := QuoteName(Dialect, Props[I].Col);
    Props[I].Prefix := JsonString(Props[I].Col) + ':';
    FEncrypted := FEncrypted or (Props[I].Cast = ckEncrypted);
    FHashed := FHashed or (Props[I].Cast = ckHashed);
    if Props[I].IsExtra then Continue;
    if SelectCols <> '' then SelectCols := SelectCols + ', ';
    SelectCols := SelectCols + MarkTable + '.' + Props[I].Quoted;
  end;
  if SelectCols = '' then raise EModel.Create(Cls.ClassName + ' has no published properties');
  if FKey >= 0 then
  begin
    FFindSql := 'SELECT ' + StringReplace(SelectCols, MarkTable, QTable, [rfReplaceAll]) + ' FROM ' + QTable +
      ' WHERE ' + Props[FKey].Quoted + ' = ?';
    if FDeleted >= 0 then FFindSql := FFindSql + ' AND ' + Props[FDeleted].Quoted + ' IS NULL';
    FFindSql := Dialect.Finish(FFindSql + ' LIMIT 1');
  end;

  for Definition in Relations do
  begin
    { not declared: <relation>_id here = belongs to; otherwise the other side points here }
    if (Definition.FKind = rkBelongsTo) and (Definition.FForeignKey = '') then
    begin
      Definition.FForeignKey := Definition.FSnake + '_id';
      if (PropOf(Definition.FForeignKey) < 0) and Definition.FAuto then
      begin
        Definition.FKind := rkHasOne;
        Definition.FForeignKey := '';
      end;
    end;
    if (Definition.FKind <> rkMorphTo) and (Definition.FTarget = nil) then
      Definition.Fail('declare the relation in Configure, for example Model.HasMany(''' + Definition.FName + ''', TOther)');
    if Definition.FKind = rkBelongsTo then Index := PropOf(Definition.FForeignKey)
    else if Definition.FKind = rkMorphTo then Index := PropOf(Definition.FMorphId)
    else Index := -1;
    if Index >= 0 then Props[Index].IsForeign := True;
  end;
  for UniqueName in FTouches do
    if FindRelation(UniqueName) = nil then raise EModel.CreateFmt('Touches: %s has no relation %s', [Cls.ClassName, UniqueName]);
end;

function OrdBytes(Info: PTypeInfo): Integer;
begin
  case GetTypeData(Info)^.OrdType of
    otSByte, otUByte: Result := 1;
    otSWord, otUWord: Result := 2;
    otSLong, otULong: Result := 4;
  else
    Result := 8;
  end;
end;

procedure DescribeProp(Info: TModelInfo; Prop: PPropInfo);
var
  Props: PModelProp;
  Data: PTypeData;
begin
  SetLength(Info.Props, Length(Info.Props) + 1);
  Props := @Info.Props[High(Info.Props)];
  Props^.Name := Prop^.Name;
  Props^.Col := SnakeCase(Prop^.Name);
  Props^.Info := Prop;
  Props^.Offset := PtrUInt(Prop^.GetProc);
  Props^.Direct := ((Prop^.PropProcs and 3) = ptField) and (((Prop^.PropProcs shr 2) and 3) = ptField) and
    (Prop^.GetProc = Prop^.SetProc);
  Data := GetTypeData(Prop^.PropType);
  case Prop^.PropType^.Kind of
    tkInteger: if Props^.Direct and (Data^.OrdType = otSLong) then Props^.Kind := pkInt32 else Props^.Kind := pkAnyInt;
    tkInt64, tkQWord: if Props^.Direct then Props^.Kind := pkInt64 else Props^.Kind := pkAnyInt;
    tkBool:
      begin
        Props^.Kind := pkBool;
        Props^.Size := OrdBytes(Prop^.PropType);
      end;
    tkEnumeration:
      begin
        Props^.Kind := pkEnum;
        Props^.Size := OrdBytes(Prop^.PropType);
        Props^.Names := EnumNames(Prop^.PropType);
      end;
    tkAString: Props^.Kind := pkText;
    tkFloat:
      if Prop^.PropType = TypeInfo(TDateTime) then Props^.Kind := pkDateTime
      else if Prop^.PropType = TypeInfo(TDate) then Props^.Kind := pkDate
      else if Data^.FloatType = ftCurr then Props^.Kind := pkMoney
      else if Props^.Direct and (Data^.FloatType = ftDouble) then Props^.Kind := pkDouble
      else Props^.Kind := pkAnyFloat;
    tkClass:
      begin
        if not Props^.Direct then
          raise EModel.CreateFmt('%s.%s: TJson must read and write a field directly', [Info.Cls.ClassName, Props^.Name]);
        Props^.Kind := pkJson;
      end;
  else
    raise EModel.CreateFmt('%s.%s: type not supported in a model', [Info.Cls.ClassName, Props^.Name]);
  end;
end;

procedure DescribeRelation(Info: TModelInfo; Prop: PPropInfo; ClassRef: TClass);
var
  Relation: TRelationDef;
  Collection: TModelCollection;
  Target: TModelClass;
begin
  if ClassRef.InheritsFrom(TModelBase) then
  begin
    if ClassRef = TModelBase then Relation := Info.MorphTo(Prop^.Name)
    else Relation := Info.BelongsTo(Prop^.Name, TModelClass(ClassRef));
  end
  else
  begin
    { the item class is only available as a method of the collection }
    Collection := TModelCollectionClass(ClassRef).Create;
    Target := Collection.ItemClass;
    Collection.Free;
    Relation := Info.HasMany(Prop^.Name, Target);
    Relation.FListClass := TModelCollectionClass(ClassRef);
  end;
  Relation.FAuto := True;
  if (Prop^.PropProcs and 3) = ptField then Relation.FOffset := PtrInt(PtrUInt(Prop^.GetProc));
end;

function OverridesRetrieved(Model: TModelClass): Boolean;
var
  Instance, Base: TModelBase;
  Proc, Value: procedure of object;
begin
  { Only the method table matters: the constructor does not run. Compares table with table because, when optimizing,
    FPC replaces the empty methods in it with a single one, different from @TModelBase.Retrieved }
  Instance := TModelBase(Model.NewInstance);
  Base := TModelBase(TModelBase.NewInstance);
  Proc := @Instance.Retrieved;
  Value := @Base.Retrieved;
  Result := TMethod(Proc).Code <> TMethod(Value).Code;
  Base.FreeInstance;
  Instance.FreeInstance;
end;

function BuildInfo(Model: TModelClass): TModelInfo;
var
  List: PPropList;
  I, Count: Integer;
  Prop: PPropInfo;
  ClassRef: TClass;
  ObserverEntry: TObserverEntry;
begin
  Result := TModelInfo.Create;
  List := nil;
  try
    try
      Result.Cls := Model;
      Result.TableName := PluralName(BaseName(Model));
      Result.FKeyName := 'id';
      Result.FIncrementing := True;
      Result.FTimestamps := True;
      Result.FPerPage := 15;
      Count := GetPropList(PTypeInfo(Model.ClassInfo), List);
      for I := 0 to Count - 1 do
      begin
        Prop := List^[I];
        if Prop^.PropType^.Kind = tkClass then
        begin
          ClassRef := GetTypeData(Prop^.PropType)^.ClassType;
          if ClassRef.InheritsFrom(TModelBase) or ClassRef.InheritsFrom(TModelCollection) then DescribeRelation(Result, Prop, ClassRef)
          else if ClassRef.InheritsFrom(TJson) and (Prop^.SetProc <> nil) then DescribeProp(Result, Prop);
          Continue;
        end;
        if Prop^.SetProc <> nil then DescribeProp(Result, Prop)
        else
        begin
          SetLength(Result.Accessors, Length(Result.Accessors) + 1);
          Result.Accessors[High(Result.Accessors)].Name := Prop^.Name;
          Result.Accessors[High(Result.Accessors)].Prefix := JsonString(SnakeCase(Prop^.Name)) + ':';
          Result.Accessors[High(Result.Accessors)].Info := Prop;
        end;
      end;
      Model.Configure(Result);
      Result.Finish;
      Result.FHasRetrieved := OverridesRetrieved(Model);
      Result.FNeedsObject := Result.FHasRetrieved;
      for I := 0 to High(Result.Props) do
        Result.FNeedsObject := Result.FNeedsObject or not (Result.Props[I].Direct or Result.Props[I].Hidden);
      for ObserverEntry in AllObservers do
        if Model.InheritsFrom(ObserverEntry.Cls) then
        begin
          SetLength(Result.FObservers, Length(Result.FObservers) + 1);
          Result.FObservers[High(Result.FObservers)] := ObserverEntry.Observer;
        end;
    finally
      if List <> nil then FreeMem(List);
    end;
  except
    Result.Free;
    raise;
  end;
end;

{ Lock-free read: a published description never changes or leaves the list }
function InfoOf(Model: TModelClass): TModelInfo;
var
  Hash: Integer;
begin
  Hash := (PtrUInt(Model) shr 4) and 255;
  Result := Infos[Hash];
  while Result <> nil do
  begin
    if Result.Cls = Model then Exit;
    Result := Result.FNext;
  end;
  EnterCriticalSection(InfoLock);
  try
    Result := Infos[Hash];
    while Result <> nil do
    begin
      if Result.Cls = Model then Exit;
      Result := Result.FNext;
    end;
    Result := BuildInfo(Model);
    Result.FNext := Infos[Hash];
    WriteBarrier;
    Infos[Hash] := Result;
  finally
    LeaveCriticalSection(InfoLock);
  end;
end;
