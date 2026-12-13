{ Людський вираз -> фізичний .sens для вкладених D5-дерев.
  Вхід — .lisp українською: (додати (відняти 4 7) 7). Імена функцій беруться ЛИШЕ з pinned
  SENS (wsm.ukroundtrip: ім'я -> фізичне слово); власного реєстру законів тут немає.
  Десяткові літерали — точні знакові слова D12 (12 біт, доповнення до двох).
  Форма дерева та сама, що в scripts/test-irarithderevo.pas: D2:10, слово W5, два дочірні
  піддерева, D2:01. Допустимість функції й форми остаточно перевіряє компілятор. }
program sensukrvyraz;
{$mode objfpc}{$H+}{$codepage utf8}
uses SysUtils, Classes, wsm.utf8host, wsm.t5m, wsm.bind, wsm.ukroundtrip;

var
  Src: RawByteString;
  Pos: SizeInt;
  Words: TExactWords;
  Tables: TDomainSet;
  Longs: TLongProjection;

procedure Fail(const Why: String);
begin raise Exception.Create(Why) end;

procedure Push(const W: RawByteString);
begin SetLength(Words, Length(Words)+1); Words[High(Words)] := W end;

procedure SkipSpace;
begin while (Pos <= Length(Src)) and (Src[Pos] in [#9,#10,#13,' ']) do Inc(Pos) end;

function Atom: RawByteString;
var Start: SizeInt;
begin
  SkipSpace; Start := Pos;
  while (Pos <= Length(Src)) and not (Src[Pos] in [#9,#10,#13,' ','(',')']) do Inc(Pos);
  Result := Copy(Src, Start, Pos-Start);
  if Result = '' then Fail('очікувався атом на позиції '+IntToStr(Start));
end;

function IsInteger(const S: RawByteString): Boolean;
var I: SizeInt;
begin
  Result := S <> '';
  for I := 1 to Length(S) do
    if not ((S[I] in ['0'..'9']) or ((I = 1) and (S[I] = '-') and (Length(S) > 1))) then Result := False;
end;

function Bits12(V: Int64): RawByteString;
var I: Integer;
begin
  if (V < -2048) or (V > 2047) then Fail('літерал поза D12 [-2048..2047]: '+IntToStr(V));
  if V < 0 then V := V + 4096;
  SetLength(Result, 12);
  for I := 12 downto 1 do begin
    if (V and 1) <> 0 then Result[I] := '1' else Result[I] := '0';
    V := V shr 1;
  end;
end;

function NameWord(const Name: RawByteString): RawByteString;
var Phys: RawByteString; W: TExactWords;
begin
  Phys := UkrainianToPhysical(Name, Tables, Longs);
  DecodeT5M(Phys, W);
  if (Length(W) <> 1) or (Length(W[0]) <> 5) then
    Fail('ім''я '+Name+' не є одним 5-бітним словом D5');
  Result := W[0];
end;

procedure Expr(Depth: Integer);
var A: RawByteString;
begin
  if Depth > 64 then Fail('вкладеність понад 64');
  SkipSpace;
  if Pos > Length(Src) then Fail('обірваний вираз');
  if Src[Pos] = '(' then begin
    Inc(Pos); Push('10');
    Push(NameWord(Atom));
    Expr(Depth+1); Expr(Depth+1);
    SkipSpace;
    if (Pos > Length(Src)) or (Src[Pos] <> ')') then Fail('очікувалась ) — потрібні рівно два операнди');
    Inc(Pos); Push('01');
  end else begin
    A := Atom;
    if not IsInteger(A) then Fail('атом-операнд має бути цілим літералом D12: '+A);
    Push(Bits12(StrToInt64(A)));
  end;
end;

procedure Run;
var F: TFileStream; Phys: RawByteString;
begin
  if ParamCount <> 3 then Fail('Використання: sensukrvyraz --пакувати-вираз-D5 вхід.lisp вихід.sens');
  if (ExtractFileExt(ParamStr(2)) <> '.lisp') or (ExtractFileExt(ParamStr(3)) <> '.sens') then
    Fail('потрібні вхід.lisp та вихід.sens');
  if FileExists(ParamStr(3)) then Fail('вихідний файл уже існує');
  F := TFileStream.Create(ParamStr(2), fmOpenRead or fmShareDenyWrite);
  try SetLength(Src, F.Size); if F.Size > 0 then F.ReadBuffer(Src[1], F.Size) finally F.Free end;
  if (Length(Src) >= 3) and (Copy(Src,1,3) = #$EF#$BB#$BF) then Delete(Src,1,3);
  LoadPinnedDomains('external/sens', Tables);
  LoadPinnedLongProjection('external/sens', Tables, Longs);
  Pos := 1; Expr(0); SkipSpace;
  if Pos <= Length(Src) then Fail('зайвий текст після виразу');
  Phys := EncodeT5M(Words);
  F := TFileStream.Create(ParamStr(3), fmCreate);
  try F.WriteBuffer(Phys[1], Length(Phys)) finally F.Free end;
  WriteLn('ВИРАЗ-D5-ПАКОВАНО слів=', Length(Words), ' байтів=', Length(Phys));
end;

begin
  try Run except on E: Exception do begin WriteLn(StdErr, 'ВИРАЗ-D5-ПОМИЛКА: ', E.Message); Halt(2) end end;
end.
