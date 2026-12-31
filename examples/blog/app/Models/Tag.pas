unit Tag;

{$mode delphi}{$H+}

interface

uses
  Clermont.Orm, Clermont.Serializer;

type
  TTag = class;

  TTag = class(TModel<TTag>)
  private
    FId: Int64;
    FName: string;
    FCreatedAt: TDateTime;
    FUpdatedAt: TDateTime;
  protected
    class procedure Configure(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
  end;

implementation

class procedure TTag.Configure(Model: TModelInfo);
begin
  Model.Fillable(['name']);
end;

initialization
  RegisterTypes([TTag]);

end.
