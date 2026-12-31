unit CategoryController;

{$mode delphi}{$H+}

interface

uses
  Clermont.Http, Clermont.Routing, Category, CategoryRepository, StoreCategoryRequest, UpdateCategoryRequest;

type
  TCategoryController = class(TApiController<TCategory, TStoreCategoryRequest, TUpdateCategoryRequest>)
  private
    FCategories: TCategoryRepository;
  public
    function Index(Request: TRequest): TObject; override;
    function Store(Request: TStoreCategoryRequest): TObject; override;
    function Update(Request: TUpdateCategoryRequest; Category: TCategory): TObject; override;
    function Delete(Category: TCategory): TObject; override;
  published
    property Categories: TCategoryRepository read FCategories write FCategories;
  end;

implementation

uses
  CategoryResource;

function TCategoryController.Index(Request: TRequest): TObject;
begin
  Result := Categories.CachedList;
end;

function TCategoryController.Store(Request: TStoreCategoryRequest): TObject;
begin
  Result := TCategoryResource.Make(TCategory.New(Request.Validated));
end;

function TCategoryController.Update(Request: TUpdateCategoryRequest; Category: TCategory): TObject;
begin
  Category.Update(Request.Validated);
  Result := TCategoryResource.Make(Category);
end;

function TCategoryController.Delete(Category: TCategory): TObject;
begin
  Category.Delete;
  Result := nil;   { 204 }
end;

end.
