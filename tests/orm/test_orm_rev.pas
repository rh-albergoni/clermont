{ Model stress tests: types at their limits, odd relations, events, concurrency, memory and resources.
  Needs a MySQL server in the DB_* variables. DROPS and recreates the w_* tables. }
program test_orm_rev;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring,{$endif}
  Classes, SysUtils, Clermont.Scope, Clermont.Nullable, Clermont.Json, Clermont.Contracts, Clermont.Support, Clermont.Db.Driver, Clermont.Db.MySql, Clermont.Db, Clermont.Query,
  Clermont.Pagination, Clermont.Orm, Clermont.Resources, Clermont.Database;

type
  TOwner = class; TChild = class; TGrandchild = class; TTag = class; TNo = class; TSmallInvoice = class; TBigItem = class; TSorted = class;
  TCode = class; TUsage = class;

  TOwner = class(TModel<TOwner>)
  private
    FId, FQty: Int64; FName: string; FBalance: Currency; FWeight: Double; FBirth: TDate; FActive: Boolean; FLevel: Integer; FUpdatedAt, FDeletedAt: TDateTime;
    FSeen: TNullable<TDateTime>;
    FChildren: TCollection<TChild>; FTags: TCollection<TTag>; FLast: TChild; FInvoices: TCollection<TSmallInvoice>; FGrandchildren: TCollection<TGrandchild>;
  protected class procedure Configure(Model: TModelInfo); override;
  public
    property Seen: TNullable<TDateTime> read FSeen write FSeen;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Balance: Currency read FBalance write FBalance;
    property Weight: Double read FWeight write FWeight;
    property Birth: TDate read FBirth write FBirth;
    property Active: Boolean read FActive write FActive;
    property Level: Integer read FLevel write FLevel;
    property Qty: Int64 read FQty write FQty;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
    property DeletedAt: TDateTime read FDeletedAt write FDeletedAt;
    property Children: TCollection<TChild> read FChildren;
    property Tags: TCollection<TTag> read FTags;
    property Last: TChild read FLast;
    property Invoices: TCollection<TSmallInvoice> read FInvoices;
    property Grandchildren: TCollection<TGrandchild> read FGrandchildren;
  end;

  TChild = class(TModel<TChild>)
  private FId, FOwnerId: Int64; FName: string; FUpdatedAt, FDeletedAt: TDateTime; FOwner: TOwner; FGrandchildren: TCollection<TGrandchild>;
  protected class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property OwnerId: Int64 read FOwnerId write FOwnerId;
    property Name: string read FName write FName;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
    property DeletedAt: TDateTime read FDeletedAt write FDeletedAt;
    property Owner: TOwner read FOwner;
    property Grandchildren: TCollection<TGrandchild> read FGrandchildren;
  end;

  { touches the child, which touches the owner }
  TGrandchild = class(TModel<TGrandchild>)
  private FId, FChildId: Int64; FName: string; FChild: TChild;
  protected class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property ChildId: Int64 read FChildId write FChildId;
    property Name: string read FName write FName;
    property Child: TChild read FChild;
  end;

  TTag = class(TModel<TTag>)
  private FId: Int64; FName: string; FOwners: TCollection<TOwner>;
  protected class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Owners: TCollection<TOwner> read FOwners;
  end;

  { tree }
  TNo = class(TModel<TNo>)
  private FId, FParentId: Int64; FName: string; FParent: TNo; FChildren: TCollection<TNo>;
  protected class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property ParentId: Int64 read FParentId write FParentId;
    property Name: string read FName write FName;
    property Parent: TNo read FParent;
    property Children: TCollection<TNo> read FChildren;
  end;

  TSmallInvoice = class(TModel<TSmallInvoice>)
  private FId, FTargetId: Int64; FTargetType, FText: string; FTarget: TModelBase;
  protected class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property TargetType: string read FTargetType write FTargetType;
    property TargetId: Int64 read FTargetId write FTargetId;
    property Text: string read FText write FText;
    property Target: TModelBase read FTarget;
  end;

  { property read through a method, and the Retrieved event }
  TBigItem = class(TModel<TBigItem>)
  private FId: Int64; FName: string;
    function GetName: string;
  protected
    class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read GetName write FName;
  end;

  { global scope that sorts }
  TSorted = class(TModel<TSorted>)
  private FId, FOwnerId: Int64; FName: string;
  protected class procedure Configure(Model: TModelInfo); override;
  public class procedure ByName(AQuery: TQuery<TSorted>); static;
  published
    property Id: Int64 read FId write FId;
    property OwnerId: Int64 read FOwnerId write FOwnerId;
    property Name: string read FName write FName;
  end;

  { text key, case-insensitive in the database }
  TCode = class(TModel<TCode>)
  private FCod: string; FUses: TCollection<TUsage>; FSorted: TCollection<TSorted>;
  protected class procedure Configure(Model: TModelInfo); override;
  published
    property Cod: string read FCod write FCod;
    property UsesCount: TCollection<TUsage> read FUses;
  end;
  TUsage = class(TModel<TUsage>)
  private FId: Int64; FCodeCod: string;
  protected class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property CodeCod: string read FCodeCod write FCodeCod;
  end;

  { saves again inside the events }
  TPersistent = class;
  TPersistent = class(TModel<TPersistent>)
  private FId: Int64; FName: string;
  protected
    class procedure Configure(Model: TModelInfo); override;
    procedure Created; override;
    procedure Updated; override;
    procedure Saved; override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
  end;

  TChildResource = class(TResource<TChild>)
    function ToArray: TJson; override;
  end;
  TOwnerResource = class(TResource<TOwner>)
    function ToArray: TJson; override;
  end;

  TCounter = class(TObserver<TOwner>)
    procedure Updating(Owner: TOwner); override;
    procedure Updated(Owner: TOwner); override;
  end;

  TAction = procedure;
  TRobot = class(TThread)
    Mode, Number: Integer; Error: string; Ids: string;
    procedure Execute; override;
  end;

var
  Failures: Integer = 0;
  Queries: Integer = 0;
  Counting: Boolean = False;
  Last: string;
  EvBefore, EvAfter: Integer;
  Kickoff: Integer = 0;

procedure Ok(Condition: Boolean; const Name: string; const Extra: string = '');
begin
  if Condition then WriteLn('ok    ', Name)
  else begin WriteLn('FAILURE ', Name, '  ', Extra); Inc(Failures); end;
end;
procedure Run(Action: TAction; const Name: string);
begin
  try Action(); except on E: Exception do Ok(False, Name, E.ClassName + ': ' + E.Message); end;
end;
procedure Account(const QueryExecuted: TQueryExecuted); begin if Counting then begin Inc(Queries); Last := QueryExecuted.ToRawSql; end; end;

class procedure TOwner.Configure(Model: TModelInfo);
begin
  Model.Table('w_owners'); Model.Unguarded; Model.SoftDeletes; Model.Nullable<TDateTime>('Seen', TOwner(nil).FSeen);
  Model.BelongsToMany('Tags', TTag).Table('w_owner_tag').ForeignKey('owner_id').RelatedPivotKey('tag_id').WithPivot(['weight']);
  Model.HasOne('Last', TChild).LatestOfMany;
  Model.MorphMany('Invoices', TSmallInvoice, 'target');
  Model.HasManyThrough('Grandchildren', TGrandchild, TChild);
end;
class procedure TChild.Configure(Model: TModelInfo); begin Model.Table('w_children'); Model.Unguarded; Model.SoftDeletes; Model.Touches(['owner']); end;
class procedure TGrandchild.Configure(Model: TModelInfo); begin Model.Table('w_grandchildren'); Model.Unguarded; Model.Touches(['child']); end;
class procedure TTag.Configure(Model: TModelInfo); begin Model.Table('w_tags'); Model.Unguarded; Model.BelongsToMany('Owners', TOwner).Table('w_owner_tag').ForeignKey('tag_id').RelatedPivotKey('owner_id').WithPivot(['weight']); end;
class procedure TNo.Configure(Model: TModelInfo); begin Model.Table('w_nodes'); Model.Unguarded; Model.HasMany('Children', TNo).ForeignKey('parent_id'); end;
class procedure TSmallInvoice.Configure(Model: TModelInfo); begin Model.Table('w_invoices'); Model.Unguarded; Model.MorphTo('Target'); end;
class procedure TBigItem.Configure(Model: TModelInfo); begin Model.Table('w_tags'); Model.Unguarded; end;
function TBigItem.GetName: string; begin Result := UpperCase(FName); end;
class procedure TSorted.ByName(AQuery: TQuery<TSorted>); begin AQuery.OrderBy('name'); end;
class procedure TSorted.Configure(Model: TModelInfo); begin Model.Table('w_children'); Model.Unguarded; AddGlobalScope(Model, 'name', ByName); end;
class procedure TCode.Configure(Model: TModelInfo); begin Model.Table('w_codes'); Model.Unguarded; Model.PrimaryKey('Cod'); Model.HasMany('UsesCount', TUsage).ForeignKey('code_cod'); end;
class procedure TUsage.Configure(Model: TModelInfo); begin Model.Table('w_usages'); Model.Unguarded; end;
class procedure TPersistent.Configure(Model: TModelInfo); begin Model.Table('w_tags'); Model.Unguarded; end;
procedure TPersistent.Created; begin Name := Name + ' c'; Save; end;
procedure TPersistent.Updated; begin if Length(Name) < 12 then begin Name := Name + ' u'; Save; end; end;
procedure TPersistent.Saved; begin if IsDirty then Save; end;
procedure TCounter.Updating(Owner: TOwner); begin Inc(EvBefore); end;
procedure TCounter.Updated(Owner: TOwner); begin Inc(EvAfter); end;

function TChildResource.ToArray: TJson; begin Result := Obj(['id', Model.Id, 'owner', TOwnerResource.Make(WhenLoaded('owner')), 'grandchildren', WhenLoaded('grandchildren')]); end;
function TOwnerResource.ToArray: TJson;
begin
  Result := Obj(['id', Model.Id, 'children', TChildResource.Collection(WhenLoaded('children')), 'last', TChildResource.Make(WhenLoaded('last')),
    'children_count', WhenCounted('children'), 'media', WhenAggregated('children', 'id', 'avg'), 'weight', WhenPivotLoaded('w_owner_tag', 'weight')]);
end;

function Refuse(const Field: string; const Value: TDbValue): Boolean;
var Owner: TOwner;
begin
  Owner := TOwner.Create;
  Result := False;
  try Owner.Fill([Field, Value]); except on E: EHttp do Result := E.Status = 422; end;
end;

procedure Kinds;
var Owner: TOwner; Name: string; Json: TJson;
begin
  Ok(Refuse('weight', '1e999') and Refuse('weight', '1e99999') and Refuse('weight', 'nan') and Refuse('weight', 'inf') and Refuse('weight', '$FF') and Refuse('weight', ' 1') and not Refuse('weight', '-1.5e3'), 'real number: decimal format only, and it must fit');
  Ok(Refuse('balance', Int64(1000000000000000000)) and Refuse('balance', 1e30) and Refuse('balance', '99999999999999999999') and Refuse('balance', ''), 'money that does not fit: 422, no wraparound');
  Ok(Refuse('level', 3000000000) and Refuse('level', '2147483648') and Refuse('qty', '9223372036854775808') and Refuse('level', '0x10') and Refuse('level', 1.5), 'integer out of range');
  Ok(Refuse('birth', '2026-02-30') and Refuse('birth', '2026-13-01') and Refuse('seen', '2026-01-01 25:00') and Refuse('active', 'maybe'), 'impossible dates and booleans');
  Json := ParseJson('{"balance": 1e30, "weight": 1e400}');
  Name := '';
  try Owner := TOwner.Create; Owner.Fill(Json); except on E: EHttp do Name := IntToStr(E.Status); on E: Exception do Name := E.ClassName; end;
  Ok(Name = '422', 'JSON with a huge number', Name);

  Carbon.SetTimezone('America/Sao_Paulo');
  Owner := TOwner.Create; Owner.Fill(['birth', '2026-12-31T00:00:00.000Z']);
  Ok(FormatDateTime('yyyy-mm-dd', Owner.Birth) = '2026-12-31', 'plain date with Z: keeps the day as written', FormatDateTime('yyyy-mm-dd', Owner.Birth));
  Owner := TOwner.Create; Owner.Birth := EncodeDate(2026, 5, 6) + 0.75; Owner.Fill(['birth', Owner.Birth + 0]);
  Carbon.SetTimezone('America/New_York');
  Owner := TOwner.Create; Owner.Fill(['seen', '2026-03-08T04:00:00Z']);
  Ok(FormatDateTime('yyyy-mm-dd hh:nn', Owner.Seen.Value) = '2026-03-07 23:00', 'UTC near the start of daylight saving time', FormatDateTime('yyyy-mm-dd hh:nn', Owner.Seen.Value));
  Owner.Fill(['seen', '2026-07-01T12:00:00Z']);
  Ok(FormatDateTime('hh:nn', Owner.Seen.Value) = '08:00', 'UTC in the middle of summer', FormatDateTime('hh:nn', Owner.Seen.Value));
  Owner.Fill(['seen', '2026-11-01T06:30:00Z']);
  Ok(FormatDateTime('hh:nn', Owner.Seen.Value) = '01:30', 'UTC in the repeated hour', FormatDateTime('hh:nn', Owner.Seen.Value));
  Name := Owner.ToJson;
  Ok(Pos('"seen":"2026-11-01T0', Name) > 0, 'and comes back in UTC', Name);
  Carbon.SetTimezone('America/Sao_Paulo');

  { partial save, zero, empty, null and false }
  Owner := TOwner.New(['name', 'A', 'balance', 10.005, 'weight', 1.1, 'level', 3, 'active', True, 'seen', EncodeDate(2026, 1, 2)]);
  Owner := TOwner.Select(['id', 'name']).Find(Owner.Id);
  Owner.Name := 'B'; Owner.Save;
  Owner := TOwner.Find(Owner.Id);
  Ok((Owner.Balance = 10.005) and (Owner.Level = 3) and Owner.Active and (Abs(Owner.Weight - 1.1) < 1e-9) and (Owner.Name = 'B') and Owner.Seen.HasValue, 'Save after a partial Select does not clear the rest', Owner.ToJson);
  Owner.Name := ''; Owner.Level := 0; Owner.Active := False; Owner.Balance := 0; Owner.Weight := 0; Owner.Seen := nil; Owner.Save; Owner := TOwner.Find(Owner.Id);
  Ok((Owner.Name = '') and not Owner.IsNull('name') and (Owner.Level = 0) and not Owner.IsNull('level') and not Owner.Active and (Owner.Balance = 0) and Owner.Seen.IsNull, 'zero, empty, false and null saved');
  Owner.Fill(['name', DbNull, 'level', DbNull]); Owner.Save; Owner := TOwner.Find(Owner.Id);
  Ok(Owner.IsNull('name') and Owner.IsNull('level'), 'null through Fill');
  Owner.Fill(['level', 0, 'name', '']); Owner.Save; Owner := TOwner.Find(Owner.Id);
  Ok(not Owner.IsNull('level') and not Owner.IsNull('name'), 'from null to zero and empty');

  { strings }
  Name := 'aç '#$F0#$9F#$98#$80' "\/'#9#10#0' finish';
  Owner.Name := Name; Owner.Save; Owner := TOwner.Find(Owner.Id);
  Ok(Owner.Name = Name, 'emoji, control and zero characters in text');
  Ok(ParseJson(Owner.ToJson).Get('name').AsString = Name, 'and in JSON');
  Owner.Name := 'x'#$FF#$FE;
  try Owner.Save; Name := 'saved'; except on E: EDb do Name := 'error'; end;
  Owner := TOwner.Find(Owner.Id);
  Ok((Name = 'error') and (Copy(Owner.Name, 1, 1) = 'a'), 'invalid bytes: database error, row left intact', Name);
end;

procedure Increment;
var Owner: TOwner; Before: TDateTime;
begin
  Owner := TOwner.New(['name', 'Inc', 'qty', 1, 'balance', 1]);
  Db.Table('w_owners').Where('id', Owner.Id).Update(['updated_at', '2020-01-01 00:00:00']); Owner.Refresh;
  Owner.Name := 'Changed';
  EvBefore := 0; EvAfter := 0;
  Owner.Increment('qty', 2);
  Ok(Owner.IsDirty('name') and not Owner.IsDirty('qty') and (Owner.Qty = 3), 'Increment keeps the other changes');
  Owner.Save; Before := Owner.UpdatedAt; Owner.Refresh;
  Ok((Owner.Name = 'Changed') and (Owner.Qty = 3), 'and the next Save writes them', Owner.ToJson);
  Ok((EvBefore = 2) and (EvAfter = 2), 'Increment fires updating and updated', Format('%d %d', [EvBefore, EvAfter]));
  Db.Table('w_owners').Where('id', Owner.Id).Update(['updated_at', '2020-01-01 00:00:00']); Owner.Refresh;
  Owner.Increment('qty', 1, ['name', 'Together']);
  Before := Owner.UpdatedAt;
  Ok((Owner.Name = 'Together') and Owner.IsClean and (Before > EncodeDate(2025, 1, 1)), 'Increment with extras also sets updated_at', Owner.ToJson);
  Owner.Decrement('balance', 0.25); Owner.Refresh;
  Ok(Owner.Balance = 0.75, 'Decrement on money');
end;

procedure Relations;
var Owner: TOwner; Child: TChild; Owners: TCollection<TOwner>; Negated: TNo; LN: TCollection<TNo>; Codes: TCollection<TCode>; Message: string; SmallInvoice: TSmallInvoice; Items: TCollection<TSorted>; Query: TQuery<TSorted>; Tag: TTag; I: Integer; Invoices: TCollection<TSmallInvoice>;
begin
  TChild.Query.AllRows.ForceDelete; TOwner.Query.AllRows.ForceDelete;
  Owner := TOwner.New(['name', 'P']);
  for I := 1 to 4 do TChild.New(['owner_id', Owner.Id, 'name', Chr(70 - I)]);
  TChild.New(['owner_id', DbNull, 'name', 'orphan']);
  TChild.New(['owner_id', 987654, 'name', 'lost']);
  TOwner.New(['name', 'Empty']);

  { soft delete everywhere }
  Child := TChild.Where('name', 'B').First; Child.Delete;
  Owners := TOwner.Include('children').Include('last').WithCount('children').WithExists('children').WithAvg('children', 'id').OrderBy('id').Get;
  Ok((Owners[0].Children.Count = 3) and (Owners[0].GetAttribute('children_count').AsInt = 3) and (Owners[0].Last.Name = 'C') and (Owners[1].Children.Count = 0) and (Owners[1].Last = nil), 'soft delete in Include, count and LatestOfMany', Owners.ToJson);
  Ok((TOwner.Has('children', '=', 3).Count = 1) and (TOwner.Has('children', '>=', 4).Count = 0) and (TOwner.WhereHas('children', TChild.WithTrashed, '>=', 4).Count = 1) and (TOwner.DoesntHave('children').Count = 1), 'and in Has');
  TGrandchild.New(['child_id', Child.Id, 'name', 'grandchild of a deleted row']);
  TGrandchild.New(['child_id', Owners[0].Children[0].Id, 'name', 'n1']);
  Owners := TOwner.Include('grandchildren').Include('children.grandchildren').WithCount('grandchildren').OrderBy('id').Get;
  Ok((Owners[0].Grandchildren.Count = 1) and (Owners[0].GetAttribute('grandchildren_count').AsInt = 1), 'through ignores a deleted intermediate', Owners.ToJson);
  Owner.Delete;
  Child := TChild.Include('owner').Where('name', 'C').First;
  Ok(Child.RelationLoaded('owner') and (Child.Owner = nil) and (TChild.Has('owner').Count = 0) and (TChild.Include('owner', TOwner.WithTrashed).Where('name', 'C').First.Owner <> nil), 'deleted owner');
  Owner.Restore;
  Ok(TChild.Include('owner').Get.Count = 5, 'null keys and keys without an owner do no harm');

  { tree }
  Negated := TNo.New(['name', 'root']); Negated := TNo.New(['name', 'a', 'parent_id', Negated.Id]); Negated := TNo.New(['name', 'b', 'parent_id', Negated.Id]); TNo.New(['name', 'c', 'parent_id', Negated.Id]);
  LN := TNo.WhereNull('parent_id').Include('children.children.children').WithCount('children').Get;
  Ok((LN.Count = 1) and (LN[0].Children[0].Children[0].Children[0].Name = 'c') and (LN[0].GetAttribute('children_count').AsInt = 1), 'nested self-referencing');
  Ok((TNo.WhereHas('children.children', TNo.Where('name', 'c')).Count = 1) and (TNo.WhereHas('parent.parent.parent').First.Name = 'c') and (TNo.DoesntHave('children').First.Name = 'c') and
     (TNo.WhereHas('parent', TNo.WhereHas('parent', TNo.Where('name', 'root'))).First.Name = 'b'), 'nested has on the same table');

  { polymorphic }
  TSmallInvoice.New(['target_type', 'owner', 'target_id', Owner.Id, 'text', 'd']); TSmallInvoice.New(['target_type', 'child', 'target_id', Child.Id, 'text', 'f']);
  TSmallInvoice.New(['target_type', 'owner', 'target_id', 5555, 'text', 'vanished']); TSmallInvoice.New(['text', 'release']);
  Invoices := TSmallInvoice.Include('target').OrderBy('id').Get;
  Ok((Invoices[0].Target is TOwner) and (Invoices[1].Target is TChild) and (Invoices[2].Target = nil) and (Invoices[3].Target = nil), 'MorphTo with mixed types, deleted target and null');
  SmallInvoice := TSmallInvoice.New(['target_type', 'martian', 'target_id', 1, 'text', 'x']);
  Message := '';
  try TSmallInvoice.Include('target').Get; except on E: EModel do Message := E.Message; end;
  Ok(Pos('martian', Message) > 0, 'unknown type: the error gives its name', Message);
  SmallInvoice.Delete;
  Ok((TSmallInvoice.WhereHasMorph('target', [TOwner, TChild]).Count = 2) and (TOwner.Include('invoices').Find(Owner.Id).Invoices.Count = 1), 'polymorphic has');

  { children with the key written in different ways: the database finds them all, the map must not hang }
  TCode.New(['cod', 'abcdefg']);
  Db.Statement('insert into w_usages (code_cod) values (''abcdefg''), (''ABCDEFG''), (''Abcdefg''), (''aBcdefg''), (''abCdefg''), (''abcDefg''), (''abcdEfg''), (''abcdeFg''), (''abcdefG''),' +
    '(''ABcdefg''), (''ABCdefg''), (''ABCDefg''), (''ABCDEfg''), (''ABCDEFg''), (''aBCdefg''), (''aBCDefg''), (''aBCDEfg''), (''aBCDEFg''), (''aBCDEFG''), (''abCDefg'')');
  Codes := TCode.Include('uses_count').Get;
  Ok(Codes[0].UsesCount.Count >= 1, 'text key in mixed case does not hang', IntToStr(Codes[0].UsesCount.Count));

  { global scope with an order }
  Items := TSorted.Where('owner_id', Owner.Id).Get;
  Message := Items.Implode('name', '');
  Query := TSorted.Where('owner_id', Owner.Id);
  Ok((Message = 'BCDE') and (Query.Paginate(10).Items.Implode('name', '') = 'BCDE') and (Query.SimplePaginate(10).Items.Implode('name', '') = 'BCDE') and (Query.CursorPaginate(10).Items.Implode('name', '') = 'BCDE'),
    'the global scope order applies to pages', Message + ' ' + Query.Paginate(10).Items.Implode('name', ''));

  { FirstOrCreate through many-to-many }
  Tag := TTag.New(['name', 'pre']);
  Tag := Owner.Related<TTag>('tags').FirstOrCreate(['name', 'pre']);
  Ok((TTag.Where('name', 'pre').Count = 1) and not Tag.WasRecentlyCreated and (Owner.Related<TTag>('tags').Count = 1), 'FirstOrCreate on the relation reuses the existing record', IntToStr(TTag.Where('name', 'pre').Count));
  Tag := Owner.Related<TTag>('tags').UpdateOrCreate(['name', 'pre'], ['name', 'pre2']);
  Ok((Tag.Name = 'pre2') and (Owner.Related<TTag>('tags').Count = 1), 'UpdateOrCreate on the relation');
  Tag := Owner.Related<TTag>('tags').FirstOrCreate(['name', 'fresh']);
  Ok(Tag.WasRecentlyCreated and (Owner.Related<TTag>('tags').Count = 2), 'and creates and attaches when missing');
  Tag := TTag.New(['name', 'release']);
  Tag := Owner.Related<TTag>('tags').FirstOrNew(['name', 'release']);
  Ok(Tag.Exists, 'FirstOrNew finds a record not attached yet');
  Message := '';
  try TOwner.Query.UpdateExistingPivot(1, ['weight', 1]); except on E: EModel do Message := 'ok'; on E: Exception do Message := E.ClassName; end;
  Ok(Message = 'ok', 'UpdateExistingPivot outside a relation: clear error', Message);
  Message := '';
  try Owner.Related<TTag>('tags').Sync(ParseJson('[[1],{"a":2},null]')); except on E: EHttp do Message := IntToStr(E.Status); on E: Exception do Message := E.ClassName + E.Message; end;
  Ok(Message = '422', 'Sync with ids that are not ids: 422', Message);
end;

procedure TouchCount;
var Owner: TOwner; Child: TChild; Grandchild: TGrandchild;
const Old = '2020-01-01 00:00:00';
begin
  Owner := TOwner.New(['name', 'grandparent']); Child := TChild.New(['owner_id', Owner.Id, 'name', 'parent']); Grandchild := TGrandchild.New(['child_id', Child.Id, 'name', 'grandchild']);
  Db.Table('w_owners').AllRows.Update(['updated_at', Old]); Db.Table('w_children').AllRows.Update(['updated_at', Old]);
  Grandchild := TGrandchild.Find(Grandchild.Id); Grandchild.Save;
  Child.Refresh; Owner.Refresh;
  Ok((Child.UpdatedAt < EncodeDate(2021, 1, 1)) and (Owner.UpdatedAt < EncodeDate(2021, 1, 1)), 'Save without changes does not touch the owner');
  Grandchild.Name := 'other'; Grandchild.Save;
  Child.Refresh; Owner.Refresh;
  Ok((Child.UpdatedAt > EncodeDate(2021, 1, 1)) and (Owner.UpdatedAt > EncodeDate(2021, 1, 1)), 'Touches goes up to the owner of the owner', DateTimeToStr(Child.UpdatedAt) + ' ' + DateTimeToStr(Owner.UpdatedAt));
end;

procedure Events;
var Event: TPersistent; Owner: TOwner;
begin
  Event := TPersistent.New(['name', 'ev']);
  Ok(TTag.Find(Event.Id).Name = Event.Name, 'events that save again', Event.Name + ' / ' + TTag.Find(Event.Id).Name);
  Event.Name := 'finish'; Event.Save;
  Ok(TTag.Find(Event.Id).Name = Event.Name, 'on update too', Event.Name);
  Owner := TOwner.New(['name', 'r']);
  Owner.Name := 'r2'; Owner.Save;
  Ok(Owner.WasRecentlyCreated and (Owner.ResponseStatus = 201), 'WasRecentlyCreated survives another Save');
  Db.Table('w_owners').Where('id', Owner.Id).Delete;
  try Owner.Refresh; except on E: EModelNotFound do ; end;
  Ok(Owner.Exists, 'Refresh that finds nothing does not make the object new');
end;

procedure Text;
var Left, Right: string;
begin
  TTag.New(['name', 'min']);
  Left := TBigItem.Where('name', 'min').ToJson; Right := TBigItem.Where('name', 'min').Get.ToJson;
  Ok(Left = Right, 'ToJson on the query matches the collection with a getter', Left + ' x ' + Right);
  Left := TOwner.WithCount('children').WithExists('tags').WithSum('children', 'id').OrderBy('id').ToJson; Right := TOwner.WithCount('children').WithExists('tags').WithSum('children', 'id').OrderBy('id').Get.ToJson;
  Ok(Left = Right, 'and with aggregates', Left + ' x ' + Right);
end;

procedure Resources;
var Text: string; Owner: TOwner;
begin
  Owner := TOwner.Has('children').First;
  Text := TOwnerResource.Make(Owner).ToJson;
  Ok(Text = Format('{"data":{"id":%d}}', [Owner.Id]), 'resource with nothing loaded: the keys are gone', Text);
  Text := TOwnerResource.Make(TOwner.Include('last').Include('children.owner').WithCount('children').WithAvg('children', 'id').Find(Owner.Id)).ToJson;
  Ok(Pos('"children":[{"id":', Text) > 0, 'nested back', Text);
  Text := TOwnerResource.Make(TOwner.Include('last').Where('name', 'Empty').First).ToJson;
  Ok(Pos('"last":null', Text) > 0, 'loaded empty relation: null', Text);
  Text := TChildResource.Collection(TChild.Where('id', -1).Paginate(5)).ToJson;
  Ok(Pos('{"data":[],"links":', Text) = 1, 'empty page', Text);
  Db.Table('w_owner_tag').AllRows.Update(['weight', '1234.567891']);
  Text := TOwnerResource.Collection(TTag.Has('owners').Include('owners').First.Owners).ToJson;
  Ok(Pos('"weight":1234.567891', Text) > 0, 'decimal with more than 4 places keeps its digits', Text);
end;

procedure TRobot.Execute;
var I: Integer; Tag: TTag; Owner: TOwner; SyncResult: TSyncResult;
begin
  InterlockedIncrement(Kickoff);
  while Kickoff < 8 do ThreadSwitch;
  for I := 1 to Number do
    try
      BeginScope;
      try
        case Mode of
          0: begin Tag := TTag.FirstOrCreate(['name', 'race' + IntToStr(I)]); Ids := Ids + IntToStr(Tag.Id) + ','; end;
          1: begin Tag := TTag.UpdateOrCreate(['name', 'uoc' + IntToStr(I)], ['name', 'uoc' + IntToStr(I)]); Ids := Ids + IntToStr(Tag.Id) + ','; end;
          2: begin Owner := TOwner.OrderBy('id').First; SyncResult := Owner.Related<TTag>('tags').Sync([1 + I mod 3, 1 + (I + 1) mod 3]); end;
          4: if TOwner.WhereHas('children.grandchildren.child').WhereHas('tags').WhereDoesntHave('invoices').Include('last').Get.Count + TNo.WhereHas('parent').Count + TCode.Has('uses_count').Count <> 0 then Error := 'count';
          3: begin Owner := TOwner.OrderBy('id').First; SyncResult := Owner.Related<TTag>('tags').Toggle([1]); end;
        end;
      finally
        EndScope;
      end;
    except
      on E: EDbDuplicate do if Mode < 2 then Error := E.Message; { concurrent Sync: the unique key on the pivot decides }
      on E: EDbDeadlock do if Mode < 2 then Error := E.Message;
      on E: Exception do Error := E.ClassName + ': ' + E.Message;
    end;
  ReleaseThreadScope;
end;

procedure Races(First, Last: Integer);
var Robots: array[0..7] of TRobot; Mode, I: Integer; Errors: string; Equal: Boolean;
begin
  for Mode := First to Last do
  begin
    Kickoff := 0;
    for I := 0 to 7 do begin Robots[I] := TRobot.Create(True); Robots[I].Mode := Mode; Robots[I].Number := 25; Robots[I].Start; end;
    Errors := ''; Equal := True;
    for I := 0 to 7 do begin Robots[I].WaitFor; if Robots[I].Error <> '' then Errors := Robots[I].Error; Equal := Equal and (Robots[I].Ids = Robots[0].Ids); end;
    for I := 0 to 7 do Robots[I].Free;
    case Mode of
      0: Ok((Errors = '') and Equal and (TTag.WhereLike('name', 'race%').Count = 25), 'FirstOrCreate race', Errors);
      1: Ok((Errors = '') and Equal and (TTag.WhereLike('name', 'uoc%').Count = 25), 'UpdateOrCreate race', Errors);
      2: Ok((Errors = '') and (Db.Table('w_owner_tag').Select(['owner_id', 'tag_id']).GroupBy(['owner_id', 'tag_id']).HavingRaw('count(*) > ?', [1]).Count = 0), 'Sync race without duplicate rows', Errors);
      3: Ok(Errors = '', 'Toggle race', Errors);
      4: Ok(Errors = '', 'eight threads building the same metadata for the first time', Errors);
    end;
  end;
end;

procedure Memory;
var Lines: array of TDbValues; I, Count, K: Integer; Child: TChild; Left, Right, Peak: PtrUInt; Id: Int64;
begin
  Id := TOwner.First.Id;
  SetLength(Lines, 5000);
  for I := 0 to High(Lines) do Lines[I] := DbParams(['owner_id', Id, 'name', 'n' + IntToStr(I)]);
  for I := 1 to 4 do Db.Table('w_children').Insert(Lines);
  Lines := nil; Peak := 0; Left := 0; Count := 0;
  for K := 1 to 2 do
  begin
    Count := 0;
    for Child in TChild.Include('owner').Lazy(500) do
    begin
      Inc(Count);
      if (Count = 3000) and (K = 1) then Left := GetFPCHeapStatus.CurrHeapUsed;
      if Count mod 500 = 0 then begin Right := GetFPCHeapStatus.CurrHeapUsed; if Right > Peak then Peak := Right; end;
    end;
  end;
  Ok((Count >= 20000) and (Peak < Left + 300000), 'Lazy over 20 thousand models with steady memory', Format('%d rows, %d -> %d', [Count, Left, Peak]));
end;

procedure Collections;
var Children: TCollection<TChild>; Started: QWord; CurrentChildren: TCollection<TChild>.TKeyed;
begin
  Children := TChild.Limit(6000).Get;
  Started := GetTickCount64;
  CurrentChildren := Children.KeyBy('id');
  Ok((CurrentChildren.Count = Children.Count) and (CurrentChildren[Children[5].Id] = Children[5]) and (Children.Merge(Children).Count = Children.Count) and (Children.Diff(Children).Count = 0) and (Children.Intersect(Children).Count = Children.Count), 'KeyBy, Merge, Diff and Intersect');
  Started := GetTickCount64 - Started;
  Ok(Started < 1500, 'and fast with 6 thousand', IntToStr(Started) + ' ms');
end;

type
  TAfter = class(TObserver<TTag>)
    function AfterCommit: Boolean; override;
    procedure Created(Tag: TTag); override;
    procedure Updated(Tag: TTag); override;
  end;
var
  Notices: string;
function TAfter.AfterCommit: Boolean; begin Result := True; end;
procedure TAfter.Created(Tag: TTag); begin Notices := Notices + 'c:' + Tag.Name + ' '; end;
procedure TAfter.Updated(Tag: TTag); begin Notices := Notices + 'u:' + Tag.Name + ' '; end;

procedure CreateAndCrash; begin TTag.New(['name', 'drops']); raise Exception.Create('x'); end;
procedure CreateTwo;
begin
  TTag.New(['name', 'stays']);
  try Db.Transaction(CreateAndCrash); except end;
end;
procedure ChangeInBatches;
var Tag: TTag;
begin
  for Tag in TTag.WhereLike('name', 'batch%').Lazy(1) do begin Tag.Name := Tag.Name + '!'; Tag.Save; end;
end;

procedure More;
var Query: TQuery<TOwner>; Owners: TCollection<TOwner>; Children: TCollection<TChild>; Builder: TQuery<TChild>; Owner: TOwner; I: Integer; Sql, Cur: string; Lines: array of TDbValues; Sub: TQuery<TOwner>.TPageOf; Tag: TTag; Pg: TQuery<TTag>.TCursorPageOf; Count: Integer;
begin
  TChild.Query.AllRows.ForceDelete; TOwner.Query.AllRows.ForceDelete; Db.Table('w_owner_tag').AllRows.Delete; TTag.Query.AllRows.Delete;
  { more parents than fit in one query }
  SetLength(Lines, 2500);
  for I := 0 to 2499 do Lines[I] := DbParams(['id', I + 1, 'name', 'd' + IntToStr(I mod 7)]);
  Db.Table('w_owners').Insert(Lines);
  SetLength(Lines, 5000);
  for I := 0 to 4999 do Lines[I] := DbParams(['owner_id', I div 2 + 1, 'name', Chr(66 - I mod 2)]);
  Db.Table('w_children').Insert(Lines);
  Owners := TOwner.Include('children').Get;
  Count := 0; for I := 0 to Owners.Count - 1 do if (Owners[I].Children.Count = 2) and (Owners[I].Children[0].OwnerId = Owners[I].Id) then Inc(Count);
  Ok(Count = 2500, 'Include with more parents than one batch of keys', IntToStr(Count));
  Owners := TOwner.Include('children', TChild.OrderBy('name').Limit(1)).Get;
  Count := 0; for I := 0 to Owners.Count - 1 do if (Owners[I].Children.Count = 1) and (Owners[I].Children[0].Name = 'A') then Inc(Count);
  Ok(Count = 2500, 'and with a limit per parent', IntToStr(Count));

  { the same query used several times }
  Builder := TChild.Where('name', 'A').OrWhere('name', 'Z');
  Query := TOwner.WhereHas('children', Builder).Where('id', '<=', 10);
  Sql := Query.ToSql;
  Ok((Query.Count = 10) and Query.Exists and (Query.Get.Count = 10) and (Query.Paginate(3, 2).Total = 10) and (Query.First.Id = 1) and (Query.Find(3).Id = 3) and (Query.Find(11) = nil) and (Query.Pluck('id')[9].AsInt = 10) and (Query.ToSql = Sql), 'a reused query does not change');
  Ok((Builder.Count = 2500) and (TOwner.Include('children', Builder).Find(1).Children.Count = 1) and (Builder.Count = 2500), 'nor does the constraint', IntToStr(Builder.Count));
  Ok(TOwner.WhereHas('children', TChild.Where('name', 'A').OrWhere('name', 'B')).Where('id', 1).OrWhere('id', 2).Count = 2, 'a loose or in the constraint gets parentheses');

  { pages with aggregates and groups }
  Sub := TOwner.WithCount('children').Having('children_count', '>', 1).OrderByDesc('children_count').OrderBy('id').Paginate(10, 2);
  Ok((Sub.Total = 2500) and (Sub.Items[0].Id = 11), 'Paginate with WithCount and Having', IntToStr(Sub.Total));
  Ok((TOwner.Select(['name']).Distinct.Paginate(5, 2).Total = 7) and (TOwner.Select(['name']).Distinct.Paginate(5, 2).Count = 2), 'Paginate with Distinct');
  Ok(TOwner.WithCount('children').Pluck('children_count')[0].AsInt = 2, 'Pluck of an aggregate');
  Children := TChild.Where('id', '>', 0).Union(TChild.Where('id', '<', 0)).OrderByDesc('id').Limit(2).Get;
  Ok((Children.Count = 2) and (Children[0].Id > Children[1].Id), 'Union on models');

  { ChunkById deleting what it filters on }
  Count := 0;
  for Owner in TOwner.Where('name', 'd3').LazyById(50) do begin Owner.Delete; Inc(Count); end;
  Ok((Count = 357) and (TOwner.Where('name', 'd3').Count = 0) and (TOwner.OnlyTrashed.Count = 357), 'LazyById deleting while iterating', IntToStr(Count));

  { cursor through the pivot table }
  Owner := TOwner.First;
  TCode.New(['cod', 'xyz']);
  Ok((TCode.ResolveRouteBinding(#$FF#$FE, '') = nil) and (TOwner.ResolveRouteBinding('1 or 1=1', '') = nil) and
     (TOwner.ResolveRouteBinding('$1', '') = nil) and (TOwner.ResolveRouteBinding('99999999999999999999', '') = nil) and (TOwner.ResolveRouteBinding('1', '') <> nil), 'odd key in the route: not found');
  for I := 1 to 7 do begin Tag := TTag.New(['name', 't' + IntToStr(I)]); Owner.Related<TTag>('tags').Attach(Tag.Id, ['weight', (I mod 3) / 10]); end;
  Sql := ''; Cur := ''; Count := 0;
  repeat
    Pg := Owner.Related<TTag>('tags').OrderByPivot('weight').OrderBy('id').CursorPaginate(2, Cur);
    Sql := Sql + Pg.Items.Implode('name', ' ') + ' '; Cur := Pg.NextCursor; Inc(Count);
  until (Cur = '') or (Count > 9);
  Ok(Trim(Sql) = 't3 t6 t1 t4 t7 t2 t5', 'cursor by a pivot column', Sql);

  { events after commit }
  TTag.Observe(TAfter);
  Notices := ''; Db.Transaction(CreateTwo);
  Ok(Notices = 'c:stays ', 'event after commit; the one from the rolled back inner transaction is dropped', Notices);
  TTag.New(['name', 'batch1']); TTag.New(['name', 'batch2']); Notices := '';
  Db.Transaction(ChangeInBatches);
  Ok(Notices = 'u:batch1! u:batch2! ', 'AfterCommit with models from a batch already freed', Notices);
end;

procedure OutOfScope;
var Owner: TOwner; Text: string;
begin
  Text := '';
  BeginScope; Owner := TOwner.First; EndScope;
  {$ifdef CLERMONT_DEBUG}
  try Text := Owner.Name + Owner.ToJson; Text := 'passed'; except on E: Exception do Text := 'error'; end;
  Ok(Text = 'error', 'model used after its scope fails right away in debug', Text);
  {$endif}
end;

procedure Prepare;
var Item: string;
begin
  for Item in TStringArray(string('w_owners,w_children,w_grandchildren,w_tags,w_owner_tag,w_nodes,w_invoices,w_codes,w_usages').Split([','])) do Db.Statement('drop table if exists ' + Item);
  Db.Statement('create table w_owners (id bigint primary key auto_increment, name varchar(100) character set utf8mb4, balance decimal(14,4), weight double, birth date, active tinyint(1), level int, qty bigint, seen datetime, updated_at datetime, deleted_at datetime)');
  Db.Statement('create table w_children (id bigint primary key auto_increment, owner_id bigint, name varchar(50), updated_at datetime, deleted_at datetime, index (owner_id))');
  Db.Statement('create table w_grandchildren (id bigint primary key auto_increment, child_id bigint, name varchar(50))');
  Db.Statement('create table w_tags (id bigint primary key auto_increment, name varchar(50) unique)');
  Db.Statement('create table w_owner_tag (owner_id bigint, tag_id bigint, weight decimal(10,6), primary key (owner_id, tag_id))');
  Db.Statement('create table w_nodes (id bigint primary key auto_increment, parent_id bigint, name varchar(50))');
  Db.Statement('create table w_invoices (id bigint primary key auto_increment, target_type varchar(30), target_id bigint, text varchar(50))');
  Db.Statement('create table w_codes (cod varchar(20) primary key)');
  Db.Statement('create table w_usages (id bigint primary key auto_increment, code_cod varchar(20))');
end;

begin
  BeginScope;
  try
    Db.ConfigureFromEnv;
    Db.Listen(Account);
    MorphMap('owner', TOwner); MorphMap('child', TChild);
    Prepare;
    TOwner.Observe(TCounter);
    Races(4, 4);
    Run(Kinds, 'kinds');
    Run(Increment, 'increment');
    Run(Relations, 'relations');
    Run(TouchCount, 'touchCount');
    Run(Events, 'events');
    Run(Text, 'text');
    Run(Resources, 'resources');
    Races(0, 3);
    Run(Memory, 'memory');
    Run(Collections, 'collections');
    Run(More, 'more');
    Run(OutOfScope, 'outside the scope');
  finally
    EndScope;
  end;
  WriteLn(Failures, ' failure(s)');
  if Failures > 0 then Halt(1);
end.
