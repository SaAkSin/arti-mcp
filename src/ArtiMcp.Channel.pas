{ The way between the process that an AI program starts and the app that is open, which only
  the same user of this computer can use.

  It is a socket in the directory of the settings on macOS and Linux, and a named pipe on
  Windows. Nothing here waits in the app: what cannot be read or written yet is tried again. }
unit ArtiMcp.Channel;

{$mode delphi}{$H+}

interface

uses
  {$ifdef UNIX}BaseUnix, Sockets,{$endif} {$ifdef WINDOWS}Windows,{$endif} SysUtils, Classes,
  ArtiMcp.App;

const
  { Longer lines are no messages. }
  MaxLine = 64 * 1024 * 1024;

type
  TMcpChannel = class
  private
    {$ifdef UNIX}
    FHandle: Integer;
    FWaits: Boolean;
    {$endif}
    {$ifdef WINDOWS}
    FHandle: THandle;
    { Windows reads into FBlock and writes from FData while the program goes on. }
    FReader, FWriter: TOverlapped;
    FReading, FWriting: Boolean;
    FBlock: array[0..65535] of Byte;
    FData: RawByteString;
    FDone: Integer;
    procedure StartWriting;
    { Begins to wait for something to read. False when the other side is gone }
    function StartReading: Boolean;
    {$endif}
  public
    destructor Destroy; override;
    { Adds what has come to Buffer. False when the other side is gone }
    function Read(var Buffer: RawByteString): Boolean;
    { Takes out of Buffer what could be written. False when the other side is gone }
    function Write(var Buffer: RawByteString): Boolean;
    { Waits until all of it is written }
    function WriteAll(const Data: RawByteString): Boolean;
    {$ifdef UNIX}
    property Handle: Integer read FHandle;
    {$endif}
  end;

  { The place where the app waits for those processes }
  TMcpListener = class
  private
    {$ifdef UNIX}
    FHandle: Integer;
    {$endif}
    {$ifdef WINDOWS}
    { The end of the pipe for the next one }
    FHandle: THandle;
    FConnect: TOverlapped;
    FConnecting: Boolean;
    function NewPipe(First: Boolean): Boolean;
    procedure ClosePipe;
    {$endif}
  public
    { nil when another app has the place }
    class function Open: TMcpListener;
    destructor Destroy; override;
    { The next one that has connected, or nil }
    function Accept: TMcpChannel;
    {$ifdef UNIX}
    property Handle: Integer read FHandle;
    {$endif}
  end;

  { The standard input of the process that an AI program has started }
  TMcpInput = class
  {$ifdef WINDOWS}
  private
    FLock: TRTLCriticalSection;
    FCome: THandle;
    FBuffer: RawByteString;
    FEnded: Boolean;
  {$endif}
  public
    constructor Create;
    destructor Destroy; override;
    { Adds what has come to Buffer. False at the end }
    function Read(var Buffer: RawByteString): Boolean;
    { Waits until there is something in one of them. Channel can be nil. }
    procedure Wait(Channel: TMcpChannel; out FromInput, FromChannel: Boolean);
  end;

{ The path of the socket, or the name of the pipe }
function McpPlace: string;
{ Connects to the app. nil when nobody is there }
function ConnectToApp: TMcpChannel;
{ Writes to the AI program. False when it is gone }
function WriteOutput(const Data: RawByteString): Boolean;
{ Starts the app so that it does not end with the AI program. It raises an exception when that
  does not work. }
procedure StartApp;
{ Ends the process of an AI program }
procedure EndProcess;
{ Takes the next line out of Buffer }
function TakeLine(var Buffer: RawByteString; out Line: string): Boolean;

implementation

{$ifdef UNIX}
uses
  Process;
{$endif}

function TakeLine(var Buffer: RawByteString; out Line: string): Boolean;
var
  At: Integer;
begin
  Line := '';
  At := Pos(#10, Buffer);
  Result := At > 0;
  if not Result then Exit;
  Line := Copy(Buffer, 1, At - 1);
  Delete(Buffer, 1, At);
end;

{$ifdef UNIX}

const
  { Programs that this one starts do not get such a file. }
  FD_CLOEXEC = 1;

function McpPlace: string;
begin
  Result := ExtractFilePath(McpApp.SettingsFile) + 'mcp.sock';
end;

{ That name as an address. False when it is too long for one }
function PlaceAddress(out Address: TUnixSockAddr): Boolean;
const
  { What macOS has. Others have a few bytes more. }
  MaxPath = 104;
var
  Name: string;
begin
  Name := McpPlace;
  FillChar(Address, SizeOf(Address), 0);
  Result := Length(Name) < MaxPath;
  if not Result then Exit;
  Address.family := AF_UNIX;
  Move(Name[1], Address.path, Length(Name));
end;

function ConnectToApp: TMcpChannel;
var
  Address: TUnixSockAddr;
  Handle: Integer;
begin
  Result := nil;
  if not PlaceAddress(Address) then Exit;
  Handle := fpSocket(AF_UNIX, SOCK_STREAM, 0);
  if Handle < 0 then Exit;
  if fpConnect(Handle, @Address, SizeOf(Address)) <> 0 then
  begin
    fpClose(Handle);
    Exit;
  end;
  fpFcntl(Handle, F_SETFD, FD_CLOEXEC);
  Result := TMcpChannel.Create;
  Result.FHandle := Handle;
  Result.FWaits := True;
end;

{ Not SIG_IGN, which the programs that the app starts would inherit }
procedure IgnorePipe(Signal: cint); cdecl;
begin
end;

{ One that ends while it gets something must not end this process. }
procedure CatchPipe;
var
  Handler: SigActionRec;
begin
  if (fpSigAction(SIGPIPE, nil, @Handler) = 0) and
    (PPointer(@Handler)^ = Pointer(SIG_DFL)) then
    fpSignal(SIGPIPE, SignalHandler(@IgnorePipe));
end;

{ False at the end. Again tells whether there can be more. }
function ReadBlock(Handle: Integer; var Buffer: RawByteString; out Again: Boolean): Boolean;
var
  Block: array[0..65535] of Byte;
  Count, Old: Integer;
begin
  Again := False;
  Count := fpRead(Handle, Block, SizeOf(Block));
  if Count <= 0 then
    Exit((Count < 0) and ((fpGetErrno = ESysEINTR) or (fpGetErrno = ESysEAGAIN)));
  Old := Length(Buffer);
  SetLength(Buffer, Old + Count);
  Move(Block, Buffer[Old + 1], Count);
  Again := Count = SizeOf(Block);
  Result := True;
end;

destructor TMcpChannel.Destroy;
begin
  fpClose(FHandle);
  inherited Destroy;
end;

function TMcpChannel.Read(var Buffer: RawByteString): Boolean;
var
  Again: Boolean;
begin
  repeat
    Result := ReadBlock(FHandle, Buffer, Again);
  until not Again or FWaits or (Length(Buffer) > MaxLine);
end;

{ Writes Data from At on. False when the other side is gone }
function WriteFrom(Handle: Integer; const Data: RawByteString; var At: Integer): Boolean;
var
  Count: Integer;
begin
  while At <= Length(Data) do
  begin
    Count := fpWrite(Handle, Data[At], Length(Data) - At + 1);
    if Count > 0 then
      Inc(At, Count)
    else if (Count < 0) and (fpGetErrno = ESysEAGAIN) then
      Break
    else if (Count = 0) or (fpGetErrno <> ESysEINTR) then
      Exit(False);
  end;
  Result := True;
end;

function TMcpChannel.Write(var Buffer: RawByteString): Boolean;
var
  At: Integer;
begin
  At := 1;
  Result := WriteFrom(FHandle, Buffer, At);
  Delete(Buffer, 1, At - 1);
end;

function TMcpChannel.WriteAll(const Data: RawByteString): Boolean;
var
  At: Integer;
begin
  CatchPipe;
  At := 1;
  Result := WriteFrom(FHandle, Data, At) and (At > Length(Data));
end;

function WriteOutput(const Data: RawByteString): Boolean;
var
  At: Integer;
  Poll: TPollFd;
begin
  CatchPipe;
  At := 1;
  repeat
    Result := WriteFrom(StdOutputHandle, Data, At);
    if not Result or (At > Length(Data)) then Exit;
    { The AI program has made it one that does not wait. }
    Poll.fd := StdOutputHandle;
    Poll.events := POLLOUT;
    Poll.revents := 0;
    fpPoll(@Poll, 1, -1);
  until False;
end;

class function TMcpListener.Open: TMcpListener;
var
  Address: TUnixSockAddr;
  Handle: Integer;
  Other: TMcpChannel;
  OldMask: TMode;
begin
  Result := nil;
  if not PlaceAddress(Address) then Exit;
  CatchPipe;
  Other := ConnectToApp;
  if Other <> nil then
  begin
    Other.Free;
    Exit;
  end;
  { One that was left when an app ended without cleaning up }
  DeleteFile(McpPlace);
  Handle := fpSocket(AF_UNIX, SOCK_STREAM, 0);
  if Handle < 0 then Exit;
  fpFcntl(Handle, F_SETFD, FD_CLOEXEC);
  { Nobody else may connect. }
  OldMask := fpUmask(&077);
  try
    if (fpBind(Handle, @Address, SizeOf(Address)) <> 0) or (fpListen(Handle, 16) <> 0) then
    begin
      fpClose(Handle);
      Exit;
    end;
  finally
    fpUmask(OldMask);
  end;
  fpFcntl(Handle, F_SETFL, O_NONBLOCK);
  Result := TMcpListener.Create;
  Result.FHandle := Handle;
end;

destructor TMcpListener.Destroy;
begin
  { In this order, or this could delete the one of the next app. }
  DeleteFile(McpPlace);
  fpClose(FHandle);
  inherited Destroy;
end;

function TMcpListener.Accept: TMcpChannel;
var
  Client: Integer;
begin
  Result := nil;
  Client := fpAccept(FHandle, nil, nil);
  if Client < 0 then Exit;
  fpFcntl(Client, F_SETFL, O_NONBLOCK);
  fpFcntl(Client, F_SETFD, FD_CLOEXEC);
  Result := TMcpChannel.Create;
  Result.FHandle := Client;
end;

constructor TMcpInput.Create;
begin
  inherited Create;
end;

destructor TMcpInput.Destroy;
begin
  inherited Destroy;
end;

function TMcpInput.Read(var Buffer: RawByteString): Boolean;
var
  Again: Boolean;
begin
  Result := ReadBlock(StdInputHandle, Buffer, Again);
end;

procedure TMcpInput.Wait(Channel: TMcpChannel; out FromInput, FromChannel: Boolean);
var
  Polls: array[0..1] of TPollFd;
  Count: Integer;
begin
  FillChar(Polls, SizeOf(Polls), 0);
  Polls[0].fd := StdInputHandle;
  Polls[0].events := POLLIN;
  Count := 1;
  if Channel <> nil then
  begin
    Polls[1].fd := Channel.FHandle;
    Polls[1].events := POLLIN;
    Count := 2;
  end;
  if fpPoll(@Polls[0], Count, -1) < 0 then
  begin
    Polls[0].revents := 0;
    Polls[1].revents := 0;
    { Reading then tells what is wrong. }
    if fpGetErrno <> ESysEINTR then
      Polls[0].revents := POLLERR;
  end;
  FromInput := Polls[0].revents <> 0;
  FromChannel := Polls[1].revents <> 0;
end;

procedure StartApp;
var
  Bundle: string;
  Starter: TProcess;
begin
  { From Name.app/Contents/MacOS/Name }
  Bundle := ExtractFileDir(ExtractFileDir(ExtractFileDir(AppExecutable)));
  Starter := TProcess.Create(nil);
  try
    { "open" starts it as the Finder does, so it does not end with the AI program. }
    if SameText(ExtractFileExt(Bundle), '.app') and FileExists('/usr/bin/open') then
    begin
      Starter.Executable := '/usr/bin/open';
      Starter.Parameters.Add(Bundle);
    end
    else
    begin
      { The app must not keep the input and the output, which belong to the AI program. }
      Starter.Executable := '/bin/sh';
      Starter.Parameters.Add('-c');
      Starter.Parameters.Add('exec "$0" </dev/null >/dev/null 2>&1');
      Starter.Parameters.Add(AppExecutable);
    end;
    Starter.Options := [poNewProcessGroup];
    Starter.Execute;
  finally
    Starter.Free;
  end;
end;

procedure EndProcess;
begin
  Halt(0);
end;

{$endif}

{$ifdef WINDOWS}

const
  FILE_FLAG_FIRST_PIPE_INSTANCE = $00080000;
  PIPE_REJECT_REMOTE_CLIENTS = 8;
  SECURITY_SQOS_PRESENT = $00100000;
  SECURITY_IDENTIFICATION = $00010000;
  CREATE_BREAKAWAY_FROM_JOB = $01000000;
  PIPE_UNLIMITED_INSTANCES = 255;
  SDDL_REVISION_1 = 1;
  SE_KERNEL_OBJECT = 6;
  { How large the parts are in which Windows takes what is written }
  PipeBuffer = 65536;

type
  PSid = Pointer;
  TTokenUserData = record
    Sid: PSid;
    Attributes: DWORD;
    Space: array[0..127] of Byte;
  end;

function CreateNamedPipeW(Name: PWideChar; OpenMode, PipeMode, MaxInstances, OutBuffer,
  InBuffer, Timeout: DWORD; Security: PSecurityAttributes): THandle; stdcall;
  external 'kernel32.dll';
function ConnectNamedPipe(Pipe: THandle; Overlapped: POverlapped): LongBool; stdcall;
  external 'kernel32.dll';
function DisconnectNamedPipe(Pipe: THandle): LongBool; stdcall; external 'kernel32.dll';
function WaitNamedPipeW(Name: PWideChar; Timeout: DWORD): LongBool; stdcall;
  external 'kernel32.dll';
function GetOverlappedResult(Handle: THandle; Overlapped: POverlapped; out Count: DWORD;
  Wait: LongBool): LongBool; stdcall; external 'kernel32.dll';
function CancelIo(Handle: THandle): LongBool; stdcall; external 'kernel32.dll';
function OpenProcessToken(Process: THandle; Access: DWORD; out Token: THandle): LongBool;
  stdcall; external 'advapi32.dll';
function GetTokenInformation(Token: THandle; Kind: DWORD; Info: Pointer; Size: DWORD;
  out Needed: DWORD): LongBool; stdcall; external 'advapi32.dll';
function ConvertSidToStringSidW(Sid: PSid; out Text: PWideChar): LongBool; stdcall;
  external 'advapi32.dll';
function ConvertStringSecurityDescriptorToSecurityDescriptorW(Text: PWideChar;
  Revision: DWORD; out Descriptor: Pointer; Size: PDWORD): LongBool; stdcall;
  external 'advapi32.dll';
function GetSecurityInfo(Handle: THandle; ObjectType, Info: DWORD; Owner, Group, Dacl,
  Sacl, Descriptor: PPointer): DWORD; stdcall; external 'advapi32.dll';
function EqualSid(Sid1, Sid2: PSid): LongBool; stdcall; external 'advapi32.dll';

{ The user of this process }
function ReadUser(out User: TTokenUserData): Boolean;
const
  TokenUser = 1;
var
  Token: THandle;
  Size: DWORD;
begin
  FillChar(User, SizeOf(User), 0);
  Result := OpenProcessToken(GetCurrentProcess, TOKEN_QUERY, Token);
  if not Result then Exit;
  Result := GetTokenInformation(Token, TokenUser, @User, SizeOf(User), Size);
  CloseHandle(Token);
end;

function UserText: string;
var
  User: TTokenUserData;
  Text: PWideChar;
begin
  Result := '';
  if not ReadUser(User) or not ConvertSidToStringSidW(User.Sid, Text) then Exit;
  Result := string(UnicodeString(Text));
  LocalFree(HLOCAL(Text));
end;

{ All pipes of the computer are in one place. So the name has the user, and a number for the
  directory of the settings. }
function McpPlace: string;
var
  Hash: QWord;
  C: WideChar;
begin
  Hash := QWord($CBF29CE484222325);
  {$push}{$Q-}{$R-}
  for C in UnicodeLowerCase(UnicodeString(ExpandFileName(McpApp.SettingsFile))) do
    Hash := (Hash xor Ord(C)) * QWord($100000001B3);
  {$pop}
  Result := '\\.\pipe\' + McpApp.Name + '.mcp.' + UserText + '.' + LowerCase(IntToHex(Hash, 16));
end;

{ Another user could have made a pipe with this name first, to get what the AI program sends. }
function IsOwnPipe(Pipe: THandle): Boolean;
const
  OWNER_SECURITY_INFORMATION = 1;
var
  User: TTokenUserData;
  Owner: PSid;
  Descriptor: Pointer;
begin
  Result := False;
  Owner := nil;
  Descriptor := nil;
  if not ReadUser(User) then Exit;
  if GetSecurityInfo(Pipe, SE_KERNEL_OBJECT, OWNER_SECURITY_INFORMATION, @Owner, nil, nil,
    nil, @Descriptor) <> ERROR_SUCCESS then Exit;
  Result := (Owner <> nil) and EqualSid(Owner, User.Sid);
  LocalFree(HLOCAL(Descriptor));
end;

procedure PrepareEvent(out Overlapped: TOverlapped);
begin
  FillChar(Overlapped, SizeOf(Overlapped), 0);
  Overlapped.hEvent := CreateEventW(nil, True, False, nil);
end;

function NewChannel(Pipe: THandle): TMcpChannel;
begin
  Result := TMcpChannel.Create;
  Result.FHandle := Pipe;
  PrepareEvent(Result.FReader);
  PrepareEvent(Result.FWriter);
end;

function ConnectToApp: TMcpChannel;
var
  Name: UnicodeString;
  Pipe: THandle;
  Tries: Integer;
begin
  Result := nil;
  Name := UnicodeString(McpPlace);
  Tries := 0;
  repeat
    { The app may know who this is, but not act in the name of the user. }
    Pipe := CreateFileW(PWideChar(Name), GENERIC_READ or GENERIC_WRITE, 0, nil, OPEN_EXISTING,
      FILE_FLAG_OVERLAPPED or SECURITY_SQOS_PRESENT or SECURITY_IDENTIFICATION, 0);
    if Pipe <> INVALID_HANDLE_VALUE then Break;
    { The app makes a new end for each connection, which can take it a moment. }
    Inc(Tries);
    if (GetLastError <> ERROR_PIPE_BUSY) or (Tries > 20) then Exit;
    WaitNamedPipeW(PWideChar(Name), 250);
  until False;
  if IsOwnPipe(Pipe) then
    Result := NewChannel(Pipe)
  else
    CloseHandle(Pipe);
end;

destructor TMcpChannel.Destroy;
var
  Count: DWORD;
begin
  { Windows must not write into this object after it is gone. }
  CancelIo(FHandle);
  if FReading then
    GetOverlappedResult(FHandle, @FReader, Count, True);
  if FWriting then
    GetOverlappedResult(FHandle, @FWriter, Count, True);
  CloseHandle(FHandle);
  CloseHandle(FReader.hEvent);
  CloseHandle(FWriter.hEvent);
  inherited Destroy;
end;

function TMcpChannel.StartReading: Boolean;
begin
  if not FReading then
    FReading := ReadFile(FHandle, FBlock, SizeOf(FBlock), PDWORD(nil)^, @FReader) or
      (GetLastError = ERROR_IO_PENDING);
  Result := FReading;
end;

function TMcpChannel.Read(var Buffer: RawByteString): Boolean;
var
  Count: DWORD;
  Old: Integer;
begin
  repeat
    if not StartReading then Exit(False);
    if not GetOverlappedResult(FHandle, @FReader, Count, False) then
    begin
      Result := GetLastError = ERROR_IO_INCOMPLETE;
      if not Result then
        FReading := False;
      Exit;
    end;
    FReading := False;
    if Count > 0 then
    begin
      Old := Length(Buffer);
      SetLength(Buffer, Old + Integer(Count));
      Move(FBlock, Buffer[Old + 1], Count);
    end;
  until Length(Buffer) > MaxLine;
  Result := True;
end;

procedure TMcpChannel.StartWriting;
begin
  FWriting := WriteFile(FHandle, FData[FDone + 1], Length(FData) - FDone, PDWORD(nil)^,
    @FWriter) or (GetLastError = ERROR_IO_PENDING);
end;

function TMcpChannel.Write(var Buffer: RawByteString): Boolean;
var
  Count: DWORD;
begin
  repeat
    if FWriting then
    begin
      if not GetOverlappedResult(FHandle, @FWriter, Count, False) then
      begin
        Result := GetLastError = ERROR_IO_INCOMPLETE;
        if not Result then
          FWriting := False;
        Exit;
      end;
      FWriting := False;
      Inc(FDone, Count);
    end;
    if FDone >= Length(FData) then
    begin
      FData := Buffer;
      { Windows keeps the address of it. }
      UniqueString(FData);
      FDone := 0;
      Buffer := '';
      if FData = '' then Exit(True);
    end;
    StartWriting;
  until not FWriting;
  Result := False;
end;

function TMcpChannel.WriteAll(const Data: RawByteString): Boolean;
var
  Buffer: RawByteString;
begin
  Buffer := Data;
  repeat
    Result := Write(Buffer);
    if not Result or not FWriting then Exit;
    WaitForSingleObject(FWriter.hEvent, INFINITE);
  until False;
end;

function WriteOutput(const Data: RawByteString): Boolean;
var
  At: Integer;
  Count: DWORD;
begin
  At := 1;
  while At <= Length(Data) do
  begin
    Count := 0;
    if not WriteFile(GetStdHandle(STD_OUTPUT_HANDLE), Data[At], Length(Data) - At + 1, Count,
      nil) or (Count = 0) then Exit(False);
    Inc(At, Count);
  end;
  Result := True;
end;

{ TMcpListener }

function TMcpListener.NewPipe(First: Boolean): Boolean;
var
  Security: TSecurityAttributes;
  Descriptor: Pointer;
  User, Rights: UnicodeString;
  Mode: DWORD;
begin
  Result := False;
  User := UnicodeString(UserText);
  if User = '' then Exit;
  { It belongs to the user, also when the app runs as an administrator. Only the user has
    rights, and none over the network. }
  Rights := 'O:' + User + 'D:P(D;;GA;;;NU)(A;;GA;;;' + User + ')';
  if not ConvertStringSecurityDescriptorToSecurityDescriptorW(PWideChar(Rights),
    SDDL_REVISION_1, Descriptor, nil) then Exit;
  FillChar(Security, SizeOf(Security), 0);
  Security.nLength := SizeOf(Security);
  Security.lpSecurityDescriptor := Descriptor;
  Security.bInheritHandle := False;
  Mode := PIPE_ACCESS_DUPLEX or FILE_FLAG_OVERLAPPED;
  { This fails when somebody has a pipe with this name already. }
  if First then
    Mode := Mode or FILE_FLAG_FIRST_PIPE_INSTANCE;
  FHandle := CreateNamedPipeW(PWideChar(UnicodeString(McpPlace)), Mode,
    PIPE_TYPE_BYTE or PIPE_READMODE_BYTE or PIPE_WAIT or PIPE_REJECT_REMOTE_CLIENTS,
    PIPE_UNLIMITED_INSTANCES, PipeBuffer, PipeBuffer, 0, @Security);
  LocalFree(HLOCAL(Descriptor));
  Result := FHandle <> INVALID_HANDLE_VALUE;
end;

class function TMcpListener.Open: TMcpListener;
begin
  Result := nil;
  { Wine does not know that flag, so this asks first whether there is such a pipe. }
  if WaitNamedPipeW(PWideChar(UnicodeString(McpPlace)), 1) or
    (GetLastError <> ERROR_FILE_NOT_FOUND) then Exit;
  Result := TMcpListener.Create;
  PrepareEvent(Result.FConnect);
  if not Result.NewPipe(True) then
    FreeAndNil(Result);
end;

procedure TMcpListener.ClosePipe;
var
  Count: DWORD;
begin
  if FHandle = INVALID_HANDLE_VALUE then Exit;
  if FConnecting then
  begin
    CancelIo(FHandle);
    GetOverlappedResult(FHandle, @FConnect, Count, True);
    FConnecting := False;
  end;
  CloseHandle(FHandle);
  FHandle := INVALID_HANDLE_VALUE;
end;

destructor TMcpListener.Destroy;
begin
  ClosePipe;
  CloseHandle(FConnect.hEvent);
  inherited Destroy;
end;

function TMcpListener.Accept: TMcpChannel;
var
  Count: DWORD;
begin
  Result := nil;
  if (FHandle = INVALID_HANDLE_VALUE) and not NewPipe(False) then Exit;
  if not FConnecting then
  begin
    if ConnectNamedPipe(FHandle, @FConnect) or (GetLastError = ERROR_IO_PENDING) then
      FConnecting := True
    else if GetLastError <> ERROR_PIPE_CONNECTED then
    begin
      { It has come and gone. }
      DisconnectNamedPipe(FHandle);
      Exit;
    end;
  end;
  if FConnecting then
  begin
    if not GetOverlappedResult(FHandle, @FConnect, Count, False) then
    begin
      if GetLastError <> ERROR_IO_INCOMPLETE then
      begin
        FConnecting := False;
        DisconnectNamedPipe(FHandle);
      end;
      Exit;
    end;
    FConnecting := False;
  end;
  Result := NewChannel(FHandle);
  { The name stays taken, because the old end is open. }
  NewPipe(False);
end;

{ TMcpInput }

{ The input can be any kind of file, and only a thread can wait for all of them. }
function ReadInput(Data: Pointer): PtrInt;
var
  Input: TMcpInput;
  Block: array[0..65535] of Byte;
  Count: DWORD;
  Old: Integer;
  Good: Boolean;
begin
  Input := TMcpInput(Data);
  repeat
    Count := 0;
    Good := ReadFile(GetStdHandle(STD_INPUT_HANDLE), Block, SizeOf(Block), Count, nil) and
      (Count > 0);
    EnterCriticalSection(Input.FLock);
    if Good then
    begin
      Old := Length(Input.FBuffer);
      SetLength(Input.FBuffer, Old + Integer(Count));
      Move(Block, Input.FBuffer[Old + 1], Count);
    end
    else
      Input.FEnded := True;
    LeaveCriticalSection(Input.FLock);
    SetEvent(Input.FCome);
  until not Good;
  Result := 0;
end;

constructor TMcpInput.Create;
begin
  inherited Create;
  InitCriticalSection(FLock);
  FCome := CreateEventW(nil, False, False, nil);
  BeginThread(ReadInput, Self);
end;

{ The thread may still wait, so nothing that it uses goes away. The process ends anyway. }
destructor TMcpInput.Destroy;
begin
  inherited Destroy;
end;

function TMcpInput.Read(var Buffer: RawByteString): Boolean;
begin
  EnterCriticalSection(FLock);
  Buffer := Buffer + FBuffer;
  Result := (FBuffer <> '') or not FEnded;
  { The end has to be told again after the last text. }
  if (FBuffer <> '') and FEnded then
    SetEvent(FCome);
  FBuffer := '';
  LeaveCriticalSection(FLock);
end;

procedure TMcpInput.Wait(Channel: TMcpChannel; out FromInput, FromChannel: Boolean);
var
  Events: array[0..1] of THandle;
  Count: DWORD;
begin
  FromInput := False;
  FromChannel := False;
  Events[0] := FCome;
  Count := 1;
  if Channel <> nil then
  begin
    if not Channel.StartReading then
    begin
      FromChannel := True;
      Exit;
    end;
    Events[1] := Channel.FReader.hEvent;
    Count := 2;
  end;
  case WaitForMultipleObjects(Count, @Events[0], False, INFINITE) of
    WAIT_OBJECT_0: FromInput := True;
    WAIT_OBJECT_0 + 1: FromChannel := True;
  end;
end;

procedure StartApp;
var
  Command: UnicodeString;
  Startup: TStartupInfoW;
  Info: TProcessInformation;

  function Run(Flags: DWORD): Boolean;
  begin
    { CreateProcessW may change the command. }
    UniqueString(Command);
    { It gets no handles, so the input and the output stay with the AI program alone. }
    Result := CreateProcessW(nil, PWideChar(Command), nil, nil, False, Flags, nil, nil,
      Startup, Info);
  end;

begin
  Command := UnicodeString('"' + AppExecutable + '"');
  FillChar(Startup, SizeOf(Startup), 0);
  Startup.cb := SizeOf(Startup);
  FillChar(Info, SizeOf(Info), 0);
  { An AI program can put all that it starts into a job that ends with it. Not every job lets
    a process out. }
  if not Run(CREATE_BREAKAWAY_FROM_JOB or CREATE_NEW_PROCESS_GROUP) and
    not Run(CREATE_NEW_PROCESS_GROUP) then
    RaiseLastOSError;
  CloseHandle(Info.hThread);
  CloseHandle(Info.hProcess);
end;

{ At once: while the thread waits for the input, the libraries could wait for it, too. }
procedure EndProcess;
begin
  TerminateProcess(GetCurrentProcess, 0);
end;

{$endif}

end.
