{ Signature of the test command, shared by the project tool (which compiles) and the test program (which runs). }
unit Clermont.Testing.Options;

{$mode objfpc}{$H+}

interface

const
  TestSignature = 'test {path?* : Files or folders in tests/} {--filter= : Only tests whose Class::Method matches the expression}' +
    ' {--testsuite= : Feature, Unit...} {--stop-on-failure : Stop at the first failure} {--parallel : Split the classes among processes}' +
    ' {--p|processes= : How many processes (default: one per core)} {--recreate-databases : Recreate the --parallel databases}' +
    ' {--leaks : Compile in debug, repeat the tests and report those that leak memory}';
  TestDescription = 'Run the tests in tests/';

implementation

end.
