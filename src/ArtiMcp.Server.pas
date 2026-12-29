{ Lets AI programs outside use the app that is open.

  Put a TMcpServer on the main form and do in OnTool what the tools of the app are for. It
  happens in the main thread, in the window that the user sees, one call after the other. This
  is off until the user turns it on, for which there is ShowMcpWindow of ArtiMcp.Window.

  Such a program does not talk to this unit itself. It starts a process of ArtiMcp.Bridge. }
unit ArtiMcp.Server;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, Contnrs, fpjson, jsonparser, Vcl.Backend, Vcl.ExtCtrls,
  ArtiMcp.App, ArtiMcp.Channel, ArtiMcp.Tools;

type
  TMcpServer = class;

  { An AI program }
  TMcpConnection = class
  private
    FServer: TMcpServer;
    FChannel: TMcpChannel;
    {$ifndef WINDOWS}
    FWatch: TBackendWatch;
    procedure Ready(CanRead, CanWrite: Boolean);
    {$endif}
  private
    FInput, FOutput: RawByteString;
    FClosed: Boolean;
    FData: TObject;
    procedure Flush;
    procedure Read;
    procedure Close;
    procedure Send(Msg: TJSONObject);
  public
    constructor Create(AServer: TMcpServer; AChannel: TMcpChannel);
    destructor Destroy; override;
  end;

  { For OnTool, so that a form needs only this unit }
  TMcpCall = ArtiMcp.Tools.TMcpCall;

  TServerCall = class(TMcpCall)
  private
    FServer: TMcpServer;
    { nil when nobody waits for the answer any more }
    FConnection: TMcpConnection;
    FId: Integer;
    { When it no longer waits for the user to finish something }
    FDeadline: QWord;
  protected
    procedure Send(const Text, Image: string; IsError: Boolean); override;
    function GetCanceled: Boolean; override;
    function GetData: TObject; override;
    procedure SetData(Value: TObject); override;
  end;

  TMcpToolEvent = procedure(Sender: TObject; Call: TMcpCall) of object;
  { Reason is for the AI, and empty at first. }
  TMcpBusyEvent = procedure(Sender: TObject; Call: TMcpCall; var Reason: string) of object;

  TMcpServer = class(TComponent)
  private
    FListener: TMcpListener;
    {$ifndef WINDOWS}
    FWatch: TBackendWatch;
    procedure ListenerReady(CanRead, CanWrite: Boolean);
    {$else}
    { Windows does not tell when something comes, so it is asked: often while an AI program is
      at work, and otherwise less often. }
    FLook: TTimer;
    FActive: QWord;
    procedure LookTick(Sender: TObject);
    {$endif}
  private
    FConnections, FCalls: TObjectList;
    FTimer, FRetry: TTimer;
    FBusy: Boolean;
    FPatience: Integer;
    FOnTool: TMcpToolEvent;
    FOnBusy: TMcpBusyEvent;
    FOnChange: TNotifyEvent;
    function GetCount: Integer;
    function GetEnabled: Boolean;
    procedure SetEnabled(Value: Boolean);
    procedure Accept;
    procedure Changed;
    procedure Listen;
    procedure StopListening;
    procedure Receive(Connection: TMcpConnection; const Line: string);
    procedure RetryTick(Sender: TObject);
    procedure TimerTick(Sender: TObject);
    { Nobody waits for the answers to this connection. }
    procedure Leave(Connection: TMcpConnection);
    { Drops the connections that have ended, and what they were waiting for }
    procedure CleanUp;
    { False when the user has to finish something first }
    function Perform(Call: TServerCall): Boolean;
  protected
    procedure Loaded; override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    { Begins if the user has turned it on. A server on a form does that by itself. }
    procedure Start;
    function Listening: Boolean;
    { Does what has come in. The timer calls it. }
    procedure Poll;
    { The switch in the settings, which belongs to the user }
    property Enabled: Boolean read GetEnabled write SetEnabled;
    { How many AI programs are connected }
    property Count: Integer read GetCount;
  published
    { How long a call waits when OnBusy has a reason, in milliseconds }
    property Patience: Integer read FPatience write FPatience default 10000;
    { Does what a tool is for, and calls Answer or Fail. An exception fails, too. }
    property OnTool: TMcpToolEvent read FOnTool write FOnTool;
    { Sets Reason while the user is in the middle of something that a tool would break off }
    property OnBusy: TMcpBusyEvent read FOnBusy write FOnBusy;
    { After it was turned on or off, or an AI program has come or gone }
    property OnChange: TNotifyEvent read FOnChange write FOnChange;
  end;

implementation

{ TServerCall }

function TServerCall.GetCanceled: Boolean;
begin
  Result := (FConnection = nil) or FConnection.FClosed;
end;

function TServerCall.GetData: TObject;
begin
  Result := nil;
  if FConnection <> nil then
    Result := FConnection.FData;
end;

procedure TServerCall.SetData(Value: TObject);
begin
  if FConnection = nil then
    Value.Free
  else if FConnection.FData <> Value then
  begin
    FConnection.FData.Free;
    FConnection.FData := Value;
  end;
end;

procedure TServerCall.Send(const Text, Image: string; IsError: Boolean);
var
  Msg: TJSONObject;
begin
  { Poll drops this call. }
  FServer.FTimer.Enabled := True;
  { The user can have turned it off meanwhile, or the AI program has ended. }
  if Canceled then Exit;
  Msg := TJSONObject.Create(['id', FId, 'text', Text, 'error', IsError]);
  try
    if Image <> '' then
      Msg.Add('image', Image);
    FConnection.Send(Msg);
  finally
    Msg.Free;
  end;
end;

{ TMcpConnection }

constructor TMcpConnection.Create(AServer: TMcpServer; AChannel: TMcpChannel);
begin
  inherited Create;
  FServer := AServer;
  FChannel := AChannel;
  {$ifndef WINDOWS}
  FWatch := Backend.CreateWatch(FChannel.Handle, Ready);
  {$endif}
end;

destructor TMcpConnection.Destroy;
begin
  {$ifndef WINDOWS}
  FWatch.Free;
  {$endif}
  FChannel.Free;
  FData.Free;
  inherited Destroy;
end;

{ The server frees a connection later, because this is called from its watch. }
procedure TMcpConnection.Close;
begin
  FClosed := True;
  {$ifndef WINDOWS}
  FWatch.SetReading(False);
  FWatch.SetWriting(False);
  {$endif}
  FServer.FTimer.Enabled := True;
end;

{$ifndef WINDOWS}
procedure TMcpConnection.Ready(CanRead, CanWrite: Boolean);
begin
  if CanWrite then
    Flush;
  if CanRead then
    Read;
end;
{$endif}

procedure TMcpConnection.Read;
var
  Line: string;
  Alive: Boolean;
begin
  if FClosed then Exit;
  Alive := FChannel.Read(FInput) and (Length(FInput) <= MaxLine);
  while TakeLine(FInput, Line) do
    FServer.Receive(Self, Line);
  if not Alive then
    Close;
end;

procedure TMcpConnection.Send(Msg: TJSONObject);
begin
  FOutput := FOutput + Msg.AsJSON + #10;
  Flush;
end;

{ A picture goes out in many pieces. }
procedure TMcpConnection.Flush;
begin
  if FClosed then Exit;
  if not FChannel.Write(FOutput) then
    Close
  {$ifndef WINDOWS}
  else
    FWatch.SetWriting(FOutput <> '')
  {$endif};
end;

{ TMcpServer }

constructor TMcpServer.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FPatience := 10000;
  FConnections := TObjectList.Create(True);
  FCalls := TObjectList.Create(True);
  FTimer := TTimer.Create(nil);
  FTimer.Enabled := False;
  FTimer.Interval := 15;
  FTimer.OnTimer := TimerTick;
  { Another window of the app may have the place, such as an older version. }
  FRetry := TTimer.Create(nil);
  FRetry.Enabled := False;
  FRetry.Interval := 3000;
  FRetry.OnTimer := RetryTick;
  {$ifdef WINDOWS}
  FLook := TTimer.Create(nil);
  FLook.Enabled := False;
  FLook.OnTimer := LookTick;
  {$endif}
end;

destructor TMcpServer.Destroy;
begin
  FOnChange := nil;
  StopListening;
  {$ifdef WINDOWS}
  FLook.Free;
  {$endif}
  FRetry.Free;
  FTimer.Free;
  FCalls.Free;
  FConnections.Free;
  inherited Destroy;
end;

procedure TMcpServer.Loaded;
begin
  inherited Loaded;
  if not (csDesigning in ComponentState) then
    Start;
end;

procedure TMcpServer.Changed;
begin
  if Assigned(FOnChange) then
    FOnChange(Self);
end;

function TMcpServer.GetCount: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FConnections.Count - 1 do
    if not TMcpConnection(FConnections[I]).FClosed then
      Inc(Result);
end;

function TMcpServer.GetEnabled: Boolean;
begin
  Result := McpAllowed;
end;

procedure TMcpServer.SetEnabled(Value: Boolean);
begin
  if Value <> Enabled then
    AllowMcp(Value);
  if Value then
    Start
  else
    StopListening;
  Changed;
end;

procedure TMcpServer.Start;
begin
  if Listening or not Enabled then Exit;
  Listen;
  FRetry.Enabled := not Listening;
end;

procedure TMcpServer.RetryTick(Sender: TObject);
begin
  FRetry.Enabled := False;
  Start;
  if Listening then
    Changed;
end;

function TMcpServer.Listening: Boolean;
begin
  Result := FListener <> nil;
end;

procedure TMcpServer.Listen;
begin
  FListener := TMcpListener.Open;
  if FListener = nil then Exit;
  {$ifdef WINDOWS}
  FLook.Interval := 100;
  FLook.Enabled := True;
  {$else}
  FWatch := Backend.CreateWatch(FListener.Handle, ListenerReady);
  {$endif}
end;

procedure TMcpServer.StopListening;
var
  I: Integer;
begin
  FRetry.Enabled := False;
  {$ifdef WINDOWS}
  FLook.Enabled := False;
  {$else}
  FreeAndNil(FWatch);
  {$endif}
  FreeAndNil(FListener);
  for I := 0 to FConnections.Count - 1 do
    TMcpConnection(FConnections[I]).Close;
  { A tool can do this. Then Poll cleans up after it. }
  if not FBusy then
    CleanUp;
  Backend.StayAwake(False);
end;

procedure TMcpServer.Accept;
var
  Channel: TMcpChannel;
begin
  if FListener = nil then Exit;
  Channel := FListener.Accept;
  if Channel = nil then Exit;
  FConnections.Add(TMcpConnection.Create(Self, Channel));
  { The user looks at the AI program, so the window here may be hidden. }
  Backend.StayAwake(True);
  Changed;
end;

{$ifdef WINDOWS}
procedure TMcpServer.LookTick(Sender: TObject);
const
  { How long it goes on to ask often after the last call }
  Active = 2000;
var
  I: Integer;
  Connection: TMcpConnection;
  Interval: Cardinal;
begin
  Accept;
  for I := FConnections.Count - 1 downto 0 do
  begin
    Connection := TMcpConnection(FConnections[I]);
    Connection.Flush;
    Connection.Read;
  end;
  if FCalls.Count > 0 then
    FActive := GetTickCount64;
  if (FActive <> 0) and (GetTickCount64 - FActive < Active) then
    Interval := 15
  else
    Interval := 100;
  if FLook.Interval <> Interval then
    FLook.Interval := Interval;
end;
{$else}
procedure TMcpServer.ListenerReady(CanRead, CanWrite: Boolean);
begin
  Accept;
end;
{$endif}

procedure TMcpServer.Receive(Connection: TMcpConnection; const Line: string);
var
  Data, Input: TJSONData;
  Msg: TJSONObject;
  Call: TServerCall;
  I: Integer;
begin
  Data := nil;
  try
    try
      Data := GetJSON(Line, True);
    except
      on Exception do Exit;
    end;
    if not (Data is TJSONObject) then Exit;
    Msg := TJSONObject(Data);
    if Msg.Find('cancel') <> nil then
      for I := 0 to FCalls.Count - 1 do
      begin
        Call := TServerCall(FCalls[I]);
        if (Call.FConnection = Connection) and (Call.FId = Msg.Get('cancel', 0)) then
          Call.FConnection := nil;
      end
    else
    begin
      Input := Msg.Find('input');
      if Input is TJSONObject then
        Input := Input.Clone
      else
        Input := TJSONObject.Create;
      Call := TServerCall.Create(Msg.Get('tool', ''), TJSONObject(Input));
      Call.FServer := Self;
      Call.FConnection := Connection;
      Call.FId := Msg.Get('id', 0);
      Call.FDeadline := GetTickCount64 + QWord(FPatience);
      FCalls.Add(Call);
    end;
    FTimer.Enabled := True;
  finally
    Data.Free;
  end;
end;

procedure TMcpServer.Leave(Connection: TMcpConnection);
var
  I: Integer;
begin
  for I := 0 to FCalls.Count - 1 do
    if TServerCall(FCalls[I]).FConnection = Connection then
      TServerCall(FCalls[I]).FConnection := nil;
end;

procedure TMcpServer.CleanUp;
var
  I: Integer;
  Call: TServerCall;
  Gone: Boolean;
begin
  Gone := False;
  for I := FConnections.Count - 1 downto 0 do
  begin
    if not TMcpConnection(FConnections[I]).FClosed then Continue;
    Leave(TMcpConnection(FConnections[I]));
    FConnections.Delete(I);
    Gone := True;
  end;
  for I := FCalls.Count - 1 downto 0 do
  begin
    Call := TServerCall(FCalls[I]);
    { The app still has one that it wants to answer later. }
    if Call.Done or ((Call.FConnection = nil) and not Call.Later) then
      FCalls.Delete(I);
  end;
  if not Gone then Exit;
  if FConnections.Count = 0 then
    Backend.StayAwake(False);
  Changed;
end;

procedure TMcpServer.TimerTick(Sender: TObject);
begin
  Poll;
end;

procedure TMcpServer.Poll;
var
  I: Integer;
  Call: TServerCall;
  Waiting: Boolean;
begin
  { A tool can come here again when it handles events. }
  if FBusy then Exit;
  FBusy := True;
  Waiting := False;
  try
    CleanUp;
    { One after the other, in their order }
    I := 0;
    while I < FCalls.Count do
    begin
      Call := TServerCall(FCalls[I]);
      if not Call.Done and not Call.Later and not Call.Canceled and not Perform(Call) then
      begin
        Waiting := True;
        Break;
      end;
      Inc(I);
    end;
    CleanUp;
  finally
    FBusy := False;
  end;
  { Something can have come while a tool was at work. }
  for I := 0 to FCalls.Count - 1 do
    if not TServerCall(FCalls[I]).Later or TServerCall(FCalls[I]).Done then
      Waiting := True;
  FTimer.Enabled := Waiting;
end;

function TMcpServer.Perform(Call: TServerCall): Boolean;
var
  Reason: string;
begin
  Result := True;
  if Backend.IsModal then
  begin
    Call.Fail(McpApp.EnglishTitle + ' shows a dialog that waits for the user. Ask the user to ' +
      'answer it, and try again.');
    Exit;
  end;
  try
    Reason := '';
    if Assigned(FOnBusy) then
      FOnBusy(Self, Call, Reason);
    if Reason <> '' then
    begin
      if GetTickCount64 < Call.FDeadline then Exit(False);
      Call.Fail(Reason);
      Exit;
    end;
    if Assigned(FOnTool) then
      FOnTool(Self, Call);
  except
    on E: Exception do
      Call.Fail(E.Message);
  end;
  if Call.Done then
    Call.Later := False
  else if not Call.Later then
    Call.Fail(Format('%s has no tool %s.', [McpApp.EnglishTitle, Call.Tool]));
end;

end.
