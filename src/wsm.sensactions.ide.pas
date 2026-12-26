{ SPDX-License-Identifier: LicenseRef-VOLNOSTI }
{
  IDE-host adapter для спільної моделі дій WSM.

  Використовує ті самі TActionRegistry, стабільні SENS IDs, контексти
  та SensWorkbenchRunAction, що й WSM adapter. Реєстр є окремим екземпляром
  Lazarus-процесу: між процесами передається контракт, не mutable state.

  Клас володіє лише фіксованим записом TActionRegistry. Об'єкти, на методи
  яких посилаються callback-и, належать IDE bridge і мають жити довше
  за цей adapter. Усі виклики виконуються в UI-потоці Lazarus.
}
unit wsm.sensactions.ide;
{$mode objfpc}{$H+}{$codepage utf8}

interface

uses
  vy_actions,
  wsm.sensactions;

type
  TSensWorkbenchIDEHandlers = record
    OpenMap: TSensActionProc;
    OpenCompiler: TSensActionProc;
    OpenD3Session: TSensActionProc;
    OpenInspector: TSensActionProc;
    OpenProjections: TSensActionProc;
  end;

  TSensWorkbenchIDEAdapter = class
  private
    FRegistry: TActionRegistry;
    FHandlers: TSensWorkbenchIDEHandlers;
    FInitialized: Boolean;
    function ResolveHandler(const Identifier: string): TSensActionProc;
    procedure StoreHandler(const Identifier: string; Handler: TSensActionProc);
  public
    constructor Create;

    { Створює локальний каталог. Відсутній handler означає явний disabled state. }
    function Initialize(
      const Handlers: TSensWorkbenchIDEHandlers;
      out Error: TActionError
    ): Boolean;

    function ActionIndex(const Identifier: string): LongInt;

    { Повертає копію фіксованого реєстру для побудови IDE меню/панелей. }
    function RegistrySnapshot(
      out Snapshot: TActionRegistry;
      out Error: TActionError
    ): Boolean;

    { Handler можна під’єднати після створення вікна; дія лишається disabled,
      доки власник явно не ввімкне її через SetActionState. }
    function SetHandler(
      const Identifier: string;
      Handler: TSensActionProc;
      const DisabledReason: string;
      out Error: TActionError
    ): Boolean;

    function SetActionState(
      const Identifier: string;
      Availability: TActionAvailability;
      const DisabledReason: string;
      Checked: Boolean;
      out Error: TActionError
    ): Boolean;

    { Глобальні IDE-команди викликають із acDesk, команди активного вікна — acWindow. }
    function Execute(
      const Identifier: string;
      Context: TActionContext;
      out Error: TActionError
    ): Boolean;

    property Initialized: Boolean read FInitialized;
  end;

implementation

constructor TSensWorkbenchIDEAdapter.Create;
begin
  inherited Create;
  FRegistry := Default(TActionRegistry);
  FHandlers := Default(TSensWorkbenchIDEHandlers);
  FInitialized := False;
end;

function TSensWorkbenchIDEAdapter.ResolveHandler(
  const Identifier: string
): TSensActionProc;
begin
  Result := nil;
  if Identifier = SensActionMapOpen then
    Result := FHandlers.OpenMap
  else if Identifier = SensActionCompilerOpen then
    Result := FHandlers.OpenCompiler
  else if Identifier = SensActionD3SessionOpen then
    Result := FHandlers.OpenD3Session
  else if Identifier = SensActionInspectorOpen then
    Result := FHandlers.OpenInspector
  else if Identifier = SensActionProjectionsOpen then
    Result := FHandlers.OpenProjections;
end;

procedure TSensWorkbenchIDEAdapter.StoreHandler(
  const Identifier: string;
  Handler: TSensActionProc
);
begin
  if Identifier = SensActionMapOpen then
    FHandlers.OpenMap := Handler
  else if Identifier = SensActionCompilerOpen then
    FHandlers.OpenCompiler := Handler
  else if Identifier = SensActionD3SessionOpen then
    FHandlers.OpenD3Session := Handler
  else if Identifier = SensActionInspectorOpen then
    FHandlers.OpenInspector := Handler
  else if Identifier = SensActionProjectionsOpen then
    FHandlers.OpenProjections := Handler;
end;

function TSensWorkbenchIDEAdapter.Initialize(
  const Handlers: TSensWorkbenchIDEHandlers;
  out Error: TActionError
): Boolean;
var
  Candidate: TActionRegistry;
begin
  Result := False;
  Error := '';

  if FInitialized then
  begin
    Error := 'IDE action adapter уже ініціалізовано';
    Exit;
  end;

  if not SensWorkbenchActionsInit(Candidate, Error) then
    Exit;

  FHandlers := Handlers;

  if not Assigned(FHandlers.OpenMap) then
    if not SensWorkbenchSetActionState(Candidate, SensActionMapOpen,
        aaDisabled, 'Вікно мапи IDE ще не підключено', False, Error) then
      Exit;

  if not Assigned(FHandlers.OpenCompiler) then
    if not SensWorkbenchSetActionState(Candidate, SensActionCompilerOpen,
        aaDisabled, 'Компілятор IDE ще не підключено', False, Error) then
      Exit;

  if not Assigned(FHandlers.OpenD3Session) then
    if not SensWorkbenchSetActionState(Candidate, SensActionD3SessionOpen,
        aaDisabled, 'Вікно сеансу D3 IDE ще не підключено', False, Error) then
      Exit;

  if not Assigned(FHandlers.OpenInspector) then
    if not SensWorkbenchSetActionState(Candidate, SensActionInspectorOpen,
        aaDisabled, 'Фізичний інспектор IDE ще не підключено', False, Error) then
      Exit;

  if not Assigned(FHandlers.OpenProjections) then
    if not SensWorkbenchSetActionState(Candidate, SensActionProjectionsOpen,
        aaDisabled, 'Оглядач проєкцій IDE ще не підключено', False, Error) then
      Exit;

  FRegistry := Candidate;
  FInitialized := True;
  Result := True;
end;

function TSensWorkbenchIDEAdapter.ActionIndex(
  const Identifier: string
): LongInt;
begin
  if not FInitialized then
    Exit(-1);
  Result := SensWorkbenchActionIndex(FRegistry, Identifier);
end;

function TSensWorkbenchIDEAdapter.RegistrySnapshot(
  out Snapshot: TActionRegistry;
  out Error: TActionError
): Boolean;
begin
  Snapshot := Default(TActionRegistry);
  Error := '';
  if not FInitialized then
  begin
    Error := 'IDE action adapter ще не ініціалізовано';
    Exit(False);
  end;
  Snapshot := FRegistry;
  Result := True;
end;

function TSensWorkbenchIDEAdapter.SetHandler(
  const Identifier: string;
  Handler: TSensActionProc;
  const DisabledReason: string;
  out Error: TActionError
): Boolean;
var
  Index: LongInt;
begin
  Result := False;
  Error := '';
  if not FInitialized then
  begin
    Error := 'IDE action adapter ще не ініціалізовано';
    Exit;
  end;

  Index := ActionRegistryFindId(FRegistry, Identifier);
  if Index < 0 then
  begin
    Error := 'невідома дія SENS IDE: ' + Identifier;
    Exit;
  end;

  if not Assigned(Handler) then
  begin
    if DisabledReason = '' then
    begin
      Error := 'відсутній IDE handler потребує пояснення';
      Exit;
    end;
    if not SensWorkbenchSetActionState(
        FRegistry, Identifier, aaDisabled, DisabledReason,
        FRegistry.Items[Index].Checked, Error) then
      Exit;
  end;

  StoreHandler(Identifier, Handler);
  Result := True;
end;

function TSensWorkbenchIDEAdapter.SetActionState(
  const Identifier: string;
  Availability: TActionAvailability;
  const DisabledReason: string;
  Checked: Boolean;
  out Error: TActionError
): Boolean;
begin
  Result := False;
  Error := '';
  if not FInitialized then
  begin
    Error := 'IDE action adapter ще не ініціалізовано';
    Exit;
  end;

  if (Availability = aaEnabled) and
     (not Assigned(ResolveHandler(Identifier))) then
  begin
    Error := 'не можна ввімкнути дію без IDE handler: ' + Identifier;
    Exit;
  end;

  Result := SensWorkbenchSetActionState(
    FRegistry, Identifier, Availability, DisabledReason, Checked, Error);
end;

function TSensWorkbenchIDEAdapter.Execute(
  const Identifier: string;
  Context: TActionContext;
  out Error: TActionError
): Boolean;
begin
  Result := False;
  Error := '';
  if not FInitialized then
  begin
    Error := 'IDE action adapter ще не ініціалізовано';
    Exit;
  end;

  Result := SensWorkbenchRunAction(
    FRegistry, Identifier, Context, ResolveHandler(Identifier), Error);
end;

end.
