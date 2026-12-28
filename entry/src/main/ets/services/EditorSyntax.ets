/**
 * FIX-D — pure-ArkTS syntax lexer + local checks for the config/script editor.
 *
 * No kit imports / enums / namespaces: this file is TypeScript-compatible so
 * `node tools/editor_syntax_check.mjs` can load it directly with Node's
 * built-in type stripping (same trick as services/models/CoreModels.ets).
 *
 * tokenize(text, language) returns a CONTIGUOUS partition of `text`
 * (every UTF-16 code unit belongs to exactly one token, tokens are ordered,
 * start+len <= text.length), so a renderer can walk the list once.
 * Kinds: plain, comment, key, string, number, boolean, keyword, punct,
 * operator, anchor, directive.
 *
 * Language notes (pragmatic, not a full parser):
 *  - yaml: line based — comments, `key:` keys (plain or quoted, incl. flow
 *    `{a: b}`), quoted/unquoted scalars, numbers, booleans/null, anchors/
 *    aliases/tags (& * !), block scalar bodies (`|` / `>`), `---` / `...`,
 *    `%` directives, list dashes, flow punctuation.
 *  - javascript: // and block comments, '..' / ".." / `..` strings, numbers,
 *    keywords, true/false/null/undefined, operators/punctuation, identifiers
 *    stay plain. Regex literals are not recognised (rare in Clash scripts).
 *  - json: strings (keys coloured when followed by ':'), numbers,
 *    true/false/null, punctuation; comments/idents stay plain (JSON.parse
 *    reports them under Validate).
 *  - anything else: one plain token.
 *
 * Also exports:
 *  - looksLikeClashConfig(text): a YAML text whose top level carries >= 2
 *    known Clash/mihomo config keys — decides whether Save runs config.validate.
 *  - lintYamlText(text): cheap local checks (tabs in indentation, duplicate
 *    top-level keys).
 *  - jsonErrorMessage(text): '' when valid, else the JSON.parse message with
 *    line/column when the engine reports a position.
 */

export type SyntaxLanguage = 'yaml' | 'javascript' | 'json' | 'text';

export class SyntaxToken {
  start: number;
  len: number;
  kind: string;

  constructor(start: number, len: number, kind: string) {
    this.start = start;
    this.len = len;
    this.kind = kind;
  }
}

export const TK_PLAIN: string = 'plain';
export const TK_COMMENT: string = 'comment';
export const TK_KEY: string = 'key';
export const TK_STRING: string = 'string';
export const TK_NUMBER: string = 'number';
export const TK_BOOLEAN: string = 'boolean';
export const TK_KEYWORD: string = 'keyword';
export const TK_PUNCT: string = 'punct';
export const TK_OPERATOR: string = 'operator';
export const TK_ANCHOR: string = 'anchor';
export const TK_DIRECTIVE: string = 'directive';

// ---------------------------------------------------------------------------
// Token sink — fills gaps with plain tokens so the partition is contiguous
// ---------------------------------------------------------------------------

class TokenSink {
  out: SyntaxToken[] = [];
  cursor: number = 0;

  emit(start: number, len: number, kind: string): void {
    if (len <= 0) {
      return;
    }
    if (start < this.cursor) {
      // never overlap an already emitted token
      start = this.cursor;
      if (len <= 0) {
        return;
      }
    }
    if (start > this.cursor) {
      this.out.push(new SyntaxToken(this.cursor, start - this.cursor, TK_PLAIN));
      this.cursor = start;
    }
    const n: number = this.out.length;
    if (n > 0) {
      const last: SyntaxToken = this.out[n - 1];
      if (last.kind === kind && last.start + last.len === start) {
        last.len += len;
        this.cursor = start + len;
        return;
      }
    }
    this.out.push(new SyntaxToken(start, len, kind));
    this.cursor = start + len;
  }

  finish(total: number): SyntaxToken[] {
    if (this.cursor < total) {
      this.out.push(new SyntaxToken(this.cursor, total - this.cursor, TK_PLAIN));
      this.cursor = total;
    }
    return this.out;
  }
}

// ---------------------------------------------------------------------------
// Small char helpers
// ---------------------------------------------------------------------------

function isSpaceChar(c: string): boolean {
  return c === ' ' || c === '\t' || c === '\r' || c === '\n';
}

function isDigitChar(c: string): boolean {
  if (c === '') {
    return false;
  }
  const code: number = c.charCodeAt(0);
  return code >= 48 && code <= 57;
}

function isAlphaChar(c: string): boolean {
  if (c === '') {
    return false;
  }
  const code: number = c.charCodeAt(0);
  return (code >= 65 && code <= 90) || (code >= 97 && code <= 122) || code === 95 || code === 36;
}

function isWordChar(c: string): boolean {
  return isAlphaChar(c) || isDigitChar(c);
}

function isHexChar(c: string): boolean {
  if (c === '') {
    return false;
  }
  const code: number = c.charCodeAt(0);
  return (code >= 48 && code <= 57) || (code >= 65 && code <= 70) || (code >= 97 && code <= 102) || c === '_';
}

const BOOL_WORDS: string[] = [
  'true', 'false', 'yes', 'no', 'on', 'off', 'null', '~',
  'True', 'False', 'Yes', 'No', 'On', 'Off', 'Null', 'NULL', 'TRUE', 'FALSE'
];

const JS_KEYWORDS: string[] = [
  'break', 'case', 'catch', 'class', 'const', 'continue', 'debugger', 'default', 'delete', 'do',
  'else', 'export', 'extends', 'finally', 'for', 'function', 'if', 'import', 'in', 'instanceof',
  'let', 'new', 'return', 'super', 'switch', 'this', 'throw', 'try', 'typeof', 'var', 'void',
  'while', 'with', 'yield', 'async', 'await', 'of', 'static', 'get', 'set'
];

const JS_LITERALS: string[] = ['true', 'false', 'null', 'undefined', 'NaN', 'Infinity'];

function isNumberToken(tok: string): boolean {
  const n: number = tok.length;
  if (n === 0) {
    return false;
  }
  let i: number = 0;
  const c0: string = tok.charAt(0);
  if (c0 === '-' || c0 === '+') {
    i = 1;
  }
  if (i >= n) {
    return false;
  }
  if (tok.charAt(i) === '0' && i + 1 < n && (tok.charAt(i + 1) === 'x' || tok.charAt(i + 1) === 'X')) {
    i += 2;
    if (i >= n) {
      return false;
    }
    while (i < n) {
      if (!isHexChar(tok.charAt(i))) {
        return false;
      }
      i++;
    }
    return true;
  }
  let digits: number = 0;
  while (i < n && isDigitChar(tok.charAt(i))) {
    i++;
    digits++;
  }
  if (i < n && tok.charAt(i) === '.') {
    i++;
    while (i < n && isDigitChar(tok.charAt(i))) {
      i++;
      digits++;
    }
  }
  if (digits === 0) {
    return false;
  }
  if (i < n && (tok.charAt(i) === 'e' || tok.charAt(i) === 'E')) {
    i++;
    if (i < n && (tok.charAt(i) === '+' || tok.charAt(i) === '-')) {
      i++;
    }
    let expDigits: number = 0;
    while (i < n && isDigitChar(tok.charAt(i))) {
      i++;
      expDigits++;
    }
    if (expDigits === 0) {
      return false;
    }
  }
  return i === n;
}

// ---------------------------------------------------------------------------
// YAML
// ---------------------------------------------------------------------------

class YamlLexer {
  private text: string;
  private sink: TokenSink;
  private n: number;
  /** >= 0 while inside a block scalar whose header line had this indent. */
  private blockIndent: number = -1;

  constructor(text: string, sink: TokenSink) {
    this.text = text;
    this.sink = sink;
    this.n = text.length;
  }

  run(): void {
    let start: number = 0;
    while (start < this.n) {
      let end: number = this.text.indexOf('\n', start);
      if (end < 0) {
        end = this.n;
      }
      this.line(start, end);
      start = end + 1;
    }
  }

  private line(start: number, end: number): void {
    const text: string = this.text;
    let p: number = start;
    let indent: number = 0;
    while (p < end) {
      const ch: string = text.charAt(p);
      if (ch === ' ') {
        indent += 1;
        p++;
      } else if (ch === '\t') {
        indent += 2;
        p++;
      } else {
        break;
      }
    }
    if (this.blockIndent >= 0) {
      if (p === end) {
        return; // blank line stays inside the block scalar
      }
      if (indent > this.blockIndent) {
        this.sink.emit(p, end - p, TK_STRING);
        return;
      }
      this.blockIndent = -1;
    }
    if (p === end) {
      return;
    }
    if (text.charAt(p) === '#') {
      this.sink.emit(p, end - p, TK_COMMENT);
      return;
    }
    if (indent === 0 && text.charAt(p) === '%') {
      this.sink.emit(p, end - p, TK_DIRECTIVE);
      return;
    }
    let i: number = p;
    if (indent === 0 && end - i >= 3) {
      const m: string = text.substring(i, i + 3);
      if ((m === '---' || m === '...') && (end - i === 3 || isSpaceChar(text.charAt(i + 3)))) {
        this.sink.emit(i, 3, TK_KEYWORD);
        i += 3;
      }
    }
    let expectKey: boolean = true;
    let flowDepth: number = 0;
    while (i < end) {
      const ch: string = text.charAt(i);
      if (ch === ' ' || ch === '\t') {
        i++;
        continue;
      }
      if (ch === '#' && (i === p || isSpaceChar(text.charAt(i - 1)))) {
        this.sink.emit(i, end - i, TK_COMMENT);
        return;
      }
      // flow punctuation
      if (ch === '{') {
        this.sink.emit(i, 1, TK_PUNCT);
        flowDepth++;
        expectKey = true;
        i++;
        continue;
      }
      if (ch === '}') {
        this.sink.emit(i, 1, TK_PUNCT);
        if (flowDepth > 0) {
          flowDepth--;
        }
        expectKey = false;
        i++;
        continue;
      }
      if (ch === '[') {
        this.sink.emit(i, 1, TK_PUNCT);
        flowDepth++;
        expectKey = false;
        i++;
        continue;
      }
      if (ch === ']') {
        this.sink.emit(i, 1, TK_PUNCT);
        if (flowDepth > 0) {
          flowDepth--;
        }
        expectKey = false;
        i++;
        continue;
      }
      if (ch === ',') {
        this.sink.emit(i, 1, TK_PUNCT);
        if (flowDepth > 0) {
          expectKey = true;
        }
        i++;
        continue;
      }
      if (expectKey) {
        // block sequence dash
        if (ch === '-' && (i + 1 >= end || text.charAt(i + 1) === ' ' || text.charAt(i + 1) === '\t')) {
          this.sink.emit(i, 1, TK_PUNCT);
          i++;
          continue;
        }
        const colon: number = this.tryKey(i, end, flowDepth);
        if (colon >= 0) {
          this.sink.emit(i, colon - i, TK_KEY);
          this.sink.emit(colon, 1, TK_PUNCT);
          i = colon + 1;
          expectKey = false;
          continue;
        }
        expectKey = false;
      }
      if (ch === '\'' || ch === '"') {
        let j: number = i + 1;
        while (j < end) {
          const q: string = text.charAt(j);
          if (ch === '"' && q === '\\') {
            j += 2;
            continue;
          }
          if (ch === '\'' && q === '\'') {
            if (j + 1 < end && text.charAt(j + 1) === '\'') {
              j += 2;
              continue;
            }
            j++;
            break;
          }
          if (q === ch) {
            j++;
            break;
          }
          j++;
        }
        if (j > end) {
          j = end;
        }
        this.sink.emit(i, j - i, TK_STRING);
        i = j;
        continue;
      }
      if (ch === '&' || ch === '*' || ch === '!') {
        let j: number = i + 1;
        while (j < end) {
          const a: string = text.charAt(j);
          if (isSpaceChar(a) || a === ',' || a === ']' || a === '}' || a === '[' || a === '{') {
            break;
          }
          j++;
        }
        this.sink.emit(i, j - i, TK_ANCHOR);
        i = j;
        continue;
      }
      if ((ch === '|' || ch === '>') && flowDepth === 0) {
        let j: number = i + 1;
        while (j < end) {
          const b: string = text.charAt(j);
          if (b === '+' || b === '-' || isDigitChar(b)) {
            j++;
          } else {
            break;
          }
        }
        let chompOk: boolean = j >= end;
        if (!chompOk) {
          const after: string = text.charAt(j);
          chompOk = after === ' ' || after === '\t' || after === '#';
        }
        if (chompOk) {
          this.sink.emit(i, j - i, TK_KEYWORD);
          this.blockIndent = indent;
          i = j;
          continue;
        }
      }
      // plain scalar token (unquoted) — stops at whitespace / flow delimiters
      let j2: number = i;
      while (j2 < end) {
        const w: string = text.charAt(j2);
        if (w === ' ' || w === '\t') {
          break;
        }
        if (flowDepth > 0 && (w === ',' || w === ']' || w === '}' || w === '[' || w === '{')) {
          break;
        }
        if (w === '#' && j2 > i && text.charAt(j2 - 1) === ' ') {
          break;
        }
        j2++;
      }
      if (j2 === i) {
        // lone delimiter we do not colour (e.g. ':' in value position)
        i++;
        continue;
      }
      const word: string = text.substring(i, j2);
      let kind: string = TK_STRING;
      if (isNumberToken(word)) {
        kind = TK_NUMBER;
      } else if (BOOL_WORDS.indexOf(word) >= 0) {
        kind = TK_BOOLEAN;
      }
      this.sink.emit(i, j2 - i, kind);
      i = j2;
    }
  }

  /**
   * Returns the index of the `:` ending a mapping key that starts at `i`, or
   * -1 when the text at `i` is not a key. Quoted keys are supported.
   */
  private tryKey(i: number, end: number, flowDepth: number): number {
    const text: string = this.text;
    const c: string = text.charAt(i);
    if (c === '{' || c === '[' || c === '}' || c === ']' || c === ',' || c === '|' || c === '>' ||
      c === '&' || c === '*' || c === '!' || c === '#' || c === ':' || c === '：') {
      return -1;
    }
    if (c === '\'' || c === '"') {
      let j: number = i + 1;
      while (j < end) {
        const q: string = text.charAt(j);
        if (c === '"' && q === '\\') {
          j += 2;
          continue;
        }
        if (q === c) {
          j++;
          break;
        }
        j++;
      }
      if (j > end) {
        return -1;
      }
      let k: number = j;
      while (k < end && (text.charAt(k) === ' ' || text.charAt(k) === '\t')) {
        k++;
      }
      if (k < end && (text.charAt(k) === ':' || text.charAt(k) === '：')) {
        return k;
      }
      return -1;
    }
    let j2: number = i;
    while (j2 < end) {
      const ch: string = text.charAt(j2);
      if (ch === ' ' || ch === '\t') {
        break;
      }
      if (ch === ':' || ch === '：') {
        break;
      }
      if (ch === '{' || ch === '[' || ch === ']' || ch === '}' || ch === '#' || ch === '&' ||
        ch === '*' || ch === '!' || ch === '|' || ch === '>') {
        return -1;
      }
      if (flowDepth > 0 && ch === ',') {
        return -1;
      }
      j2++;
    }
    if (j2 === i || j2 >= end) {
      return -1;
    }
    const colonChar: string = text.charAt(j2);
    if (colonChar !== ':' && colonChar !== '：') {
      return -1;
    }
    if (flowDepth > 0) {
      return j2;
    }
    if (j2 + 1 >= end) {
      return j2;
    }
    const after: string = text.charAt(j2 + 1);
    if (after === ' ' || after === '\t') {
      return j2;
    }
    return -1;
  }
}

// ---------------------------------------------------------------------------
// JavaScript
// ---------------------------------------------------------------------------

const JS_OPS: string = '{}()[];,.:?+-*/%=<>!&|^~';

function lexJs(sink: TokenSink, text: string): void {
  const n: number = text.length;
  let i: number = 0;
  while (i < n) {
    const c: string = text.charAt(i);
    if (isSpaceChar(c)) {
      i++;
      continue;
    }
    const next: string = i + 1 < n ? text.charAt(i + 1) : '';
    if (c === '/' && next === '/') {
      let j: number = text.indexOf('\n', i);
      if (j < 0) {
        j = n;
      }
      sink.emit(i, j - i, TK_COMMENT);
      i = j;
      continue;
    }
    if (c === '/' && next === '*') {
      let j: number = text.indexOf('*/', i + 2);
      j = j < 0 ? n : j + 2;
      sink.emit(i, j - i, TK_COMMENT);
      i = j;
      continue;
    }
    if (c === '"' || c === '\'') {
      let j: number = i + 1;
      while (j < n) {
        const ch: string = text.charAt(j);
        if (ch === '\\') {
          j += 2;
          continue;
        }
        if (ch === c) {
          j++;
          break;
        }
        if (ch === '\n') {
          break;
        }
        j++;
      }
      if (j > n) {
        j = n;
      }
      sink.emit(i, j - i, TK_STRING);
      i = j;
      continue;
    }
    if (c === '`') {
      let j: number = i + 1;
      while (j < n) {
        const ch: string = text.charAt(j);
        if (ch === '\\') {
          j += 2;
          continue;
        }
        if (ch === '`') {
          j++;
          break;
        }
        j++;
      }
      if (j > n) {
        j = n;
      }
      sink.emit(i, j - i, TK_STRING);
      i = j;
      continue;
    }
    if (isDigitChar(c) || (c === '.' && isDigitChar(next))) {
      let j: number = i;
      if (c === '0' && (next === 'x' || next === 'X' || next === 'b' || next === 'B' || next === 'o' || next === 'O')) {
        j = i + 2;
        while (j < n && isHexChar(text.charAt(j))) {
          j++;
        }
      } else {
        while (j < n) {
          const ch: string = text.charAt(j);
          if (isDigitChar(ch) || ch === '.' || ch === '_') {
            j++;
          } else {
            break;
          }
        }
        if (j < n && (text.charAt(j) === 'e' || text.charAt(j) === 'E')) {
          j++;
          if (j < n && (text.charAt(j) === '+' || text.charAt(j) === '-')) {
            j++;
          }
          while (j < n && isDigitChar(text.charAt(j))) {
            j++;
          }
        }
        if (j < n && text.charAt(j) === 'n') {
          j++;
        }
      }
      sink.emit(i, j - i, TK_NUMBER);
      i = j;
      continue;
    }
    if (isAlphaChar(c)) {
      let j: number = i + 1;
      while (j < n && isWordChar(text.charAt(j))) {
        j++;
      }
      const word: string = text.substring(i, j);
      if (JS_LITERALS.indexOf(word) >= 0) {
        sink.emit(i, j - i, TK_BOOLEAN);
      } else if (JS_KEYWORDS.indexOf(word) >= 0) {
        sink.emit(i, j - i, TK_KEYWORD);
      }
      i = j;
      continue;
    }
    if (JS_OPS.indexOf(c) >= 0) {
      sink.emit(i, 1, TK_OPERATOR);
      i++;
      continue;
    }
    i++;
  }
}

// ---------------------------------------------------------------------------
// JSON
// ---------------------------------------------------------------------------

const JSON_PUNCT: string = '{}[]:,';

function scanJsonString(text: string, start: number, n: number): number {
  // returns the index just after the closing quote (or the line end when unterminated)
  let j: number = start + 1;
  while (j < n) {
    const ch: string = text.charAt(j);
    if (ch === '\\') {
      j += 2;
      continue;
    }
    if (ch === '"') {
      return j + 1;
    }
    if (ch === '\n') {
      return j;
    }
    j++;
  }
  return n;
}

function lexJson(sink: TokenSink, text: string): void {
  const n: number = text.length;
  let i: number = 0;
  while (i < n) {
    const c: string = text.charAt(i);
    if (isSpaceChar(c)) {
      i++;
      continue;
    }
    if (c === '"') {
      let j: number = scanJsonString(text, i, n);
      if (j > n) {
        j = n;
      }
      // a string followed by ':' is an object key
      let k: number = j;
      while (k < n && isSpaceChar(text.charAt(k))) {
        k++;
      }
      if (k < n && text.charAt(k) === ':') {
        sink.emit(i, j - i, TK_KEY);
      } else {
        sink.emit(i, j - i, TK_STRING);
      }
      i = j > i ? j : i + 1;
      continue;
    }
    if (c === '-' || isDigitChar(c)) {
      let j: number = i;
      if (text.charAt(j) === '-') {
        j++;
      }
      let digits: number = 0;
      while (j < n && isDigitChar(text.charAt(j))) {
        j++;
        digits++;
      }
      if (j < n && text.charAt(j) === '.') {
        j++;
        while (j < n && isDigitChar(text.charAt(j))) {
          j++;
          digits++;
        }
      }
      if (j < n && (text.charAt(j) === 'e' || text.charAt(j) === 'E')) {
        j++;
        if (j < n && (text.charAt(j) === '+' || text.charAt(j) === '-')) {
          j++;
        }
        while (j < n && isDigitChar(text.charAt(j))) {
          j++;
        }
      }
      if (digits === 0) {
        i++;
        continue;
      }
      sink.emit(i, j - i, TK_NUMBER);
      i = j;
      continue;
    }
    if (isAlphaChar(c)) {
      let j: number = i + 1;
      while (j < n && isWordChar(text.charAt(j))) {
        j++;
      }
      const word: string = text.substring(i, j);
      if (word === 'true' || word === 'false' || word === 'null') {
        sink.emit(i, j - i, TK_BOOLEAN);
      }
      i = j;
      continue;
    }
    if (JSON_PUNCT.indexOf(c) >= 0) {
      sink.emit(i, 1, TK_PUNCT);
      i++;
      continue;
    }
    i++;
  }
}

// ---------------------------------------------------------------------------
// Public API
// ---------------------------------------------------------------------------

/** Tokenises `text` for `language`; always a contiguous, ordered partition. */
export function tokenize(text: string, language: SyntaxLanguage): SyntaxToken[] {
  const sink: TokenSink = new TokenSink();
  if (text.length === 0) {
    return [];
  }
  if (language === 'yaml') {
    new YamlLexer(text, sink).run();
  } else if (language === 'javascript') {
    lexJs(sink, text);
  } else if (language === 'json') {
    lexJson(sink, text);
  }
  return sink.finish(text.length);
}

// ---- Clash config shape ----------------------------------------------------

const CLASH_TOP_KEYS: string[] = [
  'proxies', 'proxy-groups', 'proxy-providers', 'rules', 'rule-providers', 'sub-rules',
  'dns', 'hosts', 'tun', 'sniffer', 'listeners', 'tunnels', 'ntp', 'ebpf', 'profile',
  'experimental', 'authentication', 'skip-auth-prefixes', 'secret',
  'external-controller', 'external-controller-tls', 'external-controller-unix',
  'external-controller-pipe', 'external-controller-cors', 'external-ui', 'external-ui-name',
  'external-ui-url', 'port', 'socks-port', 'mixed-port', 'redir-port', 'tproxy-port',
  'allow-lan', 'bind-address', 'lan-allowed-ips', 'lan-disallowed-ips', 'mode', 'log-level',
  'ipv6', 'unified-delay', 'tcp-concurrent', 'find-process-mode', 'global-client-fingerprint',
  'global-ua', 'geodata-mode', 'geo-auto-update', 'geox-url', 'geo-update-interval',
  'interface-name', 'routing-mark', 'keep-alive-interval', 'keep-alive-idle', 'disable-keep-alive'
];

/**
 * True when the YAML text looks like a whole Clash/mihomo config: its top
 * level (column 0) carries at least two distinct known config keys. Snippets
 * (e.g. one override key) stay below that bar.
 */
export function looksLikeClashConfig(text: string): boolean {
  const seen: string[] = [];
  const n: number = text.length;
  let start: number = 0;
  while (start < n) {
    let end: number = text.indexOf('\n', start);
    if (end < 0) {
      end = n;
    }
    const col0: string = text.charAt(start);
    if (col0 !== ' ' && col0 !== '\t' && col0 !== '#' && col0 !== '-') {
      let colon: number = -1;
      for (let i = start; i < end; i++) {
        const ch: string = text.charAt(i);
        if (ch === ':' || ch === '：') {
          colon = i;
          break;
        }
        if (ch === ' ' || ch === '\t') {
          break;
        }
      }
      if (colon > start) {
        const key: string = text.substring(start, colon);
        if (CLASH_TOP_KEYS.indexOf(key) >= 0 && seen.indexOf(key) < 0) {
          seen.push(key);
        }
      }
    }
    start = end + 1;
  }
  return seen.length >= 2;
}

// ---- Local YAML lint -------------------------------------------------------

/**
 * Cheap client-side checks that do not need the core:
 *  - a tab in leading indentation (YAML forbids tabs),
 *  - a duplicate top-level key.
 * Returns human-readable "line N: ..." messages (1-based line numbers).
 */
export function lintYamlText(text: string): string[] {
  const out: string[] = [];
  const topKeys: string[] = [];
  const n: number = text.length;
  let start: number = 0;
  let lineNo: number = 0;
  while (start <= n) {
    lineNo++;
    let end: number = text.indexOf('\n', start);
    if (end < 0) {
      end = n;
    }
    // leading whitespace
    let p: number = start;
    let indent: number = 0;
    while (p < end) {
      const ch: string = text.charAt(p);
      if (ch === ' ') {
        indent++;
        p++;
      } else if (ch === '\t') {
        out.push('Line ' + lineNo.toString() + ': tab in indentation (YAML forbids tabs)');
        p++;
        break;
      } else {
        break;
      }
    }
    if (indent === 0 && p < end && text.charAt(p) !== '#' && text.charAt(p) !== '-' && text.charAt(p) !== '%') {
      let colon: number = -1;
      for (let i = p; i < end; i++) {
        const ch: string = text.charAt(i);
        if (ch === ':' || ch === '：') {
          colon = i;
          break;
        }
        if (ch === ' ' || ch === '\t' || ch === '{' || ch === '[') {
          break;
        }
      }
      if (colon > p) {
        const key: string = text.substring(p, colon);
        if (topKeys.indexOf(key) >= 0) {
          out.push('Line ' + lineNo.toString() + ': duplicate top-level key "' + key + '"');
        } else {
          topKeys.push(key);
        }
      }
    }
    if (end >= n) {
      break;
    }
    start = end + 1;
  }
  return out;
}

// ---- JSON check ------------------------------------------------------------

/** '' when `text` parses as JSON; otherwise the JSON.parse error message (+ line/col when known). */
export function jsonErrorMessage(text: string): string {
  try {
    JSON.parse(text);
    return '';
  } catch (err) {
    let msg: string = 'Invalid JSON';
    if (err instanceof Error) {
      msg = err.message;
    } else if (err !== null && err !== undefined) {
      msg = String(err);
    }
    let pos: number = -1;
    const m: RegExpExecArray | null = new RegExp('position\\s+(\\d+)').exec(msg);
    if (m !== null && m.length > 1) {
      pos = parseInt(m[1], 10);
    }
    if (pos >= 0) {
      let line: number = 1;
      let col: number = 1;
      const lim: number = pos < text.length ? pos : text.length;
      for (let i = 0; i < lim; i++) {
        if (text.charCodeAt(i) === 10) {
          line++;
          col = 1;
        } else {
          col++;
        }
      }
      return msg + ' (line ' + line.toString() + ', col ' + col.toString() + ')';
    }
    return msg;
  }
}
