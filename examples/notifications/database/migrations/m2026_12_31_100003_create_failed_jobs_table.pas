unit m2026_12_31_100003_create_failed_jobs_table;

{$mode delphi}{$H+}

interface

uses
  Clermont.Migration;

type
  TCreateFailedJobsTable = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

implementation

procedure TCreateFailedJobsTable.Up;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('failed_jobs');
  Table.Id;
  Table.Str('uuid').Unique;
  Table.Str('connection');
  Table.Str('queue');
  Table.LongText('payload');
  Table.LongText('exception');
  Table.Timestamp('failed_at').UseCurrent;
  Table.Index(['connection', 'queue', 'failed_at']);
end;

procedure TCreateFailedJobsTable.Down;
begin
  Schema.DropIfExists('failed_jobs');
end;

initialization
  RegisterMigration('2026_12_31_100003_create_failed_jobs_table', TCreateFailedJobsTable);

end.
