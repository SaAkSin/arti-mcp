{ The app of the tests. This unit comes first in the program, as in every app. }
unit DemoTools;

{$mode delphi}{$H+}

interface

uses
  SysUtils, fpjson, ArtiMcp.App, ArtiMcp.Tools, ArtiMcp.Bridge;

implementation

function Types(const Kind: string): TJSONObject;
begin
  Result := nil;
  if Kind = 'day' then
    Result := TJSONObject.Create(['type', 'string', 'format', 'date']);
end;

function Tools: TJSONArray;
var
  Builder: TMcpToolBuilder;
begin
  Result := TJSONArray.Create;
  Builder := TMcpToolBuilder.Create(Result, Types);
  Builder.Add(tkLooks, 'echo', 'Returns the text.', ['text|string!|The text']);
  Builder.Add(tkLooks, 'picture', 'Returns a picture.', ['size|integer|Letters']);
  Builder.Add(tkLoses, 'raise', 'Fails.', ['when|day|A day', 'how|loud/quiet|How']);
  Builder.Add(tkChanges, 'later', 'Takes its time.', []);
  Builder.Add(tkChanges, 'off', 'Turns the server off.', []);
  Builder.Add(tkLooks, 'remember', 'Counts the calls of this program.', []);
  Builder.Add(tkLooks, 'forgotten', 'Has no code.', []);
  Builder.AddList(tkChanges, 'add_orders', 'Adds orders.', 'orders', 'The orders',
    ['customer|string!|Who', 'amounts|numbers|How much']);
end;

var
  App: TMcpApp;

initialization
  App := McpAppInfo('order-desk', '주문 관리', '1.2', Tools);
  App.EnglishTitle := 'Order Desk';
  App.Instructions := 'Begin with echo.';
  App.SwitchPlace := 'menu Tools > AI';
  App.SettingsFile := GetEnvironmentVariable('MCP_TEST_DIR') + PathDelim + 'settings.ini';
  StartMcp(App);
end.
