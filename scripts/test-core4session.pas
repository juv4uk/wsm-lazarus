{ Фізичні фікстури G5.16 з ідентифікаторів реально pinned Core4.
  Генератор не створює мовних законів чи локального словника імен. }
program TestCore4Session;
{$mode objfpc}{$H+}
uses SysUtils, Classes, wsm.t5m, wsm.core4runtime, wsm.nameident;

function MakeCall(const Id:RawByteString; const Arg:RawByteString;
  IncludeArg:Boolean=True):RawByteString;
var W,Head:TExactWords; I,N:SizeInt;
begin
  Head:=NameKeyWords(Id);
  SetLength(W,Length(Head)+3);
  W[0]:='10'; N:=1;
  for I:=0 to High(Head) do begin W[N]:=Head[I]; Inc(N) end;
  if IncludeArg then begin W[N]:=Arg; Inc(N) end;
  W[N]:='01'; Inc(N);
  SetLength(W,N);
  Result:=EncodeT5M(W);
end;

function MakeIdentifier(const Id:RawByteString):RawByteString;
begin
  Result:=EncodeT5M(NameKeyWords(Id));
end;

procedure SavePhysical(const Path: String; const Physical: RawByteString);
var
  F: TFileStream;
begin
  F := TFileStream.Create(Path, fmCreate);
  try
    if Length(Physical) > 0 then
      F.WriteBuffer(Physical[1], Length(Physical));
  finally
    F.Free;
  end;
end;

var
  Runtime: TCore4Runtime;
  Root, Dir, NameBits, UnknownBits, InvalidCall: RawByteString;
  Rejected: Boolean;
begin
  if ParamCount <> 2 then
    raise Exception.Create('потрібні корінь репозиторію та директорія фікстур');
  Root := ParamStr(1);
  Dir := IncludeTrailingPathDelimiter(ParamStr(2));
  Runtime := TCore4Runtime.Create(String(Root));
  try
    if Runtime.BindingCount <> 3 then
      raise Exception.Create('очікуються три перевірені визначення pinned Core4');
    NameBits := Runtime.FirstDefinitionIdentifier;
    SavePhysical(String(Dir) + '01-tak.sens', MakeCall(NameBits, '1'));

    { Невідомий D7-ідентифікатор як негативний фізичний свідок. }
    { Завідомо незв'язаний D7-ключ незалежно від форми першого імені. }
    UnknownBits := '11111111111111';
    InvalidCall := MakeCall(UnknownBits, '1');
    Rejected := False;
    try
      Runtime.ExecutePhysicalCall(InvalidCall);
    except
      on E: ECore4RuntimeError do Rejected := True;
    end;
    if not Rejected then
      raise Exception.Create('генератор не довів невідомий D7 ідентифікатор');
    SavePhysical(String(Dir) + '02-nevidome.sens', InvalidCall);

    SavePhysical(String(Dir) + '03-ni.sens', MakeCall(NameBits, '0'));
    SavePhysical(String(Dir) + '04-d24-argument.sens',
      MakeCall(NameBits, '000000000000000000000001'));
    SavePhysical(String(Dir) + '05-global-d24-0.sens',
      MakeIdentifier(Runtime.BindingIdentifier(1)));
    SavePhysical(String(Dir) + '06-poshkodzhenyi.sens', #243);
    SavePhysical(String(Dir) + '07-global-d24-1.sens',
      MakeIdentifier(Runtime.BindingIdentifier(2)));
    SavePhysical(String(Dir) + '09-povtornyi.sens', MakeCall(NameBits, '1'));
  finally
    Runtime.Free;
  end;
  WriteLn('CORE4-СЕАНС-ФІКСТУРИ-ГАРАЗД');
end.
