unit ProductTest;

{$mode delphi}{$H+}

interface

uses
  Clermont.Testing, TestCase;

type
  TProductTest = class(TTestCase)
  published
    procedure TestPublicSearchWithFilters;
    procedure TestUnknownSort;
    procedure TestCreatesWithCategories;
    procedure TestSellerCannotChangeCatalog;
    procedure TestDeletesAndRestores;
    procedure TestPhoto;
    procedure TestCategoriesAreCached;
  end;

implementation

uses
  SysUtils, Clermont.Json, Clermont.Storage, Category, CategoryFactory, Product, ProductFactory;

procedure TProductTest.TestPublicSearchWithFilters;
var
  Stationery: TCategory;
begin
  Stationery := TCategoryFactory.New.Create(['name', 'Stationery', 'slug', 'stationery']);
  TProductFactory.New.HasAttached([Stationery], []).Create(['name', 'Notebook', 'price', 20]);
  TProductFactory.New.HasAttached([Stationery], []).Create(['name', 'Planner', 'price', 80]);
  TProductFactory.New.Create(['name', 'Notebook without category', 'price', 20]);
  GetJson('/api/products?category=stationery&price_max=50')
    .AssertOk
    .AssertJsonCount(1, 'data')
    .AssertJsonPath('data.0.name', 'Notebook')
    .AssertJsonStructure(['data.*.{id,name,price,categories}', 'links', 'meta']);
end;

procedure TProductTest.TestUnknownSort;
begin
  GetJson('/api/products?sort=password').AssertUnprocessable.AssertJsonValidationErrors(['sort']);
end;

procedure TProductTest.TestCreatesWithCategories;
var
  Home: TCategory;
begin
  Home := TCategoryFactory.New.Create;
  AsAdmin;
  PostJson('/api/products', ['name', 'Vase', 'sku', 'VASE-1', 'price', 19.9, 'stock', 3, 'categories', ListOf([Home.Id])])
    .AssertCreated
    .AssertJsonPath('data.categories.0.id', Home.Id);
  AssertDatabaseCount('category_product', 1);
end;

procedure TProductTest.TestSellerCannotChangeCatalog;
begin
  AsSeller;
  PostJson('/api/products', ['name', 'Vase', 'sku', 'VASE-1', 'price', 1, 'stock', 1]).AssertForbidden;
  PostJson('/api/categories', ['name', 'Nova']).AssertForbidden;
end;

procedure TProductTest.TestDeletesAndRestores;
var
  Product: TProduct;
  Url: string;
begin
  Product := TProductFactory.New.Create;
  Url := '/api/products/' + IntToStr(Product.Id);
  AsAdmin;
  DeleteJson(Url).AssertNoContent;
  GetJson(Url).AssertNotFound;
  PostJson(Url + '/restore').AssertOk;
  AssertNotSoftDeleted(Product);
end;

procedure TProductTest.TestPhoto;
var
  Product: TProduct;
  Url: string;
begin
  Storage.Fake;
  Product := TProductFactory.New.Create;
  Url := '/api/products/' + IntToStr(Product.Id) + '/photo';
  AsAdmin;
  Get(Url).AssertNotFound;
  Post(Url, ['photo', UploadedFile.Fake.Create('invoice.pdf', 10)]).AssertUnprocessable;
  Post(Url, ['photo', UploadedFile.Fake.Image('vase.png', 100, 80)]).AssertOk;
  Storage.AssertExists(Product.Fresh.Photo);
  Get(Url).AssertOk.AssertHeader('Content-Type', 'image/png');
end;

procedure TProductTest.TestCategoriesAreCached;
begin
  TCategoryFactory.New.Create;
  GetJson('/api/categories').AssertJsonCount(1, 'data');
  ExpectsDatabaseQueryCount(0);
  GetJson('/api/categories').AssertJsonCount(1, 'data');
end;

initialization
  RegisterTest(TProductTest);

end.
