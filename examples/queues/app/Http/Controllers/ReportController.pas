unit ReportController;

{$mode delphi}{$H+}

interface

uses
  Clermont.Http, Clermont.Json, Clermont.Routing, Report, StoreReportRequest;

type
  TReportController = class(TController)
  public
    function Store(Request: TStoreReportRequest): TObject;
    function Show(Report: TReport): TObject;
  end;

implementation

uses
  GenerateReport;

{ answers right away with 202: the work happens later, in queue:work }
function TReportController.Store(Request: TStoreReportRequest): TObject;
var
  Report: TReport;
begin
  Report := TReport.New(Request.Validated);
  TGenerateReport.Create(Report).Dispatch;
  Result := Response.Json(Report, 202);
end;

function TReportController.Show(Report: TReport): TObject;
begin
  Result := Report;
end;

end.
