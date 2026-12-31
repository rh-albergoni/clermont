{ Base of the make:* commands. A new generator needs a stubs/NAME.stub file and a class
  like the ones in tool.make.http.pas, registered in the initialization of its unit (which goes in the uses of tool.pas). }
unit Tool.Generator;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Clermont.Contracts, Clermont.Config, Clermont.Console, Clermont.Commands.Local, Tool.Project;

type
  { Creates a unit from a stub. In the stub, {{ unit }} and {{ class }} are already filled in }
  TGeneratorCommand = class(TCommand)
  private
    FPairs: TStringArray;
    FUnit, FSub: string;
  protected
    { 'Controller': used in messages }
    function Kind: string; virtual; abstract;
    { file in stubs, without .stub }
    function Stub: string; virtual; abstract;
    { 'app/Http/Controllers' }
    function Folder: string; virtual; abstract;
    { its own options, in signature format }
    function ExtraSignature: string; virtual;
    { checks the options and sets the markers with Replace }
    procedure Prepare; virtual;
    { after saving (e.g. to generate other files) }
    procedure Done; virtual;
    { value of {{ Mark }} in the stub }
    procedure Replace(const Mark, Value: string);
    { unit name: 'CustomerController' }
    property UnitName: string read FUnit write FUnit;
  public
    { 'make:controller' }
    function CommandName: string; virtual; abstract;
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

  TStubPublishCommand = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

{ stub text: the one in the project's stubs/ wins over the one shipped with the framework }
function LoadStub(const Name: string): string;
{ replaces the {{ marker }} and saves. Error if any is left }
procedure RenderStub(const StubName, Target: string; const Pairs: array of string; Force: Boolean);
{ 'customer', 'store_customer' -> 'Customer', 'StoreCustomer' }
function StudlyCase(const Text: string): string;
{ a letter followed by letters, numbers and _ }
function ValidName(const Text: string): Boolean;

implementation

function StudlyCase(const Text: string): string;
var
  Character: Char;
  Up: Boolean;
begin
  Result := '';
  Up := True;
  for Character in Text do
    if Character in ['_', '-', ' '] then Up := True
    else
    begin
      if Up then Result := Result + UpCase(Character) else Result := Result + Character;
      Up := False;
    end;
end;

function ValidName(const Text: string): Boolean;
var
  Character: Char;
begin
  if (Text = '') or (Length(Text) > 100) or not (Text[1] in ['A'..'Z', 'a'..'z']) then Exit(False);
  for Character in Text do
    if not (Character in ['A'..'Z', 'a'..'z', '0'..'9', '_']) then Exit(False);
  Result := True;
end;

{ names that would generate a unit that does not compile, or that would hide a Free Pascal one }
function CheckUnitName(const Text: string): string;
const
  Reserved: array[0..67] of string = ('and', 'array', 'as', 'asm', 'begin', 'case', 'class', 'const', 'constructor', 'destructor',
    'dispinterface', 'div', 'do', 'downto', 'else', 'end', 'except', 'exports', 'file', 'finalization', 'finally', 'for', 'function',
    'goto', 'if', 'implementation', 'in', 'inherited', 'initialization', 'inline', 'interface', 'is', 'label', 'library', 'mod',
    'nil', 'not', 'object', 'of', 'on', 'operator', 'or', 'out', 'packed', 'procedure', 'program', 'property', 'raise', 'record', 'repeat',
    'resourcestring', 'self', 'set', 'shl', 'shr', 'string', 'then', 'threadvar', 'to', 'try', 'type', 'unit', 'until', 'uses', 'var',
    'while', 'with', 'xor');
  Taken: array[0..19] of string = ('system', 'sysutils', 'classes', 'types', 'typinfo', 'math', 'variants', 'process', 'dateutils',
    'strutils', 'contnrs', 'sockets', 'unix', 'baseunix', 'base64', 'zstream', 'inifiles', 'syncobjs', 'objpas', 'autoload');
var
  Item: string;
begin
  Result := '';
  for Item in Reserved do
    if CompareText(Item, Text) = 0 then Exit(Text + ' is a Pascal reserved word; choose another name.');
  for Item in Taken do
    if CompareText(Item, Text) = 0 then Exit(Text + ' is the name of a Free Pascal unit; choose another name.');
end;

function LoadStub(const Name: string): string;
begin
  if FileExists(BasePath('stubs/' + Name + '.stub')) then Result := ReadFile(BasePath('stubs/' + Name + '.stub'))
  else if FileExists(FrameworkPath('stubs/' + Name + '.stub')) then Result := ReadFile(FrameworkPath('stubs/' + Name + '.stub'))
  else raise EConsole.Create('Stub not found: ' + Name + '.stub');
end;

procedure RenderStub(const StubName, Target: string; const Pairs: array of string; Force: Boolean);
var
  Text: string;
  I: Integer;
begin
  if FileExists(Target) and not Force then
    raise EConsole.Create(ExtractRelativePath(BasePath, Target) + ' already exists. Use --force to replace it.');
  Text := LoadStub(StubName);
  for I := 0 to Length(Pairs) div 2 - 1 do
    Text := StringReplace(Text, '{{ ' + Pairs[I * 2] + ' }}', Pairs[I * 2 + 1], [rfReplaceAll]);
  I := Pos('{{ ', Text);
  if I > 0 then raise EConsole.CreateFmt('%s.stub uses an unknown marker: %s', [StubName, Copy(Text, I, 40)]);
  if not ForceDirectories(ExtractFilePath(Target)) then
    raise EConsole.Create('Could not create ' + ExtractFilePath(Target));
  WriteFile(Target, Text);
end;

{ TGeneratorCommand }

function TGeneratorCommand.ExtraSignature: string;
begin
  Result := '';
end;

procedure TGeneratorCommand.Prepare;
begin
end;

procedure TGeneratorCommand.Done;
begin
end;

procedure TGeneratorCommand.Replace(const Mark, Value: string);
begin
  SetLength(FPairs, Length(FPairs) + 2);
  FPairs[High(FPairs) - 1] := Mark;
  FPairs[High(FPairs)] := Value;
end;

function TGeneratorCommand.Signature: string;
begin
  Result := CommandName + ' {name : Name; may include a subfolder, e.g. Admin/' + Kind + '} ' + ExtraSignature +
    ' {--force : Replace it if it already exists}';
end;

function TGeneratorCommand.Description: string;
begin
  Result := 'Create a new ' + Kind;
end;

function TGeneratorCommand.Handle: Integer;
var
  Name, Target, Other, Part: string;
  Position: Integer;
begin
  RequireProject;
  Name := StringReplace(Argument('name'), '\', '/', [rfReplaceAll]);
  Position := LastDelimiter('/', Name);
  FSub := Copy(Name, 1, Position);
  FUnit := Copy(Name, Position + 1, MaxInt);
  if CompareText(ExtractFileExt(FUnit), '.pas') = 0 then FUnit := ChangeFileExt(FUnit, '');
  FUnit := StudlyCase(FUnit);
  if not ValidName(FUnit) then Fail('Invalid name: ' + Argument('name') + '. Use letters, numbers and _, e.g. CustomerController');
  if CheckUnitName(FUnit) <> '' then Fail(CheckUnitName(FUnit));
  if FSub <> '' then
    for Part in Copy(FSub, 1, Length(FSub) - 1).Split(['/']) do
      if not ValidName(Part) then Fail('Invalid subfolder: ' + FSub);
  Prepare;
  Target := Folder + '/' + FSub + FUnit + '.pas';
  Other := FindUnit(FUnit);
  if (Other <> '') and (Other <> Target) then
    Fail(Format('A unit named %s already exists in %s; in Pascal the name must be unique within the project.', [FUnit, Other]));
  Replace('unit', FUnit);
  Replace('class', 'T' + FUnit);
  RenderStub(Stub, BasePath(Target), FPairs, HasOption('force'));
  Info(Kind + ' created: ' + Target);
  Done;
  Result := 0;
end;

{ TStubPublishCommand }

function TStubPublishCommand.Signature: string;
begin
  Result := 'stub:publish {--force : Replace the ones that already exist in the project}';
end;

function TStubPublishCommand.Description: string;
begin
  Result := 'Copy the stubs to stubs/, so you can customize them';
end;

function TStubPublishCommand.Handle: Integer;
var
  Entry: TSearchRec;
  Count: Integer;
begin
  RequireProject;
  if not ForceDirectories(BasePath('stubs')) then Fail('Could not create stubs/');
  Count := 0;
  if FindFirst(FrameworkPath('stubs/*.stub'), faAnyFile, Entry) = 0 then
    repeat
      if FileExists(BasePath('stubs/' + Entry.Name)) and not HasOption('force') then Continue;
      WriteFile(BasePath('stubs/' + Entry.Name), ReadFile(FrameworkPath('stubs/' + Entry.Name)));
      Inc(Count);
    until FindNext(Entry) <> 0;
  FindClose(Entry);
  Info(IntToStr(Count) + ' stub(s) copied to stubs/.');
  Result := 0;
end;

initialization
  Cli.Add(TStubPublishCommand);

end.
