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
  protected class procedure Configure(M: TModelInfo); override;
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
  protected class procedure Configure(M: TModelInfo); override;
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
  protected class procedure Configure(M: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property ChildId: Int64 read FChildId write FChildId;
    property Name: string read FName write FName;
    property Child: TChild read FChild;
  end;

  TTag = class(TModel<TTag>)
  private FId: Int64; FName: string; FOwners: TCollection<TOwner>;
  protected class procedure Configure(M: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Owners: TCollection<TOwner> read FOwners;
  end;

  { tree }
  TNo = class(TModel<TNo>)
  private FId, FParentId: Int64; FName: string; FParent: TNo; FChildren: TCollection<TNo>;
  protected class procedure Configure(M: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property ParentId: Int64 read FParentId write FParentId;
    property Name: string read FName write FName;
    property Parent: TNo read FParent;
    property Children: TCollection<TNo> read FChildren;
  end;

  TSmallInvoice = class(TModel<TSmallInvoice>)
  private FId, FTargetId: Int64; FTargetType, FText: string; FTarget: TModelBase;
  protected class procedure Configure(M: TModelInfo); override;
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
    class procedure Configure(M: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read GetName write FName;
  end;

  { global scope that sorts }
  TSorted = class(TModel<TSorted>)
  private FId, FOwnerId: Int64; FName: string;
  protected class procedure Configure(M: TModelInfo); override;
  public class procedure ByName(Q: TQuery<TSorted>); static;
  published
    property Id: Int64 read FId write FId;
    property OwnerId: Int64 read FOwnerId write FOwnerId;
    property Name: string read FName write FName;
  end;

  { text key, case-insensitive in the database }
  TCode = class(TModel<TCode>)
  private FCod: string; FUses: TCollection<TUsage>; FSorted: TCollection<TSorted>;
  protected class procedure Configure(M: TModelInfo); override;
  published
    property Cod: string read FCod write FCod;
    property UsesCount: TCollection<TUsage> read FUses;
  end;
  TUsage = class(TModel<TUsage>)
  private FId: Int64; FCodeCod: string;
  protected class procedure Configure(M: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property CodeCod: string read FCodeCod write FCodeCod;
  end;

  { saves again inside the events }
  TPersistent = class;
  TPersistent = class(TModel<TPersistent>)
  private FId: Int64; FName: string;
  protected
    class procedure Configure(M: TModelInfo); override;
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
    procedure Updating(M: TOwner); override;
    procedure Updated(M: TOwner); override;
  end;

  TAction = procedure;
  TRobot = class(TThread)
    Mode, N: Integer; Error: string; Ids: string;
    procedure Execute; override;
  end;

var
  Failures: Integer = 0;
  Queries: Integer = 0;
  Counting: Boolean = False;
  Last: string;
  EvBefore, EvAfter: Integer;
  Kickoff: Integer = 0;

procedure Ok(C: Boolean; const N: string; const Extra: string = '');
begin
  if C then WriteLn('ok    ', N)
  else begin WriteLn('FAILURE ', N, '  ', Extra); Inc(Failures); end;
end;
procedure Run(A: TAction; const N: string);
begin
  try A(); except on E: Exception do Ok(False, N, E.ClassName + ': ' + E.Message); end;
end;
procedure Account(const Q: TQueryExecuted); begin if Counting then begin Inc(Queries); Last := Q.ToRawSql; end; end;

class procedure TOwner.Configure(M: TModelInfo);
begin
  M.Table('w_owners'); M.Unguarded; M.SoftDeletes; M.Nullable<TDateTime>('Seen', TOwner(nil).FSeen);
  M.BelongsToMany('Tags', TTag).Table('w_owner_tag').ForeignKey('owner_id').RelatedPivotKey('tag_id').WithPivot(['weight']);
  M.HasOne('Last', TChild).LatestOfMany;
  M.MorphMany('Invoices', TSmallInvoice, 'target');
  M.HasManyThrough('Grandchildren', TGrandchild, TChild);
end;
class procedure TChild.Configure(M: TModelInfo); begin M.Table('w_children'); M.Unguarded; M.SoftDeletes; M.Touches(['owner']); end;
class procedure TGrandchild.Configure(M: TModelInfo); begin M.Table('w_grandchildren'); M.Unguarded; M.Touches(['child']); end;
class procedure TTag.Configure(M: TModelInfo); begin M.Table('w_tags'); M.Unguarded; M.BelongsToMany('Owners', TOwner).Table('w_owner_tag').ForeignKey('tag_id').RelatedPivotKey('owner_id').WithPivot(['weight']); end;
class procedure TNo.Configure(M: TModelInfo); begin M.Table('w_nodes'); M.Unguarded; M.HasMany('Children', TNo).ForeignKey('parent_id'); end;
class procedure TSmallInvoice.Configure(M: TModelInfo); begin M.Table('w_invoices'); M.Unguarded; M.MorphTo('Target'); end;
class procedure TBigItem.Configure(M: TModelInfo); begin M.Table('w_tags'); M.Unguarded; end;
function TBigItem.GetName: string; begin Result := UpperCase(FName); end;
class procedure TSorted.ByName(Q: TQuery<TSorted>); begin Q.OrderBy('name'); end;
class procedure TSorted.Configure(M: TModelInfo); begin M.Table('w_children'); M.Unguarded; AddGlobalScope(M, 'name', ByName); end;
class procedure TCode.Configure(M: TModelInfo); begin M.Table('w_codes'); M.Unguarded; M.PrimaryKey('Cod'); M.HasMany('UsesCount', TUsage).ForeignKey('code_cod'); end;
class procedure TUsage.Configure(M: TModelInfo); begin M.Table('w_usages'); M.Unguarded; end;
class procedure TPersistent.Configure(M: TModelInfo); begin M.Table('w_tags'); M.Unguarded; end;
procedure TPersistent.Created; begin Name := Name + ' c'; Save; end;
procedure TPersistent.Updated; begin if Length(Name) < 12 then begin Name := Name + ' u'; Save; end; end;
procedure TPersistent.Saved; begin if IsDirty then Save; end;
procedure TCounter.Updating(M: TOwner); begin Inc(EvBefore); end;
procedure TCounter.Updated(M: TOwner); begin Inc(EvAfter); end;

function TChildResource.ToArray: TJson; begin Result := Obj(['id', Model.Id, 'owner', TOwnerResource.Make(WhenLoaded('owner')), 'grandchildren', WhenLoaded('grandchildren')]); end;
function TOwnerResource.ToArray: TJson;
begin
  Result := Obj(['id', Model.Id, 'children', TChildResource.Collection(WhenLoaded('children')), 'last', TChildResource.Make(WhenLoaded('last')),
    'children_count', WhenCounted('children'), 'media', WhenAggregated('children', 'id', 'avg'), 'weight', WhenPivotLoaded('w_owner_tag', 'weight')]);
end;

function Refuse(const Field: string; const V: TDbValue): Boolean;
var D: TOwner;
begin
  D := TOwner.Create;
  Result := False;
  try D.Fill([Field, V]); except on E: EHttp do Result := E.Status = 422; end;
end;

procedure Kinds;
var D: TOwner; S: string; J: TJson;
begin
  Ok(Refuse('weight', '1e999') and Refuse('weight', '1e99999') and Refuse('weight', 'nan') and Refuse('weight', 'inf') and Refuse('weight', '$FF') and Refuse('weight', ' 1') and not Refuse('weight', '-1.5e3'), 'real number: decimal format only, and it must fit');
  Ok(Refuse('balance', Int64(1000000000000000000)) and Refuse('balance', 1e30) and Refuse('balance', '99999999999999999999') and Refuse('balance', ''), 'money that does not fit: 422, no wraparound');
  Ok(Refuse('level', 3000000000) and Refuse('level', '2147483648') and Refuse('qty', '9223372036854775808') and Refuse('level', '0x10') and Refuse('level', 1.5), 'integer out of range');
  Ok(Refuse('birth', '2026-02-30') and Refuse('birth', '2026-13-01') and Refuse('seen', '2026-01-01 25:00') and Refuse('active', 'maybe'), 'impossible dates and booleans');
  J := ParseJson('{"balance": 1e30, "weight": 1e400}');
  S := '';
  try D := TOwner.Create; D.Fill(J); except on E: EHttp do S := IntToStr(E.Status); on E: Exception do S := E.ClassName; end;
  Ok(S = '422', 'JSON with a huge number', S);

  Carbon.SetTimezone('America/Sao_Paulo');
  D := TOwner.Create; D.Fill(['birth', '2026-12-31T00:00:00.000Z']);
  Ok(FormatDateTime('yyyy-mm-dd', D.Birth) = '2026-12-31', 'plain date with Z: keeps the day as written', FormatDateTime('yyyy-mm-dd', D.Birth));
  D := TOwner.Create; D.Birth := EncodeDate(2026, 5, 6) + 0.75; D.Fill(['birth', D.Birth + 0]);
  Carbon.SetTimezone('America/New_York');
  D := TOwner.Create; D.Fill(['seen', '2026-03-08T04:00:00Z']);
  Ok(FormatDateTime('yyyy-mm-dd hh:nn', D.Seen.Value) = '2026-03-07 23:00', 'UTC near the start of daylight saving time', FormatDateTime('yyyy-mm-dd hh:nn', D.Seen.Value));
  D.Fill(['seen', '2026-07-01T12:00:00Z']);
  Ok(FormatDateTime('hh:nn', D.Seen.Value) = '08:00', 'UTC in the middle of summer', FormatDateTime('hh:nn', D.Seen.Value));
  D.Fill(['seen', '2026-11-01T06:30:00Z']);
  Ok(FormatDateTime('hh:nn', D.Seen.Value) = '01:30', 'UTC in the repeated hour', FormatDateTime('hh:nn', D.Seen.Value));
  S := D.ToJson;
  Ok(Pos('"seen":"2026-11-01T0', S) > 0, 'and comes back in UTC', S);
  Carbon.SetTimezone('America/Sao_Paulo');

  { partial save, zero, empty, null and false }
  D := TOwner.New(['name', 'A', 'balance', 10.005, 'weight', 1.1, 'level', 3, 'active', True, 'seen', EncodeDate(2026, 1, 2)]);
  D := TOwner.Select(['id', 'name']).Find(D.Id);
  D.Name := 'B'; D.Save;
  D := TOwner.Find(D.Id);
  Ok((D.Balance = 10.005) and (D.Level = 3) and D.Active and (Abs(D.Weight - 1.1) < 1e-9) and (D.Name = 'B') and D.Seen.HasValue, 'Save after a partial Select does not clear the rest', D.ToJson);
  D.Name := ''; D.Level := 0; D.Active := False; D.Balance := 0; D.Weight := 0; D.Seen := nil; D.Save; D := TOwner.Find(D.Id);
  Ok((D.Name = '') and not D.IsNull('name') and (D.Level = 0) and not D.IsNull('level') and not D.Active and (D.Balance = 0) and D.Seen.IsNull, 'zero, empty, false and null saved');
  D.Fill(['name', DbNull, 'level', DbNull]); D.Save; D := TOwner.Find(D.Id);
  Ok(D.IsNull('name') and D.IsNull('level'), 'null through Fill');
  D.Fill(['level', 0, 'name', '']); D.Save; D := TOwner.Find(D.Id);
  Ok(not D.IsNull('level') and not D.IsNull('name'), 'from null to zero and empty');

  { strings }
  S := 'aç '#$F0#$9F#$98#$80' "\/'#9#10#0' finish';
  D.Name := S; D.Save; D := TOwner.Find(D.Id);
  Ok(D.Name = S, 'emoji, control and zero characters in text');
  Ok(ParseJson(D.ToJson).Get('name').AsString = S, 'and in JSON');
  D.Name := 'x'#$FF#$FE;
  try D.Save; S := 'saved'; except on E: EDb do S := 'error'; end;
  D := TOwner.Find(D.Id);
  Ok((S = 'error') and (Copy(D.Name, 1, 1) = 'a'), 'invalid bytes: database error, row left intact', S);
end;

procedure Increment;
var D: TOwner; Before: TDateTime;
begin
  D := TOwner.New(['name', 'Inc', 'qty', 1, 'balance', 1]);
  Db.Table('w_owners').Where('id', D.Id).Update(['updated_at', '2020-01-01 00:00:00']); D.Refresh;
  D.Name := 'Changed';
  EvBefore := 0; EvAfter := 0;
  D.Increment('qty', 2);
  Ok(D.IsDirty('name') and not D.IsDirty('qty') and (D.Qty = 3), 'Increment keeps the other changes');
  D.Save; Before := D.UpdatedAt; D.Refresh;
  Ok((D.Name = 'Changed') and (D.Qty = 3), 'and the next Save writes them', D.ToJson);
  Ok((EvBefore = 2) and (EvAfter = 2), 'Increment fires updating and updated', Format('%d %d', [EvBefore, EvAfter]));
  Db.Table('w_owners').Where('id', D.Id).Update(['updated_at', '2020-01-01 00:00:00']); D.Refresh;
  D.Increment('qty', 1, ['name', 'Together']);
  Before := D.UpdatedAt;
  Ok((D.Name = 'Together') and D.IsClean and (Before > EncodeDate(2025, 1, 1)), 'Increment with extras also sets updated_at', D.ToJson);
  D.Decrement('balance', 0.25); D.Refresh;
  Ok(D.Balance = 0.75, 'Decrement on money');
end;

procedure Relations;
var D: TOwner; F: TChild; L: TCollection<TOwner>; N: TNo; LN: TCollection<TNo>; C: TCollection<TCode>; S: string; X: TSmallInvoice; O: TCollection<TSorted>; P: TQuery<TSorted>; T: TTag; I: Integer; Invoices: TCollection<TSmallInvoice>;
begin
  TChild.Query.AllRows.ForceDelete; TOwner.Query.AllRows.ForceDelete;
  D := TOwner.New(['name', 'P']);
  for I := 1 to 4 do TChild.New(['owner_id', D.Id, 'name', Chr(70 - I)]);
  TChild.New(['owner_id', DbNull, 'name', 'orphan']);
  TChild.New(['owner_id', 987654, 'name', 'lost']);
  TOwner.New(['name', 'Empty']);

  { soft delete everywhere }
  F := TChild.Where('name', 'B').First; F.Delete;
  L := TOwner.Include('children').Include('last').WithCount('children').WithExists('children').WithAvg('children', 'id').OrderBy('id').Get;
  Ok((L[0].Children.Count = 3) and (L[0].GetAttribute('children_count').AsInt = 3) and (L[0].Last.Name = 'C') and (L[1].Children.Count = 0) and (L[1].Last = nil), 'soft delete in Include, count and LatestOfMany', L.ToJson);
  Ok((TOwner.Has('children', '=', 3).Count = 1) and (TOwner.Has('children', '>=', 4).Count = 0) and (TOwner.WhereHas('children', TChild.WithTrashed, '>=', 4).Count = 1) and (TOwner.DoesntHave('children').Count = 1), 'and in Has');
  TGrandchild.New(['child_id', F.Id, 'name', 'grandchild of a deleted row']);
  TGrandchild.New(['child_id', L[0].Children[0].Id, 'name', 'n1']);
  L := TOwner.Include('grandchildren').Include('children.grandchildren').WithCount('grandchildren').OrderBy('id').Get;
  Ok((L[0].Grandchildren.Count = 1) and (L[0].GetAttribute('grandchildren_count').AsInt = 1), 'through ignores a deleted intermediate', L.ToJson);
  D.Delete;
  F := TChild.Include('owner').Where('name', 'C').First;
  Ok(F.RelationLoaded('owner') and (F.Owner = nil) and (TChild.Has('owner').Count = 0) and (TChild.Include('owner', TOwner.WithTrashed).Where('name', 'C').First.Owner <> nil), 'deleted owner');
  D.Restore;
  Ok(TChild.Include('owner').Get.Count = 5, 'null keys and keys without an owner do no harm');

  { tree }
  N := TNo.New(['name', 'root']); N := TNo.New(['name', 'a', 'parent_id', N.Id]); N := TNo.New(['name', 'b', 'parent_id', N.Id]); TNo.New(['name', 'c', 'parent_id', N.Id]);
  LN := TNo.WhereNull('parent_id').Include('children.children.children').WithCount('children').Get;
  Ok((LN.Count = 1) and (LN[0].Children[0].Children[0].Children[0].Name = 'c') and (LN[0].GetAttribute('children_count').AsInt = 1), 'nested self-referencing');
  Ok((TNo.WhereHas('children.children', TNo.Where('name', 'c')).Count = 1) and (TNo.WhereHas('parent.parent.parent').First.Name = 'c') and (TNo.DoesntHave('children').First.Name = 'c') and
     (TNo.WhereHas('parent', TNo.WhereHas('parent', TNo.Where('name', 'root'))).First.Name = 'b'), 'nested has on the same table');

  { polymorphic }
  TSmallInvoice.New(['target_type', 'owner', 'target_id', D.Id, 'text', 'd']); TSmallInvoice.New(['target_type', 'child', 'target_id', F.Id, 'text', 'f']);
  TSmallInvoice.New(['target_type', 'owner', 'target_id', 5555, 'text', 'vanished']); TSmallInvoice.New(['text', 'release']);
  Invoices := TSmallInvoice.Include('target').OrderBy('id').Get;
  Ok((Invoices[0].Target is TOwner) and (Invoices[1].Target is TChild) and (Invoices[2].Target = nil) and (Invoices[3].Target = nil), 'MorphTo with mixed types, deleted target and null');
  X := TSmallInvoice.New(['target_type', 'martian', 'target_id', 1, 'text', 'x']);
  S := '';
  try TSmallInvoice.Include('target').Get; except on E: EModel do S := E.Message; end;
  Ok(Pos('martian', S) > 0, 'unknown type: the error gives its name', S);
  X.Delete;
  Ok((TSmallInvoice.WhereHasMorph('target', [TOwner, TChild]).Count = 2) and (TOwner.Include('invoices').Find(D.Id).Invoices.Count = 1), 'polymorphic has');

  { children with the key written in different ways: the database finds them all, the map must not hang }
  TCode.New(['cod', 'abcdefg']);
  Db.Statement('insert into w_usages (code_cod) values (''abcdefg''), (''ABCDEFG''), (''Abcdefg''), (''aBcdefg''), (''abCdefg''), (''abcDefg''), (''abcdEfg''), (''abcdeFg''), (''abcdefG''),' +
    '(''ABcdefg''), (''ABCdefg''), (''ABCDefg''), (''ABCDEfg''), (''ABCDEFg''), (''aBCdefg''), (''aBCDefg''), (''aBCDEfg''), (''aBCDEFg''), (''aBCDEFG''), (''abCDefg'')');
  C := TCode.Include('uses_count').Get;
  Ok(C[0].UsesCount.Count >= 1, 'text key in mixed case does not hang', IntToStr(C[0].UsesCount.Count));

  { global scope with an order }
  O := TSorted.Where('owner_id', D.Id).Get;
  S := O.Implode('name', '');
  P := TSorted.Where('owner_id', D.Id);
  Ok((S = 'BCDE') and (P.Paginate(10).Items.Implode('name', '') = 'BCDE') and (P.SimplePaginate(10).Items.Implode('name', '') = 'BCDE') and (P.CursorPaginate(10).Items.Implode('name', '') = 'BCDE'),
    'the global scope order applies to pages', S + ' ' + P.Paginate(10).Items.Implode('name', ''));

  { FirstOrCreate through many-to-many }
  T := TTag.New(['name', 'pre']);
  T := D.Related<TTag>('tags').FirstOrCreate(['name', 'pre']);
  Ok((TTag.Where('name', 'pre').Count = 1) and not T.WasRecentlyCreated and (D.Related<TTag>('tags').Count = 1), 'FirstOrCreate on the relation reuses the existing record', IntToStr(TTag.Where('name', 'pre').Count));
  T := D.Related<TTag>('tags').UpdateOrCreate(['name', 'pre'], ['name', 'pre2']);
  Ok((T.Name = 'pre2') and (D.Related<TTag>('tags').Count = 1), 'UpdateOrCreate on the relation');
  T := D.Related<TTag>('tags').FirstOrCreate(['name', 'fresh']);
  Ok(T.WasRecentlyCreated and (D.Related<TTag>('tags').Count = 2), 'and creates and attaches when missing');
  T := TTag.New(['name', 'release']);
  T := D.Related<TTag>('tags').FirstOrNew(['name', 'release']);
  Ok(T.Exists, 'FirstOrNew finds a record not attached yet');
  S := '';
  try TOwner.Query.UpdateExistingPivot(1, ['weight', 1]); except on E: EModel do S := 'ok'; on E: Exception do S := E.ClassName; end;
  Ok(S = 'ok', 'UpdateExistingPivot outside a relation: clear error', S);
  S := '';
  try D.Related<TTag>('tags').Sync(ParseJson('[[1],{"a":2},null]')); except on E: EHttp do S := IntToStr(E.Status); on E: Exception do S := E.ClassName + E.Message; end;
  Ok(S = '422', 'Sync with ids that are not ids: 422', S);
end;

procedure TouchCount;
var D: TOwner; F: TChild; N: TGrandchild;
const Old = '2020-01-01 00:00:00';
begin
  D := TOwner.New(['name', 'grandparent']); F := TChild.New(['owner_id', D.Id, 'name', 'parent']); N := TGrandchild.New(['child_id', F.Id, 'name', 'grandchild']);
  Db.Table('w_owners').AllRows.Update(['updated_at', Old]); Db.Table('w_children').AllRows.Update(['updated_at', Old]);
  N := TGrandchild.Find(N.Id); N.Save;
  F.Refresh; D.Refresh;
  Ok((F.UpdatedAt < EncodeDate(2021, 1, 1)) and (D.UpdatedAt < EncodeDate(2021, 1, 1)), 'Save without changes does not touch the owner');
  N.Name := 'other'; N.Save;
  F.Refresh; D.Refresh;
  Ok((F.UpdatedAt > EncodeDate(2021, 1, 1)) and (D.UpdatedAt > EncodeDate(2021, 1, 1)), 'Touches goes up to the owner of the owner', DateTimeToStr(F.UpdatedAt) + ' ' + DateTimeToStr(D.UpdatedAt));
end;

procedure Events;
var X: TPersistent; D: TOwner;
begin
  X := TPersistent.New(['name', 'ev']);
  Ok(TTag.Find(X.Id).Name = X.Name, 'events that save again', X.Name + ' / ' + TTag.Find(X.Id).Name);
  X.Name := 'finish'; X.Save;
  Ok(TTag.Find(X.Id).Name = X.Name, 'on update too', X.Name);
  D := TOwner.New(['name', 'r']);
  D.Name := 'r2'; D.Save;
  Ok(D.WasRecentlyCreated and (D.ResponseStatus = 201), 'WasRecentlyCreated survives another Save');
  Db.Table('w_owners').Where('id', D.Id).Delete;
  try D.Refresh; except on E: EModelNotFound do ; end;
  Ok(D.Exists, 'Refresh that finds nothing does not make the object new');
end;

procedure Text;
var A, B: string;
begin
  TTag.New(['name', 'min']);
  A := TBigItem.Where('name', 'min').ToJson; B := TBigItem.Where('name', 'min').Get.ToJson;
  Ok(A = B, 'ToJson on the query matches the collection with a getter', A + ' x ' + B);
  A := TOwner.WithCount('children').WithExists('tags').WithSum('children', 'id').OrderBy('id').ToJson; B := TOwner.WithCount('children').WithExists('tags').WithSum('children', 'id').OrderBy('id').Get.ToJson;
  Ok(A = B, 'and with aggregates', A + ' x ' + B);
end;

procedure Resources;
var S: string; D: TOwner;
begin
  D := TOwner.Has('children').First;
  S := TOwnerResource.Make(D).ToJson;
  Ok(S = Format('{"data":{"id":%d}}', [D.Id]), 'resource with nothing loaded: the keys are gone', S);
  S := TOwnerResource.Make(TOwner.Include('last').Include('children.owner').WithCount('children').WithAvg('children', 'id').Find(D.Id)).ToJson;
  Ok(Pos('"children":[{"id":', S) > 0, 'nested back', S);
  S := TOwnerResource.Make(TOwner.Include('last').Where('name', 'Empty').First).ToJson;
  Ok(Pos('"last":null', S) > 0, 'loaded empty relation: null', S);
  S := TChildResource.Collection(TChild.Where('id', -1).Paginate(5)).ToJson;
  Ok(Pos('{"data":[],"links":', S) = 1, 'empty page', S);
  Db.Table('w_owner_tag').AllRows.Update(['weight', '1234.567891']);
  S := TOwnerResource.Collection(TTag.Has('owners').Include('owners').First.Owners).ToJson;
  Ok(Pos('"weight":1234.567891', S) > 0, 'decimal with more than 4 places keeps its digits', S);
end;

procedure TRobot.Execute;
var I: Integer; T: TTag; D: TOwner; R: TSyncResult;
begin
  InterlockedIncrement(Kickoff);
  while Kickoff < 8 do ThreadSwitch;
  for I := 1 to N do
    try
      BeginScope;
      try
        case Mode of
          0: begin T := TTag.FirstOrCreate(['name', 'race' + IntToStr(I)]); Ids := Ids + IntToStr(T.Id) + ','; end;
          1: begin T := TTag.UpdateOrCreate(['name', 'uoc' + IntToStr(I)], ['name', 'uoc' + IntToStr(I)]); Ids := Ids + IntToStr(T.Id) + ','; end;
          2: begin D := TOwner.OrderBy('id').First; R := D.Related<TTag>('tags').Sync([1 + I mod 3, 1 + (I + 1) mod 3]); end;
          4: if TOwner.WhereHas('children.grandchildren.child').WhereHas('tags').WhereDoesntHave('invoices').Include('last').Get.Count + TNo.WhereHas('parent').Count + TCode.Has('uses_count').Count <> 0 then Error := 'count';
          3: begin D := TOwner.OrderBy('id').First; R := D.Related<TTag>('tags').Toggle([1]); end;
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
var R: array[0..7] of TRobot; M, I: Integer; Errors: string; Equal: Boolean;
begin
  for M := First to Last do
  begin
    Kickoff := 0;
    for I := 0 to 7 do begin R[I] := TRobot.Create(True); R[I].Mode := M; R[I].N := 25; R[I].Start; end;
    Errors := ''; Equal := True;
    for I := 0 to 7 do begin R[I].WaitFor; if R[I].Error <> '' then Errors := R[I].Error; Equal := Equal and (R[I].Ids = R[0].Ids); end;
    for I := 0 to 7 do R[I].Free;
    case M of
      0: Ok((Errors = '') and Equal and (TTag.WhereLike('name', 'race%').Count = 25), 'FirstOrCreate race', Errors);
      1: Ok((Errors = '') and Equal and (TTag.WhereLike('name', 'uoc%').Count = 25), 'UpdateOrCreate race', Errors);
      2: Ok((Errors = '') and (Db.Table('w_owner_tag').Select(['owner_id', 'tag_id']).GroupBy(['owner_id', 'tag_id']).HavingRaw('count(*) > ?', [1]).Count = 0), 'Sync race without duplicate rows', Errors);
      3: Ok(Errors = '', 'Toggle race', Errors);
      4: Ok(Errors = '', 'eight threads building the same metadata for the first time', Errors);
    end;
  end;
end;

procedure Memory;
var Lines: array of TDbValues; I, N, K: Integer; F: TChild; A, B, Peak: PtrUInt; Id: Int64;
begin
  Id := TOwner.First.Id;
  SetLength(Lines, 5000);
  for I := 0 to High(Lines) do Lines[I] := DbParams(['owner_id', Id, 'name', 'n' + IntToStr(I)]);
  for I := 1 to 4 do Db.Table('w_children').Insert(Lines);
  Lines := nil; Peak := 0; A := 0; N := 0;
  for K := 1 to 2 do
  begin
    N := 0;
    for F in TChild.Include('owner').Lazy(500) do
    begin
      Inc(N);
      if (N = 3000) and (K = 1) then A := GetFPCHeapStatus.CurrHeapUsed;
      if N mod 500 = 0 then begin B := GetFPCHeapStatus.CurrHeapUsed; if B > Peak then Peak := B; end;
    end;
  end;
  Ok((N >= 20000) and (Peak < A + 300000), 'Lazy over 20 thousand models with steady memory', Format('%d rows, %d -> %d', [N, A, Peak]));
end;

procedure Collections;
var L: TCollection<TChild>; T: QWord; G: TCollection<TChild>.TKeyed;
begin
  L := TChild.Limit(6000).Get;
  T := GetTickCount64;
  G := L.KeyBy('id');
  Ok((G.Count = L.Count) and (G[L[5].Id] = L[5]) and (L.Merge(L).Count = L.Count) and (L.Diff(L).Count = 0) and (L.Intersect(L).Count = L.Count), 'KeyBy, Merge, Diff and Intersect');
  T := GetTickCount64 - T;
  Ok(T < 1500, 'and fast with 6 thousand', IntToStr(T) + ' ms');
end;

type
  TAfter = class(TObserver<TTag>)
    function AfterCommit: Boolean; override;
    procedure Created(M: TTag); override;
    procedure Updated(M: TTag); override;
  end;
var
  Notices: string;
function TAfter.AfterCommit: Boolean; begin Result := True; end;
procedure TAfter.Created(M: TTag); begin Notices := Notices + 'c:' + M.Name + ' '; end;
procedure TAfter.Updated(M: TTag); begin Notices := Notices + 'u:' + M.Name + ' '; end;

procedure CreateAndCrash; begin TTag.New(['name', 'drops']); raise Exception.Create('x'); end;
procedure CreateTwo;
begin
  TTag.New(['name', 'stays']);
  try Db.Transaction(CreateAndCrash); except end;
end;
procedure ChangeInBatches;
var T: TTag;
begin
  for T in TTag.WhereLike('name', 'batch%').Lazy(1) do begin T.Name := T.Name + '!'; T.Save; end;
end;

procedure More;
var Q: TQuery<TOwner>; L: TCollection<TOwner>; F: TCollection<TChild>; C: TQuery<TChild>; D: TOwner; I: Integer; S, Cur: string; Lines: array of TDbValues; P: TQuery<TOwner>.TPageOf; T: TTag; Pg: TQuery<TTag>.TCursorPageOf; N: Integer;
begin
  TChild.Query.AllRows.ForceDelete; TOwner.Query.AllRows.ForceDelete; Db.Table('w_owner_tag').AllRows.Delete; TTag.Query.AllRows.Delete;
  { more parents than fit in one query }
  SetLength(Lines, 2500);
  for I := 0 to 2499 do Lines[I] := DbParams(['id', I + 1, 'name', 'd' + IntToStr(I mod 7)]);
  Db.Table('w_owners').Insert(Lines);
  SetLength(Lines, 5000);
  for I := 0 to 4999 do Lines[I] := DbParams(['owner_id', I div 2 + 1, 'name', Chr(66 - I mod 2)]);
  Db.Table('w_children').Insert(Lines);
  L := TOwner.Include('children').Get;
  N := 0; for I := 0 to L.Count - 1 do if (L[I].Children.Count = 2) and (L[I].Children[0].OwnerId = L[I].Id) then Inc(N);
  Ok(N = 2500, 'Include with more parents than one batch of keys', IntToStr(N));
  L := TOwner.Include('children', TChild.OrderBy('name').Limit(1)).Get;
  N := 0; for I := 0 to L.Count - 1 do if (L[I].Children.Count = 1) and (L[I].Children[0].Name = 'A') then Inc(N);
  Ok(N = 2500, 'and with a limit per parent', IntToStr(N));

  { the same query used several times }
  C := TChild.Where('name', 'A').OrWhere('name', 'Z');
  Q := TOwner.WhereHas('children', C).Where('id', '<=', 10);
  S := Q.ToSql;
  Ok((Q.Count = 10) and Q.Exists and (Q.Get.Count = 10) and (Q.Paginate(3, 2).Total = 10) and (Q.First.Id = 1) and (Q.Find(3).Id = 3) and (Q.Find(11) = nil) and (Q.Pluck('id')[9].AsInt = 10) and (Q.ToSql = S), 'a reused query does not change');
  Ok((C.Count = 2500) and (TOwner.Include('children', C).Find(1).Children.Count = 1) and (C.Count = 2500), 'nor does the constraint', IntToStr(C.Count));
  Ok(TOwner.WhereHas('children', TChild.Where('name', 'A').OrWhere('name', 'B')).Where('id', 1).OrWhere('id', 2).Count = 2, 'a loose or in the constraint gets parentheses');

  { pages with aggregates and groups }
  P := TOwner.WithCount('children').Having('children_count', '>', 1).OrderByDesc('children_count').OrderBy('id').Paginate(10, 2);
  Ok((P.Total = 2500) and (P.Items[0].Id = 11), 'Paginate with WithCount and Having', IntToStr(P.Total));
  Ok((TOwner.Select(['name']).Distinct.Paginate(5, 2).Total = 7) and (TOwner.Select(['name']).Distinct.Paginate(5, 2).Count = 2), 'Paginate with Distinct');
  Ok(TOwner.WithCount('children').Pluck('children_count')[0].AsInt = 2, 'Pluck of an aggregate');
  F := TChild.Where('id', '>', 0).Union(TChild.Where('id', '<', 0)).OrderByDesc('id').Limit(2).Get;
  Ok((F.Count = 2) and (F[0].Id > F[1].Id), 'Union on models');

  { ChunkById deleting what it filters on }
  N := 0;
  for D in TOwner.Where('name', 'd3').LazyById(50) do begin D.Delete; Inc(N); end;
  Ok((N = 357) and (TOwner.Where('name', 'd3').Count = 0) and (TOwner.OnlyTrashed.Count = 357), 'LazyById deleting while iterating', IntToStr(N));

  { cursor through the pivot table }
  D := TOwner.First;
  TCode.New(['cod', 'xyz']);
  Ok((TCode.ResolveRouteBinding(#$FF#$FE, '') = nil) and (TOwner.ResolveRouteBinding('1 or 1=1', '') = nil) and
     (TOwner.ResolveRouteBinding('$1', '') = nil) and (TOwner.ResolveRouteBinding('99999999999999999999', '') = nil) and (TOwner.ResolveRouteBinding('1', '') <> nil), 'odd key in the route: not found');
  for I := 1 to 7 do begin T := TTag.New(['name', 't' + IntToStr(I)]); D.Related<TTag>('tags').Attach(T.Id, ['weight', (I mod 3) / 10]); end;
  S := ''; Cur := ''; N := 0;
  repeat
    Pg := D.Related<TTag>('tags').OrderByPivot('weight').OrderBy('id').CursorPaginate(2, Cur);
    S := S + Pg.Items.Implode('name', ' ') + ' '; Cur := Pg.NextCursor; Inc(N);
  until (Cur = '') or (N > 9);
  Ok(Trim(S) = 't3 t6 t1 t4 t7 t2 t5', 'cursor by a pivot column', S);

  { events after commit }
  TTag.Observe(TAfter);
  Notices := ''; Db.Transaction(CreateTwo);
  Ok(Notices = 'c:stays ', 'event after commit; the one from the rolled back inner transaction is dropped', Notices);
  TTag.New(['name', 'batch1']); TTag.New(['name', 'batch2']); Notices := '';
  Db.Transaction(ChangeInBatches);
  Ok(Notices = 'u:batch1! u:batch2! ', 'AfterCommit with models from a batch already freed', Notices);
end;

procedure OutOfScope;
var D: TOwner; S: string;
begin
  S := '';
  BeginScope; D := TOwner.First; EndScope;
  {$ifdef CLERMONT_DEBUG}
  try S := D.Name + D.ToJson; S := 'passed'; except on E: Exception do S := 'error'; end;
  Ok(S = 'error', 'model used after its scope fails right away in debug', S);
  {$endif}
end;

procedure Prepare;
var T: string;
begin
  for T in TStringArray(string('w_owners,w_children,w_grandchildren,w_tags,w_owner_tag,w_nodes,w_invoices,w_codes,w_usages').Split([','])) do Db.Statement('drop table if exists ' + T);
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
