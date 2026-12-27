{ SPDX-License-Identifier: LicenseRef-VOLNOSTI }
{
  Каталог дій SENS поверх спільної чистої моделі WSM Desktop.

  Джерело ActionRegistry: external/wsm-desktop/ui/src/vy_actions.pas
  pinned commit: 008b7ac08cb424637219df898226f84ecea825a9.
  Не копіювати типи, реєстр чи правила в цей модуль: тут лише п'ять
  стабільних SENS action IDs та їхні українські підписи/контексти.

  Цей модуль не знає про Lazarus, IDEIntf, меню або вікна. LCL/IDEIntf
  та WSM shell — окремі адаптери над тим самим TActionRegistry.
}
unit wsm.sensactions;
{$mode objfpc}{$H+}{$codepage utf8}

interface

uses
  vy_actions;

type
  TSensActionProc = procedure of object;

const
  SensActionMapOpen        = 'sens.map.open';
  SensActionCompilerOpen   = 'sens.compiler.open';
  SensActionD3SessionOpen  = 'sens.session.d3.open';
  SensActionInspectorOpen  = 'sens.inspector.open';
  SensActionProjectionsOpen= 'sens.projections.open';

  SensWorkbenchActionCount = 5;

function SensWorkbenchActionsInit(
  var Registry: TActionRegistry;
  out Error: TActionError
): Boolean;

function SensWorkbenchActionIndex(
  const Registry: TActionRegistry;
  const Identifier: string
): LongInt;

function SensWorkbenchSetActionState(
  var Registry: TActionRegistry;
  const Identifier: string;
  Availability: TActionAvailability;
  const DisabledReason: string;
  Checked: Boolean;
  out Error: TActionError
): Boolean;

function SensWorkbenchRunAction(
  const Registry: TActionRegistry;
  const Identifier: string;
  Context: TActionContext;
  Handler: TSensActionProc;
  out Error: TActionError
): Boolean;

implementation

procedure AddAction(
  var Registry: TActionRegistry;
  const Identifier, Caption: string;
  Order: LongInt;
  out Error: TActionError
);
var
  Spec: TActionSpec;
begin
  Spec := Default(TActionSpec);
  Spec.Identifier := Identifier;
  Spec.Caption := Caption;
  Spec.Availability := aaEnabled;
  Spec.Group := 'sens';
  Spec.Order := Order;
  Spec.Contexts := [acDesk, acWindow];
  if not ActionRegistryRegister(Registry, Spec, Error) then
    Registry.Count := 0;
end;

function SensWorkbenchActionsInit(
  var Registry: TActionRegistry;
  out Error: TActionError
): Boolean;
begin
  ActionRegistryInit(Registry);
  Error := '';

  AddAction(Registry, SensActionMapOpen,
    'Мапа проєкту SENS', 10, Error);
  if Error <> '' then Exit(False);

  AddAction(Registry, SensActionCompilerOpen,
    'Компілятор WideIR', 20, Error);
  if Error <> '' then Exit(False);

  AddAction(Registry, SensActionD3SessionOpen,
    'Обмежений сеанс D3', 30, Error);
  if Error <> '' then Exit(False);

  AddAction(Registry, SensActionInspectorOpen,
    'Фізичний інспектор T5M', 40, Error);
  if Error <> '' then Exit(False);

  AddAction(Registry, SensActionProjectionsOpen,
    'Огляд проєкцій доменів', 50, Error);
  if Error <> '' then Exit(False);

  Result := Registry.Count = SensWorkbenchActionCount;
  if not Result then
    Error := 'неповний каталог дій SENS';
end;

function SensWorkbenchActionIndex(
  const Registry: TActionRegistry;
  const Identifier: string
): LongInt;
begin
  Result := ActionRegistryFindId(Registry, Identifier);
end;

function SensWorkbenchSetActionState(
  var Registry: TActionRegistry;
  const Identifier: string;
  Availability: TActionAvailability;
  const DisabledReason: string;
  Checked: Boolean;
  out Error: TActionError
): Boolean;
begin
  Result := ActionRegistrySetState(
    Registry, Identifier, Availability, DisabledReason, Checked, Error);
end;

function SensWorkbenchRunAction(
  const Registry: TActionRegistry;
  const Identifier: string;
  Context: TActionContext;
  Handler: TSensActionProc;
  out Error: TActionError
): Boolean;
var
  Index: LongInt;
begin
  Result := False;
  Error := '';
  Index := ActionRegistryFindId(Registry, Identifier);
  if Index < 0 then
  begin
    Error := 'невідома дія SENS: ' + Identifier;
    Exit;
  end;
  if not ActionHasContext(Registry.Items[Index], Context) then
  begin
    Error := 'дія SENS недоступна в цьому контексті: ' + Identifier;
    Exit;
  end;
  if Registry.Items[Index].Availability <> aaEnabled then
  begin
    Error := Registry.Items[Index].DisabledReason;
    if Error = '' then
      Error := 'дію SENS вимкнено: ' + Identifier;
    Exit;
  end;
  if not Assigned(Handler) then
  begin
    Error := 'для дії SENS не підключено обробник: ' + Identifier;
    Exit;
  end;
  Handler;
  Result := True;
end;

end.
