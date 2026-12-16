program test_pascalua_lexer;

{$mode objfpc}{$H+}{$codepage utf8}

uses
  Classes, SysUtils, pascalua_lexer;

var
  Keywords: TPascalUAKeywords;

procedure Check(Condition: Boolean; const MessageText: String);
begin
  if not Condition then begin
    WriteLn(StdErr, 'PASCAL-UA-LEXER-FAIL ', MessageText);
    Halt(1);
  end;
end;

procedure CheckEqual(const Expected, Actual, MessageText: RawByteString);
begin
  Check(Expected = Actual, MessageText);
end;

function BytesEqual(const A, B: RawByteString): Boolean;
begin
  Result := Length(A) = Length(B);
  if Result and (Length(A) > 0) then
    Result := CompareMem(@A[1], @B[1], Length(A));
end;

function FindBytes(const Haystack, Needle: RawByteString): SizeInt;
var
  I: SizeInt;
begin
  Result := 0;
  if Length(Needle) = 0 then Exit(1);
  for I := 1 to Length(Haystack) - Length(Needle) + 1 do
    if CompareMem(@Haystack[I], @Needle[1], Length(Needle)) then
      Exit(I);
end;

procedure CheckMap(const Source, Output: RawByteString;
  const Map: TPascalUASourceMap);
var
  I, NextSource, NextOutput: SizeInt;
begin
  NextSource := 1;
  NextOutput := 1;
  for I := 0 to High(Map) do begin
    Check(Map[I].SourceOffset = NextSource,
      'source map has a gap or overlap');
    Check(Map[I].OutputOffset = NextOutput,
      'output map has a gap or overlap');
    Check(Map[I].SourceLength > 0, 'empty source map segment');
    Inc(NextSource, Map[I].SourceLength);
    Inc(NextOutput, Map[I].OutputLength);
  end;
  Check(NextSource = Length(Source) + 1,
    'source map does not cover all source bytes');
  Check(NextOutput = Length(Output) + 1,
    'source map does not cover all output bytes');
end;

procedure ExpectLexError(const Source: RawByteString;
  const MessageText: String);
var
  Map: TPascalUASourceMap;
  Output: RawByteString;
  Raised: Boolean;
begin
  Raised := False;
  try
    Output := TranslatePascalUA(Source, Keywords, Map);
  except
    on E: EPascalUALexError do begin
      Raised := True;
      Check(E.ByteOffset > 0, MessageText + ': missing byte offset');
      Check(E.Line > 0, MessageText + ': missing line');
      Check(E.ByteColumn > 0, MessageText + ': missing column');
    end;
  end;
  Check(Raised, MessageText + ': input was accepted');
end;

procedure TestTranslation;
var
  Source, Expected, Output: RawByteString;
  Map: TPascalUASourceMap;
  I, CodeBeginOffset, CodeBeginOutput, DummyOffset: SizeInt;
  FoundCodeBegin, FoundDirective: Boolean;
begin
  Source :=
    'програма Demo;' + LineEnding +
    '{$mode objfpc}' + LineEnding +
    '{ початок кінець }' + LineEnding +
    '(* зовнішній { внутрішній } коментар *)' + LineEnding +
    '(*$IFDEF FPC*)' + LineEnding +
    '&початок := 1;' + LineEnding +
    'початок' + LineEnding +
    '  текст := ''початок it''''s кінець'';' + LineEnding +
    '  // кінець' + LineEnding +
    '  діапазон := 1..10;' + LineEnding +
    'кінець.' + LineEnding +
    'префікспочаток := 0;' + LineEnding;

  Expected :=
    'program Demo;' + LineEnding +
    '{$mode objfpc}' + LineEnding +
    '{ початок кінець }' + LineEnding +
    '(* зовнішній { внутрішній } коментар *)' + LineEnding +
    '(*$IFDEF FPC*)' + LineEnding +
    '&початок := 1;' + LineEnding +
    'begin' + LineEnding +
    '  текст := ''початок it''''s кінець'';' + LineEnding +
    '  // кінець' + LineEnding +
    '  діапазон := 1..10;' + LineEnding +
    'end.' + LineEnding +
    'префікспочаток := 0;' + LineEnding;

  Output := TranslatePascalUA(Source, Keywords, Map);
  CheckEqual(Expected, Output, 'token translation output');
  CheckMap(Source, Output, Map);

  CodeBeginOffset := FindBytes(Source, 'початок' + LineEnding);
  Check(CodeBeginOffset > 0, 'test source code keyword not found');
  CodeBeginOutput := FindBytes(Output, 'begin' + LineEnding);
  Check(CodeBeginOutput > 0, 'translated code keyword not found');
  begin
    Check(MapPascalUASourceOffsetToOutput(Map, CodeBeginOffset, DummyOffset),
      'source-to-output mapping did not find keyword');
    Check(DummyOffset = CodeBeginOutput,
      'source-to-output mapping returned wrong offset');
    Check(MapPascalUAOutputOffsetToSource(Map, CodeBeginOutput, DummyOffset),
      'output-to-source mapping did not find keyword');
    Check(DummyOffset = CodeBeginOffset,
      'output-to-source mapping returned wrong offset');
    Check(MapPascalUASourceOffsetToOutput(Map, Length(Source) + 1, DummyOffset),
      'source EOF mapping missing');
    Check(DummyOffset = Length(Output) + 1,
      'source EOF mapping has wrong output offset');
  end;

  FoundCodeBegin := False;
  for I := 0 to High(Map) do
    if Map[I].Changed and (Map[I].SourceOffset = CodeBeginOffset) then begin
      FoundCodeBegin := True;
      Check(Map[I].TokenKind = puIdentifier,
        'translated keyword must be an identifier token');
      Check(Map[I].SourceLine = 7, 'source line mapping is wrong');
      Check(Map[I].SourceByteColumn = 1, 'source byte column is wrong');
      Check(Map[I].OutputOffset = CodeBeginOutput,
        'translated byte offset mapping is wrong');
      Check(BytesEqual(Copy(Source, Map[I].SourceOffset, Map[I].SourceLength), 'початок'),
        'source map points to the wrong source token');
      Check(BytesEqual(Copy(Output, Map[I].OutputOffset, Map[I].OutputLength), 'begin'),
        'source map points to the wrong output token');
    end;
  Check(FoundCodeBegin, 'missing source-map entry for rewritten keyword');

  FoundDirective := False;
  for I := 0 to High(Map) do begin
    if Map[I].TokenKind = puDirective then FoundDirective := True;
    if Map[I].TokenKind in [puString, puComment, puDirective] then
      Check(not Map[I].Changed,
        'string/comment/directive was rewritten');
  end;
  Check(FoundDirective, 'paren-style compiler directive was not classified');
end;

procedure WriteCompilerSmoke(const Path: String);
var
  Source, Output: RawByteString;
  Map: TPascalUASourceMap;
  Stream: TFileStream;
  DummyOffset: SizeInt;
begin
  if Path = '' then Exit;
  Source :=
    'програма PascalUASmoke;' + LineEnding +
    'початок' + LineEnding +
    '  WriteLn(''PASCAL-UA-COMPILE-OK'');' + LineEnding +
    'кінець.' + LineEnding;
  Output := TranslatePascalUA(Source, Keywords, Map);
  Stream := TFileStream.Create(Path, fmCreate);
  try
    if Length(Output) > 0 then Stream.WriteBuffer(Output[1], Length(Output));
  finally
    Stream.Free;
  end;
  Check(MapPascalUASourceOffsetToOutput(Map, Length(Source) + 1,
    DummyOffset), 'compiler smoke EOF mapping');
  Check(DummyOffset = Length(Output) + 1,
    'compiler smoke EOF output offset');
end;

procedure TestEmptyInput;
var
  Map: TPascalUASourceMap;
  Output: RawByteString;
begin
  Output := TranslatePascalUA('', Keywords, Map);
  CheckEqual('', Output, 'empty input output');
  Check(Length(Map) = 0, 'empty input must have empty map');
end;

procedure TestMalformedInput;
var
  Invalid: RawByteString;
begin
  ExpectLexError('begin ''unterminated', 'unterminated string');
  ExpectLexError('begin { unterminated', 'unterminated brace comment');
  ExpectLexError('begin (* unterminated', 'unterminated paren comment');
  ExpectLexError('{ nested (* still open }', 'unterminated nested comment');

  SetLength(Invalid, 1);
  Invalid[1] := AnsiChar($FF);
  ExpectLexError(Invalid, 'invalid UTF-8');
end;

procedure TestDuplicateKeywordRejected;
var
  BadKeywords: TPascalUAKeywords;
  Map: TPascalUASourceMap;
  Output: RawByteString;
  Raised: Boolean;
begin
  SetLength(BadKeywords, 2);
  BadKeywords[0].Ukrainian := 'початок';
  BadKeywords[0].FreePascal := 'begin';
  BadKeywords[1].Ukrainian := 'початок';
  BadKeywords[1].FreePascal := 'begin';
  Raised := False;
  try
    Output := TranslatePascalUA('початок', BadKeywords, Map);
  except
    on E: Exception do Raised := True;
  end;
  Check(Raised, 'duplicate keyword mapping was accepted');
end;

begin
  SetLength(Keywords, 3);
  Keywords[0].Ukrainian := 'програма';
  Keywords[0].FreePascal := 'program';
  Keywords[1].Ukrainian := 'початок';
  Keywords[1].FreePascal := 'begin';
  Keywords[2].Ukrainian := 'кінець';
  Keywords[2].FreePascal := 'end';

  TestEmptyInput;
  TestTranslation;
  TestMalformedInput;
  TestDuplicateKeywordRejected;
  WriteCompilerSmoke(ParamStr(1));
  WriteLn('PASCAL-UA-LEXER-OK tokens=preserved keywords=3 map=bidirectional escaped-identifiers=checked');
end.
