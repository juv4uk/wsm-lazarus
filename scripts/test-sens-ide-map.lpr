{ Справжній LCL/Xvfb тест форми, якою користується IDEIntf пакунок.
  Немає виконання .sens або прихованого текстового SENS dispatch. }
program test_sens_ide_map;
{$mode objfpc}{$H+}{$codepage utf8}
uses Interfaces,Forms,SysUtils,Classes,StdCtrls,sens_ide_window,sens_binary_inspector,sens_projection_explorer;
type
  TButtonClickAccess=class(TButton)
  public
    procedure TriggerClick;
  end;
  TOpenProbe=class
    Count:Integer;
    LastPath:String;
    SessionCount:Integer;
    CompilerCount:Integer;
    InspectorCount:Integer;
    ProjectionsCount:Integer;
    Inspector:TInspectorForm;
    Projections:TProektsiiForm;
    AuthorityRoot,WrongAuthorityRoot,FixturePath:String;
    procedure OpenPath(const Path:String);
    procedure OpenSession;
    procedure OpenCompiler;
    procedure OpenInspector;
    procedure OpenProjections;
  end;
procedure TButtonClickAccess.TriggerClick;
begin
  Click;
end;
procedure TOpenProbe.OpenPath(const Path:String);
begin
  Inc(Count);LastPath:=Path;
end;
procedure TOpenProbe.OpenSession;
begin
  Inc(SessionCount);
end;
procedure TOpenProbe.OpenCompiler;
begin
  Inc(CompilerCount);
end;

procedure TOpenProbe.OpenProjections;
begin
  if Projections=nil then Projections:=TProektsiiForm.Create(nil);
  Projections.LoadAuthority(AuthorityRoot);
  if Projections.LoadedDomainCount<>10 then
    raise Exception.Create('оглядач не завантажив усі десять pinned доменів');
  if (Projections.CurrentDomain<>3) or (Projections.CurrentRowCount<>8) then
    raise Exception.Create('оглядач не відкрив точну таблицю D3');
  { Неправильний pin має очистити всі десять таблиць, після чого
    той самий екземпляр повинен відновитися на чинному authority. }
  try
    Projections.LoadAuthority(WrongAuthorityRoot);
    raise Exception.Create('оглядач прийняв відсутній pinned root');
  except
    on E:Exception do begin
      if Projections.AuthorityRoot<>'' then
        raise Exception.Create('оглядач зберіг старий authority після відмови');
      if Projections.LoadedDomainCount<>0 then
        raise Exception.Create('оглядач зберіг старі домени після відмови');
      if Projections.InteractionEnabled then
        raise Exception.Create('оглядач залишив активні дії без pinned catalog');
    end;
  end;
  Projections.LoadAuthority(AuthorityRoot);
  if (Projections.LoadedDomainCount<>10) or
     (Projections.CurrentDomain<>3) or (Projections.CurrentRowCount<>8) or
     (not Projections.InteractionEnabled) then
    raise Exception.Create('оглядач не відновився на чинному pin');
  Projections.Show;
  Application.ProcessMessages;
  Inc(ProjectionsCount);
end;
procedure TOpenProbe.OpenInspector;
begin
  if Inspector=nil then Inspector:=TInspectorForm.Create(nil);
  if not Inspector.SetAuthorityRoot(AuthorityRoot) then
    raise Exception.Create('інспектор відхилив pinned root: '+Inspector.StatusText);
  if not Inspector.LoadFile(FixturePath) then
    raise Exception.Create('інспектор не зв’язав фізичний fixture: '+Inspector.StatusText);
  if Inspector.PhysicalWordCount<>3 then
    raise Exception.Create('інспектор втратив три фізичні слова fixture');
  { Заміна authority root має очистити старий snapshot до відмови;
    після повернення правильного pin інспектор повинен відновитися. }
  if Inspector.SetAuthorityRoot(WrongAuthorityRoot) then
    raise Exception.Create('інспектор прийняв відсутній pinned root');
  if (Inspector.AuthorityRoot<>'') or (Inspector.PhysicalWordCount<>0) or
     (Inspector.TreeNodeCount<>0) then
    raise Exception.Create('після відмови pinned root лишилися старі вузли');
  if not Inspector.SetAuthorityRoot(AuthorityRoot) then
    raise Exception.Create('інспектор не відновив pinned root');
  if not Inspector.LoadFile(FixturePath) then
    raise Exception.Create('інспектор не відновив фізичний fixture');
  Inspector.Show;
  Application.ProcessMessages;
  Inc(InspectorCount);
end;
procedure Need(Ok:Boolean;const Reason:String);
begin
  if not Ok then raise Exception.Create('КАРТА-IDE-ПРОВАЛ: '+Reason);
end;
var Window:TSensMapWindow;Probe:TOpenProbe;Root,WrongRoot,Fixture:String;
    SessionButton,CompilerButton,InspectorButton,ProjectionsButton:TButton;
begin
  if ParamCount<>3 then Halt(64);
  Root:=ParamStr(1);WrongRoot:=ParamStr(2);Fixture:=ParamStr(3);
  Application.Initialize;
  Probe:=TOpenProbe.Create;
  Probe.AuthorityRoot:=IncludeTrailingPathDelimiter(ExpandFileName(Root))+'external/sens';
  Probe.WrongAuthorityRoot:=WrongRoot;
  Probe.FixturePath:=Fixture;
  Window:=TSensMapWindow.Create(nil);
  try
    Need(Window.SetRepositoryRoot(Root),'дійсний корінь відхилено');
    Need(Window.EntryCount=9,'мапа має рівно 9 наявних координат шляхів');
    Need(ExpandFileName(Window.RepositoryRoot)=
      IncludeTrailingPathDelimiter(ExpandFileName(Root)),
      'мапа не зберегла обраний корінь');
    Need(not Window.OpenEntry(-1),'негативний індекс');
    Need(not Window.OpenEntry(9),'індекс поза межами');
    Need(not Window.OpenEntry(6),'без IDE callback відкриття заборонено');
    Need(Probe.SessionCount=0,'сеанс запустився без IDE callback');
    Need(not Window.OpenCompiler,'компілятор відкрився без IDE callback');
    Need(not Window.OpenInspector,'інспектор відкрився без IDE callback');
    Need(not Window.OpenProjections,'оглядач відкрився без IDE callback');
    Need(Probe.CompilerCount=0,'компілятор запустився без IDE callback');
    SessionButton:=TButton(Window.FindComponent('SENSOpenD3Session'));
    CompilerButton:=TButton(Window.FindComponent('SENSOpenCompiler'));
    InspectorButton:=TButton(Window.FindComponent('SENSOpenBinaryInspector'));
    ProjectionsButton:=TButton(Window.FindComponent('SENSOpenProjectionExplorer'));
    Need(SessionButton<>nil,'кнопку D3-сеансу не створено як компонент LCL');
    Need(CompilerButton<>nil,'кнопку компілятора не створено як компонент LCL');
    Need(InspectorButton<>nil,'кнопку фізичного інспектора не створено як компонент LCL');
    Need(ProjectionsButton<>nil,'кнопку оглядача проєкцій не створено як компонент LCL');
    Need(not SessionButton.Enabled,'D3-кнопка активна без IDE callback');
    Need(not CompilerButton.Enabled,'кнопка компілятора активна без IDE callback');
    Need(not InspectorButton.Enabled,'інспекторна кнопка активна без IDE callback');
    Need(not ProjectionsButton.Enabled,'кнопка проєкцій активна без IDE callback');
    Window.OnOpenPath:=@Probe.OpenPath;
    Window.OnOpenSession:=@Probe.OpenSession;
    Window.OnOpenCompiler:=@Probe.OpenCompiler;
    Window.OnOpenInspector:=@Probe.OpenInspector;
    Window.OnOpenProjections:=@Probe.OpenProjections;
    Need(SessionButton.Enabled,'D3-кнопка не активувалася після підключення IDE');
    Need(CompilerButton.Enabled,'кнопка компілятора не активувалася після підключення IDE');
    Need(InspectorButton.Enabled,'інспекторна кнопка не активувалася після підключення IDE');
    Need(ProjectionsButton.Enabled,'кнопка проєкцій не активувалася після підключення IDE');
    Window.Show;
    Application.ProcessMessages;
    Need(Window.Visible,'справжнє графічне LCL-вікно не показано');
    TButtonClickAccess(SessionButton).TriggerClick;
    Need(Probe.SessionCount=1,'реальна подія D3-кнопки не викликала IDE callback рівно один раз');
    TButtonClickAccess(CompilerButton).TriggerClick;
    Need(Probe.CompilerCount=1,'реальна подія кнопки компілятора не викликала IDE callback рівно один раз');
    TButtonClickAccess(InspectorButton).TriggerClick;
    TButtonClickAccess(ProjectionsButton).TriggerClick;
    Need(Probe.InspectorCount=1,'реальний клік не відкрив фізичний інспектор');
    Need(Probe.ProjectionsCount=1,'реальний клік не відкрив оглядач шести проєкцій');
    Need((Probe.Projections<>nil) and Probe.Projections.Visible and
      (Probe.Projections.LoadedDomainCount=10) and
      (Probe.Projections.CurrentDomain=3) and
      (Probe.Projections.CurrentRowCount=8),
      'форма проєкцій не завантажила реальні pinned D1-D10');
    Need((Probe.Inspector<>nil) and Probe.Inspector.Visible,
      'LCL-форми фізичного інспектора не видно');
    Need((Probe.Inspector.AuthorityRoot=IncludeTrailingPathDelimiter(ExpandFileName(Probe.AuthorityRoot))) and
      (Probe.Inspector.PhysicalWordCount=3) and (Probe.Inspector.TreeNodeCount=4),
      'інспектор не використав спільний pinned reader/binder/tree для фізичного fixture');
    Need(Window.OpenEntry(6),'не відкрився дійсний LCL інспектор');
    Need(Probe.Count=1,'рівно один IDE callback');
    Need(ExtractFileName(Probe.LastPath)='sens_binary_inspector.pas',
      'мапа відкрила не існуючий інспектор');
    Need(Window.OpenEntry(4),'не відкрився source WideIR');
    Need(Probe.Count=2,'другий IDE callback');
    Need(ExtractFileName(Probe.LastPath)='wsm.irwidefront.pas',
      'неправильний компіляторний файл');
    Need(not Window.SetRepositoryRoot(WrongRoot),
      'неправильний корінь допущено');
    Need(Window.EntryCount=0,'старий snapshot лишився після відмови');
    Need(Window.RepositoryRoot='','після відмови лишився попередній корінь');
    Need(not Window.OpenEntry(6),'відкриття після відмови');
    Need(Probe.Count=2,'callback після відмови');
    Need(Window.SetRepositoryRoot(Root),'відновлення кореня');
    Need(Window.EntryCount=9,'відновлення повної карти');
    Need(ExpandFileName(Window.RepositoryRoot)=
      IncludeTrailingPathDelimiter(ExpandFileName(Root)),
      'не відновлено вибраний корінь');
    WriteLn('SENS-LAZARUS-IDE-МАПА-ГАРАЗД: LCL=так файлів=9 відкриттів=2 сеанс-D3-клік=1 компілятор-клік=1 інспектор-клік=1 проєкції-клік=1 D1-D10=10 фізичні-слова=3 pin-відмова=очищено pin-відновлення=так негативи=12 відновлення=так');
  finally
    Window.Free;
    if Probe.Inspector<>nil then Probe.Inspector.Free;
    if Probe.Projections<>nil then Probe.Projections.Free;
    Probe.Free;
  end;
end.
