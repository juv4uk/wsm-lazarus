{ SPDX-License-Identifier: LicenseRef-VOLNOSTI }
{
  Headless witness для IDE-host adapter спільної WSM action model.
  Перевіряє лише реєстрацію, доступність і доставку UI callback-ів.
  Це не тест мовної семантики SENS та не доказ повної Lazarus IDE.
}
program test_verified_sens_ide_actions;
{$mode objfpc}{$H+}{$codepage utf8}

uses
  SysUtils,
  vy_actions,
  wsm.sensactions,
  wsm.sensactions.ide;

type
  TProbe = class
    Calls: array[0..4] of LongInt;
    procedure OpenMap;
    procedure OpenCompiler;
    procedure OpenD3Session;
    procedure OpenInspector;
    procedure OpenProjections;
  end;

var
  Probe: TProbe;
  Adapter: TSensWorkbenchIDEAdapter;
  Handlers: TSensWorkbenchIDEHandlers;
  Snapshot: TActionRegistry;
  ErrorText: TActionError;
  Checks: LongInt;
  MapIndex, CompilerIndex, D3Index, InspectorIndex, ProjectionIndex: LongInt;

procedure TProbe.OpenMap;
begin
  Inc(Calls[0]);
end;

procedure TProbe.OpenCompiler;
begin
  Inc(Calls[1]);
end;

procedure TProbe.OpenD3Session;
begin
  Inc(Calls[2]);
end;

procedure TProbe.OpenInspector;
begin
  Inc(Calls[3]);
end;

procedure TProbe.OpenProjections;
begin
  Inc(Calls[4]);
end;

procedure Need(Condition: Boolean; const LabelText: String);
begin
  Inc(Checks);
  if not Condition then
  begin
    WriteLn(StdErr, 'SENS-IDE-ACTIONS-FAIL ', LabelText);
    Halt(1);
  end;
end;

begin
  Checks := 0;
  Probe := TProbe.Create;
  Adapter := TSensWorkbenchIDEAdapter.Create;
  try
    Handlers := Default(TSensWorkbenchIDEHandlers);
    Handlers.OpenMap := @Probe.OpenMap;
    { Компілятор відсутній на старті й має лишитися явно вимкненим. }
    Handlers.OpenCompiler := nil;
    Handlers.OpenD3Session := @Probe.OpenD3Session;
    Handlers.OpenInspector := @Probe.OpenInspector;
    Handlers.OpenProjections := @Probe.OpenProjections;

    Need(Adapter.Initialize(Handlers, ErrorText),
      'IDE adapter не створив каталог дій: ' + String(ErrorText));
    Need(Adapter.Initialized, 'стан initialized не встановлено');
    Need(ErrorText = '', 'успішна ініціалізація залишила помилку');

    Need(Adapter.RegistrySnapshot(Snapshot, ErrorText),
      'немає знімка реєстру: ' + String(ErrorText));
    Need(Snapshot.Count = SensWorkbenchActionCount,
      'IDE adapter має іншу кількість стабільних дій');

    MapIndex := Adapter.ActionIndex(SensActionMapOpen);
    CompilerIndex := Adapter.ActionIndex(SensActionCompilerOpen);
    D3Index := Adapter.ActionIndex(SensActionD3SessionOpen);
    InspectorIndex := Adapter.ActionIndex(SensActionInspectorOpen);
    ProjectionIndex := Adapter.ActionIndex(SensActionProjectionsOpen);

    Need((MapIndex >= 0) and (CompilerIndex >= 0) and
         (D3Index >= 0) and (InspectorIndex >= 0) and
         (ProjectionIndex >= 0),
      'бракує одного зі стабільних action ID');

    Need(ActionRegistryContextCount(Snapshot, acDesk) = SensWorkbenchActionCount,
      'IDE actions не доступні у глобальному контексті');
    Need(ActionRegistryContextCount(Snapshot, acWindow) = SensWorkbenchActionCount,
      'IDE actions не доступні у віконному контексті');
    Need(ActionRegistryContextCount(Snapshot, acIcon) = 0,
      'глобальні IDE actions потрапили до контексту значка');
    Need(ActionRegistryContextCount(Snapshot, acSelection) = 0,
      'глобальні IDE actions потрапили до контексту виділення');

    Need(Snapshot.Items[CompilerIndex].Availability = aaDisabled,
      'непідключений компілятор має бути disabled');
    Need(Snapshot.Items[CompilerIndex].DisabledReason <>
         '', 'disabled-компілятор не пояснює свій стан');
    Need(not Adapter.Execute(SensActionCompilerOpen, acWindow, ErrorText),
      'компілятор без handler виконався');
    Need(ErrorText <> '', 'відмова компілятора не пояснена');
    Need(Probe.Calls[1] = 0, 'відсутній компілятор викликав callback');

    Need(not Adapter.SetActionState(SensActionCompilerOpen, aaEnabled, '', False, ErrorText),
      'дію без handler дозволено ввімкнути');
    Need(ErrorText <> '', 'відмова ввімкнення без handler не пояснена');

    Need(Adapter.SetHandler(SensActionCompilerOpen, @Probe.OpenCompiler, '', ErrorText),
      'не вдалося підключити IDE compiler handler');
    Need(not Adapter.Execute(SensActionCompilerOpen, acWindow, ErrorText),
      'підключення handler мовчки ввімкнуло disabled-дію');
    Need(ErrorText <> '', 'disabled-дія не зберегла причину відмови');

    Need(Adapter.SetActionState(SensActionCompilerOpen, aaEnabled, '', False, ErrorText),
      'не вдалося явно ввімкнути підключений compiler handler');
    Need(Adapter.Execute(SensActionCompilerOpen, acWindow, ErrorText),
      'підключений compiler handler не виконався');
    Need(Probe.Calls[1] = 1, 'compiler callback викликано не рівно один раз');

    Need(not Adapter.Execute(SensActionMapOpen, acIcon, ErrorText),
      'глобальну дію дозволено викликати з контексту значка');
    Need(ErrorText <> '', 'відмова неправильного контексту не пояснена');
    Need(Probe.Calls[0] = 0, 'неправильний контекст викликав map callback');

    Need(not Adapter.Execute('sens.unknown', acWindow, ErrorText),
      'невідомий action ID виконався');
    Need(ErrorText <> '', 'невідомий action ID не повернув помилку');

    Need(Adapter.SetActionState(SensActionMapOpen, aaDisabled,
      'Мапу тимчасово вимкнено', False, ErrorText),
      'не вдалося вимкнути map із причиною');
    Need(not Adapter.Execute(SensActionMapOpen, acDesk, ErrorText),
      'disabled map виконався');
    Need(ErrorText = 'Мапу тимчасово вимкнено',
      'IDE adapter не повернув точну disabled-причину');
    Need(Probe.Calls[0] = 0, 'disabled map викликав callback');

    Need(Adapter.SetHandler(SensActionCompilerOpen, nil,
      'Компілятор закрито', ErrorText),
      'не вдалося від’єднати compiler handler');
    Need(not Adapter.SetActionState(SensActionCompilerOpen, aaEnabled, '', False, ErrorText),
      'від’єднаний compiler handler дозволив повторне ввімкнення');

    { Повертаємо повний набір handler-ів і перевіряємо всі п’ять шляхів. }
    Need(Adapter.SetHandler(SensActionMapOpen, @Probe.OpenMap, '', ErrorText),
      'не вдалося повернути map handler');
    Need(Adapter.SetActionState(SensActionMapOpen, aaEnabled, '', False, ErrorText),
      'не вдалося ввімкнути map');
    Need(Adapter.SetHandler(SensActionCompilerOpen, @Probe.OpenCompiler, '', ErrorText),
      'не вдалося повернути compiler handler');
    Need(Adapter.SetActionState(SensActionCompilerOpen, aaEnabled, '', False, ErrorText),
      'не вдалося ввімкнути compiler');
    Need(Adapter.Execute(SensActionMapOpen, acDesk, ErrorText),
      'глобальна map дія не доставила callback');
    Need(Adapter.Execute(SensActionCompilerOpen, acWindow, ErrorText),
      'window compiler дія не доставила callback');
    Need(Adapter.Execute(SensActionD3SessionOpen, acWindow, ErrorText),
      'D3 дія не доставила callback');
    Need(Adapter.Execute(SensActionInspectorOpen, acWindow, ErrorText),
      'інспектор не доставив callback');
    Need(Adapter.Execute(SensActionProjectionsOpen, acWindow, ErrorText),
      'проєкції не доставили callback');

    Need(Probe.Calls[0] = 1, 'map callback має один виклик');
    Need(Probe.Calls[1] = 2, 'compiler callback має два виклики');
    Need(Probe.Calls[2] = 1, 'D3 callback має один виклик');
    Need(Probe.Calls[3] = 1, 'inspector callback має один виклик');
    Need(Probe.Calls[4] = 1, 'projection callback має один виклик');

    Need(not Adapter.Initialize(Handlers, ErrorText),
      'повторна ініціалізація перезаписала активний реєстр');

    WriteLn('SENS-IDE-ACTIONS-PASS checks=', Checks,
      ' actions=', Snapshot.Count,
      ' desk+window=5 missing-handler=disabled callback-dispatch=5');
  finally
    Adapter.Free;
    Probe.Free;
  end;
end.
