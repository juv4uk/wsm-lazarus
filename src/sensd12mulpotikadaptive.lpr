{ G6.137 — одне фізичне D5:10110 джерело → динамічний native ELF64.
  Вхідні два окремі canonical W12 у host stdin, НЕ текст .lisp.
  Домен і закон визначають тільки pinned SENS через WideIR донора.
  Result: owned packed ELF bytes, атомарний no-clobber host-файл.
  TFileStream закривається у finally; FPC звільняє RawByteString.
  1) Чому D24 output має 5 фізичних T5M байтів?
  2) Чому .sens якір передує машинній компіляції?
  3) Чому існуючий ELF шлях не можна переписувати?
  4) Де перевірка цілого D2 виразу?
  5) Чому .lisp не є binary program? }
program sensd12mulpotikadaptive;
{$mode objfpc}{$H+}{$codepage utf8}
uses SysUtils,Classes,wsm.elfd12mulpotikadaptive,
  wsm.elfpublish,wsm.elfgeometry;
type EAdaptiveCLI=class(Exception);
const ModeBuild:RawByteString='--зібрати-адаптивне-D5-множення';

procedure ReportUTF8(const Message:UnicodeString;ToError:Boolean);
var Bytes:RawByteString;S:THandleStream;
begin
  Bytes:=RawByteString(UTF8Encode(Message))+#10;
  if ToError then S:=THandleStream.Create(TextRec(ErrOutput).Handle)
  else S:=THandleStream.Create(TextRec(Output).Handle);
  try S.WriteBuffer(Bytes[1],Length(Bytes)) finally S.Free end;
end;

function ReadPhysical(const Path:String):RawByteString;
var S:TFileStream;
begin
  Result:='';
  if (Path='') or (Length(Path)>4096) or
     (ExtractFileExt(Path)<>'.sens') then
    raise EAdaptiveCLI.Create('потрібен канонічний двійковий .sens');
  S:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
  try
    if (S.Size<1) or (S.Size>65536) then
      raise EAdaptiveCLI.Create('фізичний файл поза квотою');
    SetLength(Result,SizeInt(S.Size));
    S.ReadBuffer(Result[1],Length(Result));
  finally S.Free end;
end;

procedure Run;
var Physical,ELF:RawByteString;G:TELFGeometry;
begin
  if (ParamCount<>3) or
    (RawByteString(ParamStr(1))<>ModeBuild) or
    (ExtractFileExt(ParamStr(3))<>'.elf') then
    raise EAdaptiveCLI.Create(
      'виклик: sensd12mulpotikadaptive --зібрати-адаптивне-D5-множення програма.sens новий.elf');
  {$IF NOT (DEFINED(LINUX) OR DEFINED(WINDOWS))}
  raise EAdaptiveCLI.Create('потрібен Linux x86-64');
  {$ENDIF}
  {$IFNDEF CPUX86_64}
  raise EAdaptiveCLI.Create('потрібен x86-64');
  {$ENDIF}
  Physical:=ReadPhysical(ParamStr(2));
  ELF:=BuildAdaptiveD12MulStreamELF(Physical,'external/sens');
  PublishNewELF64(ParamStr(3),ELF,3,G);
  ReportUTF8('АДАПТИВНЕ-D5-IMUL-ГОТОВО elf-bytes='+IntToStr(G.FileBytes)+
    ' stdin=2xT5M-D12 stdout=T5M-D12-or-D24',False);
end;

begin
  try Run
  except on E:Exception do begin
    ReportUTF8('АДАПТИВНЕ-D5-IMUL-ВІДМОВА: '+UnicodeString(E.Message),True);
    ExitCode:=2;
  end end;
end.
