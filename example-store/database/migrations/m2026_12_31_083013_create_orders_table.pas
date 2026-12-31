unit m2026_12_31_083013_create_orders_table;

{$mode delphi}{$H+}

interface

uses
  Clermont.Migration;

type
  TCreateOrdersTable = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

implementation

procedure TCreateOrdersTable.Up;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('orders');
  Table.Id;
  Table.ForeignId('user_id').Constrained;
  Table.ForeignId('customer_id').Constrained;
  Table.Enum('status', ['pending', 'paid', 'sent', 'canceled']).Default('pending');
  Table.Decimal('total', 12, 2).Default(0);
  Table.Str('tracking', 40).Nullable;
  Table.Timestamps;
  Table.Index(['status', 'created_at']);
end;

procedure TCreateOrdersTable.Down;
begin
  Schema.DropIfExists('orders');
end;

initialization
  RegisterMigration('2026_12_31_083013_create_orders_table', TCreateOrdersTable);

end.
