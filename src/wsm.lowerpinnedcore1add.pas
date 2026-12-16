{ G6.135 / G6.141 — AOT спеціалізація ДВОХ справжніх двоаргументних визначень
  pinned lib/core1.sens. Pascal НЕ містить його бібліотечного тіла:
  фізичний D4 DEFINE/LAMBDA/D5 body читається з upstream T5M.
  Тільки перевірена підстановка двох exact W12 даних у вихідну D5
  форму, далі — спільний BuildVerifiedWideELF, без власного emitter.

  RepoRoot/LeftPhysical/RightPhysical позичені; Result — окремі owned
  ELF64 або T5M байти. Всі TFileStream, TD2Document та Core1 runtime
  звільняються в finally. Жодного текстового dispatch за проєкцією.
  1) Чому тільки pinned фізичне DEFINE/LAMBDA, а не .lisp текст?
  2) Як доведено відповідність порядку двох D7 параметрів?
  3) Хто допустить D5 та numeric overflow після спеціалізації?
  4) Чим runtime Core1 відрізняється від незалежного SENS REPL oracle?
  5) Чому це не загальний компілятор всіх 129 визначень? }
unit wsm.lowerpinnedcore1add;
{$mode objfpc}{$H+}
interface
uses SysUtils;
type ELowerPinnedCore1AddError=class(Exception);
function BuildPinnedCore1AddELF(const RepoRoot:String;
  const LeftPhysical,RightPhysical:RawByteString):RawByteString;
function PinnedD5AddCall(const RepoRoot:String;
  const LeftPhysical,RightPhysical:RawByteString):RawByteString;
function BuildPinnedCore1SubELF(const RepoRoot:String;
  const LeftPhysical,RightPhysical:RawByteString):RawByteString;
function PinnedD5SubCall(const RepoRoot:String;
  const LeftPhysical,RightPhysical:RawByteString):RawByteString;
implementation
uses wsm.t5m,wsm.numericplane,wsm.numericadd,wsm.numericsub,
     wsm.irwidefront,wsm.elfd12promote,wsm.elfgeometry,
     wsm.domain,wsm.bind,wsm.wideir,wsm.wideirguard;
const MaxCore1Bytes=4*1024*1024;
procedure Need(OK:Boolean;const Why:String);
begin
  if not OK then raise ELowerPinnedCore1AddError.Create(Why);
end;

{ Обидва операнди — лише канонічні одноатомні D12; wider результати
  вирішує вже злитий WideIR numeric backend за pinned законом. }
function NumericBits(const Physical:RawByteString):RawByteString;
var Words:TExactWords;Numeric:TExplicitNumeric;
begin
  Need(Length(Physical)>0,'порожній D12 аргумент');
  DecodeT5M(Physical,Words);
  Need((Length(Words)=1) and (Length(Words[0])=12) and
       (EncodeT5M(Words)=Physical),'потрібен один canonical D12 атом');
  Numeric:=ReadNumericPhysical(Physical,12);
  Need((Numeric.DomainWidth=12) and
       (Numeric.ExactBits=Words[0]),'порушено точну D12 ідентичність');
  Result:=Words[0];
end;


{ Обидва операнди — лише канонічні одноатомні D12; wider результати
  вирішує чинний numeric backend за pinned D5 законом. }
function NumericBits(const Physical:RawByteString):RawByteString;
var Words:TExactWords;Numeric:TExplicitNumeric;
begin
  Need(Length(Physical)>0,'порожній D12 аргумент');
  DecodeT5M(Physical,Words);
  Need((Length(Words)=1) and (Length(Words[0])=12) and
       (EncodeT5M(Words)=Physical),'потрібен один canonical D12 атом');
  Numeric:=ReadNumericPhysical(Physical,12);
  Need((Numeric.DomainWidth=12) and
       (Numeric.ExactBits=Words[0]),'порушено точну D12 ідентичність');
  Result:=Words[0];
end;

{ Admission для двох резидентних D5-примітивів. D5:01010/01011
  береться лише з pinned доменної таблиці, а не з пошуку вигаданої
  DEFINE/LAMBDA у core1.sens. WideIR перебудовується з фізичного
  T5M виразу та перевіряє точні D5/D12 координати до codegen. }
procedure AdmitPinnedD5Binary(const RepoRoot:String;
  const LeftPhysical,RightPhysical,ExpectedHead:RawByteString;
  out ProgramPhysical,Authority,L,R:RawByteString);
var W:TExactWords;Tables:TDomainSet;IR:TWideIR;Stats:TWideIRGuardStats;
begin
  ProgramPhysical:='';Authority:='';L:='';R:='';
  Need((ExpectedHead='01010') or (ExpectedHead='01011'),
    'непідтриманий фізичний D5 профіль');
  Need((RepoRoot<>'') and (Length(RepoRoot)<=4096),
    'потрібен корінь робочого дерева pinned SENS');
  L:=NumericBits(LeftPhysical);R:=NumericBits(RightPhysical);
  SetLength(W,5);
  W[0]:='10';W[1]:=ExpectedHead;W[2]:=L;W[3]:=R;W[4]:='01';
  ProgramPhysical:=EncodeT5M(W);
  Authority:=RawByteString(IncludeTrailingPathDelimiter(
    ExpandFileName(RepoRoot))+'external/sens');
  LoadPinnedDomains(String(Authority),Tables);
  BuildWideIR(ProgramPhysical,Tables,IR);
  VerifyWideIRStructure(IR,Stats);
  Need((Stats.Roots=1) and (Stats.Nodes=4) and
       (Stats.PhysicalLeaves=3) and (Stats.OpaqueLeaves=2) and
       (Length(IR.Roots)=1) and (IR.Roots[0]=0) and
       (Length(IR.Nodes)=4),
       'спеціалізований D5 не є повною WideIR формою');
  Need((IR.Nodes[1].HasPinnedKey) and (IR.Nodes[1].Width=5) and
       (IR.Nodes[1].Bits=ExpectedHead) and
       (IR.Nodes[2].Width=12) and (IR.Nodes[3].Width=12) and
       (IR.Nodes[2].Bits=L) and (IR.Nodes[3].Bits=R),
       'exact pinned D5/D12 вузли спеціалізації не збіглися');
end;

function BuildPinnedCore1BinaryELF(const RepoRoot:String;
  const LeftPhysical,RightPhysical,ExpectedHead:RawByteString):RawByteString;
var L,R,ProgramPhysical,Sum,Authority:RawByteString;
    SumWords:TExactWords;Geometry:TELFGeometry;
begin
  Result:='';
  AdmitPinnedD5Binary(RepoRoot,LeftPhysical,RightPhysical,ExpectedHead,
    ProgramPhysical,Authority,L,R);
  if ExpectedHead='01010' then
    Sum:=AddNumericPhysical(LeftPhysical,RightPhysical,12)
  else
    Sum:=SubtractNumericPhysical(LeftPhysical,RightPhysical,12);
  DecodeT5M(Sum,SumWords);
  Need((Length(SumWords)=1) and (EncodeT5M(SumWords)=Sum),
    'результат D5 має бути одним canonical фізичним атомом');
  if Length(SumWords[0])=12 then
    Result:=BuildVerifiedWideELF(ProgramPhysical,Authority)
  else if (Length(SumWords[0])=24) and (ExpectedHead='01010') then
    Result:=BuildD12PromotedAddELF(LeftPhysical,RightPhysical)
  else if (Length(SumWords[0])=24) and (ExpectedHead='01011') then
    Result:=BuildVerifiedWideELF(ProgramPhysical,Authority)
  else raise ELowerPinnedCore1AddError.Create(
    'числова драбина потребує ще не підтриманого native backend');
  VerifySENSELF64(Result,Geometry);
  Need((Geometry.Kind=3) and (Geometry.Entry=120) and
       (Geometry.FileBytes=Length(Result)),
       'не отримано перевірений виконуваний ELF64 PIE');
end;

{ Це pinned D5 runtime witness, не Core1 DEFINE/LAMBDA closure:
  повний фізичний вираз допускається через WideIR, після чого
  застосовується чинний numeric backend. Native ELF виконують окремо;
  незалежний upstream SENS REPL oracle не підмінюється цим адаптером. }
function PinnedD5BinaryCall(const RepoRoot:String;
  const LeftPhysical,RightPhysical,ExpectedHead:RawByteString):RawByteString;
var ProgramPhysical,Authority,L,R:RawByteString;Words:TExactWords;
begin
  AdmitPinnedD5Binary(RepoRoot,LeftPhysical,RightPhysical,ExpectedHead,
    ProgramPhysical,Authority,L,R);
  if ExpectedHead='01010' then
    Result:=AddNumericPhysical(LeftPhysical,RightPhysical,12)
  else
    Result:=SubtractNumericPhysical(LeftPhysical,RightPhysical,12);
  DecodeT5M(Result,Words);
  Need((Length(Words)=1) and (EncodeT5M(Words)=Result),
    'D5 runtime witness не повернув canonical T5M атом');
end;

function BuildPinnedCore1AddELF(const RepoRoot:String;
  const LeftPhysical,RightPhysical:RawByteString):RawByteString;
begin
  Result:=BuildPinnedCore1BinaryELF(RepoRoot,LeftPhysical,RightPhysical,'01010');
end;

function BuildPinnedCore1SubELF(const RepoRoot:String;
  const LeftPhysical,RightPhysical:RawByteString):RawByteString;
begin
  Result:=BuildPinnedCore1BinaryELF(RepoRoot,LeftPhysical,RightPhysical,'01011');
end;

function PinnedD5AddCall(const RepoRoot:String;
  const LeftPhysical,RightPhysical:RawByteString):RawByteString;
begin
  Result:=PinnedD5BinaryCall(RepoRoot,LeftPhysical,RightPhysical,'01010');
end;

function PinnedD5SubCall(const RepoRoot:String;
  const LeftPhysical,RightPhysical:RawByteString):RawByteString;
begin
  Result:=PinnedD5BinaryCall(RepoRoot,LeftPhysical,RightPhysical,'01011');
end;
end.
