{ TUrlGenerator. Part of Clermont.Routing }

{ ---------- TUrlGenerator ---------- }

procedure TUrlGenerator.Configure(const Root: string; const Keys: array of string);
var
  I: Integer;
begin
  FRoot := Root;
  while (FRoot <> '') and (FRoot[Length(FRoot)] = '/') do SetLength(FRoot, Length(FRoot) - 1);
  FKeys := nil;
  for I := 0 to High(Keys) do
  begin
    if Keys[I] = '' then Continue;
    SetLength(FKeys, Length(FKeys) + 1);
    if Copy(Keys[I], 1, 7) = 'base64:' then
      FKeys[High(FKeys)] := Base64ToBin(RawUtf8(Copy(Keys[I], 8, MaxInt)))
    else
      FKeys[High(FKeys)] := RawByteString(Keys[I]);
    if Length(FKeys[High(FKeys)]) < 16 then
      raise ERouting.Create('APP_KEY is invalid or too short. Run: clermont key:generate');
  end;
end;

function TUrlGenerator.UrlTo(const Path: string): string;
begin
  if (Pos('://', Path) > 0) or (Copy(Path, 1, 2) = '//') then Exit(Path);
  if (Path = '') or (Path = '/') then Exit(FRoot);
  if Path[1] = '/' then Result := FRoot + Path else Result := FRoot + '/' + Path;
end;

function PairText(const Value: TJsonValue): string;
begin
  if (Value.AsObject <> nil) and (Value.AsObject is TBindable) then Result := TBindable(Value.AsObject).GetRouteKey
  else Result := Value.AsText;
end;

function TUrlGenerator.Build(const RouteName: string; const Pairs: array of TJsonValue): string;
var
  CurrentRoute: TRoute;
  Used: array of Boolean;
  I, K: Integer;
  Seg: TSegment;
  Query, Domain: string;

  function Take(const Param: string; out Value: string): Boolean;
  var
    First: Integer;
  begin
    for First := 0 to High(Used) do
      if (Pairs[First * 2].AsText = Param) and not Pairs[First * 2 + 1].IsNull then
      begin
        Used[First] := True;
        Value := PairText(Pairs[First * 2 + 1]);
        Exit(True);
      end;
    Result := False;
  end;

begin
  if Odd(Length(Pairs)) then raise ERouting.Create('Url.Route expects pairs: parameter, value');
  CurrentRoute := Router.FindByName(RouteName);
  if CurrentRoute = nil then raise ERouting.CreateFmt('No route registered with the name: %s', [RouteName]);
  Used := nil;
  SetLength(Used, Length(Pairs) div 2);
  Result := '';
  for I := 0 to High(CurrentRoute.FSegments) do
  begin
    Seg := CurrentRoute.FSegments[I];
    if not Seg.IsParam then Result := Result + '/' + UrlEncode(Seg.Text)
    else if Take(Seg.Text, Domain) and (Domain <> '') then
    begin
      Domain := UrlEncode(Domain);
      if Seg.IsRest then Domain := StringReplace(Domain, '%2F', '/', [rfReplaceAll]);
      Result := Result + '/' + Domain;
    end
    else if not Seg.Optional then
      raise ERouting.CreateFmt('Url.Route(''%s''): missing parameter %s', [RouteName, Seg.Text])
    else Break;
  end;
  if Result = '' then Result := '/';
  if CurrentRoute.FDomain <> '' then
  begin
    Domain := CurrentRoute.FDomain;
    for K := CurrentRoute.FPathParams to High(CurrentRoute.FParams) do
    begin
      if not Take(CurrentRoute.FParams[K], Query) then
        raise ERouting.CreateFmt('Url.Route(''%s''): missing parameter %s', [RouteName, CurrentRoute.FParams[K]]);
      Domain := StringReplace(Domain, '{' + CurrentRoute.FParams[K] + '}', UrlEncode(Query), []);
    end;
    Result := Copy(FRoot, 1, Pos('://', FRoot) + 2) + Domain + Result;
  end;
  Query := '';
  for I := 0 to High(Used) do
    if not Used[I] and not Pairs[I * 2 + 1].IsNull then
    begin
      if Query = '' then Query := '?' else Query := Query + '&';
      Query := Query + UrlEncode(Pairs[I * 2].AsText) + '=' + UrlEncode(PairText(Pairs[I * 2 + 1]));
    end;
  Result := Result + Query;
end;

function TUrlGenerator.Path(const RouteName: string; const Pairs: array of TJsonValue): string;
begin
  Result := Build(RouteName, Pairs);
end;

function TUrlGenerator.Route(const RouteName: string): string;
begin
  Result := Route(RouteName, []);
end;

function TUrlGenerator.Route(const RouteName: string; const Pairs: array of TJsonValue): string;
begin
  Result := UrlTo(Build(RouteName, Pairs));
end;

function TUrlGenerator.Sign(const Text: string; const Key: RawByteString): string;
var
  Digest: TSha256Digest;
begin
  HmacSha256(Key, RawByteString(Text), Digest);
  Result := LowerCase(string(Sha256DigestToString(Digest)));
end;

function TUrlGenerator.Signed(const Url: string): string;
begin
  if FKeys = nil then raise ERouting.Create('Set APP_KEY to use signed URLs: clermont key:generate');
  Result := Url;
  if Pos('?', Url) = 0 then Result := Result + '?' else Result := Result + '&';
  Result := Result + 'signature=' + Sign(Url, FKeys[0]);
end;

procedure CheckReserved(const Pairs: array of TJsonValue);
var
  I: Integer;
begin
  for I := 0 to Length(Pairs) div 2 - 1 do
    if InList(Pairs[I * 2].AsText, ['signature', 'expires']) then
      raise ERouting.Create('signature and expires are reserved in signed URLs');
end;

function TUrlGenerator.SignedRoute(const RouteName: string; const Pairs: array of TJsonValue): string;
begin
  CheckReserved(Pairs);
  Result := Signed(Route(RouteName, Pairs));
end;

function TUrlGenerator.TemporarySignedRoute(const RouteName: string; ExpiresAt: TDateTime; const Pairs: array of TJsonValue): string;
var
  Text: string;
begin
  CheckReserved(Pairs);
  Text := Route(RouteName, Pairs);
  if Pos('?', Text) = 0 then Text := Text + '?' else Text := Text + '&';
  Result := Signed(Text + 'expires=' + IntToStr(DateTimeToUnix(LocalTimeToUniversal(ExpiresAt))));
end;

function TUrlGenerator.HasValidSignature(Request: TRequest; const Ignore: array of string): Boolean;
var
  Part, Name, Given, Base, Query, Expires: string;
  Position, I, Signatures, Expirations: Integer;
  Limit: Int64;
  Valid: Boolean;
begin
  if FKeys = nil then raise ERouting.Create('Set APP_KEY to use signed URLs: clermont key:generate');
  Query := '';
  Given := '';
  Expires := '';
  Signatures := 0;
  Expirations := 0;
  if Request.QueryString <> '' then
    for Part in SplitBy(Request.QueryString, '&') do
    begin
      Position := Pos('=', Part);
      if Position = 0 then Position := Length(Part) + 1;
      Name := UrlDecode(PChar(Part), Position - 1, True);
      if Name = 'signature' then
      begin
        Given := Copy(Part, Position + 1, MaxInt);
        Inc(Signatures);
        Continue;
      end;
      if Name = 'expires' then
      begin
        Expires := Copy(Part, Position + 1, MaxInt);
        Inc(Expirations);
      end
      else if InList(Name, Ignore) then Continue;
      if Query = '' then Query := '?' else Query := Query + '&';
      Query := Query + Part;
    end;
  { repeated: no way to know which one counts }
  if (Signatures <> 1) or (Expirations > 1) then Exit(False);
  { uses app.url, not the Host header, which the client controls. Custom domain: the one from the route }
  Base := FRoot;
  if (Request.CurrentRoute is TRoute) and (TRoute(Request.CurrentRoute).FDomain <> '') then
    Base := Copy(FRoot, 1, Pos('://', FRoot) + 2) + Request.Host;
  if Request.Path = '/' then Base := UrlTo('/') else Base := Base + '/' + Request.Path;
  Valid := False;
  for I := 0 to High(FKeys) do
    if SafeEquals(Sign(Base + Query, FKeys[I]), LowerCase(Given)) then Valid := True;
  if not Valid then Exit(False);
  if Expirations = 0 then Exit(True);
  Result := TryStrToInt64(Expires, Limit) and (Limit > DateTimeToUnix(LocalTimeToUniversal(Now)));
end;
