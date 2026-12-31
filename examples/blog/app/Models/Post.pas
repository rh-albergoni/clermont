unit Post;

{$mode delphi}{$H+}

interface

uses
  Clermont.Orm, Clermont.Serializer, User, Comment, Tag;

type
  TPost = class;

  TPost = class(TModel<TPost>)
  private
    FId: Int64;
    FUserId: Int64;
    FTitle: string;
    FBody: string;
    FCreatedAt: TDateTime;
    FUpdatedAt: TDateTime;
    FUser: TUser;
    FComments: TCollection<TComment>;
    FTags: TCollection<TTag>;
  protected
    class procedure Configure(Model: TModelInfo); override;
  public
    function CommentsQuery: TQuery<TComment>;
    function TagsQuery: TQuery<TTag>;
  published
    property Id: Int64 read FId write FId;
    property UserId: Int64 read FUserId write FUserId;
    property Title: string read FTitle write FTitle;
    property Body: string read FBody write FBody;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
    property User: TUser read FUser;
    property Comments: TCollection<TComment> read FComments;
    property Tags: TCollection<TTag> read FTags;
  end;

implementation

class procedure TPost.Configure(Model: TModelInfo);
begin
  { User and Comments need nothing here: the properties already declare them }
  Model.Fillable(['title', 'body']);
  Model.BelongsToMany('Tags', TTag);   { post_tag table }
end;

function TPost.CommentsQuery: TQuery<TComment>;
begin
  Result := Related<TComment>('comments');
end;

function TPost.TagsQuery: TQuery<TTag>;
begin
  Result := Related<TTag>('tags');
end;

initialization
  RegisterTypes([TPost]);

end.
