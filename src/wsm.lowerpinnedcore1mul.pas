{ G6.142 — AOT множення резидентного pinned D5-примітива.
  Закон і точна координата беруться з pinned D5; жодної
  вигаданої Core1 обгортки не шукаємо. WideIR є єдиним шляхом codegen.

  RepoRoot/LeftPhysical/RightPhysical позичені; Result — окремі owned
  ELF64 або T5M байти. Тимчасові FPC-буфери живуть у межах виклику.
  Жодного текстового dispatch за проєкцією.
  1) Чому допускаємо точний D5 key, а не D7 spelling?
  2) Як перевіряється повний WideIR перед емісією?
  3) Хто визначає numeric overflow і D12→D24 promotion?
  4) Чим D5 host witness відрізняється від незалежного SENS REPL oracle?
  5) Чому це не загальний компілятор усіх доменів? }
unit wsm.lowerpinnedcore1mul;
{$mode objfpc}{$H+}
interface
uses SysUtils;
type ELowerPinnedCore1MulError=class(Exception);
function BuildPinnedCore1MulELF(const RepoRoot:String;
  const LeftPhysical,RightPhysical:RawByteString):RawByteString;
function BuildPinnedCore1MulStreamELF(const RepoRoot:String;
  const LeftPhysical,RightPhysical:RawByteString):RawByteString;
function PinnedD5MulCall(const RepoRoot:String;
  const LeftPhysical,RightPhysical:RawByteString):RawByteString;
implementation
uses wsm.t5m,wsm.numericplane,wsm.irwidefront,wsm.elfgeometry,
     wsm.domain,wsm.bind,wsm.wideir,wsm.wideirguard,
     wsm.numericmul,wsm.elfd12mulpotikadaptive;

procedure Need(OK:Boolean;const Why:String);
begin
  if not OK then raise ELowerPinnedCore1MulError.Create(Why);
end;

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

{ Admission pinned D5:10110 та двох точних D12 операндів. }
procedure AdmitPinnedD5Mul(const RepoRoot:String;
  const LeftPhysical,RightPhysical:RawByteString;
  out ProgramPhysical,Authority,L,R:RawByteString);
var W:TExactWords;Tables:TDomainSet;IR:TWideIR;Stats:TWideIRGuardStats;
begin
  ProgramPhysical:='';Authority:='';L:='';R:='';
  Need((RepoRoot<>'') and (Length(RepoRoot)<=4096),
    'потрібен корінь робочого дерева pinned SENS');
  L:=NumericBits(LeftPhysical);R:=NumericBits(RightPhysical);
  SetLength(W,5);
  W[0]:='10';W[1]:='10110';W[2]:=L;W[3]:=R;W[4]:='01';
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
       'спеціалізоване D5 множення не є повною WideIR формою');
  Need((IR.Nodes[1].HasPinnedKey) and (IR.Nodes[1].Width=5) and
       (IR.Nodes[1].Bits='10110') and
       (IR.Nodes[2].Width=12) and (IR.Nodes[3].Width=12) and
       (IR.Nodes[2].Bits=L) and (IR.Nodes[3].Bits=R),
       'exact pinned D5/D12 вузли множення не збіглися');
end;

function BuildPinnedCore1MulELF(const RepoRoot:String;
  const LeftPhysical,RightPhysical:RawByteString):RawByteString;
var L,R,ProgramPhysical,Authority:RawByteString;Geometry:TELFGeometry;
begin
  Result:='';
  AdmitPinnedD5Mul(RepoRoot,LeftPhysical,RightPhysical,
    ProgramPhysical,Authority,L,R);
  Result:=BuildVerifiedWideELF(ProgramPhysical,Authority);
  VerifySENSELF64(Result,Geometry);
  Need((Geometry.Kind=3) and (Geometry.Entry=120) and
       (Geometry.FileBytes=Length(Result)),
       'не отримано перевірений виконуваний ELF64 PIE');
end;

function BuildPinnedCore1MulStreamELF(const RepoRoot:String;
  const LeftPhysical,RightPhysical:RawByteString):RawByteString;
var L,R,ProgramPhysical,Authority,StaticProof,WideIRWitness:RawByteString;
    Geometry:TELFGeometry;
begin
  Result:='';
  AdmitPinnedD5Mul(RepoRoot,LeftPhysical,RightPhysical,
    ProgramPhysical,Authority,L,R);
  StaticProof:=BuildPinnedCore1MulELF(RepoRoot,LeftPhysical,RightPhysical);
  WideIRWitness:=BuildVerifiedWideELF(ProgramPhysical,Authority);
  Need(StaticProof=WideIRWitness,
    'pinned D5 множення не збіглося з WideIR ELF');
  Result:=BuildAdaptiveD12MulStreamELF(ProgramPhysical,Authority);
  VerifySENSELF64(Result,Geometry);
  Need((Geometry.Kind=3) and (Geometry.Entry=120) and
       (Geometry.FileBytes=Length(Result)),
       'D5 runtime multiply did not produce a verified ELF64 PIE');
end;

{ Повертає pinned D5 numeric witness після повного WideIR admission.
  Це не Core1 closure і не незалежний REPL oracle. }
function PinnedD5MulCall(const RepoRoot:String;
  const LeftPhysical,RightPhysical:RawByteString):RawByteString;
var ProgramPhysical,Authority,L,R:RawByteString;Words:TExactWords;
begin
  AdmitPinnedD5Mul(RepoRoot,LeftPhysical,RightPhysical,
    ProgramPhysical,Authority,L,R);
  Result:=MultiplyNumericPhysical(LeftPhysical,RightPhysical,12);
  DecodeT5M(Result,Words);
  Need((Length(Words)=1) and (EncodeT5M(Words)=Result),
    'D5 multiply witness не повернув canonical T5M атом');
end;
end.
