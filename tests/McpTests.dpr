{ Tests of the package. The program is a copy of itself called OrderDesk in two ways: with
  --mcp it is the process that an AI program starts, and without it is the app that this
  process opens. See run.sh and run-win.sh. }
program McpTests;

{$mode delphi}{$H+}

uses
  { As in an app. It comes first. }
  DemoTools,
  {$ifdef UNIX}BaseUnix,{$endif} {$ifdef WINDOWS}Windows,{$endif}
  SysUtils, Classes, Process, fpjson, jsonparser, System.UITypes, Vcl.Backend,
  {$ifdef VCL_HEADLESS}Vcl.Backend.Headless,{$endif}
  Vcl.Controls, Vcl.ExtCtrls, Vcl.Forms, Vcl.Clipbrd,
  ArtiMcp.App, ArtiMcp.Protocol, ArtiMcp.Channel, ArtiMcp.Server, ArtiMcp.Window;

type
  { The protocol alone. Tools answer when the test says so. }
  TFake = class(TMcpProtocol)
  protected
    procedure Call(Number: Integer; const Tool: string; Input: TJSONObject); override;
    procedure Cancel(Number: Integer); override;
  public
    Lines, Calls: TStringList;
    procedure Send(const Line: string);
    { The answer to a message, or nil. The caller does not free it. }
    function Ask(const Line: string): TJSONObject;
  end;

  { An AI program outside, with a process of its own for the server }
  TClient = class
  private
    FProcess: TProcess;
    FInput: RawByteString;
    FId: Integer;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Send(const Line: string);
    { Waits for the next message, while the app goes on. nil after a long time }
    function Read: TJSONObject;
    function Request(const Method, Params: string): TJSONObject;
    { Begins to use a tool }
    procedure Start(const Tool, Input: string);
    { The text of the next result, with "ERROR " before it when it is one }
    function Answer: string;
    { Both }
    function Use(const Tool: string; const Input: string = '{}'): string;
  end;

  { What the app does }
  TDemo = class
    Server: TMcpServer;
    { The call that is answered later }
    Waiting: TMcpCall;
    Busy: string;
    Changes: Integer;
    { What happens while a dialog is open }
    InDialog: procedure of object;
    Timer: TTimer;
    constructor Create;
    destructor Destroy; override;
    procedure Tool(Sender: TObject; Call: TMcpCall);
    procedure IsBusy(Sender: TObject; Call: TMcpCall; var Reason: string);
    procedure Change(Sender: TObject);
    procedure Tick(Sender: TObject);
    procedure ShowDialog(What: TThreadMethod);
    procedure ChangeSwitch;
    procedure WaitForUser;
  end;

  TCounter = class
    Value: Integer;
    destructor Destroy; override;
  end;

var
  Failures, Checks: Integer;
  CurrentTest: string;
  Dir, AppCopy: string;
  Client: TClient;
  Demo: TDemo;
  Counters: Integer;
  Picture: string;
  { The messages that were read, to be freed at the end }
  Garbage: TJSONArray;

procedure StartTest(const Name: string);
begin
  CurrentTest := Name;
  WriteLn(Name);
  Flush(Output);
end;

procedure Check(Condition: Boolean; const What: string);
begin
  Inc(Checks);
  if Condition then Exit;
  Inc(Failures);
  WriteLn('FAILED ', CurrentTest, ': ', What);
end;

procedure CheckEquals(const Expected, Actual, What: string); overload;
begin
  Check(Expected = Actual, Format('%s: expected "%s", got "%s"', [What, Expected, Actual]));
end;

procedure CheckEquals(Expected, Actual: Integer; const What: string); overload;
begin
  CheckEquals(IntToStr(Expected), IntToStr(Actual), What);
end;

procedure CheckHas(const Part, Text, What: string);
begin
  Check(Pos(Part, Text) > 0, Format('%s: "%s" is not in "%s"', [What, Part, Text]));
end;

procedure CheckHasNot(const Part, Text, What: string);
begin
  Check(Pos(Part, Text) = 0, Format('%s: "%s" is in "%s"', [What, Part, Text]));
end;

procedure SaveText(const FileName, Text: string);
var
  Stream: TFileStream;
begin
  ForceDirectories(ExtractFilePath(FileName));
  Stream := TFileStream.Create(FileName, fmCreate);
  try
    if Text <> '' then
      Stream.WriteBuffer(Text[1], Length(Text));
  finally
    Stream.Free;
  end;
end;

{ A value inside of a message as text. '' when it is not there }
function At(Data: TJSONData; const Path: string): string;
var
  Item: TJSONData;
begin
  Result := '';
  if Data = nil then Exit;
  Item := Data.FindPath(Path);
  if Item = nil then Exit;
  if (Item is TJSONObject) or (Item is TJSONArray) then
    Result := Item.AsJSON
  else
    Result := Item.AsString;
end;

function Parse(const Line: string): TJSONObject;
begin
  Result := GetJSON(Line, True) as TJSONObject;
  Garbage.Add(Result);
end;

{ A string for a message }
function Q(const S: string): string;
begin
  Result := '"' + StringToJSONString(S) + '"';
end;

procedure Work;
begin
  if Demo = nil then Exit;
  Application.ProcessMessages;
  Demo.Server.Poll;
end;

{ The app, until there is a file "quit" in its directory }
procedure Serve;
begin
  Application.Initialize;
  Demo := TDemo.Create;
  Demo.Server.Start;
  repeat
    Work;
    Sleep(5);
  until FileExists(Dir + 'quit');
  FreeAndNil(Demo);
end;

destructor TCounter.Destroy;
begin
  Dec(Counters);
  inherited Destroy;
end;

{ TDemo }

constructor TDemo.Create;
begin
  inherited Create;
  Server := TMcpServer.Create(nil);
  Server.OnTool := Tool;
  Server.OnBusy := IsBusy;
  Server.OnChange := Change;
  Timer := TTimer.Create(nil);
  Timer.Enabled := False;
  Timer.Interval := 50;
  Timer.OnTimer := Tick;
end;

destructor TDemo.Destroy;
begin
  Timer.Free;
  Server.Free;
  inherited Destroy;
end;

procedure TDemo.Tool(Sender: TObject; Call: TMcpCall);
var
  Counter: TCounter;
begin
  if Call.Tool = 'echo' then
    Call.Answer(Call.Input.Get('text', ''))
  else if Call.Tool = 'picture' then
    Call.AnswerPicture('Here it is', StringOfChar('A', Call.Input.Get('size', 4)))
  else if Call.Tool = 'raise' then
    raise Exception.Create('It went wrong')
  else if Call.Tool = 'later' then
  begin
    Call.Later := True;
    Waiting := Call;
  end
  else if Call.Tool = 'off' then
  begin
    Server.Enabled := False;
    Call.Answer('off');
  end
  else if Call.Tool = 'remember' then
  begin
    if Call.Data = nil then
    begin
      Call.Data := TCounter.Create;
      Inc(Counters);
    end;
    Counter := Call.Data as TCounter;
    Inc(Counter.Value);
    Call.Answer(IntToStr(Counter.Value));
  end;
end;

procedure TDemo.IsBusy(Sender: TObject; Call: TMcpCall; var Reason: string);
begin
  Reason := Busy;
end;

procedure TDemo.Change(Sender: TObject);
begin
  Inc(Changes);
end;

{ Without a window manager no window is active. }
function OpenWindow: TMcpWindow;
begin
  Result := Screen.Forms[Screen.FormCount - 1] as TMcpWindow;
end;

procedure TDemo.Tick(Sender: TObject);
begin
  Timer.Enabled := False;
  try
    InDialog;
  except
    { It would show another dialog. }
    on E: Exception do
    begin
      Check(False, E.ClassName + ': ' + E.Message);
      OpenWindow.ModalResult := mrOk;
    end;
  end;
end;

procedure TDemo.ShowDialog(What: TThreadMethod);
begin
  InDialog := What;
  {$ifdef VCL_HEADLESS}
  Headless.OnModal := What;
  {$else}
  Timer.Enabled := True;
  {$endif}
  ShowMcpWindow(Server, 'AI가 주문을 봅니다.');
  {$ifdef VCL_HEADLESS}
  Headless.OnModal := nil;
  {$endif}
end;

procedure TDemo.ChangeSwitch;
var
  Form: TMcpWindow;
  I: Integer;
begin
  Form := OpenWindow;
  CheckEquals('이 컴퓨터의 AI 프로그램이 주문 관리를 쓰게 하기', Form.Allow.Caption, 'The box');
  CheckEquals('꺼져 있습니다.', Form.State.Caption, 'State');
  Form.Allow.Checked := True;
  Check(Server.Listening, 'The box turns it on');
  CheckHas('켜져 있습니다.', Form.State.Caption, 'State afterwards');
  Form.CopyButton.Click;
  CheckEquals(Trim(Form.Memo.Text), Trim(Clipboard.AsText), 'Copy');
  for I := 0 to Form.Clients.Items.Count - 1 do
  begin
    Form.Clients.ItemIndex := I;
    Form.Clients.OnChange(Form.Clients);
    CheckHas(ExtractFileName(AppExecutable), Form.Memo.Text, Form.Clients.Items[I]);
  end;
  CheckEquals(AppExecutable, At(Parse(Form.Memo.Text), 'mcpServers.order-desk.command'), 'JSON');
  Form.ModalResult := mrOk;
end;

{ A dialog that the user has open }
procedure TDemo.WaitForUser;
begin
  CheckHas('ERROR Order Desk shows a dialog', Client.Use('echo'), 'A dialog is open');
  OpenWindow.ModalResult := mrOk;
end;

{ TFake }

procedure TFake.Send(const Line: string);
begin
  Lines.Add(Line);
end;

function TFake.Ask(const Line: string): TJSONObject;
var
  Count: Integer;
begin
  Count := Lines.Count;
  Receive(Line);
  if Lines.Count = Count then
    Result := nil
  else
    Result := Parse(Lines[Lines.Count - 1]);
end;

procedure TFake.Call(Number: Integer; const Tool: string; Input: TJSONObject);
begin
  Calls.Add(Format('%d %s %d', [Number, Tool, Input.Count]));
end;

procedure TFake.Cancel(Number: Integer);
begin
  Calls.Add(Format('cancel %d', [Number]));
end;

{ TClient }

constructor TClient.Create;
begin
  inherited Create;
  FProcess := TProcess.Create(nil);
  FProcess.Executable := AppCopy;
  FProcess.Parameters.Add(McpParam);
  FProcess.Options := [poUsePipes];
  FProcess.Execute;
end;

destructor TClient.Destroy;
var
  I: Integer;
begin
  { It ends when nobody talks to it any more. }
  FProcess.CloseInput;
  I := 0;
  while FProcess.Running and (I < 500) do
  begin
    Sleep(10);
    Inc(I);
  end;
  Check(not FProcess.Running, 'The process of the server ends with its client');
  if FProcess.Running then
    FProcess.Terminate(1)
  else
    CheckEquals(0, FProcess.ExitStatus, 'Exit code of the server');
  FProcess.Free;
  inherited Destroy;
end;

procedure TClient.Send(const Line: string);
var
  S: string;
begin
  S := Line + #10;
  FProcess.Input.WriteBuffer(S[1], Length(S));
end;

function TClient.Read: TJSONObject;
var
  Count, Old: Integer;
  Line: string;
  Limit: QWord;
begin
  Limit := GetTickCount64 + 60000;
  while not TakeLine(FInput, Line) do
  begin
    Work;
    Count := FProcess.Output.NumBytesAvailable;
    if Count > 0 then
    begin
      Old := Length(FInput);
      SetLength(FInput, Old + Count);
      FProcess.Output.ReadBuffer(FInput[Old + 1], Count);
    end
    else if not FProcess.Running or (GetTickCount64 > Limit) then
    begin
      Check(False, 'There is no answer');
      Exit(nil);
    end
    else
      Sleep(2);
  end;
  Result := Parse(Line);
end;

function TClient.Request(const Method, Params: string): TJSONObject;
begin
  Inc(FId);
  Send(Format('{"jsonrpc":"2.0","id":%d,"method":"%s","params":%s}', [FId, Method, Params]));
  Result := Read;
end;

procedure TClient.Start(const Tool, Input: string);
begin
  Inc(FId);
  Send(Format('{"jsonrpc":"2.0","id":%d,"method":"tools/call","params":{"name":"%s","arguments":', [FId, Tool]) +
    Input + '}}');
end;

function TClient.Answer: string;
var
  Msg: TJSONObject;
begin
  Msg := Read;
  Picture := '';
  if At(Msg, 'result.content[0].type') = 'image' then
  begin
    Picture := At(Msg, 'result.content[0].data');
    CheckEquals('image/png', At(Msg, 'result.content[0].mimeType'), 'Kind of the picture');
    Exit(At(Msg, 'result.content[1].text'));
  end;
  Result := At(Msg, 'result.content[0].text');
  if At(Msg, 'error.message') <> '' then
    Result := 'PROTOCOL ' + At(Msg, 'error.message')
  else if At(Msg, 'result.isError').ToLower = 'true' then
    Result := 'ERROR ' + Result;
end;

function TClient.Use(const Tool: string; const Input: string): string;
begin
  Start(Tool, Input);
  Result := Answer;
end;

{ The tests }

procedure TestProtocol;
const
  Meta = '"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28",' +
    '"io.modelcontextprotocol/clientCapabilities":{}}';
  CallOpen = '"method":"tools/call","params":{"name":"open_app"';
var
  P: TFake;
  A: TJSONObject;
begin
  StartTest('Protocol');
  P := TFake.Create;
  P.Lines := TStringList.Create;
  P.Calls := TStringList.Create;
  P.Calls.LineBreak := #10;
  P.OnSend := P.Send;
  try
    { With "initialize" }
    A := P.Ask('{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-06-18",' +
      '"capabilities":{},"clientInfo":{"name":"t","version":"1"}}}');
    CheckEquals('0', At(A, 'id'), 'Id');
    CheckEquals('2025-06-18', At(A, 'result.protocolVersion'), 'The version of the client');
    CheckEquals('order-desk', At(A, 'result.serverInfo.name'), 'Name');
    CheckHas('echo', At(A, 'result.instructions'), 'Instructions');
    A := P.Ask('{"jsonrpc":"2.0","id":"a","method":"initialize","params":{"protocolVersion":"1999-01-01"}}');
    CheckEquals('2025-11-25', At(A, 'result.protocolVersion'), 'Another version');
    CheckEquals('a', At(A, 'id'), 'Id that is a string');
    Check(P.Ask('{"jsonrpc":"2.0","method":"notifications/initialized"}') = nil, 'No answer to a notification');
    Check(P.Ask('{"jsonrpc":"2.0","id":1,"method":"ping"}').Find('result') <> nil, 'ping');
    A := P.Ask('{"jsonrpc":"2.0","id":2,"method":"tools/list"}');
    CheckEquals('open_app', At(A, 'result.tools[0].name'), 'The tool without the app');
    CheckEquals('object', At(A, 'result.tools[0].inputSchema.type'), 'Schema');
    CheckEquals('', At(A, 'result.resultType'), 'Nothing of the modern protocol');

    { Without it }
    A := P.Ask('{"jsonrpc":"2.0","id":3,"method":"server/discover","params":{' + Meta + '}}');
    CheckEquals('2026-07-28', At(A, 'result.supportedVersions[0]'), 'Versions');
    CheckEquals('complete', At(A, 'result.resultType'), 'Type of the result');
    A := P.Ask('{"jsonrpc":"2.0","id":4,"method":"tools/list","params":{' + Meta + '}}');
    CheckEquals('private', At(A, 'result.cacheScope'), 'Cache');
    A := P.Ask('{"jsonrpc":"2.0","id":5,"method":"tools/list","params":{' +
      StringReplace(Meta, '2026-07-28', '2030-01-01', []) + '}}');
    CheckEquals('-32022', At(A, 'error.code'), 'A version of the future');
    CheckEquals('2030-01-01', At(A, 'error.data.requested'), 'and which');
    CheckEquals('2026-07-28', At(A, 'error.data.supported[0]'), 'and the known ones');
    CheckEquals('-32602', At(P.Ask('{"jsonrpc":"2.0","id":6,"method":"server/discover"}'), 'error.code'),
      'No version');

    { Mistakes }
    CheckEquals('-32700', At(P.Ask('{"id":'), 'error.code'), 'No JSON');
    CheckEquals('-32600', At(P.Ask('[1]'), 'error.code'), 'No object');
    CheckEquals('-32600', At(P.Ask('{"jsonrpc":"2.0","id":7}'), 'error.code'), 'No method');
    CheckEquals('-32601', At(P.Ask('{"jsonrpc":"2.0","id":7,"method":"x"}'), 'error.code'), 'Unknown method');
    CheckEquals('-32602', At(P.Ask('{"jsonrpc":"2.0","id":7,"method":"ping","params":[]}'), 'error.code'),
      'Parameters');
    CheckEquals('-32602', At(P.Ask('{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"x"}}'),
      'error.code'), 'Unknown tool');
    Check(P.Ask('{"jsonrpc":"2.0","id":7,"result":{}}') = nil, 'An answer needs none');
    Check(P.Ask('  ') = nil, 'An empty line');

    { Tools }
    Check(P.Ask('{"jsonrpc":"2.0","id":8,' + CallOpen + ',"arguments":{"a":1}}}') = nil, 'A tool takes its time');
    Check(P.Ask('{"jsonrpc":"2.0","id":"8",' + CallOpen + ',' + Meta + '}}') = nil, 'A second one');
    CheckEquals('1 open_app 1'#10'2 open_app 0', Trim(P.Calls.Text), 'The calls');
    CheckEquals('-32600', At(P.Ask('{"jsonrpc":"2.0","id":8,' + CallOpen + '}}'), 'error.code'),
      'The same id again');
    P.Lines.Clear;
    P.Finish(2, 'done "1"'#10'é', False);
    P.Finish(2, 'again', False);
    CheckEquals(1, P.Lines.Count, 'One answer for each');
    A := Parse(P.Lines[0]);
    CheckEquals('8', At(A, 'id'), 'The id');
    CheckEquals('done "1"'#10'é', At(A, 'result.content[0].text'), 'The text');
    CheckEquals('complete', At(A, 'result.resultType'), 'The modern protocol');
    CheckEquals(0, Pos(#10, P.Lines[0]), 'It is one line');
    P.Ask('{"jsonrpc":"2.0","id":"a",' + CallOpen + '}}');
    P.Lines.Clear;
    Check(P.Ask('{"jsonrpc":"2.0","id":"A",' + CallOpen + '}}') = nil, 'Another case is another id');
    P.Lines.Add('');
    P.Calls.Clear;
    P.Ask('{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":8}}');
    CheckEquals('cancel 1', Trim(P.Calls.Text), 'Canceled');
    P.Finish(1, 'late', False);
    CheckEquals(1, P.Lines.Count, 'No answer after that');
  finally
    P.Lines.Free;
    P.Calls.Free;
    P.Free;
  end;
end;

procedure TestTools;
var
  Tools: TJSONArray;
begin
  StartTest('Tools');
  Tools := AllMcpTools;
  Garbage.Add(Tools);
  CheckEquals(9, Tools.Count, 'All tools');
  CheckEquals('{ "type" : "object", "properties" : { "text" : { "type" : "string", "description" : ' +
    '"The text" } }, "required" : ["text"] }', Tools.Objects[1].Objects['inputSchema'].AsJSON, 'Schema');
  CheckEquals('date', At(Tools, '[3].inputSchema.properties.when.format'), 'A type of the app');
  CheckEquals('["loud", "quiet"]', At(Tools, '[3].inputSchema.properties.how.enum'), 'Words');
  Check(Tools.Objects[3].Objects['annotations'].Booleans['destructiveHint'], 'It can lose something');
  Check(Tools.Objects[1].Objects['annotations'].Booleans['readOnlyHint'], 'It only looks');
  CheckEquals('number', At(Tools, '[8].inputSchema.properties.orders.items.properties.amounts.items.type'),
    'A list of objects');
end;

{ While the user has not turned it on }
procedure TestOff;
begin
  StartTest('Off');
  Demo.Server.Start;
  Check(not Demo.Server.Enabled, 'It is off at first');
  Check(not Demo.Server.Listening, 'so nobody can connect');
  Client := TClient.Create;
  CheckHas('ERROR The user has not allowed', Client.Use('open_app'), 'It says so');
  CheckHas('menu Tools > AI', Client.Use('echo'), 'and where');
  FreeAndNil(Client);
end;

procedure TestWindow;
begin
  StartTest('Window');
  CheckEquals('claude mcp add --scope user order-desk -- ''/a/it''\''''s'' --mcp',
    ClientSetup(0, '/a/it''s', msUnix), 'A quote in the path');
  CheckEquals('claude mcp add --scope user order-desk "--" "C:\My Apps\a.exe" --mcp',
    ClientSetup(0, 'C:\My Apps\a.exe', msWindows), 'Windows');
  CheckEquals('gemini mcp add --scope user order-desk "C:\a.exe" "--" --mcp',
    ClientSetup(2, 'C:\a.exe', msWindows), 'Gemini on Windows');
  Demo.ShowDialog(Demo.ChangeSwitch);
  Check(Demo.Server.Enabled, 'It stays on');
  Check(McpAllowed, 'The setting is written at once');
  Check(Demo.Changes > 0, 'The app hears of it');
end;

{ The app can have more to say about what AI programs do. }
procedure TestLongText;
var
  Short, Long: TMcpWindow;
begin
  StartTest('Long text');
  Short := TMcpWindow.CreateFor(Demo.Server, 'Short.', mlEnglish);
  Long := TMcpWindow.CreateFor(Demo.Server, StringOfChar('w', 40) + StringReplace(
    StringOfChar('x', 60), 'x', ' many words', [rfReplaceAll]), mlEnglish);
  try
    Check(Long.ClientHeight > Short.ClientHeight, 'The window grows');
    CheckEquals(Long.ClientHeight - Short.ClientHeight, Long.Memo.Top - Short.Memo.Top,
      'and what is below moves');
    CheckEquals(Short.Memo.Height, Long.Memo.Height, 'as it is');
  finally
    Long.Free;
    Short.Free;
  end;
end;

var
  Saved: string;

procedure SaveSwitch(Allowed: Boolean);
begin
  Saved := Saved + BoolToStr(Allowed, 'on ', 'off ');
end;

{ An app that writes its settings itself, and is started from another place }
procedure TestOwnPlaces;
var
  Old, App: TMcpApp;
begin
  StartTest('Own places');
  CheckEquals(ExpandFileName(ParamStr(0)), AppExecutable, 'The program that is running');
  Old := McpApp;
  App := Old;
  App.Executable := '/a/other';
  App.SaveSwitch := SaveSwitch;
  SetMcpApp(App);
  try
    CheckEquals('/a/other', AppExecutable, 'Another program');
    AllowMcp(False);
    CheckEquals('off ', Saved, 'The app writes the switch');
    Check(McpAllowed, 'and the package does not');
  finally
    SetMcpApp(Old);
  end;
end;

{ Only the user can connect. }
{$ifdef UNIX}
procedure TestSafety;
var
  Info: TStat;
begin
  StartTest('Safety');
  Check((fpStat(McpPlace, Info) = 0) and (Info.st_mode and &077 = 0), 'Rights of the socket');
end;
{$else}
function CreateNamedPipeW(Name: PWideChar; OpenMode, PipeMode, MaxInstances, OutBuffer,
  InBuffer, Timeout: DWORD; Security: PSecurityAttributes): THandle; stdcall;
  external 'kernel32.dll';
function ConvertStringSecurityDescriptorToSecurityDescriptorW(Text: PWideChar;
  Revision: DWORD; out Descriptor: Pointer; Size: PDWORD): LongBool; stdcall;
  external 'advapi32.dll';
function ConvertSecurityDescriptorToStringSecurityDescriptorW(Descriptor: Pointer;
  Revision, Info: DWORD; out Text: PWideChar; Size: PDWORD): LongBool; stdcall;
  external 'advapi32.dll';
function GetSecurityInfo(Handle: THandle; ObjectType, Info: DWORD; Owner, Group, Dacl,
  Sacl, Descriptor: PPointer): DWORD; stdcall; external 'advapi32.dll';

procedure TestSafety;
var
  Pipe: THandle;
  Name: UnicodeString;
  Descriptor: Pointer;
  Text: PWideChar;
  Rights: string;
  Security: TSecurityAttributes;
  Channel: TMcpChannel;
begin
  StartTest('Safety');
  Name := UnicodeString(McpPlace);
  { 1: SE_FILE_OBJECT would open it by name. 6 is a handle, and 5 the owner and the rights. }
  Pipe := CreateFileW(PWideChar(Name), GENERIC_READ or GENERIC_WRITE, 0, nil, OPEN_EXISTING, 0, 0);
  Check(Pipe <> INVALID_HANDLE_VALUE, 'The user can connect');
  CheckEquals(0, GetSecurityInfo(Pipe, 6, 5, nil, nil, nil, nil, @Descriptor), 'Rights');
  Check(ConvertSecurityDescriptorToStringSecurityDescriptorW(Descriptor, 1, 5, Text, nil), 'as text');
  Rights := string(UnicodeString(Text));
  WriteLn('Rights of the pipe: ', Rights);
  CheckHas('O:S-1-5-21-', Rights, 'It belongs to the user');
  CheckEquals(1, Length(Rights.Split(['(A;'])) - 1, 'Only one may use it');
  CheckHas(';;;NU)', Rights, 'Nobody over the network');
  CheckHasNot(';;;WD)', Rights, 'Not everyone');
  CloseHandle(Pipe);
  { Nobody is taken in by a pipe of somebody else. }
  Demo.Server.Enabled := False;
  Channel := ConnectToApp;
  Check(Channel = nil, 'Nobody is there');
  FillChar(Security, SizeOf(Security), 0);
  Security.nLength := SizeOf(Security);
  Check(ConvertStringSecurityDescriptorToSecurityDescriptorW('O:BAD:(A;;GA;;;WD)', 1, Descriptor, nil),
    'Rights of somebody else');
  Security.lpSecurityDescriptor := Descriptor;
  Pipe := CreateNamedPipeW(PWideChar(Name), PIPE_ACCESS_DUPLEX or $00080000, 0, 255, 100, 100, 0, @Security);
  Check(Pipe <> INVALID_HANDLE_VALUE, 'Somebody else has made it');
  Channel := ConnectToApp;
  Check(Channel = nil, 'It is not trusted');
  Channel.Free;
  Demo.Server.Enabled := True;
  Check(not Demo.Server.Listening, 'The app does not share it');
  CloseHandle(Pipe);
  Demo.Server.Start;
  Check(Demo.Server.Listening, 'It is free again');
end;
{$endif}

procedure TestConnection;
var
  A: TJSONObject;
  Other: TClient;
  Big: string;
  I: Integer;
  Start: QWord;
begin
  StartTest('Connection');
  Client := TClient.Create;
  A := Client.Request('initialize', '{"protocolVersion":"2025-11-25","capabilities":{}}');
  CheckEquals('2025-11-25', At(A, 'result.protocolVersion'), 'initialize');
  CheckEquals('Order Desk is running.', Client.Use('open_app'), 'It is open');
  CheckEquals('한글 "é"', Client.Use('echo', '{"text":' + Q('한글 "é"') + '}'), 'All letters');
  CheckEquals(1, Demo.Server.Count, 'Connections');
  Other := TClient.Create;
  CheckEquals('1', Other.Use('remember'), 'A second client');
  CheckEquals('2', Other.Use('remember'), 'is remembered');
  CheckEquals('1', Client.Use('remember'), 'and the first one is another');
  CheckEquals(2, Demo.Server.Count, 'Both are connected');
  CheckEquals(2, Counters, 'Both have something');
  Other.Free;
  CheckEquals('2', Client.Use('remember'), 'The first one goes on');
  I := 0;
  while (Demo.Server.Count > 1) and (I < 200) do
  begin
    Work;
    Sleep(10);
    Inc(I);
  end;
  CheckEquals(1, Demo.Server.Count, 'Only that one is left');
  CheckEquals(1, Counters, 'What belongs to a connection goes with it');
  Big := StringOfChar('x', 3000000);
  Check(Client.Use('echo', '{"text":"' + Big + '"}') = Big, 'A long text goes both ways');
  CheckEquals('Here it is', Client.Use('picture', '{"size":8000000}'), 'A large picture');
  CheckEquals(8000000, Length(Picture), 'arrives as a whole');
  CheckEquals('ERROR It went wrong', Client.Use('raise'), 'An exception');
  CheckEquals('ERROR Order Desk has no tool forgotten.', Client.Use('forgotten'), 'No code');
  CheckEquals('PROTOCOL There is no such tool.', Client.Use('nothing'), 'No tool');
  { Many, before the first answer is read }
  for I := 1 to 200 do
    Client.Start('echo', Format('{"text":"%d"}', [I]));
  for I := 1 to 200 do
    CheckEquals(IntToStr(I), Client.Answer, 'In their order');
  Start := GetTickCount64;
  for I := 1 to 50 do
    Client.Use('echo', '{"text":"a"}');
  WriteLn(Format('One call takes %d ms', [(GetTickCount64 - Start) div 50]));
  Demo.ShowDialog(Demo.WaitForUser);
end;

procedure TestLater;
begin
  StartTest('Later');
  Client.Start('later', '{}');
  Client.Start('echo', '{"text":"meanwhile"}');
  CheckEquals('meanwhile', Client.Answer, 'Others go on');
  Check((Demo.Waiting <> nil) and not Demo.Waiting.Canceled, 'It waits');
  Demo.Waiting.Answer('at last');
  CheckEquals('at last', Client.Answer, 'The answer');
  Demo.Waiting := nil;
  Client.Start('later', '{}');
  Client.Use('echo');
  Client.Send(Format('{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":%d}}',
    [Client.FId - 1]));
  Client.Use('echo');
  Check(Demo.Waiting.Canceled, 'Canceled');
  Demo.Waiting.Answer('too late');
  CheckEquals('next', Client.Use('echo', '{"text":"next"}'), 'Nobody hears it');
  Demo.Waiting := nil;
end;

procedure TestBusy;
var
  I: Integer;
begin
  StartTest('Busy');
  Demo.Busy := 'The user is drawing.';
  Client.Start('echo', '{"text":"1"}');
  Client.Start('echo', '{"text":"2"}');
  for I := 1 to 30 do
  begin
    Work;
    Sleep(5);
  end;
  Demo.Busy := '';
  CheckEquals('1', Client.Answer, 'It waited');
  CheckEquals('2', Client.Answer, 'with all of them');
  Demo.Server.Patience := 100;
  Demo.Busy := 'The user is drawing.';
  CheckEquals('ERROR The user is drawing.', Client.Use('echo'), 'Not forever');
  Demo.Busy := '';
  Demo.Server.Patience := 10000;
end;

procedure TestTwoApps;
var
  Other: TMcpServer;
begin
  StartTest('Two apps');
  Other := TMcpServer.Create(nil);
  Other.Start;
  Check(not Other.Listening, 'The first one keeps the place');
  FreeAndNil(Other);
  CheckEquals('b', Client.Use('echo', '{"text":"b"}'), 'and works');
end;

{ The app ends, and an AI program opens it again. }
procedure TestOpen;
var
  I: Integer;
  Place: TMcpChannel;
begin
  StartTest('Open');
  CheckHas('ERROR Order Desk was closed', Client.Use('off'), 'A tool can turn it off');
  Check(not Demo.Server.Listening and (Demo.Server.Count = 0), 'It is off');
  CheckHas('ERROR The user has not allowed', Client.Use('echo'), 'The AI hears why');
  Demo.Server.Enabled := True;
  CheckEquals('c', Client.Use('echo', '{"text":"c"}'), 'On again');
  Client.Start('later', '{}');
  Client.Use('echo');
  FreeAndNil(Demo);
  CheckHas('ERROR Order Desk was closed', Client.Answer, 'It is closed');
  CheckHas('ERROR Order Desk is not running. Call open_app', Client.Use('echo'),
    'and says how to open it');
  CheckEquals('Order Desk is running.', Client.Use('open_app'), 'It is opened');
  CheckEquals('d', Client.Use('echo', '{"text":"d"}'), 'and works');
  SaveText(Dir + 'quit', '');
  I := 0;
  repeat
    Sleep(20);
    Place := ConnectToApp;
    Place.Free;
    Inc(I);
  until (Place = nil) or (I > 500);
  Check(Place = nil, 'It has ended');
  {$ifdef UNIX}
  { What an app leaves that did not end by itself }
  SaveText(McpPlace, '');
  {$endif}
  Demo := TDemo.Create;
  Demo.Server.Start;
  Check(Demo.Server.Listening, 'The place is free for the next one');
  CheckEquals('e', Client.Use('echo', '{"text":"e"}'), 'The same client finds it');
  FreeAndNil(Client);
end;

procedure CopySelf;
var
  Source, Target: TFileStream;
begin
  Source := TFileStream.Create(ParamStr(0), fmOpenRead or fmShareDenyNone);
  Target := TFileStream.Create(AppCopy, fmCreate);
  try
    Target.CopyFrom(Source, 0);
  finally
    Target.Free;
    Source.Free;
  end;
  {$ifdef UNIX}
  fpChmod(AppCopy, &755);
  {$endif}
end;

begin
  { It has other letters and a space, as the folders of users can. }
  Dir := IncludeTrailingPathDelimiter(GetEnvironmentVariable('MCP_TEST_DIR'));
  if Dir = PathDelim then
  begin
    WriteLn('Usage: MCP_TEST_DIR=<directory> McpTests');
    Halt(2);
  end;
  if ChangeFileExt(ExtractFileName(ParamStr(0)), '') = '주문 Desk' then
  begin
    Serve;
    Exit;
  end;
  AppCopy := Dir + '주문 Desk' + ExtractFileExt(ParamStr(0));
  CopySelf;
  Garbage := TJSONArray.Create;
  try
    TestProtocol;
    TestTools;
    Application.Initialize;
    Demo := TDemo.Create;
    TestOff;
    TestWindow;
    TestLongText;
    TestOwnPlaces;
    TestSafety;
    TestConnection;
    TestLater;
    TestBusy;
    TestTwoApps;
    TestOpen;
  except
    on E: Exception do
      Check(False, E.ClassName + ': ' + E.Message);
  end;
  Client.Free;
  FreeAndNil(Demo);
  Garbage.Free;
  WriteLn(Format('MCP tests: %d checks, %d failures', [Checks, Failures]));
  if Failures > 0 then Halt(1);
end.
