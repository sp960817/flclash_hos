#!/usr/bin/env python3
"""Generate ArkTS localization tables from FlClash v0.9.7 lib/l10n/l10n_*.dart.

Usage: python3 tools/gen_l10n.py <flclash_checkout> <out_dir>

Outputs:
  <out_dir>/services/l10n/<LOC>_<n>.ets   data chunks (arrays of "key\x01template")
  <out_dir>/services/l10n/Keys.ets        typed key constants (class K)

Template syntax understood by services/Strings.ets:
  {0} {1} ...          positional argument
  {{  }}  \\|            literal { } |
  {?N|one=...|other=...}  plural select on argument N (categories: zero one two few many other)
"""
import json
import os
import re
import sys

LOCALES = ['en', 'es', 'fr', 'ja', 'ko', 'ru', 'zh']
CHUNK = 400


def parse_params(text):
    names = []
    text = text.strip()
    if not text:
        return names
    for part in text.split(','):
        toks = part.strip().split()
        if len(toks) < 2:
            raise ValueError('bad param: ' + part)
        names.append(toks[-1])
    return names


class Scanner:
    def __init__(self, s, pos=0):
        self.s = s
        self.pos = pos

    def ws(self):
        while self.pos < len(self.s) and self.s[self.pos] in ' \t\r\n':
            self.pos += 1

    def peek(self):
        return self.s[self.pos] if self.pos < len(self.s) else ''

    def expect(self, ch):
        if not self.s.startswith(ch, self.pos):
            raise ValueError('expected %r at %d: %r' % (ch, self.pos, self.s[self.pos:self.pos + 40]))
        self.pos += len(ch)

    def read_string_pieces(self, until):
        """Reads one or more adjacent Dart string literals, returns list of
        ('lit', text) / ('arg', name). Stops (without consuming) at `until`."""
        pieces = []
        while True:
            self.ws()
            if self.peek() == "'":
                pieces.extend(self.read_literal())
            else:
                break
        if not pieces:
            raise ValueError('no string literal at %d: %r' % (self.pos, self.s[self.pos:self.pos + 60]))
        return pieces

    def read_literal(self):
        out = []
        assert self.peek() == "'"
        self.pos += 1
        lit = []
        while True:
            c = self.s[self.pos]
            if c == "'":
                self.pos += 1
                break
            if c == '\\':
                n = self.s[self.pos + 1]
                if n == 'n':
                    lit.append('\n')
                elif n == 't':
                    lit.append('\t')
                elif n == 'r':
                    lit.append('\r')
                elif n == "'":
                    lit.append("'")
                elif n == '"':
                    lit.append('"')
                elif n == '\\':
                    lit.append('\\')
                elif n == '$':
                    lit.append('$')
                elif n == 'u':
                    m = re.match(r'\{([0-9a-fA-F]+)\}|([0-9a-fA-F]{4})', self.s[self.pos + 2:])
                    if not m:
                        raise ValueError('bad \\u escape')
                    code = m.group(1) or m.group(2)
                    lit.append(chr(int(code, 16)))
                    self.pos += 2 + len(m.group(0))
                    continue
                else:
                    raise ValueError('unknown escape \\' + n)
                self.pos += 2
                continue
            if c == '$':
                if lit:
                    out.append(('lit', ''.join(lit)))
                    lit = []
                if self.s[self.pos + 1] == '{':
                    end = self.s.index('}', self.pos)
                    inner = self.s[self.pos + 2:end].strip()
                    self.pos = end + 1
                    if not re.fullmatch(r'[A-Za-z_][A-Za-z0-9_]*', inner):
                        raise ValueError('complex interpolation: ' + inner)
                    out.append(('arg', inner))
                else:
                    m = re.match(r'[A-Za-z_][A-Za-z0-9_]*', self.s[self.pos + 1:])
                    if not m:
                        raise ValueError('bad $ interpolation at %d' % self.pos)
                    out.append(('arg', m.group(0)))
                    self.pos += 1 + len(m.group(0))
                continue
            lit.append(c)
            self.pos += 1
        if lit:
            out.append(('lit', ''.join(lit)))
        return out

    def read_plural_logic(self):
        """self.pos at 'intl.Intl.pluralLogic('. Returns (count_expr, {cat: pieces})."""
        self.expect('intl.Intl.pluralLogic(')
        # count expr up to comma at depth 0
        depth = 0
        start = self.pos
        while True:
            c = self.s[self.pos]
            if c == '(':
                depth += 1
            elif c == ')':
                if depth == 0:
                    break
                depth -= 1
            elif c == ',' and depth == 0:
                break
            self.pos += 1
        count_expr = self.s[start:self.pos].strip()
        self.expect(',')
        cats = {}
        while True:
            self.ws()
            if self.peek() == ')':
                self.pos += 1
                break
            m = re.match(r'([A-Za-z_]\w*)\s*:\s*', self.s[self.pos:])
            if not m:
                raise ValueError('bad plural arg at %d' % self.pos)
            key = m.group(1)
            self.pos += len(m.group(0))
            if key == 'locale':
                self.ws()
                self.expect('localeName')
            else:
                cats[key] = self.read_string_pieces(',)')
            self.ws()
            if self.peek() == ',':
                self.pos += 1
        return count_expr, cats


def esc_lit(text):
    return text.replace('\\', '\\\\').replace('{', '{{').replace('}', '}}').replace('|', '\\|')


def to_template(pieces, params):
    out = []
    for kind, val in pieces:
        if kind == 'lit':
            out.append(esc_lit(val))
        else:
            if val not in params:
                raise ValueError('unknown interpolation $%s (params %r)' % (val, params))
            out.append('{%d}' % params.index(val))
    return ''.join(out)


def parse_getter(expr_src, params):
    sc = Scanner(expr_src)
    pieces = sc.read_string_pieces(';')
    return to_template(pieces, params)


def parse_method(params_src, body_src):
    params = parse_params(params_src)
    body = body_src.strip()
    if 'pluralLogic' in body:
        m = re.match(r'String _temp0 = ', body)
        if not m:
            raise ValueError('unexpected plural body: ' + body[:80])
        sc = Scanner(body, m.end())
        count_expr, cats = sc.read_plural_logic()
        sc.ws()
        sc.expect(';')
        sc.ws()
        # return EXPR;
        if not body.startswith('return ', sc.pos):
            raise ValueError('expected return: ' + body[sc.pos:sc.pos + 40])
        sc.pos += len('return ')
        ret_pieces = sc.read_string_pieces(';')
        # build plural token
        count_param = count_expr.strip()
        if count_param not in params:
            raise ValueError('plural count not a param: ' + count_param)
        order = ['zero', 'one', 'two', 'few', 'many', 'other']
        parts = []
        for cat in order:
            if cat in cats:
                parts.append(cat + '=' + to_template(cats[cat], params))
        if 'other' not in cats:
            raise ValueError('plural without other: ' + body[:80])
        plural_token = '{?%d|%s}' % (params.index(count_param), '|'.join(parts))
        out = []
        for kind, val in ret_pieces:
            if kind == 'lit':
                out.append(esc_lit(val))
            elif val == '_temp0':
                out.append(plural_token)
            elif val in params:
                out.append('{%d}' % params.index(val))
            else:
                raise ValueError('unknown interpolation $%s' % val)
        return ''.join(out)
    else:
        m = re.match(r'return ', body)
        if not m:
            raise ValueError('unexpected method body: ' + body[:80])
        sc = Scanner(body, m.end())
        pieces = sc.read_string_pieces(';')
        return to_template(pieces, params)


def parse_locale(path):
    src = open(path, encoding='utf-8').read()
    # isolate class body
    ci = src.index('extends AppLocalizations {')
    body_start = src.index('{', ci) + 1
    body_end = src.rindex('}')  # class close (file ends with it)
    body = src[body_start:body_end]
    starts = [m.start() for m in re.finditer(r'^  @override\n', body, re.M)]
    entries = []  # (key, template)
    for i, s in enumerate(starts):
        e = starts[i + 1] if i + 1 < len(starts) else len(body)
        block = body[s:e].strip('\n')
        m = re.match(r"  @override\n  String get (\w+) =>\n?(.*);\s*$", block, re.S)
        if m:
            key = m.group(1)
            tpl = parse_getter(m.group(2), [])
            entries.append((key, tpl))
            continue
        m = re.match(r"  @override\n  String (\w+)\((.*?)\) \{\n(.*)\n  \}\s*$", block, re.S)
        if m:
            key = m.group(1)
            tpl = parse_method(m.group(2), m.group(3))
            entries.append((key, tpl))
            continue
        raise ValueError('unparsed block in %s:\n%s' % (path, block[:200]))
    return entries


def main():
    flclash = sys.argv[1]
    out_dir = sys.argv[2]
    l10n_dir = os.path.join(out_dir, 'services', 'l10n')
    os.makedirs(l10n_dir, exist_ok=True)

    tables = {}
    for loc in LOCALES:
        entries = parse_locale(os.path.join(flclash, 'lib', 'l10n', 'l10n_%s.dart' % loc))
        tables[loc] = entries
        print('%-4s %d entries' % (loc, len(entries)))

    ref = [k for k, _ in tables['en']]
    for loc in LOCALES:
        keys = [k for k, _ in tables[loc]]
        if keys != ref:
            missing = set(ref) - set(keys)
            extra = set(keys) - set(ref)
            raise SystemExit('key mismatch in %s: missing=%r extra=%r' % (loc, sorted(missing)[:5], sorted(extra)[:5]))

    # sanity: no raw control chars other than \n \t in templates; no un-escaped '|'
    for loc, entries in tables.items():
        for k, tpl in entries:
            for ch in tpl:
                if ord(ch) < 0x20 and ch not in '\n\t':
                    raise SystemExit('control char in %s/%s' % (loc, k))
            # verify | outside plural tokens was escaped
            i = 0
            while i < len(tpl):
                c = tpl[i]
                if c == '\\':
                    i += 2
                    continue
                if c == '{' and tpl.startswith('{?', i):
                    # skip plural token
                    depth = 0
                    j = i
                    while j < len(tpl):
                        cj = tpl[j]
                        if cj == '\\':
                            j += 2
                            continue
                        if cj == '{':
                            depth += 1
                        elif cj == '}':
                            depth -= 1
                            if depth == 0:
                                break
                        elif cj == '|' and depth == 1:
                            pass
                        j += 1
                    i = j + 1
                    continue
                if c == '|':
                    raise SystemExit('unescaped pipe in %s/%s' % (loc, k))
                i += 1

    # emit data chunks
    manifest = []
    for loc in LOCALES:
        loc_u = loc.upper()
        entries = tables[loc]
        files = []
        for ci in range(0, len(entries), CHUNK):
            chunk = entries[ci:ci + CHUNK]
            name = '%s_%d' % (loc_u, ci // CHUNK)
            fname = name + '.ets'
            files.append(fname)
            lines = [
                '// AUTO-GENERATED by tools/gen_l10n.py from FlClash v0.9.7 lib/l10n/l10n_%s.dart' % loc,
                '// DO NOT EDIT. Each entry is "key\\x01template".',
                'export const %s: string[] = [' % name,
            ]
            for k, tpl in chunk:
                s = json.dumps(k + '\u0001' + tpl, ensure_ascii=False)
                lines.append(s + ',')
            lines.append('];')
            lines.append('')
            with open(os.path.join(l10n_dir, fname), 'w', encoding='utf-8') as f:
                f.write('\n'.join(lines))
        manifest.append((loc, loc_u, files))

    # emit Keys.ets
    all_keys = sorted(ref)
    reserved = {'name', 'arguments', 'caller', 'length', 'prototype', 'apply', 'bind', 'call',
                'toString', 'valueOf', 'constructor', 'hasOwnProperty', 'isPrototypeOf',
                'propertyIsEnumerable', 'toLocaleString'}
    klines = [
        '// AUTO-GENERATED by tools/gen_l10n.py — DO NOT EDIT.',
        '// Typed key constants for Strings.t(K.<key>). %d keys.' % len(all_keys),
        '// Keys colliding with Function built-ins get a "Key" suffix:',
        '// nameKey -> \'name\', argumentsKey -> \'arguments\', bindKey -> \'bind\'.',
        'export class K {',
    ]
    for k in all_keys:
        ident = k + 'Key' if k in reserved else k
        klines.append("  static readonly %s: string = '%s';" % (ident, k))
    klines.append('}')
    klines.append('')
    with open(os.path.join(l10n_dir, 'Keys.ets'), 'w', encoding='utf-8') as f:
        f.write('\n'.join(klines))

    # emit DataIndex.ets that concatenates chunks per locale
    ilines = ['// AUTO-GENERATED by tools/gen_l10n.py — DO NOT EDIT.',
              '// Concatenated per-locale tables ("key\\x01template" entries).']
    for loc, loc_u, files in manifest:
        for fname in files:
            ilines.append("import { %s } from './%s';" % (fname[:-4], fname[:-4]))
    ilines.append('')
    ilines.append('export class LocaleData {')
    for loc, loc_u, files in manifest:
        chain = '.concat('.join([f[:-4] for f in files]) + ')' * (len(files) - 1)
        ilines.append('  static %s(): string[] {' % loc_u)
        ilines.append('    return %s;' % chain)
        ilines.append('  }')
    ilines.append('}')
    ilines.append('')
    with open(os.path.join(l10n_dir, 'LocaleData.ets'), 'w', encoding='utf-8') as f:
        f.write('\n'.join(ilines))

    print('generated %d keys x %d locales in %s' % (len(ref), len(LOCALES), l10n_dir))


if __name__ == '__main__':
    main()
