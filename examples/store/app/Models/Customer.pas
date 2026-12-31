unit Customer;

{$mode delphi}{$H+}

interface

uses
  Clermont.Orm, Clermont.Serializer;

type
  TCustomer = class;

  TCustomer = class(TModel<TCustomer>)
  private
    FId: Int64;
    FName, FEmail, FDocument, FPhone, FCity, FUf: string;
    FCreatedAt, FUpdatedAt, FDeletedAt: TDateTime;
  protected
    class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Email: string read FEmail write FEmail;
    property Document: string read FDocument write FDocument;
    property Phone: string read FPhone write FPhone;
    property City: string read FCity write FCity;
    property Uf: string read FUf write FUf;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
    property DeletedAt: TDateTime read FDeletedAt write FDeletedAt;
  end;

implementation

class procedure TCustomer.Configure(Model: TModelInfo);
begin
  Model.Fillable(['name', 'email', 'document', 'phone', 'city', 'uf']);
  Model.SoftDeletes;
end;

initialization
  RegisterTypes([TCustomer]);

end.
