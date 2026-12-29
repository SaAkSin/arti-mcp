{ The process that an AI program starts.

  Such a program starts the app with --mcp and talks to it over the standard input and
  output. That process has no window. It knows the protocol and the list of the tools, and
  hands each use of a tool to the app that is open, over a channel that only this user can
  reach. TMcpServer of ArtiMcp.Server is on the other side.

  All of it has to happen before a window system is started, or there would be a second icon
  in the Dock of macOS. So StartMcp is called in the initialization of a unit that comes first
  in the program, and that uses no units with controls.

  A message between the two is a line of JSON:
    to the app    (id, tool, input), or (cancel) with the id of an earlier one
    from the app  (id, text, error), and with a picture image as Base64 of a PNG file }
unit ArtiMcp.Bridge;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, fpjson, jsonparser, ArtiMcp.App, ArtiMcp.Protocol, ArtiMcp.Channel;

{ Tells the package about the app. When an AI program has started this process, it serves that
  program and does not return. }
procedure StartMcp(const App: TMcpApp); overload;
procedure StartMcp(const Name, Title, Version: string; Tools: TMcpToolList); overload;

implementation

type
  TBridge = class(TMcpProtocol)
  private
    { nil without the app }
    FChannel: TMcpChannel;
    FStandard: TMcpInput;
    FFromApp, FInput: RawByteString;
    FEnded: Boolean;
    procedure Disconnect;
    procedure ReadApp;
    procedure ReadInput;
    procedure SendToApp(Msg: TJSONObject);
    procedure WriteLine(const Line: string);
    function NotAllowed: string;
    function OpenApp: string;
  protected
    procedure Call(Number: Integer; const Tool: string; Input: TJSONObject); override;
    procedure Cancel(Number: Integer); override;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Run;
  end;

constructor TBridge.Create;
begin
  inherited Create;
  OnSend := WriteLine;
  FStandard := TMcpInput.Create;
end;

destructor TBridge.Destroy;
begin
  FChannel.Free;
  FStandard.Free;
  inherited Destroy;
end;

procedure TBridge.WriteLine(const Line: string);
begin
  if not WriteOutput(Line + #10) then
    FEnded := True;
end;

procedure TBridge.Disconnect;
begin
  if FChannel = nil then Exit;
  FreeAndNil(FChannel);
  FFromApp := '';
  FinishAll(McpApp.EnglishTitle + ' was closed, or the user has turned the use by AI programs off.');
end;

procedure TBridge.SendToApp(Msg: TJSONObject);
begin
  if not FChannel.WriteAll(Msg.AsJSON + #10) then
    Disconnect;
end;

function TBridge.NotAllowed: string;
begin
  Result := 'The user has not allowed AI programs to use ' + McpApp.EnglishTitle +
    '. They have to turn it on in the app';
  if McpApp.SwitchPlace <> '' then
    Result := Result + ': ' + McpApp.SwitchPlace
  else
    Result := Result + '.';
end;

{ Starts the app and waits for it. '' when it is there }
function TBridge.OpenApp: string;
var
  Limit: QWord;
begin
  FChannel := ConnectToApp;
  if FChannel <> nil then Exit('');
  if not McpAllowed then Exit(NotAllowed);
  try
    StartApp;
  except
    on E: Exception do Exit(McpApp.EnglishTitle + ' cannot be started. ' + E.Message);
  end;
  Limit := GetTickCount64 + QWord(McpApp.StartTime);
  repeat
    Sleep(200);
    FChannel := ConnectToApp;
  until (FChannel <> nil) or (GetTickCount64 > Limit);
  if FChannel <> nil then
    Result := ''
  else
    Result := McpApp.EnglishTitle + ' was started, but does not answer yet. Try again in a moment.';
end;

procedure TBridge.Call(Number: Integer; const Tool: string; Input: TJSONObject);
var
  Msg: TJSONObject;
  Error: string;
begin
  if Tool = McpApp.OpenTool then
  begin
    Error := '';
    if FChannel = nil then
      Error := OpenApp;
    if Error = '' then
      Finish(Number, McpApp.EnglishTitle + ' is running.', False)
    else
      Finish(Number, Error, True);
    Exit;
  end;
  if FChannel = nil then
    FChannel := ConnectToApp;
  if FChannel = nil then
  begin
    if McpAllowed then
      Finish(Number, Format('%s is not running. Call %s to start it.',
        [McpApp.EnglishTitle, McpApp.OpenTool]), True)
    else
      Finish(Number, NotAllowed, True);
    Exit;
  end;
  Msg := TJSONObject.Create(['id', Number, 'tool', Tool, 'input', Input.Clone]);
  try
    SendToApp(Msg);
  finally
    Msg.Free;
  end;
end;

procedure TBridge.Cancel(Number: Integer);
var
  Msg: TJSONObject;
begin
  if FChannel = nil then Exit;
  Msg := TJSONObject.Create(['cancel', Number]);
  try
    SendToApp(Msg);
  finally
    Msg.Free;
  end;
end;

procedure TBridge.ReadInput;
var
  Line: string;
begin
  if not FStandard.Read(FInput) then
  begin
    FEnded := True;
    Exit;
  end;
  while not FEnded and TakeLine(FInput, Line) do
    Receive(Line);
  if Length(FInput) > MaxLine then
    FEnded := True;
end;

procedure TBridge.ReadApp;
var
  Line: string;
  Data: TJSONData;
  Msg: TJSONObject;
  Alive: Boolean;
begin
  Alive := FChannel.Read(FFromApp);
  while TakeLine(FFromApp, Line) do
  begin
    Data := GetJSON(Line, True);
    try
      if not (Data is TJSONObject) then Continue;
      Msg := TJSONObject(Data);
      Finish(Msg.Get('id', 0), Msg.Get('text', ''), Msg.Get('error', False),
        Msg.Get('image', ''));
    finally
      Data.Free;
    end;
  end;
  if not Alive then
    Disconnect;
end;

procedure TBridge.Run;
var
  FromInput, FromApp: Boolean;
begin
  while not FEnded do
  begin
    FStandard.Wait(FChannel, FromInput, FromApp);
    if FromApp then
      ReadApp;
    if FromInput then
      ReadInput;
  end;
end;

procedure StartMcp(const App: TMcpApp);
var
  Bridge: TBridge;
begin
  SetMcpApp(App);
  if ParamStr(1) <> McpParam then Exit;
  SetMultiByteConversionCodePage(CP_UTF8);
  Bridge := TBridge.Create;
  try
    Bridge.Run;
  finally
    Bridge.Free;
  end;
  EndProcess;
end;

procedure StartMcp(const Name, Title, Version: string; Tools: TMcpToolList);
begin
  StartMcp(McpAppInfo(Name, Title, Version, Tools));
end;

end.
