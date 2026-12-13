{ Нативний Windows-образ з готового SENS ELF64 (Linux x86-64, PIE, одна RX PT_LOAD).
  Машинний код x86-64 той самий; змінюється лише контейнер (PE32+) і шар
  «ядра»: кожен `syscall` (0F 05) замінюється на `int3; nop` (CC 90, ті самі 2 байти, тож усі
  зсуви й RIP-relative адреси лишаються точними); вектор-обробник, що
  ставить пролог, виконує Linux write/read/exit через kernel32.
  Це не емулятор: інструкції виконує процесор. Шим підтримує лише
  sys_read(0)/sys_write(1)/sys_exit(60)/sys_exit_group(231); інше — -ENOSYS.
  Форма образу перевіряється wsm.elfgeometry; підозрілі 0F 05 відхиляються. }
unit wsm.elf2pe;
{$mode objfpc}{$H+}{$codepage utf8}
interface
uses SysUtils;
type EElf2PEError=class(Exception);
{ Loose=True: образ не обов'язково має SENS-геометрію (120-байтний заголовок,
  без section-table), напр. ELF від чужого компілятора: потрібні лише ET_EXEC/ET_DYN,
  одна RX PT_LOAD від зміщення 0 на весь файл і точка входу всередині неї. }
function ConvertELF64ToPE64(const Elf:RawByteString;Loose:Boolean=False):RawByteString;
implementation
uses wsm.elfgeometry;

const
  HeaderBytes=$200; ElfHeaderBytes=120;

procedure Need(Ok:Boolean;const Why:String);
begin if not Ok then raise EElf2PEError.Create(Why) end;

function LE(const S:RawByteString;Pos,Count:SizeInt):QWord;
var K:SizeInt;
begin Result:=0; for K:=Count-1 downto 0 do Result:=(Result shl 8) or Byte(S[Pos+K+1]) end;

function ConvertELF64ToPE64(const Elf:RawByteString;Loose:Boolean=False):RawByteString;
var
  EntryOff,CodeStart:SizeInt; ElfKind:QWord;
  G:TELFGeometry; Img,Stub,Pro:RawByteString; TextRva:SizeInt; ImageBase:QWord;
  I,N,SyscallCount:SizeInt; Found:Boolean;
  SecAt,PreRva,StubRva,ProRva,TextSize,TextRaw,IdRva,IdOff,Off,DllRva,IltOff,IatOff:SizeInt;
  Names:array[0..4] of String;
  FuncRva:array[0..4] of SizeInt;
  Labels,Fix:array of SizeInt; // LabelPos[id], fixups: pos*16+id
  FixPos,FixLab:array of SizeInt;
  IatFixPos,IatFixIdx:array of SizeInt;
  procedure Put(Pos:SizeInt;V:QWord;Count:SizeInt);
  var K:SizeInt;
  begin for K:=0 to Count-1 do begin Result[Pos+K+1]:=AnsiChar(Byte(V and $FF)); V:=V shr 8 end end;
  procedure PutText(Pos:SizeInt;const S:String);
  var K:SizeInt;
  begin for K:=1 to Length(S) do Result[Pos+K]:=S[K] end;
  procedure E(const S:RawByteString); begin Stub:=Stub+S end;
  procedure E32(V:LongInt);
  var K:SizeInt;
  begin for K:=0 to 3 do begin Stub:=Stub+AnsiChar(Byte(V and $FF)); V:=V shr 8 end end;
  procedure Lab(Id:SizeInt); begin Labels[Id]:=Length(Stub) end;
  procedure Rel(Id:SizeInt); { rel32 до мітки, поле вже виписано нулями нижче }
  begin
    SetLength(FixPos,Length(FixPos)+1); SetLength(FixLab,Length(FixLab)+1);
    FixPos[High(FixPos)]:=Length(Stub); FixLab[High(FixLab)]:=Id; E32(0);
  end;
  procedure CallIat(Idx:SizeInt); { call [rip+IAT[Idx]] }
  begin
    E(#$FF#$15);
    SetLength(IatFixPos,Length(IatFixPos)+1); SetLength(IatFixIdx,Length(IatFixIdx)+1);
    IatFixPos[High(IatFixPos)]:=Length(Stub); IatFixIdx[High(IatFixIdx)]:=Idx; E32(0);
  end;
  procedure Patch32(var S:RawByteString;Pos0:SizeInt;V:LongInt);
  var K:SizeInt;
  begin for K:=0 to 3 do begin S[Pos0+K+1]:=AnsiChar(Byte(V and $FF)); V:=V shr 8 end end;
const
  LWrite=0; LRead=1; LExit=2; LEio=3; LEbadf=4; LEof=5; LDone=6; LNot=7; ProBytes=31;
begin
  Result:='';
  if Loose then begin
    Need((Length(Elf)>=120) and (Copy(Elf,1,4)=#$7F'ELF') and (Elf[5]=#2) and (Elf[6]=#1),'не ELF64 little-endian');
    ElfKind:=LE(Elf,16,2);
    Need(LE(Elf,18,2)=$3E,'не x86-64');
    Need((LE(Elf,56,2)=1) and (LE(Elf,32,8)=64),'потрібна одна program-header одразу за заголовком');
    Need((LE(Elf,64,4)=1) and (LE(Elf,68,4)=5) and (LE(Elf,72,8)=0),'потрібна одна RX PT_LOAD від зміщення 0');
    Need((LE(Elf,96,8)=Length(Elf)) and (LE(Elf,104,8)=LE(Elf,96,8)),'PT_LOAD має покривати весь файл');
    if ElfKind=2 then Need(LE(Elf,80,8)=$400000,'ET_EXEC: потрібна база $400000')
    else Need((ElfKind=3) and (LE(Elf,80,8)=0),'потрібен ET_EXEC або PIE з базою 0');
    EntryOff:=SizeInt(LE(Elf,24,8)-LE(Elf,80,8));
    Need((EntryOff>=64+56) and (EntryOff<Length(Elf)),'точка входу поза образом');
    CodeStart:=64+56;
    G.Kind:=ElfKind;
  end else begin
    VerifySENSELF64(Elf,G); EntryOff:=ElfHeaderBytes; CodeStart:=ElfHeaderBytes;
  end;
  { PIE (ET_DYN): образ ELF лежить в .text з RVA $1000, ImageBase довільний.
    ET_EXEC (база $400000, абсолютні адреси): vaddr = ImageBase+TextRva+зсув,
    тож ImageBase=$3F0000 і TextRva=$10000 дають рівно $400000+зсув. }
  Need((G.Kind=3) or (G.Kind=2),'непідтримуваний тип ELF для PE');
  if G.Kind=3 then begin TextRva:=$1000; ImageBase:=$140000000 end
  else begin TextRva:=$10000; ImageBase:=$3F0000 end;
  Img:=Elf;
  { 1. syscall -> call rbx, з консервативним контекстом. }
  SyscallCount:=0; I:=CodeStart+1;
  while I<Length(Img) do begin
    if (Img[I]=#$0F) and (Img[I+1]=#$05) then begin
      Found:=False;
      for N:=I-3 downto I-28 do
        if N>CodeStart then begin
          { mov eax,imm32 } 
          if (Img[N]=#$B8) and (Img[N+2]=#0) and (Img[N+3]=#0) and
             (Img[N+4]=#0) and (Byte(Img[N+1]) in [0,1,60,231]) then begin Found:=True; Break end;
          { push imm8; pop rax }
          if (Img[N]=#$6A) and (Img[N+2]=#$58) and
             (Byte(Img[N+1]) in [0,1,60]) then begin Found:=True; Break end;
          { xor eax,eax (sys_read=0) }
          if (Img[N]=#$31) and (Img[N+1]=#$C0) then begin Found:=True; Break end;
        end;
      Need(Found,'підозрілий 0F 05 без попереднього mov eax,<0|1|60|231>, push/pop rax чи xor eax,eax (можливо дані)');
      Img[I]:=#$CC; Img[I+1]:=#$90; Inc(SyscallCount); Inc(I,2);
    end else Inc(I);
  end;
  Need(SyscallCount>0,'у образі немає syscall');
  { 2. Обробник VEH на int3: читає/пише CONTEXT і виконує Linux-syscall через
    kernel32. Регістри програми не чіпаються (крім RAX-результату), стек і
    rbx вільні. IAT: 0 GetStdHandle,1 ReadFile,2 WriteFile,3 ExitProcess,
    4 AddVectoredExceptionHandler. CONTEXT x64: Rax+78h Rdx+88h Rsi+A8h Rdi+B0h. }
  SetLength(Labels,10); Stub:='';
  E(#$53#$56#$57#$48#$83#$EC#$30);                         { push rbx,rsi,rdi; sub rsp,48 }
  E(#$48#$8B#$01#$81#$38#$03#$00#$00#$80#$0F#$85); Rel(LNot); { ExceptionCode=BREAKPOINT? }
  E(#$48#$8B#$59#$08#$8B#$43#$78);                         { rbx=ctx; eax=ctx.Rax }
  E(#$83#$F8#$01#$0F#$84); Rel(LWrite);
  E(#$85#$C0#$0F#$84); Rel(LRead);
  E(#$83#$F8#$3C#$0F#$84); Rel(LExit);
  E(#$3D#$E7#0#0#0#$0F#$84); Rel(LExit);
  E(#$48#$C7#$43#$78#$DA#$FF#$FF#$FF#$E9); Rel(LDone);     { Rax=-ENOSYS }
  Lab(LWrite);
  E(#$8B#$83#$B0#0#0#0#$B9#$F5#$FF#$FF#$FF#$83#$F8#$01#$74#$0E);
  E(#$83#$F8#$02#$0F#$85); Rel(LEbadf);
  E(#$B9#$F4#$FF#$FF#$FF);
  CallIat(0);
  E(#$48#$89#$C1#$48#$8B#$93#$A8#0#0#0#$44#$8B#$83#$88#0#0#0);
  E(#$4C#$8D#$4C#$24#$28#$48#$C7#$44#$24#$20#0#0#0#0);
  CallIat(2);
  E(#$85#$C0#$0F#$84); Rel(LEio);
  E(#$8B#$44#$24#$28#$48#$89#$43#$78#$E9); Rel(LDone);
  Lab(LEio);
  E(#$48#$C7#$43#$78#$FB#$FF#$FF#$FF#$E9); Rel(LDone);
  Lab(LEbadf);
  E(#$48#$C7#$43#$78#$F7#$FF#$FF#$FF#$E9); Rel(LDone);
  Lab(LRead);
  E(#$8B#$83#$B0#0#0#0#$85#$C0#$0F#$85); Rel(LEbadf);
  E(#$B9#$F6#$FF#$FF#$FF);
  CallIat(0);
  E(#$48#$89#$C1#$48#$8B#$93#$A8#0#0#0#$44#$8B#$83#$88#0#0#0);
  E(#$4C#$8D#$4C#$24#$28#$48#$C7#$44#$24#$20#0#0#0#0);
  CallIat(1);
  E(#$85#$C0#$0F#$84); Rel(LEof);
  E(#$8B#$44#$24#$28#$48#$89#$43#$78#$E9); Rel(LDone);
  Lab(LEof);
  E(#$48#$C7#$43#$78#0#0#0#0#$E9); Rel(LDone);
  Lab(LExit);
  E(#$8B#$8B#$B0#0#0#0); CallIat(3);                       { ExitProcess(rdi) }
  Lab(LDone);
  E(#$48#$83#$83#$F8#0#0#0#$02);                            { Rip+=2: Windows лишає Rip на CC }
  E(#$B8#$FF#$FF#$FF#$FF#$EB#$02);                         { CONTINUE_EXECUTION; jmp ret }
  Lab(LNot);
  E(#$31#$C0);                                             { CONTINUE_SEARCH }
  E(#$48#$83#$C4#$30#$5F#$5E#$5B#$C3);
  { 3. Розкладка .text: [ELF][pad16][пролог][обробник]. }
  PreRva:=TextRva+Length(Img);
  ProRva:=(PreRva+15) and not 15;
  StubRva:=ProRva+ProBytes;
  TextSize:=(StubRva-TextRva)+Length(Stub);
  TextRaw:=(TextSize+$1FF) and not $1FF;
  IdRva:=TextRva+((TextSize+$FFF) and not $FFF);
  IltOff:=48; IatOff:=IltOff+48; Off:=IatOff+48;
  Names[0]:='GetStdHandle'; Names[1]:='ReadFile'; Names[2]:='WriteFile';
  Names[3]:='ExitProcess'; Names[4]:='AddVectoredExceptionHandler';
  for I:=0 to 4 do begin
    FuncRva[I]:=IdRva+Off; Inc(Off,2+Length(Names[I])+1); if Odd(Off) then Inc(Off);
  end;
  DllRva:=IdRva+Off; Inc(Off,Length('kernel32.dll')+1);
  for I:=0 to High(FixPos) do
    Patch32(Stub,FixPos[I],Labels[FixLab[I]]-(FixPos[I]+4));
  for I:=0 to High(IatFixPos) do
    Patch32(Stub,IatFixPos[I],(IdRva+IatOff+8*IatFixIdx[I])-(StubRva+IatFixPos[I]+4));
  { Пролог: AddVectoredExceptionHandler(1,handler); jmp entry. 31 байт. }
  Pro:=#$48#$83#$EC#$28#$B9#1#0#0#0#$48#$8D#$15#0#0#0#0#$FF#$15#0#0#0#0#$48#$83#$C4#$28#$E9#0#0#0#0;
  Need(Length(Pro)=ProBytes,'внутрішня: довжина пролога');
  Patch32(Pro,12,StubRva-(ProRva+16));
  Patch32(Pro,18,(IdRva+IatOff+8*4)-(ProRva+22));
  Patch32(Pro,27,(TextRva+EntryOff)-(ProRva+31));
  { 4. PE. }
  IdOff:=HeaderBytes+TextRaw;
  SetLength(Result,IdOff+((Off+$1FF) and not $1FF));
  FillChar(Result[1],Length(Result),0);
  for I:=1 to Length(Img) do Result[HeaderBytes+I]:=Img[I];
  for I:=1 to Length(Pro) do Result[HeaderBytes+(ProRva-TextRva)+I]:=Pro[I];
  for I:=1 to Length(Stub) do Result[HeaderBytes+(StubRva-TextRva)+I]:=Stub[I];
  { імпорт }
  Put(IdOff+0,IdRva+IltOff,4); Put(IdOff+12,DllRva,4); Put(IdOff+16,IdRva+IatOff,4);
  for I:=0 to 4 do begin
    Put(IdOff+IltOff+8*I,FuncRva[I],8); Put(IdOff+IatOff+8*I,FuncRva[I],8);
    PutText(IdOff+(FuncRva[I]-IdRva)+2,Names[I]);
  end;
  PutText(IdOff+(DllRva-IdRva),'kernel32.dll');
  Put(0,$5A4D,2); Put(60,64,4); Put(64,$4550,4);
  Put(68,$8664,2); if TextRva>$1000 then Put(70,3,2) else Put(70,2,2); Put(84,240,2); Put(86,$0023,2);
  Put(88,$20B,2); Put(92,TextRaw,4); Put(96,$200,4);
  Put(104,ProRva,4); Put(108,TextRva,4);
  Put(112,ImageBase,8); Put(120,$1000,4); Put(124,$200,4);
  Put(128,6,2); Put(136,6,2);
  Put(144,IdRva+$1000,4);
  Put(148,HeaderBytes,4); Put(156,3,2);
  Put(158,$8100,2); Put(160,$100000,8); Put(168,$1000,8);
  Put(176,$100000,8); Put(184,$1000,8); Put(196,16,4);
  Put(208,IdRva,4); Put(212,40,4);
  Put(296,IdRva+IatOff,4); Put(300,48,4);
  SecAt:=328;
  if TextRva>$1000 then begin
    { Windows вимагає, щоб перша секція починалась одразу за заголовками:
      порожня секція без файлових даних закриває розрив $1000..TextRva. }
    PutText(SecAt,'.pad'); Put(SecAt+8,TextRva-$1000,4); Put(SecAt+12,$1000,4);
    Put(SecAt+36,$C0000080,4); Inc(SecAt,40);
  end;
  PutText(SecAt,'.text'); Put(SecAt+8,TextSize,4); Put(SecAt+12,TextRva,4);
  Put(SecAt+16,TextRaw,4); Put(SecAt+20,HeaderBytes,4); Put(SecAt+36,$60000020,4);
  Inc(SecAt,40);
  PutText(SecAt,'.idata'); Put(SecAt+8,Off,4); Put(SecAt+12,IdRva,4);
  Put(SecAt+16,(Off+$1FF) and not $1FF,4); Put(SecAt+20,IdOff,4); Put(SecAt+36,$C0000040,4);
end;
end.
