unit HelloTest;

{$mode delphi}{$H+}

interface

uses
  Clermont.Testing;

type
  THelloTest = class(TTestCase)
  published
    procedure TestGreetsTheWorld;
    procedure TestGreetsByName;
  end;

implementation

procedure THelloTest.TestGreetsTheWorld;
begin
  GetJson('/api/hello').AssertOk.AssertJsonPath('message', 'Hello, world!');
end;

procedure THelloTest.TestGreetsByName;
begin
  GetJson('/api/hello?name=Anna').AssertOk.AssertJsonPath('message', 'Hello, Anna!');
end;

initialization
  RegisterTest(THelloTest);

end.
