unit ExampleTest;

{$mode delphi}{$H+}

interface

uses
  Fw.Testing;

type
  TExampleTest = class(TTestCase)
  published
    procedure TestTrueIsTrue;
  end;

implementation

procedure TExampleTest.TestTrueIsTrue;
begin
  AssertTrue(True);
end;

initialization
  RegisterTest(TExampleTest);

end.
