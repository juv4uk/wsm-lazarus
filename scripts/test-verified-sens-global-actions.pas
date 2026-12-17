{ SPDX-License-Identifier: LicenseRef-VOLNOSTI }
{
  Перевіряє, що SENS workbench використовує upstream WSM action model.
  Це host/UI action registry witness, НЕ мовна семантика SENS.
}
program test_verified_sens_global_actions;
{$mode objfpc}{$H+}{$codepage utf8}

uses
  SysUtils,
  vy_actions,
  vy_app,
  vy_cells,
  vy_region,
  vy_star,
  vy_wm,
  wsm.sensactions,
  wsm.sensactions.wsm;

type
  TActionCaptionBytes = string[ActionCaptionMax];

  TActionProbe = class
    Executed: LongInt;
    procedure Run;
  end;

var
  WSMCalls: array[0..4] of LongInt;
  Registry: TActionRegistry;
  ErrorText: TActionError;
  Checks: LongInt;
  MapIndex, CompilerIndex, D3Index, InspectorIndex, ProjectionIndex: LongInt;
  BeforeCount: LongInt;
  Duplicate: TActionSpec;
  Accepted: Boolean;
  Probe: TActionProbe;
  WSMAppId: LongInt;
  WSMRegistry: PActionRegistry;
  WSMHandlers: TSensWorkbenchWSMHandlers;
  WSMWindowManager: TWm;
  WSMDamage: TRegion;
  WSMStarItem: TStarItem;
  WSMWindowIndex, WSMActionIndex: LongInt;

procedure TActionProbe.Run;
begin
  Inc(Executed);
end;

procedure DrawEmpty(var Grid: TCellGrid);
begin
  { Host UI draw callback; the test checks registration, not rendering. }
end;

procedure WSMOpenMap; begin Inc(WSMCalls[0]); end;
procedure WSMOpenCompiler; begin Inc(WSMCalls[1]); end;
procedure WSMOpenD3; begin Inc(WSMCalls[2]); end;
procedure WSMOpenInspector; begin Inc(WSMCalls[3]); end;
procedure WSMOpenProjections; begin Inc(WSMCalls[4]); end;

procedure Need(Condition: Boolean; const LabelText: String);
begin
  Inc(Checks);
  if not Condition then
  begin
    WriteLn(StdErr, 'SENS-ACTIONS-FAIL ', LabelText);
    Halt(1);
  end;
end;

function SameUTF8Caption(
  const Actual: TActionCaptionBytes;
  const Expected: UTF8String
): Boolean;
begin
  Result := Length(Actual) = Length(Expected);
  if not Result or (Length(Expected) = 0) then
    Exit;
  { TActionSpec.Caption is a short string, so compare its stored bytes
    with the explicit UTF-8 bytes without an implicit codepage conversion. }
  Result := CompareMem(@Actual[1], @Expected[1], Length(Expected));
end;

begin
  Checks := 0;

  Need(SensWorkbenchActionsInit(Registry, ErrorText),
    'каталог дій не ініціалізувався');
  Need(ErrorText = '', 'помилка лишилася після успішної ініціалізації');
  Need(Registry.Count = SensWorkbenchActionCount,
    'кількість дій не збігається');

  MapIndex := SensWorkbenchActionIndex(Registry, SensActionMapOpen);
  CompilerIndex := SensWorkbenchActionIndex(Registry, SensActionCompilerOpen);
  D3Index := SensWorkbenchActionIndex(Registry, SensActionD3SessionOpen);
  InspectorIndex := SensWorkbenchActionIndex(Registry, SensActionInspectorOpen);
  ProjectionIndex := SensWorkbenchActionIndex(Registry, SensActionProjectionsOpen);

  Need(MapIndex >= 0, 'немає стабільної дії мапи');
  Need(CompilerIndex >= 0, 'немає стабільної дії компілятора');
  Need(D3Index >= 0, 'немає стабільної дії D3');
  Need(InspectorIndex >= 0, 'немає стабільної дії інспектора');
  Need(ProjectionIndex >= 0, 'немає стабільної дії проєкцій');

  Need(ActionRegistryFindId(Registry, SensActionMapOpen) = MapIndex,
    'lookup стабільного ID змінив індекс');
  Need(ActionRegistryContextCount(Registry, acWindow) = SensWorkbenchActionCount,
    'дії не належать контексту вікна');
  Need(ActionRegistryContextCount(Registry, acDesk) = SensWorkbenchActionCount,
    'глобальні дії не доступні з меню системи');
  Need(ActionRegistryContextCount(Registry, acIcon) = 0,
    'глобальна дія помилково додана до контексту значка');
  Need(ActionRegistryContextCount(Registry, acSelection) = 0,
    'глобальна дія помилково додана до контексту виділення');

  Need(SameUTF8Caption(Registry.Items[MapIndex].Caption, UTF8String('Мапа проєкту SENS')),
    'змінився підпис мапи');
  Need(SameUTF8Caption(Registry.Items[CompilerIndex].Caption, UTF8String('Компілятор WideIR')),
    'змінився підпис компілятора');
  Need(SameUTF8Caption(Registry.Items[D3Index].Caption, UTF8String('Обмежений сеанс D3')),
    'змінився підпис D3');
  Need(SameUTF8Caption(Registry.Items[InspectorIndex].Caption, UTF8String('Фізичний інспектор T5M')),
    'змінився підпис інспектора');
  Need(SameUTF8Caption(Registry.Items[ProjectionIndex].Caption, UTF8String('Огляд проєкцій доменів')),
    'змінився підпис проєкцій');

  Need(ActionCanRunInContext(Registry.Items[CompilerIndex], acWindow),
    'доступний компілятор не можна викликати у вікні');
  Need(ActionCanRunInContext(Registry.Items[CompilerIndex], acDesk),
    'глобальний компілятор недоступний із системного меню');
  Need(not ActionCanRunInContext(Registry.Items[CompilerIndex], acIcon),
    'глобальна дія доступна в контексті значка');

  BeforeCount := Registry.Count;
  Duplicate := Registry.Items[MapIndex];
  Accepted := ActionRegistryRegister(Registry, Duplicate, ErrorText);
  Need(not Accepted, 'дубль стабільного ID прийнято');
  Need(Registry.Count = BeforeCount, 'невдала реєстрація змінила реєстр');
  Need(ErrorText <> '', 'дубль не повернув причину відмови');

  Need(not SensWorkbenchSetActionState(
      Registry, SensActionCompilerOpen, aaDisabled, '', False, ErrorText),
    'вимкненій дії дозволено порожню причину');
  Need(Registry.Items[CompilerIndex].Availability = aaEnabled,
    'негативний перехід стану змінив дію');
  Need(ActionCanRunInContext(Registry.Items[CompilerIndex], acWindow),
    'невдала зміна стану заблокувала компілятор');

  Need(SensWorkbenchSetActionState(
      Registry, SensActionCompilerOpen, aaDisabled,
      'Lazarus IDE-компілятор ще не підключений', False, ErrorText),
    'не вдалося явно вимкнути непідключений інструмент');
  Need(not ActionCanRunInContext(Registry.Items[CompilerIndex], acWindow),
    'вимкнена дія лишилася викличною');
  Need(Registry.Items[CompilerIndex].DisabledReason <>
    '', 'вимкнена дія не зберегла пояснення');

  Probe := TActionProbe.Create;
  try
    Probe.Executed := 0;
    Need(not SensWorkbenchRunAction(Registry, SensActionCompilerOpen,
      acWindow, @Probe.Run, ErrorText),
      'вимкнений compiler callback був викликаний');
    Need(Probe.Executed = 0, 'вимкнена дія виконала callback');

    Need(not SensWorkbenchRunAction(Registry, SensActionMapOpen,
      acIcon, @Probe.Run, ErrorText),
      'глобальну дію викликали з контексту значка');
    Need(Probe.Executed = 0, 'неправильний контекст виконав callback');

    Need(not SensWorkbenchRunAction(Registry, 'sens.unknown',
      acWindow, @Probe.Run, ErrorText),
      'невідомий action ID був викликаний');
    Need(Probe.Executed = 0, 'невідомий ID виконав callback');

    Need(SensWorkbenchSetActionState(
        Registry, SensActionCompilerOpen, aaEnabled, '', False, ErrorText),
      'не вдалося відновити дію компілятора');
    Need(ActionCanRunInContext(Registry.Items[CompilerIndex], acWindow),
      'відновлена дія лишилася недоступною');

    Need(SensWorkbenchRunAction(Registry, SensActionMapOpen,
      acWindow, @Probe.Run, ErrorText),
      'віконна дія не передала керування callback');
    Need(Probe.Executed = 1, 'window callback не був виконаний рівно один раз');
    Need(SensWorkbenchRunAction(Registry, SensActionMapOpen,
      acDesk, @Probe.Run, ErrorText),
      'глобальна дія не передала керування callback');
    Need(Probe.Executed = 2, 'desk callback не був виконаний рівно один раз');
  finally
    Probe.Free;
  end;

  { Другий адаптер: справжній WSM AppDefine/AppActionBind/AppWhisker.
    Він використовує той самий upstream-контракт TActionRegistry, але окремий
    екземпляр реєстру, який належить конкретному WSM-застосунку. }
  WSMAppId := AppDefine('SENS', 80, 24, @DrawEmpty);
  Need(WSMAppId >= AppFirstUser, 'WSM не створив SENS app');

  WSMHandlers.OpenMap := @WSMOpenMap;
  WSMHandlers.OpenCompiler := @WSMOpenCompiler;
  WSMHandlers.OpenD3Session := @WSMOpenD3;
  WSMHandlers.OpenInspector := @WSMOpenInspector;
  WSMHandlers.OpenProjections := @WSMOpenProjections;

  Need(SensWorkbenchBindWSMApp(WSMAppId, WSMHandlers, ErrorText),
    'не вдалося прив’язати дії до WSM app: ' + String(ErrorText));
  Need(ErrorText = '', 'WSM adapter залишив помилку після успіху');

  WSMRegistry := AppActionRegistry(WSMAppId);
  Need(WSMRegistry <> nil, 'WSM app не повернув свій action registry');
  Need(WSMRegistry <> @Registry,
    'WSM app не отримав окремий per-app екземпляр реєстру');
  Need(WSMRegistry^.Count = SensWorkbenchActionCount,
    'WSM app має інший action registry або кількість дій');
  Need(ActionRegistryContextCount(WSMRegistry^, acWindow) =
    SensWorkbenchActionCount,
    'WSM app не бачить дії в контексті вікна');
  Need(ActionRegistryContextCount(WSMRegistry^, acDesk) =
    SensWorkbenchActionCount,
    'WSM app не бачить дії в глобальному контексті');
  Need(AppDeclared(WSMAppId), 'WSM AppDefine не зберіг оголошену програму');
  Need(AppTitle(WSMAppId) = 'SENS', 'WSM app має іншу назву');
  Need((WSMCalls[0] = 0) and (WSMCalls[1] = 0) and
       (WSMCalls[2] = 0) and (WSMCalls[3] = 0) and
       (WSMCalls[4] = 0),
    'реєстрація WSM app передчасно викликала UI callback');

  { Перевіряємо не лише факт успішного bind, а й меню, яке реально
    матеріалізує upstream window manager з per-app action registry. }
  WmInit(WSMWindowManager, 640, 480);
  RgnClear(WSMDamage);
  Need(AppOpen(WSMWindowManager, WSMAppId, WSMDamage),
    'WSM window manager не відкрив оголошений SENS app');
  WSMWindowIndex := WSMWindowManager.Count - 1;
  Need(WSMWindowIndex >= 0, 'WSM app не створив вікно');
  Need(WSMWindowManager.Win[WSMWindowIndex].AppId = WSMAppId,
    'WSM window належить іншому app');
  Need(WSMWindowManager.Apps[WSMAppId].MenuName[1] = 'SENS',
    'WSM не матеріалізував окремий заголовок меню SENS');
  Need(WSMWindowManager.Apps[WSMAppId].MenuCount[1] = SensWorkbenchActionCount,
    'WSM меню SENS має іншу кількість пунктів');
  for WSMActionIndex := 0 to SensWorkbenchActionCount - 1 do
  begin
    Need(SameUTF8Caption(
        WSMWindowManager.Apps[WSMAppId].MenuItems[1, WSMActionIndex].Text,
        UTF8String(WSMRegistry^.Items[WSMActionIndex].Caption)),
      'підпис пункту WSM меню не відповідає upstream action registry');
    Need(WSMWindowManager.Apps[WSMAppId].MenuItems[1, WSMActionIndex].Cmd =
        CmdAppBase + WSMActionIndex,
      'WSM меню не зв’язало пункт зі стабільною позицією action dispatcher');
  end;

  { Відкрити контекстні «вуса» в активному вікні та перевірити кожен
    фактично побудований промінь, його підпис і команду. }
  Need(AppContextMenu(
      WSMWindowManager,
      WSMWindowManager.Win[WSMWindowIndex].X + 1,
      WSMWindowManager.Win[WSMWindowIndex].Y + 1,
      WSMDamage),
    'WSM не відкрив контекстні «вуса» для активного SENS app');
  Need(WSMWindowManager.StarOpen,
    'WSM window manager не відкрив контекстне меню');
  Need(WSMWindowManager.StarMenu[0] = stMenuApp,
    'WSM відкрив не меню дій застосунку');
  Need(StarItemCount(stMenuApp) = SensWorkbenchActionCount,
    'WSM «вуса» містять не п’ять дій SENS');
  for WSMActionIndex := 0 to SensWorkbenchActionCount - 1 do
  begin
    WSMStarItem := StarItem(stMenuApp, WSMActionIndex);
    Need(SameUTF8Caption(
        WSMStarItem.Text,
        UTF8String(WSMRegistry^.Items[WSMActionIndex].Caption)),
      'підпис WSM «вуса» не відповідає action registry');
    Need(WSMStarItem.Act = saApp + CmdAppBase + WSMActionIndex,
      'WSM «вуса» не зберегли команду відповідної дії');
  end;

  { Перевірити доставку кожної з п’яти команд через чергу WSM,
    а не прямий виклик handler з тесту. }
  Need(WmFindApp(WSMWindowManager, WSMAppId) = WSMWindowIndex,
    'WSM не знаходить відкрите SENS app window');
  for WSMActionIndex := 0 to SensWorkbenchActionCount - 1 do
  begin
    Need(WmPostAppCmd(WSMWindowManager, WSMAppId,
        CmdAppBase + WSMActionIndex),
      'WSM не поставив дію в чергу команд');
    AppDispatch(WSMWindowManager, WSMDamage);
    Need(WSMCalls[WSMActionIndex] = 1,
      'WSM dispatcher не виконав очікуваний handler рівно один раз');
  end;
  Need(WSMWindowManager.AppCmdN = 0,
    'після dispatch у WSM залишилися невиконані команди');

  WriteLn('SENS-WSM-APP-PASS app=', WSMAppId,
    ' actions=', WSMRegistry^.Count,
    ' menu=5 whiskers=5 queued-dispatch=5 registry=per-app');
  WriteLn('SENS-GLOBAL-ACTIONS-PASS checks=', Checks,
    ' actions=', Registry.Count,
    ' source=external/wsm-desktop/ui/src/vy_actions.pas',
    ' duplicate=reject disabled-reason=required contexts=desk+window');

end.
