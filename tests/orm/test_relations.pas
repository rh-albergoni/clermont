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
  protected class procedure Configure(Model: TModelInfo); override;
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
  protected class procedure Configure(Model: TModelInfo); override;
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
  protected class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property CustomerId: Int64 read FCustomerId write FCustomerId;
    property Bio: string read FBio write FBio;
    property Customer: TCustomer read FCustomer;
  end;

  TOrder = class(TModel<TOrder>)
  private FId, FCustomerId: Int64; FTotal: Currency; FPaid: Boolean; FDeletedAt: TDateTime; FCustomer: TCustomer; FItems: TCollection<TItem>; FImages: TCollection<TImage>; FTags: TCollection<TTag>;
  protected class procedure Configure(Model: TModelInfo); override;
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
  protected class procedure Configure(Model: TModelInfo); override;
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
  protected class procedure Configure(Model: TModelInfo); override;
  published
    property Sku: string read FSku write FSku;
    property Name: string read FName write FName;
    property Items: TCollection<TItem> read FItems;
    property Images: TCollection<TImage> read FImages;
    property Tags: TCollection<TTag> read FTags;
  end;

  TRole = class(TModel<TRole>)
  private FId: Int64; FName: string; FCustomers: TCollection<TCustomer>;
  protected class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Customers: TCollection<TCustomer> read FCustomers;
  end;

  { polymorphic owner: text id, to hold both integers and skus }
  TImage = class(TModel<TImage>)
  private FId: Int64; FUrl, FImageableType, FImageableId: string; FImageable: TModelBase;
  protected class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Url: string read FUrl write FUrl;
    property ImageableType: string read FImageableType write FImageableType;
    property ImageableId: string read FImageableId write FImageableId;
    property Imageable: TModelBase read FImageable;
  end;

  TTag = class(TModel<TTag>)
  private FId: Int64; FName: string; FOrders: TCollection<TOrder>; FProducts: TCollection<TProduct>;
  protected class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Orders: TCollection<TOrder> read FOrders;
    property Products: TCollection<TProduct> read FProducts;
  end;

  { relation to the same table }
  TPerson = class(TModel<TPerson>)
  private FId, FParentId: Int64; FName: string; FParent: TPerson; FChildren, FFriends: TCollection<TPerson>;
  protected class procedure Configure(Model: TModelInfo); override;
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
  protected class procedure Configure(Model: TModelInfo); override;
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

procedure Ok(Condition: Boolean; const Name: string; const Extra: string = '');
begin
  if Condition then WriteLn('ok    ', Name)
  else begin WriteLn('FAILURE ', Name, '  ', Extra); Inc(Failures); end;
end;
procedure Account(const QueryExecuted: TQueryExecuted); begin { global string: single thread only }
  if Alone then begin Inc(Queries); Last := QueryExecuted.ToRawSql; end; end;

class procedure TCountry.Configure(Model: TModelInfo);
begin
  Model.Table('r_countries'); Model.Unguarded; Model.HasMany('Customers', TCustomer); Model.HasManyThrough('Orders', TOrder, TCustomer); Model.HasOneThrough('Profile', TProfile, TCustomer);
end;
class procedure TCustomer.Configure(Model: TModelInfo);
begin
  Model.Table('r_customers'); Model.Unguarded; Model.Aggregate('OrdersCount');
  Model.HasMany('Orders', TOrder).Chaperone;
  Model.HasOne('LastOrder', TOrder).LatestOfMany; Model.HasOne('LargestOrder', TOrder).OfMany('total', 'max').Where('paid', True);
  Model.HasOne('Profile', TProfile).WithDefault(['bio', 'no bio']);
  Model.BelongsTo('Country', TCountry);
  Model.BelongsToMany('Roles', TRole).Table('r_customer_role').WithPivot(['active', 'level']).WithTimestamps.PivotAs('link').OrderBy('name');
  Model.MorphOne('Image', TImage, 'imageable');
end;
class procedure TProfile.Configure(Model: TModelInfo); begin Model.Table('r_profiles'); Model.Unguarded; end;
class procedure TOrder.Configure(Model: TModelInfo);
begin
  Model.Table('r_orders'); Model.Unguarded; Model.SoftDeletes; Model.Touches(['customer']); Model.MorphMany('Images', TImage, 'imageable');
  Model.MorphToMany('Tags', TTag, 'taggable').Table('r_taggables');
end;
class procedure TItem.Configure(Model: TModelInfo); begin Model.Table('r_items'); Model.Unguarded; Model.BelongsTo('Product', TProduct).ForeignKey('product_sku'); end;
class procedure TProduct.Configure(Model: TModelInfo);
begin
  Model.Table('r_products'); Model.Unguarded; Model.PrimaryKey('Sku'); Model.HasMany('Items', TItem).ForeignKey('product_sku'); Model.MorphMany('Images', TImage, 'imageable');
  Model.MorphToMany('Tags', TTag, 'taggable').Table('r_taggables');
end;
class procedure TRole.Configure(Model: TModelInfo); begin Model.Table('r_roles'); Model.Unguarded; Model.BelongsToMany('Customers', TCustomer).Table('r_customer_role'); end;
class procedure TImage.Configure(Model: TModelInfo); begin Model.Table('r_images'); Model.Unguarded; end;
class procedure TTag.Configure(Model: TModelInfo);
begin
  Model.Table('r_tags'); Model.Unguarded; Model.MorphedByMany('Orders', TOrder, 'taggable').Table('r_taggables'); Model.MorphedByMany('Products', TProduct, 'taggable').Table('r_taggables');
end;
class procedure TPerson.Configure(Model: TModelInfo);
begin
  Model.Table('r_people'); Model.Unguarded; Model.HasMany('Children', TPerson).ForeignKey('parent_id'); Model.BelongsToMany('Friends', TPerson).Table('r_friends').ForeignKey('person_id').RelatedPivotKey('friend_id');
end;
class procedure TLoose.Configure(Model: TModelInfo); begin Model.Table('r_orders'); Model.BelongsTo('Customer', TCustomer); Model.HasMany('Items', TItem).ForeignKey('order_id'); end;
function TCustomer.OrdersQuery: TQuery<TOrder>; begin Result := Related<TOrder>('orders'); end;
function TCustomer.RolesQuery: TQuery<TRole>; begin Result := Related<TRole>('roles'); end;
function TCustomer.GetOrdersLazy: TCollection<TOrder>; begin Result := TCollection<TOrder>(GetRelation('orders')); end;
function TOrder.CustomerQuery: TQuery<TCustomer>; begin Result := Related<TCustomer>('customer'); end;

procedure Tables;
var Item: string;
begin
  for Item in string('DROP TABLE IF EXISTS r_countries, r_customers, r_profiles, r_orders, r_items, r_products, r_roles, r_customer_role, r_images, r_tags, r_taggables, r_people, r_friends;' +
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
    'CREATE TABLE r_friends (person_id bigint, friend_id bigint)').Split([';']) do Db.Statement(Item);
end;

procedure Data;
var Customer: TCustomer; Order: TOrder; I, J: Integer;
begin
  TCountry.New(['name', 'Brazil']); TCountry.New(['name', 'Chile']);
  for I := 1 to 3 do TProduct.New(['sku', 'SKU-' + IntToStr(I), 'name', 'Product ' + IntToStr(I)]);
  for I := 1 to 20 do
  begin
    Customer := TCustomer.New(['name', 'C' + IntToStr(I), 'country_id', 1 + Ord(I > 10), 'active', Odd(I)]);
    if I <= 15 then for J := 1 to 4 do
    begin
      Order := Customer.OrdersQuery.New(['total', J * 10, 'paid', J < 4]);
      Order.Related<TItem>('items').NewMany([['product_sku', 'SKU-' + IntToStr(1 + J mod 3), 'qty', J], ['product_sku', 'SKU-1', 'qty', 1]]);
    end;
  end;
  TProfile.New(['customer_id', 1, 'bio', 'hi']); TProfile.New(['customer_id', 12, 'bio', 'hola']);
end;

procedure Load;
var Customers, L2: TCollection<TCustomer>; LP: TCollection<TOrder>; Index: Integer; Json: TJson; Flag: Boolean; Customer: TCustomer; Text: string; Items: TCollection<TLoose>; PG: TPage<TCustomer>;
begin
  Index := Queries; Customers := TCustomer.OrderBy('id').Include('orders.items.product').Include(['profile', 'country']).Get;
  Ok(Queries - Index = 6, 'nested include without N+1 (6 queries)', IntToStr(Queries - Index));
  Ok((Customers.Count = 20) and (Customers[0].Orders.Count = 4) and (Customers[0].Orders[1].Items.Count = 2) and (Customers[0].Orders[0].Items[0].Product.Name = 'Product 2') and (Customers[19].Orders.Count = 0) and (Customers[0].Profile.Bio = 'hi') and (Customers[11].Country.Name = 'Chile'), 'hasMany, nested, text key, hasOne and belongsTo');
  Ok((Customers[1].Profile <> nil) and not Customers[1].Profile.Exists and (Customers[1].Profile.Bio = 'no bio'), 'withDefault', Customers[1].ToJson);
  Ok((Customers[0].Orders[0].Customer = Customers[0]) and (Customers[0].Country = Customers[1].Country), 'chaperone and shared owner');
  Json := ParseJson(Customers.ToJson); Ok((Json[0].Find('orders')[0].Find('items')[0].Find('product').Find('sku').AsString = 'SKU-2') and (Json[0].Find('country').Find('name').AsString = 'Brazil') and (Json[0].Find('last_order') = nil), 'JSON with loaded relations');
  LP := TOrder.Include('customer').Get; Ok((LP.Count = 60) and (LP[59].Customer.Id = 15) and (LP[0].Customer = LP[1].Customer), 'belongsTo');
  Index := Queries; Customers := TCustomer.WhereIn('id', [1, 2]).Include('orders', TOrder.Where('total', '>', 10).OrWhere('total', 1).OrderByDesc('total')).Get;
  Ok((Queries - Index = 2) and (Customers[0].Orders.Count = 3) and (Customers[0].Orders[0].Total = 40) and (Customers[1].Orders.Count = 3), 'include with a constraint, OR and order', Last);
  Customers := TCustomer.WhereIn('id', [1, 2, 20]).Include('orders', TOrder.OrderByDesc('total').Limit(2)).Get; Ok((Customers[0].Orders.Count = 2) and (Customers[1].Orders.Count = 2) and (Customers[1].Orders[0].Total = 40) and (Customers[2].Orders.Count = 0), 'limit per parent');
  Customers := TCustomer.WhereIn('id', [1, 2]).Include('orders', TOrder.OrderBy('id').Offset(3)).Get; Ok((Customers[0].Orders.Count = 1) and (Customers[1].Orders[0].Total = 40), 'offset per parent');
  Customers := TCustomer.Where('id', 1).Include('orders:id,total').Get; Ok(Pos('"orders":[{"id":1,"total":10,"customer_id":1', StringReplace(Customers.ToJson, '"customer_id":1,"total":10', '"total":10,"customer_id":1', [])) > 0, 'include with columns', Customers.ToJson);
  Customers := TCustomer.Where('id', 1).Include('orders.items').Include('orders', TOrder.Where('total', 20)).Get; Ok((Customers[0].Orders.Count = 1) and (Customers[0].Orders[0].Items.Count = 2), 'constraint on the parent and nested together');

  Customers := TCustomer.OrderBy('id').Include(['lastOrder', 'largest_order']).Get; Ok((Customers[0].LastOrder.Total = 40) and (Customers[0].LargestOrder.Total = 30) and (Customers[14].LastOrder.Id = 60) and (Customers[19].LastOrder = nil), 'latestOfMany and ofMany with a filter');
  Ok((TCustomer.WhereHas('last_order', TOrder.Where('total', 40)).Count = 15) and (TCustomer.WhereHas('last_order', TOrder.Where('total', 10)).Count = 0), 'has on one-of-many looks only at the chosen row');

  Customer := TCustomer.Find(1); Ok(not Customer.RelationLoaded('orders') and (Customer.Orders = nil) and (Customer.OrdersLazy.Count = 4) and Customer.RelationLoaded('orders') and (Customer.Orders.Count = 4), 'lazy loading through the getter');
  Index := Queries; Customer.LoadMissing('orders.items'); Ok((Queries - Index = 1) and (Customer.Orders[0].Items.Count = 2), 'loadMissing only fetches what is missing', IntToStr(Queries - Index));
  Customer.Load('orders', TOrder.Where('total', 10)); Ok(Customer.Orders.Count = 1, 'load with a constraint reloads');
  TCustomer.PreventLazyLoading; Customers := TCustomer.Limit(2).Get; Flag := False; try Customers[0].OrdersLazy; except on ELazyLoading do Flag := True; end; Ok(Flag and (TCustomer.First.OrdersLazy.Count = 4), 'preventLazyLoading only on lists'); TCustomer.PreventLazyLoading(False);
  Customers := TCustomer.Limit(3).Get.Load(['orders', 'country']); Ok((Customers[2].Orders.Count = 4) and (Customers[2].Country.Name = 'Brazil'), 'load on the collection');
  Flag := False; try TCustomer.Include('doesnotexist').Get; except on E: EModel do Flag := True; end; Ok(Flag, 'missing relation raises');
  PG := TCustomer.Include('orders').Paginate(5, 2); Ok((PG.Items[0].Orders.Count = 4) and (PG.Total = 20), 'include with paginate');
  Index := 0; for Customer in TCustomer.Include('orders').Lazy(7) do Inc(Index, Customer.Orders.Count); Ok(Index = 60, 'include with lazy');
  Items := TLoose.Include(['customer', 'items']).Limit(2).Get; Ok((Items[0].Customer is TCustomer) and (TCustomer(Items[0].Customer).Name = 'C1') and (Items[0].Items.Count = 2) and (Items[0].Items.ItemClass = TItem), 'loosely typed relation (separate units)');
  TCustomer.Find(3).Update(['country_id', nil]); L2 := TCustomer.WhereIn('id', [2, 3]).Include('country').Get; Ok((L2[1].Country = nil) and (L2[0].Country <> nil) and (Pos('"country":null', L2[1].ToJson) > 0), 'null belongsTo'); TCustomer.Find(3).Update(['country_id', 1]);
  Text := TCountry.Include(['orders', 'profile']).OrderBy('id').Get.ToJson; Json := ParseJson(Text);
  Ok((Json[0].Find('orders').Count = 40) and (Json[1].Find('orders').Count = 20) and (Json[1].Find('profile').Find('bio').AsString = 'hola') and (Pos('fw_through', Text) = 0), 'hasManyThrough and hasOneThrough');
  Ok((TCountry.Find(2).Related<TOrder>('orders').Where('total', 40).Count = 5) and (TCountry.WhereHas('orders', TOrder.Where('customer_id', 1)).Count = 1), 'through as a query and in whereHas');
end;

procedure Existence;
var Customers: TCollection<TCustomer>; Customer: TCustomer; Index: Integer; Flag: Boolean;
begin
  Ok((TCustomer.Has('orders').Count = 15) and (TCustomer.DoesntHave('orders').Count = 5) and (TCustomer.Has('orders', '>=', 4).Count = 15) and (TCustomer.Has('orders', '>', 4).Count = 0) and (TCustomer.Has('orders', '=', 0).Count = 5), 'has and count');
  Ok((TCustomer.WhereHas('orders', TOrder.Where('id', 1).OrWhere('id', 60)).Count = 2) and (TCustomer.WhereDoesntHave('orders', TOrder.Where('id', 1)).Count = 19), 'whereHas with an OR inside does not leak', TCustomer.WhereHas('orders', TOrder.Where('id', 1).OrWhere('id', 60)).ToRawSql);
  Ok((TCustomer.WhereHas('orders.items', TItem.Where('product_sku', 'SKU-3')).Count = 15) and (TCustomer.WhereHas('orders.items.product', TProduct.Where('name', 'nothing')).Count = 0) and (TCustomer.DoesntHave('orders.items').Count = 5), 'nested has');
  Ok((TCustomer.Where('id', 20).OrWhereHas('orders', TOrder.Where('id', 1)).Count = 2) and (TCustomer.WhereHas('orders', TOrder.Where('paid', True), '=', 3).Count = 15), 'orWhereHas and whereHas with a count');
  Ok((TOrder.WhereRelation('customer', 'name', 'C2').Count = 4) and (TOrder.WhereRelation('customer.country', 'name', 'like', 'Chi%').Count = 20) and (TCustomer.WhereDoesntHaveRelation('orders', 'id', '=', 1).Count = 19), 'whereRelation');
  Customer := TCustomer.Find(2); Ok((TOrder.WhereBelongsTo(Customer).Count = 4) and (TOrder.WhereBelongsTo(TCustomer.WhereIn('id', [1, 2]).Get).Count = 8) and (TOrder.WhereBelongsTo(Customer, 'customer').Count = 4), 'whereBelongsTo');
  Index := Queries; Customers := TCustomer.WithCount('orders').WithSum('orders', 'total').WithMax('orders', 'total').WithExists('profile').WithCount('orders as paid', TOrder.Where('paid', True)).Where('id', '<=', 16).OrderBy('id').Get;
  Ok((Queries - Index = 1) and (Customers[0].OrdersCount = 4) and (Customers[0].GetAttribute('orders_sum_total').AsMoney = 100) and (Customers[0].GetAttribute('paid').AsInt = 3) and Customers[0].GetAttribute('profile_exists').AsBool and (Customers[15].OrdersCount = 0), 'withCount, withSum, withMax and withExists', Last);
  Ok(Pos('"orders_count":4,"orders_sum_total":100,"orders_max_total":40,"profile_exists":true,"paid":3}', Customers[0].ToJson) > 0, 'aggregates in JSON', Customers[0].ToJson);
  Ok(TCustomer.WithCount('orders').WithExists('profile').OrderBy('id').Limit(5).ToJson = TCustomer.WithCount('orders').WithExists('profile').OrderBy('id').Limit(5).Get.ToJson, 'direct ToJson with aggregates');
  Ok(TCustomer.WithCount('orders').OrderByDesc('orders_count').First.OrdersCount = 4, 'sort by aggregate');
  Ok(Pos('orders_count', TCustomer.First.ToJson) = 0, 'an aggregate you did not request does not show up');
  Ok(TCustomer.Where('id', '>', 10).WithCount('orders', TOrder.Where('total', '>', 10)).Where('id', '<', 13).Get[0].OrdersCount = 3, 'select parameters come before the where ones');
  Customer := TCustomer.Find(1); Customer.LoadCount('orders', TOrder.Where('total', 10)).LoadSum('orders', 'total').LoadExists('profile'); Ok((Customer.OrdersCount = 1) and (Customer.GetAttribute('orders_sum_total').AsInt = 100) and Customer.IsClean, 'loadCount, loadSum and loadExists');
  Customers := TCustomer.Limit(3).Get.LoadCount('orders'); Ok(Customers[2].OrdersCount = 4, 'loadCount on the collection');
  Customers := TCustomer.IncludeWhereHas('orders', TOrder.Where('id', 5)).Get; Ok((Customers.Count = 1) and (Customers[0].Orders.Count = 1), 'includeWhereHas');
  Ok(TOrder.Join('r_customers', 'r_orders.customer_id', 'r_customers.id').Where('r_customers.name', 'C2').Where('id', '>', 0).OrderBy('id').Get.Count = 4, 'join: model column comes out qualified');
  Flag := False; try TCustomer.WhereHas('orders', TItem.Where('id', 1)).Get; except on EModel do Flag := True; end; Ok(Flag, 'constraint from another model raises');
end;

procedure SameTable;
var Grandparent, Parent, Grandchild: TPerson; People: TCollection<TPerson>;
begin
  Grandparent := TPerson.New(['name', 'grandparent']); Parent := Grandparent.Related<TPerson>('children').New(['name', 'parent']); Grandchild := Parent.Related<TPerson>('children').New(['name', 'grandchild']);
  Ok(Grandchild.Load('parent.parent').Parent.Parent.Name = 'grandparent', 'parent of the parent');
  Ok((TPerson.Has('children').Count = 2) and (TPerson.Has('children.children').Count = 1) and (TPerson.WhereHas('parent.parent', TPerson.Where('name', 'grandparent')).First.Name = 'grandchild') and (TPerson.WhereHas('children', TPerson.Where('name', 'grandchild')).First.Name = 'parent'), 'has on the same table', TPerson.Has('children.children').ToRawSql);
  Ok(TPerson.WithCount('children').WithCount('children as with_child', TPerson.Has('children')).OrderBy('id').First.GetAttribute('with_child').AsInt = 1, 'withCount on the same table');
  Grandparent.Related<TPerson>('friends').Attach([Parent.Id, Grandchild.Id]); People := TPerson.Include('friends').OrderBy('id').Get;
  Ok((People[0].Friends.Count = 2) and (People[1].Friends.Count = 0) and (TPerson.WhereHas('friends', TPerson.Where('name', 'grandchild')).Count = 1) and (Grandparent.Related<TPerson>('friends').Where('name', 'parent').Count = 1), 'many-to-many with the same table');
end;

procedure Many;
var Customer, C2: TCustomer; SyncResult: TSyncResult; Customers: TCollection<TCustomer>; Role: TRole; Json: TJson; I: Integer; Text: string; Flag: Boolean; Pg: TPage<TRole>;
begin
  for I := 1 to 5 do TRole.New(['name', 'role ' + IntToStr(6 - I)]);
  Customer := TCustomer.Find(1); Customer.RolesQuery.Attach(1); Customer.RolesQuery.Attach([2, PivotRow(3, ['level', 9])], ['active', False]);
  Customers := TCustomer.WhereIn('id', [1, 2]).Include('roles').Get;
  Ok((Customers[0].Roles.Count = 3) and (Customers[1].Roles.Count = 0) and (Customers[0].Roles[0].Id = 3) and (Customers[0].Roles[0].Pivot['level'].AsInt = 9) and not Customers[0].Roles[0].Pivot['active'].AsBool and Customers[0].Roles[2].Pivot['active'].IsNull = False, 'attach with pivot columns and relation order');
  Text := Customers[0].Roles[0].ToJson; Ok((Pos('"link":{"customer_id":1,"role_id":3,"active":0,"level":9,"created_at":"', Text) > 0) and (Pos('Z"', Text) > 0), 'pivot in JSON under another name', Text);
  Ok((Customer.RolesQuery.WherePivot('level', '>', 5).Count = 1) and (Customer.RolesQuery.WherePivotIn('role_id', [1, 2]).Get.Count = 2) and (Customer.RolesQuery.WherePivotNull('level').Count = 2) and (Customer.RolesQuery.OrderByPivotDesc('role_id').Reorder('id').First.Id = 1), 'wherePivot');
  Role := Customer.RolesQuery.Find(3); Ok((Role <> nil) and (Role.Pivot['level'].AsInt = 9) and (Customer.RolesQuery.Find(5) = nil), 'find through the relation');
  Customer.RolesQuery.UpdateExistingPivot(3, ['level', 1]); Ok(Customer.RolesQuery.Find(3).Pivot['level'].AsInt = 1, 'updateExistingPivot');
  Ok((Customer.RolesQuery.Detach(1) = 1) and (Customer.RolesQuery.Count = 2), 'detach');
  SyncResult := Customer.RolesQuery.Sync([3, 4, PivotRow(5, ['level', 5])]); Ok((Length(SyncResult.Attached) = 2) and (Length(SyncResult.Detached) = 1) and (SyncResult.Detached[0].AsInt = 2) and (Customer.RolesQuery.Count = 3), 'sync');
  SyncResult := Customer.RolesQuery.Sync([PivotRow(5, ['level', 7]), 3, 3, 4]); Ok((Length(SyncResult.Attached) = 0) and (Length(SyncResult.Updated) = 1) and (Customer.RolesQuery.Find(5).Pivot['level'].AsInt = 7), 'sync updates the pivot');
  SyncResult := Customer.RolesQuery.SyncWithoutDetaching([1]); Ok((Length(SyncResult.Attached) = 1) and (Customer.RolesQuery.Count = 4), 'syncWithoutDetaching');
  SyncResult := Customer.RolesQuery.Toggle([1, 2]); Ok((Length(SyncResult.Attached) = 1) and (Length(SyncResult.Detached) = 1) and (Customer.RolesQuery.Find(2) <> nil), 'toggle');
  Customer.RolesQuery.Sync(ParseJson('["1", 2]')); Ok((Customer.RolesQuery.Pluck('id')[0].AsInt = 2) and (Customer.RolesQuery.Count = 2), 'sync with ids in JSON');
  C2 := TCustomer.Find(2); Role := C2.RolesQuery.New(['name', 'fresh'], ['level', 3]); Ok(Role.Exists and (C2.RolesQuery.First.Pivot['level'].AsInt = 3) and (Customer.RolesQuery.Count = 2), 'New through the relation saves the pivot');
  C2.RolesQuery.Save(TRole.Find(4), ['level', 8]); Ok(C2.RolesQuery.WithPivotValue('level', 8).Count = 1, 'save through the relation');
  C2.RolesQuery.WithPivotValue('level', 77).Attach(5); Ok(C2.RolesQuery.WherePivot('level', 77).First.Id = 5, 'withPivotValue saves on attach');
  C2.RolesQuery.WherePivot('level', 77).Detach; Ok(C2.RolesQuery.Count = 2, 'detach respects wherePivot');
  Flag := False; try C2.RolesQuery.WherePivotIn('level', [1]).Detach; except on EModel do Flag := True; end; Ok(Flag and (C2.RolesQuery.Count = 2), 'detach with a filter that cannot be repeated is rejected');
  C2.RolesQuery.Sync([]); Ok(C2.RolesQuery.Count = 0, 'empty sync detaches everything');
  Ok((TRole.Find(1).Related<TCustomer>('customers').Count = 1) and (TCustomer.WhereAttachedTo(TRole.Find(2)).First.Id = 1) and (TCustomer.WhereHas('roles', TRole.Where('name', 'role 5')).Count = 1) and (TCustomer.WithCount('roles').First.GetAttribute('roles_count').AsInt = 2), 'inverse side, whereAttachedTo and withCount');
  Pg := Customer.RolesQuery.Paginate(1, 1); Ok((Pg.Total = 2) and (Pg.Items[0].Pivot <> nil), 'paginate through the relation');
  Json := ParseJson(Customer.RolesQuery.ToJson); Ok((Json.Count = 2) and (Json[0].Find('link') <> nil), 'ToJson through the relation');
  Customer := TCustomer.Find(1).Load('roles:id,name'); Ok((Customer.Roles.Count = 2) and (Customer.Roles[0].Pivot <> nil), 'chosen columns in many-to-many');
end;

procedure Polymorphic;
var Order: TOrder; Pr: TProduct; Image: TImage; Images: TCollection<TImage>; Tag: TTag; Count: Integer; Flag: Boolean; Customer: TCustomer;
begin
  Order := TOrder.Find(1); Pr := TProduct.Find('SKU-1'); Customer := TCustomer.Find(1);
  Order.Related<TImage>('images').NewMany([['url', 'p1'], ['url', 'p2']]); Pr.Related<TImage>('images').New(['url', 's1']); Customer.Related<TImage>('image').New(['url', 'c1']);
  Ok((Db.Table('r_images').OrderBy('id').Pluck('imageable_type')[0].AsText = 'order') and (Order.GetMorphClass = 'order'), 'type saved with the morphMap alias');
  Count := Queries; Images := TImage.Include('imageable').OrderBy('id').Get;
  Ok((Queries - Count = 4) and (Images[0].Imageable is TOrder) and (Images[2].Imageable is TProduct) and (TProduct(Images[2].Imageable).Sku = 'SKU-1') and (TCustomer(Images[3].Imageable).Name = 'C1') and (Images[0].Imageable = Images[1].Imageable), 'morphTo: one query per type, integer and text keys', IntToStr(Queries - Count));
  Images := TImage.Include('imageable.items').OrderBy('id').Get; Ok((TOrder(Images[0].Imageable).Items.Count = 2) and (TProduct(Images[2].Imageable).Items.Count > 5), 'nested below morphTo');
  Ok((TOrder.Include('images').Find(1).Images.Count = 2) and (TCustomer.Include('image').Find(1).Image.Url = 'c1') and (TOrder.Has('images').Count = 1) and (TOrder.WithCount('images').Find(1).GetAttribute('images_count').AsInt = 2), 'morphMany, morphOne, has and withCount');
  Ok((TImage.WhereHasMorph('imageable', [TOrder, TProduct]).Count = 3) and (TImage.WhereHasMorph('imageable', [TProduct], TProduct.Where('name', 'Product 1')).Count = 1) and (TImage.WhereDoesntHaveMorph('imageable', [TProduct], TProduct.Where('name', 'Product 1')).Count = 0), 'whereHasMorph');
  Ok((TImage.WhereMorphedTo('imageable', Order).Count = 2) and (TImage.WhereMorphedTo('imageable', Order).OrWhereMorphedTo('imageable', Customer).Count = 3) and (TImage.WhereNotMorphedTo('imageable', Order).Count = 2), 'whereMorphedTo');
  Image := TImage.Make(['url', 'x']); Image.Associate('imageable', Pr); Image.Save; Ok((Image.Fresh.ImageableId = 'SKU-1') and (Image.Fresh.ImageableType = 'product'), 'associate on morphTo'); Image.Dissociate('imageable'); Image.Save; Ok(Image.Fresh.IsNull('imageable_id'), 'dissociate on morphTo');
  Tag := TTag.New(['name', 'urgent']); TTag.New(['name', 'other']);
  Order.Related<TTag>('tags').Attach([1, 2]); Pr.Related<TTag>('tags').Attach(1); Tag.Related<TOrder>('orders').Attach(7);
  Tag := TTag.Include(['orders', 'products']).Find(1); Ok((Tag.Orders.Count = 2) and (Tag.Orders[1].Id = 7) and (Tag.Products.Count = 1) and (Tag.Products[0].Sku = 'SKU-1'), 'morphedByMany');
  Ok((TOrder.Include('tags').Find(1).Tags.Count = 2) and (TProduct.Include('tags').Find('SKU-1').Tags.Count = 1) and (TOrder.WhereHas('tags', TTag.Where('name', 'other')).Count = 1), 'morphToMany');
  Order.Related<TTag>('tags').Sync([2]); Ok((Order.Related<TTag>('tags').Count = 1) and (Pr.Related<TTag>('tags').Count = 1), 'polymorphic sync leaves the other type alone');
  Db.Table('r_images').Insert(['url', 'z', 'imageable_type', 'nothing', 'imageable_id', '1']); Flag := False; try TImage.Include('imageable').Get; except on EModel do Flag := True; end; Ok(Flag, 'unknown type raises');
end;

procedure Writing;
var Customer, CurrentCustomer: TCustomer; Order: TOrder; Orders: TCollection<TOrder>; Flag: Boolean; Count: Int64;
begin
  Customer := TCustomer.Find(16); Ok(Customer.OrdersQuery.Count = 0, 'relation query');
  Order := TOrder.Make(['total', 5]); Customer.OrdersQuery.Save(Order); Ok((Order.CustomerId = 16) and Order.Exists, 'save'); Customer.OrdersQuery.SaveMany([TOrder.Make(['total', 6]), TOrder.Make(['total', 7])]);
  Orders := Customer.OrdersQuery.Where('total', '>', 5).OrderByDesc('id').Get; Ok((Orders.Count = 2) and (Orders[0].Total = 7), 'saveMany and chained relation');
  Order := Customer.OrdersQuery.FirstOrCreate(['total', 8], ['paid', True]); Ok(Order.WasRecentlyCreated and (Order.CustomerId = 16) and Order.Paid and not Customer.OrdersQuery.FirstOrCreate(['total', 8]).WasRecentlyCreated, 'firstOrCreate through the relation');
  Order := Customer.OrdersQuery.WithAttributes(['paid', True]).New(['total', 9]); Ok(Order.Paid and (Customer.OrdersQuery.WithAttributes(['paid', True]).Count = 2), 'withAttributes');
  Ok((Customer.OrdersQuery.Where('total', 9).Update(['total', 90]) = 1) and (Customer.OrdersQuery.SumMoney('total') = 5 + 6 + 7 + 8 + 90) and (TOrder.Find(1).Total = 10), 'update through the relation does not reach the others');
  Ok((Customer.OrdersQuery.Delete = 5) and (Customer.OrdersQuery.Count = 0) and (Customer.OrdersQuery.WithTrashed.Count = 5) and (Customer.OrdersQuery.Restore = 5), 'delete and restore through the relation');
  CurrentCustomer := TCustomer.Find(17); Order := Customer.OrdersQuery.First; Order.CustomerQuery.Associate(CurrentCustomer); Ok((Order.CustomerId = 17) and (Order.Customer = CurrentCustomer) and Order.IsDirty('customer_id'), 'associate'); Order.Save; Ok((CurrentCustomer.OrdersQuery.Count = 1) and (Order.CustomerQuery.First.Id = 17), 'and the owner query');
  Db.Execute('update r_customers set updated_at = ''2020-01-01'''); Order.Total := 1; Order.Save; Ok((CurrentCustomer.Fresh.UpdatedAt > Now - 1) and (Customer.Fresh.UpdatedAt < Now - 1), 'touches');
  Order.Dissociate('customer'); Order.Save; Ok(Order.Fresh.IsNull('customer_id'), 'dissociate');
  Customer := TCustomer.Include('orders.items').Find(1); Customer.Name := 'Push'; Customer.Orders[0].Total := 11; Customer.Orders[0].Items[0].Qty := 99; Customer.Push;
  Ok((TCustomer.Find(1).Name = 'Push') and (TOrder.Find(Customer.Orders[0].Id).Total = 11) and (TItem.Find(Customer.Orders[0].Items[0].Id).Qty = 99), 'push');
  Flag := False; try TCustomer.Make(['name', 'x']).OrdersQuery.New(['total', 1]); except on EModel do Flag := True; end; Ok(Flag, 'creating through an unsaved parent raises'); Ok(TCustomer.Make(['name', 'x']).OrdersQuery.Get.Count = 0, 'unsaved parent does not return the orphans');
  Ok((Customer.ResolveChildRouteBinding('orders', '1', '') <> nil) and (Customer.ResolveChildRouteBinding('order', '5', '') = nil) and (Customer.ResolveChildRouteBinding('order', '2', '') <> nil), 'nested route only finds what belongs to the parent');
  Count := TOrder.Count; TCustomer.Find(1).Related<TRole>('roles').Detach; Ok(TOrder.Count = Count, 'detach only touches the pivot');
end;

procedure TRobot.Execute;
var I: Integer; Customer: TCustomer;
begin
  try
    for I := 1 to 60 do
    begin
      BeginScope;
      try
        Customer := TCustomer.Include('orders.items.product').Include(['roles', 'country', 'last_order', 'image']).WithCount('orders').FindOrFail(1 + I mod 15);
        if (Customer.OrdersCount < 1) or (Customer.Orders[0].Items[0].Product = nil) or (Customer.LastOrder = nil) then raise Exception.Create('missing relation');
        if Pos('last_order', Customer.ToJson) = 0 then raise Exception.Create('json');
      finally EndScope; end;
    end;
  except on E: Exception do Error := E.ClassName + ': ' + E.Message; end;
  ReleaseThreadScope;
end;

var
  Cfg: TDbConfig; I: Integer; Robots: array[0..7] of TRobot; Number: Integer; First: string;
begin
  SetMultiByteConversionCodePage(CP_UTF8);
  Db.ConfigureFromEnv; Cfg := Db.Config; Cfg.MaxConns := 4; Cfg.PoolTimeoutMs := 5000; Db.Configure(Cfg);
  MorphMap('order', TOrder); MorphMap('product', TProduct); MorphMap('customer', TCustomer);
  BeginScope;
  Tables; Db.Listen(Account);
  Data; Load; Existence; SameTable; Many; Polymorphic; Writing;
  TCustomer.Find(1).RolesQuery.Attach([1, 2]);
  Alone := False;
  for I := 0 to 7 do begin Robots[I] := TRobot.Create(True); Robots[I].Start; end;
  Number := 0; First := ''; for I := 0 to 7 do begin Robots[I].WaitFor; if Robots[I].Error <> '' then begin Inc(Number); First := Robots[I].Error; end; Robots[I].Free; end;
  Ok(Number = 0, 'relations in 8 threads', First);
  EndScope;
  ReleaseThreadScope;
  WriteLn(Failures, ' failure(s)');
  if Failures > 0 then Halt(1);
end.
