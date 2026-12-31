{ API routes. They all get the /api prefix. }
unit Api;

{$mode delphi}{$H+}

interface

procedure ApiRoutes;

implementation

uses
  Clermont.Routing, DocumentController, StoreDocumentRequest, Document;

procedure ApiRoutes;
var
  Documents: TDocumentController;
begin
  Documents := Route.Controller<TDocumentController>;
  Route.Get('/documents', Documents.Index).Name('documents.index');
  Route.Post<TStoreDocumentRequest>('/documents', Documents.Store).Name('documents.store');
  Route.Get<TDocument>('/documents/{document}/download', Documents.Download).Name('documents.download');
  Route.Delete<TDocument>('/documents/{document}', Documents.Delete).Name('documents.destroy');

  { Share creates the link, and the signed middleware checks it: 403 if it expired or was changed }
  Route.Post<TDocument>('/documents/{document}/share', Documents.Share).Name('documents.share');
  Route.Get<TDocument>('/documents/{document}/shared', Documents.Download).Middleware('signed').Name('documents.shared');
end;

end.
