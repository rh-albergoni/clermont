{ Seeders:
    TDatabaseSeeder = class(TSeeder) public procedure Run; override; end;
    procedure TDatabaseSeeder.Run; begin Call([TUserSeeder, TOrderSeeder]); end;
    initialization RegisterSeeder(TDatabaseSeeder); }
unit Clermont.Seeder;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Scope, Clermont.Db, Clermont.Factory;

type
  ESeeder = class(Exception);

  TSeeder = class;
  TSeederClass = class of TSeeder;

  TSeeder = class
  private
    procedure Invoke;
  protected
    { Each seeder runs in its own scope: its memory is released when it finishes }
    procedure Call(const Classes: array of TSeederClass; Silent: Boolean = False);
    procedure CallSilent(const Classes: array of TSeederClass);
    { skips the ones already run in this db:seed }
    procedure CallOnce(const Classes: array of TSeederClass);
  public
    constructor Create; virtual;
    procedure Run; virtual; abstract;
    { Return True to silence model events, including in seeders called from here.
      Depends on ModelAdapter (Clermont.Factory) }
    function WithoutModelEvents: Boolean; virtual;
  end;

{ the seeder unit registers itself in its initialization }
procedure RegisterSeeder(Seeder: TSeederClass);
{ accepts UserSeeder or TUserSeeder; nil if there is none }
function FindSeeder(const Name: string): TSeederClass;
{ like db:seed: a seeder and everything it calls }
procedure RunSeeder(Seeder: TSeederClass);

implementation

uses
  Clermont.Db.Cli;

var
  List: array of TSeederClass;

threadvar
  Called: array of TSeederClass;

procedure RegisterSeeder(Seeder: TSeederClass);
begin
  if FindSeeder(Seeder.ClassName) <> nil then raise ESeeder.Create('Duplicate seeder: ' + Seeder.ClassName);
  SetLength(List, Length(List) + 1);
  List[High(List)] := Seeder;
end;

function FindSeeder(const Name: string): TSeederClass;
var
  I: Integer;
begin
  for I := 0 to High(List) do
    if SameText(List[I].ClassName, Name) or SameText(List[I].ClassName, 'T' + Name) then Exit(List[I]);
  Result := nil;
end;

constructor TSeeder.Create;
begin
end;

function TSeeder.WithoutModelEvents: Boolean;
begin
  Result := False;
end;

procedure TSeeder.Invoke;
var
  Mute: Boolean;
begin
  Mute := WithoutModelEvents;
  if Mute then MuteModelEvents(True);
  BeginScope;
  try
    Run;
  finally
    EndScope;
    if Mute then MuteModelEvents(False);
  end;
end;

procedure TSeeder.Call(const Classes: array of TSeederClass; Silent: Boolean);
var
  I: Integer;
  Seeder: TSeeder;
  Began: Int64;
begin
  for I := 0 to High(Classes) do
  begin
    Seeder := Classes[I].Create;
    try
      if not Silent then CliTwoColumns(Seeder.ClassName, Paint('RUNNING', pcYellow, True));
      Began := MicrosecondsNow;
      Seeder.Invoke;
      if not Silent then
      begin
        CliTwoColumns(Seeder.ClassName, Paint(IntToStr((MicrosecondsNow - Began) div 1000) + ' ms', pcGray) + ' ' +
          Paint('DONE', pcGreen, True));
        CliLine;
      end;
    finally
      Seeder.Free;
    end;
    SetLength(Called, Length(Called) + 1);
    Called[High(Called)] := Classes[I];
  end;
end;

procedure TSeeder.CallSilent(const Classes: array of TSeederClass);
begin
  Call(Classes, True);
end;

procedure TSeeder.CallOnce(const Classes: array of TSeederClass);
var
  I, K: Integer;
  Seen: Boolean;
begin
  for I := 0 to High(Classes) do
  begin
    Seen := False;
    for K := 0 to High(Called) do Seen := Seen or (Called[K] = Classes[I]);
    if not Seen then Call([Classes[I]]);
  end;
end;

procedure RunSeeder(Seeder: TSeederClass);
var
  NewSeeder: TSeeder;
begin
  Called := nil;
  if ModelAdapter <> nil then ModelAdapter.Unguard(True);
  try
    NewSeeder := Seeder.Create;
    try
      NewSeeder.Invoke;
    finally
      NewSeeder.Free;
    end;
  finally
    Called := nil;
    if ModelAdapter <> nil then ModelAdapter.Unguard(False);
  end;
end;

end.
