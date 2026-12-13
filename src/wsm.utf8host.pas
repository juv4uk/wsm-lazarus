{ Робить UTF-8 кодовою сторінкою процесу на всіх платформах.
  SENS-поверхня й pinned authority — UTF-8 байти. Без цього:
  - Windows (системна CP1251/CP1252): порівняння RawByteString із різними
    кодовими сторінками і WriteLn кирилиці перекодовують байти й ламають
    точні збіги; текстовий вивід іде не в UTF-8;
  - Unix на FPC 3.3.1: немає менеджера Unicode-рядків за замовчуванням,
    і будь-яке перетворення рядків падає з ENoWideStringSupport (код 217).
  Модуль лише ставить механізм перетворення; мовної семантики SENS не
  міняє. Питання: 1) Чому порівняння RawByteString залежить від
  codepage-тегу? 2) Чому достатньо initialization, а не виклику з кожної
  програми? 3) Чому на Unix cwstring підключено тут, а не в кожній
  програмі? }
unit wsm.utf8host;
{$mode objfpc}{$H+}{$codepage utf8}
interface
implementation
uses
  {$IFDEF UNIX}cwstring,{$ENDIF}
  {$IFDEF WINDOWS}Windows,{$ENDIF}
  SysUtils;
initialization
  SetMultiByteConversionCodePage(CP_UTF8);
  {$IFDEF WINDOWS}
  SetMultiByteRTLFileSystemCodePage(CP_UTF8);
  SetConsoleOutputCP(CP_UTF8);
  SetConsoleCP(CP_UTF8);
  SetTextCodePage(Output, CP_UTF8);
  SetTextCodePage(StdErr, CP_UTF8);
  SetTextCodePage(Input, CP_UTF8);
  {$ENDIF}
end.
