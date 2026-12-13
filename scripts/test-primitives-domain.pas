{ Нативний доказ: примітиви й спеціальні форми Core1 мають ТОЧНІ
  доменні ідентичності в pinned SENS, а не SID8.
  Очікувані ключі нижче — незалежний свідок, звірений із pinned таблицями
  (d3/d4/d5); це не реєстр законів і не диспетчер. Семантика належить SENS.
  Старі 8-бітні SID (00000100 тощо) мусять бути відхилені як не-ключі. }
program test_primitives_domain;
{$mode objfpc}{$H+}{$codepage utf8}
uses wsm.utf8host, SysUtils, Classes, wsm.domain;

type
  TWitness = record
    Width: Byte;
    Name: RawByteString;   { ук-проєкція, як у pinned таблиці }
    Bits: RawByteString;   { точний двійковий ключ домену }
  end;

const
  Witnesses: array[0..9] of TWitness = (
    (Width:3; Name:'як-є';       Bits:'001'),   { quote }
    (Width:3; Name:'атом?';      Bits:'010'),   { atom? }
    (Width:3; Name:'решта';      Bits:'011'),   { cdr }
    (Width:3; Name:'перше';      Bits:'100'),   { car }
    (Width:3; Name:'тотожне?';   Bits:'101'),   { eq? }
    (Width:3; Name:'за-умовою';  Bits:'110'),   { cond }
    (Width:3; Name:'сполучити';  Bits:'111'),   { cons }
    (Width:4; Name:'функція';    Bits:'0010'),  { lambda }
    (Width:4; Name:'визначити';  Bits:'0011'),  { define }
    (Width:5; Name:'мітка';      Bits:'00100')  { label }
  );

var
  I, Checks: Integer;
  Cache: array[1..5] of TDomainTable;
  Loaded: array[1..5] of Boolean;

procedure Require(Ok: Boolean; const Text: String);
begin
  if not Ok then begin
    WriteLn(StdErr, 'PRIMITIVES-FAIL ', Text);
    Halt(1);
  end;
end;

function ReadFile(const Path: String): RawByteString;
var F: TFileStream;
begin
  F := TFileStream.Create(Path, fmOpenRead);
  try
    SetLength(Result, F.Size);
    if F.Size > 0 then F.ReadBuffer(Result[1], F.Size);
  finally F.Free; end;
end;

function Table(Width: Byte): TDomainTable;
begin
  if not Loaded[Width] then begin
    LoadDomainTable(ReadFile('external/sens/lib/domains/d' +
      IntToStr(Width) + '.lisp'), Width, Cache[Width]);
    Loaded[Width] := True;
  end;
  Result := Cache[Width];
end;

var
  K: TDomainKey;
  Row: TDomainRow;
  Rejected: Boolean;
begin
  Checks := 0;
  FillChar(Loaded, SizeOf(Loaded), 0);
  for I := Low(Witnesses) to High(Witnesses) do begin
    Require(UkrainianKey(Table(Witnesses[I].Width), Witnesses[I].Name, K),
      'немає в pinned домені: ' + String(Witnesses[I].Name));
    Require(K.Width = Witnesses[I].Width,
      'ширина ' + String(Witnesses[I].Name));
    Require(KeyBits(K) = Witnesses[I].Bits,
      'ключ ' + String(Witnesses[I].Name) + ' = ' + String(KeyBits(K)));
    { Зворотний шлях: ключ → той самий рядок таблиці. }
    Require(DomainRowByKey(Table(Witnesses[I].Width), K, Row) and
      (Row.Ukrainian = Witnesses[I].Name),
      'зворотний пошук ' + String(Witnesses[I].Name));
    Inc(Checks);
  end;
  { Ширина є частиною тотожності: той самий payload в іншому домені — інша
    ідентичність (D3 001 ≠ D4 0001 ≠ D5 00001). }
  Require(not SameKey(ExactKey('001'), ExactKey('0001')),
    'ширина мусить розрізняти домени');
  Inc(Checks);
  { Старі 8-бітні SID не є точним доменним ключем жодного з цих доменів. }
  Rejected := False;
  try
    if UkrainianKey(Table(3), '00000100', K) then Rejected := False
    else Rejected := True;
  except on EDomainError do Rejected := True; end;
  Require(Rejected, 'SID8 00000100 прийнято як ім''я примітива');
  Inc(Checks);
  WriteLn('PRIMITIVES-OK перевірок=', Checks,
    ' D3(7 примітивів/форм)+D4(функція,визначити)+D5(мітка); SID8 відхилено');
end.
