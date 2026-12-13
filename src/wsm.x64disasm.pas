{ Дизасемблер підмножини x86-64, яку справді видають компілятори SENS (Intel-синтаксис).
  Аналог `disassemble` у SBCL: показати машинний код готової програми.
  НЕ повний декодер: невідомий опкод друкується як `.byte 0xNN` (1 байт), без вгадування.
  Це інструмент огляду; закони SENS він не визначає. Точність перевіряє scripts/test-disasm.sh
  звіркою меж інструкцій і тексту з objdump на корпусі ELF.
  Тип: DisassembleX64(Code, Base, Start) -> рядки TStringArray; Code — borrowed байти образу,
  Base — віртуальна адреса байта 1 (для гілок), Start — зсув першої інструкції (1-based). }
unit wsm.x64disasm;
{$mode objfpc}{$H+}{$codepage utf8}
interface
uses SysUtils;
type TDisLine=record Offset:SizeInt; Len:SizeInt; Text:RawByteString end;
     TDisLines=array of TDisLine;
function DisassembleX64(const Code:RawByteString; Base:QWord; StartOffset:SizeInt):TDisLines;
implementation

const
  R64:array[0..15] of String=('rax','rcx','rdx','rbx','rsp','rbp','rsi','rdi','r8','r9','r10','r11','r12','r13','r14','r15');
  R32:array[0..15] of String=('eax','ecx','edx','ebx','esp','ebp','esi','edi','r8d','r9d','r10d','r11d','r12d','r13d','r14d','r15d');
  R16:array[0..15] of String=('ax','cx','dx','bx','sp','bp','si','di','r8w','r9w','r10w','r11w','r12w','r13w','r14w','r15w');
  R8L:array[0..15] of String=('al','cl','dl','bl','spl','bpl','sil','dil','r8b','r9b','r10b','r11b','r12b','r13b','r14b','r15b');
  R8H:array[0..7] of String=('al','cl','dl','bl','ah','ch','dh','bh');
  CC:array[0..15] of String=('o','no','b','ae','e','ne','be','a','s','ns','p','np','l','ge','le','g');
  AluOp:array[0..7] of String=('add','or','adc','sbb','and','sub','xor','cmp');
  ShOp:array[0..7] of String=('rol','ror','rcl','rcr','shl','shr','shl','sar');

type
  TDec=record
    C:RawByteString; P:SizeInt; Base:QWord;
    Rex:Byte; HasRex:Boolean; Opsz16:Boolean;
    Bad:Boolean;
  end;

function Hex(V:QWord):String; begin Result:='0x'+LowerCase(IntToHex(V,1)) end;

function SignedHex(V:Int64):String;
begin if V<0 then Result:='-0x'+LowerCase(IntToHex(QWord(-V),1)) else Result:='+0x'+LowerCase(IntToHex(QWord(V),1)) end;

function U8(var D:TDec):Byte;
begin if D.P>Length(D.C) then begin D.Bad:=True; Result:=0 end else begin Result:=Byte(D.C[D.P]); Inc(D.P) end end;
function S8(var D:TDec):Int64; begin Result:=ShortInt(U8(D)) end;
function S32(var D:TDec):Int64;
var V:LongWord; I:Integer;
begin V:=0; for I:=0 to 3 do V:=V or (LongWord(U8(D)) shl (8*I)); Result:=LongInt(V) end;
function U64(var D:TDec):QWord;
var I:Integer;
begin Result:=0; for I:=0 to 7 do Result:=Result or (QWord(U8(D)) shl (8*I)) end;
function S16(var D:TDec):Int64;
var V:Word; I:Integer;
begin V:=0; for I:=0 to 1 do V:=V or (Word(U8(D)) shl (8*I)); Result:=SmallInt(V) end;

function RegName(D:TDec; N,Size:Integer):String;
begin
  case Size of
    8:Result:=R64[N];
    4:Result:=R32[N];
    2:Result:=R16[N];
  else if (not D.HasRex) and (N<8) then Result:=R8H[N] else Result:=R8L[N] end;
end;
function PtrName(Size:Integer):String;
begin case Size of 8:Result:='QWORD PTR ';4:Result:='DWORD PTR ';2:Result:='WORD PTR ';1:Result:='BYTE PTR ' else Result:='' end end;

function OpSize(const D:TDec):Integer;
begin if (D.Rex and 8)<>0 then Result:=8 else if D.Opsz16 then Result:=2 else Result:=4 end;

{ ModR/M: повертає r/m-операнд (Size — розмір регістра/пам'яті); Reg — поле reg (0..15). }
function ModRM(var D:TDec; Size:Integer; out Reg:Integer; ShowPtr:Boolean=True):String;
var M,Rm,B,Sc,Idx,Bs:Integer; Disp:Int64; HasDisp:Boolean; Mem:String; RipRel:Boolean;
begin
  B:=U8(D); M:=B shr 6; Reg:=((B shr 3) and 7) or (((D.Rex shr 2) and 1) shl 3); Rm:=B and 7;
  if M=3 then begin Result:=RegName(D,Rm or ((D.Rex and 1) shl 3),Size); Exit end;
  HasDisp:=False; Disp:=0; RipRel:=False; Mem:='';
  if Rm=4 then begin
    B:=U8(D); Sc:=1 shl (B shr 6); Idx:=((B shr 3) and 7) or (((D.Rex shr 1) and 1) shl 3); Bs:=(B and 7);
    if (Bs=5) and (M=0) then begin Disp:=S32(D); HasDisp:=True;
      if Idx<>4 then Mem:=R64[Idx]+'*'+IntToStr(Sc) else Mem:='' end
    else begin
      Mem:=R64[Bs or ((D.Rex and 1) shl 3)];
      if Idx<>4 then Mem:=Mem+'+'+R64[Idx]+'*'+IntToStr(Sc);
    end;
  end else if (Rm=5) and (M=0) then begin RipRel:=True; Disp:=S32(D); HasDisp:=True; Mem:='rip' end
  else Mem:=R64[Rm or ((D.Rex and 1) shl 3)];
  if M=1 then begin Disp:=S8(D); HasDisp:=True end
  else if M=2 then begin Disp:=S32(D); HasDisp:=True end;
  if HasDisp and ((Disp<>0) or RipRel or (Mem='') or (M<>0)) then begin
    if Mem='' then Mem:=Hex(QWord(Disp) and $FFFFFFFF) else Mem:=Mem+SignedHex(Disp)
  end;
  Result:='['+Mem+']'; if ShowPtr then Result:=PtrName(Size)+Result;
end;

function Imm(var D:TDec; Size:Integer; ByteForm:Boolean):String;
var V:Int64; Mask:QWord;
begin
  if ByteForm then V:=S8(D) else if Size=2 then V:=S16(D) else V:=S32(D);
  case Size of 1:Mask:=$FF;2:Mask:=$FFFF;4:Mask:=$FFFFFFFF else Mask:=QWord(-1) end;
  Result:=Hex(QWord(V) and Mask);
end;

function Target(var D:TDec; Rel:Int64):String;
begin Result:=Hex(D.Base+QWord(D.P-1)+QWord(Rel)) end;

function Decode(var D:TDec):String;
var Op,B2,Sz:Integer; Reg:Integer; Rm,S:String; I:Integer; Rel:Int64;
begin
  D.Rex:=0; D.HasRex:=False; D.Opsz16:=False; D.Bad:=False;
  Op:=U8(D);
  if Op=$66 then begin D.Opsz16:=True; Op:=U8(D) end;
  if (Op and $F0)=$40 then begin D.Rex:=Op; D.HasRex:=True; Op:=U8(D) end;
  Sz:=OpSize(D);
  Result:='';
  case Op of
    $00..$0E,$10..$3F:
      if (Op and 7)<=5 then begin
        S:=AluOp[Op shr 3];
        case Op and 7 of
          0:begin Rm:=ModRM(D,1,Reg); Result:=S+' '+Rm+','+RegName(D,Reg,1) end;
          1:begin Rm:=ModRM(D,Sz,Reg); Result:=S+' '+Rm+','+RegName(D,Reg,Sz) end;
          2:begin Rm:=ModRM(D,1,Reg); Result:=S+' '+RegName(D,Reg,1)+','+Rm end;
          3:begin Rm:=ModRM(D,Sz,Reg); Result:=S+' '+RegName(D,Reg,Sz)+','+Rm end;
          4:Result:=S+' al,'+Imm(D,1,True);
          5:Result:=S+' '+RegName(D,0,Sz)+','+Imm(D,Sz,False);
        end;
      end else D.Bad:=True;
    $50..$57:Result:='push '+R64[(Op and 7) or ((D.Rex and 1) shl 3)];
    $58..$5F:Result:='pop '+R64[(Op and 7) or ((D.Rex and 1) shl 3)];
    $63:begin Rm:=ModRM(D,4,Reg); Result:='movsxd '+RegName(D,Reg,Sz)+','+Rm end;
    $69:begin Rm:=ModRM(D,Sz,Reg); Result:='imul '+RegName(D,Reg,Sz)+','+Rm+','+Imm(D,Sz,False) end;
    $6B:begin Rm:=ModRM(D,Sz,Reg); Result:='imul '+RegName(D,Reg,Sz)+','+Rm+','+Imm(D,Sz,True) end;
    $68:Result:='push '+Imm(D,8,False);
    $6A:Result:='push '+Imm(D,8,True);
    $70..$7F:begin Rel:=S8(D); Result:='j'+CC[Op and 15]+' '+Target(D,Rel) end;
    $80,$81,$83:begin
      if Op=$80 then begin Rm:=ModRM(D,1,Reg); Result:=AluOp[Reg and 7]+' '+Rm+','+Imm(D,1,True) end
      else begin Rm:=ModRM(D,Sz,Reg); Result:=AluOp[Reg and 7]+' '+Rm+','+Imm(D,Sz,Op=$83) end;
    end;
    $84:begin Rm:=ModRM(D,1,Reg); Result:='test '+Rm+','+RegName(D,Reg,1) end;
    $85:begin Rm:=ModRM(D,Sz,Reg); Result:='test '+Rm+','+RegName(D,Reg,Sz) end;
    $86:begin Rm:=ModRM(D,1,Reg); Result:='xchg '+Rm+','+RegName(D,Reg,1) end;
    $87:begin Rm:=ModRM(D,Sz,Reg); Result:='xchg '+Rm+','+RegName(D,Reg,Sz) end;
    $88:begin Rm:=ModRM(D,1,Reg); Result:='mov '+Rm+','+RegName(D,Reg,1) end;
    $89:begin Rm:=ModRM(D,Sz,Reg); Result:='mov '+Rm+','+RegName(D,Reg,Sz) end;
    $8A:begin Rm:=ModRM(D,1,Reg); Result:='mov '+RegName(D,Reg,1)+','+Rm end;
    $8B:begin Rm:=ModRM(D,Sz,Reg); Result:='mov '+RegName(D,Reg,Sz)+','+Rm end;
    $8D:begin Rm:=ModRM(D,Sz,Reg,False); Result:='lea '+RegName(D,Reg,Sz)+','+Rm end;
    $90:Result:='nop';
    $98:if Sz=8 then Result:='cdqe' else Result:='cwde';
    $99:if Sz=8 then Result:='cqo' else Result:='cdq';
    $A8:Result:='test al,'+Imm(D,1,True);
    $A9:Result:='test '+RegName(D,0,Sz)+','+Imm(D,Sz,False);
    $B0..$B7:Result:='mov '+RegName(D,(Op and 7) or ((D.Rex and 1) shl 3),1)+','+Imm(D,1,True);
    $B8..$BF:
      if Sz=8 then Result:='movabs '+R64[(Op and 7) or ((D.Rex and 1) shl 3)]+','+Hex(U64(D))
      else Result:='mov '+RegName(D,(Op and 7) or ((D.Rex and 1) shl 3),Sz)+','+Imm(D,Sz,False);
    $C0,$C1,$D0,$D1,$D2,$D3:begin
      if (Op and 1)=0 then Rm:=ModRM(D,1,Reg) else Rm:=ModRM(D,Sz,Reg);
      S:=ShOp[Reg and 7];
      case Op of
        $C0,$C1:Result:=S+' '+Rm+','+Imm(D,1,True);
        $D0,$D1:Result:=S+' '+Rm+',1';
      else Result:=S+' '+Rm+',cl' end;
    end;
    $C3:Result:='ret';
    $C6:begin Rm:=ModRM(D,1,Reg); Result:='mov '+Rm+','+Imm(D,1,True) end;
    $C7:begin Rm:=ModRM(D,Sz,Reg); Result:='mov '+Rm+','+Imm(D,Sz,False) end;
    $CC:Result:='int3';
    $E8:begin Rel:=S32(D); Result:='call '+Target(D,Rel) end;
    $E9:begin Rel:=S32(D); Result:='jmp '+Target(D,Rel) end;
    $EB:begin Rel:=S8(D); Result:='jmp '+Target(D,Rel) end;
    $F6,$F7:begin
      if Op=$F6 then Rm:=ModRM(D,1,Reg) else Rm:=ModRM(D,Sz,Reg);
      case Reg and 7 of
        0:if Op=$F6 then Result:='test '+Rm+','+Imm(D,1,True) else Result:='test '+Rm+','+Imm(D,Sz,False);
        2:Result:='not '+Rm; 3:Result:='neg '+Rm; 4:Result:='mul '+Rm;
        5:Result:='imul '+Rm; 6:Result:='div '+Rm; 7:Result:='idiv '+Rm;
      else D.Bad:=True end;
    end;
    $FE,$FF:begin
      if Op=$FE then Rm:=ModRM(D,1,Reg) else Rm:=ModRM(D,Sz,Reg);
      case Reg and 7 of
        0:Result:='inc '+Rm; 1:Result:='dec '+Rm;
        2:Result:='call '+Rm; 4:Result:='jmp '+Rm; 6:Result:='push '+Rm;
      else D.Bad:=True end;
    end;
    $0F:begin
      B2:=U8(D);
      case B2 of
        $05:Result:='syscall';
        $0B:Result:='ud2';
        $1F:begin Rm:=ModRM(D,Sz,Reg); Result:='nop '+Rm end;
        $40..$4F:begin Rm:=ModRM(D,Sz,Reg); Result:='cmov'+CC[B2 and 15]+' '+RegName(D,Reg,Sz)+','+Rm end;
        $80..$8F:begin Rel:=S32(D); Result:='j'+CC[B2 and 15]+' '+Target(D,Rel) end;
        $90..$9F:begin Rm:=ModRM(D,1,Reg); Result:='set'+CC[B2 and 15]+' '+Rm end;
        $A2:Result:='cpuid';
        $AF:begin Rm:=ModRM(D,Sz,Reg); Result:='imul '+RegName(D,Reg,Sz)+','+Rm end;
        $B6:begin Rm:=ModRM(D,1,Reg); Result:='movzx '+RegName(D,Reg,Sz)+','+Rm end;
        $B7:begin Rm:=ModRM(D,2,Reg); Result:='movzx '+RegName(D,Reg,Sz)+','+Rm end;
        $BE:begin Rm:=ModRM(D,1,Reg); Result:='movsx '+RegName(D,Reg,Sz)+','+Rm end;
        $BF:begin Rm:=ModRM(D,2,Reg); Result:='movsx '+RegName(D,Reg,Sz)+','+Rm end;
      else D.Bad:=True end;
    end;
  else D.Bad:=True end;
  I:=0; if I=0 then;
end;

function DisassembleX64(const Code:RawByteString; Base:QWord; StartOffset:SizeInt):TDisLines;
var D:TDec; Start:SizeInt; Txt:String; N:SizeInt;
begin
  SetLength(Result,0); D.C:=Code; D.Base:=Base; D.P:=StartOffset+1; N:=0;
  while D.P<=Length(Code) do begin
    Start:=D.P; Txt:=Decode(D);
    if D.Bad or (D.P-1>Length(Code)) then begin
      D.P:=Start+1; Txt:='.byte '+Hex(Byte(Code[Start]));
    end;
    SetLength(Result,N+1); Result[N].Offset:=Start-1; Result[N].Len:=D.P-Start; Result[N].Text:=Txt; Inc(N);
  end;
end;
end.
