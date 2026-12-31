{ Base class of the Feature tests: whatever applies to all of them goes here. }
unit TestCase;

{$mode delphi}{$H+}

interface

uses
  Clermont.Testing;

type
  TTestCase = class(Clermont.Testing.TTestCase)
  public
    { the worker has its own connection and would not see a transaction: the tables are emptied instead }
    function Traits: TTestTraits; override;
  end;

implementation

function TTestCase.Traits: TTestTraits;
begin
  Result := [DatabaseTruncation];
end;

end.
