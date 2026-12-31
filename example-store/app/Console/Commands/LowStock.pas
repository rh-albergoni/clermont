unit LowStock;

{$mode delphi}{$H+}

interface

uses
  Clermont.Console;

type
  TLowStock = class(TCommand)
  public
    function Signature: string; override;
    function Description: string; override;
    function Handle: Integer; override;
  end;

implementation

uses
  SysUtils, Clermont.Orm, Product;

function TLowStock.Signature: string;
begin
  Result := 'stock:low {--limit=5 : Warn when this quantity or less is left}';
end;

function TLowStock.Description: string;
begin
  Result := 'List the products that are running out';
end;

function TLowStock.Handle: Integer;
var
  Product: TProduct;
  List: TCollection<TProduct>;
  Limit: Integer;
begin
  Limit := StrToIntDef(Option('limit'), 5);
  List := TProduct.Scope(TProduct.LowStock, [Limit]).OrderBy('stock').OrderBy('name').Get;
  for Product in List do Line(Format('%4d  %s (%s)', [Product.Stock, Product.Name, Product.Sku]));
  Info(IntToStr(List.Count) + ' product(s) with up to ' + IntToStr(Limit) + ' in stock.');
  Result := 0;
end;

initialization
  Cli.Add(TLowStock);

end.
