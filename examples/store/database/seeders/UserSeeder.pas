unit UserSeeder;

{$mode delphi}{$H+}

interface

uses
  Clermont.Seeder;

type
  TUserSeeder = class(TSeeder)
  public
    procedure Run; override;
  end;

implementation

uses
  UserFactory;

{ demo accounts: change the passwords before you deploy }
procedure TUserSeeder.Run;
begin
  TUserFactory.New.Admin.Create(['name', 'Administrator', 'email', 'admin@store.test']);
  TUserFactory.New.Create(['name', 'Seller', 'email', 'seller@store.test']);
end;

initialization
  RegisterSeeder(TUserSeeder);

end.
