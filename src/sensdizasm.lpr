{ sensdizasm вхід.elf — показати машинний код SENS-програми (аналог `disassemble` у SBCL).
  Показує інструкції від точки входу до кінця образу; дані в кінці друкуються як `.byte`. }
program sensdizasm;
{$mode objfpc}{$H+}{$codepage utf8}
uses SysUtils,Classes,wsm.utf8host,wsm.x64disasm;
var F:TFileStream; Img:RawByteString; L:TDisLines; I,J,Entry,BaseV:SizeInt; E:QWord; Kind:Word; B:String;
function LE(Pos,Count:SizeInt):QWord;
var K:SizeInt;
begin Result:=0; for K:=Count-1 downto 0 do Result:=(Result shl 8) or Byte(Img[Pos+K+1]) end;
begin
  try
    if ParamCount<>1 then begin WriteLn(StdErr,'Використання: sensdizasm вхід.elf'); Halt(2) end;
    F:=TFileStream.Create(ParamStr(1),fmOpenRead or fmShareDenyWrite);
    try SetLength(Img,F.Size); if F.Size>0 then F.ReadBuffer(Img[1],F.Size) finally F.Free end;
    if (Length(Img)<120) or (Copy(Img,1,4)<>#$7F'ELF') or (Img[5]<>#2) then raise Exception.Create('не ELF64');
    Kind:=LE(16,2); E:=LE(24,8); BaseV:=0; if Kind=2 then BaseV:=$400000;
    Entry:=SizeInt(E-QWord(BaseV));
    L:=DisassembleX64(Img,QWord(BaseV),Entry);
    for I:=0 to High(L) do begin
      B:=''; for J:=1 to L[I].Len do B:=B+LowerCase(IntToHex(Byte(Img[L[I].Offset+J]),2))+' ';
      WriteLn(LowerCase(IntToHex(QWord(BaseV)+QWord(L[I].Offset),6)),':  ',B+StringOfChar(' ',24-Length(B)),L[I].Text);
    end;
  except on Ex:Exception do begin WriteLn(StdErr,'ДИЗАСМ-ПОМИЛКА: ',Ex.Message); Halt(1) end end;
end.
