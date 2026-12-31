{ Test foundation: comparable values, assertion count, readable diffs and TAssert (the general assertions).
  Apps use Clermont.Testing, which brings everything together. }
unit Clermont.Testing.Core;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils, Classes, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Nullable, Clermont.Support;

type
  { failed assertion }
  EAssertionFailedError = class(Exception);
  { MarkTestSkipped }
  ESkippedTest = class(Exception);
  { MarkTestIncomplete }
  EIncompleteTest = class(Exception);
  { DD: dumps and stops the run }
  EStopTests = class(Exception);

  { Any comparable value: 10, 'text', 1.5, True, Now, Carbon, Currency, nil, TNullable, TJson or another object }
  TTestValue = record
  private
    FKind: (tkNil, tkInt, tkUInt, tkFloat, tkMoney, tkDate, tkBool, tkText, tkObj);
    FInt: Int64;
    FFloat: Double;
    FText: string;
    FObj: TObject;
    function Scalar: TTestValue;
    function IsNumber: Boolean;
    function AsFloat: Double;
  public
    class operator := (Value: Int64): TTestValue;
    class operator := (Value: QWord): TTestValue;
    class operator := (const Value: string): TTestValue;
    class operator := (Float: Double): TTestValue;
    class operator := (Amount: Currency): TTestValue;
    class operator := (Float: TDateTime): TTestValue;
    class operator := (Day: TDate): TTestValue;
    class operator := (Flag: Boolean): TTestValue;
    class operator := (Instance: TObject): TTestValue;
    class operator := (const Moment: Carbon): TTestValue;
    class operator := (const NullInt: TNullInt): TTestValue;
    class operator := (const NullInt: TNullInt32): TTestValue;
    class operator := (const NullFloat: TNullFloat): TTestValue;
    class operator := (const NullMoney: TNullMoney): TTestValue;
    class operator := (const NullText: TNullText): TTestValue;
    class operator := (const NullBool: TNullBool): TTestValue;
    class operator := (const DateTime: TNullDateTime): TTestValue;
    class operator := (const NullDate: TNullDate): TTestValue;
    { how it appears in messages: 'text', 10, null, TCustomer }
    function Show: string;
    function IsNull: Boolean;
  end;

  TTestMethod = procedure of object;

  { The assertions. TTestCase inherits from here; a test helper class can inherit too }
  {$M+}
  TAssert = class
  public
    procedure Fail(const Msg: string = '');
    procedure AssertTrue(Condition: Boolean; const Msg: string = '');
    procedure AssertFalse(Condition: Boolean; const Msg: string = '');
    { Compares by value: numbers with each other (10 = 10.0), dates with millisecond precision, JSON by content.
      Text is never equal to a number. Other objects: the same instance }
    procedure AssertEquals(const Expected, Actual: TTestValue; const Msg: string = ''); overload;
    procedure AssertEquals(const Expected, Actual: array of string; const Msg: string = ''); overload;
    procedure AssertEquals(const Expected, Actual: array of Int64; const Msg: string = ''); overload;
    procedure AssertNotEquals(const Expected, Actual: TTestValue; const Msg: string = '');
    procedure AssertEqualsWithDelta(Expected, Actual, Delta: Double; const Msg: string = '');
    procedure AssertEqualsIgnoringCase(const Expected, Actual: string; const Msg: string = '');
    { the same instance }
    procedure AssertSame(Expected, Actual: TObject; const Msg: string = '');
    procedure AssertNotSame(Expected, Actual: TObject; const Msg: string = '');
    procedure AssertNull(const Actual: TTestValue; const Msg: string = '');
    procedure AssertNotNull(const Actual: TTestValue; const Msg: string = '');
    { '', 0, False, nil, empty list }
    procedure AssertEmpty(const Actual: TTestValue; const Msg: string = '');
    procedure AssertNotEmpty(const Actual: TTestValue; const Msg: string = '');
    procedure AssertCount(Expected: Integer; List: TManagedList; const Msg: string = ''); overload;
    procedure AssertCount(Expected: Integer; List: TJson; const Msg: string = ''); overload;
    procedure AssertCount(Expected: Integer; const List: array of string; const Msg: string = ''); overload;
    { AssertCount(2, Length(Items)) works for any array }
    procedure AssertCount(Expected, Actual: Integer; const Msg: string = ''); overload;
    procedure AssertContains(const Needle: string; const List: array of string; const Msg: string = ''); overload;
    procedure AssertContains(Item: TObject; List: TManagedList; const Msg: string = ''); overload;
    procedure AssertNotContains(const Needle: string; const List: array of string; const Msg: string = '');
    procedure AssertStringContainsString(const Needle, Text: string; const Msg: string = '');
    procedure AssertStringNotContainsString(const Needle, Text: string; const Msg: string = '');
    procedure AssertStringContainsStringIgnoringCase(const Needle, Text: string; const Msg: string = '');
    procedure AssertStringStartsWith(const Prefix, Text: string; const Msg: string = '');
    procedure AssertStringEndsWith(const Suffix, Text: string; const Msg: string = '');
    { '/^[a-z]+$/i' }
    procedure AssertMatchesRegularExpression(const Pattern, Text: string; const Msg: string = '');
    procedure AssertDoesNotMatchRegularExpression(const Pattern, Text: string; const Msg: string = '');
    { expected value first: AssertGreaterThan(5, Value) = Value > 5 }
    procedure AssertGreaterThan(Expected, Actual: Double; const Msg: string = '');
    procedure AssertGreaterThanOrEqual(Expected, Actual: Double; const Msg: string = '');
    procedure AssertLessThan(Expected, Actual: Double; const Msg: string = '');
    procedure AssertLessThanOrEqual(Expected, Actual: Double; const Msg: string = '');
    procedure AssertInstanceOf(ClassRef: TClass; Actual: TObject; const Msg: string = '');
    procedure AssertNotInstanceOf(ClassRef: TClass; Actual: TObject; const Msg: string = '');
    procedure AssertFileExists(const FileName: string; const Msg: string = '');
    procedure AssertFileDoesNotExist(const FileName: string; const Msg: string = '');
    procedure AssertDirectoryExists(const Dir: string; const Msg: string = '');
    { two equal JSON texts, ignoring whitespace and key order }
    procedure AssertJsonStringEqualsJsonString(const Expected, Actual: string; const Msg: string = '');
    { Method must raise Value (or a descendant); MsgPart, if given, must appear in the message }
    procedure AssertThrows(Value: ExceptClass; Method: TTestMethod; const MsgPart: string = '');
    procedure AssertDoesntThrow(Method: TTestMethod);
    procedure MarkTestSkipped(const Msg: string = '');
    procedure MarkTestIncomplete(const Msg: string = '');
  end;
  {$M-}

{ one more assertion made }
procedure CountAssertion;
{ raises EAssertionFailedError }
procedure AssertionFailed(const Msg: string);
{ counts, and fails with Msg if Condition is False }
procedure Check(Condition: Boolean; const Msg: string);
{ 'Custom' + blank line + 'Default' }
function JoinMessage(const Custom, Default: string): string;

{ JSON equality: numbers by value, text differs from number. Subset: Expected may have fewer keys }
function JsonEquals(Expected, Actual: TJson; Subset: Boolean = False): Boolean;
{ new tree, values only: resolves objects held by reference (models, lists) }
function PlainJson(Json: TJson): TJson;
{ indented. SortKeys: to compare regardless of order }
function PrettyJson(Json: TJson; SortKeys: Boolean = False): string;
{ '-' lines only in Expected, '+' only in Actual, with the matching ones around them }
function LineDiff(const Expected, Actual: string): string;
{ cuts huge texts }
function Shorten(const Text: string; Max: Integer = 3000): string;

var
  { since the start of the current test }
  AssertionCount: Integer = 0;

implementation

uses
  Clermont.Regex;

procedure CountAssertion;
begin
  Inc(AssertionCount);
end;

procedure AssertionFailed(const Msg: string);
begin
  raise EAssertionFailedError.Create(Msg);
end;

procedure Check(Condition: Boolean; const Msg: string);
begin
  Inc(AssertionCount);
  if not Condition then AssertionFailed(Msg);
end;

function JoinMessage(const Custom, Default: string): string;
begin
  if Custom = '' then Result := Default else Result := Custom + #10 + Default;
end;

function Shorten(const Text: string; Max: Integer): string;
var
  Count: Integer;
begin
  if Length(Text) <= Max then Exit(Text);
  Count := Max;
  { does not cut a character in half }
  while (Count > 0) and (Ord(Text[Count + 1]) and $C0 = $80) do Dec(Count);
  Result := Copy(Text, 1, Count) + '... (' + IntToStr(Length(Text)) + ' bytes)';
end;

{ ---------- TTestValue ---------- }

class operator TTestValue.:= (Value: Int64): TTestValue;
begin
  Result := Default(TTestValue);
  Result.FKind := tkInt;
  Result.FInt := Value;
end;

class operator TTestValue.:= (Value: QWord): TTestValue;
begin
  Result := Default(TTestValue);
  if Value <= QWord(High(Int64)) then Result.FKind := tkInt else Result.FKind := tkUInt;
  Result.FInt := Int64(Value);
end;

class operator TTestValue.:= (const Value: string): TTestValue;
begin
  Result := Default(TTestValue);
  Result.FKind := tkText;
  Result.FText := Value;
end;

class operator TTestValue.:= (Float: Double): TTestValue;
begin
  Result := Default(TTestValue);
  Result.FKind := tkFloat;
  Result.FFloat := Float;
end;

class operator TTestValue.:= (Amount: Currency): TTestValue;
begin
  Result := Default(TTestValue);
  Result.FKind := tkMoney;
  Result.FInt := PInt64(@Amount)^;
end;

class operator TTestValue.:= (Float: TDateTime): TTestValue;
begin
  Result := Default(TTestValue);
  Result.FKind := tkDate;
  Result.FFloat := Float;
end;

class operator TTestValue.:= (Day: TDate): TTestValue;
begin
  Result := Default(TTestValue);
  Result.FKind := tkDate;
  Result.FFloat := Day;
end;

class operator TTestValue.:= (Flag: Boolean): TTestValue;
begin
  Result := Default(TTestValue);
  Result.FKind := tkBool;
  Result.FInt := Ord(Flag);
end;

class operator TTestValue.:= (Instance: TObject): TTestValue;
begin
  Result := Default(TTestValue);
  Result.FObj := Instance;
  if Instance <> nil then Result.FKind := tkObj;
end;

class operator TTestValue.:= (const Moment: Carbon): TTestValue;
begin
  Result := Moment.ToDateTime;
end;

class operator TTestValue.:= (const NullInt: TNullInt): TTestValue;
begin
  if NullInt.IsNull then Result := Default(TTestValue) else Result := NullInt.Value;
end;

class operator TTestValue.:= (const NullInt: TNullInt32): TTestValue;
begin
  if NullInt.IsNull then Result := Default(TTestValue) else Result := Int64(NullInt.Value);
end;

class operator TTestValue.:= (const NullFloat: TNullFloat): TTestValue;
begin
  if NullFloat.IsNull then Result := Default(TTestValue) else Result := NullFloat.Value;
end;

class operator TTestValue.:= (const NullMoney: TNullMoney): TTestValue;
begin
  if NullMoney.IsNull then Result := Default(TTestValue) else Result := NullMoney.Value;
end;

class operator TTestValue.:= (const NullText: TNullText): TTestValue;
begin
  if NullText.IsNull then Result := Default(TTestValue) else Result := NullText.Value;
end;

class operator TTestValue.:= (const NullBool: TNullBool): TTestValue;
begin
  if NullBool.IsNull then Result := Default(TTestValue) else Result := NullBool.Value;
end;

class operator TTestValue.:= (const DateTime: TNullDateTime): TTestValue;
begin
  if DateTime.IsNull then Result := Default(TTestValue) else Result := DateTime.Value;
end;

class operator TTestValue.:= (const NullDate: TNullDate): TTestValue;
begin
  if NullDate.IsNull then Result := Default(TTestValue) else Result := NullDate.Value;
end;

{ a scalar TJson becomes the value itself: AssertEquals(1, Response.Json('id')) }
function TTestValue.Scalar: TTestValue;
var
  Instance: TJson;
  Count: Int64;
  Number: Double;
begin
  Result := Self;
  if (FKind <> tkObj) or not (FObj is TJson) then Exit;
  Instance := PlainJson(TJson(FObj));
  case Instance.Kind of
    jkNull: Result := Default(TTestValue);
    jkBool: Result := Instance.AsBool;
    jkString: Result := Instance.Text;
    jkNumber:
      if Instance.TryInt(Count) then Result := Count
      else if Instance.TryFloat(Number) then Result := Number
      else Result := Instance.Text;
  else
    Result.FObj := Instance;
  end;
end;

function TTestValue.IsNumber: Boolean;
begin
  Result := FKind in [tkInt, tkUInt, tkFloat, tkMoney];
end;

function TTestValue.AsFloat: Double;
begin
  case FKind of
    tkFloat, tkDate: Result := FFloat;
    tkMoney: Result := FInt / 10000;
    tkUInt: Result := QWord(FInt);
  else
    Result := FInt;
  end;
end;

function TTestValue.IsNull: Boolean;
begin
  Result := (FKind = tkNil) or ((FKind = tkObj) and (FObj is TJson) and (PlainJson(TJson(FObj)).Kind = jkNull));
end;

function FloatText(Number: Double): string;
var
  Settings: TFormatSettings;
begin
  Settings := DefaultFormatSettings;
  Settings.DecimalSeparator := '.';
  Result := FloatToStrF(Number, ffGeneral, 15, 0, Settings);
end;

function TTestValue.Show: string;
var
  TestValue: TTestValue;
begin
  TestValue := Scalar;
  case TestValue.FKind of
    tkNil: Result := 'null';
    tkInt: Result := IntToStr(TestValue.FInt);
    tkUInt: Result := IntToStr(QWord(TestValue.FInt));
    tkFloat, tkMoney: Result := FloatText(TestValue.AsFloat);
    tkDate: Result := FormatDateTime('yyyy"-"mm"-"dd hh":"nn":"ss"."zzz', TestValue.FFloat);
    tkBool: if TestValue.FInt <> 0 then Result := 'true' else Result := 'false';
    tkText: Result := '''' + TestValue.FText + '''';
  else
    if TestValue.FObj is TJson then Result := PrettyJson(TJson(TestValue.FObj))
    else Result := 'object ' + TestValue.FObj.ClassName;
  end;
end;

function SameValues(const Left, Right: TTestValue): Boolean;
begin
  if (Left.FKind = tkNil) or (Right.FKind = tkNil) then Exit(Left.FKind = Right.FKind);
  if Left.IsNumber and Right.IsNumber then
  begin
    if (Left.FKind = Right.FKind) and (Left.FKind <> tkFloat) then Exit(Left.FInt = Right.FInt);
    if (Left.FKind in [tkInt, tkUInt]) and (Right.FKind in [tkInt, tkUInt]) then Exit(False);
    { money vs literal: 10.1 is not exact in Double; the fourth decimal decides }
    if (Left.FKind = tkMoney) or (Right.FKind = tkMoney) then Exit(Abs(Left.AsFloat - Right.AsFloat) < 0.00005);
    Exit(Left.AsFloat = Right.AsFloat);
  end;
  if Left.FKind <> Right.FKind then Exit(False);
  case Left.FKind of
    tkBool: Result := Left.FInt = Right.FInt;
    tkText: Result := Left.FText = Right.FText;
    tkDate: Result := Abs(Left.FFloat - Right.FFloat) * MSecsPerDay < 0.5;
  else
    if (Left.FObj is TJson) and (Right.FObj is TJson) then Result := JsonEquals(TJson(Left.FObj), TJson(Right.FObj))
    else Result := Left.FObj = Right.FObj;
  end;
end;

{ ---------- JSON ---------- }

function PlainJson(Json: TJson): TJson;
begin
  if Json = nil then Exit(TJson.New(jkNull));
  Result := ParseJson(ObjectToJson(Json));
end;

function SameNumber(Left, Right: TJson): Boolean;
var
  Number, Amount: Double;
begin
  if Left.Text = Right.Text then Exit(True);
  Result := Left.TryFloat(Number) and Right.TryFloat(Amount) and (Number = Amount);
end;

function JsonEquals(Expected, Actual: TJson; Subset: Boolean): Boolean;
var
  Left, Right: TJson;
begin
  if Expected.Kind <> Actual.Kind then Exit(False);
  case Expected.Kind of
    jkNull: Result := True;
    jkNumber: Result := SameNumber(Expected, Actual);
    jkBool, jkString: Result := Expected.Text = Actual.Text;
    jkArray:
      begin
        if (Expected.Count > Actual.Count) or (not Subset and (Expected.Count <> Actual.Count)) then Exit(False);
        Left := Expected.First;
        Right := Actual.First;
        while Left <> nil do
        begin
          if not JsonEquals(Left, Right, Subset) then Exit(False);
          Left := Left.Next;
          Right := Right.Next;
        end;
        Result := True;
      end;
  else
    if not Subset and (Expected.Count <> Actual.Count) then Exit(False);
    Left := Expected.First;
    while Left <> nil do
    begin
      Right := Actual.Find(Left.Key);
      if (Right = nil) or not JsonEquals(Left, Right, Subset) then Exit(False);
      Left := Left.Next;
    end;
    Result := True;
  end;
end;

function PrettyJson(Json: TJson; SortKeys: Boolean): string;

  procedure Put(Node: TJson; const Indent: string);
  var
    Child: TJson;
    Lines: TStringList;
    I: Integer;
    Item: TJson;
  begin
    if not (Node.Kind in [jkArray, jkObject]) then
    begin
      case Node.Kind of
        jkNull: Result := Result + 'null';
        jkString: Result := Result + JsonString(Node.Text);
      else
        Result := Result + Node.Text;
      end;
      Exit;
    end;
    if Node.First = nil then
    begin
      if Node.Kind = jkArray then Result := Result + '[]' else Result := Result + '{}';
      Exit;
    end;
    Lines := TStringList.Create;
    try
      Child := Node.First;
      while Child <> nil do
      begin
        Lines.AddObject(Child.Key, Child);
        Child := Child.Next;
      end;
      if SortKeys and (Node.Kind = jkObject) then Lines.Sort;
      if Node.Kind = jkArray then Result := Result + '['#10 else Result := Result + '{'#10;
      for I := 0 to Lines.Count - 1 do
      begin
        Item := TJson(Lines.Objects[I]);
        Result := Result + Indent + '    ';
        if Node.Kind = jkObject then Result := Result + JsonString(Lines[I]) + ': ';
        Put(Item, Indent + '    ');
        if I < Lines.Count - 1 then Result := Result + ',';
        Result := Result + #10;
      end;
      if Node.Kind = jkArray then Result := Result + Indent + ']' else Result := Result + Indent + '}';
    finally
      Lines.Free;
    end;
  end;

begin
  Result := '';
  Put(Json, '');
end;

function LineDiff(const Expected, Actual: string): string;
const
  { above this the table would get large: shows everything as replaced }
  MaxLines = 1000;
  Around = 3;
var
  Left, Right, Lines: TStringList;
  Numbers: array of array of Word;
  I, K, First, Last: Integer;
  Keep: array of Boolean;
  Hidden: Boolean;
begin
  Left := TStringList.Create;
  Right := TStringList.Create;
  Lines := TStringList.Create;
  try
    Left.Text := Expected;
    Right.Text := Actual;
    if (Left.Count > MaxLines) or (Right.Count > MaxLines) then
      Exit('--- Expected'#10 + Shorten(Expected) + #10'+++ Received'#10 + Shorten(Actual));
    { longest common subsequence }
    Numbers := nil;
    SetLength(Numbers, Left.Count + 1, Right.Count + 1);
    for I := Left.Count - 1 downto 0 do
      for K := Right.Count - 1 downto 0 do
        if Left[I] = Right[K] then Numbers[I][K] := Numbers[I + 1][K + 1] + 1
        else if Numbers[I + 1][K] >= Numbers[I][K + 1] then Numbers[I][K] := Numbers[I + 1][K]
        else Numbers[I][K] := Numbers[I][K + 1];
    I := 0;
    K := 0;
    while (I < Left.Count) or (K < Right.Count) do
      if (I < Left.Count) and (K < Right.Count) and (Left[I] = Right[K]) then
      begin
        Lines.Add(' ' + Left[I]);
        Inc(I);
        Inc(K);
      end
      else if (K = Right.Count) or ((I < Left.Count) and (Numbers[I + 1][K] >= Numbers[I][K + 1])) then
      begin
        Lines.Add('-' + Left[I]);
        Inc(I);
      end
      else
      begin
        Lines.Add('+' + Right[K]);
        Inc(K);
      end;
    { only the lines near a difference }
    Keep := nil;
    SetLength(Keep, Lines.Count);
    for I := 0 to Lines.Count - 1 do
      if Lines[I][1] <> ' ' then
      begin
        First := I - Around;
        if First < 0 then First := 0;
        Last := I + Around;
        if Last > Lines.Count - 1 then Last := Lines.Count - 1;
        for K := First to Last do Keep[K] := True;
      end;
    Result := '--- Expected'#10'+++ Received';
    Hidden := False;
    for I := 0 to Lines.Count - 1 do
      if Keep[I] then
      begin
        Result := Result + #10 + Lines[I];
        Hidden := False;
      end
      else if not Hidden then
      begin
        Result := Result + #10'@@ @@';
        Hidden := True;
      end;
  finally
    Left.Free;
    Right.Free;
    Lines.Free;
  end;
end;

{ ---------- TAssert ---------- }

procedure TAssert.Fail(const Msg: string);
begin
  CountAssertion;
  if Msg = '' then AssertionFailed('The test called Fail.') else AssertionFailed(Msg);
end;

procedure TAssert.AssertTrue(Condition: Boolean; const Msg: string);
begin
  Check(Condition, JoinMessage(Msg, 'Expected true, received false.'));
end;

procedure TAssert.AssertFalse(Condition: Boolean; const Msg: string);
begin
  Check(not Condition, JoinMessage(Msg, 'Expected false, received true.'));
end;

function Describe(const Expected, Actual: string): string;
begin
  if (Pos(#10, Expected) > 0) or (Pos(#10, Actual) > 0) then Result := 'The values are different.'#10 + LineDiff(Expected, Actual)
  else Result := 'The values are different.'#10'--- Expected'#10'+++ Received'#10'-' + Expected + #10'+' + Actual;
end;

procedure TAssert.AssertEquals(const Expected, Actual: TTestValue; const Msg: string);
var
  Left, Right: TTestValue;
begin
  CountAssertion;
  Left := Expected.Scalar;
  Right := Actual.Scalar;
  if SameValues(Left, Right) then Exit;
  if (Left.FKind = tkObj) and (Right.FKind = tkObj) and (Left.FObj is TJson) and (Right.FObj is TJson) then
    AssertionFailed(JoinMessage(Msg, Describe(PrettyJson(TJson(Left.FObj), True), PrettyJson(TJson(Right.FObj), True))));
  AssertionFailed(JoinMessage(Msg, Describe(Left.Show, Right.Show)));
end;

function ListText(const Items: array of string): string;
var
  I: Integer;
begin
  Result := '[';
  for I := 0 to High(Items) do Result := Result + #10'    ''' + Items[I] + '''';
  Result := Result + #10']';
end;

procedure TAssert.AssertEquals(const Expected, Actual: array of string; const Msg: string);
var
  I: Integer;
  Same: Boolean;
begin
  CountAssertion;
  Same := Length(Expected) = Length(Actual);
  if Same then
    for I := 0 to High(Expected) do Same := Same and (Expected[I] = Actual[I]);
  if not Same then AssertionFailed(JoinMessage(Msg, Describe(ListText(Expected), ListText(Actual))));
end;

procedure TAssert.AssertEquals(const Expected, Actual: array of Int64; const Msg: string);
var
  Left, Right: TStringArray;
  I: Integer;
begin
  Left := nil;
  Right := nil;
  SetLength(Left, Length(Expected));
  SetLength(Right, Length(Actual));
  for I := 0 to High(Left) do Left[I] := IntToStr(Expected[I]);
  for I := 0 to High(Right) do Right[I] := IntToStr(Actual[I]);
  AssertEquals(Left, Right, Msg);
end;

procedure TAssert.AssertNotEquals(const Expected, Actual: TTestValue; const Msg: string);
begin
  Check(not SameValues(Expected.Scalar, Actual.Scalar), JoinMessage(Msg, 'Expected a value different from ' + Expected.Show + '.'));
end;

procedure TAssert.AssertEqualsWithDelta(Expected, Actual, Delta: Double; const Msg: string);
begin
  Check(Abs(Expected - Actual) <= Delta,
    JoinMessage(Msg, 'Expected ' + FloatText(Expected) + ' (margin ' + FloatText(Delta) + '), received ' + FloatText(Actual) + '.'));
end;

procedure TAssert.AssertEqualsIgnoringCase(const Expected, Actual: string; const Msg: string);
begin
  Check(Clermont.Support.Str.Lower(Expected) = Clermont.Support.Str.Lower(Actual),
    JoinMessage(Msg, Describe('''' + Expected + '''', '''' + Actual + '''')));
end;

procedure TAssert.AssertSame(Expected, Actual: TObject; const Msg: string);
begin
  Check(Expected = Actual, JoinMessage(Msg, 'The two objects should be the same instance.'));
end;

procedure TAssert.AssertNotSame(Expected, Actual: TObject; const Msg: string);
begin
  Check(Expected <> Actual, JoinMessage(Msg, 'The two objects should not be the same instance.'));
end;

procedure TAssert.AssertNull(const Actual: TTestValue; const Msg: string);
begin
  CountAssertion;
  if not Actual.IsNull then AssertionFailed(JoinMessage(Msg, 'Expected null, received ' + Actual.Show + '.'));
end;

procedure TAssert.AssertNotNull(const Actual: TTestValue; const Msg: string);
begin
  Check(not Actual.IsNull, JoinMessage(Msg, 'The value should not be null.'));
end;

function IsEmptyValue(const Value: TTestValue): Boolean;
var
  TestValue: TTestValue;
begin
  TestValue := Value.Scalar;
  case TestValue.FKind of
    tkNil: Result := True;
    tkInt, tkUInt, tkMoney, tkBool: Result := TestValue.FInt = 0;
    tkFloat, tkDate: Result := TestValue.FFloat = 0;
    tkText: Result := TestValue.FText = '';
  else
    if TestValue.FObj is TJson then Result := TJson(TestValue.FObj).Count = 0
    else if TestValue.FObj is TManagedList then Result := TManagedList(TestValue.FObj).Count = 0
    else Result := False;
  end;
end;

procedure TAssert.AssertEmpty(const Actual: TTestValue; const Msg: string);
begin
  CountAssertion;
  if not IsEmptyValue(Actual) then AssertionFailed(JoinMessage(Msg, 'Expected empty, received ' + Actual.Show + '.'));
end;

procedure TAssert.AssertNotEmpty(const Actual: TTestValue; const Msg: string);
begin
  CountAssertion;
  if IsEmptyValue(Actual) then AssertionFailed(JoinMessage(Msg, 'The value should not be empty.'));
end;

procedure TAssert.AssertCount(Expected, Actual: Integer; const Msg: string);
begin
  Check(Expected = Actual, JoinMessage(Msg, 'Expected ' + IntToStr(Expected) + ' item(s), got ' + IntToStr(Actual) + '.'));
end;

procedure TAssert.AssertCount(Expected: Integer; List: TManagedList; const Msg: string);
begin
  if List = nil then AssertionFailed(JoinMessage(Msg, 'The list is nil.'));
  AssertCount(Expected, List.Count, Msg);
end;

procedure TAssert.AssertCount(Expected: Integer; List: TJson; const Msg: string);
begin
  if List = nil then AssertionFailed(JoinMessage(Msg, 'The list is nil.'));
  AssertCount(Expected, List.Count, Msg);
end;

procedure TAssert.AssertCount(Expected: Integer; const List: array of string; const Msg: string);
begin
  AssertCount(Expected, Length(List), Msg);
end;

function HasText(const Needle: string; const List: array of string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(List) do
    if List[I] = Needle then Exit(True);
  Result := False;
end;

procedure TAssert.AssertContains(const Needle: string; const List: array of string; const Msg: string);
begin
  Check(HasText(Needle, List), JoinMessage(Msg, 'The list does not have ''' + Needle + ''':'#10 + ListText(List)));
end;

procedure TAssert.AssertContains(Item: TObject; List: TManagedList; const Msg: string);
var
  I: Integer;
begin
  CountAssertion;
  for I := 0 to List.Count - 1 do
    if List[I] = Item then Exit;
  AssertionFailed(JoinMessage(Msg, 'The list does not have the expected object.'));
end;

procedure TAssert.AssertNotContains(const Needle: string; const List: array of string; const Msg: string);
begin
  Check(not HasText(Needle, List), JoinMessage(Msg, 'The list should not have ''' + Needle + '''.'));
end;

procedure TAssert.AssertStringContainsString(const Needle, Text: string; const Msg: string);
begin
  Check((Needle = '') or (Pos(Needle, Text) > 0), JoinMessage(Msg, 'The text does not contain ''' + Needle + ''':'#10 + Shorten(Text)));
end;

procedure TAssert.AssertStringNotContainsString(const Needle, Text: string; const Msg: string);
begin
  Check((Needle <> '') and (Pos(Needle, Text) = 0), JoinMessage(Msg, 'The text should not contain ''' + Needle + ''':'#10 + Shorten(Text)));
end;

procedure TAssert.AssertStringContainsStringIgnoringCase(const Needle, Text: string; const Msg: string);
begin
  Check((Needle = '') or (Pos(Clermont.Support.Str.Lower(Needle), Clermont.Support.Str.Lower(Text)) > 0),
    JoinMessage(Msg, 'The text does not contain ''' + Needle + ''':'#10 + Shorten(Text)));
end;

procedure TAssert.AssertStringStartsWith(const Prefix, Text: string; const Msg: string);
begin
  Check(Copy(Text, 1, Length(Prefix)) = Prefix, JoinMessage(Msg, 'The text does not start with ''' + Prefix + ''':'#10 + Shorten(Text)));
end;

procedure TAssert.AssertStringEndsWith(const Suffix, Text: string; const Msg: string);
begin
  Check((Length(Text) >= Length(Suffix)) and (Copy(Text, Length(Text) - Length(Suffix) + 1, MaxInt) = Suffix),
    JoinMessage(Msg, 'The text does not end with ''' + Suffix + ''':'#10 + Shorten(Text)));
end;

function Matches(const Pattern, Text: string): Boolean;
var
  NewPattern: TRegex;
begin
  NewPattern := TRegex.Create(Pattern);
  try
    Result := NewPattern.Match(Text) = rmYes;
  finally
    NewPattern.Free;
  end;
end;

procedure TAssert.AssertMatchesRegularExpression(const Pattern, Text: string; const Msg: string);
begin
  Check(Matches(Pattern, Text), JoinMessage(Msg, 'The text does not match ' + Pattern + ':'#10 + Shorten(Text)));
end;

procedure TAssert.AssertDoesNotMatchRegularExpression(const Pattern, Text: string; const Msg: string);
begin
  Check(not Matches(Pattern, Text), JoinMessage(Msg, 'The text should not match ' + Pattern + ':'#10 + Shorten(Text)));
end;

procedure TAssert.AssertGreaterThan(Expected, Actual: Double; const Msg: string);
begin
  Check(Actual > Expected, JoinMessage(Msg, FloatText(Actual) + ' is not greater than ' + FloatText(Expected) + '.'));
end;

procedure TAssert.AssertGreaterThanOrEqual(Expected, Actual: Double; const Msg: string);
begin
  Check(Actual >= Expected, JoinMessage(Msg, FloatText(Actual) + ' is not greater than or equal to ' + FloatText(Expected) + '.'));
end;

procedure TAssert.AssertLessThan(Expected, Actual: Double; const Msg: string);
begin
  Check(Actual < Expected, JoinMessage(Msg, FloatText(Actual) + ' is not less than ' + FloatText(Expected) + '.'));
end;

procedure TAssert.AssertLessThanOrEqual(Expected, Actual: Double; const Msg: string);
begin
  Check(Actual <= Expected, JoinMessage(Msg, FloatText(Actual) + ' is not less than or equal to ' + FloatText(Expected) + '.'));
end;

function NameOf(Instance: TObject): string;
begin
  if Instance = nil then Result := 'nil' else Result := Instance.ClassName;
end;

procedure TAssert.AssertInstanceOf(ClassRef: TClass; Actual: TObject; const Msg: string);
begin
  Check(Actual is ClassRef, JoinMessage(Msg, 'Expected an instance of ' + ClassRef.ClassName + ', received ' + NameOf(Actual) + '.'));
end;

procedure TAssert.AssertNotInstanceOf(ClassRef: TClass; Actual: TObject; const Msg: string);
begin
  Check(not (Actual is ClassRef), JoinMessage(Msg, 'The object should not be ' + ClassRef.ClassName + '.'));
end;

procedure TAssert.AssertFileExists(const FileName: string; const Msg: string);
begin
  Check(FileExists(FileName) and not DirectoryExists(FileName), JoinMessage(Msg, 'The file does not exist: ' + FileName));
end;

procedure TAssert.AssertFileDoesNotExist(const FileName: string; const Msg: string);
begin
  Check(not FileExists(FileName), JoinMessage(Msg, 'The file should not exist: ' + FileName));
end;

procedure TAssert.AssertDirectoryExists(const Dir: string; const Msg: string);
begin
  Check(DirectoryExists(Dir), JoinMessage(Msg, 'The folder does not exist: ' + Dir));
end;

procedure TAssert.AssertJsonStringEqualsJsonString(const Expected, Actual: string; const Msg: string);
var
  Left, Right: TJson;
begin
  CountAssertion;
  Left := ParseJson(Expected);
  Right := ParseJson(Actual);
  if not JsonEquals(Left, Right) then AssertionFailed(JoinMessage(Msg, Describe(PrettyJson(Left, True), PrettyJson(Right, True))));
end;

procedure TAssert.AssertThrows(Value: ExceptClass; Method: TTestMethod; const MsgPart: string);
begin
  CountAssertion;
  try
    Method();
  except
    on E: Exception do
    begin
      if not (E is Value) then
        AssertionFailed('Expected the exception ' + Value.ClassName + ', received ' + E.ClassName + ': ' + E.Message);
      if (MsgPart <> '') and (Pos(MsgPart, E.Message) = 0) then
        AssertionFailed('The message of ' + E.ClassName + ' does not contain ''' + MsgPart + ''': ' + E.Message);
      Exit;
    end;
  end;
  AssertionFailed('Expected the exception ' + Value.ClassName + ', but none was raised.');
end;

procedure TAssert.AssertDoesntThrow(Method: TTestMethod);
begin
  CountAssertion;
  try
    Method();
  except
    on E: Exception do AssertionFailed('Unexpected exception ' + E.ClassName + ': ' + E.Message);
  end;
end;

procedure TAssert.MarkTestSkipped(const Msg: string);
begin
  raise ESkippedTest.Create(Msg);
end;

procedure TAssert.MarkTestIncomplete(const Msg: string);
begin
  raise EIncompleteTest.Create(Msg);
end;

end.
