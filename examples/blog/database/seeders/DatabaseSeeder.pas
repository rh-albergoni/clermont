unit DatabaseSeeder;

{$mode delphi}{$H+}

interface

uses
  Clermont.Seeder;

type
  TDatabaseSeeder = class(TSeeder)
  public
    procedure Run; override;
  end;

implementation

uses
  User, Post, Tag, UserFactory, PostFactory;

{ demo accounts, both with the password secret-123 }
procedure TDatabaseSeeder.Run;
var
  Anna, Beth: TUser;
  Post: TPost;
begin
  Anna := TUserFactory.New.Create(['name', 'Anna', 'email', 'anna@example.com']);
  Beth := TUserFactory.New.Create(['name', 'Beth', 'email', 'beth@example.com']);
  Post := TPostFactory.New.Create(['user_id', Anna.Id, 'title', 'Why I like Pascal', 'body', 'It is easy to read.']);
  Post.TagsQuery.Attach(TTag.FirstOrCreate(['name', 'pascal']).Id);
  TPostFactory.New.Count(24).Create(['user_id', Beth.Id]);
end;

initialization
  RegisterSeeder(TDatabaseSeeder);

end.
