unit Document;

{$mode delphi}{$H+}

interface

uses
  Clermont.Orm, Clermont.Serializer;

type
  TDocument = class;

  TDocument = class(TModel<TDocument>)
  private
    FId: Int64;
    FName: string;
    FPath: string;
    FSize: Int64;
    FCreatedAt: TDateTime;
    FUpdatedAt: TDateTime;
  protected
    class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Path: string read FPath write FPath;
    property Size: Int64 read FSize write FSize;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
  end;

implementation

class procedure TDocument.Configure(Model: TModelInfo);
begin
  Model.Fillable(['name', 'path', 'size']);
  Model.Hidden(['path']);   { where the file is on the disk is nobody's business }
end;

initialization
  RegisterTypes([TDocument]);

end.
