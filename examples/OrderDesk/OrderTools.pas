{ What an AI program can do with the orders. It needs no window and no web server, so both
  programs of this example use it. }
unit OrderTools;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, fpjson, ArtiMcp.Tools;

function OrderToolList: TJSONArray;
procedure UseOrderTool(Call: TMcpCall);

var
  { In the place of a database: one order in each line }
  Orders: TStringList;

implementation

function OrderToolList: TJSONArray;
var
  Tools: TMcpToolBuilder;
begin
  Result := TJSONArray.Create;
  Tools := TMcpToolBuilder.Create(Result);
  Tools.Add(tkLooks, 'list_orders', '모든 주문을 번호와 함께 보여 줍니다.', []);
  Tools.Add(tkChanges, 'add_order', '주문을 더합니다.',
    ['customer|string!|손님의 이름', 'count|integer|개수. 없으면 1',
     'size|small/large|크기. 없으면 small']);
  Tools.Add(tkLoses, 'delete_order', '주문을 지웁니다. 되돌릴 수 없습니다.',
    ['number|integer!|list_orders가 알려 준 번호']);
end;

procedure UseOrderTool(Call: TMcpCall);
var
  Number: Integer;
  Text: string;
begin
  if Call.Tool = 'list_orders' then
  begin
    Text := '';
    for Number := 1 to Orders.Count do
      Text := Text + Format('%d. %s'#10, [Number, Orders[Number - 1]]);
    if Text = '' then
      Text := '주문이 없습니다.';
    Call.Answer(Text);
  end
  else if Call.Tool = 'add_order' then
  begin
    { The values come from the model, so check them. }
    if Call.Input.Get('customer', '') = '' then
      Call.Fail('손님의 이름이 없습니다.')
    else if Call.Input.Get('count', 1) < 1 then
      Call.Fail('개수는 1보다 작을 수 없습니다.')
    else
    begin
      Orders.Add(Format('%s, %d개, %s', [Call.Input.Get('customer', ''),
        Call.Input.Get('count', 1), Call.Input.Get('size', 'small')]));
      Call.Answer(Format('주문 %d번을 더했습니다.', [Orders.Count]));
    end;
  end
  else if Call.Tool = 'delete_order' then
  begin
    Number := Call.Input.Get('number', 0);
    if (Number < 1) or (Number > Orders.Count) then
      Call.Fail('그런 주문이 없습니다. list_orders로 번호를 확인하세요.')
    else
    begin
      Orders.Delete(Number - 1);
      Call.Answer('지웠습니다. 뒤에 있던 주문의 번호가 하나씩 줄었습니다.');
    end;
  end;
end;

initialization
  Orders := TStringList.Create;
finalization
  Orders.Free;
end.
