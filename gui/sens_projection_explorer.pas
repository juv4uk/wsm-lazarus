{ Спільна LCL-форма оглядача шести pinned проєкцій SENS.
  Пошук і фізичний D7-перегляд залишаються в одному вікні; не evaluator. }
unit sens_projection_explorer;
{$mode objfpc}{$H+}{$codepage utf8}
interface
uses Forms, SysUtils, Classes, Controls, StdCtrls, Grids,
  ExtCtrls, Dialogs,
  wsm.domain, wsm.proektsii, wsm.t5m, wsm.physloc;

type
  { Індекс до вже допущеного каталогу, НЕ семантичний opcode. }
  TSurfaceHit=record Domain:Integer; Index:SizeInt; end;
  TSurfaceHits=array of TSurfaceHit;
  TProektsiiForm=class(TForm)
  private
    FAuthorityRoot:String;
    Catalog:TProektsiiCatalog;
    Selector:TComboBox;
    Matrix:TStringGrid;
    SearchPanel:TPanel;
    SurfaceSelector:TComboBox;
    SearchField:TEdit;
    SecondEnabled:TCheckBox;
    SecondSurface:TComboBox;
    SecondField:TEdit;
    SearchButton:TButton;
    Found:TListBox;
    Hits:TSurfaceHits;
    Status,PhysicalNote:TLabel;
    PhysicalPanel:TPanel;
    PhysicalButton:TButton;
    PhysicalDialog:TOpenDialog;
    PhysicalGrid:TStringGrid;
    PhysicalData:RawByteString;
    PhysicalWords:TExactWords;
    PhysicalSpans:TPhysicalWordSpans;
    SyncD7Selection:Boolean; { лише host LCL re-entry guard, не біт SENS }
    procedure ClearPhysical;
    function ReadPhysicalD7File(const Path:String):Boolean;
    procedure OpenPhysicalClick(Sender:TObject);
    procedure PhysicalSelectCell(Sender:TObject; ACol,ARow:Longint;
      var CanSelect:Boolean);
    procedure MatrixSelectCell(Sender:TObject; ACol,ARow:Longint;
      var CanSelect:Boolean);
    procedure TestPhysicalD7(const TempDir:String);
    procedure ChangeDomain(Sender:TObject);
    procedure SearchClick(Sender:TObject);
    procedure SearchInputChanged(Sender:TObject);
    procedure FoundClick(Sender:TObject);
    function FindProjection(const SurfaceName:RawByteString;
      SurfaceColumn:Integer; const SecondName:RawByteString;
      SecondColumn:Integer; UseSecond:Boolean):Boolean;
    procedure JumpToHit(HitIndex:SizeInt);
    procedure ClearHits;
    procedure FillDomain(D:Integer);
    procedure Check(OK:Boolean;const Explanation:String);
  public
    constructor Create(AOwner:TComponent); override;
    procedure LoadAuthority(const Root:String);
    function LoadedDomainCount:Integer;
    function CurrentDomain:Integer;
    function CurrentRowCount:Integer;
    function StatusText:String;
    function InteractionEnabled:Boolean;
    property AuthorityRoot:String read FAuthorityRoot;
    procedure SelfTest;
    procedure SelfTestPhysicalD7(const TempDir:String);
  end;


implementation

constructor TProektsiiForm.Create(AOwner:TComponent);
const Columns:array[0..5] of String=('ук','укр','san','en','LISP','sym');
var I:Integer; TopLine:TLabel;
begin
  inherited CreateNew(AOwner,1);
  Caption:='SENS — шість проєкцій точних доменів';
  Width:=1200; Height:=945; Position:=poScreenCenter;
  TopLine:=TLabel.Create(Self);
  TopLine.Parent:=Self; TopLine.Align:=alTop; TopLine.Height:=28;
  TopLine.Caption:='Машинна тотожність — двійкові біти + домен; назви лише людські проєкції.';
  Selector:=TComboBox.Create(Self);
  Selector.Parent:=Self; Selector.Align:=alTop; Selector.Style:=csDropDownList;
  Selector.Height:=32;
  for I:=1 to 10 do Selector.Items.Add('D'+IntToStr(I));
  Selector.Enabled:=False;
  Selector.OnChange:=@ChangeDomain;
  SearchPanel:=TPanel.Create(Self);
  SearchPanel.Parent:=Self; SearchPanel.Align:=alTop;
  SearchPanel.Height:=83; SearchPanel.BevelOuter:=bvNone;
  SurfaceSelector:=TComboBox.Create(Self);
  SurfaceSelector.Parent:=SearchPanel;
  SurfaceSelector.SetBounds(8,6,100,30);
  SurfaceSelector.Style:=csDropDownList;
  for I:=0 to 5 do SurfaceSelector.Items.Add(Columns[I]);
  SurfaceSelector.ItemIndex:=1;
  SurfaceSelector.Enabled:=False;
  SearchField:=TEdit.Create(Self);
  SearchField.Parent:=SearchPanel;
  SearchField.SetBounds(116,6,455,30);
  SearchField.TextHint:='Точна pinned проєкція: map, svarūpa, QUOTE';
  SearchField.MaxLength:=1024;
  SearchField.Enabled:=False;
  SearchButton:=TButton.Create(Self);
  SearchButton.Parent:=SearchPanel;
  SearchButton.SetBounds(581,6,280,30);
  SearchButton.Caption:='Знайти всі точні координати';
  SearchButton.Enabled:=False;
  SearchButton.OnClick:=@SearchClick;
  { Другий фільтр лише звужує той самий pinned exact-рядок. }
  SecondEnabled:=TCheckBox.Create(Self);
  SecondEnabled.Parent:=SearchPanel;
  SecondEnabled.SetBounds(8,47,154,28);
  SecondEnabled.Caption:='Уточнити за:';
  SecondEnabled.Checked:=False;
  SecondEnabled.Enabled:=False;
  SecondSurface:=TComboBox.Create(Self);
  SecondSurface.Parent:=SearchPanel;
  SecondSurface.SetBounds(168,46,100,30);
  SecondSurface.Style:=csDropDownList;
  for I:=0 to 5 do SecondSurface.Items.Add(Columns[I]);
  SecondSurface.ItemIndex:=1;
  SecondSurface.Enabled:=False;
  SecondField:=TEdit.Create(Self);
  SecondField.Parent:=SearchPanel;
  SecondField.SetBounds(279,46,464,30);
  SecondField.TextHint:='Друга точна проєкція тієї самої координати';
  SecondField.MaxLength:=1024;
  SecondField.Enabled:=False;
  Status:=TLabel.Create(Self);
  Status.Parent:=Self; Status.Align:=alBottom; Status.Height:=30;
  Found:=TListBox.Create(Self);
  Found.Parent:=Self; Found.Align:=alBottom; Found.Height:=120;
  Found.OnClick:=@FoundClick;
  Found.Enabled:=False;
  { Д7-фізичні ДАНІ, не прихований syntax/semantic dispatch. }
  PhysicalPanel:=TPanel.Create(Self);
  PhysicalPanel.Parent:=Self; PhysicalPanel.Align:=alBottom;
  PhysicalPanel.Height:=212; PhysicalPanel.BevelOuter:=bvNone;
  PhysicalButton:=TButton.Create(Self);
  PhysicalButton.Parent:=PhysicalPanel;
  PhysicalButton.SetBounds(8,3,350,31);
  PhysicalButton.Caption:='Оглянути двійковий D7-файл .sens';
  PhysicalButton.Enabled:=False;
  PhysicalButton.OnClick:=@OpenPhysicalClick;
  PhysicalDialog:=TOpenDialog.Create(Self);
  PhysicalDialog.Title:='Лише фізичні Д7-дані — не виконуваний код';
  PhysicalDialog.Filter:='Канонічні фізичні дані (*.sens)|*.sens';
  PhysicalDialog.Options:=PhysicalDialog.Options+[ofFileMustExist];
  PhysicalNote:=TLabel.Create(Self);
  PhysicalNote.Parent:=PhysicalPanel;
  PhysicalNote.SetBounds(373,9,815,28);
  PhysicalNote.Caption:='Фізичний D7-файл не відкрито. W7 лише дані.';
  PhysicalGrid:=TStringGrid.Create(Self);
  PhysicalGrid.Parent:=PhysicalPanel;
  PhysicalGrid.SetBounds(8,41,1176,167);
  PhysicalGrid.ColCount:=10; PhysicalGrid.RowCount:=2;
  PhysicalGrid.FixedCols:=1;PhysicalGrid.FixedRows:=1;
  PhysicalGrid.ColWidths[0]:=38; PhysicalGrid.ColWidths[1]:=108;
  PhysicalGrid.ColWidths[2]:=112; PhysicalGrid.ColWidths[3]:=95;
  for I:=4 to 9 do PhysicalGrid.ColWidths[I]:=130;
  PhysicalGrid.Options:=PhysicalGrid.Options-[goEditing];
  PhysicalGrid.Cells[0,0]:='№';
  PhysicalGrid.Cells[1,0]:='Точний Д7:біти';
  PhysicalGrid.Cells[2,0]:='Трити [a,b)';
  PhysicalGrid.Cells[3,0]:='Байти [a,b)';
  PhysicalGrid.Cells[4,0]:='ук';PhysicalGrid.Cells[5,0]:='укр';
  PhysicalGrid.Cells[6,0]:='san';PhysicalGrid.Cells[7,0]:='en';
  PhysicalGrid.Cells[8,0]:='LISP';PhysicalGrid.Cells[9,0]:='sym';
  ClearPhysical;
  Matrix:=TStringGrid.Create(Self);
  Matrix.Parent:=Self; Matrix.Align:=alClient;
  Matrix.ColCount:=7; Matrix.RowCount:=2;
  Matrix.FixedCols:=1; Matrix.FixedRows:=1;
  Matrix.DefaultColWidth:=158; Matrix.ColWidths[0]:=115;
  Matrix.Options:=Matrix.Options-[goEditing];
  Matrix.Cells[0,0]:='Домен:біти';
  Matrix.Cells[1,0]:='ук'; Matrix.Cells[2,0]:='укр';
  Matrix.Cells[3,0]:='san'; Matrix.Cells[4,0]:='en';
  Matrix.Cells[5,0]:='LISP'; Matrix.Cells[6,0]:='sym';
  Status.Caption:='Тільки pinned таблиці SENS; викличність не визначається назвами';
  PhysicalGrid.OnSelectCell:=@PhysicalSelectCell;
  Matrix.OnSelectCell:=@MatrixSelectCell;
  { Події призначаємо після створення всіх контролів та їхніх кешів. }
  SurfaceSelector.OnChange:=@SearchInputChanged;
  SearchField.OnChange:=@SearchInputChanged;
  SecondEnabled.OnChange:=@SearchInputChanged;
  SecondSurface.OnChange:=@SearchInputChanged;
  SecondField.OnChange:=@SearchInputChanged;
end;
procedure TProektsiiForm.Check(OK:Boolean;const Explanation:String);
begin
  if not OK then raise Exception.Create('LCL-ПРОЄКЦІЇ-ПОМИЛКА: '+Explanation);
end;
procedure TProektsiiForm.LoadAuthority(const Root:String);
var Candidate:TProektsiiCatalog; D:Integer; CanonicalRoot:String;
begin
  { Спочатку прибираємо попередній snapshot: помилка нового pin
    не повинна лишити на екрані таблиці старого репозиторію. }
  FAuthorityRoot:='';
  for D:=1 to 10 do SetLength(Catalog[D],0);
  ClearHits;
  ClearPhysical;
  Matrix.RowCount:=2;
  for D:=0 to Matrix.ColCount-1 do Matrix.Cells[D,1]:='';
  PhysicalButton.Enabled:=False;
  Selector.Enabled:=False;
  SurfaceSelector.Enabled:=False;
  SearchField.Enabled:=False;
  SearchButton.Enabled:=False;
  SecondEnabled.Enabled:=False;
  SecondSurface.Enabled:=False;
  SecondField.Enabled:=False;
  Found.Enabled:=False;
  Status.Caption:='Перевірка pinned таблиць проєкцій…';
  CanonicalRoot:=IncludeTrailingPathDelimiter(ExpandFileName(Root));
  try
    if (not DirectoryExists(CanonicalRoot)) or
       (not FileExists(CanonicalRoot+'contracts/language-contract-12.lisp')) then
      raise Exception.Create('відсутній pinned SENS Contract 12.0');
    LoadPinnedProjections(CanonicalRoot,Candidate);
    for D:=1 to 10 do
      if Length(Candidate[D])<>(1 shl D) then
        raise Exception.Create('неповна pinned таблиця D'+IntToStr(D));
    Catalog:=Candidate;
    FAuthorityRoot:=CanonicalRoot;
    PhysicalDialog.InitialDir:=CanonicalRoot+'lib';
    Selector.ItemIndex:=2;
    FillDomain(3);
    Selector.Enabled:=True;
    SurfaceSelector.Enabled:=True;
    SearchField.Enabled:=True;
    SearchButton.Enabled:=True;
    SecondEnabled.Enabled:=True;
    SecondSurface.Enabled:=SecondEnabled.Checked;
    SecondField.Enabled:=SecondEnabled.Checked;
    Found.Enabled:=True;
    PhysicalButton.Enabled:=True;
  except
    on E:Exception do begin
      for D:=1 to 10 do SetLength(Catalog[D],0);
      FAuthorityRoot:='';
      Matrix.RowCount:=2;
      for D:=0 to Matrix.ColCount-1 do Matrix.Cells[D,1]:='';
      Status.Caption:='ВІДМОВА pinned проєкцій: '+E.Message;
      raise;
    end;
  end;
end;

function TProektsiiForm.LoadedDomainCount:Integer;
var D:Integer;
begin
  Result:=0;
  for D:=1 to 10 do if Length(Catalog[D])=(1 shl D) then Inc(Result);
end;

function TProektsiiForm.CurrentDomain:Integer;
begin
  Result:=Selector.ItemIndex+1;
end;

function TProektsiiForm.CurrentRowCount:Integer;
begin
  Result:=Matrix.RowCount-1;
end;

function TProektsiiForm.StatusText:String;
begin
  Result:=Status.Caption;
end;

function TProektsiiForm.InteractionEnabled:Boolean;
begin
  Result:=Selector.Enabled and SurfaceSelector.Enabled and SearchField.Enabled and
    SearchButton.Enabled and SecondEnabled.Enabled and Found.Enabled and
    PhysicalButton.Enabled and
    (SecondSurface.Enabled=SecondEnabled.Checked) and
    (SecondField.Enabled=SecondEnabled.Checked);
end;

{ Усі файлові дані — ПОЗИЧЕНІ host байти canonical T5M до validation.
  Власні кеші є FPC managed RawByteString/TExactWords/TPhysicalWordSpans,
  живуть у вікні та вивільняються при новому вводі або закритті. }
procedure TProektsiiForm.ClearPhysical;
var J:Integer;
begin
  PhysicalData:='';
  SetLength(PhysicalWords,0);
  SetLength(PhysicalSpans,0);
  PhysicalGrid.RowCount:=2;
  for J:=0 to 9 do PhysicalGrid.Cells[J,1]:='';
  PhysicalNote.Caption:='Фізичні дані не завантажено.';
end;

{ Явно Д7-дані: файл .sens → pinned-derived T5M + адреси → pinned
  Catalog[7]. Ні виклику, ні перетворення ширини W7 на функцію.
  Boolean є лише HOST результатом спроби, не D1-значенням. }
function TProektsiiForm.ReadPhysicalD7File(const Path:String):Boolean;
const MaxPhysicalD7Bytes=65536; MaxPhysicalD7Words=128;
var Input:TFileStream; Physical:RawByteString;
    W:TExactWords; Sp:TPhysicalWordSpans; I,J,K,Code:SizeInt;
begin
  Result:=False;
  ClearPhysical;
  try
    if ExtractFileExt(Path)<>'.sens' then
      raise Exception.Create('Потрібен канонічний двійковий .sens, не .lisp');
    Input:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
    try
      if (Input.Size<1) or (Input.Size>MaxPhysicalD7Bytes) then
        raise Exception.Create('Фізичний Д7-файл поза межею 1..65536 байтів');
      SetLength(Physical,SizeInt(Input.Size));
      Input.ReadBuffer(Physical[1],Length(Physical));
    finally Input.Free end;
    DecodeT5MWithLocations(Physical,W,Sp);
    if (EncodeT5M(W)<>Physical) or (Length(W)<1) or
       (Length(W)>MaxPhysicalD7Words) or (Length(Sp)<>Length(W)) then
      raise Exception.Create('Неканонічний або надмірний фізичний Д7-пакет');
    if Length(Catalog[7])<>128 then
      raise Exception.Create('Не завантажено pinned D7 v2');
    for I:=0 to High(W) do begin
      if Length(W[I])<>7 then
        raise Exception.Create('Не W7 у Д7-пакеті, слово='+IntToStr(I+1));
      Code:=0;
      for K:=1 to 7 do begin
        if not (W[I][K] in ['0','1']) then
          raise Exception.Create('Пошкоджене двійкове слово Д7');
        Code:=Code*2+Ord(W[I][K])-Ord('0');
      end;
      if (Catalog[7][Code].Key.Width<>7) or
         (KeyBits(Catalog[7][Code].Key)<>W[I]) or
         (Sp[I].WordIndex<>I+1) or Sp[I].IsEOF then
        raise Exception.Create('Порушено точний pinned ключ / фізичну адресу');
      { Ніякої друкованої функції із SYN чи інших control-гліфів. }
      if (Code=22) and
         ((Catalog[7][Code].Surface[0]<>'') or
          (Catalog[7][Code].Surface[4]<>'')) then
        raise Exception.Create('D7 SYN 0010110 не може мати викличну назву');
    end;
    { ЄДИНА публікація після повної перевірки усіх фізичних слів. }
    PhysicalGrid.RowCount:=Length(W)+1;
    for I:=0 to High(W) do begin
      Code:=0;
      for K:=1 to 7 do Code:=Code*2+Ord(W[I][K])-Ord('0');
      PhysicalGrid.Cells[0,I+1]:=IntToStr(I+1);
      PhysicalGrid.Cells[1,I+1]:='D7:'+String(W[I]);
      PhysicalGrid.Cells[2,I+1]:='['+IntToStr(Sp[I].TritStart)+
        ','+IntToStr(Sp[I].TritEnd)+')';
      PhysicalGrid.Cells[3,I+1]:='['+IntToStr(Sp[I].ByteStart)+
        ','+IntToStr(Sp[I].ByteEnd)+')';
      for J:=0 to 5 do
        PhysicalGrid.Cells[J+4,I+1]:=
          SurfaceForDisplay(Catalog[7][Code].Surface[J]);
    end;
    PhysicalData:=Physical;
    PhysicalWords:=W;
    PhysicalSpans:=Sp;
    PhysicalNote.Caption:='Фізичні D7-дані: '+IntToStr(Length(W))+
      ' точних W7, '+IntToStr(Length(Physical))+
      ' T5M байтів; шість pinned проєкцій, без виконання.';
    Result:=True;
  except on E:Exception do begin
    ClearPhysical;
    PhysicalNote.Caption:='Відхилено D7 .sens: '+E.Message;
  end end;
end;

procedure TProektsiiForm.OpenPhysicalClick(Sender:TObject);
begin
  if PhysicalDialog.Execute then ReadPhysicalD7File(PhysicalDialog.FileName);
end;

{ Клік справжньої LCL таблиці використовує ТІЛЬКИ вже допущені
  фізичні W7 і spans. Selector/Matrix є host навігацією, не SENS
  викликом або текстовим декодером. Snapshot лишається недоторканим. }
{ G1.43: фізичне W7 → матриця. Уже допущені T5M-байти та spans
  є власним managed snapshot форми. Цей handler не декодує T5M заново.
  SyncD7Selection лише блокує повторний OnSelectCell між двома сітками. }
procedure TProektsiiForm.PhysicalSelectCell(Sender:TObject;
  ACol,ARow:Longint; var CanSelect:Boolean);
var Code,K:SizeInt; S:TPhysicalWordSpan;
begin
  if SyncD7Selection or (PhysicalData='') or (ARow<1) or
     (ARow>Length(PhysicalWords)) or
     (Length(PhysicalWords)<>Length(PhysicalSpans)) or
     (Length(Catalog[7])<>128) then Exit;
  if Length(PhysicalWords[ARow-1])<>7 then Exit;
  Code:=0;
  for K:=1 to 7 do begin
    if not (PhysicalWords[ARow-1][K] in ['0','1']) then Exit;
    Code:=Code*2+Ord(PhysicalWords[ARow-1][K])-Ord('0');
  end;
  S:=PhysicalSpans[ARow-1];
  if (Catalog[7][Code].Key.Width<>7) or
     (KeyBits(Catalog[7][Code].Key)<>PhysicalWords[ARow-1]) or
     (S.WordIndex<>ARow) or S.IsEOF then Exit;
  SyncD7Selection:=True;
  try
    { Не викликати ChangeDomain: це стерло б саме фізичне джерело. }
    Selector.ItemIndex:=6;
    ClearHits;
    FillDomain(7);
    Matrix.Row:=Code+1;
    Matrix.Col:=0;
    Status.Caption:='Фізичне слово='+IntToStr(ARow)+
      ' D7:'+String(PhysicalWords[ARow-1])+
      ' трити=['+IntToStr(S.TritStart)+','+IntToStr(S.TritEnd)+')'+
      ' байти=['+IntToStr(S.ByteStart)+','+IntToStr(S.ByteEnd)+')'+
      '; шість pinned проєкцій, дані без виконання';
  finally
    SyncD7Selection:=False;
  end;
end;

{ Матриця D7 → ПЕРШЕ вже допущене фізичне W7 у відкритому .sens.
  Пошук іде за pinned KeyBits та фізичними бітами (не за укр, sym
  або Unicode), лише коли живий канонічний фізичний snapshot.
  Відсутність збігу не змінює поточний вибір фізичної сітки. }
procedure TProektsiiForm.MatrixSelectCell(Sender:TObject;
  ACol,ARow:Longint; var CanSelect:Boolean);
var Exact:RawByteString; I:SizeInt; S:TPhysicalWordSpan;
    PhysicalCanSelect:Boolean;
begin
  if SyncD7Selection or (PhysicalData='') or
     (Selector.ItemIndex<>6) or (ARow<1) or (ARow>128) or
     (Length(Catalog[7])<>128) or
     (Length(PhysicalWords)<>Length(PhysicalSpans)) then Exit;
  if (Catalog[7][ARow-1].Key.Width<>7) or
     (Catalog[7][ARow-1].Key.Bits<>ARow-1) then begin
    Status.Caption:='Відхилено: пошкоджена pinned D7 координата';
    Exit;
  end;
  Exact:=KeyBits(Catalog[7][ARow-1].Key);
  if (Length(Exact)<>7) or
     (Matrix.Cells[0,ARow]<>'D7:'+String(Exact)) then begin
    Status.Caption:='Відхилено: матриця не відповідає точним pinned бітам';
    Exit;
  end;
  for I:=0 to High(PhysicalWords) do begin
    S:=PhysicalSpans[I];
    if (PhysicalWords[I]=Exact) and (S.WordIndex=I+1) and
       (not S.IsEOF) then begin
      { Установка Row може викликати PhysicalSelectCell синхронно.
        Одна host-засувка запобігає взаємним подіям; явний
        виклик уже існуючого handler відтворює єдину діагностику. }
      SyncD7Selection:=True;
      try
        PhysicalGrid.Row:=I+1;
      finally
        SyncD7Selection:=False;
      end;
      PhysicalCanSelect:=True;
      PhysicalSelectCell(PhysicalGrid,1,I+1,PhysicalCanSelect);
      Exit;
    end;
  end;
  Status.Caption:='Точного D7:'+String(Exact)+
    ' немає у відкритих фізичних .sens даних; вибір не змінено';
end;

{ Лише в --selftest: власні файли в унікальному тимчасовому каталозі,
  наданому оболонкою CI. Це НЕ шлях публікації користувацьких .sens.
  Усі byte-exact очікування порівнюються із чинним FPC EncodeT5M. }
procedure TProektsiiForm.TestPhysicalD7(const TempDir:String);
var F:TFileStream;Good,Bad,T5,Many,Path:String;
    W:TExactWords;I:SizeInt;CanSelect:Boolean;
  procedure SaveOne(const Name:String;const Data:RawByteString);
  var S:TFileStream;
  begin
    S:=TFileStream.Create(IncludeTrailingPathDelimiter(TempDir)+Name,fmCreate);
    try S.WriteBuffer(Data[1],Length(Data)) finally S.Free end;
  end;
begin
  Check(DirectoryExists(TempDir),'Немає ізольованого тимчасового каталогу');
  Good:=IncludeTrailingPathDelimiter(TempDir)+'дані.sens';
  Bad:=IncludeTrailingPathDelimiter(TempDir)+'пошкоджений.sens';
  SetLength(W,3);
  W[0]:='1100001';W[1]:='0010110';W[2]:='0100111';
  T5:=EncodeT5M(W);
  SaveOne('дані.sens',T5);
  Check(ReadPhysicalD7File(Good),'Реальний canonical Д7-файл відхилено');
  Check((PhysicalData=T5) and (Length(PhysicalWords)=3) and
    (Length(PhysicalSpans)=3) and (PhysicalGrid.RowCount=4),
    'Фізичний D7 snapshot не збережений цілком');
  Check((PhysicalGrid.Cells[1,1]='D7:1100001') and
    (PhysicalGrid.Cells[1,2]='D7:0010110') and
    (PhysicalGrid.Cells[2,1]='[0,7)') and
    (PhysicalGrid.Cells[2,2]='[8,15)') and
    (PhysicalGrid.Cells[2,3]='[16,23)') and
    (PhysicalGrid.Cells[3,2]='[1,3)'),
    'Втрата exact D7 біта чи тритової/байтової адреси');
  Check((PhysicalGrid.Cells[4,1]=
    SurfaceForDisplay(Catalog[7][97].Surface[0])) and
    (PhysicalGrid.Cells[4,2]='(відсутня)') and
    (PhysicalGrid.Cells[8,2]='(відсутня)') and
    (PhysicalGrid.Cells[9,3]=
    SurfaceForDisplay(Catalog[7][39].Surface[5])),
    'Шість pinned проєкцій або контроль SYN некоректні');
  { Справжнє LCL OnSelectCell: спершу SYN (недруковані дані),
    тоді друкована ук «ф». Фізичні байти не мають змінитися. }
  Check(Assigned(PhysicalGrid.OnSelectCell),
    'Фізичну таблицю не приєднано до LCL навігації');
  PhysicalGrid.Row:=2;
  Check((Selector.ItemIndex=6) and (Matrix.RowCount=129) and
    (Matrix.Row=23) and (Matrix.Cells[0,23]='D7:0010110') and
    (Matrix.Cells[1,23]='(відсутня)') and
    (Pos('Фізичне слово=2 D7:0010110 трити=[8,15)',Status.Caption)>0) and
    (Pos('байти=[1,3)',Status.Caption)>0) and
    (PhysicalData=T5) and (Length(PhysicalSpans)=3),
    'Клік SYN втратив точну координату, адресу або фізичний snapshot');
  PhysicalGrid.Row:=1;
  Check((Matrix.Row=98) and (Matrix.Cells[0,98]='D7:1100001') and
    (Matrix.Cells[1,98]=SurfaceForDisplay(Catalog[7][97].Surface[0])) and
    (Pos('Фізичне слово=1 D7:1100001 трити=[0,7)',Status.Caption)>0) and
    (Pos('байти=[0,2)',Status.Caption)>0) and
    (PhysicalData=T5) and (PhysicalGrid.RowCount=4),
    'Клік W7 ук «ф» втратив провідні біти або змінив T5M');
  { G1.43: справжня зворотна LCL навігація: D7 рядок → W7 у
    раніше допущеному фізичному snapshot. Матриця не може створити дані. }
  Check(Assigned(Matrix.OnSelectCell),
    'Зворотний LCL Matrix.OnSelectCell не призначено');
  Matrix.Row:=40; { D7:0100111 — quoted апострофа, ФІЗИЧНІ дані }
  Check((PhysicalGrid.Row=3) and
    (Matrix.Cells[0,40]='D7:0100111') and
    (Pos('Фізичне слово=3 D7:0100111 трити=[16,23)',Status.Caption)>0) and
    (PhysicalData=T5),
    'Зворотна навігація D7:0100111 не знайшла фізичне слово 3');
  Matrix.Row:=23; { D7 SYN — недрукована control координата }
  Check((PhysicalGrid.Row=2) and
    (Matrix.Cells[1,23]='(відсутня)') and
    (Pos('Фізичне слово=2 D7:0010110',Status.Caption)>0) and
    (PhysicalData=T5),
    'Зворотна навігація D7 SYN помилково створила glyph чи втратила T5M');
  Matrix.Row:=98; { ук «ф» — лише підказка, ідентичність 1100001 }
  Check((PhysicalGrid.Row=1) and
    (Pos('Фізичне слово=1 D7:1100001',Status.Caption)>0) and
    (PhysicalData=T5),
    'Зворотна навігація D7:1100001 загубила перше слово');
  Matrix.Row:=1; { D7:0000000 у цьому фізичному файлі немає }
  Check((PhysicalGrid.Row=1) and
    (Pos('немає у відкритих фізичних .sens даних',Status.Caption)>0) and
    (PhysicalData=T5),
    'Відсутній D7 рядок змінив фізичний вибір або snapshot');
  { Спуфінг UI-координати не може переписати pinned KeyBits. }
  Matrix.Cells[0,23]:='D7:1111111';
  CanSelect:=True;
  MatrixSelectCell(Matrix,0,23,CanSelect);
  Check((PhysicalGrid.Row=1) and
    (Pos('Відхилено: матриця не відповідає',Status.Caption)=1) and
    (PhysicalData=T5),
    'Підмінений текст координати пройшов exact matrix gate');
  Matrix.Cells[0,23]:='D7:0010110';
  { Дублікати фізичних W7 не обираємо випадково — перший за
    точним фізичним порядком; кожен зберігає окремий WordIndex. }
  SetLength(W,3);
  W[0]:='1100001'; W[1]:='0010110'; W[2]:='1100001';
  SaveOne('два-однакові.sens',EncodeT5M(W));
  Check(ReadPhysicalD7File(
    IncludeTrailingPathDelimiter(TempDir)+'два-однакові.sens'),
    'Повторні фізичні D7 дані відхилено');
  Selector.ItemIndex:=6; FillDomain(7);
  PhysicalGrid.Row:=2;
  Matrix.Row:=98;
  Check((PhysicalGrid.Row=1) and
    (Pos('Фізичне слово=1 D7:1100001',Status.Caption)>0),
    'Два фізичних однакових D7 слова порушили first-occurrence');
  Check(ReadPhysicalD7File(Good) and (PhysicalData=T5),
    'Після дубліката original pinned D7 не відновився');
  Selector.ItemIndex:=6; FillDomain(7);
  Matrix.Row:=23;
  Check((PhysicalGrid.Row=2) and (PhysicalData=T5),
    'Відновлення реального D7 не показало SYN без виконання');
  WriteLn('LCL-Д7-ДВОСТОРОННЬО-ГАРАЗД Lazarus=GTK2',
    ' W7->матриця=так матриця->W7=так',
    ' SYN=дані ф=1100001 quoted=0100111',
    ' відсутній=не-чіпати дублікат=перший',
    ' спуфінг=відхилено T5M=незмінно');
  SaveOne('пошкоджений.sens',Chr(243));
  Check(not ReadPhysicalD7File(Bad),'243-й байт T5M мав бути відхилений');
  Check((PhysicalData='') and (Length(PhysicalWords)=0) and
    (PhysicalGrid.Cells[1,1]=''),
    'Невдалий фізичний вхід лишив стару таблицю');
  SetLength(W,2);W[0]:='1100001';W[1]:='1';
  SaveOne('неповне.sens',EncodeT5M(W));
  Check(not ReadPhysicalD7File(
    IncludeTrailingPathDelimiter(TempDir)+'неповне.sens'),
    'Пізнє W1 помилково видане за D7');
  Check((PhysicalData='') and (PhysicalGrid.Cells[1,1]=''),
    'Пізня W1 відмова опублікувала перший D7 рядок');
  SetLength(W,129);
  for I:=0 to High(W) do W[I]:='1100001';
  SaveOne('надмірне.sens',EncodeT5M(W));
  Check(not ReadPhysicalD7File(
    IncludeTrailingPathDelimiter(TempDir)+'надмірне.sens'),
    '129 D7 слів перевищили межу');
  Check(not ReadPhysicalD7File(
    IncludeTrailingPathDelimiter(TempDir)+'дані.lisp'),
    '.lisp неправомірно прийнято за фізичні дані');
  Check(not ReadPhysicalD7File(
    IncludeTrailingPathDelimiter(TempDir)+'відсутній.sens'),
    'Відсутній файл не відхилено');
  Check((PhysicalData='') and (Length(PhysicalSpans)=0),
    'Негативи не стерли фізичні адреси');
  Check(ReadPhysicalD7File(Good) and (PhysicalData=T5) and
    (PhysicalGrid.Cells[2,3]='[16,23)'),
    'Після негативів canonical D7 не відновився');
  { Після успішного допуску фізичні дані живуть тільки до нової дії. }
  Selector.ItemIndex:=2; ChangeDomain(Selector);
  Check((PhysicalData='') and (Length(PhysicalWords)=0) and
    (Length(PhysicalSpans)=0) and (PhysicalGrid.Cells[1,1]='') and
    (Pos('не завантажено',PhysicalNote.Caption)>0),
    'Перемикання домену залишило старі фізичні D7 дані');
  CanSelect:=True;
  PhysicalSelectCell(PhysicalGrid,1,1,CanSelect);
  MatrixSelectCell(Matrix,0,23,CanSelect);
  Check((Selector.ItemIndex=2) and (Matrix.RowCount=9) and
    (PhysicalData='') and (PhysicalGrid.Cells[1,1]=''),
    'Клік після очищення повернув застарілу D7 координату');
  Check(ReadPhysicalD7File(Good) and (PhysicalData=T5),
    'Після перемикання домену D7 не відновився');
  SurfaceSelector.ItemIndex:=0; SearchField.Text:='ф'; SearchButton.Click;
  Check((PhysicalData='') and (Length(PhysicalWords)=0) and
    (PhysicalGrid.Cells[1,1]='') and (Length(Hits)=1) and
    (Hits[0].Domain=7) and (Hits[0].Index=97),
    'Новий пошук залишив D7 файл або втратив точний ключ');
  Check(ReadPhysicalD7File(Good) and (PhysicalData=T5),
    'D7 після очищення пошуком не відновився');
  SearchField.Text:='()'; SearchButton.Click;
  Check((PhysicalData='') and (Length(PhysicalSpans)=0) and
    (Length(Hits)=0) and (Found.Items.Count=0),
    'Відмова пошуку лишила застарілу фізичну вибірку');
  Check(ReadPhysicalD7File(Good) and (PhysicalData=T5),
    'Після помилкового пошуку D7 не відновився');
  { Після явної зміни на D3 пошук D7-слова не перемикає головну матрицю:
    перевіряємо саме поточну D3, а не неіснуючий рядок 23. }
  Check((Matrix.ColCount=7) and (Matrix.RowCount=9) and
    (Matrix.Cells[0,2]='D3:001'),
    'Д7-файловий огляд зруйнував поточну D3 матрицю проєкцій');
  SecondEnabled.Checked:=True;
  Check((PhysicalData='') and (Length(PhysicalWords)=0) and
    (Length(PhysicalSpans)=0) and (PhysicalGrid.Cells[1,1]='') and
    SecondField.Enabled,
    'Другий LCL фільтр не скасував старий фізичний D7 snapshot');
  SecondEnabled.Checked:=False;
  Check((not SecondField.Enabled) and (PhysicalData=''),
    'Вимкнення другого фільтра відновило застарілі T5M байти');
  WriteLn('LCL-Д7-ФАЙЛ-ПРОЄКЦІЇ-ГАРАЗД ',
    'Lazarus=GTK2 T5M=канонічно слів=3 ',
    'адреси=трит/байт SYN=контроль ',
    'колонок=6 W1-пізній=відхилено 129=відхилено ',
    'помилки=атомарні відновлення=так зміна-домену=очищено пошук=очищено без-виконання=так ',
    'фізичний-клік=точно SYN=дані T5M=незмінно');
end;

procedure TProektsiiForm.SelfTestPhysicalD7(const TempDir:String);
begin TestPhysicalD7(TempDir) end;

procedure TProektsiiForm.ChangeDomain(Sender:TObject);
begin
  ClearPhysical;
  ClearHits;
  if FAuthorityRoot='' then Exit;
  if (Selector.ItemIndex>=0) and (Selector.ItemIndex<=9) then
    FillDomain(Selector.ItemIndex+1);
end;
{ G5.54: обидва явно задані написи — тільки людські проєкції.
  Другий фільтр (якщо ввімкнений) звужує той самий pinned exact-рядок;
  D7 — дані, не функції, D12+ не домислюємо з ширини.
  TSurfaceHits є host-адресами каталогу, публікація після проходу 2046. }
procedure TProektsiiForm.ClearHits;
begin
  SetLength(Hits,0);
  Found.Items.Clear;
end;

function TProektsiiForm.FindProjection(const SurfaceName:RawByteString;
  SurfaceColumn:Integer; const SecondName:RawByteString;
  SecondColumn:Integer; UseSecond:Boolean):Boolean;
const Names:array[0..5] of RawByteString=
  ('ук','укр','san','en','LISP','sym');
var Candidate:TSurfaceHits; Lines:TStringList;
    D,I,N:SizeInt; V:RawByteString;
begin
  Result:=False;
  ClearHits;
  Lines:=TStringList.Create;
  try
    try
      if (SurfaceColumn<0) or (SurfaceColumn>5) then
        raise EProektsiiError.Create('Оберіть одну з шести pinned проєкцій');
      if (Length(SurfaceName)=0) or (Length(SurfaceName)>1024) or
         (SurfaceName='()') then
        raise EProektsiiError.Create('Порожня/неприпустима текстова проєкція');
      if UseSecond then begin
        if (SecondColumn<0) or (SecondColumn>5) then
          raise EProektsiiError.Create('Невідома друга pinned проєкція');
        if (Length(SecondName)=0) or (Length(SecondName)>1024) or
           (SecondName='()') then
          raise EProektsiiError.Create('Порожня/неприпустима друга проєкція');
      end;
      SetLength(Candidate,0);
      N:=0;
      for D:=1 to 10 do begin
        if Length(Catalog[D])<>(SizeInt(1) shl D) then
          raise EProektsiiError.Create('Неповна pinned таблиця проєкцій');
        for I:=0 to High(Catalog[D]) do begin
          if (Catalog[D][I].Key.Width<>D) or
             (Catalog[D][I].Key.Bits<>I) then
            raise EProektsiiError.Create('Пошкоджена точна координата');
          V:=Catalog[D][I].Surface[SurfaceColumn];
          if (V<>'') and (V=SurfaceName) and
             ((not UseSecond) or
              ((Catalog[D][I].Surface[SecondColumn]<>'') and
               (Catalog[D][I].Surface[SecondColumn]=SecondName))) then begin
            SetLength(Candidate,N+1);
            Candidate[N].Domain:=D;
            Candidate[N].Index:=I;
            if UseSecond then
              Lines.Add('D'+IntToStr(D)+':'+
                String(KeyBits(Catalog[D][I].Key))+
                ' · '+String(Names[SurfaceColumn])+' = '+String(V)+
                ' ∩ '+String(Names[SecondColumn])+' = '+String(SecondName))
            else
              Lines.Add('D'+IntToStr(D)+':'+
                String(KeyBits(Catalog[D][I].Key))+
                ' · '+String(Names[SurfaceColumn])+' = '+String(V));
            Inc(N);
          end;
        end;
      end;
      if UseSecond and (N=0) then
        raise EProektsiiError.Create(
          'Немає однієї точної координати для двох проєкцій');
      Hits:=Candidate;
      Found.Items.Assign(Lines);
      Found.ItemIndex:=-1;
      if UseSecond then
        Status.Caption:='Перетин '+String(Names[SurfaceColumn])+
          ' і '+String(Names[SecondColumn])+': точних збігів '+
          IntToStr(N)+' (D1–D10). Назва НЕ доказ викличності'
      else
        Status.Caption:=String(Names[SurfaceColumn])+
          ': точних збігів '+IntToStr(N)+
          ' (усі D1–D10). Назва НЕ доказ викличності';
      Result:=True;
    except
      on E:Exception do begin
        ClearHits;
        Status.Caption:='Помилка пошуку проєкції: '+E.Message;
      end;
    end;
  finally Lines.Free end;
end;

{ Зміна будь-якої з умов робить попередні адреси недійсними до
  нового явного натискання кнопки. Запозичені фізичні T5M байти і їхні
  D7 адреси стираються разом з host-переліком збігів. }
procedure TProektsiiForm.SearchInputChanged(Sender:TObject);
begin
  SecondSurface.Enabled:=SecondEnabled.Checked;
  SecondField.Enabled:=SecondEnabled.Checked;
  ClearPhysical;
  ClearHits;
  Status.Caption:='Умови змінено; запустіть точний пошук повторно';
end;

procedure TProektsiiForm.SearchClick(Sender:TObject);
begin
  ClearPhysical;
  FindProjection(RawByteString(SearchField.Text),SurfaceSelector.ItemIndex,
    RawByteString(SecondField.Text),SecondSurface.ItemIndex,
    SecondEnabled.Checked);
end;

{ Перехід лише за збереженим exact-key, НЕ за іменем чи кодпойнтом. }
procedure TProektsiiForm.JumpToHit(HitIndex:SizeInt);
var D,I:SizeInt;
begin
  if (HitIndex<0) or (HitIndex>High(Hits)) then
    raise EProektsiiError.Create('Невідомий результат пошуку');
  D:=Hits[HitIndex].Domain;
  I:=Hits[HitIndex].Index;
  if (D<1) or (D>10) or (I<0) or (I>=Length(Catalog[D])) or
     (Catalog[D][I].Key.Width<>D) or
     (Catalog[D][I].Key.Bits<>I) then
    raise EProektsiiError.Create('Пошкоджений exact результат пошуку');
  Selector.ItemIndex:=D-1;
  FillDomain(D);
  Matrix.Row:=I+1;
  Matrix.Col:=0;
  Status.Caption:='Показано точне D'+IntToStr(D)+':'+
    String(KeyBits(Catalog[D][I].Key))+
    ' з усіма шістьма pinned проєкціями; не виклик функції';
end;

procedure TProektsiiForm.FoundClick(Sender:TObject);
begin
  if Found.ItemIndex>=0 then JumpToHit(Found.ItemIndex);
end;

procedure TProektsiiForm.FillDomain(D:Integer);
var I,J:Integer;
begin
  Check((D>=1) and (D<=10) and
    (Length(Catalog[D])=(1 shl D)),'Неповна pinned таблиця');
  Matrix.RowCount:=Length(Catalog[D])+1;
  for I:=0 to High(Catalog[D]) do begin
    Matrix.Cells[0,I+1]:='D'+IntToStr(D)+':'+String(KeyBits(Catalog[D][I].Key));
    for J:=0 to 5 do
      Matrix.Cells[J+1,I+1]:=SurfaceForDisplay(Catalog[D][I].Surface[J]);
  end;
  Status.Caption:='D'+IntToStr(D)+': '+IntToStr(Length(Catalog[D]))+
    ' exact-координат; 6 людських проєкцій; не виконавчий реєстр';
end;
procedure TProektsiiForm.SelfTest;
begin
  Check(Length(Catalog[7])=128,'D7 v2 не містить 128 координат');
  Check((Catalog[7][22].Surface[0]='') and (Catalog[7][22].Surface[4]=''),
    'D7 SYN має лишатися без друкованої назви/функції');
  Check(SameProjectedText(Catalog[4][5].Surface[0],'порожнє?'),'D4 ук не зчитано');
  Check(SameProjectedText(Catalog[4][5].Surface[1],'порожній?'),'D4 укр не відрізняється');
  Check(SameProjectedText(Catalog[3][1].Surface[2],'svarūpa'),'D3 san IAST втрачено');
  Check(Catalog[3][1].Surface[3]='quote','D3 en проєкцію втрачено');
  Check(Catalog[3][1].Surface[4]='QUOTE','D3 LISP як дані втрачено');
  FillDomain(7);
  Check(Matrix.RowCount=129,'LCL grid D7 розміру 128 не відображено');
  Check(Matrix.Cells[0,23]='D7:0010110','D7 SYN втратив провідні нулі');
  Check(SameProjectedText(RawByteString(Matrix.Cells[1,23]),'(відсутня)'),
    'D7 недруковану адресу вигадано');
  FillDomain(10);
  Check(Matrix.RowCount=1025,'LCL grid D10 розміру 1024 не відображено');
  Check(Matrix.Cells[0,1024]='D10:1111111111','D10 exact-ключ втрачено');
  FillDomain(4);
  Check(Matrix.Cells[1,6]<>Matrix.Cells[2,6],
    'LCL злив ук та укр в одну поверхню');
  { LCL натискання на всі шість проєкцій; дубльовані назви
    повинні показати дві exact ідентичності, а не callable dispatch. }
  Check((SearchPanel.Parent=Self) and (SearchField.Parent=SearchPanel) and
    (SurfaceSelector.Items.Count=6) and (Found.Parent=Self) and
    (SearchButton.Parent=SearchPanel),
    'Справжні LCL віджети шести проєкцій відсутні');
  SurfaceSelector.ItemIndex:=2; SearchField.Text:='svarūpa';
  SearchButton.Click;
  Check((Length(Hits)=1) and (Hits[0].Domain=3) and
    (Hits[0].Index=1) and (Found.Items.Count=1) and
    (Pos('D3:001',Found.Items[0])=1),
    'san IAST не визначив точну D3:001 координату');
  Found.ItemIndex:=0; FoundClick(Found);
  Check((Selector.ItemIndex=2) and (Matrix.Row=2) and
    (Matrix.Cells[0,2]='D3:001') and
    (Matrix.Cells[3,2]='svarūpa') and
    (Matrix.Cells[4,2]='quote') and
    (Matrix.Cells[5,2]='QUOTE'),
    'LCL вибір san не показав шість pinned проєкцій D3:001');
  SurfaceSelector.ItemIndex:=3; SearchField.Text:='quote';
  SearchButton.Click;
  Check((Length(Hits)=1) and (Hits[0].Domain=3) and
    (Hits[0].Index=1), 'en quote не підтвердив D3:001');
  SurfaceSelector.ItemIndex:=4; SearchField.Text:='QUOTE';
  SearchButton.Click;
  Check((Length(Hits)=1) and (Hits[0].Domain=3) and
    (Hits[0].Index=1), 'LISP QUOTE є лише історичною проєкцією');
  SurfaceSelector.ItemIndex:=0; SearchField.Text:='порожнє?';
  SearchButton.Click;
  Check((Length(Hits)=1) and (Hits[0].Domain=4) and
    (Hits[0].Index=5),'коротка ук D4:0101 втрачена');
  SurfaceSelector.ItemIndex:=1; SearchField.Text:='порожній?';
  SearchButton.Click;
  Check((Length(Hits)=1) and (Hits[0].Domain=4) and
    (Hits[0].Index=5),'довга укр D4:0101 змішалася з ук');
  Found.ItemIndex:=0; Found.Click;
  Check((Matrix.Cells[0,6]='D4:0101') and
    (Matrix.Row=6) and
    (Matrix.Cells[1,6]<>Matrix.Cells[2,6]),
    'клік LCL не перемкнув матрицю до точної D4:0101');
  { Pinned en=map одночасно D6:101000 і D8:11000101. }
  SurfaceSelector.ItemIndex:=3; SearchField.Text:='map';
  SearchButton.Click;
  Check((Length(Hits)=2) and (Found.Items.Count=2) and
    (Hits[0].Domain=6) and (Hits[0].Index=40) and
    (Hits[1].Domain=8) and (Hits[1].Index=197) and
    (Pos('D6:101000',Found.Items[0])=1) and
    (Pos('D8:11000101',Found.Items[1])=1),
    'en=map приховав дві різні exact SENS координати');
  Found.ItemIndex:=1; Found.Click;
  Check((Selector.ItemIndex=7) and (Matrix.Row=198) and
    (Matrix.Cells[0,198]='D8:11000101') and
    (Found.Items.Count=2),
    'другий map-результат перетворив назву на dispatch');
  SurfaceSelector.ItemIndex:=5;
  SearchField.Text:=#34+#39+#34; { sym цитована апострофа }
  SearchButton.Click;
  Check((Length(Hits)=2) and (Hits[0].Domain=3) and
    (Hits[0].Index=1) and (Hits[1].Domain=7) and
    (Hits[1].Index=39),
    'символьна цитата не зберегла дві exact ідентичності');
  SurfaceSelector.ItemIndex:=0; SearchField.Text:='ф';
  SearchButton.Click;
  Check((Length(Hits)=1) and (Hits[0].Domain=7) and
    (Hits[0].Index=97),
    'українське ф має pinned D7:1100001');
  SearchField.Text:='()'; SearchButton.Click;
  Check((Length(Hits)=0) and (Found.Items.Count=0) and
    (Pos('Помилка пошуку проєкції:',Status.Caption)=1),
    '() відсутня поверхня стала функцією/ключем');
  SearchField.Text:=''; SearchButton.Click;
  Check((Length(Hits)=0) and (Found.Items.Count=0),
    'порожній пошук залишив попередні адреси');
  SurfaceSelector.ItemIndex:=3; SearchField.Text:='Map';
  SearchButton.Click;
  Check((Length(Hits)=0) and (Found.Items.Count=0) and
    (Pos('точних збігів 0',Status.Caption)>0),
    'неявна зміна регістру en перетворила Map у map');
  SearchField.Text:='map'; SearchButton.Click;
  Check(Length(Hits)=2,'після відмови пошук pinned en не відновився');
  { Справжні LCL віджети другого явного pinned фільтра. }
  Check((SecondEnabled.Parent=SearchPanel) and
    (SecondSurface.Parent=SearchPanel) and (SecondField.Parent=SearchPanel) and
    (SecondSurface.Items.Count=6) and (not SecondEnabled.Checked) and
    (not SecondSurface.Enabled) and (not SecondField.Enabled),
    'LCL другий фільтр не справжній або не opt-in');
  SurfaceSelector.ItemIndex:=5; SearchField.Text:=#34+#39+#34;
  SearchButton.Click;
  Check(Length(Hits)=2,'до уточнення sym повинно мати дві адреси');
  SecondEnabled.Checked:=True;
  Check((Length(Hits)=0) and (Found.Items.Count=0) and
    SecondField.Enabled and SecondSurface.Enabled,
    'ввімкнення другої проєкції лишило застарілі результати');
  SecondSurface.ItemIndex:=1;SecondField.Text:='як-є';
  SearchButton.Click;
  Check((Length(Hits)=1) and (Hits[0].Domain=3) and (Hits[0].Index=1) and
    (Found.Items.Count=1) and (Pos('D3:001',Found.Items[0])=1),
    'sym + укр як-є не звузили до єдиної D3:001');
  Found.ItemIndex:=0;Found.Click;
  Check((Matrix.Cells[0,2]='D3:001') and (Matrix.Row=2),
    'перетин не переходить по exact D3 бітах');
  SecondField.Text:=#34+#39+#34;
  Check((Length(Hits)=0) and (Found.Items.Count=0),
    'редагування другого написання лишило старий D3 ключ');
  SearchButton.Click;
  Check((Length(Hits)=1) and (Hits[0].Domain=7) and (Hits[0].Index=39) and
    (Pos('D7:0100111',Found.Items[0])=1),
    'sym + укр quoted апострофа не відокремили D7 дані');
  Found.ItemIndex:=0;Found.Click;
  Check((Matrix.Cells[0,40]='D7:0100111') and (Matrix.Row=40),
    'LCL перехід D7 втратив провідні нулі або ключ');
  SecondSurface.ItemIndex:=5; SecondField.Text:=#34+#39+#34;
  SearchButton.Click;
  Check((Length(Hits)=2) and (Hits[0].Domain=3) and (Hits[1].Domain=7),
    'дві однакові sym проєкції не повинні прибирати неоднозначність');
  SecondField.Text:='()'; SearchButton.Click;
  Check((Length(Hits)=0) and (Found.Items.Count=0) and
    (Pos('Помилка пошуку проєкції:',Status.Caption)=1),
    'порожня друга проєкція не відхилена атомарно');
  SecondSurface.ItemIndex:=1; SecondField.Text:='несумісна-назва';
  SearchButton.Click;
  Check((Length(Hits)=0) and (Found.Items.Count=0) and
    (Pos('Помилка пошуку проєкції:',Status.Caption)=1),
    'суперечливі дві проєкції повинні бути відхилені');
  SecondField.Text:='як-є'; SearchButton.Click;
  Check((Length(Hits)=1) and (Hits[0].Domain=3),
    'відновлення після негативів не знайшло pinned D3');
  SecondEnabled.Checked:=False;
  Check((Length(Hits)=0) and (Found.Items.Count=0) and
    (not SecondSurface.Enabled) and (not SecondField.Enabled),
    'вимкнення другого фільтра лишило старий результат');
  SearchButton.Click;
  Check((Length(Hits)=2) and (Hits[0].Domain=3) and (Hits[1].Domain=7),
    'старий режим пошуку не відновив обидві sym координати');
  WriteLn('LCL-ПЕРЕТИН-ПРОЄКЦІЙ-ГАРАЗД Lazarus=GTK2 D3=001',
    ' D7=0100111 два-символьні=2 відмови=атомарні відновлення=так');
  Selector.ItemIndex:=6; ChangeDomain(Selector);
  Check((Length(Hits)=0) and (Found.Items.Count=0) and
    (Matrix.Cells[0,23]='D7:0010110') and
    (Matrix.Cells[1,23]='(відсутня)'),
    'ручна зміна домену лишила stale пошук або вигадала SYN текст');
  WriteLn('LCL-ШІСТЬ-ПРОЄКЦІЙ-ПОШУК-ГАРАЗД D1-D10=2046',
    ' колонок=ук/укр/san/en/LISP/sym',
    ' san=svarūpa en=quote LISP=QUOTE',
    ' en-map=2 символьна-цитата=2',
    ' D7-SYN=відсутній unicode=точно',
    ' відмови=атомарні вибір=LCL');
  WriteLn('LCL-ПРОЄКЦІЇ-ГАРАЗД D1-D10=2046 D7=128 D10=1024 колонок=6');
end;

end.
