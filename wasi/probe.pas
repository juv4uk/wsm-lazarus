{ SPDX-License-Identifier: LicenseRef-VOLNOSTI }
{ Зонд цілі WASI Preview 1.

  Призначення: дати фактичну відповідь на одне питання — чи здатен закріплений
  у CI компілятор Free Pascal зібрати модуль, який запускається під WASI-
  середовищем виконання. Питання не теоретичне: у `cml` є експериментальна ціль
  WASI Preview 1, у `sens` — браузерний WASM-гейт, і обом потрібно знати, чи
  може FPC бути ще одним джерелом таких модулів у цій екосистемі.

  Програма навмисно мінімальна й детермінована:
    * читає один рядок зі stdin (перевіряє потік WASI stdin),
    * обчислює суму перших N натуральних чисел для N, узятої з аргументу або
      stdin (перевіряє цілочисельну арифметику в межах модуля),
    * пише рівно один рядок у stdout (перевіряє потік WASI stdout).

  Фізичне представлення й межі:
    * Сума: Int64. Для N = 1000 результат 500500; переповнення починається за
      N ≈ 4.29e9, тому межа N у зонді — 1000000, і більше не приймається.
    * Рядок: ShortString не використовується; AnsiString живе в пам'яті модуля,
      яку надає runtime WASI; виділення — під час виконання, звільнення — разом
      із завершенням процесу.
    * Результат: один рядок формату `WASI-PROBE|ok|<n>|<sum>` у stdout і код
      виходу 0; на будь-якій відмові — рядок `WASI-PROBE|fail|<причина>` у
      stderr і код виходу 2.

  Питання на розуміння саме цього фрагмента:
    1. Чому сума тримається в Int64, а не в Integer, і за якого N це вже
       небезпечно навіть для Int64?
    2. Що саме доводить наявність рядка у stdout, чого не довів би зелений
       build без запуску?
    3. Чому відмова друкується в stderr, а не в stdout, і як це впливає на
       паритет із нативним запуском?
    4. Яка різниця між «компілятор знає ціль wasm32-wasi» і «отриманий модуль
       справді запускається під runtime»?
}
program probe;

{$mode objfpc}{$H+}

uses
  SysUtils;

const
  MaxN = 1000000;

var
  Line: string;
  N, I: LongInt;
  Sum: Int64;

begin
  if ParamCount >= 1 then
    Line := ParamStr(1)
  else if not EOF(Input) then
    ReadLn(Line)
  else
    Line := '';

  Line := Trim(Line);
  if Line = '' then
  begin
    WriteLn(StdErr, 'WASI-PROBE|fail|no-input');
    Halt(2);
  end;

  if not TryStrToInt(Line, N) then
  begin
    WriteLn(StdErr, 'WASI-PROBE|fail|not-an-integer');
    Halt(2);
  end;

  if (N < 0) or (N > MaxN) then
  begin
    WriteLn(StdErr, 'WASI-PROBE|fail|out-of-range');
    Halt(2);
  end;

  Sum := 0;
  for I := 1 to N do
    Sum := Sum + I;

  WriteLn('WASI-PROBE|ok|', N, '|', Sum);
end.
