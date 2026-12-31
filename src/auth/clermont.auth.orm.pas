{ User provider based on a model. config/auth.pas:  AuthModel('users', TUser) }
unit Clermont.Auth.Orm;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Contracts, Clermont.Config, Clermont.Db.Driver, Clermont.Orm, Clermont.Auth.Core;

type
  { orm driver. Global scopes and soft deletes apply: a deleted user cannot log in }
  TOrmUserProvider = class(TUserProvider)
  private
    FModel: TModelClass;
    FPassword: string;
  public
    constructor Create(const AName: string); override;
    function RetrieveById(const Id: string): TAuthenticatable; override;
    function RetrieveByCredentials(const Credentials: TCredentials): TAuthenticatable; override;
    function GetAuthIdentifier(User: TAuthenticatable): string; override;
    function GetAuthPassword(User: TAuthenticatable): string; override;
    function Handles(User: TAuthenticatable): Boolean; override;
    function GetAttribute(User: TAuthenticatable; const Column: string): TDbValue; override;
    function HasAttribute(User: TAuthenticatable; const Column: string): Boolean; override;
    function UpdateAttributes(User: TAuthenticatable; const Pairs: array of TDbValue; const OldPassword: string = ''): Boolean; override;
    function MorphType: string; override;
    property Model: TModelClass read FModel;
  end;

{ sets the model of a provider. Call it in config/auth.pas }
procedure AuthModel(const Provider: string; Model: TModelClass);

implementation

var
  Models: array of record Provider: string; Cls: TModelClass; end;

procedure AuthModel(const Provider: string; Model: TModelClass);
var
  Last: Integer;
begin
  Last := High(Models);
  while (Last >= 0) and (Models[Last].Provider <> Provider) do Dec(Last);
  if Last < 0 then
  begin
    Last := Length(Models);
    SetLength(Models, Last + 1);
  end;
  Models[Last].Provider := Provider;
  Models[Last].Cls := Model;
  Config.Put('auth.providers.' + Provider + '.driver', 'orm');
  Config.Put('auth.providers.' + Provider + '.model', Model.ClassName);
end;

constructor TOrmUserProvider.Create(const AName: string);
var
  I: Integer;
begin
  inherited Create(AName);
  for I := 0 to High(Models) do
    if Models[I].Provider = AName then FModel := Models[I].Cls;
  if FModel = nil then
    raise EAuth.CreateFmt('Provider %s has no model: use AuthModel(''%0:s'', TUser) in config/auth.pas', [AName]);
  FPassword := PasswordColumn;
end;

function TOrmUserProvider.RetrieveById(const Id: string): TAuthenticatable;
begin
  Result := TModelQuery.CreateFor(FModel).FetchKey(Id, False);
end;

function TOrmUserProvider.RetrieveByCredentials(const Credentials: TCredentials): TAuthenticatable;
var
  ModelQuery: TModelQuery;
  I: Integer;
begin
  if Credentials = nil then Exit(nil);
  ModelQuery := TModelQuery.CreateFor(FModel);
  for I := 0 to High(Credentials) do ModelQuery.DoWhere('AND', Credentials[I].Name, '=', Credentials[I].Value);
  Result := ModelQuery.FetchFirst(False);
end;

function TOrmUserProvider.GetAuthIdentifier(User: TAuthenticatable): string;
begin
  Result := (User as TModelBase).KeyValue.AsText;
end;

function TOrmUserProvider.GetAuthPassword(User: TAuthenticatable): string;
begin
  if (User as TModelBase).IsNull(FPassword) then Result := ''
  else Result := TModelBase(User).GetAttribute(FPassword).AsText;
end;

function TOrmUserProvider.Handles(User: TAuthenticatable): Boolean;
begin
  Result := User is FModel;
end;

function TOrmUserProvider.GetAttribute(User: TAuthenticatable; const Column: string): TDbValue;
begin
  if not HasAttribute(User, Column) or TModelBase(User).IsNull(Column) then Result := DbNull
  else Result := TModelBase(User).GetAttribute(Column);
end;

function TOrmUserProvider.HasAttribute(User: TAuthenticatable; const Column: string): Boolean;
begin
  Result := (User as TModelBase).Info.PropOf(Column) >= 0;
end;

function TOrmUserProvider.UpdateAttributes(User: TAuthenticatable; const Pairs: array of TDbValue; const OldPassword: string): Boolean;
var
  Instance: TModelBase;
  ModelQuery: TModelQuery;
  I: Integer;
begin
  Instance := User as TModelBase;
  if OldPassword <> '' then
  begin
    { the condition must go in the same UPDATE }
    ModelQuery := TModelQuery.CreateFor(FModel);
    ModelQuery.DoWhereKey(Instance.KeyValue);
    ModelQuery.DoWhere('AND', FPassword, '=', OldPassword);
    Result := ModelQuery.Update(Pairs) > 0;
    if Result then Instance.Refresh;
    Exit;
  end;
  for I := 0 to Length(Pairs) div 2 - 1 do
    if Pairs[I * 2 + 1].IsNull then Instance.SetNull(Pairs[I * 2].Text) else Instance.SetAttribute(Pairs[I * 2].Text, Pairs[I * 2 + 1]);
  Result := Instance.Save;
end;

function TOrmUserProvider.MorphType: string;
begin
  Result := FModel.GetMorphClass;
end;

initialization
  Auth.ExtendProvider('orm', TOrmUserProvider);

end.
