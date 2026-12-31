{ Base class of the Feature tests: whatever applies to all of them goes here. }
unit TestCase;

{$mode delphi}{$H+}

interface

uses
  Clermont.Testing;

type
  TTestCase = class(Clermont.Testing.TTestCase)
  public
    { each test runs in a transaction, rolled back at the end }
    function Traits: TTestTraits; override;
  end;

implementation

function TTestCase.Traits: TTestTraits;
begin
  Result := [RefreshDatabase];
end;

end.
