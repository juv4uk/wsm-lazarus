unit pascalua_lexer;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils;

const
  PascalUAMaxSourceBytes = 16 * 1024 * 1024;
  PascalUAMaxKeywordCount = 4096;
  PascalUAMaxKeywordBytes = 256;
  PascalUAMaxCommentDepth = 256;
  PascalUAMaxTokenCount = 1000000;

type
  TPascalUATokenKind = (
    puWhitespace,
    puIdentifier,
    puNumber,
    puString,
    puComment,
    puDirective,
    puSymbol
  );

  TPascalUAKeyword = record
    Ukrainian: RawByteString;
    FreePascal: RawByteString;
  end;

  TPascalUAKeywords = array of TPascalUAKeyword;

  { All offsets and lengths are 1-based UTF-8 byte coordinates.
    Line and column are 1-based; column counts bytes, not Unicode scalars. }
  TPascalUASourceMapEntry = record
    SourceOffset: SizeInt;
    SourceLength: SizeInt;
    OutputOffset: SizeInt;
    OutputLength: SizeInt;
    SourceLine: SizeInt;
    SourceByteColumn: SizeInt;
    TokenKind: TPascalUATokenKind;
    Changed: Boolean;
  end;

  TPascalUASourceMap = array of TPascalUASourceMapEntry;

  EPascalUALexError = class(Exception)
  public
    ByteOffset: SizeInt;
    Line: SizeInt;
    ByteColumn: SizeInt;
    constructor CreateAt(const Problem: String; AOffset, ALine,
      AByteColumn: SizeInt);
  end;

{ Rewrites exact identifier tokens found in Keywords.
  Strings, comments, directives, whitespace and all other tokens are copied
  byte-for-byte. This is a lexical projection, not a Pascal parser/compiler. }
function TranslatePascalUA(const Source: RawByteString;
  const Keywords: TPascalUAKeywords;
  out SourceMap: TPascalUASourceMap): RawByteString;
function MapPascalUASourceOffsetToOutput(
  const SourceMap: TPascalUASourceMap; SourceOffset: SizeInt;
  out OutputOffset: SizeInt): Boolean;
function MapPascalUAOutputOffsetToSource(
  const SourceMap: TPascalUASourceMap; OutputOffset: SizeInt;
  out SourceOffset: SizeInt): Boolean;

implementation

const
  PascalUAMaxOutputBytes = 32 * 1024 * 1024;

type
  TCommentKind = (commentBrace, commentParen, commentLine);

  TPascalUAScanner = class
  private
    FSource: RawByteString;
    FKeywords: TPascalUAKeywords;
    FPosition: SizeInt;
    FLine: SizeInt;
    FColumn: SizeInt;
    FTokenCount: SizeInt;
    FMapCount: SizeInt;
    FMapCapacity: SizeInt;
    FMap: TPascalUASourceMap;
    FOutput: TMemoryStream;
    function Current: AnsiChar;
    function At(const Pattern: RawByteString): Boolean;
    procedure Advance;
    procedure Fail(const Problem: String);
    procedure ValidateSource;
    procedure ValidateKeywords;
    function IsIdentifierStartAt(Position: SizeInt): Boolean;
    function IsIdentifierContinueAt(Position: SizeInt): Boolean;
    function IsNumberStartAt(Position: SizeInt): Boolean;
    function FindKeyword(const Token: RawByteString): SizeInt;
    procedure AddMap(const Entry: TPascalUASourceMapEntry);
    procedure EmitToken(Start, StartLine, StartColumn: SizeInt;
      Kind: TPascalUATokenKind);
    procedure ScanWhitespace;
    procedure ScanIdentifier;
    procedure ScanEscapedIdentifier;
    procedure ScanNumber;
    procedure ScanString;
    procedure ScanComment(out Kind: TPascalUATokenKind);
    procedure ScanSymbol;
    procedure ScanToken;
    function Execute(out SourceMap: TPascalUASourceMap): RawByteString;
  public
    constructor Create(const Source: RawByteString;
      const Keywords: TPascalUAKeywords);
    destructor Destroy; override;
  end;

constructor EPascalUALexError.CreateAt(const Problem: String;
  AOffset, ALine, AByteColumn: SizeInt);
begin
  inherited Create(Problem);
  ByteOffset := AOffset;
  Line := ALine;
  ByteColumn := AByteColumn;
end;

procedure RaiseUTF8Error(const Source: RawByteString; Offset: SizeInt;
  const Problem: String);
var
  I, L, C: SizeInt;
  Previous, Ch: AnsiChar;
begin
  L := 1;
  C := 1;
  Previous := #0;
  for I := 1 to Offset - 1 do begin
    Ch := Source[I];
    if Ch = #13 then begin
      Inc(L);
      C := 1;
    end
    else if Ch = #10 then begin
      if Previous <> #13 then Inc(L);
      C := 1;
    end
    else
      Inc(C);
    Previous := Ch;
  end;
  raise EPascalUALexError.CreateAt(Problem, Offset, L, C);
end;

function UTF8LengthAt(const S: RawByteString; Position: SizeInt): SizeInt;
var
  B, B1: Byte;
begin
  Result := 0;
  if (Position < 1) or (Position > Length(S)) then Exit;
  B := Ord(S[Position]);
  if B < $80 then Exit(1);
  if (B >= $C2) and (B <= $DF) then Result := 2
  else if (B >= $E0) and (B <= $EF) then Result := 3
  else if (B >= $F0) and (B <= $F4) then Result := 4
  else Exit;
  if Position + Result - 1 > Length(S) then begin
    Result := 0;
    Exit;
  end;
  if (Ord(S[Position + 1]) < $80) or
     (Ord(S[Position + 1]) > $BF) then begin
    Result := 0;
    Exit;
  end;
  B1 := Ord(S[Position + 1]);
  if ((B = $E0) and (B1 < $A0)) or
     ((B = $ED) and (B1 >= $A0)) or
     ((B = $F0) and (B1 < $90)) or
     ((B = $F4) and (B1 > $8F)) then begin
    Result := 0;
    Exit;
  end;
  if Result >= 3 then
    if (Ord(S[Position + 2]) < $80) or
       (Ord(S[Position + 2]) > $BF) then begin
      Result := 0;
      Exit;
    end;
  if Result = 4 then
    if (Ord(S[Position + 3]) < $80) or
       (Ord(S[Position + 3]) > $BF) then begin
      Result := 0;
      Exit;
    end;
end;

function IsASCIILetter(C: AnsiChar): Boolean;
begin
  Result := (C in ['A'..'Z']) or (C in ['a'..'z']);
end;

function IsASCIIDigit(C: AnsiChar): Boolean;
begin
  Result := C in ['0'..'9'];
end;

function IsIdentifierStartByte(C: AnsiChar): Boolean;
begin
  Result := IsASCIILetter(C) or (C = '_') or (Ord(C) >= $80);
end;

function IsIdentifierContinueByte(C: AnsiChar): Boolean;
begin
  Result := IsIdentifierStartByte(C) or IsASCIIDigit(C);
end;

function IsASCIIIdentifier(const S: RawByteString): Boolean;
var
  I: SizeInt;
begin
  Result := False;
  if Length(S) = 0 then Exit;
  if not (IsASCIILetter(S[1]) or (S[1] = '_')) then Exit;
  for I := 2 to Length(S) do
    if not (IsASCIILetter(S[I]) or IsASCIIDigit(S[I]) or
      (S[I] = '_')) then Exit;
  Result := True;
end;

constructor TPascalUAScanner.Create(const Source: RawByteString;
  const Keywords: TPascalUAKeywords);
begin
  inherited Create;
  FSource := Source;
  FKeywords := Keywords;
  FPosition := 1;
  FLine := 1;
  FColumn := 1;
  FTokenCount := 0;
  FMapCount := 0;
  FMapCapacity := 0;
  SetLength(FMap, 0);
  FOutput := TMemoryStream.Create;
end;

destructor TPascalUAScanner.Destroy;
begin
  FOutput.Free;
  inherited Destroy;
end;

function TPascalUAScanner.Current: AnsiChar;
begin
  if FPosition > Length(FSource) then Result := #0
  else Result := FSource[FPosition];
end;

function TPascalUAScanner.At(const Pattern: RawByteString): Boolean;
begin
  Result := (Length(Pattern) > 0) and
    (Copy(FSource, FPosition, Length(Pattern)) = Pattern);
end;

procedure TPascalUAScanner.Advance;
var
  C, Previous: AnsiChar;
begin
  if FPosition > Length(FSource) then Exit;
  C := FSource[FPosition];
  Previous := #0;
  if FPosition > 1 then Previous := FSource[FPosition - 1];
  Inc(FPosition);
  if C = #13 then begin
    Inc(FLine);
    FColumn := 1;
  end
  else if C = #10 then begin
    if Previous <> #13 then Inc(FLine);
    FColumn := 1;
  end
  else
    Inc(FColumn);
end;

procedure TPascalUAScanner.Fail(const Problem: String);
begin
  raise EPascalUALexError.CreateAt(Problem, FPosition, FLine, FColumn);
end;

procedure TPascalUAScanner.ValidateSource;
var
  I, N: SizeInt;
begin
  if Length(FSource) > PascalUAMaxSourceBytes then
    RaiseUTF8Error(FSource, 1, 'source size limit exceeded');
  I := 1;
  while I <= Length(FSource) do begin
    if FSource[I] = #0 then
      RaiseUTF8Error(FSource, I, 'NUL byte is not valid Pascal source');
    N := UTF8LengthAt(FSource, I);
    if N = 0 then
      RaiseUTF8Error(FSource, I, 'invalid UTF-8 sequence');
    Inc(I, N);
  end;
end;

function TPascalUAScanner.IsIdentifierStartAt(Position: SizeInt): Boolean;
begin
  Result := (Position <= Length(FSource)) and
    IsIdentifierStartByte(FSource[Position]);
end;

function TPascalUAScanner.IsIdentifierContinueAt(Position: SizeInt): Boolean;
begin
  Result := (Position <= Length(FSource)) and
    IsIdentifierContinueByte(FSource[Position]);
end;

function TPascalUAScanner.IsNumberStartAt(Position: SizeInt): Boolean;
var
  C, Next: AnsiChar;
begin
  Result := False;
  if Position > Length(FSource) then Exit;
  C := FSource[Position];
  if IsASCIIDigit(C) then Exit(True);
  if Position = Length(FSource) then Exit;
  Next := FSource[Position + 1];
  case C of
    '$': Result := IsASCIIDigit(Next) or
      (Next in ['A'..'F']) or (Next in ['a'..'f']);
    '%': Result := Next in ['0', '1'];
    '&': Result := Next in ['0'..'7'];
  end;
end;

procedure TPascalUAScanner.ValidateKeywords;
var
  I, J, P: SizeInt;
  S: RawByteString;
begin
  if Length(FKeywords) > PascalUAMaxKeywordCount then
    raise Exception.Create('too many Pascal-UA keyword mappings');
  for I := 0 to High(FKeywords) do begin
    S := FKeywords[I].Ukrainian;
    if (Length(S) = 0) or (Length(S) > PascalUAMaxKeywordBytes) then
      raise Exception.Create('invalid Ukrainian keyword length');
    P := 1;
    while P <= Length(S) do begin
      if UTF8LengthAt(S, P) = 0 then
        raise Exception.Create('invalid UTF-8 in Ukrainian keyword table');
      Inc(P, UTF8LengthAt(S, P));
    end;
    if not IsIdentifierStartByte(S[1]) then
      raise Exception.Create('Ukrainian keyword must be an identifier');
    for P := 2 to Length(S) do
      if not IsIdentifierContinueByte(S[P]) then
        raise Exception.Create('Ukrainian keyword must be an identifier');
    if not IsASCIIIdentifier(FKeywords[I].FreePascal) then
      raise Exception.Create('Free Pascal keyword target must be ASCII identifier');
    for J := 0 to I - 1 do
      if FKeywords[J].Ukrainian = S then
        raise Exception.Create('duplicate Ukrainian keyword mapping');
  end;
end;

function TPascalUAScanner.FindKeyword(const Token: RawByteString): SizeInt;
var
  I: SizeInt;
begin
  Result := -1;
  for I := 0 to High(FKeywords) do
    if FKeywords[I].Ukrainian = Token then Exit(I);
end;

procedure TPascalUAScanner.AddMap(const Entry: TPascalUASourceMapEntry);
var
  NewCapacity: SizeInt;
begin
  if FMapCount >= PascalUAMaxTokenCount then
    Fail('token count limit exceeded');
  if FMapCount = FMapCapacity then begin
    NewCapacity := FMapCapacity;
    if NewCapacity = 0 then NewCapacity := 64
    else NewCapacity := NewCapacity * 2;
    if NewCapacity > PascalUAMaxTokenCount then
      NewCapacity := PascalUAMaxTokenCount;
    SetLength(FMap, NewCapacity);
    FMapCapacity := NewCapacity;
  end;
  FMap[FMapCount] := Entry;
  Inc(FMapCount);
end;

procedure TPascalUAScanner.EmitToken(Start, StartLine,
  StartColumn: SizeInt; Kind: TPascalUATokenKind);
var
  Original, Replacement: RawByteString;
  KeywordIndex: SizeInt;
  Entry: TPascalUASourceMapEntry;
  OutputOffset: SizeInt;
begin
  Original := Copy(FSource, Start, FPosition - Start);
  Replacement := Original;
  if Kind = puIdentifier then begin
    KeywordIndex := FindKeyword(Original);
    if KeywordIndex >= 0 then
      Replacement := FKeywords[KeywordIndex].FreePascal;
  end;
  if FOutput.Size + Length(Replacement) > PascalUAMaxOutputBytes then
    Fail('translated source size limit exceeded');
  OutputOffset := FOutput.Size + 1;
  if Length(Replacement) > 0 then
    FOutput.WriteBuffer(Replacement[1], Length(Replacement));
  Entry.SourceOffset := Start;
  Entry.SourceLength := Length(Original);
  Entry.OutputOffset := OutputOffset;
  Entry.OutputLength := Length(Replacement);
  Entry.SourceLine := StartLine;
  Entry.SourceByteColumn := StartColumn;
  Entry.TokenKind := Kind;
  Entry.Changed := Original <> Replacement;
  AddMap(Entry);
  Inc(FTokenCount);
end;

procedure TPascalUAScanner.ScanWhitespace;
begin
  while FPosition <= Length(FSource) do begin
    if not (Current in [' ', #9..#13]) then Break;
    Advance;
  end;
end;

procedure TPascalUAScanner.ScanIdentifier;
begin
  Advance;
  while IsIdentifierContinueAt(FPosition) do Advance;
end;

procedure TPascalUAScanner.ScanEscapedIdentifier;
begin
  { FPC's &identifier spelling escapes a reserved word. Keep the ampersand
    attached to the token so a Ukrainian keyword is not rewritten. }
  Advance;
  Advance;
  while IsIdentifierContinueAt(FPosition) do Advance;
end;

procedure TPascalUAScanner.ScanNumber;
var
  Prefix: AnsiChar;
  HasExponent: Boolean;
  P: SizeInt;
begin
  if Current in ['$', '%', '&'] then begin
    Prefix := Current;
    Advance;
    while FPosition <= Length(FSource) do begin
      case Prefix of
        '$':
          if not (IsASCIIDigit(Current) or (Current in ['A'..'F']) or
            (Current in ['a'..'f'])) then Break;
        '%':
          if not (Current in ['0', '1']) then Break;
        '&':
          if not (Current in ['0'..'7']) then Break;
      end;
      Advance;
    end;
    Exit;
  end;

  while IsASCIIDigit(Current) do Advance;
  if (Current = '.') and not At('..') and
     (FPosition < Length(FSource)) and
     IsASCIIDigit(FSource[FPosition + 1]) then begin
    Advance;
    while IsASCIIDigit(Current) do Advance;
  end;

  if Current in ['e', 'E'] then begin
    P := FPosition + 1;
    if (P <= Length(FSource)) and (FSource[P] in ['+', '-']) then Inc(P);
    HasExponent := (P <= Length(FSource)) and IsASCIIDigit(FSource[P]);
    if HasExponent then begin
      Advance;
      if Current in ['+', '-'] then Advance;
      while IsASCIIDigit(Current) do Advance;
    end;
  end;
end;

procedure TPascalUAScanner.ScanString;
begin
  Advance;
  while FPosition <= Length(FSource) do begin
    if Current in [#10, #13] then
      Fail('line break inside Pascal string literal');
    if Current = '''' then begin
      Advance;
      if Current = '''' then Advance
      else Exit;
    end
    else
      Advance;
  end;
  Fail('unterminated Pascal string literal');
end;

procedure TPascalUAScanner.ScanComment(out Kind: TPascalUATokenKind);
var
  Stack: array[0..PascalUAMaxCommentDepth - 1] of TCommentKind;
  Depth: SizeInt;
  IsDirective: Boolean;

  procedure Push(AKind: TCommentKind);
  begin
    if Depth >= PascalUAMaxCommentDepth then
      Fail('nested comment depth limit exceeded');
    Stack[Depth] := AKind;
    Inc(Depth);
  end;

  procedure Pop;
  begin
    Dec(Depth);
  end;

begin
  IsDirective := ((Current = '{') and (FPosition < Length(FSource)) and
    (FSource[FPosition + 1] = AnsiChar(36))) or
    (At('(*') and (FPosition + 2 <= Length(FSource)) and
    (FSource[FPosition + 2] = AnsiChar(36)));
  if IsDirective then Kind := puDirective
  else Kind := puComment;

  Depth := 0;
  if Current = '{' then begin
    Push(commentBrace);
    Advance;
  end
  else if At('(*') then begin
    Push(commentParen);
    Advance;
    Advance;
  end
  else if At('//') then begin
    Push(commentLine);
    Advance;
    Advance;
  end
  else
    Fail('internal lexer error: expected comment opener');

  while Depth > 0 do begin
    if FPosition > Length(FSource) then
      Fail('unterminated Pascal comment');

    if Stack[Depth - 1] = commentLine then begin
      if Current in [#10, #13] then Pop
      else Advance;
    end
    else if Current = '{' then begin
      Push(commentBrace);
      Advance;
    end
    else if At('(*') then begin
      Push(commentParen);
      Advance;
      Advance;
    end
    else if At('//') then begin
      Push(commentLine);
      Advance;
      Advance;
    end
    else if (Stack[Depth - 1] = commentBrace) and (Current = '}') then begin
      Pop;
      Advance;
    end
    else if (Stack[Depth - 1] = commentParen) and At('*)') then begin
      Pop;
      Advance;
      Advance;
    end
    else
      Advance;
  end;
end;

procedure TPascalUAScanner.ScanSymbol;
begin
  if At(':=') or At('..') or At('<=') or At('>=') or At('<>') or
     At('><') or At('+=') or At('-=') or At('*=') or At('/=') or
     At('**') or At('<<') or At('>>') or At('(.') or At('.)') then begin
    Advance;
    Advance;
  end
  else
    Advance;
end;

procedure TPascalUAScanner.ScanToken;
var
  Start, StartLine, StartColumn: SizeInt;
  Kind: TPascalUATokenKind;
begin
  Start := FPosition;
  StartLine := FLine;
  StartColumn := FColumn;

  if Current in [' ', #9..#13] then begin
    Kind := puWhitespace;
    ScanWhitespace;
  end
  else if (Current = '{') or At('(*') or At('//') then
    ScanComment(Kind)
  else if Current = '''' then begin
    Kind := puString;
    ScanString;
  end
  else if (Current = '&') and IsIdentifierStartAt(FPosition + 1) then begin
    Kind := puIdentifier;
    ScanEscapedIdentifier;
  end
  else if IsIdentifierStartAt(FPosition) then begin
    Kind := puIdentifier;
    ScanIdentifier;
  end
  else if IsNumberStartAt(FPosition) then begin
    Kind := puNumber;
    ScanNumber;
  end
  else begin
    Kind := puSymbol;
    ScanSymbol;
  end;

  EmitToken(Start, StartLine, StartColumn, Kind);
end;

function TPascalUAScanner.Execute(
  out SourceMap: TPascalUASourceMap): RawByteString;
begin
  ValidateSource;
  ValidateKeywords;
  while FPosition <= Length(FSource) do ScanToken;
  SetLength(FMap, FMapCount);
  SourceMap := FMap;
  if FOutput.Size = 0 then Result := ''
  else
    SetString(Result, PAnsiChar(FOutput.Memory), FOutput.Size);
end;

function TranslatePascalUA(const Source: RawByteString;
  const Keywords: TPascalUAKeywords;
  out SourceMap: TPascalUASourceMap): RawByteString;
var
  Scanner: TPascalUAScanner;
begin
  Scanner := TPascalUAScanner.Create(Source, Keywords);
  try
    Result := Scanner.Execute(SourceMap);
  finally
    Scanner.Free;
  end;
end;

function MapPascalUASourceOffsetToOutput(
  const SourceMap: TPascalUASourceMap; SourceOffset: SizeInt;
  out OutputOffset: SizeInt): Boolean;
var
  I, Delta: SizeInt;
  Entry: TPascalUASourceMapEntry;
begin
  Result := False;
  OutputOffset := 0;
  if SourceOffset < 1 then Exit;
  for I := 0 to High(SourceMap) do begin
    Entry := SourceMap[I];
    if (SourceOffset >= Entry.SourceOffset) and
       (SourceOffset < Entry.SourceOffset + Entry.SourceLength) then begin
      Delta := SourceOffset - Entry.SourceOffset;
      if Entry.Changed then OutputOffset := Entry.OutputOffset
      else OutputOffset := Entry.OutputOffset + Delta;
      Exit(True);
    end;
  end;
  if Length(SourceMap) = 0 then begin
    if SourceOffset = 1 then begin
      OutputOffset := 1;
      Exit(True);
    end;
  end
  else begin
    Entry := SourceMap[High(SourceMap)];
    if SourceOffset = Entry.SourceOffset + Entry.SourceLength then begin
      OutputOffset := Entry.OutputOffset + Entry.OutputLength;
      Exit(True);
    end;
  end;
end;

function MapPascalUAOutputOffsetToSource(
  const SourceMap: TPascalUASourceMap; OutputOffset: SizeInt;
  out SourceOffset: SizeInt): Boolean;
var
  I, Delta: SizeInt;
  Entry: TPascalUASourceMapEntry;
begin
  Result := False;
  SourceOffset := 0;
  if OutputOffset < 1 then Exit;
  for I := 0 to High(SourceMap) do begin
    Entry := SourceMap[I];
    if (OutputOffset >= Entry.OutputOffset) and
       (OutputOffset < Entry.OutputOffset + Entry.OutputLength) then begin
      Delta := OutputOffset - Entry.OutputOffset;
      if Entry.Changed then SourceOffset := Entry.SourceOffset
      else SourceOffset := Entry.SourceOffset + Delta;
      Exit(True);
    end;
  end;
  if Length(SourceMap) = 0 then begin
    if OutputOffset = 1 then begin
      SourceOffset := 1;
      Exit(True);
    end;
  end
  else begin
    Entry := SourceMap[High(SourceMap)];
    if OutputOffset = Entry.OutputOffset + Entry.OutputLength then begin
      SourceOffset := Entry.SourceOffset + Entry.SourceLength;
      Exit(True);
    end;
  end;
end;

end.
) or At('(*
  if IsDirective then Kind := puDirective
  else Kind := puComment;

  Depth := 0;
  if Current = '{' then begin
    Push(commentBrace);
    Advance;
  end
  else if At('(*') then begin
    Push(commentParen);
    Advance;
    Advance;
  end
  else if At('//') then begin
    Push(commentLine);
    Advance;
    Advance;
  end
  else
    Fail('internal lexer error: expected comment opener');

  while Depth > 0 do begin
    if FPosition > Length(FSource) then
      Fail('unterminated Pascal comment');

    if Stack[Depth - 1] = commentLine then begin
      if Current in [#10, #13] then Pop
      else Advance;
    end
    else if Current = '{' then begin
      Push(commentBrace);
      Advance;
    end
    else if At('(*') then begin
      Push(commentParen);
      Advance;
      Advance;
    end
    else if At('//') then begin
      Push(commentLine);
      Advance;
      Advance;
    end
    else if (Stack[Depth - 1] = commentBrace) and (Current = '}') then begin
      Pop;
      Advance;
    end
    else if (Stack[Depth - 1] = commentParen) and At('*)') then begin
      Pop;
      Advance;
      Advance;
    end
    else
      Advance;
  end;
end;

procedure TPascalUAScanner.ScanSymbol;
begin
  if At(':=') or At('..') or At('<=') or At('>=') or At('<>') or
     At('><') or At('+=') or At('-=') or At('*=') or At('/=') or
     At('**') or At('<<') or At('>>') or At('(.') or At('.)') then begin
    Advance;
    Advance;
  end
  else
    Advance;
end;

procedure TPascalUAScanner.ScanToken;
var
  Start, StartLine, StartColumn: SizeInt;
  Kind: TPascalUATokenKind;
begin
  Start := FPosition;
  StartLine := FLine;
  StartColumn := FColumn;

  if Current in [' ', #9..#13] then begin
    Kind := puWhitespace;
    ScanWhitespace;
  end
  else if (Current = '{') or At('(*') or At('//') then
    ScanComment(Kind)
  else if Current = '''' then begin
    Kind := puString;
    ScanString;
  end
  else if IsIdentifierStartAt(FPosition) then begin
    Kind := puIdentifier;
    ScanIdentifier;
  end
  else if IsNumberStartAt(FPosition) then begin
    Kind := puNumber;
    ScanNumber;
  end
  else begin
    Kind := puSymbol;
    ScanSymbol;
  end;

  EmitToken(Start, StartLine, StartColumn, Kind);
end;

function TPascalUAScanner.Execute(
  out SourceMap: TPascalUASourceMap): RawByteString;
begin
  ValidateSource;
  ValidateKeywords;
  while FPosition <= Length(FSource) do ScanToken;
  SetLength(FMap, FMapCount);
  SourceMap := FMap;
  if FOutput.Size = 0 then Result := ''
  else
    SetString(Result, PAnsiChar(FOutput.Memory), FOutput.Size);
end;

function TranslatePascalUA(const Source: RawByteString;
  const Keywords: TPascalUAKeywords;
  out SourceMap: TPascalUASourceMap): RawByteString;
var
  Scanner: TPascalUAScanner;
begin
  Scanner := TPascalUAScanner.Create(Source, Keywords);
  try
    Result := Scanner.Execute(SourceMap);
  finally
    Scanner.Free;
  end;
end;

end.
);
  if IsDirective then Kind := puDirective
  else Kind := puComment;

  Depth := 0;
  if Current = '{' then begin
    Push(commentBrace);
    Advance;
  end
  else if At('(*') then begin
    Push(commentParen);
    Advance;
    Advance;
  end
  else if At('//') then begin
    Push(commentLine);
    Advance;
    Advance;
  end
  else
    Fail('internal lexer error: expected comment opener');

  while Depth > 0 do begin
    if FPosition > Length(FSource) then
      Fail('unterminated Pascal comment');

    if Stack[Depth - 1] = commentLine then begin
      if Current in [#10, #13] then Pop
      else Advance;
    end
    else if Current = '{' then begin
      Push(commentBrace);
      Advance;
    end
    else if At('(*') then begin
      Push(commentParen);
      Advance;
      Advance;
    end
    else if At('//') then begin
      Push(commentLine);
      Advance;
      Advance;
    end
    else if (Stack[Depth - 1] = commentBrace) and (Current = '}') then begin
      Pop;
      Advance;
    end
    else if (Stack[Depth - 1] = commentParen) and At('*)') then begin
      Pop;
      Advance;
      Advance;
    end
    else
      Advance;
  end;
end;

procedure TPascalUAScanner.ScanSymbol;
begin
  if At(':=') or At('..') or At('<=') or At('>=') or At('<>') or
     At('><') or At('+=') or At('-=') or At('*=') or At('/=') or
     At('**') or At('<<') or At('>>') or At('(.') or At('.)') then begin
    Advance;
    Advance;
  end
  else
    Advance;
end;

procedure TPascalUAScanner.ScanToken;
var
  Start, StartLine, StartColumn: SizeInt;
  Kind: TPascalUATokenKind;
begin
  Start := FPosition;
  StartLine := FLine;
  StartColumn := FColumn;

  if Current in [' ', #9..#13] then begin
    Kind := puWhitespace;
    ScanWhitespace;
  end
  else if (Current = '{') or At('(*') or At('//') then
    ScanComment(Kind)
  else if Current = '''' then begin
    Kind := puString;
    ScanString;
  end
  else if IsIdentifierStartAt(FPosition) then begin
    Kind := puIdentifier;
    ScanIdentifier;
  end
  else if IsNumberStartAt(FPosition) then begin
    Kind := puNumber;
    ScanNumber;
  end
  else begin
    Kind := puSymbol;
    ScanSymbol;
  end;

  EmitToken(Start, StartLine, StartColumn, Kind);
end;

function TPascalUAScanner.Execute(
  out SourceMap: TPascalUASourceMap): RawByteString;
begin
  ValidateSource;
  ValidateKeywords;
  while FPosition <= Length(FSource) do ScanToken;
  SetLength(FMap, FMapCount);
  SourceMap := FMap;
  if FOutput.Size = 0 then Result := ''
  else
    SetString(Result, PAnsiChar(FOutput.Memory), FOutput.Size);
end;

function TranslatePascalUA(const Source: RawByteString;
  const Keywords: TPascalUAKeywords;
  out SourceMap: TPascalUASourceMap): RawByteString;
var
  Scanner: TPascalUAScanner;
begin
  Scanner := TPascalUAScanner.Create(Source, Keywords);
  try
    Result := Scanner.Execute(SourceMap);
  finally
    Scanner.Free;
  end;
end;

end.
) or At('(*' + '
  if IsDirective then Kind := puDirective
  else Kind := puComment;

  Depth := 0;
  if Current = '{' then begin
    Push(commentBrace);
    Advance;
  end
  else if At('(*') then begin
    Push(commentParen);
    Advance;
    Advance;
  end
  else if At('//') then begin
    Push(commentLine);
    Advance;
    Advance;
  end
  else
    Fail('internal lexer error: expected comment opener');

  while Depth > 0 do begin
    if FPosition > Length(FSource) then
      Fail('unterminated Pascal comment');

    if Stack[Depth - 1] = commentLine then begin
      if Current in [#10, #13] then Pop
      else Advance;
    end
    else if Current = '{' then begin
      Push(commentBrace);
      Advance;
    end
    else if At('(*') then begin
      Push(commentParen);
      Advance;
      Advance;
    end
    else if At('//') then begin
      Push(commentLine);
      Advance;
      Advance;
    end
    else if (Stack[Depth - 1] = commentBrace) and (Current = '}') then begin
      Pop;
      Advance;
    end
    else if (Stack[Depth - 1] = commentParen) and At('*)') then begin
      Pop;
      Advance;
      Advance;
    end
    else
      Advance;
  end;
end;

procedure TPascalUAScanner.ScanSymbol;
begin
  if At(':=') or At('..') or At('<=') or At('>=') or At('<>') or
     At('><') or At('+=') or At('-=') or At('*=') or At('/=') or
     At('**') or At('<<') or At('>>') or At('(.') or At('.)') then begin
    Advance;
    Advance;
  end
  else
    Advance;
end;

procedure TPascalUAScanner.ScanToken;
var
  Start, StartLine, StartColumn: SizeInt;
  Kind: TPascalUATokenKind;
begin
  Start := FPosition;
  StartLine := FLine;
  StartColumn := FColumn;

  if Current in [' ', #9..#13] then begin
    Kind := puWhitespace;
    ScanWhitespace;
  end
  else if (Current = '{') or At('(*') or At('//') then
    ScanComment(Kind)
  else if Current = '''' then begin
    Kind := puString;
    ScanString;
  end
  else if (Current = '&') and IsIdentifierStartAt(FPosition + 1) then begin
    Kind := puIdentifier;
    ScanEscapedIdentifier;
  end
  else if IsIdentifierStartAt(FPosition) then begin
    Kind := puIdentifier;
    ScanIdentifier;
  end
  else if IsNumberStartAt(FPosition) then begin
    Kind := puNumber;
    ScanNumber;
  end
  else begin
    Kind := puSymbol;
    ScanSymbol;
  end;

  EmitToken(Start, StartLine, StartColumn, Kind);
end;

function TPascalUAScanner.Execute(
  out SourceMap: TPascalUASourceMap): RawByteString;
begin
  ValidateSource;
  ValidateKeywords;
  while FPosition <= Length(FSource) do ScanToken;
  SetLength(FMap, FMapCount);
  SourceMap := FMap;
  if FOutput.Size = 0 then Result := ''
  else
    SetString(Result, PAnsiChar(FOutput.Memory), FOutput.Size);
end;

function TranslatePascalUA(const Source: RawByteString;
  const Keywords: TPascalUAKeywords;
  out SourceMap: TPascalUASourceMap): RawByteString;
var
  Scanner: TPascalUAScanner;
begin
  Scanner := TPascalUAScanner.Create(Source, Keywords);
  try
    Result := Scanner.Execute(SourceMap);
  finally
    Scanner.Free;
  end;
end;

function MapPascalUASourceOffsetToOutput(
  const SourceMap: TPascalUASourceMap; SourceOffset: SizeInt;
  out OutputOffset: SizeInt): Boolean;
var
  I, Delta: SizeInt;
  Entry: TPascalUASourceMapEntry;
begin
  Result := False;
  OutputOffset := 0;
  if SourceOffset < 1 then Exit;
  for I := 0 to High(SourceMap) do begin
    Entry := SourceMap[I];
    if (SourceOffset >= Entry.SourceOffset) and
       (SourceOffset < Entry.SourceOffset + Entry.SourceLength) then begin
      Delta := SourceOffset - Entry.SourceOffset;
      if Entry.Changed then OutputOffset := Entry.OutputOffset
      else OutputOffset := Entry.OutputOffset + Delta;
      Exit(True);
    end;
  end;
  if Length(SourceMap) = 0 then begin
    if SourceOffset = 1 then begin
      OutputOffset := 1;
      Exit(True);
    end;
  end
  else begin
    Entry := SourceMap[High(SourceMap)];
    if SourceOffset = Entry.SourceOffset + Entry.SourceLength then begin
      OutputOffset := Entry.OutputOffset + Entry.OutputLength;
      Exit(True);
    end;
  end;
end;

function MapPascalUAOutputOffsetToSource(
  const SourceMap: TPascalUASourceMap; OutputOffset: SizeInt;
  out SourceOffset: SizeInt): Boolean;
var
  I, Delta: SizeInt;
  Entry: TPascalUASourceMapEntry;
begin
  Result := False;
  SourceOffset := 0;
  if OutputOffset < 1 then Exit;
  for I := 0 to High(SourceMap) do begin
    Entry := SourceMap[I];
    if (OutputOffset >= Entry.OutputOffset) and
       (OutputOffset < Entry.OutputOffset + Entry.OutputLength) then begin
      Delta := OutputOffset - Entry.OutputOffset;
      if Entry.Changed then SourceOffset := Entry.SourceOffset
      else SourceOffset := Entry.SourceOffset + Delta;
      Exit(True);
    end;
  end;
  if Length(SourceMap) = 0 then begin
    if OutputOffset = 1 then begin
      SourceOffset := 1;
      Exit(True);
    end;
  end
  else begin
    Entry := SourceMap[High(SourceMap)];
    if OutputOffset = Entry.OutputOffset + Entry.OutputLength then begin
      SourceOffset := Entry.SourceOffset + Entry.SourceLength;
      Exit(True);
    end;
  end;
end;

end.
) or At('(*
  if IsDirective then Kind := puDirective
  else Kind := puComment;

  Depth := 0;
  if Current = '{' then begin
    Push(commentBrace);
    Advance;
  end
  else if At('(*') then begin
    Push(commentParen);
    Advance;
    Advance;
  end
  else if At('//') then begin
    Push(commentLine);
    Advance;
    Advance;
  end
  else
    Fail('internal lexer error: expected comment opener');

  while Depth > 0 do begin
    if FPosition > Length(FSource) then
      Fail('unterminated Pascal comment');

    if Stack[Depth - 1] = commentLine then begin
      if Current in [#10, #13] then Pop
      else Advance;
    end
    else if Current = '{' then begin
      Push(commentBrace);
      Advance;
    end
    else if At('(*') then begin
      Push(commentParen);
      Advance;
      Advance;
    end
    else if At('//') then begin
      Push(commentLine);
      Advance;
      Advance;
    end
    else if (Stack[Depth - 1] = commentBrace) and (Current = '}') then begin
      Pop;
      Advance;
    end
    else if (Stack[Depth - 1] = commentParen) and At('*)') then begin
      Pop;
      Advance;
      Advance;
    end
    else
      Advance;
  end;
end;

procedure TPascalUAScanner.ScanSymbol;
begin
  if At(':=') or At('..') or At('<=') or At('>=') or At('<>') or
     At('><') or At('+=') or At('-=') or At('*=') or At('/=') or
     At('**') or At('<<') or At('>>') or At('(.') or At('.)') then begin
    Advance;
    Advance;
  end
  else
    Advance;
end;

procedure TPascalUAScanner.ScanToken;
var
  Start, StartLine, StartColumn: SizeInt;
  Kind: TPascalUATokenKind;
begin
  Start := FPosition;
  StartLine := FLine;
  StartColumn := FColumn;

  if Current in [' ', #9..#13] then begin
    Kind := puWhitespace;
    ScanWhitespace;
  end
  else if (Current = '{') or At('(*') or At('//') then
    ScanComment(Kind)
  else if Current = '''' then begin
    Kind := puString;
    ScanString;
  end
  else if IsIdentifierStartAt(FPosition) then begin
    Kind := puIdentifier;
    ScanIdentifier;
  end
  else if IsNumberStartAt(FPosition) then begin
    Kind := puNumber;
    ScanNumber;
  end
  else begin
    Kind := puSymbol;
    ScanSymbol;
  end;

  EmitToken(Start, StartLine, StartColumn, Kind);
end;

function TPascalUAScanner.Execute(
  out SourceMap: TPascalUASourceMap): RawByteString;
begin
  ValidateSource;
  ValidateKeywords;
  while FPosition <= Length(FSource) do ScanToken;
  SetLength(FMap, FMapCount);
  SourceMap := FMap;
  if FOutput.Size = 0 then Result := ''
  else
    SetString(Result, PAnsiChar(FOutput.Memory), FOutput.Size);
end;

function TranslatePascalUA(const Source: RawByteString;
  const Keywords: TPascalUAKeywords;
  out SourceMap: TPascalUASourceMap): RawByteString;
var
  Scanner: TPascalUAScanner;
begin
  Scanner := TPascalUAScanner.Create(Source, Keywords);
  try
    Result := Scanner.Execute(SourceMap);
  finally
    Scanner.Free;
  end;
end;

end.
);
  if IsDirective then Kind := puDirective
  else Kind := puComment;

  Depth := 0;
  if Current = '{' then begin
    Push(commentBrace);
    Advance;
  end
  else if At('(*') then begin
    Push(commentParen);
    Advance;
    Advance;
  end
  else if At('//') then begin
    Push(commentLine);
    Advance;
    Advance;
  end
  else
    Fail('internal lexer error: expected comment opener');

  while Depth > 0 do begin
    if FPosition > Length(FSource) then
      Fail('unterminated Pascal comment');

    if Stack[Depth - 1] = commentLine then begin
      if Current in [#10, #13] then Pop
      else Advance;
    end
    else if Current = '{' then begin
      Push(commentBrace);
      Advance;
    end
    else if At('(*') then begin
      Push(commentParen);
      Advance;
      Advance;
    end
    else if At('//') then begin
      Push(commentLine);
      Advance;
      Advance;
    end
    else if (Stack[Depth - 1] = commentBrace) and (Current = '}') then begin
      Pop;
      Advance;
    end
    else if (Stack[Depth - 1] = commentParen) and At('*)') then begin
      Pop;
      Advance;
      Advance;
    end
    else
      Advance;
  end;
end;

procedure TPascalUAScanner.ScanSymbol;
begin
  if At(':=') or At('..') or At('<=') or At('>=') or At('<>') or
     At('><') or At('+=') or At('-=') or At('*=') or At('/=') or
     At('**') or At('<<') or At('>>') or At('(.') or At('.)') then begin
    Advance;
    Advance;
  end
  else
    Advance;
end;

procedure TPascalUAScanner.ScanToken;
var
  Start, StartLine, StartColumn: SizeInt;
  Kind: TPascalUATokenKind;
begin
  Start := FPosition;
  StartLine := FLine;
  StartColumn := FColumn;

  if Current in [' ', #9..#13] then begin
    Kind := puWhitespace;
    ScanWhitespace;
  end
  else if (Current = '{') or At('(*') or At('//') then
    ScanComment(Kind)
  else if Current = '''' then begin
    Kind := puString;
    ScanString;
  end
  else if IsIdentifierStartAt(FPosition) then begin
    Kind := puIdentifier;
    ScanIdentifier;
  end
  else if IsNumberStartAt(FPosition) then begin
    Kind := puNumber;
    ScanNumber;
  end
  else begin
    Kind := puSymbol;
    ScanSymbol;
  end;

  EmitToken(Start, StartLine, StartColumn, Kind);
end;

function TPascalUAScanner.Execute(
  out SourceMap: TPascalUASourceMap): RawByteString;
begin
  ValidateSource;
  ValidateKeywords;
  while FPosition <= Length(FSource) do ScanToken;
  SetLength(FMap, FMapCount);
  SourceMap := FMap;
  if FOutput.Size = 0 then Result := ''
  else
    SetString(Result, PAnsiChar(FOutput.Memory), FOutput.Size);
end;

function TranslatePascalUA(const Source: RawByteString;
  const Keywords: TPascalUAKeywords;
  out SourceMap: TPascalUASourceMap): RawByteString;
var
  Scanner: TPascalUAScanner;
begin
  Scanner := TPascalUAScanner.Create(Source, Keywords);
  try
    Result := Scanner.Execute(SourceMap);
  finally
    Scanner.Free;
  end;
end;

end.
);
  if IsDirective then Kind := puDirective
  else Kind := puComment;

  Depth := 0;
  if Current = '{' then begin
    Push(commentBrace);
    Advance;
  end
  else if At('(*') then begin
    Push(commentParen);
    Advance;
    Advance;
  end
  else if At('//') then begin
    Push(commentLine);
    Advance;
    Advance;
  end
  else
    Fail('internal lexer error: expected comment opener');

  while Depth > 0 do begin
    if FPosition > Length(FSource) then
      Fail('unterminated Pascal comment');

    if Stack[Depth - 1] = commentLine then begin
      if Current in [#10, #13] then Pop
      else Advance;
    end
    else if Current = '{' then begin
      Push(commentBrace);
      Advance;
    end
    else if At('(*') then begin
      Push(commentParen);
      Advance;
      Advance;
    end
    else if At('//') then begin
      Push(commentLine);
      Advance;
      Advance;
    end
    else if (Stack[Depth - 1] = commentBrace) and (Current = '}') then begin
      Pop;
      Advance;
    end
    else if (Stack[Depth - 1] = commentParen) and At('*)') then begin
      Pop;
      Advance;
      Advance;
    end
    else
      Advance;
  end;
end;

procedure TPascalUAScanner.ScanSymbol;
begin
  if At(':=') or At('..') or At('<=') or At('>=') or At('<>') or
     At('><') or At('+=') or At('-=') or At('*=') or At('/=') or
     At('**') or At('<<') or At('>>') or At('(.') or At('.)') then begin
    Advance;
    Advance;
  end
  else
    Advance;
end;

procedure TPascalUAScanner.ScanToken;
var
  Start, StartLine, StartColumn: SizeInt;
  Kind: TPascalUATokenKind;
begin
  Start := FPosition;
  StartLine := FLine;
  StartColumn := FColumn;

  if Current in [' ', #9..#13] then begin
    Kind := puWhitespace;
    ScanWhitespace;
  end
  else if (Current = '{') or At('(*') or At('//') then
    ScanComment(Kind)
  else if Current = '''' then begin
    Kind := puString;
    ScanString;
  end
  else if (Current = '&') and IsIdentifierStartAt(FPosition + 1) then begin
    Kind := puIdentifier;
    ScanEscapedIdentifier;
  end
  else if IsIdentifierStartAt(FPosition) then begin
    Kind := puIdentifier;
    ScanIdentifier;
  end
  else if IsNumberStartAt(FPosition) then begin
    Kind := puNumber;
    ScanNumber;
  end
  else begin
    Kind := puSymbol;
    ScanSymbol;
  end;

  EmitToken(Start, StartLine, StartColumn, Kind);
end;

function TPascalUAScanner.Execute(
  out SourceMap: TPascalUASourceMap): RawByteString;
begin
  ValidateSource;
  ValidateKeywords;
  while FPosition <= Length(FSource) do ScanToken;
  SetLength(FMap, FMapCount);
  SourceMap := FMap;
  if FOutput.Size = 0 then Result := ''
  else
    SetString(Result, PAnsiChar(FOutput.Memory), FOutput.Size);
end;

function TranslatePascalUA(const Source: RawByteString;
  const Keywords: TPascalUAKeywords;
  out SourceMap: TPascalUASourceMap): RawByteString;
var
  Scanner: TPascalUAScanner;
begin
  Scanner := TPascalUAScanner.Create(Source, Keywords);
  try
    Result := Scanner.Execute(SourceMap);
  finally
    Scanner.Free;
  end;
end;

function MapPascalUASourceOffsetToOutput(
  const SourceMap: TPascalUASourceMap; SourceOffset: SizeInt;
  out OutputOffset: SizeInt): Boolean;
var
  I, Delta: SizeInt;
  Entry: TPascalUASourceMapEntry;
begin
  Result := False;
  OutputOffset := 0;
  if SourceOffset < 1 then Exit;
  for I := 0 to High(SourceMap) do begin
    Entry := SourceMap[I];
    if (SourceOffset >= Entry.SourceOffset) and
       (SourceOffset < Entry.SourceOffset + Entry.SourceLength) then begin
      Delta := SourceOffset - Entry.SourceOffset;
      if Entry.Changed then OutputOffset := Entry.OutputOffset
      else OutputOffset := Entry.OutputOffset + Delta;
      Exit(True);
    end;
  end;
  if Length(SourceMap) = 0 then begin
    if SourceOffset = 1 then begin
      OutputOffset := 1;
      Exit(True);
    end;
  end
  else begin
    Entry := SourceMap[High(SourceMap)];
    if SourceOffset = Entry.SourceOffset + Entry.SourceLength then begin
      OutputOffset := Entry.OutputOffset + Entry.OutputLength;
      Exit(True);
    end;
  end;
end;

function MapPascalUAOutputOffsetToSource(
  const SourceMap: TPascalUASourceMap; OutputOffset: SizeInt;
  out SourceOffset: SizeInt): Boolean;
var
  I, Delta: SizeInt;
  Entry: TPascalUASourceMapEntry;
begin
  Result := False;
  SourceOffset := 0;
  if OutputOffset < 1 then Exit;
  for I := 0 to High(SourceMap) do begin
    Entry := SourceMap[I];
    if (OutputOffset >= Entry.OutputOffset) and
       (OutputOffset < Entry.OutputOffset + Entry.OutputLength) then begin
      Delta := OutputOffset - Entry.OutputOffset;
      if Entry.Changed then SourceOffset := Entry.SourceOffset
      else SourceOffset := Entry.SourceOffset + Delta;
      Exit(True);
    end;
  end;
  if Length(SourceMap) = 0 then begin
    if OutputOffset = 1 then begin
      SourceOffset := 1;
      Exit(True);
    end;
  end
  else begin
    Entry := SourceMap[High(SourceMap)];
    if OutputOffset = Entry.OutputOffset + Entry.OutputLength then begin
      SourceOffset := Entry.SourceOffset + Entry.SourceLength;
      Exit(True);
    end;
  end;
end;

end.
) or At('(*
  if IsDirective then Kind := puDirective
  else Kind := puComment;

  Depth := 0;
  if Current = '{' then begin
    Push(commentBrace);
    Advance;
  end
  else if At('(*') then begin
    Push(commentParen);
    Advance;
    Advance;
  end
  else if At('//') then begin
    Push(commentLine);
    Advance;
    Advance;
  end
  else
    Fail('internal lexer error: expected comment opener');

  while Depth > 0 do begin
    if FPosition > Length(FSource) then
      Fail('unterminated Pascal comment');

    if Stack[Depth - 1] = commentLine then begin
      if Current in [#10, #13] then Pop
      else Advance;
    end
    else if Current = '{' then begin
      Push(commentBrace);
      Advance;
    end
    else if At('(*') then begin
      Push(commentParen);
      Advance;
      Advance;
    end
    else if At('//') then begin
      Push(commentLine);
      Advance;
      Advance;
    end
    else if (Stack[Depth - 1] = commentBrace) and (Current = '}') then begin
      Pop;
      Advance;
    end
    else if (Stack[Depth - 1] = commentParen) and At('*)') then begin
      Pop;
      Advance;
      Advance;
    end
    else
      Advance;
  end;
end;

procedure TPascalUAScanner.ScanSymbol;
begin
  if At(':=') or At('..') or At('<=') or At('>=') or At('<>') or
     At('><') or At('+=') or At('-=') or At('*=') or At('/=') or
     At('**') or At('<<') or At('>>') or At('(.') or At('.)') then begin
    Advance;
    Advance;
  end
  else
    Advance;
end;

procedure TPascalUAScanner.ScanToken;
var
  Start, StartLine, StartColumn: SizeInt;
  Kind: TPascalUATokenKind;
begin
  Start := FPosition;
  StartLine := FLine;
  StartColumn := FColumn;

  if Current in [' ', #9..#13] then begin
    Kind := puWhitespace;
    ScanWhitespace;
  end
  else if (Current = '{') or At('(*') or At('//') then
    ScanComment(Kind)
  else if Current = '''' then begin
    Kind := puString;
    ScanString;
  end
  else if IsIdentifierStartAt(FPosition) then begin
    Kind := puIdentifier;
    ScanIdentifier;
  end
  else if IsNumberStartAt(FPosition) then begin
    Kind := puNumber;
    ScanNumber;
  end
  else begin
    Kind := puSymbol;
    ScanSymbol;
  end;

  EmitToken(Start, StartLine, StartColumn, Kind);
end;

function TPascalUAScanner.Execute(
  out SourceMap: TPascalUASourceMap): RawByteString;
begin
  ValidateSource;
  ValidateKeywords;
  while FPosition <= Length(FSource) do ScanToken;
  SetLength(FMap, FMapCount);
  SourceMap := FMap;
  if FOutput.Size = 0 then Result := ''
  else
    SetString(Result, PAnsiChar(FOutput.Memory), FOutput.Size);
end;

function TranslatePascalUA(const Source: RawByteString;
  const Keywords: TPascalUAKeywords;
  out SourceMap: TPascalUASourceMap): RawByteString;
var
  Scanner: TPascalUAScanner;
begin
  Scanner := TPascalUAScanner.Create(Source, Keywords);
  try
    Result := Scanner.Execute(SourceMap);
  finally
    Scanner.Free;
  end;
end;

end.
);
  if IsDirective then Kind := puDirective
  else Kind := puComment;

  Depth := 0;
  if Current = '{' then begin
    Push(commentBrace);
    Advance;
  end
  else if At('(*') then begin
    Push(commentParen);
    Advance;
    Advance;
  end
  else if At('//') then begin
    Push(commentLine);
    Advance;
    Advance;
  end
  else
    Fail('internal lexer error: expected comment opener');

  while Depth > 0 do begin
    if FPosition > Length(FSource) then
      Fail('unterminated Pascal comment');

    if Stack[Depth - 1] = commentLine then begin
      if Current in [#10, #13] then Pop
      else Advance;
    end
    else if Current = '{' then begin
      Push(commentBrace);
      Advance;
    end
    else if At('(*') then begin
      Push(commentParen);
      Advance;
      Advance;
    end
    else if At('//') then begin
      Push(commentLine);
      Advance;
      Advance;
    end
    else if (Stack[Depth - 1] = commentBrace) and (Current = '}') then begin
      Pop;
      Advance;
    end
    else if (Stack[Depth - 1] = commentParen) and At('*)') then begin
      Pop;
      Advance;
      Advance;
    end
    else
      Advance;
  end;
end;

procedure TPascalUAScanner.ScanSymbol;
begin
  if At(':=') or At('..') or At('<=') or At('>=') or At('<>') or
     At('><') or At('+=') or At('-=') or At('*=') or At('/=') or
     At('**') or At('<<') or At('>>') or At('(.') or At('.)') then begin
    Advance;
    Advance;
  end
  else
    Advance;
end;

procedure TPascalUAScanner.ScanToken;
var
  Start, StartLine, StartColumn: SizeInt;
  Kind: TPascalUATokenKind;
begin
  Start := FPosition;
  StartLine := FLine;
  StartColumn := FColumn;

  if Current in [' ', #9..#13] then begin
    Kind := puWhitespace;
    ScanWhitespace;
  end
  else if (Current = '{') or At('(*') or At('//') then
    ScanComment(Kind)
  else if Current = '''' then begin
    Kind := puString;
    ScanString;
  end
  else if IsIdentifierStartAt(FPosition) then begin
    Kind := puIdentifier;
    ScanIdentifier;
  end
  else if IsNumberStartAt(FPosition) then begin
    Kind := puNumber;
    ScanNumber;
  end
  else begin
    Kind := puSymbol;
    ScanSymbol;
  end;

  EmitToken(Start, StartLine, StartColumn, Kind);
end;

function TPascalUAScanner.Execute(
  out SourceMap: TPascalUASourceMap): RawByteString;
begin
  ValidateSource;
  ValidateKeywords;
  while FPosition <= Length(FSource) do ScanToken;
  SetLength(FMap, FMapCount);
  SourceMap := FMap;
  if FOutput.Size = 0 then Result := ''
  else
    SetString(Result, PAnsiChar(FOutput.Memory), FOutput.Size);
end;

function TranslatePascalUA(const Source: RawByteString;
  const Keywords: TPascalUAKeywords;
  out SourceMap: TPascalUASourceMap): RawByteString;
var
  Scanner: TPascalUAScanner;
begin
  Scanner := TPascalUAScanner.Create(Source, Keywords);
  try
    Result := Scanner.Execute(SourceMap);
  finally
    Scanner.Free;
  end;
end;

end.
