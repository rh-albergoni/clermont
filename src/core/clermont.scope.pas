{ Memory scope: everything created inside it is freed when it closes. }
unit Clermont.Scope;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

type
  EScope = class(Exception);
  TScope = class;

  { Base class of the framework. Created inside a scope, it is freed by that scope.
    Created outside a scope, it is a regular object (needs Free or App.Singleton). }
  {$M+}
  TManaged = class
  private
    FScope: TScope;
    FPrev, FNext: TManaged;
  public
    class function NewInstance: TObject; override;
    procedure FreeInstance; override;
    function InScope: Boolean;
    { scope that will free this object; nil = regular object }
    property OwnerScope: TScope read FScope;
    { For an object that creates and keeps others later: switches to its scope and returns the current one (undo with
      SwitchScope in a finally). Otherwise, used inside an inner scope, it would keep something that dies sooner }
    function EnterScope: TScope;
  end;
  {$M-}

  PChunk = ^TChunk;
  TChunk = record
    Next: PChunk;
    Size, Used: PtrUInt;
  end;

  POwned = ^TOwned;
  TOwned = record
    Obj: TObject;
    Next: POwned;
  end;

  TScope = class
  private
    FParent, FSpare: TScope;
    FHead: TManaged;
    FOwned: POwned;
    FChunks: PChunk;
    {$ifdef CLERMONT_DEBUG}FThread: TThreadID;{$endif}
    procedure AddChunk(MinSize: PtrUInt);
    function Alloc(Size: PtrUInt): Pointer;
    procedure Link(Obj: TManaged);
    procedure Unlink(Obj: TManaged);
    procedure CheckThread;
    { does not raise: returns the text of the first error }
    procedure Clear(out Error: ShortString);
  public
    destructor Destroy; override;
    { Hands a third-party object (TStringList etc.) over to the scope:
        List := TStringList.Create;
        Scope.Own(List);
      After that, do not call Free on it. }
    procedure Own(Obj: TObject);
    { outer scope (nil = this is the first one) }
    property Parent: TScope read FParent;
  public
    { "one per request" objects of the container. Dies with the scope }
    Bag: TManaged;
  end;

{ Opens a scope (nested, if this thread already has one) }
procedure BeginScope;
{ Closes the current scope and frees everything created in it }
procedure EndScope;
{ Closes scopes until it gets back to Target (nil = all) }
procedure UnwindScope(Target: TScope);
{ Same as UnwindScope, but returns the error instead of raising; '' = all good }
procedure CloseScopes(Target: TScope; out Error: ShortString);
{ Switches the current scope and returns the previous one. nil = objects created next are regular, with no owner.
  Internal use (singletons): always undo in a finally }
function SwitchScope(Target: TScope): TScope;
{ Gives back the memory the thread keeps for reuse. The server calls it when each thread ends. }
procedure ReleaseThreadScope;
{ Current scope of the thread; raises an error if there is none }
function Scope: TScope;
{ Same, but returns nil if there is none }
function CurrentScope: TScope;

implementation

const
  HeaderSize = (SizeOf(TChunk) + 15) and not PtrUInt(15);
  FirstChunk = 8 * 1024;
  MaxChunk = 256 * 1024;

type
  { An object already destroyed becomes TDead until its memory is released. That way a second Free
    (e.g. the owner's destructor freeing the child) does nothing. }
  TDead = class
    destructor Destroy; override;
    procedure FreeInstance; override;
  end;

type
  { each threadvar access costs a function call: routines get the address only once }
  PThreadState = ^TThreadState;
  TThreadState = record
    Current, SpareRoot: TScope;
  end;

threadvar
  State: TThreadState;

procedure RaiseError(const Msg: ShortString);
begin
  raise EScope.Create('Error in destructor: ' + Msg);
end;

destructor TDead.Destroy;
begin
end;

procedure TDead.FreeInstance;
begin
end;

{ TManaged }

class function TManaged.NewInstance: TObject;
var
  Scope: TScope;
begin
  Scope := State.Current;
  if Scope = nil then
    Exit(inherited NewInstance);
  Result := InitInstance(Scope.Alloc(InstanceSize));
  Scope.Link(TManaged(Result));
end;

procedure TManaged.FreeInstance;
begin
  if FScope = nil then
  begin
    inherited FreeInstance;
    Exit;
  end;
  FScope.Unlink(Self);
  CleanupInstance;
  PPointer(Self)^ := Pointer(TDead);
end;

function TManaged.InScope: Boolean;
begin
  Result := FScope <> nil;
end;

function TManaged.EnterScope: TScope;
begin
  Result := State.Current;
  if FScope <> nil then State.Current := FScope;
end;

{ TScope }

destructor TScope.Destroy;
var
  Chunk: PChunk;
  Error: ShortString;
begin
  Clear(Error);
  FSpare.Free;
  while FChunks <> nil do
  begin
    Chunk := FChunks;
    FChunks := Chunk^.Next;
    FreeMem(Chunk);
  end;
  inherited Destroy;
  if Error <> '' then RaiseError(Error);
end;

procedure TScope.AddChunk(MinSize: PtrUInt);
var
  Chunk: PChunk;
  Size: PtrUInt;
begin
  Size := FirstChunk;
  if FChunks <> nil then
  begin
    Size := FChunks^.Size * 2;
    if Size > MaxChunk then Size := MaxChunk;
  end;
  if Size < MinSize + HeaderSize then
    Size := MinSize + HeaderSize;
  GetMem(Chunk, Size);
  Chunk^.Size := Size;
  Chunk^.Used := HeaderSize;
  Chunk^.Next := FChunks;
  FChunks := Chunk;
end;

function TScope.Alloc(Size: PtrUInt): Pointer;
begin
  CheckThread;
  Size := (Size + 15) and not PtrUInt(15);
  if (FChunks = nil) or (FChunks^.Size - FChunks^.Used < Size) then
    AddChunk(Size);
  Result := Pointer(FChunks) + FChunks^.Used;
  Inc(FChunks^.Used, Size);
end;

procedure TScope.Link(Obj: TManaged);
begin
  Obj.FScope := Self;
  Obj.FNext := FHead;
  if FHead <> nil then FHead.FPrev := Obj;
  FHead := Obj;
end;

procedure TScope.Unlink(Obj: TManaged);
begin
  CheckThread;
  if Obj.FPrev <> nil then Obj.FPrev.FNext := Obj.FNext
  else FHead := Obj.FNext;
  if Obj.FNext <> nil then Obj.FNext.FPrev := Obj.FPrev;
end;

procedure TScope.CheckThread;
begin
  {$ifdef CLERMONT_DEBUG}
  if FThread <> GetCurrentThreadId then
    raise EScope.Create('Scope object used on another thread');
  {$endif}
end;

procedure TScope.Own(Obj: TObject);
var
  Node: POwned;
begin
  if Obj = nil then Exit;
  if Obj is TManaged then
  begin
    if TManaged(Obj).FScope = nil then
      raise EScope.Create('An object created outside the scope cannot be handed over to it');
    Exit; { already has an owner }
  end;
  try
    Node := Alloc(SizeOf(TOwned));
  except
    Obj.Free;
    raise;
  end;
  Node^.Obj := Obj;
  Node^.Next := FOwned;
  FOwned := Node;
end;

function ErrorText(E: Exception): ShortString;
begin
  Result := E.ClassName + ': ' + E.Message;
end;

{ 1) runs the destructors  2) only then releases the memory.
  A failing destructor does not prevent the others from being cleaned up. }
procedure TScope.Clear(out Error: ShortString);
var
  Failed: TManaged;
  Ext: TObject;
  Chunk: PChunk;
begin
  Error := '';
  Bag := nil;
  { a single try for all objects; if one fails, resumes from the next }
  while (FHead <> nil) or (FOwned <> nil) do
  begin
    Failed := nil;
    try
      while FHead <> nil do
      begin
        Failed := FHead;
        Failed.Destroy;
      end;
      Failed := nil;
      while (FOwned <> nil) and (FHead = nil) do
      begin
        Ext := FOwned^.Obj;
        FOwned := FOwned^.Next;
        Ext.Free;
      end;
    except
      on E: Exception do
      begin
        if Error = '' then Error := ErrorText(E);
        if (Failed <> nil) and (FHead = Failed) then Failed.FreeInstance;
      end;
    end;
  end;

  { keeps one block for reuse }
  while (FChunks <> nil) and (FChunks^.Next <> nil) do
  begin
    Chunk := FChunks;
    FChunks := Chunk^.Next;
    {$ifdef CLERMONT_DEBUG}FillChar((Pointer(Chunk) + HeaderSize)^, Chunk^.Size - HeaderSize, $F1);{$endif}
    FreeMem(Chunk);
  end;
  if FChunks <> nil then
  begin
    { in debug, scrambles the memory: use after the scope ends breaks right away }
    {$ifdef CLERMONT_DEBUG}FillChar((Pointer(FChunks) + HeaderSize)^, FChunks^.Size - HeaderSize, $F1);{$endif}
    FChunks^.Used := HeaderSize;
  end;
end;

procedure BeginScope;
var
  ThreadState: PThreadState;
  Scope, Parent: TScope;
begin
  ThreadState := @State;
  Parent := ThreadState^.Current;
  if (Parent <> nil) and (Parent.FSpare <> nil) then
  begin
    Scope := Parent.FSpare;
    Parent.FSpare := nil;
  end
  else if (Parent = nil) and (ThreadState^.SpareRoot <> nil) then
  begin
    Scope := ThreadState^.SpareRoot;
    ThreadState^.SpareRoot := nil;
  end
  else
    Scope := TScope.Create;
  {$ifdef CLERMONT_DEBUG}Scope.FThread := GetCurrentThreadId;{$endif}
  Scope.FParent := Parent;
  ThreadState^.Current := Scope;
end;

{ closes the current one. No strings and no try: this path runs on every request }
procedure CloseOne(out Error: ShortString);
var
  ThreadState: PThreadState;
  Scope: TScope;
begin
  ThreadState := @State;
  Scope := ThreadState^.Current;
  Scope.Clear(Error);
  ThreadState^.Current := Scope.FParent;
  if (Scope.FParent <> nil) and (Scope.FParent.FSpare = nil) then
    Scope.FParent.FSpare := Scope
  else if (Scope.FParent = nil) and (ThreadState^.SpareRoot = nil) then
    ThreadState^.SpareRoot := Scope
  else
    Scope.Free;
end;

procedure EndScope;
var
  Error: ShortString;
begin
  if State.Current = nil then
    raise EScope.Create('EndScope without BeginScope');
  CloseOne(Error);
  if Error <> '' then RaiseError(Error);
end;

procedure CloseScopes(Target: TScope; out Error: ShortString);
var
  One: ShortString;
  Scope: TScope;
begin
  Error := '';
  repeat
    Scope := State.Current;
    if (Scope = nil) or (Scope = Target) then Exit;
    CloseOne(One);
    if Error = '' then Error := One;
  until False;
end;

procedure UnwindScope(Target: TScope);
var
  Error: ShortString;
begin
  CloseScopes(Target, Error);
  if Error <> '' then RaiseError(Error);
end;

function SwitchScope(Target: TScope): TScope;
var
  ThreadState: PThreadState;
begin
  ThreadState := @State;
  Result := ThreadState^.Current;
  ThreadState^.Current := Target;
end;

procedure ReleaseThreadScope;
begin
  FreeAndNil(State.SpareRoot);
end;

function CurrentScope: TScope;
begin
  Result := State.Current;
end;

function Scope: TScope;
begin
  Result := State.Current;
  if Result = nil then
    raise EScope.Create('No scope open on this thread');
end;

finalization
  ReleaseThreadScope;

end.
