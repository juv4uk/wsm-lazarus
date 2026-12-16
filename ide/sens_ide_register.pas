{ Підключення команди SENS до справжньої Lazarus IDE, без нового
  reader, compiler, executor, registry або зміни pinned законів. }
unit sens_ide_register;
{$mode objfpc}{$H+}{$codepage utf8}
interface
procedure Register;
implementation
uses SysUtils, Classes, Forms, Controls, Dialogs, MenuIntf, LazIDEIntf,
     sens_ide_window,sens_ide_compiler,sens_d3_session_window,
     sens_binary_inspector,sens_projection_explorer;

type
  TSensIDEBridge=class
  private
    FWindow:TSensMapWindow;
    FCompiler:TSensIDECompiler;
    FSessionWindow:TSensD3SessionWindow;
    FInspectorWindow:TInspectorForm;
    FProjectionsWindow:TProektsiiForm;
    procedure HideWindow(Sender:TObject;var CloseAction:TCloseAction);
  public
    procedure ShowMap(Sender:TObject);
    procedure ShowCompiler(Sender:TObject);
    procedure ShowSession(Sender:TObject);
    procedure ShowInspector(Sender:TObject);
    procedure ShowProjections(Sender:TObject);
    procedure OpenSessionFromMap;
    procedure OpenCompilerFromMap;
    procedure OpenInspectorFromMap;
    procedure OpenProjectionsFromMap;
    procedure OpenPath(const Path:String);
    destructor Destroy;override;
  end;
var Bridge:TSensIDEBridge;

procedure TSensIDEBridge.HideWindow(Sender:TObject;var CloseAction:TCloseAction);
begin CloseAction:=caHide end;

procedure TSensIDEBridge.ShowMap(Sender:TObject);
begin
  if FWindow=nil then begin
    FWindow:=TSensMapWindow.Create(nil);
    FWindow.OnClose:=@HideWindow;
    FWindow.OnOpenPath:=@OpenPath;
    FWindow.OnOpenSession:=@OpenSessionFromMap;
    FWindow.OnOpenCompiler:=@OpenCompilerFromMap;
    FWindow.OnOpenInspector:=@OpenInspectorFromMap;
    FWindow.OnOpenProjections:=@OpenProjectionsFromMap;
  end;
  FWindow.Show;
  FWindow.BringToFront;
end;

{ Замість зовнішнього shell-процесу використовуємо IDEIntf.
  Документ .lpi відкривається як проєкт, інші шляхи — як файли.
  Тут не здійснюється запуск або семантичне розпізнавання SENS.
  1) Чому .lpi потребує DoOpenProjectFile, а не компілятора?
  2) Чому .sens тут можна переглядати, але не виконувати?
  3) Хто володіє вікном між повторними викликами меню?
  4) Де перевірено існування файлу? }
{ Друга IDE-команда відкриває сам Lazarus TForm над спільним
  headless BuildVerifiedWideELF. Жодного окремого процесу GUI. }
procedure TSensIDEBridge.ShowCompiler(Sender:TObject);
begin
  if FCompiler=nil then begin
    FCompiler:=TSensIDECompiler.Create(nil);
    FCompiler.OnClose:=@HideWindow;
  end;
  { Корінь мапи синхронізується при кожному відкритті, не лише при створенні. }
  if (FWindow<>nil) and (FWindow.RepositoryRoot<>'') then
    FCompiler.SetRepositoryRoot(FWindow.RepositoryRoot);
  FCompiler.Show;
  FCompiler.BringToFront;
end;

{ Типізовані callback-и без Sender не запускають процес і не дублюють форми. }
procedure TSensIDEBridge.OpenSessionFromMap;
begin
  ShowSession(nil);
end;

procedure TSensIDEBridge.OpenCompilerFromMap;
begin
  ShowCompiler(nil);
end;

procedure TSensIDEBridge.OpenInspectorFromMap;
begin
  ShowInspector(nil);
end;

procedure TSensIDEBridge.OpenProjectionsFromMap;
begin
  ShowProjections(nil);
end;

{ Один LCL-оглядач pinned D1–D10 та шести проєкцій у тому самому процесі IDE.
  Це перегляд даних і пошук збігів; не створює evaluator або dispatch. }
procedure TSensIDEBridge.ShowProjections(Sender:TObject);
var Root,PinnedRoot:String; Picker:TSelectDirectoryDialog;
begin
  try
    Root:='';
    if FWindow<>nil then Root:=FWindow.RepositoryRoot;
    if Root='' then Root:=GetEnvironmentVariable('SENS_REPO_ROOT');
    if Root='' then begin
      Picker:=TSelectDirectoryDialog.Create(nil);
      try
        Picker.Title:='Оберіть корінь wsm-lazarus із pinned SENS';
        if not Picker.Execute then Exit;
        Root:=Picker.FileName;
      finally
        Picker.Free;
      end;
    end;
    Root:=IncludeTrailingPathDelimiter(ExpandFileName(Root));
    PinnedRoot:=IncludeTrailingPathDelimiter(ExpandFileName(Root+'external/sens'));
    if not FileExists(Root+'AGENTS.md') then
      raise Exception.Create('не знайдено корінь wsm-lazarus');
    if FProjectionsWindow=nil then begin
      FProjectionsWindow:=TProektsiiForm.Create(nil);
      FProjectionsWindow.OnClose:=@HideWindow;
    end;
    if FProjectionsWindow.AuthorityRoot<>PinnedRoot then
      FProjectionsWindow.LoadAuthority(PinnedRoot);
    FProjectionsWindow.Show;
    FProjectionsWindow.BringToFront;
  except
    on E:Exception do
      MessageDlg('Не вдалося відкрити оглядач проєкцій SENS: '+E.Message,
        mtError,[mbOK],0);
  end;
end;

{ Той самий physical-inspector TForm тепер живе безпосередньо в IDE.
  Reader, binder, binary tree та D7 проєкції повторно використовуються
  з sens_binary_inspector; ніякого другого CLI-процесу або копії логіки. }
procedure TSensIDEBridge.ShowInspector(Sender:TObject);
var Root,PinnedRoot:String; Picker:TSelectDirectoryDialog;
begin
  try
    Root:='';
    if FWindow<>nil then Root:=FWindow.RepositoryRoot;
    if Root='' then Root:=GetEnvironmentVariable('SENS_REPO_ROOT');
    if Root='' then begin
      Picker:=TSelectDirectoryDialog.Create(nil);
      try
        Picker.Title:='Оберіть корінь wsm-lazarus із pinned SENS';
        if not Picker.Execute then Exit;
        Root:=Picker.FileName;
      finally
        Picker.Free;
      end;
    end;
    Root:=IncludeTrailingPathDelimiter(ExpandFileName(Root));
    PinnedRoot:=IncludeTrailingPathDelimiter(
      ExpandFileName(Root+'external/sens'));
    if not FileExists(Root+'AGENTS.md') then
      raise Exception.Create('не знайдено корінь wsm-lazarus');
    if FInspectorWindow=nil then begin
      FInspectorWindow:=TInspectorForm.Create(nil);
      FInspectorWindow.OnClose:=@HideWindow;
    end;
    if (FInspectorWindow.AuthorityRoot<>PinnedRoot) and
       (not FInspectorWindow.SetAuthorityRoot(PinnedRoot)) then
      raise Exception.Create(FInspectorWindow.StatusText);
    FInspectorWindow.Show;
    FInspectorWindow.BringToFront;
  except
    on E:Exception do
      MessageDlg('Не вдалося відкрити фізичний інспектор SENS: '+E.Message,
        mtError,[mbOK],0);
  end;
end;

procedure TSensIDEBridge.ShowSession(Sender:TObject);
var
  Root, PinnedRoot:String;
  Picker:TSelectDirectoryDialog;
begin
  try
    Root:='';
    if FWindow<>nil then Root:=FWindow.RepositoryRoot;
    if Root='' then Root:=GetEnvironmentVariable('SENS_REPO_ROOT');
    if Root='' then begin
      Picker:=TSelectDirectoryDialog.Create(nil);
      try
        Picker.Title:='Оберіть корінь wsm-lazarus із pinned SENS';
        if not Picker.Execute then Exit;
        Root:=Picker.FileName;
      finally
        Picker.Free;
      end;
    end;

    Root:=IncludeTrailingPathDelimiter(ExpandFileName(Root));
    PinnedRoot:=ExcludeTrailingPathDelimiter(
      ExpandFileName(Root+'external/sens'));
    if (not FileExists(Root+'AGENTS.md')) or
       (not FileExists(PinnedRoot+'/contracts/language-contract-12.lisp')) or
       (not FileExists(PinnedRoot+'/lib/core1.sens')) then
      raise Exception.Create('немає перевіреного кореня та pinned SENS Contract 12.0');

    if FSessionWindow<>nil then begin
      { При зміні кореня не можна мовчки показувати стару сесію. }
      if CompareStr(FSessionWindow.PinnedRoot,PinnedRoot)<>0 then
        raise Exception.Create(
          'наявний D3-сеанс прив’язаний до іншого pinned SENS; перезапустіть IDE для зміни кореня');
    end else begin
      FSessionWindow:=TSensD3SessionWindow.Create(nil);
      try
        FSessionWindow.ConnectPinned(RawByteString(PinnedRoot));
        FSessionWindow.OnClose:=@HideWindow;
      except
        FreeAndNil(FSessionWindow);
        raise;
      end;
    end;
    FSessionWindow.Show;
    FSessionWindow.BringToFront;
  except
    on E:Exception do
      MessageDlg('Не вдалося відкрити обмежений D3-сеанс: '+E.Message,
        mtError,[mbOK],0);
  end;
end;

procedure TSensIDEBridge.OpenPath(const Path:String);
begin
  if SameText(ExtractFileExt(Path),'.lpi') then
    LazarusIDE.DoOpenProjectFile(Path,[ofAddToRecent])
  else
    LazarusIDE.DoOpenEditorFile(Path,-1,-1,
      [ofOnlyIfExists,ofAddToRecent,ofRegularFile]);
end;

destructor TSensIDEBridge.Destroy;
begin
  FWindow.Free;
  FCompiler.Free;
  FSessionWindow.Free;
  FInspectorWindow.Free;
  FProjectionsWindow.Free;
  inherited Destroy;
end;

procedure Register;
begin
  if Bridge=nil then Bridge:=TSensIDEBridge.Create;
  RegisterIDEMenuCommand(itmSecondaryTools,'SENSMapaProiektu',
    'SENS: мапа проєкту',@Bridge.ShowMap,nil,nil);
  RegisterIDEMenuCommand(itmSecondaryTools,'SENSVerifiedCompiler',
    'SENS: скомпілювати .sens',@Bridge.ShowCompiler,nil,nil);
  RegisterIDEMenuCommand(itmSecondaryTools,'SENSD3Session',
    'SENS: обмежений сеанс D3',@Bridge.ShowSession,nil,nil);
  RegisterIDEMenuCommand(itmSecondaryTools,'SENSBinaryInspector',
    'SENS: фізичний інспектор',@Bridge.ShowInspector,nil,nil);
  RegisterIDEMenuCommand(itmSecondaryTools,'SENSProjectionExplorer',
    'SENS: шість проєкцій і точний пошук',@Bridge.ShowProjections,nil,nil);
end;

finalization
  Bridge.Free;
end.
