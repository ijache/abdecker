"""PDF/A test of "embed --pdfa": lifts small PDFs built here, each with
something PDF/A does not allow, and compares exit code and messages with
tests/golden/pdfa.txt. Every PDF written is then checked with veraPDF as
PDF/A-3b: it must pass (ISO 19005-3), whatever the messages say.

    python tests/pdfa.py            compare (exit code 1 on differences or veraPDF failures)
    python tests/pdfa.py --update   accept the current output as reference
    python tests/pdfa.py --keep DIR keep the PDFs in DIR
    python tests/pdfa.py FILE.pdf   lift these PDFs instead and check them with veraPDF

veraPDF (https://verapdf.org, needs Java): VERAPDF names its launcher
(verapdf, verapdf.bat), or it is on the PATH. Without it the messages are
compared and the check is skipped, with a notice.

Needs the built tool (build.bat) and the test data (tools/fetch-testdata.sh).
"""
import os
import shutil
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
EXE = os.environ.get('ABDECKER_EXE') or os.path.join(ROOT, 'bin', 'abdecker.exe' if os.name == 'nt' else 'abdecker')
GOLDEN = os.path.join(ROOT, 'tests', 'golden', 'pdfa.txt')
ACTUAL = os.path.join(ROOT, 'tests', 'golden', 'pdfa.actual.txt')
C = 'testdata/external/corpus/corpus-master'
XML = os.path.join(ROOT, C, 'XML-Rechnung/CII/EN16931_Einfach.cii.xml')
FOP = os.path.join(ROOT, C, 'unstructured/RE-E-974-Hetzner_2016-01-19_R0005532486.pdf')  # Apache FOP 1.0
HEADER = b'%PDF-1.7\n%\xe2\xe3\xcf\xd3\n'
SRGB_ICC = None  # filled from a lifted PDF, for the case with an existing output intent


# ---------------------------------------------------------------------------
# A small PDF writer
# ---------------------------------------------------------------------------

class Pdf:
    def __init__(self):
        self.objs = {}

    def add(self, body, num=None):
        if num is None:
            num = len(self.objs) + 1
        self.objs[num] = body.encode('latin-1') if isinstance(body, str) else body
        return num

    def reserve(self):
        return self.add('null')

    @staticmethod
    def stream(d, data, flate=False):
        if isinstance(data, str):
            data = data.encode('latin-1')
        if flate:
            data = zlib.compress(data)
            d = d + ' /Filter /FlateDecode'
        return ('<< %s /Length %d >>\nstream\n' % (d, len(data))).encode('latin-1') + data + b'\nendstream'

    def write(self, root, info=None, header=HEADER, objstm=False, trailer_id=True):
        out = bytearray(header)
        nums = sorted(self.objs)
        size = nums[-1] + 1
        offsets = {}
        packed = {}
        if objstm:
            # all objects that are no streams into one object stream, then an xref stream
            inside = [n for n in nums if b'stream\n' not in self.objs[n]]
            head, body = [], b''
            for i, n in enumerate(inside):
                head.append('%d %d' % (n, len(body)))
                body += self.objs[n] + b'\n'
                packed[n] = i
            head = ' '.join(head) + '\n'
            stm = size
            size += 1
            self.objs[stm] = self.stream('/Type /ObjStm /N %d /First %d' % (len(inside), len(head)),
                                         head.encode('latin-1') + body, flate=True)
            nums = sorted(self.objs)
        for n in nums:
            if n in packed:
                continue
            offsets[n] = len(out)
            out += b'%d 0 obj\n' % n + self.objs[n] + b'\nendobj\n'
        tid = ' /ID [<0123456789abcdef0123456789abcdef> <0123456789abcdef0123456789abcdef>]' if trailer_id else ''
        extra = ' /Root %d 0 R' % root + (' /Info %d 0 R' % info if info else '') + tid
        if objstm:
            xnum = size
            size += 1
            offsets[xnum] = len(out)
            rows = b''
            for n in range(size):
                if n in packed:
                    rows += bytes([2]) + stm.to_bytes(4, 'big') + packed[n].to_bytes(2, 'big')
                elif n in offsets:
                    rows += bytes([1]) + offsets[n].to_bytes(4, 'big') + bytes(2)
                else:
                    rows += bytes([0]) + bytes(4) + bytes([255, 255])
            out += b'%d 0 obj\n' % xnum + self.stream('/Type /XRef /Size %d /W [1 4 2]%s' % (size, extra), rows) + \
                b'\nendobj\n'
            out += b'startxref\n%d\n%%%%EOF\n' % offsets[xnum]
            return bytes(out)
        xref = len(out)
        out += b'xref\n0 %d\n0000000000 65535 f\r\n' % size
        for n in range(1, size):
            if n in offsets:
                out += b'%010d 00000 n\r\n' % offsets[n]
            else:
                out += b'0000000000 65535 f\r\n'
        out += ('trailer\n<< /Size %d%s >>\nstartxref\n%d\n%%%%EOF\n' % (size, extra, xref)).encode('latin-1')
        return bytes(out)


def build(content='0 0 1 rg 72 72 200 100 re f\n', resources='', page_extra='', catalog_extra='', objs=None,
          header=HEADER, objstm=False, trailer_id=True, contents_split=False):
    """One A4 page. objs(pdf, page, catalog) may add objects and return extra
    text for the page and the catalog; %PAGE% in it is the page object."""
    p = Pdf()
    cat = p.reserve()
    pages = p.reserve()
    page = p.reserve()
    if contents_split:
        half = content.find('\n') + 1
        c1 = p.add(Pdf.stream('', content[:half], flate=True))
        c2 = p.add(Pdf.stream('', content[half:], flate=True))
        contents = '[%d 0 R %d 0 R]' % (c1, c2)
    else:
        contents = '%d 0 R' % p.add(Pdf.stream('', content, flate=True))
    more_page, more_cat = (objs(p, page, cat) if objs else ('', ''))
    info = p.add('<< /Title (Test) /Producer (pdfa.py) /CreationDate (D:20261223120000+01\'00\') >>')
    p.add('<< /Type /Page /Parent %d 0 R /MediaBox [0 0 595 842] /Resources << %s >> /Contents %s %s %s >>'
          % (pages, resources, contents, page_extra, more_page), page)
    p.add('<< /Type /Pages /Kids [%d 0 R] /Count 1 >>' % page, pages)
    p.add('<< /Type /Catalog /Pages %d 0 R %s %s >>' % (pages, catalog_extra, more_cat), cat)
    return p.write(cat, info, header=header, objstm=objstm, trailer_id=trailer_id)


def appearance(p, w=100, h=20):
    return p.add(Pdf.stream('/Type /XObject /Subtype /Form /BBox [0 0 %d %d] /Resources << >>' % (w, h),
                            '0.9 g 0 0 %d %d re f\n' % (w, h)))


def type3_font(p):
    glyph = p.add(Pdf.stream('', '500 0 0 0 400 600 d1\n0 0 400 600 re f\n'))
    return p.add('<< /Type /Font /Subtype /Type3 /FontBBox [0 0 400 600] /FontMatrix [0.001 0 0 0.001 0 0] '
                 '/CharProcs << /a %d 0 R >> /Encoding << /Type /Encoding /Differences [97 /a] >> '
                 '/FirstChar 97 /LastChar 97 /Widths [500] /Resources << >> >>' % glyph)


def annots(p, page, cat):
    link = p.add('<< /Type /Annot /Subtype /Link /Rect [72 300 200 320] /Border [0 0 0] '
                 '/A << /S /URI /URI (https://example.com) >> >>')
    note = p.add('<< /Type /Annot /Subtype /Text /Rect [300 300 320 320] /Contents (Note) /F 0 '
                 '/AP << /N %d 0 R /D %d 0 R >> >>' % (appearance(p, 20, 20), appearance(p, 20, 20)))
    hidden = p.add('<< /Type /Annot /Subtype /Square /Rect [72 400 172 420] /F 2 /AP << /N %d 0 R >> >>'
                   % appearance(p))
    return '/Annots [%d 0 R %d 0 R %d 0 R]' % (link, note, hidden), ''


def actions(p, page, cat):
    js = p.add('<< /S /JavaScript /JS (app.alert\\(1\\);) >>')
    launch = p.add('<< /Type /Annot /Subtype /Link /Rect [72 300 200 320] /F 4 '
                   '/A << /S /Launch /F (calc.exe) >> >>')
    goto = p.add('<< /Type /Annot /Subtype /Link /Rect [72 340 200 360] /F 4 '
                 '/A << /S /GoTo /D [%d 0 R /Fit] /Next << /S /JavaScript /JS (1) >> >> >>' % page)
    names = p.add('<< /JavaScript << /Names [(init) %d 0 R] >> >>' % js)
    return ('/Annots [%d 0 R %d 0 R] /AA << /O %d 0 R >>' % (launch, goto, js),
            '/OpenAction %d 0 R /Names %d 0 R /AA << /WC %d 0 R >>' % (js, names, js))


def attachments(p, page, cat):
    ef = p.add(Pdf.stream('/Type /EmbeddedFile', 'hello'))
    fs = p.add('<< /Type /Filespec /F (hello.txt) /EF << /F %d 0 R >> >>' % ef)
    ef2 = p.add(Pdf.stream('/Type /EmbeddedFile /Subtype /text#2Fplain /Params << /Size 5 >>', 'hello'))
    fs2 = p.add('<< /Type /Filespec /UF (<FEFF00E4002E007400780074>) /EF << /UF %d 0 R >> >>' % ef2)
    return '', '/Names << /EmbeddedFiles << /Names [(a.txt) %d 0 R (b.txt) %d 0 R] >> >>' % (fs, fs2)


def form(p, page, cat, ap=True, xfa=None):
    apref = ' /AP << /N %d 0 R >>' % appearance(p) if ap else ''
    field = p.add('<< /FT /Tx /T (name) /V (Muster) /Type /Annot /Subtype /Widget /Rect [72 500 172 520] '
                  '/P %d 0 R /DA (/Helv 10 Tf 0 g)%s /AA << /K << /S /JavaScript /JS (1) >> >> >>' % (page, apref))
    button = p.add('<< /FT /Btn /Ff 65536 /T (send) /Type /Annot /Subtype /Widget /Rect [72 540 172 560] /F 4 '
                   '/P %d 0 R /MK << >> /AP << /N << /Off %d 0 R >> >> /AS /Off '
                   '/A << /S /SubmitForm /F (https://example.com) >> >>' % (page, appearance(p)))
    fields = '[%d 0 R %d 0 R]' % (field, button)
    extra = ''
    if xfa is not None:
        x = p.add(Pdf.stream('', '<xdp:xdp xmlns:xdp="http://ns.adobe.com/xdp/"/>'))
        extra = ' /XFA %d 0 R' % x
        if xfa == 'dynamic':
            fields = '[]'
    acro = p.add('<< /Fields %s /NeedAppearances true /DR << >>%s >>' % (fields, extra))
    if xfa == 'dynamic':
        return '', '/AcroForm %d 0 R' % acro
    return '/Annots [%d 0 R %d 0 R]' % (field, button), '/AcroForm %d 0 R' % acro


def optional_content(p, page, cat):
    a = p.add('<< /Type /OCG /Name (Layer A) >>')
    b = p.add('<< /Type /OCG /Name (Layer B) >>')
    c = p.add('<< /Type /OCG /Name (Layer C) >>')
    return '', ('/OCProperties << /OCGs [%d 0 R %d 0 R %d 0 R] /D << /Order [%d 0 R [%d 0 R]] '
                '/AS [<< /Event /View /Category [/View] /OCGs [%d 0 R] >>] >> '
                '/Configs [<< /Name (Print) >> << /Name (Print) /Order [] >>] >>' % (a, b, c, a, b, a))


# (name, PDF bytes or a file name, whether the lift must succeed); None: from lzw_and_ps()
OLD_XMP = '''<?xpacket begin="\ufeff" id="W5M0MpCehiHzreSzNTczkc9d"?>
<x:xmpmeta xmlns:x="adobe:ns:meta/">
<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
<rdf:Description rdf:about="" xmlns:dc="http://purl.org/dc/elements/1.1/">
<dc:language><rdf:Bag><rdf:li>de-DE</rdf:li><rdf:li>en</rdf:li></rdf:Bag></dc:language>
<dc:date><rdf:Seq><rdf:li>2016-01-19</rdf:li></rdf:Seq></dc:date>
</rdf:Description>
<rdf:Description rdf:about="" xmlns:pdfuaid="http://www.aiim.org/pdfua/ns/id/" pdfuaid:part="1"/>
<rdf:Description rdf:about="" xmlns:my="urn:example:mine">
<my:Archive>4711</my:Archive>
</rdf:Description>
</rdf:RDF>
</x:xmpmeta>
<?xpacket end="w"?>'''


def old_xmp(p, page, cat):
    """An XMP packet with languages and the PDF/UA identification (kept) and
    properties PDF/A does not know (dropped); a tagged PDF"""
    meta = p.add(Pdf.stream('/Type /Metadata /Subtype /XML', OLD_XMP.encode('utf-8')))
    return '', '/Metadata %d 0 R /MarkInfo << /Marked true >> /Lang (de-DE)' % meta


def cases():
    def with_type3():
        p = Pdf()
        cat, pages, page = p.reserve(), p.reserve(), p.reserve()
        font = type3_font(p)
        content = p.add(Pdf.stream('', 'BT /T3 24 Tf 72 700 Td (aaa) Tj ET\n', flate=True))
        p.add('<< /Type /Page /Parent %d 0 R /MediaBox [0 0 595 842] /Resources << /Font << /T3 %d 0 R >> >> '
              '/Contents %d 0 R >>' % (pages, font, content), page)
        p.add('<< /Type /Pages /Kids [%d 0 R] /Count 1 >>' % page, pages)
        p.add('<< /Type /Catalog /Pages %d 0 R >>' % pages, cat)
        return p.write(cat)

    def with_xobjects():
        p = Pdf()
        cat, pages, page = p.reserve(), p.reserve(), p.reserve()
        img = p.add(Pdf.stream('/Type /XObject /Subtype /Image /Width 2 /Height 1 /ColorSpace /DeviceRGB '
                               '/BitsPerComponent 8 /Interpolate true', b'\xff\x00\x00\x00\x00\xff'))
        gs = p.add('<< /Type /ExtGState /TR /Identity /HTP [0 0] /CA 0.5 >>')
        # a form without resources of its own: it uses those of the page
        fx = p.add(Pdf.stream('/Type /XObject /Subtype /Form /BBox [0 0 300 300] /OPI << /1.3 << >> >>',
                              'q /GS1 gs 200 0 0 100 0 0 cm /Im1 Do Q\n'))
        content = p.add(Pdf.stream('', 'q 1 0 0 1 72 400 cm /Fm1 Do Q\n', flate=True))
        p.add('<< /Type /Page /Parent %d 0 R /MediaBox [0 0 595 842] /Resources << /XObject << /Im1 %d 0 R '
              '/Fm1 %d 0 R >> /ExtGState << /GS1 %d 0 R >> >> /Contents %d 0 R >>' % (pages, img, fx, gs, content),
              page)
        p.add('<< /Type /Pages /Kids [%d 0 R] /Count 1 >>' % page, pages)
        p.add('<< /Type /Catalog /Pages %d 0 R >>' % pages, cat)
        return p.write(cat)

    def with_intent():
        p = Pdf()
        cat, pages, page = p.reserve(), p.reserve(), p.reserve()
        icc = p.add(Pdf.stream('/N 3', SRGB_ICC))
        content = p.add(Pdf.stream('', '1 0 0 rg 72 72 100 100 re f\n'))
        p.add('<< /Type /Page /Parent %d 0 R /MediaBox [0 0 595 842] /Resources << >> /Contents %d 0 R >>'
              % (pages, content), page)
        p.add('<< /Type /Pages /Kids [%d 0 R] /Count 1 >>' % page, pages)
        p.add('<< /Type /Catalog /Pages %d 0 R /OutputIntents [<< /Type /OutputIntent /S /GTS_PDFX '
              '/OutputConditionIdentifier (sRGB) /DestOutputProfile %d 0 R >>] >>' % (pages, icc), cat)
        return p.write(cat)

    helv = '/Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >> >>'
    return [
        ('plain page, no ID, no XMP', build(trailer_id=False, contents_split=True), True),
        ('xref stream and object stream', build(objs=annots, objstm=True), True),
        ('annotations: no print flag, hidden, D appearance', build(objs=annots), True),
        ('actions: JavaScript, Launch, AA', build(objs=actions), True),
        ('embedded files without relationship and MIME type', build(objs=attachments), True),
        ('form: NeedAppearances, field actions', build(objs=form), True),
        ('form: field without appearance', build(objs=lambda p, pg, c: form(p, pg, c, ap=False)), False),
        ('form: static XFA', build(objs=lambda p, pg, c: form(p, pg, c, xfa='static')), True),
        ('form: dynamic XFA', build(objs=lambda p, pg, c: form(p, pg, c, xfa='dynamic')), False),
        ('optional content: names, AS, order', build(objs=optional_content), True),
        ('XObjects: interpolation, OPI, inherited resources, transfer', with_xobjects(), True),
        ('Type 3 font', with_type3(), True),
        ('existing PDF/X output intent', with_intent(), True),
        ('font not embedded', build('BT /F1 12 Tf 72 700 Td (Hello) Tj ET\n', helv), False),
        ('font not embedded, invisible text', build('BT 3 Tr /F1 12 Tf 72 700 Td (Hello) Tj ET\n', helv), True),
        ('CMYK colours', build('0 0 0 1 k 72 72 100 100 re f\n'), False),
        ('LZW image', None, False),
        ('PostScript XObject', None, False),
        ('undefined operator', build('72 72 100 100 re f 1 2 foo\n'), False),
        ('header without binary comment', build(header=b'%PDF-1.4\n'), False),
        ('Apache FOP 1.0 (corpus)', FOP, True),
        ('old XMP: languages and PDF/UA kept, the rest dropped', build(objs=old_xmp), True,
         ['<rdf:li>de-DE</rdf:li><rdf:li>en</rdf:li>', '<pdfuaid:part>1</pdfuaid:part>', '!my:Archive',
          '!<dc:date>']),
    ]


def lzw_and_ps():
    """An LZW image and a PostScript XObject, in PDFs of their own"""
    out = {}
    for key, d, body in (('LZW image', '/Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceGray '
                          '/BitsPerComponent 8 /Filter /LZWDecode', b'\x80\x0b\x60\x50\x20\x0c\x0c\x85\x01'),
                         ('PostScript XObject', '/Type /XObject /Subtype /PS', b'0 0 moveto')):
        p = Pdf()
        cat, pages, page = p.reserve(), p.reserve(), p.reserve()
        x = p.add(Pdf.stream(d, body))
        name = 'Im1' if key == 'LZW image' else 'PS1'
        content = p.add(Pdf.stream('', 'q 10 0 0 10 72 72 cm /%s Do Q\n' % name))
        p.add('<< /Type /Page /Parent %d 0 R /MediaBox [0 0 595 842] /Resources << /XObject << /%s %d 0 R >> >> '
              '/Contents %d 0 R >>' % (pages, name, x, content), page)
        p.add('<< /Type /Pages /Kids [%d 0 R] /Count 1 >>' % page, pages)
        p.add('<< /Type /Catalog /Pages %d 0 R >>' % pages, cat)
        out[key] = p.write(cat)
    return out


# ---------------------------------------------------------------------------
# Running
# ---------------------------------------------------------------------------

def verapdf_cmd():
    exe = os.environ.get('VERAPDF') or shutil.which('verapdf') or shutil.which('verapdf.bat')
    if not exe:
        return None
    if exe.lower().endswith('.bat'):
        return ['cmd', '/c', exe]
    return [exe]


def verapdf(cmd, files):
    """{file: [failed rules]} for PDF/A-3b"""
    p = subprocess.run(cmd + ['--flavour', '3b', '--format', 'xml', '--maxfailuresdisplayed', '1'] + files,
                       capture_output=True)
    if not p.stdout.strip():
        sys.exit('veraPDF failed: ' + p.stderr.decode('utf-8', 'replace').strip())
    root = ET.fromstring(p.stdout)
    res = {}
    for job in root.iter('job'):
        name = job.findtext('item/name')
        rep = job.find('.//validationReport')
        if rep is None:
            res[name] = ['veraPDF could not check the file']
            continue
        res[name] = ['%s-%s %s' % (r.get('clause'), r.get('testNumber'), (r.findtext('description') or '')[:100])
                     for r in rep.iter('rule') if r.get('status') == 'failed']
    return res


def lift(src, out):
    p = subprocess.run([EXE, 'embed', src, XML, '--pdfa', '-o', out, '-f'], capture_output=True, timeout=120)
    msgs = [l.strip() for l in p.stderr.decode('utf-8', 'replace').splitlines() if l.strip()]
    return p.returncode, msgs


def main():
    global SRGB_ICC
    args = sys.argv[1:]
    update = '--update' in args
    keep = None
    if '--keep' in args:
        keep = args[args.index('--keep') + 1]
        args.remove('--keep')
        args.remove(keep)
    files = [a for a in args if not a.startswith('--')]
    if not os.path.isfile(EXE):
        sys.exit('missing %s - run build.bat first' % EXE)
    if not os.path.isfile(XML):
        sys.exit('missing test data - run tools/fetch-testdata.sh first')
    vp = verapdf_cmd()
    work = keep or tempfile.mkdtemp(prefix='abdecker-pdfa-')
    os.makedirs(work, exist_ok=True)
    lines, written = [], {}
    try:
        if files:
            todo = [(f, f, True, []) for f in files]
        else:
            # the sRGB profile as the tool writes it, for the case with an existing output intent
            src = os.path.join(work, 'icc-source.pdf')
            with open(src, 'wb') as h:
                h.write(build())
            lift(src, os.path.join(work, 'icc.pdf'))
            data = open(os.path.join(work, 'icc.pdf'), 'rb').read()
            i = data.rfind(b'<< /N 3 /Length ')
            n = int(data[i + 16:data.index(b' ', i + 16)])
            j = data.index(b'stream\n', i) + 7
            SRGB_ICC = data[j:j + n]
            extra = lzw_and_ps()
            todo = [(c[0], extra[c[0]] if c[1] is None else c[1], c[2], c[3] if len(c) > 3 else [])
                    for c in cases()]
        for i, (name, data, ok, wanted) in enumerate(todo):
            if isinstance(data, bytes):
                src = os.path.join(work, 'in-%02d.pdf' % (i + 1))
                with open(src, 'wb') as h:
                    h.write(data)
            else:
                src = data
            out = os.path.join(work, 'out-%02d.pdf' % (i + 1))
            if os.path.exists(out):
                os.remove(out)
            code, msgs = lift(src, out)
            lines += ['== ' + name, 'exit: %d' % code]
            lines += ['  ' + m.replace(out, '$OUT') for m in msgs if not m.startswith('Saved as')]
            if (code == 0) != ok:
                lines.append('  !! expected the lift to %s' % ('succeed' if ok else 'be refused'))
            if code == 0:
                written[out] = name
                # what the new XMP packet must ('!': must not) contain; the old one
                # stays in the bytes of the original
                result = open(out, 'rb').read().decode('latin-1')
                result = result[result.rfind('<?xpacket begin'):]
                for w in wanted:
                    there = w.lstrip('!') in result
                    if there != (not w.startswith('!')):
                        lines.append('  !! %s %s' % ('missing:' if w[0] != '!' else 'still there:', w.lstrip('!')))
                    else:
                        lines.append('  %s %s' % ('has' if w[0] != '!' else 'has no', w.lstrip('!')))
        failures = []
        if vp and written:
            res = verapdf(vp, list(written))
            for out, name in written.items():
                key = next((k for k in res if os.path.normcase(os.path.abspath(k)) ==
                            os.path.normcase(os.path.abspath(out))), None)
                rules = res.get(key, ['no result from veraPDF'])
                if rules:
                    failures.append('%s (%s):\n    %s' % (name, os.path.basename(out), '\n    '.join(rules)))
    finally:
        if not keep:
            shutil.rmtree(work, ignore_errors=True)
    if files:
        print('\n'.join(lines))
    status = 0
    if not vp:
        print('veraPDF not found (VERAPDF or PATH): the PDF/A check of the results is skipped')
    elif failures:
        print('veraPDF: NOT PDF/A-3b:\n  ' + '\n  '.join(failures))
        status = 1
    else:
        print('veraPDF: all %d lifted PDFs pass as PDF/A-3b' % len(written))
    if files:
        sys.exit(status)
    text = '\n'.join(lines) + '\n'
    if update:
        with open(GOLDEN, 'w', encoding='utf-8', newline='\n') as h:
            h.write(text)
        print('%d cases, reference updated: %s' % (len(todo), GOLDEN))
        sys.exit(status)
    golden = open(GOLDEN, encoding='utf-8').read() if os.path.isfile(GOLDEN) else ''
    if text == golden:
        if os.path.isfile(ACTUAL):
            os.remove(ACTUAL)
        print('%d cases, all match the reference' % len(todo))
        sys.exit(status)
    with open(ACTUAL, 'w', encoding='utf-8', newline='\n') as h:
        h.write(text)
    import difflib
    diff = list(difflib.unified_diff(golden.splitlines(), text.splitlines(), 'pdfa.txt', 'pdfa.actual.txt',
                                     lineterm='', n=1))
    print('\n'.join(diff[:200]))
    print('%d cases, DIFFERENCES to the reference (see %s; --update accepts)' % (len(todo), ACTUAL))
    sys.exit(1)


if __name__ == '__main__':
    main()
