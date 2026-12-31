unit PostResource;

{$mode delphi}{$H+}

interface

uses
  Clermont.Json, Clermont.Resources, Post;

type
  TPostResource = class(TResource<TPost>)
  protected
    function ToArray: TJson; override;
  end;

implementation

uses
  TagResource, CommentResource;

function TPostResource.ToArray: TJson;
begin
  Result := Obj([
    'id', Model.Id,
    'title', Model.Title,
    'body', Model.Body,
    'author', Model.User.Name,
    'tags', TTagResource.Collection(Model.Tags),
    'comments', TCommentResource.Collection(WhenLoaded('comments')),   { left out of the list }
    'created_at', Model.CreatedAt]);
end;

end.
