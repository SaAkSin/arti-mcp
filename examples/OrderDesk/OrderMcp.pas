{ Comes first in OrderDesk.dpr. When an AI program starts the app, the process stays in
  StartMcp and never gets a window. }
unit OrderMcp;

{$mode delphi}{$H+}

interface

implementation

uses
  ArtiMcp.App, ArtiMcp.Bridge, OrderTools;

var
  App: TMcpApp;

initialization
  App := McpAppInfo('order-desk', '주문 관리', '1.0', OrderToolList);
  App.EnglishTitle := 'Order Desk';
  App.Instructions := '가게의 주문을 관리합니다. list_orders부터 부르세요.';
  App.SwitchPlace := 'button AI 연결';
  StartMcp(App);
end.
