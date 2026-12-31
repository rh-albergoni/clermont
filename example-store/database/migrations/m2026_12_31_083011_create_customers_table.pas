unit m2026_12_31_083011_create_customers_table;

{$mode delphi}{$H+}

interface

uses
  Clermont.Migration;

type
  TCreateCustomersTable = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

implementation

procedure TCreateCustomersTable.Up;
var
  T: TBlueprint;
begin
  T := Schema.Create('customers');
  T.Id;
  T.Str('name', 120).Index;
  T.Str('email').Unique;
  T.Str('document', 18).Unique;
  T.Str('phone', 20).Nullable;
  T.Str('city', 80).Nullable;
  T.Char('uf', 2).Nullable;
  T.Timestamps;
  T.SoftDeletes;
end;

procedure TCreateCustomersTable.Down;
begin
  Schema.DropIfExists('customers');
end;

initialization
  RegisterMigration('2026_12_31_083011_create_customers_table', TCreateCustomersTable);

end.
