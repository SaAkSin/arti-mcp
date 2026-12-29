unit MainForm;

interface

uses
  SysUtils, Classes, Vcl.Controls, Vcl.Forms, Vcl.StdCtrls, ArtiMcp.Server, ArtiMcp.Window;

type
  TOrderForm = class(TForm)
    OrderList: TListBox;
    AiButton: TButton;
    McpServer1: TMcpServer;
    procedure AiButtonClick(Sender: TObject);
    procedure McpServer1Tool(Sender: TObject; Call: TMcpCall);
  end;

var
  OrderForm: TOrderForm;

implementation

uses
  OrderTools;

{$R *.dfm}

procedure TOrderForm.AiButtonClick(Sender: TObject);
begin
  ShowMcpWindow(McpServer1, 'AI가 주문을 보고, 더하고, 지웁니다.');
end;

procedure TOrderForm.McpServer1Tool(Sender: TObject; Call: TMcpCall);
begin
  UseOrderTool(Call);
  OrderList.Items := Orders;
end;

end.
