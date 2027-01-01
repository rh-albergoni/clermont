{ Reads just enough SQL for the SQLite driver: splits lists, finds which column each parameter goes to, and takes a
  CREATE TABLE apart so the table can be rebuilt. }
unit Clermont.Db.Sqlite.Sql;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses
  SysUtils;

type
  { tkWord = without quotes: a keyword or a name }
  TTokenKind = (tkEnd, tkWord, tkName, tkParam, tkText, tkSymbol);

  TLexer = record
  private
    FStop: PChar;
  public
    Start, Cursor: PChar;
    Kind: TTokenKind;
    { names come without the quotes; words in upper case, with the original in Raw }
    Text, Raw: string;
    procedure Init(const Sql: string);
    function Next: Boolean;
    function IsWord(const Word_: string): Boolean;
    function IsSymbol(Character: Char): Boolean;
    function IsIdent: Boolean;
    { what follows, without moving }
    function Peek: Char;
    function PeekWord(const Word_: string): Boolean;
    { on an opening parenthesis: goes to the matching one }
    procedure SkipParens;
    function Rest: string;
  end;

  { where a parameter goes. Write = it is stored in the column; otherwise it is compared with it }
  TParamUse = record
    Column: string;
    IsWrite: Boolean;
  end;
  TParamUses = array of TParamUse;

  TTableSql = record
    Items: TStringArray;
    { after the last parenthesis: STRICT, WITHOUT ROWID }
    Tail: string;
    IsTemporary: Boolean;
  end;

procedure PushText(var List: TStringArray; const Text: string);
{ splits on the commas outside parentheses }
function SplitList(const Sql: string): TStringArray;
{ COUNT, SUM and the like, outside subqueries and windows }
function HasAggregate(const Sql: string): Boolean;
{ ? becomes ?1, ?2..., so that the pieces can change places }
function NumberParams(const Sql: string; var Last: Integer): string;
function MapParams(const Sql: string; out Table: string): TParamUses;
function ParseTable(const Sql: string): TTableSql;
{ name of the column the item defines; '' = a constraint }
function ItemColumn(const Item: string): string;
{ foreign key: its columns, and the name if it has one }
function ItemForeign(const Item: string; out Name: string; out Cols: TStringArray): Boolean;

implementation

const
  Letters = ['a'..'z', 'A'..'Z', '_', #128..#255];

procedure PushText(var List: TStringArray; const Text: string);
begin
  SetLength(List, Length(List) + 1);
  List[High(List)] := Text;
end;

{ ---------- TLexer ---------- }

procedure TLexer.Init(const Sql: string);
begin
  Cursor := PChar(Sql);
  Start := Cursor;
  FStop := Cursor + Length(Sql);
  Kind := tkEnd;
  Text := '';
  Raw := '';
end;

function TLexer.Next: Boolean;
var
  Close: Char;
begin
  repeat
    while (Cursor < FStop) and (Cursor^ <= ' ') do Inc(Cursor);
    if (Cursor[0] = '-') and (Cursor[1] = '-') then
      while (Cursor < FStop) and (Cursor^ <> #10) do Inc(Cursor)
    else if (Cursor[0] = '/') and (Cursor[1] = '*') then
    begin
      Inc(Cursor, 2);
      while (Cursor < FStop) and not ((Cursor[0] = '*') and (Cursor[1] = '/')) do Inc(Cursor);
      if Cursor < FStop then Inc(Cursor, 2);
    end
    else
      Break;
  until False;
  Start := Cursor;
  Text := '';
  Raw := '';
  if Cursor >= FStop then
  begin
    Kind := tkEnd;
    Exit(False);
  end;
  case Cursor^ of
    '`', '"', '[', '''':
      begin
        if Cursor^ = '''' then Kind := tkText else Kind := tkName;
        if Cursor^ = '[' then Close := ']' else Close := Cursor^;
        Inc(Cursor);
        while Cursor < FStop do
        begin
          if Cursor^ = Close then
          begin
            Inc(Cursor);
            { doubled = the character itself }
            if (Cursor >= FStop) or (Cursor^ <> Close) then Break;
          end;
          { the text of a string is of no use here, and can be long }
          if Kind = tkName then Text := Text + Cursor^;
          Inc(Cursor);
        end;
        Raw := Text;
      end;
    '?':
      begin
        Kind := tkParam;
        Inc(Cursor);
        while Cursor^ in ['0'..'9'] do Inc(Cursor);
        SetString(Text, Start + 1, Cursor - Start - 1);
      end;
  else
    if Cursor^ in Letters then
    begin
      Kind := tkWord;
      while (Cursor < FStop) and (Cursor^ in Letters + ['0'..'9', '$']) do Inc(Cursor);
      SetString(Raw, Start, Cursor - Start);
      Text := UpperCase(Raw);
    end
    else
    begin
      Kind := tkSymbol;
      Text := Cursor^;
      if Cursor^ in ['0'..'9'] then
        while (Cursor < FStop) and (Cursor^ in ['0'..'9', '.']) do Inc(Cursor)
      else
        Inc(Cursor);
    end;
  end;
  Result := True;
end;

function TLexer.IsWord(const Word_: string): Boolean;
begin
  Result := (Kind = tkWord) and (Text = Word_);
end;

function TLexer.IsSymbol(Character: Char): Boolean;
begin
  Result := (Kind = tkSymbol) and (Text = Character);
end;

function TLexer.IsIdent: Boolean;
begin
  Result := Kind in [tkWord, tkName];
end;

function TLexer.Peek: Char;
var
  Ahead: PChar;
begin
  Ahead := Cursor;
  while (Ahead < FStop) and (Ahead^ <= ' ') do Inc(Ahead);
  if Ahead < FStop then Result := Ahead^ else Result := #0;
end;

function TLexer.PeekWord(const Word_: string): Boolean;
var
  Ahead: TLexer;
begin
  Ahead := Self;
  Ahead.Next;
  Result := Ahead.IsWord(Word_);
end;

procedure TLexer.SkipParens;
var
  Depth: Integer;
begin
  Depth := 1;
  while (Depth > 0) and Next do
    if IsSymbol('(') then Inc(Depth) else if IsSymbol(')') then Dec(Depth);
end;

function TLexer.Rest: string;
begin
  SetString(Result, Cursor, FStop - Cursor);
  Result := Trim(Result);
end;

{ ---------- lists ---------- }

function SplitList(const Sql: string): TStringArray;
var
  Lexer: TLexer;
  From: PChar;
  Part: string;
begin
  Result := nil;
  Lexer.Init(Sql);
  From := Lexer.Cursor;
  while Lexer.Next do
    if Lexer.IsSymbol('(') then Lexer.SkipParens
    else if Lexer.IsSymbol(',') then
    begin
      SetString(Part, From, Lexer.Start - From);
      PushText(Result, Trim(Part));
      From := Lexer.Cursor;
    end;
  SetString(Part, From, Lexer.Start - From);
  if Trim(Part) <> '' then PushText(Result, Trim(Part));
end;

function HasAggregate(const Sql: string): Boolean;
var
  Lexer: TLexer;
  Found: Boolean;
begin
  Result := False;
  Lexer.Init(Sql);
  while Lexer.Next do
    if Lexer.IsSymbol('(') and (Lexer.PeekWord('SELECT') or Lexer.PeekWord('WITH')) then Lexer.SkipParens
    else if (Lexer.Kind = tkWord) and (Lexer.Peek = '(') then
    begin
      case Lexer.Text of
        'COUNT', 'SUM', 'AVG', 'MIN', 'MAX', 'TOTAL', 'GROUP_CONCAT', 'STRING_AGG', 'JSON_GROUP_ARRAY', 'JSON_GROUP_OBJECT': Found := True;
      else
        Found := False;
      end;
      if not Found then Continue;
      Lexer.Next;
      Lexer.SkipParens;
      if not Lexer.PeekWord('OVER') then Exit(True);
    end;
end;

function NumberParams(const Sql: string; var Last: Integer): string;
var
  Lexer: TLexer;
  From: PChar;
  Part: string;
begin
  if Pos('?', Sql) = 0 then Exit(Sql);
  Result := '';
  Lexer.Init(Sql);
  From := Lexer.Cursor;
  while Lexer.Next do
    if Lexer.Kind = tkParam then
    begin
      Inc(Last);
      SetString(Part, From, Lexer.Start - From);
      Result := Result + Part + '?' + IntToStr(Last);
      From := Lexer.Cursor;
    end;
  SetString(Part, From, Lexer.Cursor - From);
  Result := Result + Part;
end;

{ ---------- parameters ---------- }

function MapParams(const Sql: string; out Table: string): TParamUses;
var
  Lexer: TLexer;
  Count, Column: Integer;
  Cols: TStringArray;
  Last: string;
  Compared, InList, Between: Boolean;

  procedure Use(const Name: string; IsWrite: Boolean);
  var
    Index: Integer;
  begin
    if Lexer.Text = '' then Index := Count else Index := StrToInt(Lexer.Text) - 1;
    if Index >= Length(Result) then SetLength(Result, (Index + 1) * 2);
    if Index >= Count then Count := Index + 1;
    if Result[Index].IsWrite then Exit;
    Result[Index].Column := Name;
    Result[Index].IsWrite := IsWrite;
  end;

  { [schema.]name }
  procedure ReadTable;
  begin
    Table := Lexer.Raw;
    while Lexer.Peek = '.' do
    begin
      Lexer.Next;
      Lexer.Next;
      Table := Lexer.Raw;
    end;
  end;

  procedure ReadInsert;
  var
    Depth: Integer;
    Alone: Boolean;
  begin
    while Lexer.Next and not Lexer.IsWord('INTO') do ;
    if not Lexer.Next then Exit;
    ReadTable;
    if not Lexer.Next or not Lexer.IsSymbol('(') then Exit;
    while Lexer.Next and not Lexer.IsSymbol(')') do
      if Lexer.IsIdent then PushText(Cols, Lexer.Raw);
    if not Lexer.Next or not Lexer.IsWord('VALUES') then Exit;
    while (Lexer.Peek in ['(', ',']) and Lexer.Next do
    begin
      if not Lexer.IsSymbol('(') then Continue;
      Depth := 1;
      Column := 0;
      Alone := True;
      while (Depth > 0) and Lexer.Next do
      begin
        if Lexer.Kind = tkParam then
        begin
          if Alone and (Depth = 1) and (Column < Length(Cols)) and (Lexer.Peek in [',', ')']) then Use(Cols[Column], True) else Use('', False);
        end
        else if Lexer.IsSymbol('(') then Inc(Depth)
        else if Lexer.IsSymbol(')') then Dec(Depth);
        Alone := (Depth = 1) and Lexer.IsSymbol(',');
        if Alone then Inc(Column);
      end;
    end;
  end;

  { SET column = ?, column = ? }
  procedure ReadUpdate;
  var
    Name: string;
    First: Boolean;
  begin
    Lexer.Next;
    if Lexer.IsWord('OR') then
    begin
      Lexer.Next;
      Lexer.Next;
    end;
    ReadTable;
    while Lexer.Next and not Lexer.IsWord('SET') do ;
    Name := '';
    First := True;
    while not (Lexer.PeekWord('WHERE') or Lexer.PeekWord('FROM')) and Lexer.Next do
      if Lexer.IsSymbol('(') then
      begin
        { an expression: its parameters are of no column }
        Column := 1;
        while (Column > 0) and Lexer.Next do
          if Lexer.IsSymbol('(') then Inc(Column) else if Lexer.IsSymbol(')') then Dec(Column)
          else if Lexer.Kind = tkParam then Use('', False);
      end
      else if Lexer.IsSymbol(',') then First := True
      else if First and Lexer.IsIdent then Name := Lexer.Raw
      else if First and Lexer.IsSymbol('=') then First := False
      else if Lexer.Kind = tkParam then
      begin
        if (Name <> '') and ((Lexer.Peek in [',', #0]) or Lexer.PeekWord('WHERE') or Lexer.PeekWord('FROM')) then Use(Name, True) else Use('', False);
        Name := '';
      end
      else if not Lexer.IsSymbol('.') then Name := '';
  end;

  procedure Forget;
  begin
    Last := '';
    Compared := False;
    InList := False;
    Between := False;
  end;

begin
  Result := nil;
  Count := 0;
  Cols := nil;
  Table := '';
  Lexer.Init(Sql);
  if not Lexer.Next then Exit;
  if Lexer.IsWord('INSERT') or Lexer.IsWord('REPLACE') then ReadInsert
  else if Lexer.IsWord('UPDATE') then ReadUpdate;
  Forget;
  while Lexer.Next do
    case Lexer.Kind of
      tkParam: if Compared then Use(Last, False) else Use('', False);
      tkName: begin Forget; Last := Lexer.Raw; end;
      tkWord:
        case Lexer.Text of
          'IN', 'BETWEEN':
            begin
              Compared := Last <> '';
              InList := Lexer.Text = 'IN';
              Between := not InList;
            end;
          'NOT', 'IS': Compared := Last <> '';
          'AND': if Between then Between := False else Forget;
        else
          Forget;
          { no keyword is the name of a date column }
          if Lexer.Peek <> '(' then Last := Lexer.Raw;
        end;
      tkSymbol:
        case Lexer.Text[1] of
          '=', '<', '>', '!': Compared := Last <> '';
          '(', ',': if not InList then Forget;
          '.': ;
        else
          Forget;
        end;
    end;
  SetLength(Result, Count);
end;

{ ---------- CREATE TABLE ---------- }

function ParseTable(const Sql: string): TTableSql;
var
  Lexer: TLexer;
  From: PChar;
  Body: string;
begin
  Result.Items := nil;
  Lexer.Init(Sql);
  Lexer.Next;
  Lexer.Next;
  Result.IsTemporary := Lexer.IsWord('TEMP') or Lexer.IsWord('TEMPORARY');
  while Lexer.Next and not Lexer.IsSymbol('(') do ;
  From := Lexer.Cursor;
  Lexer.SkipParens;
  SetString(Body, From, Lexer.Start - From);
  Result.Items := SplitList(Body);
  Result.Tail := Lexer.Rest;
end;

function ItemColumn(const Item: string): string;
var
  Lexer: TLexer;
begin
  Lexer.Init(Item);
  Lexer.Next;
  if Lexer.Kind = tkWord then
    case Lexer.Text of
      'CONSTRAINT', 'PRIMARY', 'UNIQUE', 'FOREIGN', 'CHECK': Exit('');
    end;
  Result := Lexer.Raw;
end;

function ItemForeign(const Item: string; out Name: string; out Cols: TStringArray): Boolean;
var
  Lexer: TLexer;
begin
  Name := '';
  Cols := nil;
  Lexer.Init(Item);
  Lexer.Next;
  if Lexer.IsWord('CONSTRAINT') then
  begin
    Lexer.Next;
    Name := Lexer.Raw;
    Lexer.Next;
  end;
  Result := Lexer.IsWord('FOREIGN');
  if not Result then Exit;
  while Lexer.Next and not Lexer.IsSymbol('(') do ;
  while Lexer.Next and not Lexer.IsSymbol(')') do
    if Lexer.IsIdent then PushText(Cols, Lexer.Raw);
end;

end.
