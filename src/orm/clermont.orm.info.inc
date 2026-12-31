{ TModelInfo: what is known about each model class. Part of Clermont.Orm }

{ ---------- TModelInfo ---------- }

destructor TModelInfo.Destroy;
var
  R: TRelationDef;
begin
  for R in Relations do R.Free;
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
  N: string;
begin
  for N in Names do
  begin
    SetLength(FPending, Length(FPending) + 1);
    FPending[High(FPending)].Name := N;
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
  N: string;
begin
  for N in Names do AddName(FUniqueNames, N);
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

procedure TModelInfo.Default(const Prop: string; const V: TDbValue);
begin
  Pend([Prop], Ord(poDefault));
  FPending[High(FPending)].Value := V;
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
  N: string;
begin
  for N in Relations_ do AddName(FTouches, N);
end;

procedure TModelInfo.Include(const Relations_: array of string);
var
  N: string;
begin
  for N in Relations_ do AddName(FIncludes, N);
end;

procedure TModelInfo.PerPage(N: Integer);
begin
  FPerPage := N;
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

function EnumNames(T: PTypeInfo): TStringArray;
var
  D: PTypeData;
  I: Integer;
begin
  D := GetTypeData(T);
  Result := nil;
  if D^.MinValue <> 0 then raise EModel.Create('Enum must start at zero: ' + T^.Name);
  SetLength(Result, D^.MaxValue + 1);
  for I := 0 to D^.MaxValue do Result[I] := GetEnumName(T, I);
end;

{ Field arrives as TClass(nil).FField: the address is the position of the field itself }
procedure TModelInfo.AddNullable(const Prop: string; T_: PTypeInfo; Size: Integer; Offset: Pointer);
var
  P: TModelProp;
  I, J: Integer;
begin
  if PtrUInt(Offset) > 1 shl 20 then
    raise EModel.CreateFmt('Use Model.Nullable<Type>(''%s'', %s(nil).F%s)', [Prop, Cls.ClassName, Prop]);
  if PropOf(Prop) >= 0 then raise EModel.Create('Duplicate property: ' + Prop);
  P := System.Default(TModelProp);
  P.Name := Prop;
  P.Col := SnakeCase(Prop);
  case T_^.Kind of
    tkInt64, tkQWord: P.Kind := pkInt64;
    tkInteger:
      if GetTypeData(T_)^.OrdType = otSLong then P.Kind := pkInt32
      else raise EModel.CreateFmt('%s.%s: use TNullable<Integer> or <Int64>', [Cls.ClassName, Prop]);
    tkBool: P.Kind := pkBool;
    tkAString: P.Kind := pkText;
    tkEnumeration:
      begin
        P.Kind := pkEnum;
        P.Names := EnumNames(T_);
      end;
    tkFloat:
      if T_ = TypeInfo(TDateTime) then P.Kind := pkDateTime
      else if T_ = TypeInfo(TDate) then P.Kind := pkDate
      else if GetTypeData(T_)^.FloatType = ftCurr then P.Kind := pkMoney
      else if GetTypeData(T_)^.FloatType = ftDouble then P.Kind := pkDouble
      else raise EModel.CreateFmt('%s.%s: use TNullable<Double> or <Currency>', [Cls.ClassName, Prop]);
  else
    raise EModel.CreateFmt('%s.%s: type not supported in TNullable', [Cls.ClassName, Prop]);
  end;
  P.Size := Size;
  P.Direct := True;
  P.IsNullable := True;
  P.Offset := PtrUInt(Offset);
  P.HasOffset := P.Offset + PtrUInt(Size); { FHas comes right after FValue }
  { goes in the order in which the field was declared }
  I := 0;
  while (I < Length(Props)) and (not Props[I].Direct or (Props[I].Offset < P.Offset)) do Inc(I);
  SetLength(Props, Length(Props) + 1);
  for J := High(Props) downto I + 1 do Props[J] := Props[J - 1];
  Props[I] := P;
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

procedure SetMorph(R: TRelationDef; const Morph: string);
begin
  R.FMorphName := Morph;
  R.FMorphType := Morph + '_type';
  R.FMorphId := Morph + '_id';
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

procedure ParseCast(P: PModelProp; const Kind, Where: string);
var
  Name, Arg: string;
  I: Integer;
begin
  I := Pos(':', Kind);
  if I = 0 then
  begin
    Name := LowerCase(Kind);
    Arg := '';
  end
  else
  begin
    Name := LowerCase(Copy(Kind, 1, I - 1));
    Arg := Copy(Kind, I + 1, MaxInt);
  end;
  if (Name = 'hashed') or (Name = 'encrypted') then
  begin
    if P^.Kind <> pkText then raise EModel.Create(Where + ': ' + Name + ' only applies to text');
    if Name = 'hashed' then P^.Cast := ckHashed else P^.Cast := ckEncrypted;
  end
  else if Name = 'decimal' then
  begin
    if not (P^.Kind in [pkMoney, pkDouble]) then raise EModel.Create(Where + ': decimal needs Currency or Double');
    P^.Cast := ckDecimal;
    P^.Decimals := StrToIntDef(Arg, 2);
    if (P^.Decimals < 0) or (P^.Decimals > 4) then raise EModel.Create(Where + ': decimal accepts 0 to 4 decimal places');
  end
  else if ((Name = 'date') or (Name = 'datetime')) and (P^.Kind in [pkDate, pkDateTime]) then
  begin
    if Arg = '' then Exit;
    P^.Cast := ckFormat;
    P^.CastArg := Arg;
  end
  else
    { integer, boolean, string, array, object, json, enum... are already the property type }
    raise EModel.CreateFmt('%s: unknown cast %s. The property type already handles simple casts', [Where, Kind]);
end;

{ resolves what depends on Configure }
procedure TModelInfo.Finish;
var
  I, J, K: Integer;
  D: TDbDialect;
  R: TRelationDef;
  N: string;
  Hit: Boolean;

  function Need(const Name: string): Integer;
  begin
    if Name = '' then Result := -1 else Result := NeedProp(Name);
  end;

begin
  Db := Clermont.Db.Db.Connection(FConnection);
  D := Db.Dialect;
  QTable := QuoteName(D, TableName);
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
  for R in Relations do R.FHidden := FVisibleSet;

  for I := 0 to High(FPending) do
  begin
    N := FPending[I].Name;
    K := PropOf(N);
    case FPending[I].Op of
      poFillable: Props[NeedProp(N)].Fillable := True;
      poGuarded:
        if N = '*' then
        begin
          FFillableSet := False;
          FUnguarded := False;
          for J := 0 to High(Props) do Props[J].Fillable := False;
        end
        else
          Props[NeedProp(N)].Fillable := False;
      poCast: ParseCast(@Props[NeedProp(N)], FPending[I].Arg, Cls.ClassName + '.' + N);
      poExtra: Props[NeedProp(N)].IsExtra := True;
      poDefault:
        begin
          SetLength(FDefaults, Length(FDefaults) + 1);
          FDefaults[High(FDefaults)] := FPending[I];
          NeedProp(N);
        end;
      poHidden, poVisible, poAppend:
        begin
          Hit := False;
          if K >= 0 then
          begin
            Hit := FPending[I].Op <> poAppend;
            if Hit then Props[K].Hidden := FPending[I].Op = poHidden;
          end;
          for J := 0 to High(Accessors) do
            if SameText(Accessors[J].Name, N) or SameText(SnakeCase(Accessors[J].Name), N) then
            begin
              Hit := True;
              if FPending[I].Op = poAppend then Accessors[J].Append := True
              else Accessors[J].Hidden := FPending[I].Op = poHidden;
            end;
          R := FindRelation(N);
          if (R <> nil) and (FPending[I].Op <> poAppend) then
          begin
            Hit := True;
            R.FHidden := FPending[I].Op = poHidden;
          end;
          if not Hit then raise EModel.CreateFmt('%s has no %s', [Cls.ClassName, N]);
        end;
    end;
  end;
  FPending := nil;

  for N in FUniqueNames do
  begin
    I := NeedProp(N);
    if Props[I].Kind <> pkText then raise EModel.CreateFmt('%s.%s: UUID and ULID need string', [Cls.ClassName, N]);
    SetLength(FUnique, Length(FUnique) + 1);
    FUnique[High(FUnique)] := I;
  end;

  SelectCols := '';
  for I := 0 to High(Props) do
  begin
    Props[I].Quoted := QuoteName(D, Props[I].Col);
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
    FFindSql := D.Finish(FFindSql + ' LIMIT 1');
  end;

  for R in Relations do
  begin
    { not declared: <relation>_id here = belongs to; otherwise the other side points here }
    if (R.FKind = rkBelongsTo) and (R.FForeignKey = '') then
    begin
      R.FForeignKey := R.FSnake + '_id';
      if (PropOf(R.FForeignKey) < 0) and R.FAuto then
      begin
        R.FKind := rkHasOne;
        R.FForeignKey := '';
      end;
    end;
    if (R.FKind <> rkMorphTo) and (R.FTarget = nil) then
      R.Fail('declare the relation in Configure, for example Model.HasMany(''' + R.FName + ''', TOther)');
    if R.FKind = rkBelongsTo then K := PropOf(R.FForeignKey)
    else if R.FKind = rkMorphTo then K := PropOf(R.FMorphId)
    else K := -1;
    if K >= 0 then Props[K].IsForeign := True;
  end;
  for N in FTouches do
    if FindRelation(N) = nil then raise EModel.CreateFmt('Touches: %s has no relation %s', [Cls.ClassName, N]);
end;

function OrdBytes(T: PTypeInfo): Integer;
begin
  case GetTypeData(T)^.OrdType of
    otSByte, otUByte: Result := 1;
    otSWord, otUWord: Result := 2;
    otSLong, otULong: Result := 4;
  else
    Result := 8;
  end;
end;

procedure DescribeProp(M: TModelInfo; P: PPropInfo);
var
  A: PModelProp;
  T: PTypeData;
begin
  SetLength(M.Props, Length(M.Props) + 1);
  A := @M.Props[High(M.Props)];
  A^.Name := P^.Name;
  A^.Col := SnakeCase(P^.Name);
  A^.Info := P;
  A^.Offset := PtrUInt(P^.GetProc);
  A^.Direct := ((P^.PropProcs and 3) = ptField) and (((P^.PropProcs shr 2) and 3) = ptField) and
    (P^.GetProc = P^.SetProc);
  T := GetTypeData(P^.PropType);
  case P^.PropType^.Kind of
    tkInteger: if A^.Direct and (T^.OrdType = otSLong) then A^.Kind := pkInt32 else A^.Kind := pkAnyInt;
    tkInt64, tkQWord: if A^.Direct then A^.Kind := pkInt64 else A^.Kind := pkAnyInt;
    tkBool:
      begin
        A^.Kind := pkBool;
        A^.Size := OrdBytes(P^.PropType);
      end;
    tkEnumeration:
      begin
        A^.Kind := pkEnum;
        A^.Size := OrdBytes(P^.PropType);
        A^.Names := EnumNames(P^.PropType);
      end;
    tkAString: A^.Kind := pkText;
    tkFloat:
      if P^.PropType = TypeInfo(TDateTime) then A^.Kind := pkDateTime
      else if P^.PropType = TypeInfo(TDate) then A^.Kind := pkDate
      else if T^.FloatType = ftCurr then A^.Kind := pkMoney
      else if A^.Direct and (T^.FloatType = ftDouble) then A^.Kind := pkDouble
      else A^.Kind := pkAnyFloat;
    tkClass:
      begin
        if not A^.Direct then
          raise EModel.CreateFmt('%s.%s: TJson must read and write a field directly', [M.Cls.ClassName, A^.Name]);
        A^.Kind := pkJson;
      end;
  else
    raise EModel.CreateFmt('%s.%s: type not supported in a model', [M.Cls.ClassName, A^.Name]);
  end;
end;

procedure DescribeRelation(M: TModelInfo; P: PPropInfo; K: TClass);
var
  R: TRelationDef;
  C: TModelCollection;
  Target: TModelClass;
begin
  if K.InheritsFrom(TModelBase) then
  begin
    if K = TModelBase then R := M.MorphTo(P^.Name)
    else R := M.BelongsTo(P^.Name, TModelClass(K));
  end
  else
  begin
    { the item class is only available as a method of the collection }
    C := TModelCollectionClass(K).Create;
    Target := C.ItemClass;
    C.Free;
    R := M.HasMany(P^.Name, Target);
    R.FListClass := TModelCollectionClass(K);
  end;
  R.FAuto := True;
  if (P^.PropProcs and 3) = ptField then R.FOffset := PtrInt(PtrUInt(P^.GetProc));
end;

function OverridesRetrieved(C: TModelClass): Boolean;
var
  M, Base: TModelBase;
  P, Q: procedure of object;
begin
  { Only the method table matters: the constructor does not run. Compares table with table because, when optimizing,
    FPC replaces the empty methods in it with a single one, different from @TModelBase.Retrieved }
  M := TModelBase(C.NewInstance);
  Base := TModelBase(TModelBase.NewInstance);
  P := @M.Retrieved;
  Q := @Base.Retrieved;
  Result := TMethod(P).Code <> TMethod(Q).Code;
  Base.FreeInstance;
  M.FreeInstance;
end;

function BuildInfo(C: TModelClass): TModelInfo;
var
  List: PPropList;
  I, N: Integer;
  P: PPropInfo;
  K: TClass;
  O: TObserverEntry;
begin
  Result := TModelInfo.Create;
  List := nil;
  try
    try
      Result.Cls := C;
      Result.TableName := PluralName(BaseName(C));
      Result.FKeyName := 'id';
      Result.FIncrementing := True;
      Result.FTimestamps := True;
      Result.FPerPage := 15;
      N := GetPropList(PTypeInfo(C.ClassInfo), List);
      for I := 0 to N - 1 do
      begin
        P := List^[I];
        if P^.PropType^.Kind = tkClass then
        begin
          K := GetTypeData(P^.PropType)^.ClassType;
          if K.InheritsFrom(TModelBase) or K.InheritsFrom(TModelCollection) then DescribeRelation(Result, P, K)
          else if K.InheritsFrom(TJson) and (P^.SetProc <> nil) then DescribeProp(Result, P);
          Continue;
        end;
        if P^.SetProc <> nil then DescribeProp(Result, P)
        else
        begin
          SetLength(Result.Accessors, Length(Result.Accessors) + 1);
          Result.Accessors[High(Result.Accessors)].Name := P^.Name;
          Result.Accessors[High(Result.Accessors)].Prefix := JsonString(SnakeCase(P^.Name)) + ':';
          Result.Accessors[High(Result.Accessors)].Info := P;
        end;
      end;
      C.Configure(Result);
      Result.Finish;
      Result.FHasRetrieved := OverridesRetrieved(C);
      Result.FNeedsObject := Result.FHasRetrieved;
      for I := 0 to High(Result.Props) do
        Result.FNeedsObject := Result.FNeedsObject or not (Result.Props[I].Direct or Result.Props[I].Hidden);
      for O in AllObservers do
        if C.InheritsFrom(O.Cls) then
        begin
          SetLength(Result.FObservers, Length(Result.FObservers) + 1);
          Result.FObservers[High(Result.FObservers)] := O.Observer;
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
function InfoOf(C: TModelClass): TModelInfo;
var
  H: Integer;
begin
  H := (PtrUInt(C) shr 4) and 255;
  Result := Infos[H];
  while Result <> nil do
  begin
    if Result.Cls = C then Exit;
    Result := Result.FNext;
  end;
  EnterCriticalSection(InfoLock);
  try
    Result := Infos[H];
    while Result <> nil do
    begin
      if Result.Cls = C then Exit;
      Result := Result.FNext;
    end;
    Result := BuildInfo(C);
    Result.FNext := Infos[H];
    WriteBarrier;
    Infos[H] := Result;
  finally
    LeaveCriticalSection(InfoLock);
  end;
end;
