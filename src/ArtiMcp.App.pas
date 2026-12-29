{ What this package has to know about the app that it makes a server of the Model Context
  Protocol (MCP), and the setting with which the user lets AI programs in.

  Nothing here, in ArtiMcp.Channel, ArtiMcp.Protocol, ArtiMcp.Bridge and ArtiMcp.Tools needs a window, because
  the process that an AI program starts must not have one. }
unit ArtiMcp.App;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, IniFiles, fpjson;

const
  { With this the app is started by an AI program }
  McpParam = '--mcp';

type
  { The tools of the app in the form of "tools/list", see ArtiMcp.Tools. The caller frees them. It
    is also called while the app is closed, in a process without a window. }
  TMcpToolList = function: TJSONArray;
  { Writes Enabled of the section Mcp into SettingsFile, at once }
  TMcpSaveSwitch = procedure(Allowed: Boolean);

  TMcpApp = record
    { How AI programs call it: letters, digits and hyphens, such as order-desk }
    Name: string;
    { For the user, and as the texts for the AI have it }
    Title, EnglishTitle: string;
    Version: string;
    { What the AI is told first: what the app is, and with which tool to begin }
    Instructions: string;
    { Where the user finds the switch, for the AI, such as: menu Tools > AI (MCP) }
    SwitchPlace: string;
    { The tool that starts the app. The package adds it to the others. }
    OpenTool: string;
    { The .ini file with the setting. The socket is in the same directory. }
    SettingsFile: string;
    { For an app that keeps this file in memory and would write over the setting. Without it
      the package writes the file itself. }
    SaveSwitch: TMcpSaveSwitch;
    { The program that AI programs start. Without it, the one that is running. An app that
      starts another copy of itself names the one that stays in its place. }
    Executable: string;
    { How long the app may take to start, in milliseconds }
    StartTime: Integer;
    Tools: TMcpToolList;
  end;

{ An app with the usual values for everything else }
function McpAppInfo(const Name, Title, Version: string; Tools: TMcpToolList): TMcpApp;
{ The one that was given to StartMcp }
function McpApp: TMcpApp;
function HasMcpApp: Boolean;
{ StartMcp of ArtiMcp.Bridge calls it. }
procedure SetMcpApp(const App: TMcpApp);

{ The directory for the settings of an app with this name }
function McpSettingsDirectory(const Name: string): string;
{ The program as an AI program has to start it }
function AppExecutable: string;
{ Whether the user lets AI programs in. It is off at first. }
function McpAllowed: Boolean;
procedure AllowMcp(Value: Boolean);

implementation

var
  Current: TMcpApp;

function McpSettingsDirectory(const Name: string): string;
begin
  {$if defined(DARWIN)}
  Result := GetEnvironmentVariable('HOME') + '/Library/Application Support/' + Name + '/';
  {$elseif defined(WINDOWS)}
  { As Unicode, because the name of the user can have any letters }
  Result := UTF8Encode(GetEnvironmentVariable(UnicodeString('APPDATA'))) + '\' + Name + '\';
  {$else}
  Result := GetEnvironmentVariable('XDG_CONFIG_HOME');
  if Result = '' then
    Result := GetEnvironmentVariable('HOME') + '/.config';
  Result := Result + '/' + Name + '/';
  {$endif}
end;

function McpAppInfo(const Name, Title, Version: string; Tools: TMcpToolList): TMcpApp;
begin
  Result := Default(TMcpApp);
  Result.Name := Name;
  Result.Title := Title;
  Result.EnglishTitle := Title;
  Result.Version := Version;
  Result.OpenTool := 'open_app';
  Result.SettingsFile := McpSettingsDirectory(Name) + 'mcp.ini';
  Result.StartTime := 30000;
  Result.Tools := Tools;
end;

function HasMcpApp: Boolean;
begin
  Result := Current.Name <> '';
end;

function McpApp: TMcpApp;
begin
  if not HasMcpApp then
    raise Exception.Create('StartMcp was not called. Call it in the initialization of a unit ' +
      'that comes first in the program.');
  Result := Current;
end;

procedure SetMcpApp(const App: TMcpApp);
var
  C: Char;
begin
  if App.Name = '' then
    raise Exception.Create('An app for MCP needs a name.');
  { It becomes a part of commands and of the name of a pipe. }
  for C in App.Name do
    if not (C in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_']) then
      raise Exception.CreateFmt('"%s" is no name for MCP. It can have letters, digits and hyphens.',
        [App.Name]);
  Current := App;
end;

function AppExecutable: string;
begin
  Result := Current.Executable;
  if Result = '' then
    Result := ExpandFileName(ParamStr(0));
end;

{ It is read again each time, as the other process may have changed it. }
function McpAllowed: Boolean;
var
  Ini: TIniFile;
begin
  Result := False;
  if not FileExists(McpApp.SettingsFile) then Exit;
  try
    Ini := TIniFile.Create(McpApp.SettingsFile);
    try
      Result := Ini.ReadBool('Mcp', 'Enabled', False);
    finally
      Ini.Free;
    end;
  except
    on EStreamError do ;
  end;
end;

procedure AllowMcp(Value: Boolean);
var
  Ini: TIniFile;
begin
  if Assigned(McpApp.SaveSwitch) then
  begin
    McpApp.SaveSwitch(Value);
    Exit;
  end;
  ForceDirectories(ExtractFilePath(McpApp.SettingsFile));
  Ini := TIniFile.Create(McpApp.SettingsFile);
  try
    Ini.WriteBool('Mcp', 'Enabled', Value);
  finally
    Ini.Free;
  end;
end;

end.
