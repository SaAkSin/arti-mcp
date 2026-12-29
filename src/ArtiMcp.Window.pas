{ The window with which the user lets AI programs use the app, and that has what to run or to
  write to make an AI program find it. }
unit ArtiMcp.Window;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, System.UITypes, fpjson, Vcl.Controls, Vcl.Forms, Vcl.StdCtrls, Vcl.Clipbrd,
  ArtiMcp.App, ArtiMcp.Server;

type
  TMcpLanguage = (mlKorean, mlEnglish);
  { Which shell the commands are for }
  TMcpShell = (msUnix, msWindows);

  TMcpWindow = class(TForm)
  private
    FServer: TMcpServer;
    FLanguage: TMcpLanguage;
    FOldChange: TNotifyEvent;
    FAllow: TCheckBox;
    FClients: TComboBox;
    FCopy: TButton;
    FMemo: TMemo;
    FState: TLabel;
    procedure AllowClick(Sender: TObject);
    procedure ClientChange(Sender: TObject);
    procedure CopyClick(Sender: TObject);
    procedure ServerChange(Sender: TObject);
    procedure ShowState;
  public
    constructor CreateFor(Server: TMcpServer; const About: string; Language: TMcpLanguage);
    destructor Destroy; override;
    property Allow: TCheckBox read FAllow;
    property Clients: TComboBox read FClients;
    property CopyButton: TButton read FCopy;
    { What the user has to run or to write for the AI program }
    property Memo: TMemo read FMemo;
    property State: TLabel read FState;
  end;

const
  {$ifdef WINDOWS}
  ThisShell = msWindows;
  {$else}
  ThisShell = msUnix;
  {$endif}

{ About tells the user what AI programs can do with the app, in one or two sentences. }
procedure ShowMcpWindow(Server: TMcpServer; const About: string;
  Language: TMcpLanguage = mlKorean);
{ What lets an AI program find the app, whose program is Executable }
function ClientSetup(Client: Integer; const Executable: string;
  Shell: TMcpShell = ThisShell): string;

implementation

type
  TTextId = (tiCaption, tiAllow, tiSafe, tiOnce, tiOthers, tiCopy, tiClose, tiOff, tiTaken,
    tiNobody, tiConnected);

const
  Texts: array[TMcpLanguage, TTextId] of string = (
    ('AI 연결(MCP)', '이 컴퓨터의 AI 프로그램이 %s 쓰게 하기',
     '다른 컴퓨터에서는 연결할 수 없습니다.',
     'AI 프로그램마다 한 번만 등록합니다. 명령은 터미널에 붙여 넣습니다.',
     'Claude Desktop, Cursor 등 (JSON)', '복사', '닫기', '꺼져 있습니다.',
     '먼저 열린 다른 %s AI와 연결되어 있습니다.', '켜져 있습니다. 연결된 AI 프로그램은 없습니다.',
     '켜져 있습니다. 연결된 AI 프로그램: %d개'),
    ('AI (MCP)', 'Let AI programs on this computer use %s',
     'Nothing is reachable from other computers.',
     'Do this once for each AI program. The commands are for the terminal.',
     'Claude Desktop, Cursor and others (JSON)', 'Copy', 'Close', 'It is off.',
     'Another %s that is open is used at the moment.', 'It is on. No AI program is connected.',
     'It is on. Connected AI programs: %d'));

{ Name with the particle that fits its last letter. Both when that cannot be told }
function WithParticle(const Name, AfterConsonant, AfterVowel: string): string;
var
  S: UnicodeString;
  Code: Integer;
begin
  S := UTF8Decode(Name);
  Code := 0;
  if S <> '' then
    Code := Ord(S[Length(S)]);
  if (Code < $AC00) or (Code > $D7A3) then
    Result := Name + AfterConsonant + '(' + AfterVowel + ')'
  else if (Code - $AC00) mod 28 > 0 then
    Result := Name + AfterConsonant
  else
    Result := Name + AfterVowel;
end;

{ For the shell }
function Quoted(const S: string; Shell: TMcpShell): string;
begin
  if Shell = msWindows then
    { The command prompt and PowerShell both take this. A path has no such quotes. }
    Result := '"' + S + '"'
  else
    Result := '''' + StringReplace(S, '''', '''\''''', [rfReplaceAll]) + '''';
end;

function ClientSetup(Client: Integer; const Executable: string; Shell: TMcpShell): string;
var
  Name, Path, Rest: string;
begin
  Name := McpApp.Name;
  Path := Quoted(Executable, Shell);
  Rest := '--';
  { PowerShell would keep it for itself without the quotes. }
  if Shell = msWindows then
    Rest := '"--"';
  case Client of
    0: Result := Format('claude mcp add --scope user %s %s %s %s', [Name, Rest, Path, McpParam]);
    1: Result := Format('codex mcp add %s %s %s %s', [Name, Rest, Path, McpParam]);
    2: Result := Format('gemini mcp add --scope user %s %s %s %s', [Name, Path, Rest, McpParam]);
  else
    Result := '{'#10'  "mcpServers": {'#10'    "' + Name + '": {'#10'      "command": "' +
      StringToJSONString(Executable, False) + '",'#10'      "args": ["' + McpParam +
      '"]'#10'    }'#10'  }'#10'}';
  end;
end;

procedure ShowMcpWindow(Server: TMcpServer; const About: string; Language: TMcpLanguage);
var
  Window: TMcpWindow;
begin
  Window := TMcpWindow.CreateFor(Server, About, Language);
  try
    Window.ShowModal;
  finally
    Window.Free;
  end;
end;

constructor TMcpWindow.CreateFor(Server: TMcpServer; const About: string;
  Language: TMcpLanguage);
var
  Button: TButton;
  Safety: TLabel;
  Name: string;
  { How much more than two lines the text about the app needs }
  More: Integer;

  function NewLabel(Y, Height: Integer; const Text: string): TLabel;
  begin
    Result := TLabel.Create(Self);
    Result.Parent := Self;
    Result.AutoSize := False;
    Result.WordWrap := True;
    Result.SetBounds(20, Y, 480, Height);
    Result.Caption := Text;
  end;

begin
  inherited CreateNew(nil);
  FServer := Server;
  FLanguage := Language;
  FOldChange := Server.OnChange;
  Server.OnChange := ServerChange;
  Name := McpApp.Title;
  if Language = mlKorean then
    Name := WithParticle(Name, '을', '를');
  Caption := Texts[Language, tiCaption];
  BorderStyle := bsDialog;
  Position := poScreenCenter;
  ClientWidth := 520;
  FAllow := TCheckBox.Create(Self);
  FAllow.Parent := Self;
  FAllow.SetBounds(20, 18, 480, 22);
  FAllow.Caption := Format(Texts[Language, tiAllow], [Name]);
  FAllow.Checked := Server.Enabled;
  FAllow.OnClick := AllowClick;
  Safety := NewLabel(48, 36, Trim(About + ' ' + Texts[Language, tiSafe]));
  Safety.AutoSize := True;
  More := 0;
  if Safety.Height > 36 then
    More := Safety.Height - 36;
  ClientHeight := 372 + More;
  FState := NewLabel(92 + More, 18, '');
  NewLabel(124 + More, 18, Texts[Language, tiOnce]);
  FClients := TComboBox.Create(Self);
  FClients.Parent := Self;
  FClients.Style := csDropDownList;
  FClients.SetBounds(20, 150 + More, 384, 26);
  FClients.Items.Add('Claude Code');
  if Language = mlKorean then
    FClients.Items.Add('Codex와 ChatGPT')
  else
    FClients.Items.Add('Codex and ChatGPT');
  FClients.Items.Add('Gemini CLI');
  FClients.Items.Add(Texts[Language, tiOthers]);
  FClients.ItemIndex := 0;
  FClients.OnChange := ClientChange;
  FCopy := TButton.Create(Self);
  FCopy.Parent := Self;
  FCopy.SetBounds(416, 150 + More, 84, 26);
  FCopy.Caption := Texts[Language, tiCopy];
  FCopy.OnClick := CopyClick;
  FMemo := TMemo.Create(Self);
  FMemo.Parent := Self;
  FMemo.ReadOnly := True;
  FMemo.ScrollBars := ssVertical;
  {$ifdef WINDOWS}
  FMemo.Font.Name := 'Consolas';
  {$else}
  FMemo.Font.Name := 'Menlo';
  {$endif}
  FMemo.SetBounds(20, 186 + More, 480, 132);
  Button := TButton.Create(Self);
  Button.Parent := Self;
  Button.SetBounds(416, 330 + More, 84, 26);
  Button.Caption := Texts[Language, tiClose];
  Button.Default := True;
  Button.Cancel := True;
  Button.ModalResult := mrOk;
  ClientChange(nil);
  ShowState;
end;

destructor TMcpWindow.Destroy;
begin
  if FServer <> nil then
    FServer.OnChange := FOldChange;
  inherited Destroy;
end;

procedure TMcpWindow.ServerChange(Sender: TObject);
begin
  ShowState;
  if Assigned(FOldChange) then
    FOldChange(Sender);
end;

procedure TMcpWindow.ShowState;
var
  Name: string;
begin
  if not FServer.Enabled then
    FState.Caption := Texts[FLanguage, tiOff]
  else if not FServer.Listening then
  begin
    Name := McpApp.Title;
    if FLanguage = mlKorean then
      Name := WithParticle(Name, '이', '가');
    FState.Caption := Format(Texts[FLanguage, tiTaken], [Name]);
  end
  else if FServer.Count = 0 then
    FState.Caption := Texts[FLanguage, tiNobody]
  else
    FState.Caption := Format(Texts[FLanguage, tiConnected], [FServer.Count]);
end;

procedure TMcpWindow.AllowClick(Sender: TObject);
begin
  FServer.Enabled := FAllow.Checked;
  ShowState;
end;

procedure TMcpWindow.ClientChange(Sender: TObject);
begin
  FMemo.Text := ClientSetup(FClients.ItemIndex, AppExecutable);
end;

procedure TMcpWindow.CopyClick(Sender: TObject);
begin
  Clipboard.AsText := FMemo.Text;
end;

end.
