{ Route.Resource and Route.ApiResource. Part of Clermont.Routing }

{ ---------- TResourceRoutes ---------- }

function TResourceRoutes.ParamOf(const Part: string): string;
var
  I: Integer;
begin
  for I := 0 to High(FParams) do
    if FParams[I].Resource = Part then Exit(FParams[I].Param);
  Result := StringReplace(Singular(Part), '-', '_', [rfReplaceAll]);
end;

{ recomputes paths and names from the options }
procedure TResourceRoutes.Rebuild;
var
  Parts, Dirs: TStringArray;
  I, Index: Integer;
  Full, Own, Lead, Tail, FullName, OwnName, Base, Param: string;
  Route: TRoute;
  Member: Boolean;

  function Piece(const Part: string): string;
  var
    First: Integer;
  begin
    Param := ParamOf(Part);
    Result := '{' + Param;
    for First := 0 to High(FFields) do
      if FFields[First].Param = Param then Result := Result + ':' + FFields[First].Field;
    Result := Result + '}';
  end;

begin
  { 'admin/photos.comments': admin is only a prefix }
  Dirs := SplitBy(FResource, '/');
  Lead := '';
  for I := 0 to High(Dirs) - 1 do Lead := JoinPath(Lead, Dirs[I]);
  Parts := SplitBy(Dirs[High(Dirs)], '.');
  Full := '';
  for I := 0 to High(Parts) - 1 do Full := JoinPath(Full, Parts[I] + '/' + Piece(Parts[I]));
  Full := JoinPath(Full, Parts[High(Parts)]);
  Own := Parts[High(Parts)];
  FullName := Dirs[High(Dirs)];
  OwnName := Own;
  if FSingleton then Tail := '' else Tail := '/' + Piece(Own);

  for I := 0 to High(FItems) do
  begin
    Route := FItems[I].Route;
    Member := (FItems[I].Action = 'show') or (FItems[I].Action = 'update') or (FItems[I].Action = 'destroy');
    if FShallow and Member then
    begin
      Base := Own;
      Route.FName := OwnName;
    end
    else
    begin
      Base := Full;
      Route.FName := FullName;
    end;
    if Member then Base := Base + Tail;
    Route.FPath := JoinPath(FAttr.Prefix, JoinPath(Lead, Base));
    if FItems[I].Name <> '' then Route.FName := FItems[I].Name else Route.FName := Route.FName + '.' + FItems[I].Action;
    Route.FName := FAttr.NamePrefix + Route.FName;
    { the models come after the parameters already in the group prefix }
    Index := 0;
    for Param in SplitBy(Route.FPath, '/') do
      if (Param <> '') and (Param[1] = '{') then Inc(Index);
    Route.FFirstModel := Index - Ord(Member and not FSingleton) - FController.ParentCount;
    if FController.ParentCount = 0 then Route.FFirstModel := Index - 1;
    if Route.FFirstModel < 0 then Route.FFirstModel := 0;
  end;
end;

function TResourceRoutes.Each(const Actions: array of string): TFPList;
var
  I, K: Integer;
  Found: Boolean;
  Text: string;
begin
  Result := TFPList.Create;
  try
    for K := 0 to High(Actions) do
    begin
      Text := LowerCase(Actions[K]);
      if Text = 'delete' then Text := 'destroy';
      Found := False;
      for I := 0 to High(FItems) do
        if FItems[I].Action = Text then
        begin
          Result.Add(FItems[I].Route);
          Found := True;
        end;
      if not Found and not InList(Text, ['index', 'store', 'show', 'update', 'destroy']) then
        raise ERouting.CreateFmt('ApiResource %s: unknown action %s', [FResource, Actions[K]]);
    end;
  except
    Result.Free;
    raise;
  end;
end;

function TResourceRoutes.Only(const Actions: array of string): TResourceRoutes;
var
  List: TFPList;
  I: Integer;
begin
  List := Each(Actions);
  try
    for I := 0 to High(FItems) do
      if List.IndexOf(FItems[I].Route) < 0 then FItems[I].Route.FRemoved := True;
  finally
    List.Free;
  end;
  Result := Self;
end;

function TResourceRoutes.Excluding(const Actions: array of string): TResourceRoutes;
var
  List: TFPList;
  I: Integer;
begin
  List := Each(Actions);
  try
    for I := 0 to List.Count - 1 do TRoute(List[I]).FRemoved := True;
  finally
    List.Free;
  end;
  Result := Self;
end;

function TResourceRoutes.Names(const Pairs: array of string): TResourceRoutes;
var
  I, K: Integer;
begin
  if Odd(Length(Pairs)) then raise ERouting.Create('Names expects pairs: action, name');
  for I := 0 to Length(Pairs) div 2 - 1 do
    for K := 0 to High(FItems) do
      if FItems[K].Action = Pairs[I * 2] then FItems[K].Name := Pairs[I * 2 + 1];
  Rebuild;
  Result := Self;
end;

function TResourceRoutes.Names(const BaseName: string): TResourceRoutes;
var
  K: Integer;
begin
  for K := 0 to High(FItems) do FItems[K].Name := BaseName + '.' + FItems[K].Action;
  Rebuild;
  Result := Self;
end;

function TResourceRoutes.Parameters(const Pairs: array of string): TResourceRoutes;
var
  I, Size: Integer;
begin
  if Odd(Length(Pairs)) then raise ERouting.Create('Parameters expects pairs: resource, parameter');
  for I := 0 to Length(Pairs) div 2 - 1 do
  begin
    Size := Length(FParams);
    SetLength(FParams, Size + 1);
    FParams[Size].Resource := Pairs[I * 2];
    FParams[Size].Param := Pairs[I * 2 + 1];
  end;
  Rebuild;
  Result := Self;
end;

function TResourceRoutes.Shallow: TResourceRoutes;
begin
  if FController.ParentCount > 0 then
    raise ERouting.CreateFmt('ApiResource %s: Shallow removes the parent from the URL; use TApiController instead of TNestedApiController', [FResource]);
  FShallow := True;
  Rebuild;
  Result := Self;
end;

function TResourceRoutes.Scoped(const Fields: array of string): TResourceRoutes;
var
  I, Size: Integer;
begin
  if Odd(Length(Fields)) then raise ERouting.Create('Scoped expects pairs: parameter, field');
  for I := 0 to Length(Fields) div 2 - 1 do
  begin
    Size := Length(FFields);
    SetLength(FFields, Size + 1);
    FFields[Size].Param := Fields[I * 2];
    FFields[Size].Field := Fields[I * 2 + 1];
  end;
  for I := 0 to High(FItems) do FItems[I].Route.ScopeBindings;
  Rebuild;
  Result := Self;
end;

function TResourceRoutes.Middleware(const List: array of string): TResourceRoutes;
var
  I: Integer;
begin
  for I := 0 to High(FItems) do FItems[I].Route.Middleware(List);
  Result := Self;
end;

function TResourceRoutes.Middleware(const Name: string): TResourceRoutes;
begin
  Result := Middleware([Name]);
end;

function TResourceRoutes.MiddlewareFor(const Actions, List: array of string): TResourceRoutes;
var
  Entries: TFPList;
  I: Integer;
begin
  Entries := Each(Actions);
  try
    for I := 0 to Entries.Count - 1 do TRoute(Entries[I]).Middleware(List);
  finally
    Entries.Free;
  end;
  Result := Self;
end;

function TResourceRoutes.WithoutMiddleware(const List: array of string): TResourceRoutes;
var
  I: Integer;
begin
  for I := 0 to High(FItems) do FItems[I].Route.WithoutMiddleware(List);
  Result := Self;
end;

function TResourceRoutes.WithoutMiddlewareFor(const Actions, List: array of string): TResourceRoutes;
var
  Entries: TFPList;
  I: Integer;
begin
  Entries := Each(Actions);
  try
    for I := 0 to Entries.Count - 1 do TRoute(Entries[I]).WithoutMiddleware(List);
  finally
    Entries.Free;
  end;
  Result := Self;
end;

function TResourceRoutes.AuthorizeResource(Model: TClass; const Param: string): TResourceRoutes;
const
  Actions: array[0..4] of string = ('index', 'store', 'show', 'update', 'destroy');
  Abilities: array[0..4] of string = ('viewAny', 'create', 'view', 'update', 'delete');
var
  I, K: Integer;
  Path: string;
begin
  if FSingleton then raise ERouting.CreateFmt('%s: ApiSingleton has no model in the URL; use Can on each route', [FResource]);
  Path := Param;
  if Path = '' then Path := ParamOf(Copy(FResource, LastDelimiter('./', FResource) + 1, MaxInt));
  for I := 0 to High(FItems) do
    for K := 0 to 4 do
      if FItems[I].Action = Actions[K] then
        if K < 2 then FItems[I].Route.Can(Abilities[K], Model) else FItems[I].Route.Can(Abilities[K], Path);
  Result := Self;
end;

function TResourceRoutes.Where(const Param, Pattern: string): TResourceRoutes;
var
  I: Integer;
begin
  for I := 0 to High(FItems) do FItems[I].Route.Where(Param, Pattern);
  Result := Self;
end;

function TResourceRoutes.WhereNumber(const Param: string): TResourceRoutes;
begin
  Result := Where(Param, '[0-9]+');
end;

function TResourceRoutes.WhereUuid(const Param: string): TResourceRoutes;
var
  I: Integer;
begin
  for I := 0 to High(FItems) do FItems[I].Route.WhereUuid(Param);
  Result := Self;
end;

function TResourceRoutes.Missing(Func: TMissingFunc): TResourceRoutes;
var
  I: Integer;
begin
  for I := 0 to High(FItems) do FItems[I].Route.Missing(Func);
  Result := Self;
end;

function TResourceRoutes.WithTrashed(const Actions: array of string): TResourceRoutes;
var
  List: TFPList;
  I: Integer;
begin
  if Length(Actions) = 0 then Exit(WithTrashed(['show', 'update']));
  List := Each(Actions);
  try
    for I := 0 to List.Count - 1 do TRoute(List[I]).WithTrashed;
  finally
    List.Free;
  end;
  Result := Self;
end;
