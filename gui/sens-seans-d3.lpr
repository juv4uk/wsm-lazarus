{ Standalone LCL launcher тієї самої форми, яку реєструє Lazarus IDE. }
program sens_seans_d3;
{$mode objfpc}{$H+}{$codepage utf8}
uses Interfaces, Forms, SysUtils, sens_d3_session_window;

var Window: TSensD3SessionWindow;

begin
  Application.Initialize;
  Window := TSensD3SessionWindow.Create(Application);
  try
    if (ParamCount = 3) and (ParamStr(1) = '--самоперевірка') then begin
      Window.ConnectPinned(RawByteString(ParamStr(2)));
      Window.Show;
      Application.ProcessMessages;
      Window.SelfTest(ParamStr(3));
    end else if ParamCount = 0 then begin
      Window.ConnectPinned('external/sens');
      Window.Show;
      Application.Run;
    end else
      raise Exception.Create(
        'Виклик: sens-seans-d3 [--самоперевірка pinned-каталог тимчасова-тека]');
  finally
    Window.Free;
  end;
end.