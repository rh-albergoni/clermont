{ API routes. They all get the /api prefix. }
unit Api;

{$mode delphi}{$H+}

interface

procedure ApiRoutes;

implementation

uses
  Clermont.Routing, ReportController, StoreReportRequest, Report;

procedure ApiRoutes;
var
  Reports: TReportController;
begin
  Reports := Route.Controller<TReportController>;
  Route.Post<TStoreReportRequest>('/reports', Reports.Store).Name('reports.store');
  Route.Get<TReport>('/reports/{report}', Reports.Show).Name('reports.show');
end;

end.
