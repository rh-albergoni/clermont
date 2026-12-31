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
    FName, FEmail, FPassword, FRememberToken: string;
    FAdmin: Boolean;
    FEmailVerifiedAt, FCreatedAt, FUpdatedAt: TDateTime;
  protected
    class procedure Configure(M: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Email: string read FEmail write FEmail;
    property EmailVerifiedAt: TDateTime read FEmailVerifiedAt write FEmailVerifiedAt;
    property Password: string read FPassword write FPassword;
    property RememberToken: string read FRememberToken write FRememberToken;
    property Admin: Boolean read FAdmin write FAdmin;   { not in Fillable: nobody can promote themselves through /register }
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
  end;

implementation

class procedure TUser.Configure(M: TModelInfo);
begin
  M.Fillable(['name', 'email', 'password']);
  M.Hidden(['password', 'remember_token']);
  M.Casts(['password', 'hashed']);
end;

{ lets the model go into job lists and receive notifications through the queue }
initialization
  RegisterTypes([TUser]);

end.
