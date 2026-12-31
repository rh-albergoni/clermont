{ Value that can be null:  Rating: TNullable<Double>;  Rating := 9.5;  Rating := nil;  if Rating.IsNull ... }
unit Clermont.Nullable;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils;

type
  { The field order matters: Clermont.Orm reads the value at the start and the flag right after it.
    FType exists because FPC does not tell TNullable<TDateTime> from TNullable<Double> in overloads. }
  generic TNullable<T> = record
  private
    FValue: T;
    FHas: Boolean;
    FType: Pointer;
    function GetValue: T;
  public
    class operator := (const Item: T): TNullable;
    { nil only }
    class operator := (Address: Pointer): TNullable;
    function IsNull: Boolean; inline;
    function HasValue: Boolean; inline;
    function ValueOr(const Default: T): T;
    { TypeInfo of T; nil if null }
    function DataType: Pointer; inline;
    { error if null }
    property Value: T read GetValue;
  end;

  TNullInt = specialize TNullable<Int64>;
  TNullInt32 = specialize TNullable<LongInt>;
  TNullFloat = specialize TNullable<Double>;
  TNullMoney = specialize TNullable<Currency>;
  TNullText = specialize TNullable<string>;
  TNullBool = specialize TNullable<Boolean>;
  TNullDateTime = specialize TNullable<TDateTime>;
  TNullDate = specialize TNullable<TDate>;

implementation

class operator TNullable.:= (const Item: T): TNullable;
begin
  Result.FValue := Item;
  Result.FHas := True;
  Result.FType := TypeInfo(T);
end;

class operator TNullable.:= (Address: Pointer): TNullable;
begin
  if Address <> nil then raise EConvertError.Create('TNullable accepts one value or nil');
  Result := Default(TNullable);
end;

function TNullable.GetValue: T;
begin
  if not FHas then raise EConvertError.Create('The value is null: check IsNull or use ValueOr');
  Result := FValue;
end;

function TNullable.IsNull: Boolean;
begin
  Result := not FHas;
end;

function TNullable.DataType: Pointer;
begin
  Result := FType;
end;

function TNullable.HasValue: Boolean;
begin
  Result := FHas;
end;

function TNullable.ValueOr(const Default: T): T;
begin
  if FHas then Result := FValue else Result := Default;
end;

end.
