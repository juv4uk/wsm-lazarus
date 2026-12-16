{ Standalone launcher і тестовий адаптер спільної LCL-форми. }
program sensinspector;
{$mode objfpc}{$H+}
uses Interfaces, Forms, SysUtils, sens_binary_inspector;
var Window:TInspectorForm;
begin
  Application.Initialize;
  Application.CreateForm(TInspectorForm,Window);
  if (ParamCount>=1) and (ParamStr(1)='--самоперевірка') then begin
    if (ParamCount<>5) and (ParamCount<>9) then Halt(64);
    try
      Window.Show;
      Application.ProcessMessages;
      Window.SmokeTest(ParamStr(2),ParamStr(3),ParamStr(4),ParamStr(5));
      if ParamCount=9 then
        Window.SmokeD10(ParamStr(6),ParamStr(7),ParamStr(8),
          ParamStr(9),ParamStr(3));
      Window.Free;
      Halt(0);
    except
      on E:Exception do begin
        WriteLn(StdErr,'LCL-ІНСПЕКТОР-ПОМИЛКА ',E.Message);
        Halt(1);
      end;
    end;
  end;
  if ParamCount=1 then Window.LoadFile(ParamStr(1));
  Application.Run;
end.
