program test_wasi_imports;

{$mode objfpc}{$H+}{$codepage utf8}

uses
  cwstring, Classes, SysUtils, wasiimports;

type
  TTestImport = record
    ModuleName: string;
    FieldName: string;
    Kind: Byte;
  end;
  TTestImports = array of TTestImport;

procedure PutByte(Stream: TStream; Value: Byte);
begin
  Stream.WriteBuffer(Value, SizeOf(Value));
end;

procedure PutULEB(Stream: TStream; Value: QWord);
var
  B: Byte;
begin
  repeat
    B := Byte(Value and $7F);
    Value := Value shr 7;
    if Value <> 0 then
      B := B or $80;
    PutByte(Stream, B);
  until Value = 0;
end;

procedure PutName(Stream: TStream; const Value: string);
begin
  PutULEB(Stream, Length(Value));
  if Value <> '' then
    Stream.WriteBuffer(Value[1], Length(Value));
end;

procedure PutSection(Stream: TStream; Id: Byte; Payload: TMemoryStream);
begin
  PutByte(Stream, Id);
  PutULEB(Stream, Payload.Size);
  Payload.Position := 0;
  if Payload.Size > 0 then
    Stream.CopyFrom(Payload, Payload.Size);
end;

function StreamBytes(Stream: TMemoryStream): TWasmBytes;
begin
  SetLength(Result, Stream.Size);
  if Stream.Size > 0 then
    Move(Stream.Memory^, Result[0], Stream.Size);
end;

function BytesOf(const Values: array of Byte): TWasmBytes;
var
  I: SizeInt;
begin
  SetLength(Result, Length(Values));
  for I := 0 to High(Values) do
    Result[I] := Values[I];
end;

function BuildModule(const Imports: TTestImports;
  const ExportNames: TStringVector; StartSection: Boolean;
  Version: LongWord = 1): TWasmBytes;
var
  ModuleStream, ImportPayload, ExportPayload, StartPayload: TMemoryStream;
  I: SizeInt;
  Entry: TTestImport;
  ExportKind: Byte;
begin
  ModuleStream := TMemoryStream.Create;
  ImportPayload := TMemoryStream.Create;
  ExportPayload := TMemoryStream.Create;
  StartPayload := TMemoryStream.Create;
  try
    PutByte(ModuleStream, $00);
    PutByte(ModuleStream, $61);
    PutByte(ModuleStream, $73);
    PutByte(ModuleStream, $6D);
    PutByte(ModuleStream, Byte(Version and $FF));
    PutByte(ModuleStream, Byte((Version shr 8) and $FF));
    PutByte(ModuleStream, Byte((Version shr 16) and $FF));
    PutByte(ModuleStream, Byte((Version shr 24) and $FF));

    PutULEB(ImportPayload, Length(Imports));
    for I := 0 to High(Imports) do
    begin
      Entry := Imports[I];
      PutName(ImportPayload, Entry.ModuleName);
      PutName(ImportPayload, Entry.FieldName);
      PutByte(ImportPayload, Entry.Kind);
      case Entry.Kind of
        0: PutULEB(ImportPayload, 0); // function type index
        1:
          begin
            PutByte(ImportPayload, $70); // funcref
            PutULEB(ImportPayload, 0);   // limits flags
            PutULEB(ImportPayload, 1);   // minimum
          end;
        2:
          begin
            PutULEB(ImportPayload, 0); // limits flags
            PutULEB(ImportPayload, 1); // minimum
          end;
        3:
          begin
            PutByte(ImportPayload, $7F); // i32
            PutByte(ImportPayload, 0);   // immutable
          end;
        4:
          begin
            PutByte(ImportPayload, 0); // tag attribute
            PutULEB(ImportPayload, 0); // type index
          end;
      else
        PutULEB(ImportPayload, 0);
      end;
    end;
    PutSection(ModuleStream, 2, ImportPayload);

    PutULEB(ExportPayload, Length(ExportNames));
    for I := 0 to High(ExportNames) do
    begin
      PutName(ExportPayload, ExportNames[I]);
      if ExportNames[I] = 'memory' then
        ExportKind := 2
      else
        ExportKind := 0;
      PutByte(ExportPayload, ExportKind);
      PutULEB(ExportPayload, 0);
    end;
    PutSection(ModuleStream, 7, ExportPayload);

    if StartSection then
    begin
      PutULEB(StartPayload, 0);
      PutSection(ModuleStream, 8, StartPayload);
    end;
    Result := StreamBytes(ModuleStream);
  finally
    StartPayload.Free;
    ExportPayload.Free;
    ImportPayload.Free;
    ModuleStream.Free;
  end;
end;

function OneImport(const ModuleName, FieldName: string;
  Kind: Byte = 0): TTestImports;
begin
  SetLength(Result, 1);
  Result[0].ModuleName := ModuleName;
  Result[0].FieldName := FieldName;
  Result[0].Kind := Kind;
end;

function TwoExports(const A, B: string): TStringVector;
begin
  SetLength(Result, 2);
  Result[0] := A;
  Result[1] := B;
end;

function OneExport(const A: string): TStringVector;
begin
  SetLength(Result, 1);
  Result[0] := A;
end;

procedure Require(Condition: Boolean; const MessageText: string);
begin
  if not Condition then
    raise Exception.Create(MessageText);
end;

function JoinStrings(const Values: TStringVector): string;
var
  I: SizeInt;
begin
  Result := '';
  for I := 0 to High(Values) do
  begin
    if I > 0 then
      Result := Result + '; ';
    Result := Result + Values[I];
  end;
end;

procedure RequirePass(const Name: string; const Data: TWasmBytes;
  const Profile: TWasiProfile; ExpectedImports: QWord);
var
  Count: QWord;
  Problems: TStringVector;
  ErrorText: string;
begin
  Require(CheckWasiModule(Data, Profile, Count, Problems, ErrorText),
    Name + ': parse failed: ' + ErrorText);
  Require(Length(Problems) = 0, Name + ': unexpected refusal: ' +
    JoinStrings(Problems));
  Require(Count = ExpectedImports, Name + ': wrong import count');
end;

procedure RequireRefused(const Name, Needle: string; const Data: TWasmBytes;
  const Profile: TWasiProfile);
var
  Count: QWord;
  Problems: TStringVector;
  ErrorText: string;
  I: SizeInt;
  Found: Boolean;
begin
  Require(CheckWasiModule(Data, Profile, Count, Problems, ErrorText),
    Name + ': parse failed: ' + ErrorText);
  Found := False;
  for I := 0 to High(Problems) do
    if Pos(Needle, Problems[I]) > 0 then
      Found := True;
  Require(Found, Name + ': refusal does not name "' + Needle + '"');
end;

procedure RequireMalformed(const Name: string; const Data: TWasmBytes);
var
  Profile: TWasiProfile;
  Count: QWord;
  Problems: TStringVector;
  ErrorText, LoadError: string;
  UnknownTier: Boolean;
begin
  Require(LoadWasiProfile('wasi/wasi-profile.snapshot.json', 'witness',
    Profile, LoadError, UnknownTier), 'cannot load profile: ' + LoadError);
  Require(not CheckWasiModule(Data, Profile, Count, Problems, ErrorText),
    Name + ': malformed module was accepted');
  Require(ErrorText <> '', Name + ': empty format diagnostic');
end;

var
  Witness, Collector, InvalidProfile: TWasiProfile;
  LoadError, ErrorText: string;
  UnknownTier: Boolean;
  Imports: TTestImports;
  Data: TWasmBytes;
  Passed: Integer;
begin
  Passed := 0;
  try
    Require(LoadWasiProfile('wasi/wasi-profile.snapshot.json', 'witness',
      Witness, LoadError, UnknownTier), 'cannot load witness profile: ' + LoadError);
    Inc(Passed);
    Require(LoadWasiProfile('wasi/wasi-profile.snapshot.json', 'collector',
      Collector, LoadError, UnknownTier), 'cannot load collector profile: ' + LoadError);
    Inc(Passed);

    Imports := OneImport('wasi_snapshot_preview1', 'fd_write');
    RequirePass('allowed function import', BuildModule(Imports,
      TwoExports('memory', '_start'), False), Witness, 1);
    Inc(Passed);

    Imports := OneImport('wasi_snapshot_preview1', 'path_open');
    RequireRefused('witness refuses path_open', 'path_open',
      BuildModule(Imports, TwoExports('memory', '_start'), False), Witness);
    Inc(Passed);
    RequirePass('collector accepts path_open', BuildModule(Imports,
      TwoExports('memory', '_start'), False), Collector, 1);
    Inc(Passed);

    Imports := OneImport('env', 'fd_write');
    RequireRefused('foreign namespace', 'env.fd_write',
      BuildModule(Imports, TwoExports('memory', '_start'), False), Witness);
    Inc(Passed);

    Imports := OneImport('wasi_snapshot_preview1', 'clock_time_get');
    RequireRefused('deferred import', 'clock_time_get',
      BuildModule(Imports, TwoExports('memory', '_start'), False), Witness);
    Inc(Passed);

    Imports := OneImport('wasi_snapshot_preview1', 'proc_exit');
    RequireRefused('start section', 'секцію старту',
      BuildModule(Imports, TwoExports('memory', '_start'), True), Witness);
    Inc(Passed);

    RequireRefused('missing memory export', 'memory',
      BuildModule(Imports, OneExport('_start'), False), Witness);
    Inc(Passed);
    RequireRefused('missing _start export', '_start',
      BuildModule(Imports, OneExport('memory'), False), Witness);
    Inc(Passed);

    Imports := OneImport('wasi_snapshot_preview1', 'fd_write', 1);
    RequireRefused('table import kind', 'table',
      BuildModule(Imports, TwoExports('memory', '_start'), False), Witness);
    Inc(Passed);
    Imports := OneImport('wasi_snapshot_preview1', 'fd_write', 2);
    RequireRefused('memory import kind', 'memory',
      BuildModule(Imports, TwoExports('memory', '_start'), False), Witness);
    Inc(Passed);
    Imports := OneImport('wasi_snapshot_preview1', 'fd_write', 3);
    RequireRefused('global import kind', 'global',
      BuildModule(Imports, TwoExports('memory', '_start'), False), Witness);
    Inc(Passed);
    Imports := OneImport('wasi_snapshot_preview1', 'fd_write', 4);
    RequireRefused('tag import kind', 'tag',
      BuildModule(Imports, TwoExports('memory', '_start'), False), Witness);
    Inc(Passed);

    Imports := OneImport('wasi_snapshot_preview1', 'fd_read');
    SetLength(Imports, 2);
    Imports[1].ModuleName := 'wasi_snapshot_preview1';
    Imports[1].FieldName := 'fd_write';
    Imports[1].Kind := 0;
    RequirePass('multiple imports', BuildModule(Imports,
      TwoExports('memory', '_start'), False), Witness, 2);
    Inc(Passed);

    RequireMalformed('not wasm', BytesOf([$4E, $4F, $54, $57, $41, $53, $4D]));
    Inc(Passed);
    RequireMalformed('component model', BuildModule(nil,
      TwoExports('memory', '_start'), False, $0D));
    Inc(Passed);
    RequireMalformed('unknown module version', BuildModule(nil,
      TwoExports('memory', '_start'), False, 2));
    Inc(Passed);

    Data := BytesOf([$00, $61, $73, $6D, $01, $00, $00, $00, $02, $80]);
    RequireMalformed('truncated section length', Data);
    Inc(Passed);
    Data := BytesOf([$00, $61, $73, $6D, $01, $00, $00, $00, $02, $0A]);
    RequireMalformed('section exceeds file', Data);
    Inc(Passed);
    Data := BytesOf([$00, $61, $73, $6D, $01, $00, $00, $00,
      $07, $01, $00, $07, $01, $00]);
    RequireMalformed('duplicate section', Data);
    Inc(Passed);

    Data := BuildModule(nil, TwoExports('memory', '_start'), False);
    RequirePass('empty import section', Data, Witness, 0);
    Inc(Passed);

    Require(not LoadWasiProfile('wasi/wasi-profile.snapshot.json',
      'unknown-tier', InvalidProfile, LoadError, UnknownTier),
      'unknown tier was accepted');
    Require(UnknownTier, 'unknown tier was not classified');
    Inc(Passed);

    if FileExists('wasi/fixtures/witness-ok.wasm') then
    begin
      if not ReadWasmFile('wasi/fixtures/witness-ok.wasm', Data, ErrorText) then
        raise Exception.Create(ErrorText);
      RequirePass('committed witness fixture', Data, Witness, 2);
      Inc(Passed);
    end;
    if FileExists('wasi/fixtures/witness-refused.wasm') then
    begin
      if not ReadWasmFile('wasi/fixtures/witness-refused.wasm', Data, ErrorText) then
        raise Exception.Create(ErrorText);
      RequireRefused('committed refused fixture', 'path_open', Data, Witness);
      Inc(Passed);
    end;
    if FileExists('wasi/fixtures/collector-ok.wasm') then
    begin
      if not ReadWasmFile('wasi/fixtures/collector-ok.wasm', Data, ErrorText) then
        raise Exception.Create(ErrorText);
      RequirePass('committed collector fixture', Data, Collector, 7);
      Inc(Passed);
    end;

    WriteLn('WASI-IMPORTS-TEST|PASS|cases=', Passed);
  except
    on E: Exception do
    begin
      WriteLn(StdErr, 'WASI-IMPORTS-TEST|FAIL|', E.Message);
      Halt(1);
    end;
  end;
end.
