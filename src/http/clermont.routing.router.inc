{ The route tree, matching and the path from request to response. Part of Clermont.Routing }

{ ---------- TNode ---------- }

destructor TNode.Destroy;
var
  N: TNode;
begin
  for N in FKids do N.Free;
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
  R: TRoute;
  I: Integer;
begin
  for R in FRoutes do R.Free;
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

procedure TRouter.Forget(R: TRoute);
var
  I: Integer;
begin
  for I := High(FRoutes) downto 0 do
    if FRoutes[I] = R then
    begin
      System.Delete(FRoutes, I, 1);
      R.Free;
      Exit;
    end;
end;

function TRouter.RouteAt(I: Integer): TRoute;
begin
  Result := FRoutes[I];
end;

function TRouter.Register(Verbs: TVerbs; const Path: string; const Action: TRouteAction): TRoute;
var
  I: Integer;
  W: TWhere;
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
    W := TWhere.Create(FGroup.Wheres[I].Param, wkRegex, FGroup.Wheres[I].Pattern, []);
    Result.AddWhere(W);
  end;
end;

function TRouter.NewRegistrar: TRouteRegistrar;
begin
  Result := TRouteRegistrar.Create;
  FKeep.Add(Result);
end;

function TRouter.Prefix(const S: string): TRouteRegistrar;
begin
  Result := NewRegistrar.Prefix(S);
end;

function TRouter.Name(const S: string): TRouteRegistrar;
begin
  Result := NewRegistrar.Name(S);
end;

function TRouter.Middleware(const S: string): TRouteRegistrar;
begin
  Result := NewRegistrar.Middleware(S);
end;

function TRouter.Middleware(const List: array of string): TRouteRegistrar;
begin
  Result := NewRegistrar.Middleware(List);
end;

function TRouter.Middleware(C: TMiddlewareClass): TRouteRegistrar;
begin
  Result := NewRegistrar.Middleware(C);
end;

function TRouter.WithoutMiddleware(const List: array of string): TRouteRegistrar;
begin
  Result := NewRegistrar.WithoutMiddleware(List);
end;

function TRouter.Domain(const S: string): TRouteRegistrar;
begin
  Result := NewRegistrar.Domain(S);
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

function TRouter.Prototype(C: TControllerClass): TController;
var
  I: Integer;
  Previous: TScope;
begin
  for I := 0 to FPrototypes.Count - 1 do
    if TObject(FPrototypes[I]).ClassType = C then Exit(TController(FPrototypes[I]));
  Previous := SwitchScope(nil);
  try
    Result := TController(C.NewInstance);
  finally
    SwitchScope(Previous);
  end;
  FPrototypes.Add(Result);
end;

generic function TRouter.Controller<T>: T;
begin
  Result := T(MakePrototype(T));
end;

function TRouter.MakePrototype(C: TControllerClass): TController;
begin
  Result := Prototype(C);
end;

function TRouter.ApiResource(const Resource: string; C: TResourceControllerClass): TResourceRoutes;
const
  { index before store etc.: the route:list order }
  Verb: array[0..4] of record Action: string; Verbs: TVerbs; end = (
    (Action: 'index'; Verbs: [vGet]), (Action: 'store'; Verbs: [vPost]), (Action: 'show'; Verbs: [vGet]),
    (Action: 'update'; Verbs: [vPut, vPatch]), (Action: 'destroy'; Verbs: [vDelete]));
var
  List: TResourceActions;
  I, K, N: Integer;
  M: TMethod;
  A: TRouteAction;
begin
  Result := TResourceRoutes.Create;
  FKeep.Add(Result);
  Result.FResource := CleanPath(Resource);
  Result.FAttr := MergeAttr(FGroup, Default(TGroupAttributes));
  Result.FSingleton := C.IsSingleton;
  Result.FController := C;
  if Result.FResource = '' then raise ERouting.Create('ApiResource without a name');
  if (C.ParentCount > 0) and (Pos('.', Resource) = 0) then
    raise ERouting.CreateFmt('ApiResource %s: %s expects a nested resource (''parents.children'')', [Resource, C.ClassName]);
  List := nil;
  TResourceController(Prototype(C)).Describe(List);
  for I := 0 to High(Verb) do
    for K := 0 to High(List) do
      if (List[K].Name = Verb[I].Action) and List[K].Overridden then
      begin
        M.Code := List[K].Code;
        M.Data := Prototype(C);
        A := MethodAction(M, List[K].Args);
        A.Name := List[K].Name;
        N := Length(Result.FItems);
        SetLength(Result.FItems, N + 1);
        Result.FItems[N].Action := List[K].Name;
        Result.FItems[N].Route := Register(Verb[I].Verbs, Resource, A);
      end;
  if Length(Result.FItems) = 0 then
    raise ERouting.CreateFmt('ApiResource %s: %s does not override any action', [Resource, C.ClassName]);
  Result.Rebuild;
end;

function TRouter.ApiSingleton(const Resource: string; C: TResourceControllerClass): TResourceRoutes;
begin
  if not C.IsSingleton then
    raise ERouting.CreateFmt('ApiSingleton %s: %s must inherit from TApiSingletonController', [Resource, C.ClassName]);
  Result := ApiResource(Resource, C);
end;

procedure TRouter.Pattern(const Param, Regex: string);
begin
  SetLength(FPatterns, Length(FPatterns) + 1);
  FPatterns[High(FPatterns)].Param := Param;
  FPatterns[High(FPatterns)].Pattern := Regex;
end;

procedure TRouter.Model(const Param: string; C: TBindableClass);
begin
  SetLength(FBinders, Length(FBinders) + 1);
  FBinders[High(FBinders)].Param := Param;
  FBinders[High(FBinders)].Cls := C;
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

procedure TRouter.Insert(R: TRoute);
var
  Node, Kid, N: TNode;
  I: Integer;

  function SameRules(A, B: TRoute): Boolean;
  var
    X: Integer;
  begin
    if (Length(A.FChecks) <> Length(B.FChecks)) or (A.FDomain <> B.FDomain) then Exit(False);
    for X := 0 to High(A.FChecks) do
      if (A.FChecks[X] = nil) <> (B.FChecks[X] = nil) then Exit(False)
      else if (A.FChecks[X] <> nil) and ((A.FChecks[X].FKind <> B.FChecks[X].FKind) or
        (A.FChecks[X].FPattern <> B.FChecks[X].FPattern) or (A.FChecks[X].FKind = wkIn)) then Exit(False);
    Result := True;
  end;

  procedure Attach(Rest: Boolean);
  var
    X: Integer;
    Other: TRoute;
  begin
    if Rest then
    begin
      SetLength(Node.FRest, Length(Node.FRest) + 1);
      Node.FRest[High(Node.FRest)] := R;
      Exit;
    end;
    for X := 0 to High(Node.FRoutes) do
    begin
      Other := Node.FRoutes[X];
      if (Other.FVerbs * R.FVerbs <> []) and SameRules(Other, R) and
         { Any/Redirect after Get on the same path is allowed: the first one wins }
         (R.FVerbs <> AllVerbs) and (Other.FVerbs <> AllVerbs) then
        raise ERouting.CreateFmt('Duplicate route: %s /%s', [VerbList(Other.FVerbs * R.FVerbs), R.FPath]);
    end;
    SetLength(Node.FRoutes, Length(Node.FRoutes) + 1);
    Node.FRoutes[High(Node.FRoutes)] := R;
  end;

begin
  Node := FRoot;
  for I := 0 to High(R.FSegments) do
  begin
    if R.FSegments[I].Optional then Attach(False); { also matches without the parameter }
    if R.FSegments[I].IsRest then
    begin
      Attach(True);
      Exit;
    end;
    Kid := nil;
    if R.FSegments[I].IsParam then
    begin
      if Node.FParam = nil then Node.FParam := TNode.Create;
      Kid := Node.FParam;
    end
    else
    begin
      for N in Node.FKids do
        if N.FPart = R.FSegments[I].Text then Kid := N;
      if Kid = nil then
      begin
        Kid := TNode.Create;
        Kid.FPart := R.FSegments[I].Text;
        SetLength(Node.FKids, Length(Node.FKids) + 1);
        Node.FKids[High(Node.FKids)] := Kid;
      end;
    end;
    Node := Kid;
  end;
  Attach(False);
end;

procedure TRouter.CompileSteps(R: TRoute);
var
  Own, All: TMiddlewareSteps;
  S: string;
  I: Integer;
begin
  Own := nil;
  All := nil;
  for S in Config.FGlobal do Config.Expand(S, All, 0);
  for S in R.FMiddleware do Config.Expand(S, Own, 0);
  if R.FAction.Cls <> nil then
    for S in R.FAction.Cls.Middleware do Config.Expand(S, Own, 0);
  for S in R.FWithout do Config.Exclude(S, Own);
  Config.Sort(Own);
  I := Length(All);
  SetLength(All, I + Length(Own));
  while I < Length(All) do
  begin
    All[I] := Own[I - Length(All) + Length(Own)];
    Inc(I);
  end;
  R.FSteps := All;
end;

procedure TRouter.Prepare;
var
  R: TRoute;
begin
  FRoot.Free;
  FRoot := TNode.Create;
  FNames.Clear;
  Container.CheckAll;
  for R in FRoutes do
  begin
    if R.FRemoved then Continue;
    R.ParsePath;
    R.CompileArgs;
    if R.FAction.Cls <> nil then R.FPlan := Container.PlanOf(R.FAction.Cls);
    CompileSteps(R);
    Insert(R);
    if R.FName <> '' then
    begin
      if FNames.Find(R.FName) <> nil then
        raise ERouting.CreateFmt('Two routes named %s: /%s and /%s', [R.FName, TRoute(FNames.Find(R.FName)).FPath, R.FPath]);
      FNames.Add(R.FName, R);
    end;
  end;
  CompileSteps(FNotFound);
  CompileSteps(FNotAllowed);
  CompileSteps(FOptions);
end;

{ ---- matching: nothing here allocates memory, except for segments with %. The hot routines have no string
  variables or temporaries: each one would cost an exception frame per call ---- }

function TNode.FindEncoded(P: PChar; Len: Integer): TNode;
var
  D: string;
  I: Integer;
begin
  D := UrlDecode(P, Len, False);
  for I := 0 to High(FKids) do
    if FKids[I].FPart = D then Exit(FKids[I]);
  Result := nil;
end;

function HostOf(const M: TRouteMatch): TSlice;
begin
  { pointers to strings that the caller of Dispatch keeps alive }
  Result := RawHost(PAnsiString(@M.Headers)^, PAnsiString(@M.Ip)^);
end;

function TRouter.TryRoute(R: TRoute; Depth: Integer; V: TVerb; var M: TRouteMatch): Boolean;
var
  I: Integer;
begin
  for I := Depth to R.FPathParams - 1 do M.Values[I].P := nil; { missing optional parameters }
  if (R.FHostParts <> nil) and not R.MatchHost(HostOf(M), M.Values) then Exit(False);
  for I := 0 to High(R.FChecks) do
    if (R.FChecks[I] <> nil) and not R.FChecks[I].Test(M.Values[I]) then Exit(False);
  if not (V in R.FVerbs) then
  begin
    if not R.FFallback then M.Allowed := M.Allowed + R.FVerbs;
    Exit(False);
  end;
  M.Route := R;
  M.Count := Length(R.FParams);
  Result := True;
end;

function TRouter.Search(Node: TNode; P: PChar; Depth: Integer; V: TVerb; var M: TRouteMatch): Boolean;
var
  Start: PChar;
  I, Len: Integer;
  N: TNode;
begin
  if P = nil then Exit(False);
  if P^ = '/' then Inc(P);
  { a trailing slash does not change the route }
  Start := P;
  while Start^ = '/' do Inc(Start);
  if Start^ in [#0, '?', '#'] then
  begin
    for I := 0 to High(Node.FRoutes) do
      if TryRoute(Node.FRoutes[I], Depth, V, M) then Exit(True);
    Exit(False);
  end;
  Start := P;
  while not (P^ in [#0, '/', '?', '#']) do Inc(P);
  Len := P - Start;
  if Len > 0 then
  begin
    for I := 0 to High(Node.FKids) do
    begin
      N := Node.FKids[I];
      if (Length(N.FPart) = Len) and (N.FPart[1] = Start^) and
         (CompareByte(Pointer(N.FPart)^, Start^, Len) = 0) then
      begin
        if Search(N, P, Depth, V, M) then Exit(True);
        Break;
      end;
    end;
    { fixed segment written with %XX }
    if (Node.FKids <> nil) and (IndexByte(Start^, Len, Ord('%')) >= 0) then
    begin
      N := Node.FindEncoded(Start, Len);
      if (N <> nil) and Search(N, P, Depth, V, M) then Exit(True);
    end;
    if (Node.FParam <> nil) and (Depth < MaxParams) then
    begin
      M.Values[Depth].P := Start;
      M.Values[Depth].Len := Len;
      if Search(Node.FParam, P, Depth + 1, V, M) then Exit(True);
    end;
  end;
  for I := 0 to High(Node.FRest) do
  begin
    { the catch-all alternative does not hide a 405 }
    if Node.FRest[I].FFallback and (M.Allowed <> []) then Continue;
    while not (P^ in [#0, '?', '#']) do Inc(P);
    M.Values[Depth].P := Start;
    M.Values[Depth].Len := P - Start;
    if TryRoute(Node.FRest[I], Depth + 1, V, M) then Exit(True);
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

procedure RaiseNoResponse(M: TMiddleware);
begin
  raise ERouting.Create(M.ClassName + '.Handle returned nil');
end;

function TRoutePipeline.Advance(Request: TRequest; From: Integer): TResponse;
var
  Step: ^TMiddlewareStep;
  M: TMiddleware;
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
    M := TMiddleware(Step^.Cls.Create);
    M.Attach(Self, From, Step^.Args);
    Container.Inject(M, Step^.Plan);
    if Step^.Terminates then
    begin
      SetLength(FDone, Length(FDone) + 1);
      FDone[High(FDone)] := M;
    end;
    Result := M.Handle(Request, @M.CallNext);
    if Result = nil then RaiseNoResponse(M);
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

procedure TRouter.Dispatch(const Raw: TRawRequest; out D: TDispatched);
begin
  Dispatch(RawUtf8(Raw.Method), RawUtf8(Raw.Url), RawUtf8(Raw.Headers), RawUtf8(Raw.Content), RawUtf8(Raw.Ip), Raw.Https, Raw.User, D);
end;

procedure TRouter.Dispatch(const AMethod, AUrl, AHeaders, AContent, AIp: RawUtf8; Https: Boolean; User: TAuthenticatable; out D: TDispatched);
var
  M: TRouteMatch;
  V: TVerb;
  Known: Boolean;
  Pipe: TRoutePipeline;
  R: TRoute;
begin
  M.Route := nil;
  M.Count := 0;
  M.Allowed := [];
  M.Headers := Pointer(AHeaders);
  M.Ip := Pointer(AIp);
  Known := ParseVerb(PAnsiString(@AMethod)^, V);
  if not Known then
  begin
    { unknown verb: the lookup only tells which ones the route accepts }
    Search(FRoot, PChar(Pointer(AUrl)), 0, vGet, M);
    if M.Route <> nil then M.Allowed := M.Allowed + M.Route.FVerbs;
    M.Route := nil;
    M.Count := 0;
  end
  else
    Search(FRoot, PChar(Pointer(AUrl)), 0, V, M);
  R := M.Route;
  if R = nil then
    if M.Allowed = [] then R := FNotFound
    else if Known and (V = vOptions) then R := FOptions
    else R := FNotAllowed;

  D.Request := R.FRequestClass.Create;
  D.Request.Prepare(AMethod, AUrl, AHeaders, AContent, AIp, V, R, M.Values, M.Count, M.Allowed);
  D.Request.Context(Https, User);
  D.Previous := SwitchRequest(D.Request);
  D.Active := True;
  Pipe := TRoutePipeline.Create;
  Pipe.FRoute := R;
  D.Pipeline := Pipe;
  D.Response := Pipe.Run(D.Request, 0);
  if D.Request.ResponseHeaders <> '' then D.Response.AppendRawHeaders(D.Request.ResponseHeaders);
end;

class function TRouter.NeedsTerminate(const D: TDispatched): Boolean;
begin
  Result := D.Active and (TRoutePipeline(D.Pipeline).FDone <> nil);
end;

procedure TRouter.Finish(var D: TDispatched);
begin
  if not D.Active then Exit;
  D.Active := False;
  if TRoutePipeline(D.Pipeline).FDone = nil then
  begin
    SwitchRequest(D.Previous);
    Exit;
  end;
  try
    TRoutePipeline(D.Pipeline).TerminateAll(D.Request, D.Response);
  finally
    SwitchRequest(D.Previous);
  end;
end;
