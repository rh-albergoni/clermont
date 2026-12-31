{ Route.Get and the like, and groups. Part of Clermont.Routing }

{ ---------- TRouteMethods ---------- }

function MethodAction(const Method: TMethod; const Args: array of TClass): TRouteAction;
var
  I: Integer;
begin
  Result := Default(TRouteAction);
  Result.Kind := akMethod;
  Result.Code := Method.Code;
  Result.Data := Method.Data;
  if Method.Data = nil then
    raise ERouting.Create('Method of a nil object. Use Controller := Route.Controller<TMyController>; Route.Get(''/x'', Controller.Method)');
  if TObject(Method.Data) is TController then Result.Cls := TControllerClass(TObject(Method.Data).ClassType);
  Result.Count := Length(Args);
  for I := 0 to High(Args) do Result.Args[I] := Args[I];
end;

function PlainAction(Code: TPlainAction): TRouteAction;
begin
  Result := Default(TRouteAction);
  Result.Kind := akPlain;
  Result.Code := Code;
end;

function InvokeAction(Controller: TControllerClass): TRouteAction;
begin
  Result := Default(TRouteAction);
  Result.Kind := akInvoke;
  Result.Cls := Controller;
end;

const
  AllVerbs = [vGet, vHead, vPost, vPut, vPatch, vDelete, vOptions, vQuery];

function TRouteMethods.Typed(Verbs: TVerbs; const Path: string; const Method: TMethod; const Args: array of TClass): TRoute;
begin
  Result := Register(Verbs, Path, MethodAction(Method, Args));
end;

function TRouteMethods.Get(const Path: string; Action: TAction): TRoute;
begin
  Result := Typed([vGet], Path, TMethod(Action), [TRequest]);
end;

function TRouteMethods.Get(const Path: string; Action: TPlainAction): TRoute;
begin
  Result := Register([vGet], Path, PlainAction(Action));
end;

function TRouteMethods.Get(const Path: string; Action: TControllerClass): TRoute;
begin
  Result := Register([vGet], Path, InvokeAction(Action));
end;

generic function TRouteMethods.Get<A>(const Path: string; Action: specialize TAction1<A>): TRoute;
begin
  Result := Typed([vGet], Path, TMethod(Action), [TClass(A)]);
end;

generic function TRouteMethods.Get<A, B>(const Path: string; Action: specialize TAction2<A, B>): TRoute;
begin
  Result := Typed([vGet], Path, TMethod(Action), [TClass(A), TClass(B)]);
end;

generic function TRouteMethods.Get<A, B, C>(const Path: string; Action: specialize TAction3<A, B, C>): TRoute;
begin
  Result := Typed([vGet], Path, TMethod(Action), [TClass(A), TClass(B), TClass(C)]);
end;

function TRouteMethods.Post(const Path: string; Action: TAction): TRoute;
begin
  Result := Typed([vPost], Path, TMethod(Action), [TRequest]);
end;

function TRouteMethods.Post(const Path: string; Action: TPlainAction): TRoute;
begin
  Result := Register([vPost], Path, PlainAction(Action));
end;

function TRouteMethods.Post(const Path: string; Action: TControllerClass): TRoute;
begin
  Result := Register([vPost], Path, InvokeAction(Action));
end;

generic function TRouteMethods.Post<A>(const Path: string; Action: specialize TAction1<A>): TRoute;
begin
  Result := Typed([vPost], Path, TMethod(Action), [TClass(A)]);
end;

generic function TRouteMethods.Post<A, B>(const Path: string; Action: specialize TAction2<A, B>): TRoute;
begin
  Result := Typed([vPost], Path, TMethod(Action), [TClass(A), TClass(B)]);
end;

generic function TRouteMethods.Post<A, B, C>(const Path: string; Action: specialize TAction3<A, B, C>): TRoute;
begin
  Result := Typed([vPost], Path, TMethod(Action), [TClass(A), TClass(B), TClass(C)]);
end;

function TRouteMethods.Put(const Path: string; Action: TAction): TRoute;
begin
  Result := Typed([vPut], Path, TMethod(Action), [TRequest]);
end;

function TRouteMethods.Put(const Path: string; Action: TPlainAction): TRoute;
begin
  Result := Register([vPut], Path, PlainAction(Action));
end;

function TRouteMethods.Put(const Path: string; Action: TControllerClass): TRoute;
begin
  Result := Register([vPut], Path, InvokeAction(Action));
end;

generic function TRouteMethods.Put<A>(const Path: string; Action: specialize TAction1<A>): TRoute;
begin
  Result := Typed([vPut], Path, TMethod(Action), [TClass(A)]);
end;

generic function TRouteMethods.Put<A, B>(const Path: string; Action: specialize TAction2<A, B>): TRoute;
begin
  Result := Typed([vPut], Path, TMethod(Action), [TClass(A), TClass(B)]);
end;

generic function TRouteMethods.Put<A, B, C>(const Path: string; Action: specialize TAction3<A, B, C>): TRoute;
begin
  Result := Typed([vPut], Path, TMethod(Action), [TClass(A), TClass(B), TClass(C)]);
end;

function TRouteMethods.Patch(const Path: string; Action: TAction): TRoute;
begin
  Result := Typed([vPatch], Path, TMethod(Action), [TRequest]);
end;

function TRouteMethods.Patch(const Path: string; Action: TPlainAction): TRoute;
begin
  Result := Register([vPatch], Path, PlainAction(Action));
end;

function TRouteMethods.Patch(const Path: string; Action: TControllerClass): TRoute;
begin
  Result := Register([vPatch], Path, InvokeAction(Action));
end;

generic function TRouteMethods.Patch<A>(const Path: string; Action: specialize TAction1<A>): TRoute;
begin
  Result := Typed([vPatch], Path, TMethod(Action), [TClass(A)]);
end;

generic function TRouteMethods.Patch<A, B>(const Path: string; Action: specialize TAction2<A, B>): TRoute;
begin
  Result := Typed([vPatch], Path, TMethod(Action), [TClass(A), TClass(B)]);
end;

generic function TRouteMethods.Patch<A, B, C>(const Path: string; Action: specialize TAction3<A, B, C>): TRoute;
begin
  Result := Typed([vPatch], Path, TMethod(Action), [TClass(A), TClass(B), TClass(C)]);
end;

function TRouteMethods.Delete(const Path: string; Action: TAction): TRoute;
begin
  Result := Typed([vDelete], Path, TMethod(Action), [TRequest]);
end;

function TRouteMethods.Delete(const Path: string; Action: TPlainAction): TRoute;
begin
  Result := Register([vDelete], Path, PlainAction(Action));
end;

function TRouteMethods.Delete(const Path: string; Action: TControllerClass): TRoute;
begin
  Result := Register([vDelete], Path, InvokeAction(Action));
end;

generic function TRouteMethods.Delete<A>(const Path: string; Action: specialize TAction1<A>): TRoute;
begin
  Result := Typed([vDelete], Path, TMethod(Action), [TClass(A)]);
end;

generic function TRouteMethods.Delete<A, B>(const Path: string; Action: specialize TAction2<A, B>): TRoute;
begin
  Result := Typed([vDelete], Path, TMethod(Action), [TClass(A), TClass(B)]);
end;

generic function TRouteMethods.Delete<A, B, C>(const Path: string; Action: specialize TAction3<A, B, C>): TRoute;
begin
  Result := Typed([vDelete], Path, TMethod(Action), [TClass(A), TClass(B), TClass(C)]);
end;

function TRouteMethods.Options(const Path: string; Action: TAction): TRoute;
begin
  Result := Typed([vOptions], Path, TMethod(Action), [TRequest]);
end;

function TRouteMethods.Options(const Path: string; Action: TPlainAction): TRoute;
begin
  Result := Register([vOptions], Path, PlainAction(Action));
end;

function TRouteMethods.Any(const Path: string; Action: TAction): TRoute;
begin
  Result := Typed(AllVerbs, Path, TMethod(Action), [TRequest]);
end;

function TRouteMethods.Any(const Path: string; Action: TPlainAction): TRoute;
begin
  Result := Register(AllVerbs, Path, PlainAction(Action));
end;

function TRouteMethods.Match(const Methods: array of string; const Path: string; Action: TAction): TRoute;
begin
  Result := Typed(VerbsOf(Methods), Path, TMethod(Action), [TRequest]);
end;

function TRouteMethods.Match(const Methods: array of string; const Path: string; Action: TPlainAction): TRoute;
begin
  Result := Register(VerbsOf(Methods), Path, PlainAction(Action));
end;

generic function TRouteMethods.Match<A>(const Methods: array of string; const Path: string; Action: specialize TAction1<A>): TRoute;
begin
  Result := Typed([], Path, TMethod(Action), [TClass(A)]).SetVerbs(Methods);
end;

generic function TRouteMethods.Match<A, B>(const Methods: array of string; const Path: string; Action: specialize TAction2<A, B>): TRoute;
begin
  Result := Typed([], Path, TMethod(Action), [TClass(A), TClass(B)]).SetVerbs(Methods);
end;

function TRouteMethods.Fallback(Action: TAction): TRoute;
begin
  Result := Any('/{fallback}', Action).Where('fallback', '.*');
  Result.FFallback := True;
end;

function TRouteMethods.Fallback(Action: TPlainAction): TRoute;
begin
  Result := Any('/{fallback}', Action).Where('fallback', '.*');
  Result.FFallback := True;
end;

function TRouteMethods.Redirect(const Path, Target: string; Status: Integer): TRoute;
var
  RouteAction: TRouteAction;
begin
  RouteAction := Default(TRouteAction);
  RouteAction.Kind := akRedirect;
  Result := Register(AllVerbs, Path, RouteAction);
  Result.FTarget := Target;
  Result.FTargetStatus := Status;
end;

function TRouteMethods.PermanentRedirect(const Path, Target: string): TRoute;
begin
  Result := Redirect(Path, Target, 301);
end;

{ ---------- groups ---------- }

{ combines the outer attributes with the inner ones: prefixes and names are concatenated,
  middleware accumulates, the inner domain wins }
function MergeAttr(const Outer, Inner: TGroupAttributes): TGroupAttributes;
var
  I: Integer;
begin
  Result.Prefix := JoinPath(Outer.Prefix, Inner.Prefix);
  Result.NamePrefix := Outer.NamePrefix + Inner.NamePrefix;
  if Inner.Domain <> '' then Result.Domain := Inner.Domain else Result.Domain := Outer.Domain;
  Result.Middleware := Copy(Outer.Middleware);
  PushAll(Result.Middleware, Inner.Middleware);
  Result.Without := Copy(Outer.Without);
  PushAll(Result.Without, Inner.Without);
  Result.Wheres := Copy(Outer.Wheres);
  for I := 0 to High(Inner.Wheres) do
  begin
    SetLength(Result.Wheres, Length(Result.Wheres) + 1);
    Result.Wheres[High(Result.Wheres)] := Inner.Wheres[I];
  end;
  Result.Scoped := Outer.Scoped or Inner.Scoped;
end;

function TRouteRegistrar.Register(Verbs: TVerbs; const Path: string; const Action: TRouteAction): TRoute;
var
  Old: TGroupAttributes;
begin
  Old := Router.FGroup;
  Router.FGroup := MergeAttr(Old, FAttr);
  try
    Result := Router.Register(Verbs, Path, Action);
  finally
    Router.FGroup := Old;
  end;
end;

function TRouteRegistrar.Prefix(const Text: string): TRouteRegistrar;
begin
  FAttr.Prefix := JoinPath(FAttr.Prefix, Text);
  Result := Self;
end;

function TRouteRegistrar.Name(const Text: string): TRouteRegistrar;
begin
  FAttr.NamePrefix := FAttr.NamePrefix + Text;
  Result := Self;
end;

function TRouteRegistrar.Middleware(const Text: string): TRouteRegistrar;
begin
  Push(FAttr.Middleware, Text);
  Result := Self;
end;

function TRouteRegistrar.Middleware(const List: array of string): TRouteRegistrar;
begin
  PushAll(FAttr.Middleware, List);
  Result := Self;
end;

function TRouteRegistrar.Middleware(AMiddleware: TMiddlewareClass): TRouteRegistrar;
begin
  Result := Middleware(TMiddlewareConfig.Spec(AMiddleware, []));
end;

function TRouteRegistrar.WithoutMiddleware(const List: array of string): TRouteRegistrar;
begin
  PushAll(FAttr.Without, List);
  Result := Self;
end;

function TRouteRegistrar.Domain(const Text: string): TRouteRegistrar;
begin
  FAttr.Domain := LowerCase(Text);
  Result := Self;
end;

function TRouteRegistrar.Where(const Param, Pattern: string): TRouteRegistrar;
begin
  SetLength(FAttr.Wheres, Length(FAttr.Wheres) + 1);
  FAttr.Wheres[High(FAttr.Wheres)].Param := Param;
  FAttr.Wheres[High(FAttr.Wheres)].Pattern := Pattern;
  Result := Self;
end;

function TRouteRegistrar.ScopeBindings: TRouteRegistrar;
begin
  FAttr.Scoped := True;
  Result := Self;
end;

procedure TRouteRegistrar.Group(Proc: TRouteGroupProc);
begin
  Router.GroupWith(FAttr, Proc);
end;

function TRouteRegistrar.ApiResource(const Resource: string; Controller: TResourceControllerClass): TResourceRoutes;
var
  Old: TGroupAttributes;
begin
  Old := Router.FGroup;
  Router.FGroup := MergeAttr(Old, FAttr);
  try
    Result := Router.ApiResource(Resource, Controller);
  finally
    Router.FGroup := Old;
  end;
end;

function TRouteRegistrar.ApiSingleton(const Resource: string; Controller: TResourceControllerClass): TResourceRoutes;
var
  Old: TGroupAttributes;
begin
  Old := Router.FGroup;
  Router.FGroup := MergeAttr(Old, FAttr);
  try
    Result := Router.ApiSingleton(Resource, Controller);
  finally
    Router.FGroup := Old;
  end;
end;
