{ SPDX-License-Identifier: LicenseRef-VOLNOSTI }
{
  Адаптер SENS catalogue до справжнього WSM application framework.

  Не дублює TActionRegistry. Реєстр належить AppDefine/AppActionRegistry;
  цей модуль додає п'ять стабільних SENS IDs у нього й прив'язує до
  одного меню через AppActionBind, а також додає ті самі IDs у whiskers.

  Lazarus IDE використовує інший adapter: IDEIntf меню та LCL кнопки
  викликають SensWorkbenchRunAction з тим самим реєстром/IDs.
}
unit wsm.sensactions.wsm;
{$mode objfpc}{$H+}{$codepage utf8}

interface

uses
  vy_app,
  vy_actions,
  wsm.sensactions;

type
  TSensWorkbenchWSMHandlers = record
    OpenMap: TAppProc;
    OpenCompiler: TAppProc;
    OpenD3Session: TAppProc;
    OpenInspector: TAppProc;
    OpenProjections: TAppProc;
  end;

function SensWorkbenchBindWSMApp(
  AppId: LongInt;
  const Handlers: TSensWorkbenchWSMHandlers;
  out Error: TActionError
): Boolean;

implementation

const
  SensMenuCaption = 'SENS';

function SensWorkbenchBindWSMApp(
  AppId: LongInt;
  const Handlers: TSensWorkbenchWSMHandlers;
  out Error: TActionError
): Boolean;
var
  Registry: PActionRegistry;
begin
  Result := False;
  Error := '';

  { Перевірити всі callback до першої мутації реєстру/меню. }
  if (not Assigned(Handlers.OpenMap)) or
     (not Assigned(Handlers.OpenCompiler)) or
     (not Assigned(Handlers.OpenD3Session)) or
     (not Assigned(Handlers.OpenInspector)) or
     (not Assigned(Handlers.OpenProjections)) then
  begin
    Error := 'для всіх дій SENS потрібні обробники';
    Exit;
  end;

  Registry := AppActionRegistry(AppId);
  if Registry = nil then
  begin
    Error := 'SENS потребує оголошену WSM програму AppDefine';
    Exit;
  end;

  { Adapter призначений для щойно створеної програми. Не затираємо
    реєстр, у який інший власник уже додав дії. }
  if Registry^.Count <> 0 then
  begin
    Error := 'реєстр WSM програми вже містить інші дії';
    Exit;
  end;

  if not SensWorkbenchActionsInit(Registry^, Error) then
    Exit;

  if not AppActionBind(AppId, SensActionMapOpen,
      SensMenuCaption, Handlers.OpenMap) then
  begin
    Error := AppError;
    Exit;
  end;
  if not AppActionBind(AppId, SensActionCompilerOpen,
      SensMenuCaption, Handlers.OpenCompiler) then
  begin
    Error := AppError;
    Exit;
  end;
  if not AppActionBind(AppId, SensActionD3SessionOpen,
      SensMenuCaption, Handlers.OpenD3Session) then
  begin
    Error := AppError;
    Exit;
  end;
  if not AppActionBind(AppId, SensActionInspectorOpen,
      SensMenuCaption, Handlers.OpenInspector) then
  begin
    Error := AppError;
    Exit;
  end;
  if not AppActionBind(AppId, SensActionProjectionsOpen,
      SensMenuCaption, Handlers.OpenProjections) then
  begin
    Error := AppError;
    Exit;
  end;

  { Ті самі дії доступні з контекстного меню «вуса» системи. }
  AppWhisker(AppId, SensActionMapOpen);
  AppWhisker(AppId, SensActionCompilerOpen);
  AppWhisker(AppId, SensActionD3SessionOpen);
  AppWhisker(AppId, SensActionInspectorOpen);
  AppWhisker(AppId, SensActionProjectionsOpen);

  Result := True;
end;

end.
