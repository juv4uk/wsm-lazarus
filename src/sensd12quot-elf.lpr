{ G6.78 — нативний компілятор обмеженої фізичної частки D12:
  тільки два рівні додатні ненульові D12, лише packed .sens.
  Результат під час запуску ELF обчислює CQO+IDIV, не FPC.
  Не перетворює D7/ukr назви на прихований dispatch. }
program sensd12quot_elf;
{$mode objfpc}{$H+}{$codepage utf8}
uses SysUtils,Classes,wsm.elfd12quot,wsm.elfpublish,wsm.elfgeometry;
const
  ModeQuot:RawByteString='--'+#$D1#$87#$D0#$B0#$D1#$81#$D1#$82#$D0#$BA#$D0#$B0+'-D12';

function ReadAtom(const Path:String):RawByteString;
var F:TFileStream;
begin
  if ExtractFileExt(Path)<>'.sens' then
    raise ED12QuotELFError.Create('потрібен фізичний .sens');
  F:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
  try
    if (F.Size<1) or (F.Size>64) then
      raise ED12QuotELFError.Create('неприпустима довжина D12 файлу');
    SetLength(Result,SizeInt(F.Size));
    F.ReadBuffer(Result[1],Length(Result));
  finally F.Free end;
end;

{ Path: позичена host адреса, Result: owned physical T5M з exact W12.
  1) Чому відсікаємо .lisp? 2) Чому довжина байтів не визначає домен?
  3) Хто звільняє TFileStream? }
procedure WriteStatus(const Geometry:TELFGeometry);
var Bytes:RawByteString;Stream:THandleStream;
begin
  Bytes:=RawByteString(UTF8Encode(UnicodeString('ELF-D12-ГОТОВО байтів=')))+
    IntToStr(Geometry.FileBytes)+
    RawByteString(UTF8Encode(UnicodeString(' тип=')))+IntToStr(Geometry.Kind)+
    ' machine-cqo-idiv=1 stdout=T5M'+#10;
  Stream:=THandleStream.Create(TextRec(Output).Handle);
  try Stream.WriteBuffer(Bytes[1],Length(Bytes));
  finally Stream.Free end;
end;

procedure Run;
var Image,LeftPhysical,RightPhysical:RawByteString;
    Geometry:TELFGeometry;
begin
  if (ParamCount<>4) or
     (RawByteString(ParamStr(1))<>ModeQuot) or
     (ExtractFileExt(ParamStr(4))<>'.elf') then
    raise ED12QuotELFError.Create(
      'виклик: sensd12quot_elf --частка-D12 ліве.sens праве.sens новий.elf');
  {$IF NOT (DEFINED(LINUX) OR DEFINED(WINDOWS))}
  raise ED12QuotELFError.Create('потрібен Linux x86-64');
  {$ENDIF}
  {$IFNDEF CPUX86_64}
  raise ED12QuotELFError.Create('потрібен x86-64');
  {$ENDIF}
  LeftPhysical:=ReadAtom(ParamStr(2));
  RightPhysical:=ReadAtom(ParamStr(3));
  Image:=BuildD12QuotELF(LeftPhysical,RightPhysical);
  { Верифікатор і атомарний no-clobber publisher уже існують. }
  PublishNewELF64(ParamStr(4),Image,3,Geometry);
  { Увесь успішний статус також видаємо точними UTF-8 байтами;
    числові поля — host метадані ELF, не D12 проєкція. }
  WriteStatus(Geometry);
end;

{ Помилки: пряма UTF-8 публікація в позичений stderr handle,
  без системного AnsiString conversion у WriteLn. }
procedure WriteError(const Why:String);
var Bytes:RawByteString; Stream:THandleStream;
begin
  Bytes:=RawByteString(UTF8Encode(UnicodeString('ELF-D12-ВІДМОВА: ')))+
    RawByteString(UTF8Encode(UnicodeString(Why)))+#10;
  Stream:=THandleStream.Create(TextRec(ErrOutput).Handle);
  try Stream.WriteBuffer(Bytes[1],Length(Bytes));
  finally Stream.Free end;
end;
begin
  try Run
  except on E:Exception do begin
    WriteError(E.Message);
    ExitCode:=2;
  end end;
end.

{ Image — власні managed ELF байти; PublishNewELF64 володіє
  приватним тимчасовим inode й не переписує наявний ELF.
  Зовнішній формат відповіді після справжнього запуску — тільки T5M,
  а не текст. 1) Хто перевіряє ET_DYN? 2) Чому немає D5 alias?
  3) Де відхиляється D12→D24? 4) Чим codegen відрізняється від evaluator? }
