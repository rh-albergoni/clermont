unit PostController;

{$mode delphi}{$H+}

interface

uses
  Clermont.Http, Clermont.Routing, Post, StorePostRequest, UpdatePostRequest, SearchPostRequest;

type
  TPostController = class(TApiController<TPost, TStorePostRequest, TUpdatePostRequest>)
  private
    procedure SaveTags(Post: TPost; Request: TRequest);
    function Complete(Post: TPost): TObject;
  public
    { a name of its own: the Index of TApiController takes a TRequest, and the search has rules }
    function Search(Request: TSearchPostRequest): TObject;
    function Store(Request: TStorePostRequest): TObject; override;
    function Show(Post: TPost): TObject; override;
    function Update(Request: TUpdatePostRequest; Post: TPost): TObject; override;
    function Delete(Post: TPost): TObject; override;
  end;

implementation

uses
  Clermont.Json, Clermont.Orm, User, Tag, PostResource;

{ GET /posts?search=text&tag=pascal&page=2. Include brings the authors and tags of the whole page in 2 queries }
function TPostController.Search(Request: TSearchPostRequest): TObject;
var
  Query: TQuery<TPost>;
  Text: string;
begin
  Query := TPost.Include('user').Include('tags').Latest('id');
  Text := Request.Query('search');
  if Text <> '' then
    Query.WhereGroup.WhereLike('title', '%' + Text + '%').OrWhereLike('body', '%' + Text + '%').EndGroup;
  if Request.Filled('tag') then Query.WhereHas('tags', TTag.Where('name', Request.Query('tag')));
  Result := TPostResource.Collection(Query.Paginate(10).WithQueryString);
end;

{ creates the tags that do not exist yet and leaves the post with exactly these }
procedure TPostController.SaveTags(Post: TPost; Request: TRequest);
var
  Ids: array of TPivotItem;
  Name: TJson;
begin
  if not Request.Has('tags') then Exit;
  Ids := nil;
  for Name in Request.Json('tags') do
  begin
    SetLength(Ids, Length(Ids) + 1);
    Ids[High(Ids)] := TTag.FirstOrCreate(['name', Name.AsString]).Id;
  end;
  Post.TagsQuery.Sync(Ids);
end;

function TPostController.Complete(Post: TPost): TObject;
begin
  Result := TPostResource.Make(Post.Load('user').Load('tags').Load('comments.user'));
end;

function TPostController.Store(Request: TStorePostRequest): TObject;
var
  Post: TPost;
begin
  Post := TPost.Make(Request.Validated);
  Post.UserId := Request.User<TUser>.Id;   { the author is always who is logged in }
  Post.Save;
  SaveTags(Post, Request);
  Result := Complete(Post);
end;

function TPostController.Show(Post: TPost): TObject;
begin
  Result := Complete(Post);
end;

function TPostController.Update(Request: TUpdatePostRequest; Post: TPost): TObject;
begin
  Post.Update(Request.Validated);
  SaveTags(Post, Request);
  Result := Complete(Post);
end;

function TPostController.Delete(Post: TPost): TObject;
begin
  Post.Delete;
  Result := nil;
end;

end.
