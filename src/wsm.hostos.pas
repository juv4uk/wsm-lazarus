{ Тонкий шар переносимості Linux/Windows для CLI-інструментів.
  Це host-механізм файлової системи, а не мовна семантика SENS: жодних
  законів, доменів чи диспетчеризації. ELF64, який породжують емітери,
  лишається Linux x86-64 артефактом; Windows лише збирає й записує його.
  Усі рядки-шляхи — borrowed; нічого не виділяється, крім тимчасових
  PChar/UnicodeString на час одного виклику.
  Питання: 1) Чому на Windows немає біта виконання? 2) Чому публікація
  без overwrite — це жорстке посилання, а не RenameFile? 3) Чому
  MakeDirPrivate не може гарантувати режим 0700 на Windows? }
unit wsm.hostos;
{$mode objfpc}{$H+}{$codepage utf8}
interface

{ Позначає файл виконуваним (Unix: chmod 0755). Windows: біта немає,
  тож повертає True, якщо файл існує. }
function MakeExecutable(const Path: String): Boolean;

{ Атомарне створення нового імені Dst для вмісту Src без перезапису:
  Unix fpLink, Windows CreateHardLinkW. False, якщо Dst уже існує або
  файлова система не підтримує жорстких посилань. }
function LinkNoClobber(const Src, Dst: String): Boolean;

{ Створює каталог. Unix: режим 0700; Windows: успадковані ACL. }
function MakeDirPrivate(const Dir: String): Boolean;

implementation

uses
  SysUtils
  {$IFDEF UNIX}, BaseUnix{$ENDIF}
  {$IFDEF WINDOWS}, Windows{$ENDIF};

function MakeExecutable(const Path: String): Boolean;
begin
  {$IFDEF UNIX}
  Result := fpChmod(PChar(Path), &755) = 0;
  {$ELSE}
  Result := FileExists(Path);
  {$ENDIF}
end;

{$IFDEF WINDOWS}
function CreateHardLinkW(lpFileName, lpExistingFileName: PWideChar;
  lpSecurityAttributes: Pointer): BOOL; stdcall;
  external 'kernel32.dll' name 'CreateHardLinkW';
{$ENDIF}

function LinkNoClobber(const Src, Dst: String): Boolean;
{$IFDEF WINDOWS}
var
  W1, W2: UnicodeString;
{$ENDIF}
begin
  {$IFDEF UNIX}
  Result := fpLink(PChar(Src), PChar(Dst)) = 0;
  {$ELSE}
  W1 := UTF8Decode(Dst);
  W2 := UTF8Decode(Src);
  Result := CreateHardLinkW(PWideChar(W1), PWideChar(W2), nil);
  {$ENDIF}
end;

function MakeDirPrivate(const Dir: String): Boolean;
begin
  {$IFDEF UNIX}
  Result := fpMkdir(PChar(Dir), &700) = 0;
  {$ELSE}
  Result := CreateDir(Dir);
  {$ENDIF}
end;

end.
