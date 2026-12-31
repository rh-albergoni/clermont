{ Adds the database commands to Clermont: ./app migrate --step. Fw.Database already includes this unit.
  They also work from inside the app: Clermont.Call('migrate', ['--force']). }
unit Fw.Db.Register;

{$mode objfpc}{$H+}

interface

implementation

uses
  Fw.Db.Commands, Fw.Console.Cli;

initialization
  RegisterCli(DbCommands);

end.
