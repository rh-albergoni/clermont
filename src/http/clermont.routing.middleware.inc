{ Middleware configuration: aliases, groups and priority. Part of Clermont.Routing }

{ ---------- TMiddlewareConfig ---------- }

class function TMiddlewareConfig.Spec(Middleware: TMiddlewareClass; const Args: array of string): string;
var
  I: Integer;
begin
  Middlewares.Alias(Middleware.ClassName, Middleware);
  Result := Middleware.ClassName;
  for I := 0 to High(Args) do
  begin
    if I = 0 then Result := Result + ':' else Result := Result + ',';
    Result := Result + Args[I];
  end;
end;

procedure TMiddlewareConfig.Alias(const Name: string; Middleware: TMiddlewareClass);
var
  I: Integer;
begin
  for I := 0 to High(FAliases) do
    if FAliases[I].Name = Name then
    begin
      FAliases[I].Cls := Middleware;
      Exit;
    end;
  SetLength(FAliases, Length(FAliases) + 1);
  FAliases[High(FAliases)].Name := Name;
  FAliases[High(FAliases)].Cls := Middleware;
end;

function TMiddlewareConfig.Find(const Name: string): TMiddlewareClass;
var
  I: Integer;
begin
  for I := 0 to High(FAliases) do
    if FAliases[I].Name = Name then Exit(FAliases[I].Cls);
  Result := nil;
end;

procedure TMiddlewareConfig.Append(Middleware: TMiddlewareClass);
begin
  Push(FGlobal, Spec(Middleware, []));
end;

procedure TMiddlewareConfig.Append(const Text: string);
begin
  Push(FGlobal, Text);
end;

procedure TMiddlewareConfig.Prepend(Middleware: TMiddlewareClass);
begin
  Insert(Spec(Middleware, []), FGlobal, 0);
end;

procedure TMiddlewareConfig.Remove(Middleware: TMiddlewareClass);
var
  I: Integer;
begin
  for I := High(FGlobal) downto 0 do
    if FGlobal[I] = Middleware.ClassName then Delete(FGlobal, I, 1);
end;

procedure TMiddlewareConfig.Replace(Old, New: TMiddlewareClass);
var
  I: Integer;
begin
  for I := 0 to High(FGlobal) do
    if FGlobal[I] = Old.ClassName then FGlobal[I] := Spec(New, []);
end;

function TMiddlewareConfig.GroupIndex(const GroupName: string; MayCreate: Boolean): Integer;
begin
  for Result := 0 to High(FGroups) do
    if FGroups[Result].Name = GroupName then Exit;
  Result := -1;
  if not MayCreate then Exit;
  SetLength(FGroups, Length(FGroups) + 1);
  Result := High(FGroups);
  FGroups[Result].Name := GroupName;
end;

function TMiddlewareConfig.IsGroup(const Name: string): Boolean;
begin
  Result := GroupIndex(Name, False) >= 0;
end;

procedure TMiddlewareConfig.RememberModel(ClassRef: TClass);
begin
  if ModelByName(ClassRef.ClassName) <> nil then Exit;
  SetLength(FModels, Length(FModels) + 1);
  FModels[High(FModels)] := ClassRef;
end;

function TMiddlewareConfig.ModelByName(const AClassName: string): TClass;
var
  I: Integer;
begin
  for I := 0 to High(FModels) do
    if FModels[I].ClassNameIs(AClassName) then Exit(FModels[I]);
  Result := nil;
end;

procedure TMiddlewareConfig.Group(const GroupName: string; const Items: array of string);
var
  Index: Integer;
begin
  Index := GroupIndex(GroupName, True);
  FGroups[Index].Items := nil;
  PushAll(FGroups[Index].Items, Items);
end;

procedure TMiddlewareConfig.AppendToGroup(const GroupName: string; const Items: array of string);
var
  Index: Integer;
begin
  Index := GroupIndex(GroupName, True);
  PushAll(FGroups[Index].Items, Items);
end;

procedure TMiddlewareConfig.PrependToGroup(const GroupName: string; const Items: array of string);
var
  Index: Integer;
  Parts: TStringArray;
begin
  Index := GroupIndex(GroupName, True);
  Parts := nil;
  PushAll(Parts, Items);
  PushAll(Parts, FGroups[Index].Items);
  FGroups[Index].Items := Parts;
end;

procedure TMiddlewareConfig.RemoveFromGroup(const GroupName: string; const Items: array of string);
var
  Index, K: Integer;
begin
  Index := GroupIndex(GroupName, False);
  if Index < 0 then Exit;
  for K := High(FGroups[Index].Items) downto 0 do
    if InList(FGroups[Index].Items[K], Items) then Delete(FGroups[Index].Items, K, 1);
end;

procedure TMiddlewareConfig.Api(const Items: array of string);
begin
  AppendToGroup('api', Items);
end;

procedure TMiddlewareConfig.Priority(const List: array of TMiddlewareClass);
var
  I: Integer;
begin
  FPriority := nil;
  for I := 0 to High(List) do AppendToPriorityList(List[I]);
end;

procedure TMiddlewareConfig.AppendToPriorityList(Middleware: TMiddlewareClass);
begin
  SetLength(FPriority, Length(FPriority) + 1);
  FPriority[High(FPriority)] := Middleware;
end;

procedure TMiddlewareConfig.PrependToPriorityList(Before, Middleware: TMiddlewareClass);
var
  I: Integer;
begin
  for I := 0 to High(FPriority) do
    if FPriority[I] = Before then
    begin
      Insert(Middleware, FPriority, I);
      Exit;
    end;
  AppendToPriorityList(Middleware);
end;

procedure TMiddlewareConfig.ThrottleApi(const Limiter: string);
begin
  PrependToGroup('api', ['throttle:' + Limiter]);
end;

procedure TMiddlewareConfig.TrustProxies(const At: array of string);
begin
  SetTrustedProxies(At);
end;

procedure TMiddlewareConfig.TrimStringsExcept(const Fields: array of string);
begin
  PushAll(TrimExcept, Fields);
end;

function SplitArgs(const Text: string; out Name: string): TStringArray;
var
  Position: Integer;
begin
  Result := nil;
  Position := Pos(':', Text);
  if Position = 0 then
  begin
    Name := Text;
    Exit;
  end;
  Name := Copy(Text, 1, Position - 1);
  if Position < Length(Text) then Result := SplitBy(Copy(Text, Position + 1, MaxInt), ',');
end;

procedure TMiddlewareConfig.Expand(const Spec: string; var List: TMiddlewareSteps; Depth: Integer);
var
  I, Value: Integer;
  Item: string;
  Step: TMiddlewareStep;
  Same: Boolean;
  K: Integer;
begin
  if Depth > 10 then raise ERouting.Create('Middleware group that contains itself: ' + Spec);
  Value := GroupIndex(Spec, False);
  if Value >= 0 then
  begin
    for Item in FGroups[Value].Items do Expand(Item, List, Depth + 1);
    Exit;
  end;
  Step := Default(TMiddlewareStep);
  Step.Args := SplitArgs(Spec, Item);
  Step.Cls := Find(Item);
  if Step.Cls = nil then
    raise ERouting.CreateFmt('Middleware not registered: %s (use Middleware.Alias in bootstrap/app.pas)', [Item]);
  if not Step.Cls.Enabled(Step.Args) then Exit;
  { the same middleware with the same arguments runs only once }
  for I := 0 to High(List) do
  begin
    Same := (List[I].Cls = Step.Cls) and (Length(List[I].Args) = Length(Step.Args));
    if Same then
      for K := 0 to High(Step.Args) do Same := Same and (Step.Args[K] = List[I].Args[K]);
    if Same then Exit;
  end;
  if Step.Cls.InheritsFrom(TBeforeMiddleware) then Step.Before := TBeforeMiddlewareClass(Step.Cls)
  else Step.Plan := Container.PlanOf(Step.Cls);
  Step.Terminates := TerminateOf(Step.Cls) <> TerminateOf(TMiddleware);
  { Terminate needs the object }
  if Step.Terminates then
  begin
    Step.Before := nil;
    Step.Plan := Container.PlanOf(Step.Cls);
  end;
  SetLength(List, Length(List) + 1);
  List[High(List)] := Step;
end;

{ without arguments, removes all variants; with arguments, only the exact match }
procedure TMiddlewareConfig.Exclude(const Spec: string; var List: TMiddlewareSteps);
var
  I, Value: Integer;
  Name, Item: string;
  Middleware: TMiddlewareClass;
  Args: TStringArray;
begin
  Value := GroupIndex(Spec, False);
  if Value >= 0 then
  begin
    for Item in FGroups[Value].Items do Exclude(Item, List);
    Exit;
  end;
  Args := SplitArgs(Spec, Name);
  Middleware := Find(Name);
  if Middleware = nil then raise ERouting.Create('WithoutMiddleware: middleware not registered: ' + Name);
  for I := High(List) downto 0 do
    if List[I].Cls.InheritsFrom(Middleware) and
      ((Args = nil) or (TMiddlewareConfig.Spec(List[I].Cls, List[I].Args) = TMiddlewareConfig.Spec(List[I].Cls, Args))) then
      Delete(List, I, 1);
end;

{ middleware order: one that is in the priority list and appears
  too late moves before the first one that should come after it }
procedure TMiddlewareConfig.Sort(var List: TMiddlewareSteps);
var
  I, Last, LastRank, Remainder: Integer;
  Step: TMiddlewareStep;
  Moved: Boolean;

  function Rank(Middleware: TMiddlewareClass): Integer;
  begin
    for Result := 0 to High(FPriority) do
      if Middleware.InheritsFrom(FPriority[Result]) then Exit;
    Result := -1;
  end;

begin
  repeat
    Moved := False;
    Last := -1;
    LastRank := -1;
    for I := 0 to High(List) do
    begin
      Remainder := Rank(List[I].Cls);
      if Remainder < 0 then Continue;
      if (Last >= 0) and (Remainder < LastRank) then
      begin
        Step := List[I];
        Delete(List, I, 1);
        Insert(Step, List, Last);
        Moved := True;
        Break;
      end;
      Last := I;
      LastRank := Remainder;
    end;
  until not Moved;
end;
