unit Product;

{$mode delphi}{$H+}

interface

uses
  Clermont.Orm, Clermont.Serializer, Category;

type
  TProduct = class;

  TProduct = class(TModel<TProduct>)
  private
    FId: Int64;
    FName, FSku, FDescription, FPhoto: string;
    FPrice: Currency;
    FStock: Integer;
    FCategories: TCollection<TCategory>;
    FCreatedAt, FUpdatedAt, FDeletedAt: TDateTime;
  protected
    class procedure Configure(Model: TModelInfo); override;
  public
    { scopes: TProduct.Scope(TProduct.LowStock, [5]) }
    class procedure Available(Query: TQuery<TProduct>); static;
    class procedure LowStock(Query: TQuery<TProduct>; const Args: array of TDbValue); static;
    function CategoriesQuery: TQuery<TCategory>;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Sku: string read FSku write FSku;
    property Description: string read FDescription write FDescription;
    property Price: Currency read FPrice write FPrice;
    property Stock: Integer read FStock write FStock;
    property Photo: string read FPhoto write FPhoto;
    property Categories: TCollection<TCategory> read FCategories;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
    property DeletedAt: TDateTime read FDeletedAt write FDeletedAt;
  end;

implementation

class procedure TProduct.Configure(Model: TModelInfo);
begin
  Model.Fillable(['name', 'sku', 'description', 'price', 'stock']);
  Model.SoftDeletes;
  Model.BelongsToMany('Categories', TCategory); { category_product table }
end;

class procedure TProduct.Available(Query: TQuery<TProduct>);
begin
  Query.Where('stock', '>', 0);
end;

class procedure TProduct.LowStock(Query: TQuery<TProduct>; const Args: array of TDbValue);
begin
  Query.Where('stock', '<=', Args[0]);
end;

function TProduct.CategoriesQuery: TQuery<TCategory>;
begin
  Result := Related<TCategory>('categories');
end;

initialization
  RegisterTypes([TProduct]);

end.
