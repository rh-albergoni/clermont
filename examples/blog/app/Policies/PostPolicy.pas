unit PostPolicy;

{$mode delphi}{$H+}

interface

uses
  Clermont.Gate, User, Post;

type
  { everyone reads, any user writes, and only the author changes or deletes }
  TPostPolicy = class(TPolicy<TUser, TPost>)
  public
    function New(User: TUser): TAccessResponse; override;
    function Update(User: TUser; Post: TPost): TAccessResponse; override;
    function Delete(User: TUser; Post: TPost): TAccessResponse; override;
  end;

implementation

function TPostPolicy.New(User: TUser): TAccessResponse;
begin
  Result := True;
end;

function TPostPolicy.Update(User: TUser; Post: TPost): TAccessResponse;
begin
  Result := Post.UserId = User.Id;
end;

function TPostPolicy.Delete(User: TUser; Post: TPost): TAccessResponse;
begin
  Result := Post.UserId = User.Id;
end;

initialization
  RegisterPolicy(TPostPolicy);

end.
