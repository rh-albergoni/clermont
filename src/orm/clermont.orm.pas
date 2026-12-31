{ ORM: typed models.

    TCustomer = class;
    TCustomer = class(TModel<TCustomer>)
    protected
      class procedure Configure(Model: TModelInfo); override;
    published
      property Id: Int64 read FId write FId;
      property Name: string read FName write FName;
      property Orders: TCollection<TOrder> read FOrders;
    end;

    TCustomer.Where('active', True).OrderBy('name').Include('orders').Get

  Conventions (change them in Configure): table = plural of the class name (TUserPost -> user_posts), key = id,
  columns in snake_case, created_at/updated_at if the properties exist.
  A writable published property = column; read-only = accessor (goes into the JSON through Appends);
  of a model or collection type = relation. }
unit Clermont.Orm;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}{$macro on}

interface

uses
  SysUtils, TypInfo, Clermont.Scope, Clermont.Nullable, Clermont.Json, Clermont.Contracts, Clermont.Db, Clermont.Db.Driver, Clermont.Query, Clermont.Pagination;

type
  { for scopes with arguments, so you do not need Clermont.Db.Driver in the uses }
  TDbValue = Clermont.Db.Driver.TDbValue;

  EModel = class(Exception);
  { becomes a 404 }
  EModelNotFound = class(ERecordNotFound);
  EMassAssignment = class(EModel);
  ELazyLoading = class(EModel);
  { value that does not fit the field type; becomes a 422 }
  EAttribute = class(EHttp);
  { use CancelEvent inside Creating, Saving, Deleting... }
  EModelCancelled = class(EModel);

  TModelBase = class;
  TModelClass = class of TModelBase;
  TModelInfo = class;
  TModelQuery = class;
  TModelCollection = class;
  TModelCollectionClass = class of TModelCollection;
  TPivot = class;
  TModelMap = class;

  TModelEvent = (evRetrieved, evCreating, evCreated, evUpdating, evUpdated, evSaving, evSaved, evDeleting, evDeleted,
    evTrashed, evForceDeleting, evForceDeleted, evRestoring, evRestored, evReplicating);

  { Groups the listeners of a model. A single instance, shared by all threads: do not keep state in it }
  TObserverBase = class
  public
    constructor Create; virtual;
    { True = the "-ed" events wait for the transaction to commit }
    function AfterCommit: Boolean; virtual;
    procedure Handle(Event: TModelEvent; Model: TModelBase); virtual; abstract;
  end;
  TObserverClass = class of TObserverBase;

  TPropKind = (pkInt32, pkInt64, pkBool, pkText, pkDouble, pkMoney, pkDate, pkDateTime, pkEnum, pkJson,
    pkAnyInt, pkAnyFloat);
  TCastKind = (ckNone, ckHashed, ckEncrypted, ckDecimal, ckFormat);

  TModelProp = record
    Name, Col, Quoted, Prefix: string; { Prefix = "name": }
    Info: PPropInfo;                   { nil for TNullable }
    Kind: TPropKind;
    Cast: TCastKind;
    CastArg: string;
    Decimals: Integer;
    Direct, IsForeign, Hidden, Fillable: Boolean;
    { filled by WithCount and friends, with no column in the table }
    IsExtra: Boolean;
    IsNullable: Boolean;
    HasOffset: PtrUInt;
    Offset: PtrUInt;
    Size: Integer;
    Names: TStringArray;               { of the enum }
  end;
  PModelProp = ^TModelProp;

  TAccessor = record
    Name, Prefix: string;
    Info: PPropInfo;
    Append, Hidden: Boolean;
  end;

  TRelationKind = (rkHasOne, rkHasMany, rkBelongsTo, rkBelongsToMany, rkHasOneThrough, rkHasManyThrough,
    rkMorphOne, rkMorphMany, rkMorphTo, rkMorphToMany, rkMorphedByMany);

  TRelationRule = record
    Col, Op: string;
    Value: TDbValue;
    Pivot: Boolean;
  end;

  { Definition of a relation. The methods can be chained inside Configure:
      Model.BelongsToMany('Roles', TRole).WithPivot(['active']).WithTimestamps }
  TRelationDef = class
  private
    FOwner: TModelInfo;
    FIndex, FReady: Integer;
    FName, FSnake, FPrefix: string;
    FKind: TRelationKind;
    FOffset: PtrInt; { model field; -1 = stored separately }
    FListClass: TModelCollectionClass;
    FTarget, FThrough: TModelClass;
    FTargetInfo, FThroughInfo: TModelInfo;
    FForeignKey, FLocalKey, FSecondKey, FSecondLocalKey: string;
    FTable, FRelatedKey, FMorphName, FMorphType, FMorphId: string;
    FPivotName: string;
    FPivotCols: TStringArray;
    FPivotTimestamps, FHidden: Boolean;
    FRules: array of TRelationRule;
    FOrders: array of TOrderCol;
    FOfMany: string;
    FOfManyDesc, FOfManySet, FAuto: Boolean;
    FDefault, FChaperone, FWithTrashed: Boolean;
    FDefaultPairs: TDbValues;
    { computed on first use }
    FParentProp, FTypeProp, FChildProp: Integer;
    FMorphValue, FQTable: string;
    procedure Resolve;
    procedure Fail(const Msg: string);
    function Many: Boolean;
    function HasPivot: Boolean;
    function PivotCol(const Col: string): string;
  public
    { foreign key column. In many-to-many: the one that points to this model }
    function ForeignKey(const Col: string): TRelationDef;
    { key on this side (default: the primary key). In BelongsTo: the owner key }
    function LocalKey(const Col: string): TRelationDef;
    { many-to-many: pivot table and the column that points to the other model }
    function Table(const Name: string): TRelationDef;
    function RelatedPivotKey(const Col: string): TRelationDef;
    function WithPivot(const Cols: array of string): TRelationDef;
    { created_at and updated_at in the pivot table }
    function WithTimestamps: TRelationDef;
    { name in the JSON, instead of "pivot" }
    function PivotAs(const Name: string): TRelationDef;
    function WherePivot(const Col: string; const Value: TDbValue): TRelationDef;
    { HasOneThrough/HasManyThrough: column in the final model and key of the intermediate one }
    function SecondKey(const Col: string): TRelationDef;
    function SecondLocalKey(const Col: string): TRelationDef;
    { filters and order that always apply }
    function Where(const Col: string; const Value: TDbValue): TRelationDef;
    function Where(const Col, Op: string; const Value: TDbValue): TRelationDef;
    function OrderBy(const Col: string): TRelationDef;
    function OrderByDesc(const Col: string): TRelationDef;
    { just one out of many }
    function LatestOfMany(const Col: string = ''): TRelationDef;
    function OldestOfMany(const Col: string = ''): TRelationDef;
    { OfMany('price', 'max') }
    function OfMany(const Col, Aggregate: string): TRelationDef;
    { always includes the deleted ones: an old order still shows a customer who left }
    function WithTrashed: TRelationDef;
    { with no related record, returns an empty model (with these values) instead of nil }
    function WithDefault: TRelationDef;
    function WithDefault(const Pairs: array of TDbValue): TRelationDef;
    { sets the inverse relation on the children, without a query }
    function Chaperone: TRelationDef;
    property Name: string read FName;
    property Kind: TRelationKind read FKind;
    property Target: TModelClass read FTarget;
  end;

  TPending = record
    Op: (poColumn, poCast, poDefault, poExtra, poHidden, poVisible, poAppend, poFillable, poGuarded);
    Name, Arg: string;
    Value: TDbValue;
  end;

  TGlobalScope = record
    Name: string;
    Proc: CodePointer;
  end;

  { Description of a class, built only once, on first use. Read-only after that. }
  TModelInfo = class
  private
    FNext: TModelInfo;
    FPending: array of TPending;
    FKeyName, FCreatedName, FUpdatedName, FDeletedName, FConnection, FRouteKey, FDateFormat: string;
    FKey, FCreated, FUpdated, FDeleted: Integer;
    FObservers: array of TObserverBase;
    FScopes: array of TGlobalScope;
    FTouches, FIncludes, FUniqueNames: TStringArray;
    FUnique: array of Integer;
    FUlid, FFillableSet, FUnguarded, FVisibleSet, FEncrypted, FHashed: Boolean;
    FIncrementing, FTimestamps: Boolean;
    { the class overrides Retrieved }
    FHasRetrieved: Boolean;
    { overrides Retrieved or reads through a method (getter): the JSON needs the object }
    FNeedsObject: Boolean;
    FDefaults: array of TPending;
    FPerPage: Integer;
    FFindSql: string;
    procedure Pend(const Names: array of string; Op: Integer);
    function AddRelation(const Name: string; Kind: TRelationKind; ATarget: TModelClass): TRelationDef;
    function NeedProp(const Name: string): Integer;
    function FindRelation(const Name: string): TRelationDef;
    function Relation(const Name: string): TRelationDef;
    procedure Finish;
  public
    Cls: TModelClass;
    Db: TDatabase;
    TableName, QTable, SelectCols: string;
    Props: array of TModelProp;
    Accessors: array of TAccessor;
    Relations: array of TRelationDef;
    destructor Destroy; override;

    { ---- for use in Configure; names can be given as property (CreatedAt) or column (created_at) ---- }
    procedure Table(const Name: string);
    procedure Connection(const Name: string);
    procedure PrimaryKey(const Prop: string);
    { key supplied by the app, not auto-incremented }
    procedure WithoutIncrementing;
    { UUID v7 / ULID generated on create; without an argument, for the key }
    procedure HasUuids;
    procedure HasUuids(const Names: array of string);
    procedure HasUlids;
    procedure HasUlids(const Names: array of string);
    procedure Column(const Prop, Col: string);
    procedure Timestamps(const CreatedProp, UpdatedProp: string);
    procedure WithoutTimestamps;
    { Delete only sets the date, and queries ignore deleted records }
    procedure SoftDeletes(const Prop: string = 'deleted_at');
    { fields that Fill, New and Update accept. With neither Fillable nor Guarded, none }
    procedure Fillable(const Names: array of string);
    procedure Guarded(const Names: array of string);
    procedure Unguarded;
    procedure Hidden(const Names: array of string);
    procedure Visible(const Names: array of string);
    { accessors (read-only properties) that go into the JSON }
    procedure Appends(const Names: array of string);
    { 'hashed', 'encrypted', 'decimal:2', 'date:d/m/Y', 'datetime:Y-m-d H:i' }
    procedure Cast(const Prop, Kind: string);
    { pairs: Casts(['password', 'hashed', 'price', 'decimal:2']) }
    procedure Casts(const Pairs: array of string);
    { initial value of a new model }
    procedure Default(const Prop: string; const Value: TDbValue);
    { format of all dates in the JSON. Empty = ISO 8601 in UTC }
    procedure DateFormat(const Format: string);
    { property that receives WithCount/WithSum..., with no column in the table }
    procedure Aggregate(const Prop: string);
    { TNullable property (declare it in public, FPC does not publish records):
        Model.Nullable<TDateTime>('PaidAt', TOrder(nil).FPaidAt); }
    generic procedure Nullable<T>(const Prop: string; var Field: specialize TNullable<T>);
    procedure AddNullable(const Prop: string; T_: PTypeInfo; Size: Integer; Offset: Pointer);
    { relations whose updated_at follows this model }
    procedure Touches(const Relations_: array of string);
    { relations that are always loaded }
    procedure Include(const Relations_: array of string);
    procedure PerPage(Count: Integer);
    procedure RouteKey(const Prop: string);
    { prefer AddGlobalScope on the model itself, which checks the type }
    procedure GlobalScope(const Name: string; Proc: CodePointer);

    { ---- relations. The property with the same name receives the result ----
      If you declare nothing, TCollection<T> becomes HasMany and a model becomes BelongsTo (if <name>_id exists) or HasOne }
    function HasOne(const Name: string; Target: TModelClass): TRelationDef;
    function HasMany(const Name: string; Target: TModelClass): TRelationDef;
    function BelongsTo(const Name: string; Target: TModelClass): TRelationDef;
    function BelongsToMany(const Name: string; Target: TModelClass): TRelationDef;
    function HasOneThrough(const Name: string; Target, Through: TModelClass): TRelationDef;
    function HasManyThrough(const Name: string; Target, Through: TModelClass): TRelationDef;
    { Morph = column prefix: 'imageable' -> imageable_type, imageable_id }
    function MorphOne(const Name: string; Target: TModelClass; const Morph: string): TRelationDef;
    function MorphMany(const Name: string; Target: TModelClass; const Morph: string): TRelationDef;
    function MorphTo(const Name: string; const Morph: string = ''): TRelationDef;
    function MorphToMany(const Name: string; Target: TModelClass; const Morph: string): TRelationDef;
    function MorphedByMany(const Name: string; Target: TModelClass; const Morph: string): TRelationDef;

    { position in Props, or -1 }
    function PropOf(const NameOrCol: string): Integer;
    function UsesSoftDeletes: Boolean;
    function KeyColumn: string;
    function DeletedAtColumn: string;
    { int, uuid or ulid }
    function KeyType: string;
    property Key: Integer read FKey;
    property DefaultPerPage: Integer read FPerPage;
  end;

  TOrigState = (osNone, osValue, osNull, osSetNull, osForced);
  TOrig = record
    Num: Int64;
    Str: string;
    State: TOrigState;
  end;

  TNamedValue = record
    Name: string;
    Value: TDbValue;
    IsBool: Boolean;
  end;

  TChange = record
    Index: Integer;
    Before: TDbValue;
  end;

  { what only some models use }
  PModelMore = ^TModelMore;
  TModelMore = record
    Extras: array of TNamedValue;
    Pivot: TPivot;
    PivotName: string;
    Through: TDbValue;
    Related: array of TObject;
    Hide, Show, Append: TStringArray;
    ShowOnly: Boolean;
    Changes: array of TChange;
  end;

  { row of the pivot table:  Role.Pivot['active'].AsBool }
  TPivot = class(TJsonAware)
  private
    FTable: string;
    FNames: TStringArray;
    FValues: TDbValues;
    function GetValue(const Name: string): TDbValue;
  public
    function WriteJson(var Writer: TJsonWriter; Depth: Integer): Boolean; override;
    property Values[const Name: string]: TDbValue read GetValue; default;
    property Table: string read FTable;
  end;

  { row for Attach, Sync and Toggle: an id, or PivotRow(id, ['active', True]) }
  TPivotItem = record
    Id: TDbValue;
    Pairs: TDbValues;
    class operator := (Value: Int64): TPivotItem;
    class operator := (const Value: string): TPivotItem;
    class operator := (const Value: TDbValue): TPivotItem;
  end;

  TSyncResult = record
    Attached, Detached, Updated: TDbValues;
  end;

  TTrashedMode = (tmWithout, tmWith, tmOnly);

  TIncludeItem = record
    Path: string;
    Cols: TStringArray;
    Constraint: TModelQuery;
  end;

  { Query of a model, untyped. Use TQuery<T> }
  TModelQuery = class(TQueryCore)
  private
    FTrashed: TTrashedMode;
    FNoScopes: Boolean;
    FNoScope: TStringArray;
    FIncludes: array of TIncludeItem;
    FBools: TStringArray;
    FNest: Integer;
    FRel: TRelationDef;
    FParent: TModelBase;
    FPivotRules: array of TRelationRule;
    FPivotComplex: Boolean;
    FPivotValues, FAttributes: TDbValues;
    FCrossed: Boolean; { pivot columns go into the SELECT }
    procedure InitRelation(Relation: TRelationDef; Parent: TModelBase);
    function Bind(Relation: TRelationDef; Existence: Boolean): string;
    procedure AddPivotCols(Relation: TRelationDef);
    function RelationSub(Relation: TRelationDef; Constraint: TModelQuery): TModelQuery;
    function EmbedModel(Sub: TModelQuery; const Cols: string; out Params: TDbValues): string;
    procedure NeedParent(const What: string);
    procedure NeedPivot(const What: string);
    function PivotQuery: TBuilder;
    function ParentKey: TDbValue;
    procedure InsertPivots(const Items: array of TPivotItem; const Shared_: TDbValues);
    procedure TouchPivot;
    procedure FillRelation(Model: TModelBase);
    procedure AddPivotRule(const Col, Op: string; const AValue: TDbValue);
    procedure RunIncludes(List: TManagedList; From: Integer);
    procedure FetchMatching(const Match: string; const Keys: TDbValues; List: TManagedList);
    { applies the global scopes now, so their order counts before the default order by key }
    procedure ApplyScopes;
    procedure StableOrder;
    function StampPairs(const Pairs: TDbValues): TDbValues;
  protected
    FInfo: TModelInfo;
    procedure Prepare; override;
    function NeedsPrepare: Boolean; override;
    function ExtraWhere: string; override;
    function OwnColumn(const Name: string): string; override;
    function DefaultCols: string; override;
    function LatestCol: string; override;
    function KeyCol: string; override;
    procedure CopyFrom(Src: TQueryCore); override;
    function InsertCol(const Name: string): string; override;
    procedure PrepareUpdate(var Pairs: TDbValues); override;
    procedure PrepareUpsert(var Rows: TRowPairs; var Update_: TStringArray); override;
    procedure NoRows; override;
  public
    constructor CreateFor(Cls: TModelClass);
    procedure DoTrashed(Mode: TTrashedMode);
    procedure DoWithoutScope(const Name: string);
    { without scopes or default relations }
    procedure WithoutGlobalScopes_;
    procedure DoInclude(const Relation: string; Constraint: TModelQuery);
    procedure DoInclude(const Relations: array of string);
    procedure DoIncludeOnly(const Relations: array of string);
    procedure DoWithout(const Relation: string);
    procedure DoIncludeWhereHas(const Relation: string; Constraint: TModelQuery);
    procedure DoAggregate(const Relation, Col, Fn: string; Constraint: TModelQuery);
    procedure DoCounts(const Relations: array of string);
    procedure DoHas(const Bool, Relation: string; Constraint: TModelQuery; const Op: string; Times: Integer);
    procedure DoWhereRelation(const Bool, Relation, Col, Op: string; const AValue: TDbValue; Negate: Boolean);
    procedure DoWhereBelongsTo(const Bool: string; Owner: TModelBase; const Relation: string);
    procedure DoWhereBelongsTo(const Bool: string; Owners: TModelCollection; const Relation: string);
    procedure DoWhereAttachedTo(const Bool: string; Model: TModelBase; const Relation: string);
    procedure DoHasMorph(const Bool, Relation: string; const Types: array of TModelClass; Constraint: TModelQuery; Negate: Boolean);
    procedure DoMorphedTo(const Bool, Relation: string; Owner: TModelBase; Negate: Boolean);
    procedure DoWhereKey(const Key: TDbValue);
    procedure DoWhereKeys(const Keys: array of TDbValue; Negate: Boolean);
    procedure DoWithAttributes(const Pairs: array of TDbValue; AsConditions: Boolean);
    procedure DoWherePivot(const Bool, Col, Op: string; const AValue: TDbValue);
    procedure DoWherePivotIn(const Col: string; const Values: array of TDbValue; Negate: Boolean);
    procedure DoWherePivotNull(const Col: string; Negate: Boolean);
    procedure DoOrderByPivot(const Col, Direction: string);
    procedure DoWithPivotValue(const Col: string; const AValue: TDbValue);

    { ---- reading, untyped ---- }
    procedure FetchInto(List: TManagedList);
    function FetchFirst(MustExist: Boolean): TModelBase;
    function FetchKey(const Key: TDbValue; MustExist: Boolean): TModelBase;
    function FetchSole: TModelBase;
    function MakePage(PerPage: Integer; Page: Int64; List: TManagedList; out Total: Int64): Int64;
    function MakeSimple(PerPage: Integer; Page: Int64; List: TManagedList): Boolean;
    procedure MakeCursor(PerPage: Integer; const Cursor: string; List: TManagedList; out Prev, Next: string);
    function EachReader(Size: Integer; const Col: string; Desc, ById: Boolean): TChunkReader;
    { creates the list (ListClass nil = plain list) inside the batch scope; False = finished }
    function ReadChunk(Reader: TChunkReader; var List: TManagedList; ListClass: TModelCollectionClass): Boolean;
    { rows straight to JSON text, without creating objects when possible: the fastest way to build listings }
    function ToJson: string;

    { ---- writing, untyped ---- }
    function NewModel: TModelBase;
    function MakeModel(const Pairs: array of TDbValue; Force: Boolean): TModelBase;
    function CreateModel(const Pairs: array of TDbValue; Force: Boolean): TModelBase;
    function CreateQuietly(const Pairs: array of TDbValue): TModelBase;
    { creates through the relation, with extra pivot columns }
    function CreateWithPivot(const Pairs, PivotPairs: array of TDbValue): TModelBase;
    function FirstOr(const Attributes, Values: array of TDbValue; Mode: Integer): TModelBase;
    procedure InsertList(List: TManagedList);
    { UPDATE of deleted_at when there is soft delete. Does not fire events }
    function Delete: Int64; override;
    function ForceDelete: Int64;
    function Restore: Int64;
    function DeleteKeys(const Keys: array of TDbValue; Force: Boolean): Int64;

    { ---- through the relation ---- }
    function Save(Model: TModelBase): Boolean;
    function Save(Model: TModelBase; const PivotPairs: array of TDbValue): Boolean;
    procedure SaveMany(const Models: array of TModelBase);
    procedure Associate(Owner: TModelBase);
    procedure Dissociate;
    { many-to-many }
    procedure Attach(const Id: TDbValue);
    procedure Attach(const Id: TDbValue; const Pairs: array of TDbValue);
    { Attach([1, 2, PivotRow(3, ['active', True])]) }
    procedure Attach(const Items: array of TPivotItem);
    procedure Attach(const Items: array of TPivotItem; const Pairs: array of TDbValue);
    function Detach: Int64;
    function Detach(const Id: TDbValue): Int64;
    function Detach(const Ids: array of TDbValue): Int64;
    function Sync(const Items: array of TPivotItem; Detaching: Boolean = True): TSyncResult;
    { ids in a JSON array from the request }
    function Sync(Ids: TJson; Detaching: Boolean = True): TSyncResult;
    function SyncWithoutDetaching(const Items: array of TPivotItem): TSyncResult;
    function SyncWithPivotValues(const Items: array of TPivotItem; const Pairs: array of TDbValue): TSyncResult;
    function Toggle(const Items: array of TPivotItem): TSyncResult;
    function UpdateExistingPivot(const Id: TDbValue; const Pairs: array of TDbValue): Int64;

    property Info: TModelInfo read FInfo;
  end;

  { Collection of models, untyped. Use TCollection<T> }
  TModelCollection = class(TManagedList)
  private
    FItemClass: TModelClass;
  protected
    class function DefaultClass: TModelClass; virtual;
    function NewLike: TModelCollection;
    function Model(Index: Integer): TModelBase;
    procedure DoWhere(Out_: TModelCollection; const Col, Op: string; const Value: TDbValue);
    procedure DoWhereIn(Out_: TModelCollection; const Col: string; const Values: array of TDbValue; Negate: Boolean);
    procedure DoSort(const Col: string; Desc: Boolean);
    procedure DoUnique(Out_: TModelCollection; const Col: string);
    procedure DoSlice(Out_: TModelCollection; From, Value: Integer);
    procedure DoKeys(Out_: TModelCollection; const Keys: array of TDbValue; Negate: Boolean);
    procedure DoDiff(Out_, Other: TModelCollection; Negate: Boolean);
    procedure DoCopy(Out_: TModelCollection; Reverse_: Boolean);
    procedure DoGroup(Map: TModelMap; const Col: string; Single_: Boolean);
    procedure DoFresh(Out_: TModelCollection);
  public
    constructor Create; virtual;
    function ItemClass: TModelClass;
    { query by the keys of this collection: Customers.ToQuery.Update(['active', False]) }
    function ToQuery: TModelQuery;
    procedure DoLoad(const Relations: array of string; Constraint: TModelQuery; Missing: Boolean);
    procedure DoLoadAggregate(const Relation, Col, Fn: string; Constraint: TModelQuery);
    procedure DoVisibility(const Names: array of string; Mode: Integer);
    function IsEmpty: Boolean;
    function IsNotEmpty: Boolean;
    { primary keys }
    function ModelKeys: TDbValues;
    function Pluck(const Col: string): TDbValues;
    { object (key: value) }
    function Pluck(const Col, Key: string): TJson;
    function Implode(const Col, Glue: string): string;
    function Sum(const Col: string): Double;
    function SumMoney(const Col: string): Currency;
    function Avg(const Col: string): Double;
    function Min(const Col: string): TDbValue;
    function Max(const Col: string): TDbValue;
    function Contains(Model_: TModelBase): Boolean;
    function Contains(const Key: TDbValue): Boolean;
    function Contains(const Col: string; const Value: TDbValue): Boolean;
    function ToJson: string;
    function ToArray: TJson;
  end;

  { Groups from GroupBy and index from KeyBy; an object in the JSON }
  TModelMap = class(TJsonAware)
  protected
    FKeys: TDbValues;
    FItems: array of TObject;
    function IndexOf(const Key: TDbValue): Integer;
    function Append(const Key: TDbValue): Integer;
  public
    function WriteJson(var Writer: TJsonWriter; Depth: Integer): Boolean; override;
    function Count: Integer;
    function Has(const Key: TDbValue): Boolean;
    property Keys: TDbValues read FKeys;
  end;

  generic TCollection<T> = class(TModelCollection)
  public
    type
      TEnum = record
        List: TModelCollection;
        Index: Integer;
        function MoveNext: Boolean;
        function GetCurrent: T;
        property Current: T read GetCurrent;
      end;
      TTest = function(Item: T): Boolean;
      TTestMethod = function(Item: T): Boolean of object;
      TVisit = procedure(Item: T);
      TVisitMethod = procedure(Item: T) of object;
      TMapFunc = function(Item: T): TDbValue;
      TMapMethod = function(Item: T): TDbValue of object;
      TJsonFunc = function(Item: T): TJson;
      TJsonMethod = function(Item: T): TJson of object;
      TChunks = array of TCollection;
      { Groups['NY'] is nil if there is none }
      TGroups = class(TModelMap)
      public
        function At(Index: Integer): TCollection;
        function Get(const Key: TDbValue): TCollection;
        property Items[const Key: TDbValue]: TCollection read Get; default;
      end;
      TKeyed = class(TModelMap)
      public
        function At(Index: Integer): T;
        function Get(const Key: TDbValue): T;
        property Items[const Key: TDbValue]: T read Get; default;
      end;
  protected
    class function DefaultClass: TModelClass; override;
  public
    function At(Index: Integer): T;
    function GetEnumerator: TEnum;
    { nil if empty }
    function First: T;
    function First(Test: TTest): T;
    function First(Test: TTestMethod): T;
    function Last: T;
    function Find(const Key: TDbValue): T;
    { 404 if it is not in the collection }
    function FindOrFail(const Key: TDbValue): T;
    function FirstWhere(const Col: string; const Value: TDbValue): T;
    function Push(Item: T): TCollection;
    { plain function or object method }
    function Filter(Test: TTest): TCollection;
    function Filter(Test: TTestMethod): TCollection;
    function Reject(Test: TTest): TCollection;
    function Reject(Test: TTestMethod): TCollection;
    function Each(Visit: TVisit): TCollection;
    function Each(Visit: TVisitMethod): TCollection;
    function Map(Func: TMapFunc): TDbValues;
    function Map(Func: TMapMethod): TDbValues;
    { JSON array with whatever Func builds }
    function Map(Func: TJsonFunc): TJson;
    function Map(Func: TJsonMethod): TJson;
    { in memory; to filter in the database use the query }
    function Where(const Col: string; const Value: TDbValue): TCollection;
    function Where(const Col, Op: string; const Value: TDbValue): TCollection;
    function WhereIn(const Col: string; const Values: array of TDbValue): TCollection;
    function WhereNotIn(const Col: string; const Values: array of TDbValue): TCollection;
    function WhereNull(const Col: string): TCollection;
    function WhereNotNull(const Col: string): TCollection;
    function SortBy(const Col: string): TCollection;
    function SortByDesc(const Col: string): TCollection;
    function GroupBy(const Col: string): TGroups;
    function KeyBy(const Col: string): TKeyed;
    function Unique(const Col: string = ''): TCollection;
    function Chunk(Size: Integer): TChunks;
    function Take(Value: Integer): TCollection;
    function Skip(Value: Integer): TCollection;
    function Slice(From, Value: Integer): TCollection;
    function Reverse: TCollection;
    function Merge(Other: TCollection): TCollection;
    function Diff(Other: TCollection): TCollection;
    function Intersect(Other: TCollection): TCollection;
    function Only(const Keys: array of TDbValue): TCollection;
    function Except_(const Keys: array of TDbValue): TCollection;
    { reads again from the database }
    function Fresh: TCollection;
    function Load(const Relation: string): TCollection;
    function Load(const Relations: array of string): TCollection;
    function Load(const Relation: string; Constraint: TModelQuery): TCollection;
    function LoadMissing(const Relation: string): TCollection;
    function LoadMissing(const Relations: array of string): TCollection;
    function LoadCount(const Relation: string; Constraint: TModelQuery = nil): TCollection;
    function LoadSum(const Relation, Col: string; Constraint: TModelQuery = nil): TCollection;
    function LoadAvg(const Relation, Col: string; Constraint: TModelQuery = nil): TCollection;
    function LoadMin(const Relation, Col: string; Constraint: TModelQuery = nil): TCollection;
    function LoadMax(const Relation, Col: string; Constraint: TModelQuery = nil): TCollection;
    function LoadExists(const Relation: string; Constraint: TModelQuery = nil): TCollection;
    function MakeHidden(const Names: array of string): TCollection;
    function MakeVisible(const Names: array of string): TCollection;
    function Append(const Names: array of string): TCollection;
    property Items[I: Integer]: T read At; default;
  end;

  { Typed pages:  for Customer in TCustomer.Paginate(20).Items do }
  generic TPage<T> = class(TLengthAwarePaginator)
  public
    type TList = specialize TCollection<T>;
    function Items: TList;
  end;
  generic TSimplePage<T> = class(TPaginator)
  public
    type TList = specialize TCollection<T>;
    function Items: TList;
  end;
  generic TCursorPage<T> = class(TCursorPaginator)
  public
    type TList = specialize TCollection<T>;
    function Items: TList;
  end;

  { Batched reading for for-in. The memory of each batch is freed when the next one comes in: do not keep the models }
  generic TLazyEnum<T> = class
  private
    FQuery: TModelQuery;
    FReader: TChunkReader;
    FList: TManagedList;
    FIndex: Integer;
    function GetCurrent: T;
  public
    constructor Create(AQuery: TModelQuery; AReader: TChunkReader);
    destructor Destroy; override;
    function MoveNext: Boolean;
    property Current: T read GetCurrent;
  end;
  generic TLazy<T> = class(TManaged)
  public
    type TEnum = specialize TLazyEnum<T>;
    var
    Query: TModelQuery;
    Size: Integer;
    Col: string;
    Desc, ById: Boolean;
    function GetEnumerator: TEnum;
  end;

  {$define FLUENT_DECL}
  {$define QFN:=function}
  {$define QSELF:=TQuery}

  generic TQuery<T> = class(TModelQuery)
  public
    type
      TList = specialize TCollection<T>;
      TScopeProc = procedure(Query: TQuery);
      TScopeArgsProc = procedure(Query: TQuery; const Args: array of TDbValue);
      TListProc = procedure(List: TList);
      TListMethod = procedure(List: TList) of object;
      TItemProc = procedure(Item: T);
      TItemMethod = procedure(Item: T) of object;
      TLazyList = specialize TLazy<T>;
      TPageOf = specialize TPage<T>;
      TSimplePageOf = specialize TSimplePage<T>;
      TCursorPageOf = specialize TCursorPage<T>;
    {$i clermont.fluent.inc}
    {$i clermont.fluent.model.inc}
    { Local scope: a static class procedure of the model.
        TCustomer.Where(...).Scope(TCustomer.Active).Scope(TCustomer.InState, ['NY']).Get }
    function Scope(Proc: TScopeProc): TQuery;
    function Scope(Proc: TScopeArgsProc; const Args: array of TDbValue): TQuery;
    { only in a query of a many-to-many relation }
    function WherePivot(const Col: string; const AValue: TDbValue): TQuery;
    function WherePivot(const Col, Op: string; const AValue: TDbValue): TQuery;
    function OrWherePivot(const Col, Op: string; const AValue: TDbValue): TQuery;
    function WherePivotIn(const Col: string; const Values: array of TDbValue): TQuery;
    function WherePivotNotIn(const Col: string; const Values: array of TDbValue): TQuery;
    function WherePivotNull(const Col: string): TQuery;
    function WherePivotNotNull(const Col: string): TQuery;
    function OrderByPivot(const Col: string; const Direction: string = 'asc'): TQuery;
    function OrderByPivotDesc(const Col: string): TQuery;
    { filters and also writes this value in Attach/New }
    function WithPivotValue(const Col: string; const AValue: TDbValue): TQuery;

    function Clone: TQuery;
    function Get: TList;
    { nil if not found }
    function First: T;
    { 404 if not found }
    function FirstOrFail: T;
    function FirstWhere(const Col: string; const AValue: TDbValue): T;
    { requires exactly one }
    function Sole: T;
    function Find(const Key: TDbValue): T;
    function FindOrFail(const Key: TDbValue): T;
    function FindMany(const Keys: array of TDbValue): TList;
    function FindOrNew(const Key: TDbValue): T;
    function Paginate(PerPage: Integer = 0): TPageOf;
    function Paginate(PerPage: Integer; Page: Int64; const PageName: string = 'page'): TPageOf;
    function SimplePaginate(PerPage: Integer = 0): TSimplePageOf;
    function SimplePaginate(PerPage: Integer; Page: Int64; const PageName: string = 'page'): TSimplePageOf;
    function CursorPaginate(PerPage: Integer = 0): TCursorPageOf;
    function CursorPaginate(PerPage: Integer; const Cursor: string; const CursorName: string = 'cursor'): TCursorPageOf;
    { walks large tables in batches, freeing the memory of each one. Without OrderBy, goes by key }
    procedure Chunk(Size: Integer; Proc: TListProc);
    procedure Chunk(Size: Integer; Proc: TListMethod);
    procedure ChunkById(Size: Integer; Proc: TListProc; const Col: string = '');
    procedure ChunkById(Size: Integer; Proc: TListMethod; const Col: string = '');
    procedure Each(Proc: TItemProc; Size: Integer = 1000);
    procedure Each(Proc: TItemMethod; Size: Integer = 1000);
    { for Customer in TCustomer.Lazy do ... }
    function Lazy(Size: Integer = 1000): TLazyList;
    function LazyById(Size: Integer = 1000; const Col: string = ''): TLazyList;
    function LazyByIdDesc(Size: Integer = 1000; const Col: string = ''): TLazyList;

    { new object, not saved }
    function Make: T;
    function Make(const Pairs: array of TDbValue): T;
    function Make(Data: TJson): T;
    { creates and saves. Only Fillable fields are accepted }
    function New(const Pairs: array of TDbValue): T;
    function New(Data: TJson): T;
    { many-to-many: the second group goes to the pivot table }
    function New(const Pairs, PivotPairs: array of TDbValue): T;
    function NewQuietly(const Pairs: array of TDbValue): T;
    function NewMany(const Rows: array of TDbValues): TList;
    { ignores Fillable }
    function ForceCreate(const Pairs: array of TDbValue): T;
    function FirstOrNew(const Attributes: array of TDbValue): T;
    function FirstOrNew(const Attributes, Values: array of TDbValue): T;
    function FirstOrCreate(const Attributes: array of TDbValue): T;
    function FirstOrCreate(const Attributes, Values: array of TDbValue): T;
    { tries to create; if the unique key already exists, finds it }
    function CreateOrFirst(const Attributes: array of TDbValue): T;
    function CreateOrFirst(const Attributes, Values: array of TDbValue): T;
    function UpdateOrCreate(const Attributes, Values: array of TDbValue): T;
  end;

  TModelBase = class(TBindable)
  private
    FInfo: TModelInfo;
    FOrig: array of TOrig;
    FLoaded: QWord;
    FMore: PModelMore;
    FExists, FCreated_, FFromList, FForceDeleting, FWriting: Boolean;
    function More: PModelMore;
    procedure InitOrig;
    procedure Snapshot;
    procedure SnapshotAt(Index: Integer);
    function IsNullAt(Index: Integer): Boolean;
    function IsEmptyNull(Index: Integer): Boolean;
    function IsDirtyAt(Index: Integer): Boolean;
    function ValueAt(Index: Integer; Raw: Boolean = False): TDbValue;
    function OrigAt(Index: Integer): TDbValue;
    procedure Assign(Index: Integer; const Value: TDbValue);
    procedure SetNow(Index: Integer);
    procedure SetStampsForInsert;
    procedure ApplyHash;
    function IsUnset(Index: Integer): Boolean;
    procedure SetExtra(const Name: string; const Value: TDbValue; IsBool: Boolean);
    procedure SetRelated(Relation: TRelationDef; Obj: TObject);
    function GetRelated(Relation: TRelationDef): TObject;
    function IsLoaded(Relation: TRelationDef): Boolean;
    function DoSave(Quietly: Boolean): Boolean;
    function Insert_: Boolean;
    function Update_(out Wrote: Boolean): Boolean;
    function Delete_(Force: Boolean): Boolean;
    procedure TouchOwners(Depth: Integer = 0);
    function VisibleName(const Snake: string; Hidden: Boolean): Boolean;
    function KeyQuery: TModelQuery;
    { exact copy, in the current scope, without the relations }
    function Snapshot_: TModelBase;
    procedure SaveMethod;
    procedure DeleteMethod;
  protected
    { table, relations, fillable fields... Called once per class }
    class procedure Configure(Model: TModelInfo); virtual;
    { ---- events: override the ones you need. In the "-ing" ones, CancelEvent aborts the operation ---- }
    procedure Retrieved; virtual;
    procedure Creating; virtual;
    procedure Created; virtual;
    procedure Updating; virtual;
    procedure Updated; virtual;
    procedure Saving; virtual;
    procedure Saved; virtual;
    procedure Deleting; virtual;
    procedure Deleted; virtual;
    procedure Trashed_; virtual;
    procedure ForceDeleting; virtual;
    procedure ForceDeleted; virtual;
    procedure Restoring; virtual;
    procedure Restored; virtual;
    procedure Replicating; virtual;
    { before each delete done by Prune }
    procedure Pruning; virtual;
    procedure CancelEvent;
    { False = canceled }
    function Fire(Event: TModelEvent): Boolean;
  public
    constructor Create; virtual;
    destructor Destroy; override;
    function Info: TModelInfo;
    function WriteJson(var Writer: TJsonWriter; Depth: Integer): Boolean; override;
    function ToJson: string;
    function ToArray: TJson;
    function ResponseStatus: Integer; override;

    { INSERT if new, otherwise UPDATE of only the changed columns. False = an event canceled it }
    function Save: Boolean;
    function SaveQuietly: Boolean;
    { inside a transaction }
    function SaveOrFail: Boolean;
    { also saves the loaded relations }
    function Push: Boolean;
    { Fill + Save }
    function Update(const Pairs: array of TDbValue): Boolean;
    function Update(Data: TJson): Boolean;
    function UpdateQuietly(const Pairs: array of TDbValue): Boolean;
    function Delete: Boolean;
    function DeleteQuietly: Boolean;
    function DeleteOrFail: Boolean;
    function ForceDelete: Boolean;
    function Restore: Boolean;
    function RestoreQuietly: Boolean;
    function Trashed: Boolean;
    { reads again from the database; the loaded relations are dropped }
    procedure Refresh;
    procedure RefreshForUpdate;
    { updates updated_at, or the given column }
    function Touch(const Col: string = ''): Boolean;
    { adds directly in the database and in the object }
    procedure Increment(const Col: string);
    procedure Increment(const Col: string; const By: TDbValue);
    procedure Increment(const Col: string; const By: TDbValue; const Extra: array of TDbValue);
    procedure Decrement(const Col: string);
    procedure Decrement(const Col: string; const By: TDbValue);
    procedure Decrement(const Col: string; const By: TDbValue; const Extra: array of TDbValue);

    { untyped base of what TModel<T> offers typed }
    procedure DoFill(const Pairs: array of TDbValue; Force: Boolean);
    procedure DoReplicate(Copy_: TModelBase; const Except_: array of string);
    procedure DoLoad(const Relations: array of string; Constraint: TModelQuery; Missing: Boolean);
    procedure DoLoadAggregate(const Relation, Col, Fn: string; Constraint: TModelQuery);
    procedure DoVisibility(const Names: array of string; Mode: Integer);
    procedure StartRelation(Rel: TModelQuery; const Name: string);

    { value by name: column, accessor, WithCount..., or 'customer.name' in a loaded relation }
    function GetAttribute(const Name: string): TDbValue;
    procedure SetAttribute(const Name: string; const Value: TDbValue);
    function HasAttribute(const Name: string): Boolean;
    procedure SetNull(const Prop: string);
    function IsNull(const Prop: string): Boolean;
    function IsDirty: Boolean;
    function IsDirty(const Prop: string): Boolean;
    function IsDirty(const Names: array of string): Boolean;
    function IsClean: Boolean;
    function IsClean(const Prop: string): Boolean;
    { about the last Save }
    function WasChanged: Boolean;
    function WasChanged(const Prop: string): Boolean;
    function WasChanged(const Names: array of string): Boolean;
    function GetChanges: TJson;
    function GetPrevious: TJson;
    function GetDirty: TJson;
    function GetOriginal(const Prop: string): TDbValue;
    function GetOriginal: TJson;
    procedure SyncOriginal;

    { same record: same key, table and connection }
    function IsSame(Other: TModelBase): Boolean;
    function IsNot(Other: TModelBase): Boolean;
    function KeyValue: TDbValue;
    function RelationLoaded(const Name: string): Boolean;
    { Loads if needed (lazy loading). For a getter:
        Result := TCollection<TOrder>(GetRelation('orders')) }
    function GetRelation(const Name: string): TObject;
    { stores it in the relation, without going to the database }
    procedure SetRelation(const Name: string; Obj: TObject);
    procedure UnsetRelation(const Name: string);
    { BelongsTo/MorphTo: changes the owner; you still need to call Save }
    procedure Associate(const Relation: string; Owner: TModelBase);
    procedure Dissociate(const Relation: string);
    { query of the relation, as a method of the model:
        function TCustomer.OrdersQuery: TQuery<TOrder>; begin Result := Related<TOrder>('orders'); end; }
    generic function Related<R>(const Name: string): specialize TQuery<R>;
    function Pivot: TPivot;
    { query of the relation, untyped }
    function RelationQuery(const Name: string): TModelQuery;
    { ---- for factories: they find the relation by class when Name = ''; '' = there is none ---- }
    { relation of this model that points to the owner }
    function OwnerRelation(Owner: TClass; const Name: string = ''): string;
    { relation of this model that leads to the children of this class }
    function ChildRelation(Child: TClass; const Name: string = ''): string;
    function IsManyToMany(const Relation: string): Boolean;
    { sets on Child (not saved) the keys that link it to this model }
    procedure Adopt(const Relation: string; Child: TModelBase);
    { all columns, without Hidden or formats }
    function RawAttributes: TJson;

    class function GetRouteKeyName: string; virtual;
    function GetRouteKey: string; override;
    class function ResolveRouteBinding(const Value, Field: string): TBindable; override;
    class function ResolveSoftDeletableRouteBinding(const Value, Field: string): TBindable; override;
    function ResolveChildRouteBinding(const Relation, Value, Field: string): TBindable; override;
    class function GetMorphClass: string;
    { query of the records to discard; nil = not Prunable }
    class function Prunable: TModelQuery; virtual;
    { True = a single DELETE, without events }
    class function MassPrunable: Boolean; virtual;
    class function Prune(ChunkSize: Integer = 1000): Int64;
    class procedure Observe(Observer: TObserverClass);
    class function UnguardedQuery: TModelQuery;

    { ---- for application boot ---- }
    class procedure PreventLazyLoading(On_: Boolean = True);
    class procedure PreventSilentlyDiscardingAttributes(On_: Boolean = True);
    class procedure ShouldBeStrict(On_: Boolean = True);

    property Exists: Boolean read FExists;
    property WasRecentlyCreated: Boolean read FCreated_ write FCreated_;
  end;

  {$define QFN:=class function}
  {$define QSELF:=TQ}

  generic TModel<T> = class(TModelBase)
  public
    type
      TQ = specialize TQuery<T>;
      TList = specialize TCollection<T>;
    class function Query: TQ;
    { without the global scopes and the default relations }
    class function NewModelQuery: TQ;
    {$i clermont.fluent.inc}
    {$i clermont.fluent.model.inc}
    class function Scope(Proc: TQ.TScopeProc): TQ;
    class function Scope(Proc: TQ.TScopeArgsProc; const Args: array of TDbValue): TQ;
    class function All: TList;
    class function Find(const Key: TDbValue): T;
    class function FindOrFail(const Key: TDbValue): T;
    class function FindMany(const Keys: array of TDbValue): TList;
    class function FindOrNew(const Key: TDbValue): T;
    class function First: T;
    class function FirstOrFail: T;
    class function FirstWhere(const Col: string; const AValue: TDbValue): T;
    class function Paginate(PerPage: Integer = 0): TQ.TPageOf;
    class function SimplePaginate(PerPage: Integer = 0): TQ.TSimplePageOf;
    class function CursorPaginate(PerPage: Integer = 0): TQ.TCursorPageOf;
    class procedure Chunk(Size: Integer; Proc: TQ.TListProc);
    class procedure Chunk(Size: Integer; Proc: TQ.TListMethod);
    class procedure Each(Proc: TQ.TItemProc; Size: Integer = 1000);
    class procedure Each(Proc: TQ.TItemMethod; Size: Integer = 1000);
    class function Lazy(Size: Integer = 1000): TQ.TLazyList;
    class function Count: Int64;
    class function Sum(const Col: string): Double;
    class function Avg(const Col: string): Double;
    class function Max(const Col: string): TDbValue;
    class function Min(const Col: string): TDbValue;
    class function Pluck(const Col: string): TDbValues;
    class function Pluck(const Col, Key: string): TJson;
    class function Value(const Col: string): TDbValue;

    class function Make: T;
    class function Make(const Pairs: array of TDbValue): T;
    class function Make(Data: TJson): T;
    class function New(const Pairs: array of TDbValue): T;
    class function New(Data: TJson): T;
    class function ForceCreate(const Pairs: array of TDbValue): T;
    class function FirstOrNew(const Attributes: array of TDbValue): T;
    class function FirstOrNew(const Attributes, Values: array of TDbValue): T;
    class function FirstOrCreate(const Attributes: array of TDbValue): T;
    class function FirstOrCreate(const Attributes, Values: array of TDbValue): T;
    class function CreateOrFirst(const Attributes: array of TDbValue): T;
    class function CreateOrFirst(const Attributes, Values: array of TDbValue): T;
    class function UpdateOrCreate(const Attributes, Values: array of TDbValue): T;
    { inserts or updates directly in the database, with updated_at; no events }
    class function Upsert(const Rows: array of TDbValues; const UniqueBy, Columns: array of string): Int64;
    class function Upsert(const Rows: array of TDbValues; const UniqueBy: array of string): Int64;
    { writes the list in a few INSERTs, without events and without reading back the generated keys }
    class procedure InsertMany(List: TList);
    { reads and deletes one by one, with events. Returns how many }
    class function Delete(const Ids: array of TDbValue): Int64; overload;
    class function ForceDelete(const Ids: array of TDbValue): Int64; overload;
    class procedure Truncate;
    { call it in Configure:  AddGlobalScope(AInfo, 'active', Active) }
    class procedure AddGlobalScope(AInfo: TModelInfo; const Name: string; Proc: TQ.TScopeProc);

    { ---- of the object ---- }
    function Delete: Boolean; overload;
    function ForceDelete: Boolean; overload;
    function Fill(const Pairs: array of TDbValue): T;
    function Fill(Data: TJson): T;
    function ForceFill(const Pairs: array of TDbValue): T;
    function ForceFill(Data: TJson): T;
    { copy read from the database now; nil if it no longer exists }
    function Fresh: T;
    { unsaved copy, without key or dates }
    function Replicate: T;
    function Replicate(const Except_: array of string): T;
    function Load(const Relation: string): T;
    function Load(const Relations: array of string): T;
    function Load(const Relation: string; Constraint: TModelQuery): T;
    function LoadMissing(const Relation: string): T;
    function LoadMissing(const Relations: array of string): T;
    function LoadCount(const Relation: string; Constraint: TModelQuery = nil): T;
    function LoadSum(const Relation, Col: string; Constraint: TModelQuery = nil): T;
    function LoadAvg(const Relation, Col: string; Constraint: TModelQuery = nil): T;
    function LoadMin(const Relation, Col: string; Constraint: TModelQuery = nil): T;
    function LoadMax(const Relation, Col: string; Constraint: TModelQuery = nil): T;
    function LoadExists(const Relation: string; Constraint: TModelQuery = nil): T;
    function MakeHidden(const Names: array of string): T;
    function MakeVisible(const Names: array of string): T;
    function SetVisible(const Names: array of string): T;
    function Append(const Names: array of string): T;
  end;
  {$undef FLUENT_DECL}

  { TCustomerObserver = class(TObserver<TCustomer>); register it with TCustomer.Observe(TCustomerObserver) }
  generic TObserver<T> = class(TObserverBase)
  public
    procedure Retrieved(Model: T); virtual;
    procedure Creating(Model: T); virtual;
    procedure Created(Model: T); virtual;
    procedure Updating(Model: T); virtual;
    procedure Updated(Model: T); virtual;
    procedure Saving(Model: T); virtual;
    procedure Saved(Model: T); virtual;
    procedure Deleting(Model: T); virtual;
    procedure Deleted(Model: T); virtual;
    procedure Trashed(Model: T); virtual;
    procedure ForceDeleting(Model: T); virtual;
    procedure ForceDeleted(Model: T); virtual;
    procedure Restoring(Model: T); virtual;
    procedure Restored(Model: T); virtual;
    procedure Replicating(Model: T); virtual;
    procedure CancelEvent;
    procedure Handle(Event: TModelEvent; Model: TModelBase); override;
  end;

var
  { ---- Set at boot by other modules ---- }
  { 'hashed' cast: generates the hash; and tells whether the text already is one }
  HashMake: function(const Value: string): string = nil;
  HashIsHashed: function(const Value: string): Boolean = nil;
  { 'encrypted' cast }
  EncryptValue: function(const Value: string): string = nil;
  DecryptValue: function(const Value: string): string = nil;
  { all events of all models, after the observers (Clermont.Events) }
  ModelEventHook: procedure(Event: TModelEvent; Model: TModelBase) = nil;

function InfoOf(Model: TModelClass): TModelInfo;
{ aliases stored in the *_type columns. Only at boot: MorphMap('post', TPost) }
procedure MorphMap(const Alias_: string; Cls: TModelClass);
{ requires an alias for every type }
procedure EnforceMorphMap;
function GetMorphedModel(const Alias_: string): TModelClass;
function PivotRow(const Id: TDbValue; const Pairs: array of TDbValue): TPivotItem;
{ nothing inside Proc fires model events, in this thread }
procedure WithoutEvents(Proc: TDbProc);
procedure WithoutEvents(Proc: TDbMethod);
{ Turns it on and off in this thread; can be nested. Prefer WithoutEvents }
procedure SuspendEvents(On_: Boolean);
{ undoes any SuspendEvents, UnguardModels and WithoutTimestamps left on in this thread (tests) }
procedure ResetModelThread;
{ Fill starts accepting any field in this thread; used by the seeders }
procedure UnguardModels(On_: Boolean);
{ nothing inside Proc touches updated_at, in this thread }
procedure WithoutTimestamps(Proc: TDbProc);
procedure WithoutTimestamps(Proc: TDbMethod);
{ model:prune: PruneModels([TLog, TSession]) }
function PruneModels(const Models: array of TModelClass): Int64;
function NewUuid7: string;
function NewUlid: string;

implementation

uses
  mormot.core.base, mormot.crypt.core;

const
  JsonDepthError = 'Circular reference while generating JSON';

type
  TMorphEntry = record
    Name: string;
    Cls: TModelClass;
  end;
  TObserverEntry = record
    Cls: TModelClass;
    Observer: TObserverBase;
  end;

  { binds columns of a prepared statement to the class properties }
  TRowMap = class
  public
    { >= 0 property; negatives: below }
    Prop: array of Integer;
    Names: TStringArray;
    Bools: array of Boolean;
    PivotNames: TStringArray;
  end;

  TModelSink = class(TDbSink)
  public
    Info: TModelInfo;
    List: TManagedList;
    One: TModelBase;
    Bools: TStringArray;
    Rel: TRelationDef;
    Map: TRowMap;
    procedure Start(Stmt: TDbStmt); override;
    procedure Row(Cells: PDbCell); override;
  end;

  TModelTextSink = class(TTextSink)
  protected
    function MapKey: Pointer; override;
    procedure Describe(const Col: TDbColumn; var ColumnJson: TColJson); override;
  public
    Info: TModelInfo;
    Bools: TStringArray;
  end;

  { integer or text key }
  TKey = record
    Number: Int64;
    Text: string;
  end;
  { key -> object, open addressing }
  TKeyMap = record
    Text: Boolean;
    Keys: array of TKey;
    Vals: array of TObject;
    Mask: Integer;
    procedure Init(Count: Integer; AText: Boolean);
    function Slot(const Key: TKey): Integer;
  end;

  { event held until the commit }
  TDeferredEvent = class(TManaged)
  public
    Observer: TObserverBase;
    Event: TModelEvent;
    Model: TModelBase;
    destructor Destroy; override;
    procedure Run;
  end;

const
  mcExtra = -1;
  mcPivot = -2;
  mcThrough = -3;
  mcIgnore = -4;
  ThroughCol = 'fw_through_key';
  RowCol = 'fw_row';
  { keys per query when loading relations }
  KeysPerQuery = 1024;

var
  Infos: array[0..255] of TModelInfo;
  InfoLock: TRTLCriticalSection;
  Morphs: array of TMorphEntry;
  MorphsRequired: Boolean;
  AllObservers: array of TObserverEntry;
  NoLazyLoading, NoSilentDiscard: Boolean;

threadvar
  EventsOff, StampsOff, GuardOff: Integer;
  UuidLastMs: Int64;
  UuidSeq: Cardinal;

{ ---------- utilities ---------- }

function BaseName(ClassRef: TClass): string;
begin
  Result := ClassRef.ClassName;
  if (Length(Result) > 1) and (Result[1] = 'T') and (Result[2] in ['A'..'Z']) then System.Delete(Result, 1, 1);
  Result := SnakeCase(Result);
end;

procedure AddName(var Items: TStringArray; const Item: string);
begin
  SetLength(Items, Length(Items) + 1);
  Items[High(Items)] := Item;
end;

function HasName(const Items: TStringArray; const Item: string): Boolean;
var
  Name: string;
begin
  for Name in Items do
    if SameText(Name, Item) or SameText(SnakeCase(Name), Item) or SameText(Name, SnakeCase(Item)) then Exit(True);
  Result := False;
end;

function NowSeconds: TDateTime;
begin
  { no fraction of a second: this is what a DATETIME column stores }
  Result := Trunc(AppNow() * 86400 + 1e-4) / 86400;
end;

{ 48 bits of time and the rest random; within the same millisecond, a counter keeps the order }
procedure TimedBytes(out Hash: THash128);
var
  Ms: Int64;
  Local: TDateTime;
begin
  TAesPrng.Main.FillRandom(@Hash, SizeOf(Hash));
  Local := AppNow();
  Ms := Round((Local - 25569) * 86400000) - Int64(AppUtcOffset(Local)) * 60000;
  if Ms > UuidLastMs then
  begin
    UuidLastMs := Ms;
    UuidSeq := PWord(@Hash[6])^ and $3FF;
  end
  else
  begin
    Inc(UuidSeq);
    if UuidSeq > $FFF then
    begin
      Inc(UuidLastMs);
      UuidSeq := 0;
    end;
  end;
  Ms := UuidLastMs;
  Hash[0] := Byte(Ms shr 40); Hash[1] := Byte(Ms shr 32); Hash[2] := Byte(Ms shr 24);
  Hash[3] := Byte(Ms shr 16); Hash[4] := Byte(Ms shr 8); Hash[5] := Byte(Ms);
end;

function NewUuid7: string;
const
  Hex: array[0..15] of Char = '0123456789abcdef';
var
  Hash: THash128;
  I: Integer;
begin
  TimedBytes(Hash);
  Hash[6] := $70 or (UuidSeq shr 8);
  Hash[7] := Byte(UuidSeq);
  Hash[8] := (Hash[8] and $3F) or $80;
  Result := '';
  for I := 0 to 15 do
  begin
    if I in [4, 6, 8, 10] then Result := Result + '-';
    Result := Result + Hex[Hash[I] shr 4] + Hex[Hash[I] and 15];
  end;
end;

function NewUlid: string;
const
  Digits: array[0..31] of Char = '0123456789abcdefghjkmnpqrstvwxyz';
var
  Hash: THash128;
  I, Bit, Value: Integer;
begin
  TimedBytes(Hash);
  Hash[6] := UuidSeq shr 4;
  Hash[7] := Byte(UuidSeq shl 4) or (Hash[7] and 15);
  Result := '';
  SetLength(Result, 26);
  { 130 bits in groups of 5: the first two are zero }
  for I := 0 to 25 do
  begin
    Value := 0;
    for Bit := I * 5 - 2 to I * 5 + 2 do
    begin
      Value := Value shl 1;
      if (Bit >= 0) and (Hash[Bit shr 3] and ($80 shr (Bit and 7)) <> 0) then Value := Value or 1;
    end;
    Result[I + 1] := Digits[Value];
  end;
end;

procedure MorphMap(const Alias_: string; Cls: TModelClass);
var
  I: Integer;
begin
  EnterCriticalSection(InfoLock);
  try
    for I := 0 to High(Morphs) do
      if Morphs[I].Name = Alias_ then
      begin
        Morphs[I].Cls := Cls;
        Exit;
      end;
    SetLength(Morphs, Length(Morphs) + 1);
    Morphs[High(Morphs)].Name := Alias_;
    Morphs[High(Morphs)].Cls := Cls;
  finally
    LeaveCriticalSection(InfoLock);
  end;
end;

procedure EnforceMorphMap;
begin
  MorphsRequired := True;
end;

function MorphNameOf(Cls: TClass): string;
var
  I: Integer;
begin
  for I := 0 to High(Morphs) do
    if Morphs[I].Cls = Cls then Exit(Morphs[I].Name);
  if MorphsRequired then
    raise EModel.Create('Missing MorphMap for ' + Cls.ClassName);
  Result := Cls.ClassName;
end;

function GetMorphedModel(const Alias_: string): TModelClass;
var
  I: Integer;
  Info: TModelInfo;
begin
  for I := 0 to High(Morphs) do
    if Morphs[I].Name = Alias_ then Exit(Morphs[I].Cls);
  if not MorphsRequired then
    for I := 0 to High(Infos) do
    begin
      Info := Infos[I];
      while Info <> nil do
      begin
        if Info.Cls.ClassName = Alias_ then Exit(Info.Cls);
        Info := Info.FNext;
      end;
    end;
  raise EModel.Create('Unknown polymorphic type: ' + Alias_ + '. Register it with MorphMap');
end;

procedure WithoutEvents(Proc: TDbProc);
begin
  Inc(EventsOff);
  try
    Proc();
  finally
    Dec(EventsOff);
  end;
end;

procedure WithoutEvents(Proc: TDbMethod);
begin
  Inc(EventsOff);
  try
    Proc();
  finally
    Dec(EventsOff);
  end;
end;

procedure SuspendEvents(On_: Boolean);
begin
  if On_ then Inc(EventsOff) else Dec(EventsOff);
end;

procedure ResetModelThread;
begin
  EventsOff := 0;
  StampsOff := 0;
  GuardOff := 0;
end;

procedure UnguardModels(On_: Boolean);
begin
  if On_ then Inc(GuardOff) else Dec(GuardOff);
end;

procedure WithoutTimestamps(Proc: TDbProc);
begin
  Inc(StampsOff);
  try
    Proc();
  finally
    Dec(StampsOff);
  end;
end;

procedure WithoutTimestamps(Proc: TDbMethod);
begin
  Inc(StampsOff);
  try
    Proc();
  finally
    Dec(StampsOff);
  end;
end;

function PruneModels(const Models: array of TModelClass): Int64;
var
  Model: TModelClass;
begin
  Result := 0;
  for Model in Models do Inc(Result, Model.Prune);
end;

{$i clermont.orm.relation.inc}
{$i clermont.orm.info.inc}
{$i clermont.orm.props.inc}
{$i clermont.orm.model.inc}
{$i clermont.orm.model.attributes.inc}
{$i clermont.orm.model.relations.inc}
{$i clermont.orm.model.boot.inc}
{$i clermont.orm.rows.inc}
{$i clermont.orm.load.inc}
{$i clermont.orm.query.inc}
{$i clermont.orm.query.relations.inc}
{$i clermont.orm.query.read.inc}
{$i clermont.orm.query.write.inc}
{$i clermont.orm.collection.inc}
{$i clermont.orm.typed.collection.inc}
{$i clermont.orm.typed.query.inc}
{$i clermont.orm.typed.model.inc}

procedure FreeAll;
var
  I: Integer;
  Info: TModelInfo;
begin
  for I := 0 to High(Infos) do
    while Infos[I] <> nil do
    begin
      Info := Infos[I];
      Infos[I] := Info.FNext;
      Info.Free;
    end;
  for I := 0 to High(AllObservers) do AllObservers[I].Observer.Free;
  AllObservers := nil;
end;

initialization
  InitCriticalSection(InfoLock);

finalization
  FreeAll;
  DoneCriticalSection(InfoLock);

end.
