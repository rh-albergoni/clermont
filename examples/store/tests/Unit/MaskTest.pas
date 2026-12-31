unit MaskTest;

{$mode delphi}{$H+}

interface

uses
  Clermont.Testing;

type
  TMaskTest = class(TTestCase)
  published
    procedure TestStripsPunctuation;
    procedure TestKeepsLettersOfNewCnpj;
  end;

implementation

uses
  Mask;

procedure TMaskTest.TestStripsPunctuation;
begin
  AssertEquals('52998224725', WithoutMask('529.982.247-25'));
  AssertEquals('', WithoutMask(''));
end;

procedure TMaskTest.TestKeepsLettersOfNewCnpj;
begin
  AssertEquals('12ABC34501DE35', WithoutMask('12.abc.345/01de-35'));
end;

initialization
  RegisterTest(TMaskTest);

end.
