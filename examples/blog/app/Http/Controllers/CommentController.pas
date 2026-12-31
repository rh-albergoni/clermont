unit CommentController;

{$mode delphi}{$H+}

interface

uses
  Clermont.Http, Clermont.Routing, Post, StoreCommentRequest;

type
  TCommentController = class(TController)
  public
    function Store(Request: TStoreCommentRequest; Post: TPost): TObject;
  end;

implementation

uses
  User, Comment, CommentResource;

function TCommentController.Store(Request: TStoreCommentRequest; Post: TPost): TObject;
var
  Comment: TComment;
begin
  Comment := TComment.Make(Request.Validated);
  Comment.PostId := Post.Id;
  Comment.UserId := Request.User<TUser>.Id;
  Comment.Save;
  Result := TCommentResource.Make(Comment.Load('user'));
end;

end.
