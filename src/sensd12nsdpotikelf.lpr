{ G6.111 — один фізичний двійковий D6:010101 НСД runtime(stdin) ELF64.
  CLI збирає машинний код без жодного operand, живі W12 читає ELF із stdin.
  Поняття/показ названо українською; жодного D7 name semantic dispatch.
}
program sensd12nsdpotikelf;
{$mode objfpc}{$H+}{$codepage utf8}
uses SysUtils,Classes,wsm.elfd12nsdpotik,wsm.elfpublish,wsm.elfgeometry;
const ModeBuild:RawByteString='--зібрати-D12-нсд-потік';

procedure EmitUTF8(const Message:UnicodeString;ToError:Boolean);
var Data:RawByteString; S:THandleStream;
begin
  Data:=RawByteString(UTF8Encode(Message))+#10;
  if ToError then S:=THandleStream.Create(TextRec(ErrOutput).Handle)
  else S:=THandleStream.Create(TextRec(Output).Handle);
  try S.WriteBuffer(Data[1],Length(Data))
  finally S.Free end;
end;

{ File destination — borrowed host path; Image — owned binary ELF64
  RawByteString. No-clobber atomicity and permissions use EXISTING
  PublishNewELF64; no new SENS opcode or Pascal numeric evaluator. }
procedure Run;
var Image:RawByteString; G:TELFGeometry;
begin
  if (ParamCount<>2) or (RawByteString(ParamStr(1))<>ModeBuild) or
    (ExtractFileExt(ParamStr(2))<>'.elf') then
    raise ED12NsdStreamELFError.Create(
      'виклик: sensd12nsdpotikelf --зібрати-D12-нсд-потік новий.elf');
  {$IF NOT (DEFINED(LINUX) OR DEFINED(WINDOWS))}
  raise ED12NsdStreamELFError.Create('потрібен Linux x86-64');
  {$ENDIF}
  {$IFNDEF CPUX86_64}
  raise ED12NsdStreamELFError.Create('потрібен x86-64');
  {$ENDIF}
  Image:=BuildD12StreamNsdELF;
  PublishNewELF64(ParamStr(2),Image,3,G);
  EmitUTF8('Д12-НСД-ПОТІК-ELF-ГОТОВО ELF64 PIE байтів='+IntToStr(G.FileBytes)+
    ' machine=EUCLID_DIV D12=T5M-stdin2 stdout=T5M',False);
end;

begin
  try Run
  except on E:Exception do begin
    EmitUTF8(UnicodeString('Д12-НСД-ПОТІК-КОМПІЛЯЦІЯ-ВІДМОВА: ')+
      UnicodeString(E.Message),True);
    ExitCode:=2;
  end end;
end.
{ Питання: 1) Чому CLI компілює один ELF до отримання operands?
  2) Чому host frame stdin не є одним .sens документом?
  3) Чому не можна друкувати ASCII суму на stdout?
  4) Який захист існуючої .elf цілі? }