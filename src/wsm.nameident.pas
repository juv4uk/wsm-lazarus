{ Ім'я визначення pinned Core1/Core4 у фізичному AST.
  Чинний SENS подає його двома способами: список точних D7-слів або одне
  слово-координата доменної таблиці (D6, D8, D9, D10).
  Тут лише побудова ключа: жодних законів, dispatch чи таблиць назв. }
unit wsm.nameident;
{$mode objfpc}{$H+}
interface
uses wsm.d2source, wsm.t5m;

const MaxNameGlyphs=256;

function IsD7NameList(Node:TD2Node):Boolean;
function IsCoordinateName(Node:TD2Node):Boolean;
function IsNameNode(Node:TD2Node):Boolean;
{ D7-список: конкатенація бітів. Координата: '#<ширина>:<біти>'.
  Порожній результат означає, що вузол не є іменем. }
function NameKeyOf(Node:TD2Node):RawByteString;
{ Фізичні слова імені за його ключем: D7 — список із D2-дужками,
  координата — одне слово. Хибний ключ відхиляється. }
function NameKeyWords(const Key:RawByteString):TExactWords;

implementation
uses SysUtils;

function NameKeyWords(const Key:RawByteString):TExactWords;
var I,N,Colon:SizeInt; Bits:RawByteString;
begin
  Result:=nil;
  if (Key<>'') and (Key[1]='#') then begin
    Colon:=Pos(':',Key);
    Bits:=Copy(Key,Colon+1,Length(Key));
    N:=StrToIntDef(String(Copy(Key,2,Colon-2)),0);
    if not (N in [6,8,9,10]) or (Length(Bits)<>N) then
      raise EArgumentException.Create('хибний ключ імені-координати');
  end else begin
    Bits:=Key;
    if (Bits='') or (Length(Bits) mod 7<>0) or
       (Length(Bits)>7*MaxNameGlyphs) then
      raise EArgumentException.Create('неповна фізична D7-послідовність');
  end;
  for I:=1 to Length(Bits) do
    if not (Bits[I] in ['0','1']) then
      raise EArgumentException.Create('ключ імені має лише точні біти 0/1');
  if Key[1]='#' then begin
    SetLength(Result,1); Result[0]:=Bits; Exit;
  end;
  N:=Length(Bits) div 7;
  SetLength(Result,N+2);
  Result[0]:='10';
  for I:=0 to N-1 do Result[I+1]:=Copy(Bits,I*7+1,7);
  Result[N+1]:='01';
end;

function IsD7NameList(Node:TD2Node):Boolean;
var I:SizeInt;
begin
  Result:=(Node<>nil) and (Node.Kind=dkList) and
    (Length(Node.Children)>0) and (Length(Node.Children)<=MaxNameGlyphs);
  if not Result then Exit;
  for I:=0 to High(Node.Children) do
    if (Node.Children[I]=nil) or (Node.Children[I].Kind<>dkIdentity) or
       (Node.Children[I].Width<>7) or (Length(Node.Children[I].Bits)<>7) then
      Exit(False);
end;

function IsCoordinateName(Node:TD2Node):Boolean;
begin
  Result:=(Node<>nil) and (Node.Kind=dkIdentity) and
    (Node.Width in [6,8,9,10]) and (Length(Node.Bits)=Node.Width);
end;

function IsNameNode(Node:TD2Node):Boolean;
begin
  Result:=IsD7NameList(Node) or IsCoordinateName(Node);
end;

function NameKeyOf(Node:TD2Node):RawByteString;
var I:SizeInt;
begin
  Result:='';
  if IsCoordinateName(Node) then
    Exit(RawByteString('#'+IntToStr(Node.Width)+':')+Node.Bits);
  if not IsD7NameList(Node) then Exit;
  for I:=0 to High(Node.Children) do
    Result:=Result+Node.Children[I].Bits;
end;
end.
