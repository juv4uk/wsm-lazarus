{ sensd5wasm --wasi-D5 вхід.sens вихід.wasm — вкладений D5-вираз у WASI Preview 1 модуль (див. wsm.wasmemit). }
program sensd5wasm;
{$mode objfpc}{$H+}{$codepage utf8}
uses SysUtils,Classes,wsm.utf8host,wsm.wasmemit;
var F:TFileStream;S,M:RawByteString;
begin
  try
    if (ParamCount<>3) or (ParamStr(1)<>'--wasi-D5') or (ExtractFileExt(ParamStr(3))<>'.wasm') then begin
      WriteLn(StdErr,'Використання: sensd5wasm --wasi-D5 вхід.sens вихід.wasm');Halt(2) end;
    if FileExists(ParamStr(3)) then raise Exception.Create('вихідний файл уже існує');
    F:=TFileStream.Create(ParamStr(2),fmOpenRead or fmShareDenyWrite);
    try SetLength(S,F.Size);if F.Size>0 then F.ReadBuffer(S[1],F.Size) finally F.Free end;
    M:=BuildWasiD5Module(S);
    F:=TFileStream.Create(ParamStr(3),fmCreate);
    try F.WriteBuffer(M[1],Length(M)) finally F.Free end;
    WriteLn('WASI-D5-ГОТОВО байтів=',Length(M));
  except on E:Exception do begin WriteLn(StdErr,'WASI-D5-ПОМИЛКА: ',E.Message);Halt(1) end end;
end.
