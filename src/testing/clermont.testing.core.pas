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
    class operator := (V: Int64): TTestValue;
    class operator := (V: QWord): TTestValue;
    class operator := (const V: string): TTestValue;
    class operator := (V: Double): TTestValue;
    class operator := (V: Currency): TTestValue;
    class operator := (V: TDateTime): TTestValue;
    class operator := (V: TDate): TTestValue;
    class operator := (V: Boolean): TTestValue;
    class operator := (V: TObject): TTestValue;
    class operator := (const V: Carbon): TTestValue;
    class operator := (const V: TNullInt): TTestValue;
    class operator := (const V: TNullInt32): TTestValue;
    class operator := (const V: TNullFloat): TTestValue;
    class operator := (const V: TNullMoney): TTestValue;
    class operator := (const V: TNullText): TTestValue;
    class operator := (const V: TNullBool): TTestValue;
    class operator := (const V: TNullDateTime): TTestValue;
    class operator := (const V: TNullDate): TTestValue;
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
    { AssertCount(2, Length(X)) works for any array }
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
    { expected value first: AssertGreaterThan(5, X) = X > 5 }
    procedure AssertGreaterThan(Expected, Actual: Double; const Msg: string = '');
    procedure AssertGreaterThanOrEqual(Expected, Actual: Double; const Msg: string = '');
    procedure AssertLessThan(Expected, Actual: Double; const Msg: string = '');
    procedure AssertLessThanOrEqual(Expected, Actual: Double; const Msg: string = '');
    procedure AssertInstanceOf(C: TClass; Actual: TObject; const Msg: string = '');
    procedure AssertNotInstanceOf(C: TClass; Actual: TObject; const Msg: string = '');
    procedure AssertFileExists(const FileName: string; const Msg: string = '');
    procedure AssertFileDoesNotExist(const FileName: string; const Msg: string = '');
    procedure AssertDirectoryExists(const Dir: string; const Msg: string = '');
    { two equal JSON texts, ignoring whitespace and key order }
    procedure AssertJsonStringEqualsJsonString(const Expected, Actual: string; const Msg: string = '');
    { Method must raise C (or a descendant); MsgPart, if given, must appear in the message }
    procedure AssertThrows(C: ExceptClass; Method: TTestMethod; const MsgPart: string = '');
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
function PlainJson(J: TJson): TJson;
{ indented. SortKeys: to compare regardless of order }
function PrettyJson(J: TJson; SortKeys: Boolean = False): string;
{ '-' lines only in Expected, '+' only in Actual, with the matching ones around them }
function LineDiff(const Expected, Actual: string): string;
{ cuts huge texts }
function Shorten(const S: string; Max: Integer = 3000): string;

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

function Shorten(const S: string; Max: Integer): string;
var
  N: Integer;
begin
  if Length(S) <= Max then Exit(S);
  N := Max;
  { does not cut a character in half }
  while (N > 0) and (Ord(S[N + 1]) and $C0 = $80) do Dec(N);
  Result := Copy(S, 1, N) + '... (' + IntToStr(Length(S)) + ' bytes)';
end;

{ ---------- TTestValue ---------- }

class operator TTestValue.:= (V: Int64): TTestValue;
begin
  Result := Default(TTestValue);
  Result.FKind := tkInt;
  Result.FInt := V;
end;

class operator TTestValue.:= (V: QWord): TTestValue;
begin
  Result := Default(TTestValue);
  if V <= QWord(High(Int64)) then Result.FKind := tkInt else Result.FKind := tkUInt;
  Result.FInt := Int64(V);
end;

class operator TTestValue.:= (const V: string): TTestValue;
begin
  Result := Default(TTestValue);
  Result.FKind := tkText;
  Result.FText := V;
end;

class operator TTestValue.:= (V: Double): TTestValue;
begin
  Result := Default(TTestValue);
  Result.FKind := tkFloat;
  Result.FFloat := V;
end;

class operator TTestValue.:= (V: Currency): TTestValue;
begin
  Result := Default(TTestValue);
  Result.FKind := tkMoney;
  Result.FInt := PInt64(@V)^;
end;

class operator TTestValue.:= (V: TDateTime): TTestValue;
begin
  Result := Default(TTestValue);
  Result.FKind := tkDate;
  Result.FFloat := V;
end;

class operator TTestValue.:= (V: TDate): TTestValue;
begin
  Result := Default(TTestValue);
  Result.FKind := tkDate;
  Result.FFloat := V;
end;

class operator TTestValue.:= (V: Boolean): TTestValue;
begin
  Result := Default(TTestValue);
  Result.FKind := tkBool;
  Result.FInt := Ord(V);
end;

class operator TTestValue.:= (V: TObject): TTestValue;
begin
  Result := Default(TTestValue);
  Result.FObj := V;
  if V <> nil then Result.FKind := tkObj;
end;

class operator TTestValue.:= (const V: Carbon): TTestValue;
begin
  Result := V.ToDateTime;
end;

class operator TTestValue.:= (const V: TNullInt): TTestValue;
begin
  if V.IsNull then Result := Default(TTestValue) else Result := V.Value;
end;

class operator TTestValue.:= (const V: TNullInt32): TTestValue;
begin
  if V.IsNull then Result := Default(TTestValue) else Result := Int64(V.Value);
end;

class operator TTestValue.:= (const V: TNullFloat): TTestValue;
begin
  if V.IsNull then Result := Default(TTestValue) else Result := V.Value;
end;

class operator TTestValue.:= (const V: TNullMoney): TTestValue;
begin
  if V.IsNull then Result := Default(TTestValue) else Result := V.Value;
end;

class operator TTestValue.:= (const V: TNullText): TTestValue;
begin
  if V.IsNull then Result := Default(TTestValue) else Result := V.Value;
end;

class operator TTestValue.:= (const V: TNullBool): TTestValue;
begin
  if V.IsNull then Result := Default(TTestValue) else Result := V.Value;
end;

class operator TTestValue.:= (const V: TNullDateTime): TTestValue;
begin
  if V.IsNull then Result := Default(TTestValue) else Result := V.Value;
end;

class operator TTestValue.:= (const V: TNullDate): TTestValue;
begin
  if V.IsNull then Result := Default(TTestValue) else Result := V.Value;
end;

{ a scalar TJson becomes the value itself: AssertEquals(1, Response.Json('id')) }
function TTestValue.Scalar: TTestValue;
var
  J: TJson;
  N: Int64;
  D: Double;
begin
  Result := Self;
  if (FKind <> tkObj) or not (FObj is TJson) then Exit;
  J := PlainJson(TJson(FObj));
  case J.Kind of
    jkNull: Result := Default(TTestValue);
    jkBool: Result := J.AsBool;
    jkString: Result := J.Text;
    jkNumber:
      if J.TryInt(N) then Result := N
      else if J.TryFloat(D) then Result := D
      else Result := J.Text;
  else
    Result.FObj := J;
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

function FloatText(V: Double): string;
var
  F: TFormatSettings;
begin
  F := DefaultFormatSettings;
  F.DecimalSeparator := '.';
  Result := FloatToStrF(V, ffGeneral, 15, 0, F);
end;

function TTestValue.Show: string;
var
  V: TTestValue;
begin
  V := Scalar;
  case V.FKind of
    tkNil: Result := 'null';
    tkInt: Result := IntToStr(V.FInt);
    tkUInt: Result := IntToStr(QWord(V.FInt));
    tkFloat, tkMoney: Result := FloatText(V.AsFloat);
    tkDate: Result := FormatDateTime('yyyy"-"mm"-"dd hh":"nn":"ss"."zzz', V.FFloat);
    tkBool: if V.FInt <> 0 then Result := 'true' else Result := 'false';
    tkText: Result := '''' + V.FText + '''';
  else
    if V.FObj is TJson then Result := PrettyJson(TJson(V.FObj))
    else Result := 'object ' + V.FObj.ClassName;
  end;
end;

function SameValues(const A, B: TTestValue): Boolean;
begin
  if (A.FKind = tkNil) or (B.FKind = tkNil) then Exit(A.FKind = B.FKind);
  if A.IsNumber and B.IsNumber then
  begin
    if (A.FKind = B.FKind) and (A.FKind <> tkFloat) then Exit(A.FInt = B.FInt);
    if (A.FKind in [tkInt, tkUInt]) and (B.FKind in [tkInt, tkUInt]) then Exit(False);
    { money vs literal: 10.1 is not exact in Double; the fourth decimal decides }
    if (A.FKind = tkMoney) or (B.FKind = tkMoney) then Exit(Abs(A.AsFloat - B.AsFloat) < 0.00005);
    Exit(A.AsFloat = B.AsFloat);
  end;
  if A.FKind <> B.FKind then Exit(False);
  case A.FKind of
    tkBool: Result := A.FInt = B.FInt;
    tkText: Result := A.FText = B.FText;
    tkDate: Result := Abs(A.FFloat - B.FFloat) * MSecsPerDay < 0.5;
  else
    if (A.FObj is TJson) and (B.FObj is TJson) then Result := JsonEquals(TJson(A.FObj), TJson(B.FObj))
    else Result := A.FObj = B.FObj;
  end;
end;

{ ---------- JSON ---------- }

function PlainJson(J: TJson): TJson;
begin
  if J = nil then Exit(TJson.New(jkNull));
  Result := ParseJson(ObjectToJson(J));
end;

function SameNumber(A, B: TJson): Boolean;
var
  X, Y: Double;
begin
  if A.Text = B.Text then Exit(True);
  Result := A.TryFloat(X) and B.TryFloat(Y) and (X = Y);
end;

function JsonEquals(Expected, Actual: TJson; Subset: Boolean): Boolean;
var
  A, B: TJson;
begin
  if Expected.Kind <> Actual.Kind then Exit(False);
  case Expected.Kind of
    jkNull: Result := True;
    jkNumber: Result := SameNumber(Expected, Actual);
    jkBool, jkString: Result := Expected.Text = Actual.Text;
    jkArray:
      begin
        if (Expected.Count > Actual.Count) or (not Subset and (Expected.Count <> Actual.Count)) then Exit(False);
        A := Expected.First;
        B := Actual.First;
        while A <> nil do
        begin
          if not JsonEquals(A, B, Subset) then Exit(False);
          A := A.Next;
          B := B.Next;
        end;
        Result := True;
      end;
  else
    if not Subset and (Expected.Count <> Actual.Count) then Exit(False);
    A := Expected.First;
    while A <> nil do
    begin
      B := Actual.Find(A.Key);
      if (B = nil) or not JsonEquals(A, B, Subset) then Exit(False);
      A := A.Next;
    end;
    Result := True;
  end;
end;

function PrettyJson(J: TJson; SortKeys: Boolean): string;

  procedure Put(N: TJson; const Indent: string);
  var
    C: TJson;
    L: TStringList;
    I: Integer;
    Item: TJson;
  begin
    if not (N.Kind in [jkArray, jkObject]) then
    begin
      case N.Kind of
        jkNull: Result := Result + 'null';
        jkString: Result := Result + JsonString(N.Text);
      else
        Result := Result + N.Text;
      end;
      Exit;
    end;
    if N.First = nil then
    begin
      if N.Kind = jkArray then Result := Result + '[]' else Result := Result + '{}';
      Exit;
    end;
    L := TStringList.Create;
    try
      C := N.First;
      while C <> nil do
      begin
        L.AddObject(C.Key, C);
        C := C.Next;
      end;
      if SortKeys and (N.Kind = jkObject) then L.Sort;
      if N.Kind = jkArray then Result := Result + '['#10 else Result := Result + '{'#10;
      for I := 0 to L.Count - 1 do
      begin
        Item := TJson(L.Objects[I]);
        Result := Result + Indent + '    ';
        if N.Kind = jkObject then Result := Result + JsonString(L[I]) + ': ';
        Put(Item, Indent + '    ');
        if I < L.Count - 1 then Result := Result + ',';
        Result := Result + #10;
      end;
      if N.Kind = jkArray then Result := Result + Indent + ']' else Result := Result + Indent + '}';
    finally
      L.Free;
    end;
  end;

begin
  Result := '';
  Put(J, '');
end;

function LineDiff(const Expected, Actual: string): string;
const
  { above this the table would get large: shows everything as replaced }
  MaxLines = 1000;
  Around = 3;
var
  A, B, Lines: TStringList;
  T: array of array of Word;
  I, K, First, Last: Integer;
  Keep: array of Boolean;
  Hidden: Boolean;
begin
  A := TStringList.Create;
  B := TStringList.Create;
  Lines := TStringList.Create;
  try
    A.Text := Expected;
    B.Text := Actual;
    if (A.Count > MaxLines) or (B.Count > MaxLines) then
      Exit('--- Expected'#10 + Shorten(Expected) + #10'+++ Received'#10 + Shorten(Actual));
    { longest common subsequence }
    T := nil;
    SetLength(T, A.Count + 1, B.Count + 1);
    for I := A.Count - 1 downto 0 do
      for K := B.Count - 1 downto 0 do
        if A[I] = B[K] then T[I][K] := T[I + 1][K + 1] + 1
        else if T[I + 1][K] >= T[I][K + 1] then T[I][K] := T[I + 1][K]
        else T[I][K] := T[I][K + 1];
    I := 0;
    K := 0;
    while (I < A.Count) or (K < B.Count) do
      if (I < A.Count) and (K < B.Count) and (A[I] = B[K]) then
      begin
        Lines.Add(' ' + A[I]);
        Inc(I);
        Inc(K);
      end
      else if (K = B.Count) or ((I < A.Count) and (T[I + 1][K] >= T[I][K + 1])) then
      begin
        Lines.Add('-' + A[I]);
        Inc(I);
      end
      else
      begin
        Lines.Add('+' + B[K]);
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
    A.Free;
    B.Free;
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
  A, B: TTestValue;
begin
  CountAssertion;
  A := Expected.Scalar;
  B := Actual.Scalar;
  if SameValues(A, B) then Exit;
  if (A.FKind = tkObj) and (B.FKind = tkObj) and (A.FObj is TJson) and (B.FObj is TJson) then
    AssertionFailed(JoinMessage(Msg, Describe(PrettyJson(TJson(A.FObj), True), PrettyJson(TJson(B.FObj), True))));
  AssertionFailed(JoinMessage(Msg, Describe(A.Show, B.Show)));
end;

function ListText(const A: array of string): string;
var
  I: Integer;
begin
  Result := '[';
  for I := 0 to High(A) do Result := Result + #10'    ''' + A[I] + '''';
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
  A, B: TStringArray;
  I: Integer;
begin
  A := nil;
  B := nil;
  SetLength(A, Length(Expected));
  SetLength(B, Length(Actual));
  for I := 0 to High(A) do A[I] := IntToStr(Expected[I]);
  for I := 0 to High(B) do B[I] := IntToStr(Actual[I]);
  AssertEquals(A, B, Msg);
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
  V: TTestValue;
begin
  V := Value.Scalar;
  case V.FKind of
    tkNil: Result := True;
    tkInt, tkUInt, tkMoney, tkBool: Result := V.FInt = 0;
    tkFloat, tkDate: Result := V.FFloat = 0;
    tkText: Result := V.FText = '';
  else
    if V.FObj is TJson then Result := TJson(V.FObj).Count = 0
    else if V.FObj is TManagedList then Result := TManagedList(V.FObj).Count = 0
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
  R: TRegex;
begin
  R := TRegex.Create(Pattern);
  try
    Result := R.Match(Text) = rmYes;
  finally
    R.Free;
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

function NameOf(O: TObject): string;
begin
  if O = nil then Result := 'nil' else Result := O.ClassName;
end;

procedure TAssert.AssertInstanceOf(C: TClass; Actual: TObject; const Msg: string);
begin
  Check(Actual is C, JoinMessage(Msg, 'Expected an instance of ' + C.ClassName + ', received ' + NameOf(Actual) + '.'));
end;

procedure TAssert.AssertNotInstanceOf(C: TClass; Actual: TObject; const Msg: string);
begin
  Check(not (Actual is C), JoinMessage(Msg, 'The object should not be ' + C.ClassName + '.'));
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
  A, B: TJson;
begin
  CountAssertion;
  A := ParseJson(Expected);
  B := ParseJson(Actual);
  if not JsonEquals(A, B) then AssertionFailed(JoinMessage(Msg, Describe(PrettyJson(A, True), PrettyJson(B, True))));
end;

procedure TAssert.AssertThrows(C: ExceptClass; Method: TTestMethod; const MsgPart: string);
begin
  CountAssertion;
  try
    Method();
  except
    on E: Exception do
    begin
      if not (E is C) then
        AssertionFailed('Expected the exception ' + C.ClassName + ', received ' + E.ClassName + ': ' + E.Message);
      if (MsgPart <> '') and (Pos(MsgPart, E.Message) = 0) then
        AssertionFailed('The message of ' + E.ClassName + ' does not contain ''' + MsgPart + ''': ' + E.Message);
      Exit;
    end;
  end;
  AssertionFailed('Expected the exception ' + C.ClassName + ', but none was raised.');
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
