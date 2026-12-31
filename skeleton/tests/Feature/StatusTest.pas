unit StatusTest;

{$mode delphi}{$H+}

interface

uses
  Clermont.Testing, TestCase;

type
  TStatusTest = class(TTestCase)
  published
    procedure TestServerIsUp;
    procedure TestStatusShowsAppName;
    procedure TestMissingRouteReturns404;
  end;

implementation

uses
  Clermont.Config;

procedure TStatusTest.TestServerIsUp;
begin
  Get('/up').AssertOk;
end;

procedure TStatusTest.TestStatusShowsAppName;
begin
  GetJson('/api/status')
    .AssertOk
    .AssertJsonPath('name', Config('app.name'))
    .AssertJsonStructure(['time']);
end;

procedure TStatusTest.TestMissingRouteReturns404;
begin
  GetJson('/api/does-not-exist').AssertNotFound;
end;

initialization
  RegisterTest(TStatusTest);

end.
