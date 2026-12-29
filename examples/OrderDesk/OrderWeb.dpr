{ The same tools as in OrderDesk.dpr, in a web app with Paravel: POST /mcp.

  Everybody who can reach the address can use them. A real app keeps others out:
    Mcp.Web('/mcp', TOrderServer).Middleware(['auth.token']); }
program OrderWeb;

{$mode delphi}{$H+}

uses
  {$ifdef UNIX}cthreads,{$endif}
  fpjson, Paravel.Application, Paravel.Mcp, ArtiMcp.Paravel, OrderTools in 'OrderTools.pas';

type
  TOrderServer = class(TSharedMcpServer)
  protected
    function Name: string; override;
    function ToolList: TJSONArray; override;
    procedure Use(Call: ArtiMcp.Paravel.TMcpCall); override;
  end;

function TOrderServer.Name: string;
begin
  Result := 'order-desk';
end;

function TOrderServer.ToolList: TJSONArray;
begin
  Result := OrderToolList;
end;

procedure TOrderServer.Use(Call: ArtiMcp.Paravel.TMcpCall);
begin
  UseOrderTool(Call);
end;

procedure Routes;
begin
  Mcp.Web('/mcp', TOrderServer);
  Mcp.Local('orders', TOrderServer);
end;

begin
  RegisterRoutes(Routes);
  Application.Run;
end.
