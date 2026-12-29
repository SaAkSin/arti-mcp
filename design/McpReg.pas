{ Puts the component on the palette of the IDE. Programs do not use this unit. }
unit McpReg;

interface

procedure Register;

implementation

{$R McpReg.dcr}

uses
  Classes, ArtiMcp.Server;

procedure Register;
begin
  RegisterComponents('AI', [TMcpServer]);
end;

end.
