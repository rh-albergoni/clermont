unit m0001_01_01_000003_create_jobs_table;

{$mode delphi}{$H+}

interface

uses
  Clermont.Migration;

type
  TCreateJobsTable = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

implementation

procedure TCreateJobsTable.Up;
var
  Table: TBlueprint;
begin
  Table := Schema.Create('jobs');
  Table.Id;
  Table.Str('queue').Index;
  Table.LongText('payload');
  Table.UnsignedSmallInteger('attempts');
  Table.UnsignedInteger('reserved_at').Nullable;
  Table.UnsignedInteger('available_at');
  Table.UnsignedInteger('created_at');

  Table := Schema.Create('job_batches');
  Table.Str('id').Primary;
  Table.Str('name');
  Table.Integer('total_jobs');
  Table.Integer('pending_jobs');
  Table.Integer('failed_jobs');
  Table.LongText('failed_job_ids');
  Table.MediumText('options').Nullable;
  Table.Integer('cancelled_at').Nullable;
  Table.Integer('created_at');
  Table.Integer('finished_at').Nullable;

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

procedure TCreateJobsTable.Down;
begin
  Schema.DropIfExists('jobs');
  Schema.DropIfExists('job_batches');
  Schema.DropIfExists('failed_jobs');
end;

initialization
  RegisterMigration('0001_01_01_000003_create_jobs_table', TCreateJobsTable);

end.
