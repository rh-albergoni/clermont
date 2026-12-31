unit DocumentTest;

{$mode delphi}{$H+}

interface

uses
  Clermont.Testing, TestCase, Document;

type
  TDocumentTest = class(TTestCase)
  private
    function Send: TDocument;
  protected
    procedure SetUp; override;
  published
    procedure TestUploadAndDownload;
    procedure TestRejectsOtherTypesAndBigFiles;
    procedure TestSharedLink;
    procedure TestDeleteRemovesTheFile;
  end;

implementation

uses
  SysUtils, Clermont.Storage;

procedure TDocumentTest.SetUp;
begin
  inherited SetUp;
  Storage.Fake;   { an empty temporary folder in place of the real disk }
end;

function TDocumentTest.Send: TDocument;
begin
  Post('/api/documents', ['file', UploadedFile.Fake.Image('photo.png', 20, 10)])
    .AssertCreated
    .AssertJsonPath('name', 'photo.png')
    .AssertJsonMissingPath('path');
  Result := TDocument.First;
end;

procedure TDocumentTest.TestUploadAndDownload;
var
  Document: TDocument;
begin
  Document := Send;
  Storage.AssertExists(Document.Path);
  Get('/api/documents/' + IntToStr(Document.Id) + '/download').AssertOk.AssertDownload('photo.png');
end;

procedure TDocumentTest.TestRejectsOtherTypesAndBigFiles;
begin
  Post('/api/documents', ['file', UploadedFile.Fake.Create('program.exe', 10)]).AssertUnprocessable;
  Post('/api/documents', ['file', UploadedFile.Fake.Create('big.pdf', 6000)]).AssertUnprocessable;
  PostJson('/api/documents').AssertUnprocessable.AssertJsonValidationErrors(['file']);
  AssertDatabaseCount('documents', 0);
end;

procedure TDocumentTest.TestSharedLink;
var
  Path, Link: string;
begin
  Path := '/api/documents/' + IntToStr(Send.Id);
  Link := PostJson(Path + '/share').AssertOk.JsonStr('url');
  Get(Link).AssertOk.AssertDownload('photo.png');
  Get(Link + 'x').AssertForbidden;
  Get(Path + '/shared').AssertForbidden;
end;

procedure TDocumentTest.TestDeleteRemovesTheFile;
var
  Document: TDocument;
begin
  Document := Send;
  DeleteJson('/api/documents/' + IntToStr(Document.Id)).AssertNoContent;
  Storage.AssertMissing(Document.Path);
  AssertDatabaseCount('documents', 0);
end;

initialization
  RegisterTest(TDocumentTest);

end.
