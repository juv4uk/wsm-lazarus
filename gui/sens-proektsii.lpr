{ Standalone launcher і GTK2/Xvfb self-test спільної LCL-форми. }
program sens_proektsii;
{$mode objfpc}{$H+}{$codepage utf8}
uses Interfaces, Forms, SysUtils, sens_projection_explorer;
var Window:TProektsiiForm;
begin
  Application.Initialize;
  Window:=TProektsiiForm.Create(Application);
  try
    if (ParamCount>=2) and (ParamCount<=3) and
       (ParamStr(1)='--selftest') then begin
      Window.LoadAuthority(ParamStr(2));
      Window.Show;
      Application.ProcessMessages;
      Window.SelfTest;
      if ParamCount=3 then Window.SelfTestPhysicalD7(ParamStr(3));
    end else if ParamCount=0 then begin
      Window.LoadAuthority('external/sens');
      Window.Show;
      Application.Run;
    end else raise Exception.Create('Виклик: sens-proektsii [--selftest ROOT [TMP]]');
  finally Window.Free end;
end.
