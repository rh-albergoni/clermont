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

function PairText(const V: TJsonValue): string;
begin
  if (V.AsObject <> nil) and (V.AsObject is TBindable) then Result := TBindable(V.AsObject).GetRouteKey
  else Result := V.AsText;
end;

function TUrlGenerator.Build(const RouteName: string; const Pairs: array of TJsonValue): string;
var
  R: TRoute;
  Used: array of Boolean;
  I, K: Integer;
  Seg: TSegment;
  Q, S: string;

  function Take(const Param: string; out Value: string): Boolean;
  var
    X: Integer;
  begin
    for X := 0 to High(Used) do
      if (Pairs[X * 2].AsText = Param) and not Pairs[X * 2 + 1].IsNull then
      begin
        Used[X] := True;
        Value := PairText(Pairs[X * 2 + 1]);
        Exit(True);
      end;
    Result := False;
  end;

begin
  if Odd(Length(Pairs)) then raise ERouting.Create('Url.Route expects pairs: parameter, value');
  R := Router.FindByName(RouteName);
  if R = nil then raise ERouting.CreateFmt('No route registered with the name: %s', [RouteName]);
  Used := nil;
  SetLength(Used, Length(Pairs) div 2);
  Result := '';
  for I := 0 to High(R.FSegments) do
  begin
    Seg := R.FSegments[I];
    if not Seg.IsParam then Result := Result + '/' + UrlEncode(Seg.Text)
    else if Take(Seg.Text, S) and (S <> '') then
    begin
      S := UrlEncode(S);
      if Seg.IsRest then S := StringReplace(S, '%2F', '/', [rfReplaceAll]);
      Result := Result + '/' + S;
    end
    else if not Seg.Optional then
      raise ERouting.CreateFmt('Url.Route(''%s''): missing parameter %s', [RouteName, Seg.Text])
    else Break;
  end;
  if Result = '' then Result := '/';
  if R.FDomain <> '' then
  begin
    S := R.FDomain;
    for K := R.FPathParams to High(R.FParams) do
    begin
      if not Take(R.FParams[K], Q) then
        raise ERouting.CreateFmt('Url.Route(''%s''): missing parameter %s', [RouteName, R.FParams[K]]);
      S := StringReplace(S, '{' + R.FParams[K] + '}', UrlEncode(Q), []);
    end;
    Result := Copy(FRoot, 1, Pos('://', FRoot) + 2) + S + Result;
  end;
  Q := '';
  for I := 0 to High(Used) do
    if not Used[I] and not Pairs[I * 2 + 1].IsNull then
    begin
      if Q = '' then Q := '?' else Q := Q + '&';
      Q := Q + UrlEncode(Pairs[I * 2].AsText) + '=' + UrlEncode(PairText(Pairs[I * 2 + 1]));
    end;
  Result := Result + Q;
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

function TUrlGenerator.Sign(const S: string; const Key: RawByteString): string;
var
  D: TSha256Digest;
begin
  HmacSha256(Key, RawByteString(S), D);
  Result := LowerCase(string(Sha256DigestToString(D)));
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
  S: string;
begin
  CheckReserved(Pairs);
  S := Route(RouteName, Pairs);
  if Pos('?', S) = 0 then S := S + '?' else S := S + '&';
  Result := Signed(S + 'expires=' + IntToStr(DateTimeToUnix(LocalTimeToUniversal(ExpiresAt))));
end;

function TUrlGenerator.HasValidSignature(Request: TRequest; const Ignore: array of string): Boolean;
var
  Part, Name, Given, Base, Q, Expires: string;
  P, I, Signatures, Expirations: Integer;
  Limit: Int64;
  Valid: Boolean;
begin
  if FKeys = nil then raise ERouting.Create('Set APP_KEY to use signed URLs: clermont key:generate');
  Q := '';
  Given := '';
  Expires := '';
  Signatures := 0;
  Expirations := 0;
  if Request.QueryString <> '' then
    for Part in SplitBy(Request.QueryString, '&') do
    begin
      P := Pos('=', Part);
      if P = 0 then P := Length(Part) + 1;
      Name := UrlDecode(PChar(Part), P - 1, True);
      if Name = 'signature' then
      begin
        Given := Copy(Part, P + 1, MaxInt);
        Inc(Signatures);
        Continue;
      end;
      if Name = 'expires' then
      begin
        Expires := Copy(Part, P + 1, MaxInt);
        Inc(Expirations);
      end
      else if InList(Name, Ignore) then Continue;
      if Q = '' then Q := '?' else Q := Q + '&';
      Q := Q + Part;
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
    if SafeEquals(Sign(Base + Q, FKeys[I]), LowerCase(Given)) then Valid := True;
  if not Valid then Exit(False);
  if Expirations = 0 then Exit(True);
  Result := TryStrToInt64(Expires, Limit) and (Limit > DateTimeToUnix(LocalTimeToUniversal(Now)));
end;
