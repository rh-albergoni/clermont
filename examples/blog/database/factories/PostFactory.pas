unit PostFactory;

{$mode delphi}{$H+}

interface

uses
  Clermont.Factory, Post;

type
  TPostFactory = class(TFactory<TPost>)
  public
    procedure Definition(Model: TPost); override;
  end;

implementation

uses
  UserFactory;

procedure TPostFactory.Definition(Model: TPost);
begin
  Model.UserId := ParentId(TUserFactory);   { a new author, unless the test gives one }
  Model.Title := Faker.Sentence;
  Model.Body := Faker.Paragraph;
end;

end.
