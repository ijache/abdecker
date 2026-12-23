{ SPDX-License-Identifier: MIT
  Copyright (c) 2026 Ingo Jache }

unit abdecker.pdfa;

{ abdecker - lift a PDF to PDF/A-3b for Embed (internal).
  Not part of the public API: use the unit abdecker.

  Lifting is not converting: no stream is decoded and written anew; fonts,
  images and page content stay as they are. What can be put right in the
  dictionaries goes into the incremental update of Embed:
    - an output intent (sRGB, or the profile of an existing output intent)
    - document ID and XMP with the PDF/A identification (abdecker.embed)
    - annotations: print flag, appearance dictionary with N only;
      annotations hidden on screen or in print get an empty rectangle
    - actions PDF/A does not allow (JavaScript, Launch ...) and additional
      actions (AA) are removed
    - font descriptors: CIDSet and CharSet removed (optional, and an
      incomplete one is an error); Type 2 CIDFonts: CIDToGIDMap made explicit
    - images: Interpolate, Alternates, OPI; form XObjects: OPI, PS, Ref; a
      form XObject without resources gets those it inherits
    - ExtGState: HTP removed, identity transfer functions
    - embedded files: F/UF, AFRelationship, MIME type, /AF of the catalog
    - optional content configurations: Name, AS, Order
    - catalog: NeedsRendering, Requirements, Perms; name dictionary:
      JavaScript, AlternatePresentations; AcroForm: NeedAppearances, the
      XFA of a static form
  What would need content, an image or a font program to change is refused,
  each with its own code (PDFA-...). For that the content streams are read
  (fonts used, device colours, operators); the font programs are not, the
  tests check the results with veraPDF. }

{$IFDEF FPC}
  {$MODE DELPHI}
  {$H+}
{$ENDIF}
{$R+}  // range checks: a wrong index raises instead of reading foreign memory
{$Q-}  // the hash of DocumentID overflows on purpose

interface

uses
{$IFDEF FPC}
  SysUtils,
{$ELSE}
  System.SysUtils,
{$ENDIF}
  abdecker, abdecker.pdf;

type
  { Changes to one dictionary (or stream dictionary) or array of the original }
  TPdfAEdit = record
    Val: Integer;                    // pool index
    Drop: TStringArray;              // keys left out
    SetKeys, SetVals: TStringArray;  // keys added or replaced, serialized values
    DropItems: TIntArray;            // array: indices left out
    Append: string;                  // array: serialized items added at the end
  end;

  { What Embed has to write to lift the PDF }
  TPdfALift = record
    Edits: array of TPdfAEdit;
    EditIdx: TIntArray;      // pool index -> index in Edits + 1 (0: none)
    Rewrite: TIntArray;      // objects to write anew (numbers), the catalog excluded
    RewriteGen: TIntArray;   // their generation numbers
    AddAF: TStringArray;     // file specifications for /AF of the catalog ('n g R')
    Intents: string;         // items of /OutputIntents; '' = keep the original
    NewProfile: Boolean;     // Intents refers to a new sRGB profile (IntentsText)
    NeedID: Boolean;         // the trailer gets a new /ID
    function EditOf(v: Integer): Integer;  // index in Edits, -1 if none
    function Dropped(v: Integer; const Key: string): Boolean;
    { serialized like TPdf.ValueText, with the edits; a stream gives its
      dictionary with the actual /Length }
    function ValueText(var Pdf: TPdf; v: Integer; Depth: Integer = 0): string;
    { the new version of object Num ('n g obj' ... 'endobj' left out) }
    function ObjectBody(var Pdf: TPdf; Num: Integer): TBytes;
    { /OutputIntents value; ProfileRef: the new profile if NewProfile }
    function IntentsText(const ProfileRef: string): string;
  end;

{ Checks whether the PDF can be lifted to PDF/A-3b and collects the changes.
  False: refused, the reasons are errors PDFA-... in Msgs (and a hint
  PDFA-HOWTO); warnings tell what was removed. }
function PrepareLift(var Pdf: TPdf; CatNum: Integer; out Lift: TPdfALift; var Msgs: TAbMessages): Boolean;

{ The sRGB profile of the output intent (ICC v2, 736 bytes) }
function SRGBProfile: TBytes;

{ A file identifier for the trailer, '[<...> <...>]', derived from Data }
function DocumentID(const Data: TBytes): string;

implementation

uses
  abdecker.util;

const
  { sRGB-v2-magic.icc from Compact-ICC-Profiles by Clinton Ingram
    (https://github.com/saucecontrol/Compact-ICC-Profiles), CC0 }
  SRGBProfileData: array[0..735] of Byte = (
    $00, $00, $02, $E0, $6C, $63, $6D, $73, $02, $10, $00, $00, $6D, $6E, $74, $72, $52, $47, $42, $20,
    $58, $59, $5A, $20, $07, $E2, $00, $03, $00, $14, $00, $09, $00, $0E, $00, $1D, $61, $63, $73, $70,
    $4D, $53, $46, $54, $00, $00, $00, $00, $73, $61, $77, $73, $63, $74, $72, $6C, $00, $00, $00, $00,
    $00, $00, $00, $00, $00, $00, $00, $00, $00, $00, $F6, $D6, $00, $01, $00, $00, $00, $00, $D3, $2D,
    $68, $61, $6E, $64, $93, $B2, $34, $A9, $0E, $B0, $22, $8A, $98, $FD, $9A, $AF, $A3, $67, $89, $9B,
    $00, $00, $00, $00, $00, $00, $00, $00, $00, $00, $00, $00, $00, $00, $00, $00, $00, $00, $00, $00,
    $00, $00, $00, $00, $00, $00, $00, $00, $00, $00, $00, $09, $64, $65, $73, $63, $00, $00, $00, $F0,
    $00, $00, $00, $5F, $63, $70, $72, $74, $00, $00, $01, $0C, $00, $00, $00, $0C, $77, $74, $70, $74,
    $00, $00, $01, $18, $00, $00, $00, $14, $72, $58, $59, $5A, $00, $00, $01, $2C, $00, $00, $00, $14,
    $67, $58, $59, $5A, $00, $00, $01, $40, $00, $00, $00, $14, $62, $58, $59, $5A, $00, $00, $01, $54,
    $00, $00, $00, $14, $72, $54, $52, $43, $00, $00, $01, $68, $00, $00, $01, $78, $67, $54, $52, $43,
    $00, $00, $01, $68, $00, $00, $01, $78, $62, $54, $52, $43, $00, $00, $01, $68, $00, $00, $01, $78,
    $64, $65, $73, $63, $00, $00, $00, $00, $00, $00, $00, $05, $73, $52, $47, $42, $00, $00, $00, $00,
    $00, $00, $00, $00, $00, $00, $00, $00, $74, $65, $78, $74, $00, $00, $00, $00, $43, $43, $30, $00,
    $58, $59, $5A, $20, $00, $00, $00, $00, $00, $00, $F3, $54, $00, $01, $00, $00, $00, $01, $16, $C9,
    $58, $59, $5A, $20, $00, $00, $00, $00, $00, $00, $6F, $A0, $00, $00, $38, $F2, $00, $00, $03, $8F,
    $58, $59, $5A, $20, $00, $00, $00, $00, $00, $00, $62, $96, $00, $00, $B7, $89, $00, $00, $18, $DA,
    $58, $59, $5A, $20, $00, $00, $00, $00, $00, $00, $24, $A0, $00, $00, $0F, $85, $00, $00, $B6, $C4,
    $63, $75, $72, $76, $00, $00, $00, $00, $00, $00, $00, $B6, $00, $00, $00, $1C, $00, $38, $00, $54,
    $00, $70, $00, $8C, $00, $A8, $00, $C4, $00, $E1, $01, $00, $01, $22, $01, $46, $01, $6D, $01, $95,
    $01, $C1, $01, $F0, $02, $20, $02, $55, $02, $8B, $02, $C4, $03, $01, $03, $3F, $03, $82, $03, $C6,
    $04, $0E, $04, $59, $04, $A7, $04, $F9, $05, $4C, $05, $A4, $05, $FE, $06, $5C, $06, $BE, $07, $21,
    $07, $8A, $07, $F4, $08, $63, $08, $D5, $09, $49, $09, $C3, $0A, $3F, $0A, $BF, $0B, $42, $0B, $C9,
    $0C, $54, $0C, $E1, $0D, $74, $0E, $09, $0E, $A2, $0F, $40, $0F, $E0, $10, $85, $11, $2D, $11, $DA,
    $12, $8A, $13, $3E, $13, $F6, $14, $B2, $15, $71, $16, $36, $16, $FD, $17, $CA, $18, $99, $19, $6E,
    $1A, $46, $1B, $22, $1C, $03, $1C, $E7, $1D, $D0, $1E, $BD, $1F, $AE, $20, $A4, $21, $9E, $22, $9C,
    $23, $9F, $24, $A5, $25, $B1, $26, $C0, $27, $D5, $28, $ED, $2A, $0A, $2B, $2B, $2C, $51, $2D, $7C,
    $2E, $AA, $2F, $DE, $31, $16, $32, $52, $33, $94, $34, $D9, $36, $24, $37, $73, $38, $C6, $3A, $20,
    $3B, $7C, $3C, $DF, $3E, $45, $3F, $B0, $41, $21, $42, $96, $44, $10, $45, $8F, $47, $12, $48, $9B,
    $4A, $28, $4B, $BB, $4D, $51, $4E, $EE, $50, $8F, $52, $35, $53, $E0, $55, $90, $57, $45, $59, $00,
    $5A, $BE, $5C, $84, $5E, $4C, $60, $1B, $61, $EF, $63, $C7, $65, $A6, $67, $89, $69, $71, $6B, $5F,
    $6D, $51, $6F, $4A, $71, $46, $73, $4A, $75, $51, $77, $5E, $79, $71, $7B, $88, $7D, $A6, $7F, $C8,
    $81, $F0, $84, $1E, $86, $50, $88, $89, $8A, $C5, $8D, $09, $8F, $51, $91, $9F, $93, $F3, $96, $4B,
    $98, $AB, $9B, $0E, $9D, $78, $9F, $E7, $A2, $5B, $A4, $D6, $A7, $56, $A9, $DB, $AC, $67, $AE, $F7,
    $B1, $8F, $B4, $2A, $B6, $CC, $B9, $74, $BC, $21, $BE, $D5, $C1, $8D, $C4, $4C, $C7, $10, $C9, $DA,
    $CC, $AB, $CF, $7F, $D2, $5C, $D5, $3D, $D8, $24, $DB, $12, $DE, $04, $E0, $FE, $E3, $FC, $E7, $01,
    $EA, $0C, $ED, $1C, $F0, $34, $F3, $50, $F6, $73, $F9, $9B, $FC, $CA, $FF, $FF);

  SRGBName = 'sRGB IEC61966-2.1';

  { Annotation types PDF/A-3 allows (ISO 19005-3, 6.3.1) }
  AnnotTypes = ' Text Link FreeText Line Square Circle Polygon PolyLine Highlight Underline Squiggly ' +
    'StrikeOut Stamp Caret Ink Popup FileAttachment Widget PrinterMark TrapNet Watermark Redact ';

  { Operators of ISO 32000-1, Annex A }
  ContentOps = ' b B b* B* BDC BI BMC BT BX c cm CS cs d d0 d1 Do DP EI EMC ET EX f F f* G g gs h i ID ' +
    'j J K k l m M MP n q Q re RG rg ri s S SC sc SCN scn sh T* Tc Td TD Tf Tj TJ TL Tm Tr Ts Tw Tz v w ' +
    'W W* y '' " ';

  { Annotation flags that hide an annotation on screen or in print:
    Invisible, Hidden, NoView, ToggleNoView }
  HidingFlags = 1 or 2 or 32 or 256;
  PrintFlag = 4;

  MaxQNesting = 28;      // ISO 19005-3, 6.1.13
  MaxScanDepth = 12;     // form XObjects, patterns and Type 3 glyphs inside each other

  HowToText = 'Create the PDF as PDF/A in the program it comes from (in Word: Save as PDF, Options, ' +
    '"PDF/A compliant"), or print it to PDF from another program. Without the option PdfA (CLI: ' +
    'without --pdfa) the invoice is embedded all the same, in a PDF that is not PDF/A.';

function SRGBProfile: TBytes;
begin
  SetLength(result, Length(SRGBProfileData));
  Move(SRGBProfileData[0], result[0], Length(SRGBProfileData));
end;

function DocumentID(const Data: TBytes): string;
const
  Hex: array[0..15] of Char = '0123456789abcdef';
var
  h: array[0..1] of UInt64;
  i, k: Integer;
  s: string;
begin
  // FNV-1a, twice with different offsets: an identifier, not a checksum
  h[0] := UInt64($CBF29CE484222325);
  h[1] := UInt64($84222325CBF29CE4);

  for i := 0 to High(Data) do begin
    h[0] := (h[0] xor Data[i]) * UInt64($100000001B3);
    h[1] := (h[1] xor Data[i] xor UInt64(i and $FF)) * UInt64($100000001B3);
  end;

  s := '';

  for k := 0 to 1 do begin
    for i := 15 downto 0 do begin
      s := s + Hex[(h[k] shr (4 * i)) and 15];
    end;
  end;

  result := '[<' + s + '> <' + s + '>]';
end;

function IMax(a, b: Integer): Integer;
begin
  if a > b then begin
    result := a;
  end else begin
    result := b;
  end;
end;

{ A number of the PDF, independent of the locale }
function NumOf(const s: string): Double;
var
  code: Integer;
begin
  Val(s, result, code);
  if code <> 0 then result := 0;
end;

function InStrs(const l: TStringArray; const s: string): Boolean;
var
  i: Integer;
begin
  result := false;

  for i := 0 to High(l) do begin
    if l[i] = s then exit(true);
  end;
end;

function InInts(const l: TIntArray; v: Integer): Boolean;
var
  i: Integer;
begin
  result := false;

  for i := 0 to High(l) do begin
    if l[i] = v then exit(true);
  end;
end;

procedure AddStr(var l: TStringArray; const s: string);
begin
  SetLength(l, Length(l) + 1);
  l[High(l)] := s;
end;

procedure AddInt(var l: TIntArray; v: Integer);
begin
  SetLength(l, Length(l) + 1);
  l[High(l)] := v;
end;

function JoinStrs(const l: TStringArray): string;
var
  i: Integer;
begin
  result := '';

  for i := 0 to High(l) do begin
    if i > 0 then result := result + ', ';
    result := result + l[i];
  end;
end;

{ MIME type as ISO 19005-3 wants it: type/subtype of letters, digits and -+._ }
function ValidMime(const s: string): Boolean;
var
  i, slash: Integer;
begin
  result := false;
  slash := 0;

  for i := 1 to Length(s) do begin
    if s[i] = '/' then begin
      if slash > 0 then exit;
      slash := i;
    end else if not CharInSet(s[i], ['a'..'z', 'A'..'Z', '0'..'9', '-', '+', '.', '_']) then begin
      exit;
    end;
  end;

  result := (slash > 1) and (slash < Length(s));
end;

{ ===========================================================================
  TPdfALift
  =========================================================================== }

function TPdfALift.EditOf(v: Integer): Integer;
begin
  result := -1;
  if (v >= 0) and (v < Length(EditIdx)) then result := EditIdx[v] - 1;
end;

function TPdfALift.Dropped(v: Integer; const Key: string): Boolean;
var
  e: Integer;
begin
  e := EditOf(v);
  result := (e >= 0) and (InStrs(Edits[e].Drop, Key) or InStrs(Edits[e].SetKeys, Key));
end;

function TPdfALift.ValueText(var Pdf: TPdf; v: Integer; Depth: Integer): string;
var
  e, i: Integer;
  key: string;
  stream: Boolean;
begin
  if Depth > MaxPdfValueDepth then begin
    raise EAbParse.CreateFmt('PDF: nested deeper than %d levels', [MaxPdfValueDepth]);
  end;

  if v < 0 then exit('null');
  e := EditOf(v);

  case Pdf.Vals[v].Kind of
    pkArray:
      begin
        result := '';

        for i := 0 to High(Pdf.Vals[v].Items) do begin
          if (e >= 0) and InInts(Edits[e].DropItems, i) then continue;
          if result <> '' then result := result + ' ';
          result := result + ValueText(Pdf, Pdf.Vals[v].Items[i], Depth + 1);
        end;

        if (e >= 0) and (Edits[e].Append <> '') then begin
          if result <> '' then result := result + ' ';
          result := result + Edits[e].Append;
        end;

        result := '[' + result + ']';
      end;
    pkDict, pkStream:
      begin
        stream := Pdf.Vals[v].Kind = pkStream;
        result := '<<';

        for i := 0 to High(Pdf.Vals[v].Keys) do begin
          key := Pdf.Vals[v].Keys[i];
          if stream and (key = 'Length') then continue;
          if (e >= 0) and (InStrs(Edits[e].Drop, key) or InStrs(Edits[e].SetKeys, key)) then continue;
          result := result + ' ' + PdfNameText(key) + ' ' + ValueText(Pdf, Pdf.Vals[v].Items[i], Depth + 1);
        end;

        if e >= 0 then begin
          for i := 0 to High(Edits[e].SetKeys) do begin
            result := result + ' ' + PdfNameText(Edits[e].SetKeys[i]) + ' ' + Edits[e].SetVals[i];
          end;
        end;

        if stream then result := result + ' /Length ' + IntToStr(Pdf.Vals[v].StmLen);
        result := result + ' >>';
      end;
  else
    result := Pdf.ValueText(v, Depth);
  end;
end;

function TPdfALift.ObjectBody(var Pdf: TPdf; Num: Integer): TBytes;
var
  v: Integer;
  buf: TByteBuf;
begin
  v := Pdf.GetObject(Num);
  if v < 0 then raise EAbParse.CreateFmt('object %d cannot be read', [Num]);
  buf.Clear;
  buf.AddText(ValueText(Pdf, v));

  if Pdf.Vals[v].Kind = pkStream then begin
    buf.AddText(#10'stream'#10);
    buf.AddBytes(Copy(Pdf.b, Pdf.Vals[v].StmPos, Pdf.Vals[v].StmLen));
    buf.AddText(#10'endstream');
  end;

  result := buf.AsBytes;
end;

function TPdfALift.IntentsText(const ProfileRef: string): string;
begin
  result := Intents;
  if NewProfile then begin
    result := StringReplace(result, '%PROFILE%', ProfileRef, [rfReplaceAll]);
  end;
end;

{ ===========================================================================
  Content streams: a lexer that knows just enough
  =========================================================================== }

type
  TTokKind = (tkNumber, tkName, tkString, tkArray, tkDict, tkKeyword, tkArrayEnd, tkDictEnd, tkOther);

  TTok = record
    Kind: TTokKind;
    S: string;   // name (decoded, without '/'), keyword, number; array: its text
  end;

  TLexer = record
    b: TBytes;
    l, p: Integer;
    procedure Init(const Data: TBytes);
    procedure SkipWS;
    function Next(out t: TTok): Boolean;
    function SkipInlineImage(DataLen: Integer): Boolean;
  end;

function IsWS(c: Byte): Boolean;
begin
  result := (c = 0) or (c = 9) or (c = 10) or (c = 12) or (c = 13) or (c = 32);
end;

function IsDelim(c: Byte): Boolean;
begin
  case c of
    Ord('('), Ord(')'), Ord('<'), Ord('>'), Ord('['), Ord(']'), Ord('{'), Ord('}'), Ord('/'), Ord('%'):
      result := true;
  else
    result := false;
  end;
end;

function IsRegular(c: Byte): Boolean;
begin
  result := not IsWS(c) and not IsDelim(c);
end;

function HexDigit(c: Byte): Integer;
begin
  case c of
    Ord('0')..Ord('9'): result := c - Ord('0');
    Ord('a')..Ord('f'): result := c - Ord('a') + 10;
    Ord('A')..Ord('F'): result := c - Ord('A') + 10;
  else
    result := -1;
  end;
end;

procedure TLexer.Init(const Data: TBytes);
begin
  b := Data;
  l := Length(b);
  p := 0;
end;

procedure TLexer.SkipWS;
begin
  while p < l do begin
    if IsWS(b[p]) then begin
      Inc(p);
    end else if b[p] = Ord('%') then begin
      while (p < l) and (b[p] <> 10) and (b[p] <> 13) do begin
        Inc(p);
      end;
    end else begin
      break;
    end;
  end;
end;

function TLexer.Next(out t: TTok): Boolean;
var
  c: Byte;
  depth, start, h1, h2: Integer;
  inner: TTok;
  name: TBytes;
begin
  t.Kind := tkOther;
  t.S := '';
  SkipWS;
  if p >= l then exit(false);
  result := true;
  c := b[p];
  start := p;

  case c of
    Ord('/'):
      begin
        Inc(p);
        SetLength(name, 0);

        while (p < l) and IsRegular(b[p]) do begin
          h1 := -1;
          h2 := -1;
          if (b[p] = Ord('#')) and (p + 2 < l) then begin
            h1 := HexDigit(b[p + 1]);
            h2 := HexDigit(b[p + 2]);
          end;

          SetLength(name, Length(name) + 1);

          if (h1 >= 0) and (h2 >= 0) then begin
            name[High(name)] := h1 * 16 + h2;
            Inc(p, 3);
          end else begin
            name[High(name)] := b[p];
            Inc(p);
          end;
        end;

        t.Kind := tkName;
        t.S := Utf8Str(name, 0, Length(name));
      end;
    Ord('('):
      begin
        depth := 0;

        while p < l do begin
          if b[p] = Ord('\') then begin
            Inc(p, 2);
            continue;
          end;

          if b[p] = Ord('(') then Inc(depth);
          if b[p] = Ord(')') then Dec(depth);
          Inc(p);
          if depth = 0 then break;
        end;

        t.Kind := tkString;
      end;
    Ord('<'):
      if (p + 1 < l) and (b[p + 1] = Ord('<')) then begin
        Inc(p, 2);

        while Next(inner) and (inner.Kind <> tkDictEnd) do begin
        end;

        t.Kind := tkDict;
      end else begin
        while (p < l) and (b[p] <> Ord('>')) do begin
          Inc(p);
        end;

        Inc(p);
        t.Kind := tkString;
      end;
    Ord('>'):
      begin
        Inc(p);

        if (p < l) and (b[p] = Ord('>')) then begin
          Inc(p);
          t.Kind := tkDictEnd;
        end;
      end;
    Ord('['):
      begin
        Inc(p);

        while Next(inner) and (inner.Kind <> tkArrayEnd) do begin
        end;

        t.Kind := tkArray;
        t.S := Utf8Str(b, start, IMin(p, l) - start);
      end;
    Ord(']'):
      begin
        Inc(p);
        t.Kind := tkArrayEnd;
      end;
    Ord(')'), Ord('{'), Ord('}'):
      Inc(p);
  else
    while (p < l) and IsRegular(b[p]) do begin
      Inc(p);
    end;

    t.S := Utf8Str(b, start, p - start);

    if CharInSet(Char(c), ['0'..'9', '+', '-', '.']) then begin
      t.Kind := tkNumber;
    end else begin
      t.Kind := tkKeyword;
    end;
  end;
end;

{ After the keyword ID: skips the image data and EI. DataLen: from /L or
  /Length, -1 if not given. }
function TLexer.SkipInlineImage(DataLen: Integer): Boolean;
var
  q: Integer;
begin
  result := false;
  if (p < l) and IsWS(b[p]) then Inc(p);

  if (DataLen >= 0) and (p + DataLen <= l) then begin
    q := p + DataLen;
    while (q < l) and IsWS(b[q]) do begin
      Inc(q);
    end;

    if (q + 1 < l) and (b[q] = Ord('E')) and (b[q + 1] = Ord('I')) then begin
      p := q + 2;
      exit(true);
    end;
  end;

  q := p;
  while q + 1 < l do begin
    if (b[q] = Ord('E')) and (b[q + 1] = Ord('I')) and (q > p) and IsWS(b[q - 1]) and
      ((q + 2 >= l) or IsWS(b[q + 2])) then
    begin
      p := q + 2;
      exit(true);
    end;

    Inc(q);
  end;

  p := l;
end;

{ ===========================================================================
  The check
  =========================================================================== }

type
  PPdf = ^TPdf;

  TGState = record
    Font: Integer;   // pool index of the font dictionary, -1 if none
    Tr: Integer;     // text rendering mode
  end;

  TLifter = class
  public
    Pdf: PPdf;
    CatNum: Integer;
    L: TPdfALift;
    Msgs: TAbMessages;
    Failed: Boolean;
    Seen: array of Boolean;   // objects reached (by number)
    Gens: TIntArray;          // their generation numbers
    FontsChecked: TIntArray;  // pool indices
    Scanned: TIntArray;       // streams scanned: pool index * 2 + 1 if text rendering mode 3
    APs, APNums: TIntArray;   // appearance streams to scan: pool index, object number
    FileSpecs: TIntArray;     // file specifications of embedded files (object numbers)
    Associated: TIntArray;    // object numbers in an /AF array
    UsesGray, UsesRGB, UsesCMYK: Boolean;
    Fonts: TStringArray;      // used for rendering, not embedded
    Ops: TStringArray;        // operators not defined in ISO 32000-1
    Removed: TStringArray;    // removed actions
    Reported: TStringArray;   // refusal codes reported
    Hidden: Integer;          // hidden annotations put out of sight
    XfaRemoved: Boolean;
    procedure Refuse(const Code, Text: string);
    function OwnerOf(Raw, Owner: Integer): Integer;
    function Edit(v, Owner: Integer): Integer;
    procedure MarkRewrite(Owner: Integer);
    procedure DropKey(v, Owner: Integer; const Key: string);
    procedure SetKey(v, Owner: Integer; const Key, Value: string);
    procedure AppendItem(v, Owner: Integer; const Value: string);
    function ActionAllowed(a, Depth: Integer; out Bad: string): Boolean;
    procedure CheckAction(v, Owner: Integer; const Key: string; Always: Boolean);
    function FieldType(v: Integer): string;
    function RectEmpty(v: Integer): Boolean;
    procedure NoteColour(const Name: string);
    procedure InspectStream(v, Owner: Integer; const Subtype: string);
    procedure InspectAnnot(v, Owner: Integer; const Subtype: string);
    procedure InspectFileSpec(v, Owner: Integer);
    procedure Inspect(v, Owner: Integer);
    procedure Walk(Start, Owner: Integer);
    procedure CheckHeader;
    procedure PrepareCatalog(Cat: Integer);
    procedure FixOCConfigs(Cat: Integer);
    function Resource(Res: Integer; const Kind, Name: string; out Raw: Integer): Integer;
    procedure UseFont(Font, Tr, Res, ResRaw, Depth: Integer);
    procedure ScanStream(s, Num, Res, ResRaw: Integer; const St: TGState; Depth: Integer);
    procedure ScanContent(const Data: TBytes; Res, ResRaw: Integer; St: TGState; Depth: Integer);
    procedure InlineImage(var Lx: TLexer);
    procedure ScanPages(Node, Res, ResRaw, Depth: Integer; var Visited: TIntArray);
    procedure DecideIntents(Cat: Integer);
  end;

procedure TLifter.Refuse(const Code, Text: string);
begin
  Failed := true;
  if InStrs(Reported, Code) then exit;
  AddStr(Reported, Code);
  AddMsg(Msgs, abError, Code, Text);
end;

{ The object that holds a value: its own number if Raw is a reference,
  otherwise the object that holds the dictionary or array around it }
function TLifter.OwnerOf(Raw, Owner: Integer): Integer;
begin
  result := Owner;
  if (Raw >= 0) and (Pdf^.Vals[Raw].Kind = pkRef) then result := Integer(Pdf^.Vals[Raw].Int);
end;

procedure TLifter.MarkRewrite(Owner: Integer);
begin
  if (Owner < 0) or (Owner = CatNum) or InInts(L.Rewrite, Owner) then exit;
  AddInt(L.Rewrite, Owner);
  if Owner < Length(Gens) then begin
    AddInt(L.RewriteGen, Gens[Owner]);
  end else begin
    AddInt(L.RewriteGen, 0);
  end;
end;

function TLifter.Edit(v, Owner: Integer): Integer;
var
  n: Integer;
begin
  result := L.EditOf(v);

  if result < 0 then begin
    n := Length(L.Edits);
    SetLength(L.Edits, n + 1);
    L.Edits[n] := Default(TPdfAEdit);
    L.Edits[n].Val := v;
    if v >= Length(L.EditIdx) then SetLength(L.EditIdx, IMax(v + 1, Length(Pdf^.Vals)));
    L.EditIdx[v] := n + 1;
    result := n;
  end;

  MarkRewrite(Owner);
end;

procedure TLifter.DropKey(v, Owner: Integer; const Key: string);
var
  e: Integer;
begin
  if not Pdf^.DHas(v, Key) then exit;
  e := Edit(v, Owner);
  if not InStrs(L.Edits[e].Drop, Key) then AddStr(L.Edits[e].Drop, Key);
end;

procedure TLifter.SetKey(v, Owner: Integer; const Key, Value: string);
var
  e, i: Integer;
begin
  if v < 0 then exit;
  e := Edit(v, Owner);

  for i := 0 to High(L.Edits[e].SetKeys) do begin
    if L.Edits[e].SetKeys[i] = Key then begin
      L.Edits[e].SetVals[i] := Value;
      exit;
    end;
  end;

  AddStr(L.Edits[e].SetKeys, Key);
  AddStr(L.Edits[e].SetVals, Value);
end;

procedure TLifter.AppendItem(v, Owner: Integer; const Value: string);
var
  e: Integer;
begin
  e := Edit(v, Owner);
  if L.Edits[e].Append <> '' then L.Edits[e].Append := L.Edits[e].Append + ' ';
  L.Edits[e].Append := L.Edits[e].Append + Value;
end;

{ ISO 19005-3, 6.5.1: the action and all that follow it (/Next) }
function TLifter.ActionAllowed(a, Depth: Integer; out Bad: string): Boolean;
var
  s, n: string;
  nx, i: Integer;
begin
  Bad := '';
  result := true;
  if (a < 0) or (Pdf^.Vals[a].Kind <> pkDict) or (Depth > 8) then exit;
  s := Pdf^.DName(a, 'S');

  if s = 'Named' then begin
    n := Pdf^.DName(a, 'N');
    if (n <> 'NextPage') and (n <> 'PrevPage') and (n <> 'FirstPage') and (n <> 'LastPage') then begin
      Bad := 'Named (' + n + ')';
      exit(false);
    end;
  end else if (s <> 'GoTo') and (s <> 'GoToR') and (s <> 'GoToE') and (s <> 'Thread') and (s <> 'URI') and
    (s <> 'SubmitForm') then
  begin
    Bad := s;
    if Bad = '' then Bad := 'unknown';
    exit(false);
  end;

  nx := Pdf^.DGet(a, 'Next');
  if nx < 0 then exit;

  if Pdf^.Vals[nx].Kind = pkDict then begin
    result := ActionAllowed(nx, Depth + 1, Bad);
  end else if Pdf^.Vals[nx].Kind = pkArray then begin
    for i := 0 to High(Pdf^.Vals[nx].Items) do begin
      if not ActionAllowed(Pdf^.Resolve(Pdf^.Vals[nx].Items[i]), Depth + 1, Bad) then exit(false);
    end;
  end;
end;

{ Removes the action under Key if PDF/A does not allow it, or always
  (widget annotations and form fields must have none) }
procedure TLifter.CheckAction(v, Owner: Integer; const Key: string; Always: Boolean);
var
  a: Integer;
  bad: string;
begin
  if not Pdf^.DHas(v, Key) then exit;
  a := Pdf^.DGet(v, Key);
  if (a < 0) or (Pdf^.Vals[a].Kind <> pkDict) then exit;  // e.g. /OpenAction with a destination

  if not ActionAllowed(a, 0, bad) then begin
    DropKey(v, Owner, Key);
    if not InStrs(Removed, bad) then AddStr(Removed, bad);
  end else if Always then begin
    DropKey(v, Owner, Key);
    bad := Pdf^.DName(a, 'S');
    if not InStrs(Removed, bad) then AddStr(Removed, bad);
  end;
end;

{ /FT of a field, inherited through /Parent }
function TLifter.FieldType(v: Integer): string;
var
  i: Integer;
begin
  result := '';

  for i := 1 to 16 do begin
    if v < 0 then exit;
    result := Pdf^.DName(v, 'FT');
    if result <> '' then exit;
    v := Pdf^.DGet(v, 'Parent');
  end;
end;

function TLifter.RectEmpty(v: Integer): Boolean;
var
  r: Integer;

  function Num(i: Integer): string;
  var
    x: Integer;
  begin
    x := Pdf^.Resolve(Pdf^.Vals[r].Items[i]);
    result := '';
    if x >= 0 then result := Pdf^.ValueText(x);
  end;

begin
  result := false;
  r := Pdf^.DGet(v, 'Rect');
  if (r < 0) or (Pdf^.Vals[r].Kind <> pkArray) or (Length(Pdf^.Vals[r].Items) <> 4) then exit;
  result := (NumOf(Num(0)) = NumOf(Num(2))) and (NumOf(Num(1)) = NumOf(Num(3)));
end;

procedure TLifter.NoteColour(const Name: string);
begin
  if (Name = 'DeviceGray') or (Name = 'G') then begin
    UsesGray := true;
  end else if (Name = 'DeviceRGB') or (Name = 'RGB') then begin
    UsesRGB := true;
  end else if (Name = 'DeviceCMYK') or (Name = 'CMYK') then begin
    UsesCMYK := true;
  end;
end;

procedure TLifter.InspectStream(v, Owner: Integer; const Subtype: string);
var
  f, i: Integer;
  lzw: Boolean;
  name: string;
begin
  if Pdf^.DHas(v, 'F') or Pdf^.DHas(v, 'FFilter') or Pdf^.DHas(v, 'FDecodeParms') then begin
    Refuse('PDFA-EXTERNAL', 'The PDF refers to stream data outside the file, which PDF/A does not allow');
  end;

  lzw := false;
  f := Pdf^.DGet(v, 'Filter');

  if f >= 0 then begin
    if Pdf^.Vals[f].Kind = pkName then begin
      lzw := (Pdf^.Vals[f].Str = 'LZWDecode') or (Pdf^.Vals[f].Str = 'LZW');
    end else if Pdf^.Vals[f].Kind = pkArray then begin
      for i := 0 to High(Pdf^.Vals[f].Items) do begin
        name := Pdf^.TextOf(Pdf^.Resolve(Pdf^.Vals[f].Items[i]));
        if (name = 'LZWDecode') or (name = 'LZW') then lzw := true;
      end;
    end;
  end;

  if lzw then Refuse('PDFA-LZW', 'The PDF uses LZW compression, which PDF/A does not allow');

  if Subtype = 'Image' then begin
    f := Pdf^.DGet(v, 'Interpolate');
    if (f >= 0) and (Pdf^.Vals[f].Kind = pkBool) and (Pdf^.Vals[f].Int <> 0) then begin
      SetKey(v, Owner, 'Interpolate', 'false');
    end;

    DropKey(v, Owner, 'Alternates');
    DropKey(v, Owner, 'OPI');
  end else if Subtype = 'Form' then begin
    DropKey(v, Owner, 'OPI');
    DropKey(v, Owner, 'PS');
    if Pdf^.DName(v, 'Subtype2') = 'PS' then DropKey(v, Owner, 'Subtype2');
    // a reference XObject: the form itself is the proxy that stays
    DropKey(v, Owner, 'Ref');
  end else if Subtype = 'PS' then begin
    Refuse('PDFA-POSTSCRIPT', 'The PDF contains PostScript, which PDF/A does not allow');
  end;
end;

procedure TLifter.InspectAnnot(v, Owner: Integer; const Subtype: string);
var
  f, nf, ap, apOwner, n, i, s: Integer;
  zero, btn: Boolean;
begin
  if Pos(' ' + Subtype + ' ', AnnotTypes) = 0 then begin
    Refuse('PDFA-ANNOT', Format('The PDF contains annotations of type %s, which PDF/A does not allow', [Subtype]));
    exit;
  end;

  zero := false;

  if (Subtype <> 'Popup') or Pdf^.DHas(v, 'F') then begin
    f := Integer(Pdf^.DInt(v, 'F', 0));
    nf := f;

    if (f and HidingFlags) <> 0 then begin
      // PDF/A wants every annotation visible: one that is hidden is put
      // out of sight instead, with an empty rectangle
      nf := nf and not HidingFlags;
      SetKey(v, Owner, 'Rect', '[0 0 0 0]');
      Inc(Hidden);
      zero := true;
    end;

    nf := nf or PrintFlag;
    if (nf <> f) or not Pdf^.DHas(v, 'F') then SetKey(v, Owner, 'F', IntToStr(nf));
  end;

  if Subtype = 'Widget' then CheckAction(v, Owner, 'A', true);
  ap := Pdf^.DGet(v, 'AP');

  if (ap >= 0) and (Pdf^.Vals[ap].Kind = pkDict) then begin
    apOwner := OwnerOf(Pdf^.DRaw(v, 'AP'), Owner);
    DropKey(ap, apOwner, 'R');
    DropKey(ap, apOwner, 'D');
    btn := (Subtype = 'Widget') and (FieldType(v) = 'Btn');
    n := Pdf^.DGet(ap, 'N');

    if (n >= 0) and (Pdf^.Vals[n].Kind = pkStream) and not btn then begin
      AddInt(APs, n);
      AddInt(APNums, OwnerOf(Pdf^.DRaw(ap, 'N'), -1));
    end else if (n >= 0) and (Pdf^.Vals[n].Kind = pkDict) and btn then begin
      for i := 0 to High(Pdf^.Vals[n].Items) do begin
        s := Pdf^.Resolve(Pdf^.Vals[n].Items[i]);
        if (s >= 0) and (Pdf^.Vals[s].Kind = pkStream) then begin
          AddInt(APs, s);
          AddInt(APNums, OwnerOf(Pdf^.Vals[n].Items[i], -1));
        end;
      end;
    end else if not zero then begin
      Refuse('PDFA-APPEARANCE', 'The PDF has annotations or form fields with an appearance PDF/A does not allow');
    end;
  end else if (Subtype <> 'Popup') and (Subtype <> 'Link') and not zero and not RectEmpty(v) then begin
    Refuse('PDFA-APPEARANCE', 'The PDF has annotations or form fields without an appearance of their own');
  end;
end;

procedure TLifter.InspectFileSpec(v, Owner: Integer);
var
  ef, s, i: Integer;
begin
  if Pdf^.DHas(v, 'EF') then begin
    if Pdf^.DHas(v, 'F') and not Pdf^.DHas(v, 'UF') then begin
      SetKey(v, Owner, 'UF', Pdf^.ValueText(Pdf^.DRaw(v, 'F')));
    end else if Pdf^.DHas(v, 'UF') and not Pdf^.DHas(v, 'F') then begin
      SetKey(v, Owner, 'F', Pdf^.ValueText(Pdf^.DRaw(v, 'UF')));
    end else if not Pdf^.DHas(v, 'F') then begin
      SetKey(v, Owner, 'F', '(attachment)');
      SetKey(v, Owner, 'UF', '(attachment)');
    end;

    ef := Pdf^.DGet(v, 'EF');
    if (ef >= 0) and (Pdf^.Vals[ef].Kind = pkDict) then begin
      for i := 0 to High(Pdf^.Vals[ef].Items) do begin
        s := Pdf^.Resolve(Pdf^.Vals[ef].Items[i]);
        if (s >= 0) and (Pdf^.Vals[s].Kind = pkStream) and not ValidMime(Pdf^.DName(s, 'Subtype')) then begin
          SetKey(s, OwnerOf(Pdf^.Vals[ef].Items[i], -1), 'Subtype', '/application#2Foctet-stream');
        end;
      end;
    end;

    if (Owner >= 0) and (Pdf^.GetObject(Owner) = v) and not InInts(FileSpecs, Owner) then AddInt(FileSpecs, Owner);
  end;

  if not Pdf^.DHas(v, 'AFRelationship') then SetKey(v, Owner, 'AFRelationship', '/Unspecified');
end;

procedure TLifter.Inspect(v, Owner: Integer);
var
  t, st: string;
  x, i: Integer;
begin
  t := Pdf^.DName(v, 'Type');
  st := Pdf^.DName(v, 'Subtype');
  if Pdf^.Vals[v].Kind = pkStream then InspectStream(v, Owner, st);

  // additional actions are allowed nowhere
  if Pdf^.DHas(v, 'AA') then begin
    DropKey(v, Owner, 'AA');
    if not InStrs(Removed, 'additional actions (AA)') then AddStr(Removed, 'additional actions (AA)');
  end;

  CheckAction(v, Owner, 'A', Pdf^.DHas(v, 'FT'));
  CheckAction(v, Owner, 'OpenAction', false);

  if (Pdf^.Vals[v].Kind = pkDict) and Pdf^.DHas(v, 'Rect') and (st <> '') and ((t = '') or (t = 'Annot')) then begin
    InspectAnnot(v, Owner, st);
  end;

  if (t = 'FontDescriptor') or ((t = '') and Pdf^.DHas(v, 'FontName') and Pdf^.DHas(v, 'Flags')) then begin
    DropKey(v, Owner, 'CIDSet');
    DropKey(v, Owner, 'CharSet');
  end;

  if (st = 'CIDFontType2') and not Pdf^.DHas(v, 'CIDToGIDMap') then SetKey(v, Owner, 'CIDToGIDMap', '/Identity');

  // ExtGState: transfer functions and halftone phase
  if Pdf^.DHas(v, 'TR') then begin
    x := Pdf^.DGet(v, 'TR');
    if (x >= 0) and (Pdf^.Vals[x].Kind = pkName) and (Pdf^.Vals[x].Str = 'Identity') then begin
      DropKey(v, Owner, 'TR');
    end else begin
      Refuse('PDFA-TRANSFER', 'The PDF uses transfer functions, which PDF/A does not allow');
    end;
  end;

  if Pdf^.DHas(v, 'TR2') then begin
    x := Pdf^.DGet(v, 'TR2');
    if (x >= 0) and (Pdf^.Vals[x].Kind = pkName) and (Pdf^.Vals[x].Str = 'Identity') then begin
      SetKey(v, Owner, 'TR2', '/Default');
    end else if (x < 0) or (Pdf^.Vals[x].Kind <> pkName) or (Pdf^.Vals[x].Str <> 'Default') then begin
      Refuse('PDFA-TRANSFER', 'The PDF uses transfer functions, which PDF/A does not allow');
    end;
  end;

  DropKey(v, Owner, 'HTP');
  if t = 'Page' then DropKey(v, Owner, 'PresSteps');
  if Pdf^.DHas(v, 'EF') or (t = 'Filespec') then InspectFileSpec(v, Owner);

  if Pdf^.DHas(v, 'AF') then begin
    x := Pdf^.DGet(v, 'AF');
    if (x >= 0) and (Pdf^.Vals[x].Kind = pkArray) then begin
      for i := 0 to High(Pdf^.Vals[x].Items) do begin
        if Pdf^.Vals[Pdf^.Vals[x].Items[i]].Kind = pkRef then begin
          AddInt(Associated, Integer(Pdf^.Vals[Pdf^.Vals[x].Items[i]].Int));
        end;
      end;
    end;
  end;
end;

{ Every object that can be reached from the catalog (but its metadata,
  which Embed replaces) }
procedure TLifter.Walk(Start, Owner: Integer);
var
  stackV, stackO: TIntArray;
  sp, v, o, n, i, x: Integer;
  cat: Integer;

  procedure Push(Val, Own: Integer);
  begin
    if Val < 0 then exit;

    if sp >= Length(stackV) then begin
      SetLength(stackV, sp * 2 + 64);
      SetLength(stackO, sp * 2 + 64);
    end;

    stackV[sp] := Val;
    stackO[sp] := Own;
    Inc(sp);
  end;

begin
  sp := 0;
  cat := Start;
  Push(Start, Owner);

  while sp > 0 do begin
    Dec(sp);
    v := stackV[sp];
    o := stackO[sp];

    case Pdf^.Vals[v].Kind of
      pkRef:
        begin
          n := Integer(Pdf^.Vals[v].Int);
          if (n >= 0) and (n < Length(Seen)) and not Seen[n] then begin
            Seen[n] := true;
            Gens[n] := Pdf^.Vals[v].Gen;
            x := Pdf^.GetObject(n);
            Push(x, n);
          end;
        end;
      pkName:
        NoteColour(Pdf^.Vals[v].Str);
      pkArray:
        for i := 0 to High(Pdf^.Vals[v].Items) do begin
          Push(Pdf^.Vals[v].Items[i], o);
        end;
      pkDict, pkStream:
        begin
          Inspect(v, o);

          for i := 0 to High(Pdf^.Vals[v].Items) do begin
            if (v = cat) and (Pdf^.Vals[v].Keys[i] = 'Metadata') then continue;
            Push(Pdf^.Vals[v].Items[i], o);
          end;
        end;
    end;
  end;
end;

{ ISO 19005-3, 6.1.2: "%PDF-1.n", one end of line, a comment of at least
  four bytes above 127 }
procedure TLifter.CheckHeader;
var
  b: TBytes;
  p, i: Integer;
  ok: Boolean;
begin
  b := Pdf^.b;
  ok := (Length(b) > 16) and MatchAt(b, Length(b), 0, '%PDF-1.') and (b[7] >= Ord('0')) and (b[7] <= Ord('7'));

  if ok then begin
    p := 8;
    if b[p] = 13 then Inc(p);
    if b[p] = 10 then Inc(p);
    ok := (p > 8) and (b[p] = Ord('%'));

    for i := 1 to 4 do begin
      if ok and (b[p + i] < 128) then ok := false;
    end;
  end;

  if not ok then begin
    Refuse('PDFA-HEADER', 'The PDF does not start with the header PDF/A needs (PDF 1.0 to 1.7 and a binary comment)');
  end;
end;

procedure TLifter.PrepareCatalog(Cat: Integer);
var
  d, o, i, f: Integer;
begin
  DropKey(Cat, CatNum, 'NeedsRendering');
  DropKey(Cat, CatNum, 'Requirements');
  // the name dictionary: JavaScript and alternate presentations go
  d := Pdf^.DGet(Cat, 'Names');

  if (d >= 0) and (Pdf^.Vals[d].Kind = pkDict) then begin
    o := OwnerOf(Pdf^.DRaw(Cat, 'Names'), CatNum);
    if Pdf^.DHas(d, 'JavaScript') and not InStrs(Removed, 'JavaScript') then AddStr(Removed, 'JavaScript');
    DropKey(d, o, 'JavaScript');
    DropKey(d, o, 'AlternatePresentations');
  end;

  d := Pdf^.DGet(Cat, 'Perms');

  if (d >= 0) and (Pdf^.Vals[d].Kind = pkDict) then begin
    o := OwnerOf(Pdf^.DRaw(Cat, 'Perms'), CatNum);
    for i := 0 to High(Pdf^.Vals[d].Keys) do begin
      if (Pdf^.Vals[d].Keys[i] <> 'UR3') and (Pdf^.Vals[d].Keys[i] <> 'DocMDP') then begin
        DropKey(d, o, Pdf^.Vals[d].Keys[i]);
      end;
    end;
  end;

  d := Pdf^.DGet(Cat, 'AcroForm');

  if (d >= 0) and (Pdf^.Vals[d].Kind = pkDict) then begin
    o := OwnerOf(Pdf^.DRaw(Cat, 'AcroForm'), CatNum);
    f := Pdf^.DGet(d, 'NeedAppearances');
    // widgets without an appearance are refused, so false is true to the facts
    if (f >= 0) and (Pdf^.Vals[f].Kind = pkBool) and (Pdf^.Vals[f].Int <> 0) then begin
      SetKey(d, o, 'NeedAppearances', 'false');
    end;

    if Pdf^.DHas(d, 'XFA') then begin
      f := Pdf^.DGet(d, 'Fields');
      if (f >= 0) and (Pdf^.Vals[f].Kind = pkArray) and (Length(Pdf^.Vals[f].Items) > 0) then begin
        // a static XFA form: the fields and their appearances are in the PDF
        DropKey(d, o, 'XFA');
        XfaRemoved := true;
      end else begin
        Refuse('PDFA-XFA', 'The PDF is a dynamic XFA form, which PDF/A does not allow');
      end;
    end;
  end;

  FixOCConfigs(Cat);
end;

{ Optional content: every configuration needs a unique name, no /AS, and an
  /Order that lists all groups (ISO 19005-3, 6.9) }
procedure TLifter.FixOCConfigs(Cat: Integer);
var
  oc, ocOwner, ocgs, configs, i: Integer;
  names: TStringArray;
  all: TIntArray;

  procedure CollectOrder(a, Depth: Integer; var Found: TIntArray);
  var
    j, x: Integer;
  begin
    if (a < 0) or (Pdf^.Vals[a].Kind <> pkArray) or (Depth > 8) then exit;

    for j := 0 to High(Pdf^.Vals[a].Items) do begin
      x := Pdf^.Vals[a].Items[j];
      if Pdf^.Vals[x].Kind = pkRef then begin
        AddInt(Found, Integer(Pdf^.Vals[x].Int));
      end else begin
        CollectOrder(Pdf^.Resolve(x), Depth + 1, Found);
      end;
    end;
  end;

  procedure FixConfig(Raw, Owner, Index: Integer);
  var
    c, o, order, j: Integer;
    name, missing: string;
    found: TIntArray;
  begin
    c := Pdf^.Resolve(Raw);
    if (c < 0) or (Pdf^.Vals[c].Kind <> pkDict) then exit;
    o := OwnerOf(Raw, Owner);
    name := Pdf^.DText(c, 'Name');

    if (name = '') or InStrs(names, name) then begin
      name := 'Configuration ' + IntToStr(Index + 1);
      while InStrs(names, name) do begin
        name := name + '+';
      end;

      SetKey(c, o, 'Name', PdfTextString(name));
    end;

    AddStr(names, name);
    DropKey(c, o, 'AS');
    order := Pdf^.DGet(c, 'Order');
    if (order < 0) or (Pdf^.Vals[order].Kind <> pkArray) then exit;
    found := nil;
    CollectOrder(order, 0, found);
    missing := '';

    for j := 0 to High(all) do begin
      if not InInts(found, all[j]) then begin
        if missing <> '' then missing := missing + ' ';
        missing := missing + IntToStr(all[j]) + ' ' + IntToStr(Gens[all[j]]) + ' R';
      end;
    end;

    if missing <> '' then AppendItem(order, OwnerOf(Pdf^.DRaw(c, 'Order'), o), missing);
  end;

begin
  oc := Pdf^.DGet(Cat, 'OCProperties');
  if (oc < 0) or (Pdf^.Vals[oc].Kind <> pkDict) then exit;
  ocOwner := OwnerOf(Pdf^.DRaw(Cat, 'OCProperties'), CatNum);
  names := nil;
  all := nil;
  ocgs := Pdf^.DGet(oc, 'OCGs');

  if (ocgs >= 0) and (Pdf^.Vals[ocgs].Kind = pkArray) then begin
    for i := 0 to High(Pdf^.Vals[ocgs].Items) do begin
      if Pdf^.Vals[Pdf^.Vals[ocgs].Items[i]].Kind = pkRef then begin
        AddInt(all, Integer(Pdf^.Vals[Pdf^.Vals[ocgs].Items[i]].Int));
        if all[High(all)] < Length(Gens) then begin
          Gens[all[High(all)]] := Pdf^.Vals[Pdf^.Vals[ocgs].Items[i]].Gen;
        end else begin
          SetLength(all, Length(all) - 1);
        end;
      end;
    end;
  end;

  FixConfig(Pdf^.DRaw(oc, 'D'), ocOwner, 0);
  configs := Pdf^.DGet(oc, 'Configs');

  if (configs >= 0) and (Pdf^.Vals[configs].Kind = pkArray) then begin
    for i := 0 to High(Pdf^.Vals[configs].Items) do begin
      FixConfig(Pdf^.Vals[configs].Items[i], OwnerOf(Pdf^.DRaw(oc, 'Configs'), ocOwner), i + 1);
    end;
  end;
end;

{ An entry of a resource dictionary (Kind: Font, XObject, Pattern ...);
  Raw: its unresolved value }
function TLifter.Resource(Res: Integer; const Kind, Name: string; out Raw: Integer): Integer;
var
  d: Integer;
begin
  Raw := -1;
  result := -1;
  d := Pdf^.DGet(Res, Kind);
  if d < 0 then exit;
  Raw := Pdf^.DRaw(d, Name);
  result := Pdf^.Resolve(Raw);
end;

procedure TLifter.UseFont(Font, Tr, Res, ResRaw, Depth: Integer);
var
  st, name: string;
  fd, df, procs, fr, frRaw, i, s: Integer;
  fresh: TGState;
begin
  if (Font < 0) or (Tr = 3) or InInts(FontsChecked, Font) then exit;
  AddInt(FontsChecked, Font);
  st := Pdf^.DName(Font, 'Subtype');

  if st = 'Type3' then begin
    // the glyphs are content streams themselves
    procs := Pdf^.DGet(Font, 'CharProcs');
    fr := Pdf^.DGet(Font, 'Resources');
    frRaw := Pdf^.DRaw(Font, 'Resources');
    if fr < 0 then begin
      fr := Res;
      frRaw := ResRaw;
    end;

    fresh.Font := -1;
    fresh.Tr := 0;

    if (procs >= 0) and (Pdf^.Vals[procs].Kind = pkDict) then begin
      for i := 0 to High(Pdf^.Vals[procs].Items) do begin
        s := Pdf^.Resolve(Pdf^.Vals[procs].Items[i]);
        ScanStream(s, -1, fr, frRaw, fresh, Depth + 1);
      end;
    end;

    exit;
  end;

  if st = 'Type0' then begin
    df := Pdf^.DGet(Font, 'DescendantFonts');
    if (df >= 0) and (Pdf^.Vals[df].Kind = pkArray) and (Length(Pdf^.Vals[df].Items) > 0) then begin
      df := Pdf^.Resolve(Pdf^.Vals[df].Items[0]);
    end else begin
      df := -1;
    end;

    fd := Pdf^.DGet(df, 'FontDescriptor');
  end else begin
    fd := Pdf^.DGet(Font, 'FontDescriptor');
  end;

  if not (Pdf^.DHas(fd, 'FontFile') or Pdf^.DHas(fd, 'FontFile2') or Pdf^.DHas(fd, 'FontFile3')) then begin
    name := Pdf^.DName(Font, 'BaseFont');
    if name = '' then name := '(unnamed)';
    if not InStrs(Fonts, name) then AddStr(Fonts, name);
  end;
end;

{ A form XObject, tiling pattern, Type 3 glyph or appearance stream: its
  content with its own resources (or those it inherits; PDF/A wants them
  explicit, so they are written into it). Num: its object number. }
procedure TLifter.ScanStream(s, Num, Res, ResRaw: Integer; const St: TGState; Depth: Integer);
var
  key, r, rr: Integer;
  data: TBytes;
  err: string;
begin
  if (s < 0) or (Pdf^.Vals[s].Kind <> pkStream) or (Depth > MaxScanDepth) then exit;
  key := s * 2 + Ord(St.Tr = 3);
  if InInts(Scanned, key) then exit;
  AddInt(Scanned, key);
  r := Pdf^.DGet(s, 'Resources');
  rr := Pdf^.DRaw(s, 'Resources');

  if r < 0 then begin
    r := Res;
    rr := ResRaw;
    if (rr >= 0) and (Num >= 0) and (Pdf^.DName(s, 'Subtype') = 'Form') then begin
      SetKey(s, Num, 'Resources', L.ValueText(Pdf^, rr));
    end;
  end;

  if not Pdf^.StreamData(s, data, err) then begin
    // LZW is refused already
      if not InStrs(Reported, 'PDFA-LZW') then begin
        Refuse('PDFA-UNREADABLE', 'Part of the page content cannot be read (' + err + '), so it cannot be checked');
      end;
    exit;
  end;

  ScanContent(data, r, rr, St, Depth);
end;

procedure TLifter.InlineImage(var Lx: TLexer);
var
  t, v: TTok;
  key: string;
  len: Integer;
begin
  len := -1;

  while Lx.Next(t) do begin
    if (t.Kind = tkKeyword) and (t.S = 'ID') then break;
    if t.Kind <> tkName then continue;
    key := t.S;
    if not Lx.Next(v) then exit;

    if (key = 'I') or (key = 'Interpolate') then begin
      if (v.Kind = tkKeyword) and (v.S = 'true') then begin
        Refuse('PDFA-INLINE-IMAGE', 'The PDF has an image in its page content with interpolation, ' +
          'which PDF/A does not allow');
      end;
    end else if (key = 'F') or (key = 'Filter') then begin
      if (Pos('LZW', v.S) > 0) or (Pos('Crypt', v.S) > 0) then begin
        Refuse('PDFA-LZW', 'The PDF uses LZW compression, which PDF/A does not allow');
      end;
    end else if (key = 'CS') or (key = 'ColorSpace') then begin
      if v.Kind = tkName then NoteColour(v.S);
    end else if (key = 'L') or (key = 'Length') then begin
      if v.Kind = tkNumber then len := StrToIntDef(v.S, -1);
    end;
  end;

  Lx.SkipInlineImage(len);
end;

procedure TLifter.ScanContent(const Data: TBytes; Res, ResRaw: Integer; St: TGState; Depth: Integer);
var
  lx: TLexer;
  t: TTok;
  args: array of TTok;
  n, x, raw, depthQ: Integer;
  stack: array of TGState;
  op: string;
  fresh: TGState;
begin
  lx.Init(Data);
  SetLength(args, 16);
  n := 0;
  depthQ := 0;
  stack := nil;

  while lx.Next(t) do begin
    if (t.Kind <> tkKeyword) or (t.S = 'true') or (t.S = 'false') or (t.S = 'null') then begin
      if t.Kind in [tkArrayEnd, tkDictEnd, tkOther] then continue;

      if n >= Length(args) then SetLength(args, n * 2);

      args[n] := t;
      Inc(n);
      continue;
    end;

    op := t.S;
    if (Pos(' ' + op + ' ', ContentOps) = 0) and not InStrs(Ops, op) and (Length(Ops) < 8) then AddStr(Ops, op);

    if op = 'q' then begin
      Inc(depthQ);
      if depthQ > MaxQNesting then begin
        Refuse('PDFA-NESTING', Format('The page content nests the graphics state deeper than %d levels, ' +
          'which PDF/A does not allow', [MaxQNesting]));
      end;

      SetLength(stack, Length(stack) + 1);
      stack[High(stack)] := St;
    end else if op = 'Q' then begin
      if depthQ > 0 then Dec(depthQ);
      if Length(stack) > 0 then begin
        St := stack[High(stack)];
        SetLength(stack, Length(stack) - 1);
      end;
    end else if op = 'Tf' then begin
      if (n >= 2) and (args[n - 2].Kind = tkName) then St.Font := Resource(Res, 'Font', args[n - 2].S, raw);
    end else if op = 'Tr' then begin
      if n >= 1 then St.Tr := StrToIntDef(args[n - 1].S, 0);
    end else if (op = 'Tj') or (op = 'TJ') or (op = '''') or (op = '"') then begin
      UseFont(St.Font, St.Tr, Res, ResRaw, Depth);
    end else if (op = 'g') or (op = 'G') then begin
      UsesGray := true;
    end else if (op = 'rg') or (op = 'RG') then begin
      UsesRGB := true;
    end else if (op = 'k') or (op = 'K') then begin
      UsesCMYK := true;
    end else if (op = 'cs') or (op = 'CS') then begin
      if (n >= 1) and (args[n - 1].Kind = tkName) then NoteColour(args[n - 1].S);
    end else if (op = 'scn') or (op = 'SCN') then begin
      if (n >= 1) and (args[n - 1].Kind = tkName) then begin
        x := Resource(Res, 'Pattern', args[n - 1].S, raw);
        fresh.Font := -1;
        fresh.Tr := 0;
        if (x >= 0) and (Pdf^.Vals[x].Kind = pkStream) then ScanStream(x, OwnerOf(raw, -1), Res, ResRaw, fresh,
          Depth + 1);
      end;
    end else if op = 'Do' then begin
      if (n >= 1) and (args[n - 1].Kind = tkName) then begin
        x := Resource(Res, 'XObject', args[n - 1].S, raw);
        if (x >= 0) and (Pdf^.DName(x, 'Subtype') = 'Form') then begin
          ScanStream(x, OwnerOf(raw, -1), Res, ResRaw, St, Depth + 1);
        end;
      end;
    end else if op = 'BI' then begin
      InlineImage(lx);
    end;

    n := 0;
  end;
end;

procedure TLifter.ScanPages(Node, Res, ResRaw, Depth: Integer; var Visited: TIntArray);
var
  kids, r, rr, c, i, s: Integer;
  data, part: TBytes;
  err: string;
  st: TGState;
  buf: TByteBuf;
  streams: TIntArray;
begin
  if (Node < 0) or (Pdf^.Vals[Node].Kind <> pkDict) or (Depth > 32) or InInts(Visited, Node) then exit;
  AddInt(Visited, Node);
  r := Pdf^.DGet(Node, 'Resources');
  rr := Pdf^.DRaw(Node, 'Resources');
  if r < 0 then begin
    r := Res;
    rr := ResRaw;
  end;

  kids := Pdf^.DGet(Node, 'Kids');

  if (kids >= 0) and (Pdf^.Vals[kids].Kind = pkArray) then begin
    for i := 0 to High(Pdf^.Vals[kids].Items) do begin
      ScanPages(Pdf^.Resolve(Pdf^.Vals[kids].Items[i]), r, rr, Depth + 1, Visited);
    end;

    exit;
  end;

  // a page: its content streams count as one
  c := Pdf^.DGet(Node, 'Contents');
  streams := nil;

  if (c >= 0) and (Pdf^.Vals[c].Kind = pkArray) then begin
    for i := 0 to High(Pdf^.Vals[c].Items) do begin
      AddInt(streams, Pdf^.Resolve(Pdf^.Vals[c].Items[i]));
    end;
  end else begin
    AddInt(streams, c);
  end;

  buf.Clear;

  for i := 0 to High(streams) do begin
    s := streams[i];
    if (s < 0) or (Pdf^.Vals[s].Kind <> pkStream) then continue;

    if not Pdf^.StreamData(s, part, err) then begin
      // LZW is refused already
      if not InStrs(Reported, 'PDFA-LZW') then begin
        Refuse('PDFA-UNREADABLE', 'Part of the page content cannot be read (' + err + '), so it cannot be checked');
      end;
      exit;
    end;

    buf.AddBytes(part);
    buf.AddText(#10);
  end;

  data := buf.AsBytes;
  st.Font := -1;
  st.Tr := 0;
  ScanContent(data, r, rr, st, 0);
end;

{ The output intent: an existing one is kept (and declared for PDF/A if it is
  for PDF/X only), otherwise sRGB. The device colours must fit its profile. }
procedure TLifter.DecideIntents(Cat: Integer);
var
  oi, e, prof, i, n, num: Integer;
  pdfa: Boolean;
  data: TBytes;
  err, cls, cs, first, profRef: string;
begin
  oi := Pdf^.DGet(Cat, 'OutputIntents');

  if (oi < 0) or (Pdf^.Vals[oi].Kind <> pkArray) or (Length(Pdf^.Vals[oi].Items) = 0) then begin
    L.NewProfile := true;
    L.Intents := '<< /Type /OutputIntent /S /GTS_PDFA1 /OutputConditionIdentifier (' + SRGBName + ') /Info (' +
      SRGBName + ') /RegistryName (http://www.color.org) /DestOutputProfile %PROFILE% >>';
    n := 3;
  end else begin
    // all entries must refer to the same profile (ISO 19005-3, 6.2.3)
    num := -1;
    pdfa := false;
    profRef := '';
    first := '';

    for i := 0 to High(Pdf^.Vals[oi].Items) do begin
      e := Pdf^.Resolve(Pdf^.Vals[oi].Items[i]);
      prof := Pdf^.DRaw(e, 'DestOutputProfile');

      if (prof < 0) or (Pdf^.Vals[prof].Kind <> pkRef) or ((num >= 0) and (Pdf^.Vals[prof].Int <> num)) or
        Pdf^.DHas(e, 'DestOutputProfileRef') then
      begin
        Refuse('PDFA-OUTPUT-INTENT', 'The output intents of the PDF do not share one ICC profile, as PDF/A requires');
        exit;
      end;

      num := Integer(Pdf^.Vals[prof].Int);
      profRef := Pdf^.ValueText(prof);
      if Pdf^.DName(e, 'S') = 'GTS_PDFA1' then pdfa := true;
      if (first = '') and Pdf^.DHas(e, 'OutputConditionIdentifier') then begin
        first := Pdf^.ValueText(Pdf^.DRaw(e, 'OutputConditionIdentifier'));
      end;
    end;

    prof := Pdf^.GetObject(num);
    n := Integer(Pdf^.DInt(prof, 'N', 0));
    cls := '';
    cs := '';

    if Pdf^.StreamData(prof, data, err) and (Length(data) >= 128) then begin
      cls := Utf8Str(data, 12, 4);
      cs := Utf8Str(data, 16, 4);
    end;

    if ((cls <> 'mntr') and (cls <> 'prtr')) or ((n = 1) and (cs <> 'GRAY')) or ((n = 3) and (cs <> 'RGB ')) or
      ((n = 4) and (cs <> 'CMYK')) or not (n in [1, 3, 4]) then
    begin
      Refuse('PDFA-OUTPUT-INTENT', 'The ICC profile of the output intent of the PDF is not one PDF/A allows');
      exit;
    end;

    if first = '' then first := '(Custom)';

    if not pdfa then begin
      L.Intents := Pdf^.ValueText(oi);
      L.Intents := Copy(L.Intents, 2, Length(L.Intents) - 2) + ' << /Type /OutputIntent /S /GTS_PDFA1' +
        ' /OutputConditionIdentifier ' + first + ' /DestOutputProfile ' + profRef + ' >>';
    end;
  end;

  if UsesCMYK and (n <> 4) then begin
    Refuse('PDFA-COLOUR', 'The PDF uses CMYK colours without a CMYK output intent; PDF/A would need one');
  end else if UsesRGB and (n <> 3) then begin
    Refuse('PDFA-COLOUR', 'The PDF uses RGB colours, but its output intent is not for RGB');
  end;
end;

function PrepareLift(var Pdf: TPdf; CatNum: Integer; out Lift: TPdfALift; var Msgs: TAbMessages): Boolean;
var
  lf: TLifter;
  cat, i, id, id0, id1: Integer;
  visited: TIntArray;
  fresh: TGState;
begin
  Lift := Default(TPdfALift);
  lf := TLifter.Create;

  try
    lf.Pdf := @Pdf;
    lf.CatNum := CatNum;
    SetLength(lf.Seen, Length(Pdf.Entries));
    SetLength(lf.Gens, Length(Pdf.Entries));
    cat := Pdf.Catalog;
    lf.CheckHeader;
    if CatNum < Length(lf.Seen) then lf.Seen[CatNum] := true;
    lf.PrepareCatalog(cat);
    lf.Walk(cat, CatNum);
    // page content, then the appearances of the annotations
    visited := nil;
    lf.ScanPages(Pdf.DGet(cat, 'Pages'), -1, -1, 0, visited);
    fresh.Font := -1;
    fresh.Tr := 0;

    for i := 0 to High(lf.APs) do begin
      lf.ScanStream(lf.APs[i], lf.APNums[i], -1, -1, fresh, 0);
    end;

    if Length(lf.Fonts) > 0 then begin
      lf.Refuse('PDFA-FONT', 'Fonts used in the PDF are not embedded: ' + JoinStrs(lf.Fonts));
    end;

    if Length(lf.Ops) > 0 then begin
      lf.Refuse('PDFA-OPERATOR', 'The page content uses operators not defined in PDF 1.7: ' + JoinStrs(lf.Ops));
    end;

    lf.DecideIntents(cat);
    // embedded files must be associated with the document or a part of it
    for i := 0 to High(lf.FileSpecs) do begin
      if not InInts(lf.Associated, lf.FileSpecs[i]) then begin
        AddStr(lf.L.AddAF, IntToStr(lf.FileSpecs[i]) + ' ' + IntToStr(lf.Gens[lf.FileSpecs[i]]) + ' R');
      end;
    end;

    // the trailer needs two byte strings as /ID
    id := Pdf.DGet(Pdf.Trailer, 'ID');
    lf.L.NeedID := true;

    if (id >= 0) and (Pdf.Vals[id].Kind = pkArray) and (Length(Pdf.Vals[id].Items) = 2) then begin
      id0 := Pdf.Resolve(Pdf.Vals[id].Items[0]);
      id1 := Pdf.Resolve(Pdf.Vals[id].Items[1]);
      lf.L.NeedID := (id0 < 0) or (id1 < 0) or (Pdf.Vals[id0].Kind <> pkString) or (Pdf.Vals[id1].Kind <> pkString);
    end;

    if lf.Failed then begin
      AddMsg(lf.Msgs, abInfo, 'PDFA-HOWTO', HowToText);
    end else begin
      if Length(lf.Removed) > 0 then begin
        AddMsg(lf.Msgs, abWarning, 'PDFA-ACTIONS', 'Actions PDF/A does not allow were removed: ' +
          JoinStrs(lf.Removed));
      end;

      if lf.Hidden > 0 then begin
        AddMsg(lf.Msgs, abWarning, 'PDFA-HIDDEN', Format('%d hidden annotation(s) were put out of sight ' +
          '(PDF/A does not allow hidden ones)', [lf.Hidden]));
      end;

      if lf.XfaRemoved then begin
        AddMsg(lf.Msgs, abWarning, 'PDFA-XFA', 'The XFA part of the form was removed (PDF/A does not allow it); ' +
          'the form fields stay');
      end;
    end;

    Msgs := Concat(Msgs, lf.Msgs);
    Lift := lf.L;
    result := not lf.Failed;
  finally
    lf.Free;
  end;
end;

end.
