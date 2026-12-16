{ G6.135 / G6.141 — AOT lowering двох точних D5 числових примітивів.
  D5:01010 і D5:01011 — резидентні ідентичності домену, а не окремі
  двоаргументні D4 DEFINE/LAMBDA обгортки у core1.sens.
  Фізичний Core1 перевіряється як canonical pinned T5M/D2; викличність
  D5 підтверджує pinned D5-таблиця й WideIR. Runtime parity використовує
  EvaluateExpression над тим самим фізичним D5 виразом — без D7-іменного
  dispatch і без дублювання числового закону в Pascal.

  RepoRoot/LeftPhysical/RightPhysical позичені; Result — окремі owned
  ELF64 або T5M байти. TFileStream, TD2Document та Core1 runtime
  звільняються в finally. Жодного текстового dispatch за проєкцією.
  1) Чому D5 викличність доводиться pinned таблицею, а не назвою?
  2) Де WideIR перевіряє точні D5/D12 вузли?
  3) Хто визначає signed overflow та наступну ширину?
  4) Чому Core1 runtime не замінює незалежний SENS REPL oracle?
  5) Чому це ще не загальний компілятор усіх 129 визначень? }
unit wsm.lowerpinnedcore1add;
{$mode objfpc}{$H+}{$codepage utf8}
interface
uses SysUtils;
type ELowerPinnedCore1AddError=class(Exception);
function BuildPinnedCore1AddELF(const RepoRoot:String;
  const LeftPhysical,RightPhysical:RawByteString):RawByteString;
function PinnedCore1AddCall(const RepoRoot:String;
  const LeftPhysical,RightPhysical:RawByteString):RawByteString;
function BuildPinnedCore1SubELF(const RepoRoot:String;
  const LeftPhysical,RightPhysical:RawByteString):RawByteString;
function PinnedCore1SubCall(const RepoRoot:String;
  const LeftPhysical,RightPhysical:RawByteString):RawByteString;
implementation
uses Classes,wsm.t5m,wsm.d2source,wsm.numericplane,wsm.numericadd,
     wsm.numericsub,
     wsm.irwidefront,wsm.elfd12promote,wsm.elfgeometry,wsm.core1selektor,
     wsm.domain,wsm.bind,wsm.wideir,wsm.wideirguard;
const MaxCore1Bytes=4*1024*1024;
procedure Need(OK:Boolean;const Why:String);
begin
  if not OK then raise ELowerPinnedCore1AddError.Create(Why);
end;

{ Стежимо за джерелом: тільки бінарний pinned Core1, без читання
  .lisp проєкції та без припущення, що байтова довжина = домен. }
function ReadPinnedCore1(const RepoRoot:String):RawByteString;
var F:TFileStream;Path:String;
begin
  Need((RepoRoot<>'') and (Length(RepoRoot)<4096),
    'потрібен корінь робочого дерева pinned SENS');
  Path:=IncludeTrailingPathDelimiter(ExpandFileName(RepoRoot))+
    'external/sens/lib/core1.sens';
  F:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
  try
    Need((F.Size>0) and (F.Size<=MaxCore1Bytes),
      'порожній або надмірний pinned Core1');
    SetLength(Result,SizeInt(F.Size));
    F.ReadBuffer(Result[1],Length(Result));
  finally F.Free end;
end;

{ Перевіряємо фізичний pinned Core1, але не шукаємо у ньому
  D4 DEFINE/LAMBDA обгортки для D5-примітивів: такі окремі корені
  в актуальному pinned core1.sens відсутні. D5 викличність доводиться
  окремою pinned domain table та WideIR, а не вигаданим D7 ім’ям. }
procedure ValidatePinnedCore1Source(const RepoRoot:String);
var Physical:RawByteString;Words:TExactWords;Document:TD2Document;
begin
  Physical:=ReadPinnedCore1(RepoRoot);
  DecodeT5M(Physical,Words);
  Need(EncodeT5M(Words)=Physical,'pinned Core1 має неканонічний T5M');
  Document:=ParseD2WordsWide(Words);
  try
    Need(Length(Document.Roots)=129,
      'pinned Core1 census змінився — не можна вгадувати визначення');
  finally Document.Free end;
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

procedure AdmitPinnedD5Program(const RepoRoot:String;
  const LeftPhysical,RightPhysical,ExpectedHead:RawByteString;
  out ProgramPhysical:RawByteString);
var L,R,Surface:RawByteString;W:TExactWords;Authority:RawByteString;
    OperatorKey:TDomainKey;Tables:TDomainSet;IR:TWideIR;
    Stats:TWideIRGuardStats;
begin
  ProgramPhysical:='';
  Need((ExpectedHead='01010') or (ExpectedHead='01011'),
    'непідтриманий фізичний D5 профіль Core1');
  ValidatePinnedCore1Source(RepoRoot);
  L:=NumericBits(LeftPhysical);
  R:=NumericBits(RightPhysical);
  SetLength(W,5);
  W[0]:='10';W[1]:=ExpectedHead;W[2]:=L;W[3]:=R;W[4]:='01';
  ProgramPhysical:=EncodeT5M(W);
  Authority:=RawByteString(IncludeTrailingPathDelimiter(
    ExpandFileName(RepoRoot))+'external/sens');

  { D5 identity and both D12 operands are admitted from the exact pinned
    domain tables. This is the source-backed call form; there is no
    top-level Core1 DEFINE/LAMBDA wrapper to extract. }
  LoadPinnedDomains(String(Authority),Tables);
  { Resolve the human projection only as a proof of the expected exact key.
    Runtime selection remains width+bits; spelling never dispatches code. }
  if ExpectedHead='01010' then Surface:='додати'
  else Surface:='відняти';
  OperatorKey:=BindUkrainianInDomain(Tables,Surface,5);
  Need(SameKey(OperatorKey,ExactKey(ExpectedHead)),
    'pinned D5 projection does not match exact ADD/SUB coordinate');
  BuildWideIR(ProgramPhysical,Tables,IR);
  VerifyWideIRStructure(IR,Stats);
  Need((Stats.Roots=1) and (Stats.Nodes=4) and
       (Stats.PhysicalLeaves=3) and (Stats.OpaqueLeaves=2) and
       (Length(IR.Roots)=1) and (IR.Roots[0]=0) and
       (Length(IR.Nodes)=4),
       'спеціалізований Core1 не є повною D5 WideIR формою');
  Need((IR.Nodes[0].Kind=wkList) and
       (IR.Nodes[1].HasPinnedKey) and (IR.Nodes[1].OwnWord) and
       (IR.Nodes[1].ParentIndex=0) and (IR.Nodes[1].ChildIndex=0) and
       (IR.Nodes[1].Width=5) and (IR.Nodes[1].Bits=ExpectedHead) and
       SameKey(IR.Nodes[1].NarrowKey,OperatorKey) and
       (IR.Nodes[2].OwnWord) and (not IR.Nodes[2].HasPinnedKey) and
       (IR.Nodes[2].ParentIndex=0) and (IR.Nodes[2].ChildIndex=1) and
       (IR.Nodes[2].Width=12) and (IR.Nodes[2].Bits=L) and
       (IR.Nodes[3].OwnWord) and (not IR.Nodes[3].HasPinnedKey) and
       (IR.Nodes[3].ParentIndex=0) and (IR.Nodes[3].ChildIndex=2) and
       (IR.Nodes[3].Width=12) and (IR.Nodes[3].Bits=R),
       'exact pinned D5/D12 вузли спеціалізації не збіглися');
end;

function BuildPinnedCore1BinaryELF(const RepoRoot:String;
  const LeftPhysical,RightPhysical,ExpectedHead:RawByteString):RawByteString;
var ProgramPhysical,Sum:RawByteString;
    SumWords:TExactWords;Geometry:TELFGeometry;
    Authority:RawByteString;
begin
  Result:='';
  AdmitPinnedD5Program(RepoRoot,LeftPhysical,RightPhysical,ExpectedHead,
    ProgramPhysical);
  Authority:=RawByteString(IncludeTrailingPathDelimiter(
    ExpandFileName(RepoRoot))+'external/sens');

  { Числовий закон і ширину результату визначають наявні exact D12
    механізми. Жодного truncation із D24 у D12. }
  if ExpectedHead='01010' then
    Sum:=AddNumericPhysical(LeftPhysical,RightPhysical,12)
  else Sum:=SubtractNumericPhysical(LeftPhysical,RightPhysical,12);
  DecodeT5M(Sum,SumWords);
  Need(Length(SumWords)=1,'результат D5 має бути одним точним атомом');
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

{ Runtime consistency witness: evaluate the same exact D5 expression
  after pinned D5/WideIR admission. ExecutePhysicalCall is for D7-defined
  Core1 closures and is intentionally not used for resident D5 primitives. }
function PinnedCore1BinaryCall(const RepoRoot:String;
  const LeftPhysical,RightPhysical,ExpectedHead:RawByteString):RawByteString;
var ProgramPhysical:RawByteString;Runtime:TCore1Selektor;
begin
  AdmitPinnedD5Program(RepoRoot,LeftPhysical,RightPhysical,ExpectedHead,
    ProgramPhysical);
  Runtime:=TCore1Selektor.Create(RepoRoot);
  try
    Result:=Runtime.EvaluateExpression(ProgramPhysical);
  finally Runtime.Free end;
end;

{ Позичені параметри — canonical паковані D12 T5M; повернені bytes ELF
  або T5M є owned managed RawByteString. Спеціалізується точна D5
  ідентичність, допущена pinned domain table та WideIR, без Pascal-копії
  числового закону.
  1) Чому не можна звузити D24 до D12?
  2) Хто перевіряє фактичний x86-64 ELF?
  3) Чому Core1 consistency witness не замінює pinned SENS REPL? }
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

function PinnedCore1AddCall(const RepoRoot:String;
  const LeftPhysical,RightPhysical:RawByteString):RawByteString;
begin
  Result:=PinnedCore1BinaryCall(RepoRoot,LeftPhysical,RightPhysical,'01010');
end;

function PinnedCore1SubCall(const RepoRoot:String;
  const LeftPhysical,RightPhysical:RawByteString):RawByteString;
begin
  Result:=PinnedCore1BinaryCall(RepoRoot,LeftPhysical,RightPhysical,'01011');
end;
end.
