unit Report;

{$mode delphi}{$H+}

interface

uses
  Clermont.Orm, Clermont.Serializer;

type
  { the database stores the item name }
  TReportStatus = (waiting, done, failed);

  TReport = class;

  TReport = class(TModel<TReport>)
  private
    FId: Int64;
    FTitle: string;
    FFailures: Integer;
    FStatus: TReportStatus;
    FAttempts: Integer;
    FContent: string;
    FCreatedAt: TDateTime;
    FUpdatedAt: TDateTime;
  protected
    class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Title: string read FTitle write FTitle;
    property Failures: Integer read FFailures write FFailures;
    property Status: TReportStatus read FStatus write FStatus;
    property Attempts: Integer read FAttempts write FAttempts;
    property Content: string read FContent write FContent;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
  end;

implementation

class procedure TReport.Configure(Model: TModelInfo);
begin
  { failures: how many times the job breaks before it works, so you can watch it try again }
  Model.Fillable(['title', 'failures']);
end;

initialization
  RegisterTypes([TReport]);

end.
