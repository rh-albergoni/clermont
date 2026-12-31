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
    function WherePivot(const Col: string; const V: TDbValue): TRelationDef;
    { HasOneThrough/HasManyThrough: column in the final model and key of the intermediate one }
    function SecondKey(const Col: string): TRelationDef;
    function SecondLocalKey(const Col: string): TRelationDef;
    { filters and order that always apply }
    function Where(const Col: string; const V: TDbValue): TRelationDef;
    function Where(const Col, Op: string; const V: TDbValue): TRelationDef;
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
    procedure Default(const Prop: string; const V: TDbValue);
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
    procedure PerPage(N: Integer);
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
    function WriteJson(var W: TJsonWriter; Depth: Integer): Boolean; override;
    property Values[const Name: string]: TDbValue read GetValue; default;
    property Table: string read FTable;
  end;

  { row for Attach, Sync and Toggle: an id, or PivotRow(id, ['active', True]) }
  TPivotItem = record
    Id: TDbValue;
    Pairs: TDbValues;
    class operator := (V: Int64): TPivotItem;
    class operator := (const V: string): TPivotItem;
    class operator := (const V: TDbValue): TPivotItem;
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
    procedure InitRelation(R: TRelationDef; Parent: TModelBase);
    function Bind(R: TRelationDef; Existence: Boolean): string;
    procedure AddPivotCols(R: TRelationDef);
    function RelationSub(R: TRelationDef; Constraint: TModelQuery): TModelQuery;
    function EmbedModel(Sub: TModelQuery; const Cols: string; out P: TDbValues): string;
    procedure NeedParent(const What: string);
    procedure NeedPivot(const What: string);
    function PivotQuery: TBuilder;
    function ParentKey: TDbValue;
    procedure InsertPivots(const Items: array of TPivotItem; const Shared_: TDbValues);
    procedure TouchPivot;
    procedure FillRelation(M: TModelBase);
    procedure AddPivotRule(const Col, Op: string; const V: TDbValue);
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
    procedure DoWhereRelation(const Bool, Relation, Col, Op: string; const V: TDbValue; Negate: Boolean);
    procedure DoWhereBelongsTo(const Bool: string; Owner: TModelBase; const Relation: string);
    procedure DoWhereBelongsTo(const Bool: string; Owners: TModelCollection; const Relation: string);
    procedure DoWhereAttachedTo(const Bool: string; Model: TModelBase; const Relation: string);
    procedure DoHasMorph(const Bool, Relation: string; const Types: array of TModelClass; Constraint: TModelQuery; Negate: Boolean);
    procedure DoMorphedTo(const Bool, Relation: string; Owner: TModelBase; Negate: Boolean);
    procedure DoWhereKey(const Key: TDbValue);
    procedure DoWhereKeys(const Keys: array of TDbValue; Negate: Boolean);
    procedure DoWithAttributes(const Pairs: array of TDbValue; AsConditions: Boolean);
    procedure DoWherePivot(const Bool, Col, Op: string; const V: TDbValue);
    procedure DoWherePivotIn(const Col: string; const V: array of TDbValue; Negate: Boolean);
    procedure DoWherePivotNull(const Col: string; Negate: Boolean);
    procedure DoOrderByPivot(const Col, Direction: string);
    procedure DoWithPivotValue(const Col: string; const V: TDbValue);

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
    function Model(I: Integer): TModelBase;
    procedure DoWhere(Out_: TModelCollection; const Col, Op: string; const V: TDbValue);
    procedure DoWhereIn(Out_: TModelCollection; const Col: string; const V: array of TDbValue; Negate: Boolean);
    procedure DoSort(const Col: string; Desc: Boolean);
    procedure DoUnique(Out_: TModelCollection; const Col: string);
    procedure DoSlice(Out_: TModelCollection; From, N: Integer);
    procedure DoKeys(Out_: TModelCollection; const Keys: array of TDbValue; Negate: Boolean);
    procedure DoDiff(Out_, Other: TModelCollection; Negate: Boolean);
    procedure DoCopy(Out_: TModelCollection; Reverse_: Boolean);
    procedure DoGroup(Map: TModelMap; const Col: string; Single_: Boolean);
    procedure DoFresh(Out_: TModelCollection);
  public
    constructor Create; virtual;
    function ItemClass: TModelClass;
    { query by the keys of this collection: L.ToQuery.Update(['active', False]) }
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
    function Contains(const Col: string; const V: TDbValue): Boolean;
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
    function WriteJson(var W: TJsonWriter; Depth: Integer): Boolean; override;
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
        function At(I: Integer): TCollection;
        function Get(const Key: TDbValue): TCollection;
        property Items[const Key: TDbValue]: TCollection read Get; default;
      end;
      TKeyed = class(TModelMap)
      public
        function At(I: Integer): T;
        function Get(const Key: TDbValue): T;
        property Items[const Key: TDbValue]: T read Get; default;
      end;
  protected
    class function DefaultClass: TModelClass; override;
  public
    function At(I: Integer): T;
    function GetEnumerator: TEnum;
    { nil if empty }
    function First: T;
    function First(Test: TTest): T;
    function First(Test: TTestMethod): T;
    function Last: T;
    function Find(const Key: TDbValue): T;
    { 404 if it is not in the collection }
    function FindOrFail(const Key: TDbValue): T;
    function FirstWhere(const Col: string; const V: TDbValue): T;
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
    function Where(const Col: string; const V: TDbValue): TCollection;
    function Where(const Col, Op: string; const V: TDbValue): TCollection;
    function WhereIn(const Col: string; const V: array of TDbValue): TCollection;
    function WhereNotIn(const Col: string; const V: array of TDbValue): TCollection;
    function WhereNull(const Col: string): TCollection;
    function WhereNotNull(const Col: string): TCollection;
    function SortBy(const Col: string): TCollection;
    function SortByDesc(const Col: string): TCollection;
    function GroupBy(const Col: string): TGroups;
    function KeyBy(const Col: string): TKeyed;
    function Unique(const Col: string = ''): TCollection;
    function Chunk(Size: Integer): TChunks;
    function Take(N: Integer): TCollection;
    function Skip(N: Integer): TCollection;
    function Slice(From, N: Integer): TCollection;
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

  { Typed pages:  for C in TCustomer.Paginate(20).Items do }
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
    function WherePivot(const Col: string; const V: TDbValue): TQuery;
    function WherePivot(const Col, Op: string; const V: TDbValue): TQuery;
    function OrWherePivot(const Col, Op: string; const V: TDbValue): TQuery;
    function WherePivotIn(const Col: string; const V: array of TDbValue): TQuery;
    function WherePivotNotIn(const Col: string; const V: array of TDbValue): TQuery;
    function WherePivotNull(const Col: string): TQuery;
    function WherePivotNotNull(const Col: string): TQuery;
    function OrderByPivot(const Col: string; const Direction: string = 'asc'): TQuery;
    function OrderByPivotDesc(const Col: string): TQuery;
    { filters and also writes this value in Attach/New }
    function WithPivotValue(const Col: string; const V: TDbValue): TQuery;

    function Clone: TQuery;
    function Get: TList;
    { nil if not found }
    function First: T;
    { 404 if not found }
    function FirstOrFail: T;
    function FirstWhere(const Col: string; const V: TDbValue): T;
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
    { for C in TCustomer.Lazy do ... }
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
    procedure SnapshotAt(I: Integer);
    function IsNullAt(I: Integer): Boolean;
    function IsEmptyNull(I: Integer): Boolean;
    function IsDirtyAt(I: Integer): Boolean;
    function ValueAt(I: Integer; Raw: Boolean = False): TDbValue;
    function OrigAt(I: Integer): TDbValue;
    procedure Assign(I: Integer; const V: TDbValue);
    procedure SetNow(I: Integer);
    procedure SetStampsForInsert;
    procedure ApplyHash;
    function IsUnset(I: Integer): Boolean;
    procedure SetExtra(const Name: string; const V: TDbValue; IsBool: Boolean);
    procedure SetRelated(R: TRelationDef; Obj: TObject);
    function GetRelated(R: TRelationDef): TObject;
    function IsLoaded(R: TRelationDef): Boolean;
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
    function WriteJson(var W: TJsonWriter; Depth: Integer): Boolean; override;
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
    procedure SetAttribute(const Name: string; const V: TDbValue);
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
    class function FirstWhere(const Col: string; const V: TDbValue): T;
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
    { call it in Configure:  AddGlobalScope(M, 'active', Active) }
    class procedure AddGlobalScope(M: TModelInfo; const Name: string; Proc: TQ.TScopeProc);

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

function InfoOf(C: TModelClass): TModelInfo;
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
    procedure Describe(const Col: TDbColumn; var R: TColJson); override;
  public
    Info: TModelInfo;
    Bools: TStringArray;
  end;

  { integer or text key }
  TKey = record
    N: Int64;
    T: string;
  end;
  { key -> object, open addressing }
  TKeyMap = record
    Text: Boolean;
    Keys: array of TKey;
    Vals: array of TObject;
    Mask: Integer;
    procedure Init(Count: Integer; AText: Boolean);
    function Slot(const K: TKey): Integer;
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

function BaseName(C: TClass): string;
begin
  Result := C.ClassName;
  if (Length(Result) > 1) and (Result[1] = 'T') and (Result[2] in ['A'..'Z']) then System.Delete(Result, 1, 1);
  Result := SnakeCase(Result);
end;

procedure AddName(var L: TStringArray; const Item: string);
begin
  SetLength(L, Length(L) + 1);
  L[High(L)] := Item;
end;

function HasName(const L: TStringArray; const Item: string): Boolean;
var
  N: string;
begin
  for N in L do
    if SameText(N, Item) or SameText(SnakeCase(N), Item) or SameText(N, SnakeCase(Item)) then Exit(True);
  Result := False;
end;

function NowSeconds: TDateTime;
begin
  { no fraction of a second: this is what a DATETIME column stores }
  Result := Trunc(AppNow() * 86400 + 1e-4) / 86400;
end;

{ 48 bits of time and the rest random; within the same millisecond, a counter keeps the order }
procedure TimedBytes(out B: THash128);
var
  Ms: Int64;
  Local: TDateTime;
begin
  TAesPrng.Main.FillRandom(@B, SizeOf(B));
  Local := AppNow();
  Ms := Round((Local - 25569) * 86400000) - Int64(AppUtcOffset(Local)) * 60000;
  if Ms > UuidLastMs then
  begin
    UuidLastMs := Ms;
    UuidSeq := PWord(@B[6])^ and $3FF;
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
  B[0] := Byte(Ms shr 40); B[1] := Byte(Ms shr 32); B[2] := Byte(Ms shr 24);
  B[3] := Byte(Ms shr 16); B[4] := Byte(Ms shr 8); B[5] := Byte(Ms);
end;

function NewUuid7: string;
const
  Hex: array[0..15] of Char = '0123456789abcdef';
var
  B: THash128;
  I: Integer;
begin
  TimedBytes(B);
  B[6] := $70 or (UuidSeq shr 8);
  B[7] := Byte(UuidSeq);
  B[8] := (B[8] and $3F) or $80;
  Result := '';
  for I := 0 to 15 do
  begin
    if I in [4, 6, 8, 10] then Result := Result + '-';
    Result := Result + Hex[B[I] shr 4] + Hex[B[I] and 15];
  end;
end;

function NewUlid: string;
const
  Digits: array[0..31] of Char = '0123456789abcdefghjkmnpqrstvwxyz';
var
  B: THash128;
  I, Bit, V: Integer;
begin
  TimedBytes(B);
  B[6] := UuidSeq shr 4;
  B[7] := Byte(UuidSeq shl 4) or (B[7] and 15);
  Result := '';
  SetLength(Result, 26);
  { 130 bits in groups of 5: the first two are zero }
  for I := 0 to 25 do
  begin
    V := 0;
    for Bit := I * 5 - 2 to I * 5 + 2 do
    begin
      V := V shl 1;
      if (Bit >= 0) and (B[Bit shr 3] and ($80 shr (Bit and 7)) <> 0) then V := V or 1;
    end;
    Result[I + 1] := Digits[V];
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
  M: TModelInfo;
begin
  for I := 0 to High(Morphs) do
    if Morphs[I].Name = Alias_ then Exit(Morphs[I].Cls);
  if not MorphsRequired then
    for I := 0 to High(Infos) do
    begin
      M := Infos[I];
      while M <> nil do
      begin
        if M.Cls.ClassName = Alias_ then Exit(M.Cls);
        M := M.FNext;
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
  C: TModelClass;
begin
  Result := 0;
  for C in Models do Inc(Result, C.Prune);
end;

{ ---------- TPivot / TPivotItem ---------- }

function TPivot.GetValue(const Name: string): TDbValue;
var
  I: Integer;
begin
  for I := 0 to High(FNames) do
    if SameText(FNames[I], Name) then Exit(FValues[I]);
  raise EModel.CreateFmt('Table %s did not return column %s: use WithPivot', [FTable, Name]);
end;

{ strips trailing zeros: 10.5000 -> 10.5 }
procedure WriteDecimal(var W: TJsonWriter; const S: string);
var
  N: Integer;
begin
  N := Length(S);
  if Pos('.', S) > 0 then
  begin
    while S[N] = '0' do Dec(N);
    if S[N] = '.' then Dec(N);
  end;
  W.Raw(PChar(S), N);
end;

procedure WriteValue(var W: TJsonWriter; const V: TDbValue; AsBool: Boolean);
begin
  case V.Kind of
    dkNull: W.Null;
    dkBool: if V.I <> 0 then W.Add('true') else W.Add('false');
    dkInt:
      if not AsBool then W.Int(V.I)
      else if V.I <> 0 then W.Add('true')
      else W.Add('false');
    dkUInt: W.Add(V.AsText);
    dkFloat: W.Float(V.D);
    dkDecimal: WriteDecimal(W, V.S);
    dkDate: W.DateOnly(V.D);
    dkDateTime: W.Date(V.D);
    dkJson: W.Add(V.S);
  else
    W.Text(V.AsText);
  end;
end;

function TPivot.WriteJson(var W: TJsonWriter; Depth: Integer): Boolean;
var
  I: Integer;
begin
  Result := True;
  W.Ch('{');
  for I := 0 to High(FNames) do
  begin
    if I > 0 then W.Ch(',');
    W.Text(FNames[I]);
    W.Ch(':');
    WriteValue(W, FValues[I], False);
  end;
  W.Ch('}');
end;

class operator TPivotItem.:= (V: Int64): TPivotItem;
begin
  Result.Id := V;
  Result.Pairs := nil;
end;

class operator TPivotItem.:= (const V: string): TPivotItem;
begin
  Result.Id := V;
  Result.Pairs := nil;
end;

class operator TPivotItem.:= (const V: TDbValue): TPivotItem;
begin
  Result.Id := V;
  Result.Pairs := nil;
end;

function PivotRow(const Id: TDbValue; const Pairs: array of TDbValue): TPivotItem;
begin
  Result.Id := Id;
  Result.Pairs := Clermont.Db.Driver.DbParams(Pairs);
end;

{ ---------- TRelationDef ---------- }

procedure TRelationDef.Fail(const Msg: string);
begin
  raise EModel.Create(FOwner.Cls.ClassName + '.' + FName + ': ' + Msg);
end;

function TRelationDef.Many: Boolean;
begin
  Result := FKind in [rkHasMany, rkBelongsToMany, rkHasManyThrough, rkMorphMany, rkMorphToMany, rkMorphedByMany];
end;

function TRelationDef.HasPivot: Boolean;
begin
  Result := FKind in [rkBelongsToMany, rkMorphToMany, rkMorphedByMany];
end;

function TRelationDef.PivotCol(const Col: string): string;
begin
  Result := FQTable + '.' + QuoteName(FOwner.Db.Dialect, Col);
end;

function TRelationDef.ForeignKey(const Col: string): TRelationDef;
begin
  FForeignKey := Col;
  Result := Self;
end;

function TRelationDef.LocalKey(const Col: string): TRelationDef;
begin
  FLocalKey := Col;
  Result := Self;
end;

function TRelationDef.Table(const Name: string): TRelationDef;
begin
  FTable := Name;
  Result := Self;
end;

function TRelationDef.RelatedPivotKey(const Col: string): TRelationDef;
begin
  FRelatedKey := Col;
  Result := Self;
end;

function TRelationDef.WithPivot(const Cols: array of string): TRelationDef;
var
  C: string;
begin
  for C in Cols do AddName(FPivotCols, C);
  Result := Self;
end;

function TRelationDef.WithTimestamps: TRelationDef;
begin
  FPivotTimestamps := True;
  AddName(FPivotCols, 'created_at');
  AddName(FPivotCols, 'updated_at');
  Result := Self;
end;

function TRelationDef.PivotAs(const Name: string): TRelationDef;
begin
  FPivotName := Name;
  Result := Self;
end;

function TRelationDef.WherePivot(const Col: string; const V: TDbValue): TRelationDef;
begin
  Where(Col, V);
  FRules[High(FRules)].Pivot := True;
  Result := Self;
end;

function TRelationDef.SecondKey(const Col: string): TRelationDef;
begin
  FSecondKey := Col;
  Result := Self;
end;

function TRelationDef.SecondLocalKey(const Col: string): TRelationDef;
begin
  FSecondLocalKey := Col;
  Result := Self;
end;

function TRelationDef.Where(const Col: string; const V: TDbValue): TRelationDef;
begin
  Result := Where(Col, '=', V);
end;

function TRelationDef.Where(const Col, Op: string; const V: TDbValue): TRelationDef;
var
  N: Integer;
begin
  N := Length(FRules);
  SetLength(FRules, N + 1);
  FRules[N].Col := Col;
  FRules[N].Op := Op;
  FRules[N].Value := V;
  Result := Self;
end;

function TRelationDef.OrderBy(const Col: string): TRelationDef;
begin
  SetLength(FOrders, Length(FOrders) + 1);
  FOrders[High(FOrders)].Col := Col;
  Result := Self;
end;

function TRelationDef.OrderByDesc(const Col: string): TRelationDef;
begin
  Result := OrderBy(Col);
  FOrders[High(FOrders)].Desc := True;
end;

function TRelationDef.WithTrashed: TRelationDef;
begin
  if FKind = rkMorphTo then Fail('WithTrashed does not apply to MorphTo');
  FWithTrashed := True;
  Result := Self;
end;

function TRelationDef.LatestOfMany(const Col: string): TRelationDef;
begin
  FOfManySet := True;
  FOfMany := Col;
  FOfManyDesc := True;
  Result := Self;
end;

function TRelationDef.OldestOfMany(const Col: string): TRelationDef;
begin
  Result := LatestOfMany(Col);
  FOfManyDesc := False;
end;

function TRelationDef.OfMany(const Col, Aggregate: string): TRelationDef;
begin
  if not SameText(Aggregate, 'max') and not SameText(Aggregate, 'min') then Fail('OfMany accepts max or min');
  Result := LatestOfMany(Col);
  FOfManyDesc := SameText(Aggregate, 'max');
end;

function TRelationDef.WithDefault: TRelationDef;
begin
  FDefault := True;
  Result := Self;
end;

function TRelationDef.WithDefault(const Pairs: array of TDbValue): TRelationDef;
begin
  FDefaultPairs := Clermont.Db.Driver.DbParams(Pairs);
  FDefault := True;
  Result := Self;
end;

function TRelationDef.Chaperone: TRelationDef;
begin
  FChaperone := True;
  Result := Self;
end;

{ uses the conventions to fill in what depends on both models; on first use, because they may refer to each other }
procedure TRelationDef.Resolve;
var
  A, B: string;

  function PropIn(M: TModelInfo; const Col, What: string): Integer;
  begin
    Result := M.PropOf(Col);
    if Result < 0 then Fail(Format('%s has no column %s (%s)', [M.Cls.ClassName, Col, What]));
  end;

begin
  if FReady <> 0 then Exit;
  EnterCriticalSection(InfoLock);
  try
    if FReady <> 0 then Exit;
    if FKind = rkMorphTo then
    begin
      FParentProp := PropIn(FOwner, FMorphId, 'owner id');
      FTypeProp := PropIn(FOwner, FMorphType, 'owner type');
      WriteBarrier;
      FReady := 1;
      Exit;
    end;
    FTargetInfo := InfoOf(FTarget);
    if (FTargetInfo.Db <> FOwner.Db) and (FKind in [rkBelongsToMany, rkMorphToMany, rkMorphedByMany, rkHasOneThrough, rkHasManyThrough]) then
      Fail('both models must use the same connection');
    A := BaseName(FOwner.Cls);
    B := BaseName(FTarget);
    if FKind <> rkBelongsTo then
    begin
      if FLocalKey = '' then FLocalKey := FOwner.KeyColumn;
      FParentProp := PropIn(FOwner, FLocalKey, 'local key');
    end;
    case FKind of
      rkHasOne, rkHasMany:
        begin
          if FForeignKey = '' then FForeignKey := A + '_id';
          FChildProp := PropIn(FTargetInfo, FForeignKey, 'foreign key');
        end;
      rkBelongsTo:
        begin
          FParentProp := PropIn(FOwner, FForeignKey, 'foreign key');
          if FLocalKey = '' then FLocalKey := FTargetInfo.KeyColumn;
          FChildProp := PropIn(FTargetInfo, FLocalKey, 'owner key');
        end;
      rkMorphOne, rkMorphMany:
        begin
          FChildProp := PropIn(FTargetInfo, FMorphId, 'owner id');
          PropIn(FTargetInfo, FMorphType, 'owner type');
          FMorphValue := MorphNameOf(FOwner.Cls);
        end;
      rkHasOneThrough, rkHasManyThrough:
        begin
          FThroughInfo := InfoOf(FThrough);
          if FForeignKey = '' then FForeignKey := A + '_id';
          if FSecondKey = '' then FSecondKey := BaseName(FThrough) + '_id';
          if FSecondLocalKey = '' then FSecondLocalKey := FThroughInfo.KeyColumn;
          FQTable := FThroughInfo.QTable;
          if (FThroughInfo.QTable = FTargetInfo.QTable) or (FThroughInfo.QTable = FOwner.QTable) then
            FQTable := FOwner.Db.Dialect.Quote('fw_through');
        end;
      rkBelongsToMany:
        begin
          if FTable = '' then
            if CompareStr(A, B) < 0 then FTable := A + '_' + B else FTable := B + '_' + A;
          if FForeignKey = '' then FForeignKey := A + '_id';
          if FRelatedKey = '' then FRelatedKey := B + '_id';
        end;
      rkMorphToMany:
        begin
          if FTable = '' then FTable := PluralName(FMorphName);
          if FForeignKey = '' then FForeignKey := FMorphId;
          if FRelatedKey = '' then FRelatedKey := B + '_id';
          FMorphValue := MorphNameOf(FOwner.Cls);
        end;
      rkMorphedByMany:
        begin
          if FTable = '' then FTable := PluralName(FMorphName);
          if FForeignKey = '' then FForeignKey := A + '_id';
          if FRelatedKey = '' then FRelatedKey := FMorphId;
          FMorphValue := MorphNameOf(FTarget);
        end;
    end;
    if HasPivot then FQTable := QuoteName(FOwner.Db.Dialect, FTable);
    WriteBarrier;
    FReady := 1;
  finally
    LeaveCriticalSection(InfoLock);
  end;
end;

{ ---------- TModelInfo ---------- }

destructor TModelInfo.Destroy;
var
  R: TRelationDef;
begin
  for R in Relations do R.Free;
  inherited Destroy;
end;

function TModelInfo.PropOf(const NameOrCol: string): Integer;
begin
  for Result := 0 to High(Props) do
    if Props[Result].Col = NameOrCol then Exit;
  for Result := 0 to High(Props) do
    if SameText(Props[Result].Name, NameOrCol) or SameText(Props[Result].Col, NameOrCol) then Exit;
  Result := -1;
end;

function TModelInfo.NeedProp(const Name: string): Integer;
begin
  Result := PropOf(Name);
  if Result < 0 then raise EModel.CreateFmt('%s has no property %s', [Cls.ClassName, Name]);
end;

function TModelInfo.FindRelation(const Name: string): TRelationDef;
begin
  for Result in Relations do
    if SameText(Result.FName, Name) or SameText(Result.FSnake, Name) then Exit;
  Result := nil;
end;

function TModelInfo.Relation(const Name: string): TRelationDef;
begin
  Result := FindRelation(Name);
  if Result = nil then raise EModel.CreateFmt('%s has no relation %s', [Cls.ClassName, Name]);
  Result.Resolve;
end;

function TModelInfo.UsesSoftDeletes: Boolean;
begin
  Result := FDeleted >= 0;
end;

function TModelInfo.KeyColumn: string;
begin
  if FKey < 0 then raise EModel.Create(Cls.ClassName + ' has no primary key');
  Result := Props[FKey].Col;
end;

function TModelInfo.KeyType: string;
begin
  if Props[NeedProp(KeyColumn)].Kind <> pkText then Result := 'int'
  else if FUlid then Result := 'ulid'
  else Result := 'uuid';
end;

function TModelInfo.DeletedAtColumn: string;
begin
  if FDeleted < 0 then raise EModel.Create(Cls.ClassName + ' does not use soft delete');
  Result := Props[FDeleted].Col;
end;

procedure TModelInfo.Pend(const Names: array of string; Op: Integer);
var
  N: string;
begin
  for N in Names do
  begin
    SetLength(FPending, Length(FPending) + 1);
    FPending[High(FPending)].Name := N;
    Integer(FPending[High(FPending)].Op) := Op;
  end;
end;

procedure TModelInfo.Table(const Name: string);
begin
  TableName := Name;
end;

procedure TModelInfo.Connection(const Name: string);
begin
  FConnection := Name;
end;

procedure TModelInfo.PrimaryKey(const Prop: string);
begin
  FKeyName := Prop;
end;

procedure TModelInfo.WithoutIncrementing;
begin
  FIncrementing := False;
end;

procedure TModelInfo.HasUuids;
begin
  HasUuids([FKeyName]);
end;

procedure TModelInfo.HasUuids(const Names: array of string);
var
  N: string;
begin
  for N in Names do AddName(FUniqueNames, N);
end;

procedure TModelInfo.HasUlids;
begin
  FUlid := True;
  HasUuids;
end;

procedure TModelInfo.HasUlids(const Names: array of string);
begin
  FUlid := True;
  HasUuids(Names);
end;

procedure TModelInfo.Column(const Prop, Col: string);
begin
  Pend([Prop], Ord(poColumn));
  FPending[High(FPending)].Arg := Col;
end;

procedure TModelInfo.Timestamps(const CreatedProp, UpdatedProp: string);
begin
  FCreatedName := CreatedProp;
  FUpdatedName := UpdatedProp;
end;

procedure TModelInfo.WithoutTimestamps;
begin
  FTimestamps := False;
end;

procedure TModelInfo.SoftDeletes(const Prop: string);
begin
  FDeletedName := Prop;
end;

procedure TModelInfo.Fillable(const Names: array of string);
begin
  FFillableSet := True;
  Pend(Names, Ord(poFillable));
end;

procedure TModelInfo.Guarded(const Names: array of string);
begin
  FUnguarded := True;
  Pend(Names, Ord(poGuarded));
end;

procedure TModelInfo.Unguarded;
begin
  FUnguarded := True;
end;

procedure TModelInfo.Hidden(const Names: array of string);
begin
  Pend(Names, Ord(poHidden));
end;

procedure TModelInfo.Visible(const Names: array of string);
begin
  FVisibleSet := True;
  Pend(Names, Ord(poVisible));
end;

procedure TModelInfo.Appends(const Names: array of string);
begin
  Pend(Names, Ord(poAppend));
end;

procedure TModelInfo.Cast(const Prop, Kind: string);
begin
  Pend([Prop], Ord(poCast));
  FPending[High(FPending)].Arg := Kind;
end;

procedure TModelInfo.Casts(const Pairs: array of string);
var
  I: Integer;
begin
  if Odd(Length(Pairs)) then raise EModel.Create('Casts expects pairs: property, type');
  for I := 0 to High(Pairs) div 2 do Cast(Pairs[I * 2], Pairs[I * 2 + 1]);
end;

procedure TModelInfo.Default(const Prop: string; const V: TDbValue);
begin
  Pend([Prop], Ord(poDefault));
  FPending[High(FPending)].Value := V;
end;

procedure TModelInfo.DateFormat(const Format: string);
begin
  FDateFormat := Format;
end;

procedure TModelInfo.Aggregate(const Prop: string);
begin
  Pend([Prop], Ord(poExtra));
end;

procedure TModelInfo.Touches(const Relations_: array of string);
var
  N: string;
begin
  for N in Relations_ do AddName(FTouches, N);
end;

procedure TModelInfo.Include(const Relations_: array of string);
var
  N: string;
begin
  for N in Relations_ do AddName(FIncludes, N);
end;

procedure TModelInfo.PerPage(N: Integer);
begin
  FPerPage := N;
end;

procedure TModelInfo.RouteKey(const Prop: string);
begin
  FRouteKey := Prop;
end;

procedure TModelInfo.GlobalScope(const Name: string; Proc: CodePointer);
begin
  SetLength(FScopes, Length(FScopes) + 1);
  FScopes[High(FScopes)].Name := Name;
  FScopes[High(FScopes)].Proc := Proc;
end;

function EnumNames(T: PTypeInfo): TStringArray;
var
  D: PTypeData;
  I: Integer;
begin
  D := GetTypeData(T);
  Result := nil;
  if D^.MinValue <> 0 then raise EModel.Create('Enum must start at zero: ' + T^.Name);
  SetLength(Result, D^.MaxValue + 1);
  for I := 0 to D^.MaxValue do Result[I] := GetEnumName(T, I);
end;

{ Field arrives as TClass(nil).FField: the address is the position of the field itself }
procedure TModelInfo.AddNullable(const Prop: string; T_: PTypeInfo; Size: Integer; Offset: Pointer);
var
  P: TModelProp;
  I, J: Integer;
begin
  if PtrUInt(Offset) > 1 shl 20 then
    raise EModel.CreateFmt('Use Model.Nullable<Type>(''%s'', %s(nil).F%s)', [Prop, Cls.ClassName, Prop]);
  if PropOf(Prop) >= 0 then raise EModel.Create('Duplicate property: ' + Prop);
  P := System.Default(TModelProp);
  P.Name := Prop;
  P.Col := SnakeCase(Prop);
  case T_^.Kind of
    tkInt64, tkQWord: P.Kind := pkInt64;
    tkInteger:
      if GetTypeData(T_)^.OrdType = otSLong then P.Kind := pkInt32
      else raise EModel.CreateFmt('%s.%s: use TNullable<Integer> or <Int64>', [Cls.ClassName, Prop]);
    tkBool: P.Kind := pkBool;
    tkAString: P.Kind := pkText;
    tkEnumeration:
      begin
        P.Kind := pkEnum;
        P.Names := EnumNames(T_);
      end;
    tkFloat:
      if T_ = TypeInfo(TDateTime) then P.Kind := pkDateTime
      else if T_ = TypeInfo(TDate) then P.Kind := pkDate
      else if GetTypeData(T_)^.FloatType = ftCurr then P.Kind := pkMoney
      else if GetTypeData(T_)^.FloatType = ftDouble then P.Kind := pkDouble
      else raise EModel.CreateFmt('%s.%s: use TNullable<Double> or <Currency>', [Cls.ClassName, Prop]);
  else
    raise EModel.CreateFmt('%s.%s: type not supported in TNullable', [Cls.ClassName, Prop]);
  end;
  P.Size := Size;
  P.Direct := True;
  P.IsNullable := True;
  P.Offset := PtrUInt(Offset);
  P.HasOffset := P.Offset + PtrUInt(Size); { FHas comes right after FValue }
  { goes in the order in which the field was declared }
  I := 0;
  while (I < Length(Props)) and (not Props[I].Direct or (Props[I].Offset < P.Offset)) do Inc(I);
  SetLength(Props, Length(Props) + 1);
  for J := High(Props) downto I + 1 do Props[J] := Props[J - 1];
  Props[I] := P;
end;

generic procedure TModelInfo.Nullable<T>(const Prop: string; var Field: specialize TNullable<T>);
begin
  AddNullable(Prop, TypeInfo(T), SizeOf(T), @Field);
end;

function TModelInfo.AddRelation(const Name: string; Kind: TRelationKind; ATarget: TModelClass): TRelationDef;
begin
  Result := FindRelation(Name);
  if Result = nil then
  begin
    if Length(Relations) >= 64 then raise EModel.Create('Too many relations in ' + Cls.ClassName);
    Result := TRelationDef.Create;
    SetLength(Relations, Length(Relations) + 1);
    Relations[High(Relations)] := Result;
    Result.FOwner := Self;
    Result.FIndex := High(Relations);
    Result.FName := Name;
    Result.FSnake := SnakeCase(Name);
    Result.FPrefix := JsonString(Result.FSnake) + ':';
    Result.FOffset := -1;
    Result.FListClass := TModelCollection;
    Result.FPivotName := 'pivot';
  end;
  Result.FAuto := False;
  Result.FKind := Kind;
  if ATarget <> nil then
  begin
    if (Result.FTarget <> nil) and (Result.FOffset >= 0) and not ATarget.InheritsFrom(Result.FTarget) then
      Result.Fail('the property is of type ' + Result.FTarget.ClassName + ', not ' + ATarget.ClassName);
    Result.FTarget := ATarget;
  end;
end;

function TModelInfo.HasOne(const Name: string; Target: TModelClass): TRelationDef;
begin
  Result := AddRelation(Name, rkHasOne, Target);
end;

function TModelInfo.HasMany(const Name: string; Target: TModelClass): TRelationDef;
begin
  Result := AddRelation(Name, rkHasMany, Target);
end;

function TModelInfo.BelongsTo(const Name: string; Target: TModelClass): TRelationDef;
begin
  Result := AddRelation(Name, rkBelongsTo, Target);
end;

function TModelInfo.BelongsToMany(const Name: string; Target: TModelClass): TRelationDef;
begin
  Result := AddRelation(Name, rkBelongsToMany, Target);
end;

function TModelInfo.HasOneThrough(const Name: string; Target, Through: TModelClass): TRelationDef;
begin
  Result := AddRelation(Name, rkHasOneThrough, Target);
  Result.FThrough := Through;
end;

function TModelInfo.HasManyThrough(const Name: string; Target, Through: TModelClass): TRelationDef;
begin
  Result := AddRelation(Name, rkHasManyThrough, Target);
  Result.FThrough := Through;
end;

procedure SetMorph(R: TRelationDef; const Morph: string);
begin
  R.FMorphName := Morph;
  R.FMorphType := Morph + '_type';
  R.FMorphId := Morph + '_id';
end;

function TModelInfo.MorphOne(const Name: string; Target: TModelClass; const Morph: string): TRelationDef;
begin
  Result := AddRelation(Name, rkMorphOne, Target);
  SetMorph(Result, Morph);
end;

function TModelInfo.MorphMany(const Name: string; Target: TModelClass; const Morph: string): TRelationDef;
begin
  Result := AddRelation(Name, rkMorphMany, Target);
  SetMorph(Result, Morph);
end;

function TModelInfo.MorphTo(const Name: string; const Morph: string): TRelationDef;
begin
  Result := AddRelation(Name, rkMorphTo, nil);
  if Morph = '' then SetMorph(Result, Result.FSnake) else SetMorph(Result, Morph);
end;

function TModelInfo.MorphToMany(const Name: string; Target: TModelClass; const Morph: string): TRelationDef;
begin
  Result := AddRelation(Name, rkMorphToMany, Target);
  SetMorph(Result, Morph);
end;

function TModelInfo.MorphedByMany(const Name: string; Target: TModelClass; const Morph: string): TRelationDef;
begin
  Result := AddRelation(Name, rkMorphedByMany, Target);
  SetMorph(Result, Morph);
end;

procedure ParseCast(P: PModelProp; const Kind, Where: string);
var
  Name, Arg: string;
  I: Integer;
begin
  I := Pos(':', Kind);
  if I = 0 then
  begin
    Name := LowerCase(Kind);
    Arg := '';
  end
  else
  begin
    Name := LowerCase(Copy(Kind, 1, I - 1));
    Arg := Copy(Kind, I + 1, MaxInt);
  end;
  if (Name = 'hashed') or (Name = 'encrypted') then
  begin
    if P^.Kind <> pkText then raise EModel.Create(Where + ': ' + Name + ' only applies to text');
    if Name = 'hashed' then P^.Cast := ckHashed else P^.Cast := ckEncrypted;
  end
  else if Name = 'decimal' then
  begin
    if not (P^.Kind in [pkMoney, pkDouble]) then raise EModel.Create(Where + ': decimal needs Currency or Double');
    P^.Cast := ckDecimal;
    P^.Decimals := StrToIntDef(Arg, 2);
    if (P^.Decimals < 0) or (P^.Decimals > 4) then raise EModel.Create(Where + ': decimal accepts 0 to 4 decimal places');
  end
  else if ((Name = 'date') or (Name = 'datetime')) and (P^.Kind in [pkDate, pkDateTime]) then
  begin
    if Arg = '' then Exit;
    P^.Cast := ckFormat;
    P^.CastArg := Arg;
  end
  else
    { integer, boolean, string, array, object, json, enum... are already the property type }
    raise EModel.CreateFmt('%s: unknown cast %s. The property type already handles simple casts', [Where, Kind]);
end;

{ resolves what depends on Configure }
procedure TModelInfo.Finish;
var
  I, J, K: Integer;
  D: TDbDialect;
  R: TRelationDef;
  N: string;
  Hit: Boolean;

  function Need(const Name: string): Integer;
  begin
    if Name = '' then Result := -1 else Result := NeedProp(Name);
  end;

begin
  Db := Clermont.Db.Db.Connection(FConnection);
  D := Db.Dialect;
  QTable := QuoteName(D, TableName);
  for I := 0 to High(FPending) do
    if FPending[I].Op = poColumn then Props[NeedProp(FPending[I].Name)].Col := FPending[I].Arg;

  if FTimestamps then
  begin
    if (FCreatedName = '') and (PropOf('created_at') >= 0) then FCreatedName := 'created_at';
    if (FUpdatedName = '') and (PropOf('updated_at') >= 0) then FUpdatedName := 'updated_at';
  end
  else
  begin
    FCreatedName := '';
    FUpdatedName := '';
  end;
  if PropOf(FKeyName) >= 0 then FKey := PropOf(FKeyName)
  else if FKeyName = 'id' then FKey := -1
  else NeedProp(FKeyName);
  FCreated := Need(FCreatedName);
  FUpdated := Need(FUpdatedName);
  FDeleted := Need(FDeletedName);
  if (FKey >= 0) and (Props[FKey].Kind = pkText) then FIncrementing := False;

  for I := 0 to High(Props) do
  begin
    Props[I].Fillable := FUnguarded;
    Props[I].Hidden := FVisibleSet;
    if (Props[I].Kind = pkDateTime) and (FDateFormat <> '') then
    begin
      Props[I].Cast := ckFormat;
      Props[I].CastArg := FDateFormat;
    end;
  end;
  for I := 0 to High(Accessors) do Accessors[I].Hidden := FVisibleSet;
  for R in Relations do R.FHidden := FVisibleSet;

  for I := 0 to High(FPending) do
  begin
    N := FPending[I].Name;
    K := PropOf(N);
    case FPending[I].Op of
      poFillable: Props[NeedProp(N)].Fillable := True;
      poGuarded:
        if N = '*' then
        begin
          FFillableSet := False;
          FUnguarded := False;
          for J := 0 to High(Props) do Props[J].Fillable := False;
        end
        else
          Props[NeedProp(N)].Fillable := False;
      poCast: ParseCast(@Props[NeedProp(N)], FPending[I].Arg, Cls.ClassName + '.' + N);
      poExtra: Props[NeedProp(N)].IsExtra := True;
      poDefault:
        begin
          SetLength(FDefaults, Length(FDefaults) + 1);
          FDefaults[High(FDefaults)] := FPending[I];
          NeedProp(N);
        end;
      poHidden, poVisible, poAppend:
        begin
          Hit := False;
          if K >= 0 then
          begin
            Hit := FPending[I].Op <> poAppend;
            if Hit then Props[K].Hidden := FPending[I].Op = poHidden;
          end;
          for J := 0 to High(Accessors) do
            if SameText(Accessors[J].Name, N) or SameText(SnakeCase(Accessors[J].Name), N) then
            begin
              Hit := True;
              if FPending[I].Op = poAppend then Accessors[J].Append := True
              else Accessors[J].Hidden := FPending[I].Op = poHidden;
            end;
          R := FindRelation(N);
          if (R <> nil) and (FPending[I].Op <> poAppend) then
          begin
            Hit := True;
            R.FHidden := FPending[I].Op = poHidden;
          end;
          if not Hit then raise EModel.CreateFmt('%s has no %s', [Cls.ClassName, N]);
        end;
    end;
  end;
  FPending := nil;

  for N in FUniqueNames do
  begin
    I := NeedProp(N);
    if Props[I].Kind <> pkText then raise EModel.CreateFmt('%s.%s: UUID and ULID need string', [Cls.ClassName, N]);
    SetLength(FUnique, Length(FUnique) + 1);
    FUnique[High(FUnique)] := I;
  end;

  SelectCols := '';
  for I := 0 to High(Props) do
  begin
    Props[I].Quoted := QuoteName(D, Props[I].Col);
    Props[I].Prefix := JsonString(Props[I].Col) + ':';
    FEncrypted := FEncrypted or (Props[I].Cast = ckEncrypted);
    FHashed := FHashed or (Props[I].Cast = ckHashed);
    if Props[I].IsExtra then Continue;
    if SelectCols <> '' then SelectCols := SelectCols + ', ';
    SelectCols := SelectCols + MarkTable + '.' + Props[I].Quoted;
  end;
  if SelectCols = '' then raise EModel.Create(Cls.ClassName + ' has no published properties');
  if FKey >= 0 then
  begin
    FFindSql := 'SELECT ' + StringReplace(SelectCols, MarkTable, QTable, [rfReplaceAll]) + ' FROM ' + QTable +
      ' WHERE ' + Props[FKey].Quoted + ' = ?';
    if FDeleted >= 0 then FFindSql := FFindSql + ' AND ' + Props[FDeleted].Quoted + ' IS NULL';
    FFindSql := D.Finish(FFindSql + ' LIMIT 1');
  end;

  for R in Relations do
  begin
    { not declared: <relation>_id here = belongs to; otherwise the other side points here }
    if (R.FKind = rkBelongsTo) and (R.FForeignKey = '') then
    begin
      R.FForeignKey := R.FSnake + '_id';
      if (PropOf(R.FForeignKey) < 0) and R.FAuto then
      begin
        R.FKind := rkHasOne;
        R.FForeignKey := '';
      end;
    end;
    if (R.FKind <> rkMorphTo) and (R.FTarget = nil) then
      R.Fail('declare the relation in Configure, for example Model.HasMany(''' + R.FName + ''', TOther)');
    if R.FKind = rkBelongsTo then K := PropOf(R.FForeignKey)
    else if R.FKind = rkMorphTo then K := PropOf(R.FMorphId)
    else K := -1;
    if K >= 0 then Props[K].IsForeign := True;
  end;
  for N in FTouches do
    if FindRelation(N) = nil then raise EModel.CreateFmt('Touches: %s has no relation %s', [Cls.ClassName, N]);
end;

function OrdBytes(T: PTypeInfo): Integer;
begin
  case GetTypeData(T)^.OrdType of
    otSByte, otUByte: Result := 1;
    otSWord, otUWord: Result := 2;
    otSLong, otULong: Result := 4;
  else
    Result := 8;
  end;
end;

procedure DescribeProp(M: TModelInfo; P: PPropInfo);
var
  A: PModelProp;
  T: PTypeData;
begin
  SetLength(M.Props, Length(M.Props) + 1);
  A := @M.Props[High(M.Props)];
  A^.Name := P^.Name;
  A^.Col := SnakeCase(P^.Name);
  A^.Info := P;
  A^.Offset := PtrUInt(P^.GetProc);
  A^.Direct := ((P^.PropProcs and 3) = ptField) and (((P^.PropProcs shr 2) and 3) = ptField) and
    (P^.GetProc = P^.SetProc);
  T := GetTypeData(P^.PropType);
  case P^.PropType^.Kind of
    tkInteger: if A^.Direct and (T^.OrdType = otSLong) then A^.Kind := pkInt32 else A^.Kind := pkAnyInt;
    tkInt64, tkQWord: if A^.Direct then A^.Kind := pkInt64 else A^.Kind := pkAnyInt;
    tkBool:
      begin
        A^.Kind := pkBool;
        A^.Size := OrdBytes(P^.PropType);
      end;
    tkEnumeration:
      begin
        A^.Kind := pkEnum;
        A^.Size := OrdBytes(P^.PropType);
        A^.Names := EnumNames(P^.PropType);
      end;
    tkAString: A^.Kind := pkText;
    tkFloat:
      if P^.PropType = TypeInfo(TDateTime) then A^.Kind := pkDateTime
      else if P^.PropType = TypeInfo(TDate) then A^.Kind := pkDate
      else if T^.FloatType = ftCurr then A^.Kind := pkMoney
      else if A^.Direct and (T^.FloatType = ftDouble) then A^.Kind := pkDouble
      else A^.Kind := pkAnyFloat;
    tkClass:
      begin
        if not A^.Direct then
          raise EModel.CreateFmt('%s.%s: TJson must read and write a field directly', [M.Cls.ClassName, A^.Name]);
        A^.Kind := pkJson;
      end;
  else
    raise EModel.CreateFmt('%s.%s: type not supported in a model', [M.Cls.ClassName, A^.Name]);
  end;
end;

procedure DescribeRelation(M: TModelInfo; P: PPropInfo; K: TClass);
var
  R: TRelationDef;
  C: TModelCollection;
  Target: TModelClass;
begin
  if K.InheritsFrom(TModelBase) then
  begin
    if K = TModelBase then R := M.MorphTo(P^.Name)
    else R := M.BelongsTo(P^.Name, TModelClass(K));
  end
  else
  begin
    { the item class is only available as a method of the collection }
    C := TModelCollectionClass(K).Create;
    Target := C.ItemClass;
    C.Free;
    R := M.HasMany(P^.Name, Target);
    R.FListClass := TModelCollectionClass(K);
  end;
  R.FAuto := True;
  if (P^.PropProcs and 3) = ptField then R.FOffset := PtrInt(PtrUInt(P^.GetProc));
end;

function OverridesRetrieved(C: TModelClass): Boolean;
var
  M, Base: TModelBase;
  P, Q: procedure of object;
begin
  { Only the method table matters: the constructor does not run. Compares table with table because, when optimizing,
    FPC replaces the empty methods in it with a single one, different from @TModelBase.Retrieved }
  M := TModelBase(C.NewInstance);
  Base := TModelBase(TModelBase.NewInstance);
  P := @M.Retrieved;
  Q := @Base.Retrieved;
  Result := TMethod(P).Code <> TMethod(Q).Code;
  Base.FreeInstance;
  M.FreeInstance;
end;

function BuildInfo(C: TModelClass): TModelInfo;
var
  List: PPropList;
  I, N: Integer;
  P: PPropInfo;
  K: TClass;
  O: TObserverEntry;
begin
  Result := TModelInfo.Create;
  List := nil;
  try
    try
      Result.Cls := C;
      Result.TableName := PluralName(BaseName(C));
      Result.FKeyName := 'id';
      Result.FIncrementing := True;
      Result.FTimestamps := True;
      Result.FPerPage := 15;
      N := GetPropList(PTypeInfo(C.ClassInfo), List);
      for I := 0 to N - 1 do
      begin
        P := List^[I];
        if P^.PropType^.Kind = tkClass then
        begin
          K := GetTypeData(P^.PropType)^.ClassType;
          if K.InheritsFrom(TModelBase) or K.InheritsFrom(TModelCollection) then DescribeRelation(Result, P, K)
          else if K.InheritsFrom(TJson) and (P^.SetProc <> nil) then DescribeProp(Result, P);
          Continue;
        end;
        if P^.SetProc <> nil then DescribeProp(Result, P)
        else
        begin
          SetLength(Result.Accessors, Length(Result.Accessors) + 1);
          Result.Accessors[High(Result.Accessors)].Name := P^.Name;
          Result.Accessors[High(Result.Accessors)].Prefix := JsonString(SnakeCase(P^.Name)) + ':';
          Result.Accessors[High(Result.Accessors)].Info := P;
        end;
      end;
      C.Configure(Result);
      Result.Finish;
      Result.FHasRetrieved := OverridesRetrieved(C);
      Result.FNeedsObject := Result.FHasRetrieved;
      for I := 0 to High(Result.Props) do
        Result.FNeedsObject := Result.FNeedsObject or not (Result.Props[I].Direct or Result.Props[I].Hidden);
      for O in AllObservers do
        if C.InheritsFrom(O.Cls) then
        begin
          SetLength(Result.FObservers, Length(Result.FObservers) + 1);
          Result.FObservers[High(Result.FObservers)] := O.Observer;
        end;
    finally
      if List <> nil then FreeMem(List);
    end;
  except
    Result.Free;
    raise;
  end;
end;

{ Lock-free read: a published description never changes or leaves the list }
function InfoOf(C: TModelClass): TModelInfo;
var
  H: Integer;
begin
  H := (PtrUInt(C) shr 4) and 255;
  Result := Infos[H];
  while Result <> nil do
  begin
    if Result.Cls = C then Exit;
    Result := Result.FNext;
  end;
  EnterCriticalSection(InfoLock);
  try
    Result := Infos[H];
    while Result <> nil do
    begin
      if Result.Cls = C then Exit;
      Result := Result.FNext;
    end;
    Result := BuildInfo(C);
    Result.FNext := Infos[H];
    WriteBarrier;
    Infos[H] := Result;
  finally
    LeaveCriticalSection(InfoLock);
  end;
end;

{ ---------- reading and writing properties ---------- }

function OrdAt(A: Pointer; Size: Integer): Int64; inline;
begin
  case Size of
    1: Result := PByte(A)^;
    2: Result := PWord(A)^;
    4: Result := PLongWord(A)^;
  else
    Result := PInt64(A)^;
  end;
end;

procedure SetOrdAt(A: Pointer; Size: Integer; V: Int64); inline;
begin
  case Size of
    1: PByte(A)^ := V;
    2: PWord(A)^ := V;
    4: PLongWord(A)^ := V;
  else
    PInt64(A)^ := V;
  end;
end;

{ Current value in a comparable form: number or text; "empty" is Num = 0 and Str = ''.
  True = really null (TNullable without a value or TJson nil) }
function ReadProp(O: TObject; P: PModelProp; out Num: Int64; out Txt: string): Boolean;
var
  D: Double;
  C: Currency;
  A: Pointer;
begin
  Num := 0;
  Txt := '';
  Result := False;
  A := Pointer(O) + P^.Offset;
  if P^.IsNullable and not PBoolean(Pointer(O) + P^.HasOffset)^ then Exit(True);
  case P^.Kind of
    pkInt32: Num := PLongint(A)^;
    pkInt64: Num := PInt64(A)^;
    pkText: if P^.Direct then Txt := PAnsiString(A)^ else Txt := GetStrProp(O, P^.Info);
    pkDouble: if PDouble(A)^ <> 0 then Num := PInt64(A)^;
    pkBool, pkEnum: if P^.Direct then Num := OrdAt(A, P^.Size) else Num := GetOrdProp(O, P^.Info);
    pkAnyInt: Num := GetInt64Prop(O, P^.Info);
    pkMoney:
      if P^.Direct then Num := PInt64(A)^
      else
      begin
        C := GetFloatProp(O, P^.Info);
        Num := PInt64(@C)^;
      end;
    pkDate, pkDateTime, pkAnyFloat:
      begin
        if P^.Direct and (P^.Kind <> pkAnyFloat) then D := PDouble(A)^ else D := GetFloatProp(O, P^.Info);
        if D <> 0 then Num := PInt64(@D)^;
      end;
    pkJson:
      if PPointer(A)^ = nil then Result := True else Txt := ObjectToJson(TObject(PPointer(A)^));
  end;
end;

procedure ClearProp(O: TObject; P: PModelProp);
var
  A: Pointer;
begin
  A := Pointer(O) + P^.Offset;
  if P^.IsNullable then PBoolean(Pointer(O) + P^.HasOffset)^ := False;
  case P^.Kind of
    pkInt32: PLongint(A)^ := 0;
    pkInt64, pkDouble: PInt64(A)^ := 0;
    pkText: if P^.Direct then PAnsiString(A)^ := '' else SetStrProp(O, P^.Info, '');
    pkJson: PPointer(A)^ := nil;
    pkBool, pkEnum: if P^.Direct then SetOrdAt(A, P^.Size, 0) else SetOrdProp(O, P^.Info, 0);
    pkAnyInt: SetInt64Prop(O, P^.Info, 0);
  else
    if P^.Direct and (P^.Kind <> pkAnyFloat) then PInt64(A)^ := 0 else SetFloatProp(O, P^.Info, 0);
  end;
end;

function EnumIndex(P: PModelProp; const Name: string): Integer;
begin
  for Result := 0 to High(P^.Names) do
    if P^.Names[Result] = Name then Exit;
  for Result := 0 to High(P^.Names) do
    if SameText(P^.Names[Result], Name) then Exit;
  Result := -1;
end;

procedure WriteProp(O: TObject; P: PModelProp; C: PDbCell);
var
  A: Pointer;
  M: Int64;
  D: Double;
  T: string;
begin
  A := Pointer(O) + P^.Offset;
  if P^.IsNullable then PBoolean(Pointer(O) + P^.HasOffset)^ := True;
  case P^.Kind of
    pkInt32:
      begin
        M := CellToInt(C);
        if (M > High(LongInt)) or (M < Low(LongInt)) then
          raise EModel.CreateFmt('%s.%s: value does not fit in Integer, use Int64', [O.ClassName, P^.Name]);
        PLongint(A)^ := M;
      end;
    pkInt64: if C^.Kind = dkInt then PInt64(A)^ := C^.I else PInt64(A)^ := CellToInt(C);
    pkText:
      if P^.Cast = ckEncrypted then
      begin
        if DecryptValue = nil then raise EModel.Create('Encrypted cast without Clermont.Encryption: set DecryptValue');
        T := DecryptValue(CellToText(C));
        if P^.Direct then PAnsiString(A)^ := T else SetStrProp(O, P^.Info, T);
      end
      else if P^.Direct then
      begin
        if C^.Kind in [dkText, dkDecimal, dkJson, dkBlob] then SetString(PAnsiString(A)^, C^.P, C^.Len)
        else PAnsiString(A)^ := CellToText(C);
      end
      else
        SetStrProp(O, P^.Info, CellToText(C));
    pkDouble: PDouble(A)^ := CellToFloat(C);
    pkMoney:
      begin
        M := CellToMoney(C);
        if P^.Direct then PInt64(A)^ := M else SetFloatProp(O, P^.Info, PCurrency(@M)^);
      end;
    pkDate, pkDateTime:
      begin
        D := CellToFloat(C);
        if P^.Direct then PDouble(A)^ := D else SetFloatProp(O, P^.Info, D);
      end;
    pkBool:
      begin
        M := Ord(CellToInt(C) <> 0);
        if P^.Direct then SetOrdAt(A, P^.Size, M) else SetOrdProp(O, P^.Info, M);
      end;
    pkEnum:
      begin
        if C^.Kind = dkText then
        begin
          SetString(T, C^.P, C^.Len);
          M := EnumIndex(P, T);
        end
        else
        begin
          M := CellToInt(C);
          T := IntToStr(M);
        end;
        if (M < 0) or (M > High(P^.Names)) then
          raise EModel.CreateFmt('%s.%s: unknown value %s', [O.ClassName, P^.Name, T]);
        if P^.Direct then SetOrdAt(A, P^.Size, M) else SetOrdProp(O, P^.Info, M);
      end;
    pkJson:
      begin
        SetString(T, C^.P, C^.Len);
        PPointer(A)^ := Pointer(ParseJson(T));
      end;
    pkAnyInt: SetInt64Prop(O, P^.Info, CellToInt(C));
    pkAnyFloat: SetFloatProp(O, P^.Info, CellToFloat(C));
  end;
end;

procedure WriteValueTo(O: TObject; P: PModelProp; const V: TDbValue);
var
  C: TDbCell;
begin
  C.Kind := V.Kind;
  C.Len := Length(V.S);
  case V.Kind of
    dkInt, dkUInt, dkBool: C.I := V.I;
    dkFloat, dkDate, dkDateTime, dkTime: C.D := V.D;
  else
    C.P := PChar(V.S);
  end;
  WriteProp(O, P, @C);
end;

{ number stored in Num/Txt -> value for the database }
function ToDbValue(P: PModelProp; Num: Int64; const Txt: string; Raw: Boolean): TDbValue;
begin
  case P^.Kind of
    pkText:
      begin
        Result := Txt;
        if Raw or (P^.Cast <> ckEncrypted) then Exit;
        if EncryptValue = nil then raise EModel.Create('Encrypted cast without Clermont.Encryption: set EncryptValue');
        Result := EncryptValue(Txt);
      end;
    pkJson:
      begin
        Result := Txt;
        Result.Kind := dkJson;
      end;
    pkBool: Result := Num <> 0;
    pkMoney: Result := PCurrency(@Num)^;
    pkDouble, pkAnyFloat: Result := PDouble(@Num)^;
    pkDate: Result := PDate(@Num)^;
    pkDateTime: Result := PDateTime(@Num)^;
    pkEnum: Result := P^.Names[Num];
  else
    Result := Num;
  end;
end;

function ValueToJson(const V: TDbValue): TJson;
var
  W: TJsonWriter;
begin
  W.Len := 0;
  W.Buf := '';
  WriteValue(W, V, False);
  Result := ParseJson(W.Done);
end;

{ ---------- TModelBase ---------- }

constructor TModelBase.Create;
var
  I: Integer;
begin
  { FInfo set = read from the database, the values come next }
  if FInfo <> nil then Exit;
  Info;
  if FInfo.FDefaults = nil then Exit;
  InitOrig;
  for I := 0 to High(FInfo.FDefaults) do
    Assign(FInfo.NeedProp(FInfo.FDefaults[I].Name), FInfo.FDefaults[I].Value);
end;

destructor TModelBase.Destroy;
begin
  if FMore <> nil then Dispose(FMore);
  inherited Destroy;
end;

class procedure TModelBase.Configure(Model: TModelInfo);
begin
end;

procedure TModelBase.Retrieved;
begin
end;

procedure TModelBase.Creating;
begin
end;

procedure TModelBase.Created;
begin
end;

procedure TModelBase.Updating;
begin
end;

procedure TModelBase.Updated;
begin
end;

procedure TModelBase.Saving;
begin
end;

procedure TModelBase.Saved;
begin
end;

procedure TModelBase.Deleting;
begin
end;

procedure TModelBase.Deleted;
begin
end;

procedure TModelBase.Trashed_;
begin
end;

procedure TModelBase.ForceDeleting;
begin
end;

procedure TModelBase.ForceDeleted;
begin
end;

procedure TModelBase.Restoring;
begin
end;

procedure TModelBase.Restored;
begin
end;

procedure TModelBase.Replicating;
begin
end;

procedure TModelBase.Pruning;
begin
end;

procedure TModelBase.CancelEvent;
begin
  raise EModelCancelled.Create('Operation canceled by a model event');
end;

destructor TDeferredEvent.Destroy;
begin
  Model.Info.Db.ForgetAfterCommit(Self);
  inherited Destroy;
end;

procedure TDeferredEvent.Run;
begin
  Observer.Handle(Event, Model);
end;

function TModelBase.Fire(Event: TModelEvent): Boolean;
const
  After = [evCreated, evUpdated, evSaved, evDeleted, evTrashed, evForceDeleted, evRestored];
var
  O: TObserverBase;
  D: TDeferredEvent;
  M: TModelBase;
  Home, Here: TScope;
begin
  Result := True;
  if EventsOff > 0 then Exit;
  try
    case Event of
      evRetrieved: Retrieved;
      evCreating: Creating;
      evCreated: Created;
      evUpdating: Updating;
      evUpdated: Updated;
      evSaving: Saving;
      evSaved: Saved;
      evDeleting: Deleting;
      evDeleted: Deleted;
      evTrashed: Trashed_;
      evForceDeleting: ForceDeleting;
      evForceDeleted: ForceDeleted;
      evRestoring: Restoring;
      evRestored: Restored;
      evReplicating: Replicating;
    end;
    for O in Info.FObservers do
      if (Event in After) and O.AfterCommit and FInfo.Db.InTransaction then
      begin
        { in an inner scope (Lazy, Chunk) the model dies before the commit: keep a copy in the transaction scope }
        Home := FInfo.Db.TransactionScope;
        Here := SwitchScope(Home);
        try
          if Home = Here then M := Self else M := Snapshot_;
          D := TDeferredEvent.Create;
          D.Observer := O;
          D.Event := Event;
          D.Model := M;
        finally
          SwitchScope(Here);
        end;
        FInfo.Db.AfterCommit(@D.Run);
      end
      else
        O.Handle(Event, Self);
    if ModelEventHook <> nil then ModelEventHook(Event, Self);
  except
    on EModelCancelled do
    begin
      if Event in After then raise;
      Result := False;
    end;
  end;
end;

function TModelBase.Info: TModelInfo;
begin
  if FInfo = nil then FInfo := InfoOf(TModelClass(ClassType));
  Result := FInfo;
end;

function TModelBase.More: PModelMore;
begin
  if FMore = nil then
  begin
    New(FMore);
    FMore^.Pivot := nil;
    FMore^.ShowOnly := False;
    FMore^.Through := DbNull;
  end;
  Result := FMore;
end;

procedure TModelBase.InitOrig;
begin
  if FOrig = nil then SetLength(FOrig, Length(Info.Props));
end;

function TModelBase.IsNullAt(I: Integer): Boolean;
var
  P: PModelProp;
  A: Pointer;
begin
  { there is almost always a value in a plain field: answers without a local string }
  P := @Info.Props[I];
  if P^.Direct and not P^.IsNullable then
  begin
    A := Pointer(Self) + P^.Offset;
    case P^.Kind of
      pkInt64, pkMoney, pkText: if PInt64(A)^ <> 0 then Exit(False);
      pkInt32: if PLongint(A)^ <> 0 then Exit(False);
      pkDate, pkDateTime, pkDouble: if PDouble(A)^ <> 0 then Exit(False);
      pkBool: if OrdAt(A, P^.Size) <> 0 then Exit(False);
    end;
  end;
  Result := IsEmptyNull(I);
end;

function TModelBase.IsEmptyNull(I: Integer): Boolean;
var
  P: PModelProp;
  N: Int64;
  T: string;
begin
  P := @Info.Props[I];
  if ReadProp(Self, P, N, T) then Exit(True);
  if P^.IsNullable or (N <> 0) or (T <> '') then Exit(False);
  Result := P^.IsForeign or (P^.Kind in [pkDate, pkDateTime]) or
    ((FOrig <> nil) and (FOrig[I].State in [osNull, osSetNull]));
end;

function SameJson(const A, B: string): Boolean;
begin
  Result := A = B;
  { the database rewrites the JSON: compare the content, not the spaces }
  if not Result and (A <> '') then Result := ObjectToJson(ParseJson(A)) = B;
end;

function TModelBase.IsDirtyAt(I: Integer): Boolean;
var
  P: PModelProp;
  N: Int64;
  T: string;
  Null_: Boolean;
begin
  InitOrig;
  P := @FInfo.Props[I];
  if P^.IsExtra then Exit(False);
  Null_ := ReadProp(Self, P, N, T);
  if P^.IsNullable or (P^.Kind = pkJson) then
    case FOrig[I].State of
      osValue:
        if Null_ then Exit(True)
        else if P^.Kind = pkJson then Exit(not SameJson(FOrig[I].Str, T))
        else Exit((N <> FOrig[I].Num) or (T <> FOrig[I].Str));
      osSetNull, osForced: Exit(True);
    else
      Exit(not Null_);
    end;
  case FOrig[I].State of
    osValue: Result := (N <> FOrig[I].Num) or (T <> FOrig[I].Str);
    osSetNull, osForced: Result := True;
  else
    Result := (N <> 0) or (T <> '');
  end;
end;

function TModelBase.ValueAt(I: Integer; Raw: Boolean): TDbValue;
var
  N: Int64;
  T: string;
begin
  if IsNullAt(I) then Exit(DbNull);
  ReadProp(Self, @FInfo.Props[I], N, T);
  Result := ToDbValue(@FInfo.Props[I], N, T, Raw);
end;

function TModelBase.OrigAt(I: Integer): TDbValue;
begin
  if (FOrig = nil) or (FOrig[I].State <> osValue) then Exit(DbNull);
  Result := ToDbValue(@FInfo.Props[I], FOrig[I].Num, FOrig[I].Str, True);
end;

procedure TModelBase.SnapshotAt(I: Integer);
var
  Null_: Boolean;
begin
  Null_ := IsNullAt(I);
  ReadProp(Self, @FInfo.Props[I], FOrig[I].Num, FOrig[I].Str);
  if Null_ then FOrig[I].State := osNull else FOrig[I].State := osValue;
end;

{ the current state becomes the "original" }
procedure TModelBase.Snapshot;
var
  I: Integer;
begin
  InitOrig;
  for I := 0 to High(FOrig) do
    { a column that was not in the Select stays out }
    if not (FExists and not FCreated_ and (FOrig[I].State = osNone) and not IsDirtyAt(I)) then SnapshotAt(I);
end;

procedure TModelBase.SetNow(I: Integer);
begin
  WriteValueTo(Self, @FInfo.Props[I], NowSeconds);
end;

{ AppUtcOffset wants the local time, which is what we are looking for: try the offsets from before and after,
  which only differ near a daylight saving time change }
function UtcToApp(Utc: TDateTime): TDateTime;
var
  Before, After: Integer;
begin
  Before := AppUtcOffset(Utc - 1);
  After := AppUtcOffset(Utc + 1);
  Result := Utc + Before / 1440;
  if (Before <> After) and (AppUtcOffset(Result) <> Before) then Result := Utc + After / 1440;
end;

{ assigns with type checking }
procedure TModelBase.Assign(I: Integer; const V: TDbValue);
var
  P: PModelProp;
  C: TDbValue;
  D: TDateTime;
  Zone, Fits: Boolean;
  Code: Integer;
  F: Double;

  procedure Bad(const What: string);
  begin
    raise EAttribute.Create(422, 'The field ' + P^.Col + ' must be ' + What);
  end;

  function IsDigits(const T: string): Boolean;
  var
    K: Integer;
  begin
    Result := T <> '';
    for K := 1 to Length(T) do
      if not (T[K] in ['0'..'9']) and not ((K = 1) and (T[K] = '-') and (Length(T) > 1)) then Exit(False);
  end;

begin
  P := @Info.Props[I];
  InitOrig;
  if V.IsNull then
  begin
    ClearProp(Self, P);
    if FOrig[I].State <> osNull then FOrig[I].State := osSetNull;
    if P^.IsNullable or (P^.Kind = pkJson) then
      if not FExists and (FOrig[I].State = osSetNull) then FOrig[I].State := osNone;
    Exit;
  end;
  if V.Kind = dkRaw then raise EModel.Create('Db.Raw works in the query, not in the object');
  C := V;
  case P^.Kind of
    pkInt32, pkInt64, pkAnyInt:
      begin
        case V.Kind of
          dkInt, dkUInt, dkBool: ;
          dkText:
            begin
              if not IsDigits(V.S) then Bad('an integer');
              Val(V.S, C.I, Code);
              if Code <> 0 then Bad('an integer');
              C.Kind := dkInt;
            end;
          dkFloat, dkDecimal:
            begin
              F := V.AsFloat;
              if (Frac(F) <> 0) or (Abs(F) > 9e15) then Bad('an integer');
              C := Trunc(F);
            end;
        else
          Bad('an integer');
        end;
        if (P^.Kind = pkInt32) and ((C.I > High(LongInt)) or (C.I < Low(LongInt))) then Bad('a smaller integer');
      end;
    pkBool:
      case V.Kind of
        dkBool, dkInt: ;
        dkText:
          if (V.S = '1') or (V.S = 'true') then C := True
          else if (V.S = '0') or (V.S = 'false') or (V.S = '') then C := False
          else Bad('true or false');
      else
        Bad('true or false');
      end;
    pkDouble, pkAnyFloat:
      case V.Kind of
        dkInt, dkUInt, dkFloat: ;
        dkText, dkDecimal:
          begin
            if not TryTextToFloat(V.S, C.D) then Bad('numeric');
            C.Kind := dkFloat;
          end;
      else
        Bad('numeric');
      end;
    pkMoney:
      case V.Kind of
        dkInt, dkUInt, dkFloat:
          begin
            Fits := True;
            try
              V.AsMoney;
            except
              on ERangeError do Fits := False;
            end;
            if not Fits then Bad('a smaller number');
          end;
        dkText, dkDecimal:
          try
            C := V.S;
            C.S := MoneyToText(TextToMoney(PChar(V.S), Length(V.S)));
            C.Kind := dkDecimal;
          except
            on EConvertError do Bad('numeric');
            on ERangeError do Bad('a smaller number');
          end;
      else
        Bad('numeric');
      end;
    pkDate, pkDateTime:
      case V.Kind of
        dkDate, dkDateTime: if P^.Kind = pkDate then C.D := Trunc(V.D);
        dkText:
          begin
            if not ParseIsoDate(V.S, D, Zone) then Bad('a date in the format YYYY-MM-DD');
            { date without time: the written day counts, whatever the time zone ("2026-12-31T00:00:00Z" is the 31st) }
            if P^.Kind = pkDate then ParseIsoDate(Copy(V.S, 1, 10), D)
            { with a time zone: comes in UTC and becomes the application time }
            else if Zone then D := UtcToApp(D);
            C := D;
          end;
      else
        Bad('a date in the format YYYY-MM-DD');
      end;
    pkEnum:
      if V.Kind = dkText then
      begin
        if EnumIndex(P, V.S) < 0 then Bad('a value from the list');
      end
      else if (V.Kind <> dkInt) or (V.I < 0) or (V.I > High(P^.Names)) then Bad('a value from the list');
    pkJson:
      if not (V.Kind in [dkJson, dkText]) then Bad('an object or list')
      else
        try
          ParseJson(V.S);
        except
          on EJson do Bad('valid JSON');
        end;
  else
    if V.Kind = dkJson then Bad('text');
    if V.Kind <> dkText then C := V.AsText;
    if P^.Cast = ckEncrypted then
    begin { the text here is the decrypted one, not the one in the database }
      if P^.IsNullable then PBoolean(Pointer(Self) + P^.HasOffset)^ := True;
      if P^.Direct then PAnsiString(Pointer(Self) + P^.Offset)^ := C.S else SetStrProp(Self, P^.Info, C.S);
      Exit;
    end;
  end;
  WriteValueTo(Self, P, C);
  { zero or empty on purpose in a plain field that was null: it has to count as a value }
  if not P^.IsNullable and (FOrig[I].State in [osNull, osSetNull]) then
    if IsNullAt(I) and not P^.IsForeign and not (P^.Kind in [pkDate, pkDateTime, pkJson]) then
      FOrig[I].State := osForced;
end;

procedure TModelBase.DoFill(const Pairs: array of TDbValue; Force: Boolean);
var
  I, K: Integer;
  Name: string;
begin
  if Odd(Length(Pairs)) then raise EModel.Create('Provide pairs: field, value, field, value...');
  Info;
  I := 0;
  while I < High(Pairs) do
  begin
    Name := Pairs[I].AsText;
    K := FInfo.PropOf(Name);
    if (K < 0) or not (Force or FInfo.Props[K].Fillable or (GuardOff > 0)) then
    begin
      if Force then
        raise EModel.CreateFmt('%s has no property %s', [ClassName, Name]);
      if not FInfo.FFillableSet and not FInfo.FUnguarded then
        raise EMassAssignment.CreateFmt('Add %s to Model.Fillable([...]) to allow mass assignment on %s', [Name, ClassName]);
      if NoSilentDiscard then
        raise EMassAssignment.CreateFmt('Field %s is not in Model.Fillable of %s', [Name, ClassName]);
    end
    else
      Assign(K, Pairs[I + 1]);
    Inc(I, 2);
  end;
end;

procedure TModelBase.ApplyHash;
var
  I: Integer;
  P: PModelProp;
  N: Int64;
  T: string;
  V: TDbValue;
begin
  for I := 0 to High(FInfo.Props) do
  begin
    P := @FInfo.Props[I];
    if (P^.Cast <> ckHashed) or not IsDirtyAt(I) then Continue;
    if ReadProp(Self, P, N, T) or (T = '') then Continue;
    if (HashMake = nil) or (HashIsHashed = nil) then
      raise EModel.Create('Hashed cast without Clermont.Hash: set HashMake and HashIsHashed');
    if HashIsHashed(T) then Continue;
    V := HashMake(T);
    WriteValueTo(Self, P, V);
  end;
end;

{ Empty text that nobody set through Fill: left out of the INSERT, so the column default applies (usually NULL).
  Without this, two records with no email would clash on the unique key. }
function TModelBase.IsUnset(I: Integer): Boolean;
var
  P: PModelProp;
begin
  P := @FInfo.Props[I];
  Result := (P^.Kind = pkText) and not P^.IsNullable and (I <> FInfo.FKey) and
    (FOrig[I].State in [osNone, osNull, osSetNull]) and (ValueAt(I, True).AsText = '');
end;

procedure TModelBase.SetStampsForInsert;
var
  I: Integer;
  V: TDbValue;
begin
  for I in FInfo.FUnique do
    if IsNullAt(I) or (ValueAt(I, True).S = '') then
    begin
      if FInfo.FUlid then V := NewUlid else V := NewUuid7;
      WriteValueTo(Self, @FInfo.Props[I], V);
    end;
end;

function TModelBase.Insert_: Boolean;
var
  I, K: Integer;
  Cols, Marks_, Sql: string;
  P: TDbValues;
  R: TDbResult;
  D: TDbDialect;
  Sink: TScalarSink;
  V: TDbValue;
begin
  SetStampsForInsert;
  if not Fire(evCreating) then Exit(False);
  if StampsOff = 0 then
  begin
    if (FInfo.FCreated >= 0) and not IsDirtyAt(FInfo.FCreated) then SetNow(FInfo.FCreated);
    if (FInfo.FUpdated >= 0) and not IsDirtyAt(FInfo.FUpdated) then SetNow(FInfo.FUpdated);
  end;
  if FInfo.FHashed then ApplyHash;
  D := FInfo.Db.Dialect;
  K := FInfo.FKey;
  Cols := '';
  Marks_ := '';
  P := nil;
  SetLength(P, Length(FInfo.Props));
  R.LastId := 0;
  for I := 0 to High(FInfo.Props) do
  begin
    if FInfo.Props[I].IsExtra then Continue;
    if (I = K) and FInfo.FIncrementing and not IsDirtyAt(I) then Continue; { generated by the database }
    if IsUnset(I) then
    begin
      FOrig[I].State := osNull;
      Continue;
    end;
    if Cols <> '' then
    begin
      Cols := Cols + ', ';
      Marks_ := Marks_ + ', ';
    end;
    Cols := Cols + FInfo.Props[I].Quoted;
    Marks_ := Marks_ + '?';
    P[R.LastId] := ValueAt(I);
    Inc(R.LastId);
  end;
  SetLength(P, R.LastId);
  Sql := 'INSERT INTO ' + FInfo.QTable + ' (' + Cols + ') VALUES (' + Marks_ + ')';
  if FInfo.FIncrementing and (K >= 0) then Sql := Sql + D.ReturningKey(FInfo.Props[K].Quoted);
  Sink := TScalarSink.Create;
  try
    FInfo.Db.Run(D.Finish(Sql), P, Sink, R);
    if Sink.Got then R.LastId := Sink.Value.AsInt;
  finally
    Sink.Free;
  end;
  if FInfo.FIncrementing and (K >= 0) and not IsDirtyAt(K) and (R.LastId <> 0) then
  begin
    V := R.LastId;
    WriteValueTo(Self, @FInfo.Props[K], V);
  end;
  FExists := True;
  FCreated_ := True;
  { not "saved" yet: Created sees what changed, but another save inside it does not repeat the INSERT }
  Snapshot;
  Fire(evCreated);
  Result := True;
end;

function TModelBase.Update_(out Wrote: Boolean): Boolean;
var
  I, K, N: Integer;
  Sql: string;
  P: TDbValues;
  R: TDbResult;
  M: PModelMore;
begin
  Wrote := False;
  if not IsDirty then Exit(True);
  if not Fire(evUpdating) then Exit(False);
  if FInfo.FHashed then ApplyHash;
  K := FInfo.FKey;
  if K < 0 then raise EModel.Create(ClassName + ' has no primary key');
  if IsDirtyAt(K) then
    raise EModel.Create('The key of an existing record cannot change');
  if FOrig[K].State = osNone then
    raise EModel.Create('To save, the query must return the key (' + FInfo.KeyColumn + ')');
  if (StampsOff = 0) and (FInfo.FUpdated >= 0) and not IsDirtyAt(FInfo.FUpdated) then SetNow(FInfo.FUpdated);
  Sql := '';
  P := nil;
  SetLength(P, Length(FInfo.Props) + 1);
  N := 0;
  M := More;
  M^.Changes := nil;
  for I := 0 to High(FInfo.Props) do
    if IsDirtyAt(I) then
    begin
      if Sql <> '' then Sql := Sql + ', ';
      Sql := Sql + FInfo.Props[I].Quoted + ' = ?';
      P[N] := ValueAt(I);
      SetLength(M^.Changes, N + 1);
      M^.Changes[N].Index := I;
      M^.Changes[N].Before := OrigAt(I);
      Inc(N);
    end;
  if N = 0 then Exit(True);
  P[N] := ValueAt(K);
  SetLength(P, N + 1);
  FInfo.Db.Run(FInfo.Db.Dialect.Finish('UPDATE ' + FInfo.QTable + ' SET ' + Sql + ' WHERE ' + FInfo.Props[K].Quoted + ' = ?'), P, nil, R);
  if R.Affected = 0 then
    raise EModelNotFound.Create(404, 'Record not found');
  Snapshot;
  Wrote := True;
  Fire(evUpdated);
  Result := True;
end;

function TModelBase.DoSave(Quietly: Boolean): Boolean;
var
  Wrote: Boolean;
begin
  Info;
  InitOrig;
  if Quietly then Inc(EventsOff);
  try
    if not Fire(evSaving) then Exit(False);
    Wrote := True;
    if FExists then Result := Update_(Wrote) else Result := Insert_;
    if not Result then Exit;
    Fire(evSaved);
    if Wrote and (FInfo.FTouches <> nil) then TouchOwners;
  finally
    if Quietly then Dec(EventsOff);
  end;
end;

function TModelBase.Save: Boolean;
begin
  Result := DoSave(False);
end;

function TModelBase.SaveQuietly: Boolean;
begin
  Result := DoSave(True);
end;

procedure TModelBase.SaveMethod;
begin
  if not DoSave(False) then CancelEvent;
end;

procedure TModelBase.DeleteMethod;
begin
  if not Delete_(False) then CancelEvent;
end;

function TModelBase.SaveOrFail: Boolean;
begin
  try
    Info.Db.Transaction(@SaveMethod);
    Result := True;
  except
    on EModelCancelled do Result := False;
  end;
end;

function TModelBase.DeleteOrFail: Boolean;
begin
  try
    Info.Db.Transaction(@DeleteMethod);
    Result := True;
  except
    on EModelCancelled do Result := False;
  end;
end;

function TModelBase.Push: Boolean;
var
  R: TRelationDef;
  O: TObject;
  I: Integer;
begin
  Result := Save;
  if not Result then Exit;
  if FWriting then Exit; { inverse relation }
  FWriting := True;
  try
    for R in FInfo.Relations do
    begin
      if not IsLoaded(R) then Continue;
      O := GetRelated(R);
      if O = nil then Continue;
      if O is TModelBase then
      begin
        if not TModelBase(O).Push then Exit(False);
      end
      else
        for I := 0 to TManagedList(O).Count - 1 do
          if not TModelBase(TManagedList(O)[I]).Push then Exit(False);
    end;
  finally
    FWriting := False;
  end;
end;

function TModelBase.Update(const Pairs: array of TDbValue): Boolean;
begin
  if not FExists then Exit(False);
  DoFill(Pairs, False);
  Result := Save;
end;

function TModelBase.Update(Data: TJson): Boolean;
begin
  Result := Update(JsonToPairs(Data));
end;

function TModelBase.UpdateQuietly(const Pairs: array of TDbValue): Boolean;
begin
  if not FExists then Exit(False);
  DoFill(Pairs, False);
  Result := SaveQuietly;
end;

function TModelBase.KeyQuery: TModelQuery;
begin
  if FInfo.FKey < 0 then raise EModel.Create(ClassName + ' has no primary key');
  Result := UnguardedQuery;
  Result.DoWhere('AND', FInfo.KeyColumn, '=', ValueAt(FInfo.FKey));
end;

function TModelBase.Delete_(Force: Boolean): Boolean;
var
  Key: TModelQuery;
  P: TDbValues;
begin
  if not FExists then Exit(False);
  Info;
  InitOrig;
  if not Fire(evDeleting) then Exit(False);
  if FInfo.FTouches <> nil then TouchOwners;
  Key := KeyQuery;
  if Force or (FInfo.FDeleted < 0) then
  begin
    Key.ForceDelete;
    FExists := False;
  end
  else
  begin
    SetNow(FInfo.FDeleted);
    P := Clermont.Db.Driver.DbParams([FInfo.Props[FInfo.FDeleted].Col, ValueAt(FInfo.FDeleted)]);
    if (StampsOff = 0) and (FInfo.FUpdated >= 0) then
    begin
      SetNow(FInfo.FUpdated);
      AddParams(P, [FInfo.Props[FInfo.FUpdated].Col, ValueAt(FInfo.FUpdated)]);
      SnapshotAt(FInfo.FUpdated);
    end;
    Key.Update(P);
    SnapshotAt(FInfo.FDeleted);
    Fire(evTrashed);
  end;
  Fire(evDeleted);
  Result := True;
end;

function TModelBase.Delete: Boolean;
begin
  Result := Delete_(FForceDeleting);
end;

function TModelBase.DeleteQuietly: Boolean;
begin
  Inc(EventsOff);
  try
    Result := Delete;
  finally
    Dec(EventsOff);
  end;
end;

function TModelBase.ForceDelete: Boolean;
begin
  if not Fire(evForceDeleting) then Exit(False);
  Result := Delete_(True);
  if Result then Fire(evForceDeleted);
end;

function TModelBase.Restore: Boolean;
begin
  if Info.FDeleted < 0 then
    raise EModel.Create(ClassName + ' does not use soft delete');
  if not Fire(evRestoring) then Exit(False);
  Assign(FInfo.FDeleted, DbNull);
  FExists := True;
  Result := Save;
  if Result then Fire(evRestored);
end;

function TModelBase.RestoreQuietly: Boolean;
begin
  Inc(EventsOff);
  try
    Result := Restore;
  finally
    Dec(EventsOff);
  end;
end;

function TModelBase.Trashed: Boolean;
begin
  Result := (Info.FDeleted >= 0) and not IsNullAt(FInfo.FDeleted);
end;

procedure ReloadModel(M: TModelBase; Lock: Boolean);
var
  Sink: TModelSink;
  Key: TModelQuery;
  Found: Boolean;
begin
  if not M.FExists then raise EModel.Create('Refresh on a record that did not come from the database');
  Key := M.KeyQuery;
  if Lock then Key.DoLock(True);
  Sink := TModelSink.Create;
  try
    Sink.Info := M.FInfo;
    Sink.One := M;
    M.FExists := False;
    M.FLoaded := 0;
    Key.Run(Sink);
    Found := M.FExists;
  finally
    { on an error or a missing row, it is still a record that came from the database: a Save must not become an INSERT }
    M.FExists := True;
    Sink.Free;
  end;
  if not Found then raise EModelNotFound.Create(404, 'Record not found');
end;

procedure TModelBase.Refresh;
begin
  Info;
  InitOrig;
  ReloadModel(Self, False);
end;

procedure TModelBase.RefreshForUpdate;
begin
  Info;
  InitOrig;
  ReloadModel(Self, True);
end;

function TModelBase.Touch(const Col: string): Boolean;
begin
  if Col <> '' then SetNow(Info.NeedProp(Col))
  else
  begin
    if Info.FUpdated < 0 then Exit(False);
    SetNow(FInfo.FUpdated);
  end;
  Result := Save;
end;

procedure StepValue(M: TModelBase; const Col: string; const By: TDbValue; const Extra: array of TDbValue; Sign: Integer);
var
  I, K: Integer;
  V, N: TDbValue;
  Key: TModelQuery;
  Also: TDbValues;
  Changes: PModelMore;

  { only these columns went to the database; the other changes are still pending }
  procedure Done(Index: Integer);
  begin
    SetLength(Changes^.Changes, Length(Changes^.Changes) + 1);
    Changes^.Changes[High(Changes^.Changes)].Index := Index;
    Changes^.Changes[High(Changes^.Changes)].Before := M.OrigAt(Index);
    M.SnapshotAt(Index);
  end;

begin
  if not M.FExists then raise EModel.Create('Increment on a record that did not come from the database');
  I := M.Info.NeedProp(Col);
  Key := M.KeyQuery;
  V := M.ValueAt(I);
  if (V.Kind in [dkInt, dkNull]) and (By.Kind = dkInt) then N := V.AsInt + Sign * By.I
  else if (V.Kind in [dkDecimal, dkInt, dkNull]) and (By.Kind in [dkDecimal, dkInt]) then N := V.AsMoney + Sign * By.AsMoney
  else N := V.AsFloat + Sign * By.AsFloat;
  M.Assign(I, N);
  M.DoFill(Extra, True);
  if not M.Fire(evUpdating) then Exit;
  Also := Clermont.Db.Driver.DbParams(Extra);
  if (StampsOff = 0) and (M.FInfo.FUpdated >= 0) then
  begin
    K := 0;
    while (K < Length(Also)) and (M.FInfo.PropOf(Also[K].AsText) <> M.FInfo.FUpdated) do Inc(K, 2);
    if K >= Length(Also) then
    begin
      M.SetNow(M.FInfo.FUpdated);
      AddParams(Also, [M.FInfo.Props[M.FInfo.FUpdated].Col, M.ValueAt(M.FInfo.FUpdated)]);
    end;
  end;
  if Sign > 0 then Key.Increment(Col, By, Also) else Key.Decrement(Col, By, Also);
  Changes := M.More;
  Changes^.Changes := nil;
  Done(I);
  K := 0;
  while K < Length(Also) do
  begin
    Done(M.FInfo.PropOf(Also[K].AsText));
    Inc(K, 2);
  end;
  M.Fire(evUpdated);
end;

procedure TModelBase.Increment(const Col: string);
begin
  StepValue(Self, Col, 1, [], 1);
end;

procedure TModelBase.Increment(const Col: string; const By: TDbValue);
begin
  StepValue(Self, Col, By, [], 1);
end;

procedure TModelBase.Increment(const Col: string; const By: TDbValue; const Extra: array of TDbValue);
begin
  StepValue(Self, Col, By, Extra, 1);
end;

procedure TModelBase.Decrement(const Col: string);
begin
  StepValue(Self, Col, 1, [], -1);
end;

procedure TModelBase.Decrement(const Col: string; const By: TDbValue);
begin
  StepValue(Self, Col, By, [], -1);
end;

procedure TModelBase.Decrement(const Col: string; const By: TDbValue; const Extra: array of TDbValue);
begin
  StepValue(Self, Col, By, Extra, -1);
end;

procedure TModelBase.TouchOwners(Depth: Integer);
var
  N: string;
  R: TRelationDef;
  Owners: TModelQuery;
  Owner: TModelBase;
begin
  if (StampsOff > 0) or (Depth > 16) then Exit;
  for N in FInfo.FTouches do
  begin
    R := FInfo.Relation(N);
    if R.FKind = rkBelongsTo then
    begin
      if IsNullAt(R.FParentProp) then Continue;
      Owners := R.FTarget.UnguardedQuery;
      Owners.DoWhere('AND', R.FLocalKey, '=', ValueAt(R.FParentProp));
      if R.FTargetInfo.FUpdated >= 0 then Owners.Update([R.FTargetInfo.Props[R.FTargetInfo.FUpdated].Col, NowSeconds]);
      { the owner also touches its own }
      if R.FTargetInfo.FTouches = nil then Continue;
      Owner := Owners.FetchFirst(False);
      if Owner <> nil then Owner.TouchOwners(Depth + 1);
    end
    else if R.Many and (R.FTargetInfo.FUpdated >= 0) then
    begin
      Owners := TModelQuery.CreateFor(R.FTarget);
      Owners.InitRelation(R, Self);
      Owners.Update([R.FTargetInfo.Props[R.FTargetInfo.FUpdated].Col, NowSeconds]);
    end;
  end;
end;

function TModelBase.Snapshot_: TModelBase;
var
  I: Integer;
begin
  Result := TModelBase(FInfo.Cls.NewInstance);
  Result.FInfo := FInfo;
  Result.Create;
  for I := 0 to High(FInfo.Props) do Result.Assign(I, ValueAt(I, True));
  Result.FOrig := Copy(FOrig);
  Result.FExists := FExists;
  Result.FCreated_ := FCreated_;
  if FMore = nil then Exit;
  Result.More^.Changes := Copy(FMore^.Changes);
  Result.FMore^.Extras := Copy(FMore^.Extras);
end;

procedure TModelBase.DoReplicate(Copy_: TModelBase; const Except_: array of string);
var
  I: Integer;
  Skip_: array of Boolean;
  N: string;
begin
  Info;
  Copy_.InitOrig;
  SetLength(Skip_, Length(FInfo.Props));
  for N in Except_ do Skip_[FInfo.NeedProp(N)] := True;
  for I in FInfo.FUnique do Skip_[I] := True;
  if FInfo.FKey >= 0 then Skip_[FInfo.FKey] := True;
  if FInfo.FCreated >= 0 then Skip_[FInfo.FCreated] := True;
  if FInfo.FUpdated >= 0 then Skip_[FInfo.FUpdated] := True;
  for I := 0 to High(FInfo.Props) do
    if not Skip_[I] and not FInfo.Props[I].IsExtra then Copy_.Assign(I, ValueAt(I, True));
  for I := 0 to High(FInfo.Relations) do
    if IsLoaded(FInfo.Relations[I]) then Copy_.SetRelated(FInfo.Relations[I], GetRelated(FInfo.Relations[I]));
  Copy_.Fire(evReplicating);
end;

{ ---- attributes ---- }

procedure TModelBase.SetExtra(const Name: string; const V: TDbValue; IsBool: Boolean);
var
  I: Integer;
  M: PModelMore;
begin
  M := More;
  for I := 0 to High(M^.Extras) do
    if M^.Extras[I].Name = Name then
    begin
      M^.Extras[I].Value := V;
      Exit;
    end;
  I := Length(M^.Extras);
  SetLength(M^.Extras, I + 1);
  M^.Extras[I].Name := Name;
  M^.Extras[I].Value := V;
  M^.Extras[I].IsBool := IsBool;
end;

function AccessorValue(O: TObject; P: PPropInfo): TDbValue;
begin
  case P^.PropType^.Kind of
    tkInteger, tkInt64, tkQWord: Result := GetInt64Prop(O, P);
    tkBool: Result := GetOrdProp(O, P) <> 0;
    tkEnumeration: Result := GetEnumProp(O, P);
    tkFloat:
      if P^.PropType = TypeInfo(TDateTime) then Result := TDateTime(GetFloatProp(O, P))
      else if P^.PropType = TypeInfo(TDate) then Result := TDate(GetFloatProp(O, P))
      else if GetTypeData(P^.PropType)^.FloatType = ftCurr then Result := Currency(GetFloatProp(O, P))
      else Result := Double(GetFloatProp(O, P));
    tkClass:
      begin
        if GetObjectProp(O, P) = nil then Exit(DbNull);
        Result := ObjectToJson(GetObjectProp(O, P));
        Result.Kind := dkJson;
      end;
  else
    Result := string(GetStrProp(O, P));
  end;
end;

function FindAttribute(M: TModelBase; const Name: string; out V: TDbValue): Boolean;
var
  I: Integer;
  R: TRelationDef;
  O: TObject;
begin
  Result := True;
  V := DbNull;
  I := Pos('.', Name);
  if I > 0 then
  begin
    R := M.Info.Relation(Copy(Name, 1, I - 1));
    if R.Many then raise EModel.Create('Path through a to-many relation: ' + Name);
    O := M.GetRelation(R.FName);
    if O <> nil then V := TModelBase(O).GetAttribute(Copy(Name, I + 1, MaxInt));
    Exit;
  end;
  I := M.Info.PropOf(Name);
  if I >= 0 then
  begin
    if M.FInfo.Props[I].IsExtra and (M.FOrig <> nil) and (M.FOrig[I].State = osNone) then Exit(False);
    V := M.ValueAt(I, True);
    Exit;
  end;
  if M.FMore <> nil then
    for I := 0 to High(M.FMore^.Extras) do
      if SameText(M.FMore^.Extras[I].Name, Name) then
      begin
        V := M.FMore^.Extras[I].Value;
        Exit;
      end;
  for I := 0 to High(M.FInfo.Accessors) do
    if SameText(M.FInfo.Accessors[I].Name, Name) or SameText(SnakeCase(M.FInfo.Accessors[I].Name), Name) then
    begin
      V := AccessorValue(M, M.FInfo.Accessors[I].Info);
      Exit;
    end;
  Result := False;
end;

function TModelBase.GetAttribute(const Name: string): TDbValue;
begin
  if not FindAttribute(Self, Name, Result) then
    raise EModel.CreateFmt('%s has no attribute %s', [ClassName, Name]);
end;

function TModelBase.HasAttribute(const Name: string): Boolean;
var
  I: Integer;
  V: TDbValue;
begin
  I := Info.PropOf(Name);
  if (I >= 0) and FExists and (FOrig <> nil) then Exit(FOrig[I].State <> osNone);
  Result := FindAttribute(Self, Name, V);
end;

procedure TModelBase.SetAttribute(const Name: string; const V: TDbValue);
var
  I: Integer;
begin
  I := Info.PropOf(Name);
  if I >= 0 then Assign(I, V) else SetExtra(Name, V, False);
end;

procedure TModelBase.SetNull(const Prop: string);
begin
  Assign(Info.NeedProp(Prop), DbNull);
end;

function TModelBase.IsNull(const Prop: string): Boolean;
begin
  Result := IsNullAt(Info.NeedProp(Prop));
end;

function TModelBase.IsDirty: Boolean;
var
  I: Integer;
begin
  Info;
  for I := 0 to High(FInfo.Props) do
    if IsDirtyAt(I) then Exit(True);
  Result := False;
end;

function TModelBase.IsDirty(const Prop: string): Boolean;
begin
  Result := IsDirtyAt(Info.NeedProp(Prop));
end;

function TModelBase.IsDirty(const Names: array of string): Boolean;
var
  N: string;
begin
  for N in Names do
    if IsDirty(N) then Exit(True);
  Result := False;
end;

function TModelBase.IsClean: Boolean;
begin
  Result := not IsDirty;
end;

function TModelBase.IsClean(const Prop: string): Boolean;
begin
  Result := not IsDirty(Prop);
end;

function TModelBase.WasChanged: Boolean;
begin
  Result := (FMore <> nil) and (FMore^.Changes <> nil);
end;

function TModelBase.WasChanged(const Prop: string): Boolean;
var
  I, K: Integer;
begin
  K := Info.NeedProp(Prop);
  if FMore <> nil then
    for I := 0 to High(FMore^.Changes) do
      if FMore^.Changes[I].Index = K then Exit(True);
  Result := False;
end;

function TModelBase.WasChanged(const Names: array of string): Boolean;
var
  N: string;
begin
  for N in Names do
    if WasChanged(N) then Exit(True);
  Result := False;
end;

function TModelBase.GetChanges: TJson;
var
  I: Integer;
begin
  Result := TJson.New(jkObject);
  if FMore = nil then Exit;
  for I := 0 to High(FMore^.Changes) do
    Result.Add(FInfo.Props[FMore^.Changes[I].Index].Col, ValueToJson(ValueAt(FMore^.Changes[I].Index, True)));
end;

function TModelBase.GetPrevious: TJson;
var
  I: Integer;
begin
  Result := TJson.New(jkObject);
  if FMore = nil then Exit;
  for I := 0 to High(FMore^.Changes) do
    Result.Add(FInfo.Props[FMore^.Changes[I].Index].Col, ValueToJson(FMore^.Changes[I].Before));
end;

function TModelBase.GetDirty: TJson;
var
  I: Integer;
begin
  Result := TJson.New(jkObject);
  Info;
  for I := 0 to High(FInfo.Props) do
    if IsDirtyAt(I) then Result.Add(FInfo.Props[I].Col, ValueToJson(ValueAt(I, True)));
end;

function TModelBase.GetOriginal(const Prop: string): TDbValue;
begin
  Result := OrigAt(Info.NeedProp(Prop));
end;

function TModelBase.GetOriginal: TJson;
var
  I: Integer;
begin
  Result := TJson.New(jkObject);
  Info;
  for I := 0 to High(FInfo.Props) do
    if (FOrig <> nil) and (FOrig[I].State <> osNone) then Result.Add(FInfo.Props[I].Col, ValueToJson(OrigAt(I)));
end;

procedure TModelBase.SyncOriginal;
begin
  Info;
  Snapshot;
end;

function TModelBase.IsSame(Other: TModelBase): Boolean;
begin
  if (Other = nil) or (Other.Info.QTable <> Info.QTable) or (Other.FInfo.Db <> FInfo.Db) then Exit(False);
  if IsNullAt(FInfo.FKey) then Exit(False);
  Result := KeyValue.AsText = Other.KeyValue.AsText;
end;

function TModelBase.IsNot(Other: TModelBase): Boolean;
begin
  Result := not IsSame(Other);
end;

function TModelBase.KeyValue: TDbValue;
begin
  Info.KeyColumn;
  Result := ValueAt(FInfo.FKey);
end;

{ ---- JSON ---- }

function ListHas(const L: TStringArray; const Item: string): Boolean;
var
  N: string;
begin
  for N in L do
    if N = Item then Exit(True);
  Result := False;
end;

function TModelBase.VisibleName(const Snake: string; Hidden: Boolean): Boolean;
begin
  if FMore = nil then Exit(not Hidden);
  if FMore^.ShowOnly then Exit(ListHas(FMore^.Show, Snake));
  if ListHas(FMore^.Show, Snake) then Exit(True);
  Result := not Hidden and not ListHas(FMore^.Hide, Snake);
end;

{ Mode: 0 = MakeHidden, 1 = MakeVisible, 2 = SetVisible, 3 = Append }
procedure TModelBase.DoVisibility(const Names: array of string; Mode: Integer);
var
  M: PModelMore;
  N, C: string;
  I: Integer;
  Kept: TStringArray;

  procedure Drop(var L: TStringArray; const Item: string);
  var
    X: string;
  begin
    Kept := nil;
    for X in L do
      if X <> Item then AddName(Kept, X);
    L := Kept;
  end;

begin
  M := More;
  if Mode = 2 then
  begin
    M^.ShowOnly := True;
    M^.Show := nil;
  end;
  for N in Names do
  begin
    I := Info.PropOf(N);
    if I >= 0 then C := FInfo.Props[I].Col else C := SnakeCase(N);
    case Mode of
      0:
        begin
          Drop(M^.Show, C);
          AddName(M^.Hide, C);
        end;
      1, 2:
        begin
          Drop(M^.Hide, C);
          AddName(M^.Show, C);
        end;
      3:
        begin
          AddName(M^.Append, C);
        end;
    end;
  end;
end;

procedure WriteCastJson(var W: TJsonWriter; O: TObject; P: PModelProp);
var
  N: Int64;
  T: string;
begin
  case P^.Cast of
    ckDecimal:
      begin
        ReadProp(O, P, N, T);
        if P^.Kind = pkDouble then
        begin
          if not (Abs(PDouble(@N)^) < 9e14) then
          begin
            Str(PDouble(@N)^:0:P^.Decimals, T);
            W.Text(T);
            Exit;
          end;
          N := Round(PDouble(@N)^ * 10000);
        end;
        W.Text(FixedMoney(N, P^.Decimals));
        Exit;
      end;
    ckFormat:
      begin
        ReadProp(O, P, N, T);
        W.Text(FormatDateChars(P^.CastArg, PDateTime(@N)^));
        Exit;
      end;
  end;
end;

procedure WriteAccessor(var W: TJsonWriter; O: TObject; Info: PPropInfo);
begin
  WriteValue(W, AccessorValue(O, Info), False);
end;

procedure WritePropJson(var W: TJsonWriter; O: TObject; P: PModelProp; Depth: Integer);
var
  A: Pointer;
begin
  if P^.Cast in [ckDecimal, ckFormat] then
  begin
    WriteCastJson(W, O, P);
    Exit;
  end;
  A := Pointer(O) + P^.Offset;
  if P^.Direct then
    case P^.Kind of
      pkInt32: W.Int(PLongint(A)^);
      pkInt64: W.Int(PInt64(A)^);
      pkText: W.Text(PAnsiString(A)^);
      pkDouble: W.Float(PDouble(A)^);
      pkMoney: W.Money(PInt64(A)^);
      pkDate: W.DateOnly(PDouble(A)^);
      pkDateTime: W.Date(PDouble(A)^);
      pkBool: if OrdAt(A, P^.Size) <> 0 then W.Raw('true', 4) else W.Raw('false', 5);
      pkEnum: W.Text(P^.Names[OrdAt(A, P^.Size)]);
      pkJson: W.Obj(TObject(PPointer(A)^), Depth + 1);
    else
      WriteAccessor(W, O, P^.Info);
    end
  else
    WriteAccessor(W, O, P^.Info);
end;

function TModelBase.WriteJson(var W: TJsonWriter; Depth: Integer): Boolean;
var
  I: Integer;
  P: PModelProp;
  First: Boolean;
  R: TRelationDef;
  L: TStringArray;

  procedure Name(const Prefix: string);
  begin
    if First then First := False else W.Ch(',');
    W.Add(Prefix);
  end;

begin
  Result := True;
  First := True;
  Info;
  W.Ch('{');
  for I := 0 to High(FInfo.Props) do
  begin
    P := @FInfo.Props[I];
    if FMore = nil then
    begin
      if P^.Hidden then Continue;
    end
    else if not VisibleName(P^.Col, P^.Hidden) then Continue;
    if (P^.IsExtra or FExists) and ((FOrig = nil) or (FOrig[I].State = osNone)) then Continue; { not in the Select }
    Name(P^.Prefix);
    if IsNullAt(I) then W.Null else WritePropJson(W, Self, P, Depth);
  end;
  if FMore <> nil then
    for I := 0 to High(FMore^.Extras) do
      if VisibleName(FMore^.Extras[I].Name, False) then
      begin
        Name(JsonString(FMore^.Extras[I].Name) + ':');
        WriteValue(W, FMore^.Extras[I].Value, FMore^.Extras[I].IsBool);
      end;
  if FInfo.Accessors <> nil then
  begin
    L := nil;
    if FMore <> nil then L := FMore^.Append;
    for I := 0 to High(FInfo.Accessors) do
      if (FInfo.Accessors[I].Append or ((L <> nil) and ListHas(L, SnakeCase(FInfo.Accessors[I].Name)))) and
         VisibleName(SnakeCase(FInfo.Accessors[I].Name), FInfo.Accessors[I].Hidden) then
      begin
        Name(FInfo.Accessors[I].Prefix);
        if FInfo.Accessors[I].Info^.PropType^.Kind = tkClass then W.Obj(GetObjectProp(Self, FInfo.Accessors[I].Info), Depth + 1)
        else WriteValue(W, AccessorValue(Self, FInfo.Accessors[I].Info), False);
      end;
  end;
  { in a cycle (customer -> orders -> customer) only the attributes are output }
  if (FLoaded <> 0) and not FWriting then
  begin
    FWriting := True;
    try
      for R in FInfo.Relations do
        if IsLoaded(R) and VisibleName(R.FSnake, R.FHidden) then
        begin
          Name(R.FPrefix);
          W.Obj(GetRelated(R), Depth + 1);
        end;
    finally
      FWriting := False;
    end;
  end;
  if (FMore <> nil) and (FMore^.Pivot <> nil) and VisibleName(FMore^.PivotName, False) then
  begin
    Name(JsonString(FMore^.PivotName) + ':');
    W.Obj(FMore^.Pivot, Depth + 1);
  end;
  W.Ch('}');
end;

function TModelBase.ToJson: string;
begin
  Result := ObjectToJson(Self);
end;

function TModelBase.ToArray: TJson;
begin
  Result := ParseJson(ObjectToJson(Self));
end;

function TModelBase.ResponseStatus: Integer;
begin
  if FCreated_ then Result := 201 else Result := 200;
end;

function TModelBase.Pivot: TPivot;
begin
  if FMore = nil then Result := nil else Result := FMore^.Pivot;
end;

{ ---- relations in the object ---- }

function TModelBase.IsLoaded(R: TRelationDef): Boolean;
begin
  Result := FLoaded and (QWord(1) shl R.FIndex) <> 0;
end;

function TModelBase.GetRelated(R: TRelationDef): TObject;
begin
  if R.FOffset >= 0 then Result := TObject(PPointer(Pointer(Self) + R.FOffset)^)
  else if (FMore <> nil) and (R.FIndex < Length(FMore^.Related)) then Result := FMore^.Related[R.FIndex]
  else Result := nil;
end;

procedure TModelBase.SetRelated(R: TRelationDef; Obj: TObject);
begin
  FLoaded := FLoaded or (QWord(1) shl R.FIndex);
  if R.FOffset >= 0 then
  begin
    PPointer(Pointer(Self) + R.FOffset)^ := Pointer(Obj);
    Exit;
  end;
  More;
  if Length(FMore^.Related) = 0 then SetLength(FMore^.Related, Length(Info.Relations));
  FMore^.Related[R.FIndex] := Obj;
end;

function TModelBase.RelationLoaded(const Name: string): Boolean;
begin
  Result := IsLoaded(Info.Relation(Name));
end;

function TModelBase.GetRelation(const Name: string): TObject;
var
  R: TRelationDef;
begin
  R := Info.Relation(Name);
  if not IsLoaded(R) then
  begin
    if NoLazyLoading and FFromList then
      raise ELazyLoading.CreateFmt('Relation %s of %s was not loaded: use Include (avoids one query per record)', [Name, ClassName]);
    DoLoad([Name], nil, True);
  end;
  Result := GetRelated(R);
end;

procedure TModelBase.SetRelation(const Name: string; Obj: TObject);
var
  R: TRelationDef;
begin
  R := Info.Relation(Name);
  if Obj <> nil then
    if R.Many then
    begin
      if not (Obj is TModelCollection) then R.Fail('expects a collection');
    end
    else if not (Obj is TModelBase) or ((R.FTarget <> nil) and not Obj.InheritsFrom(R.FTarget)) then R.Fail('expects another model');
  SetRelated(R, Obj);
end;

procedure TModelBase.UnsetRelation(const Name: string);
var
  R: TRelationDef;
begin
  R := Info.Relation(Name);
  SetRelated(R, nil);
  FLoaded := FLoaded and not (QWord(1) shl R.FIndex);
end;

procedure TModelBase.Associate(const Relation: string; Owner: TModelBase);
var
  R: TRelationDef;
begin
  R := Info.Relation(Relation);
  if Owner = nil then
  begin
    Dissociate(Relation);
    Exit;
  end;
  case R.FKind of
    rkBelongsTo:
      begin
        if not Owner.InheritsFrom(R.FTarget) then R.Fail('expects ' + R.FTarget.ClassName);
        Assign(R.FParentProp, Owner.ValueAt(Owner.Info.NeedProp(R.FLocalKey), True));
      end;
    rkMorphTo:
      begin
        Assign(R.FParentProp, Owner.KeyValue);
        Assign(R.FTypeProp, MorphNameOf(Owner.ClassType));
      end;
  else
    R.Fail('Associate only applies to BelongsTo and MorphTo');
  end;
  SetRelated(R, Owner);
end;

procedure TModelBase.Dissociate(const Relation: string);
var
  R: TRelationDef;
begin
  R := Info.Relation(Relation);
  if not (R.FKind in [rkBelongsTo, rkMorphTo]) then R.Fail('Dissociate only applies to BelongsTo and MorphTo');
  Assign(R.FParentProp, DbNull);
  if R.FKind = rkMorphTo then Assign(R.FTypeProp, DbNull);
  SetRelated(R, nil);
end;

procedure TModelBase.StartRelation(Rel: TModelQuery; const Name: string);
var
  R: TRelationDef;
begin
  R := Info.Relation(Name);
  if R.FKind = rkMorphTo then
  begin
    if not IsNullAt(R.FTypeProp) then
      if not GetMorphedModel(ValueAt(R.FTypeProp).AsText).InheritsFrom(Rel.FInfo.Cls) then
        R.Fail('the owner is of another type');
  end
  else if not R.FTarget.InheritsFrom(Rel.FInfo.Cls) then
    R.Fail('it is for ' + R.FTarget.ClassName + ', not ' + Rel.FInfo.Cls.ClassName);
  Rel.InitRelation(R, Self);
end;

function TModelBase.RelationQuery(const Name: string): TModelQuery;
var
  R: TRelationDef;
begin
  R := Info.Relation(Name);
  if R.FTarget = nil then R.Fail('use Related with the owner type');
  Result := TModelQuery.CreateFor(R.FTarget);
  StartRelation(Result, Name);
end;

function TModelBase.OwnerRelation(Owner: TClass; const Name: string): string;
var
  R: TRelationDef;
begin
  if Name <> '' then
  begin
    R := Info.FindRelation(Name);
    if (R <> nil) and (R.FKind in [rkBelongsTo, rkMorphTo]) then Exit(R.FName);
    Exit('');
  end;
  { if there is more than one, the one with the class name }
  Result := '';
  for R in Info.Relations do
    if (R.FKind = rkBelongsTo) and Owner.InheritsFrom(R.FTarget) and ((Result = '') or SameText(R.FSnake, BaseName(Owner))) then
      Result := R.FName;
end;

function TModelBase.ChildRelation(Child: TClass; const Name: string): string;
var
  R: TRelationDef;
begin
  if Name <> '' then
  begin
    R := Info.FindRelation(Name);
    if (R <> nil) and not (R.FKind in [rkBelongsTo, rkMorphTo]) then Exit(R.FName);
    Exit('');
  end;
  Result := '';
  for R in Info.Relations do
    if not (R.FKind in [rkBelongsTo, rkMorphTo, rkHasOneThrough, rkHasManyThrough]) and Child.InheritsFrom(R.FTarget) and
       ((Result = '') or SameText(R.FSnake, PluralName(BaseName(Child)))) then
      Result := R.FName;
end;

function TModelBase.IsManyToMany(const Relation: string): Boolean;
var
  R: TRelationDef;
begin
  R := Info.FindRelation(Relation);
  Result := (R <> nil) and R.HasPivot;
end;

procedure TModelBase.Adopt(const Relation: string; Child: TModelBase);
begin
  RelationQuery(Relation).FillRelation(Child);
end;

function TModelBase.RawAttributes: TJson;
var
  I: Integer;
begin
  Result := TJson.New(jkObject);
  for I := 0 to High(Info.Props) do
    if not FInfo.Props[I].IsExtra then Result.Add(FInfo.Props[I].Col, ValueToJson(ValueAt(I, True)));
end;

generic function TModelBase.Related<R>(const Name: string): specialize TQuery<R>;
begin
  Result := specialize TQuery<R>.CreateFor(TModelClass(Pointer(R)));
  StartRelation(Result, Name);
end;

{ ---- routes, pruning and boot ---- }

class function TModelBase.GetRouteKeyName: string;
begin
  Result := InfoOf(Self).FRouteKey;
  if Result = '' then Result := InfoOf(Self).KeyColumn;
end;

function TModelBase.GetRouteKey: string;
begin
  Result := GetAttribute(GetRouteKeyName).AsText;
end;

function RouteFind(Start: TModelQuery; const Value, Field: string): TBindable;
var
  I: Integer;
  F: string;
  N: Int64;
  Code: Integer;
begin
  F := Field;
  if F = '' then F := Start.FInfo.Cls.GetRouteKeyName;
  I := Start.FInfo.NeedProp(F);
  { without this MySQL would find record 1 for "/customers/1abc" }
  if Start.FInfo.Props[I].Kind in [pkInt32, pkInt64, pkAnyInt] then
  begin
    Val(Value, N, Code);
    if (Code <> 0) or (Value[1] in ['$', '%', '&', '+', ' ', 'x', 'X', '0']) and (Value <> '0') then Exit(nil);
    Start.DoWhere('AND', F, '=', N);
  end
  else
    Start.DoWhere('AND', F, '=', Value);
  Result := Start.FetchFirst(False);
end;

class function TModelBase.ResolveRouteBinding(const Value, Field: string): TBindable;
begin
  if Value = '' then Exit(nil);
  Result := RouteFind(TModelQuery.CreateFor(TModelClass(Self)), Value, Field);
end;

class function TModelBase.ResolveSoftDeletableRouteBinding(const Value, Field: string): TBindable;
var
  Start: TModelQuery;
begin
  if Value = '' then Exit(nil);
  Start := TModelQuery.CreateFor(TModelClass(Self));
  Start.DoTrashed(tmWith);
  Result := RouteFind(Start, Value, Field);
end;

function TModelBase.ResolveChildRouteBinding(const Relation, Value, Field: string): TBindable;
var
  R: TRelationDef;
  Start: TModelQuery;
begin
  if Value = '' then Exit(nil);
  R := Info.FindRelation(Relation);
  if R = nil then R := Info.FindRelation(PluralName(Relation));
  if R = nil then Info.Relation(Relation);
  R.Resolve;
  if R.FKind = rkMorphTo then R.Fail('cannot be used in a nested route');
  Start := TModelQuery.CreateFor(R.FTarget);
  Start.InitRelation(R, Self);
  Result := RouteFind(Start, Value, Field);
end;

class function TModelBase.GetMorphClass: string;
begin
  Result := MorphNameOf(Self);
end;

class function TModelBase.UnguardedQuery: TModelQuery;
begin
  Result := TModelQuery.CreateFor(TModelClass(Self));
  Result.FTrashed := tmWith;
  Result.FNoScopes := True;
  Result.FIncludes := nil;
end;

class function TModelBase.Prunable: TModelQuery;
begin
  Result := nil;
end;

class function TModelBase.MassPrunable: Boolean;
begin
  Result := False;
end;

class function TModelBase.Prune(ChunkSize: Integer): Int64;
var
  Old: TModelQuery;
  Reader: TChunkReader;
  L: TManagedList;
  M: TModelBase;
  I: Integer;
  More_: Boolean;
begin
  Result := 0;
  BeginScope;
  try
    Old := Prunable;
    if Old = nil then raise EModel.Create(ClassName + ' does not define Prunable');
    if InfoOf(TModelClass(Self)).FDeleted >= 0 then Old.FTrashed := tmWith;
    if MassPrunable then Exit(Old.ForceDelete);
    Reader := Old.EachReader(ChunkSize, '', False, True);
    try
      repeat
        More_ := Old.ReadChunk(Reader, L, nil);
        if More_ then
          for I := 0 to L.Count - 1 do
          begin
            M := TModelBase(L[I]);
            M.Pruning;
            if M.ForceDelete then Inc(Result);
          end;
      until not More_;
    finally
      Reader.Free;
    end;
  finally
    EndScope;
  end;
end;

class procedure TModelBase.Observe(Observer: TObserverClass);
var
  E: TObserverEntry;
  I: Integer;
  M: TModelInfo;
begin
  E.Cls := TModelClass(Self);
  E.Observer := Observer.Create;
  EnterCriticalSection(InfoLock);
  try
    SetLength(AllObservers, Length(AllObservers) + 1);
    AllObservers[High(AllObservers)] := E;
    for I := 0 to High(Infos) do
    begin
      M := Infos[I];
      while M <> nil do
      begin
        if M.Cls.InheritsFrom(E.Cls) then
        begin
          SetLength(M.FObservers, Length(M.FObservers) + 1);
          M.FObservers[High(M.FObservers)] := E.Observer;
        end;
        M := M.FNext;
      end;
    end;
  finally
    LeaveCriticalSection(InfoLock);
  end;
end;

class procedure TModelBase.PreventLazyLoading(On_: Boolean);
begin
  NoLazyLoading := On_;
end;

class procedure TModelBase.PreventSilentlyDiscardingAttributes(On_: Boolean);
begin
  NoSilentDiscard := On_;
end;

class procedure TModelBase.ShouldBeStrict(On_: Boolean);
begin
  NoLazyLoading := On_;
  NoSilentDiscard := On_;
end;

constructor TObserverBase.Create;
begin
end;

function TObserverBase.AfterCommit: Boolean;
begin
  Result := False;
end;

{ ---------- reading rows ---------- }

function KeyFrom(const V: TDbValue; AsText: Boolean): TKey; forward;

procedure TModelSink.Start(Stmt: TDbStmt);
var
  I: Integer;
  N: string;
begin
  if Stmt.MapKey <> Pointer(Info) then
  begin
    Stmt.ColumnsChanged;
    Map := TRowMap.Create;
    Stmt.Map := Map;
    SetLength(Map.Prop, Length(Stmt.Cols));
    SetLength(Map.Names, Length(Stmt.Cols));
    SetLength(Map.Bools, Length(Stmt.Cols));
    for I := 0 to High(Stmt.Cols) do
    begin
      N := Stmt.Cols[I].Name;
      Map.Names[I] := N;
      Map.Prop[I] := Info.PropOf(N);
      if Map.Prop[I] >= 0 then Continue;
      Map.Prop[I] := mcExtra;
      Map.Bools[I] := ListHas(Bools, N);
      if N = ThroughCol then Map.Prop[I] := mcThrough
      else if N = RowCol then Map.Prop[I] := mcIgnore
      else if Copy(N, 1, 6) = 'pivot_' then
      begin
        Map.Prop[I] := mcPivot;
        AddName(Map.PivotNames, Copy(N, 7, MaxInt));
      end;
    end;
    Stmt.MapKey := Info;
  end;
  Map := TRowMap(Stmt.Map);
end;

procedure AddExtra(M: TModelBase; Map: TRowMap; I: Integer; C: PDbCell; Rel: TRelationDef);
var
  R: PModelMore;
  N: Integer;
begin
  if Map.Prop[I] = mcIgnore then Exit;
  R := M.More;
  case Map.Prop[I] of
    mcExtra: M.SetExtra(Map.Names[I], CellToValue(C), Map.Bools[I]);
    mcThrough: R^.Through := CellToValue(C);
    mcPivot:
      begin
        if R^.Pivot = nil then
        begin
          R^.Pivot := TPivot.Create;
          R^.Pivot.FNames := Map.PivotNames; { shared: nobody modifies it }
          R^.PivotName := 'pivot';
          if Rel <> nil then
          begin
            R^.PivotName := Rel.FPivotName;
            R^.Pivot.FTable := Rel.FTable;
          end;
        end;
        N := Length(R^.Pivot.FValues);
        SetLength(R^.Pivot.FValues, N + 1);
        R^.Pivot.FValues[N] := CellToValue(C);
      end;
  end;
end;

type
  POrig = ^TOrig;

{ The common path of WriteProp + ReadProp, without a local string (which would cost a try/finally per field).
  False = not a simple case }
function StoreDirect(M: Pointer; A: PModelProp; C: PDbCell; O: POrig): Boolean;
var
  P: Pointer;
begin
  Result := False;
  if not A^.Direct or A^.IsNullable then Exit;
  P := M + A^.Offset;
  case A^.Kind of
    pkInt64:
      begin
        if C^.Kind <> dkInt then Exit;
        PInt64(P)^ := C^.I;
        O^.Num := C^.I;
      end;
    pkInt32:
      begin
        if not (C^.Kind in [dkInt, dkUInt]) or (C^.I > High(LongInt)) or (C^.I < Low(LongInt)) then Exit;
        PLongint(P)^ := C^.I;
        O^.Num := C^.I;
      end;
    pkText:
      begin
        if (C^.Kind <> dkText) or (A^.Cast = ckEncrypted) then Exit;
        SetString(O^.Str, C^.P, C^.Len);
        PAnsiString(P)^ := O^.Str;
      end;
    pkMoney:
      begin
        if C^.Kind <> dkDecimal then Exit;
        O^.Num := TextToMoney(C^.P, C^.Len);
        PInt64(P)^ := O^.Num;
      end;
    pkDate, pkDateTime, pkDouble:
      begin
        if not (C^.Kind in [dkDate, dkDateTime, dkFloat]) then Exit;
        PDouble(P)^ := C^.D;
        if C^.D <> 0 then O^.Num := PInt64(@C^.D)^ else O^.Num := 0;
      end;
    pkBool:
      begin
        if C^.Kind <> dkInt then Exit;
        O^.Num := Ord(C^.I <> 0);
        SetOrdAt(P, A^.Size, O^.Num);
      end;
  else
    Exit;
  end;
  O^.State := osValue;
  Result := True;
end;

procedure TModelSink.Row(Cells: PDbCell);
var
  M: TModelBase;
  I, P: Integer;
  O: ^TOrig;
  A: PModelProp;
  C: PDbCell;
begin
  if One <> nil then M := One
  else
  begin
    { FInfo before the constructor: that is how it knows not to set the initial values }
    M := TModelBase(Info.Cls.NewInstance);
    M.FInfo := Info;
    M.Create;
    List.Add(M);
  end;
  SetLength(M.FOrig, Length(Info.Props));
  M.FExists := True;
  C := Cells;
  for I := 0 to High(Map.Prop) do
  begin
    P := Map.Prop[I];
    if P < 0 then AddExtra(M, Map, I, C, Rel)
    else
    begin
      O := @M.FOrig[P];
      A := @Info.Props[P];
      if C^.Kind = dkNull then
      begin
        ClearProp(M, A);
        O^.Num := 0;
        O^.Str := '';
        O^.State := osNull;
      end
      else if not StoreDirect(M, A, C, O) then
      begin
        WriteProp(M, A, C);
        case A^.Kind of
          pkInt64: O^.Num := PInt64(Pointer(M) + A^.Offset)^;
          pkInt32: O^.Num := PLongint(Pointer(M) + A^.Offset)^;
          pkText: if A^.Direct then O^.Str := PAnsiString(Pointer(M) + A^.Offset)^ else O^.Str := GetStrProp(M, A^.Info);
          pkJson: SetString(O^.Str, C^.P, C^.Len);
        else
          ReadProp(M, A, O^.Num, O^.Str);
        end;
        O^.State := osValue;
      end;
    end;
    Inc(C);
  end;
end;

function TModelTextSink.MapKey: Pointer;
begin
  { +1 tells this map apart from the one TModelSink uses for the same SQL }
  Result := Pointer(Info) + 1;
end;

procedure TModelTextSink.Describe(const Col: TDbColumn; var R: TColJson);
var
  I: Integer;
  P: PModelProp;
begin
  I := Info.PropOf(Col.Name);
  if I < 0 then
  begin
    if Col.Name = RowCol then R.Mode := cmSkip
    else if ListHas(Bools, Col.Name) then R.Mode := cmBool
    else if Col.Kind = dkDateTime then R.Mode := cmDateTime;
    Exit;
  end;
  P := @Info.Props[I];
  R.Prefix := P^.Prefix;
  if P^.Hidden then R.Mode := cmSkip
  else if P^.Cast = ckFormat then
  begin
    R.Mode := cmFormat;
    R.Format := P^.CastArg;
  end
  else if P^.Cast = ckDecimal then
  begin
    R.Mode := cmDecimal;
    R.Decimals := P^.Decimals;
  end
  else
    case P^.Kind of
      pkBool: R.Mode := cmBool;
      pkDate: R.Mode := cmDate;
      pkDateTime: R.Mode := cmDateTime;
      pkText: R.Mode := cmText;
      pkEnum:
        begin
          R.Mode := cmEnum;
          R.Names := P^.Names;
        end;
    end;
end;

{ ---------- key map ---------- }

procedure TKeyMap.Init(Count: Integer; AText: Boolean);
var
  Size: Integer;
begin
  Text := AText;
  Size := 16;
  while Size < Count * 2 do Size := Size * 2;
  Keys := nil;
  Vals := nil;
  SetLength(Keys, Size);
  SetLength(Vals, Size);
  Mask := Size - 1;
end;

{ position of the key or of the slot where it would go }
function TKeyMap.Slot(const K: TKey): Integer;
var
  H: Cardinal;
  I: Integer;
begin
  if Text then
  begin
    H := 5381;
    for I := 1 to Length(K.T) do H := Cardinal(QWord(H) * 33) xor Ord(K.T[I]);
    Result := H and Mask;
    while (Vals[Result] <> nil) and (Keys[Result].T <> K.T) do Result := (Result + 1) and Mask;
  end
  else
  begin
    {$push}{$q-}{$r-}
    Result := Integer((QWord(K.N) * QWord($9E3779B97F4A7C15)) shr 33) and Mask;
    {$pop}
    while (Vals[Result] <> nil) and (Keys[Result].N <> K.N) do Result := (Result + 1) and Mask;
  end;
end;

function KeyFrom(const V: TDbValue; AsText: Boolean): TKey;
begin
  Result.N := 0;
  Result.T := '';
  if AsText then Result.T := V.AsText else Result.N := V.AsInt;
end;

{ False = null or empty }
function ReadKey(M: TModelBase; Index: Integer; AsText: Boolean; out K: TKey): Boolean;
var
  P: PModelProp;
begin
  P := @M.Info.Props[Index];
  K.T := '';
  if not AsText and P^.Direct and (P^.Kind = pkInt64) then
  begin
    K.N := PInt64(Pointer(M) + P^.Offset)^;
    if P^.IsNullable and not PBoolean(Pointer(M) + P^.HasOffset)^ then K.N := 0;
  end
  else if M.IsNullAt(Index) then K.N := 0
  else K := KeyFrom(M.ValueAt(Index, True), AsText);
  if AsText then Result := K.T <> '' else Result := K.N <> 0;
end;

{ ---------- loading relations ---------- }

procedure LoadPath(List: TManagedList; Info: TModelInfo; const Item: TIncludeItem; Missing: Boolean); forward;

function SplitPath(const Path: string; out Rest: string): string;
var
  I: Integer;
begin
  I := Pos('.', Path);
  if I = 0 then
  begin
    Rest := '';
    Exit(Path);
  end;
  Result := Copy(Path, 1, I - 1);
  Rest := Copy(Path, I + 1, MaxInt);
end;

{ the related records already loaded for the whole list }
procedure Gather(List: TManagedList; R: TRelationDef; Out_: TManagedList);
var
  I, J: Integer;
  O: TObject;
begin
  for I := 0 to List.Count - 1 do
  begin
    O := TModelBase(List[I]).GetRelated(R);
    if O = nil then Continue;
    if O is TModelBase then Out_.Add(O)
    else
      for J := 0 to TManagedList(O).Count - 1 do Out_.Add(TManagedList(O)[J]);
  end;
end;

procedure GiveDefaults(List: TManagedList; R: TRelationDef);
var
  I: Integer;
  M, D: TModelBase;
begin
  if not R.FDefault then Exit;
  for I := 0 to List.Count - 1 do
  begin
    M := TModelBase(List[I]);
    if M.GetRelated(R) <> nil then Continue;
    D := R.FTarget.Create;
    D.DoFill(R.FDefaultPairs, True);
    M.SetRelated(R, D);
  end;
end;

{ one query per owner type }
procedure LoadMorphTo(List: TManagedList; Info: TModelInfo; R: TRelationDef; Constraint: TModelQuery);
var
  Types: TStringArray;
  T: string;
  Cls: TModelClass;
  Other: TModelInfo;
  Part, Found: TManagedList;
  Ids: TDbValues;
  Map: TKeyMap;
  K: TKey;
  I, N: Integer;
  M: TModelBase;
  Owners: TModelQuery;
  AsText: Boolean;
begin
  Types := nil;
  for I := 0 to List.Count - 1 do
  begin
    M := TModelBase(List[I]);
    M.SetRelated(R, nil);
    if M.IsNullAt(R.FTypeProp) then Continue;
    T := M.ValueAt(R.FTypeProp, True).AsText;
    if (T <> '') and not ListHas(Types, T) then AddName(Types, T);
  end;
  for T in Types do
  begin
    Cls := GetMorphedModel(T);
    Other := InfoOf(Cls);
    AsText := (Info.Props[R.FParentProp].Kind = pkText) or (Other.Props[Other.FKey].Kind = pkText);
    Part := TManagedList.Create;
    Ids := nil;
    Map.Init(List.Count, AsText);
    for I := 0 to List.Count - 1 do
    begin
      M := TModelBase(List[I]);
      if M.IsNullAt(R.FTypeProp) or (M.ValueAt(R.FTypeProp, True).AsText <> T) then Continue;
      if not ReadKey(M, R.FParentProp, AsText, K) then Continue;
      Part.Add(M);
      N := Map.Slot(K);
      if Map.Vals[N] <> nil then Continue;
      Map.Vals[N] := M;
      Map.Keys[N] := K;
      AddParams(Ids, [M.ValueAt(R.FParentProp, True)]);
    end;
    Found := TManagedList.Create;
    I := 0;
    while I < Length(Ids) do
    begin
      if (Constraint <> nil) and Constraint.FInfo.Cls.InheritsFrom(Cls) then Owners := TModelQuery(Constraint.CloneCore)
      else Owners := TModelQuery.CreateFor(Cls);
      Owners.Enclose;
      Owners.DoWhereIn('AND', Other.KeyColumn, Copy(Ids, I, KeysPerQuery), False);
      Owners.FetchInto(Found);
      Inc(I, KeysPerQuery);
    end;
    Map.Init(Found.Count, AsText);
    for I := 0 to Found.Count - 1 do
    begin
      ReadKey(TModelBase(Found[I]), Other.FKey, AsText, K);
      N := Map.Slot(K);
      Map.Keys[N] := K;
      Map.Vals[N] := Found[I];
    end;
    for I := 0 to Part.Count - 1 do
    begin
      M := TModelBase(Part[I]);
      ReadKey(M, R.FParentProp, AsText, K);
      M.SetRelated(R, Map.Vals[Map.Slot(K)]);
    end;
  end;
end;

{ inverse relation on the child, for Chaperone }
function InverseOf(R: TRelationDef): TRelationDef;
begin
  for Result in R.FTargetInfo.Relations do
  begin
    if (R.FKind in [rkHasMany, rkHasOne]) and (Result.FKind = rkBelongsTo) and SameText(Result.FForeignKey, R.FForeignKey) and
       R.FOwner.Cls.InheritsFrom(Result.FTarget) then
    begin
      Result.Resolve;
      Exit;
    end;
    if (R.FKind in [rkMorphMany, rkMorphOne]) and (Result.FKind = rkMorphTo) and SameText(Result.FMorphId, R.FMorphId) then
    begin
      Result.Resolve;
      Exit;
    end;
  end;
  Result := nil;
end;

{ loads a relation for everyone in the list with one query (per block of keys) }
procedure LoadRelated(List: TManagedList; Info: TModelInfo; R: TRelationDef; const Item: TIncludeItem);
var
  AsText: Boolean;
  Map, Kids: TKeyMap;
  K: TKey;
  Ids: TDbValues;
  Found: TManagedList;
  Page: TModelQuery;
  M, C: TModelBase;
  L: TModelCollection;
  I, J, N: Integer;
  Match: string;
  Inverse: TRelationDef;

  function ChildKey(Child: TModelBase; out Key: TKey): Boolean;
  begin
    if R.HasPivot then
    begin
      Key := KeyFrom(Child.FMore^.Pivot.FValues[0], AsText);
      Exit(True);
    end;
    if R.FKind in [rkHasOneThrough, rkHasManyThrough] then
    begin
      Key := KeyFrom(Child.FMore^.Through, AsText);
      Exit(True);
    end;
    Result := ReadKey(Child, R.FChildProp, AsText, Key);
  end;

begin
  AsText := Info.Props[R.FParentProp].Kind = pkText;
  if not R.HasPivot and not (R.FKind in [rkHasOneThrough, rkHasManyThrough]) then
    AsText := AsText or (R.FTargetInfo.Props[R.FChildProp].Kind = pkText);

  { distinct keys }
  Map.Init(List.Count, AsText);
  SetLength(Ids, List.Count);
  N := 0;
  for I := 0 to List.Count - 1 do
  begin
    M := TModelBase(List[I]);
    if (M.FOrig <> nil) and M.FExists and (M.FOrig[R.FParentProp].State = osNone) then
      R.Fail('the query must include the column ' + Info.Props[R.FParentProp].Col);
    if not ReadKey(M, R.FParentProp, AsText, K) then Continue;
    J := Map.Slot(K);
    if Map.Vals[J] <> nil then Continue;
    Map.Vals[J] := M;
    Map.Keys[J] := K;
    Ids[N] := M.ValueAt(R.FParentProp, True);
    Inc(N);
  end;
  SetLength(Ids, N);

  Found := TManagedList.Create;
  I := 0;
  while I < N do
  begin
    if Item.Constraint <> nil then
    begin
      if not Item.Constraint.FInfo.Cls.InheritsFrom(R.FTarget) and not R.FTarget.InheritsFrom(Item.Constraint.FInfo.Cls) then
        R.Fail('the constraint is for ' + Item.Constraint.FInfo.Cls.ClassName);
      Page := TModelQuery(Item.Constraint.CloneCore);
    end
    else
      Page := TModelQuery.CreateFor(R.FTarget);
    Page.Enclose;
    if Item.Cols <> nil then
    begin
      Page.DoSelect(Item.Cols, False);
      { without the linking key the children cannot be distributed }
      if not R.HasPivot and not (R.FKind in [rkHasOneThrough, rkHasManyThrough]) then
        if not HasName(Item.Cols, R.FTargetInfo.Props[R.FChildProp].Col) then
          Page.DoSelect([R.FTargetInfo.Props[R.FChildProp].Col], True);
    end;
    Match := Page.Bind(R, False);
    Page.FRel := R; { name of the pivot in the JSON }
    Page.AddPivotCols(R);
    Page.FetchMatching(Match, Copy(Ids, I, KeysPerQuery), Found);
    Inc(I, KeysPerQuery);
  end;

  { distributes }
  { by the children, not the parents: the database matches 'ABC' with 'abc' and may return more distinct keys than parents }
  if Found.Count > N then Kids.Init(Found.Count, AsText) else Kids.Init(N, AsText);
  Inverse := nil;
  if R.FChaperone then Inverse := InverseOf(R);
  for I := 0 to Found.Count - 1 do
  begin
    C := TModelBase(Found[I]);
    if not ChildKey(C, K) then Continue;
    N := Kids.Slot(K);
    if R.Many then
    begin
      if Kids.Vals[N] = nil then
      begin
        L := R.FListClass.Create;
        L.FItemClass := R.FTarget;
        Kids.Vals[N] := L;
        Kids.Keys[N] := K;
      end;
      TModelCollection(Kids.Vals[N]).Add(C);
    end
    else if Kids.Vals[N] = nil then
    begin
      Kids.Vals[N] := C;
      Kids.Keys[N] := K;
    end;
  end;
  for I := 0 to List.Count - 1 do
  begin
    M := TModelBase(List[I]);
    if ReadKey(M, R.FParentProp, AsText, K) then M.SetRelated(R, Kids.Vals[Kids.Slot(K)]) else M.SetRelated(R, nil);
    if R.Many and (M.GetRelated(R) = nil) then
    begin
      L := R.FListClass.Create;
      L.FItemClass := R.FTarget;
      M.SetRelated(R, L);
    end;
    if Inverse <> nil then
      if R.Many then
        for N := 0 to TManagedList(M.GetRelated(R)).Count - 1 do
          TModelBase(TManagedList(M.GetRelated(R))[N]).SetRelated(Inverse, M)
      else if M.GetRelated(R) <> nil then TModelBase(M.GetRelated(R)).SetRelated(Inverse, M);
  end;
  GiveDefaults(List, R);
end;

{ goes down "a.b.c". Missing = only for those that do not have it yet }
procedure LoadPath(List: TManagedList; Info: TModelInfo; const Item: TIncludeItem; Missing: Boolean);
var
  R, Sub: TRelationDef;
  Name, Rest: string;
  Pending_, Next_, Part: TManagedList;
  Inner: TIncludeItem;
  I: Integer;
  Classes: array of TModelClass;
  C: TModelClass;
  Hit: Boolean;
begin
  if List.Count = 0 then Exit;
  Name := SplitPath(Item.Path, Rest);
  R := Info.Relation(Name);
  Inner := Item;
  if Rest <> '' then
  begin
    { the ones along the way do not get the constraint, which belongs to the last one }
    Inner.Cols := nil;
    Inner.Constraint := nil;
  end;
  if Missing or (Rest <> '') then
  begin
    Pending_ := TManagedList.Create;
    for I := 0 to List.Count - 1 do
      if not TModelBase(List[I]).IsLoaded(R) then Pending_.Add(List[I]);
  end
  else
    Pending_ := List;
  if Pending_.Count > 0 then
    if R.FKind = rkMorphTo then LoadMorphTo(Pending_, Info, R, Inner.Constraint)
    else LoadRelated(Pending_, Info, R, Inner);
  if Rest = '' then Exit;

  Next_ := TManagedList.Create;
  Gather(List, R, Next_);
  Inner := Item;
  Inner.Path := Rest;
  if R.FKind <> rkMorphTo then
  begin
    LoadPath(Next_, R.FTargetInfo, Inner, Missing);
    Exit;
  end;
  { owners of different types: goes down into each type that has the relation }
  Classes := nil;
  for I := 0 to Next_.Count - 1 do
  begin
    Hit := False;
    for C in Classes do Hit := Hit or (C = Next_[I].ClassType);
    if Hit then Continue;
    SetLength(Classes, Length(Classes) + 1);
    Classes[High(Classes)] := TModelClass(Next_[I].ClassType);
  end;
  for C in Classes do
  begin
    Sub := InfoOf(C).FindRelation(SplitPath(Rest, Name));
    if Sub = nil then Continue;
    Part := TManagedList.Create;
    for I := 0 to Next_.Count - 1 do
      if Next_[I].ClassType = C then Part.Add(Next_[I]);
    LoadPath(Part, InfoOf(C), Inner, Missing);
  end;
end;

{ 'orders:id,total' }
function ParseInclude(const S: string; Constraint: TModelQuery): TIncludeItem;
var
  I: Integer;
  C: string;
begin
  Result.Constraint := Constraint;
  Result.Cols := nil;
  I := Pos(':', S);
  if I = 0 then Result.Path := S
  else
  begin
    Result.Path := Copy(S, 1, I - 1);
    for C in Copy(S, I + 1, MaxInt).Split([',']) do AddName(Result.Cols, Trim(C));
  end;
end;

procedure LoadAll(List: TManagedList; Info: TModelInfo; const Relations: array of string; Constraint: TModelQuery; Missing: Boolean);
var
  N: string;
begin
  for N in Relations do LoadPath(List, Info, ParseInclude(N, Constraint), Missing);
end;

procedure TModelBase.DoLoad(const Relations: array of string; Constraint: TModelQuery; Missing: Boolean);
var
  L: TManagedList;
begin
  L := TManagedList.Create;
  L.Add(Self);
  LoadAll(L, Info, Relations, Constraint, Missing);
end;

{ WithCount and friends for records already read }
procedure LoadAggregateFor(List: TManagedList; Info: TModelInfo; const Relation, Col, Fn: string; Constraint: TModelQuery);
var
  Rows: TModelQuery;
  Found: TManagedList;
  Ids: TDbValues;
  Map: TKeyMap;
  K: TKey;
  AsText: Boolean;
  I, J: Integer;
  M, F: TModelBase;
begin
  if List.Count = 0 then Exit;
  Info.KeyColumn;
  AsText := Info.Props[Info.FKey].Kind = pkText;
  SetLength(Ids, List.Count);
  for I := 0 to List.Count - 1 do Ids[I] := TModelBase(List[I]).KeyValue;
  Found := TManagedList.Create;
  I := 0;
  while I < Length(Ids) do
  begin
    Rows := Info.Cls.UnguardedQuery;
    Rows.DoSelect([Info.KeyColumn], False);
    Rows.DoAggregate(Relation, Col, Fn, Constraint);
    Rows.DoWhereIn('AND', Info.KeyColumn, Copy(Ids, I, KeysPerQuery), False);
    Rows.FetchInto(Found);
    Inc(I, KeysPerQuery);
  end;
  Map.Init(Found.Count, AsText);
  for I := 0 to Found.Count - 1 do
  begin
    ReadKey(TModelBase(Found[I]), Info.FKey, AsText, K);
    J := Map.Slot(K);
    Map.Keys[J] := K;
    Map.Vals[J] := Found[I];
  end;
  for I := 0 to List.Count - 1 do
  begin
    M := TModelBase(List[I]);
    if not ReadKey(M, Info.FKey, AsText, K) then Continue;
    F := TModelBase(Map.Vals[Map.Slot(K)]);
    if F = nil then Continue;
    if F.FMore <> nil then
      for J := 0 to High(F.FMore^.Extras) do
        M.SetExtra(F.FMore^.Extras[J].Name, F.FMore^.Extras[J].Value, F.FMore^.Extras[J].IsBool);
    for J := 0 to High(Info.Props) do
      if Info.Props[J].IsExtra and (F.FOrig[J].State <> osNone) then
      begin
        M.Assign(J, F.ValueAt(J, True));
        M.SnapshotAt(J);
      end;
  end;
end;

procedure TModelBase.DoLoadAggregate(const Relation, Col, Fn: string; Constraint: TModelQuery);
var
  L: TManagedList;
begin
  L := TManagedList.Create;
  L.Add(Self);
  LoadAggregateFor(L, Info, Relation, Col, Fn, Constraint);
end;

{ ---------- TModelQuery ---------- }

constructor TModelQuery.CreateFor(Cls: TModelClass);
var
  N: string;
begin
  Create;
  FInfo := InfoOf(Cls);
  FDb := FInfo.Db;
  S.Table := FInfo.TableName;
  S.QTable := FInfo.QTable;
  for N in FInfo.FIncludes do DoInclude(N, nil);
end;

procedure TModelQuery.CopyFrom(Src: TQueryCore);
var
  M: TModelQuery;
begin
  inherited CopyFrom(Src);
  M := Src as TModelQuery;
  FInfo := M.FInfo;
  FTrashed := M.FTrashed;
  FNoScopes := M.FNoScopes;
  FNoScope := M.FNoScope;
  FIncludes := M.FIncludes;
  FBools := M.FBools;
  FNest := M.FNest;
  FRel := M.FRel;
  FParent := M.FParent;
  FPivotRules := M.FPivotRules;
  FPivotComplex := M.FPivotComplex;
  FPivotValues := M.FPivotValues;
  FAttributes := M.FAttributes;
  FCrossed := M.FCrossed;
end;

function TModelQuery.NeedsPrepare: Boolean;
begin
  Result := (FInfo <> nil) and (FInfo.FScopes <> nil) and not FNoScopes;
end;

{ each global scope goes in as a group joined by AND to what is already there }
procedure TModelQuery.Prepare;
type
  TScopeCall = procedure(Q_: TModelQuery);
var
  G: TGlobalScope;
  Before, Added: string;
begin
  for G in FInfo.FScopes do
  begin
    if ListHas(FNoScope, G.Name) then Continue;
    Enclose;
    Before := S.Where;
    S.Where := '';
    TScopeCall(G.Proc)(Self);
    Added := S.Where;
    if S.HasOr then Added := '(' + Added + ')';
    S.HasOr := False;
    if Before = '' then S.Where := Added
    else if Added = '' then S.Where := Before
    else S.Where := Before + ' AND ' + Added;
  end;
end;

procedure TModelQuery.ApplyScopes;
begin
  if not NeedsPrepare then Exit;
  Prepare;
  FNoScopes := True;
end;

function TModelQuery.ExtraWhere: string;
begin
  if (FInfo = nil) or (FInfo.FDeleted < 0) or (FTrashed = tmWith) then Exit('');
  Result := MarkPrefix + FInfo.Props[FInfo.FDeleted].Quoted;
  if FTrashed = tmOnly then Result := Result + ' IS NOT NULL' else Result := Result + ' IS NULL';
end;

function TModelQuery.OwnColumn(const Name: string): string;
var
  I: Integer;
begin
  I := FInfo.PropOf(Name);
  if (I < 0) or FInfo.Props[I].IsExtra then Exit('');
  Result := MarkPrefix + FInfo.Props[I].Quoted;
end;

function TModelQuery.InsertCol(const Name: string): string;
var
  I: Integer;
begin
  I := FInfo.PropOf(Name);
  if I < 0 then Result := inherited InsertCol(Name) else Result := FInfo.Props[I].Quoted;
end;

function TModelQuery.DefaultCols: string;
begin
  Result := FInfo.SelectCols;
end;

function TModelQuery.LatestCol: string;
begin
  if FInfo.FCreated >= 0 then Result := FInfo.Props[FInfo.FCreated].Col else Result := FInfo.KeyColumn;
end;

function TModelQuery.KeyCol: string;
begin
  Result := FInfo.KeyColumn;
  { with a join, the key of the other table is also called id }
  if S.Joins <> '' then Result := S.Table + '.' + Result;
end;

procedure TModelQuery.NoRows;
begin
  raise EModelNotFound.Create(404, 'Record not found');
end;

procedure TModelQuery.PrepareUpdate(var Pairs: TDbValues);
var
  I: Integer;
begin
  if (FInfo.FUpdated < 0) or (StampsOff > 0) then Exit;
  I := 0;
  while I < Length(Pairs) do
  begin
    if FInfo.PropOf(Pairs[I].AsText) = FInfo.FUpdated then Exit;
    Inc(I, 2);
  end;
  AddParams(Pairs, [FInfo.Props[FInfo.FUpdated].Col, NowSeconds]);
end;

procedure TModelQuery.PrepareUpsert(var Rows: TRowPairs; var Update_: TStringArray);
var
  I, K: Integer;

  function Has_(const Row_: TDbValues; Index: Integer): Boolean;
  var
    J: Integer;
  begin
    J := 0;
    while J < Length(Row_) do
    begin
      if FInfo.PropOf(Row_[J].AsText) = Index then Exit(True);
      Inc(J, 2);
    end;
    Result := False;
  end;

begin
  for I := 0 to High(Rows) do
  begin
    for K in FInfo.FUnique do
      if not Has_(Rows[I], K) then
        if FInfo.FUlid then AddParams(Rows[I], [FInfo.Props[K].Col, NewUlid])
        else AddParams(Rows[I], [FInfo.Props[K].Col, NewUuid7]);
    if StampsOff > 0 then Continue;
    if (FInfo.FCreated >= 0) and not Has_(Rows[I], FInfo.FCreated) then AddParams(Rows[I], [FInfo.Props[FInfo.FCreated].Col, NowSeconds]);
    if (FInfo.FUpdated >= 0) and not Has_(Rows[I], FInfo.FUpdated) then AddParams(Rows[I], [FInfo.Props[FInfo.FUpdated].Col, NowSeconds]);
  end;
  { without a list, updates everything given, except the creation date and the keys generated now }
  if Update_ = nil then
  begin
    I := 0;
    while I < Length(Rows[0]) do
    begin
      K := FInfo.PropOf(Rows[0][I].AsText);
      if (K < 0) or ((K <> FInfo.FCreated) and (K <> FInfo.FKey)) then AddName(Update_, Rows[0][I].AsText);
      Inc(I, 2);
    end;
  end
  else if (FInfo.FUpdated >= 0) and (StampsOff = 0) and not HasName(Update_, FInfo.Props[FInfo.FUpdated].Col) then
    AddName(Update_, FInfo.Props[FInfo.FUpdated].Col);
end;

procedure TModelQuery.DoTrashed(Mode: TTrashedMode);
begin
  if Skipping then Exit;
  if FInfo.FDeleted < 0 then raise EModel.Create(FInfo.Cls.ClassName + ' does not use soft delete');
  FTrashed := Mode;
end;

procedure TModelQuery.DoWithoutScope(const Name: string);
begin
  if Skipping then Exit;
  if Name = '*' then
  begin
    FNoScopes := True;
    { soft delete is a global scope too }
    FTrashed := tmWith;
  end
  else
    AddName(FNoScope, Name);
end;

procedure TModelQuery.WithoutGlobalScopes_;
begin
  DoWithoutScope('*');
  FIncludes := nil;
end;

procedure TModelQuery.DoInclude(const Relation: string; Constraint: TModelQuery);
var
  N, Rest: string;
  I: Integer;
begin
  if Skipping then Exit;
  N := SplitPath(ParseInclude(Relation, nil).Path, Rest);
  if FInfo.FindRelation(N) = nil then raise EModel.CreateFmt('%s has no relation %s', [FInfo.Cls.ClassName, N]);
  { repeated: the last one wins }
  for I := 0 to High(FIncludes) do
    if SameText(FIncludes[I].Path, ParseInclude(Relation, nil).Path) then
    begin
      FIncludes := Copy(FIncludes);
      FIncludes[I] := ParseInclude(Relation, Constraint);
      Exit;
    end;
  SetLength(FIncludes, Length(FIncludes) + 1);
  FIncludes[High(FIncludes)] := ParseInclude(Relation, Constraint);
end;

procedure TModelQuery.DoInclude(const Relations: array of string);
var
  N: string;
begin
  if Skipping then Exit;
  for N in Relations do DoInclude(N, nil);
end;

procedure TModelQuery.DoIncludeOnly(const Relations: array of string);
begin
  if Skipping then Exit;
  FIncludes := nil;
  DoInclude(Relations);
end;

procedure TModelQuery.DoWithout(const Relation: string);
var
  I, N: Integer;
  L: array of TIncludeItem;
begin
  if Skipping then Exit;
  L := nil;
  N := 0;
  SetLength(L, Length(FIncludes));
  for I := 0 to High(FIncludes) do
    if not SameText(FIncludes[I].Path, Relation) and (Pos(LowerCase(Relation) + '.', LowerCase(FIncludes[I].Path)) <> 1) then
    begin
      L[N] := FIncludes[I];
      Inc(N);
    end;
  SetLength(L, N);
  FIncludes := L;
end;

procedure TModelQuery.DoIncludeWhereHas(const Relation: string; Constraint: TModelQuery);
begin
  if Skipping then Exit;
  DoHas('AND', Relation, Constraint, '>=', 1);
  DoInclude(Relation, Constraint);
end;

{ ---- link to the related table ---- }

{ This query is the one on the related table. Adds the joins and fixed conditions of the relation and returns the
  expression that must equal the parent key. The Where must already be closed (Enclose). }
function TModelQuery.Bind(R: TRelationDef; Existence: Boolean): string;
var
  D: TDbDialect;
  I: Integer;
  Sub: TModelQuery;
  P: TDbValues;
  Through: string;
  Rule: TRelationRule;
begin
  if R.FWithTrashed and (FTrashed = tmWithout) then FTrashed := tmWith;
  D := FDb.Dialect;
  case R.FKind of
    rkHasOne, rkHasMany, rkBelongsTo: Result := MarkTable + '.' + R.FTargetInfo.Props[R.FChildProp].Quoted;
    rkMorphOne, rkMorphMany:
      begin
        Result := MarkTable + '.' + R.FTargetInfo.Props[R.FChildProp].Quoted;
        DoWhere('AND', S.Table + '.' + R.FMorphType, '=', R.FMorphValue);
      end;
    rkHasOneThrough, rkHasManyThrough:
      begin
        Through := R.FQTable;
        S.Joins := S.Joins + ' INNER JOIN ' + R.FThroughInfo.QTable;
        if Through <> R.FThroughInfo.QTable then S.Joins := S.Joins + ' AS ' + Through;
        S.Joins := S.Joins + ' ON ' + Through + '.' + QuoteName(D, R.FSecondLocalKey) + ' = ' + MarkTable + '.' + QuoteName(D, R.FSecondKey);
        if R.FThroughInfo.FDeleted >= 0 then
          Cond('AND', Through + '.' + R.FThroughInfo.Props[R.FThroughInfo.FDeleted].Quoted + ' IS NULL');
        Result := Through + '.' + QuoteName(D, R.FForeignKey);
      end;
    rkBelongsToMany, rkMorphToMany, rkMorphedByMany:
      begin
        S.Joins := S.Joins + ' INNER JOIN ' + R.FQTable + ' ON ' + MarkTable + '.' +
          R.FTargetInfo.Props[R.FTargetInfo.FKey].Quoted + ' = ' + R.PivotCol(R.FRelatedKey);
        Result := R.PivotCol(R.FForeignKey);
        if R.FMorphValue <> '' then
        begin
          Cond('AND', R.PivotCol(R.FMorphType) + ' = ?');
          Param(R.FMorphValue);
        end;
      end;
  else
    R.Fail('this operation does not apply to MorphTo');
  end;
  for Rule in R.FRules do
    if Rule.Pivot then DoWhere('AND', R.FTable + '.' + Rule.Col, Rule.Op, Rule.Value)
    else DoWhere('AND', S.Table + '.' + Rule.Col, Rule.Op, Rule.Value);

  if R.FOfManySet then
  begin
    if not (R.FKind in [rkHasOne, rkMorphOne]) then R.Fail('LatestOfMany and OfMany apply to HasOne and MorphOne');
    { the chosen row is the first among those of the same parent }
    Sub := TModelQuery.CreateFor(R.FTarget);
    Sub.FTrashed := FTrashed;
    Sub.FIncludes := nil;
    Sub.S.QAlias := D.Quote('fw_of_many');
    Sub.Cond('AND', MarkTable + '.' + R.FTargetInfo.Props[R.FChildProp].Quoted + ' = ' + MarkOuter + '.' + R.FTargetInfo.Props[R.FChildProp].Quoted);
    if R.FKind = rkMorphOne then Sub.DoWhere('AND', R.FMorphType, '=', R.FMorphValue);
    for Rule in R.FRules do Sub.DoWhere('AND', Rule.Col, Rule.Op, Rule.Value);
    if R.FOfMany <> '' then
    begin
      Sub.DoWhereNull('AND', R.FOfMany, True);
      Sub.DoOrder(R.FOfMany, R.FOfManyDesc);
    end;
    Sub.DoOrder(R.FTargetInfo.KeyColumn, R.FOfManyDesc);
    Sub.S.Limit := 1;
    Sub.DoSelect([R.FTargetInfo.KeyColumn], False);
    Cond('AND', MarkTable + '.' + R.FTargetInfo.Props[R.FTargetInfo.FKey].Quoted + ' = (' + Embed(Sub, P) + ')');
    AddParams(S.WhereP, P);
  end;

  if Existence then Exit;
  for I := 0 to High(R.FOrders) do DoOrder(S.Table + '.' + R.FOrders[I].Col, R.FOrders[I].Desc);
end;

{ pivot table columns, to match the parent and for Pivot[...] }
procedure TModelQuery.AddPivotCols(R: TRelationDef);
var
  C: string;
  Done: TStringArray;

  procedure Add(const Col: string);
  begin
    if ListHas(Done, Col) then Exit;
    AddName(Done, Col);
    S.Cols := S.Cols + ', ' + R.PivotCol(Col) + ' AS ' + FDb.Dialect.Quote('pivot_' + Col);
  end;

begin
  if R.FKind in [rkHasOneThrough, rkHasManyThrough] then
  begin
    if S.Cols = '' then S.Cols := DefaultCols;
    S.Cols := S.Cols + ', ' + R.FQTable + '.' + QuoteName(FDb.Dialect, R.FForeignKey) + ' AS ' + FDb.Dialect.Quote(ThroughCol);
    Exit;
  end;
  if not R.HasPivot then Exit;
  if S.Cols = '' then S.Cols := DefaultCols;
  Done := nil;
  Add(R.FForeignKey); { the first one is the one LoadRelated reads }
  Add(R.FRelatedKey);
  for C in R.FPivotCols do Add(C);
end;

{ query linked to one parent: the orders of a customer }
procedure TModelQuery.InitRelation(R: TRelationDef; Parent: TModelBase);
var
  Match: string;
  K: Integer;
begin
  FRel := R;
  FParent := Parent;
  if R.FKind = rkMorphTo then
  begin
    K := R.FParentProp;
    if Parent.IsNullAt(K) then Cond('AND', '0 = 1')
    else DoWhere('AND', FInfo.KeyColumn, '=', Parent.ValueAt(K, True));
    Exit;
  end;
  Match := Bind(R, False);
  { even with S.Joins still empty, MarkTable makes the column come out qualified }
  if Parent.IsNullAt(R.FParentProp) then Cond('AND', '0 = 1')
  else
  begin
    Cond('AND', Match + ' = ?');
    Param(Parent.ValueAt(R.FParentProp, True));
  end;
  FCrossed := R.HasPivot;
end;

{ query of the related records, linked to the outer table: base of Has and WithCount }
function TModelQuery.RelationSub(R: TRelationDef; Constraint: TModelQuery): TModelQuery;
var
  Match: string;
begin
  if Constraint <> nil then
  begin
    if not Constraint.FInfo.Cls.InheritsFrom(R.FTarget) and not R.FTarget.InheritsFrom(Constraint.FInfo.Cls) then
      R.Fail('the constraint is for ' + Constraint.FInfo.Cls.ClassName + ', and the relation is with ' + R.FTarget.ClassName);
    Result := TModelQuery(Constraint.CloneCore);
  end
  else
    Result := TModelQuery.CreateFor(R.FTarget);
  Result.Enclose;
  Match := Result.Bind(R, True);
  { same table as the parent: without another name, it would be compared with itself }
  if Result.S.QTable = S.QTable then Result.S.QAlias := FDb.Dialect.Quote('fw_rel' + IntToStr(Result.FNest + 1));
  Result.Cond('AND', Match + ' = ' + MarkOuter + '.' + FInfo.Props[R.FParentProp].Quoted);
end;

function TModelQuery.EmbedModel(Sub: TModelQuery; const Cols: string; out P: TDbValues): string;
begin
  Sub.S.Order := '';
  Sub.S.OrderP := nil;
  Sub.S.OrderCols := nil;
  Sub.S.Cols := '';
  Sub.S.ColsP := nil;
  Sub.S.Cols := Cols;
  Result := Embed(Sub, P);
  if FNest < Sub.FNest + 1 then FNest := Sub.FNest + 1;
end;

procedure TModelQuery.DoHas(const Bool, Relation: string; Constraint: TModelQuery; const Op: string; Times: Integer);
var
  R: TRelationDef;
  Name, Rest, Sql: string;
  Inner: TModelQuery;
  P: TDbValues;
  Absent: Boolean;
begin
  if Skipping then Exit;
  Name := SplitPath(Relation, Rest);
  R := FInfo.Relation(Name);
  if R.FKind = rkMorphTo then R.Fail('use WhereHasMorph, which takes the types');
  if R.FTargetInfo.Db <> FDb then R.Fail('the models use different connections');
  Absent := (Op = '<') and (Times = 1);
  if Rest <> '' then
  begin
    { "does not have a.b" = there is no a that has b }
    Inner := TModelQuery.CreateFor(R.FTarget);
    if Absent then Inner.DoHas('AND', Rest, Constraint, '>=', 1) else Inner.DoHas('AND', Rest, Constraint, Op, Times);
    if Absent then DoHas(Bool, Name, Inner, '<', 1) else DoHas(Bool, Name, Inner, '>=', 1);
    Exit;
  end;
  Inner := RelationSub(R, Constraint);
  if Absent or ((Op = '>=') and (Times = 1)) then
  begin
    Sql := 'EXISTS (' + EmbedModel(Inner, '1', P) + ')';
    if Absent then Sql := 'NOT ' + Sql;
    Cond(Bool, Sql);
    AddParams(S.WhereP, P);
    Exit;
  end;
  if (Op <> '=') and (Op <> '<') and (Op <> '>') and (Op <> '<=') and (Op <> '>=') and (Op <> '<>') and (Op <> '!=') then
    raise EModel.Create('Invalid operator in Has: ' + Op);
  Inner.S.Limit := -1;
  Cond(Bool, '(' + EmbedModel(Inner, 'COUNT(*)', P) + ') ' + Op + ' ' + IntToStr(Times));
  AddParams(S.WhereP, P);
end;

{ empty query of the model at the end of "a.b.c" }
function RelatedOf(Info: TModelInfo; const Path: string): TModelClass;
var
  R: TRelationDef;
  Rest: string;
begin
  R := Info.Relation(SplitPath(Path, Rest));
  if R.FTarget = nil then R.Fail('use WhereHasMorph, which takes the types');
  if Rest = '' then Result := R.FTarget else Result := RelatedOf(R.FTargetInfo, Rest);
end;

procedure TModelQuery.DoWhereRelation(const Bool, Relation, Col, Op: string; const V: TDbValue; Negate: Boolean);
var
  C: TModelQuery;
begin
  if Skipping then Exit;
  C := TModelQuery.CreateFor(RelatedOf(FInfo, Relation));
  C.DoWhere('AND', Col, Op, V);
  if Negate then DoHas(Bool, Relation, C, '<', 1) else DoHas(Bool, Relation, C, '>=', 1);
end;

{ BelongsTo relation that leads to this class }
function BelongsRelation(Info: TModelInfo; Cls: TClass; const Name: string): TRelationDef;
var
  R: TRelationDef;
begin
  if Name <> '' then
  begin
    Result := Info.Relation(Name);
    if Result.FKind <> rkBelongsTo then Result.Fail('WhereBelongsTo needs a BelongsTo relation');
    Exit;
  end;
  Result := nil;
  for R in Info.Relations do
    if (R.FKind = rkBelongsTo) and Cls.InheritsFrom(R.FTarget) then
    begin
      if Result <> nil then raise EModel.CreateFmt('%s has more than one relation with %s: pass the name', [Info.Cls.ClassName, Cls.ClassName]);
      Result := R;
    end;
  if Result = nil then raise EModel.CreateFmt('%s does not belong to %s', [Info.Cls.ClassName, Cls.ClassName]);
  Result.Resolve;
end;

procedure TModelQuery.DoWhereBelongsTo(const Bool: string; Owner: TModelBase; const Relation: string);
var
  R: TRelationDef;
begin
  if Skipping then Exit;
  if Owner = nil then raise EModel.Create('WhereBelongsTo without the owner');
  R := BelongsRelation(FInfo, Owner.ClassType, Relation);
  DoWhere(Bool, R.FForeignKey, '=', Owner.GetAttribute(R.FLocalKey));
end;

procedure TModelQuery.DoWhereBelongsTo(const Bool: string; Owners: TModelCollection; const Relation: string);
var
  R: TRelationDef;
begin
  if Skipping then Exit;
  R := BelongsRelation(FInfo, Owners.ItemClass, Relation);
  DoWhereIn(Bool, R.FForeignKey, Owners.Pluck(R.FLocalKey), False);
end;

procedure TModelQuery.DoWhereAttachedTo(const Bool: string; Model: TModelBase; const Relation: string);
var
  R: TRelationDef;
  C: TModelQuery;
begin
  if Skipping then Exit;
  if Relation <> '' then R := FInfo.Relation(Relation)
  else
  begin
    for R in FInfo.Relations do
      if R.HasPivot and Model.InheritsFrom(R.FTarget) then Break;
    if (FInfo.Relations = nil) or not R.HasPivot or not Model.InheritsFrom(R.FTarget) then
      raise EModel.CreateFmt('%s has no to-many relation with %s', [FInfo.Cls.ClassName, Model.ClassName]);
  end;
  C := TModelQuery.CreateFor(TModelClass(Model.ClassType));
  C.DoWhereKey(Model.KeyValue);
  DoHas(Bool, R.FName, C, '>=', 1);
end;

procedure TModelQuery.DoHasMorph(const Bool, Relation: string; const Types: array of TModelClass; Constraint: TModelQuery; Negate: Boolean);
var
  R: TRelationDef;
  Cls: TModelClass;
  Other: TModelInfo;
  C: TModelQuery;
  P: TDbValues;
  Sql: string;
begin
  if Skipping then Exit;
  R := FInfo.Relation(Relation);
  if R.FKind <> rkMorphTo then R.Fail('WhereHasMorph needs MorphTo');
  if Length(Types) = 0 then R.Fail('pass the types');
  DoGroup(Bool, False);
  for Cls in Types do
  begin
    Other := InfoOf(Cls);
    if Constraint = nil then C := TModelQuery.CreateFor(Cls)
    else
    begin
      C := TModelQuery(Constraint.CloneCore);
      { the constraint was written for one of the types; the same columns apply to the others }
      C.FInfo := Other;
      C.S.Table := Other.TableName;
      C.S.QTable := Other.QTable;
    end;
    C.Enclose;
    if Other.QTable = S.QTable then C.S.QAlias := FDb.Dialect.Quote('fw_rel' + IntToStr(C.FNest + 1));
    C.Cond('AND', MarkTable + '.' + Other.Props[Other.FKey].Quoted + ' = ' + MarkOuter + '.' + FInfo.Props[R.FParentProp].Quoted);
    DoGroup('OR', False);
    DoWhere('AND', R.FMorphType, '=', MorphNameOf(Cls));
    Sql := 'EXISTS (' + EmbedModel(C, '1', P) + ')';
    if Negate then Sql := 'NOT ' + Sql;
    Cond('AND', Sql);
    AddParams(S.WhereP, P);
    DoEndGroup;
  end;
  DoEndGroup;
end;

procedure TModelQuery.DoMorphedTo(const Bool, Relation: string; Owner: TModelBase; Negate: Boolean);
var
  R: TRelationDef;
begin
  if Skipping then Exit;
  R := FInfo.Relation(Relation);
  if R.FKind <> rkMorphTo then R.Fail('WhereMorphedTo needs MorphTo');
  DoGroup(Bool, Negate);
  DoWhere('AND', R.FMorphType, '=', MorphNameOf(Owner.ClassType));
  DoWhere('AND', R.FMorphId, '=', Owner.KeyValue);
  DoEndGroup;
end;

procedure TModelQuery.DoAggregate(const Relation, Col, Fn: string; Constraint: TModelQuery);
var
  R: TRelationDef;
  Name, A, Expr: string;
  Inner: TModelQuery;
  P: TDbValues;
begin
  if Skipping then Exit;
  SplitAlias(Relation, Name, A);
  R := FInfo.Relation(Name);
  if R.FKind = rkMorphTo then R.Fail('counting does not apply to MorphTo');
  Inner := RelationSub(R, Constraint);
  if A = '' then
  begin
    A := R.FSnake + '_' + Fn;
    if (Col <> '*') then A := A + '_' + SnakeCase(Copy(Col, LastDelimiter('.', Col) + 1, MaxInt));
  end;
  if S.Cols = '' then S.Cols := DefaultCols;
  if Fn = 'exists' then
  begin
    Expr := 'EXISTS (' + EmbedModel(Inner, '1', P) + ')';
    AddName(FBools, A);
  end
  else
  begin
    Inner.S.Limit := -1;
    if Col = '*' then Expr := '*'
    else
    begin
      Expr := Inner.OwnColumn(Col);
      if Expr = '' then Expr := Inner.Q(Col) else Expr := MarkTable + '.' + Copy(Expr, 2, MaxInt);
    end;
    Expr := '(' + EmbedModel(Inner, UpperCase(Fn) + '(' + Expr + ')', P) + ')';
  end;
  S.Cols := S.Cols + ', ' + Expr + ' AS ' + QuoteName(FDb.Dialect, A);
  AddParams(S.ColsP, P);
end;

procedure TModelQuery.DoCounts(const Relations: array of string);
var
  N: string;
begin
  if Skipping then Exit;
  for N in Relations do DoAggregate(N, '*', 'count', nil);
end;

procedure TModelQuery.DoWhereKey(const Key: TDbValue);
begin
  DoWhere('AND', KeyCol, '=', Key);
end;

procedure TModelQuery.DoWhereKeys(const Keys: array of TDbValue; Negate: Boolean);
begin
  DoWhereIn('AND', KeyCol, Keys, Negate);
end;

procedure TModelQuery.DoWithAttributes(const Pairs: array of TDbValue; AsConditions: Boolean);
begin
  if Skipping then Exit;
  if AsConditions then DoWherePairs('AND', Pairs);
  AddParams(FAttributes, Pairs);
end;

{ ---- filters on the pivot table ---- }

procedure TModelQuery.NeedPivot(const What: string);
begin
  if (FRel = nil) or not FRel.HasPivot then
    raise EModel.Create(What + ' only works in the query of a many-to-many relation');
end;

procedure TModelQuery.NeedParent(const What: string);
begin
  if (FRel = nil) or (FParent = nil) then raise EModel.Create(What + ' only works in the query of a relation');
end;

procedure TModelQuery.AddPivotRule(const Col, Op: string; const V: TDbValue);
var
  N: Integer;
begin
  N := Length(FPivotRules);
  SetLength(FPivotRules, N + 1);
  FPivotRules[N].Col := Col;
  FPivotRules[N].Op := Op;
  FPivotRules[N].Value := V;
end;

procedure TModelQuery.DoWherePivot(const Bool, Col, Op: string; const V: TDbValue);
begin
  if Skipping then Exit;
  NeedPivot('WherePivot');
  DoWhere(Bool, FRel.FTable + '.' + Col, Op, V);
  if Bool = 'AND' then AddPivotRule(Col, Op, V) else FPivotComplex := True;
end;

procedure TModelQuery.DoWherePivotIn(const Col: string; const V: array of TDbValue; Negate: Boolean);
begin
  if Skipping then Exit;
  NeedPivot('WherePivotIn');
  DoWhereIn('AND', FRel.FTable + '.' + Col, V, Negate);
  FPivotComplex := True;
end;

procedure TModelQuery.DoWherePivotNull(const Col: string; Negate: Boolean);
begin
  if Skipping then Exit;
  NeedPivot('WherePivotNull');
  DoWhereNull('AND', FRel.FTable + '.' + Col, Negate);
  if Negate then AddPivotRule(Col, '<>', DbNull) else AddPivotRule(Col, '=', DbNull);
end;

procedure TModelQuery.DoOrderByPivot(const Col, Direction: string);
begin
  if Skipping then Exit;
  NeedPivot('OrderByPivot');
  DoOrder(FRel.FTable + '.' + Col, Direction);
end;

procedure TModelQuery.DoWithPivotValue(const Col: string; const V: TDbValue);
begin
  if Skipping then Exit;
  DoWherePivot('AND', Col, '=', V);
  AddParams(FPivotValues, [Col, V]);
end;

{ ---- reading ---- }

procedure Hydrate(Query: TModelQuery; List: TManagedList);
var
  Sink: TModelSink;
  I, From: Integer;
begin
  From := List.Count;
  Sink := TModelSink.Create;
  try
    Sink.Info := Query.FInfo;
    Sink.List := List;
    Sink.Bools := Query.FBools;
    Sink.Rel := Query.FRel;
    Query.Run(Sink);
  finally
    Sink.Free;
  end;
  if List.Count = From then Exit;
  if NoLazyLoading and (List.Count - From > 1) then
    for I := From to List.Count - 1 do TModelBase(List[I]).FFromList := True;
  if Query.FInfo.FHasRetrieved or (Query.FInfo.FObservers <> nil) or (ModelEventHook <> nil) then
    for I := From to List.Count - 1 do TModelBase(List[I]).Fire(evRetrieved);
end;

procedure TModelQuery.RunIncludes(List: TManagedList; From: Integer);
var
  Part: TManagedList;
  I, Depth, Deepest, N: Integer;
  C: Char;
begin
  if (FIncludes = nil) or (List.Count = From) then Exit;
  Part := List;
  if From > 0 then
  begin
    Part := TManagedList.Create;
    for I := From to List.Count - 1 do Part.Add(List[I]);
  end;
  { short paths first: 'orders' with a constraint must come before 'orders.items' }
  Deepest := 0;
  Depth := 0;
  while Depth <= Deepest do
  begin
    for I := 0 to High(FIncludes) do
    begin
      N := 0;
      for C in FIncludes[I].Path do
        if C = '.' then Inc(N);
      if N > Deepest then Deepest := N;
      if N = Depth then LoadPath(Part, FInfo, FIncludes[I], False);
    end;
    Inc(Depth);
  end;
end;

procedure TModelQuery.FetchInto(List: TManagedList);
var
  Saved: string;
  From: Integer;
begin
  From := List.Count;
  Saved := S.Cols;
  try
    if FCrossed then AddPivotCols(FRel);
    Hydrate(Self, List);
  finally
    S.Cols := Saved;
  end;
  RunIncludes(List, From);
end;

{ the related records of several parents. With Limit/Offset, the limit applies to each parent }
procedure TModelQuery.FetchMatching(const Match: string; const Keys: TDbValues; List: TManagedList);
var
  Page: TModelQuery;
  P: TDbValues;
  Order: string;
  From: Integer;
begin
  From := List.Count;
  ApplyScopes;
  DoWhereInExpr('AND', Match, Keys, False);
  { with no order set, by key: stable lists }
  if (S.Order = '') and (FInfo.FKey >= 0) then
    DoOrderRaw(MarkTable + '.' + FInfo.Props[FInfo.FKey].Quoted, []);
  if (S.Limit < 0) and (S.Offset = 0) then
  begin
    Hydrate(Self, List);
    RunIncludes(List, From);
    Exit;
  end;
  Order := S.Order;
  if S.Cols = '' then S.Cols := DefaultCols;
  S.Cols := S.Cols + ', ROW_NUMBER() OVER (PARTITION BY ' + Match + ' ORDER BY ' + Order + ') AS ' + FDb.Dialect.Quote(RowCol);
  AddParams(S.ColsP, S.OrderP);
  Page := TModelQuery.CreateFor(FInfo.Cls);
  Page.FTrashed := tmWith; { already filtered inside }
  Page.FNoScopes := True;
  Page.FBools := FBools;
  Page.FRel := FRel;
  Page.S.Cols := '*';
  Page.Cond('AND', FDb.Dialect.Quote(RowCol) + ' > ' + IntToStr(S.Offset));
  if S.Limit >= 0 then Page.Cond('AND', FDb.Dialect.Quote(RowCol) + ' <= ' + IntToStr(S.Offset + S.Limit));
  Page.DoOrderRaw(FDb.Dialect.Quote(RowCol), []);
  S.Order := '';
  S.OrderP := nil;
  S.Limit := -1;
  S.Offset := 0;
  Page.S.QTable := '(' + Page.Embed(Self, P) + ')';
  Page.S.QAlias := FDb.Dialect.Quote('fw_page');
  Page.S.FromP := P;
  Hydrate(Page, List);
  RunIncludes(List, From);
end;

function TModelQuery.FetchFirst(MustExist: Boolean): TModelBase;
var
  L: TManagedList;
  Old: Int64;
begin
  Old := S.Limit;
  S.Limit := 1;
  L := TManagedList.Create;
  try
    FetchInto(L);
  finally
    S.Limit := Old;
  end;
  Result := nil;
  if L.Count > 0 then Result := TModelBase(L[0])
  else if MustExist then NoRows;
end;

function TModelQuery.FetchKey(const Key: TDbValue; MustExist: Boolean): TModelBase;
var
  Sink: TModelSink;
  L: TManagedList;
  One_: TModelQuery;
begin
  { common case: find by key and nothing else, with the SQL already built }
  if (S.Where = '') and (S.Joins = '') and (S.Cols = '') and (S.Lock = 0) and (S.Group = '') and (S.Unions = '') and
     (FTrashed = tmWithout) and (FIncludes = nil) and (FInfo.FScopes = nil) and not Key.IsNull and (Key.Kind <> dkRaw) and
     (FInfo.FKey >= 0) and (FRel = nil) and (S.Offset = 0) and (S.QAlias = '') then
  begin
    L := TManagedList.Create;
    Sink := TModelSink.Create;
    try
      Sink.Info := FInfo;
      Sink.List := L;
      FDb.Fetch(FInfo.FFindSql, [Key], Sink);
    finally
      Sink.Free;
    end;
    Result := nil;
    if L.Count > 0 then
    begin
      Result := TModelBase(L[0]);
      if FInfo.FHasRetrieved or (FInfo.FObservers <> nil) or (ModelEventHook <> nil) then
        Result.Fire(evRetrieved);
    end
    else if MustExist then NoRows;
    Exit;
  end;
  One_ := TModelQuery(CloneCore);
  One_.Enclose;
  One_.DoWhereKey(Key);
  Result := One_.FetchFirst(MustExist);
end;

function TModelQuery.FetchSole: TModelBase;
var
  L: TManagedList;
  Old: Int64;
begin
  Old := S.Limit;
  S.Limit := 2;
  L := TManagedList.Create;
  try
    FetchInto(L);
  finally
    S.Limit := Old;
  end;
  if L.Count = 0 then NoRows;
  if L.Count > 1 then raise EMultipleRecordsFound.Create('More than one record found');
  Result := TModelBase(L[0]);
end;

function PageSize(M: TModelInfo; N: Integer): Integer;
begin
  if N > 0 then Result := N else Result := M.FPerPage;
end;

{ with no order set, pages could repeat records }
procedure TModelQuery.StableOrder;
begin
  if (S.Order = '') and (FInfo.FKey >= 0) and (S.Group = '') and (S.Unions = '') and not S.Distinct then DoOrder(KeyCol, False);
end;

function TModelQuery.MakePage(PerPage: Integer; Page: Int64; List: TManagedList; out Total: Int64): Int64;
var
  Rows: TModelQuery;
begin
  Result := Page;
  if Result < 1 then Result := 1;
  Rows := TModelQuery(CloneCore);
  Rows.ApplyScopes;
  Total := Rows.Count;
  if Total = 0 then Exit;
  Rows.StableOrder;
  Rows.DoForPage(Result, PageSize(FInfo, PerPage));
  Rows.FetchInto(List);
end;

function TModelQuery.MakeSimple(PerPage: Integer; Page: Int64; List: TManagedList): Boolean;
var
  Rows: TModelQuery;
begin
  PerPage := PageSize(FInfo, PerPage);
  Rows := TModelQuery(CloneCore);
  Rows.ApplyScopes;
  Rows.StableOrder;
  Rows.DoForPage(Page, PerPage);
  Rows.S.Limit := PerPage + 1; { one extra just to know whether there is another page }
  Rows.FetchInto(List);
  Result := List.Count > PerPage;
  if Result then List.Truncate(PerPage);
end;

procedure TModelQuery.MakeCursor(PerPage: Integer; const Cursor: string; List: TManagedList; out Prev, Next: string);
var
  Rows: TModelQuery;
  C: TCursor;
  Names: TStringArray;
  I: Integer;
  More_: Boolean;

  function Encode(Item: TModelBase; ToNext: Boolean): string;
  var
    V: TDbValues;
    K: Integer;
    N: string;
  begin
    SetLength(V, Length(Names));
    for K := 0 to High(Names) do
    begin
      N := Names[K];
      if (FRel <> nil) and (Item.Pivot <> nil) and (Pos(FRel.FTable + '.', N) = 1) then
        V[K] := Item.Pivot[Copy(N, Length(FRel.FTable) + 2, MaxInt)]
      else
        V[K] := Item.GetAttribute(Copy(N, LastDelimiter('.', N) + 1, MaxInt));
    end;
    Result := EncodeCursor(Names, V, ToNext);
  end;

begin
  PerPage := PageSize(FInfo, PerPage);
  Rows := TModelQuery(CloneCore);
  Rows.ApplyScopes;
  SetLength(Names, Rows.OrderedCols);
  for I := 0 to High(Names) do Names[I] := Rows.S.OrderCols[I].Col;
  C := DecodeCursor(Cursor);
  for I := 0 to High(Names) do
    if (C.Values <> nil) and (C.Values.Find(Names[I]) = nil) then C.Values := nil;
  if C.Values <> nil then Rows.CursorWhere(C) else C.PointsToNext := True;
  Rows.S.Limit := PerPage + 1;
  Rows.FetchInto(List);
  More_ := List.Count > PerPage;
  if More_ then List.Truncate(PerPage);
  if not C.PointsToNext then List.Reverse;
  Prev := '';
  Next := '';
  if List.Count = 0 then Exit;
  if (C.Values <> nil) and (C.PointsToNext or More_) then Prev := Encode(TModelBase(List[0]), False);
  if More_ or not C.PointsToNext then Next := Encode(TModelBase(List[List.Count - 1]), True);
end;

function TModelQuery.EachReader(Size: Integer; const Col: string; Desc, ById: Boolean): TChunkReader;
begin
  if Col <> '' then Result := TChunkReader.Create(Self, Size, Col, Desc)
  else if ById or (S.Order = '') then Result := TChunkReader.Create(Self, Size, KeyCol, Desc)
  else Result := TChunkReader.Create(Self, Size, '', False);
end;

{ False = finished. The caller creates List after Next: that is why it comes ready from the batch scope }
function TModelQuery.ReadChunk(Reader: TChunkReader; var List: TManagedList; ListClass: TModelCollectionClass): Boolean;
var
  Part: TQueryCore;
  Last: TDbValue;
begin
  List := nil;
  Part := Reader.Next;
  if Part = nil then Exit(False);
  if ListClass = nil then List := TManagedList.Create
  else
  begin
    List := ListClass.Create;
    TModelCollection(List).FItemClass := FInfo.Cls;
  end;
  TModelQuery(Part).FetchInto(List);
  Last := DbNull;
  if (List.Count > 0) and (Reader.Column <> '') then
    Last := TModelBase(List[List.Count - 1]).GetAttribute(Copy(Reader.Column, LastDelimiter('.', Reader.Column) + 1, MaxInt));
  Reader.Fetched(List.Count, Last);
  Result := List.Count > 0;
end;

function TModelQuery.ToJson: string;
var
  Sink: TModelTextSink;
  L: TModelCollection;
  A: TAccessor;
  Objects: Boolean;
begin
  { relations, accessors, encryption and events need the objects }
  Objects := (FIncludes <> nil) or FCrossed or FInfo.FEncrypted or FInfo.FNeedsObject;
  for A in FInfo.Accessors do Objects := Objects or A.Append;
  if Objects then
  begin
    L := TModelCollection.Create;
    L.FItemClass := FInfo.Cls;
    FetchInto(L);
    Exit(ObjectToJson(L));
  end;
  Sink := TModelTextSink.Create;
  try
    Sink.Info := FInfo;
    Sink.Bools := FBools;
    SetLength(Sink.Writer.Buf, 8192);
    Sink.Writer.Ch('[');
    Run(Sink);
    Sink.Writer.Ch(']');
    Result := Sink.Writer.Done;
  finally
    Sink.Free;
  end;
end;

{ ---- writing ---- }

procedure TModelQuery.FillRelation(M: TModelBase);
begin
  if FRel = nil then Exit;
  if not FParent.FExists then FRel.Fail('save ' + FParent.ClassName + ' before creating through the relation');
  case FRel.FKind of
    rkHasOne, rkHasMany: M.Assign(FRel.FChildProp, FParent.ValueAt(FRel.FParentProp, True));
    rkMorphOne, rkMorphMany:
      begin
        M.Assign(FRel.FChildProp, FParent.ValueAt(FRel.FParentProp, True));
        M.Assign(M.Info.NeedProp(FRel.FMorphType), FRel.FMorphValue);
      end;
    rkHasOneThrough, rkHasManyThrough: FRel.Fail('cannot create through a "through" relation');
  end;
end;

function TModelQuery.NewModel: TModelBase;
begin
  Result := FInfo.Cls.Create;
end;

function TModelQuery.MakeModel(const Pairs: array of TDbValue; Force: Boolean): TModelBase;
begin
  Result := NewModel;
  if Length(FAttributes) > 0 then Result.DoFill(FAttributes, True);
  if Length(Pairs) > 0 then Result.DoFill(Pairs, Force);
  FillRelation(Result);
end;

function TModelQuery.CreateModel(const Pairs: array of TDbValue; Force: Boolean): TModelBase;
begin
  Result := MakeModel(Pairs, Force);
  if Result.Save and (FRel <> nil) and FRel.HasPivot then Attach(Result.KeyValue);
end;

function TModelQuery.CreateQuietly(const Pairs: array of TDbValue): TModelBase;
begin
  Inc(EventsOff);
  try
    Result := CreateModel(Pairs, False);
  finally
    Dec(EventsOff);
  end;
end;

function TModelQuery.CreateWithPivot(const Pairs, PivotPairs: array of TDbValue): TModelBase;
begin
  NeedPivot('New with pivot columns');
  Result := MakeModel(Pairs, False);
  if Result.Save then Attach(Result.KeyValue, PivotPairs);
end;

{ Mode: 0 = FirstOrNew, 1 = FirstOrCreate, 2 = CreateOrFirst, 3 = UpdateOrCreate }
function TModelQuery.FirstOr(const Attributes, Values: array of TDbValue; Mode: Integer): TModelBase;
var
  F: TModelQuery;
  All: TDbValues;
  Pin: TTransaction;

  procedure Change;
  begin
    if (Mode <> 3) or (Length(Values) = 0) then Exit;
    Result.DoFill(Values, False);
    Result.Save;
  end;

  { many-to-many: the record may exist without being linked to this parent }
  function Unlinked: TModelBase;
  var
    Free_: TModelQuery;
  begin
    Result := nil;
    if (FRel = nil) or not FRel.HasPivot then Exit;
    Free_ := TModelQuery.CreateFor(FInfo.Cls);
    Free_.DoWherePairs('AND', Attributes);
    Result := Free_.FetchFirst(False);
    if (Result = nil) or (Mode = 0) then Exit;
    try
      Attach(Result.KeyValue);
    except
      on EDbDuplicate do ; { another request has just linked it }
    end;
  end;

begin
  All := DbParams(Attributes);
  AddParams(All, Values);
  F := TModelQuery(CloneCore);
  F.Enclose;
  F.DoWherePairs('AND', Attributes);
  if Mode <> 2 then
  begin
    Result := F.FetchFirst(False);
    if Result = nil then Result := Unlinked;
    if Result <> nil then
    begin
      Change;
      Exit;
    end;
    if Mode = 0 then Exit(MakeModel(All, False));
  end;
  { another request may create the same record between the find and the INSERT }
  try
    Result := CreateModel(All, False);
  except
    on EDbDuplicate do
    begin
      { on the write server: the read replica may not have the record yet }
      Pin := FDb.Reserve;
      try
        Result := F.FetchFirst(False);
        if Result = nil then Result := Unlinked;
      finally
        Pin.Rollback;
      end;
      if Result = nil then raise;
      Change;
    end;
  end;
end;

procedure TModelQuery.InsertList(List: TManagedList);
var
  I, J, N, At, Per: Integer;
  M: TModelBase;
  P: TDbValues;
  Cols, One_, Sql: string;
  R: TDbResult;
  K: Boolean;
  Use: array of Boolean;

  procedure Prepare_(Item: TModelBase);
  begin
    Item.InitOrig;
    Item.SetStampsForInsert;
    if StampsOff = 0 then
    begin
      if (FInfo.FCreated >= 0) and not Item.IsDirtyAt(FInfo.FCreated) then Item.SetNow(FInfo.FCreated);
      if (FInfo.FUpdated >= 0) and not Item.IsDirtyAt(FInfo.FUpdated) then Item.SetNow(FInfo.FUpdated);
    end;
    if FInfo.FHashed then Item.ApplyHash;
  end;

begin
  if List.Count = 0 then Exit;
  { the key goes in if the first one already has one }
  for I := 0 to List.Count - 1 do
  begin
    if TModelBase(List[I]).FExists then raise EModel.Create('InsertMany with a record that already exists');
    Prepare_(TModelBase(List[I]));
  end;
  M := TModelBase(List[0]);
  K := (FInfo.FKey < 0) or not FInfo.FIncrementing or M.IsDirtyAt(FInfo.FKey);
  SetLength(Use, Length(FInfo.Props));
  Cols := '';
  One_ := '';
  N := 0;
  for J := 0 to High(FInfo.Props) do
  begin
    if FInfo.Props[J].IsExtra or ((J = FInfo.FKey) and not K) then Continue;
    { text that nobody set gets the column default }
    for I := 0 to List.Count - 1 do
      if not TModelBase(List[I]).IsUnset(J) then
      begin
        Use[J] := True;
        Break;
      end;
    if not Use[J] then Continue;
    if N > 0 then
    begin
      Cols := Cols + ', ';
      One_ := One_ + ', ';
    end;
    Cols := Cols + FInfo.Props[J].Quoted;
    One_ := One_ + '?';
    Inc(N);
  end;
  Per := FDb.Dialect.MaxParams div N;
  if Per > 500 then Per := 500; { the prepared SQL of each size is kept }
  At := 0;
  while At < List.Count do
  begin
    if Per > List.Count - At then Per := List.Count - At;
    Sql := 'INSERT INTO ' + FInfo.QTable + ' (' + Cols + ') VALUES (' + One_ + ')';
    for I := 2 to Per do Sql := Sql + ', (' + One_ + ')';
    P := nil;
    SetLength(P, Per * N);
    R.Affected := 0;
    for I := At to At + Per - 1 do
    begin
      M := TModelBase(List[I]);
      for J := 0 to High(FInfo.Props) do
      begin
        if not Use[J] then Continue;
        if M.IsUnset(J) then P[R.Affected] := DbNull else P[R.Affected] := M.ValueAt(J);
        Inc(R.Affected);
      end;
    end;
    FDb.Run(FDb.Dialect.Finish(Sql), P, nil, R);
    Inc(At, Per);
  end;
end;

function TModelQuery.Delete: Int64;
begin
  if FInfo.FDeleted < 0 then Exit(ForceDelete);
  Result := Update([FInfo.Props[FInfo.FDeleted].Col, NowSeconds]);
end;

function TModelQuery.ForceDelete: Int64;
var
  Old: TTrashedMode;
  OldAll: Boolean;
begin
  { also reaches the ones already deleted }
  Old := FTrashed;
  OldAll := S.AllRows;
  if FTrashed = tmWithout then FTrashed := tmWith;
  if (FTrashed = tmOnly) and (FInfo.FDeleted >= 0) then S.AllRows := True; { OnlyTrashed is already a filter }
  try
    Result := inherited Delete;
  finally
    FTrashed := Old;
    S.AllRows := OldAll;
  end;
end;

{ with no other conditions, restores all the deleted ones }
function TModelQuery.Restore: Int64;
var
  Old: TTrashedMode;
  OldAll: Boolean;
begin
  if FInfo.FDeleted < 0 then raise EModel.Create(FInfo.Cls.ClassName + ' does not use soft delete');
  Old := FTrashed;
  OldAll := S.AllRows;
  FTrashed := tmOnly;
  S.AllRows := True;
  try
    Result := Update([FInfo.Props[FInfo.FDeleted].Col, DbNull]);
  finally
    FTrashed := Old;
    S.AllRows := OldAll;
  end;
end;

function TModelQuery.DeleteKeys(const Keys: array of TDbValue; Force: Boolean): Int64;
var
  L: TManagedList;
  I: Integer;
  Done: Boolean;
begin
  Result := 0;
  if Length(Keys) = 0 then Exit;
  DoWhereKeys(Keys, False);
  FIncludes := nil;
  if Force and (FInfo.FDeleted >= 0) then FTrashed := tmWith;
  L := TManagedList.Create;
  FetchInto(L);
  for I := 0 to L.Count - 1 do
  begin
    if Force then Done := TModelBase(L[I]).ForceDelete else Done := TModelBase(L[I]).Delete;
    if Done then Inc(Result);
  end;
end;

{ ---- writing through the relation ---- }

function TModelQuery.Save(Model: TModelBase): Boolean;
begin
  Result := Save(Model, []);
end;

function TModelQuery.Save(Model: TModelBase; const PivotPairs: array of TDbValue): Boolean;
begin
  NeedParent('Save');
  if not Model.InheritsFrom(FRel.FTarget) then FRel.Fail('expects ' + FRel.FTarget.ClassName);
  FillRelation(Model);
  Result := Model.Save;
  if Result and FRel.HasPivot then Attach(Model.KeyValue, PivotPairs);
end;

procedure TModelQuery.SaveMany(const Models: array of TModelBase);
var
  M: TModelBase;
begin
  for M in Models do Save(M);
end;

procedure TModelQuery.Associate(Owner: TModelBase);
begin
  NeedParent('Associate');
  FParent.Associate(FRel.FName, Owner);
end;

procedure TModelQuery.Dissociate;
begin
  NeedParent('Dissociate');
  FParent.Dissociate(FRel.FName);
end;

function TModelQuery.ParentKey: TDbValue;
begin
  if not FParent.FExists then FRel.Fail('save ' + FParent.ClassName + ' first');
  Result := FParent.ValueAt(FRel.FParentProp, True);
end;

{ pivot table rows that belong to the parent }
function TModelQuery.PivotQuery: TBuilder;
var
  Rule: TRelationRule;
begin
  NeedPivot('This operation');
  if FPivotComplex then FRel.Fail('Attach, Detach and Sync only accept simple WherePivot (no OR or lists)');
  Result := FDb.Table(FRel.FTable).Where(FRel.FForeignKey, ParentKey);
  if FRel.FMorphValue <> '' then Result.Where(FRel.FMorphType, FRel.FMorphValue);
  for Rule in FRel.FRules do
    if Rule.Pivot then Result.Where(Rule.Col, Rule.Op, Rule.Value);
  for Rule in FPivotRules do Result.Where(Rule.Col, Rule.Op, Rule.Value);
end;

procedure SetPair(var P: TDbValues; const Name: string; const V: TDbValue);
var
  I: Integer;
begin
  I := 0;
  while I < High(P) do
  begin
    if SameText(P[I].AsText, Name) then
    begin
      P[I + 1] := V;
      Exit;
    end;
    Inc(I, 2);
  end;
  AddParams(P, [Name, V]);
end;

procedure TModelQuery.InsertPivots(const Items: array of TPivotItem; const Shared_: TDbValues);
var
  Rows: TRowPairs;
  I, J: Integer;
  Rule: TRelationRule;
  Base: TDbValues;
  Cols: TStringArray;
  R: TDbValues;
  Now_: TDbValue;

  function Find_(const Row_: TDbValues; const Name: string): TDbValue;
  var
    K: Integer;
  begin
    K := 0;
    while K < High(Row_) do
    begin
      if SameText(Row_[K].AsText, Name) then Exit(Row_[K + 1]);
      Inc(K, 2);
    end;
    Result := DbNull;
  end;

begin
  NeedPivot('Attach');
  if Length(Items) = 0 then Exit;
  Base := nil;
  SetPair(Base, FRel.FForeignKey, ParentKey);
  if FRel.FMorphValue <> '' then SetPair(Base, FRel.FMorphType, FRel.FMorphValue);
  { WherePivot in the definition acts as an initial value, so the created row stays in the relation }
  for Rule in FRel.FRules do
    if Rule.Pivot and (Rule.Op = '=') then SetPair(Base, Rule.Col, Rule.Value);
  I := 0;
  while I < High(FPivotValues) do
  begin
    SetPair(Base, FPivotValues[I].AsText, FPivotValues[I + 1]);
    Inc(I, 2);
  end;
  if FRel.FPivotTimestamps then
  begin
    Now_ := NowSeconds;
    SetPair(Base, 'created_at', Now_);
    SetPair(Base, 'updated_at', Now_);
  end;
  Rows := nil;
  SetLength(Rows, Length(Items));
  Cols := nil;
  for I := 0 to High(Items) do
  begin
    if Items[I].Id.IsNull then FRel.Fail('null id in Attach');
    R := Copy(Base);
    SetPair(R, FRel.FRelatedKey, Items[I].Id);
    J := 0;
    while J < High(Shared_) do
    begin
      SetPair(R, Shared_[J].AsText, Shared_[J + 1]);
      Inc(J, 2);
    end;
    J := 0;
    while J < High(Items[I].Pairs) do
    begin
      SetPair(R, Items[I].Pairs[J].AsText, Items[I].Pairs[J + 1]);
      Inc(J, 2);
    end;
    Rows[I] := R;
    J := 0;
    while J < High(R) do
    begin
      if not HasName(Cols, R[J].AsText) then AddName(Cols, R[J].AsText);
      Inc(J, 2);
    end;
  end;
  { a single INSERT: rows that did not set a column get null }
  for I := 0 to High(Rows) do
  begin
    R := nil;
    SetLength(R, Length(Cols) * 2);
    for J := 0 to High(Cols) do
    begin
      R[J * 2] := Cols[J];
      R[J * 2 + 1] := Find_(Rows[I], Cols[J]);
    end;
    Rows[I] := R;
  end;
  FDb.Table(FRel.FTable).Insert(Rows);
end;

{ Touches from both sides }
procedure TModelQuery.TouchPivot;
var
  R: TRelationDef;
begin
  if StampsOff > 0 then Exit;
  if HasName(FRel.FOwner.FTouches, FRel.FName) then FParent.TouchOwners;
  if FRel.FOwner.FUpdated < 0 then Exit;
  for R in FRel.FTargetInfo.Relations do
    if R.HasPivot and HasName(FRel.FTargetInfo.FTouches, R.FName) then
    begin
      R.Resolve;
      if (R.FTable = FRel.FTable) and (R.FTarget = FRel.FOwner.Cls) then
      begin
        FParent.Touch;
        Exit;
      end;
    end;
end;

procedure TModelQuery.Attach(const Id: TDbValue);
begin
  Attach([PivotRow(Id, [])], []);
end;

procedure TModelQuery.Attach(const Id: TDbValue; const Pairs: array of TDbValue);
begin
  Attach([PivotRow(Id, Pairs)], []);
end;

procedure TModelQuery.Attach(const Items: array of TPivotItem);
begin
  Attach(Items, []);
end;

procedure TModelQuery.Attach(const Items: array of TPivotItem; const Pairs: array of TDbValue);
begin
  InsertPivots(Items, DbParams(Pairs));
  TouchPivot;
end;

function TModelQuery.Detach: Int64;
begin
  Result := PivotQuery.Delete;
  TouchPivot;
end;

function TModelQuery.Detach(const Id: TDbValue): Int64;
begin
  Result := Detach([Id]);
end;

function TModelQuery.Detach(const Ids: array of TDbValue): Int64;
begin
  NeedPivot('Detach');
  if Length(Ids) = 0 then Exit(0);
  Result := PivotQuery.WhereIn(FRel.FRelatedKey, Ids).Delete;
  TouchPivot;
end;

function IndexOfId(const L: TDbValues; const V: TDbValue): Integer;
var
  T: string;
begin
  T := V.AsText;
  for Result := 0 to High(L) do
    if L[Result].AsText = T then Exit;
  Result := -1;
end;

function TModelQuery.UpdateExistingPivot(const Id: TDbValue; const Pairs: array of TDbValue): Int64;
var
  P: TDbValues;
begin
  NeedPivot('UpdateExistingPivot');
  P := DbParams(Pairs);
  if FRel.FPivotTimestamps then SetPair(P, 'updated_at', NowSeconds);
  Result := PivotQuery.Where(FRel.FRelatedKey, Id).Update(P);
  TouchPivot;
end;

function TModelQuery.Sync(const Items: array of TPivotItem; Detaching: Boolean): TSyncResult;
var
  Current, Wanted, Gone: TDbValues;
  New_: array of TPivotItem;
  I: Integer;
begin
  Result.Attached := nil;
  Result.Detached := nil;
  Result.Updated := nil;
  if (Length(Items) = 0) and not Detaching then Exit;
  Current := PivotQuery.Pluck(FRel.FRelatedKey);
  Wanted := nil;
  New_ := nil;
  for I := 0 to High(Items) do
  begin
    if IndexOfId(Wanted, Items[I].Id) >= 0 then Continue;
    AddParams(Wanted, [Items[I].Id]);
    if IndexOfId(Current, Items[I].Id) < 0 then
    begin
      SetLength(New_, Length(New_) + 1);
      New_[High(New_)] := Items[I];
      AddParams(Result.Attached, [Items[I].Id]);
    end
    else if Length(Items[I].Pairs) > 0 then
      if PivotQuery.Where(FRel.FRelatedKey, Items[I].Id).Update(StampPairs(Items[I].Pairs)) > 0 then
        AddParams(Result.Updated, [Items[I].Id]);
  end;
  if Detaching then
  begin
    Gone := nil;
    for I := 0 to High(Current) do
      if IndexOfId(Wanted, Current[I]) < 0 then AddParams(Gone, [Current[I]]);
    if Gone <> nil then PivotQuery.WhereIn(FRel.FRelatedKey, Gone).Delete;
    Result.Detached := Gone;
  end;
  InsertPivots(New_, nil);
  if (Result.Attached <> nil) or (Result.Detached <> nil) or (Result.Updated <> nil) then TouchPivot;
end;

function TModelQuery.StampPairs(const Pairs: TDbValues): TDbValues;
begin
  Result := Copy(Pairs);
  if FRel.FPivotTimestamps then SetPair(Result, 'updated_at', NowSeconds);
end;

function TModelQuery.Sync(Ids: TJson; Detaching: Boolean): TSyncResult;
var
  Items: array of TPivotItem;
  C: TJson;
  N: Integer;
begin
  Items := nil;
  if (Ids <> nil) and (Ids.Kind <> jkNull) then
  begin
    if Ids.Kind <> jkArray then raise EAttribute.Create(422, 'Expected a list of ids');
    SetLength(Items, Ids.Count);
    C := Ids.First;
    N := 0;
    while C <> nil do
    begin
      if not (C.Kind in [jkNumber, jkString]) then raise EAttribute.Create(422, 'Expected a list of ids');
      Items[N].Id := JsonToDb(C);
      Inc(N);
      C := C.Next;
    end;
  end;
  Result := Sync(Items, Detaching);
end;

function TModelQuery.SyncWithoutDetaching(const Items: array of TPivotItem): TSyncResult;
begin
  Result := Sync(Items, False);
end;

function TModelQuery.SyncWithPivotValues(const Items: array of TPivotItem; const Pairs: array of TDbValue): TSyncResult;
var
  L: array of TPivotItem;
  I: Integer;
begin
  SetLength(L, Length(Items));
  for I := 0 to High(Items) do
  begin
    L[I].Id := Items[I].Id;
    L[I].Pairs := DbParams(Pairs);
  end;
  Result := Sync(L, True);
end;

function TModelQuery.Toggle(const Items: array of TPivotItem): TSyncResult;
var
  Current: TDbValues;
  New_: array of TPivotItem;
  I: Integer;
begin
  Result.Attached := nil;
  Result.Detached := nil;
  Result.Updated := nil;
  Current := PivotQuery.Pluck(FRel.FRelatedKey);
  New_ := nil;
  for I := 0 to High(Items) do
    if IndexOfId(Current, Items[I].Id) >= 0 then AddParams(Result.Detached, [Items[I].Id])
    else
    begin
      SetLength(New_, Length(New_) + 1);
      New_[High(New_)] := Items[I];
      AddParams(Result.Attached, [Items[I].Id]);
    end;
  if Result.Detached <> nil then PivotQuery.WhereIn(FRel.FRelatedKey, Result.Detached).Delete;
  InsertPivots(New_, nil);
  if (Result.Attached <> nil) or (Result.Detached <> nil) then TouchPivot;
end;

{ ---------- TModelCollection ---------- }

constructor TModelCollection.Create;
begin
  FItemClass := DefaultClass;
end;

class function TModelCollection.DefaultClass: TModelClass;
begin
  Result := nil;
end;

function TModelCollection.ItemClass: TModelClass;
begin
  Result := FItemClass;
  if (Result = nil) and (Count > 0) then Result := TModelClass(Items[0].ClassType);
end;

function TModelCollection.NewLike: TModelCollection;
begin
  Result := TModelCollectionClass(ClassType).Create;
  Result.FItemClass := FItemClass;
end;

function TModelCollection.Model(I: Integer): TModelBase;
begin
  Result := TModelBase(GetItem(I));
end;

procedure TModelCollection.DoLoad(const Relations: array of string; Constraint: TModelQuery; Missing: Boolean);
begin
  if Count > 0 then LoadAll(Self, InfoOf(ItemClass), Relations, Constraint, Missing);
end;

procedure TModelCollection.DoLoadAggregate(const Relation, Col, Fn: string; Constraint: TModelQuery);
begin
  if Count > 0 then LoadAggregateFor(Self, InfoOf(ItemClass), Relation, Col, Fn, Constraint);
end;

procedure TModelCollection.DoVisibility(const Names: array of string; Mode: Integer);
var
  I: Integer;
begin
  for I := 0 to Count - 1 do Model(I).DoVisibility(Names, Mode);
end;

function TModelCollection.IsEmpty: Boolean;
begin
  Result := Count = 0;
end;

function TModelCollection.IsNotEmpty: Boolean;
begin
  Result := Count > 0;
end;

function TModelCollection.ModelKeys: TDbValues;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Count);
  for I := 0 to Count - 1 do Result[I] := Model(I).KeyValue;
end;

function TModelCollection.Pluck(const Col: string): TDbValues;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Count);
  for I := 0 to Count - 1 do Result[I] := Model(I).GetAttribute(Col);
end;

function TModelCollection.Pluck(const Col, Key: string): TJson;
var
  I: Integer;
begin
  Result := TJson.New(jkObject);
  for I := 0 to Count - 1 do
    Result.Attach(Model(I).GetAttribute(Key).AsText, ValueToJson(Model(I).GetAttribute(Col)));
end;

function TModelCollection.Implode(const Col, Glue: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to Count - 1 do
  begin
    if I > 0 then Result := Result + Glue;
    Result := Result + Model(I).GetAttribute(Col).AsText;
  end;
end;

function TModelCollection.Sum(const Col: string): Double;
var
  V: TDbValue;
begin
  Result := 0;
  for V in Pluck(Col) do Result := Result + V.AsFloat;
end;

function TModelCollection.SumMoney(const Col: string): Currency;
var
  V: TDbValue;
begin
  Result := 0;
  for V in Pluck(Col) do Result := Result + V.AsMoney;
end;

function TModelCollection.Avg(const Col: string): Double;
var
  V: TDbValue;
  N: Integer;
begin
  Result := 0;
  N := 0;
  for V in Pluck(Col) do
    if not V.IsNull then
    begin
      Result := Result + V.AsFloat;
      Inc(N);
    end;
  if N > 0 then Result := Result / N;
end;

function TModelCollection.Min(const Col: string): TDbValue;
var
  V: TDbValue;
begin
  Result := DbNull;
  for V in Pluck(Col) do
    if not V.IsNull and (Result.IsNull or (CompareDbValues(V, Result) < 0)) then Result := V;
end;

function TModelCollection.Max(const Col: string): TDbValue;
var
  V: TDbValue;
begin
  Result := DbNull;
  for V in Pluck(Col) do
    if not V.IsNull and (Result.IsNull or (CompareDbValues(V, Result) > 0)) then Result := V;
end;

function TModelCollection.Contains(Model_: TModelBase): Boolean;
var
  I: Integer;
begin
  for I := 0 to Count - 1 do
    if Model(I).IsSame(Model_) then Exit(True);
  Result := False;
end;

function TModelCollection.Contains(const Key: TDbValue): Boolean;
var
  I: Integer;
begin
  for I := 0 to Count - 1 do
    if Model(I).KeyValue.AsText = Key.AsText then Exit(True);
  Result := False;
end;

function TModelCollection.Contains(const Col: string; const V: TDbValue): Boolean;
var
  I: Integer;
begin
  for I := 0 to Count - 1 do
    if CompareDbValues(Model(I).GetAttribute(Col), V) = 0 then Exit(True);
  Result := False;
end;

function TModelCollection.ToJson: string;
begin
  Result := ObjectToJson(Self);
end;

function TModelCollection.ToArray: TJson;
begin
  Result := ParseJson(ObjectToJson(Self));
end;

procedure TModelCollection.DoWhere(Out_: TModelCollection; const Col, Op: string; const V: TDbValue);
var
  I, C: Integer;
  X: TDbValue;
  Hit: Boolean;
begin
  for I := 0 to Count - 1 do
  begin
    X := Model(I).GetAttribute(Col);
    C := CompareDbValues(X, V);
    case Op of
      '=': Hit := C = 0;
      '<>', '!=': Hit := C <> 0;
      '<': Hit := (C < 0) and not X.IsNull;
      '<=': Hit := (C <= 0) and not X.IsNull;
      '>': Hit := C > 0;
      '>=': Hit := C >= 0;
    else
      raise EModel.Create('Invalid collection operator: ' + Op);
    end;
    if Hit then Out_.Add(Model(I));
  end;
end;

procedure TModelCollection.DoWhereIn(Out_: TModelCollection; const Col: string; const V: array of TDbValue; Negate: Boolean);
var
  I, J: Integer;
  X: TDbValue;
  Hit: Boolean;
begin
  for I := 0 to Count - 1 do
  begin
    X := Model(I).GetAttribute(Col);
    Hit := False;
    for J := 0 to High(V) do Hit := Hit or (CompareDbValues(X, V[J]) = 0);
    if Hit <> Negate then Out_.Add(Model(I));
  end;
end;

{ merge sort: stable, and does not reread the attribute on every comparison }
procedure TModelCollection.DoSort(const Col: string; Desc: Boolean);
type
  TPair = record
    Value: TDbValue;
    Obj: TObject;
  end;
var
  A, B: array of TPair;
  I, J, K, W, L, M, R: Integer;
  C: Integer;
begin
  if Count < 2 then Exit;
  SetLength(A, Count);
  SetLength(B, Count);
  for I := 0 to Count - 1 do
  begin
    A[I].Obj := FItems[I];
    A[I].Value := Model(I).GetAttribute(Col);
  end;
  W := 1;
  while W < Count do
  begin
    L := 0;
    while L < Count do
    begin
      M := L + W;
      if M > Count then M := Count;
      R := L + 2 * W;
      if R > Count then R := Count;
      I := L;
      J := M;
      for K := L to R - 1 do
      begin
        if I >= M then C := 1
        else if J >= R then C := -1
        else
        begin
          C := CompareDbValues(A[I].Value, A[J].Value);
          if Desc then C := -C;
        end;
        if C <= 0 then
        begin
          B[K] := A[I];
          Inc(I);
        end
        else
        begin
          B[K] := A[J];
          Inc(J);
        end;
      end;
      Inc(L, 2 * W);
    end;
    A := Copy(B);
    W := W * 2;
  end;
  for I := 0 to High(A) do FItems[I] := A[I].Obj;
end;

procedure TModelCollection.DoUnique(Out_: TModelCollection; const Col: string);
var
  Map: TKeyMap;
  K: TKey;
  I, N: Integer;
begin
  Map.Init(Count, True);
  for I := 0 to Count - 1 do
  begin
    if Col = '' then K := KeyFrom(Model(I).KeyValue, True) else K := KeyFrom(Model(I).GetAttribute(Col), True);
    N := Map.Slot(K);
    if Map.Vals[N] <> nil then Continue;
    Map.Keys[N] := K;
    Map.Vals[N] := Model(I);
    Out_.Add(Model(I));
  end;
end;

procedure TModelCollection.DoSlice(Out_: TModelCollection; From, N: Integer);
var
  I: Integer;
begin
  if From < 0 then From := Count + From;
  if From < 0 then From := 0;
  for I := From to Count - 1 do
  begin
    if I - From >= N then Break;
    Out_.Add(Model(I));
  end;
end;

procedure TModelCollection.DoKeys(Out_: TModelCollection; const Keys: array of TDbValue; Negate: Boolean);
var
  I, N: Integer;
  Map: TKeyMap;
  K: TKey;
begin
  Map.Init(Length(Keys), True);
  for I := 0 to High(Keys) do
  begin
    K := KeyFrom(Keys[I], True);
    N := Map.Slot(K);
    Map.Keys[N] := K;
    Map.Vals[N] := Self; { only marks the slot }
  end;
  for I := 0 to Count - 1 do
    if (Map.Vals[Map.Slot(KeyFrom(Model(I).KeyValue, True))] <> nil) <> Negate then Out_.Add(Model(I));
end;

procedure TModelCollection.DoDiff(Out_, Other: TModelCollection; Negate: Boolean);
begin
  DoKeys(Out_, Other.ModelKeys, Negate);
end;

procedure TModelCollection.DoCopy(Out_: TModelCollection; Reverse_: Boolean);
var
  I: Integer;
begin
  if Reverse_ then
    for I := Count - 1 downto 0 do Out_.Add(Model(I))
  else
    for I := 0 to Count - 1 do Out_.Add(Model(I));
end;

procedure TModelCollection.DoGroup(Map: TModelMap; const Col: string; Single_: Boolean);
var
  I, N, At: Integer;
  V: TDbValue;
  K: TKey;
  Seen: TKeyMap;
begin
  Seen.Init(Count, True);
  for I := 0 to Count - 1 do
  begin
    V := Model(I).GetAttribute(Col);
    K := KeyFrom(V, True);
    At := Seen.Slot(K);
    { stores position + 1 in place of the object }
    if Seen.Vals[At] = nil then
    begin
      Seen.Keys[At] := K;
      Seen.Vals[At] := TObject(PtrUInt(Map.Append(V) + 1));
    end;
    N := PtrUInt(Seen.Vals[At]) - 1;
    if Single_ then Map.FItems[N] := Model(I)
    else
    begin
      if Map.FItems[N] = nil then Map.FItems[N] := NewLike;
      TModelCollection(Map.FItems[N]).Add(Model(I));
    end;
  end;
end;

function TModelCollection.ToQuery: TModelQuery;
begin
  if Count = 0 then raise EModel.Create('ToQuery on an empty collection');
  Result := TModelQuery.CreateFor(ItemClass);
  Result.DoWhereKeys(ModelKeys, False);
end;

procedure TModelCollection.DoFresh(Out_: TModelCollection);
var
  Again: TModelQuery;
  L: TModelCollection;
  Map: TKeyMap;
  K: TKey;
  I, N: Integer;
begin
  if Count = 0 then Exit;
  Again := ItemClass.UnguardedQuery;
  Again.DoWhereKeys(ModelKeys, False);
  L := NewLike;
  Again.FetchInto(L);
  Map.Init(L.Count, True);
  for I := 0 to L.Count - 1 do
  begin
    K := KeyFrom(L.Model(I).KeyValue, True);
    N := Map.Slot(K);
    Map.Keys[N] := K;
    Map.Vals[N] := L.Model(I);
  end;
  for I := 0 to Count - 1 do
  begin
    N := Map.Slot(KeyFrom(Model(I).KeyValue, True));
    if Map.Vals[N] <> nil then Out_.Add(Map.Vals[N]);
  end;
end;

{ ---------- TModelMap ---------- }

function TModelMap.IndexOf(const Key: TDbValue): Integer;
var
  T: string;
begin
  T := Key.AsText;
  for Result := 0 to High(FKeys) do
    if FKeys[Result].AsText = T then Exit;
  Result := -1;
end;

function TModelMap.Append(const Key: TDbValue): Integer;
begin
  Result := Length(FKeys);
  SetLength(FKeys, Result + 1);
  SetLength(FItems, Result + 1);
  FKeys[Result] := Key;
end;

function TModelMap.Count: Integer;
begin
  Result := Length(FKeys);
end;

function TModelMap.Has(const Key: TDbValue): Boolean;
begin
  Result := IndexOf(Key) >= 0;
end;

function TModelMap.WriteJson(var W: TJsonWriter; Depth: Integer): Boolean;
var
  I: Integer;
begin
  Result := True;
  W.Ch('{');
  for I := 0 to High(FKeys) do
  begin
    if I > 0 then W.Ch(',');
    W.Text(FKeys[I].AsText);
    W.Ch(':');
    W.Obj(FItems[I], Depth + 1);
  end;
  W.Ch('}');
end;

{ ---------- TCollection<T> ---------- }

function TCollection.TEnum.MoveNext: Boolean;
begin
  Inc(Index);
  Result := Index < List.Count;
end;

function TCollection.TEnum.GetCurrent: T;
begin
  Result := T(List.Items[Index]);
end;

function TCollection.TGroups.At(I: Integer): TCollection;
begin
  Result := TCollection(FItems[I]);
end;

function TCollection.TGroups.Get(const Key: TDbValue): TCollection;
var
  I: Integer;
begin
  I := IndexOf(Key);
  if I < 0 then Result := nil else Result := TCollection(FItems[I]);
end;

function TCollection.TKeyed.At(I: Integer): T;
begin
  Result := T(FItems[I]);
end;

function TCollection.TKeyed.Get(const Key: TDbValue): T;
var
  I: Integer;
begin
  I := IndexOf(Key);
  if I < 0 then Result := nil else Result := T(FItems[I]);
end;

class function TCollection.DefaultClass: TModelClass;
begin
  Result := TModelClass(Pointer(T));
end;

function TCollection.At(I: Integer): T;
begin
  Result := T(GetItem(I));
end;

function TCollection.GetEnumerator: TEnum;
begin
  Result.List := Self;
  Result.Index := -1;
end;

function TCollection.First: T;
begin
  if Count = 0 then Result := nil else Result := T(GetItem(0));
end;

function TCollection.Last: T;
begin
  if Count = 0 then Result := nil else Result := T(GetItem(Count - 1));
end;

function TCollection.Find(const Key: TDbValue): T;
var
  I: Integer;
begin
  for I := 0 to Count - 1 do
    if Model(I).KeyValue.AsText = Key.AsText then Exit(T(GetItem(I)));
  Result := nil;
end;

function TCollection.FindOrFail(const Key: TDbValue): T;
begin
  Result := Find(Key);
  if Result = nil then raise EModelNotFound.Create(404, 'Record not found');
end;

function TCollection.FirstWhere(const Col: string; const V: TDbValue): T;
begin
  Result := Where(Col, V).First;
end;

function TCollection.Push(Item: T): TCollection;
begin
  Add(Item);
  Result := Self;
end;

function TCollection.First(Test: TTest): T;
var
  I: Integer;
begin
  for I := 0 to Count - 1 do
    if Test(T(GetItem(I))) then Exit(T(GetItem(I)));
  Result := nil;
end;

function TCollection.Filter(Test: TTest): TCollection;
var
  I: Integer;
begin
  Result := TCollection(NewLike);
  for I := 0 to Count - 1 do
    if Test(T(GetItem(I))) then Result.Add(GetItem(I));
end;

function TCollection.Reject(Test: TTest): TCollection;
var
  I: Integer;
begin
  Result := TCollection(NewLike);
  for I := 0 to Count - 1 do
    if not Test(T(GetItem(I))) then Result.Add(GetItem(I));
end;

function TCollection.First(Test: TTestMethod): T;
var
  I: Integer;
begin
  for I := 0 to Count - 1 do
    if Test(T(GetItem(I))) then Exit(T(GetItem(I)));
  Result := nil;
end;

function TCollection.Filter(Test: TTestMethod): TCollection;
var
  I: Integer;
begin
  Result := TCollection(NewLike);
  for I := 0 to Count - 1 do
    if Test(T(GetItem(I))) then Result.Add(GetItem(I));
end;

function TCollection.Reject(Test: TTestMethod): TCollection;
var
  I: Integer;
begin
  Result := TCollection(NewLike);
  for I := 0 to Count - 1 do
    if not Test(T(GetItem(I))) then Result.Add(GetItem(I));
end;

function TCollection.Each(Visit: TVisit): TCollection;
var
  I: Integer;
begin
  for I := 0 to Count - 1 do Visit(T(GetItem(I)));
  Result := Self;
end;

function TCollection.Each(Visit: TVisitMethod): TCollection;
var
  I: Integer;
begin
  for I := 0 to Count - 1 do Visit(T(GetItem(I)));
  Result := Self;
end;

function TCollection.Map(Func: TMapFunc): TDbValues;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Count);
  for I := 0 to Count - 1 do Result[I] := Func(T(GetItem(I)));
end;

function TCollection.Map(Func: TMapMethod): TDbValues;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Count);
  for I := 0 to Count - 1 do Result[I] := Func(T(GetItem(I)));
end;

function TCollection.Map(Func: TJsonFunc): TJson;
var
  I: Integer;
begin
  Result := TJson.New(jkArray);
  for I := 0 to Count - 1 do Result.Add('', Func(T(GetItem(I))));
end;

function TCollection.Map(Func: TJsonMethod): TJson;
var
  I: Integer;
begin
  Result := TJson.New(jkArray);
  for I := 0 to Count - 1 do Result.Add('', Func(T(GetItem(I))));
end;

function TCollection.Where(const Col: string; const V: TDbValue): TCollection;
begin
  Result := TCollection(NewLike);
  DoWhere(Result, Col, '=', V);
end;

function TCollection.Where(const Col, Op: string; const V: TDbValue): TCollection;
begin
  Result := TCollection(NewLike);
  DoWhere(Result, Col, Op, V);
end;

function TCollection.WhereIn(const Col: string; const V: array of TDbValue): TCollection;
begin
  Result := TCollection(NewLike);
  DoWhereIn(Result, Col, V, False);
end;

function TCollection.WhereNotIn(const Col: string; const V: array of TDbValue): TCollection;
begin
  Result := TCollection(NewLike);
  DoWhereIn(Result, Col, V, True);
end;

function TCollection.WhereNull(const Col: string): TCollection;
begin
  Result := TCollection(NewLike);
  DoWhere(Result, Col, '=', DbNull);
end;

function TCollection.WhereNotNull(const Col: string): TCollection;
begin
  Result := TCollection(NewLike);
  DoWhere(Result, Col, '<>', DbNull);
end;

function TCollection.SortBy(const Col: string): TCollection;
begin
  Result := TCollection(NewLike);
  DoCopy(Result, False);
  Result.DoSort(Col, False);
end;

function TCollection.SortByDesc(const Col: string): TCollection;
begin
  Result := TCollection(NewLike);
  DoCopy(Result, False);
  Result.DoSort(Col, True);
end;

function TCollection.Unique(const Col: string): TCollection;
begin
  Result := TCollection(NewLike);
  DoUnique(Result, Col);
end;

function TCollection.Take(N: Integer): TCollection;
begin
  Result := TCollection(NewLike);
  if N < 0 then DoSlice(Result, N, -N) else DoSlice(Result, 0, N);
end;

function TCollection.Skip(N: Integer): TCollection;
begin
  Result := TCollection(NewLike);
  DoSlice(Result, N, Count);
end;

function TCollection.Slice(From, N: Integer): TCollection;
begin
  Result := TCollection(NewLike);
  DoSlice(Result, From, N);
end;

function TCollection.Reverse: TCollection;
begin
  Result := TCollection(NewLike);
  DoCopy(Result, True);
end;

function TCollection.Merge(Other: TCollection): TCollection;
begin
  Result := TCollection(NewLike);
  DoKeys(Result, Other.ModelKeys, True);
  Other.DoCopy(Result, False);
end;

function TCollection.Diff(Other: TCollection): TCollection;
begin
  Result := TCollection(NewLike);
  DoDiff(Result, Other, True);
end;

function TCollection.Intersect(Other: TCollection): TCollection;
begin
  Result := TCollection(NewLike);
  DoDiff(Result, Other, False);
end;

function TCollection.Only(const Keys: array of TDbValue): TCollection;
begin
  Result := TCollection(NewLike);
  DoKeys(Result, Keys, False);
end;

function TCollection.Except_(const Keys: array of TDbValue): TCollection;
begin
  Result := TCollection(NewLike);
  DoKeys(Result, Keys, True);
end;

function TCollection.Fresh: TCollection;
begin
  Result := TCollection(NewLike);
  DoFresh(Result);
end;

function TCollection.GroupBy(const Col: string): TGroups;
begin
  Result := TGroups.Create;
  DoGroup(Result, Col, False);
end;

function TCollection.KeyBy(const Col: string): TKeyed;
begin
  Result := TKeyed.Create;
  DoGroup(Result, Col, True);
end;

function TCollection.Chunk(Size: Integer): TChunks;
var
  N: Integer;
begin
  Result := nil;
  if Size < 1 then raise EModel.Create('Chunk size must be greater than zero');
  N := 0;
  while N < Count do
  begin
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)] := Slice(N, Size);
    Inc(N, Size);
  end;
end;

function TCollection.Load(const Relation: string): TCollection;
begin
  DoLoad([Relation], nil, False);
  Result := Self;
end;

function TCollection.Load(const Relations: array of string): TCollection;
begin
  DoLoad(Relations, nil, False);
  Result := Self;
end;

function TCollection.Load(const Relation: string; Constraint: TModelQuery): TCollection;
begin
  DoLoad([Relation], Constraint, False);
  Result := Self;
end;

function TCollection.LoadMissing(const Relation: string): TCollection;
begin
  DoLoad([Relation], nil, True);
  Result := Self;
end;

function TCollection.LoadMissing(const Relations: array of string): TCollection;
begin
  DoLoad(Relations, nil, True);
  Result := Self;
end;

function TCollection.LoadCount(const Relation: string; Constraint: TModelQuery): TCollection;
begin
  DoLoadAggregate(Relation, '*', 'count', Constraint);
  Result := Self;
end;

function TCollection.LoadSum(const Relation, Col: string; Constraint: TModelQuery): TCollection;
begin
  DoLoadAggregate(Relation, Col, 'sum', Constraint);
  Result := Self;
end;

function TCollection.LoadAvg(const Relation, Col: string; Constraint: TModelQuery): TCollection;
begin
  DoLoadAggregate(Relation, Col, 'avg', Constraint);
  Result := Self;
end;

function TCollection.LoadMin(const Relation, Col: string; Constraint: TModelQuery): TCollection;
begin
  DoLoadAggregate(Relation, Col, 'min', Constraint);
  Result := Self;
end;

function TCollection.LoadMax(const Relation, Col: string; Constraint: TModelQuery): TCollection;
begin
  DoLoadAggregate(Relation, Col, 'max', Constraint);
  Result := Self;
end;

function TCollection.LoadExists(const Relation: string; Constraint: TModelQuery): TCollection;
begin
  DoLoadAggregate(Relation, '*', 'exists', Constraint);
  Result := Self;
end;

function TCollection.MakeHidden(const Names: array of string): TCollection;
begin
  DoVisibility(Names, 0);
  Result := Self;
end;

function TCollection.MakeVisible(const Names: array of string): TCollection;
begin
  DoVisibility(Names, 1);
  Result := Self;
end;

function TCollection.Append(const Names: array of string): TCollection;
begin
  DoVisibility(Names, 3);
  Result := Self;
end;

function TModel.Load(const Relation: string): T;
begin
  DoLoad([Relation], nil, False);
  Result := T(Pointer(Self));
end;

function TModel.Load(const Relations: array of string): T;
begin
  DoLoad(Relations, nil, False);
  Result := T(Pointer(Self));
end;

function TModel.Load(const Relation: string; Constraint: TModelQuery): T;
begin
  DoLoad([Relation], Constraint, False);
  Result := T(Pointer(Self));
end;

function TModel.LoadMissing(const Relation: string): T;
begin
  DoLoad([Relation], nil, True);
  Result := T(Pointer(Self));
end;

function TModel.LoadMissing(const Relations: array of string): T;
begin
  DoLoad(Relations, nil, True);
  Result := T(Pointer(Self));
end;

function TModel.LoadCount(const Relation: string; Constraint: TModelQuery): T;
begin
  DoLoadAggregate(Relation, '*', 'count', Constraint);
  Result := T(Pointer(Self));
end;

function TModel.LoadSum(const Relation, Col: string; Constraint: TModelQuery): T;
begin
  DoLoadAggregate(Relation, Col, 'sum', Constraint);
  Result := T(Pointer(Self));
end;

function TModel.LoadAvg(const Relation, Col: string; Constraint: TModelQuery): T;
begin
  DoLoadAggregate(Relation, Col, 'avg', Constraint);
  Result := T(Pointer(Self));
end;

function TModel.LoadMin(const Relation, Col: string; Constraint: TModelQuery): T;
begin
  DoLoadAggregate(Relation, Col, 'min', Constraint);
  Result := T(Pointer(Self));
end;

function TModel.LoadMax(const Relation, Col: string; Constraint: TModelQuery): T;
begin
  DoLoadAggregate(Relation, Col, 'max', Constraint);
  Result := T(Pointer(Self));
end;

function TModel.LoadExists(const Relation: string; Constraint: TModelQuery): T;
begin
  DoLoadAggregate(Relation, '*', 'exists', Constraint);
  Result := T(Pointer(Self));
end;

function TModel.MakeHidden(const Names: array of string): T;
begin
  DoVisibility(Names, 0);
  Result := T(Pointer(Self));
end;

function TModel.MakeVisible(const Names: array of string): T;
begin
  DoVisibility(Names, 1);
  Result := T(Pointer(Self));
end;

function TModel.Append(const Names: array of string): T;
begin
  DoVisibility(Names, 3);
  Result := T(Pointer(Self));
end;

function TPage.Items: TList;
begin
  Result := TList(ItemList);
end;

function TSimplePage.Items: TList;
begin
  Result := TList(ItemList);
end;

function TCursorPage.Items: TList;
begin
  Result := TList(ItemList);
end;

{ ---------- TLazy<T> ---------- }

constructor TLazyEnum.Create(AQuery: TModelQuery; AReader: TChunkReader);
begin
  FQuery := AQuery;
  FReader := AReader;
end;

destructor TLazyEnum.Destroy;
begin
  FReader.Free;
  inherited Destroy;
end;

function TLazyEnum.GetCurrent: T;
begin
  Result := T(FList[FIndex]);
end;

function TLazyEnum.MoveNext: Boolean;
begin
  Inc(FIndex);
  if (FList <> nil) and (FIndex < FList.Count) then Exit(True);
  FIndex := 0;
  Result := FQuery.ReadChunk(FReader, FList, nil);
end;

function TLazy.GetEnumerator: TEnum;
begin
  Result := TEnum.Create(Query, Query.EachReader(Size, Col, Desc, ById));
end;

{ ---------- TQuery<T> ---------- }

{$define QFN:=function}
{$define QCLS:=TQuery}
{$define QSELF:=TQuery}
{$define QNEW:=Self}
{$i clermont.fluent.inc}
{$i clermont.fluent.model.inc}

function TQuery.Scope(Proc: TScopeProc): TQuery;
begin
  if not Skipping then Proc(Self);
  Result := Self;
end;

function TQuery.Scope(Proc: TScopeArgsProc; const Args: array of TDbValue): TQuery;
begin
  if not Skipping then Proc(Self, Args);
  Result := Self;
end;

function TQuery.WherePivot(const Col: string; const V: TDbValue): TQuery;
begin
  DoWherePivot('AND', Col, '=', V);
  Result := Self;
end;

function TQuery.WherePivot(const Col, Op: string; const V: TDbValue): TQuery;
begin
  DoWherePivot('AND', Col, Op, V);
  Result := Self;
end;

function TQuery.OrWherePivot(const Col, Op: string; const V: TDbValue): TQuery;
begin
  DoWherePivot('OR', Col, Op, V);
  Result := Self;
end;

function TQuery.WherePivotIn(const Col: string; const V: array of TDbValue): TQuery;
begin
  DoWherePivotIn(Col, V, False);
  Result := Self;
end;

function TQuery.WherePivotNotIn(const Col: string; const V: array of TDbValue): TQuery;
begin
  DoWherePivotIn(Col, V, True);
  Result := Self;
end;

function TQuery.WherePivotNull(const Col: string): TQuery;
begin
  DoWherePivotNull(Col, False);
  Result := Self;
end;

function TQuery.WherePivotNotNull(const Col: string): TQuery;
begin
  DoWherePivotNull(Col, True);
  Result := Self;
end;

function TQuery.OrderByPivot(const Col: string; const Direction: string): TQuery;
begin
  DoOrderByPivot(Col, Direction);
  Result := Self;
end;

function TQuery.OrderByPivotDesc(const Col: string): TQuery;
begin
  DoOrderByPivot(Col, 'desc');
  Result := Self;
end;

function TQuery.WithPivotValue(const Col: string; const V: TDbValue): TQuery;
begin
  DoWithPivotValue(Col, V);
  Result := Self;
end;

function TQuery.Clone: TQuery;
begin
  Result := TQuery(CloneCore);
end;

function TQuery.Get: TList;
begin
  Result := TList.Create;
  FetchInto(Result);
end;

function TQuery.FirstWhere(const Col: string; const V: TDbValue): T;
begin
  Result := Clone.Where(Col, V).First;
end;

function TQuery.FindMany(const Keys: array of TDbValue): TList;
begin
  Result := Clone.WhereKey(Keys).Get;
end;

function TQuery.FindOrNew(const Key: TDbValue): T;
begin
  Result := T(FetchKey(Key, False));
  if Result = nil then Result := Make;
end;

function TQuery.Paginate(PerPage: Integer): TPageOf;
begin
  Result := Paginate(PerPage, CurrentPage);
end;

function TQuery.Paginate(PerPage: Integer; Page: Int64; const PageName: string): TPageOf;
var
  L: TList;
  Total: Int64;
begin
  if PerPage < 1 then PerPage := Info.DefaultPerPage;
  L := TList.Create;
  Page := MakePage(PerPage, Page, L, Total);
  Result := TPageOf.Create(L, Total, PerPage, Page, PageName);
end;

function TQuery.SimplePaginate(PerPage: Integer): TSimplePageOf;
begin
  Result := SimplePaginate(PerPage, CurrentPage);
end;

function TQuery.SimplePaginate(PerPage: Integer; Page: Int64; const PageName: string): TSimplePageOf;
var
  L: TList;
  More: Boolean;
begin
  if PerPage < 1 then PerPage := Info.DefaultPerPage;
  if Page < 1 then Page := 1;
  L := TList.Create;
  More := MakeSimple(PerPage, Page, L);
  Result := TSimplePageOf.Create(L, PerPage, Page, More, PageName);
end;

function TQuery.CursorPaginate(PerPage: Integer): TCursorPageOf;
begin
  Result := CursorPaginate(PerPage, CurrentCursor);
end;

function TQuery.CursorPaginate(PerPage: Integer; const Cursor: string; const CursorName: string): TCursorPageOf;
var
  L: TList;
  Prev, Next: string;
begin
  if PerPage < 1 then PerPage := Info.DefaultPerPage;
  L := TList.Create;
  MakeCursor(PerPage, Cursor, L, Prev, Next);
  Result := TCursorPageOf.Create(L, PerPage, Prev, Next, CursorName);
end;

function TQuery.First: T;
begin
  Result := T(FetchFirst(False));
end;

function TQuery.FirstOrFail: T;
begin
  Result := T(FetchFirst(True));
end;

function TQuery.Sole: T;
begin
  Result := T(FetchSole);
end;

function TQuery.Find(const Key: TDbValue): T;
begin
  Result := T(FetchKey(Key, False));
end;

function TQuery.FindOrFail(const Key: TDbValue): T;
begin
  Result := T(FetchKey(Key, True));
end;

procedure TQuery.Chunk(Size: Integer; Proc: TListProc);
var
  R: TChunkReader;
  L: TManagedList;
begin
  R := EachReader(Size, '', False, False);
  try
    while ReadChunk(R, L, TList) do Proc(TList(L));
  finally
    R.Free;
  end;
end;

procedure TQuery.ChunkById(Size: Integer; Proc: TListProc; const Col: string);
var
  R: TChunkReader;
  L: TManagedList;
begin
  R := EachReader(Size, Col, False, True);
  try
    while ReadChunk(R, L, TList) do Proc(TList(L));
  finally
    R.Free;
  end;
end;

procedure TQuery.Chunk(Size: Integer; Proc: TListMethod);
var
  R: TChunkReader;
  L: TManagedList;
begin
  R := EachReader(Size, '', False, False);
  try
    while ReadChunk(R, L, TList) do Proc(TList(L));
  finally
    R.Free;
  end;
end;

procedure TQuery.ChunkById(Size: Integer; Proc: TListMethod; const Col: string);
var
  R: TChunkReader;
  L: TManagedList;
begin
  R := EachReader(Size, Col, False, True);
  try
    while ReadChunk(R, L, TList) do Proc(TList(L));
  finally
    R.Free;
  end;
end;

procedure TQuery.Each(Proc: TItemProc; Size: Integer);
var
  M: T;
begin
  for M in Lazy(Size) do Proc(M);
end;

procedure TQuery.Each(Proc: TItemMethod; Size: Integer);
var
  M: T;
begin
  for M in Lazy(Size) do Proc(M);
end;

function TQuery.Lazy(Size: Integer): TLazyList;
begin
  Result := TLazyList.Create;
  Result.Query := Self;
  Result.Size := Size;
end;

function TQuery.LazyById(Size: Integer; const Col: string): TLazyList;
begin
  Result := Lazy(Size);
  Result.Col := Col;
  Result.ById := True;
end;

function TQuery.LazyByIdDesc(Size: Integer; const Col: string): TLazyList;
begin
  Result := LazyById(Size, Col);
  Result.Desc := True;
end;

function TQuery.Make: T;
begin
  Result := T(MakeModel([], False));
end;

function TQuery.Make(const Pairs: array of TDbValue): T;
begin
  Result := T(MakeModel(Pairs, False));
end;

function TQuery.Make(Data: TJson): T;
begin
  Result := T(MakeModel(JsonToPairs(Data), False));
end;

function TQuery.New(const Pairs: array of TDbValue): T;
begin
  Result := T(CreateModel(Pairs, False));
end;

function TQuery.New(Data: TJson): T;
begin
  Result := T(CreateModel(JsonToPairs(Data), False));
end;

function TQuery.New(const Pairs, PivotPairs: array of TDbValue): T;
begin
  Result := T(CreateWithPivot(Pairs, PivotPairs));
end;

function TQuery.ForceCreate(const Pairs: array of TDbValue): T;
begin
  Result := T(CreateModel(Pairs, True));
end;

function TQuery.FirstOrNew(const Attributes: array of TDbValue): T;
begin
  Result := T(FirstOr(Attributes, [], 0));
end;

function TQuery.FirstOrNew(const Attributes, Values: array of TDbValue): T;
begin
  Result := T(FirstOr(Attributes, Values, 0));
end;

function TQuery.FirstOrCreate(const Attributes: array of TDbValue): T;
begin
  Result := T(FirstOr(Attributes, [], 1));
end;

function TQuery.FirstOrCreate(const Attributes, Values: array of TDbValue): T;
begin
  Result := T(FirstOr(Attributes, Values, 1));
end;

function TQuery.CreateOrFirst(const Attributes: array of TDbValue): T;
begin
  Result := T(FirstOr(Attributes, [], 2));
end;

function TQuery.CreateOrFirst(const Attributes, Values: array of TDbValue): T;
begin
  Result := T(FirstOr(Attributes, Values, 2));
end;

function TQuery.UpdateOrCreate(const Attributes, Values: array of TDbValue): T;
begin
  Result := T(FirstOr(Attributes, Values, 3));
end;

function TQuery.NewQuietly(const Pairs: array of TDbValue): T;
begin
  Result := T(CreateQuietly(Pairs));
end;

function TQuery.NewMany(const Rows: array of TDbValues): TList;
var
  I: Integer;
begin
  Result := TList.Create;
  for I := 0 to High(Rows) do Result.Add(CreateModel(Rows[I], False));
end;

{ ---------- TModel<T> ---------- }

class function TModel.Query: TQ;
begin
  Result := TQ.CreateFor(TModelClass(Self));
end;

class function TModel.NewModelQuery: TQ;
begin
  Result := Query;
  Result.WithoutGlobalScopes_;
end;

{$define QFN:=class function}
{$define QCLS:=TModel}
{$define QSELF:=TModel.TQ}
{$define QNEW:=Query}
{$i clermont.fluent.inc}
{$i clermont.fluent.model.inc}

class function TModel.Scope(Proc: TQ.TScopeProc): TQ;
begin
  Result := Query.Scope(Proc);
end;

class function TModel.Scope(Proc: TQ.TScopeArgsProc; const Args: array of TDbValue): TQ;
begin
  Result := Query.Scope(Proc, Args);
end;

class function TModel.All: TList;
begin
  Result := Query.Get;
end;

class function TModel.Find(const Key: TDbValue): T;
begin
  Result := Query.Find(Key);
end;

class function TModel.FindOrFail(const Key: TDbValue): T;
begin
  Result := Query.FindOrFail(Key);
end;

class function TModel.FindMany(const Keys: array of TDbValue): TList;
begin
  Result := Query.FindMany(Keys);
end;

class function TModel.FindOrNew(const Key: TDbValue): T;
begin
  Result := Query.FindOrNew(Key);
end;

class function TModel.First: T;
begin
  Result := Query.First;
end;

class function TModel.FirstOrFail: T;
begin
  Result := Query.FirstOrFail;
end;

class function TModel.FirstWhere(const Col: string; const V: TDbValue): T;
begin
  Result := Query.FirstWhere(Col, V);
end;

class function TModel.Paginate(PerPage: Integer): TQ.TPageOf;
begin
  Result := Query.Paginate(PerPage);
end;

class function TModel.SimplePaginate(PerPage: Integer): TQ.TSimplePageOf;
begin
  Result := Query.SimplePaginate(PerPage);
end;

class function TModel.CursorPaginate(PerPage: Integer): TQ.TCursorPageOf;
begin
  Result := Query.CursorPaginate(PerPage);
end;

class function TModel.Lazy(Size: Integer): TQ.TLazyList;
begin
  Result := Query.Lazy(Size);
end;

class function TModel.Count: Int64;
begin
  Result := Query.Count;
end;

class function TModel.Sum(const Col: string): Double;
begin
  Result := Query.Sum(Col);
end;

class function TModel.Avg(const Col: string): Double;
begin
  Result := Query.Avg(Col);
end;

class function TModel.Max(const Col: string): TDbValue;
begin
  Result := Query.Max(Col);
end;

class function TModel.Min(const Col: string): TDbValue;
begin
  Result := Query.Min(Col);
end;

class function TModel.Value(const Col: string): TDbValue;
begin
  Result := Query.Value(Col);
end;

class function TModel.Pluck(const Col: string): TDbValues;
begin
  Result := Query.Pluck(Col);
end;

class function TModel.Pluck(const Col, Key: string): TJson;
begin
  Result := Query.Pluck(Col, Key);
end;

class function TModel.Make: T;
begin
  Result := Query.Make;
end;

class function TModel.Make(const Pairs: array of TDbValue): T;
begin
  Result := Query.Make(Pairs);
end;

class function TModel.Make(Data: TJson): T;
begin
  Result := Query.Make(Data);
end;

class function TModel.New(const Pairs: array of TDbValue): T;
begin
  Result := Query.New(Pairs);
end;

class function TModel.New(Data: TJson): T;
begin
  Result := Query.New(Data);
end;

class function TModel.ForceCreate(const Pairs: array of TDbValue): T;
begin
  Result := Query.ForceCreate(Pairs);
end;

class function TModel.FirstOrNew(const Attributes: array of TDbValue): T;
begin
  Result := Query.FirstOrNew(Attributes);
end;

class function TModel.FirstOrNew(const Attributes, Values: array of TDbValue): T;
begin
  Result := Query.FirstOrNew(Attributes, Values);
end;

class function TModel.FirstOrCreate(const Attributes: array of TDbValue): T;
begin
  Result := Query.FirstOrCreate(Attributes);
end;

class function TModel.FirstOrCreate(const Attributes, Values: array of TDbValue): T;
begin
  Result := Query.FirstOrCreate(Attributes, Values);
end;

class function TModel.CreateOrFirst(const Attributes: array of TDbValue): T;
begin
  Result := Query.CreateOrFirst(Attributes);
end;

class function TModel.CreateOrFirst(const Attributes, Values: array of TDbValue): T;
begin
  Result := Query.CreateOrFirst(Attributes, Values);
end;

class function TModel.UpdateOrCreate(const Attributes, Values: array of TDbValue): T;
begin
  Result := Query.UpdateOrCreate(Attributes, Values);
end;

class function TModel.Upsert(const Rows: array of TDbValues; const UniqueBy, Columns: array of string): Int64;
begin
  Result := Query.Upsert(Rows, UniqueBy, Columns);
end;

class function TModel.Upsert(const Rows: array of TDbValues; const UniqueBy: array of string): Int64;
begin
  Result := Query.Upsert(Rows, UniqueBy);
end;

class function TModel.Delete(const Ids: array of TDbValue): Int64;
begin
  Result := Query.DeleteKeys(Ids, False);
end;

class function TModel.ForceDelete(const Ids: array of TDbValue): Int64;
begin
  Result := Query.DeleteKeys(Ids, True);
end;

class procedure TModel.Chunk(Size: Integer; Proc: TQ.TListProc);
begin
  Query.Chunk(Size, Proc);
end;

class procedure TModel.Chunk(Size: Integer; Proc: TQ.TListMethod);
begin
  Query.Chunk(Size, Proc);
end;

class procedure TModel.Each(Proc: TQ.TItemProc; Size: Integer);
begin
  Query.Each(Proc, Size);
end;

class procedure TModel.Each(Proc: TQ.TItemMethod; Size: Integer);
begin
  Query.Each(Proc, Size);
end;

class procedure TModel.InsertMany(List: TList);
begin
  Query.InsertList(List);
end;

class procedure TModel.Truncate;
begin
  Query.Truncate;
end;

class procedure TModel.AddGlobalScope(M: TModelInfo; const Name: string; Proc: TQ.TScopeProc);
begin
  M.GlobalScope(Name, CodePointer(Proc));
end;

function TModel.Delete: Boolean;
begin
  Result := inherited Delete;
end;

function TModel.ForceDelete: Boolean;
begin
  Result := inherited ForceDelete;
end;

function TModel.Fresh: T;
begin
  Result := nil;
  if Exists then Result := T(UnguardedQuery.FetchKey(KeyValue, False));
end;

function TModel.Replicate: T;
begin
  Result := T(TModelClass(ClassType).Create);
  DoReplicate(TModelBase(Pointer(Result)), []);
end;

function TModel.Replicate(const Except_: array of string): T;
begin
  Result := T(TModelClass(ClassType).Create);
  DoReplicate(TModelBase(Pointer(Result)), Except_);
end;

function TModel.Fill(const Pairs: array of TDbValue): T;
begin
  DoFill(Pairs, False);
  Result := T(Pointer(Self));
end;

function TModel.Fill(Data: TJson): T;
begin
  DoFill(JsonToPairs(Data), False);
  Result := T(Pointer(Self));
end;

function TModel.ForceFill(const Pairs: array of TDbValue): T;
begin
  DoFill(Pairs, True);
  Result := T(Pointer(Self));
end;

function TModel.ForceFill(Data: TJson): T;
begin
  DoFill(JsonToPairs(Data), True);
  Result := T(Pointer(Self));
end;

function TModel.SetVisible(const Names: array of string): T;
begin
  DoVisibility(Names, 2);
  Result := T(Pointer(Self));
end;

{ ---------- TObserver<T> ---------- }

procedure TObserver.Retrieved(Model: T);
begin
end;

procedure TObserver.Creating(Model: T);
begin
end;

procedure TObserver.Created(Model: T);
begin
end;

procedure TObserver.Updating(Model: T);
begin
end;

procedure TObserver.Updated(Model: T);
begin
end;

procedure TObserver.Saving(Model: T);
begin
end;

procedure TObserver.Saved(Model: T);
begin
end;

procedure TObserver.Deleting(Model: T);
begin
end;

procedure TObserver.Deleted(Model: T);
begin
end;

procedure TObserver.Trashed(Model: T);
begin
end;

procedure TObserver.ForceDeleting(Model: T);
begin
end;

procedure TObserver.ForceDeleted(Model: T);
begin
end;

procedure TObserver.Restoring(Model: T);
begin
end;

procedure TObserver.Restored(Model: T);
begin
end;

procedure TObserver.Replicating(Model: T);
begin
end;

procedure TObserver.CancelEvent;
begin
  raise EModelCancelled.Create('Operation canceled by an observer');
end;

procedure TObserver.Handle(Event: TModelEvent; Model: TModelBase);
begin
  case Event of
    evRetrieved: Retrieved(T(Pointer(Model)));
    evCreating: Creating(T(Pointer(Model)));
    evCreated: Created(T(Pointer(Model)));
    evUpdating: Updating(T(Pointer(Model)));
    evUpdated: Updated(T(Pointer(Model)));
    evSaving: Saving(T(Pointer(Model)));
    evSaved: Saved(T(Pointer(Model)));
    evDeleting: Deleting(T(Pointer(Model)));
    evDeleted: Deleted(T(Pointer(Model)));
    evTrashed: Trashed(T(Pointer(Model)));
    evForceDeleting: ForceDeleting(T(Pointer(Model)));
    evForceDeleted: ForceDeleted(T(Pointer(Model)));
    evRestoring: Restoring(T(Pointer(Model)));
    evRestored: Restored(T(Pointer(Model)));
    evReplicating: Replicating(T(Pointer(Model)));
  end;
end;

procedure FreeAll;
var
  I: Integer;
  M: TModelInfo;
begin
  for I := 0 to High(Infos) do
    while Infos[I] <> nil do
    begin
      M := Infos[I];
      Infos[I] := M.FNext;
      M.Free;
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
