program ackermann_oracle;

{$mode objfpc}{$H+}

uses
  SysUtils;

var
  M, N, Value: QWord;

begin
  if ParamCount <> 2 then
    Halt(64);
  if not TryStrToQWord(ParamStr(1), M) then
    Halt(64);
  if not TryStrToQWord(ParamStr(2), N) then
    Halt(64);

  { Closed forms for the workload domain, modulo 256:
      A(0,n) = n + 1
      A(1,n) = n + 2
      A(2,n) = 2*n + 3
      A(3,n) = 2^(n+3) - 3
    For n >= 5 the last value is 253 modulo 256. }
  case M of
    0: Value := ((N mod 256) + 1) mod 256;
    1: Value := ((N mod 256) + 2) mod 256;
    2: Value := ((2 * (N mod 128)) + 3) mod 256;
    3:
      if N >= 5 then
        Value := 253
      else
        Value := ((QWord(1) shl LongInt(N + 3)) - 3) mod 256;
  else
    Halt(64);
  end;

  WriteLn(Value);
end.
