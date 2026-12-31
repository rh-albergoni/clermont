{ TWhere and TRoute. Part of Clermont.Routing }

{ ---------- TWhere ---------- }

constructor TWhere.Create(const Param: string; Kind: TWhereKind; const Pattern: string; const List: array of string);
begin
  FParam := Param;
  FKind := Kind;
  FPattern := Pattern;
  PushAll(FList, List);
  if FKind <> wkRegex then Exit;
  { common expressions do not need the regex engine }
  case Pattern of
    '.*', '.+': FKind := wkAny;
    '[0-9]+', '\d+': FKind := wkNumber;
    '[A-Za-z]+', '[a-zA-Z]+': FKind := wkAlpha;
    '[A-Za-z0-9]+', '[a-zA-Z0-9]+': FKind := wkAlphaNumeric;
  else
    FRegex := TRegex.Create('~^(?:' + StringReplace(Pattern, '~', '\x7E', [rfReplaceAll]) + ')$~');
  end;
end;

destructor TWhere.Destroy;
begin
  FRegex.Free;
  inherited Destroy;
end;

function TWhere.TestText(P: PChar; Len: Integer): Boolean;
type
  TChars = set of Char;

  function AllIn(const Chars: TChars): Boolean;
  var
    I: Integer;
  begin
    for I := 0 to Len - 1 do
      if not (P[I] in Chars) then Exit(False);
    Result := Len > 0;
  end;

var
  I: Integer;
  S: string;
begin
  case FKind of
    wkAny: Result := Len > 0;
    wkNumber: Result := AllIn(['0'..'9']);
    wkAlpha: Result := AllIn(['a'..'z', 'A'..'Z']);
    wkAlphaNumeric: Result := AllIn(['a'..'z', 'A'..'Z', '0'..'9']);
    wkUlid: Result := (Len = 26) and (P^ in ['0'..'7']) and
      AllIn(['0'..'9', 'A'..'H', 'J', 'K', 'M', 'N', 'P'..'T', 'V'..'Z', 'a'..'h', 'j', 'k', 'm', 'n', 'p'..'t', 'v'..'z']);
    wkUuid:
      begin
        if Len <> 36 then Exit(False);
        for I := 0 to 35 do
          if I in [8, 13, 18, 23] then
          begin
            if P[I] <> '-' then Exit(False);
          end
          else if not (P[I] in ['0'..'9', 'a'..'f', 'A'..'F']) then Exit(False);
        Result := True;
      end;
    wkIn:
      begin
        for I := 0 to High(FList) do
          if (Length(FList[I]) = Len) and (CompareByte(PChar(FList[I])^, P^, Len) = 0) then Exit(True);
        Result := False;
      end;
  else
    SetString(S, P, Len);
    Result := FRegex.Match(S) = rmYes;
  end;
end;

function TWhere.Test(const S: TSlice): Boolean;
var
  D: string;
begin
  if S.P = nil then Exit(True); { missing optional }
  if IndexByte(S.P^, S.Len, Ord('%')) < 0 then Exit(TestText(S.P, S.Len));
  D := UrlDecode(S.P, S.Len, False);
  Result := TestText(PChar(D), Length(D));
end;

{ ---------- TRoute ---------- }

constructor TRoute.Create;
begin
  FFirstModel := -1;
end;

destructor TRoute.Destroy;
var
  W: TWhere;
begin
  for W in FWheres do W.Free;
  inherited Destroy;
end;

function TRoute.Name(const S: string): TRoute;
begin
  FName := FNamePrefix + S;
  Result := Self;
end;

function TRoute.Middleware(const S: string): TRoute;
begin
  Push(FMiddleware, S);
  Result := Self;
end;

function TRoute.Middleware(const List: array of string): TRoute;
begin
  PushAll(FMiddleware, List);
  Result := Self;
end;

function TRoute.Middleware(C: TMiddlewareClass): TRoute;
begin
  Result := Middleware(C, []);
end;

function TRoute.Middleware(C: TMiddlewareClass; const Args: array of string): TRoute;
begin
  Push(FMiddleware, TMiddlewareConfig.Spec(C, Args));
  Result := Self;
end;

function TRoute.WithoutMiddleware(const List: array of string): TRoute;
begin
  PushAll(FWithout, List);
  Result := Self;
end;

function TRoute.WithoutMiddleware(C: TMiddlewareClass): TRoute;
begin
  Push(FWithout, TMiddlewareConfig.Spec(C, []));
  Result := Self;
end;

procedure TRoute.AddWhere(W: TWhere);
begin
  SetLength(FWheres, Length(FWheres) + 1);
  FWheres[High(FWheres)] := W;
end;

function TRoute.Can(const Ability: string; const Param: string): TRoute;
begin
  if Param = '' then Result := Middleware('can:' + Ability) else Result := Middleware('can:' + Ability + ',' + Param);
end;

function TRoute.Can(const Ability: string; Model: TClass): TRoute;
begin
  Config.RememberModel(Model);
  Result := Middleware('can:' + Ability + ',' + Model.ClassName);
end;

function TRoute.Where(const Param, Pattern: string): TRoute;
begin
  AddWhere(TWhere.Create(Param, wkRegex, Pattern, []));
  Result := Self;
end;

function TRoute.WhereNumber(const Param: string): TRoute;
begin
  AddWhere(TWhere.Create(Param, wkNumber, '[0-9]+', []));
  Result := Self;
end;

function TRoute.WhereAlpha(const Param: string): TRoute;
begin
  AddWhere(TWhere.Create(Param, wkAlpha, '[a-zA-Z]+', []));
  Result := Self;
end;

function TRoute.WhereAlphaNumeric(const Param: string): TRoute;
begin
  AddWhere(TWhere.Create(Param, wkAlphaNumeric, '[a-zA-Z0-9]+', []));
  Result := Self;
end;

function TRoute.WhereUuid(const Param: string): TRoute;
begin
  AddWhere(TWhere.Create(Param, wkUuid, 'uuid', []));
  Result := Self;
end;

function TRoute.WhereUlid(const Param: string): TRoute;
begin
  AddWhere(TWhere.Create(Param, wkUlid, 'ulid', []));
  Result := Self;
end;

function TRoute.WhereIn(const Param: string; const Values: array of string): TRoute;
begin
  AddWhere(TWhere.Create(Param, wkIn, 'in', Values));
  Result := Self;
end;

function TRoute.Domain(const S: string): TRoute;
begin
  FDomain := LowerCase(S);
  Result := Self;
end;

function TRoute.Missing(Func: TMissingFunc): TRoute;
begin
  FMissing := Func;
  Result := Self;
end;

function TRoute.WithTrashed: TRoute;
begin
  FTrashed := True;
  Result := Self;
end;

function TRoute.ScopeBindings: TRoute;
begin
  FScoped := True;
  Result := Self;
end;

function TRoute.WithoutScopedBindings: TRoute;
begin
  FScoped := False;
  Result := Self;
end;

function TRoute.ActionName: string;
var
  F: TFrame;
  Name_: string;
begin
  case FAction.Kind of
    akRedirect: Exit('redirect -> ' + FTarget);
    akInvoke: Exit(FAction.Cls.ClassName);
  end;
  Result := '';
  if FAction.Cls <> nil then Result := FAction.Cls.ClassName
  else if FAction.Data <> nil then Result := TObject(FAction.Data).ClassName;
  if FAction.Name <> '' then Exit(Result + '@' + FAction.Name);
  if Result <> '' then
  begin
    { only published methods have a name at run time }
    if FAction.Cls <> nil then Name_ := FAction.Cls.MethodName(FAction.Code)
    else Name_ := TObject(FAction.Data).ClassType.MethodName(FAction.Code);
    if Name_ <> '' then Result := Result + '@' + Name_;
    Exit;
  end;
  { standalone function: in dev mode we can tell where it is }
  if Locate(FAction.Code, F) then Result := ExtractFileName(F.FileName) + ':' + IntToStr(F.Line)
  else Result := 'function';
end;

function TRoute.SetVerbs(const Methods: array of string): TRoute;
begin
  FVerbs := VerbsOf(Methods);
  if vGet in FVerbs then System.Include(FVerbs, vHead);
  Result := Self;
end;

function TRoute.StepNames: TStringArray;
var
  I: Integer;
begin
  Result := nil;
  for I := 0 to High(FSteps) do Push(Result, TMiddlewareConfig.Spec(FSteps[I].Cls, FSteps[I].Args));
end;

function TRoute.ParamIndex(const Name: string): Integer;
begin
  for Result := 0 to High(FParams) do
    if FParams[Result] = Name then Exit;
  Result := -1;
end;

procedure TRoute.ParsePath;
var
  Parts, Hosts: TStringArray;
  I, K, P: Integer;
  S: string;
  Seg: TSegment;
  W: TWhere;
  SawOptional: Boolean;
  C: Char;

  procedure AddParam(const ParamName: string);
  var
    Ch: Char;
  begin
    if ParamName = '' then raise ERouting.Create('Unnamed parameter in route ' + FPath);
    for Ch in ParamName do
      if not (Ch in ['a'..'z', 'A'..'Z', '0'..'9', '_']) then
        raise ERouting.CreateFmt('Invalid parameter name in %s: %s', [FPath, ParamName]);
    if ParamIndex(ParamName) >= 0 then
      raise ERouting.CreateFmt('Duplicate parameter in %s: %s', [FPath, ParamName]);
    Push(FParams, ParamName);
    if Length(FParams) > MaxParams then raise ERouting.Create('Too many parameters in route ' + FPath);
  end;

begin
  FParams := nil;
  FSegments := nil;
  FHostParts := nil;
  SawOptional := False;
  if FPath <> '' then
  begin
    Parts := SplitBy(FPath, '/');
    for I := 0 to High(Parts) do
    begin
      Seg := Default(TSegment);
      S := Parts[I];
      if S[1] = '{' then
      begin
        if S[Length(S)] <> '}' then
          raise ERouting.CreateFmt('%s: the parameter must take up the whole segment between the slashes', [FPath]);
        S := Copy(S, 2, Length(S) - 2);
        Seg.IsParam := True;
        if (S <> '') and (S[Length(S)] = '?') then
        begin
          Seg.Optional := True;
          SetLength(S, Length(S) - 1);
        end;
        P := Pos(':', S);
        if P > 0 then
        begin
          Seg.Field := Copy(S, P + 1, MaxInt);
          SetLength(S, P - 1);
          for C in Seg.Field do
            if not (C in ['a'..'z', 'A'..'Z', '0'..'9', '_']) then
              raise ERouting.CreateFmt('Invalid field in %s: %s', [FPath, Seg.Field]);
        end;
        if SawOptional and not Seg.Optional then
          raise ERouting.CreateFmt('%s: an optional parameter can only be followed by another optional one', [FPath]);
        SawOptional := Seg.Optional;
        AddParam(S);
      end
      else
      begin
        if (Pos('{', S) > 0) or (Pos('}', S) > 0) then
          raise ERouting.CreateFmt('%s: the parameter must take up the whole segment between the slashes', [FPath]);
        if SawOptional then
          raise ERouting.CreateFmt('%s: an optional parameter can only be followed by another optional one', [FPath]);
      end;
      Seg.Text := S;
      SetLength(FSegments, I + 1);
      FSegments[I] := Seg;
    end;
  end;
  FPathParams := Length(FParams);
  if FDomain <> '' then
  begin
    Hosts := SplitBy(FDomain, '.');
    for I := 0 to High(Hosts) do
    begin
      S := Hosts[I];
      if (S <> '') and (S[1] = '{') and (S[Length(S)] = '}') then
      begin
        AddParam(Copy(S, 2, Length(S) - 2));
        S := '{';
      end;
      Push(FHostParts, S);
    end;
  end;

  { parameter rules: the route's own wins over the global pattern }
  FChecks := nil;
  SetLength(FChecks, Length(FParams));
  for I := 0 to High(FParams) do
  begin
    for K := 0 to High(Router.FPatterns) do
      if Router.FPatterns[K].Param = FParams[I] then
      begin
        W := nil;
        for P := 0 to High(FWheres) do
          if FWheres[P].FParam = FParams[I] then W := FWheres[P];
        if W = nil then Where(FParams[I], Router.FPatterns[K].Pattern);
      end;
    for K := 0 to High(FWheres) do
      if FWheres[K].FParam = FParams[I] then FChecks[I] := FWheres[K];
  end;
  for K := 0 to High(FWheres) do
    if ParamIndex(FWheres[K].FParam) < 0 then
    begin
      { a group's Where may name a parameter that only some routes have }
      Continue;
    end;
  { .* takes the rest of the path, slashes included, and is only valid in the last segment }
  P := 0;
  for I := 0 to High(FSegments) do
    if FSegments[I].IsParam then
    begin
      if (FChecks[P] <> nil) and (FChecks[P].FKind = wkAny) then
      begin
        if I < High(FSegments) then
          raise ERouting.CreateFmt('%s: .* can only be used in the last parameter', [FPath]);
        FSegments[I].IsRest := True;
      end;
      Inc(P);
    end;
end;

function TRoute.MatchHost(const Host: TSlice; var Values: TSlices): Boolean;
var
  P, Start, Stop: PChar;
  I, N: Integer;
begin
  P := Host.P;
  Stop := P + Host.Len;
  N := FPathParams;
  for I := 0 to High(FHostParts) do
  begin
    Start := P;
    while (P < Stop) and (P^ <> '.') do Inc(P);
    if FHostParts[I] = '{' then
    begin
      if P = Start then Exit(False);
      Values[N].P := Start;
      Values[N].Len := P - Start;
      Inc(N);
    end
    else if (P - Start <> Length(FHostParts[I])) or
      (StrLIComp(Start, PChar(FHostParts[I]), P - Start) <> 0) then Exit(False);
    if I < High(FHostParts) then
    begin
      if P >= Stop then Exit(False);
      Inc(P);
    end;
  end;
  Result := P >= Stop;
end;

{ decides which URL parameter feeds each method argument }
procedure TRoute.CompileArgs;
var
  I, K, Next, Models, Seg: Integer;
  C: TClass;
  S: string;
  Rule: TBindRule;
  Used: array of Boolean;

  procedure AddRule(Param: Integer; Cls: TBindableClass);
  var
    X, SegIdx: Integer;
  begin
    Rule := Default(TBindRule);
    Rule.Param := Param;
    Rule.Cls := Cls;
    Rule.Parent := -1;
    SegIdx := -1;
    for X := 0 to High(FSegments) do
      if FSegments[X].IsParam then
      begin
        Inc(SegIdx);
        if SegIdx = Param then Rule.Field := FSegments[X].Field;
      end;
    { Route.Bind / Route.Model take priority }
    for X := 0 to High(Router.FBinders) do
      if Router.FBinders[X].Param = FParams[Param] then
      begin
        Rule.Func := Router.FBinders[X].Func;
        if Rule.Cls = nil then Rule.Cls := Router.FBinders[X].Cls;
      end;
    if FScoped and (Length(FBinds) > 0) then Rule.Parent := FBinds[High(FBinds)].Param;
    SetLength(FBinds, Length(FBinds) + 1);
    FBinds[High(FBinds)] := Rule;
  end;

begin
  FBinds := nil;
  FRequestClass := TRequest;
  Models := 0;
  for I := 0 to FAction.Count - 1 do
  begin
    C := FAction.Args[I];
    if C.InheritsFrom(TRequest) then
    begin
      if (FRequestClass <> TRequest) and (C <> TRequest) then
        raise ERouting.CreateFmt('%s: only one FormRequest per route', [FPath]);
      if C <> TRequest then FRequestClass := TRequestClass(C);
      FArgParam[I] := -1;
    end
    else if C.InheritsFrom(TBindable) then
    begin
      Inc(Models);
      FArgParam[I] := -2;
    end
    else
      raise ERouting.CreateFmt('%s: %s is neither a TRequest nor a model (TBindable)', [FPath, C.ClassName]);
  end;
  if Models > FPathParams then
    raise ERouting.CreateFmt('%s: the method takes %d model(s), but the URL has %d parameter(s)', [FPath, Models, FPathParams]);

  Used := nil;
  SetLength(Used, FPathParams);
  { 1) by name: TCustomer <- {customer} }
  if FFirstModel < 0 then
    for I := 0 to FAction.Count - 1 do
    begin
      if FArgParam[I] <> -2 then Continue;
      S := SnakeCase(Copy(FAction.Args[I].ClassName, 2, MaxInt));
      for K := 0 to FPathParams - 1 do
        if not Used[K] and ((FParams[K] = S) or
          (CompareText(StringReplace(FParams[K], '_', '', [rfReplaceAll]), Copy(FAction.Args[I].ClassName, 2, MaxInt)) = 0)) then
        begin
          FArgParam[I] := K;
          Used[K] := True;
          Dec(Models);
          Break;
        end;
    end;
  { 2) by order, only when there is no ambiguity }
  Next := 0;
  if FFirstModel >= 0 then Next := FFirstModel
  else
  begin
    K := 0;
    for I := 0 to High(Used) do
      if not Used[I] then Inc(K);
    if (Models > 0) and (K <> Models) then
      raise ERouting.CreateFmt('%s: cannot tell which parameter maps to each model; use the class name ({customer} for TCustomer)', [FPath]);
  end;
  for I := 0 to FAction.Count - 1 do
    if FArgParam[I] = -2 then
    begin
      while (Next < FPathParams) and Used[Next] do Inc(Next);
      if Next >= FPathParams then raise ERouting.CreateFmt('%s: missing parameter for %s', [FPath, FAction.Args[I].ClassName]);
      FArgParam[I] := Next;
      Used[Next] := True;
    end;

  { URL order: parent before child }
  for K := 0 to FPathParams - 1 do
  begin
    Seg := -1;
    for I := 0 to FAction.Count - 1 do
      if FArgParam[I] = K then Seg := I;
    if Seg >= 0 then
    begin
      AddRule(K, TBindableClass(FAction.Args[Seg]));
      Continue;
    end;
    { explicit binding in an untyped route }
    for I := 0 to High(Router.FBinders) do
      if Router.FBinders[I].Param = FParams[K] then
      begin
        AddRule(K, Router.FBinders[I].Cls);
        Break;
      end;
  end;
end;

procedure TRoute.ResolveBindings(Request: TRequest);
var
  I: Integer;
  B: ^TBindRule;
  Obj, Parent: TBindable;
  Value: string;
  E: ERecordNotFound;
begin
  if Request.BindingsResolved then Exit;
  for I := 0 to High(FBinds) do
  begin
    B := @FBinds[I];
    if Request.RouteSlice(B^.Param).P = nil then Continue; { missing optional: nil }
    Value := Request.RouteValue(B^.Param);
    Parent := nil;
    if B^.Parent >= 0 then Parent := Request.BoundModel(FParams[B^.Parent]);
    if Assigned(B^.Func) then Obj := B^.Func(Value)
    else if Parent <> nil then Obj := Parent.ResolveChildRouteBinding(FParams[B^.Param], Value, B^.Field)
    else if FTrashed then Obj := B^.Cls.ResolveSoftDeletableRouteBinding(Value, B^.Field)
    else Obj := B^.Cls.ResolveRouteBinding(Value, B^.Field);
    if Obj = nil then
    begin
      if B^.Cls <> nil then
        E := ERecordNotFound.Create(404, Trans('http.model_not_found', ['model', Copy(B^.Cls.ClassName, 2, MaxInt), 'id', Value]))
      else
        E := ERecordNotFound.Create(404, StatusMessage(404));
      raise E;
    end;
    { a typed route trusts the type when calling the method }
    if (B^.Cls <> nil) and not (Obj is B^.Cls) then
      raise ERouting.CreateFmt('The binding for {%s} returned %s, expected %s', [FParams[B^.Param], Obj.ClassName, B^.Cls.ClassName]);
    Request.SetBound(B^.Param, Obj);
  end;
  Request.BindingsResolved := True;
end;

function TRoute.SubstituteBindings(Request: TRequest): TResponse;
begin
  Result := nil;
  if (FBinds = nil) or Request.BindingsResolved then Exit;
  if not Assigned(FMissing) then
  begin
    ResolveBindings(Request);
    Exit;
  end;
  try
    ResolveBindings(Request);
  except
    on ERecordNotFound do Result := ToResponse(FMissing(Request), Request);
  end;
end;

function TRoute.ExecuteSpecial(Request: TRequest): TObject;
var
  Target: string;
  I: Integer;
begin
  Result := nil;
  case FAction.Kind of
    akRedirect:
      begin
        Target := FTarget;
        { encoded: the value comes from the client and must not change the destination }
        for I := 0 to High(FParams) do
          Target := StringReplace(Target, '{' + FParams[I] + '}', UrlEncode(Request.RouteValue(I)), []);
        Result := Response.Redirect(Urls.UrlTo(Target), FTargetStatus);
      end;
    akNotFound: Abort(404, Trans('http.route_not_found', ['path', Request.Path]));
    akOptions: Result := Response.NoContent(200).Header('Allow', VerbList(Request.Allowed + [vOptions]));
  end;
end;

function TRoute.Execute(Request: TRequest): TObject;
type
  TCall1 = function(A: TObject): TObject of object;
  TCall2 = function(A, B: TObject): TObject of object;
  TCall3 = function(A, B, C: TObject): TObject of object;
var
  M: TMethod;
  C: TController;
  A: array[0..2] of TObject;
  I: Integer;
begin
  if FAction.Kind = akPlain then Exit(TPlainAction(FAction.Code)(Request));
  if FAction.Kind >= akRedirect then Exit(ExecuteSpecial(Request));
  if FAction.Cls <> nil then
  begin
    C := FAction.Cls.Create;
    C.FRequest := Request;
    if Length(FPlan^.Items) > 0 then Container.Inject(C, FPlan) else C.Injected;
    if FAction.Kind = akInvoke then Exit(C.Invoke(Request));
    M.Data := C;
  end
  else
    M.Data := FAction.Data;
  M.Code := FAction.Code;
  for I := 0 to FAction.Count - 1 do
    if FArgParam[I] < 0 then A[I] := Request
    else A[I] := Request.BoundModel(FParams[FArgParam[I]]);
  { safe: the request was created with the class the method expects, and the models were checked }
  case FAction.Count of
    1: Result := TCall1(M)(A[0]);
    2: Result := TCall2(M)(A[0], A[1]);
  else
    Result := TCall3(M)(A[0], A[1], A[2]);
  end;
end;
