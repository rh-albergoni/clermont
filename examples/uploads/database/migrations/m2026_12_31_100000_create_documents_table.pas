unit m2026_12_31_100000_create_documents_table;

{$mode delphi}{$H+}

interface

uses
  Clermont.Migration;

type
  TCreateDocumentsTable = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

implementation

procedure TCreateDocumentsTable.Up;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('documents');
  Table.Id;
  Table.Str('name');
  Table.Str('path');
  Table.UnsignedBigInteger('size');
  Table.Timestamps;
end;

procedure TCreateDocumentsTable.Down;
begin
  Schema.DropIfExists('documents');
end;

initialization
  RegisterMigration('2026_12_31_100000_create_documents_table', TCreateDocumentsTable);

end.
