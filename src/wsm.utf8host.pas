{ Windows: робить UTF-8 кодовою сторінкою процесу.
  SENS-поверхня й pinned authority — UTF-8 байти. Без цього на Windows
  (системна CP1251/CP1252) порівняння RawByteString із різними кодовими
  сторінками і WriteLn кирилиці перекодовують байти й ламають точні збіги.
  На Unix модуль нічого не робить. Не міняє мовної семантики SENS.
  Питання: 1) Чому порівняння RawByteString залежить від codepage-тегу?
  2) Чому достатньо initialization, а не виклику з кожної програми? }
unit wsm.utf8host;
{$mode objfpc}{$H+}{$codepage utf8}
interface
implementation
{$IFDEF WINDOWS}
uses Windows;
{$ENDIF}
initialization
  {$IFDEF WINDOWS}
  SetMultiByteConversionCodePage(CP_UTF8);
  SetMultiByteRTLFileSystemCodePage(CP_UTF8);
  SetConsoleOutputCP(CP_UTF8);
  SetConsoleCP(CP_UTF8);
  {$ENDIF}
end.
