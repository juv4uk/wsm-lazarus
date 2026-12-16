program wasi_check_imports;

{$mode objfpc}{$H+}{$codepage utf8}

uses
  cwstring, SysUtils, wasiimports;

procedure Usage;
begin
  WriteLn(StdErr, 'Вжиток: wasi-check-imports <module.wasm> [--profile file.json] [--tier name]');
  WriteLn(StdErr, '  --profile  JSON-знімок WASI capability profile');
  WriteLn(StdErr, '  --tier     рівень профілю (типово witness)');
  WriteLn(StdErr, '  -h, --help показати цю довідку');
end;

function TakeValue(const Arg, Key: string; var I: Integer;
  out Value: string): Boolean;
begin
  Result := False;
  Value := '';
  if Arg = Key then
  begin
    if I >= ParamCount then
      Exit;
    Inc(I);
    Value := ParamStr(I);
    Exit(True);
  end;
  if Copy(Arg, 1, Length(Key) + 1) = Key + '=' then
  begin
    Value := Copy(Arg, Length(Key) + 2, MaxInt);
    Exit(True);
  end;
end;

var
  ModulePath, ProfilePath, Tier, Arg, Value, ErrorText, FormatError: string;
  Profile: TWasiProfile;
  Data: TWasmBytes;
  Problems: TStringVector;
  ImportCount: QWord;
  I: Integer;
  UnknownTier, ProfileExplicit: Boolean;
begin
  ModulePath := '';
  ProfilePath := 'wasi/wasi-profile.snapshot.json';
  Tier := 'witness';
  ProfileExplicit := False;
  I := 1;
  while I <= ParamCount do
  begin
    Arg := ParamStr(I);
    if (Arg = '-h') or (Arg = '--help') then
    begin
      Usage;
      Halt(0);
    end
    else if TakeValue(Arg, '--profile', I, Value) then
    begin
      ProfilePath := Value;
      ProfileExplicit := True;
    end
    else if TakeValue(Arg, '--tier', I, Value) then
      Tier := Value
    else if (Arg <> '') and (Arg[1] = '-') then
    begin
      WriteLn(StdErr, 'невідомий ключ: ', Arg);
      Usage;
      Halt(64);
    end
    else if ModulePath = '' then
      ModulePath := Arg
    else
    begin
      WriteLn(StdErr, 'зайвий аргумент: ', Arg);
      Usage;
      Halt(64);
    end;
    Inc(I);
  end;

  if ModulePath = '' then
  begin
    Usage;
    Halt(64);
  end;
  if not FileExists(ModulePath) then
  begin
    WriteLn(StdErr, 'немає такого модуля: ', ModulePath);
    Halt(2);
  end;
  if not FileExists(ProfilePath) and not ProfileExplicit then
  begin
    Value := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) +
      'wasi-profile.snapshot.json';
    if FileExists(Value) then
      ProfilePath := Value;
  end;
  if not FileExists(ProfilePath) then
  begin
    WriteLn(StdErr, 'немає такого профілю: ', ProfilePath);
    Halt(2);
  end;

  if not LoadWasiProfile(ProfilePath, Tier, Profile, ErrorText, UnknownTier) then
  begin
    WriteLn(StdErr, 'WASI-IMPORTS|profile-error|', ErrorText);
    if UnknownTier then
      Halt(64)
    else
      Halt(4);
  end;
  if not ReadWasmFile(ModulePath, Data, ErrorText) then
  begin
    WriteLn(StdErr, 'WASI-IMPORTS|not-a-core-module|', ErrorText);
    Halt(2);
  end;
  if not CheckWasiModule(Data, Profile, ImportCount, Problems, FormatError) then
  begin
    WriteLn(StdErr, 'WASI-IMPORTS|not-a-core-module|', FormatError);
    Halt(2);
  end;

  if Length(Problems) > 0 then
  begin
    WriteLn(StdErr, 'WASI-IMPORTS|refused|tier=', Tier);
    for I := 0 to High(Problems) do
      WriteLn(StdErr, '  ', Problems[I]);
    Halt(1);
  end;

  WriteLn('WASI-IMPORTS|ok|tier=', Tier, '|imports=', ImportCount);
  Halt(0);
end.
