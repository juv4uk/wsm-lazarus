{ G6.192 / #848 — frontend D5:11010 one-pass evidence.
  Перевіряє старий двопрохідний шлях, новий frontend, незалежний context
  lowerer, побайтову тотожність ELF, реальне виконання та fail-closed
  негативи. Опційний benchmark зберігає raw samples і окрему медіану. }
program test_verifiedless;
{$mode objfpc}{$H+}{$codepage utf8}
uses SysUtils, Classes, BaseUnix, Unix, wsm.t5m, wsm.numericplane,
  wsm.domain, wsm.bind, wsm.wideir, wsm.wideirguard, wsm.elfgeometry,
  wsm.verifiedwidecontext, wsm.verifiedless, wsm.irwideless, wsm.irwidefront;

var
  Checks: Integer = 0;
  Root: String;
  Contexts: LongInt = 0;

function NowNanos: Int64;
var TV: TTimeVal;
begin
  fpgettimeofday(@TV, nil);
  Result := Int64(TV.tv_sec) * 1000000000 + Int64(TV.tv_usec) * 1000;
end;

function MedianMs(var S: array of Int64): Double;
var I, J: SizeInt; T: Int64;
begin
  for I := 0 to High(S) - 1 do
    for J := 0 to High(S) - 1 - I do
      if S[J] > S[J + 1] then begin T := S[J]; S[J] := S[J + 1]; S[J + 1] := T; end;
  Result := S[Length(S) div 2] / 1000000.0;
end;

procedure Check(Ok: Boolean; const Title: String);
begin
  Inc(Checks);
  if Ok then WriteLn('VL-OK   ', Title)
  else begin
    WriteLn('VL-ЗБІЙ ', Title);
    Halt(1);
  end;
end;

function PackedForm(const Items: array of RawByteString): RawByteString;
var W: TExactWords; I: SizeInt;
begin
  SetLength(W, Length(Items));
  for I := 0 to High(Items) do W[I] := Items[I];
  Result := EncodeT5M(W);
end;

function LessProgram(const LeftDec, RightDec: RawByteString): RawByteString;
var L, R: TExplicitNumeric;
begin
  L := ReadNumericPhysical(EncodeNumericDecimal(LeftDec, 12), 12);
  R := ReadNumericPhysical(EncodeNumericDecimal(RightDec, 12), 12);
  Result := PackedForm(['10', '11010', L.ExactBits, R.ExactBits, '01']);
end;

{ Машинний RunELF — HOST ТЕСТОВИЙ ВИКОНАВЕЦЬ; він ніколи не
  визначає закон D5 чи D1. Image — borrowed exact ELF bytes, Output —
  власні FPC-managed stdout bytes ЛИШЕ після успішного exit=0.
  Кожний виклик прибирає stdout/stderr і ELF навіть після помилки.
  1) Чому існування .out не є доказом успіху ELF?
  2) Чому stderr є частиною native свідка?
  3) Чому після exit=7 Output не можна повертати частково?
  4) Чому timeout=124 теж повинен бути відмовою?
  5) Чому shell rc — host-механіка, а не ратифікований D1? }
function RunELF(const Image: RawByteString; out Output: RawByteString): Boolean;
var Path, OutPath, ErrPath, Cmd: String; F: TFileStream;
    Status:LongInt; ErrEmpty:Boolean;
begin
  Result := False; Output := '';
  Path := '/tmp/vl-' + IntToStr(GetProcessID) + '-' + IntToStr(Checks) + '.elf';
  OutPath := Path + '.out';
  ErrPath := Path + '.err';
  { Однаковий PID/порядок тестів не повинен успадкувати старі свідки. }
  DeleteFile(OutPath); DeleteFile(ErrPath);
  try
    F := TFileStream.Create(Path, fmCreate);
    try
      if Length(Image) > 0 then F.WriteBuffer(Image[1], Length(Image));
    finally F.Free end;
    if fpChmod(Path, &755) <> 0 then Exit;
    Cmd := '/bin/sh -c ''timeout 10s "' + Path +
           '" > "' + OutPath + '" 2> "' + ErrPath + '"''';
    Status := fpSystem(PChar(Cmd));
    { Shell або native fault може створити .out ПЕРЕД fatal exit.
      Вимагаємо одночасно exit=0, stdout і stderr розміром 0. }
    if (Status <> 0) or (not FileExists(OutPath)) or
       (not FileExists(ErrPath)) then Exit;
    F:=TFileStream.Create(ErrPath,fmOpenRead or fmShareDenyWrite);
    try ErrEmpty:=F.Size=0; finally F.Free end;
    if not ErrEmpty then Exit;
    F := TFileStream.Create(OutPath, fmOpenRead or fmShareDenyWrite);
    try
      SetLength(Output, SizeInt(F.Size));
      if F.Size > 0 then F.ReadBuffer(Output[1], F.Size);
    finally F.Free end;
    Result:=True;
  finally
    DeleteFile(Path);
    DeleteFile(OutPath);
    DeleteFile(ErrPath);
  end;
end;

{ Відтворює попередній frontend-маршрут до інтеграції G6.192:
  перший pinned T5M/D2/WideIR допуск, потім legacy backend повністю
  повторює ці проходи. Це лише baseline-виконавець тесту/виміру.
  1) Чому baseline має дві окремі побудови WideIR?
  2) Чому exact pinned head перевіряється до legacy backend?
  3) Хто володіє локальними таблицями та IR після повернення?
  4) Чому цей helper не є production frontend чи новим законом? }
function BuildLegacyFrontendLess(const Prog:RawByteString):RawByteString;
var Tables:TDomainSet;IR:TWideIR;Stats:TWideIRGuardStats;
    Head:TWideIRNode;Geom:TELFGeometry;
begin
  LoadPinnedDomains(Root,Tables);
  BuildWideIR(Prog,Tables,IR);
  VerifyWideIRStructure(IR,Stats);
  if not ((Stats.Roots=1) and (Length(IR.Roots)=1) and
      (IR.Roots[0]=0) and (Stats.Nodes>=3) and (Length(IR.Nodes)>=3) and
      (IR.Nodes[0].Kind=wkList) and (IR.Nodes[0].ParentIndex=-1) and
      (IR.Nodes[0].RootIndex=0) and (IR.Nodes[0].Depth=0)) then
    raise Exception.Create('legacy frontend baseline: не пройшов D2/WideIR admission');
  Head:=IR.Nodes[1];
  if not ((Head.Kind=wkAtom) and Head.OwnWord and Head.HasPinnedKey and
      (Head.Width=5) and (Head.Bits='11010') and
      (Head.ParentIndex=0) and (Head.RootIndex=0) and
      (Head.ChildIndex=0) and (Head.Depth=1) and
      SameKey(Head.NarrowKey,ExactKey('11010'))) then
    raise Exception.Create('legacy frontend baseline: немає pinned D5:11010');
  Result:=BuildIRWideLessELF(Prog,Root);
  VerifySENSELF64(Result,Geom);
  if not ((Geom.Kind=3) and (Geom.Entry=120) and
      (Geom.FileBytes=Length(Result))) then
    raise Exception.Create('legacy frontend baseline: фінальна ELF-геометрія не пройшла');
end;

function BuildViaContext(const Prog: RawByteString): RawByteString;
var C: TVerifiedWideContext;
begin
  C := TVerifiedWideContext.Create(Prog, Root);
  try
    Inc(Contexts);
    Result := C.Lower(@LowerVerifiedLess);
  finally C.Free end;
end;

type TCase = record L, R, Truth: RawByteString; end;

var
  Prog, LegacyELF, FrontELF, ContextELF, OutBytes: RawByteString;
  Cases: array[0..4] of TCase;
  I: Integer;
  C: TVerifiedWideContext;
  OldNs, NewNs: array of Int64;
  T0: Int64; OldMs, NewMs: Double;
begin
  if ParamCount < 1 then Halt(64);
  Root := ParamStr(1);

  Cases[0].L := '1';   Cases[0].R := '2';   Cases[0].Truth := '1';
  Cases[1].L := '2';   Cases[1].R := '1';   Cases[1].Truth := '0';
  Cases[2].L := '-5';  Cases[2].R := '-5';  Cases[2].Truth := '0';
  Cases[3].L := '-9';  Cases[3].R := '0';   Cases[3].Truth := '1';
  Cases[4].L := '2047'; Cases[4].R := '-2048'; Cases[4].Truth := '0';

  for I := 0 to High(Cases) do begin
    Prog := LessProgram(Cases[I].L, Cases[I].R);
    { Усі три шляхи мають повертати ті самі байти: попередній frontend
      (2 проходи), новий one-pass frontend і незалежний context lowerer. }
    LegacyELF := BuildLegacyFrontendLess(Prog);
    FrontELF := BuildVerifiedWideELF(Prog, Root);
    ContextELF := BuildViaContext(Prog);
    Check(FrontELF = LegacyELF,
      'менше?(' + Cases[I].L + ',' + Cases[I].R + '): frontend побайтово ідентичний legacy');
    Check(ContextELF = LegacyELF,
      'менше?(' + Cases[I].L + ',' + Cases[I].R + '): context побайтово ідентичний legacy');
    Check(FrontELF = BuildIRWideLessELF(Prog, Root),
      'менше?(' + Cases[I].L + ',' + Cases[I].R + '): збіг і з прямим backend');
    if RunELF(FrontELF, OutBytes) then
      Check(OutBytes = PackedForm([Cases[I].Truth]),
        'менше?(' + Cases[I].L + ',' + Cases[I].R + '): ELF64 виконався, D1=' + Cases[I].Truth)
    else
      Check(False, 'менше?(' + Cases[I].L + ',' + Cases[I].R + '): ELF64 не запустився');
  end;

  { Кожна програма — СВІЙ контекст; жодного перенесення IR між ними. }
  Check(Contexts = Length(Cases), 'контекст створено рівно по одному на програму');

  { Негативи спільного frontend: неканонічний фізичний кадр та
    canonical D2 із зайвим аргументом D5:11010. Нижній lowerer мусить
    fail-closed, навіть якщо pinned голова коректна. }
  Prog := LessProgram('1', '2');
  try
    FrontELF := BuildVerifiedWideELF(Prog + #0, Root);
    Check(False, 'frontend прийняв неканонічний T5M');
  except
    on E: Exception do Check(True, 'frontend відхилив неканонічний T5M');
  end;
  try
    FrontELF := BuildVerifiedWideELF(
      PackedForm(['10','11010','0','0','0','01']),Root);
    Check(False, 'frontend прийняв третій D5:11010 аргумент');
  except
    on E: Exception do Check(True, 'frontend нижній рівень відхилив третій аргумент');
  end;
  { Незалежні негативи для арності та точного домену двох листків. }
  try
    FrontELF := BuildVerifiedWideELF(
      PackedForm(['10','11010','000000000001','01']),Root);
    Check(False, 'frontend прийняв лише один D5:11010 аргумент');
  except
    on E: Exception do Check(True, 'frontend відхилив недостатню арність');
  end;
  try
    FrontELF := BuildVerifiedWideELF(
      PackedForm(['10','11010','000000000000000000000001',
                         '000000000000000000000010','01']),Root);
    Check(False, 'frontend прийняв D24 замість D12 у D5:11010');
  except
    on E: Exception do Check(True, 'frontend відхилив D24 листки');
  end;
  try
    FrontELF := BuildVerifiedWideELF(
      PackedForm(['10','11010','0','1','01']),Root);
    Check(False, 'frontend прийняв D1 замість D12 у D5:11010');
  except
    on E: Exception do Check(True, 'frontend відхилив D1 листки');
  end;
  try
    ContextELF := BuildViaContext(Prog + #0);
    Check(False, 'контекст прийняв неканонічний T5M');
  except
    on E: Exception do Check(True, 'context відхилив неканонічний T5M');
  end;

  try
    ContextELF := BuildViaContext(PackedForm(['10', '01000', '0', '01']));
    Check(False, 'чужа голова D5:01000 прийнята менше?-нижнім рівнем');
  except
    on E: EVerifiedLessError do Check(True, 'відмова нижнього рівня: чужа голова');
  end;

  try
    C := TVerifiedWideContext.Create(Prog, Root + '/немає');
    try C.Lower(@LowerVerifiedLess); finally C.Free end;
    Check(False, 'недоступні pinned-таблиці прийнято');
  except
    on E: Exception do Check(True, 'відмова: pinned-таблиці недоступні');
  end;

  { Обірваний кадр: програма без закриваючого D2. }
  try
    ContextELF := BuildViaContext(PackedForm(['10', '11010', '0', '0']));
    Check(False, 'обірваний D2-кадр прийнято');
  except
    on E: Exception do Check(True, 'відмова: обірваний D2-кадр');
  end;

  { Два реальні host executable-негативи: обидва створюють stdout,
    отже старий "існує .out" тест помилково вважав би їх успішними.
    Ці fixtures НЕ є SENS source і ніколи не йдуть у compiler. }
  Check(not RunELF('#!/bin/sh'+#10+'printf bad'+#10+'exit 7'+#10,
        OutBytes),'виконуваний файл зі stdout та exit=7 відхилено');
  Check(OutBytes='','після exit=7 немає часткового machine stdout');
  Check(not RunELF('#!/bin/sh'+#10+'printf bad'+#10+
        'printf error >&2'+#10+'exit 0'+#10,OutBytes),
        'виконуваний файл зі stdout і stderr відхилено');
  Check(OutBytes='','після stderr немає часткового machine stdout');

  { ВИМІР: точний старий frontend+backend (дві побудови WideIR)
    проти нового frontend (одна побудова). Це host wall-clock, не CPU cycles. }
  if (ParamCount = 2) and (ParamStr(2) = '--measure') then begin
    Prog := LessProgram('1', '2');
    WriteLn('VL-ВИМІР повторів=200 програма=менше?(1,2)');
    SetLength(OldNs, 200); SetLength(NewNs, 200);
    for I := 0 to 199 do begin
      T0 := NowNanos; LegacyELF := BuildLegacyFrontendLess(Prog);
      OldNs[I] := NowNanos - T0;
      T0 := NowNanos; FrontELF := BuildVerifiedWideELF(Prog, Root);
      NewNs[I] := NowNanos - T0;
      if FrontELF <> LegacyELF then begin
        WriteLn('VL-ЗБІЙ вимір: legacy/frontend ELF розійшлися на повторі ', I);
        Halt(1);
      end;
    end;
    { Зберігаємо всі raw samples: медіана без сирих значень недостатня
      для перевірки розкиду й відтворення виміру. }
    Write('VL-RAW legacy_ns=');
    for I:=0 to High(OldNs) do begin
      if I>0 then Write(',');
      Write(OldNs[I]);
    end;
    Write(' frontend_ns=');
    for I:=0 to High(NewNs) do begin
      if I>0 then Write(',');
      Write(NewNs[I]);
    end;
    WriteLn;
    OldMs := MedianMs(OldNs); NewMs := MedianMs(NewNs);
    WriteLn(Format('VL-ЧАС legacy_2pass=%.3f мс frontend_1pass=%.3f мс ratio=%.3f',
      [OldMs, NewMs, OldMs / NewMs]));
  end;

  WriteLn('VL-PASS checks=', Checks);
end.
