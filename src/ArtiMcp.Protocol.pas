{ The Model Context Protocol, without the ways on which the messages come. }
unit ArtiMcp.Protocol;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, fpjson, jsonparser, ArtiMcp.App, ArtiMcp.Tools;

const
  { The newest version of the protocol, in which every request stands for itself }
  ModernVersion = '2026-07-28';
  { Those that begin with "initialize", the newest one first }
  OldVersions: array[0..3] of string = ('2025-11-25', '2025-06-18', '2025-03-26', '2024-11-05');

type
  TSendLine = procedure(const Line: string) of object;

  { What the protocol asks for, without the ways on which the messages come }
  TMcpProtocol = class
  private
    FOnSend: TSendLine;
    { The requests without an answer: their ids as JSON, with an object that is not nil for
      the modern protocol }
    FOpen: TStringList;
    FNumbers: TList;
    FLast: Integer;
    procedure Reply(Id: TJSONData; Answer: TJSONObject; Modern: Boolean);
    procedure Fail(Id: TJSONData; Code: Integer; const Text: string; Data: TJSONData = nil);
    procedure HandleRequest(const Method: string; Id: TJSONData; Params: TJSONObject);
    function Forget(Index: Integer; out Id: string; out Modern: Boolean): Boolean;
  protected
    { Uses a tool, and calls Finish now or later. Number stands for the request. }
    procedure Call(Number: Integer; const Tool: string; Input: TJSONObject); virtual; abstract;
    procedure Cancel(Number: Integer); virtual; abstract;
  public
    constructor Create;
    destructor Destroy; override;
    { A message from the AI program }
    procedure Receive(const Line: string);
    { Image is a PNG file in Base64, or empty. }
    procedure Finish(Number: Integer; const Text: string; IsError: Boolean;
      const Image: string = '');
    { Ends all that are open }
    procedure FinishAll(const Text: string);
    property OnSend: TSendLine read FOnSend write FOnSend;
  end;

{ The tools of the app, after the one that starts it. The caller frees the array. }
function AllMcpTools: TJSONArray;
function HasMcpTool(const Name: string): Boolean;

implementation

const
  MetaPrefix = 'io.modelcontextprotocol/';

function AllMcpTools: TJSONArray;
var
  Tools: TJSONArray;
  Builder: TMcpToolBuilder;
begin
  Result := TJSONArray.Create;
  Builder := TMcpToolBuilder.Create(Result);
  Builder.Add(tkChanges, McpApp.OpenTool, 'Starts ' + McpApp.EnglishTitle + ' when it is not ' +
    'running, and waits until it can be used.', []);
  if not Assigned(McpApp.Tools) then Exit;
  Tools := McpApp.Tools();
  try
    while Tools.Count > 0 do
      Result.Add(Tools.Extract(0));
  finally
    Tools.Free;
  end;
end;

function HasMcpTool(const Name: string): Boolean;
var
  Tools: TJSONArray;
  I: Integer;
begin
  Result := False;
  Tools := AllMcpTools;
  try
    for I := 0 to Tools.Count - 1 do
      if Tools.Objects[I].Strings['name'] = Name then Exit(True);
  finally
    Tools.Free;
  end;
end;

{ TMcpProtocol }

constructor TMcpProtocol.Create;
begin
  inherited Create;
  FOpen := TStringList.Create;
  FOpen.CaseSensitive := True;
  FNumbers := TList.Create;
end;

destructor TMcpProtocol.Destroy;
begin
  FOpen.Free;
  FNumbers.Free;
  inherited Destroy;
end;

function ServerInfo: TJSONObject;
begin
  Result := TJSONObject.Create(['name', McpApp.Name, 'title', McpApp.Title, 'version',
    McpApp.Version]);
end;

procedure TMcpProtocol.Reply(Id: TJSONData; Answer: TJSONObject; Modern: Boolean);
var
  Msg: TJSONObject;
begin
  if Modern then
  begin
    Answer.Add('resultType', 'complete');
    Answer.Add('_meta', TJSONObject.Create([MetaPrefix + 'serverInfo', ServerInfo]));
  end;
  Msg := TJSONObject.Create(['jsonrpc', '2.0', 'id', Id.Clone, 'result', Answer]);
  try
    FOnSend(Msg.AsJSON);
  finally
    Msg.Free;
  end;
end;

procedure TMcpProtocol.Fail(Id: TJSONData; Code: Integer; const Text: string;
  Data: TJSONData);
var
  Msg, Error: TJSONObject;
begin
  Error := TJSONObject.Create(['code', Code, 'message', Text]);
  if Data <> nil then
    Error.Add('data', Data);
  Msg := TJSONObject.Create(['jsonrpc', '2.0']);
  try
    if Id <> nil then
      Msg.Add('id', Id.Clone)
    else
      Msg.Add('id', TJSONNull.Create);
    Msg.Add('error', Error);
    FOnSend(Msg.AsJSON);
  finally
    Msg.Free;
  end;
end;

procedure TMcpProtocol.Receive(const Line: string);
var
  Data, Id, Method, Params: TJSONData;
  Msg: TJSONObject;
  I: Integer;
  Text: string;
  Modern: Boolean;
begin
  if Trim(Line) = '' then Exit;
  Data := nil;
  try
    try
      Data := GetJSON(Line, True);
    except
      on E: Exception do
      begin
        Fail(nil, -32700, 'This is no JSON: ' + E.Message);
        Exit;
      end;
    end;
    if not (Data is TJSONObject) then
    begin
      Fail(nil, -32600, 'A message has to be an object.');
      Exit;
    end;
    Msg := TJSONObject(Data);
    Id := Msg.Find('id');
    Method := Msg.Find('method');
    Params := Msg.Find('params');
    if not (Method is TJSONString) then
    begin
      { Answers are for questions that this server does not have. }
      if (Msg.Find('result') = nil) and (Msg.Find('error') = nil) then
        Fail(Id, -32600, 'The method is missing.');
      Exit;
    end;
    if (Id = nil) or (Id is TJSONNull) then
    begin
      if (Method.AsString = 'notifications/cancelled') and (Params is TJSONObject) then
      begin
        Id := TJSONObject(Params).Find('requestId');
        if Id = nil then Exit;
        I := FOpen.IndexOf(Id.AsJSON);
        if I < 0 then Exit;
        Cancel(PtrInt(FNumbers[I]));
        Forget(I, Text, Modern);
      end;
      Exit;
    end;
    if (Params <> nil) and not (Params is TJSONObject) then
    begin
      Fail(Id, -32602, 'The parameters have to be an object.');
      Exit;
    end;
    HandleRequest(Method.AsString, Id, TJSONObject(Params));
  finally
    Data.Free;
  end;
end;

procedure TMcpProtocol.HandleRequest(const Method: string; Id: TJSONData;
  Params: TJSONObject);
var
  Modern: Boolean;
  Meta, Version, Name, Input: TJSONData;
  Answer: TJSONObject;
  Chosen: string;
  I: Integer;

  function AllVersions: TJSONArray;
  var
    J: Integer;
  begin
    Result := TJSONArray.Create([ModernVersion]);
    for J := 0 to High(OldVersions) do
      Result.Add(OldVersions[J]);
  end;

  function Capabilities: TJSONObject;
  begin
    Result := TJSONObject.Create(['tools', TJSONObject.Create]);
  end;

begin
  { The modern protocol names its version in every request. }
  Version := nil;
  Meta := nil;
  if Params <> nil then
    Meta := Params.Find('_meta');
  if Meta is TJSONObject then
    Version := TJSONObject(Meta).Find(MetaPrefix + 'protocolVersion');
  Modern := (Version <> nil) or (Method = 'server/discover');
  if Modern then
  begin
    if not (Version is TJSONString) or
      not (TJSONObject(Meta).Find(MetaPrefix + 'clientCapabilities') is TJSONObject) then
    begin
      Fail(Id, -32602, 'The version of the protocol or the capabilities of the client are ' +
        'missing in _meta.');
      Exit;
    end;
    if Version.AsString <> ModernVersion then
    begin
      Fail(Id, -32022, 'Unsupported protocol version',
        TJSONObject.Create(['supported', AllVersions, 'requested', Version.AsString]));
      Exit;
    end;
  end;

  if Method = 'tools/call' then
  begin
    Name := nil;
    Input := nil;
    if Params <> nil then
    begin
      Name := Params.Find('name');
      Input := Params.Find('arguments');
    end;
    if not (Name is TJSONString) or not HasMcpTool(Name.AsString) then
    begin
      Fail(Id, -32602, 'There is no such tool.');
      Exit;
    end;
    if (Input <> nil) and not (Input is TJSONObject) and not (Input is TJSONNull) then
    begin
      Fail(Id, -32602, 'The arguments have to be an object.');
      Exit;
    end;
    if FOpen.IndexOf(Id.AsJSON) >= 0 then
    begin
      Fail(Id, -32600, 'There is an open request with this id.');
      Exit;
    end;
    Inc(FLast);
    FOpen.AddObject(Id.AsJSON, TObject(PtrInt(Ord(Modern))));
    FNumbers.Add(Pointer(PtrInt(FLast)));
    if Input is TJSONObject then
      Call(FLast, Name.AsString, TJSONObject(Input))
    else
    begin
      Answer := TJSONObject.Create;
      try
        Call(FLast, Name.AsString, Answer);
      finally
        Answer.Free;
      end;
    end;
  end
  else if Method = 'tools/list' then
  begin
    Answer := TJSONObject.Create(['tools', AllMcpTools]);
    if Modern then
    begin
      Answer.Add('ttlMs', 3600000);
      Answer.Add('cacheScope', 'private');
    end;
    Reply(Id, Answer, Modern);
  end
  else if Method = 'server/discover' then
    Reply(Id, TJSONObject.Create(['supportedVersions', AllVersions, 'capabilities',
      Capabilities, 'instructions', McpApp.Instructions, 'ttlMs', 3600000, 'cacheScope',
      'private']), True)
  else if not Modern and (Method = 'initialize') then
  begin
    { The version of the client if it is known here, or else the newest one of this kind }
    Chosen := OldVersions[0];
    if Params <> nil then
      for I := 0 to High(OldVersions) do
        if (Params.Find('protocolVersion') is TJSONString) and
          (Params.Strings['protocolVersion'] = OldVersions[I]) then
          Chosen := OldVersions[I];
    Reply(Id, TJSONObject.Create(['protocolVersion', Chosen, 'capabilities', Capabilities,
      'serverInfo', ServerInfo, 'instructions', McpApp.Instructions]), False);
  end
  else if not Modern and (Method = 'ping') then
    Reply(Id, TJSONObject.Create, False)
  else
    Fail(Id, -32601, Format('The method %s is not known here.', [Method]));
end;

function TMcpProtocol.Forget(Index: Integer; out Id: string; out Modern: Boolean): Boolean;
begin
  Id := '';
  Modern := False;
  Result := Index >= 0;
  if not Result then Exit;
  Id := FOpen[Index];
  Modern := FOpen.Objects[Index] <> nil;
  FOpen.Delete(Index);
  FNumbers.Delete(Index);
end;

procedure TMcpProtocol.Finish(Number: Integer; const Text: string; IsError: Boolean;
  const Image: string);
var
  IdText: string;
  Id: TJSONData;
  Modern: Boolean;
  Content: TJSONArray;
begin
  if not Forget(FNumbers.IndexOf(Pointer(PtrInt(Number))), IdText, Modern) then Exit;
  Id := GetJSON(IdText, True);
  try
    Content := TJSONArray.Create;
    if Image <> '' then
      Content.Add(TJSONObject.Create(['type', 'image', 'data', Image, 'mimeType',
        'image/png']));
    Content.Add(TJSONObject.Create(['type', 'text', 'text', Text]));
    Reply(Id, TJSONObject.Create(['content', Content, 'isError', IsError]), Modern);
  finally
    Id.Free;
  end;
end;

procedure TMcpProtocol.FinishAll(const Text: string);
begin
  while FNumbers.Count > 0 do
    Finish(PtrInt(FNumbers[0]), Text, True);
end;

end.
