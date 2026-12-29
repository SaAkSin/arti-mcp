{ Tests of the tools in a web app with Paravel. See run.sh. }
program ParavelTests;

{$mode delphi}{$H+}

uses
  {$ifdef UNIX}cthreads,{$endif}
  SysUtils, fpjson, Paravel.Support, Paravel.Http, Paravel.Routing, Paravel.Server,
  Paravel.Application, Paravel.Mcp, ArtiMcp.Tools, ArtiMcp.Paravel;

type
  TOrderServer = class(TSharedMcpServer)
  protected
    function Name: string; override;
    function ToolList: TJSONArray; override;
    procedure Use(Call: ArtiMcp.Tools.TMcpCall); override;
  end;

  TNoted = class
    destructor Destroy; override;
  end;

const
  Modern = '"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28",' +
    '"io.modelcontextprotocol/clientCapabilities":{}}';

var
  Failures, Checks, Freed: Integer;

procedure CheckHas(const Part, Text, What: string);
begin
  Inc(Checks);
  if Pos(Part, Text) > 0 then Exit;
  Inc(Failures);
  WriteLn(Format('FAILED %s: "%s" is not in "%s"', [What, Part, Text]));
end;

procedure CheckHasNot(const Part, Text, What: string);
begin
  Inc(Checks);
  if Pos(Part, Text) = 0 then Exit;
  Inc(Failures);
  WriteLn(Format('FAILED %s: "%s" is in "%s"', [What, Part, Text]));
end;

destructor TNoted.Destroy;
begin
  Inc(Freed);
  inherited Destroy;
end;

{ Neither of these two needs Paravel. An app with windows can use them, too. }
function OrderTools: TJSONArray;
var
  Builder: TMcpToolBuilder;
begin
  Result := TJSONArray.Create;
  Builder := TMcpToolBuilder.Create(Result);
  Builder.Add(tkLooks, 'find_order', '주문을 <찾습니다>.', ['number|integer!|주문 번호',
    'language|ko/en|답할 언어']);
  Builder.Add(tkLoses, 'delete_order', 'Deletes.', []);
  Builder.Add(tkLooks, 'picture', 'A picture.', []);
  Builder.Add(tkLooks, 'crash', 'Fails.', []);
  Builder.Add(tkLooks, 'later', 'Too long.', []);
  Builder.Add(tkLooks, 'forgotten', 'No code.', []);
end;

procedure UseOrderTool(Call: ArtiMcp.Tools.TMcpCall);
begin
  if Call.Tool = 'find_order' then
  begin
    Call.Data := TNoted.Create;
    Call.Answer(Format('주문 %d "é" <%s>', [Call.Input.Get('number', 0),
      Call.Input.Get('language', 'ko')]));
    Call.Answer('again');
  end
  else if Call.Tool = 'delete_order' then
    Call.Fail('그런 주문이 없습니다.')
  else if Call.Tool = 'picture' then
    Call.AnswerPicture('Here', 'iVBORw0KGgo=')
  else if Call.Tool = 'crash' then
    raise Exception.Create('secret password')
  else if Call.Tool = 'later' then
    Call.Later := True;
end;

function TOrderServer.Name: string;
begin
  Result := 'order-desk';
end;

function TOrderServer.ToolList: TJSONArray;
begin
  Result := OrderTools;
end;

procedure TOrderServer.Use(Call: ArtiMcp.Tools.TMcpCall);
begin
  UseOrderTool(Call);
end;

function Refuse(Request: TRequest; const Next: TNext): TResponse;
begin
  Result := HtmlText('', 401);
end;

procedure Routes;
begin
  Mcp.Web('/mcp', TOrderServer);
  Mcp.Web('/closed', TOrderServer).Middleware(['refuse']);
end;

function Ask(const Method, Params: string; const Path: string = '/mcp'; Status: Integer = 200): string;
var
  Scope: TScope;
  Reply: TServerReply;
begin
  Scope := TScope.Create;
  try
    Reply := Application.Handle('POST', Path, '{"jsonrpc":"2.0","id":1,"method":"' + Method +
      '","params":{' + Params + '}}', 'application/json', '', '');
    Result := Reply.Body;
    Inc(Checks);
    if Reply.Status <> Status then
    begin
      Inc(Failures);
      WriteLn('FAILED status of ', Method, ': ', Reply.Status, ' ', Result);
    end;
  finally
    Scope.Free;
  end;
end;

function Use(const Tool: string; const Input: string = ''): string;
begin
  Result := Ask('tools/call', '"name":"' + Tool + '","arguments":{' + Input + '}');
end;

var
  Text: string;
begin
  RegisterMiddleware('refuse', Refuse);
  RegisterRoutes(Routes);
  Text := Ask('initialize', '"protocolVersion":"2025-11-25","capabilities":{}');
  CheckHas('"name":"order-desk"', Text, 'Name');
  Text := Ask('tools/list', '');
  CheckHas('"description":"주문을 <찾습니다>."', Text, 'Description');
  CheckHas('"number":{"type":"integer","description":"주문 번호"}', Text, 'Schema');
  CheckHas('"required":["number"]', Text, 'Required');
  CheckHas('"enum":["ko","en"]', Text, 'Words');
  CheckHas('"destructiveHint":true', Text, 'Hints');
  CheckHas('"name":"forgotten"', Text, 'All tools');
  Text := Use('find_order', '"number":7,"language":"en"');
  CheckHas('주문 7 \"é\" <en>', Text, 'Answer');
  CheckHasNot('again', Text, 'Only one');
  CheckHas('"isError":false', Text, 'It works');
  Inc(Checks);
  if Freed <> 1 then
  begin
    Inc(Failures);
    WriteLn('FAILED Data is not freed');
  end;
  CheckHas('그런 주문이 없습니다.', Use('delete_order'), 'What Fail says');
  CheckHas('"isError":true', Use('delete_order'), 'It is an error');
  Text := Use('picture');
  CheckHas('"data":"iVBORw0KGgo=","mimeType":"image/png"', Text, 'Picture');
  CheckHas('"text":"Here"', Text, 'and text');
  Text := Use('crash');
  CheckHas('"isError":true', Text, 'An exception');
  CheckHasNot('secret', Text, 'Its text stays here');
  CheckHas('"isError":true', Use('later'), 'Later');
  CheckHas('There is no code', Use('forgotten'), 'No code');
  Ask('tools/list', '', '/closed', 401);
  { The local server of Paravel answers in the same way. }
  with TScope.Create do
  try
    CheckHas('resultType', Mcp.Answer(TOrderServer,
      '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{' + Modern + '}}'), 'mcp:start');
  finally
    Free;
  end;
  WriteLn(Format('Paravel tests: %d checks, %d failures', [Checks, Failures]));
  if Failures > 0 then Halt(1);
end.
