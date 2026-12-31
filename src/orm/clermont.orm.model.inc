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
  O: TObserverBase;
  D: TDeferredEvent;
  M: TModelBase;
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
    for O in Info.FObservers do
      if (Event in After) and O.AfterCommit and FInfo.Db.InTransaction then
      begin
        { in an inner scope (Lazy, Chunk) the model dies before the commit: keep a copy in the transaction scope }
        Home := FInfo.Db.TransactionScope;
        Here := SwitchScope(Home);
        try
          if Home = Here then M := Self else M := Snapshot_;
          D := TDeferredEvent.Create;
          D.Observer := O;
          D.Event := Event;
          D.Model := M;
        finally
          SwitchScope(Here);
        end;
        FInfo.Db.AfterCommit(@D.Run);
      end
      else
        O.Handle(Event, Self);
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

function TModelBase.IsNullAt(I: Integer): Boolean;
var
  P: PModelProp;
  A: Pointer;
begin
  { there is almost always a value in a plain field: answers without a local string }
  P := @Info.Props[I];
  if P^.Direct and not P^.IsNullable then
  begin
    A := Pointer(Self) + P^.Offset;
    case P^.Kind of
      pkInt64, pkMoney, pkText: if PInt64(A)^ <> 0 then Exit(False);
      pkInt32: if PLongint(A)^ <> 0 then Exit(False);
      pkDate, pkDateTime, pkDouble: if PDouble(A)^ <> 0 then Exit(False);
      pkBool: if OrdAt(A, P^.Size) <> 0 then Exit(False);
    end;
  end;
  Result := IsEmptyNull(I);
end;

function TModelBase.IsEmptyNull(I: Integer): Boolean;
var
  P: PModelProp;
  N: Int64;
  T: string;
begin
  P := @Info.Props[I];
  if ReadProp(Self, P, N, T) then Exit(True);
  if P^.IsNullable or (N <> 0) or (T <> '') then Exit(False);
  Result := P^.IsForeign or (P^.Kind in [pkDate, pkDateTime]) or
    ((FOrig <> nil) and (FOrig[I].State in [osNull, osSetNull]));
end;

function SameJson(const A, B: string): Boolean;
begin
  Result := A = B;
  { the database rewrites the JSON: compare the content, not the spaces }
  if not Result and (A <> '') then Result := ObjectToJson(ParseJson(A)) = B;
end;

function TModelBase.IsDirtyAt(I: Integer): Boolean;
var
  P: PModelProp;
  N: Int64;
  T: string;
  Null_: Boolean;
begin
  InitOrig;
  P := @FInfo.Props[I];
  if P^.IsExtra then Exit(False);
  Null_ := ReadProp(Self, P, N, T);
  if P^.IsNullable or (P^.Kind = pkJson) then
    case FOrig[I].State of
      osValue:
        if Null_ then Exit(True)
        else if P^.Kind = pkJson then Exit(not SameJson(FOrig[I].Str, T))
        else Exit((N <> FOrig[I].Num) or (T <> FOrig[I].Str));
      osSetNull, osForced: Exit(True);
    else
      Exit(not Null_);
    end;
  case FOrig[I].State of
    osValue: Result := (N <> FOrig[I].Num) or (T <> FOrig[I].Str);
    osSetNull, osForced: Result := True;
  else
    Result := (N <> 0) or (T <> '');
  end;
end;

function TModelBase.ValueAt(I: Integer; Raw: Boolean): TDbValue;
var
  N: Int64;
  T: string;
begin
  if IsNullAt(I) then Exit(DbNull);
  ReadProp(Self, @FInfo.Props[I], N, T);
  Result := ToDbValue(@FInfo.Props[I], N, T, Raw);
end;

function TModelBase.OrigAt(I: Integer): TDbValue;
begin
  if (FOrig = nil) or (FOrig[I].State <> osValue) then Exit(DbNull);
  Result := ToDbValue(@FInfo.Props[I], FOrig[I].Num, FOrig[I].Str, True);
end;

procedure TModelBase.SnapshotAt(I: Integer);
var
  Null_: Boolean;
begin
  Null_ := IsNullAt(I);
  ReadProp(Self, @FInfo.Props[I], FOrig[I].Num, FOrig[I].Str);
  if Null_ then FOrig[I].State := osNull else FOrig[I].State := osValue;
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

procedure TModelBase.SetNow(I: Integer);
begin
  WriteValueTo(Self, @FInfo.Props[I], NowSeconds);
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
procedure TModelBase.Assign(I: Integer; const V: TDbValue);
var
  P: PModelProp;
  C: TDbValue;
  D: TDateTime;
  Zone, Fits: Boolean;
  Code: Integer;
  F: Double;

  procedure Bad(const What: string);
  begin
    raise EAttribute.Create(422, 'The field ' + P^.Col + ' must be ' + What);
  end;

  function IsDigits(const T: string): Boolean;
  var
    K: Integer;
  begin
    Result := T <> '';
    for K := 1 to Length(T) do
      if not (T[K] in ['0'..'9']) and not ((K = 1) and (T[K] = '-') and (Length(T) > 1)) then Exit(False);
  end;

begin
  P := @Info.Props[I];
  InitOrig;
  if V.IsNull then
  begin
    ClearProp(Self, P);
    if FOrig[I].State <> osNull then FOrig[I].State := osSetNull;
    if P^.IsNullable or (P^.Kind = pkJson) then
      if not FExists and (FOrig[I].State = osSetNull) then FOrig[I].State := osNone;
    Exit;
  end;
  if V.Kind = dkRaw then raise EModel.Create('Db.Raw works in the query, not in the object');
  C := V;
  case P^.Kind of
    pkInt32, pkInt64, pkAnyInt:
      begin
        case V.Kind of
          dkInt, dkUInt, dkBool: ;
          dkText:
            begin
              if not IsDigits(V.S) then Bad('an integer');
              Val(V.S, C.I, Code);
              if Code <> 0 then Bad('an integer');
              C.Kind := dkInt;
            end;
          dkFloat, dkDecimal:
            begin
              F := V.AsFloat;
              if (Frac(F) <> 0) or (Abs(F) > 9e15) then Bad('an integer');
              C := Trunc(F);
            end;
        else
          Bad('an integer');
        end;
        if (P^.Kind = pkInt32) and ((C.I > High(LongInt)) or (C.I < Low(LongInt))) then Bad('a smaller integer');
      end;
    pkBool:
      case V.Kind of
        dkBool, dkInt: ;
        dkText:
          if (V.S = '1') or (V.S = 'true') then C := True
          else if (V.S = '0') or (V.S = 'false') or (V.S = '') then C := False
          else Bad('true or false');
      else
        Bad('true or false');
      end;
    pkDouble, pkAnyFloat:
      case V.Kind of
        dkInt, dkUInt, dkFloat: ;
        dkText, dkDecimal:
          begin
            if not TryTextToFloat(V.S, C.D) then Bad('numeric');
            C.Kind := dkFloat;
          end;
      else
        Bad('numeric');
      end;
    pkMoney:
      case V.Kind of
        dkInt, dkUInt, dkFloat:
          begin
            Fits := True;
            try
              V.AsMoney;
            except
              on ERangeError do Fits := False;
            end;
            if not Fits then Bad('a smaller number');
          end;
        dkText, dkDecimal:
          try
            C := V.S;
            C.S := MoneyToText(TextToMoney(PChar(V.S), Length(V.S)));
            C.Kind := dkDecimal;
          except
            on EConvertError do Bad('numeric');
            on ERangeError do Bad('a smaller number');
          end;
      else
        Bad('numeric');
      end;
    pkDate, pkDateTime:
      case V.Kind of
        dkDate, dkDateTime: if P^.Kind = pkDate then C.D := Trunc(V.D);
        dkText:
          begin
            if not ParseIsoDate(V.S, D, Zone) then Bad('a date in the format YYYY-MM-DD');
            { date without time: the written day counts, whatever the time zone ("2026-12-31T00:00:00Z" is the 31st) }
            if P^.Kind = pkDate then ParseIsoDate(Copy(V.S, 1, 10), D)
            { with a time zone: comes in UTC and becomes the application time }
            else if Zone then D := UtcToApp(D);
            C := D;
          end;
      else
        Bad('a date in the format YYYY-MM-DD');
      end;
    pkEnum:
      if V.Kind = dkText then
      begin
        if EnumIndex(P, V.S) < 0 then Bad('a value from the list');
      end
      else if (V.Kind <> dkInt) or (V.I < 0) or (V.I > High(P^.Names)) then Bad('a value from the list');
    pkJson:
      if not (V.Kind in [dkJson, dkText]) then Bad('an object or list')
      else
        try
          ParseJson(V.S);
        except
          on EJson do Bad('valid JSON');
        end;
  else
    if V.Kind = dkJson then Bad('text');
    if V.Kind <> dkText then C := V.AsText;
    if P^.Cast = ckEncrypted then
    begin { the text here is the decrypted one, not the one in the database }
      if P^.IsNullable then PBoolean(Pointer(Self) + P^.HasOffset)^ := True;
      if P^.Direct then PAnsiString(Pointer(Self) + P^.Offset)^ := C.S else SetStrProp(Self, P^.Info, C.S);
      Exit;
    end;
  end;
  WriteValueTo(Self, P, C);
  { zero or empty on purpose in a plain field that was null: it has to count as a value }
  if not P^.IsNullable and (FOrig[I].State in [osNull, osSetNull]) then
    if IsNullAt(I) and not P^.IsForeign and not (P^.Kind in [pkDate, pkDateTime, pkJson]) then
      FOrig[I].State := osForced;
end;

procedure TModelBase.DoFill(const Pairs: array of TDbValue; Force: Boolean);
var
  I, K: Integer;
  Name: string;
begin
  if Odd(Length(Pairs)) then raise EModel.Create('Provide pairs: field, value, field, value...');
  Info;
  I := 0;
  while I < High(Pairs) do
  begin
    Name := Pairs[I].AsText;
    K := FInfo.PropOf(Name);
    if (K < 0) or not (Force or FInfo.Props[K].Fillable or (GuardOff > 0)) then
    begin
      if Force then
        raise EModel.CreateFmt('%s has no property %s', [ClassName, Name]);
      if not FInfo.FFillableSet and not FInfo.FUnguarded then
        raise EMassAssignment.CreateFmt('Add %s to Model.Fillable([...]) to allow mass assignment on %s', [Name, ClassName]);
      if NoSilentDiscard then
        raise EMassAssignment.CreateFmt('Field %s is not in Model.Fillable of %s', [Name, ClassName]);
    end
    else
      Assign(K, Pairs[I + 1]);
    Inc(I, 2);
  end;
end;

procedure TModelBase.ApplyHash;
var
  I: Integer;
  P: PModelProp;
  N: Int64;
  T: string;
  V: TDbValue;
begin
  for I := 0 to High(FInfo.Props) do
  begin
    P := @FInfo.Props[I];
    if (P^.Cast <> ckHashed) or not IsDirtyAt(I) then Continue;
    if ReadProp(Self, P, N, T) or (T = '') then Continue;
    if (HashMake = nil) or (HashIsHashed = nil) then
      raise EModel.Create('Hashed cast without Clermont.Hash: set HashMake and HashIsHashed');
    if HashIsHashed(T) then Continue;
    V := HashMake(T);
    WriteValueTo(Self, P, V);
  end;
end;

{ Empty text that nobody set through Fill: left out of the INSERT, so the column default applies (usually NULL).
  Without this, two records with no email would clash on the unique key. }
function TModelBase.IsUnset(I: Integer): Boolean;
var
  P: PModelProp;
begin
  P := @FInfo.Props[I];
  Result := (P^.Kind = pkText) and not P^.IsNullable and (I <> FInfo.FKey) and
    (FOrig[I].State in [osNone, osNull, osSetNull]) and (ValueAt(I, True).AsText = '');
end;

procedure TModelBase.SetStampsForInsert;
var
  I: Integer;
  V: TDbValue;
begin
  for I in FInfo.FUnique do
    if IsNullAt(I) or (ValueAt(I, True).S = '') then
    begin
      if FInfo.FUlid then V := NewUlid else V := NewUuid7;
      WriteValueTo(Self, @FInfo.Props[I], V);
    end;
end;

function TModelBase.Insert_: Boolean;
var
  I, K: Integer;
  Cols, Marks_, Sql: string;
  P: TDbValues;
  R: TDbResult;
  D: TDbDialect;
  Sink: TScalarSink;
  V: TDbValue;
begin
  SetStampsForInsert;
  if not Fire(evCreating) then Exit(False);
  if StampsOff = 0 then
  begin
    if (FInfo.FCreated >= 0) and not IsDirtyAt(FInfo.FCreated) then SetNow(FInfo.FCreated);
    if (FInfo.FUpdated >= 0) and not IsDirtyAt(FInfo.FUpdated) then SetNow(FInfo.FUpdated);
  end;
  if FInfo.FHashed then ApplyHash;
  D := FInfo.Db.Dialect;
  K := FInfo.FKey;
  Cols := '';
  Marks_ := '';
  P := nil;
  SetLength(P, Length(FInfo.Props));
  R.LastId := 0;
  for I := 0 to High(FInfo.Props) do
  begin
    if FInfo.Props[I].IsExtra then Continue;
    if (I = K) and FInfo.FIncrementing and not IsDirtyAt(I) then Continue; { generated by the database }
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
    P[R.LastId] := ValueAt(I);
    Inc(R.LastId);
  end;
  SetLength(P, R.LastId);
  Sql := 'INSERT INTO ' + FInfo.QTable + ' (' + Cols + ') VALUES (' + Marks_ + ')';
  if FInfo.FIncrementing and (K >= 0) then Sql := Sql + D.ReturningKey(FInfo.Props[K].Quoted);
  Sink := TScalarSink.Create;
  try
    FInfo.Db.Run(D.Finish(Sql), P, Sink, R);
    if Sink.Got then R.LastId := Sink.Value.AsInt;
  finally
    Sink.Free;
  end;
  if FInfo.FIncrementing and (K >= 0) and not IsDirtyAt(K) and (R.LastId <> 0) then
  begin
    V := R.LastId;
    WriteValueTo(Self, @FInfo.Props[K], V);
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
  I, K, N: Integer;
  Sql: string;
  P: TDbValues;
  R: TDbResult;
  M: PModelMore;
begin
  Wrote := False;
  if not IsDirty then Exit(True);
  if not Fire(evUpdating) then Exit(False);
  if FInfo.FHashed then ApplyHash;
  K := FInfo.FKey;
  if K < 0 then raise EModel.Create(ClassName + ' has no primary key');
  if IsDirtyAt(K) then
    raise EModel.Create('The key of an existing record cannot change');
  if FOrig[K].State = osNone then
    raise EModel.Create('To save, the query must return the key (' + FInfo.KeyColumn + ')');
  if (StampsOff = 0) and (FInfo.FUpdated >= 0) and not IsDirtyAt(FInfo.FUpdated) then SetNow(FInfo.FUpdated);
  Sql := '';
  P := nil;
  SetLength(P, Length(FInfo.Props) + 1);
  N := 0;
  M := More;
  M^.Changes := nil;
  for I := 0 to High(FInfo.Props) do
    if IsDirtyAt(I) then
    begin
      if Sql <> '' then Sql := Sql + ', ';
      Sql := Sql + FInfo.Props[I].Quoted + ' = ?';
      P[N] := ValueAt(I);
      SetLength(M^.Changes, N + 1);
      M^.Changes[N].Index := I;
      M^.Changes[N].Before := OrigAt(I);
      Inc(N);
    end;
  if N = 0 then Exit(True);
  P[N] := ValueAt(K);
  SetLength(P, N + 1);
  FInfo.Db.Run(FInfo.Db.Dialect.Finish('UPDATE ' + FInfo.QTable + ' SET ' + Sql + ' WHERE ' + FInfo.Props[K].Quoted + ' = ?'), P, nil, R);
  if R.Affected = 0 then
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
  R: TRelationDef;
  O: TObject;
  I: Integer;
begin
  Result := Save;
  if not Result then Exit;
  if FWriting then Exit; { inverse relation }
  FWriting := True;
  try
    for R in FInfo.Relations do
    begin
      if not IsLoaded(R) then Continue;
      O := GetRelated(R);
      if O = nil then Continue;
      if O is TModelBase then
      begin
        if not TModelBase(O).Push then Exit(False);
      end
      else
        for I := 0 to TManagedList(O).Count - 1 do
          if not TModelBase(TManagedList(O)[I]).Push then Exit(False);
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
  P: TDbValues;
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
    P := Clermont.Db.Driver.DbParams([FInfo.Props[FInfo.FDeleted].Col, ValueAt(FInfo.FDeleted)]);
    if (StampsOff = 0) and (FInfo.FUpdated >= 0) then
    begin
      SetNow(FInfo.FUpdated);
      AddParams(P, [FInfo.Props[FInfo.FUpdated].Col, ValueAt(FInfo.FUpdated)]);
      SnapshotAt(FInfo.FUpdated);
    end;
    Key.Update(P);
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

procedure ReloadModel(M: TModelBase; Lock: Boolean);
var
  Sink: TModelSink;
  Key: TModelQuery;
  Found: Boolean;
begin
  if not M.FExists then raise EModel.Create('Refresh on a record that did not come from the database');
  Key := M.KeyQuery;
  if Lock then Key.DoLock(True);
  Sink := TModelSink.Create;
  try
    Sink.Info := M.FInfo;
    Sink.One := M;
    M.FExists := False;
    M.FLoaded := 0;
    Key.Run(Sink);
    Found := M.FExists;
  finally
    { on an error or a missing row, it is still a record that came from the database: a Save must not become an INSERT }
    M.FExists := True;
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

procedure StepValue(M: TModelBase; const Col: string; const By: TDbValue; const Extra: array of TDbValue; Sign: Integer);
var
  I, K: Integer;
  V, N: TDbValue;
  Key: TModelQuery;
  Also: TDbValues;
  Changes: PModelMore;

  { only these columns went to the database; the other changes are still pending }
  procedure Done(Index: Integer);
  begin
    SetLength(Changes^.Changes, Length(Changes^.Changes) + 1);
    Changes^.Changes[High(Changes^.Changes)].Index := Index;
    Changes^.Changes[High(Changes^.Changes)].Before := M.OrigAt(Index);
    M.SnapshotAt(Index);
  end;

begin
  if not M.FExists then raise EModel.Create('Increment on a record that did not come from the database');
  I := M.Info.NeedProp(Col);
  Key := M.KeyQuery;
  V := M.ValueAt(I);
  if (V.Kind in [dkInt, dkNull]) and (By.Kind = dkInt) then N := V.AsInt + Sign * By.I
  else if (V.Kind in [dkDecimal, dkInt, dkNull]) and (By.Kind in [dkDecimal, dkInt]) then N := V.AsMoney + Sign * By.AsMoney
  else N := V.AsFloat + Sign * By.AsFloat;
  M.Assign(I, N);
  M.DoFill(Extra, True);
  if not M.Fire(evUpdating) then Exit;
  Also := Clermont.Db.Driver.DbParams(Extra);
  if (StampsOff = 0) and (M.FInfo.FUpdated >= 0) then
  begin
    K := 0;
    while (K < Length(Also)) and (M.FInfo.PropOf(Also[K].AsText) <> M.FInfo.FUpdated) do Inc(K, 2);
    if K >= Length(Also) then
    begin
      M.SetNow(M.FInfo.FUpdated);
      AddParams(Also, [M.FInfo.Props[M.FInfo.FUpdated].Col, M.ValueAt(M.FInfo.FUpdated)]);
    end;
  end;
  if Sign > 0 then Key.Increment(Col, By, Also) else Key.Decrement(Col, By, Also);
  Changes := M.More;
  Changes^.Changes := nil;
  Done(I);
  K := 0;
  while K < Length(Also) do
  begin
    Done(M.FInfo.PropOf(Also[K].AsText));
    Inc(K, 2);
  end;
  M.Fire(evUpdated);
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
  N: string;
  R: TRelationDef;
  Owners: TModelQuery;
  Owner: TModelBase;
begin
  if (StampsOff > 0) or (Depth > 16) then Exit;
  for N in FInfo.FTouches do
  begin
    R := FInfo.Relation(N);
    if R.FKind = rkBelongsTo then
    begin
      if IsNullAt(R.FParentProp) then Continue;
      Owners := R.FTarget.UnguardedQuery;
      Owners.DoWhere('AND', R.FLocalKey, '=', ValueAt(R.FParentProp));
      if R.FTargetInfo.FUpdated >= 0 then Owners.Update([R.FTargetInfo.Props[R.FTargetInfo.FUpdated].Col, NowSeconds]);
      { the owner also touches its own }
      if R.FTargetInfo.FTouches = nil then Continue;
      Owner := Owners.FetchFirst(False);
      if Owner <> nil then Owner.TouchOwners(Depth + 1);
    end
    else if R.Many and (R.FTargetInfo.FUpdated >= 0) then
    begin
      Owners := TModelQuery.CreateFor(R.FTarget);
      Owners.InitRelation(R, Self);
      Owners.Update([R.FTargetInfo.Props[R.FTargetInfo.FUpdated].Col, NowSeconds]);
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
  N: string;
begin
  Info;
  Copy_.InitOrig;
  SetLength(Skip_, Length(FInfo.Props));
  for N in Except_ do Skip_[FInfo.NeedProp(N)] := True;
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
