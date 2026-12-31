unit DocumentController;

{$mode delphi}{$H+}

interface

uses
  Clermont.Http, Clermont.Json, Clermont.Routing, Document, StoreDocumentRequest;

type
  TDocumentController = class(TController)
  public
    function Index(Request: TRequest): TObject;
    function Store(Request: TStoreDocumentRequest): TObject;
    function Download(Document: TDocument): TObject;
    function Share(Document: TDocument): TObject;
    function Delete(Document: TDocument): TObject;
  end;

implementation

uses
  SysUtils, DateUtils, Clermont.Storage;

function TDocumentController.Index(Request: TRequest): TObject;
begin
  Result := TDocument.Latest('id').Paginate(20);
end;

{ PutFile picks a random name and takes the extension from the content, so the name the client sent is only text }
function TDocumentController.Store(Request: TStoreDocumentRequest): TObject;
var
  Upload: TUploadedFile;
begin
  Upload := Request.GetFile('file');
  Result := Response.Json(TDocument.New([
    'name', Upload.ClientName,
    'path', Storage.PutFile('documents', Upload),
    'size', Upload.Size]), 201);
end;

function TDocumentController.Download(Document: TDocument): TObject;
begin
  Result := Response.Download(Storage.Path(Document.Path), Document.Name);
end;

{ a link anyone can open for 10 minutes. Changing any part of it breaks the signature }
function TDocumentController.Share(Document: TDocument): TObject;
begin
  Result := Obj(['url', Url.TemporarySignedRoute('documents.shared', IncMinute(Now, 10), ['document', Document.Id])]);
end;

function TDocumentController.Delete(Document: TDocument): TObject;
begin
  Document.Delete;
  Storage.Delete(Document.Path);
  Result := nil;
end;

end.
