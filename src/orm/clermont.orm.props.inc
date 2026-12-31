{ Reading and writing published properties. Part of Clermont.Orm }

{ ---------- reading and writing properties ---------- }

function OrdAt(A: Pointer; Size: Integer): Int64; inline;
begin
  case Size of
    1: Result := PByte(A)^;
    2: Result := PWord(A)^;
    4: Result := PLongWord(A)^;
  else
    Result := PInt64(A)^;
  end;
end;

procedure SetOrdAt(A: Pointer; Size: Integer; V: Int64); inline;
begin
  case Size of
    1: PByte(A)^ := V;
    2: PWord(A)^ := V;
    4: PLongWord(A)^ := V;
  else
    PInt64(A)^ := V;
  end;
end;

{ Current value in a comparable form: number or text; "empty" is Num = 0 and Str = ''.
  True = really null (TNullable without a value or TJson nil) }
function ReadProp(O: TObject; P: PModelProp; out Num: Int64; out Txt: string): Boolean;
var
  D: Double;
  C: Currency;
  A: Pointer;
begin
  Num := 0;
  Txt := '';
  Result := False;
  A := Pointer(O) + P^.Offset;
  if P^.IsNullable and not PBoolean(Pointer(O) + P^.HasOffset)^ then Exit(True);
  case P^.Kind of
    pkInt32: Num := PLongint(A)^;
    pkInt64: Num := PInt64(A)^;
    pkText: if P^.Direct then Txt := PAnsiString(A)^ else Txt := GetStrProp(O, P^.Info);
    pkDouble: if PDouble(A)^ <> 0 then Num := PInt64(A)^;
    pkBool, pkEnum: if P^.Direct then Num := OrdAt(A, P^.Size) else Num := GetOrdProp(O, P^.Info);
    pkAnyInt: Num := GetInt64Prop(O, P^.Info);
    pkMoney:
      if P^.Direct then Num := PInt64(A)^
      else
      begin
        C := GetFloatProp(O, P^.Info);
        Num := PInt64(@C)^;
      end;
    pkDate, pkDateTime, pkAnyFloat:
      begin
        if P^.Direct and (P^.Kind <> pkAnyFloat) then D := PDouble(A)^ else D := GetFloatProp(O, P^.Info);
        if D <> 0 then Num := PInt64(@D)^;
      end;
    pkJson:
      if PPointer(A)^ = nil then Result := True else Txt := ObjectToJson(TObject(PPointer(A)^));
  end;
end;

procedure ClearProp(O: TObject; P: PModelProp);
var
  A: Pointer;
begin
  A := Pointer(O) + P^.Offset;
  if P^.IsNullable then PBoolean(Pointer(O) + P^.HasOffset)^ := False;
  case P^.Kind of
    pkInt32: PLongint(A)^ := 0;
    pkInt64, pkDouble: PInt64(A)^ := 0;
    pkText: if P^.Direct then PAnsiString(A)^ := '' else SetStrProp(O, P^.Info, '');
    pkJson: PPointer(A)^ := nil;
    pkBool, pkEnum: if P^.Direct then SetOrdAt(A, P^.Size, 0) else SetOrdProp(O, P^.Info, 0);
    pkAnyInt: SetInt64Prop(O, P^.Info, 0);
  else
    if P^.Direct and (P^.Kind <> pkAnyFloat) then PInt64(A)^ := 0 else SetFloatProp(O, P^.Info, 0);
  end;
end;

function EnumIndex(P: PModelProp; const Name: string): Integer;
begin
  for Result := 0 to High(P^.Names) do
    if P^.Names[Result] = Name then Exit;
  for Result := 0 to High(P^.Names) do
    if SameText(P^.Names[Result], Name) then Exit;
  Result := -1;
end;

procedure WriteProp(O: TObject; P: PModelProp; C: PDbCell);
var
  A: Pointer;
  M: Int64;
  D: Double;
  T: string;
begin
  A := Pointer(O) + P^.Offset;
  if P^.IsNullable then PBoolean(Pointer(O) + P^.HasOffset)^ := True;
  case P^.Kind of
    pkInt32:
      begin
        M := CellToInt(C);
        if (M > High(LongInt)) or (M < Low(LongInt)) then
          raise EModel.CreateFmt('%s.%s: value does not fit in Integer, use Int64', [O.ClassName, P^.Name]);
        PLongint(A)^ := M;
      end;
    pkInt64: if C^.Kind = dkInt then PInt64(A)^ := C^.I else PInt64(A)^ := CellToInt(C);
    pkText:
      if P^.Cast = ckEncrypted then
      begin
        if DecryptValue = nil then raise EModel.Create('Encrypted cast without Clermont.Encryption: set DecryptValue');
        T := DecryptValue(CellToText(C));
        if P^.Direct then PAnsiString(A)^ := T else SetStrProp(O, P^.Info, T);
      end
      else if P^.Direct then
      begin
        if C^.Kind in [dkText, dkDecimal, dkJson, dkBlob] then SetString(PAnsiString(A)^, C^.P, C^.Len)
        else PAnsiString(A)^ := CellToText(C);
      end
      else
        SetStrProp(O, P^.Info, CellToText(C));
    pkDouble: PDouble(A)^ := CellToFloat(C);
    pkMoney:
      begin
        M := CellToMoney(C);
        if P^.Direct then PInt64(A)^ := M else SetFloatProp(O, P^.Info, PCurrency(@M)^);
      end;
    pkDate, pkDateTime:
      begin
        D := CellToFloat(C);
        if P^.Direct then PDouble(A)^ := D else SetFloatProp(O, P^.Info, D);
      end;
    pkBool:
      begin
        M := Ord(CellToInt(C) <> 0);
        if P^.Direct then SetOrdAt(A, P^.Size, M) else SetOrdProp(O, P^.Info, M);
      end;
    pkEnum:
      begin
        if C^.Kind = dkText then
        begin
          SetString(T, C^.P, C^.Len);
          M := EnumIndex(P, T);
        end
        else
        begin
          M := CellToInt(C);
          T := IntToStr(M);
        end;
        if (M < 0) or (M > High(P^.Names)) then
          raise EModel.CreateFmt('%s.%s: unknown value %s', [O.ClassName, P^.Name, T]);
        if P^.Direct then SetOrdAt(A, P^.Size, M) else SetOrdProp(O, P^.Info, M);
      end;
    pkJson:
      begin
        SetString(T, C^.P, C^.Len);
        PPointer(A)^ := Pointer(ParseJson(T));
      end;
    pkAnyInt: SetInt64Prop(O, P^.Info, CellToInt(C));
    pkAnyFloat: SetFloatProp(O, P^.Info, CellToFloat(C));
  end;
end;

procedure WriteValueTo(O: TObject; P: PModelProp; const V: TDbValue);
var
  C: TDbCell;
begin
  C.Kind := V.Kind;
  C.Len := Length(V.S);
  case V.Kind of
    dkInt, dkUInt, dkBool: C.I := V.I;
    dkFloat, dkDate, dkDateTime, dkTime: C.D := V.D;
  else
    C.P := PChar(V.S);
  end;
  WriteProp(O, P, @C);
end;

{ number stored in Num/Txt -> value for the database }
function ToDbValue(P: PModelProp; Num: Int64; const Txt: string; Raw: Boolean): TDbValue;
begin
  case P^.Kind of
    pkText:
      begin
        Result := Txt;
        if Raw or (P^.Cast <> ckEncrypted) then Exit;
        if EncryptValue = nil then raise EModel.Create('Encrypted cast without Clermont.Encryption: set EncryptValue');
        Result := EncryptValue(Txt);
      end;
    pkJson:
      begin
        Result := Txt;
        Result.Kind := dkJson;
      end;
    pkBool: Result := Num <> 0;
    pkMoney: Result := PCurrency(@Num)^;
    pkDouble, pkAnyFloat: Result := PDouble(@Num)^;
    pkDate: Result := PDate(@Num)^;
    pkDateTime: Result := PDateTime(@Num)^;
    pkEnum: Result := P^.Names[Num];
  else
    Result := Num;
  end;
end;

function ValueToJson(const V: TDbValue): TJson;
var
  W: TJsonWriter;
begin
  W.Len := 0;
  W.Buf := '';
  WriteValue(W, V, False);
  Result := ParseJson(W.Done);
end;
