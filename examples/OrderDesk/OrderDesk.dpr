{ An app with a window that AI programs can use. OrderWeb.dpr has the same tools on the web. }
program OrderDesk;

uses
  { It has to come before all units with controls. }
  OrderMcp in 'OrderMcp.pas',
  Vcl.Forms,
  OrderTools in 'OrderTools.pas',
  MainForm in 'MainForm.pas' {OrderForm};

begin
  Application.Initialize;
  Application.CreateForm(TOrderForm, OrderForm);
  Application.Run;
end.
