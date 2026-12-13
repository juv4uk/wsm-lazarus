{ Вкладені D5-вирази (додати/відняти над D12) -> WASI Preview 1 модуль напряму з фізичних слів.
  Без clang, wasi-sdk і FPC-цілі wasm32: байти .wasm складаються тут, як байти x86 у наших ELF.
  Програма рахує результат i32-арифметикою, відхиляє значення поза D12 (proc_exit(2), без виводу)
  і пише 3 байти T5M (п'ять тритів base 3 на байт — як EncodeT5M) через fd_write(1,...).
  Голови D5:01010/01011 — ті самі точні слова, що й у wsm.irarithderevo; відповідність результату
  підтверджує порівняння з ELF-еталонами в scripts/test-wasm-d5.sh. Це не закон: це механізм. }
unit wsm.wasmemit;
{$mode objfpc}{$H+}{$codepage utf8}
interface
uses SysUtils,Math;
type EWasmEmitError=class(Exception);
function BuildWasiD5Module(const Physical:RawByteString):RawByteString;
implementation
uses wsm.t5m;

const MaxNodes=4096;

procedure Need(Ok:Boolean;const Why:String);
begin if not Ok then raise EWasmEmitError.Create(Why) end;

function Sleb(V:Int64):RawByteString;
var B:Byte; More:Boolean;
begin
  Result:='';
  repeat
    B:=V and $7F; V:=SarInt64(V,7);
    if (V=0) and ((B and $40)=0) then More:=False
    else if (V=-1) and ((B and $40)<>0) then More:=False
    else More:=True;
    if More then B:=B or $80;
    Result:=Result+AnsiChar(B);
  until not More;
end;
function Uleb(V:QWord):RawByteString;
var B:Byte;
begin
  Result:='';
  repeat
    B:=V and $7F; V:=V shr 7;
    if V<>0 then B:=B or $80;
    Result:=Result+AnsiChar(B);
  until V=0;
end;
function Section(Id:Byte;const Body:RawByteString):RawByteString;
begin Result:=AnsiChar(Id)+Uleb(Length(Body))+Body end;
function Name(const S:RawByteString):RawByteString;
begin Result:=Uleb(Length(S))+S end;

var Words:TExactWords; Pos:SizeInt; Code:RawByteString; Nodes:SizeInt;

procedure Expr(Depth:Integer);
var W:RawByteString;V:Int64;I:Integer;IsAdd:Boolean;
begin
  Need(Pos<=High(Words),'обірване дерево');
  Need(Depth<=64,'вкладеність понад 64');
  W:=Words[Pos];Inc(Nodes);Need(Nodes<=MaxNodes,'забагато вузлів');
  if W='10' then begin
    Inc(Pos);Need(Pos<=High(Words),'обірване дерево');
    Need((Words[Pos]='01010') or (Words[Pos]='01011'),'голова не D5:01010/01011');
    IsAdd:=Words[Pos]='01010';Inc(Pos);
    Expr(Depth+1);Expr(Depth+1);
    Need((Pos<=High(Words)) and (Words[Pos]='01'),'очікувалось закриття D2:01 після двох операндів');
    Inc(Pos);
    if IsAdd then Code:=Code+#$6A else Code:=Code+#$6B;
  end else begin
    Need(Length(W)=12,'атом має бути словом D12 (12 біт)');
    V:=0;for I:=1 to 12 do begin
      Need(W[I] in ['0','1'],'небінарне слово');V:=V*2+Ord(W[I])-48 end;
    if V>=2048 then V:=V-4096;
    Code:=Code+#$41+Sleb(V);Inc(Pos);
  end;
end;

{ Сума бітів p0..p4 (позиції від старшого) з вагами 81,27,9,3,1: байт «п'ять тритів base 3». }
function TritByte(const P:array of Integer):RawByteString;
const Wt:array[0..4] of Integer=(81,27,9,3,1);
var I:Integer;
begin
  Result:='';
  for I:=0 to High(P) do begin
    Result:=Result+#$20#0+#$41+Sleb(P[I])+#$76+#$41#1+#$71+#$41+Sleb(Wt[I])+#$6C;
    if I>0 then Result:=Result+#$6A;
  end;
end;

function BuildWasiD5Module(const Physical:RawByteString):RawByteString;
var Body,Types,Imports,Funcs,Mem,ExportSec,CodeSec,Data,Epilog:RawByteString;
const Wasi='wasi_snapshot_preview1';
begin
  DecodeT5M(Physical,Words);
  Pos:=0;Nodes:=0;Code:='';
  Expr(0);
  Need(Pos=Length(Words),'зайві слова після виразу');
  Need(Nodes>1,'потрібна хоча б одна операція');
  { локальна змінна 0 = результат; перевірка D12: (r+2048) >u 4095 -> proc_exit(2) }
  Body:=#1#1#$7F+Code+#$21#0
    +#$20#0#$41+Sleb(2048)+#$6A#$41+Sleb(4095)+#$4B#$04#$40#$41#2#$10#1#$0B
    +#$20#0#$41+Sleb(4095)+#$71#$21#0;
  { байти T5M: u = r&0xFFF; трити MSB..LSB; хвіст 2,2,2 дає +26 до останнього байта }
  Body:=Body+#$41#16+TritByte([11,10,9,8,7])+#$3A#0#0;
  Body:=Body+#$41#17+TritByte([6,5,4,3,2])+#$3A#0#0;
  Body:=Body+#$41#18+TritByte([1,0])+#$41#26+#$6A+#$3A#0#0;
  Epilog:=#$41#1#$41#0#$41#1#$41#8#$10#0#$1A;  { fd_write(1,iov@0,1,&nw@8); drop }
  Body:=Body+Epilog+#$0B;
  Types:=#3+#$60#4#$7F#$7F#$7F#$7F#1#$7F+#$60#1#$7F#0+#$60#0#0;
  Imports:=#2+Name(Wasi)+Name('fd_write')+#0#0+Name(Wasi)+Name('proc_exit')+#0#1;
  Funcs:=#1#2;
  Mem:=#1#0#1;
  ExportSec:=#2+Name('memory')+#2#0+Name('_start')+#0#2;
  CodeSec:=#1+Uleb(Length(Body))+Body;
  Data:=#1#0#$41#0#$0B+Uleb(8)+#16#0#0#0+#3#0#0#0;
  Result:=#0'asm'#1#0#0#0
    +Section(1,Types)+Section(2,Imports)+Section(3,Funcs)+Section(5,Mem)
    +Section(7,ExportSec)+Section(10,CodeSec)+Section(11,Data);
end;
end.
