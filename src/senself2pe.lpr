program senself2pe;
{$mode objfpc}{$H+}{$codepage utf8}
uses SysUtils,Classes,wsm.utf8host,wsm.elf2pe;
function ReadAll(const P:String):RawByteString;
var F:TFileStream;
begin
  F:=TFileStream.Create(P,fmOpenRead or fmShareDenyWrite);
  try SetLength(Result,F.Size); if F.Size>0 then F.ReadBuffer(Result[1],F.Size) finally F.Free end;
end;
var Pe:RawByteString; F:TFileStream; Loose:Boolean; Shift:Integer=0;
begin
  try
    Loose:=(ParamCount=3) and (ParamStr(1)='--будь-який');
    if (ParamCount<>2) and not Loose then begin
      WriteLn(StdErr,'Використання: senself2pe [--будь-який] вхід.elf вихід.exe'); Halt(2) end;
    if Loose then Inc(Shift);
    Pe:=ConvertELF64ToPE64(ReadAll(ParamStr(1+Shift)),Loose);
    if FileExists(ParamStr(2+Shift)) then raise Exception.Create('вихідний файл уже існує');
    F:=TFileStream.Create(ParamStr(2+Shift),fmCreate);
    try F.WriteBuffer(Pe[1],Length(Pe)) finally F.Free end;
    WriteLn('ELF-PE-ГОТОВО байтів=',Length(Pe));
  except on E:Exception do begin WriteLn(StdErr,'ELF-PE-ПОМИЛКА: ',E.Message); Halt(1) end end;
end.
