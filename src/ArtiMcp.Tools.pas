{ The tools of an app: what they are, and one use of them. This unit needs no window and no
  web server, so an app with windows and one with Paravel can share what uses only this.

  TMcpToolBuilder describes them for "tools/list", in short.

  Each parameter is "name|type|description", with a ! after the type when it must be there. A
  type is one of JSON (string, integer, number, boolean, array, object), "strings", "numbers",
  some words with a slash between them of which one has to be chosen, a schema that begins
  with a brace, or one that the function of the app knows. }
unit ArtiMcp.Tools;

{$mode delphi}{$H+}

interface

uses
  SysUtils, fpjson, jsonparser;

type
  { It only looks, it changes something, or it can lose something for good. AI programs ask
    the user more often about the latter. }
  TMcpToolKind = (tkLooks, tkChanges, tkLoses);
  { The schema of a type of the app, or nil }
  TMcpTypeFunction = function(const Kind: string): TJSONObject;

  TMcpToolBuilder = record
  private
    FTools: TJSONArray;
    FTypes: TMcpTypeFunction;
  public
    { Tools gets what is added. }
    constructor Create(Tools: TJSONArray; Types: TMcpTypeFunction = nil);
    function TypeSchema(const Kind: string): TJSONObject;
    function ObjectSchema(const Parameters: array of string): TJSONObject;
    procedure Add(Kind: TMcpToolKind; const Name, Description: string;
      const Parameters: array of string);
    { With a list of objects as the only parameter }
    procedure AddList(Kind: TMcpToolKind; const Name, Description, Field, About: string;
      const Parameters: array of string);
  end;

  { The use of a tool. See ArtiMcp.Server for an app with windows and ArtiMcp.Paravel for the
    web. }
  TMcpCall = class
  private
    FTool: string;
    FInput: TJSONObject;
    FDone, FLater: Boolean;
    procedure Finish(const Text, Image: string; IsError: Boolean);
  protected
    { Hands the first answer on }
    procedure Send(const Text, Image: string; IsError: Boolean); virtual; abstract;
    function GetCanceled: Boolean; virtual;
    function GetData: TObject; virtual; abstract;
    procedure SetData(Value: TObject); virtual; abstract;
    procedure SetLater(Value: Boolean); virtual;
  public
    { The call frees AInput. }
    constructor Create(const ATool: string; AInput: TJSONObject);
    destructor Destroy; override;
    { The answer for the AI. Only the first one counts. }
    procedure Answer(const Text: string);
    { With a picture: a PNG file in Base64 }
    procedure AnswerPicture(const Text, Image: string);
    { What went wrong, and what the AI can do about it }
    procedure Fail(const Text: string);
    property Tool: string read FTool;
    { The arguments, which come from the model. Nobody has checked them. }
    property Input: TJSONObject read FInput;
    { Whether there is an answer }
    property Done: Boolean read FDone;
    { For something that takes long: set this, and call Answer or Fail afterwards from the main
      thread. The call stays valid until then, or until the server is freed. Other calls go on
      meanwhile. Only an app with windows can do this. }
    property Later: Boolean read FLater write SetLater;
    { Nobody waits for the answer any more. After Later it has to be called nevertheless. }
    property Canceled: Boolean read GetCanceled;
    { Something that the app wants to remember about this AI program. It is freed with the
      connection. The web has no connections, so there it lasts for one call. }
    property Data: TObject read GetData write SetData;
  end;

implementation

{ TMcpCall }

constructor TMcpCall.Create(const ATool: string; AInput: TJSONObject);
begin
  inherited Create;
  FTool := ATool;
  FInput := AInput;
end;

destructor TMcpCall.Destroy;
begin
  FInput.Free;
  inherited Destroy;
end;

function TMcpCall.GetCanceled: Boolean;
begin
  Result := False;
end;

procedure TMcpCall.SetLater(Value: Boolean);
begin
  FLater := Value;
end;

procedure TMcpCall.Finish(const Text, Image: string; IsError: Boolean);
begin
  if FDone then Exit;
  FDone := True;
  Send(Text, Image, IsError);
end;

procedure TMcpCall.Answer(const Text: string);
begin
  Finish(Text, '', False);
end;

procedure TMcpCall.AnswerPicture(const Text, Image: string);
begin
  Finish(Text, Image, False);
end;

procedure TMcpCall.Fail(const Text: string);
begin
  Finish(Text, '', True);
end;

{ TMcpToolBuilder }

constructor TMcpToolBuilder.Create(Tools: TJSONArray; Types: TMcpTypeFunction);
begin
  FTools := Tools;
  FTypes := Types;
end;

function TMcpToolBuilder.TypeSchema(const Kind: string): TJSONObject;
var
  Words: TJSONArray;
  Word: string;
begin
  Result := nil;
  if Assigned(FTypes) then
    Result := FTypes(Kind);
  if Result <> nil then Exit;
  if Copy(Kind, 1, 1) = '{' then
    Result := GetJSON(Kind, True) as TJSONObject
  else if (Kind = 'strings') or (Kind = 'numbers') then
    Result := TJSONObject.Create(['type', 'array', 'items',
      TJSONObject.Create(['type', Copy(Kind, 1, Length(Kind) - 1)])])
  else if Pos('/', Kind) > 0 then
  begin
    Words := TJSONArray.Create;
    for Word in Kind.Split(['/']) do
      Words.Add(Word);
    Result := TJSONObject.Create(['type', 'string', 'enum', Words]);
  end
  else
    Result := TJSONObject.Create(['type', Kind]);
end;

function TMcpToolBuilder.ObjectSchema(const Parameters: array of string): TJSONObject;
var
  Properties, Item: TJSONObject;
  Required: TJSONArray;
  Parts: TArray<string>;
  I: Integer;
begin
  Properties := TJSONObject.Create;
  Required := TJSONArray.Create;
  for I := 0 to High(Parameters) do
  begin
    Parts := Parameters[I].Split(['|'], 3);
    if Length(Parts) <> 3 then
      raise Exception.CreateFmt('A parameter has to be "name|type|description": %s',
        [Parameters[I]]);
    if Parts[1].EndsWith('!') then
    begin
      SetLength(Parts[1], Length(Parts[1]) - 1);
      Required.Add(Parts[0]);
    end;
    Item := TypeSchema(Parts[1]);
    Item.Add('description', Parts[2]);
    Properties.Add(Parts[0], Item);
  end;
  Result := TJSONObject.Create(['type', 'object', 'properties', Properties]);
  if Required.Count > 0 then
    Result.Add('required', Required)
  else
    Required.Free;
end;

procedure TMcpToolBuilder.Add(Kind: TMcpToolKind; const Name, Description: string;
  const Parameters: array of string);
begin
  FTools.Add(TJSONObject.Create(['name', Name, 'description', Description, 'inputSchema',
    ObjectSchema(Parameters), 'annotations', TJSONObject.Create(['readOnlyHint',
    Kind = tkLooks, 'destructiveHint', Kind = tkLoses, 'openWorldHint', False])]));
end;

procedure TMcpToolBuilder.AddList(Kind: TMcpToolKind; const Name, Description, Field,
  About: string; const Parameters: array of string);
var
  Schema: TJSONObject;
begin
  Add(Kind, Name, Description, [Field + '|array!|' + About]);
  Schema := FTools.Objects[FTools.Count - 1].Objects['inputSchema'].Objects['properties'];
  Schema.Objects[Field].Add('items', ObjectSchema(Parameters));
end;

end.
