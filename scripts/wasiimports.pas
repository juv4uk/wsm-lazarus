unit wasiimports;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses
  Classes, SysUtils;

type
  TWasmBytes = array of Byte;
  TStringVector = array of string;

  TWasiProfile = record
    ImportModule: string;
    Tier: string;
    AllowedImports: TStringVector;
    RequiredExports: TStringVector;
  end;

function LoadWasiProfile(const FileName, Tier: string;
  out Profile: TWasiProfile; out ErrorText: string;
  out UnknownTier: Boolean): Boolean;

function ReadWasmFile(const FileName: string;
  out Data: TWasmBytes; out ErrorText: string): Boolean;

function CheckWasiModule(const Data: TWasmBytes;
  const Profile: TWasiProfile; out ImportCount: QWord;
  out Problems: TStringVector; out FormatError: string): Boolean;

implementation

uses
  fpjson, jsonparser;

type
  TWasmSection = record
    Present: Boolean;
    First: SizeInt;
    Limit: SizeInt;
  end;
  TWasmSections = array[0..255] of TWasmSection;

const
  WasmMagic: array[0..3] of Byte = ($00, $61, $73, $6D);
  CoreVersion = 1;
  ComponentVersion = $0D;
  SectionImport = 2;
  SectionExport = 7;
  SectionStart = 8;
  KindFunction = 0;

function AddString(const Values: TStringVector;
  const Value: string): TStringVector;
var
  N: SizeInt;
begin
  Result := Values;
  N := Length(Result);
  SetLength(Result, N + 1);
  Result[N] := Value;
end;

function ContainsString(const Values: TStringVector;
  const Value: string): Boolean;
var
  I: SizeInt;
begin
  for I := 0 to High(Values) do
    if Values[I] = Value then
      Exit(True);
  Result := False;
end;

function RequireField(Obj: TJSONObject; const Name: string): TJSONData;
begin
  Result := Obj.Find(Name);
  if Result = nil then
    raise Exception.CreateFmt('у JSON немає поля "%s"', [Name]);
end;

function RequireObject(Obj: TJSONObject; const Name: string): TJSONObject;
var
  Node: TJSONData;
begin
  Node := RequireField(Obj, Name);
  if Node.JSONType <> jtObject then
    raise Exception.CreateFmt('поле "%s" мусить бути об''єктом', [Name]);
  Result := TJSONObject(Node);
end;

function RequireString(Obj: TJSONObject; const Name: string): string;
var
  Node: TJSONData;
begin
  Node := RequireField(Obj, Name);
  if Node.JSONType <> jtString then
    raise Exception.CreateFmt('поле "%s" мусить бути рядком', [Name]);
  Result := Node.AsString;
end;

function RequireStringArray(Obj: TJSONObject;
  const Name: string): TStringVector;
var
  Node: TJSONData;
  Arr: TJSONArray;
  I: SizeInt;
begin
  Node := RequireField(Obj, Name);
  if Node.JSONType <> jtArray then
    raise Exception.CreateFmt('поле "%s" мусить бути масивом', [Name]);
  Arr := TJSONArray(Node);
  SetLength(Result, Arr.Count);
  for I := 0 to Arr.Count - 1 do
  begin
    if Arr.Items[I].JSONType <> jtString then
      raise Exception.CreateFmt('елемент %d поля "%s" мусить бути рядком',
        [I, Name]);
    Result[I] := Arr.Items[I].AsString;
  end;
end;

function LoadWasiProfile(const FileName, Tier: string;
  out Profile: TWasiProfile; out ErrorText: string;
  out UnknownTier: Boolean): Boolean;
var
  Stream: TStringList;
  Json: TJSONData;
  Root, Tiers, TierObject: TJSONObject;
  Node: TJSONData;
begin
  Result := False;
  ErrorText := '';
  UnknownTier := False;
  Profile.ImportModule := '';
  Profile.Tier := '';
  Profile.AllowedImports := nil;
  Profile.RequiredExports := nil;

  if not FileExists(FileName) then
  begin
    ErrorText := 'немає такого профілю: ' + FileName;
    Exit;
  end;

  Json := nil;
  Stream := TStringList.Create;
  try
    try
      Stream.LoadFromFile(FileName);
      Json := GetJSON(Stream.Text);
    except
      on E: Exception do
      begin
        ErrorText := 'профіль не є коректним JSON: ' + E.Message;
        Exit;
      end;
    end;
    try
      if Json.JSONType <> jtObject then
        raise Exception.Create('корінь профілю мусить бути об''єктом');
      Root := TJSONObject(Json);
      { Офіційний файл wsm-target-contract/wasi-profile.json: ім'я модуля й
        експорти лежать у module_shape, а дозволені імпорти в полі
        <рівень>_allowed_imports. Знімок нижче має власну будову. }
      if Root.Find('module_shape') <> nil then
      begin
        TierObject := RequireObject(Root, 'module_shape');
        Profile.ImportModule := RequireString(TierObject, 'import_module');
        Profile.RequiredExports :=
          RequireStringArray(TierObject, 'required_exports');
        if Root.Find(Tier + '_allowed_imports') = nil then
        begin
          UnknownTier := True;
          ErrorText := 'невідомий рівень: ' + Tier;
          Exit;
        end;
        Profile.AllowedImports :=
          RequireStringArray(Root, Tier + '_allowed_imports');
        Profile.Tier := Tier;
        Exit(True);
      end;
      Profile.ImportModule := RequireString(Root, 'import_module');
      Profile.RequiredExports := RequireStringArray(Root, 'required_exports');
      Tiers := RequireObject(Root, 'tiers');
      Node := Tiers.Find(Tier);
      if Node = nil then
      begin
        UnknownTier := True;
        ErrorText := 'невідомий рівень: ' + Tier;
        Exit;
      end;
      if Node.JSONType <> jtObject then
        raise Exception.CreateFmt('рівень "%s" мусить бути об''єктом', [Tier]);
      TierObject := TJSONObject(Node);
      Profile.AllowedImports := RequireStringArray(TierObject, 'allowed');
      Profile.Tier := Tier;
      Result := True;
    except
      on E: Exception do
        ErrorText := 'профіль неповний або має неправильний тип: ' + E.Message;
    end;
  finally
    if Assigned(Json) then
      Json.Free;
    Stream.Free;
  end;
end;

function ReadWasmFile(const FileName: string;
  out Data: TWasmBytes; out ErrorText: string): Boolean;
var
  Stream: TFileStream;
begin
  Result := False;
  ErrorText := '';
  SetLength(Data, 0);
  if not FileExists(FileName) then
  begin
    ErrorText := 'немає такого модуля: ' + FileName;
    Exit;
  end;
  try
    Stream := TFileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
    try
      if Stream.Size > High(SizeInt) then
      begin
        ErrorText := 'модуль завеликий для адресного простору процесу';
        Exit;
      end;
      SetLength(Data, SizeInt(Stream.Size));
      if Length(Data) > 0 then
        Stream.ReadBuffer(Data[0], Length(Data));
      Result := True;
    finally
      Stream.Free;
    end;
  except
    on E: Exception do
      ErrorText := 'не вдалося прочитати модуль: ' + E.Message;
  end;
end;

function ReadULEB(const Data: TWasmBytes; var Offset: SizeInt;
  Limit: SizeInt; out Value: QWord; out ErrorText: string): Boolean;
var
  I: Integer;
  B: Byte;
begin
  Result := False;
  Value := 0;
  ErrorText := '';
  for I := 0 to 4 do
  begin
    if (Offset < 0) or (Offset >= Limit) or (Limit > Length(Data)) then
    begin
      ErrorText := 'обірваний LEB128';
      Exit;
    end;
    B := Data[Offset];
    Inc(Offset);
    if (I = 4) and ((B and $F0) <> 0) then
    begin
      ErrorText := 'LEB128 виходить за межі 32 бітів';
      Exit;
    end;
    Value := Value or (QWord(B and $7F) shl (I * 7));
    if (B and $80) = 0 then
      Exit(True);
  end;
  ErrorText := 'LEB128 завдовжки понад 5 байтів';
end;

function ReadName(const Data: TWasmBytes; var Offset: SizeInt;
  Limit: SizeInt; out Value: string; out ErrorText: string): Boolean;
var
  N: QWord;
begin
  Result := False;
  Value := '';
  if not ReadULEB(Data, Offset, Limit, N, ErrorText) then
    Exit;
  if (N > QWord(High(SizeInt))) or (N > QWord(Limit - Offset)) then
  begin
    ErrorText := 'обір''яне ім''я';
    Exit;
  end;
  if N > 0 then
    SetString(Value, PChar(@Data[Offset]), SizeInt(N));
  Inc(Offset, SizeInt(N));
  Result := True;
end;

function ReadSections(const Data: TWasmBytes;
  out Sections: TWasmSections; out ErrorText: string): Boolean;
var
  Offset, I, Version: SizeInt;
  SectionId: Byte;
  SectionSize: QWord;
begin
  Result := False;
  ErrorText := '';
  FillChar(Sections, SizeOf(Sections), 0);

  if Length(Data) < 8 then
  begin
    ErrorText := 'немає магії \0asm або заголовок обірвано';
    Exit;
  end;
  for I := 0 to 3 do
    if Data[I] <> WasmMagic[I] then
    begin
      ErrorText := 'немає магії \0asm';
      Exit;
    end;

  Version := SizeInt(Data[4]) or (SizeInt(Data[5]) shl 8) or
    (SizeInt(Data[6]) shl 16) or (SizeInt(Data[7]) shl 24);
  if Version = ComponentVersion then
  begin
    ErrorText := 'це Component Model-компонент, а не ядровий модуль';
    Exit;
  end;
  if Version <> CoreVersion then
  begin
    ErrorText := Format('неочікувана версія модуля: %d', [Version]);
    Exit;
  end;

  Offset := 8;
  while Offset < Length(Data) do
  begin
    SectionId := Data[Offset];
    Inc(Offset);
    if not ReadULEB(Data, Offset, Length(Data), SectionSize, ErrorText) then
      Exit;
    if (SectionSize > QWord(High(SizeInt))) or
       (SectionSize > QWord(Length(Data) - Offset)) then
    begin
      ErrorText := Format('секція %d виходить за межі файла', [SectionId]);
      Exit;
    end;
    if Sections[SectionId].Present then
    begin
      ErrorText := Format('секція %d повторюється', [SectionId]);
      Exit;
    end;
    Sections[SectionId].Present := True;
    Sections[SectionId].First := Offset;
    Sections[SectionId].Limit := Offset + SizeInt(SectionSize);
    Inc(Offset, SizeInt(SectionSize));
  end;
  Result := True;
end;

function SkipLimits(const Data: TWasmBytes; var Offset: SizeInt;
  Limit: SizeInt; out ErrorText: string): Boolean;
var
  Flags, Ignored: QWord;
begin
  Result := False;
  if not ReadULEB(Data, Offset, Limit, Flags, ErrorText) then
    Exit;
  if not ReadULEB(Data, Offset, Limit, Ignored, ErrorText) then
    Exit;
  if (Flags and 1) <> 0 then
    if not ReadULEB(Data, Offset, Limit, Ignored, ErrorText) then
      Exit;
  Result := True;
end;

function SkipImportDescriptor(const Data: TWasmBytes; var Offset: SizeInt;
  Limit: SizeInt; Kind: Byte; out ErrorText: string): Boolean;
var
  Ignored: QWord;
begin
  Result := False;
  case Kind of
    0:
      Result := ReadULEB(Data, Offset, Limit, Ignored, ErrorText);
    1:
      begin
        if Offset >= Limit then
        begin
          ErrorText := 'обір''яний table-дескриптор';
          Exit;
        end;
        Inc(Offset); // reference type
        Result := SkipLimits(Data, Offset, Limit, ErrorText);
      end;
    2:
      Result := SkipLimits(Data, Offset, Limit, ErrorText);
    3:
      begin
        if Limit - Offset < 2 then
        begin
          ErrorText := 'обір''яний global-дескриптор';
          Exit;
        end;
        Inc(Offset, 2); // value type, mutability
        Result := True;
      end;
    4:
      begin
        if Offset >= Limit then
        begin
          ErrorText := 'обір''яний tag-дескриптор';
          Exit;
        end;
        Inc(Offset); // attribute
        Result := ReadULEB(Data, Offset, Limit, Ignored, ErrorText);
      end;
  else
    ErrorText := Format('невідомий вид імпорту: %d', [Kind]);
  end;
end;

function KindName(Kind: Byte): string;
begin
  case Kind of
    0: Result := 'function';
    1: Result := 'table';
    2: Result := 'memory';
    3: Result := 'global';
    4: Result := 'tag';
  else
    Result := IntToStr(Kind);
  end;
end;

function ParseImports(const Data: TWasmBytes; const Section: TWasmSection;
  const Profile: TWasiProfile; out ImportCount: QWord;
  out Problems: TStringVector; out ErrorText: string): Boolean;
var
  Offset: SizeInt;
  Count, I, TypeIndex: QWord;
  ModuleName, FieldName: string;
  Kind: Byte;
  Problem: string;
begin
  Result := False;
  ImportCount := 0;
  ErrorText := '';
  Problems := nil;
  if not Section.Present then
    Exit(True);

  Offset := Section.First;
  if not ReadULEB(Data, Offset, Section.Limit, Count, ErrorText) then
    Exit;
  if Count > QWord(Section.Limit - Offset) then
  begin
    ErrorText := 'кількість імпортів виходить за межі секції';
    Exit;
  end;
  if Count = 0 then
    Exit(True);

  for I := 0 to Count - 1 do
  begin
    if not ReadName(Data, Offset, Section.Limit, ModuleName, ErrorText) then
      Exit;
    if not ReadName(Data, Offset, Section.Limit, FieldName, ErrorText) then
      Exit;
    if Offset >= Section.Limit then
    begin
      ErrorText := 'обір''яний опис імпорту';
      Exit;
    end;
    Kind := Data[Offset];
    Inc(Offset);
    if not SkipImportDescriptor(Data, Offset, Section.Limit, Kind, ErrorText) then
      Exit;

    if ModuleName <> Profile.ImportModule then
      Problem := Format('імпорт із чужого простору імен: %s.%s (дозволено лише %s)',
        [ModuleName, FieldName, Profile.ImportModule])
    else if Kind <> KindFunction then
      Problem := Format('%s.%s: вид імпорту %s, а профіль допускає лише function',
        [ModuleName, FieldName, KindName(Kind)])
    else if not ContainsString(Profile.AllowedImports, FieldName) then
      Problem := Format('%s.%s: імпорт не входить у рівень ''%s'' (не дозволено)',
        [ModuleName, FieldName, Profile.Tier])
    else
      Problem := '';
    if Problem <> '' then
      Problems := AddString(Problems, Problem);
    Inc(ImportCount);
  end;
  Result := True;
end;

function ParseExports(const Data: TWasmBytes; const Section: TWasmSection;
  out Names: TStringVector; out ErrorText: string): Boolean;
var
  Offset: SizeInt;
  Count, I, Index: QWord;
  Name: string;
  Kind: Byte;
begin
  Result := False;
  Names := nil;
  ErrorText := '';
  if not Section.Present then
    Exit(True);
  Offset := Section.First;
  if not ReadULEB(Data, Offset, Section.Limit, Count, ErrorText) then
    Exit;
  if Count > QWord(Section.Limit - Offset) then
  begin
    ErrorText := 'кількість експортів виходить за межі секції';
    Exit;
  end;
  if Count = 0 then
    Exit(True);
  for I := 0 to Count - 1 do
  begin
    if not ReadName(Data, Offset, Section.Limit, Name, ErrorText) then
      Exit;
    if Offset >= Section.Limit then
    begin
      ErrorText := 'обір''яний опис експорту';
      Exit;
    end;
    Kind := Data[Offset];
    Inc(Offset);
    if not ReadULEB(Data, Offset, Section.Limit, Index, ErrorText) then
      Exit;
    Names := AddString(Names, Name);
  end;
  Result := True;
end;

function CheckWasiModule(const Data: TWasmBytes;
  const Profile: TWasiProfile; out ImportCount: QWord;
  out Problems: TStringVector; out FormatError: string): Boolean;
var
  Sections: TWasmSections;
  ExportNamesFound: TStringVector;
  I: SizeInt;
begin
  ImportCount := 0;
  Problems := nil;
  FormatError := '';
  Result := False;

  if not ReadSections(Data, Sections, FormatError) then
    Exit;
  if not ParseImports(Data, Sections[SectionImport], Profile,
    ImportCount, Problems, FormatError) then
    Exit;
  if Sections[SectionStart].Present then
    Problems := AddString(Problems,
      'модуль має секцію старту; профіль вимагає, щоб _start викликав господар');

  if not ParseExports(Data, Sections[SectionExport], ExportNamesFound, FormatError) then
    Exit;
  for I := 0 to High(Profile.RequiredExports) do
    if not ContainsString(ExportNamesFound, Profile.RequiredExports[I]) then
      Problems := AddString(Problems,
        Format('немає обов''язкового експорту ''%s''',
          [Profile.RequiredExports[I]]));
  Result := True;
end;

end.
