object OrderForm: TOrderForm
  Left = 0
  Top = 0
  Caption = 'Order Desk'
  ClientHeight = 300
  ClientWidth = 420
  Position = poScreenCenter
  TextHeight = 15
  object OrderList: TListBox
    Left = 16
    Top = 16
    Width = 388
    Height = 224
    ItemHeight = 15
    TabOrder = 0
  end
  object AiButton: TButton
    Left = 284
    Top = 256
    Width = 120
    Height = 28
    Caption = 'AI '#50672#44208'...'
    TabOrder = 1
    OnClick = AiButtonClick
  end
  object McpServer1: TMcpServer
    OnTool = McpServer1Tool
    Left = 32
    Top = 32
  end
end
