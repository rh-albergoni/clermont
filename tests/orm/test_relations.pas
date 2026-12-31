{ Relations. Needs a test MySQL server in the DB_* variables. DROPS and recreates the r_* tables. }
program test_relations;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring,{$endif}
  Classes, SysUtils, Clermont.Scope, Clermont.Nullable, Clermont.Json, Clermont.Contracts, Clermont.Db.Driver, Clermont.Db.MySql, Clermont.Db, Clermont.Query,
  Clermont.Pagination, Clermont.Orm;

type
  TCustomer = class; TProfile = class; TOrder = class; TItem = class; TRole = class; TImage = class; TTag = class;
  TProduct = class; TCountry = class; TPerson = class;

  TCountry = class(TModel<TCountry>)
  private FId: Int64; FName: string; FCustomers: TCollection<TCustomer>; FOrders: TCollection<TOrder>; FProfile: TProfile;
  protected class procedure Configure(M: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Customers: TCollection<TCustomer> read FCustomers;
    property Orders: TCollection<TOrder> read FOrders;
    property Profile: TProfile read FProfile;
  end;

  TCustomer = class(TModel<TCustomer>)
  private
    FId, FCountryId: Int64; FName: string; FActive: Boolean; FUpdatedAt: TDateTime; FOrders: TCollection<TOrder>; FProfile: TProfile; FCountry: TCountry;
    FRoles: TCollection<TRole>; FLast, FBiggest: TOrder; FImage: TImage; FQty: Integer;
    function GetOrdersLazy: TCollection<TOrder>;
  protected class procedure Configure(M: TModelInfo); override;
  public
    function OrdersQuery: TQuery<TOrder>;
    function RolesQuery: TQuery<TRole>;
    property OrdersLazy: TCollection<TOrder> read GetOrdersLazy;
  published
    property Id: Int64 read FId write FId;
    property CountryId: Int64 read FCountryId write FCountryId;
    property Name: string read FName write FName;
    property Active: Boolean read FActive write FActive;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
    property OrdersCount: Integer read FQty write FQty;
    property Orders: TCollection<TOrder> read FOrders;
    property Profile: TProfile read FProfile;
    property Country: TCountry read FCountry;
    property Roles: TCollection<TRole> read FRoles;
    property LastOrder: TOrder read FLast;
    property LargestOrder: TOrder read FBiggest;
    property Image: TImage read FImage;
  end;

  TProfile = class(TModel<TProfile>)
  private FId, FCustomerId: Int64; FBio: string; FCustomer: TCustomer;
  protected class procedure Configure(M: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property CustomerId: Int64 read FCustomerId write FCustomerId;
    property Bio: string read FBio write FBio;
    property Customer: TCustomer read FCustomer;
  end;

  TOrder = class(TModel<TOrder>)
  private FId, FCustomerId: Int64; FTotal: Currency; FPaid: Boolean; FDeletedAt: TDateTime; FCustomer: TCustomer; FItems: TCollection<TItem>; FImages: TCollection<TImage>; FTags: TCollection<TTag>;
  protected class procedure Configure(M: TModelInfo); override;
  public function CustomerQuery: TQuery<TCustomer>;
  published
    property Id: Int64 read FId write FId;
    property CustomerId: Int64 read FCustomerId write FCustomerId;
    property Total: Currency read FTotal write FTotal;
    property Paid: Boolean read FPaid write FPaid;
    property DeletedAt: TDateTime read FDeletedAt write FDeletedAt;
    property Customer: TCustomer read FCustomer;
    property Items: TCollection<TItem> read FItems;
    property Images: TCollection<TImage> read FImages;
    property Tags: TCollection<TTag> read FTags;
  end;

  TItem = class(TModel<TItem>)
  private FId, FOrderId: Int64; FProductSku: string; FQty: Integer; FProduct: TProduct; FOrder: TOrder;
  protected class procedure Configure(M: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property OrderId: Int64 read FOrderId write FOrderId;
    property ProductSku: string read FProductSku write FProductSku;
    property Qty: Integer read FQty write FQty;
    property Product: TProduct read FProduct;
    property Order: TOrder read FOrder;
  end;

  { text key }
  TProduct = class(TModel<TProduct>)
  private FSku, FName: string; FItems: TCollection<TItem>; FImages: TCollection<TImage>; FTags: TCollection<TTag>;
  protected class procedure Configure(M: TModelInfo); override;
  published
    property Sku: string read FSku write FSku;
    property Name: string read FName write FName;
    property Items: TCollection<TItem> read FItems;
    property Images: TCollection<TImage> read FImages;
    property Tags: TCollection<TTag> read FTags;
  end;

  TRole = class(TModel<TRole>)
  private FId: Int64; FName: string; FCustomers: TCollection<TCustomer>;
  protected class procedure Configure(M: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Customers: TCollection<TCustomer> read FCustomers;
  end;

  { polymorphic owner: text id, to hold both integers and skus }
  TImage = class(TModel<TImage>)
  private FId: Int64; FUrl, FImageableType, FImageableId: string; FImageable: TModelBase;
  protected class procedure Configure(M: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Url: string read FUrl write FUrl;
    property ImageableType: string read FImageableType write FImageableType;
    property ImageableId: string read FImageableId write FImageableId;
    property Imageable: TModelBase read FImageable;
  end;

  TTag = class(TModel<TTag>)
  private FId: Int64; FName: string; FOrders: TCollection<TOrder>; FProducts: TCollection<TProduct>;
  protected class procedure Configure(M: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Orders: TCollection<TOrder> read FOrders;
    property Products: TCollection<TProduct> read FProducts;
  end;

  { relation to the same table }
  TPerson = class(TModel<TPerson>)
  private FId, FParentId: Int64; FName: string; FParent: TPerson; FChildren, FFriends: TCollection<TPerson>;
  protected class procedure Configure(M: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property ParentId: Int64 read FParentId write FParentId;
    property Name: string read FName write FName;
    property Parent: TPerson read FParent;
    property Children: TCollection<TPerson> read FChildren;
    property Friends: TCollection<TPerson> read FFriends;
  end;

  { what it looks like when each model lives in its own unit: loose type in the property, class in Configure }
  TLoose = class;
  TLoose = class(TModel<TLoose>)
  private FId, FCustomerId: Int64; FCustomer: TModelBase; FItems: TModelCollection;
  protected class procedure Configure(M: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property CustomerId: Int64 read FCustomerId write FCustomerId;
    property Customer: TModelBase read FCustomer;
    property Items: TModelCollection read FItems;
  end;

  TRobot = class(TThread)
    Error: string;
    procedure Execute; override;
  end;

var
  Failures: Integer = 0;
  Queries: Integer = 0;
  Last: string;
  Alone: Boolean = True;

procedure Ok(C: Boolean; const N: string; const Extra: string = '');
begin
  if C then WriteLn('ok    ', N)
  else begin WriteLn('FAILURE ', N, '  ', Extra); Inc(Failures); end;
end;
procedure Account(const Q: TQueryExecuted); begin { global string: single thread only }
  if Alone then begin Inc(Queries); Last := Q.ToRawSql; end; end;

class procedure TCountry.Configure(M: TModelInfo);
begin
  M.Table('r_countries'); M.Unguarded; M.HasMany('Customers', TCustomer); M.HasManyThrough('Orders', TOrder, TCustomer); M.HasOneThrough('Profile', TProfile, TCustomer);
end;
class procedure TCustomer.Configure(M: TModelInfo);
begin
  M.Table('r_customers'); M.Unguarded; M.Aggregate('OrdersCount');
  M.HasMany('Orders', TOrder).Chaperone;
  M.HasOne('LastOrder', TOrder).LatestOfMany; M.HasOne('LargestOrder', TOrder).OfMany('total', 'max').Where('paid', True);
  M.HasOne('Profile', TProfile).WithDefault(['bio', 'no bio']);
  M.BelongsTo('Country', TCountry);
  M.BelongsToMany('Roles', TRole).Table('r_customer_role').WithPivot(['active', 'level']).WithTimestamps.PivotAs('link').OrderBy('name');
  M.MorphOne('Image', TImage, 'imageable');
end;
class procedure TProfile.Configure(M: TModelInfo); begin M.Table('r_profiles'); M.Unguarded; end;
class procedure TOrder.Configure(M: TModelInfo);
begin
  M.Table('r_orders'); M.Unguarded; M.SoftDeletes; M.Touches(['customer']); M.MorphMany('Images', TImage, 'imageable');
  M.MorphToMany('Tags', TTag, 'taggable').Table('r_taggables');
end;
class procedure TItem.Configure(M: TModelInfo); begin M.Table('r_items'); M.Unguarded; M.BelongsTo('Product', TProduct).ForeignKey('product_sku'); end;
class procedure TProduct.Configure(M: TModelInfo);
begin
  M.Table('r_products'); M.Unguarded; M.PrimaryKey('Sku'); M.HasMany('Items', TItem).ForeignKey('product_sku'); M.MorphMany('Images', TImage, 'imageable');
  M.MorphToMany('Tags', TTag, 'taggable').Table('r_taggables');
end;
class procedure TRole.Configure(M: TModelInfo); begin M.Table('r_roles'); M.Unguarded; M.BelongsToMany('Customers', TCustomer).Table('r_customer_role'); end;
class procedure TImage.Configure(M: TModelInfo); begin M.Table('r_images'); M.Unguarded; end;
class procedure TTag.Configure(M: TModelInfo);
begin
  M.Table('r_tags'); M.Unguarded; M.MorphedByMany('Orders', TOrder, 'taggable').Table('r_taggables'); M.MorphedByMany('Products', TProduct, 'taggable').Table('r_taggables');
end;
class procedure TPerson.Configure(M: TModelInfo);
begin
  M.Table('r_people'); M.Unguarded; M.HasMany('Children', TPerson).ForeignKey('parent_id'); M.BelongsToMany('Friends', TPerson).Table('r_friends').ForeignKey('person_id').RelatedPivotKey('friend_id');
end;
class procedure TLoose.Configure(M: TModelInfo); begin M.Table('r_orders'); M.BelongsTo('Customer', TCustomer); M.HasMany('Items', TItem).ForeignKey('order_id'); end;
function TCustomer.OrdersQuery: TQuery<TOrder>; begin Result := Related<TOrder>('orders'); end;
function TCustomer.RolesQuery: TQuery<TRole>; begin Result := Related<TRole>('roles'); end;
function TCustomer.GetOrdersLazy: TCollection<TOrder>; begin Result := TCollection<TOrder>(GetRelation('orders')); end;
function TOrder.CustomerQuery: TQuery<TCustomer>; begin Result := Related<TCustomer>('customer'); end;

procedure Tables;
var S: string;
begin
  for S in string('DROP TABLE IF EXISTS r_countries, r_customers, r_profiles, r_orders, r_items, r_products, r_roles, r_customer_role, r_images, r_tags, r_taggables, r_people, r_friends;' +
    'CREATE TABLE r_countries (id bigint auto_increment primary key, name varchar(50));' +
    'CREATE TABLE r_customers (id bigint auto_increment primary key, country_id bigint, name varchar(50), active tinyint(1) default 1, updated_at datetime);' +
    'CREATE TABLE r_profiles (id bigint auto_increment primary key, customer_id bigint, bio varchar(50));' +
    'CREATE TABLE r_orders (id bigint auto_increment primary key, customer_id bigint, total decimal(12,2), paid tinyint(1), deleted_at datetime, index(customer_id));' +
    'CREATE TABLE r_items (id bigint auto_increment primary key, order_id bigint, product_sku varchar(20), qty int, index(order_id));' +
    'CREATE TABLE r_products (sku varchar(20) primary key, name varchar(50));' +
    'CREATE TABLE r_roles (id bigint auto_increment primary key, name varchar(50));' +
    'CREATE TABLE r_customer_role (customer_id bigint, role_id bigint, active tinyint(1) default 1, level int, created_at datetime, updated_at datetime, primary key (customer_id, role_id));' +
    'CREATE TABLE r_images (id bigint auto_increment primary key, url varchar(50), imageable_type varchar(30), imageable_id varchar(36));' +
    'CREATE TABLE r_tags (id bigint auto_increment primary key, name varchar(50));' +
    'CREATE TABLE r_taggables (tag_id bigint, taggable_type varchar(30), taggable_id varchar(36));' +
    'CREATE TABLE r_people (id bigint auto_increment primary key, parent_id bigint, name varchar(50));' +
    'CREATE TABLE r_friends (person_id bigint, friend_id bigint)').Split([';']) do Db.Statement(S);
end;

procedure Data;
var C: TCustomer; P: TOrder; I, J: Integer;
begin
  TCountry.New(['name', 'Brazil']); TCountry.New(['name', 'Chile']);
  for I := 1 to 3 do TProduct.New(['sku', 'SKU-' + IntToStr(I), 'name', 'Product ' + IntToStr(I)]);
  for I := 1 to 20 do
  begin
    C := TCustomer.New(['name', 'C' + IntToStr(I), 'country_id', 1 + Ord(I > 10), 'active', Odd(I)]);
    if I <= 15 then for J := 1 to 4 do
    begin
      P := C.OrdersQuery.New(['total', J * 10, 'paid', J < 4]);
      P.Related<TItem>('items').NewMany([['product_sku', 'SKU-' + IntToStr(1 + J mod 3), 'qty', J], ['product_sku', 'SKU-1', 'qty', 1]]);
    end;
  end;
  TProfile.New(['customer_id', 1, 'bio', 'hi']); TProfile.New(['customer_id', 12, 'bio', 'hola']);
end;

procedure Load;
var L, L2: TCollection<TCustomer>; LP: TCollection<TOrder>; I: Integer; J: TJson; B: Boolean; C: TCustomer; S: string; X: TCollection<TLoose>; PG: TPage<TCustomer>;
begin
  I := Queries; L := TCustomer.OrderBy('id').Include('orders.items.product').Include(['profile', 'country']).Get;
  Ok(Queries - I = 6, 'nested include without N+1 (6 queries)', IntToStr(Queries - I));
  Ok((L.Count = 20) and (L[0].Orders.Count = 4) and (L[0].Orders[1].Items.Count = 2) and (L[0].Orders[0].Items[0].Product.Name = 'Product 2') and (L[19].Orders.Count = 0) and (L[0].Profile.Bio = 'hi') and (L[11].Country.Name = 'Chile'), 'hasMany, nested, text key, hasOne and belongsTo');
  Ok((L[1].Profile <> nil) and not L[1].Profile.Exists and (L[1].Profile.Bio = 'no bio'), 'withDefault', L[1].ToJson);
  Ok((L[0].Orders[0].Customer = L[0]) and (L[0].Country = L[1].Country), 'chaperone and shared owner');
  J := ParseJson(L.ToJson); Ok((J[0].Find('orders')[0].Find('items')[0].Find('product').Find('sku').AsString = 'SKU-2') and (J[0].Find('country').Find('name').AsString = 'Brazil') and (J[0].Find('last_order') = nil), 'JSON with loaded relations');
  LP := TOrder.Include('customer').Get; Ok((LP.Count = 60) and (LP[59].Customer.Id = 15) and (LP[0].Customer = LP[1].Customer), 'belongsTo');
  I := Queries; L := TCustomer.WhereIn('id', [1, 2]).Include('orders', TOrder.Where('total', '>', 10).OrWhere('total', 1).OrderByDesc('total')).Get;
  Ok((Queries - I = 2) and (L[0].Orders.Count = 3) and (L[0].Orders[0].Total = 40) and (L[1].Orders.Count = 3), 'include with a constraint, OR and order', Last);
  L := TCustomer.WhereIn('id', [1, 2, 20]).Include('orders', TOrder.OrderByDesc('total').Limit(2)).Get; Ok((L[0].Orders.Count = 2) and (L[1].Orders.Count = 2) and (L[1].Orders[0].Total = 40) and (L[2].Orders.Count = 0), 'limit per parent');
  L := TCustomer.WhereIn('id', [1, 2]).Include('orders', TOrder.OrderBy('id').Offset(3)).Get; Ok((L[0].Orders.Count = 1) and (L[1].Orders[0].Total = 40), 'offset per parent');
  L := TCustomer.Where('id', 1).Include('orders:id,total').Get; Ok(Pos('"orders":[{"id":1,"total":10,"customer_id":1', StringReplace(L.ToJson, '"customer_id":1,"total":10', '"total":10,"customer_id":1', [])) > 0, 'include with columns', L.ToJson);
  L := TCustomer.Where('id', 1).Include('orders.items').Include('orders', TOrder.Where('total', 20)).Get; Ok((L[0].Orders.Count = 1) and (L[0].Orders[0].Items.Count = 2), 'constraint on the parent and nested together');

  L := TCustomer.OrderBy('id').Include(['lastOrder', 'largest_order']).Get; Ok((L[0].LastOrder.Total = 40) and (L[0].LargestOrder.Total = 30) and (L[14].LastOrder.Id = 60) and (L[19].LastOrder = nil), 'latestOfMany and ofMany with a filter');
  Ok((TCustomer.WhereHas('last_order', TOrder.Where('total', 40)).Count = 15) and (TCustomer.WhereHas('last_order', TOrder.Where('total', 10)).Count = 0), 'has on one-of-many looks only at the chosen row');

  C := TCustomer.Find(1); Ok(not C.RelationLoaded('orders') and (C.Orders = nil) and (C.OrdersLazy.Count = 4) and C.RelationLoaded('orders') and (C.Orders.Count = 4), 'lazy loading through the getter');
  I := Queries; C.LoadMissing('orders.items'); Ok((Queries - I = 1) and (C.Orders[0].Items.Count = 2), 'loadMissing only fetches what is missing', IntToStr(Queries - I));
  C.Load('orders', TOrder.Where('total', 10)); Ok(C.Orders.Count = 1, 'load with a constraint reloads');
  TCustomer.PreventLazyLoading; L := TCustomer.Limit(2).Get; B := False; try L[0].OrdersLazy; except on ELazyLoading do B := True; end; Ok(B and (TCustomer.First.OrdersLazy.Count = 4), 'preventLazyLoading only on lists'); TCustomer.PreventLazyLoading(False);
  L := TCustomer.Limit(3).Get.Load(['orders', 'country']); Ok((L[2].Orders.Count = 4) and (L[2].Country.Name = 'Brazil'), 'load on the collection');
  B := False; try TCustomer.Include('doesnotexist').Get; except on E: EModel do B := True; end; Ok(B, 'missing relation raises');
  PG := TCustomer.Include('orders').Paginate(5, 2); Ok((PG.Items[0].Orders.Count = 4) and (PG.Total = 20), 'include with paginate');
  I := 0; for C in TCustomer.Include('orders').Lazy(7) do Inc(I, C.Orders.Count); Ok(I = 60, 'include with lazy');
  X := TLoose.Include(['customer', 'items']).Limit(2).Get; Ok((X[0].Customer is TCustomer) and (TCustomer(X[0].Customer).Name = 'C1') and (X[0].Items.Count = 2) and (X[0].Items.ItemClass = TItem), 'loosely typed relation (separate units)');
  TCustomer.Find(3).Update(['country_id', nil]); L2 := TCustomer.WhereIn('id', [2, 3]).Include('country').Get; Ok((L2[1].Country = nil) and (L2[0].Country <> nil) and (Pos('"country":null', L2[1].ToJson) > 0), 'null belongsTo'); TCustomer.Find(3).Update(['country_id', 1]);
  S := TCountry.Include(['orders', 'profile']).OrderBy('id').Get.ToJson; J := ParseJson(S);
  Ok((J[0].Find('orders').Count = 40) and (J[1].Find('orders').Count = 20) and (J[1].Find('profile').Find('bio').AsString = 'hola') and (Pos('fw_through', S) = 0), 'hasManyThrough and hasOneThrough');
  Ok((TCountry.Find(2).Related<TOrder>('orders').Where('total', 40).Count = 5) and (TCountry.WhereHas('orders', TOrder.Where('customer_id', 1)).Count = 1), 'through as a query and in whereHas');
end;

procedure Existence;
var L: TCollection<TCustomer>; C: TCustomer; I: Integer; B: Boolean;
begin
  Ok((TCustomer.Has('orders').Count = 15) and (TCustomer.DoesntHave('orders').Count = 5) and (TCustomer.Has('orders', '>=', 4).Count = 15) and (TCustomer.Has('orders', '>', 4).Count = 0) and (TCustomer.Has('orders', '=', 0).Count = 5), 'has and count');
  Ok((TCustomer.WhereHas('orders', TOrder.Where('id', 1).OrWhere('id', 60)).Count = 2) and (TCustomer.WhereDoesntHave('orders', TOrder.Where('id', 1)).Count = 19), 'whereHas with an OR inside does not leak', TCustomer.WhereHas('orders', TOrder.Where('id', 1).OrWhere('id', 60)).ToRawSql);
  Ok((TCustomer.WhereHas('orders.items', TItem.Where('product_sku', 'SKU-3')).Count = 15) and (TCustomer.WhereHas('orders.items.product', TProduct.Where('name', 'nothing')).Count = 0) and (TCustomer.DoesntHave('orders.items').Count = 5), 'nested has');
  Ok((TCustomer.Where('id', 20).OrWhereHas('orders', TOrder.Where('id', 1)).Count = 2) and (TCustomer.WhereHas('orders', TOrder.Where('paid', True), '=', 3).Count = 15), 'orWhereHas and whereHas with a count');
  Ok((TOrder.WhereRelation('customer', 'name', 'C2').Count = 4) and (TOrder.WhereRelation('customer.country', 'name', 'like', 'Chi%').Count = 20) and (TCustomer.WhereDoesntHaveRelation('orders', 'id', '=', 1).Count = 19), 'whereRelation');
  C := TCustomer.Find(2); Ok((TOrder.WhereBelongsTo(C).Count = 4) and (TOrder.WhereBelongsTo(TCustomer.WhereIn('id', [1, 2]).Get).Count = 8) and (TOrder.WhereBelongsTo(C, 'customer').Count = 4), 'whereBelongsTo');
  I := Queries; L := TCustomer.WithCount('orders').WithSum('orders', 'total').WithMax('orders', 'total').WithExists('profile').WithCount('orders as paid', TOrder.Where('paid', True)).Where('id', '<=', 16).OrderBy('id').Get;
  Ok((Queries - I = 1) and (L[0].OrdersCount = 4) and (L[0].GetAttribute('orders_sum_total').AsMoney = 100) and (L[0].GetAttribute('paid').AsInt = 3) and L[0].GetAttribute('profile_exists').AsBool and (L[15].OrdersCount = 0), 'withCount, withSum, withMax and withExists', Last);
  Ok(Pos('"orders_count":4,"orders_sum_total":100,"orders_max_total":40,"profile_exists":true,"paid":3}', L[0].ToJson) > 0, 'aggregates in JSON', L[0].ToJson);
  Ok(TCustomer.WithCount('orders').WithExists('profile').OrderBy('id').Limit(5).ToJson = TCustomer.WithCount('orders').WithExists('profile').OrderBy('id').Limit(5).Get.ToJson, 'direct ToJson with aggregates');
  Ok(TCustomer.WithCount('orders').OrderByDesc('orders_count').First.OrdersCount = 4, 'sort by aggregate');
  Ok(Pos('orders_count', TCustomer.First.ToJson) = 0, 'an aggregate you did not request does not show up');
  Ok(TCustomer.Where('id', '>', 10).WithCount('orders', TOrder.Where('total', '>', 10)).Where('id', '<', 13).Get[0].OrdersCount = 3, 'select parameters come before the where ones');
  C := TCustomer.Find(1); C.LoadCount('orders', TOrder.Where('total', 10)).LoadSum('orders', 'total').LoadExists('profile'); Ok((C.OrdersCount = 1) and (C.GetAttribute('orders_sum_total').AsInt = 100) and C.IsClean, 'loadCount, loadSum and loadExists');
  L := TCustomer.Limit(3).Get.LoadCount('orders'); Ok(L[2].OrdersCount = 4, 'loadCount on the collection');
  L := TCustomer.IncludeWhereHas('orders', TOrder.Where('id', 5)).Get; Ok((L.Count = 1) and (L[0].Orders.Count = 1), 'includeWhereHas');
  Ok(TOrder.Join('r_customers', 'r_orders.customer_id', 'r_customers.id').Where('r_customers.name', 'C2').Where('id', '>', 0).OrderBy('id').Get.Count = 4, 'join: model column comes out qualified');
  B := False; try TCustomer.WhereHas('orders', TItem.Where('id', 1)).Get; except on EModel do B := True; end; Ok(B, 'constraint from another model raises');
end;

procedure SameTable;
var Grandparent, Parent, Grandchild: TPerson; L: TCollection<TPerson>;
begin
  Grandparent := TPerson.New(['name', 'grandparent']); Parent := Grandparent.Related<TPerson>('children').New(['name', 'parent']); Grandchild := Parent.Related<TPerson>('children').New(['name', 'grandchild']);
  Ok(Grandchild.Load('parent.parent').Parent.Parent.Name = 'grandparent', 'parent of the parent');
  Ok((TPerson.Has('children').Count = 2) and (TPerson.Has('children.children').Count = 1) and (TPerson.WhereHas('parent.parent', TPerson.Where('name', 'grandparent')).First.Name = 'grandchild') and (TPerson.WhereHas('children', TPerson.Where('name', 'grandchild')).First.Name = 'parent'), 'has on the same table', TPerson.Has('children.children').ToRawSql);
  Ok(TPerson.WithCount('children').WithCount('children as with_child', TPerson.Has('children')).OrderBy('id').First.GetAttribute('with_child').AsInt = 1, 'withCount on the same table');
  Grandparent.Related<TPerson>('friends').Attach([Parent.Id, Grandchild.Id]); L := TPerson.Include('friends').OrderBy('id').Get;
  Ok((L[0].Friends.Count = 2) and (L[1].Friends.Count = 0) and (TPerson.WhereHas('friends', TPerson.Where('name', 'grandchild')).Count = 1) and (Grandparent.Related<TPerson>('friends').Where('name', 'parent').Count = 1), 'many-to-many with the same table');
end;

procedure Many;
var C, C2: TCustomer; R: TSyncResult; L: TCollection<TCustomer>; P: TRole; J: TJson; I: Integer; S: string; B: Boolean; Pg: TPage<TRole>;
begin
  for I := 1 to 5 do TRole.New(['name', 'role ' + IntToStr(6 - I)]);
  C := TCustomer.Find(1); C.RolesQuery.Attach(1); C.RolesQuery.Attach([2, PivotRow(3, ['level', 9])], ['active', False]);
  L := TCustomer.WhereIn('id', [1, 2]).Include('roles').Get;
  Ok((L[0].Roles.Count = 3) and (L[1].Roles.Count = 0) and (L[0].Roles[0].Id = 3) and (L[0].Roles[0].Pivot['level'].AsInt = 9) and not L[0].Roles[0].Pivot['active'].AsBool and L[0].Roles[2].Pivot['active'].IsNull = False, 'attach with pivot columns and relation order');
  S := L[0].Roles[0].ToJson; Ok((Pos('"link":{"customer_id":1,"role_id":3,"active":0,"level":9,"created_at":"', S) > 0) and (Pos('Z"', S) > 0), 'pivot in JSON under another name', S);
  Ok((C.RolesQuery.WherePivot('level', '>', 5).Count = 1) and (C.RolesQuery.WherePivotIn('role_id', [1, 2]).Get.Count = 2) and (C.RolesQuery.WherePivotNull('level').Count = 2) and (C.RolesQuery.OrderByPivotDesc('role_id').Reorder('id').First.Id = 1), 'wherePivot');
  P := C.RolesQuery.Find(3); Ok((P <> nil) and (P.Pivot['level'].AsInt = 9) and (C.RolesQuery.Find(5) = nil), 'find through the relation');
  C.RolesQuery.UpdateExistingPivot(3, ['level', 1]); Ok(C.RolesQuery.Find(3).Pivot['level'].AsInt = 1, 'updateExistingPivot');
  Ok((C.RolesQuery.Detach(1) = 1) and (C.RolesQuery.Count = 2), 'detach');
  R := C.RolesQuery.Sync([3, 4, PivotRow(5, ['level', 5])]); Ok((Length(R.Attached) = 2) and (Length(R.Detached) = 1) and (R.Detached[0].AsInt = 2) and (C.RolesQuery.Count = 3), 'sync');
  R := C.RolesQuery.Sync([PivotRow(5, ['level', 7]), 3, 3, 4]); Ok((Length(R.Attached) = 0) and (Length(R.Updated) = 1) and (C.RolesQuery.Find(5).Pivot['level'].AsInt = 7), 'sync updates the pivot');
  R := C.RolesQuery.SyncWithoutDetaching([1]); Ok((Length(R.Attached) = 1) and (C.RolesQuery.Count = 4), 'syncWithoutDetaching');
  R := C.RolesQuery.Toggle([1, 2]); Ok((Length(R.Attached) = 1) and (Length(R.Detached) = 1) and (C.RolesQuery.Find(2) <> nil), 'toggle');
  C.RolesQuery.Sync(ParseJson('["1", 2]')); Ok((C.RolesQuery.Pluck('id')[0].AsInt = 2) and (C.RolesQuery.Count = 2), 'sync with ids in JSON');
  C2 := TCustomer.Find(2); P := C2.RolesQuery.New(['name', 'fresh'], ['level', 3]); Ok(P.Exists and (C2.RolesQuery.First.Pivot['level'].AsInt = 3) and (C.RolesQuery.Count = 2), 'New through the relation saves the pivot');
  C2.RolesQuery.Save(TRole.Find(4), ['level', 8]); Ok(C2.RolesQuery.WithPivotValue('level', 8).Count = 1, 'save through the relation');
  C2.RolesQuery.WithPivotValue('level', 77).Attach(5); Ok(C2.RolesQuery.WherePivot('level', 77).First.Id = 5, 'withPivotValue saves on attach');
  C2.RolesQuery.WherePivot('level', 77).Detach; Ok(C2.RolesQuery.Count = 2, 'detach respects wherePivot');
  B := False; try C2.RolesQuery.WherePivotIn('level', [1]).Detach; except on EModel do B := True; end; Ok(B and (C2.RolesQuery.Count = 2), 'detach with a filter that cannot be repeated is rejected');
  C2.RolesQuery.Sync([]); Ok(C2.RolesQuery.Count = 0, 'empty sync detaches everything');
  Ok((TRole.Find(1).Related<TCustomer>('customers').Count = 1) and (TCustomer.WhereAttachedTo(TRole.Find(2)).First.Id = 1) and (TCustomer.WhereHas('roles', TRole.Where('name', 'role 5')).Count = 1) and (TCustomer.WithCount('roles').First.GetAttribute('roles_count').AsInt = 2), 'inverse side, whereAttachedTo and withCount');
  Pg := C.RolesQuery.Paginate(1, 1); Ok((Pg.Total = 2) and (Pg.Items[0].Pivot <> nil), 'paginate through the relation');
  J := ParseJson(C.RolesQuery.ToJson); Ok((J.Count = 2) and (J[0].Find('link') <> nil), 'ToJson through the relation');
  C := TCustomer.Find(1).Load('roles:id,name'); Ok((C.Roles.Count = 2) and (C.Roles[0].Pivot <> nil), 'chosen columns in many-to-many');
end;

procedure Polymorphic;
var P: TOrder; Pr: TProduct; I: TImage; L: TCollection<TImage>; E: TTag; N: Integer; B: Boolean; C: TCustomer;
begin
  P := TOrder.Find(1); Pr := TProduct.Find('SKU-1'); C := TCustomer.Find(1);
  P.Related<TImage>('images').NewMany([['url', 'p1'], ['url', 'p2']]); Pr.Related<TImage>('images').New(['url', 's1']); C.Related<TImage>('image').New(['url', 'c1']);
  Ok((Db.Table('r_images').OrderBy('id').Pluck('imageable_type')[0].AsText = 'order') and (P.GetMorphClass = 'order'), 'type saved with the morphMap alias');
  N := Queries; L := TImage.Include('imageable').OrderBy('id').Get;
  Ok((Queries - N = 4) and (L[0].Imageable is TOrder) and (L[2].Imageable is TProduct) and (TProduct(L[2].Imageable).Sku = 'SKU-1') and (TCustomer(L[3].Imageable).Name = 'C1') and (L[0].Imageable = L[1].Imageable), 'morphTo: one query per type, integer and text keys', IntToStr(Queries - N));
  L := TImage.Include('imageable.items').OrderBy('id').Get; Ok((TOrder(L[0].Imageable).Items.Count = 2) and (TProduct(L[2].Imageable).Items.Count > 5), 'nested below morphTo');
  Ok((TOrder.Include('images').Find(1).Images.Count = 2) and (TCustomer.Include('image').Find(1).Image.Url = 'c1') and (TOrder.Has('images').Count = 1) and (TOrder.WithCount('images').Find(1).GetAttribute('images_count').AsInt = 2), 'morphMany, morphOne, has and withCount');
  Ok((TImage.WhereHasMorph('imageable', [TOrder, TProduct]).Count = 3) and (TImage.WhereHasMorph('imageable', [TProduct], TProduct.Where('name', 'Product 1')).Count = 1) and (TImage.WhereDoesntHaveMorph('imageable', [TProduct], TProduct.Where('name', 'Product 1')).Count = 0), 'whereHasMorph');
  Ok((TImage.WhereMorphedTo('imageable', P).Count = 2) and (TImage.WhereMorphedTo('imageable', P).OrWhereMorphedTo('imageable', C).Count = 3) and (TImage.WhereNotMorphedTo('imageable', P).Count = 2), 'whereMorphedTo');
  I := TImage.Make(['url', 'x']); I.Associate('imageable', Pr); I.Save; Ok((I.Fresh.ImageableId = 'SKU-1') and (I.Fresh.ImageableType = 'product'), 'associate on morphTo'); I.Dissociate('imageable'); I.Save; Ok(I.Fresh.IsNull('imageable_id'), 'dissociate on morphTo');
  E := TTag.New(['name', 'urgent']); TTag.New(['name', 'other']);
  P.Related<TTag>('tags').Attach([1, 2]); Pr.Related<TTag>('tags').Attach(1); E.Related<TOrder>('orders').Attach(7);
  E := TTag.Include(['orders', 'products']).Find(1); Ok((E.Orders.Count = 2) and (E.Orders[1].Id = 7) and (E.Products.Count = 1) and (E.Products[0].Sku = 'SKU-1'), 'morphedByMany');
  Ok((TOrder.Include('tags').Find(1).Tags.Count = 2) and (TProduct.Include('tags').Find('SKU-1').Tags.Count = 1) and (TOrder.WhereHas('tags', TTag.Where('name', 'other')).Count = 1), 'morphToMany');
  P.Related<TTag>('tags').Sync([2]); Ok((P.Related<TTag>('tags').Count = 1) and (Pr.Related<TTag>('tags').Count = 1), 'polymorphic sync leaves the other type alone');
  Db.Table('r_images').Insert(['url', 'z', 'imageable_type', 'nothing', 'imageable_id', '1']); B := False; try TImage.Include('imageable').Get; except on EModel do B := True; end; Ok(B, 'unknown type raises');
end;

procedure Writing;
var C, D: TCustomer; P: TOrder; L: TCollection<TOrder>; B: Boolean; N: Int64;
begin
  C := TCustomer.Find(16); Ok(C.OrdersQuery.Count = 0, 'relation query');
  P := TOrder.Make(['total', 5]); C.OrdersQuery.Save(P); Ok((P.CustomerId = 16) and P.Exists, 'save'); C.OrdersQuery.SaveMany([TOrder.Make(['total', 6]), TOrder.Make(['total', 7])]);
  L := C.OrdersQuery.Where('total', '>', 5).OrderByDesc('id').Get; Ok((L.Count = 2) and (L[0].Total = 7), 'saveMany and chained relation');
  P := C.OrdersQuery.FirstOrCreate(['total', 8], ['paid', True]); Ok(P.WasRecentlyCreated and (P.CustomerId = 16) and P.Paid and not C.OrdersQuery.FirstOrCreate(['total', 8]).WasRecentlyCreated, 'firstOrCreate through the relation');
  P := C.OrdersQuery.WithAttributes(['paid', True]).New(['total', 9]); Ok(P.Paid and (C.OrdersQuery.WithAttributes(['paid', True]).Count = 2), 'withAttributes');
  Ok((C.OrdersQuery.Where('total', 9).Update(['total', 90]) = 1) and (C.OrdersQuery.SumMoney('total') = 5 + 6 + 7 + 8 + 90) and (TOrder.Find(1).Total = 10), 'update through the relation does not reach the others');
  Ok((C.OrdersQuery.Delete = 5) and (C.OrdersQuery.Count = 0) and (C.OrdersQuery.WithTrashed.Count = 5) and (C.OrdersQuery.Restore = 5), 'delete and restore through the relation');
  D := TCustomer.Find(17); P := C.OrdersQuery.First; P.CustomerQuery.Associate(D); Ok((P.CustomerId = 17) and (P.Customer = D) and P.IsDirty('customer_id'), 'associate'); P.Save; Ok((D.OrdersQuery.Count = 1) and (P.CustomerQuery.First.Id = 17), 'and the owner query');
  Db.Execute('update r_customers set updated_at = ''2020-01-01'''); P.Total := 1; P.Save; Ok((D.Fresh.UpdatedAt > Now - 1) and (C.Fresh.UpdatedAt < Now - 1), 'touches');
  P.Dissociate('customer'); P.Save; Ok(P.Fresh.IsNull('customer_id'), 'dissociate');
  C := TCustomer.Include('orders.items').Find(1); C.Name := 'Push'; C.Orders[0].Total := 11; C.Orders[0].Items[0].Qty := 99; C.Push;
  Ok((TCustomer.Find(1).Name = 'Push') and (TOrder.Find(C.Orders[0].Id).Total = 11) and (TItem.Find(C.Orders[0].Items[0].Id).Qty = 99), 'push');
  B := False; try TCustomer.Make(['name', 'x']).OrdersQuery.New(['total', 1]); except on EModel do B := True; end; Ok(B, 'creating through an unsaved parent raises'); Ok(TCustomer.Make(['name', 'x']).OrdersQuery.Get.Count = 0, 'unsaved parent does not return the orphans');
  Ok((C.ResolveChildRouteBinding('orders', '1', '') <> nil) and (C.ResolveChildRouteBinding('order', '5', '') = nil) and (C.ResolveChildRouteBinding('order', '2', '') <> nil), 'nested route only finds what belongs to the parent');
  N := TOrder.Count; TCustomer.Find(1).Related<TRole>('roles').Detach; Ok(TOrder.Count = N, 'detach only touches the pivot');
end;

procedure TRobot.Execute;
var I: Integer; C: TCustomer;
begin
  try
    for I := 1 to 60 do
    begin
      BeginScope;
      try
        C := TCustomer.Include('orders.items.product').Include(['roles', 'country', 'last_order', 'image']).WithCount('orders').FindOrFail(1 + I mod 15);
        if (C.OrdersCount < 1) or (C.Orders[0].Items[0].Product = nil) or (C.LastOrder = nil) then raise Exception.Create('missing relation');
        if Pos('last_order', C.ToJson) = 0 then raise Exception.Create('json');
      finally EndScope; end;
    end;
  except on E: Exception do Error := E.ClassName + ': ' + E.Message; end;
  ReleaseThreadScope;
end;

var
  Cfg: TDbConfig; I: Integer; R: array[0..7] of TRobot; N: Integer; First: string;
begin
  SetMultiByteConversionCodePage(CP_UTF8);
  Db.ConfigureFromEnv; Cfg := Db.Config; Cfg.MaxConns := 4; Cfg.PoolTimeoutMs := 5000; Db.Configure(Cfg);
  MorphMap('order', TOrder); MorphMap('product', TProduct); MorphMap('customer', TCustomer);
  BeginScope;
  Tables; Db.Listen(Account);
  Data; Load; Existence; SameTable; Many; Polymorphic; Writing;
  TCustomer.Find(1).RolesQuery.Attach([1, 2]);
  Alone := False;
  for I := 0 to 7 do begin R[I] := TRobot.Create(True); R[I].Start; end;
  N := 0; First := ''; for I := 0 to 7 do begin R[I].WaitFor; if R[I].Error <> '' then begin Inc(N); First := R[I].Error; end; R[I].Free; end;
  Ok(N = 0, 'relations in 8 threads', First);
  EndScope;
  ReleaseThreadScope;
  WriteLn(Failures, ' failure(s)');
  if Failures > 0 then Halt(1);
end.
