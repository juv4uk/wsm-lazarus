{ SPDX-License-Identifier: LicenseRef-VOLNOSTI
  Mechanical census of the pinned Core1 physical source.

  The complete source mixes D1-D10 symbols with opaque D12 data leaves.
  We bind ONLY the top-level D4:0011 definition heads; wider leaves remain
  exact structural payloads and are never promoted to numeric semantics.
}
program testcore1definitioncensus;
{$mode objfpc}{$H+}{$codepage utf8}
uses SysUtils, Classes, wsm.t5m, wsm.d2source, wsm.bind, wsm.domain;

const
  ExpectedDefinitions = 129;
  ExpectedOpaqueD12 = 11;
  ExpectedLeaves = 20143;
  MaxReportBytes = 1024 * 1024;

type
  TPendingNode = record
    Node: TD2Node;
    RootIndex: SizeInt;
  end;
  TPendingNodes = array of TPendingNode;

procedure Need(OK: Boolean; const Why: RawByteString);
begin
  if not OK then raise Exception.Create(String(Why));
end;

function ReadPhysical(const FileName: String): RawByteString;
var
  Stream: TFileStream;
begin
  Result := '';
  Stream := TFileStream.Create(FileName, fmOpenRead or fmShareDenyWrite);
  try
    if (Stream.Size <= 0) or (Stream.Size > MAX_T5M_FILE_BYTES) then
      raise Exception.Create('Core1 physical source is empty or oversized');
    SetLength(Result, SizeInt(Stream.Size));
    Stream.ReadBuffer(Result[1], Length(Result));
  finally
    Stream.Free;
  end;
end;

procedure RunCensus(const FileName: String);
var
  Physical: RawByteString;
  Words: TExactWords;
  Document: TD2Document;
  Tables: TDomainSet;
  DefineKey: TDomainKey;
  DefineRow: TDomainRow;
  DefineBits: RawByteString;
  Root, Head, Node: TD2Node;
  Stack: TPendingNodes;
  Pending: TPendingNode;
  StackCount, StackCapacity: SizeInt;
  RootIndex, I, J, Definitions, Leaves, OpaqueWide, OpaqueD12: SizeInt;
  Report: TMemoryStream;
  OutputStream: THandleStream;

  procedure AddLine(const Value: RawByteString);
  var S: RawByteString;
  begin
    S := Value + #10;
    if (Length(S) > MaxReportBytes) or
       (Report.Size > MaxReportBytes - Length(S)) then
      raise Exception.Create('Core1 census report exceeds one MiB');
    Report.WriteBuffer(S[1], Length(S));
  end;

  procedure Push(NextNode: TD2Node; NextRoot: SizeInt);
  begin
    if NextNode = nil then
      raise Exception.Create('Core1 census encountered a nil D2 node');
    if StackCount >= MaxD2Words then
      raise Exception.Create('Core1 census exceeds the D2 node budget');
    if StackCount = StackCapacity then begin
      if StackCapacity = 0 then StackCapacity := 32
      else StackCapacity := StackCapacity * 2;
      if StackCapacity > MaxD2Words then StackCapacity := MaxD2Words;
      SetLength(Stack, StackCapacity);
    end;
    Stack[StackCount].Node := NextNode;
    Stack[StackCount].RootIndex := NextRoot;
    Inc(StackCount);
  end;

begin
  Physical := ReadPhysical(FileName);
  DecodeT5M(Physical, Words);
  Need(EncodeT5M(Words) = Physical,
    'pinned Core1 T5M is not byte-canonical');

  { Wide D2 is only a structural reader. It does not assign laws to W12. }
  Document := ParseD2WordsWide(Words);
  Report := TMemoryStream.Create;
  try
    LoadPinnedDomains('external/sens', Tables);
    DefineKey := BindUkrainianInDomain(Tables, 'визначити', 4);
    DefineBits := KeyBits(DefineKey);
    Need(DefineBits = '0011',
      'pinned D4 definition key is not exact D4:0011');
    Need(DomainRowByKey(Tables[4], DefineKey, DefineRow),
      'pinned D4 definition row is absent');
    Need(DefineRow.Ukrainian = 'визначити',
      'pinned D4:0011 Ukrainian projection changed');

    Definitions := 0;
    for I := 0 to High(Document.Roots) do begin
      Root := Document.Roots[I];
      if (Root = nil) or (Root.Kind <> dkList) or
         (Length(Root.Children) < 3) then
        raise Exception.CreateFmt(
          'Core1 root %d is not a three-part definition form', [I]);
      Head := Root.Children[0];
      if (Head = nil) or (Head.Kind <> dkIdentity) or
         (Head.Width <> DefineKey.Width) or
         (Head.Bits <> DefineBits) then
        raise Exception.CreateFmt(
          'Core1 root %d does not have exact pinned D4:0011 head', [I]);
      Inc(Definitions);
    end;

    StackCount := 0;
    StackCapacity := 0;
    SetLength(Stack, 0);
    for I := High(Document.Roots) downto 0 do
      Push(Document.Roots[I], I);

    Leaves := 0;
    OpaqueWide := 0;
    while StackCount > 0 do begin
      Dec(StackCount);
      Pending := Stack[StackCount];
      Stack[StackCount].Node := nil;
      Node := Pending.Node;
      case Node.Kind of
        dkList, dkPair: begin
          if (Node.Kind = dkPair) and (Length(Node.Children) <> 2) then
            raise Exception.Create('malformed derived D2 pair in Core1');
          for J := High(Node.Children) downto 0 do
            Push(Node.Children[J], Pending.RootIndex);
        end;
        dkIdentity, dkEmpty: begin
          if Length(Node.Children) <> 0 then
            raise Exception.Create('Core1 atom unexpectedly has children');
          if (Node.Width <> Length(Node.Bits)) or
             (Node.Width < 1) or (Node.Width > MaxWideD2WordBits) then
            raise Exception.Create('Core1 atom has an invalid exact width');
          if (Node.Kind = dkEmpty) <> (Node.Bits = '000') then
            raise Exception.Create('Core1 D3:000 identity is inconsistent');
          if Node.Width = 2 then
            raise Exception.Create('D2 control word leaked as an atom');
          Inc(Leaves);
          if Node.Width > 10 then begin
            Inc(OpaqueWide);
            if Node.Width <> 12 then
              raise Exception.CreateFmt(
                'unexpected opaque Core1 word width W%d at word %d',
                [Node.Width, Node.WordIndex]);
            AddLine('CORE1-CENSUS-OPAQUE root=' + IntToStr(Pending.RootIndex) +
              ' word=' + IntToStr(Node.WordIndex) +
              ' width=12 bits=' + Node.Bits +
              ' binding=NONE semantics=NOT-CLAIMED');
          end;
        end;
        else
          raise Exception.Create('unknown Core1 D2 node kind');
      end;
    end;

    Need(Definitions = ExpectedDefinitions,
      'Core1 definition count differs from the pinned census contract');
    Need(Length(Document.Roots) = ExpectedDefinitions,
      'Core1 top-level root count differs from the pinned census contract');
    Need(OpaqueWide = ExpectedOpaqueD12,
      'Core1 opaque wide-word count differs from the pinned source');
    Need(Leaves = ExpectedLeaves,
      'Core1 exact D2 leaf count differs from the pinned source');

    AddLine('CORE1-CENSUS-PASS definitions=' + IntToStr(Definitions) +
      ' roots=' + IntToStr(Length(Document.Roots)) +
      ' head=D4:0011 opaque-D12=' + IntToStr(OpaqueWide) +
      ' leaves=' + IntToStr(Leaves) +
      ' D12-binding=NONE D12-semantics=NOT-CLAIMED');
    OutputStream := THandleStream.Create(TextRec(Output).Handle);
    try
      Report.Position := 0;
      OutputStream.CopyFrom(Report, Report.Size);
    finally
      OutputStream.Free;
    end;
  finally
    Report.Free;
    Document.Free;
    SetLength(Stack, 0);
  end;
end;

begin
  if ParamCount <> 1 then begin
    WriteLn(StdErr, 'Використання: testcore1definitioncensus core1.sens');
    Halt(64);
  end;
  try
    RunCensus(ParamStr(1));
  except
    on E: Exception do begin
      WriteLn(StdErr, 'CORE1-CENSUS-FAIL: ', E.Message);
      ExitCode := 1;
    end;
  end;
end.
