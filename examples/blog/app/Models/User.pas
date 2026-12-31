unit User;

{$mode delphi}{$H+}

interface

uses
  Clermont.Orm, Clermont.Serializer;

type
  TUser = class;

  TUser = class(TModel<TUser>)
  private
    FId: Int64;
    FName, FEmail, FPassword: string;
    FCreatedAt, FUpdatedAt: TDateTime;
  protected
    class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Email: string read FEmail write FEmail;
    property Password: string read FPassword write FPassword;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
  end;

implementation

class procedure TUser.Configure(Model: TModelInfo);
begin
  Model.Fillable(['name', 'email', 'password']);
  Model.Hidden(['password']);
  Model.Casts(['password', 'hashed']);
end;

{ lets the model go into job lists and receive notifications through the queue }
initialization
  RegisterTypes([TUser]);

end.
