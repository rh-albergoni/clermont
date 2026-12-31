{ Localized text: Trans('validation.required', ['attribute', 'name']), TransChoice and a locale per request.

  en and pt_BR ship in the binary. Project files, read once by Lang.Load('lang') at boot:
    lang/en/messages.json        { "hello": "Hi, :name", "errors": { "shipping": "..." } }  ->  messages.hello, messages.errors.shipping
    lang/pt_BR.json              { "I love programming.": "Adoro programar." }        ->  the key is the text itself
  Locale: the one of the thread (SetLocale, valid until the current scope ends), or the default; a missing text comes from the fallback, or returns the key. }
unit Clermont.Lang;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Clermont.Scope, Clermont.Json, Clermont.Contracts, Clermont.Unicode, Clermont.Lang.Data;

type
  ELang = class(Exception);

  { Texts of one locale. Immutable once published }
  TCatalog = class
  private
    FLocale: string;
    FKeys, FValues: array of string;
    FSlots: array of Integer; { index + 1 }
    FCount: Integer;
    FWild: TStringArray;      { keys with "*" }
    procedure Rehash;
    procedure Put(const Key, Value: string);
    function IndexOf(const Key: string): Integer;
  public
    function Find(const Key: string; out Value: string): Boolean;
    { exact key or, failing that, one with a wildcard: Prefix + 'items.*.qty' works for 'items.3.qty' }
    function FindPattern(const Prefix, Name: string; out Value: string): Boolean;
    property Locale: string read FLocale;
  end;

  { App.SetLocale etc. may point here }
  Lang = class
  public
    { at boot. Dir: folder with pt_BR/, en/, pt_BR.json... }
    class procedure Load(const Dir: string); static;
    { adds or replaces texts in code, at boot: Lang.AddLines('en', ['messages.hello', 'Hi']) }
    class procedure AddLines(const ALocale: string; const Pairs: array of string); static;
    { application default: en, falling back to en. At boot }
    class procedure SetDefault(const ALocale: string; const AFallback: string = 'en'); static;
    { locale of this request. Accepts pt-BR, pt, en_US...; False (and nothing changes) if there is no translation }
    class function SetLocale(const ALocale: string): Boolean; static;
    class function Locale: string; static;
    class function IsLocale(const ALocale: string): Boolean; static;
    { best available locale for the Accept-Language header; '' if none }
    class function Preferred(const AcceptLanguage: string): string; static;
    class function Available: TStringArray; static;
    class function Has(const Key: string): Boolean; static;
    { only looks it up: False if it does not exist in any of the current locales }
    class function Find(const Key: string; out Value: string): Boolean; static;
    class function FindPattern(const Prefix, Name: string; out Value: string): Boolean; static;
    { writes the framework texts to Dir, without replacing existing files. Returns how many were written }
    class function Publish(const Dir: string): Integer; static;
  end;

{ Name, value pairs: they replace :name, :Name (first letter uppercase) and :NAME }
function Trans(const Key: string): string;
function Trans(const Key: string; const Pairs: array of const): string;
function Trans(const Key: string; const Pairs: array of const; const Locale: string): string;
{ 'One apple|:count apples' or '(0) None|[1,19] Some|[20,*] Many', with braces instead of the parentheses }
function TransChoice(const Key: string; Number: Int64): string;
function TransChoice(const Key: string; Number: Int64; const Pairs: array of const): string;
function TransChoice(const Key: string; Number: Int64; const Pairs: array of const; const Locale: string): string;
{ same as Trans }
function __(const Key: string): string;
function __(const Key: string; const Pairs: array of const): string;

{ replaces the placeholders in a single pass: a value containing ":other" is not replaced again }
function ReplaceVars(const Line: string; const Pairs: array of string): string;
function ChoosePlural(const Line: string; Number: Int64; const Locale: string): string;
{ converts an array of const to texts }
function ConstToStrings(const Args: array of const): TStringArray;
function ConstToString(const Item: TVarRec): string;
{ 'items.*.qty' works for 'items.3.qty'; the "*" does not go past the dot }
function MatchesPattern(const Pattern, Name: string): Boolean;

implementation

type
  TState = class
  public
    Catalogs: array of TCatalog;
    Default, Fallback: TCatalog;
  end;

  { restores the previous locale when the scope (the request) ends }
  TLocaleGuard = class(TManaged)
  public
    Before: TCatalog;
    destructor Destroy; override;
  end;

var
  State: TState;                 { replaced as a whole, never modified }
  Lock: TRTLCriticalSection;
  Retired: TFPList;              { old states and catalogs: some thread may still be reading them }

threadvar
  Current: TCatalog;

destructor TLocaleGuard.Destroy;
begin
  Current := Before;
  inherited Destroy;
end;

{ ---------- TCatalog ---------- }

function HashOf(const Text: string): Cardinal;
var
  I: Integer;
begin
  {$push}{$Q-}{$R-}
  Result := 2166136261;
  for I := 1 to Length(Text) do Result := (Result xor Ord(Text[I])) * 16777619;
  {$pop}
end;

function TCatalog.IndexOf(const Key: string): Integer;
var
  Hash: Cardinal;
begin
  if FSlots = nil then Exit(-1);
  Hash := HashOf(Key) and Cardinal(High(FSlots));
  while FSlots[Hash] <> 0 do
  begin
    Result := FSlots[Hash] - 1;
    if FKeys[Result] = Key then Exit;
    Hash := (Hash + 1) and Cardinal(High(FSlots));
  end;
  Result := -1;
end;

procedure TCatalog.Rehash;
var
  I, Size: Integer;
  Hash: Cardinal;
begin
  Size := 64;
  while Size < FCount * 2 + 2 do Size := Size * 2;
  FSlots := nil;
  SetLength(FSlots, Size);
  for I := 0 to FCount - 1 do
  begin
    Hash := HashOf(FKeys[I]) and Cardinal(Size - 1);
    while FSlots[Hash] <> 0 do Hash := (Hash + 1) and Cardinal(Size - 1);
    FSlots[Hash] := I + 1;
  end;
end;

procedure TCatalog.Put(const Key, Value: string);
var
  Position: Integer;
  Hash: Cardinal;
begin
  Position := IndexOf(Key);
  if Position >= 0 then
  begin
    FValues[Position] := Value;
    Exit;
  end;
  if FCount = Length(FKeys) then
  begin
    SetLength(FKeys, FCount * 2 + 32);
    SetLength(FValues, Length(FKeys));
  end;
  FKeys[FCount] := Key;
  FValues[FCount] := Value;
  Inc(FCount);
  if FCount * 2 + 2 > Length(FSlots) then Rehash
  else
  begin
    Hash := HashOf(Key) and Cardinal(High(FSlots));
    while FSlots[Hash] <> 0 do Hash := (Hash + 1) and Cardinal(High(FSlots));
    FSlots[Hash] := FCount;
  end;
  if Pos('*', Key) > 0 then
  begin
    SetLength(FWild, Length(FWild) + 1);
    FWild[High(FWild)] := Key;
  end;
end;

function TCatalog.Find(const Key: string; out Value: string): Boolean;
var
  Position: Integer;
begin
  Position := IndexOf(Key);
  Result := Position >= 0;
  if Result then Value := FValues[Position];
end;

function MatchesPattern(const Pattern, Name: string): Boolean;
var
  Cursor, Scan: PChar;
begin
  Cursor := PChar(Pattern);
  Scan := PChar(Name);
  while Cursor^ <> #0 do
  begin
    if Cursor^ = '*' then
    begin
      Inc(Cursor);
      { the segment goes up to the next dot; "*" followed by text in the same segment is not used }
      while not (Scan^ in [#0, '.']) do Inc(Scan);
    end
    else
    begin
      if Cursor^ <> Scan^ then Exit(False);
      Inc(Cursor);
      Inc(Scan);
    end;
  end;
  Result := Scan^ = #0;
end;

function TCatalog.FindPattern(const Prefix, Name: string; out Value: string): Boolean;
var
  I: Integer;
  Full: string;
begin
  Full := Prefix + Name;
  Result := Find(Full, Value);
  if Result then Exit;
  for I := 0 to High(FWild) do
    if MatchesPattern(FWild[I], Full) then Exit(Find(FWild[I], Value));
end;

{ ---------- state ---------- }

{ pt-BR, pt_br -> as it is in the catalog }
function SameLocale(const Left, Right: string): Boolean;
begin
  Result := SameText(StringReplace(Left, '-', '_', [rfReplaceAll]), Right);
end;

function CatalogOf(State: TState; const ALocale: string): TCatalog;
var
  Catalog: TCatalog;
  Position: Integer;
  Base: string;
begin
  for Catalog in State.Catalogs do
    if SameLocale(ALocale, Catalog.FLocale) then Exit(Catalog);
  { language only: pt matches pt_BR, en_US matches en. The default takes precedence }
  Position := 1;
  while (Position <= Length(ALocale)) and not (ALocale[Position] in ['-', '_']) do Inc(Position);
  Base := Copy(ALocale, 1, Position - 1);
  if Base = '' then Exit(nil);
  Result := nil;
  for Catalog in State.Catalogs do
    if SameText(Copy(Catalog.FLocale, 1, Length(Base)), Base) and
      ((Length(Catalog.FLocale) = Length(Base)) or (Catalog.FLocale[Length(Base) + 1] = '_')) and
      ((Result = nil) or (Catalog = State.Default)) then
      Result := Catalog;
end;

{ copies the state so it can be changed; publish it with Publish }
function CloneState: TState;
var
  I: Integer;
  Catalog, Fallback: TCatalog;
begin
  Result := TState.Create;
  if State = nil then Exit;
  SetLength(Result.Catalogs, Length(State.Catalogs));
  for I := 0 to High(State.Catalogs) do
  begin
    Catalog := State.Catalogs[I];
    Fallback := TCatalog.Create;
    Fallback.FLocale := Catalog.FLocale;
    Fallback.FKeys := Copy(Catalog.FKeys);
    Fallback.FValues := Copy(Catalog.FValues);
    Fallback.FSlots := Copy(Catalog.FSlots);
    Fallback.FWild := Copy(Catalog.FWild);
    Fallback.FCount := Catalog.FCount;
    Result.Catalogs[I] := Fallback;
    if Catalog = State.Default then Result.Default := Fallback;
    if Catalog = State.Fallback then Result.Fallback := Fallback;
  end;
end;

procedure FreeState(State: TState);
var
  Catalog: TCatalog;
begin
  if State = nil then Exit;
  for Catalog in State.Catalogs do Catalog.Free;
  State.Free;
end;

procedure PublishState(AState: TState);
begin
  if State <> nil then Retired.Add(State);
  WriteBarrier;
  State := AState;
end;

function NeedCatalog(State: TState; const ALocale: string): TCatalog;
var
  Catalog: TCatalog;
  Ch: Char;
begin
  for Catalog in State.Catalogs do
    if SameLocale(ALocale, Catalog.FLocale) then Exit(Catalog);
  if ALocale = '' then raise ELang.Create('Locale without a name');
  for Ch in ALocale do
    if not (Ch in ['a'..'z', 'A'..'Z', '0'..'9', '_', '-']) then raise ELang.Create('Invalid locale name: ' + ALocale);
  Result := TCatalog.Create;
  Result.FLocale := StringReplace(ALocale, '-', '_', [rfReplaceAll]);
  SetLength(State.Catalogs, Length(State.Catalogs) + 1);
  State.Catalogs[High(State.Catalogs)] := Result;
end;

procedure PutPairs(Catalog: TCatalog; const Pairs: array of string);
var
  I: Integer;
begin
  if Odd(Length(Pairs)) then raise ELang.Create('Lang: expected key, text pairs');
  for I := 0 to Length(Pairs) div 2 - 1 do Catalog.Put(Pairs[I * 2], Pairs[I * 2 + 1]);
end;

{ ---------- Lang ---------- }

procedure Flatten(Catalog: TCatalog; const Prefix: string; Node: TJson);
var
  Item: TJson;
  Index: Integer;
  Key: string;
begin
  Item := Node.First;
  Index := 0;
  while Item <> nil do
  begin
    if Node.Kind = jkObject then Key := Prefix + Item.Key else Key := Prefix + IntToStr(Index);
    case Item.Kind of
      jkObject, jkArray: Flatten(Catalog, Key + '.', Item);
      jkNull: ;
    else
      Catalog.Put(Key, Item.AsString);
    end;
    Inc(Index);
    Item := Item.Next;
  end;
end;

procedure LoadFile(Catalog: TCatalog; const FileName, Prefix: string);
var
  Stream: TFileStream;
  Text: string;
  Root: TJson;
begin
  Text := '';
  Stream := TFileStream.Create(FileName, fmOpenRead or fmShareDenyWrite);
  try
    SetLength(Text, Stream.Size);
    if Text <> '' then Stream.ReadBuffer(Text[1], Length(Text));
  finally
    Stream.Free;
  end;
  if Copy(Text, 1, 3) = #$EF#$BB#$BF then Delete(Text, 1, 3);
  BeginScope;
  try
    try
      Root := ParseJson(Text);
    except
      on EJson do raise ELang.Create('Invalid JSON in ' + FileName);
    end;
    if Root.Kind <> jkObject then raise ELang.Create('Expected a JSON object in ' + FileName);
    Flatten(Catalog, Prefix, Root);
  finally
    EndScope;
  end;
end;

class procedure Lang.Load(const Dir: string);
var
  State: TState;
  Root: string;

  procedure Scan(const Path: string; ALocale: string);
  var
    Entry: TSearchRec;
    Names: TStringList;
    I: Integer;
  begin
    Names := TStringList.Create;
    try
      Names.Sorted := True;
      if FindFirst(Path + '*', faAnyFile, Entry) = 0 then
      begin
        repeat
          if (Entry.Name <> '.') and (Entry.Name <> '..') then Names.AddObject(Entry.Name, TObject(PtrUInt(Entry.Attr and faDirectory)));
        until FindNext(Entry) <> 0;
        FindClose(Entry);
      end;
      for I := 0 to Names.Count - 1 do
        if Names.Objects[I] <> nil then
        begin
          { vendor/ and other folders are not locales }
          if (ALocale = '') and (Names[I] <> 'vendor') then Scan(Path + Names[I] + PathDelim, Names[I]);
        end
        else if LowerCase(ExtractFileExt(Names[I])) = '.json' then
          if ALocale = '' then LoadFile(NeedCatalog(State, ChangeFileExt(Names[I], '')), Path + Names[I], '')
          else LoadFile(NeedCatalog(State, ALocale), Path + Names[I], ChangeFileExt(Names[I], '') + '.');
    finally
      Names.Free;
    end;
  end;

begin
  Root := IncludeTrailingPathDelimiter(Dir);
  if not DirectoryExists(Root) then Exit;
  EnterCriticalSection(Lock);
  try
    State := CloneState;
    try
      Scan(Root, '');
    except
      FreeState(State);
      raise;
    end;
    PublishState(State);
  finally
    LeaveCriticalSection(Lock);
  end;
end;

class procedure Lang.AddLines(const ALocale: string; const Pairs: array of string);
var
  State: TState;
begin
  EnterCriticalSection(Lock);
  try
    State := CloneState;
    try
      PutPairs(NeedCatalog(State, ALocale), Pairs);
    except
      FreeState(State);
      raise;
    end;
    PublishState(State);
  finally
    LeaveCriticalSection(Lock);
  end;
end;

class procedure Lang.SetDefault(const ALocale: string; const AFallback: string);
var
  State: TState;
begin
  EnterCriticalSection(Lock);
  try
    State := CloneState;
    State.Default := CatalogOf(State, ALocale);
    State.Fallback := CatalogOf(State, AFallback);
    if (State.Default = nil) or ((State.Fallback = nil) and (AFallback <> '')) then
    begin
      FreeState(State);
      raise ELang.Create('Locale without translations: ' + ALocale + ', ' + AFallback);
    end;
    PublishState(State);
  finally
    LeaveCriticalSection(Lock);
  end;
end;

function Active: TCatalog; inline;
begin
  Result := Current;
  if Result = nil then Result := State.Default;
end;

class function Lang.SetLocale(const ALocale: string): Boolean;
var
  Catalog: TCatalog;
  LocaleGuard: TLocaleGuard;
begin
  Catalog := CatalogOf(State, ALocale);
  Result := Catalog <> nil;
  if not Result or (Catalog = Active) then Exit;
  if CurrentScope <> nil then
  begin
    LocaleGuard := TLocaleGuard.Create;
    LocaleGuard.Before := Current;
  end;
  Current := Catalog;
end;

class function Lang.Locale: string;
begin
  Result := Active.FLocale;
end;

class function Lang.IsLocale(const ALocale: string): Boolean;
begin
  Result := SameLocale(ALocale, Active.FLocale);
end;

class function Lang.Available: TStringArray;
var
  I: Integer;
  Shared: TState;
begin
  Shared := State;
  Result := nil;
  SetLength(Result, Length(Shared.Catalogs));
  for I := 0 to High(Shared.Catalogs) do Result[I] := Shared.Catalogs[I].FLocale;
end;

class function Lang.Preferred(const AcceptLanguage: string): string;
var
  Cursor, Start: PChar;
  Tag: string;
  Value, Best, Scale: Integer;
  Count: Integer;
  Catalog: TCatalog;
  Shared: TState;
begin
  Result := '';
  Best := 0;
  Count := 0;
  Shared := State;
  Cursor := PChar(AcceptLanguage);
  while (Cursor^ <> #0) and (Count < 20) do
  begin
    Inc(Count);
    while Cursor^ in [' ', #9, ','] do Inc(Cursor);
    Start := Cursor;
    while Cursor^ in ['a'..'z', 'A'..'Z', '0'..'9', '-', '_', '*'] do Inc(Cursor);
    SetString(Tag, Start, Cursor - Start);
    Value := 1000;
    while not (Cursor^ in [#0, ',']) do
    begin
      if (Cursor^ = 'q') and (Cursor[1] = '=') then
      begin
        Inc(Cursor, 2);
        Value := 0;
        Scale := 1000;
        while Cursor^ in ['0'..'9', '.'] do
        begin
          if Cursor^ <> '.' then
          begin
            Inc(Value, (Ord(Cursor^) - 48) * Scale);
            Scale := Scale div 10;
          end;
          Inc(Cursor);
        end;
        Continue;
      end;
      Inc(Cursor);
    end;
    if Value <= Best then Continue;
    if Tag = '*' then Catalog := Shared.Default else Catalog := CatalogOf(Shared, Tag);
    if Catalog <> nil then
    begin
      Best := Value;
      Result := Catalog.FLocale;
    end;
  end;
end;

class function Lang.Find(const Key: string; out Value: string): Boolean;
var
  Shared: TState;
  Catalog: TCatalog;
begin
  Shared := State;
  Catalog := Active;
  Result := Catalog.Find(Key, Value) or ((Shared.Fallback <> nil) and (Shared.Fallback.FLocale <> Catalog.FLocale) and Shared.Fallback.Find(Key, Value));
end;

class function Lang.FindPattern(const Prefix, Name: string; out Value: string): Boolean;
var
  Shared: TState;
  Catalog: TCatalog;
begin
  Shared := State;
  Catalog := Active;
  Result := Catalog.FindPattern(Prefix, Name, Value) or
    ((Shared.Fallback <> nil) and (Shared.Fallback.FLocale <> Catalog.FLocale) and Shared.Fallback.FindPattern(Prefix, Name, Value));
end;

class function Lang.Has(const Key: string): Boolean;
var
  Value: string;
begin
  Result := Find(Key, Value);
end;

class function Lang.Publish(const Dir: string): Integer;
var
  Written: Integer;

  procedure Save(const FileName, Prefix: string; const Pairs: array of string);
  var
    Writer: TJsonWriter;
    I: Integer;
    First: Boolean;
    Stream: TFileStream;
  begin
    if FileExists(FileName) then Exit;
    if not ForceDirectories(ExtractFilePath(FileName)) then raise ELang.Create('Could not create ' + ExtractFilePath(FileName));
    Writer.Buf := '';
    Writer.Len := 0;
    Writer.Add('{');
    First := True;
    for I := 0 to Length(Pairs) div 2 - 1 do
    begin
      if Copy(Pairs[I * 2], 1, Length(Prefix)) <> Prefix then Continue;
      if not First then Writer.Ch(',');
      First := False;
      Writer.Add(#10'    ');
      Writer.Text(Copy(Pairs[I * 2], Length(Prefix) + 1, MaxInt));
      Writer.Add(': ');
      Writer.Text(Pairs[I * 2 + 1]);
    end;
    if Prefix = 'validation.' then
      Writer.Add(','#10#10'    "custom": {},'#10'    "attributes": {},'#10'    "values": {}');
    Writer.Add(#10'}'#10);
    Stream := TFileStream.Create(FileName, fmCreate);
    try
      Stream.WriteBuffer(Writer.Buf[1], Writer.Len);
    finally
      Stream.Free;
    end;
    Inc(Written);
  end;

  procedure Groups(const ALocale: string; const Pairs: array of string);
  begin
    Save(Dir + PathDelim + ALocale + PathDelim + 'auth.json', 'auth.', Pairs);
    Save(Dir + PathDelim + ALocale + PathDelim + 'http.json', 'http.', Pairs);
    Save(Dir + PathDelim + ALocale + PathDelim + 'pagination.json', 'pagination.', Pairs);
    Save(Dir + PathDelim + ALocale + PathDelim + 'passwords.json', 'passwords.', Pairs);
    Save(Dir + PathDelim + ALocale + PathDelim + 'validation.json', 'validation.', Pairs);
  end;

begin
  Written := 0;
  Groups('pt_BR', LangPtBr);
  Groups('en', LangEn);
  Save(Dir + PathDelim + 'pt_BR.json', '', LangPtBrJson);
  Result := Written;
end;

{ ---------- text ---------- }

function ConstToString(const Item: TVarRec): string;
var
  Settings: TFormatSettings;
begin
  Result := '';
  case Item.VType of
    vtInteger: Result := IntToStr(Item.VInteger);
    vtInt64: Result := IntToStr(Item.VInt64^);
    vtQWord: Result := UIntToStr(Item.VQWord^);
    vtBoolean: if Item.VBoolean then Result := '1' else Result := '0';
    vtChar: Result := Item.VChar;
    vtWideChar: Result := UTF8Encode(UnicodeString(Item.VWideChar));
    vtString: Result := Item.VString^;
    vtAnsiString: Result := AnsiString(Item.VAnsiString);
    vtPChar: Result := Item.VPChar;
    vtUnicodeString: Result := UTF8Encode(UnicodeString(Item.VUnicodeString));
    vtWideString: Result := UTF8Encode(WideString(Item.VWideString));
    vtExtended, vtCurrency:
      begin
        Settings := DefaultFormatSettings;
        Settings.DecimalSeparator := '.';
        if Item.VType = vtCurrency then Result := CurrToStr(Item.VCurrency^, Settings)
        else Result := FloatToStrF(Item.VExtended^, ffGeneral, 15, 0, Settings);
      end;
  else
    raise EConvertError.Create('Value type not accepted in this list');
  end;
end;

function ConstToStrings(const Args: array of const): TStringArray;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(Args));
  for I := 0 to High(Args) do Result[I] := ConstToString(Args[I]);
end;

function ReplaceVars(const Line: string; const Pairs: array of string): string;
var
  Cursor, Start: PChar;
  I, Best, BestLen, Form, BestForm: Integer;
  Name: string;

  procedure Copy_;
  var
    Size: SizeInt;
  begin
    if Cursor = Start then Exit;
    Size := Length(Result);
    SetLength(Result, Size + (Cursor - Start));
    Move(Start^, Result[Size + 1], Cursor - Start);
  end;

begin
  if (Length(Pairs) = 0) or (Pos(':', Line) = 0) then Exit(Line);
  Result := '';
  Cursor := PChar(Line);
  Start := Cursor;
  while Cursor^ <> #0 do
  begin
    if Cursor^ <> ':' then
    begin
      Inc(Cursor);
      Continue;
    end;
    { the longest name wins: :values before :value }
    Best := -1;
    BestLen := 0;
    BestForm := 0;
    for I := 0 to Length(Pairs) div 2 - 1 do
    begin
      Name := Pairs[I * 2];
      if (Length(Name) <= BestLen) or (StrLIComp(Cursor + 1, PChar(Name), Length(Name)) <> 0) then Continue;
      if StrLComp(Cursor + 1, PChar(Name), Length(Name)) = 0 then Form := 0
      else if StrLComp(Cursor + 1, PChar(UpperCase(Name)), Length(Name)) = 0 then Form := 2
      else if (Cursor[1] = UpCase(Name[1])) and (StrLComp(Cursor + 2, PChar(Name) + 1, Length(Name) - 1) = 0) then Form := 1
      else Continue;
      Best := I;
      BestLen := Length(Name);
      BestForm := Form;
    end;
    if Best < 0 then
    begin
      Inc(Cursor);
      Continue;
    end;
    Copy_;
    case BestForm of
      0: Result := Result + Pairs[Best * 2 + 1];
      1: Result := Result + UcFirst(Pairs[Best * 2 + 1]);
    else
      Result := Result + Upper(Pairs[Best * 2 + 1]);
    end;
    Inc(Cursor, BestLen + 1);
    Start := Cursor;
  end;
  Copy_;
end;

function PluralIndex(const Locale: string; Count: Int64): Integer;
var
  Base: string;
  Position: Integer;
  M10, M100: Int64;
begin
  Count := Abs(Count);
  Position := 1;
  while (Position <= Length(Locale)) and not (Locale[Position] in ['-', '_']) do Inc(Position);
  Base := LowerCase(Copy(Locale, 1, Position - 1));
  M10 := Count mod 10;
  M100 := Count mod 100;
  case Base of
    'az', 'bo', 'dz', 'id', 'ja', 'jv', 'ka', 'km', 'kn', 'ko', 'ms', 'th', 'tr', 'vi', 'zh': Result := 0;
    'am', 'bh', 'fil', 'fr', 'gun', 'hi', 'hy', 'ln', 'mg', 'nso', 'ti', 'wa', 'xbr': Result := Ord(Count > 1);
    'be', 'bs', 'hr', 'ru', 'sr', 'uk':
      if (M10 = 1) and (M100 <> 11) then Result := 0
      else if (M10 in [2..4]) and ((M100 < 10) or (M100 >= 20)) then Result := 1
      else Result := 2;
    'cs', 'sk': if Count = 1 then Result := 0 else if Count in [2..4] then Result := 1 else Result := 2;
    'ga': if Count = 1 then Result := 0 else if Count = 2 then Result := 1 else Result := 2;
    'lt':
      if (M10 = 1) and (M100 <> 11) then Result := 0
      else if (M10 >= 2) and ((M100 < 10) or (M100 >= 20)) then Result := 1
      else Result := 2;
    'sl': if M100 = 1 then Result := 0 else if M100 = 2 then Result := 1 else if M100 in [3, 4] then Result := 2 else Result := 3;
    'mk': Result := Ord(M10 <> 1);
    'mt':
      if Count = 1 then Result := 0
      else if (Count = 0) or (M100 in [2..10]) then Result := 1
      else if M100 in [11..19] then Result := 2
      else Result := 3;
    'lv': if Count = 0 then Result := 0 else if (M10 = 1) and (M100 <> 11) then Result := 1 else Result := 2;
    'pl':
      if Count = 1 then Result := 0
      else if (M10 in [2..4]) and ((M100 < 12) or (M100 > 14)) then Result := 1
      else Result := 2;
    'cy': if Count = 1 then Result := 0 else if Count = 2 then Result := 1 else if (Count = 8) or (Count = 11) then Result := 2 else Result := 3;
    'ro': if Count = 1 then Result := 0 else if (Count = 0) or (M100 in [1..19]) then Result := 1 else Result := 2;
    'ar':
      if Count <= 2 then Result := Count
      else if M100 in [3..10] then Result := 3
      else if M100 >= 11 then Result := 4
      else Result := 5;
  else
    Result := Ord(Count <> 1);
  end;
end;

function ChoosePlural(const Line: string; Number: Int64; const Locale: string): string;
var
  Parts: TStringArray;
  I, Count: Integer;
  Text: string;

  { condition at the start: removes it from Text and tells whether it matches Number }
  function Condition(var Text: string): Boolean;
  var
    Position, Stop, Code: Integer;
    Cond, Left, Right: string;
    Lo, Hi: Int64;
    Close: Char;
  begin
    Result := False;
    Position := 1;
    while (Position <= Length(Text)) and (Text[Position] in [#9, ' ']) do Inc(Position);
    if (Position > Length(Text)) or not (Text[Position] in ['[', #123]) then Exit;
    if Text[Position] = '[' then Close := ']' else Close := #125;
    Stop := Position + 1;
    while (Stop <= Length(Text)) and (Text[Stop] in ['0'..'9', '-', ',', '*', ' ']) do Inc(Stop);
    if (Stop > Length(Text)) or (Text[Stop] <> Close) then Exit;
    Cond := Copy(Text, Position + 1, Stop - Position - 1);
    Delete(Text, 1, Stop);
    Code := Pos(',', Cond);
    if Code = 0 then
    begin
      Left := Cond;
      Right := Cond;
    end
    else
    begin
      Left := Copy(Cond, 1, Code - 1);
      Right := Copy(Cond, Code + 1, MaxInt);
    end;
    if Trim(Left) = '*' then Lo := Low(Int64)
    else if not TryStrToInt64(Trim(Left), Lo) then Exit;
    if Trim(Right) = '*' then Hi := High(Int64)
    else if not TryStrToInt64(Trim(Right), Hi) then Exit;
    Result := (Number >= Lo) and (Number <= Hi);
  end;

begin
  if Pos('|', Line) = 0 then
  begin
    Text := Line;
    if Condition(Text) then Exit(Trim(Text));
    Exit(Text);
  end;
  Parts := TStringArray(Line.Split(['|']));
  for I := 0 to High(Parts) do
    if Condition(Parts[I]) then Exit(Trim(Parts[I]));
  Count := PluralIndex(Locale, Number);
  if Count > High(Parts) then Count := 0;
  Result := Parts[Count];
end;

function Line(const Key, ALocale: string; out Used: string): string;
var
  Shared: TState;
  Catalog: TCatalog;
begin
  Shared := State;
  if ALocale = '' then Catalog := Active else Catalog := CatalogOf(Shared, ALocale);
  if Catalog <> nil then
  begin
    Used := Catalog.FLocale;
    if Catalog.Find(Key, Result) then Exit;
  end;
  if Shared.Fallback <> nil then
  begin
    Used := Shared.Fallback.FLocale;
    if Shared.Fallback.Find(Key, Result) then Exit;
  end;
  { the key itself: in xx.json files it is the English text }
  Result := Key;
end;

function Trans(const Key: string): string;
var
  Used: string;
begin
  Result := Line(Key, '', Used);
end;

function Trans(const Key: string; const Pairs: array of const): string;
begin
  Result := Trans(Key, Pairs, '');
end;

function Trans(const Key: string; const Pairs: array of const; const Locale: string): string;
var
  Used: string;
begin
  if Odd(Length(Pairs)) then raise ELang.Create('Trans: expected name, value pairs');
  Result := ReplaceVars(Line(Key, Locale, Used), ConstToStrings(Pairs));
end;

function TransChoice(const Key: string; Number: Int64): string;
begin
  Result := TransChoice(Key, Number, [], '');
end;

function TransChoice(const Key: string; Number: Int64; const Pairs: array of const): string;
begin
  Result := TransChoice(Key, Number, Pairs, '');
end;

function TransChoice(const Key: string; Number: Int64; const Pairs: array of const; const Locale: string): string;
var
  Used: string;
  Values: TStringArray;
  Text: string;
begin
  if Odd(Length(Pairs)) then raise ELang.Create('TransChoice: expected name, value pairs');
  Text := Line(Key, Locale, Used);
  Values := ConstToStrings(Pairs);
  { a :count you pass takes precedence }
  SetLength(Values, Length(Values) + 2);
  Values[High(Values) - 1] := 'count';
  Values[High(Values)] := IntToStr(Number);
  Result := ReplaceVars(ChoosePlural(Text, Number, Used), Values);
end;

function __(const Key: string): string;
begin
  Result := Trans(Key);
end;

function __(const Key: string; const Pairs: array of const): string;
begin
  Result := Trans(Key, Pairs, '');
end;

procedure Setup;
var
  NewState: TState;
  PtBr: TCatalog;
  I: Integer;
begin
  NewState := TState.Create;
  NewState.Default := NeedCatalog(NewState, 'en');
  NewState.Fallback := NewState.Default;
  PtBr := NeedCatalog(NewState, 'pt_BR');
  PutPairs(PtBr, LangPtBr);
  PutPairs(PtBr, LangPtBrJson);
  PutPairs(NewState.Default, LangEn);
  for I := 0 to Length(LangPtBrJson) div 2 - 1 do NewState.Default.Put(LangPtBrJson[I * 2], LangPtBrJson[I * 2]);
  State := NewState;
end;

procedure Cleanup;
var
  I: Integer;
begin
  FreeState(State);
  for I := 0 to Retired.Count - 1 do FreeState(TState(Retired[I]));
  Retired.Free;
end;

initialization
  InitCriticalSection(Lock);
  Retired := TFPList.Create;
  Setup;

finalization
  Cleanup;
  DoneCriticalSection(Lock);

end.
