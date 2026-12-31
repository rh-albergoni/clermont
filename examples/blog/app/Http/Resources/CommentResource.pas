unit CommentResource;

{$mode delphi}{$H+}

interface

uses
  Clermont.Json, Clermont.Resources, Comment;

type
  TCommentResource = class(TResource<TComment>)
  protected
    function ToArray: TJson; override;
  end;

implementation

function TCommentResource.ToArray: TJson;
begin
  Result := Obj([
    'id', Model.Id,
    'author', Model.User.Name,
    'body', Model.Body,
    'created_at', Model.CreatedAt]);
end;

end.
