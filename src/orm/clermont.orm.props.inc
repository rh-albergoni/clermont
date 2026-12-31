{ Reading and writing published properties. Part of Clermont.Orm }

{ ---------- reading and writing properties ---------- }

function OrdAt(Address: Pointer; Size: Integer): Int64; inline;
begin
  case Size of
    1: Result := PByte(Address)^;
    2: Result := PWord(Address)^;
    4: Result := PLongWord(Address)^;
  else
    Result := PInt64(Address)^;
  end;
end;

procedure SetOrdAt(Address: Pointer; Size: Integer; Value: Int64); inline;
begin
  case Size of
    1: PByte(Address)^ := Value;
    2: PWord(Address)^ := Value;
    4: PLongWord(Address)^ := Value;
  else
    PInt64(Address)^ := Value;
  end;
end;

{ Current value in a comparable form: number or text; "empty" is Num = 0 and Str = ''.
  True = really null (TNullable without a value or TJson nil) }
function ReadProp(Instance: TObject; Prop: PModelProp; out Num: Int64; out Txt: string): Boolean;
var
  Amount: Double;
  CurrentAmount: Currency;
  Address: Pointer;
begin
  Num := 0;
  Txt := '';
  Result := False;
  Address := Pointer(Instance) + Prop^.Offset;
  if Prop^.IsNullable and not PBoolean(Pointer(Instance) + Prop^.HasOffset)^ then Exit(True);
  case Prop^.Kind of
    pkInt32: Num := PLongint(Address)^;
    pkInt64: Num := PInt64(Address)^;
    pkText: if Prop^.Direct then Txt := PAnsiString(Address)^ else Txt := GetStrProp(Instance, Prop^.Info);
    pkDouble: if PDouble(Address)^ <> 0 then Num := PInt64(Address)^;
    pkBool, pkEnum: if Prop^.Direct then Num := OrdAt(Address, Prop^.Size) else Num := GetOrdProp(Instance, Prop^.Info);
    pkAnyInt: Num := GetInt64Prop(Instance, Prop^.Info);
    pkMoney:
      if Prop^.Direct then Num := PInt64(Address)^
      else
      begin
        CurrentAmount := GetFloatProp(Instance, Prop^.Info);
        Num := PInt64(@CurrentAmount)^;
      end;
    pkDate, pkDateTime, pkAnyFloat:
      begin
        if Prop^.Direct and (Prop^.Kind <> pkAnyFloat) then Amount := PDouble(Address)^ else Amount := GetFloatProp(Instance, Prop^.Info);
        if Amount <> 0 then Num := PInt64(@Amount)^;
      end;
    pkJson:
      if PPointer(Address)^ = nil then Result := True else Txt := ObjectToJson(TObject(PPointer(Address)^));
  end;
end;

procedure ClearProp(Instance: TObject; Prop: PModelProp);
var
  Address: Pointer;
begin
  Address := Pointer(Instance) + Prop^.Offset;
  if Prop^.IsNullable then PBoolean(Pointer(Instance) + Prop^.HasOffset)^ := False;
  case Prop^.Kind of
    pkInt32: PLongint(Address)^ := 0;
    pkInt64, pkDouble: PInt64(Address)^ := 0;
    pkText: if Prop^.Direct then PAnsiString(Address)^ := '' else SetStrProp(Instance, Prop^.Info, '');
    pkJson: PPointer(Address)^ := nil;
    pkBool, pkEnum: if Prop^.Direct then SetOrdAt(Address, Prop^.Size, 0) else SetOrdProp(Instance, Prop^.Info, 0);
    pkAnyInt: SetInt64Prop(Instance, Prop^.Info, 0);
  else
    if Prop^.Direct and (Prop^.Kind <> pkAnyFloat) then PInt64(Address)^ := 0 else SetFloatProp(Instance, Prop^.Info, 0);
  end;
end;

function EnumIndex(Prop: PModelProp; const Name: string): Integer;
begin
  for Result := 0 to High(Prop^.Names) do
    if Prop^.Names[Result] = Name then Exit;
  for Result := 0 to High(Prop^.Names) do
    if SameText(Prop^.Names[Result], Name) then Exit;
  Result := -1;
end;

procedure WriteProp(Instance: TObject; Prop: PModelProp; Cell: PDbCell);
var
  Address: Pointer;
  Total: Int64;
  Amount: Double;
  Text: string;
begin
  Address := Pointer(Instance) + Prop^.Offset;
  if Prop^.IsNullable then PBoolean(Pointer(Instance) + Prop^.HasOffset)^ := True;
  case Prop^.Kind of
    pkInt32:
      begin
        Total := CellToInt(Cell);
        if (Total > High(LongInt)) or (Total < Low(LongInt)) then
          raise EModel.CreateFmt('%s.%s: value does not fit in Integer, use Int64', [Instance.ClassName, Prop^.Name]);
        PLongint(Address)^ := Total;
      end;
    pkInt64: if Cell^.Kind = dkInt then PInt64(Address)^ := Cell^.Int else PInt64(Address)^ := CellToInt(Cell);
    pkText:
      if Prop^.Cast = ckEncrypted then
      begin
        if DecryptValue = nil then raise EModel.Create('Encrypted cast without Clermont.Encryption: set DecryptValue');
        Text := DecryptValue(CellToText(Cell));
        if Prop^.Direct then PAnsiString(Address)^ := Text else SetStrProp(Instance, Prop^.Info, Text);
      end
      else if Prop^.Direct then
      begin
        if Cell^.Kind in [dkText, dkDecimal, dkJson, dkBlob] then SetString(PAnsiString(Address)^, Cell^.Data, Cell^.Len)
        else PAnsiString(Address)^ := CellToText(Cell);
      end
      else
        SetStrProp(Instance, Prop^.Info, CellToText(Cell));
    pkDouble: PDouble(Address)^ := CellToFloat(Cell);
    pkMoney:
      begin
        Total := CellToMoney(Cell);
        if Prop^.Direct then PInt64(Address)^ := Total else SetFloatProp(Instance, Prop^.Info, PCurrency(@Total)^);
      end;
    pkDate, pkDateTime:
      begin
        Amount := CellToFloat(Cell);
        if Prop^.Direct then PDouble(Address)^ := Amount else SetFloatProp(Instance, Prop^.Info, Amount);
      end;
    pkBool:
      begin
        Total := Ord(CellToInt(Cell) <> 0);
        if Prop^.Direct then SetOrdAt(Address, Prop^.Size, Total) else SetOrdProp(Instance, Prop^.Info, Total);
      end;
    pkEnum:
      begin
        if Cell^.Kind = dkText then
        begin
          SetString(Text, Cell^.Data, Cell^.Len);
          Total := EnumIndex(Prop, Text);
        end
        else
        begin
          Total := CellToInt(Cell);
          Text := IntToStr(Total);
        end;
        if (Total < 0) or (Total > High(Prop^.Names)) then
          raise EModel.CreateFmt('%s.%s: unknown value %s', [Instance.ClassName, Prop^.Name, Text]);
        if Prop^.Direct then SetOrdAt(Address, Prop^.Size, Total) else SetOrdProp(Instance, Prop^.Info, Total);
      end;
    pkJson:
      begin
        SetString(Text, Cell^.Data, Cell^.Len);
        PPointer(Address)^ := Pointer(ParseJson(Text));
      end;
    pkAnyInt: SetInt64Prop(Instance, Prop^.Info, CellToInt(Cell));
    pkAnyFloat: SetFloatProp(Instance, Prop^.Info, CellToFloat(Cell));
  end;
end;

procedure WriteValueTo(Instance: TObject; Prop: PModelProp; const Value: TDbValue);
var
  Cell: TDbCell;
begin
  Cell.Kind := Value.Kind;
  Cell.Len := Length(Value.Text);
  case Value.Kind of
    dkInt, dkUInt, dkBool: Cell.Int := Value.Int;
    dkFloat, dkDate, dkDateTime, dkTime: Cell.Float := Value.Float;
  else
    Cell.Data := PChar(Value.Text);
  end;
  WriteProp(Instance, Prop, @Cell);
end;

{ number stored in Num/Txt -> value for the database }
function ToDbValue(Prop: PModelProp; Num: Int64; const Txt: string; Raw: Boolean): TDbValue;
begin
  case Prop^.Kind of
    pkText:
      begin
        Result := Txt;
        if Raw or (Prop^.Cast <> ckEncrypted) then Exit;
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
    pkEnum: Result := Prop^.Names[Num];
  else
    Result := Num;
  end;
end;

function ValueToJson(const Value: TDbValue): TJson;
var
  Writer: TJsonWriter;
begin
  Writer.Len := 0;
  Writer.Buf := '';
  WriteValue(Writer, Value, False);
  Result := ParseJson(Writer.Done);
end;
