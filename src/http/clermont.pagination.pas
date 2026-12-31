{ Paginators and the JSON of each one.
  Returned directly by the controller, they use the flat format (current_page, data, first_page_url...).
  Inside a Resource, they come out as data + links + meta (see Clermont.Resources). }
unit Clermont.Pagination;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Scope, Clermont.Json, Clermont.Db.Driver;

var
  { ---- Set by the HTTP layer at boot; they read the current thread's request. Without them: page 1 and path "/" ---- }
  { current URL without the query: http://host/customers (Paginator::currentPathResolver) }
  CurrentPathResolver: function: string = nil;
  { decoded value of a query parameter; '' if missing (page, cursor) }
  QueryValueResolver: function(const Name: string): string = nil;
  { the whole query as received, without "?": a=1&page=2 (for WithQueryString) }
  QueryStringResolver: function: string = nil;
  { labels for "previous" and "next" (pagination.previous / pagination.next) }
  PaginationLabel: function(Next: Boolean): string = nil;

type
  TAbstractPaginator = class(TJsonAware)
  private
    FItems: TObject;
    FPath, FQuery, FFragment, FPageName: string;
    FPerPage: Integer;
    function GetCount: Integer;
  protected
    function BuildUrl(const Value: string): string;
    { value of the page parameter in the links; empty = no link }
    function PreviousValue: string; virtual; abstract;
    function NextValue: string; virtual; abstract;
  public
    { Items: TManagedList (collection) or TJson (array) }
    constructor Create(AItems: TObject; APerPage: Integer; const APageName: string);
    function WriteJson(var W: TJsonWriter; Depth: Integer): Boolean; override;
    { flat format }
    function ToArray: TJson; virtual; abstract;
    { used by Resource }
    function LinksArray: TJson; virtual;
    function MetaArray: TJson; virtual; abstract;

    { /admin/users or http://... }
    function WithPath(const Path: string): TAbstractPaginator;
    { adds to the links: Appends('sort', 'name') }
    function Appends(const Name, Value: string): TAbstractPaginator;
    { repeats the request's query string in the links }
    function WithQueryString: TAbstractPaginator;
    function Fragment(const Name: string): TAbstractPaginator;

    function PreviousPageUrl: string;
    function NextPageUrl: string;
    function HasMorePages: Boolean;
    function OnFirstPage: Boolean;
    function OnLastPage: Boolean;
    function HasPages: Boolean;
    function IsEmpty: Boolean;
    function IsNotEmpty: Boolean;
    property ItemList: TObject read FItems;
    property Count: Integer read GetCount;
    property PerPage: Integer read FPerPage;
    property Path: string read FPath;
    property PageName: string read FPageName;
  end;

  { SimplePaginate: without the total }
  TPaginator = class(TAbstractPaginator)
  private
    FPage: Int64;
    FMore: Boolean;
  protected
    function PreviousValue: string; override;
    function NextValue: string; override;
  public
    constructor Create(AItems: TObject; APerPage: Integer; APage: Int64; AMore: Boolean; const APageName: string = 'page');
    function ToArray: TJson; override;
    function LinksArray: TJson; override;
    function MetaArray: TJson; override;
    function Url(Page: Int64): string;
    { position of the first and last item on this page; 0 if empty }
    function FirstItem: Int64;
    function LastItem: Int64;
    property CurrentPage: Int64 read FPage;
  end;

  { Paginate }
  TLengthAwarePaginator = class(TPaginator)
  private
    FTotal, FLastPage: Int64;
    FOnEachSide: Integer;
    function LinkCollection: TJson;
  public
    constructor Create(AItems: TObject; ATotal: Int64; APerPage: Integer; APage: Int64; const APageName: string = 'page');
    function ToArray: TJson; override;
    function LinksArray: TJson; override;
    function MetaArray: TJson; override;
    { pages on each side of the current one in meta.links (default 3) }
    function OnEachSide(N: Integer): TLengthAwarePaginator;
    property Total: Int64 read FTotal;
    property LastPage: Int64 read FLastPage;
  end;

  { CursorPaginate }
  TCursorPaginator = class(TAbstractPaginator)
  private
    FPrevious, FNext: string;
  protected
    function PreviousValue: string; override;
    function NextValue: string; override;
  public
    constructor Create(AItems: TObject; APerPage: Integer; const APrevious, ANext, ACursorName: string);
    function ToArray: TJson; override;
    function MetaArray: TJson; override;
    { empty if there is none }
    property PreviousCursor: string read FPrevious;
    property NextCursor: string read FNext;
  end;

  { Contents of the cursor parameter: order values of the last (or first) item }
  TCursor = record
    Values: TJson; { nil = no cursor }
    PointsToNext: Boolean;
  end;

function EncodeCursor(const Names: array of string; const Values: TDbValues; PointsToNext: Boolean): string;
{ invalid text becomes "no cursor" }
function DecodeCursor(const S: string): TCursor;
function CurrentPage(const PageName: string = 'page'): Int64;
function CurrentCursor(const CursorName: string = 'cursor'): string;
function UrlEncode(const S: string): string;

implementation

uses
  base64;

function UrlEncode(const S: string): string;
const
  Hex: array[0..15] of Char = '0123456789ABCDEF';
var
  C: Char;
begin
  Result := '';
  for C in S do
    if C in ['a'..'z', 'A'..'Z', '0'..'9', '-', '_', '.', '~'] then Result := Result + C
    else Result := Result + '%' + Hex[Ord(C) shr 4] + Hex[Ord(C) and 15];
end;

function CurrentPage(const PageName: string): Int64;
var
  Code: Integer;
begin
  Result := 1;
  if QueryValueResolver = nil then Exit;
  Val(QueryValueResolver(PageName), Result, Code);
  if (Code <> 0) or (Result < 1) then Result := 1;
  { the offset must fit in an Int64 }
  if Result > 1000000000000 then Result := 1000000000000;
end;

function CurrentCursor(const CursorName: string): string;
begin
  if QueryValueResolver = nil then Result := '' else Result := QueryValueResolver(CursorName);
end;

function EncodeCursor(const Names: array of string; const Values: TDbValues; PointsToNext: Boolean): string;
var
  J: TJson;
  I: Integer;
  C: Char;
  S: string;
begin
  J := TJson.New(jkObject);
  for I := 0 to High(Names) do
    case Values[I].Kind of
      dkNull: J.Add(Names[I], TJson.New(jkNull));
      dkInt, dkUInt, dkBool: J.Add(Names[I], TJson.New(jkNumber, Values[I].AsText));
    else
      J.Add(Names[I], TJson.New(jkString, Values[I].AsText));
    end;
  if PointsToNext then J.Add('_pointsToNextItems', TJson.New(jkBool, 'true'))
  else J.Add('_pointsToNextItems', TJson.New(jkBool, 'false'));
  S := EncodeStringBase64(ObjectToJson(J));
  Result := '';
  for C in S do
    case C of
      '+': Result := Result + '-';
      '/': Result := Result + '_';
      '=': ;
    else
      Result := Result + C;
    end;
end;

function DecodeCursor(const S: string): TCursor;
var
  T: string;
  I: Integer;
  J: TJson;
begin
  Result.Values := nil;
  Result.PointsToNext := True;
  if (S = '') or (Length(S) > 4096) then Exit;
  T := S;
  for I := 1 to Length(T) do
    case T[I] of
      '-': T[I] := '+';
      '_': T[I] := '/';
      'a'..'z', 'A'..'Z', '0'..'9': ;
    else
      Exit;
    end;
  while Length(T) mod 4 <> 0 do T := T + '=';
  try
    Result.Values := ParseJson(DecodeStringBase64(T));
  except
    Exit;
  end;
  J := Result.Values.Find('_pointsToNextItems');
  if J = nil then Result.Values := nil
  else Result.PointsToNext := J.AsBool;
end;

function TextOrNull(const S: string): TJsonValue;
begin
  if S = '' then Result := JsonNull else Result := S;
end;

function IntOrNull(V: Int64): TJsonValue;
begin
  if V = 0 then Result := JsonNull else Result := V;
end;

{ TAbstractPaginator }

constructor TAbstractPaginator.Create(AItems: TObject; APerPage: Integer; const APageName: string);
begin
  FItems := AItems;
  FPerPage := APerPage;
  FPageName := APageName;
  FPath := '/';
  if CurrentPathResolver <> nil then FPath := CurrentPathResolver();
  if (Length(FPath) > 1) and (FPath[Length(FPath)] = '/') then SetLength(FPath, Length(FPath) - 1);
end;

function TAbstractPaginator.GetCount: Integer;
begin
  if FItems is TJson then Result := TJson(FItems).Count
  else Result := (FItems as TManagedList).Count;
end;

function TAbstractPaginator.WriteJson(var W: TJsonWriter; Depth: Integer): Boolean;
begin
  W.Obj(ToArray, Depth);
  Result := True;
end;

function TAbstractPaginator.LinksArray: TJson;
begin
  Result := Obj(['first', JsonNull, 'last', JsonNull, 'prev', TextOrNull(PreviousPageUrl), 'next', TextOrNull(NextPageUrl)]);
end;

function TAbstractPaginator.BuildUrl(const Value: string): string;
begin
  Result := FPath;
  if Pos('?', Result) > 0 then Result := Result + '&' else Result := Result + '?';
  if FQuery <> '' then Result := Result + FQuery;
  if Value <> '' then
  begin
    if FQuery <> '' then Result := Result + '&';
    Result := Result + UrlEncode(FPageName) + '=' + Value;
  end;
  if FFragment <> '' then Result := Result + '#' + UrlEncode(FFragment);
end;

function TAbstractPaginator.WithPath(const Path: string): TAbstractPaginator;
begin
  FPath := Path;
  Result := Self;
end;

function TAbstractPaginator.Appends(const Name, Value: string): TAbstractPaginator;
begin
  Result := Self;
  if Name = FPageName then Exit;
  if FQuery <> '' then FQuery := FQuery + '&';
  FQuery := FQuery + UrlEncode(Name) + '=' + UrlEncode(Value);
end;

function TAbstractPaginator.WithQueryString: TAbstractPaginator;
var
  Part, Name: string;
  Parts: TStringArray;
  C: Char;
  Ok: Boolean;
begin
  Result := Self;
  if QueryStringResolver = nil then Exit;
  Parts := QueryStringResolver().Split(['&']);
  for Part in Parts do
  begin
    Name := Part;
    if Pos('=', Name) > 0 then SetLength(Name, Pos('=', Name) - 1);
    if (Part = '') or (Name = FPageName) then Continue;
    { already encoded; anything that is not valid in a URL is not repeated }
    Ok := True;
    for C in Part do
      if C in [#0..#32, '"', '<', '>', '#', '\', #127..#255] then Ok := False;
    if not Ok then Continue;
    if FQuery <> '' then FQuery := FQuery + '&';
    FQuery := FQuery + Part;
  end;
end;

function TAbstractPaginator.Fragment(const Name: string): TAbstractPaginator;
begin
  FFragment := Name;
  Result := Self;
end;

function TAbstractPaginator.PreviousPageUrl: string;
begin
  Result := PreviousValue;
  if Result <> '' then Result := BuildUrl(Result);
end;

function TAbstractPaginator.NextPageUrl: string;
begin
  Result := NextValue;
  if Result <> '' then Result := BuildUrl(Result);
end;

function TAbstractPaginator.HasMorePages: Boolean;
begin
  Result := NextValue <> '';
end;

function TAbstractPaginator.OnFirstPage: Boolean;
begin
  Result := PreviousValue = '';
end;

function TAbstractPaginator.OnLastPage: Boolean;
begin
  Result := NextValue = '';
end;

function TAbstractPaginator.HasPages: Boolean;
begin
  Result := (PreviousValue <> '') or (NextValue <> '');
end;

function TAbstractPaginator.IsEmpty: Boolean;
begin
  Result := Count = 0;
end;

function TAbstractPaginator.IsNotEmpty: Boolean;
begin
  Result := Count > 0;
end;

{ TPaginator }

constructor TPaginator.Create(AItems: TObject; APerPage: Integer; APage: Int64; AMore: Boolean; const APageName: string);
begin
  inherited Create(AItems, APerPage, APageName);
  FPage := APage;
  FMore := AMore;
end;

function TPaginator.PreviousValue: string;
begin
  if FPage > 1 then Result := IntToStr(FPage - 1) else Result := '';
end;

function TPaginator.NextValue: string;
begin
  if FMore then Result := IntToStr(FPage + 1) else Result := '';
end;

function TPaginator.Url(Page: Int64): string;
begin
  if Page < 1 then Page := 1;
  Result := BuildUrl(IntToStr(Page));
end;

function TPaginator.FirstItem: Int64;
begin
  if Count = 0 then Result := 0 else Result := (FPage - 1) * FPerPage + 1;
end;

function TPaginator.LastItem: Int64;
begin
  if Count = 0 then Result := 0 else Result := FirstItem + Count - 1;
end;

function TPaginator.ToArray: TJson;
begin
  Result := Obj([
    'current_page', FPage,
    'current_page_url', Url(FPage),
    'data', FItems,
    'first_page_url', Url(1),
    'from', IntOrNull(FirstItem),
    'next_page_url', TextOrNull(NextPageUrl),
    'path', FPath,
    'per_page', FPerPage,
    'prev_page_url', TextOrNull(PreviousPageUrl),
    'to', IntOrNull(LastItem)]);
end;

function TPaginator.LinksArray: TJson;
begin
  Result := Obj(['first', Url(1), 'last', JsonNull, 'prev', TextOrNull(PreviousPageUrl), 'next', TextOrNull(NextPageUrl)]);
end;

function TPaginator.MetaArray: TJson;
begin
  Result := Obj([
    'current_page', FPage,
    'current_page_url', Url(FPage),
    'from', IntOrNull(FirstItem),
    'path', FPath,
    'per_page', FPerPage,
    'to', IntOrNull(LastItem)]);
end;

{ TLengthAwarePaginator }

constructor TLengthAwarePaginator.Create(AItems: TObject; ATotal: Int64; APerPage: Integer; APage: Int64; const APageName: string);
begin
  FTotal := ATotal;
  FLastPage := (ATotal + APerPage - 1) div APerPage;
  if FLastPage < 1 then FLastPage := 1;
  FOnEachSide := 3;
  inherited Create(AItems, APerPage, APage, APage < FLastPage, APageName);
end;

function TLengthAwarePaginator.OnEachSide(N: Integer): TLengthAwarePaginator;
begin
  if N < 0 then N := 0;
  FOnEachSide := N;
  Result := Self;
end;

{ same window as UrlWindow: start, "...", neighbors of the current page, "...", end }
function TLengthAwarePaginator.LinkCollection: TJson;

  procedure Edge(const Label_, Link: string; Page: Int64);
  begin
    Result.Add('', Obj(['url', TextOrNull(Link), 'label', Label_, 'page', IntOrNull(Page), 'active', False]));
  end;

  procedure Range(A, B: Int64);
  begin
    while A <= B do
    begin
      Result.Add('', Obj(['url', Url(A), 'label', IntToStr(A), 'page', A, 'active', A = FPage]));
      Inc(A);
    end;
  end;

  procedure Dots;
  begin
    Result.Add('', Obj(['url', JsonNull, 'label', '...', 'active', False]));
  end;

var
  Prev, Next: string;
  Window: Int64;
begin
  Result := TJson.New(jkArray);
  Prev := '&laquo; Previous';
  Next := 'Next &raquo;';
  if PaginationLabel <> nil then
  begin
    Prev := PaginationLabel(False);
    Next := PaginationLabel(True);
  end;
  Edge(Prev, PreviousPageUrl, FPage - 1);
  Window := FOnEachSide + 4;
  if FLastPage < FOnEachSide * 2 + 8 then Range(1, FLastPage)
  else if FPage <= Window then
  begin
    Range(1, Window + FOnEachSide);
    Dots;
    Range(FLastPage - 1, FLastPage);
  end
  else if FPage > FLastPage - Window then
  begin
    Range(1, 2);
    Dots;
    Range(FLastPage - (Window + FOnEachSide - 1), FLastPage);
  end
  else
  begin
    Range(1, 2);
    Dots;
    Range(FPage - FOnEachSide, FPage + FOnEachSide);
    Dots;
    Range(FLastPage - 1, FLastPage);
  end;
  if FMore then Edge(Next, NextPageUrl, FPage + 1) else Edge(Next, '', 0);
end;

function TLengthAwarePaginator.ToArray: TJson;
begin
  Result := Obj([
    'current_page', FPage,
    'data', FItems,
    'first_page_url', Url(1),
    'from', IntOrNull(FirstItem),
    'last_page', FLastPage,
    'last_page_url', Url(FLastPage),
    'links', LinkCollection,
    'next_page_url', TextOrNull(NextPageUrl),
    'path', FPath,
    'per_page', FPerPage,
    'prev_page_url', TextOrNull(PreviousPageUrl),
    'to', IntOrNull(LastItem),
    'total', FTotal]);
end;

function TLengthAwarePaginator.LinksArray: TJson;
begin
  Result := Obj(['first', Url(1), 'last', Url(FLastPage), 'prev', TextOrNull(PreviousPageUrl), 'next', TextOrNull(NextPageUrl)]);
end;

function TLengthAwarePaginator.MetaArray: TJson;
begin
  Result := Obj([
    'current_page', FPage,
    'from', IntOrNull(FirstItem),
    'last_page', FLastPage,
    'links', LinkCollection,
    'path', FPath,
    'per_page', FPerPage,
    'to', IntOrNull(LastItem),
    'total', FTotal]);
end;

{ TCursorPaginator }

constructor TCursorPaginator.Create(AItems: TObject; APerPage: Integer; const APrevious, ANext, ACursorName: string);
begin
  inherited Create(AItems, APerPage, ACursorName);
  FPrevious := APrevious;
  FNext := ANext;
end;

function TCursorPaginator.PreviousValue: string;
begin
  Result := FPrevious;
end;

function TCursorPaginator.NextValue: string;
begin
  Result := FNext;
end;

function TCursorPaginator.ToArray: TJson;
begin
  Result := Obj([
    'data', FItems,
    'path', FPath,
    'per_page', FPerPage,
    'next_cursor', TextOrNull(FNext),
    'next_page_url', TextOrNull(NextPageUrl),
    'prev_cursor', TextOrNull(FPrevious),
    'prev_page_url', TextOrNull(PreviousPageUrl)]);
end;

function TCursorPaginator.MetaArray: TJson;
begin
  Result := Obj(['path', FPath, 'per_page', FPerPage, 'next_cursor', TextOrNull(FNext), 'prev_cursor', TextOrNull(FPrevious)]);
end;

end.
