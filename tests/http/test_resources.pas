{ API Resources, pagination and serialization. Needs a test MySQL server in the DB_* variables. DROPS and recreates the s_* tables. }
program test_resources;

{$mode delphi}{$H+}

uses
  {$ifdef unix}cthreads, cwstring,{$endif}
  Classes, SysUtils, Clermont.Scope, Clermont.Nullable, Clermont.Json, Clermont.Contracts, Clermont.Db.Driver, Clermont.Db.MySql, Clermont.Db, Clermont.Query,
  Clermont.Pagination, Clermont.Orm, Clermont.Resources;

type
  TAuthor = class; TBook = class; TTheme = class;
  TAuthor = class(TModel<TAuthor>)
  private FId: Int64; FName: string; FInvoice: TNullable<Double>; FCreatedAt: TDateTime; FBooks: TCollection<TBook>;
  protected class procedure Configure(M: TModelInfo); override;
  public property Invoice: TNullable<Double> read FInvoice write FInvoice;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property Books: TCollection<TBook> read FBooks;
  end;
  TBook = class(TModel<TBook>)
  private FId, FAuthorId: Int64; FTitle: string; FPrice: Currency; FAuthor: TAuthor; FThemes: TCollection<TTheme>;
  protected class procedure Configure(M: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property AuthorId: Int64 read FAuthorId write FAuthorId;
    property Title: string read FTitle write FTitle;
    property Price: Currency read FPrice write FPrice;
    property Author: TAuthor read FAuthor;
    property Themes: TCollection<TTheme> read FThemes;
  end;
  TTheme = class(TModel<TTheme>)
  private FId: Int64; FName: string;
  protected class procedure Configure(M: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
  end;

  TThemeResource = class(TResource<TTheme>)
  protected function ToArray: TJson; override;
  end;
  TAuthorResource = class(TResource<TAuthor>)
  protected
    function ToArray: TJson; override;
    function HowManyBooks: TJsonValue;
  end;
  TBookResource = class(TResource<TBook>)
  protected function ToArray: TJson; override;
  end;
  TFullAuthor = class(TAuthorResource)
  protected function WithData: TJson; override;
  end;
  TAuthorCollection = class(TResourceCollection)
  protected
    class function Collects: TResourceClass; override;
    function ToArray: TJson; override;
    function PaginationInformation(Paginated, Default: TJson): TJson; override;
  end;
  TRaw = class(TResource<TAuthor>) end;

var
  Failures: Integer = 0;
  Admin: Boolean = False;

procedure Ok(C: Boolean; const N: string; const Extra: string = '');
begin
  if C then WriteLn('ok    ', N)
  else begin WriteLn('FAILURE ', N, '  ', Extra); Inc(Failures); end;
end;
procedure Equal(const Got, Expected, N: string); begin Ok(Got = Expected, N, #10'   got     ' + Got + #10'   expected ' + Expected); end;

class procedure TAuthor.Configure(M: TModelInfo); begin M.Table('s_authors'); M.Unguarded; M.Nullable<Double>('Invoice', TAuthor(nil).FInvoice); end;
class procedure TBook.Configure(M: TModelInfo); begin M.Table('s_books'); M.Unguarded; M.BelongsToMany('Themes', TTheme).Table('s_book_theme').WithPivot(['weight']); end;
class procedure TTheme.Configure(M: TModelInfo); begin M.Table('s_themes'); M.Unguarded; end;

function TAuthorResource.ToArray: TJson;
begin
  Result := Obj([
    'id', Model.Id,
    'name', Model.Name,
    'invoice', WhenNotNull(Model.Invoice),
    'secret', When(Admin, 'x'),
    'role', When(Admin, 'admin', 'common'),
    MergeWhen(Admin, ['a', 1, 'b', Model.CreatedAt]),
    'books', TBookResource.Collection(WhenLoaded('books')),
    'books_count', WhenCounted('books'),
    'biggest', WhenAggregated('books', 'price', 'max'),
    'has_book', WhenExistsLoaded('books'),
    'howMany', WhenLoadedDo('books', HowManyBooks)]);
end;
function TAuthorResource.HowManyBooks: TJsonValue; begin Result := Model.Books.Count; end;
function TBookResource.ToArray: TJson;
begin
  Result := Obj(['id', Model.Id, 'title', Model.Title, 'price', Model.Price, 'author', TAuthorResource.Make(WhenLoaded('author')), 'themes', TThemeResource.Collection(WhenLoaded('themes'))]);
end;
function TThemeResource.ToArray: TJson; begin Result := Obj(['name', Model.Name, 'weight', WhenPivotLoaded('s_book_theme', 'weight')]); end;
function TFullAuthor.WithData: TJson; begin Result := Obj(['meta', Obj(['key', 'value'])]); end;
class function TAuthorCollection.Collects: TResourceClass; begin Result := TAuthorResource; end;
function TAuthorCollection.ToArray: TJson; begin Result := Obj(['data', Items, 'links', Obj(['self', 'link'])]); end;
function TAuthorCollection.PaginationInformation(Paginated, Default: TJson): TJson; begin Default.Find('links').Add('custom', TJson.New(jkString, 'https://x')); Result := Default; end;

function Path: string; begin Result := 'http://x.com/authors'; end;

procedure All;
var A: TAuthor; L: TBook; S, S2: string; B: Boolean; D: TDateTime; R: TResourceBase; J: TJson; I: Integer;
begin
  A := TAuthor.New(['name', 'Twain', 'invoice', 9.5]); TAuthor.New(['name', 'Clarice']);
  A.Related<TBook>('books').NewMany([['title', 'Dom', 'price', 10], ['title', 'Quincy', 'price', 20.5]]);
  TTheme.New(['name', 'romance']); L := TBook.First; L.Related<TTheme>('themes').Attach(1, ['weight', 7]);

  Equal(TAuthorResource.Make(TAuthor.Find(1)).ToJson, '{"data":{"id":1,"name":"Twain","invoice":9.5,"role":"common"}}', 'resource with a wrapper and conditional fields');
  Equal(TAuthorResource.Make(TAuthor.Find(2)).ToJson, '{"data":{"id":2,"name":"Clarice","role":"common"}}', 'whenNotNull');
  Admin := True; J := ParseJson(TAuthorResource.Make(TAuthor.Find(2)).ToJson).Find('data'); Ok((J.Find('secret').AsString = 'x') and (J.Find('a').AsString = '1') and (Pos('Z', J.Find('b').AsString) = 27) and (J.Find('role').AsString = 'admin'), 'when and mergeWhen', J.AsString); Admin := False;
  Equal(TAuthorResource.Make(TAuthor.Include('books.themes').WithCount('books').WithMax('books', 'price').WithExists('books').Find(1)).ToJson,
    '{"data":{"id":1,"name":"Twain","invoice":9.5,"role":"common","books":[{"id":1,"title":"Dom","price":10,"themes":[{"name":"romance","weight":7}]},{"id":2,"title":"Quincy","price":20.5,"themes":[]}],"books_count":2,"biggest":20.5,"has_book":true,"howMany":2}}', 'relations, count, aggregate and pivot');
  Equal(TBookResource.Make(TBook.Include('author').Find(1)).ToJson, '{"data":{"id":1,"title":"Dom","price":10,"author":{"id":1,"name":"Twain","invoice":9.5,"role":"common"}}}', 'a resource inside a resource has no wrapper');
  L := TBook.New(['title', 'loose']); Equal(TBookResource.Make(TBook.Include('author').Find(L.Id)).ToJson, '{"data":{"id":3,"title":"loose","price":0,"author":null}}', 'loaded empty relation = null');
  Equal(TAuthorResource.Collection(TAuthor.OrderBy('id').Get).ToJson, '{"data":[{"id":1,"name":"Twain","invoice":9.5,"role":"common"},{"id":2,"name":"Clarice","role":"common"}]}', 'collection');
  Equal(TAuthorResource.Collection(TAuthor.Where('id', 0).Get).ToJson, '{"data":[]}', 'empty collection');
  Equal(TFullAuthor.Make(TAuthor.Find(2)).Additional(['version', 2, 'meta', Obj(['more', True])]).ToJson, '{"data":{"id":2,"name":"Clarice","role":"common"},"meta":{"key":"value","more":true},"version":2}', 'with and additional together');
  Ok(Pos('"name":"Twain"', TRaw.Make(A).ToJson) > 0, 'resource without ToArray uses the model JSON');

  CurrentPathResolver := Path;
  Equal(TAuthorResource.Collection(TAuthor.OrderBy('id').Paginate(1)).ToJson, '{"data":[{"id":1,"name":"Twain","invoice":9.5,"role":"common"}],"links":{"first":"http://x.com/authors?page=1","last":"http://x.com/authors?page=2","prev":null,"next":"http://x.com/authors?page=2"},' +
    '"meta":{"current_page":1,"from":1,"last_page":2,"links":[{"url":null,"label":"&laquo; Previous","page":null,"active":false},{"url":"http://x.com/authors?page=1","label":"1","page":1,"active":true},{"url":"http://x.com/authors?page=2","label":"2","page":2,"active":false},{"url":"http://x.com/authors?page=2","label":"Next &raquo;","page":2,"active":false}],' +
    '"path":"http://x.com/authors","per_page":1,"to":1,"total":2}}', 'paginate in a resource: data, links and meta');
  Equal(TThemeResource.Collection(TTheme.SimplePaginate(5)).ToJson, '{"data":[{"name":"romance"}],"links":{"first":"http://x.com/authors?page=1","last":null,"prev":null,"next":null},"meta":{"current_page":1,"current_page_url":"http://x.com/authors?page=1","from":1,"path":"http://x.com/authors","per_page":5,"to":1}}', 'simplePaginate in a resource');
  Equal(TThemeResource.Collection(TTheme.CursorPaginate(5)).ToJson, '{"data":[{"name":"romance"}],"links":{"first":null,"last":null,"prev":null,"next":null},"meta":{"path":"http://x.com/authors","per_page":5,"next_cursor":null,"prev_cursor":null}}', 'cursorPaginate in a resource');
  S := TAuthorCollection.Make(TAuthor.OrderBy('id').Paginate(1)).ToJson; J := ParseJson(S); Ok((J.Find('data').Count = 1) and (J.Find('links').Find('self').AsString = 'link') and (J.Find('links').Find('custom').AsString = 'https://x') and (J.Find('links').Find('first').Kind = jkString) and (J.Find('data')[0].Find('role') <> nil), 'custom collection without a double wrapper', S);
  Equal(TResourceCollection.Make(Db.Table('s_themes').Select(['id']).Paginate(5)).ToJson.Substring(0, 19), '{"data":[{"id":1}],', 'rows without a model');

  TResourceBase.WithoutWrapping;
  Equal(TAuthorResource.Make(TAuthor.Find(2)).ToJson, '{"id":2,"name":"Clarice","role":"common"}', 'withoutWrapping');
  Equal(TAuthorResource.Collection(TAuthor.Where('id', 2).Get).ToJson, '[{"id":2,"name":"Clarice","role":"common"}]', 'collection without a wrapper');
  Ok(Pos('{"data":[', TAuthorResource.Collection(TAuthor.Paginate(1)).ToJson) = 1, 'a page always has data');
  TResourceBase.Wrap('author'); Ok(Pos('{"author":{', TAuthorResource.Make(A).ToJson) = 1, 'wrapper with another name'); TResourceBase.Wrap('data');

  Ok((TAuthorResource.Make(A).ResponseStatus = 201) and (TAuthorResource.Make(TAuthor.Find(1)).ResponseStatus = 200) and (TAuthorResource.Make(A).Status(202).ResponseStatus = 202), '201 for a newly created record');
  R := TAuthorResource.Make(A).Header('X-One', '1').Header('X-Two', '2'); Ok(R.ResponseHeaders = 'X-One: 1'#13#10'X-Two: 2', 'headers');
  B := False; try R.Header('X', 'a'#13#10'Set-Cookie: b'); except on EResource do B := True; end; Ok(B, 'line break in a header is rejected');
  Ok(TObject(R) is TBindable, 'HTTP receives it as TBindable');
  Equal(ObjectToJson(Obj(['message', 'ok', 'author', TAuthorResource.Make(TAuthor.Find(2))])), '{"message":"ok","author":{"id":2,"name":"Clarice","role":"common"}}', 'resource inside Obj');

  { --- dates --- }
  D := EncodeDate(2026, 12, 31) + EncodeTime(22, 30, 5, 0); A.CreatedAt := D;
  S := FormatDateTime('yyyy-mm-dd"T"hh:nn:ss', D - AppUtcOffset(D) / 1440) + '.000000Z'; Ok(Pos('"created_at":"' + S + '"', A.ToJson) > 0, 'date in ISO 8601 UTC', A.ToJson);
  A.Save; S2 := TAuthor.Where('id', 1).ToJson; Ok(Pos(S, S2) > 0, 'and in the direct ToJson', S2);
  TAuthor.Make(['created_at', S]); Ok(Abs(TAuthor.Make(['created_at', S]).CreatedAt - D) < 1 / 86400000, 'date round trip');
  B := True; for I := 0 to 40000 do begin D := 1 + I * 0.7312345; S := ObjectToJson(Obj(['d', D])); S2 := '{"d":"' + FormatDateTime('yyyy-mm-dd"T"hh:nn:ss.zzz', D - AppUtcOffset(D) / 1440) + '000Z"}'; if S <> S2 then begin B := False; Break; end; end; Ok(B, 'date checked against FormatDateTime for 40 thousand values', S + ' ' + S2);
end;

procedure ShiftTimeZone; begin end;
function MinusThree(L: TDateTime): Integer; begin Result := -180; end;

begin
  SetMultiByteConversionCodePage(CP_UTF8);
  Db.ConfigureFromEnv;
  BeginScope;
  Db.Statement('DROP TABLE IF EXISTS s_authors, s_books, s_themes, s_book_theme');
  Db.Statement('CREATE TABLE s_authors (id bigint auto_increment primary key, name varchar(50), invoice double, created_at datetime)');
  Db.Statement('CREATE TABLE s_books (id bigint auto_increment primary key, author_id bigint, title varchar(50), price decimal(10,2))');
  Db.Statement('CREATE TABLE s_themes (id bigint auto_increment primary key, name varchar(50))');
  Db.Statement('CREATE TABLE s_book_theme (book_id bigint, theme_id bigint, weight int)');
  All;
  AppUtcOffset := MinusThree; Equal(ObjectToJson(Obj(['d', EncodeDate(2026, 12, 31) + 0.9375])), '{"d":"2027-01-01T01:30:00.000000Z"}', 'application time zone');
  EndScope;
  ReleaseThreadScope;
  WriteLn(Failures, ' failure(s)');
  if Failures > 0 then Halt(1);
end.
