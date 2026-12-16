program ack_oracle;
{$mode objfpc}{$H+}

uses
  SysUtils;

const
  MAX_DEPTH = 1000000;

function AckermannIter(M, N: QWord): QWord;
var
  Frames: array of QWord;
  Depth, NewCapacity: SizeInt;
begin
  SetLength(Frames, 64);
  Depth := 0;

  { Explicit continuation stack: no language/runtime recursion and no AWK
    interpreter stack limit. Each frame stores the outer (m - 1). }
  while True do
  begin
    if M = 0 then
    begin
      if N = High(QWord) then
        raise Exception.Create('Ackermann result overflow');
      Inc(N);

      if Depth = 0 then
        Exit(N);

      Dec(Depth);
      M := Frames[Depth];
    end
    else if N = 0 then
    begin
      Dec(M);
      N := 1;
    end
    else
    begin
      if Depth >= MAX_DEPTH then
        raise Exception.Create('Ackermann oracle depth limit exceeded');

      if Depth = Length(Frames) then
      begin
        NewCapacity := Length(Frames) * 2;
        if NewCapacity > MAX_DEPTH then
          NewCapacity := MAX_DEPTH;
        SetLength(Frames, NewCapacity);
      end;

      Frames[Depth] := M - 1;
      Inc(Depth);
      Dec(N);
    end;
  end;
end;

var
  M, N, Value: QWord;
begin
  if ParamCount <> 2 then
  begin
    WriteLn(ErrOutput, 'usage: ack-oracle <m> <n>');
    Halt(64);
  end;

  if not TryStrToQWord(ParamStr(1), M) then
  begin
    WriteLn(ErrOutput, 'invalid m');
    Halt(64);
  end;

  if not TryStrToQWord(ParamStr(2), N) then
  begin
    WriteLn(ErrOutput, 'invalid n');
    Halt(64);
  end;

  try
    Value := AckermannIter(M, N);
    WriteLn(Value and $FF);
  except
    on E: Exception do
    begin
      WriteLn(ErrOutput, 'ack-oracle: ', E.Message);
      Halt(70);
    end;
  end;
end.
