{ Base class of the Feature tests: whatever applies to all of them goes here. }
unit TestCase;

{$mode delphi}{$H+}

interface

uses
  Clermont.Testing;

type
  TTestCase = class(Clermont.Testing.TTestCase)
  protected
    procedure SetUp; override;
  end;

implementation

procedure TTestCase.SetUp;
begin
  inherited SetUp;
end;

end.
