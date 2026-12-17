{ G3 / #866 — вузький FPC-свідок евліса/appq/pairlis та меж ресурсу.
  Цей файл НЕ змінює evaluator і НЕ оголошує повний Core1.

  Позитиви:
    1) computed-head closure з одним і двома фізичними аргументами;
    2) аргумент перемикає сесійний D1-прапорець. Після ОДНОГО виклику
       прапорець має бути «так»; повторне обчислення того самого аргументу
       перемкнуло б його назад у «ні». Отже це контрольований exactly-once
       witness, а не лише збіг кінцевого значення.

  Негативи:
    arity too-few / too-many, невідоме ім'я та точна відмова D4:1001
    «друге» на межі поточного nativeeval callable set.

  Ресурси:
    окремі малі ліміти cells, steps і depth; після кожної очікуваної
    відмови той самий evaluator мусить прийняти безпечну наступну форму.

  Межа: pinned другий-елемент викликає D4:1001 «друге», а поточний
  wsm.nativeeval допускає callable widths лише D3/D5/D10. Тому повний
  Core1 second-element invocation тут чесно лишається NOT_VERIFIED.
  Незалежний SENS REPL oracle для цієї вертикалі також NOT_VERIFIED.

  Питання для рев'ю:
    1) Чому лічильник-перемикач виявляє подвійне обчислення?
    2) Чому recovery після native cell limit перевіряється через ()?
    3) Чому FPC PASS цього тесту не доводить повний Core1?
    4) Хто володіє AST вузлами замикання між формами сесії?
}
program test_nativeeval_closure_witness;
{$mode objfpc}{$H+}{$codepage utf8}
uses SysUtils, wsm.nativeeval;

const
  CounterInit:RawByteString='(встановити-ім''я лічильник ні)';
  CounterAfterCall:RawByteString='(тотожне? лічильник так)';
  ToggleArgument:RawByteString=
    '((створити-лямбда-замикання (значення) значення) '+
    '(встановити-ім''я лічильник '+
    '(за-умовою ((тотожне? лічильник так) ні) (так так))))';
  SingleClosure:RawByteString=
    '((створити-лямбда-замикання (значення) значення) так)';
  TwoParameterRight:RawByteString=
    '((створити-лямбда-замикання (ліворуч праворуч) праворуч) так ні)';
  TwoParameterLeft:RawByteString=
    '((створити-лямбда-замикання (ліворуч праворуч) ліворуч) так ні)';
  TooFew:RawByteString=
    '((створити-лямбда-замикання (значення) значення))';
  TooMany:RawByteString=
    '((створити-лямбда-замикання (значення) значення) так ні)';
  UnknownBinding:RawByteString=
    '((створити-лямбда-замикання (значення) відсутнє) так)';
  RecoveryClosure:RawByteString=
    '((створити-лямбда-замикання (значення) значення) ні)';
  D4SecondSelector:RawByteString=
    '(друге (сполучити так (сполучити ні ())))';
  CellLimitedCall:RawByteString=
    '((створити-лямбда-замикання (значення) значення) так)';
  DepthLimitedCall:RawByteString=
    '((створити-лямбда-замикання (значення) (як-є значення)) так)';

var
  Checks,Passed,Failed:SizeInt;

procedure Check(const Name:RawByteString; const Good:Boolean;
  const Detail:RawByteString);
begin
  Inc(Checks);
  if Good then begin
    Inc(Passed);
    WriteLn('ok ',Name,' ',Detail);
  end
  else begin
    Inc(Failed);
    WriteLn('FAIL ',Name,' ',Detail);
  end;
end;

procedure Expect(E:TNativeEvaluator; const Name,Source,Expected:RawByteString);
var Got:RawByteString;
begin
  try
    Got:=E.EvaluateSessionSource(Source);
    Check(Name,Got=Expected,'expected=['+Expected+'] actual=['+Got+']');
  except
    on X:Exception do
      Check(Name,False,'unexpected exception=['+RawByteString(X.Message)+']');
  end;
end;

procedure Reject(E:TNativeEvaluator; const Name,Source,Fragment:RawByteString);
var ErrorText:RawByteString; Positioned,Rejected:Boolean;
begin
  ErrorText:='';
  Positioned:=False;
  Rejected:=False;
  try
    ErrorText:=E.EvaluateSessionSource(Source);
  except
    on X:ENativeEvalError do begin
      Rejected:=True;
      ErrorText:=RawByteString(X.Message);
      Positioned:=(X.Line>0) and (X.ByteOffset>0) and (X.ByteColumn>0);
    end;
    on X:Exception do
      ErrorText:=RawByteString(X.ClassName)+': '+RawByteString(X.Message);
  end;
  Check(Name,Rejected and Positioned and (Pos(Fragment,ErrorText)>0),
    'expected-error=['+Fragment+'] actual=['+ErrorText+'] positioned='+
    RawByteString(BoolToStr(Positioned,True)));
end;

procedure ResourceBoundary(const Root,Name,Fragment,Probe,Recovery,
  Expected:RawByteString; Cells,Steps,Depth:SizeInt);
var E:TNativeEvaluator;
begin
  E:=TNativeEvaluator.Create(Root,Cells,Steps,Depth);
  try
    E.BeginSession;
    try
      Reject(E,Name+'-limit-rejects',Probe,Fragment);
      Expect(E,Name+'-recovers',Recovery,Expected);
    finally
      E.EndSession;
    end;
  finally
    E.Free;
  end;
end;

var E:TNativeEvaluator; Root:RawByteString;
begin
  Checks:=0; Passed:=0; Failed:=0;
  Root:='external/sens';
  if ParamCount=1 then Root:=ParamStr(1);
  if not DirectoryExists(Root+'/lib/domains') then begin
    WriteLn(StdErr,'NATIVEEVAL-CLOSURE-WITNESS-FAIL missing pinned domains: ',Root);
    Halt(2);
  end;

  E:=TNativeEvaluator.Create(Root);
  try
    E.BeginSession;
    try
      { Дві незалежні позитивні форми: одне й два параметри. }
      Expect(E,'single-argument-closure',SingleClosure,'1');
      Expect(E,'two-argument-right-position',TwoParameterRight,'0');
      Expect(E,'two-argument-left-position',TwoParameterLeft,'1');

      { Exactly-once: лічильник починає як D1:0; аргумент перемикає його.
        Один виклик дає D1:1, два виклики дали б D1:0. }
      Expect(E,'effect-counter-initialized',CounterInit,'0');
      Expect(E,'effectful-argument-return',ToggleArgument,'1');
      Expect(E,'effectful-argument-evaluated-once',CounterAfterCall,'1');

      { Негативи з фізичною позицією і відновленням того самого session. }
      Reject(E,'arity-too-few',TooFew,'ARITY: TOO-FEW-ARGUMENTS');
      Reject(E,'arity-too-many',TooMany,'ARITY: TOO-MANY-ARGUMENTS');
      Reject(E,'unknown-binding',UnknownBinding,'unknown native binding');
      Expect(E,'recovery-after-call-negatives',RecoveryClosure,'0');

      { Цей probe документує точну межу nativeeval, не маскує її.
        D4:1001 «друге» ще не є callable у наборі [D3,D5,D10]. }
      Reject(E,'d4-second-selector-remains-blocked',D4SecondSelector,
        'unsupported native callable domain');
    finally
      E.EndSession;
    end;
  finally
    E.Free;
  end;

  { Окремі evaluator-и потрібні, щоб кожен ліміт був єдиною змінною.
    Cell limit recovery використовує () без нової комірки; steps/depth
    recovery використовує D1:так у новому обчисленні. }
  ResourceBoundary(Root,'cell','native cell limit',CellLimitedCall,
    '()','()',2,16384,128);
  ResourceBoundary(Root,'step','native step limit',CellLimitedCall,
    'так','1',4096,1,128);
  ResourceBoundary(Root,'depth','native depth limit',DepthLimitedCall,
    'так','1',4096,16384,1);

  WriteLn('NATIVEEVAL-CLOSURE-WITNESS checks=',Checks,
    ' passed=',Passed,' failed=',Failed,
    ' exact-once=CHECKED resources=cells,steps,depth recovery=CHECKED',
    ' CORE1_SECOND_ELEMENT=NOT_VERIFIED ORACLE_NOT_VERIFIED');
  if Failed<>0 then Halt(1);
end.
