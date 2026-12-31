{ API Resources: the public format of a model.

    TCustomerResource = class(TResource<TCustomer>)
    protected
      function ToArray: TJson; override;
    end;

    function TCustomerResource.ToArray: TJson;
    begin
      Result := Obj([
        'id', Model.Id,
        'name', Model.Name,
        'orders', TOrderResource.Collection(WhenLoaded('orders')),
        MergeWhen(IsAdmin, ['limit', Model.Limit]),
        'created_at', Model.CreatedAt]);
    end;

  The controller returns TCustomerResource.Make(Customer) or TCustomerResource.Collection(TCustomer.Paginate).
  Written on its own (ObjectToJson), it comes with the "data" wrapper; inside other JSON, only the contents. }
unit Clermont.Resources;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Db.Driver, Clermont.Pagination, Clermont.Orm;

type
  EResource = class(Exception);
  TResourceBase = class;
  TResourceClass = class of TResourceBase;
  { for values that can only be computed if the condition holds }
  { in the ...Do versions: resource method called only when the condition holds }
  TJsonValueMethod = function: TJsonValue of object;

  { TBindable because HTTP already knows how to respond with it: JSON + ResponseStatus + ResponseHeaders }
  TResourceBase = class(TBindable)
  private
    FAdditional: TJson;
    FStatus: Integer;
    FHeaders: string;
    function Envelope: TJson;
    function PivotIs(const Table: string): Boolean;
    function Source: TModelBase;
  protected
    FObject: TObject;
    { contents; the default is the model's own JSON }
    function ToArray: TJson; virtual;
    { top-level data, only when this resource is the whole response }
    function WithData: TJson; virtual;
    { wrapper name; empty = none }
    function Wrapper: string; virtual;
    { links and meta of a page; Default holds the paginator's }
    function PaginationInformation(Paginated, Default: TJson): TJson; virtual;
    function Paginator: TAbstractPaginator; virtual;

    { ---- for use in Obj([...]). The value is always computed: if it depends on the condition
      (e.g. Model.Orders.Count), use the ...Do version with a method without parameters ---- }
    function When(Condition: Boolean; const Value: TJsonValue): TJsonValue;
    function When(Condition: Boolean; const Value, Default: TJsonValue): TJsonValue;
    function WhenDo(Condition: Boolean; ValueMethod: TJsonValueMethod): TJsonValue;
    function Unless(Condition: Boolean; const Value: TJsonValue): TJsonValue;
    function WhenNotNull(const Value: TJsonValue): TJsonValue;
    { the column as it is in the database, with null: for a plain field, Model.Phone has already read NULL as '' }
    function Attr(const Attribute: string): TJsonValue;
    { attribute that came with the query }
    function WhenHas(const Attribute: string): TJsonValue;
    function WhenLoaded(const Relation: string): TJsonValue;
    function WhenLoaded(const Relation: string; const Value: TJsonValue): TJsonValue;
    function WhenLoadedDo(const Relation: string; ValueMethod: TJsonValueMethod): TJsonValue;
    { WithCount('orders') -> WhenCounted('orders') }
    function WhenCounted(const Relation: string): TJsonValue;
    function WhenAggregated(const Relation, Col, Fn: string): TJsonValue;
    function WhenExistsLoaded(const Relation: string): TJsonValue;
    { column of the pivot table, if it is Table }
    function WhenPivotLoaded(const Table, Col: string): TJsonValue;
    function WhenPivotLoadedDo(const Table: string; ValueMethod: TJsonValueMethod): TJsonValue;
    { takes up a single position: MergeWhen(Admin, ['a', 1, 'b', 2]) }
    function MergeWhen(Condition: Boolean; const Pairs: array of TJsonValue): TJsonValue;
    function Merge(const Pairs: array of TJsonValue): TJsonValue;
  public
    constructor CreateFor(AObject: TObject); virtual;
    function WriteJson(var Writer: TJsonWriter; Depth: Integer): Boolean; override;
    { what goes in the response body }
    function ToJson: string;

    { merges into the top level of the response: Additional(['meta', Obj(['version', 1])]) }
    function Additional(const Pairs: array of TJsonValue): TResourceBase;
    function Status(Code: Integer): TResourceBase;
    function Header(const Name, Value: string): TResourceBase;
    { 201 if the model was just created }
    function ResponseStatus: Integer; override;
    function ResponseHeaders: string; override;

    { ---- at boot ---- }
    class procedure WithoutWrapping;
    class procedure Wrap(const Name: string);
  end;

  { List of resources. To change the format of the whole list, create a descendant:
      class function TCustomerCollection.Collects: TResourceClass; -> TCustomerResource
      function TCustomerCollection.ToArray: TJson; -> Obj(['data', Items, 'links', Obj([...])]) }
  TResourceCollection = class(TResourceBase)
  private
    FCollects: TResourceClass;
  protected
    class function Collects: TResourceClass; virtual;
    function ToArray: TJson; override;
    function Paginator: TAbstractPaginator; override;
    { the items, already in the resource format }
    function Items: TJson;
  public
    { Source: collection, paginator or list of objects }
    class function Make(Source_: TObject): TResourceCollection;
    procedure SetCollects(Resource: TResourceClass);
  end;

  generic TResource<T> = class(TResourceBase)
  private
    function GetModel: T;
  public
    class function Make(AModel: T): TResourceBase;
    { with WhenLoaded('customer'): omitted if not loaded, null if there is none }
    class function Make(const Value: TJsonValue): TJsonValue;
    class function Collection(Source_: TObject): TResourceCollection;
    class function Collection(const Value: TJsonValue): TJsonValue;
    property Model: T read GetModel;
  end;

function DbToJson(const Value: TDbValue): TJsonValue;
{ deep merge: moves the items from Extra to Target }
procedure MergeJson(Target, Extra: TJson);

implementation

var
  WrapName: string = 'data';

{ 10.5000 -> 10.5 }
function TrimDecimal(const Text: string): string;
var
  Size: Integer;
begin
  Size := Length(Text);
  if Pos('.', Text) > 0 then
  begin
    while Text[Size] = '0' do Dec(Size);
    if Text[Size] = '.' then Dec(Size);
  end;
  Result := Copy(Text, 1, Size);
end;

function DbToJson(const Value: TDbValue): TJsonValue;
begin
  case Value.Kind of
    dkNull: Result := JsonNull;
    dkInt: Result := Value.Int;
    dkUInt: Result := QWord(Value.Int);
    dkBool: Result := Value.Int <> 0;
    dkFloat: Result := Value.Float;
    { not every decimal column fits in Currency: the number is sent as the database returned it }
    dkDecimal: Result := TJson.New(jkNumber, TrimDecimal(Value.Text));
    dkDateTime: Result := TDateTime(Value.Float);
    dkDate: Result := TDate(Value.Float);
    dkJson: Result := ParseJson(Value.Text);
  else
    Result := Value.AsText;
  end;
end;

procedure MergeJson(Target, Extra: TJson);
var
  Child, Node, Old, List, Json: TJson;
  Name: string;
begin
  if Extra = nil then Exit;
  Child := Extra.First;
  while Child <> nil do
  begin
    Node := Child.Next;
    Name := Child.Key;
    Old := Target.Find(Name);
    if Old = nil then Target.Add(Name, Child.Detach)
    else if (Old.Kind = jkObject) and (Child.Kind = jkObject) then MergeJson(Old, Child)
    else
    begin
      List := TJson.New(jkArray);
      Target.Attach(Name, List);
      if Old.Kind = jkArray then
      begin
        Json := Old.First;
        while Json <> nil do
        begin
          Old := Json.Next;
          List.Add('', Json.Detach);
          Json := Old;
        end;
      end
      else
        List.Add('', Old.Detach);
      if Child.Kind = jkArray then
      begin
        Json := Child.First;
        while Json <> nil do
        begin
          Old := Json.Next;
          List.Add('', Json.Detach);
          Json := Old;
        end;
      end
      else
        List.Add('', Child.Detach);
    end;
    Child := Node;
  end;
end;

{ ---------- TResourceBase ---------- }

constructor TResourceBase.CreateFor(AObject: TObject);
begin
  FObject := AObject;
end;

function TResourceBase.ToArray: TJson;
begin
  Result := TJson.Wrap(FObject);
end;

function TResourceBase.WithData: TJson;
begin
  Result := nil;
end;

function TResourceBase.Wrapper: string;
begin
  Result := WrapName;
end;

function TResourceBase.Paginator: TAbstractPaginator;
begin
  Result := nil;
end;

function TResourceBase.PaginationInformation(Paginated, Default: TJson): TJson;
begin
  Result := Default;
end;

function TResourceBase.Envelope: TJson;
var
  Data, Extra: TJson;
  Name: string;
  Page: TAbstractPaginator;
  Wrapped: Boolean;
begin
  Data := ToArray;
  if Data = nil then Data := TJson.Create;
  Extra := TJson.New(jkObject);
  Page := Paginator;
  if Page <> nil then
    MergeJson(Extra, PaginationInformation(Page.MetaArray, Obj(['links', Page.LinksArray, 'meta', Page.MetaArray])));
  MergeJson(Extra, WithData);
  MergeJson(Extra, FAdditional);
  Name := Wrapper;
  { with no wrapper configured, extra data still needs a place alongside }
  if (Name = '') and (Extra.Count > 0) then Name := 'data';
  Wrapped := (Name = '') or ((Data.Kind = jkObject) and (Data.Find(Name) <> nil));
  if Wrapped then Result := Data
  else
  begin
    Result := TJson.New(jkObject);
    Result.Add(Name, Data);
  end;
  if Extra.Count > 0 then MergeJson(Result, Extra);
end;

function TResourceBase.WriteJson(var Writer: TJsonWriter; Depth: Integer): Boolean;
begin
  Result := True;
  if Depth = 0 then Writer.Obj(Envelope, 1)
  else if FObject = nil then Writer.Null
  else Writer.Obj(ToArray, Depth);
end;

function TResourceBase.ToJson: string;
begin
  Result := ObjectToJson(Self);
end;

function TResourceBase.Additional(const Pairs: array of TJsonValue): TResourceBase;
begin
  if FAdditional = nil then FAdditional := Obj(Pairs) else MergeJson(FAdditional, Obj(Pairs));
  Result := Self;
end;

function TResourceBase.Status(Code: Integer): TResourceBase;
begin
  FStatus := Code;
  Result := Self;
end;

function TResourceBase.Header(const Name, Value: string): TResourceBase;
var
  Character: Char;
begin
  for Character in Name + Value do
    if Character in [#0, #10, #13] then raise EResource.Create('Invalid header: ' + Name);
  if FHeaders <> '' then FHeaders := FHeaders + #13#10;
  FHeaders := FHeaders + Name + ': ' + Value;
  Result := Self;
end;

function TResourceBase.ResponseStatus: Integer;
begin
  if FStatus <> 0 then Result := FStatus
  else if FObject is TModelBase then Result := TModelBase(FObject).ResponseStatus
  else Result := 200;
end;

function TResourceBase.ResponseHeaders: string;
begin
  Result := FHeaders;
end;

class procedure TResourceBase.WithoutWrapping;
begin
  WrapName := '';
end;

class procedure TResourceBase.Wrap(const Name: string);
begin
  WrapName := Name;
end;

function TResourceBase.Source: TModelBase;
begin
  if not (FObject is TModelBase) then raise EResource.Create(ClassName + ': this needs a model');
  Result := TModelBase(FObject);
end;

function TResourceBase.When(Condition: Boolean; const Value: TJsonValue): TJsonValue;
begin
  if Condition then Result := Value else Result := JsonMissing;
end;

function TResourceBase.When(Condition: Boolean; const Value, Default: TJsonValue): TJsonValue;
begin
  if Condition then Result := Value else Result := Default;
end;

function TResourceBase.WhenDo(Condition: Boolean; ValueMethod: TJsonValueMethod): TJsonValue;
begin
  if Condition then Result := ValueMethod() else Result := JsonMissing;
end;

function TResourceBase.Unless(Condition: Boolean; const Value: TJsonValue): TJsonValue;
begin
  Result := When(not Condition, Value);
end;

function TResourceBase.WhenNotNull(const Value: TJsonValue): TJsonValue;
begin
  Result := When(not Value.IsNull, Value);
end;

function TResourceBase.Attr(const Attribute: string): TJsonValue;
begin
  Result := DbToJson(Source.GetAttribute(Attribute));
end;

function TResourceBase.WhenHas(const Attribute: string): TJsonValue;
begin
  if Source.HasAttribute(Attribute) then Result := DbToJson(Source.GetAttribute(Attribute)) else Result := JsonMissing;
end;

function TResourceBase.WhenLoaded(const Relation: string): TJsonValue;
begin
  if Source.RelationLoaded(Relation) then Result := Source.GetRelation(Relation) else Result := JsonMissing;
end;

function TResourceBase.WhenLoaded(const Relation: string; const Value: TJsonValue): TJsonValue;
begin
  Result := WhenLoaded(Relation);
  if not (Result.IsMissing or Result.IsNull) then Result := Value;
end;

function TResourceBase.WhenLoadedDo(const Relation: string; ValueMethod: TJsonValueMethod): TJsonValue;
begin
  Result := WhenLoaded(Relation);
  if not (Result.IsMissing or Result.IsNull) then Result := ValueMethod();
end;

function TResourceBase.WhenCounted(const Relation: string): TJsonValue;
begin
  Result := WhenHas(SnakeCase(Relation) + '_count');
end;

function TResourceBase.WhenAggregated(const Relation, Col, Fn: string): TJsonValue;
begin
  Result := WhenHas(SnakeCase(Relation) + '_' + LowerCase(Fn) + '_' + SnakeCase(Col));
end;

function TResourceBase.WhenExistsLoaded(const Relation: string): TJsonValue;
begin
  Result := WhenHas(SnakeCase(Relation) + '_exists');
  if not (Result.IsMissing or Result.IsNull) then Result := Source.GetAttribute(SnakeCase(Relation) + '_exists').AsBool;
end;

function TResourceBase.PivotIs(const Table: string): Boolean;
begin
  Result := (Source.Pivot <> nil) and SameText(Source.Pivot.Table, Table);
end;

function TResourceBase.WhenPivotLoaded(const Table, Col: string): TJsonValue;
begin
  if PivotIs(Table) then Result := DbToJson(Source.Pivot[Col]) else Result := JsonMissing;
end;

function TResourceBase.WhenPivotLoadedDo(const Table: string; ValueMethod: TJsonValueMethod): TJsonValue;
begin
  if PivotIs(Table) then Result := ValueMethod() else Result := JsonMissing;
end;

function TResourceBase.MergeWhen(Condition: Boolean; const Pairs: array of TJsonValue): TJsonValue;
begin
  if Condition then Result := Merge(Pairs) else Result := JsonMissing;
end;

function TResourceBase.Merge(const Pairs: array of TJsonValue): TJsonValue;
begin
  Result := JsonMerge(Obj(Pairs));
end;

{ ---------- TResourceCollection ---------- }

class function TResourceCollection.Make(Source_: TObject): TResourceCollection;
begin
  Result := TResourceCollection(TResourceClass(Self).CreateFor(Source_));
  Result.FCollects := Collects;
end;

procedure TResourceCollection.SetCollects(Resource: TResourceClass);
begin
  FCollects := Resource;
end;

class function TResourceCollection.Collects: TResourceClass;
begin
  Result := nil;
end;

function TResourceCollection.Paginator: TAbstractPaginator;
begin
  if FObject is TAbstractPaginator then Result := TAbstractPaginator(FObject) else Result := nil;
end;

function TResourceCollection.Items: TJson;
var
  ItemList: TObject;
  I: Integer;
begin
  ItemList := FObject;
  if ItemList is TAbstractPaginator then ItemList := TAbstractPaginator(ItemList).ItemList;
  { Db.Table rows or a list without its own resource: sent as they are }
  if (FCollects = nil) or not (ItemList is TManagedList) then Exit(TJson.Wrap(ItemList));
  Result := TJson.New(jkArray);
  for I := 0 to TManagedList(ItemList).Count - 1 do
    Result.Add('', TJson.Wrap(FCollects.CreateFor(TManagedList(ItemList)[I])));
end;

function TResourceCollection.ToArray: TJson;
begin
  Result := Items;
end;

{ ---------- TResource<T> ---------- }

function TResource.GetModel: T;
begin
  Result := T(FObject);
end;

class function TResource.Make(AModel: T): TResourceBase;
begin
  Result := TResourceClass(Self).CreateFor(AModel);
end;

class function TResource.Make(const Value: TJsonValue): TJsonValue;
begin
  Result := Value;
  if Value.AsObject <> nil then Result := TResourceClass(Self).CreateFor(Value.AsObject);
end;

class function TResource.Collection(Source_: TObject): TResourceCollection;
begin
  Result := TResourceCollection.Make(Source_);
  Result.SetCollects(TResourceClass(Self));
end;

class function TResource.Collection(const Value: TJsonValue): TJsonValue;
begin
  Result := Value;
  if Value.AsObject <> nil then Result := Collection(Value.AsObject);
end;

end.
