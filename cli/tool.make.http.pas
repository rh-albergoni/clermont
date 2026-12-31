{ make:controller, make:middleware, make:request, make:provider, make:command, make:exception }
unit Tool.Make.Http;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Contracts, Clermont.Config, Clermont.Console, Tool.Project, Tool.Generator;

type
  TMakeController = class(TGeneratorCommand)
  private
    FStub, FModel, FStore, FUpdate: string;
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

  TMakeMiddleware = class(TGeneratorCommand)
  protected
    function Kind: string; override;
    function Stub: string; override;
    function Folder: string; override;
  public
    function CommandName: string; override;
  end;

  TMakeRequest = class(TGeneratorCommand)
  protected
    function Kind: string; override;
    function Stub: string; override;
    function Folder: string; override;
  public
    function CommandName: string; override;
  end;

  TMakeProvider = class(TGeneratorCommand)
  protected
    function Kind: string; override;
    function Stub: string; override;
    function Folder: string; override;
  public
    function CommandName: string; override;
  end;

  TMakeCommand = class(TGeneratorCommand)
  protected
    function Kind: string; override;
    function Stub: string; override;
    function Folder: string; override;
    function ExtraSignature: string; override;
    procedure Prepare; override;
  public
    function CommandName: string; override;
  end;

  TMakeException = class(TGeneratorCommand)
  protected
    function Kind: string; override;
    function Stub: string; override;
    function Folder: string; override;
    procedure Prepare; override;
  public
    function CommandName: string; override;
  end;

implementation

{ ---- make:controller ---- }

function TMakeController.CommandName: string; begin Result := 'make:controller'; end;
function TMakeController.Kind: string; begin Result := 'Controller'; end;
function TMakeController.Stub: string; begin Result := FStub; end;
function TMakeController.Folder: string; begin Result := 'app/Http/Controllers'; end;

function TMakeController.ExtraSignature: string;
begin
  Result := '{--api : Index, Store, Show, Update and Delete} {--r|resource : Same as --api} {--m|model= : Model of the resource}' +
    ' {--R|requests : Also create StoreXRequest and UpdateXRequest} {--parent= : Parent model, for a nested resource} {--i|invokable : Single action}';
end;

procedure TMakeController.Prepare;
var
  Guess, Parent: string;
begin
  FStub := 'controller';
  if HasOption('invokable') then
  begin
    FStub := 'controller.invokable';
    Exit;
  end;
  FModel := StudlyCase(Option('model'));
  if not (HasOption('api') or HasOption('resource') or HasOption('requests') or HasOption('parent') or (FModel <> '')) then Exit;
  { CustomerController -> Customer }
  if FModel = '' then
  begin
    Guess := UnitName;
    if Copy(Guess, Length(Guess) - 9, 10) = 'Controller' then SetLength(Guess, Length(Guess) - 10);
    if FindUnit(Guess) = '' then
      Fail('Provide the model: --model=Customer (could not find the unit ' + Guess + ')');
    FModel := Guess;
  end;
  if not ValidName(FModel) then Fail('Invalid model: ' + FModel);
  if FindUnit(FModel) = '' then Warn('The unit ' + FModel + ' does not exist in app/Models yet; create it before you compile.');
  FStub := 'controller.api';
  Parent := StudlyCase(Option('parent'));
  if Parent <> '' then
  begin
    if not ValidName(Parent) then Fail('Invalid model: ' + Parent);
    FStub := 'controller.nested';
    Replace('parent', Parent);
    Replace('parentClass', 'T' + Parent);
  end;
  Replace('model', FModel);
  Replace('modelClass', 'T' + FModel);
  if HasOption('requests') then
  begin
    FStore := 'Store' + FModel + 'Request';
    FUpdate := 'Update' + FModel + 'Request';
    Replace('storeClass', 'T' + FStore);
    Replace('updateClass', 'T' + FUpdate);
    Replace('requestUnits', ', ' + FStore + ', ' + FUpdate);
    Replace('data', 'Request.Validated');
  end
  else
  begin
    Replace('storeClass', 'TRequest');
    Replace('updateClass', 'TRequest');
    Replace('requestUnits', '');
    Replace('data', 'Request.All');
  end;
end;

procedure TMakeController.Done;
var
  Item: string;
begin
  if FStore <> '' then
    for Item in TStringArray.Create(FStore, FUpdate) do
      if FindUnit(Item) = '' then Call('make:request', [Item]) else Comment(Item + ' already exists; kept.');
end;

{ ---- the others ---- }

function TMakeMiddleware.CommandName: string; begin Result := 'make:middleware'; end;
function TMakeMiddleware.Kind: string; begin Result := 'Middleware'; end;
function TMakeMiddleware.Stub: string; begin Result := 'middleware'; end;
function TMakeMiddleware.Folder: string; begin Result := 'app/Http/Middleware'; end;

function TMakeRequest.CommandName: string; begin Result := 'make:request'; end;
function TMakeRequest.Kind: string; begin Result := 'Request'; end;
function TMakeRequest.Stub: string; begin Result := 'request'; end;
function TMakeRequest.Folder: string; begin Result := 'app/Http/Requests'; end;

function TMakeProvider.CommandName: string; begin Result := 'make:provider'; end;
function TMakeProvider.Kind: string; begin Result := 'Provider'; end;
function TMakeProvider.Stub: string; begin Result := 'provider'; end;
function TMakeProvider.Folder: string; begin Result := 'app/Providers'; end;

function TMakeCommand.CommandName: string; begin Result := 'make:command'; end;
function TMakeCommand.Kind: string; begin Result := 'Command'; end;
function TMakeCommand.Stub: string; begin Result := 'command'; end;
function TMakeCommand.Folder: string; begin Result := 'app/Console/Commands'; end;
function TMakeCommand.ExtraSignature: string; begin Result := '{--command= : Name in the terminal, e.g. mail:send}'; end;

procedure TMakeCommand.Prepare;
var
  Command: string;
  Character: Char;
  I: Integer;
begin
  Command := Option('command');
  if Command = '' then
  begin
    { SendEmails -> app:send-emails }
    Command := 'app:';
    for I := 1 to Length(UnitName) do
      if UnitName[I] in ['A'..'Z'] then
      begin
        if I > 1 then Command := Command + '-';
        Command := Command + LowerCase(UnitName[I]);
      end
      else
        Command := Command + UnitName[I];
  end;
  for Character in Command do
    if not (Character in ['a'..'z', 'A'..'Z', '0'..'9', ':', '-', '_', '.']) then Fail('Invalid command name: ' + Command);
  Replace('command', Command);
end;

function TMakeException.CommandName: string; begin Result := 'make:exception'; end;
function TMakeException.Kind: string; begin Result := 'Exception'; end;
function TMakeException.Stub: string; begin Result := 'exception'; end;
function TMakeException.Folder: string; begin Result := 'app/Exceptions'; end;

{ in Pascal, exceptions start with E }
procedure TMakeException.Prepare;
begin
  Replace('exceptionClass', 'E' + UnitName);
end;

initialization
  Cli.Add([TMakeController, TMakeMiddleware, TMakeRequest, TMakeProvider, TMakeCommand, TMakeException]);

end.
