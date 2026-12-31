{ The route tree, matching and the path from request to response. Part of Clermont.Routing }

{ ---------- TNode ---------- }

destructor TNode.Destroy;
var
  Node: TNode;
begin
  for Node in FKids do Node.Free;
  FParam.Free;
  inherited Destroy;
end;

{ ---------- TRouter ---------- }

constructor TRouter.Create;

  function Special(Kind: TActionKind): TRoute;
  begin
    Result := TRoute.Create;
    Result.FAction.Kind := Kind;
    Result.FRequestClass := TRequest;
  end;

begin
  FRoot := TNode.Create;
  FNames := TFPHashList.Create;
  FKeep := TFPObjectList.Create(True);
  FPrototypes := TFPList.Create;
  FNotFound := Special(akNotFound);
  FNotAllowed := Special(akNotAllowed);
  FOptions := Special(akOptions);
end;

destructor TRouter.Destroy;
var
  Route: TRoute;
  I: Integer;
begin
  for Route in FRoutes do Route.Free;
  FNotFound.Free;
  FNotAllowed.Free;
  FOptions.Free;
  FRoot.Free;
  FNames.Free;
  FKeep.Free;
  { born without a constructor, they die without a destructor }
  for I := 0 to FPrototypes.Count - 1 do TObject(FPrototypes[I]).FreeInstance;
  FPrototypes.Free;
  inherited Destroy;
end;

function TRouter.Count: Integer;
begin
  Result := Length(FRoutes);
end;

procedure TRouter.Forget(Route: TRoute);
var
  I: Integer;
begin
  for I := High(FRoutes) downto 0 do
    if FRoutes[I] = Route then
    begin
      System.Delete(FRoutes, I, 1);
      Route.Free;
      Exit;
    end;
end;

function TRouter.RouteAt(Index: Integer): TRoute;
begin
  Result := FRoutes[Index];
end;

function TRouter.Register(Verbs: TVerbs; const Path: string; const Action: TRouteAction): TRoute;
var
  I: Integer;
  Condition: TWhere;
begin
  Result := TRoute.Create;
  SetLength(FRoutes, Length(FRoutes) + 1);
  FRoutes[High(FRoutes)] := Result;
  if vGet in Verbs then System.Include(Verbs, vHead);
  Result.FVerbs := Verbs;
  Result.FAction := Action;
  Result.FPath := JoinPath(FGroup.Prefix, Path);
  Result.FNamePrefix := FGroup.NamePrefix;
  Result.FDomain := FGroup.Domain;
  Result.FScoped := FGroup.Scoped;
  Result.FMiddleware := Copy(FGroup.Middleware);
  Result.FWithout := Copy(FGroup.Without);
  for I := 0 to High(FGroup.Wheres) do
  begin
    Condition := TWhere.Create(FGroup.Wheres[I].Param, wkRegex, FGroup.Wheres[I].Pattern, []);
    Result.AddWhere(Condition);
  end;
end;

function TRouter.NewRegistrar: TRouteRegistrar;
begin
  Result := TRouteRegistrar.Create;
  FKeep.Add(Result);
end;

function TRouter.Prefix(const Text: string): TRouteRegistrar;
begin
  Result := NewRegistrar.Prefix(Text);
end;

function TRouter.Name(const Text: string): TRouteRegistrar;
begin
  Result := NewRegistrar.Name(Text);
end;

function TRouter.Middleware(const Text: string): TRouteRegistrar;
begin
  Result := NewRegistrar.Middleware(Text);
end;

function TRouter.Middleware(const List: array of string): TRouteRegistrar;
begin
  Result := NewRegistrar.Middleware(List);
end;

function TRouter.Middleware(AMiddleware: TMiddlewareClass): TRouteRegistrar;
begin
  Result := NewRegistrar.Middleware(AMiddleware);
end;

function TRouter.WithoutMiddleware(const List: array of string): TRouteRegistrar;
begin
  Result := NewRegistrar.WithoutMiddleware(List);
end;

function TRouter.Domain(const Text: string): TRouteRegistrar;
begin
  Result := NewRegistrar.Domain(Text);
end;

function TRouter.ScopeBindings: TRouteRegistrar;
begin
  Result := NewRegistrar.ScopeBindings;
end;

procedure TRouter.Group(Proc: TRouteGroupProc);
begin
  GroupWith(Default(TGroupAttributes), Proc);
end;

procedure TRouter.GroupWith(const Attr: TGroupAttributes; Proc: TRouteGroupProc);
var
  Old: TGroupAttributes;
begin
  Old := FGroup;
  FGroup := MergeAttr(Old, Attr);
  try
    Proc();
  finally
    FGroup := Old;
  end;
end;

function TRouter.Prototype(AController: TControllerClass): TController;
var
  I: Integer;
  Previous: TScope;
begin
  for I := 0 to FPrototypes.Count - 1 do
    if TObject(FPrototypes[I]).ClassType = AController then Exit(TController(FPrototypes[I]));
  Previous := SwitchScope(nil);
  try
    Result := TController(AController.NewInstance);
  finally
    SwitchScope(Previous);
  end;
  FPrototypes.Add(Result);
end;

generic function TRouter.Controller<T>: T;
begin
  Result := T(MakePrototype(T));
end;

function TRouter.MakePrototype(AController: TControllerClass): TController;
begin
  Result := Prototype(AController);
end;

function TRouter.ApiResource(const Resource: string; AController: TResourceControllerClass): TResourceRoutes;
const
  { index before store etc.: the route:list order }
  Verb: array[0..4] of record Action: string; Verbs: TVerbs; end = (
    (Action: 'index'; Verbs: [vGet]), (Action: 'store'; Verbs: [vPost]), (Action: 'show'; Verbs: [vGet]),
    (Action: 'update'; Verbs: [vPut, vPatch]), (Action: 'destroy'; Verbs: [vDelete]));
var
  List: TResourceActions;
  I, K, Size: Integer;
  Method: TMethod;
  RouteAction: TRouteAction;
begin
  Result := TResourceRoutes.Create;
  FKeep.Add(Result);
  Result.FResource := CleanPath(Resource);
  Result.FAttr := MergeAttr(FGroup, Default(TGroupAttributes));
  Result.FSingleton := AController.IsSingleton;
  Result.FController := AController;
  if Result.FResource = '' then raise ERouting.Create('ApiResource without a name');
  if (AController.ParentCount > 0) and (Pos('.', Resource) = 0) then
    raise ERouting.CreateFmt('ApiResource %s: %s expects a nested resource (''parents.children'')', [Resource, AController.ClassName]);
  List := nil;
  TResourceController(Prototype(AController)).Describe(List);
  for I := 0 to High(Verb) do
    for K := 0 to High(List) do
      if (List[K].Name = Verb[I].Action) and List[K].Overridden then
      begin
        Method.Code := List[K].Code;
        Method.Data := Prototype(AController);
        RouteAction := MethodAction(Method, List[K].Args);
        RouteAction.Name := List[K].Name;
        Size := Length(Result.FItems);
        SetLength(Result.FItems, Size + 1);
        Result.FItems[Size].Action := List[K].Name;
        Result.FItems[Size].Route := Register(Verb[I].Verbs, Resource, RouteAction);
      end;
  if Length(Result.FItems) = 0 then
    raise ERouting.CreateFmt('ApiResource %s: %s does not override any action', [Resource, AController.ClassName]);
  Result.Rebuild;
end;

function TRouter.ApiSingleton(const Resource: string; AController: TResourceControllerClass): TResourceRoutes;
begin
  if not AController.IsSingleton then
    raise ERouting.CreateFmt('ApiSingleton %s: %s must inherit from TApiSingletonController', [Resource, AController.ClassName]);
  Result := ApiResource(Resource, AController);
end;

procedure TRouter.Pattern(const Param, Regex: string);
begin
  SetLength(FPatterns, Length(FPatterns) + 1);
  FPatterns[High(FPatterns)].Param := Param;
  FPatterns[High(FPatterns)].Pattern := Regex;
end;

procedure TRouter.Model(const Param: string; Bindable: TBindableClass);
begin
  SetLength(FBinders, Length(FBinders) + 1);
  FBinders[High(FBinders)].Param := Param;
  FBinders[High(FBinders)].Cls := Bindable;
end;

procedure TRouter.Bind(const Param: string; Func: TBindFunc);
begin
  SetLength(FBinders, Length(FBinders) + 1);
  FBinders[High(FBinders)].Param := Param;
  FBinders[High(FBinders)].Func := Func;
end;

function TRouter.FindByName(const RouteName: string): TRoute;
begin
  Result := TRoute(FNames.Find(RouteName));
end;

function TRouter.Has(const RouteName: string): Boolean;
begin
  Result := FindByName(RouteName) <> nil;
end;

{ ---- building ---- }

procedure TRouter.Insert(Route: TRoute);
var
  Node, Kid, CurrentNode: TNode;
  I: Integer;

  function SameRules(Left, Right: TRoute): Boolean;
  var
    First: Integer;
  begin
    if (Length(Left.FChecks) <> Length(Right.FChecks)) or (Left.FDomain <> Right.FDomain) then Exit(False);
    for First := 0 to High(Left.FChecks) do
      if (Left.FChecks[First] = nil) <> (Right.FChecks[First] = nil) then Exit(False)
      else if (Left.FChecks[First] <> nil) and ((Left.FChecks[First].FKind <> Right.FChecks[First].FKind) or
        (Left.FChecks[First].FPattern <> Right.FChecks[First].FPattern) or (Left.FChecks[First].FKind = wkIn)) then Exit(False);
    Result := True;
  end;

  procedure Attach(Rest: Boolean);
  var
    First: Integer;
    Other: TRoute;
  begin
    if Rest then
    begin
      SetLength(Node.FRest, Length(Node.FRest) + 1);
      Node.FRest[High(Node.FRest)] := Route;
      Exit;
    end;
    for First := 0 to High(Node.FRoutes) do
    begin
      Other := Node.FRoutes[First];
      if (Other.FVerbs * Route.FVerbs <> []) and SameRules(Other, Route) and
         { Any/Redirect after Get on the same path is allowed: the first one wins }
         (Route.FVerbs <> AllVerbs) and (Other.FVerbs <> AllVerbs) then
        raise ERouting.CreateFmt('Duplicate route: %s /%s', [VerbList(Other.FVerbs * Route.FVerbs), Route.FPath]);
    end;
    SetLength(Node.FRoutes, Length(Node.FRoutes) + 1);
    Node.FRoutes[High(Node.FRoutes)] := Route;
  end;

begin
  Node := FRoot;
  for I := 0 to High(Route.FSegments) do
  begin
    if Route.FSegments[I].Optional then Attach(False); { also matches without the parameter }
    if Route.FSegments[I].IsRest then
    begin
      Attach(True);
      Exit;
    end;
    Kid := nil;
    if Route.FSegments[I].IsParam then
    begin
      if Node.FParam = nil then Node.FParam := TNode.Create;
      Kid := Node.FParam;
    end
    else
    begin
      for CurrentNode in Node.FKids do
        if CurrentNode.FPart = Route.FSegments[I].Text then Kid := CurrentNode;
      if Kid = nil then
      begin
        Kid := TNode.Create;
        Kid.FPart := Route.FSegments[I].Text;
        SetLength(Node.FKids, Length(Node.FKids) + 1);
        Node.FKids[High(Node.FKids)] := Kid;
      end;
    end;
    Node := Kid;
  end;
  Attach(False);
end;

procedure TRouter.CompileSteps(Route: TRoute);
var
  Own, All: TMiddlewareSteps;
  Item: string;
  Size: Integer;
begin
  Own := nil;
  All := nil;
  for Item in Config.FGlobal do Config.Expand(Item, All, 0);
  for Item in Route.FMiddleware do Config.Expand(Item, Own, 0);
  if Route.FAction.Cls <> nil then
    for Item in Route.FAction.Cls.Middleware do Config.Expand(Item, Own, 0);
  for Item in Route.FWithout do Config.Exclude(Item, Own);
  Config.Sort(Own);
  Size := Length(All);
  SetLength(All, Size + Length(Own));
  while Size < Length(All) do
  begin
    All[Size] := Own[Size - Length(All) + Length(Own)];
    Inc(Size);
  end;
  Route.FSteps := All;
end;

procedure TRouter.Prepare;
var
  Route: TRoute;
begin
  FRoot.Free;
  FRoot := TNode.Create;
  FNames.Clear;
  Container.CheckAll;
  for Route in FRoutes do
  begin
    if Route.FRemoved then Continue;
    Route.ParsePath;
    Route.CompileArgs;
    if Route.FAction.Cls <> nil then Route.FPlan := Container.PlanOf(Route.FAction.Cls);
    CompileSteps(Route);
    Insert(Route);
    if Route.FName <> '' then
    begin
      if FNames.Find(Route.FName) <> nil then
        raise ERouting.CreateFmt('Two routes named %s: /%s and /%s', [Route.FName, TRoute(FNames.Find(Route.FName)).FPath, Route.FPath]);
      FNames.Add(Route.FName, Route);
    end;
  end;
  CompileSteps(FNotFound);
  CompileSteps(FNotAllowed);
  CompileSteps(FOptions);
end;

{ ---- matching: nothing here allocates memory, except for segments with %. The hot routines have no string
  variables or temporaries: each one would cost an exception frame per call ---- }

function TNode.FindEncoded(Cursor: PChar; Len: Integer): TNode;
var
  Text: string;
  I: Integer;
begin
  Text := UrlDecode(Cursor, Len, False);
  for I := 0 to High(FKids) do
    if FKids[I].FPart = Text then Exit(FKids[I]);
  Result := nil;
end;

function HostOf(const RouteMatch: TRouteMatch): TSlice;
begin
  { pointers to strings that the caller of Dispatch keeps alive }
  Result := RawHost(PAnsiString(@RouteMatch.Headers)^, PAnsiString(@RouteMatch.Ip)^);
end;

function TRouter.TryRoute(Route: TRoute; Depth: Integer; Verb: TVerb; var RouteMatch: TRouteMatch): Boolean;
var
  I: Integer;
begin
  for I := Depth to Route.FPathParams - 1 do RouteMatch.Values[I].Data := nil; { missing optional parameters }
  if (Route.FHostParts <> nil) and not Route.MatchHost(HostOf(RouteMatch), RouteMatch.Values) then Exit(False);
  for I := 0 to High(Route.FChecks) do
    if (Route.FChecks[I] <> nil) and not Route.FChecks[I].Test(RouteMatch.Values[I]) then Exit(False);
  if not (Verb in Route.FVerbs) then
  begin
    if not Route.FFallback then RouteMatch.Allowed := RouteMatch.Allowed + Route.FVerbs;
    Exit(False);
  end;
  RouteMatch.Route := Route;
  RouteMatch.Count := Length(Route.FParams);
  Result := True;
end;

function TRouter.Search(Node: TNode; Cursor: PChar; Depth: Integer; Verb: TVerb; var RouteMatch: TRouteMatch): Boolean;
var
  Start: PChar;
  I, Len: Integer;
  Kids: TNode;
begin
  if Cursor = nil then Exit(False);
  if Cursor^ = '/' then Inc(Cursor);
  { a trailing slash does not change the route }
  Start := Cursor;
  while Start^ = '/' do Inc(Start);
  if Start^ in [#0, '?', '#'] then
  begin
    for I := 0 to High(Node.FRoutes) do
      if TryRoute(Node.FRoutes[I], Depth, Verb, RouteMatch) then Exit(True);
    Exit(False);
  end;
  Start := Cursor;
  while not (Cursor^ in [#0, '/', '?', '#']) do Inc(Cursor);
  Len := Cursor - Start;
  if Len > 0 then
  begin
    for I := 0 to High(Node.FKids) do
    begin
      Kids := Node.FKids[I];
      if (Length(Kids.FPart) = Len) and (Kids.FPart[1] = Start^) and
         (CompareByte(Pointer(Kids.FPart)^, Start^, Len) = 0) then
      begin
        if Search(Kids, Cursor, Depth, Verb, RouteMatch) then Exit(True);
        Break;
      end;
    end;
    { fixed segment written with %XX }
    if (Node.FKids <> nil) and (IndexByte(Start^, Len, Ord('%')) >= 0) then
    begin
      Kids := Node.FindEncoded(Start, Len);
      if (Kids <> nil) and Search(Kids, Cursor, Depth, Verb, RouteMatch) then Exit(True);
    end;
    if (Node.FParam <> nil) and (Depth < MaxParams) then
    begin
      RouteMatch.Values[Depth].Data := Start;
      RouteMatch.Values[Depth].Len := Len;
      if Search(Node.FParam, Cursor, Depth + 1, Verb, RouteMatch) then Exit(True);
    end;
  end;
  for I := 0 to High(Node.FRest) do
  begin
    { the catch-all alternative does not hide a 405 }
    if Node.FRest[I].FFallback and (RouteMatch.Allowed <> []) then Continue;
    while not (Cursor^ in [#0, '?', '#']) do Inc(Cursor);
    RouteMatch.Values[Depth].Data := Start;
    RouteMatch.Values[Depth].Len := Cursor - Start;
    if TryRoute(Node.FRest[I], Depth + 1, Verb, RouteMatch) then Exit(True);
  end;
  Result := False;
end;

function ToResponse(Value: TObject; Request: TRequest): TResponse;
begin
  if Value = nil then Result := Response.NoContent
  else if Value is TResponse then Result := TResponse(Value)
  else if Value is TResponsable then Result := TResponsable(Value).ToResponse(Request)
  else if Value is TBindable then
  begin
    Result := Response.Json(Value, TBindable(Value).ResponseStatus);
    if TBindable(Value).ResponseHeaders <> '' then Result.AppendRawHeaders(TBindable(Value).ResponseHeaders);
  end
  else Result := Response.Json(Value);
end;

{ TRoutePipeline }

procedure RaiseNotAllowed(Request: TRequest);
var
  E: EMethodNotAllowed;
begin
  E := EMethodNotAllowed.Create(405, Trans('http.method_not_allowed',
    ['method', Request.Method, 'path', Request.Path, 'methods', VerbList(Request.Allowed)]));
  E.Headers := 'Allow: ' + VerbList(Request.Allowed);
  raise E;
end;

procedure RaiseNoResponse(Middleware: TMiddleware);
begin
  raise ERouting.Create(Middleware.ClassName + '.Handle returned nil');
end;

function TRoutePipeline.Advance(Request: TRequest; From: Integer): TResponse;
var
  Step: ^TMiddlewareStep;
  Middleware: TMiddleware;
begin
  while From < Length(FRoute.FSteps) do
  begin
    Step := @FRoute.FSteps[From];
    Inc(From);
    if (SkipMiddleware <> nil) and SkipMiddleware(Step^.Cls) then Continue;
    if Step^.Before <> nil then
    begin
      Result := Step^.Before.Before(Request, Step^.Args);
      if Result <> nil then Exit;
      Continue;
    end;
    Middleware := TMiddleware(Step^.Cls.Create);
    Middleware.Attach(Self, From, Step^.Args);
    Container.Inject(Middleware, Step^.Plan);
    if Step^.Terminates then
    begin
      SetLength(FDone, Length(FDone) + 1);
      FDone[High(FDone)] := Middleware;
    end;
    Result := Middleware.Handle(Request, @Middleware.CallNext);
    if Result = nil then RaiseNoResponse(Middleware);
    Exit;
  end;

  if FRoute.FAction.Kind = akNotAllowed then RaiseNotAllowed(Request);
  Result := FRoute.SubstituteBindings(Request);
  if Result <> nil then Exit;
  { after the middleware: without a login, validation never runs }
  if Request is TFormRequest then TFormRequest(Request).ValidateResolved;
  Result := ToResponse(FRoute.Execute(Request), Request);
end;

{ errors become a response here, not only at the end: that way outer middleware can still change it }
function TRoutePipeline.Run(Request: TRequest; From: Integer): TResponse;
begin
  try
    Result := Advance(Request, From);
  except
    on E: Exception do Result := Exceptions.Handle(E, Request);
  end;
end;

procedure TRoutePipeline.TerminateAll(Request: TRequest; Response: TResponse);
var
  I: Integer;
begin
  for I := 0 to High(FDone) do
    try
      FDone[I].Terminate(Request, Response);
    except
      on E: Exception do Exceptions.SafeReport(E);
    end;
end;

{ ---- execution ---- }

procedure TRouter.Dispatch(const Raw: TRawRequest; out Dispatched: TDispatched);
begin
  Dispatch(RawUtf8(Raw.Method), RawUtf8(Raw.Url), RawUtf8(Raw.Headers), RawUtf8(Raw.Content), RawUtf8(Raw.Ip), Raw.Https, Raw.User, Dispatched);
end;

procedure TRouter.Dispatch(const AMethod, AUrl, AHeaders, AContent, AIp: RawUtf8; Https: Boolean; User: TAuthenticatable; out Dispatched: TDispatched);
var
  RouteMatch: TRouteMatch;
  Verb: TVerb;
  Known: Boolean;
  Pipe: TRoutePipeline;
  Route: TRoute;
begin
  RouteMatch.Route := nil;
  RouteMatch.Count := 0;
  RouteMatch.Allowed := [];
  RouteMatch.Headers := Pointer(AHeaders);
  RouteMatch.Ip := Pointer(AIp);
  Known := ParseVerb(PAnsiString(@AMethod)^, Verb);
  if not Known then
  begin
    { unknown verb: the lookup only tells which ones the route accepts }
    Search(FRoot, PChar(Pointer(AUrl)), 0, vGet, RouteMatch);
    if RouteMatch.Route <> nil then RouteMatch.Allowed := RouteMatch.Allowed + RouteMatch.Route.FVerbs;
    RouteMatch.Route := nil;
    RouteMatch.Count := 0;
  end
  else
    Search(FRoot, PChar(Pointer(AUrl)), 0, Verb, RouteMatch);
  Route := RouteMatch.Route;
  if Route = nil then
    if RouteMatch.Allowed = [] then Route := FNotFound
    else if Known and (Verb = vOptions) then Route := FOptions
    else Route := FNotAllowed;

  Dispatched.Request := Route.FRequestClass.Create;
  Dispatched.Request.Prepare(AMethod, AUrl, AHeaders, AContent, AIp, Verb, Route, RouteMatch.Values, RouteMatch.Count, RouteMatch.Allowed);
  Dispatched.Request.Context(Https, User);
  Dispatched.Previous := SwitchRequest(Dispatched.Request);
  Dispatched.Active := True;
  Pipe := TRoutePipeline.Create;
  Pipe.FRoute := Route;
  Dispatched.Pipeline := Pipe;
  Dispatched.Response := Pipe.Run(Dispatched.Request, 0);
  if Dispatched.Request.ResponseHeaders <> '' then Dispatched.Response.AppendRawHeaders(Dispatched.Request.ResponseHeaders);
end;

class function TRouter.NeedsTerminate(const Dispatched: TDispatched): Boolean;
begin
  Result := Dispatched.Active and (TRoutePipeline(Dispatched.Pipeline).FDone <> nil);
end;

procedure TRouter.Finish(var Dispatched: TDispatched);
begin
  if not Dispatched.Active then Exit;
  Dispatched.Active := False;
  if TRoutePipeline(Dispatched.Pipeline).FDone = nil then
  begin
    SwitchRequest(Dispatched.Previous);
    Exit;
  end;
  try
    TRoutePipeline(Dispatched.Pipeline).TerminateAll(Dispatched.Request, Dispatched.Response);
  finally
    SwitchRequest(Dispatched.Previous);
  end;
end;
