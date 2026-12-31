{ TModelBase: saving, deleting and events. Part of Clermont.Orm }

{ ---------- TModelBase ---------- }

constructor TModelBase.Create;
var
  I: Integer;
begin
  { FInfo set = read from the database, the values come next }
  if FInfo <> nil then Exit;
  Info;
  if FInfo.FDefaults = nil then Exit;
  InitOrig;
  for I := 0 to High(FInfo.FDefaults) do
    Assign(FInfo.NeedProp(FInfo.FDefaults[I].Name), FInfo.FDefaults[I].Value);
end;

destructor TModelBase.Destroy;
begin
  if FMore <> nil then Dispose(FMore);
  inherited Destroy;
end;

class procedure TModelBase.Configure(Model: TModelInfo);
begin
end;

procedure TModelBase.Retrieved;
begin
end;

procedure TModelBase.Creating;
begin
end;

procedure TModelBase.Created;
begin
end;

procedure TModelBase.Updating;
begin
end;

procedure TModelBase.Updated;
begin
end;

procedure TModelBase.Saving;
begin
end;

procedure TModelBase.Saved;
begin
end;

procedure TModelBase.Deleting;
begin
end;

procedure TModelBase.Deleted;
begin
end;

procedure TModelBase.Trashed_;
begin
end;

procedure TModelBase.ForceDeleting;
begin
end;

procedure TModelBase.ForceDeleted;
begin
end;

procedure TModelBase.Restoring;
begin
end;

procedure TModelBase.Restored;
begin
end;

procedure TModelBase.Replicating;
begin
end;

procedure TModelBase.Pruning;
begin
end;

procedure TModelBase.CancelEvent;
begin
  raise EModelCancelled.Create('Operation canceled by a model event');
end;

destructor TDeferredEvent.Destroy;
begin
  Model.Info.Db.ForgetAfterCommit(Self);
  inherited Destroy;
end;

procedure TDeferredEvent.Run;
begin
  Observer.Handle(Event, Model);
end;

function TModelBase.Fire(Event: TModelEvent): Boolean;
const
  After = [evCreated, evUpdated, evSaved, evDeleted, evTrashed, evForceDeleted, evRestored];
var
  Observer: TObserverBase;
  DeferredEvent: TDeferredEvent;
  Model: TModelBase;
  Home, Here: TScope;
begin
  Result := True;
  if EventsOff > 0 then Exit;
  try
    case Event of
      evRetrieved: Retrieved;
      evCreating: Creating;
      evCreated: Created;
      evUpdating: Updating;
      evUpdated: Updated;
      evSaving: Saving;
      evSaved: Saved;
      evDeleting: Deleting;
      evDeleted: Deleted;
      evTrashed: Trashed_;
      evForceDeleting: ForceDeleting;
      evForceDeleted: ForceDeleted;
      evRestoring: Restoring;
      evRestored: Restored;
      evReplicating: Replicating;
    end;
    for Observer in Info.FObservers do
      if (Event in After) and Observer.AfterCommit and FInfo.Db.InTransaction then
      begin
        { in an inner scope (Lazy, Chunk) the model dies before the commit: keep a copy in the transaction scope }
        Home := FInfo.Db.TransactionScope;
        Here := SwitchScope(Home);
        try
          if Home = Here then Model := Self else Model := Snapshot_;
          DeferredEvent := TDeferredEvent.Create;
          DeferredEvent.Observer := Observer;
          DeferredEvent.Event := Event;
          DeferredEvent.Model := Model;
        finally
          SwitchScope(Here);
        end;
        FInfo.Db.AfterCommit(@DeferredEvent.Run);
      end
      else
        Observer.Handle(Event, Self);
    if ModelEventHook <> nil then ModelEventHook(Event, Self);
  except
    on EModelCancelled do
    begin
      if Event in After then raise;
      Result := False;
    end;
  end;
end;

function TModelBase.Info: TModelInfo;
begin
  if FInfo = nil then FInfo := InfoOf(TModelClass(ClassType));
  Result := FInfo;
end;

function TModelBase.More: PModelMore;
begin
  if FMore = nil then
  begin
    New(FMore);
    FMore^.Pivot := nil;
    FMore^.ShowOnly := False;
    FMore^.Through := DbNull;
  end;
  Result := FMore;
end;

procedure TModelBase.InitOrig;
begin
  if FOrig = nil then SetLength(FOrig, Length(Info.Props));
end;

function TModelBase.IsNullAt(Index: Integer): Boolean;
var
  Prop: PModelProp;
  Address: Pointer;
begin
  { there is almost always a value in a plain field: answers without a local string }
  Prop := @Info.Props[Index];
  if Prop^.Direct and not Prop^.IsNullable then
  begin
    Address := Pointer(Self) + Prop^.Offset;
    case Prop^.Kind of
      pkInt64, pkMoney, pkText: if PInt64(Address)^ <> 0 then Exit(False);
      pkInt32: if PLongint(Address)^ <> 0 then Exit(False);
      pkDate, pkDateTime, pkDouble: if PDouble(Address)^ <> 0 then Exit(False);
      pkBool: if OrdAt(Address, Prop^.Size) <> 0 then Exit(False);
    end;
  end;
  Result := IsEmptyNull(Index);
end;

function TModelBase.IsEmptyNull(Index: Integer): Boolean;
var
  Prop: PModelProp;
  Count: Int64;
  Text: string;
begin
  Prop := @Info.Props[Index];
  if ReadProp(Self, Prop, Count, Text) then Exit(True);
  if Prop^.IsNullable or (Count <> 0) or (Text <> '') then Exit(False);
  Result := Prop^.IsForeign or (Prop^.Kind in [pkDate, pkDateTime]) or
    ((FOrig <> nil) and (FOrig[Index].State in [osNull, osSetNull]));
end;

function SameJson(const Left, Right: string): Boolean;
begin
  Result := Left = Right;
  { the database rewrites the JSON: compare the content, not the spaces }
  if not Result and (Left <> '') then Result := ObjectToJson(ParseJson(Left)) = Right;
end;

function TModelBase.IsDirtyAt(Index: Integer): Boolean;
var
  Prop: PModelProp;
  Count: Int64;
  Text: string;
  Null_: Boolean;
begin
  InitOrig;
  Prop := @FInfo.Props[Index];
  if Prop^.IsExtra then Exit(False);
  Null_ := ReadProp(Self, Prop, Count, Text);
  if Prop^.IsNullable or (Prop^.Kind = pkJson) then
    case FOrig[Index].State of
      osValue:
        if Null_ then Exit(True)
        else if Prop^.Kind = pkJson then Exit(not SameJson(FOrig[Index].Str, Text))
        else Exit((Count <> FOrig[Index].Num) or (Text <> FOrig[Index].Str));
      osSetNull, osForced: Exit(True);
    else
      Exit(not Null_);
    end;
  case FOrig[Index].State of
    osValue: Result := (Count <> FOrig[Index].Num) or (Text <> FOrig[Index].Str);
    osSetNull, osForced: Result := True;
  else
    Result := (Count <> 0) or (Text <> '');
  end;
end;

function TModelBase.ValueAt(Index: Integer; Raw: Boolean): TDbValue;
var
  Count: Int64;
  Text: string;
begin
  if IsNullAt(Index) then Exit(DbNull);
  ReadProp(Self, @FInfo.Props[Index], Count, Text);
  Result := ToDbValue(@FInfo.Props[Index], Count, Text, Raw);
end;

function TModelBase.OrigAt(Index: Integer): TDbValue;
begin
  if (FOrig = nil) or (FOrig[Index].State <> osValue) then Exit(DbNull);
  Result := ToDbValue(@FInfo.Props[Index], FOrig[Index].Num, FOrig[Index].Str, True);
end;

procedure TModelBase.SnapshotAt(Index: Integer);
var
  Null_: Boolean;
begin
  Null_ := IsNullAt(Index);
  ReadProp(Self, @FInfo.Props[Index], FOrig[Index].Num, FOrig[Index].Str);
  if Null_ then FOrig[Index].State := osNull else FOrig[Index].State := osValue;
end;

{ the current state becomes the "original" }
procedure TModelBase.Snapshot;
var
  I: Integer;
begin
  InitOrig;
  for I := 0 to High(FOrig) do
    { a column that was not in the Select stays out }
    if not (FExists and not FCreated_ and (FOrig[I].State = osNone) and not IsDirtyAt(I)) then SnapshotAt(I);
end;

procedure TModelBase.SetNow(Index: Integer);
begin
  WriteValueTo(Self, @FInfo.Props[Index], NowSeconds);
end;

{ AppUtcOffset wants the local time, which is what we are looking for: try the offsets from before and after,
  which only differ near a daylight saving time change }
function UtcToApp(Utc: TDateTime): TDateTime;
var
  Before, After: Integer;
begin
  Before := AppUtcOffset(Utc - 1);
  After := AppUtcOffset(Utc + 1);
  Result := Utc + Before / 1440;
  if (Before <> After) and (AppUtcOffset(Result) <> Before) then Result := Utc + After / 1440;
end;

{ assigns with type checking }
procedure TModelBase.Assign(Index: Integer; const Value: TDbValue);
var
  Prop: PModelProp;
  Operand: TDbValue;
  Moment: TDateTime;
  Zone, Fits: Boolean;
  Code: Integer;
  Float: Double;

  procedure Bad(const What: string);
  begin
    raise EAttribute.Create(422, 'The field ' + Prop^.Col + ' must be ' + What);
  end;

  function IsDigits(const Text: string): Boolean;
  var
    K: Integer;
  begin
    Result := Text <> '';
    for K := 1 to Length(Text) do
      if not (Text[K] in ['0'..'9']) and not ((K = 1) and (Text[K] = '-') and (Length(Text) > 1)) then Exit(False);
  end;

begin
  Prop := @Info.Props[Index];
  InitOrig;
  if Value.IsNull then
  begin
    ClearProp(Self, Prop);
    if FOrig[Index].State <> osNull then FOrig[Index].State := osSetNull;
    if Prop^.IsNullable or (Prop^.Kind = pkJson) then
      if not FExists and (FOrig[Index].State = osSetNull) then FOrig[Index].State := osNone;
    Exit;
  end;
  if Value.Kind = dkRaw then raise EModel.Create('Db.Raw works in the query, not in the object');
  Operand := Value;
  case Prop^.Kind of
    pkInt32, pkInt64, pkAnyInt:
      begin
        case Value.Kind of
          dkInt, dkUInt, dkBool: ;
          dkText:
            begin
              if not IsDigits(Value.Text) then Bad('an integer');
              Val(Value.Text, Operand.Int, Code);
              if Code <> 0 then Bad('an integer');
              Operand.Kind := dkInt;
            end;
          dkFloat, dkDecimal:
            begin
              Float := Value.AsFloat;
              if (Frac(Float) <> 0) or (Abs(Float) > 9e15) then Bad('an integer');
              Operand := Trunc(Float);
            end;
        else
          Bad('an integer');
        end;
        if (Prop^.Kind = pkInt32) and ((Operand.Int > High(LongInt)) or (Operand.Int < Low(LongInt))) then Bad('a smaller integer');
      end;
    pkBool:
      case Value.Kind of
        dkBool, dkInt: ;
        dkText:
          if (Value.Text = '1') or (Value.Text = 'true') then Operand := True
          else if (Value.Text = '0') or (Value.Text = 'false') or (Value.Text = '') then Operand := False
          else Bad('true or false');
      else
        Bad('true or false');
      end;
    pkDouble, pkAnyFloat:
      case Value.Kind of
        dkInt, dkUInt, dkFloat: ;
        dkText, dkDecimal:
          begin
            if not TryTextToFloat(Value.Text, Operand.Float) then Bad('numeric');
            Operand.Kind := dkFloat;
          end;
      else
        Bad('numeric');
      end;
    pkMoney:
      case Value.Kind of
        dkInt, dkUInt, dkFloat:
          begin
            Fits := True;
            try
              Value.AsMoney;
            except
              on ERangeError do Fits := False;
            end;
            if not Fits then Bad('a smaller number');
          end;
        dkText, dkDecimal:
          try
            Operand := Value.Text;
            Operand.Text := MoneyToText(TextToMoney(PChar(Value.Text), Length(Value.Text)));
            Operand.Kind := dkDecimal;
          except
            on EConvertError do Bad('numeric');
            on ERangeError do Bad('a smaller number');
          end;
      else
        Bad('numeric');
      end;
    pkDate, pkDateTime:
      case Value.Kind of
        dkDate, dkDateTime: if Prop^.Kind = pkDate then Operand.Float := Trunc(Value.Float);
        dkText:
          begin
            if not ParseIsoDate(Value.Text, Moment, Zone) then Bad('a date in the format YYYY-MM-DD');
            { date without time: the written day counts, whatever the time zone ("2026-12-31T00:00:00Z" is the 31st) }
            if Prop^.Kind = pkDate then ParseIsoDate(Copy(Value.Text, 1, 10), Moment)
            { with a time zone: comes in UTC and becomes the application time }
            else if Zone then Moment := UtcToApp(Moment);
            Operand := Moment;
          end;
      else
        Bad('a date in the format YYYY-MM-DD');
      end;
    pkEnum:
      if Value.Kind = dkText then
      begin
        if EnumIndex(Prop, Value.Text) < 0 then Bad('a value from the list');
      end
      else if (Value.Kind <> dkInt) or (Value.Int < 0) or (Value.Int > High(Prop^.Names)) then Bad('a value from the list');
    pkJson:
      if not (Value.Kind in [dkJson, dkText]) then Bad('an object or list')
      else
        try
          ParseJson(Value.Text);
        except
          on EJson do Bad('valid JSON');
        end;
  else
    if Value.Kind = dkJson then Bad('text');
    if Value.Kind <> dkText then Operand := Value.AsText;
    if Prop^.Cast = ckEncrypted then
    begin { the text here is the decrypted one, not the one in the database }
      if Prop^.IsNullable then PBoolean(Pointer(Self) + Prop^.HasOffset)^ := True;
      if Prop^.Direct then PAnsiString(Pointer(Self) + Prop^.Offset)^ := Operand.Text else SetStrProp(Self, Prop^.Info, Operand.Text);
      Exit;
    end;
  end;
  WriteValueTo(Self, Prop, Operand);
  { zero or empty on purpose in a plain field that was null: it has to count as a value }
  if not Prop^.IsNullable and (FOrig[Index].State in [osNull, osSetNull]) then
    if IsNullAt(Index) and not Prop^.IsForeign and not (Prop^.Kind in [pkDate, pkDateTime, pkJson]) then
      FOrig[Index].State := osForced;
end;

procedure TModelBase.DoFill(const Pairs: array of TDbValue; Force: Boolean);
var
  Index, Slot: Integer;
  Name: string;
begin
  if Odd(Length(Pairs)) then raise EModel.Create('Provide pairs: field, value, field, value...');
  Info;
  Index := 0;
  while Index < High(Pairs) do
  begin
    Name := Pairs[Index].AsText;
    Slot := FInfo.PropOf(Name);
    if (Slot < 0) or not (Force or FInfo.Props[Slot].Fillable or (GuardOff > 0)) then
    begin
      if Force then
        raise EModel.CreateFmt('%s has no property %s', [ClassName, Name]);
      if not FInfo.FFillableSet and not FInfo.FUnguarded then
        raise EMassAssignment.CreateFmt('Add %s to Model.Fillable([...]) to allow mass assignment on %s', [Name, ClassName]);
      if NoSilentDiscard then
        raise EMassAssignment.CreateFmt('Field %s is not in Model.Fillable of %s', [Name, ClassName]);
    end
    else
      Assign(Slot, Pairs[Index + 1]);
    Inc(Index, 2);
  end;
end;

procedure TModelBase.ApplyHash;
var
  I: Integer;
  Prop: PModelProp;
  Count: Int64;
  Text: string;
  Value: TDbValue;
begin
  for I := 0 to High(FInfo.Props) do
  begin
    Prop := @FInfo.Props[I];
    if (Prop^.Cast <> ckHashed) or not IsDirtyAt(I) then Continue;
    if ReadProp(Self, Prop, Count, Text) or (Text = '') then Continue;
    if (HashMake = nil) or (HashIsHashed = nil) then
      raise EModel.Create('Hashed cast without Clermont.Hash: set HashMake and HashIsHashed');
    if HashIsHashed(Text) then Continue;
    Value := HashMake(Text);
    WriteValueTo(Self, Prop, Value);
  end;
end;

{ Empty text that nobody set through Fill: left out of the INSERT, so the column default applies (usually NULL).
  Without this, two records with no email would clash on the unique key. }
function TModelBase.IsUnset(Index: Integer): Boolean;
var
  Prop: PModelProp;
begin
  Prop := @FInfo.Props[Index];
  Result := (Prop^.Kind = pkText) and not Prop^.IsNullable and (Index <> FInfo.FKey) and
    (FOrig[Index].State in [osNone, osNull, osSetNull]) and (ValueAt(Index, True).AsText = '');
end;

procedure TModelBase.SetStampsForInsert;
var
  Index: Integer;
  Ulid: TDbValue;
begin
  for Index in FInfo.FUnique do
    if IsNullAt(Index) or (ValueAt(Index, True).Text = '') then
    begin
      if FInfo.FUlid then Ulid := NewUlid else Ulid := NewUuid7;
      WriteValueTo(Self, @FInfo.Props[Index], Ulid);
    end;
end;

function TModelBase.Insert_: Boolean;
var
  I, Key: Integer;
  Cols, Marks_, Sql: string;
  Params: TDbValues;
  Reply: TDbResult;
  Dialect: TDbDialect;
  Sink: TScalarSink;
  Value: TDbValue;
begin
  SetStampsForInsert;
  if not Fire(evCreating) then Exit(False);
  if StampsOff = 0 then
  begin
    if (FInfo.FCreated >= 0) and not IsDirtyAt(FInfo.FCreated) then SetNow(FInfo.FCreated);
    if (FInfo.FUpdated >= 0) and not IsDirtyAt(FInfo.FUpdated) then SetNow(FInfo.FUpdated);
  end;
  if FInfo.FHashed then ApplyHash;
  Dialect := FInfo.Db.Dialect;
  Key := FInfo.FKey;
  Cols := '';
  Marks_ := '';
  Params := nil;
  SetLength(Params, Length(FInfo.Props));
  Reply.LastId := 0;
  for I := 0 to High(FInfo.Props) do
  begin
    if FInfo.Props[I].IsExtra then Continue;
    if (I = Key) and FInfo.FIncrementing and not IsDirtyAt(I) then Continue; { generated by the database }
    if IsUnset(I) then
    begin
      FOrig[I].State := osNull;
      Continue;
    end;
    if Cols <> '' then
    begin
      Cols := Cols + ', ';
      Marks_ := Marks_ + ', ';
    end;
    Cols := Cols + FInfo.Props[I].Quoted;
    Marks_ := Marks_ + '?';
    Params[Reply.LastId] := ValueAt(I);
    Inc(Reply.LastId);
  end;
  SetLength(Params, Reply.LastId);
  Sql := 'INSERT INTO ' + FInfo.QTable + ' (' + Cols + ') VALUES (' + Marks_ + ')';
  if FInfo.FIncrementing and (Key >= 0) then Sql := Sql + Dialect.ReturningKey(FInfo.Props[Key].Quoted);
  Sink := TScalarSink.Create;
  try
    FInfo.Db.Run(Dialect.Finish(Sql), Params, Sink, Reply);
    if Sink.Got then Reply.LastId := Sink.Value.AsInt;
  finally
    Sink.Free;
  end;
  if FInfo.FIncrementing and (Key >= 0) and not IsDirtyAt(Key) and (Reply.LastId <> 0) then
  begin
    Value := Reply.LastId;
    WriteValueTo(Self, @FInfo.Props[Key], Value);
  end;
  FExists := True;
  FCreated_ := True;
  { not "saved" yet: Created sees what changed, but another save inside it does not repeat the INSERT }
  Snapshot;
  Fire(evCreated);
  Result := True;
end;

function TModelBase.Update_(out Wrote: Boolean): Boolean;
var
  I, Key, Count: Integer;
  Sql: string;
  Params: TDbValues;
  Reply: TDbResult;
  CurrentMore: PModelMore;
begin
  Wrote := False;
  if not IsDirty then Exit(True);
  if not Fire(evUpdating) then Exit(False);
  if FInfo.FHashed then ApplyHash;
  Key := FInfo.FKey;
  if Key < 0 then raise EModel.Create(ClassName + ' has no primary key');
  if IsDirtyAt(Key) then
    raise EModel.Create('The key of an existing record cannot change');
  if FOrig[Key].State = osNone then
    raise EModel.Create('To save, the query must return the key (' + FInfo.KeyColumn + ')');
  if (StampsOff = 0) and (FInfo.FUpdated >= 0) and not IsDirtyAt(FInfo.FUpdated) then SetNow(FInfo.FUpdated);
  Sql := '';
  Params := nil;
  SetLength(Params, Length(FInfo.Props) + 1);
  Count := 0;
  CurrentMore := More;
  CurrentMore^.Changes := nil;
  for I := 0 to High(FInfo.Props) do
    if IsDirtyAt(I) then
    begin
      if Sql <> '' then Sql := Sql + ', ';
      Sql := Sql + FInfo.Props[I].Quoted + ' = ?';
      Params[Count] := ValueAt(I);
      SetLength(CurrentMore^.Changes, Count + 1);
      CurrentMore^.Changes[Count].Index := I;
      CurrentMore^.Changes[Count].Before := OrigAt(I);
      Inc(Count);
    end;
  if Count = 0 then Exit(True);
  Params[Count] := ValueAt(Key);
  SetLength(Params, Count + 1);
  FInfo.Db.Run(FInfo.Db.Dialect.Finish('UPDATE ' + FInfo.QTable + ' SET ' + Sql + ' WHERE ' + FInfo.Props[Key].Quoted + ' = ?'), Params, nil, Reply);
  if Reply.Affected = 0 then
    raise EModelNotFound.Create(404, 'Record not found');
  Snapshot;
  Wrote := True;
  Fire(evUpdated);
  Result := True;
end;

function TModelBase.DoSave(Quietly: Boolean): Boolean;
var
  Wrote: Boolean;
begin
  Info;
  InitOrig;
  if Quietly then Inc(EventsOff);
  try
    if not Fire(evSaving) then Exit(False);
    Wrote := True;
    if FExists then Result := Update_(Wrote) else Result := Insert_;
    if not Result then Exit;
    Fire(evSaved);
    if Wrote and (FInfo.FTouches <> nil) then TouchOwners;
  finally
    if Quietly then Dec(EventsOff);
  end;
end;

function TModelBase.Save: Boolean;
begin
  Result := DoSave(False);
end;

function TModelBase.SaveQuietly: Boolean;
begin
  Result := DoSave(True);
end;

procedure TModelBase.SaveMethod;
begin
  if not DoSave(False) then CancelEvent;
end;

procedure TModelBase.DeleteMethod;
begin
  if not Delete_(False) then CancelEvent;
end;

function TModelBase.SaveOrFail: Boolean;
begin
  try
    Info.Db.Transaction(@SaveMethod);
    Result := True;
  except
    on EModelCancelled do Result := False;
  end;
end;

function TModelBase.DeleteOrFail: Boolean;
begin
  try
    Info.Db.Transaction(@DeleteMethod);
    Result := True;
  except
    on EModelCancelled do Result := False;
  end;
end;

function TModelBase.Push: Boolean;
var
  Relation: TRelationDef;
  Instance: TObject;
  I: Integer;
begin
  Result := Save;
  if not Result then Exit;
  if FWriting then Exit; { inverse relation }
  FWriting := True;
  try
    for Relation in FInfo.Relations do
    begin
      if not IsLoaded(Relation) then Continue;
      Instance := GetRelated(Relation);
      if Instance = nil then Continue;
      if Instance is TModelBase then
      begin
        if not TModelBase(Instance).Push then Exit(False);
      end
      else
        for I := 0 to TManagedList(Instance).Count - 1 do
          if not TModelBase(TManagedList(Instance)[I]).Push then Exit(False);
    end;
  finally
    FWriting := False;
  end;
end;

function TModelBase.Update(const Pairs: array of TDbValue): Boolean;
begin
  if not FExists then Exit(False);
  DoFill(Pairs, False);
  Result := Save;
end;

function TModelBase.Update(Data: TJson): Boolean;
begin
  Result := Update(JsonToPairs(Data));
end;

function TModelBase.UpdateQuietly(const Pairs: array of TDbValue): Boolean;
begin
  if not FExists then Exit(False);
  DoFill(Pairs, False);
  Result := SaveQuietly;
end;

function TModelBase.KeyQuery: TModelQuery;
begin
  if FInfo.FKey < 0 then raise EModel.Create(ClassName + ' has no primary key');
  Result := UnguardedQuery;
  Result.DoWhere('AND', FInfo.KeyColumn, '=', ValueAt(FInfo.FKey));
end;

function TModelBase.Delete_(Force: Boolean): Boolean;
var
  Key: TModelQuery;
  Params: TDbValues;
begin
  if not FExists then Exit(False);
  Info;
  InitOrig;
  if not Fire(evDeleting) then Exit(False);
  if FInfo.FTouches <> nil then TouchOwners;
  Key := KeyQuery;
  if Force or (FInfo.FDeleted < 0) then
  begin
    Key.ForceDelete;
    FExists := False;
  end
  else
  begin
    SetNow(FInfo.FDeleted);
    Params := Clermont.Db.Driver.DbParams([FInfo.Props[FInfo.FDeleted].Col, ValueAt(FInfo.FDeleted)]);
    if (StampsOff = 0) and (FInfo.FUpdated >= 0) then
    begin
      SetNow(FInfo.FUpdated);
      AddParams(Params, [FInfo.Props[FInfo.FUpdated].Col, ValueAt(FInfo.FUpdated)]);
      SnapshotAt(FInfo.FUpdated);
    end;
    Key.Update(Params);
    SnapshotAt(FInfo.FDeleted);
    Fire(evTrashed);
  end;
  Fire(evDeleted);
  Result := True;
end;

function TModelBase.Delete: Boolean;
begin
  Result := Delete_(FForceDeleting);
end;

function TModelBase.DeleteQuietly: Boolean;
begin
  Inc(EventsOff);
  try
    Result := Delete;
  finally
    Dec(EventsOff);
  end;
end;

function TModelBase.ForceDelete: Boolean;
begin
  if not Fire(evForceDeleting) then Exit(False);
  Result := Delete_(True);
  if Result then Fire(evForceDeleted);
end;

function TModelBase.Restore: Boolean;
begin
  if Info.FDeleted < 0 then
    raise EModel.Create(ClassName + ' does not use soft delete');
  if not Fire(evRestoring) then Exit(False);
  Assign(FInfo.FDeleted, DbNull);
  FExists := True;
  Result := Save;
  if Result then Fire(evRestored);
end;

function TModelBase.RestoreQuietly: Boolean;
begin
  Inc(EventsOff);
  try
    Result := Restore;
  finally
    Dec(EventsOff);
  end;
end;

function TModelBase.Trashed: Boolean;
begin
  Result := (Info.FDeleted >= 0) and not IsNullAt(FInfo.FDeleted);
end;

procedure ReloadModel(Model: TModelBase; Lock: Boolean);
var
  Sink: TModelSink;
  Key: TModelQuery;
  Found: Boolean;
begin
  if not Model.FExists then raise EModel.Create('Refresh on a record that did not come from the database');
  Key := Model.KeyQuery;
  if Lock then Key.DoLock(True);
  Sink := TModelSink.Create;
  try
    Sink.Info := Model.FInfo;
    Sink.One := Model;
    Model.FExists := False;
    Model.FLoaded := 0;
    Key.Run(Sink);
    Found := Model.FExists;
  finally
    { on an error or a missing row, it is still a record that came from the database: a Save must not become an INSERT }
    Model.FExists := True;
    Sink.Free;
  end;
  if not Found then raise EModelNotFound.Create(404, 'Record not found');
end;

procedure TModelBase.Refresh;
begin
  Info;
  InitOrig;
  ReloadModel(Self, False);
end;

procedure TModelBase.RefreshForUpdate;
begin
  Info;
  InitOrig;
  ReloadModel(Self, True);
end;

function TModelBase.Touch(const Col: string): Boolean;
begin
  if Col <> '' then SetNow(Info.NeedProp(Col))
  else
  begin
    if Info.FUpdated < 0 then Exit(False);
    SetNow(FInfo.FUpdated);
  end;
  Result := Save;
end;

procedure StepValue(Model: TModelBase; const Col: string; const By: TDbValue; const Extra: array of TDbValue; Sign: Integer);
var
  Prop, Slot: Integer;
  Value, Operand: TDbValue;
  Key: TModelQuery;
  Also: TDbValues;
  Changes: PModelMore;

  { only these columns went to the database; the other changes are still pending }
  procedure Done(Index: Integer);
  begin
    SetLength(Changes^.Changes, Length(Changes^.Changes) + 1);
    Changes^.Changes[High(Changes^.Changes)].Index := Index;
    Changes^.Changes[High(Changes^.Changes)].Before := Model.OrigAt(Index);
    Model.SnapshotAt(Index);
  end;

begin
  if not Model.FExists then raise EModel.Create('Increment on a record that did not come from the database');
  Prop := Model.Info.NeedProp(Col);
  Key := Model.KeyQuery;
  Value := Model.ValueAt(Prop);
  if (Value.Kind in [dkInt, dkNull]) and (By.Kind = dkInt) then Operand := Value.AsInt + Sign * By.Int
  else if (Value.Kind in [dkDecimal, dkInt, dkNull]) and (By.Kind in [dkDecimal, dkInt]) then Operand := Value.AsMoney + Sign * By.AsMoney
  else Operand := Value.AsFloat + Sign * By.AsFloat;
  Model.Assign(Prop, Operand);
  Model.DoFill(Extra, True);
  if not Model.Fire(evUpdating) then Exit;
  Also := Clermont.Db.Driver.DbParams(Extra);
  if (StampsOff = 0) and (Model.FInfo.FUpdated >= 0) then
  begin
    Slot := 0;
    while (Slot < Length(Also)) and (Model.FInfo.PropOf(Also[Slot].AsText) <> Model.FInfo.FUpdated) do Inc(Slot, 2);
    if Slot >= Length(Also) then
    begin
      Model.SetNow(Model.FInfo.FUpdated);
      AddParams(Also, [Model.FInfo.Props[Model.FInfo.FUpdated].Col, Model.ValueAt(Model.FInfo.FUpdated)]);
    end;
  end;
  if Sign > 0 then Key.Increment(Col, By, Also) else Key.Decrement(Col, By, Also);
  Changes := Model.More;
  Changes^.Changes := nil;
  Done(Prop);
  Slot := 0;
  while Slot < Length(Also) do
  begin
    Done(Model.FInfo.PropOf(Also[Slot].AsText));
    Inc(Slot, 2);
  end;
  Model.Fire(evUpdated);
end;

procedure TModelBase.Increment(const Col: string);
begin
  StepValue(Self, Col, 1, [], 1);
end;

procedure TModelBase.Increment(const Col: string; const By: TDbValue);
begin
  StepValue(Self, Col, By, [], 1);
end;

procedure TModelBase.Increment(const Col: string; const By: TDbValue; const Extra: array of TDbValue);
begin
  StepValue(Self, Col, By, Extra, 1);
end;

procedure TModelBase.Decrement(const Col: string);
begin
  StepValue(Self, Col, 1, [], -1);
end;

procedure TModelBase.Decrement(const Col: string; const By: TDbValue);
begin
  StepValue(Self, Col, By, [], -1);
end;

procedure TModelBase.Decrement(const Col: string; const By: TDbValue; const Extra: array of TDbValue);
begin
  StepValue(Self, Col, By, Extra, -1);
end;

procedure TModelBase.TouchOwners(Depth: Integer);
var
  Name: string;
  Relation: TRelationDef;
  Owners: TModelQuery;
  Owner: TModelBase;
begin
  if (StampsOff > 0) or (Depth > 16) then Exit;
  for Name in FInfo.FTouches do
  begin
    Relation := FInfo.Relation(Name);
    if Relation.FKind = rkBelongsTo then
    begin
      if IsNullAt(Relation.FParentProp) then Continue;
      Owners := Relation.FTarget.UnguardedQuery;
      Owners.DoWhere('AND', Relation.FLocalKey, '=', ValueAt(Relation.FParentProp));
      if Relation.FTargetInfo.FUpdated >= 0 then Owners.Update([Relation.FTargetInfo.Props[Relation.FTargetInfo.FUpdated].Col, NowSeconds]);
      { the owner also touches its own }
      if Relation.FTargetInfo.FTouches = nil then Continue;
      Owner := Owners.FetchFirst(False);
      if Owner <> nil then Owner.TouchOwners(Depth + 1);
    end
    else if Relation.Many and (Relation.FTargetInfo.FUpdated >= 0) then
    begin
      Owners := TModelQuery.CreateFor(Relation.FTarget);
      Owners.InitRelation(Relation, Self);
      Owners.Update([Relation.FTargetInfo.Props[Relation.FTargetInfo.FUpdated].Col, NowSeconds]);
    end;
  end;
end;

function TModelBase.Snapshot_: TModelBase;
var
  I: Integer;
begin
  Result := TModelBase(FInfo.Cls.NewInstance);
  Result.FInfo := FInfo;
  Result.Create;
  for I := 0 to High(FInfo.Props) do Result.Assign(I, ValueAt(I, True));
  Result.FOrig := Copy(FOrig);
  Result.FExists := FExists;
  Result.FCreated_ := FCreated_;
  if FMore = nil then Exit;
  Result.More^.Changes := Copy(FMore^.Changes);
  Result.FMore^.Extras := Copy(FMore^.Extras);
end;

procedure TModelBase.DoReplicate(Copy_: TModelBase; const Except_: array of string);
var
  I: Integer;
  Skip_: array of Boolean;
  Name: string;
begin
  Info;
  Copy_.InitOrig;
  SetLength(Skip_, Length(FInfo.Props));
  for Name in Except_ do Skip_[FInfo.NeedProp(Name)] := True;
  for I in FInfo.FUnique do Skip_[I] := True;
  if FInfo.FKey >= 0 then Skip_[FInfo.FKey] := True;
  if FInfo.FCreated >= 0 then Skip_[FInfo.FCreated] := True;
  if FInfo.FUpdated >= 0 then Skip_[FInfo.FUpdated] := True;
  for I := 0 to High(FInfo.Props) do
    if not Skip_[I] and not FInfo.Props[I].IsExtra then Copy_.Assign(I, ValueAt(I, True));
  for I := 0 to High(FInfo.Relations) do
    if IsLoaded(FInfo.Relations[I]) then Copy_.SetRelated(FInfo.Relations[I], GetRelated(FInfo.Relations[I]));
  Copy_.Fire(evReplicating);
end;
