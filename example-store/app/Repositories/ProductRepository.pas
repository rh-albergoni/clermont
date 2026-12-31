unit ProductRepository;

{$mode delphi}{$H+}

interface

uses
  Clermont.Container, Clermont.Http, Clermont.Json, Clermont.Orm, Clermont.Pagination, Product;

type
  { product queries that are used in more than one place, or that deserve a name }
  TProductRepository = class(TService)
  public
    function Find(Request: TRequest): TAbstractPaginator;
    function LockForSale(Ids: TJson): TCollection<TProduct>;
  end;

implementation

uses
  Category;

{ GET /products?search=&category=&price_min=&price_max=&available=1&sort=price|-price|name&per_page= }
function TProductRepository.Find(Request: TRequest): TAbstractPaginator;
var
  Query: TQuery<TProduct>;
  Text, Sort: string;
begin
  Text := Request.Query('search');
  Sort := Request.Query('sort', 'name');
  Query := TProduct.Include('categories');
  if Text <> '' then
    Query.WhereGroup.WhereLike('name', '%' + Text + '%').OrWhere('sku', Text).EndGroup;
  if Request.Filled('category') then
    Query.WhereHas('categories', TCategory.Where('slug', Request.Query('category')));
  { When(X): the condition applies only to the next method }
  Query.When(Request.Filled('price_min')).Where('price', '>=', Request.Money('price_min'));
  Query.When(Request.Filled('price_max')).Where('price', '<=', Request.Money('price_max'));
  if Request.Boolean('available') then Query.Scope(TProduct.Available);
  if Copy(Sort, 1, 1) = '-' then Query.OrderByDesc(Copy(Sort, 2, 20)) else Query.OrderBy(Sort);
  Result := Query.OrderBy('id').Paginate(Request.Integer('per_page', 15)).WithQueryString;
end;

{ SELECT ... FOR UPDATE: whoever comes later waits for the commit. Always in id order, so two orders with the
  same products do not deadlock each other }
function TProductRepository.LockForSale(Ids: TJson): TCollection<TProduct>;
begin
  Result := TProduct.WhereIn('id', Ids).OrderBy('id').LockForUpdate.Get;
end;

end.
