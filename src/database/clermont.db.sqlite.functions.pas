{ What MySQL has and SQLite does not: text compared without case or accents, LIKE, REGEXP, full-text search, dates and a few
  functions common in handwritten SQL. They run inside the program, so a query costs no round trip. }
unit Clermont.Db.Sqlite.Functions;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Regex, Clermont.Db.Sqlite.Lib;

const
  { collation of the text columns: 'José' = 'jose' }
  TextCollation = 'clermont_ci';

type
  { what the functions keep between rows. One per connection }
  TLiteState = class
  private
    FPattern: string;
    FRegex: TRegex;
    FRandom: QWord;
    FSeeded: Boolean;
    FLockFile: string;
    FLock: THandle;
    function Lock(Seconds: Integer): Boolean;
    procedure Unlock;
  public
    constructor Create(const AFile: string);
    destructor Destroy; override;
    procedure Install(Conn: THandle_);
    { each execution starts the random sequence again }
    procedure Restart;
  end;

{ same rules as the collation }
function SameName(const First, Second: string): Boolean;

implementation

uses
  {$ifdef unix}BaseUnix, Unix,{$endif} DateUtils, unicodedata, Clermont.Unicode, Clermont.Db.Driver, Clermont.Db.Sqlite.Sql;

const
  { from U+00C0 and from U+0100: the letter without the accent. * = keeps the character, in lower case }
  Latin1 = 'aaaaaa*ceeeeiiii*nooooo*ouuuuy**aaaaaa*ceeeeiiii*nooooo*ouuuuy*y';
  LatinA = 'aaaaaaccccccccddddeeeeeeeeeegggggggghhhhiiiiiiiiii**jjkk*llllllllllnnnnnnn**oooooo**rrrrrrssssssssttttttuuuuuuuuuuuuwwyyyzzzzzzs';

{ ---------- text ---------- }

{ next character as it is compared; 0 at the end }
function Folded(var Cursor: PChar; Stop: PChar): Cardinal;

  function Special: Cardinal;
  begin
    repeat
      Result := NextChar(Cursor, Stop);
      { accents that come apart from the letter }
    until (Result < $300) or (Result > $36F) or (Cursor >= Stop);
    case Result of
      $C0..$FF: if Latin1[Result - $BF] <> '*' then Exit(Ord(Latin1[Result - $BF]));
      $100..$17F: if LatinA[Result - $FF] <> '*' then Exit(Ord(LatinA[Result - $FF]));
      $300..$36F: Exit(0);
      BadChar: Exit;
    end;
    Result := LowerChar(Result);
  end;

begin
  if Cursor >= Stop then Exit(0);
  Result := Ord(Cursor^);
  if Result >= $80 then Exit(Special);
  Inc(Cursor);
  if Result in [Ord('A')..Ord('Z')] then Result := Result or $20;
end;

function CompareText_(Left: PChar; LeftSize: SizeInt; Right: PChar; RightSize: SizeInt): Integer;
var
  LeftStop, RightStop: PChar;
  First, Second: Cardinal;
begin
  LeftStop := Left + LeftSize;
  RightStop := Right + RightSize;
  while (Left < LeftStop) and (Right < RightStop) do
  begin
    { the usual case }
    if (Left^ = Right^) and (Ord(Left^) < $80) then
    begin
      Inc(Left);
      Inc(Right);
      Continue;
    end;
    First := Folded(Left, LeftStop);
    Second := Folded(Right, RightStop);
    if First < Second then Exit(-1);
    if First > Second then Exit(1);
  end;
  { only separate accents left: equal }
  First := Folded(Left, LeftStop);
  Second := Folded(Right, RightStop);
  if First < Second then Exit(-1);
  Result := Ord(First > Second);
end;

function SameName(const First, Second: string): Boolean;
begin
  Result := CompareText_(PChar(First), Length(First), PChar(Second), Length(Second)) = 0;
end;

function Collate(Arg: Pointer; LeftSize: LongInt; Left: PChar; RightSize: LongInt; Right: PChar): LongInt; cdecl;
begin
  Result := CompareText_(Left, LeftSize, Right, RightSize);
end;

{ % is any text, _ is one character and \ takes the next one literally }
function LikeMatch(Pattern, PatternStop, Text, TextStop: PChar; Fold: Boolean): Boolean;
var
  StarPattern, StarText, Ahead: PChar;

  function Read(var Cursor: PChar; Stop: PChar): Cardinal;
  begin
    if Fold then Result := Folded(Cursor, Stop) else Result := NextChar(Cursor, Stop);
  end;

begin
  StarPattern := nil;
  StarText := nil;
  while Text < TextStop do
  begin
    if Pattern < PatternStop then
    begin
      if Pattern^ = '%' then
      begin
        Inc(Pattern);
        if Pattern = PatternStop then Exit(True);
        StarPattern := Pattern;
        StarText := Text;
        Continue;
      end;
      if Pattern^ = '_' then
      begin
        Inc(Pattern);
        NextChar(Text, TextStop);
        Continue;
      end;
      Ahead := Pattern;
      if (Ahead^ = '\') and (Ahead + 1 < PatternStop) then Inc(Ahead);
      if Read(Ahead, PatternStop) = Read(Text, TextStop) then
      begin
        Pattern := Ahead;
        Continue;
      end;
    end;
    if StarPattern = nil then Exit(False);
    Pattern := StarPattern;
    NextChar(StarText, TextStop);
    Text := StarText;
  end;
  while (Pattern < PatternStop) and (Pattern^ = '%') do Inc(Pattern);
  Result := Pattern = PatternStop;
end;

{ ---------- arguments and results ---------- }

function IsNull(Value: Pointer): Boolean; inline;
begin
  Result := sqlite3_value_type(Value) = TYPE_NULL;
end;

function TextOf(Value: Pointer): string;
var
  Data: PChar;
begin
  Data := sqlite3_value_text(Value);
  SetString(Result, Data, sqlite3_value_bytes(Value));
end;

{ NULL when it is not a date }
function DateOf(Context: THandle_; Value: Pointer; out Moment: TDateTime): Boolean;
begin
  Result := not IsNull(Value) and ParseIsoDate(TextOf(Value), Moment);
  if not Result then sqlite3_result_null(Context);
end;

procedure Return(Context: THandle_; const Text: string);
begin
  sqlite3_result_text(Context, PChar(Text), Length(Text), Transient);
end;

function StateOf(Context: THandle_): TLiteState; inline;
begin
  Result := TLiteState(sqlite3_user_data(Context));
end;

procedure DoLike(Context: THandle_; Values: PPointer; Fold: Boolean);
var
  Pattern, Text: PChar;
begin
  Pattern := sqlite3_value_text(Values[0]);
  Text := sqlite3_value_text(Values[1]);
  if (Pattern = nil) or (Text = nil) then sqlite3_result_null(Context)
  else
    sqlite3_result_int(Context, Ord(LikeMatch(Pattern, Pattern + sqlite3_value_bytes(Values[0]), Text, Text + sqlite3_value_bytes(Values[1]), Fold)));
end;

procedure LikeCall(Context: THandle_; Count: LongInt; Values: PPointer); cdecl;
begin
  DoLike(Context, Values, True);
end;

{ X MATCH Y: where LIKE BINARY goes }
procedure LikeBinaryCall(Context: THandle_; Count: LongInt; Values: PPointer); cdecl;
begin
  DoLike(Context, Values, False);
end;

procedure RegexpCall(Context: THandle_; Count: LongInt; Values: PPointer); cdecl;
var
  State: TLiteState;
  Pattern, Message: string;
begin
  if IsNull(Values[0]) or IsNull(Values[1]) then
  begin
    sqlite3_result_null(Context);
    Exit;
  end;
  State := StateOf(Context);
  Pattern := TextOf(Values[0]);
  try
    { compiled once for all the rows }
    if (State.FRegex = nil) or (State.FPattern <> Pattern) then
    begin
      FreeAndNil(State.FRegex);
      State.FRegex := TRegex.Create(#127 + Pattern + #127'iu');
      State.FPattern := Pattern;
    end;
    sqlite3_result_int(Context, Ord(State.FRegex.Match(TextOf(Values[1])) = rmYes));
  except
    { a Pascal exception must not cross the C code }
    on E: Exception do
    begin
      Message := E.Message;
      sqlite3_result_error(Context, PChar(Message), Length(Message));
    end;
  end;
end;

{ ---------- full-text search ---------- }

type
  TSearchTerm = record
    Words: TStringArray; { more than one = a phrase }
    Sign: Char;
    IsPrefix: Boolean;
  end;

function NextWord(var Cursor: PChar; Stop: PChar): string;
var
  Before, From: PChar;
begin
  Result := '';
  From := nil;
  while Cursor < Stop do
  begin
    Before := Cursor;
    if CategoryOf(NextChar(Cursor, Stop)) in catLetter + catNumber + catMark + [UGC_ConnectPunctuation] then
    begin
      if From = nil then From := Before;
      Continue;
    end;
    if From = nil then Continue;
    Cursor := Before;
    Break;
  end;
  if From <> nil then SetString(Result, From, Cursor - From);
end;

{ clermont_match(search, mode, column...): any word is enough; in boolean mode, + requires, - forbids, * is a prefix and
  quotes make a phrase }
procedure MatchCall(Context: THandle_; Count: LongInt; Values: PPointer); cdecl;
var
  Terms: array of TSearchTerm;
  Found: array of Boolean;
  Term: TSearchTerm;
  Search, Text, Item: string;
  Cursor, Stop, Ahead, QuoteStop: PChar;
  I, TermIndex, WordIndex: Integer;
  IsBoolean, Match, Any: Boolean;
  Seen: TStringArray;

  function SameWord(const Wanted, Got: string; IsPrefix: Boolean): Boolean;
  var
    Pattern: string;
  begin
    if IsPrefix then
    begin
      Pattern := Wanted + '%';
      Result := LikeMatch(PChar(Pattern), PChar(Pattern) + Length(Pattern), PChar(Got), PChar(Got) + Length(Got), True);
    end
    else
      Result := SameName(Wanted, Got);
  end;

begin
  Search := TextOf(Values[0]);
  IsBoolean := TextOf(Values[1]) = 'boolean';
  Terms := nil;
  Cursor := PChar(Search);
  Stop := Cursor + Length(Search);
  while Cursor < Stop do
  begin
    Term.Words := nil;
    Term.Sign := ' ';
    Term.IsPrefix := False;
    if IsBoolean and (Cursor^ in ['+', '-']) then
    begin
      Term.Sign := Cursor^;
      Inc(Cursor);
    end;
    if IsBoolean and (Cursor < Stop) and (Cursor^ = '"') then
    begin
      Inc(Cursor);
      QuoteStop := Cursor;
      while (QuoteStop < Stop) and (QuoteStop^ <> '"') do Inc(QuoteStop);
      while Cursor < QuoteStop do
      begin
        Item := NextWord(Cursor, QuoteStop);
        if Item <> '' then PushText(Term.Words, Item);
      end;
      if Cursor < Stop then Inc(Cursor);
    end
    else
    begin
      Ahead := Cursor;
      Item := NextWord(Cursor, Stop);
      { the sign belongs to the word it touches }
      if (Item <> '') and (Cursor - Ahead > Length(Item)) then
      begin
        Cursor := Ahead + 1;
        Continue;
      end;
      if Item <> '' then PushText(Term.Words, Item);
      if IsBoolean and (Cursor < Stop) and (Cursor^ = '*') then
      begin
        Term.IsPrefix := True;
        Inc(Cursor);
      end;
    end;
    if Term.Words = nil then Continue;
    SetLength(Terms, Length(Terms) + 1);
    Terms[High(Terms)] := Term;
  end;
  Found := nil;
  SetLength(Found, Length(Terms));
  for I := 2 to Count - 1 do
  begin
    if IsNull(Values[I]) then Continue;
    Text := TextOf(Values[I]);
    Seen := nil;
    Cursor := PChar(Text);
    Stop := Cursor + Length(Text);
    while Cursor < Stop do
    begin
      Item := NextWord(Cursor, Stop);
      if Item = '' then Continue;
      PushText(Seen, Item);
      for TermIndex := 0 to High(Terms) do
        if not Found[TermIndex] and (Length(Terms[TermIndex].Words) <= Length(Seen)) then
        begin
          Match := True;
          for WordIndex := 0 to High(Terms[TermIndex].Words) do
            Match := Match and SameWord(Terms[TermIndex].Words[WordIndex], Seen[Length(Seen) - Length(Terms[TermIndex].Words) + WordIndex], Terms[TermIndex].IsPrefix);
          Found[TermIndex] := Match;
        end;
    end;
  end;
  Any := False;
  Match := True;
  for TermIndex := 0 to High(Terms) do
    case Terms[TermIndex].Sign of
      '+': begin Match := Match and Found[TermIndex]; Any := True; end;
      '-': Match := Match and not Found[TermIndex];
    else
      Any := Any or Found[TermIndex];
    end;
  sqlite3_result_int(Context, Ord(Match and Any));
end;

{ ---------- functions of MySQL ---------- }

procedure ConcatCall(Context: THandle_; Count: LongInt; Values: PPointer); cdecl;
var
  I: Integer;
  Text: string;
begin
  Text := '';
  for I := 0 to Count - 1 do
  begin
    if IsNull(Values[I]) then
    begin
      sqlite3_result_null(Context);
      Exit;
    end;
    Text := Text + TextOf(Values[I]);
  end;
  Return(Context, Text);
end;

procedure ConcatWsCall(Context: THandle_; Count: LongInt; Values: PPointer); cdecl;
var
  I: Integer;
  Text, Glue: string;
  Any: Boolean;
begin
  if (Count = 0) or IsNull(Values[0]) then
  begin
    sqlite3_result_null(Context);
    Exit;
  end;
  Glue := TextOf(Values[0]);
  Text := '';
  Any := False;
  for I := 1 to Count - 1 do
  begin
    if IsNull(Values[I]) then Continue;
    if Any then Text := Text + Glue;
    Text := Text + TextOf(Values[I]);
    Any := True;
  end;
  Return(Context, Text);
end;

procedure IfCall(Context: THandle_; Count: LongInt; Values: PPointer); cdecl;
begin
  if not IsNull(Values[0]) and (sqlite3_value_double(Values[0]) <> 0) then sqlite3_result_value(Context, Values[1])
  else sqlite3_result_value(Context, Values[2]);
end;

procedure UpperCall(Context: THandle_; Count: LongInt; Values: PPointer); cdecl;
begin
  if IsNull(Values[0]) then sqlite3_result_null(Context) else Return(Context, Upper(TextOf(Values[0])));
end;

procedure LowerCall(Context: THandle_; Count: LongInt; Values: PPointer); cdecl;
begin
  if IsNull(Values[0]) then sqlite3_result_null(Context) else Return(Context, Lower(TextOf(Values[0])));
end;

procedure CharLengthCall(Context: THandle_; Count: LongInt; Values: PPointer); cdecl;
begin
  if IsNull(Values[0]) then sqlite3_result_null(Context) else sqlite3_result_int(Context, CharCount(TextOf(Values[0])));
end;

{ in UTC, like the connection to MySQL }
function UtcNow: string;
begin
  Result := FormatDateTime('yyyy-mm-dd hh:nn:ss', LocalTimeToUniversal(Now));
end;

procedure NowCall(Context: THandle_; Count: LongInt; Values: PPointer); cdecl;
begin
  Return(Context, UtcNow);
end;

procedure CurDateCall(Context: THandle_; Count: LongInt; Values: PPointer); cdecl;
begin
  Return(Context, Copy(UtcNow, 1, 10));
end;

procedure CurTimeCall(Context: THandle_; Count: LongInt; Values: PPointer); cdecl;
begin
  Return(Context, Copy(UtcNow, 12, 8));
end;

procedure DatePart(Context: THandle_; Value: Pointer; const Mask: string);
var
  Moment: TDateTime;
begin
  if DateOf(Context, Value, Moment) then sqlite3_result_int(Context, StrToInt(FormatDateTime(Mask, Moment)));
end;

procedure YearCall(Context: THandle_; Count: LongInt; Values: PPointer); cdecl;
begin
  DatePart(Context, Values[0], 'yyyy');
end;

procedure MonthCall(Context: THandle_; Count: LongInt; Values: PPointer); cdecl;
begin
  DatePart(Context, Values[0], 'm');
end;

procedure DayCall(Context: THandle_; Count: LongInt; Values: PPointer); cdecl;
begin
  DatePart(Context, Values[0], 'd');
end;

procedure HourCall(Context: THandle_; Count: LongInt; Values: PPointer); cdecl;
begin
  DatePart(Context, Values[0], 'h');
end;

procedure MinuteCall(Context: THandle_; Count: LongInt; Values: PPointer); cdecl;
begin
  DatePart(Context, Values[0], 'n');
end;

procedure SecondCall(Context: THandle_; Count: LongInt; Values: PPointer); cdecl;
begin
  DatePart(Context, Values[0], 's');
end;

procedure DateDiffCall(Context: THandle_; Count: LongInt; Values: PPointer); cdecl;
var
  First, Second: TDateTime;
begin
  if DateOf(Context, Values[0], First) and DateOf(Context, Values[1], Second) then
    sqlite3_result_int(Context, Trunc(First) - Trunc(Second));
end;

procedure DateFormatCall(Context: THandle_; Count: LongInt; Values: PPointer); cdecl;
const
  Codes = 'YymcdeHkhisSTfMbWa';
  Masks: array[1..Length(Codes)] of string = ('yyyy', 'yy', 'mm', 'm', 'dd', 'd', 'hh', 'h', 'hh am/pm', 'nn', 'ss', 'ss', 'hh:nn:ss',
    'zzz"000"', 'mmmm', 'mmm', 'dddd', 'ddd');
var
  Moment: TDateTime;
  Mask, Text: string;
  I, Code: Integer;
begin
  if not DateOf(Context, Values[0], Moment) then Exit;
  Mask := TextOf(Values[1]);
  Text := '';
  I := 1;
  while I <= Length(Mask) do
  begin
    if (Mask[I] = '%') and (I < Length(Mask)) then
    begin
      Inc(I);
      Code := Pos(Mask[I], Codes);
      if Mask[I] = 'h' then Text := Text + Copy(FormatDateTime(Masks[Code], Moment), 1, 2)
      else if Code > 0 then Text := Text + FormatDateTime(Masks[Code], Moment)
      else Text := Text + Mask[I];
    end
    else
      Text := Text + Mask[I];
    Inc(I);
  end;
  Return(Context, Text);
end;

{ RAND() and RAND(seed): with a seed, the same sequence on every execution }
procedure RandCall(Context: THandle_; Count: LongInt; Values: PPointer); cdecl;
var
  State: TLiteState;
begin
  if Count = 0 then
  begin
    sqlite3_result_double(Context, Random);
    Exit;
  end;
  State := StateOf(Context);
  {$push}{$q-}{$r-}
  if not State.FSeeded then State.FRandom := QWord(sqlite3_value_int64(Values[0]));
  State.FSeeded := True;
  { splitmix64 }
  State.FRandom := State.FRandom + QWord($9E3779B97F4A7C15);
  sqlite3_result_double(Context, ((((State.FRandom xor (State.FRandom shr 30)) * QWord($BF58476D1CE4E5B9)) shr 27 * QWord($94D049BB133111EB)) shr 11) / 9007199254740992.0);
  {$pop}
end;

{ name the migration gave to the foreign key: clermont_foreign(sql of the table, columns separated by commas) }
procedure ForeignCall(Context: THandle_; Count: LongInt; Values: PPointer); cdecl;
var
  Item, Name, Joined, Col: string;
  Cols: TStringArray;
begin
  for Item in ParseTable(TextOf(Values[0])).Items do
    if ItemForeign(Item, Name, Cols) then
    begin
      Joined := '';
      for Col in Cols do Joined := Joined + ',' + Col;
      if SameText(Copy(Joined, 2, MaxInt), TextOf(Values[1])) then
      begin
        Return(Context, Name);
        Exit;
      end;
    end;
  Return(Context, '');
end;

{ ---------- lock between programs ---------- }

procedure LockCall(Context: THandle_; Count: LongInt; Values: PPointer); cdecl;
begin
  sqlite3_result_int(Context, Ord(StateOf(Context).Lock(sqlite3_value_int64(Values[0]))));
end;

procedure UnlockCall(Context: THandle_; Count: LongInt; Values: PPointer); cdecl;
begin
  StateOf(Context).Unlock;
  sqlite3_result_int(Context, 1);
end;

function TLiteState.Lock(Seconds: Integer): Boolean;
{$ifdef unix}
var
  Limit: QWord;
{$endif}
begin
  Result := True;
  {$ifdef unix}
  if FLock <> THandle(-1) then Exit;
  { closed by the system if the program dies }
  FLock := fpOpen(FLockFile, O_CREAT or O_RDWR, &644);
  if FLock = THandle(-1) then Exit(False);
  { a program started from here must not keep the lock }
  fpFcntl(FLock, F_SETFD, 1);
  Limit := GetTickCount64 + QWord(Seconds) * 1000;
  repeat
    if fpFlock(FLock, LOCK_EX or LOCK_NB) = 0 then Exit;
    if GetTickCount64 >= Limit then Break;
    Sleep(50);
  until False;
  Unlock;
  Result := False;
  {$endif}
end;

procedure TLiteState.Unlock;
begin
  {$ifdef unix}
  if FLock <> THandle(-1) then fpClose(FLock);
  {$endif}
  FLock := THandle(-1);
end;

{ ---------- TLiteState ---------- }

constructor TLiteState.Create(const AFile: string);
begin
  FLockFile := AFile + '-lock';
  FLock := THandle(-1);
end;

destructor TLiteState.Destroy;
begin
  Unlock;
  FRegex.Free;
  inherited Destroy;
end;

procedure TLiteState.Restart;
begin
  FSeeded := False;
end;

procedure TLiteState.Install(Conn: THandle_);

  procedure Add(const Name: string; Args: Integer; Call: TCallback; Flags: Integer = DETERMINISTIC);
  begin
    if sqlite3_create_function_v2(Conn, PChar(Name), Args, Flags, Self, Call, nil, nil, nil) <> SQLITE_OK then
      raise EDb.Create(0, '', 'Could not add the function ' + Name + ' to SQLite');
  end;

begin
  if sqlite3_create_collation(Conn, TextCollation, UTF8, nil, @Collate) <> SQLITE_OK then
    raise EDb.Create(0, '', 'Could not add the collation to SQLite');
  Add('like', 2, @LikeCall);
  Add('match', 2, @LikeBinaryCall);
  Add('regexp', 2, @RegexpCall);
  Add('clermont_match', -1, @MatchCall);
  Add('clermont_foreign', 2, @ForeignCall);
  Add('clermont_lock', 1, @LockCall, UTF8);
  Add('clermont_unlock', 0, @UnlockCall, UTF8);
  Add('concat', -1, @ConcatCall);
  Add('concat_ws', -1, @ConcatWsCall);
  Add('if', 3, @IfCall);
  Add('upper', 1, @UpperCall);
  Add('lower', 1, @LowerCall);
  Add('char_length', 1, @CharLengthCall);
  Add('now', 0, @NowCall, UTF8);
  Add('curdate', 0, @CurDateCall, UTF8);
  Add('curtime', 0, @CurTimeCall, UTF8);
  Add('year', 1, @YearCall);
  Add('month', 1, @MonthCall);
  Add('day', 1, @DayCall);
  Add('hour', 1, @HourCall);
  Add('minute', 1, @MinuteCall);
  Add('second', 1, @SecondCall);
  Add('datediff', 2, @DateDiffCall);
  Add('date_format', 2, @DateFormatCall);
  Add('rand', 0, @RandCall, UTF8);
  Add('rand', 1, @RandCall, UTF8);
end;

end.
