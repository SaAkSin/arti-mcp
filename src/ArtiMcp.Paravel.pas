{ The tools of this package in a web app with Paravel.

  Paravel has a server for MCP of its own (Paravel.Mcp), with addresses, middleware and the
  command mcp:start. This unit gives it tools that are described with TMcpToolBuilder and used
  with TMcpCall, so that an app with windows and a web app can share them:

    type
      TOrderServer = class(TSharedMcpServer)
      protected
        function Name: string; override;
        function ToolList: TJSONArray; override;
        procedure Use(Call: TMcpCall); override;
      end;

    function TOrderServer.ToolList: TJSONArray;
    begin
      Result := OrderTools;
    end;

    procedure TOrderServer.Use(Call: TMcpCall);
    begin
      UseOrderTool(Call);
    end;

    Mcp.Web('/mcp', TOrderServer).Middleware(['auth.token']);

  Only programs with Paravel use this unit. It needs the package saaksin/paravel. }
unit ArtiMcp.Paravel;

{$mode delphi}{$H+}

interface

uses
  SysUtils, fpjson, jsonparser, Paravel.Support, Paravel.Crypto, Paravel.Mcp, ArtiMcp.Tools;

type
  { For Use, so that a server needs only this unit }
  TMcpCall = ArtiMcp.Tools.TMcpCall;

  { There is a new one for each message, as with every server of Paravel. }
  TSharedMcpServer = class(TMcpServer)
  protected
    { From TMcpToolBuilder. The caller frees it. }
    function ToolList: TJSONArray; virtual; abstract;
    { Does what a tool is for, and calls Answer or Fail. The AI reads what Fail says, and of an
      exception only that the tool has failed: its text goes into the log. CurrentRequest is
      the request, or nil for mcp:start. }
    procedure Use(Call: TMcpCall); virtual; abstract;
    function Tools: TMcpTools; override;
  end;

implementation

type
  TSharedTool = class(TMcpTool)
  private
    FServer: TSharedMcpServer;
    FName, FTitle, FDescription: string;
    FParameters, FHints, FOutput: TData;
  protected
    function Name: string; override;
    function Title: string; override;
    function Description: string; override;
    function Parameters: TData; override;
    function Output: TData; override;
    function Hints: TData; override;
    function Handle(Call: Paravel.Mcp.TMcpCall): TMcpAnswer; override;
  end;

  TWebCall = class(TMcpCall)
  private
    FAnswer: TMcpAnswer;
    FData: TObject;
  protected
    procedure Send(const Text, Image: string; IsError: Boolean); override;
    function GetData: TObject; override;
    procedure SetData(Value: TObject); override;
    procedure SetLater(Value: Boolean); override;
  public
    destructor Destroy; override;
  end;

{ TWebCall }

destructor TWebCall.Destroy;
begin
  FData.Free;
  inherited Destroy;
end;

procedure TWebCall.Send(const Text, Image: string; IsError: Boolean);
begin
  if IsError then
    FAnswer := Mcp.Error(Text)
  else if Image <> '' then
    FAnswer := Mcp.Image(FromBase64(Image), 'image/png').AddText(Text)
  else
    FAnswer := Mcp.Text(Text);
end;

function TWebCall.GetData: TObject;
begin
  Result := FData;
end;

procedure TWebCall.SetData(Value: TObject);
begin
  if Value = FData then Exit;
  FData.Free;
  FData := Value;
end;

procedure TWebCall.SetLater(Value: Boolean);
begin
  { The answer belongs to the request. }
  if Value then
    raise EParavel.CreateFmt('The tool %s cannot answer later on the web.', [Tool]);
end;

{ TSharedTool }

function TSharedTool.Name: string;
begin
  Result := FName;
end;

function TSharedTool.Title: string;
begin
  Result := FTitle;
end;

function TSharedTool.Description: string;
begin
  Result := FDescription;
end;

function TSharedTool.Parameters: TData;
begin
  Result := FParameters;
end;

function TSharedTool.Output: TData;
begin
  Result := FOutput;
end;

function TSharedTool.Hints: TData;
begin
  Result := FHints;
end;

function TSharedTool.Handle(Call: Paravel.Mcp.TMcpCall): TMcpAnswer;
var
  Shared: TWebCall;
begin
  Shared := TWebCall.Create(FName, GetJSON(ToJson(Call.Input, False, False), True) as TJSONObject);
  try
    FServer.Use(Shared);
    if not Shared.Done then
      Shared.Fail(Format('There is no code for the tool %s.', [FName]));
    Result := Shared.FAnswer;
  finally
    Shared.Free;
  end;
end;

{ TSharedMcpServer }

function PartOf(Tool: TJSONObject; const Name: string): TData;
var
  Part: TJSONData;
begin
  Part := Tool.Find(Name);
  if Part is TJSONObject then
    Result := ParseJson(Part.AsJSON)
  else
    Result := TData.Null;
end;

function TSharedMcpServer.Tools: TMcpTools;
var
  List: TJSONArray;
  Item: TJSONObject;
  Tool: TSharedTool;
  I: Integer;
begin
  Result := nil;
  List := ToolList;
  try
    SetLength(Result, List.Count);
    for I := 0 to List.Count - 1 do
    begin
      Item := List.Objects[I];
      Tool := TSharedTool.Create;
      Tool.FServer := Self;
      Tool.FName := Item.Strings['name'];
      Tool.FTitle := Item.Get('title', Tool.FName);
      Tool.FDescription := Item.Get('description', '');
      Tool.FParameters := PartOf(Item, 'inputSchema');
      if Tool.FParameters.IsNull then
        Tool.FParameters := Mcp.Fields([]);
      Tool.FHints := PartOf(Item, 'annotations');
      if Tool.FHints.IsNull then
        Tool.FHints := TData.Map;
      Tool.FOutput := PartOf(Item, 'outputSchema');
      Result[I] := Tool;
    end;
  finally
    List.Free;
  end;
end;

end.
