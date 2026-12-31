{ Pivot and relation definitions. Part of Clermont.Orm }

{ ---------- TPivot / TPivotItem ---------- }

function TPivot.GetValue(const Name: string): TDbValue;
var
  I: Integer;
begin
  for I := 0 to High(FNames) do
    if SameText(FNames[I], Name) then Exit(FValues[I]);
  raise EModel.CreateFmt('Table %s did not return column %s: use WithPivot', [FTable, Name]);
end;

{ strips trailing zeros: 10.5000 -> 10.5 }
procedure WriteDecimal(var Writer: TJsonWriter; const Text: string);
var
  Size: Integer;
begin
  Size := Length(Text);
  if Pos('.', Text) > 0 then
  begin
    while Text[Size] = '0' do Dec(Size);
    if Text[Size] = '.' then Dec(Size);
  end;
  Writer.Raw(PChar(Text), Size);
end;

procedure WriteValue(var Writer: TJsonWriter; const Value: TDbValue; AsBool: Boolean);
begin
  case Value.Kind of
    dkNull: Writer.Null;
    dkBool: if Value.Int <> 0 then Writer.Add('true') else Writer.Add('false');
    dkInt:
      if not AsBool then Writer.Int(Value.Int)
      else if Value.Int <> 0 then Writer.Add('true')
      else Writer.Add('false');
    dkUInt: Writer.Add(Value.AsText);
    dkFloat: Writer.Float(Value.Float);
    dkDecimal: WriteDecimal(Writer, Value.Text);
    dkDate: Writer.DateOnly(Value.Float);
    dkDateTime: Writer.Date(Value.Float);
    dkJson: Writer.Add(Value.Text);
  else
    Writer.Text(Value.AsText);
  end;
end;

function TPivot.WriteJson(var Writer: TJsonWriter; Depth: Integer): Boolean;
var
  I: Integer;
begin
  Result := True;
  Writer.Ch('{');
  for I := 0 to High(FNames) do
  begin
    if I > 0 then Writer.Ch(',');
    Writer.Text(FNames[I]);
    Writer.Ch(':');
    WriteValue(Writer, FValues[I], False);
  end;
  Writer.Ch('}');
end;

class operator TPivotItem.:= (Value: Int64): TPivotItem;
begin
  Result.Id := Value;
  Result.Pairs := nil;
end;

class operator TPivotItem.:= (const Value: string): TPivotItem;
begin
  Result.Id := Value;
  Result.Pairs := nil;
end;

class operator TPivotItem.:= (const Value: TDbValue): TPivotItem;
begin
  Result.Id := Value;
  Result.Pairs := nil;
end;

function PivotRow(const Id: TDbValue; const Pairs: array of TDbValue): TPivotItem;
begin
  Result.Id := Id;
  Result.Pairs := Clermont.Db.Driver.DbParams(Pairs);
end;

{ ---------- TRelationDef ---------- }

procedure TRelationDef.Fail(const Msg: string);
begin
  raise EModel.Create(FOwner.Cls.ClassName + '.' + FName + ': ' + Msg);
end;

function TRelationDef.Many: Boolean;
begin
  Result := FKind in [rkHasMany, rkBelongsToMany, rkHasManyThrough, rkMorphMany, rkMorphToMany, rkMorphedByMany];
end;

function TRelationDef.HasPivot: Boolean;
begin
  Result := FKind in [rkBelongsToMany, rkMorphToMany, rkMorphedByMany];
end;

function TRelationDef.PivotCol(const Col: string): string;
begin
  Result := FQTable + '.' + QuoteName(FOwner.Db.Dialect, Col);
end;

function TRelationDef.ForeignKey(const Col: string): TRelationDef;
begin
  FForeignKey := Col;
  Result := Self;
end;

function TRelationDef.LocalKey(const Col: string): TRelationDef;
begin
  FLocalKey := Col;
  Result := Self;
end;

function TRelationDef.Table(const Name: string): TRelationDef;
begin
  FTable := Name;
  Result := Self;
end;

function TRelationDef.RelatedPivotKey(const Col: string): TRelationDef;
begin
  FRelatedKey := Col;
  Result := Self;
end;

function TRelationDef.WithPivot(const Cols: array of string): TRelationDef;
var
  Column: string;
begin
  for Column in Cols do AddName(FPivotCols, Column);
  Result := Self;
end;

function TRelationDef.WithTimestamps: TRelationDef;
begin
  FPivotTimestamps := True;
  AddName(FPivotCols, 'created_at');
  AddName(FPivotCols, 'updated_at');
  Result := Self;
end;

function TRelationDef.PivotAs(const Name: string): TRelationDef;
begin
  FPivotName := Name;
  Result := Self;
end;

function TRelationDef.WherePivot(const Col: string; const Value: TDbValue): TRelationDef;
begin
  Where(Col, Value);
  FRules[High(FRules)].Pivot := True;
  Result := Self;
end;

function TRelationDef.SecondKey(const Col: string): TRelationDef;
begin
  FSecondKey := Col;
  Result := Self;
end;

function TRelationDef.SecondLocalKey(const Col: string): TRelationDef;
begin
  FSecondLocalKey := Col;
  Result := Self;
end;

function TRelationDef.Where(const Col: string; const Value: TDbValue): TRelationDef;
begin
  Result := Where(Col, '=', Value);
end;

function TRelationDef.Where(const Col, Op: string; const Value: TDbValue): TRelationDef;
var
  Size: Integer;
begin
  Size := Length(FRules);
  SetLength(FRules, Size + 1);
  FRules[Size].Col := Col;
  FRules[Size].Op := Op;
  FRules[Size].Value := Value;
  Result := Self;
end;

function TRelationDef.OrderBy(const Col: string): TRelationDef;
begin
  SetLength(FOrders, Length(FOrders) + 1);
  FOrders[High(FOrders)].Col := Col;
  Result := Self;
end;

function TRelationDef.OrderByDesc(const Col: string): TRelationDef;
begin
  Result := OrderBy(Col);
  FOrders[High(FOrders)].Desc := True;
end;

function TRelationDef.WithTrashed: TRelationDef;
begin
  if FKind = rkMorphTo then Fail('WithTrashed does not apply to MorphTo');
  FWithTrashed := True;
  Result := Self;
end;

function TRelationDef.LatestOfMany(const Col: string): TRelationDef;
begin
  FOfManySet := True;
  FOfMany := Col;
  FOfManyDesc := True;
  Result := Self;
end;

function TRelationDef.OldestOfMany(const Col: string): TRelationDef;
begin
  Result := LatestOfMany(Col);
  FOfManyDesc := False;
end;

function TRelationDef.OfMany(const Col, Aggregate: string): TRelationDef;
begin
  if not SameText(Aggregate, 'max') and not SameText(Aggregate, 'min') then Fail('OfMany accepts max or min');
  Result := LatestOfMany(Col);
  FOfManyDesc := SameText(Aggregate, 'max');
end;

function TRelationDef.WithDefault: TRelationDef;
begin
  FDefault := True;
  Result := Self;
end;

function TRelationDef.WithDefault(const Pairs: array of TDbValue): TRelationDef;
begin
  FDefaultPairs := Clermont.Db.Driver.DbParams(Pairs);
  FDefault := True;
  Result := Self;
end;

function TRelationDef.Chaperone: TRelationDef;
begin
  FChaperone := True;
  Result := Self;
end;

{ uses the conventions to fill in what depends on both models; on first use, because they may refer to each other }
procedure TRelationDef.Resolve;
var
  Left, Right: string;

  function PropIn(Info: TModelInfo; const Col, What: string): Integer;
  begin
    Result := Info.PropOf(Col);
    if Result < 0 then Fail(Format('%s has no column %s (%s)', [Info.Cls.ClassName, Col, What]));
  end;

begin
  if FReady <> 0 then Exit;
  EnterCriticalSection(InfoLock);
  try
    if FReady <> 0 then Exit;
    if FKind = rkMorphTo then
    begin
      FParentProp := PropIn(FOwner, FMorphId, 'owner id');
      FTypeProp := PropIn(FOwner, FMorphType, 'owner type');
      WriteBarrier;
      FReady := 1;
      Exit;
    end;
    FTargetInfo := InfoOf(FTarget);
    if (FTargetInfo.Db <> FOwner.Db) and (FKind in [rkBelongsToMany, rkMorphToMany, rkMorphedByMany, rkHasOneThrough, rkHasManyThrough]) then
      Fail('both models must use the same connection');
    Left := BaseName(FOwner.Cls);
    Right := BaseName(FTarget);
    if FKind <> rkBelongsTo then
    begin
      if FLocalKey = '' then FLocalKey := FOwner.KeyColumn;
      FParentProp := PropIn(FOwner, FLocalKey, 'local key');
    end;
    case FKind of
      rkHasOne, rkHasMany:
        begin
          if FForeignKey = '' then FForeignKey := Left + '_id';
          FChildProp := PropIn(FTargetInfo, FForeignKey, 'foreign key');
        end;
      rkBelongsTo:
        begin
          FParentProp := PropIn(FOwner, FForeignKey, 'foreign key');
          if FLocalKey = '' then FLocalKey := FTargetInfo.KeyColumn;
          FChildProp := PropIn(FTargetInfo, FLocalKey, 'owner key');
        end;
      rkMorphOne, rkMorphMany:
        begin
          FChildProp := PropIn(FTargetInfo, FMorphId, 'owner id');
          PropIn(FTargetInfo, FMorphType, 'owner type');
          FMorphValue := MorphNameOf(FOwner.Cls);
        end;
      rkHasOneThrough, rkHasManyThrough:
        begin
          FThroughInfo := InfoOf(FThrough);
          if FForeignKey = '' then FForeignKey := Left + '_id';
          if FSecondKey = '' then FSecondKey := BaseName(FThrough) + '_id';
          if FSecondLocalKey = '' then FSecondLocalKey := FThroughInfo.KeyColumn;
          FQTable := FThroughInfo.QTable;
          if (FThroughInfo.QTable = FTargetInfo.QTable) or (FThroughInfo.QTable = FOwner.QTable) then
            FQTable := FOwner.Db.Dialect.Quote('fw_through');
        end;
      rkBelongsToMany:
        begin
          if FTable = '' then
            if CompareStr(Left, Right) < 0 then FTable := Left + '_' + Right else FTable := Right + '_' + Left;
          if FForeignKey = '' then FForeignKey := Left + '_id';
          if FRelatedKey = '' then FRelatedKey := Right + '_id';
        end;
      rkMorphToMany:
        begin
          if FTable = '' then FTable := PluralName(FMorphName);
          if FForeignKey = '' then FForeignKey := FMorphId;
          if FRelatedKey = '' then FRelatedKey := Right + '_id';
          FMorphValue := MorphNameOf(FOwner.Cls);
        end;
      rkMorphedByMany:
        begin
          if FTable = '' then FTable := PluralName(FMorphName);
          if FForeignKey = '' then FForeignKey := Left + '_id';
          if FRelatedKey = '' then FRelatedKey := FMorphId;
          FMorphValue := MorphNameOf(FTarget);
        end;
    end;
    if HasPivot then FQTable := QuoteName(FOwner.Db.Dialect, FTable);
    WriteBarrier;
    FReady := 1;
  finally
    LeaveCriticalSection(InfoLock);
  end;
end;
