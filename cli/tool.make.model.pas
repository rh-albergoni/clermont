{ make:model and make:resource }
unit Tool.Make.Model;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Json, Clermont.Contracts, Clermont.Console, Clermont.Db.Driver, Tool.Project, Tool.Generator;

type
  TMakeModel = class(TGeneratorCommand)
  private
    function Wants(const Name: string): Boolean;
  protected
    function Kind: string; override;
    function Stub: string; override;
    function Folder: string; override;
    function ExtraSignature: string; override;
    procedure Prepare; override;
    procedure Done; override;
  public
    function CommandName: string; override;
  end;

  TMakeResource = class(TGeneratorCommand)
  protected
    function Kind: string; override;
    function Stub: string; override;
    function Folder: string; override;
    function ExtraSignature: string; override;
    procedure Prepare; override;
  public
    function CommandName: string; override;
  end;

implementation

function TMakeModel.CommandName: string; begin Result := 'make:model'; end;
function TMakeModel.Kind: string; begin Result := 'Model'; end;
function TMakeModel.Stub: string; begin Result := 'model'; end;
function TMakeModel.Folder: string; begin Result := 'app/Models'; end;

function TMakeModel.ExtraSignature: string;
begin
  Result := '{--a|all : Migration, factory, seeder, policy, resource controller and requests} {--c|controller : Controller}' +
    ' {--f|factory : Factory} {--m|migration : Migration} {--policy : Policy} {--s|seed : Seeder}' +
    ' {--r|resource : Resource controller} {--api : Resource controller} {--R|requests : FormRequests for the controller}';
end;

function TMakeModel.Wants(const Name: string): Boolean;
begin
  Result := HasOption(Name) or HasOption('all');
end;

procedure TMakeModel.Prepare;
begin
  { policy requested by name but its generator is missing: warns before creating anything }
  if HasOption('policy') and not Cli.Has('make:policy') then
    Fail('--policy needs the authorization module, which is not in this framework yet');
  Replace('table', PluralName(SnakeCase(UnitName)));
end;

procedure TMakeModel.Done;
var
  Failed: Boolean;

  procedure Make(const Command: string; const Args: array of string);
  begin
    if Call(Command, Args) <> 0 then Failed := True;
  end;

begin
  Failed := False;
  if Wants('migration') then Make('make:migration', ['create_' + PluralName(SnakeCase(UnitName)) + '_table']);
  if Wants('factory') then Make('make:factory', [UnitName + 'Factory', '--model=' + UnitName]);
  if Wants('seed') then Make('make:seeder', [UnitName + 'Seeder']);
  if Wants('policy') then
    if Cli.Has('make:policy') then Make('make:policy', [UnitName + 'Policy', '--model=' + UnitName])
    else Warn('Policy not created: the authorization module is missing.');
  if Wants('requests') then Make('make:controller', [UnitName + 'Controller', '--model=' + UnitName, '--requests'])
  else if Wants('resource') or HasOption('api') then Make('make:controller', [UnitName + 'Controller', '--model=' + UnitName])
  else if HasOption('controller') then Make('make:controller', [UnitName + 'Controller']);
  if Failed then Fail('Not everything was created: see the messages above.');
end;

function TMakeResource.CommandName: string; begin Result := 'make:resource'; end;
function TMakeResource.Kind: string; begin Result := 'Resource'; end;
function TMakeResource.Stub: string; begin Result := 'resource'; end;
function TMakeResource.Folder: string; begin Result := 'app/Http/Resources'; end;
function TMakeResource.ExtraSignature: string; begin Result := '{--m|model= : Model; by default taken from the name}'; end;

procedure TMakeResource.Prepare;
var
  Text: string;
begin
  Text := StudlyCase(Option('model'));
  if Text = '' then
  begin
    Text := UnitName;
    if (Length(Text) > 8) and (Copy(Text, Length(Text) - 7, 8) = 'Resource') then SetLength(Text, Length(Text) - 8);
  end;
  if not ValidName(Text) or (Text = UnitName) then Fail('Provide the model: --model=Customer');
  if FindUnit(Text) = '' then Warn('The unit ' + Text + ' does not exist in app/Models yet; create it before you compile.');
  Replace('model', Text);
  Replace('modelClass', 'T' + Text);
end;

initialization
  Cli.Add([TMakeModel, TMakeResource]);

end.
