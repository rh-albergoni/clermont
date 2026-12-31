{ In-memory requests, with no open port: TTestResponse, fake files and the methods Get, PostJson, ActingAs...
  Each request runs in its own scope, as on the server: whatever the app leaves open ends with it. }
unit Clermont.Testing.Http;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils, Classes, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Http, Clermont.Testing.Core, Clermont.Testing.Json;

type
  { exception raised during the request }
  TCapturedError = record
    ClassName, Message, Location: string;
    IsHttp: Boolean;
  end;

  TTestResponse = class(TManaged)
  private
    FRequest, FHeaders, FContent, FType, FFile: string;
    FStatus: Integer;
    FStreamed: Boolean;
    FError: TCapturedError;
    FJson: TJson;
    function Expect(Condition: Boolean; const Msg: string): TTestResponse;
    { what the app answered, for failure messages }
    function Context: string;
    function Root: TJson;
    function Errors(const Key: string): TJson;
    function AllHeaders(const Name: string): TStringArray;
    function FindCookie(const Name: string; out Value: string): Boolean;
  public
    { ---- status ---- }
    function AssertStatus(Status: Integer): TTestResponse;
    function AssertOk: TTestResponse;
    function AssertCreated: TTestResponse;
    function AssertAccepted: TTestResponse;
    { status and empty body }
    function AssertNoContent(Status: Integer = 204): TTestResponse;
    function AssertBadRequest: TTestResponse;
    function AssertUnauthorized: TTestResponse;
    function AssertForbidden: TTestResponse;
    function AssertNotFound: TTestResponse;
    function AssertMethodNotAllowed: TTestResponse;
    function AssertConflict: TTestResponse;
    function AssertUnprocessable: TTestResponse;
    function AssertUnprocessableEntity: TTestResponse;
    function AssertTooManyRequests: TTestResponse;
    function AssertInternalServerError: TTestResponse;
    function AssertServiceUnavailable: TTestResponse;
    { 2xx, 4xx, 5xx }
    function AssertSuccessful: TTestResponse;
    function AssertClientError: TTestResponse;
    function AssertServerError: TTestResponse;

    { ---- JSON ---- Strict comparison: 1 is not '1'; 10 and 10.0 are equal }
    { the JSON contains these pairs; it may have more }
    function AssertJson(const Pairs: array of TJsonValue): TTestResponse; overload;
    function AssertJson(Expected: TJson): TTestResponse; overload;
    { fluent JSON: see TAssertableJson }
    function AssertJson(Proc: TJsonAssertions): TTestResponse; overload;
    function AssertJson(Proc: TJsonAssertionsMethod): TTestResponse; overload;
    { exactly these pairs, in any order }
    function AssertExactJson(const Pairs: array of TJsonValue): TTestResponse; overload;
    function AssertExactJson(Expected: TJson): TTestResponse; overload;
    { each pair appears somewhere in the response }
    function AssertJsonFragment(const Pairs: array of TJsonValue): TTestResponse;
    { none of these pairs appears }
    function AssertJsonMissing(const Pairs: array of TJsonValue): TTestResponse;
    function AssertJsonPath(const Path: string; const Expected: TJsonValue): TTestResponse;
    { AssertJsonPaths(['data.id', 1, 'data.name', 'Anna']) }
    function AssertJsonPaths(const Pairs: array of TJsonValue): TTestResponse;
    function AssertJsonMissingPath(const Path: string): TTestResponse;
    function AssertJsonMissingPaths(const Paths: array of string): TTestResponse;
    function AssertJsonCount(Count: Integer; const Path: string = ''): TTestResponse;
    { AssertJsonStructure(['data.*.{id,name}', 'meta.total']) }
    function AssertJsonStructure(const Paths: array of string): TTestResponse;
    function AssertJsonIsArray(const Path: string = ''): TTestResponse;
    function AssertJsonIsObject(const Path: string = ''): TTestResponse;
    function AssertJsonValidationErrors(const Fields: array of string; const Key: string = 'errors'): TTestResponse;
    { MsgPart, if given, must appear in one of the messages }
    function AssertJsonValidationErrorFor(const Field: string; const MsgPart: string = ''; const Key: string = 'errors'): TTestResponse;
    { no errors on these fields; without fields, no errors at all }
    function AssertJsonMissingValidationErrors(const Fields: array of string; const Key: string = 'errors'): TTestResponse;
    function AssertInvalid(const Fields: array of string): TTestResponse;
    function AssertValid: TTestResponse;

    { ---- headers, body and the rest ---- }
    function AssertHeader(const Name: string): TTestResponse; overload;
    function AssertHeader(const Name, Value: string): TTestResponse; overload;
    function AssertHeaderContains(const Name, Part: string): TTestResponse;
    function AssertHeaderMissing(const Name: string): TTestResponse;
    function AssertCookie(const Name: string): TTestResponse; overload;
    function AssertCookie(const Name, Value: string): TTestResponse; overload;
    function AssertCookieMissing(const Name: string): TTestResponse;
    { FileName: the name suggested to the client }
    function AssertDownload(const FileName: string = ''): TTestResponse;
    { Full Url or just the path; '' = any destination }
    function AssertRedirect(const Url: string = ''): TTestResponse;
    function AssertLocation(const Url: string): TTestResponse;
    { the whole body. Files and streams work too }
    function AssertContent(const Value: string): TTestResponse;
    function AssertSee(const Text: string): TTestResponse;
    function AssertDontSee(const Text: string): TTestResponse;
    function AssertStreamed: TTestResponse;
    function AssertNotStreamed: TTestResponse;

    { ---- reading ---- }
    { JSON node: AssertEquals(1, Response.Json('data.id')); '' = everything; nil if it does not exist }
    function Json(const Path: string = ''): TJson;
    { the value must exist }
    function JsonStr(const Path: string): string;
    function JsonInt(const Path: string): Int64;
    { '' if there is none }
    function GetHeader(const Name: string): string;
    property Status: Integer read FStatus;
    property Content: string read FContent;
    { "Name: value" lines }
    property Headers: string read FHeaders;
    { exception handled by the app in this request; ClassName '' = none }
    property Error: TCapturedError read FError;

    { ---- debugging ---- }
    function Dump: TTestResponse;
    function DumpHeaders: TTestResponse;
    { dump and stop the tests }
    procedure DD;
    procedure DDHeaders;
  end;

  { fake file to upload }
  TFakeFile = class(TUploadedFile)
  public
    { pads up to this size, in KB }
    function Size(Kilobytes: Integer): TFakeFile; overload;
    { type declared by the client }
    function MimeType(const Mime: string): TFakeFile;
  end;

  TFileFactory = record
    { real image: png, jpg, gif or bmp, depending on the name }
    function Image(const Name: string; Width: Integer = 10; Height: Integer = 10): TFakeFile;
    { The content matches the extension for images, pdf, zip, gz and text files; for other types use CreateWithContent }
    function Create(const Name: string; Kilobytes: Integer = 0; const Mime: string = ''): TFakeFile;
    function CreateWithContent(const Name, Content: string): TFakeFile;
  end;

  TUploadedFileFacade = record
    function Fake: TFileFactory;
  end;

  { The With... methods last until the end of the test; FollowingRedirects, only for the next request }
  TRequestCase = class(TAssert)
  private
    FDefault: array of record Name, Value: string; end;
    FCookies: string;
    FUser: TAuthenticatable;
    FGuard: string;
    FActing, FFollow: Boolean;
    function Send(const Method, Url, Body, ContentType: string; const Headers: array of string): TTestResponse;
    function SendForm(const Method, Url: string; const Pairs: array of TJsonValue; const Headers: array of string): TTestResponse;
  public
    { any verb, with a ready-made body. Headers: name, value pairs }
    function Call(const Method, Url: string; const Body: string = ''): TTestResponse; overload;
    function Call(const Method, Url, Body: string; const Headers: array of string): TTestResponse; overload;

    function Get(const Url: string): TTestResponse; overload;
    function Get(const Url: string; const Headers: array of string): TTestResponse; overload;
    function Head(const Url: string): TTestResponse;
    function Options(const Url: string): TTestResponse;
    { Form; with a file among the values, it becomes multipart:
        Post('/photos', ['title', 'Me', 'photo', UploadedFile.Fake.Image('me.png')]) }
    function Post(const Url: string): TTestResponse; overload;
    function Post(const Url: string; const Pairs: array of TJsonValue): TTestResponse; overload;
    function Post(const Url: string; const Pairs: array of TJsonValue; const Headers: array of string): TTestResponse; overload;
    function Put(const Url: string): TTestResponse; overload;
    function Put(const Url: string; const Pairs: array of TJsonValue): TTestResponse; overload;
    function Patch(const Url: string): TTestResponse; overload;
    function Patch(const Url: string; const Pairs: array of TJsonValue): TTestResponse; overload;
    function Delete(const Url: string): TTestResponse; overload;
    function Delete(const Url: string; const Pairs: array of TJsonValue): TTestResponse; overload;

    { JSON body and Accept: application/json }
    function Json(const Method, Url: string; Data: TJson = nil): TTestResponse; overload;
    function Json(const Method, Url: string; Data: TJson; const Headers: array of string): TTestResponse; overload;
    function GetJson(const Url: string): TTestResponse; overload;
    function GetJson(const Url: string; const Headers: array of string): TTestResponse; overload;
    function PostJson(const Url: string): TTestResponse; overload;
    function PostJson(const Url: string; const Pairs: array of TJsonValue): TTestResponse; overload;
    function PostJson(const Url: string; const Pairs: array of TJsonValue; const Headers: array of string): TTestResponse; overload;
    function PostJson(const Url: string; Data: TJson): TTestResponse; overload;
    function PutJson(const Url: string): TTestResponse; overload;
    function PutJson(const Url: string; const Pairs: array of TJsonValue): TTestResponse; overload;
    function PutJson(const Url: string; Data: TJson): TTestResponse; overload;
    function PatchJson(const Url: string): TTestResponse; overload;
    function PatchJson(const Url: string; const Pairs: array of TJsonValue): TTestResponse; overload;
    function PatchJson(const Url: string; Data: TJson): TTestResponse; overload;
    function DeleteJson(const Url: string): TTestResponse; overload;
    function DeleteJson(const Url: string; const Pairs: array of TJsonValue): TTestResponse; overload;
    function OptionsJson(const Url: string): TTestResponse;

    { name, value pairs }
    function WithHeaders(const Pairs: array of string): TRequestCase;
    function WithHeader(const Name, Value: string): TRequestCase;
    function WithoutHeader(const Name: string): TRequestCase;
    function FlushHeaders: TRequestCase;
    function WithToken(const Token: string; const Kind: string = 'Bearer'): TRequestCase;
    function WithBasicAuth(const User, Password: string): TRequestCase;
    function WithoutToken: TRequestCase;
    function WithCookie(const Name, Value: string): TRequestCase;
    function WithCookies(const Pairs: array of string): TRequestCase;
    { no middleware runs. Models in the URL are still resolved }
    function WithoutMiddleware: TRequestCase; overload;
    { only these (and descendants) }
    function WithoutMiddleware(const List: array of TMiddlewareClass): TRequestCase; overload;
    function WithMiddleware: TRequestCase;
    { the app exception reaches the test instead of becoming a response }
    function WithoutExceptionHandling: TRequestCase; overload;
    { except these, which still become a response }
    function WithoutExceptionHandling(const Excluding: array of ExceptClass): TRequestCase; overload;
    function WithExceptionHandling: TRequestCase;
    function FollowingRedirects: TRequestCase;
    { the next requests arrive already authenticated }
    function ActingAs(User: TAuthenticatable; const Guard: string = ''): TRequestCase;
    function ActingAsGuest(const Guard: string = ''): TRequestCase;
  end;

  TActingAsHook = procedure(User: TAuthenticatable; const Guard: string);

var
  { HOOK (Clermont.Auth, Clermont.ApiTokens). Called in ActingAs and again before each request, already in its
    scope. User = nil: guest. Without a hook, only Request.User is filled in }
  ActingAsHook: TActingAsHook = nil;
  { after each request, with its scope already closed: what the app deferred until after the response }
  AfterRequestHook: TProcedure = nil;

function UploadedFile: TUploadedFileFacade;

{ ---- used by Clermont.Testing ---- }
{ resets everything to the defaults between tests }
procedure ResetHttpState;
{ Stack of the exception being handled, innermost first: 'file.pas:12'. Without the framework test units.
  Empty if the program was not compiled with -gl }
function CurrentErrorFrames: TStringArray;

var
  { the exception re-raised by WithoutExceptionHandling came from here, not from the test line }
  RethrownFrom: string = '';

implementation

uses
  FPImage, FPWritePNG, FPWriteJPEG, FPWriteBMP, mormot.core.base, mormot.core.buffers,
  Clermont.App, Clermont.Routing, Clermont.Exceptions, Clermont.Storage, Clermont.Support;

var
  Installed: Boolean = False;
  SkipAll: Boolean = False;
  SkipList: array of TMiddlewareClass;
  { WithoutExceptionHandling }
  Rethrow: Boolean = False;
  Excluded: array of ExceptClass;
  Pending: Exception = nil;
  Capturing: Boolean = False;
  Captured: TCapturedError;

{ ---------- exceptions ---------- }

function SourceOf(Addr: CodePointer): string;
var
  Text: string;
  Position: Integer;
begin
  { "$00401234  FUNCTION,  line 10 of x.pas"; without debug info there is no 'line' }
  Text := BackTraceStrFunc(Addr);
  Position := Pos(' line ', Text);
  if Position = 0 then Exit('');
  System.Delete(Text, 1, Position + 5);
  Position := Pos(' of ', Text);
  Result := Trim(Copy(Text, Position + 4, MaxInt)) + ':' + Trim(Copy(Text, 1, Position - 1));
end;

function IsInternal(const Source: string): Boolean;
begin
  Result := Pos('clermont.testing', LowerCase(ExtractFileName(Source))) = 1;
end;

function CurrentErrorFrames: TStringArray;

  procedure Add(Addr: CodePointer);
  var
    Text: string;
  begin
    Text := SourceOf(Addr);
    if (Text = '') or IsInternal(Text) then Exit;
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)] := Text;
  end;

var
  I, Count: Integer;
  Frames: PCodePointer;
begin
  Result := nil;
  Count := ExceptFrameCount;
  Frames := ExceptFrames;
  Add(ExceptAddr);
  for I := 0 to Count - 1 do Add(Frames[I]);
end;

{ last Render function registered: it is consulted before all others and never responds }
function Capture(E: Exception; Request: TRequest): TResponse;
var
  I: Integer;
  Frames: TStringArray;
begin
  Result := nil;
  if not Capturing then Exit;
  Captured.ClassName := E.ClassName;
  Captured.Message := E.Message;
  Captured.Location := '';
  { ordinary API errors (404, 422...) do not need the stack, which is expensive to build }
  if not (E is EHttp) or Rethrow then
  begin
    Frames := CurrentErrorFrames;
    if Frames <> nil then Captured.Location := Frames[0];
  end;
  Captured.IsHttp := E is EHttp;
  if not Rethrow or (Pending <> nil) then Exit;
  for I := 0 to High(Excluded) do
    if E is Excluded[I] then Exit;
  { keeps the object alive beyond the except block in progress }
  Pending := Exception(AcquireExceptionObject);
end;

function Skip(Middleware: TMiddlewareClass): Boolean;
var
  I: Integer;
begin
  if SkipAll then Exit(True);
  for I := 0 to High(SkipList) do
    if Middleware.InheritsFrom(SkipList[I]) then Exit(True);
  Result := False;
end;

procedure Install;
begin
  App.Boot;
  if Installed then Exit;
  Installed := True;
  Exceptions.Render(Exception, @Capture);
end;

procedure ResetHttpState;
begin
  SkipMiddleware := nil;
  SkipAll := False;
  SkipList := nil;
  Rethrow := False;
  Excluded := nil;
  Capturing := False;
  RethrownFrom := '';
  FreeAndNil(Pending);
end;

{ ---------- TTestResponse ---------- }

function TTestResponse.Context: string;
var
  Body: string;
  Node: TJson;
begin
  Body := FContent;
  if (Body <> '') and (Pos('json', FType) > 0) then
    try
      Node := ParseJson(Body);
      { with APP_DEBUG, the stack would hide what matters }
      if (Node.Kind = jkObject) and (Node.Find('exception') <> nil) then Node.Remove('trace');
      Body := PrettyJson(Node);
    except
      on E: Exception do Body := FContent;
    end
  else if FStreamed or (FFile <> '') then Body := '(file, ' + IntToStr(Length(FContent)) + ' bytes)';
  if Body = '' then Body := '(no body)';
  Result := #10 + FRequest + ' responded ' + IntToStr(FStatus) + ':'#10 + Shorten(Body);
  if (FError.ClassName <> '') and not FError.IsHttp then
  begin
    Result := Result + #10#10'Exception during the request: ' + FError.ClassName + ': ' + FError.Message;
    if FError.Location <> '' then Result := Result + #10'  at ' + FError.Location;
  end;
end;

function TTestResponse.Expect(Condition: Boolean; const Msg: string): TTestResponse;
begin
  CountAssertion;
  if not Condition then AssertionFailed(Msg + Context);
  Result := Self;
end;

function TTestResponse.AssertStatus(Status: Integer): TTestResponse;
begin
  Result := Expect(FStatus = Status, 'Expected status ' + IntToStr(Status) + ', received ' + IntToStr(FStatus) + '.');
end;

function TTestResponse.AssertOk: TTestResponse; begin Result := AssertStatus(200); end;
function TTestResponse.AssertCreated: TTestResponse; begin Result := AssertStatus(201); end;
function TTestResponse.AssertAccepted: TTestResponse; begin Result := AssertStatus(202); end;
function TTestResponse.AssertBadRequest: TTestResponse; begin Result := AssertStatus(400); end;
function TTestResponse.AssertUnauthorized: TTestResponse; begin Result := AssertStatus(401); end;
function TTestResponse.AssertForbidden: TTestResponse; begin Result := AssertStatus(403); end;
function TTestResponse.AssertNotFound: TTestResponse; begin Result := AssertStatus(404); end;
function TTestResponse.AssertMethodNotAllowed: TTestResponse; begin Result := AssertStatus(405); end;
function TTestResponse.AssertConflict: TTestResponse; begin Result := AssertStatus(409); end;
function TTestResponse.AssertUnprocessable: TTestResponse; begin Result := AssertStatus(422); end;
function TTestResponse.AssertUnprocessableEntity: TTestResponse; begin Result := AssertStatus(422); end;
function TTestResponse.AssertTooManyRequests: TTestResponse; begin Result := AssertStatus(429); end;
function TTestResponse.AssertInternalServerError: TTestResponse; begin Result := AssertStatus(500); end;
function TTestResponse.AssertServiceUnavailable: TTestResponse; begin Result := AssertStatus(503); end;

function TTestResponse.AssertNoContent(Status: Integer): TTestResponse;
begin
  AssertStatus(Status);
  Result := Expect(FContent = '', 'The response should have no body.');
end;

function TTestResponse.AssertSuccessful: TTestResponse;
begin
  Result := Expect((FStatus >= 200) and (FStatus < 300), 'Expected a 2xx status, received ' + IntToStr(FStatus) + '.');
end;

function TTestResponse.AssertClientError: TTestResponse;
begin
  Result := Expect((FStatus >= 400) and (FStatus < 500), 'Expected a 4xx status, received ' + IntToStr(FStatus) + '.');
end;

function TTestResponse.AssertServerError: TTestResponse;
begin
  Result := Expect((FStatus >= 500) and (FStatus < 600), 'Expected a 5xx status, received ' + IntToStr(FStatus) + '.');
end;

function TTestResponse.Root: TJson;
begin
  if FJson = nil then
    try
      { requires something in the body: ParseJson of empty text would also be an error }
      if Trim(FContent) = '' then raise EJson.Create('empty body');
      FJson := ParseJson(FContent);
    except
      on E: EJson do
      begin
        CountAssertion;
        AssertionFailed('The response is not valid JSON (' + E.Message + ').' + Context);
      end;
    end;
  Result := FJson;
end;

function TTestResponse.Json(const Path: string): TJson;
begin
  Result := JsonAt(Root, Path);
end;

function TTestResponse.JsonStr(const Path: string): string;
var
  Node: TJson;
begin
  Node := Json(Path);
  Expect(Node <> nil, 'Missing "' + Path + '" in the JSON.');
  Result := Node.AsString;
end;

function TTestResponse.JsonInt(const Path: string): Int64;
var
  Node: TJson;
begin
  Node := Json(Path);
  Expect((Node <> nil) and Node.TryInt(Result), '"' + Path + '" is not an integer in the JSON.');
end;

{ only the keys Expected also has, so the diff does not show what nobody asked for }
function Relevant(Expected, Actual: TJson): TJson;
var
  Child, Other: TJson;
begin
  if (Actual = nil) or (Expected.Kind <> Actual.Kind) or not (Expected.Kind in [jkArray, jkObject]) then Exit(Actual);
  Result := TJson.New(Expected.Kind);
  if Expected.Kind = jkArray then
  begin
    Child := Expected.First;
    Other := Actual.First;
    while (Child <> nil) and (Other <> nil) do
    begin
      Result.Add('', Relevant(Child, Other).Clone);
      Child := Child.Next;
      Other := Other.Next;
    end;
    Exit;
  end;
  Child := Expected.First;
  while Child <> nil do
  begin
    Other := Actual.Find(Child.Key);
    if Other <> nil then Result.Add(Child.Key, Relevant(Child, Other).Clone);
    Child := Child.Next;
  end;
end;

function TTestResponse.AssertJson(Expected: TJson): TTestResponse;
var
  Node: TJson;
begin
  CountAssertion;
  Node := PlainJson(Expected);
  if not JsonEquals(Node, Root, True) then
    AssertionFailed('The JSON does not contain the expected data.'#10 +
      LineDiff(PrettyJson(Node, True), PrettyJson(Relevant(Node, Root), True)) + #10 + Context);
  Result := Self;
end;

function TTestResponse.AssertJson(const Pairs: array of TJsonValue): TTestResponse;
begin
  Result := AssertJson(Obj(Pairs));
end;

function TTestResponse.AssertJson(Proc: TJsonAssertions): TTestResponse;
var
  NewJson: TAssertableJson;
begin
  NewJson := TAssertableJson.Create(Root);
  Proc(NewJson);
  NewJson.Interacted;
  Result := Self;
end;

function TTestResponse.AssertJson(Proc: TJsonAssertionsMethod): TTestResponse;
var
  NewJson: TAssertableJson;
begin
  NewJson := TAssertableJson.Create(Root);
  Proc(NewJson);
  NewJson.Interacted;
  Result := Self;
end;

function TTestResponse.AssertExactJson(Expected: TJson): TTestResponse;
var
  Node: TJson;
begin
  CountAssertion;
  Node := PlainJson(Expected);
  if not JsonEquals(Node, Root) then
    AssertionFailed('The JSON is not exactly as expected.'#10 + LineDiff(PrettyJson(Node, True), PrettyJson(Root, True)));
  Result := Self;
end;

function TTestResponse.AssertExactJson(const Pairs: array of TJsonValue): TTestResponse;
begin
  Result := AssertExactJson(Obj(Pairs));
end;

function TTestResponse.AssertJsonFragment(const Pairs: array of TJsonValue): TTestResponse;
var
  Child: TJson;
begin
  Child := PairsToTree(Pairs).First;
  while Child <> nil do
  begin
    Expect(JsonHasPair(Root, Child.Key, Child), 'The JSON does not have, anywhere, ' + JsonString(Child.Key) + ': ' + PrettyJson(Child) + '.');
    Child := Child.Next;
  end;
  Result := Self;
end;

function TTestResponse.AssertJsonMissing(const Pairs: array of TJsonValue): TTestResponse;
var
  Child: TJson;
begin
  Child := PairsToTree(Pairs).First;
  while Child <> nil do
  begin
    Expect(not JsonHasPair(Root, Child.Key, Child), 'The JSON should not have ' + JsonString(Child.Key) + ': ' + PrettyJson(Child) + '.');
    Child := Child.Next;
  end;
  Result := Self;
end;

function TTestResponse.AssertJsonPath(const Path: string; const Expected: TJsonValue): TTestResponse;
var
  Node, Document: TJson;
begin
  Node := Json(Path);
  Expect(Node <> nil, 'Missing "' + Path + '" in the JSON.');
  Document := ValueToJson(Expected);
  if not JsonEquals(Document, Node) then
    AssertionFailed('"' + Path + '" has a different value.'#10 + LineDiff(PrettyJson(Document, True), PrettyJson(Node, True)));
  Result := Self;
end;

function TTestResponse.AssertJsonPaths(const Pairs: array of TJsonValue): TTestResponse;
var
  I: Integer;
begin
  if Odd(Length(Pairs)) then raise EConvertError.Create('AssertJsonPaths expects pairs: path, value');
  for I := 0 to Length(Pairs) div 2 - 1 do AssertJsonPath(Pairs[I * 2].AsText, Pairs[I * 2 + 1]);
  Result := Self;
end;

function TTestResponse.AssertJsonMissingPath(const Path: string): TTestResponse;
begin
  Result := Expect(not JsonHasPath(Root, Path), '"' + Path + '" should not be in the JSON.');
end;

function TTestResponse.AssertJsonMissingPaths(const Paths: array of string): TTestResponse;
var
  I: Integer;
begin
  for I := 0 to High(Paths) do AssertJsonMissingPath(Paths[I]);
  Result := Self;
end;

function PathTitle(const Path: string): string;
begin
  if Path = '' then Result := 'The JSON' else Result := '"' + Path + '"';
end;

function TTestResponse.AssertJsonCount(Count: Integer; const Path: string): TTestResponse;
var
  Node: TJson;
begin
  Node := Json(Path);
  Expect((Node <> nil) and (Node.Kind in [jkArray, jkObject]), PathTitle(Path) + ' is not a list.');
  Result := Expect(Node.Count = Count, PathTitle(Path) + ' should have ' + IntToStr(Count) + ' item(s), but has ' + IntToStr(Node.Count) + '.');
end;

function TTestResponse.AssertJsonStructure(const Paths: array of string): TTestResponse;
begin
  CheckJsonStructure(Root, Paths);
  Result := Self;
end;

function TTestResponse.AssertJsonIsArray(const Path: string): TTestResponse;
var
  Node: TJson;
begin
  Node := Json(Path);
  Result := Expect((Node <> nil) and (Node.Kind = jkArray), PathTitle(Path) + ' is not an array.');
end;

function TTestResponse.AssertJsonIsObject(const Path: string): TTestResponse;
var
  Node: TJson;
begin
  Node := Json(Path);
  Result := Expect((Node <> nil) and (Node.Kind = jkObject), PathTitle(Path) + ' is not an object.');
end;

function TTestResponse.Errors(const Key: string): TJson;
begin
  Result := Json(Key);
  if (Result <> nil) and (Result.Kind <> jkObject) then Result := nil;
end;

function TTestResponse.AssertJsonValidationErrorFor(const Field, MsgPart, Key: string): TTestResponse;
var
  Node, Document, Child: TJson;
begin
  Node := Errors(Key);
  Expect(Node <> nil, 'The response has no validation errors in "' + Key + '".');
  Document := Node.Find(Field);
  Expect(Document <> nil, 'No validation error for "' + Field + '".');
  Result := Self;
  if MsgPart = '' then Exit;
  if Document.Kind <> jkArray then Exit(Expect(Pos(MsgPart, Document.AsString) > 0, 'The error for "' + Field + '" does not contain "' + MsgPart + '".'));
  Child := Document.First;
  while Child <> nil do
  begin
    if Pos(MsgPart, Child.AsString) > 0 then Exit;
    Child := Child.Next;
  end;
  Expect(False, 'No error for "' + Field + '" contains "' + MsgPart + '".');
end;

function TTestResponse.AssertJsonValidationErrors(const Fields: array of string; const Key: string): TTestResponse;
var
  I: Integer;
begin
  if Length(Fields) = 0 then raise EConvertError.Create('AssertJsonValidationErrors without fields');
  for I := 0 to High(Fields) do AssertJsonValidationErrorFor(Fields[I], '', Key);
  Result := Self;
end;

function TTestResponse.AssertJsonMissingValidationErrors(const Fields: array of string; const Key: string): TTestResponse;
var
  Node: TJson;
  I: Integer;
begin
  CountAssertion;
  Result := Self;
  { 204 and the like: no body, no errors }
  if FContent = '' then Exit;
  Node := Errors(Key);
  if Node = nil then Exit;
  if Length(Fields) = 0 then Expect(Node.Count = 0, 'The response should not have validation errors.');
  for I := 0 to High(Fields) do Expect(Node.Find(Fields[I]) = nil, 'There should be no validation error for "' + Fields[I] + '".');
end;

function TTestResponse.AssertInvalid(const Fields: array of string): TTestResponse;
begin
  Result := AssertJsonValidationErrors(Fields);
end;

function TTestResponse.AssertValid: TTestResponse;
begin
  Result := AssertJsonMissingValidationErrors([]);
end;

{ ---- headers ---- }

function TTestResponse.AllHeaders(const Name: string): TStringArray;
var
  Lines: TStringList;
  I, Position: Integer;
begin
  Result := nil;
  Lines := TStringList.Create;
  try
    Lines.Text := FHeaders;
    for I := 0 to Lines.Count - 1 do
    begin
      Position := Pos(':', Lines[I]);
      if (Position = 0) or not SameText(Trim(Copy(Lines[I], 1, Position - 1)), Name) then Continue;
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := Trim(Copy(Lines[I], Position + 1, MaxInt));
    end;
  finally
    Lines.Free;
  end;
end;

function TTestResponse.GetHeader(const Name: string): string;
var
  All: TStringArray;
begin
  All := AllHeaders(Name);
  if All = nil then Result := '' else Result := All[0];
end;

function TTestResponse.AssertHeader(const Name: string): TTestResponse;
begin
  Result := Expect(AllHeaders(Name) <> nil, 'Missing header ' + Name + ' in the response:'#10 + FHeaders);
end;

function TTestResponse.AssertHeader(const Name, Value: string): TTestResponse;
var
  Item, All: string;
begin
  AssertHeader(Name);
  All := '';
  Result := Self;
  for Item in AllHeaders(Name) do
  begin
    if Item = Value then Exit;
    All := All + #10'+' + Item;
  end;
  AssertionFailed('Header ' + Name + ' has a different value.'#10'--- Expected'#10'+++ Received'#10'-' + Value + All);
end;

function TTestResponse.AssertHeaderContains(const Name, Part: string): TTestResponse;
var
  Item: string;
begin
  AssertHeader(Name);
  Result := Self;
  for Item in AllHeaders(Name) do
    if Pos(Part, Item) > 0 then Exit;
  AssertionFailed('Header ' + Name + ' does not contain "' + Part + '": ' + GetHeader(Name));
end;

function TTestResponse.AssertHeaderMissing(const Name: string): TTestResponse;
begin
  Result := Expect(AllHeaders(Name) = nil, 'Header ' + Name + ' should not be in the response: ' + GetHeader(Name));
end;

function TTestResponse.FindCookie(const Name: string; out Value: string): Boolean;
var
  Item: string;
  Position: Integer;
begin
  for Item in AllHeaders('Set-Cookie') do
    if Copy(Item, 1, Length(Name) + 1) = Name + '=' then
    begin
      Position := Pos(';', Item);
      if Position = 0 then Position := Length(Item) + 1;
      Value := Copy(Item, Length(Name) + 2, Position - Length(Name) - 2);
      Value := UrlDecode(PChar(Value), Length(Value), False);
      Exit(True);
    end;
  Value := '';
  Result := False;
end;

function TTestResponse.AssertCookie(const Name: string): TTestResponse;
var
  Value: string;
begin
  Result := Expect(FindCookie(Name, Value), 'The response does not set the cookie ' + Name + '.');
end;

function TTestResponse.AssertCookie(const Name, Value: string): TTestResponse;
var
  Text: string;
begin
  AssertCookie(Name);
  FindCookie(Name, Text);
  Result := Expect(Text = Value, 'Cookie ' + Name + ' is "' + Text + '", but should be "' + Value + '".');
end;

function TTestResponse.AssertCookieMissing(const Name: string): TTestResponse;
var
  Value: string;
begin
  Result := Expect(not FindCookie(Name, Value), 'The response should not set the cookie ' + Name + '.');
end;

function DownloadName(const Disposition: string): string;
var
  Position: Integer;
begin
  Position := Pos('filename*=UTF-8''''', Disposition);
  if Position > 0 then
  begin
    Result := Copy(Disposition, Position + 17, MaxInt);
    Position := Pos(';', Result);
    if Position > 0 then SetLength(Result, Position - 1);
    Exit(UrlDecode(PChar(Result), Length(Result), False));
  end;
  Position := Pos('filename=', Disposition);
  if Position = 0 then Exit('');
  Result := Copy(Disposition, Position + 9, MaxInt);
  Position := Pos(';', Result);
  if Position > 0 then SetLength(Result, Position - 1);
  Result := Trim(Result);
  if (Length(Result) > 1) and (Result[1] = '"') then Result := Copy(Result, 2, Length(Result) - 2);
end;

function TTestResponse.AssertDownload(const FileName: string): TTestResponse;
var
  Header, Name: string;
begin
  Header := GetHeader('Content-Disposition');
  Result := Expect(Pos('attachment', LowerCase(Header)) = 1, 'The response is not a download (Content-Disposition: ' + Header + ').');
  if FileName = '' then Exit;
  Name := DownloadName(Header);
  Expect(Name = FileName, 'The download is named "' + Name + '", but should be named "' + FileName + '".');
end;

function TTestResponse.AssertLocation(const Url: string): TTestResponse;
var
  Got: string;
begin
  Got := Clermont.Routing.Url.UrlTo(GetHeader('Location'));
  Result := Expect(Got = Clermont.Routing.Url.UrlTo(Url), 'The destination is ' + Got + ', but should be ' + Clermont.Routing.Url.UrlTo(Url) + '.');
end;

function IsRedirect(Status: Integer): Boolean;
begin
  Result := (Status >= 301) and (Status <= 303) or (Status = 307) or (Status = 308);
end;

function TTestResponse.AssertRedirect(const Url: string): TTestResponse;
begin
  Result := Expect((FStatus = 201) or IsRedirect(FStatus),
    'Expected a redirect, received ' + IntToStr(FStatus) + '.');
  if Url <> '' then AssertLocation(Url);
end;

function TTestResponse.AssertContent(const Value: string): TTestResponse;
begin
  CountAssertion;
  if FContent <> Value then AssertionFailed('The body is different from what was expected.'#10 + LineDiff(Value, FContent));
  Result := Self;
end;

function TTestResponse.AssertSee(const Text: string): TTestResponse;
begin
  Result := Expect(Pos(Text, FContent) > 0, 'The body does not contain "' + Text + '".');
end;

function TTestResponse.AssertDontSee(const Text: string): TTestResponse;
begin
  Result := Expect(Pos(Text, FContent) = 0, 'The body should not contain "' + Text + '".');
end;

function TTestResponse.AssertStreamed: TTestResponse;
begin
  Result := Expect(FStreamed, 'The response did not come from a stream.');
end;

function TTestResponse.AssertNotStreamed: TTestResponse;
begin
  Result := Expect(not FStreamed, 'The response should not come from a stream.');
end;

function TTestResponse.Dump: TTestResponse;
begin
  WriteLn(Copy(Context, 2, MaxInt));
  Flush(Output);
  Result := Self;
end;

function TTestResponse.DumpHeaders: TTestResponse;
begin
  WriteLn(FRequest, ' responded ', FStatus, #10, StringReplace(FHeaders, #13, '', [rfReplaceAll]));
  Flush(Output);
  Result := Self;
end;

procedure TTestResponse.DD;
begin
  Dump;
  raise EStopTests.Create('DD: tests interrupted.');
end;

procedure TTestResponse.DDHeaders;
begin
  DumpHeaders;
  raise EStopTests.Create('DD: tests interrupted.');
end;

{ ---------- fake files ---------- }

function UploadedFile: TUploadedFileFacade;
begin
  Result := Default(TUploadedFileFacade);
end;

function TUploadedFileFacade.Fake: TFileFactory;
begin
  Result := Default(TFileFactory);
end;

function TFakeFile.Size(Kilobytes: Integer): TFakeFile;
var
  Old: Integer;
begin
  Old := Length(Content);
  if Kilobytes * 1024 > Old then
  begin
    SetLength(Content, Kilobytes * 1024);
    FillChar(Content[Old + 1], Length(Content) - Old, 'a');
  end;
  Result := Self;
end;

function TFakeFile.MimeType(const Mime: string): TFakeFile;
begin
  ClientMime := Mime;
  Result := Self;
end;

function TFileFactory.CreateWithContent(const Name, Content: string): TFakeFile;
begin
  Result := TFakeFile.Create;
  Result.ClientName := Name;
  Result.ClientMime := MimeOfName(Name);
  Result.Content := Content;
end;

function Word16(Value: Integer): string;
begin
  Result := Chr(Value and $FF) + Chr(Value shr 8 and $FF);
end;

{ 1x1 frame on a canvas of the requested size: valid GIF, no compression needed }
function GifBytes(Width, Hash: Integer): string;
begin
  Result := 'GIF89a' + Word16(Width) + Word16(Hash) + #$80#0#0 + #0#0#0#255#255#255 + ',' + #0#0#0#0#1#0#1#0#0 + #2#2'D'#1#0 + ';';
end;

function TFileFactory.Image(const Name: string; Width, Height: Integer): TFakeFile;
var
  Img: TFPMemoryImage;
  ImageWriter: TFPCustomImageWriter;
  Stream: TStringStream;
  Ext: string;
begin
  if (Width < 1) or (Height < 1) or (Width > 65535) or (Height > 65535) then
    raise EConvertError.Create('Invalid image size');
  Ext := LowerCase(ExtractFileExt(Name));
  if Ext = '.gif' then Exit(CreateWithContent(Name, GifBytes(Width, Height)));
  ImageWriter := nil;
  case Ext of
    '.png': ImageWriter := TFPWriterPNG.Create;
    '.jpg', '.jpeg': ImageWriter := TFPWriterJPEG.Create;
    '.bmp': ImageWriter := TFPWriterBMP.Create;
  else
    raise EConvertError.Create('UploadedFile.Fake.Image only creates png, jpg, gif and bmp: ' + Name);
  end;
  Img := TFPMemoryImage.Create(Width, Height);
  Stream := TStringStream.Create('');
  try
    Img.SaveToStream(Stream, ImageWriter);
    Result := CreateWithContent(Name, Stream.DataString);
  finally
    Stream.Free;
    Img.Free;
    ImageWriter.Free;
  end;
end;

function TFileFactory.Create(const Name: string; Kilobytes: Integer; const Mime: string): TFakeFile;
begin
  case LowerCase(ExtractFileExt(Name)) of
    '.png', '.jpg', '.jpeg', '.gif', '.bmp': Result := Image(Name);
    '.pdf': Result := CreateWithContent(Name, '%PDF-1.4'#10);
    '.zip': Result := CreateWithContent(Name, 'PK'#5#6 + StringOfChar(#0, 18));
    '.gz': Result := CreateWithContent(Name, #$1F#$8B#8#0);
  else
    Result := CreateWithContent(Name, '');
  end;
  if Mime <> '' then Result.ClientMime := Mime;
  if Kilobytes > 0 then Result.Size(Kilobytes);
end;

{ ---------- TRequestCase ---------- }

function HasHeader(const Headers: array of string; const Name: string): Boolean;
var
  I: Integer;
begin
  for I := 0 to Length(Headers) div 2 - 1 do
    if SameText(Headers[I * 2], Name) then Exit(True);
  Result := False;
end;

{ 'http://host/x?y' -> '/x?y', host and https }
procedure SplitUrl(const Url: string; out Path, Host: string; out Https: Boolean);
var
  Position: Integer;
begin
  Path := Url;
  Host := '';
  Https := False;
  Position := Pos('://', Url);
  if (Position > 0) and ((Pos('/', Url) = Position + 1)) then
  begin
    Https := SameText(Copy(Url, 1, Position - 1), 'https');
    Host := Copy(Url, Position + 3, MaxInt);
    Position := 1;
    while (Position <= Length(Host)) and not (Host[Position] in ['/', '?', '#']) do Inc(Position);
    Path := Copy(Host, Position, MaxInt);
    SetLength(Host, Position - 1);
  end;
  Position := Pos('#', Path);
  if Position > 0 then SetLength(Path, Position - 1);
  if (Path = '') or (Path[1] <> '/') then Path := '/' + Path;
end;

function ReadStream(Stream: TStream): string;
begin
  Result := '';
  Stream.Position := 0;
  SetLength(Result, Stream.Size);
  if Result <> '' then Stream.ReadBuffer(Result[1], Length(Result));
end;

function ReadWhole(const FileName: string): string;
var
  Stream: TFileStream;
begin
  Stream := TFileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
  try
    Result := ReadStream(Stream);
  finally
    Stream.Free;
  end;
end;

{ what matters from the app response leaves the request scope, which is about to close }
procedure CopyResponse(Response: TResponse; AResponse: TTestResponse);
var
  Stream: TStream;
begin
  AResponse.FStatus := Response.Status;
  AResponse.FContent := Response.Content;
  AResponse.FHeaders := Response.Headers;
  AResponse.FType := Response.ContentType;
  AResponse.FFile := Response.FilePath;
  if Response.FilePath <> '' then AResponse.FContent := ReadWhole(Response.FilePath)
  else if Response.IsStream then
  begin
    AResponse.FStreamed := True;
    Stream := Response.TakeStream;
    try
      AResponse.FContent := ReadStream(Stream);
    finally
      Stream.Free;
    end;
  end;
  if (AResponse.FType <> '') and ((AResponse.FContent <> '') or (AResponse.FFile <> '')) then
  begin
    if AResponse.FHeaders <> '' then AResponse.FHeaders := #13#10 + AResponse.FHeaders;
    AResponse.FHeaders := 'Content-Type: ' + AResponse.FType + AResponse.FHeaders;
  end;
end;

function HasLine(const Headers, Name: string): Boolean;
var
  Slice: TSlice;
begin
  Result := FindHeader(Headers, Name, Slice);
end;

function TRequestCase.Send(const Method, Url, Body, ContentType: string; const Headers: array of string): TTestResponse;
var
  Raw: TRawRequest;
  Outer: TScope;
  Host, Target, NextMethod, NextBody, NextType: string;
  I, Hops: Integer;
  Follow, OldCapturing: Boolean;
  E: Exception;

  procedure Header(const Name, Value: string);
  begin
    CheckHeader(Name, Value);
    Raw.Headers := Raw.Headers + Name + ': ' + Value + #13#10;
  end;

begin
  if Odd(Length(Headers)) then raise EConvertError.Create('Headers expects pairs: name, value');
  Install;
  Follow := FFollow;
  FFollow := False;
  Target := Url;
  NextMethod := Method;
  NextBody := Body;
  NextType := ContentType;
  Hops := 0;
  repeat
    Raw := Default(TRawRequest);
    Raw.Method := NextMethod;
    SplitUrl(Target, Raw.Url, Host, Raw.Https);
    Raw.Content := NextBody;
    Raw.Ip := '127.0.0.1';
    Raw.User := FUser;
    for I := 0 to Length(Headers) div 2 - 1 do Header(Headers[I * 2], Headers[I * 2 + 1]);
    for I := 0 to High(FDefault) do
      if not HasHeader(Headers, FDefault[I].Name) then Header(FDefault[I].Name, FDefault[I].Value);
    if Host = '' then Host := 'localhost';
    if not HasLine(Raw.Headers, 'Host') then Header('Host', Host);
    if (NextType <> '') and (not HasLine(Raw.Headers, 'Content-Type')) then Header('Content-Type', NextType);
    if (NextType = 'application/json') and (not HasLine(Raw.Headers, 'Accept')) then Header('Accept', 'application/json');
    if NextBody <> '' then Header('Content-Length', IntToStr(Length(NextBody)));
    if FCookies <> '' then Header('Cookie', FCookies);

    Result := TTestResponse.Create;
    Result.FRequest := NextMethod + ' ' + Raw.Url;
    Outer := CurrentScope;
    if Outer = nil then raise EScope.Create('Test request without an open scope');
    { an app command or test may make requests inside another one }
    OldCapturing := Capturing;
    Captured := Default(TCapturedError);
    Capturing := True;
    BeginScope;
    try
      if (ActingAsHook <> nil) and FActing then ActingAsHook(FUser, FGuard);
      CopyResponse(App.Handle(Raw), Result);
    finally
      Capturing := OldCapturing;
      UnwindScope(Outer);
    end;
    if AfterRequestHook <> nil then AfterRequestHook();
    Result.FError := Captured;
    if Pending <> nil then
    begin
      E := Pending;
      Pending := nil;
      RethrownFrom := Captured.Location;
      raise E;
    end;
    if not Follow or not IsRedirect(Result.FStatus) then Exit;
    Target := Result.GetHeader('Location');
    if Target = '' then Exit;
    Inc(Hops);
    if Hops > 20 then AssertionFailed('Too many redirects starting from ' + Url);
    if (Result.FStatus <> 307) and (Result.FStatus <> 308) then
    begin
      if NextMethod <> 'HEAD' then NextMethod := 'GET';
      NextBody := '';
      if NextType <> 'application/json' then NextType := '';
    end;
  until False;
end;

{ ---- forms ---- }

procedure FlattenForm(Json: TJson; const Name: string; Lines: TStrings);
var
  Child: TJson;
  Index: Integer;
begin
  if not (Json.Kind in [jkArray, jkObject]) then
  begin
    { in a form: true = 1, false = 0, null = empty }
    if Json.Kind = jkBool then Lines.Add(Name + #0 + IntToStr(Ord(Json.AsBool)))
    else if Json.Kind = jkNull then Lines.Add(Name + #0)
    else Lines.Add(Name + #0 + Json.Text);
    Exit;
  end;
  Index := 0;
  Child := Json.First;
  while Child <> nil do
  begin
    if Json.Kind = jkArray then FlattenForm(Child, Name + '[' + IntToStr(Index) + ']', Lines) else FlattenForm(Child, Name + '[' + Child.Key + ']', Lines);
    Inc(Index);
    Child := Child.Next;
  end;
end;

function Quoted(const Text: string): string;
begin
  Result := StringReplace(Text, '"', '%22', [rfReplaceAll]);
  Result := StringReplace(Result, #13, '%0D', [rfReplaceAll]);
  Result := StringReplace(Result, #10, '%0A', [rfReplaceAll]);
end;

function TRequestCase.SendForm(const Method, Url: string; const Pairs: array of TJsonValue; const Headers: array of string): TTestResponse;
var
  I, Position: Integer;
  Lines: TStringList;
  Files: array of record Name: string; Item: TUploadedFile; end;
  Body, Mark, Text: string;
begin
  if Odd(Length(Pairs)) then raise EConvertError.Create('The form expects pairs: field, value');
  Files := nil;
  Body := '';
  Lines := TStringList.Create;
  try
    for I := 0 to Length(Pairs) div 2 - 1 do
      if Pairs[I * 2 + 1].AsObject is TUploadedFile then
      begin
        SetLength(Files, Length(Files) + 1);
        Files[High(Files)].Name := Pairs[I * 2].AsText;
        Files[High(Files)].Item := TUploadedFile(Pairs[I * 2 + 1].AsObject);
      end
      else
        FlattenForm(ValueToJson(Pairs[I * 2 + 1]), Pairs[I * 2].AsText, Lines);
    if Files = nil then
    begin
      for Text in Lines do
      begin
        Position := Pos(#0, Text);
        if Body <> '' then Body := Body + '&';
        Body := Body + UrlEncode(Copy(Text, 1, Position - 1)) + '=' + UrlEncode(Copy(Text, Position + 1, MaxInt));
      end;
      Exit(Send(Method, Url, Body, 'application/x-www-form-urlencoded', Headers));
    end;
    Mark := '----FwTest' + IntToHex(Random(MaxInt), 8) + IntToHex(Random(MaxInt), 8);
    for Text in Lines do
    begin
      Position := Pos(#0, Text);
      Body := Body + '--' + Mark + #13#10'Content-Disposition: form-data; name="' + Quoted(Copy(Text, 1, Position - 1)) + '"'#13#10#13#10 +
        Copy(Text, Position + 1, MaxInt) + #13#10;
    end;
    for I := 0 to High(Files) do
    begin
      Body := Body + '--' + Mark + #13#10'Content-Disposition: form-data; name="' + Quoted(Files[I].Name) + '"; filename="' +
        Quoted(Files[I].Item.ClientName) + '"'#13#10;
      if Files[I].Item.ClientMime <> '' then Body := Body + 'Content-Type: ' + Files[I].Item.ClientMime + #13#10;
      Body := Body + #13#10 + Files[I].Item.Content + #13#10;
    end;
    Body := Body + '--' + Mark + '--'#13#10;
  finally
    Lines.Free;
  end;
  Result := Send(Method, Url, Body, 'multipart/form-data; boundary=' + Mark, Headers);
end;

function TRequestCase.Call(const Method, Url: string; const Body: string): TTestResponse;
begin
  Result := Send(UpperCase(Method), Url, Body, '', []);
end;

function TRequestCase.Call(const Method, Url, Body: string; const Headers: array of string): TTestResponse;
begin
  Result := Send(UpperCase(Method), Url, Body, '', Headers);
end;

function TRequestCase.Get(const Url: string): TTestResponse;
begin
  Result := Send('GET', Url, '', '', []);
end;

function TRequestCase.Get(const Url: string; const Headers: array of string): TTestResponse;
begin
  Result := Send('GET', Url, '', '', Headers);
end;

function TRequestCase.Head(const Url: string): TTestResponse;
begin
  Result := Send('HEAD', Url, '', '', []);
end;

function TRequestCase.Options(const Url: string): TTestResponse;
begin
  Result := Send('OPTIONS', Url, '', '', []);
end;

function TRequestCase.Post(const Url: string): TTestResponse;
begin
  Result := SendForm('POST', Url, [], []);
end;

function TRequestCase.Post(const Url: string; const Pairs: array of TJsonValue): TTestResponse;
begin
  Result := SendForm('POST', Url, Pairs, []);
end;

function TRequestCase.Post(const Url: string; const Pairs: array of TJsonValue; const Headers: array of string): TTestResponse;
begin
  Result := SendForm('POST', Url, Pairs, Headers);
end;

function TRequestCase.Put(const Url: string): TTestResponse;
begin
  Result := SendForm('PUT', Url, [], []);
end;

function TRequestCase.Put(const Url: string; const Pairs: array of TJsonValue): TTestResponse;
begin
  Result := SendForm('PUT', Url, Pairs, []);
end;

function TRequestCase.Patch(const Url: string): TTestResponse;
begin
  Result := SendForm('PATCH', Url, [], []);
end;

function TRequestCase.Patch(const Url: string; const Pairs: array of TJsonValue): TTestResponse;
begin
  Result := SendForm('PATCH', Url, Pairs, []);
end;

function TRequestCase.Delete(const Url: string): TTestResponse;
begin
  Result := SendForm('DELETE', Url, [], []);
end;

function TRequestCase.Delete(const Url: string; const Pairs: array of TJsonValue): TTestResponse;
begin
  Result := SendForm('DELETE', Url, Pairs, []);
end;

function TRequestCase.Json(const Method, Url: string; Data: TJson): TTestResponse;
begin
  Result := Json(Method, Url, Data, []);
end;

function TRequestCase.Json(const Method, Url: string; Data: TJson; const Headers: array of string): TTestResponse;
var
  Body: string;
begin
  { GET and OPTIONS without data go without a body }
  if Data <> nil then Body := ObjectToJson(Data)
  else if SameText(Method, 'GET') or SameText(Method, 'OPTIONS') then Body := ''
  else Body := '{}';
  Result := Send(UpperCase(Method), Url, Body, 'application/json', Headers);
end;

{ a file does not fit in JSON: better to warn than to send its properties }
function JsonData(const Pairs: array of TJsonValue): TJson;
var
  I: Integer;
begin
  for I := 0 to High(Pairs) do
    if Pairs[I].AsObject is TUploadedFile then
      raise EConvertError.Create('Files cannot be sent as JSON: use Post, Put or Patch instead of the Json version');
  Result := Obj(Pairs);
end;

function TRequestCase.GetJson(const Url: string): TTestResponse;
begin
  Result := Json('GET', Url, nil, []);
end;

function TRequestCase.GetJson(const Url: string; const Headers: array of string): TTestResponse;
begin
  Result := Json('GET', Url, nil, Headers);
end;

function TRequestCase.OptionsJson(const Url: string): TTestResponse;
begin
  Result := Json('OPTIONS', Url, nil, []);
end;

function TRequestCase.PostJson(const Url: string): TTestResponse;
begin
  Result := Json('POST', Url, nil, []);
end;

function TRequestCase.PostJson(const Url: string; const Pairs: array of TJsonValue): TTestResponse;
begin
  Result := Json('POST', Url, JsonData(Pairs), []);
end;

function TRequestCase.PostJson(const Url: string; const Pairs: array of TJsonValue; const Headers: array of string): TTestResponse;
begin
  Result := Json('POST', Url, JsonData(Pairs), Headers);
end;

function TRequestCase.PostJson(const Url: string; Data: TJson): TTestResponse;
begin
  Result := Json('POST', Url, Data, []);
end;

function TRequestCase.PutJson(const Url: string): TTestResponse;
begin
  Result := Json('PUT', Url, nil, []);
end;

function TRequestCase.PutJson(const Url: string; const Pairs: array of TJsonValue): TTestResponse;
begin
  Result := Json('PUT', Url, JsonData(Pairs), []);
end;

function TRequestCase.PutJson(const Url: string; Data: TJson): TTestResponse;
begin
  Result := Json('PUT', Url, Data, []);
end;

function TRequestCase.PatchJson(const Url: string): TTestResponse;
begin
  Result := Json('PATCH', Url, nil, []);
end;

function TRequestCase.PatchJson(const Url: string; const Pairs: array of TJsonValue): TTestResponse;
begin
  Result := Json('PATCH', Url, JsonData(Pairs), []);
end;

function TRequestCase.PatchJson(const Url: string; Data: TJson): TTestResponse;
begin
  Result := Json('PATCH', Url, Data, []);
end;

function TRequestCase.DeleteJson(const Url: string): TTestResponse;
begin
  Result := Json('DELETE', Url, nil, []);
end;

function TRequestCase.DeleteJson(const Url: string; const Pairs: array of TJsonValue): TTestResponse;
begin
  Result := Json('DELETE', Url, JsonData(Pairs), []);
end;

{ ---- what applies to the next requests ---- }

function TRequestCase.WithHeader(const Name, Value: string): TRequestCase;
begin
  WithoutHeader(Name);
  SetLength(FDefault, Length(FDefault) + 1);
  FDefault[High(FDefault)].Name := Name;
  FDefault[High(FDefault)].Value := Value;
  Result := Self;
end;

function TRequestCase.WithHeaders(const Pairs: array of string): TRequestCase;
var
  I: Integer;
begin
  if Odd(Length(Pairs)) then raise EConvertError.Create('Headers expects pairs: name, value');
  for I := 0 to Length(Pairs) div 2 - 1 do WithHeader(Pairs[I * 2], Pairs[I * 2 + 1]);
  Result := Self;
end;

function TRequestCase.WithoutHeader(const Name: string): TRequestCase;
var
  I: Integer;
begin
  for I := High(FDefault) downto 0 do
    if SameText(FDefault[I].Name, Name) then System.Delete(FDefault, I, 1);
  Result := Self;
end;

function TRequestCase.FlushHeaders: TRequestCase;
begin
  FDefault := nil;
  Result := Self;
end;

function TRequestCase.WithToken(const Token, Kind: string): TRequestCase;
begin
  Result := WithHeader('Authorization', Kind + ' ' + Token);
end;

function TRequestCase.WithBasicAuth(const User, Password: string): TRequestCase;
begin
  Result := WithHeader('Authorization', 'Basic ' + string(BinToBase64(RawByteString(User + ':' + Password))));
end;

function TRequestCase.WithoutToken: TRequestCase;
begin
  Result := WithoutHeader('Authorization');
end;

function TRequestCase.WithCookie(const Name, Value: string): TRequestCase;
begin
  if FCookies <> '' then FCookies := FCookies + '; ';
  FCookies := FCookies + Name + '=' + UrlEncode(Value);
  Result := Self;
end;

function TRequestCase.WithCookies(const Pairs: array of string): TRequestCase;
var
  I: Integer;
begin
  if Odd(Length(Pairs)) then raise EConvertError.Create('Cookies expects pairs: name, value');
  for I := 0 to Length(Pairs) div 2 - 1 do WithCookie(Pairs[I * 2], Pairs[I * 2 + 1]);
  Result := Self;
end;

function TRequestCase.WithoutMiddleware: TRequestCase;
begin
  SkipAll := True;
  SkipMiddleware := @Skip;
  Result := Self;
end;

function TRequestCase.WithoutMiddleware(const List: array of TMiddlewareClass): TRequestCase;
var
  I: Integer;
begin
  for I := 0 to High(List) do
  begin
    SetLength(SkipList, Length(SkipList) + 1);
    SkipList[High(SkipList)] := List[I];
  end;
  SkipMiddleware := @Skip;
  Result := Self;
end;

function TRequestCase.WithMiddleware: TRequestCase;
begin
  SkipMiddleware := nil;
  SkipAll := False;
  SkipList := nil;
  Result := Self;
end;

function TRequestCase.WithoutExceptionHandling: TRequestCase;
begin
  Result := WithoutExceptionHandling([]);
end;

function TRequestCase.WithoutExceptionHandling(const Excluding: array of ExceptClass): TRequestCase;
var
  I: Integer;
begin
  Rethrow := True;
  SetLength(Excluded, Length(Excluding));
  for I := 0 to High(Excluding) do Excluded[I] := Excluding[I];
  Result := Self;
end;

function TRequestCase.WithExceptionHandling: TRequestCase;
begin
  Rethrow := False;
  Excluded := nil;
  Result := Self;
end;

function TRequestCase.FollowingRedirects: TRequestCase;
begin
  FFollow := True;
  Result := Self;
end;

function TRequestCase.ActingAs(User: TAuthenticatable; const Guard: string): TRequestCase;
begin
  FUser := User;
  FGuard := Guard;
  FActing := True;
  if ActingAsHook <> nil then ActingAsHook(User, Guard);
  Result := Self;
end;

function TRequestCase.ActingAsGuest(const Guard: string): TRequestCase;
begin
  Result := ActingAs(nil, Guard);
end;

finalization
  ResetHttpState;

end.
