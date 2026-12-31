unit PostTest;

{$mode delphi}{$H+}

interface

uses
  Clermont.Testing, TestCase;

type
  TPostTest = class(TTestCase)
  published
    procedure TestSearchAndTag;
    procedure TestPagesHaveTenPosts;
    procedure TestListDoesNotQueryPerPost;
    procedure TestWritesWithTags;
    procedure TestOnlyTheAuthorChanges;
    procedure TestCommentAppearsInThePost;
  end;

implementation

uses
  SysUtils, Clermont.Json, User, Post, Tag, UserFactory, PostFactory;

procedure TPostTest.TestSearchAndTag;
var
  Post: TPost;
begin
  Post := TPostFactory.New.Create(['title', 'Why I like Pascal']);
  Post.TagsQuery.Attach(TTag.New(['name', 'pascal']).Id);
  TPostFactory.New.Create(['title', 'Something else', 'body', 'Nothing here']);
  GetJson('/api/posts?search=like').AssertOk.AssertJsonCount(1, 'data').AssertJsonPath('data.0.id', Post.Id);
  GetJson('/api/posts?tag=pascal').AssertJsonCount(1, 'data').AssertJsonPath('data.0.tags.0.name', 'pascal');
  GetJson('/api/posts?tag=other').AssertJsonCount(0, 'data');
end;

procedure TPostTest.TestPagesHaveTenPosts;
begin
  TPostFactory.New.Count(12).Create;
  GetJson('/api/posts').AssertOk.AssertJsonCount(10, 'data').AssertJsonPath('meta.total', 12);
  GetJson('/api/posts?page=2').AssertJsonCount(2, 'data');
end;

{ one query for the total, one for the posts, one for the authors and one for the tags }
procedure TPostTest.TestListDoesNotQueryPerPost;
begin
  TPostFactory.New.Count(5).Create;
  ExpectsDatabaseQueryCount(4);
  GetJson('/api/posts').AssertJsonCount(5, 'data');
end;

procedure TPostTest.TestWritesWithTags;
begin
  ActingAs(TUserFactory.New.Create(['name', 'Anna']), 'tokens');
  PostJson('/api/posts', ['title', 'Hello', 'body', 'First post', 'tags', ListOf(['news', 'pascal'])])
    .AssertCreated
    .AssertJsonPath('data.author', 'Anna')
    .AssertJsonCount(2, 'data.tags');
  AssertDatabaseCount('post_tag', 2);
end;

procedure TPostTest.TestOnlyTheAuthorChanges;
var
  Post: TPost;
  Path: string;
begin
  Post := TPostFactory.New.Create;
  Path := '/api/posts/' + IntToStr(Post.Id);
  ActingAs(TUserFactory.New.Create, 'tokens');
  PutJson(Path, ['title', 'Mine now']).AssertForbidden;
  DeleteJson(Path).AssertForbidden;
  ActingAs(TUser.Find(Post.UserId), 'tokens');
  PutJson(Path, ['title', 'Better title']).AssertOk.AssertJsonPath('data.title', 'Better title');
  DeleteJson(Path).AssertNoContent;
  AssertDatabaseMissing(TPost, ['id', Post.Id]);
end;

procedure TPostTest.TestCommentAppearsInThePost;
var
  Path: string;
begin
  Path := '/api/posts/' + IntToStr(TPostFactory.New.Create.Id);
  PostJson(Path + '/comments', ['body', 'Nice!']).AssertUnauthorized;
  ActingAs(TUserFactory.New.Create(['name', 'Beth']), 'tokens');
  PostJson(Path + '/comments', ['body', 'Nice!']).AssertCreated;
  GetJson(Path).AssertOk.AssertJsonPath('data.comments.0.author', 'Beth').AssertJsonPath('data.comments.0.body', 'Nice!');
end;

initialization
  RegisterTest(TPostTest);

end.
