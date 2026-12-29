# 아띠 MCP
> 앱을 Claude, Codex, Gemini 같은 AI 프로그램이 쓸 수 있게 하는 아띠 스튜디오 컴포넌트

폼에 `TMcpServer`를 놓고 도구를 적으면, 같은 컴퓨터의 AI 프로그램이 열려 있는 앱의 기능을 부릅니다. 규약은 MCP(Model Context Protocol)입니다. macOS, 리눅스, 윈도우에서 같은 코드로 동작합니다.

도구를 [Paravel](https://github.com/SaAkSin/Paravel) 웹 앱에서도 그대로 쓸 수 있습니다. [아띠 스케치](https://github.com/SaAkSin/arti-sketch)가 이 패키지를 쓰는 앱입니다.

## 설치

아띠 스튜디오의 **Component > Install Packages...**에서 `saaksin/arti-mcp`를 설치합니다. 팔레트의 **AI** 쪽에 `TMcpServer`가 생깁니다. 폼에 놓지 않고 코드에서만 쓰려면 프로젝트에 더합니다.

```sh
arti add saaksin/arti-mcp
```

## 앱에서 쓰기

`examples/OrderDesk`에 전체 코드가 있습니다. 할 일은 세 가지입니다.

### 1. 도구 적기

```pascal
uses
  fpjson, ArtiMcp.Tools;

function OrderToolList: TJSONArray;
var
  Tools: TMcpToolBuilder;
begin
  Result := TJSONArray.Create;
  Tools := TMcpToolBuilder.Create(Result);
  Tools.Add(tkLooks, 'list_orders', '모든 주문을 보여 줍니다.', []);
  Tools.Add(tkChanges, 'add_order', '주문을 더합니다.',
    ['customer|string!|손님의 이름', 'count|integer|개수. 없으면 1', 'size|small/large|크기']);
end;
```

- 값은 `이름|종류|설명`으로 적습니다. 종류 뒤의 `!`는 꼭 있어야 한다는 뜻입니다.
- 종류는 `string`, `integer`, `number`, `boolean`, `strings`, `numbers`, `small/large`처럼 고를 말, `{`로 시작하는 JSON Schema입니다. `TMcpToolBuilder.Create`의 두 번째 값으로 앱만의 종류를 더합니다.
- `tkLooks`는 보기만 하는 도구, `tkChanges`는 바꾸는 도구, `tkLoses`는 되돌릴 수 없는 도구입니다. AI 프로그램이 사용자에게 물을지 정할 때 봅니다.
- 이 함수는 앱이 닫혀 있을 때도 창 없는 프로세스에서 불립니다. 폼이나 열린 문서를 쓰지 마세요.

### 2. 프로그램의 첫 유닛에서 시작하기

```pascal
unit OrderMcp;

interface

implementation

uses
  ArtiMcp.Bridge, OrderTools;

initialization
  StartMcp('order-desk', '주문 관리', '1.0', OrderToolList);
end.
```

이 유닛을 `.dpr`의 `uses`에서 **맨 앞**에 둡니다. AI 프로그램은 앱을 `--mcp`로 한 번 더 실행하는데, 그 프로세스는 `StartMcp`에서 끝나고 창을 만들지 않습니다. 폼을 쓰는 유닛이 앞에 있으면 macOS의 Dock에 아이콘이 하나 더 생깁니다.

설정 파일의 위치, AI에게 줄 안내, 영어 이름은 `McpAppInfo`로 만든 `TMcpApp`의 값을 고쳐서 넘깁니다.

- `SettingsFile`을 앱의 설정 파일로 하면 `[Mcp]`의 `Enabled`에 켜고 끈 것을 적습니다. 앱이 그 파일을 메모리에 두고 나중에 한꺼번에 쓴다면 `SaveSwitch`에서 직접 적으세요. 그러지 않으면 앱이 패키지가 적은 값을 덮어씁니다.
- 앱이 자기를 고친 다른 프로그램으로 바꾸어 실행한다면, `Executable`에 AI 프로그램이 실행할 원래 프로그램의 경로를 적습니다.

### 3. 폼에서 하기

```pascal
procedure TOrderForm.McpServer1Tool(Sender: TObject; Call: TMcpCall);
begin
  if Call.Tool = 'add_order' then
  begin
    AddOrder(Call.Input.Get('customer', ''), Call.Input.Get('count', 1));
    Call.Answer('더했습니다.');
  end;
end;

procedure TOrderForm.AiButtonClick(Sender: TObject);
begin
  ShowMcpWindow(McpServer1, 'AI가 주문을 보고 더합니다.');
end;
```

`ShowMcpWindow`는 사용자가 AI 연결을 켜고, AI 프로그램에 등록할 명령을 복사하는 창입니다. 마지막 값으로 `mlEnglish`를 주면 영어로 나옵니다. 처음에는 꺼져 있습니다.

| `TMcpCall` | 하는 일 |
| --- | --- |
| `Tool`, `Input` | 도구의 이름과 받은 값. 값은 모델이 적은 것이므로 확인하세요 |
| `Answer`, `AnswerPicture`, `Fail` | 글, PNG 그림(Base64), 실패한 까닭으로 답합니다. 처음 것만 갑니다 |
| `Later` | 오래 걸리는 일. 참으로 두고 나중에 주 스레드에서 `Answer`나 `Fail`을 부릅니다 |
| `Canceled` | 기다리는 AI가 없는지 |
| `Data` | 이 AI 프로그램에 대해 앱이 기억할 객체. 연결이 끊기면 저절로 없어집니다 |

- `OnTool`은 주 스레드에서 한 번에 하나씩 불립니다. 예외가 나면 그 메시지가 AI에게 갑니다.
- `OnBusy`에서 `Reason`을 적으면 그 일이 끝날 때까지 기다립니다. `Patience`(10초)가 지나면 그 글로 답합니다. 사용자가 무언가를 끌고 있을 때 씁니다.
- 앱에 대화 상자가 떠 있으면 도구를 부르지 않고, 사용자에게 닫아 달라고 하라고 AI에게 알립니다.
- `open_app` 도구는 패키지가 더합니다. AI가 닫힌 앱을 열 때 씁니다.

## Paravel에서 쓰기

Paravel에는 이미 [MCP 서버](https://github.com/SaAkSin/Paravel/blob/main/docs/mcp.md)가 있습니다. 웹 앱에서만 쓸 도구라면 그것으로 충분합니다. 이 패키지의 `ArtiMcp.Paravel`은 위에서 적은 도구를 그 서버에 그대로 올립니다. 그래서 데스크톱 앱과 웹 앱이 도구를 한 번만 만들어 함께 씁니다.

```pascal
uses
  fpjson, Paravel.Mcp, ArtiMcp.Paravel, OrderTools;

type
  TOrderServer = class(TSharedMcpServer)
  protected
    function Name: string; override;
    function ToolList: TJSONArray; override;
    procedure Use(Call: ArtiMcp.Paravel.TMcpCall); override;
  end;

function TOrderServer.ToolList: TJSONArray;
begin
  Result := OrderToolList;
end;

procedure TOrderServer.Use(Call: ArtiMcp.Paravel.TMcpCall);
begin
  UseOrderTool(Call);
end;

Mcp.Web('/mcp', TOrderServer).Middleware(['auth.token', 'throttle:60,1']);
Mcp.Local('orders', TOrderServer);
```

- 주소를 아는 누구나 도구를 쓸 수 있으므로 미들웨어로 막으세요. 도구 안에서는 `CurrentRequest.User`로 누구인지 봅니다.
- 함께 쓸 코드는 `ArtiMcp.Tools`만 쓰게 하세요. `ArtiMcp.Server`와 `ArtiMcp.Window`는 창이 있는 앱의 것입니다.
- 앱과 다르게, 예외의 메시지는 로그에만 적고 AI에게는 실패했다고만 알립니다. AI가 읽을 까닭은 `Fail`로 답하세요.
- `Later`는 쓸 수 없고, `Data`는 한 번 부르는 동안만 남습니다.
- 프로젝트에 `saaksin/paravel`도 있어야 합니다. 창만 있는 앱에는 필요 없으므로 이 패키지의 의존성에는 적지 않았습니다.

## 안전

- 네트워크 포트를 열지 않습니다. macOS와 리눅스에서는 설정 폴더의 소켓 `mcp.sock`을, 윈도우에서는 명명된 파이프를 씁니다. 둘 다 같은 사용자만 연결할 수 있고, 윈도우에서는 네트워크로 들어온 연결도 거절합니다.
- 윈도우에서는 연결하기 전에 파이프의 주인이 같은 사용자인지 확인합니다.
- 켜 두면 같은 사용자로 실행된 프로그램은 모두 연결할 수 있습니다.

## 구조

| 유닛 | 하는 일 | 창이 필요한지 |
| --- | --- | --- |
| `ArtiMcp.Tools` | 도구 적기와 `TMcpCall` | 아니요 |
| `ArtiMcp.App` | 앱의 이름과 설정 | 아니요 |
| `ArtiMcp.Protocol` | MCP `2026-07-28`과, `2024-11-05`부터 `2025-11-25`까지 | 아니요 |
| `ArtiMcp.Channel` | 소켓과 명명된 파이프 | 아니요 |
| `ArtiMcp.Bridge` | AI 프로그램이 실행하는 프로세스 | 아니요 |
| `ArtiMcp.Server`, `ArtiMcp.Window` | 폼에 놓는 컴포넌트와 등록 창 | 예 |
| `ArtiMcp.Paravel` | Paravel의 MCP 서버에 도구 올리기 | 아니요 |

## 시험

아띠 스튜디오의 소스를 옆 폴더에 두거나 `ARTI_STUDIO`에 위치를 적습니다.

```sh
tests/run.sh       # 창 없이. Paravel과 예제도 시험합니다
tests/run-win.sh   # 윈도우용으로 만들어 Wine에서
```
