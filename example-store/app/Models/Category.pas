unit Category;

{$mode delphi}{$H+}

interface

uses
  Clermont.Orm, Clermont.Serializer;

type
  TCategory = class;

  TCategory = class(TModel<TCategory>)
  private
    FId: Int64;
    FName, FSlug: string;
    FProducts: TModelCollection;
    FCreatedAt, FUpdatedAt: TDateTime;
  protected
    class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Slug: string read FSlug write FSlug;
    property Products: TModelCollection read FProducts;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
  end;

implementation

{ Product already uses Category in its interface: on this side, the unit can only go here }
uses
  Product;

class procedure TCategory.Configure(Model: TModelInfo);
begin
  Model.Fillable(['name', 'slug']);
  Model.BelongsToMany('Products', TProduct);
end;

initialization
  RegisterTypes([TCategory]);

end.
