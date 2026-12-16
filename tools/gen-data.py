#!/usr/bin/env python3
"""Generates the data the rule checker needs.

1. data/codelists.txt  - code lists, extracted from the official EN 16931
   validation artefacts (CEN, EUPL 1.2; only the code values are taken).
   Only regenerated when testdata/rules exists (tools/fetch-testdata.sh).
2. source/abdecker.rules.inc - Pascal constants built from data/rules.txt and
   data/codelists.txt. Also checks that every rule ID used in
   source/abdecker.check.pas is defined in data/rules.txt.
   source/abdecker.texts.pas - the texts of the check report: group, hint and
   the German and English text for a reader of every rule (data/rules.txt)
   and of the messages of reading a file (data/messages.txt), the hints and
   phrases (data/texts-de.txt, data/texts-en.txt). A unit of its
   own with a UTF-8 BOM, so both compilers read the umlauts as UTF-8.

3. cli/openapi.inc - the OpenAPI description of "abdecker serve"
   (data/openapi.json) as a Pascal string constant, served at /openapi.json.

The data files are language neutral, so a port (e.g. Go) can use them too.
Run:  python tools/gen-data.py
"""
import html
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RULES_DIR = os.path.join(ROOT, 'testdata', 'rules')
CODELISTS = os.path.join(ROOT, 'data', 'codelists.txt')
RULES = os.path.join(ROOT, 'data', 'rules.txt')
INC = os.path.join(ROOT, 'source', 'abdecker.rules.inc')
CHECK = os.path.join(ROOT, 'source', 'abdecker.check.pas')
MESSAGES = os.path.join(ROOT, 'data', 'messages.txt')
TEXTS_DE = os.path.join(ROOT, 'data', 'texts-de.txt')
TEXTS_EN = os.path.join(ROOT, 'data', 'texts-en.txt')
TEXTS = os.path.join(ROOT, 'source', 'abdecker.texts.pas')
GROUPS = ('tax', 'amounts', 'payment', 'authority', 'form', 'file')
OPENAPI = os.path.join(ROOT, 'data', 'openapi.json')
OPENAPI_INC = os.path.join(ROOT, 'cli', 'openapi.inc')


def read(p):
    with open(p, encoding='utf-8') as f:
        return f.read()


def asserts(path):
    """rule id -> test expression (params resolved where possible)"""
    s = read(path)
    params = {n: html.unescape(v) for n, v in re.findall(r'<param\s+name="([^"]+)"\s+value="([^"]*)"', s)}
    out = {}
    for a in re.finditer(r'<assert([^>]*)>', s):
        at = a.group(1)
        i = re.search(r'id="([^"]+)"', at)
        t = re.search(r'test="([^"]*)"', at)
        if i and t:
            test = html.unescape(t.group(1))
            if test.startswith('$') and test[1:] in params:
                test = params[test[1:]]
            out[i.group(1)] = test
    for n, v in params.items():
        out.setdefault(n, v)
    return out


def lists_in(test):
    found = [c.split() for c in re.findall(r"contains\(\s*'\s*([^']+?)\s*'", test)]
    mimes = re.findall(r"@mimeCode\s*=\s*'([^']+)'", test)
    if mimes:
        found.append(mimes)
    return found


def extract_codelists():
    ubl = {}
    ubl.update(asserts(os.path.join(RULES_DIR, 'en16931-ubl/schematron/codelist/EN16931-UBL-codes.sch')))
    ubl.update(asserts(os.path.join(RULES_DIR, 'en16931-ubl/schematron/UBL/EN16931-UBL-model.sch')))
    cii = {}
    cii.update(asserts(os.path.join(RULES_DIR, 'en16931-cii/schematron/codelist/EN16931-CII-codes.sch')))
    cii.update(asserts(os.path.join(RULES_DIR, 'en16931-cii/schematron/CII/EN16931-CII-model.sch')))

    def one(src, rid, idx=0):
        ls = lists_in(src.get(rid, ''))
        if not ls:
            sys.exit('no code list in ' + rid)
        return ls[idx]

    def same(name, a, b):
        if sorted(set(a)) != sorted(set(b)):
            print('note: %s differs between UBL and CII: +UBL %s +CII %s' % (
                name, sorted(set(a) - set(b))[:10], sorted(set(b) - set(a))[:10]))
        return sorted(set(a) | set(b))

    lists = {
        'UNTDID1001-INVOICE': one(ubl, 'BR-CL-01', 0),
        'UNTDID1001-CREDITNOTE': one(ubl, 'BR-CL-01', 1),
        'UNTDID1001-CII': one(cii, 'BR-CL-01'),
        'ISO4217': same('ISO4217', one(ubl, 'BR-CL-04'), one(cii, 'BR-CL-04')),
        'UNTDID2005': one(ubl, 'BR-CL-06'),
        'UNTDID1153': same('UNTDID1153', one(ubl, 'BR-CL-07'), one(cii, 'BR-CL-07')),
        'UNTDID4451': one(ubl, 'BR-CL-08'),
        'ISO6523': same('ISO6523', one(ubl, 'BR-CL-11'), one(cii, 'BR-CL-11')),
        'UNTDID7143': same('UNTDID7143', one(ubl, 'BR-CL-13'), one(cii, 'BR-CL-13')),
        'ISO3166': same('ISO3166', one(ubl, 'BR-CL-14'), one(cii, 'BR-CL-14')),
        'UNTDID4461': same('UNTDID4461', one(ubl, 'BR-CL-16'), one(cii, 'BR-CL-16')),
        'UNTDID5305': same('UNTDID5305', one(ubl, 'BR-CL-17'), one(cii, 'BR-CL-17')),
        'UNTDID5189': same('UNTDID5189', one(ubl, 'BR-CL-19'), one(cii, 'BR-CL-19')),
        'UNTDID7161': same('UNTDID7161', one(ubl, 'BR-CL-20'), one(cii, 'BR-CL-20')),
        'VATEX': same('VATEX', one(ubl, 'BR-CL-22'), one(cii, 'BR-CL-22')),
        'UNECE-REC20': same('UNECE-REC20', one(ubl, 'BR-CL-23'), one(cii, 'BR-CL-23')),
        'MIME': same('MIME', one(ubl, 'BR-CL-24'), one(cii, 'BR-CL-24')),
        'EAS': same('EAS', one(ubl, 'BR-CL-25'), one(cii, 'BR-CL-25')),
        'VAT-PREFIX': one(ubl, 'BR-CO-09'),
    }
    with open(CODELISTS, 'w', encoding='utf-8', newline='\n') as f:
        f.write('# Code lists for the plausibility check. Generated by tools/gen-data.py from the\n')
        f.write('# EN 16931 validation artefacts of CEN (github.com/ConnectingEurope/eInvoicing-EN16931,\n')
        f.write('# EUPL 1.2). Only the code values are taken. Format: [NAME] followed by codes.\n')
        for name in sorted(lists):
            codes = sorted(set(lists[name]), key=lambda c: c.encode())
            f.write('\n[%s]\n' % name)
            for i in range(0, len(codes), 16):
                f.write(' '.join(codes[i:i + 16]) + '\n')
    print('written', CODELISTS, '(%d lists)' % len(lists))


def read_codelists():
    lists, cur = {}, None
    for line in read(CODELISTS).splitlines():
        line = line.strip()
        if not line or line.startswith('#'):
            continue
        m = re.match(r'\[(.+)\]$', line)
        if m:
            cur = m.group(1)
            lists[cur] = []
        else:
            lists[cur].extend(line.split())
    return lists


def read_rules():
    rules = []
    for n, line in enumerate(read(RULES).splitlines(), 1):
        if not line.strip() or line.startswith('#'):
            continue
        parts = line.split('\t')
        if len(parts) != 5 or parts[1] not in ('error', 'warning', 'info') or parts[2] not in GROUPS:
            sys.exit('%s:%d: expected ID<TAB>error|warning|info<TAB>group<TAB>hint<TAB>text' % (RULES, n))
        rules.append(parts)
    ids = [r[0] for r in rules]
    dup = sorted({i for i in ids if ids.count(i) > 1})
    if dup:
        sys.exit('duplicate rule ids: %s' % dup)
    return rules


def pas(s):
    return "'" + s.replace("'", "''") + "'"


def write_inc(rules, lists):
    rules = sorted(rules, key=lambda r: r[0].encode())
    sev = {'error': 'abError', 'warning': 'abWarning', 'info': 'abInfo'}
    o = ['{ Generated by tools/gen-data.py from data/rules.txt and data/codelists.txt.',
         '  Do not edit. }', '', 'const']
    o.append('  RuleTable: array[0..%d] of TRuleInfo = (' % (len(rules) - 1))
    for k, (i, s, _g, _h, t) in enumerate(rules):
        o.append('    (ID: %s; Severity: %s; Text: %s)%s' % (
            pas(i), sev[s], pas(t), ',' if k < len(rules) - 1 else ''))
    o.append('  );')
    for name in sorted(lists):
        codes = sorted(set(lists[name]), key=lambda c: c.encode())
        ident = 'CL_' + re.sub(r'[^A-Za-z0-9]', '_', name).upper()
        o.append('')
        o.append('  %s: array[0..%d] of string = (' % (ident, len(codes) - 1))
        for k in range(0, len(codes), 12):
            chunk = ', '.join(pas(c) for c in codes[k:k + 12])
            o.append('    ' + chunk + (',' if k + 12 < len(codes) else ''))
        o.append('  );')
    with open(INC, 'w', encoding='utf-8', newline='\n') as f:
        f.write('\n'.join(o) + '\n')
    print('written', INC, '(%d rules, %d code lists)' % (len(rules), len(lists)))


def check_usage(rules):
    if not os.path.exists(CHECK):
        return
    # literal IDs; category rules are built from a prefix (e.g. 'BR-S' + '-01')
    used = {u for u in re.findall(r"'((?:BR|PEPPOL)-[A-Za-z0-9-]+)'", read(CHECK)) if re.search(r'\d', u)}
    for prefix in re.findall(r"'(BR-[A-Z]+)'", read(CHECK)):
        used |= {r[0] for r in rules if re.match(re.escape(prefix) + r'-\d+$', r[0])}
    defined = {r[0] for r in rules}
    missing = sorted(used - defined)
    if missing:
        sys.exit('rule ids used in abdecker.check.pas but not in data/rules.txt: %s' % missing)
    unused = sorted(defined - used)
    if unused:
        print('note: rules defined but not used:', ' '.join(unused))


def read_sections(path):
    """[section] followed by key<TAB>text lines -> {section: {key: text}}"""
    out, cur = {}, None
    for n, line in enumerate(read(path).splitlines(), 1):
        if not line.strip() or line.startswith('#'):
            continue
        m = re.match(r'\[(.+)\]$', line)
        if m:
            cur = out.setdefault(m.group(1), {})
            continue
        parts = line.split('\t')
        if cur is None or len(parts) != 2 or not parts[1].strip():
            sys.exit('%s:%d: expected key<TAB>text in a [section]' % (path, n))
        if parts[0] in cur:
            sys.exit('%s:%d: %s given twice' % (path, n, parts[0]))
        cur[parts[0]] = parts[1]
    return out


def read_messages():
    msgs = []
    for n, line in enumerate(read(MESSAGES).splitlines(), 1):
        if not line.strip() or line.startswith('#'):
            continue
        parts = line.split('\t')
        if len(parts) != 3 or parts[1] not in GROUPS:
            sys.exit('%s:%d: expected CODE<TAB>group<TAB>hint' % (MESSAGES, n))
        msgs.append(parts)
    return msgs


def pas_long(s):
    # Delphi: a string literal has at most 255 characters
    parts = [s[i:i + 200] for i in range(0, len(s), 200)] or ['']
    return ' + '.join(pas(p) for p in parts)


def write_texts(rules):
    de, en = read_sections(TEXTS_DE), read_sections(TEXTS_EN)
    msgs = read_messages()
    hints_de, hints_en = de.get('hints', {}), en.get('hints', {})
    if set(hints_de) != set(hints_en):
        sys.exit('hints differ between texts-de and texts-en: %s' % sorted(set(hints_de) ^ set(hints_en)))
    ph_de, ph_en = de.get('phrases', {}), en.get('phrases', {})
    if set(ph_de) != set(ph_en):
        sys.exit('phrases differ between texts-de and texts-en: %s' % sorted(set(ph_de) ^ set(ph_en)))
    for k in ph_de:
        if ph_de[k].count('%s') != ph_en[k].count('%s'):
            sys.exit('phrase %s: placeholders differ' % k)
    for g in GROUPS:
        if 'group.' + g not in ph_de:
            sys.exit('phrase group.%s missing' % g)

    codes = []
    for lang, texts in (('German', de), ('English', en)):
        known = {r[0] for r in rules}
        extra = sorted(set(texts.get('rules', {})) - known)
        if extra:
            sys.exit('%s texts for unknown rules: %s' % (lang, extra))
        extra = sorted(set(texts.get('messages', {})) - {m[0] for m in msgs})
        if extra:
            sys.exit('%s texts for messages not in data/messages.txt: %s' % (lang, extra))
    rules_de, rules_en = de.get('rules', {}), en.get('rules', {})
    for i, _s, g, h, t in rules:
        if i not in rules_de:
            sys.exit('no German text for rule %s' % i)
        if i not in rules_en:
            sys.exit('no English text for rule %s' % i)
        fields = ', '.join(dict.fromkeys(re.findall(r'\b(B[TG]-\d+(?:-\d+)?)', t)))
        codes.append((i, g, h, rules_de[i], rules_en[i], fields))
    msgs_de, msgs_en = de.get('messages', {}), en.get('messages', {})
    for c, g, h in msgs:
        if c not in msgs_de:
            sys.exit('no German text for message %s' % c)
        if c not in msgs_en:
            sys.exit('no English text for message %s' % c)
        if msgs_de[c].count('%s') != msgs_en[c].count('%s'):
            sys.exit('message %s: placeholders differ' % c)
        codes.append((c, g, h, msgs_de[c], msgs_en[c], ''))
    for c in codes:
        if c[2] != '-' and c[2] not in hints_de:
            sys.exit('%s: unknown hint %s' % (c[0], c[2]))
    unused = sorted(set(hints_de) - {c[2] for c in codes})
    if unused:
        print('note: hints not used:', ' '.join(unused))
    codes.sort(key=lambda c: c[0].encode())
    ids = [c[0] for c in codes]
    if len(ids) != len(set(ids)):
        sys.exit('a message code is also a rule ID')

    o = ['{ Generated by tools/gen-data.py from data/rules.txt, data/messages.txt,',
         '  data/texts-de.txt and data/texts-en.txt. Do not edit. }', '',
         'unit abdecker.texts;', '',
         '{ abdecker - texts of the check report (internal). Sorted by code or key',
         '  (ordinal), for a binary search. }', '',
         '{$IFDEF FPC}', '  {$MODE DELPHI}', '  {$H+}', '{$ENDIF}', '',
         'interface', '', 'type',
         '  TAbCodeText = record',
         '    Code: string;    // rule ID or message code',
         "    Group: string;   // 'tax', 'amounts', 'payment', 'authority', 'form', 'file'",
         "    Hint: string;    // key in HintTexts; '' = none",
         '    De: string;      // German text; messages: %s as in TAbMessage.Text',
         '    En: string;      // English text, as De',
         "    Fields: string;  // business terms of the rule, e.g. 'BT-1'",
         '  end;', '',
         '  TAbKeyText = record',
         '    Key: string;',
         '    De: string;',
         '    En: string;',
         '  end;', '', 'const']
    o.append('  CodeTexts: array[0..%d] of TAbCodeText = (' % (len(codes) - 1))
    for k, (c, g, h, t, te, f) in enumerate(codes):
        o.append('    (Code: %s; Group: %s; Hint: %s; De: %s; En: %s; Fields: %s)%s' % (
            pas(c), pas(g), pas('' if h == '-' else h), pas_long(t), pas_long(te), pas(f),
            ',' if k < len(codes) - 1 else ''))
    o.append('  );')
    for name, d_de, d_en in (('HintTexts', hints_de, hints_en), ('PhraseTexts', ph_de, ph_en)):
        keys = sorted(d_de, key=lambda k: k.encode())
        o.append('')
        o.append('  %s: array[0..%d] of TAbKeyText = (' % (name, len(keys) - 1))
        for k, key in enumerate(keys):
            o.append('    (Key: %s; De: %s; En: %s)%s' % (
                pas(key), pas_long(d_de[key]), pas_long(d_en[key]), ',' if k < len(keys) - 1 else ''))
        o.append('  );')
    o += ['', 'implementation', '', 'end.']
    with open(TEXTS, 'w', encoding='utf-8-sig', newline='\n') as f:
        f.write('\n'.join(o) + '\n')
    print('written', TEXTS, '(%d codes, %d hints, %d phrases)' % (len(codes), len(hints_de), len(ph_de)))


def write_openapi_inc():
    import json
    text = read(OPENAPI)
    json.loads(text)  # must be valid JSON
    if any(ord(c) > 126 for c in text):
        sys.exit('%s: ASCII only, please (use \\uXXXX)' % OPENAPI)
    o = ['{ Generated by tools/gen-data.py from data/openapi.json. Do not edit. }', '',
         'const', '  OpenApiJson =']
    lines = text.rstrip('\n').split('\n')
    for k, line in enumerate(lines):
        # Delphi: a string literal has at most 255 characters
        parts = [line[i:i + 200] for i in range(0, len(line), 200)] or ['']
        expr = ' + '.join(pas(p) for p in parts)
        o.append('    ' + expr + (' + #10 +' if k < len(lines) - 1 else ';'))
    with open(OPENAPI_INC, 'w', encoding='utf-8', newline='\n') as f:
        f.write('\n'.join(o) + '\n')
    print('written', OPENAPI_INC, '(%d lines)' % len(lines))


if __name__ == '__main__':
    if os.path.isdir(RULES_DIR):
        extract_codelists()
    all_rules = read_rules()
    check_usage(all_rules)
    write_inc(all_rules, read_codelists())
    write_texts(all_rules)
    write_openapi_inc()
