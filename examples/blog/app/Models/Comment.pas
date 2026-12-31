unit Comment;

{$mode delphi}{$H+}

interface

uses
  Clermont.Orm, Clermont.Serializer, User;

type
  TComment = class;

  TComment = class(TModel<TComment>)
  private
    FId: Int64;
    FPostId: Int64;
    FUserId: Int64;
    FBody: string;
    FCreatedAt: TDateTime;
    FUpdatedAt: TDateTime;
    FUser: TUser;
  protected
    class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property PostId: Int64 read FPostId write FPostId;
    property UserId: Int64 read FUserId write FUserId;
    property Body: string read FBody write FBody;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
    property User: TUser read FUser;
  end;

implementation

class procedure TComment.Configure(Model: TModelInfo);
begin
  { PostId and UserId are filled in by the code, never by the client }
  Model.Fillable(['body']);
end;

initialization
  RegisterTypes([TComment]);

end.
