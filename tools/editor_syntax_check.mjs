#!/usr/bin/env node
/**
 * FIX-D editor syntax check: unit-tests the pure-ArkTS lexer in
 * entry/src/main/ets/services/EditorSyntax.ets (tokenize() for yaml / js /
 * json, looksLikeClashConfig, lintYamlText, jsonErrorMessage).
 *
 * EditorSyntax.ets is TypeScript-compatible (no kit imports, no enums), so
 * this script copies it to a temp .ts file and lets Node's built-in type
 * stripping load it (same trick as tools/protocol_check.mjs).
 *
 * Run: node tools/editor_syntax_check.mjs
 */
import { copyFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const sourceEts = join(here, '..', 'entry', 'src', 'main', 'ets', 'services', 'EditorSyntax.ets');
const tempDir = mkdtempSync(join(tmpdir(), 'fixd-editor-syntax-'));
const tempTs = join(tempDir, 'EditorSyntax.ts');
copyFileSync(sourceEts, tempTs);

let M;
try {
  M = await import(pathToFileURL(tempTs).href);
} catch (err) {
  console.error('FAIL: cannot load EditorSyntax.ets as TypeScript:', err);
  process.exit(2);
}

let passed = 0;
const failures = [];
function check(name, fn) {
  try {
    fn();
    passed++;
  } catch (err) {
    failures.push(name + ' :: ' + (err && err.message ? err.message : String(err)));
  }
}
function eq(actual, expected, label) {
  const a = JSON.stringify(actual);
  const b = JSON.stringify(expected);
  if (a !== b) {
    throw new Error((label ? label + ': ' : '') + 'expected ' + b + ', got ' + a);
  }
}
function ok(cond, label) {
  if (!cond) {
    throw new Error(label || 'expected truthy');
  }
}

const KNOWN_KINDS = new Set([
  M.TK_PLAIN, M.TK_COMMENT, M.TK_KEY, M.TK_STRING, M.TK_NUMBER, M.TK_BOOLEAN,
  M.TK_KEYWORD, M.TK_PUNCT, M.TK_OPERATOR, M.TK_ANCHOR, M.TK_DIRECTIVE
]);

/** Contiguous, ordered, in-bounds partition of the text. */
function assertPartition(text, tokens, label) {
  if (text.length === 0) {
    eq(tokens.length, 0, label + ': empty text has no tokens');
    return;
  }
  let cursor = 0;
  for (let i = 0; i < tokens.length; i++) {
    const t = tokens[i];
    ok(Number.isInteger(t.start) && Number.isInteger(t.len) && typeof t.kind === 'string',
      label + ': token shape at ' + i + ' -> ' + JSON.stringify(t));
    ok(t.len > 0, label + ': zero-length token at ' + i);
    ok(t.start === cursor, label + ': gap/overlap at token ' + i + ' (start ' + t.start + ', cursor ' + cursor + ')');
    ok(KNOWN_KINDS.has(t.kind), label + ': unknown kind ' + t.kind);
    cursor = t.start + t.len;
  }
  eq(cursor, text.length, label + ': partition covers the whole text');
  // reconstruct
  let rebuilt = '';
  for (const t of tokens) rebuilt += text.slice(t.start, t.start + t.len);
  eq(rebuilt, text, label + ': tokens rebuild the text');
}

/** Kind of the first token whose text (or part of it) equals `needle`. */
function kindOfAt(text, tokens, needle, occurrence = 0) {
  let from = 0;
  let idx = -1;
  for (let k = 0; k <= occurrence; k++) {
    idx = text.indexOf(needle, from);
    if (idx < 0) throw new Error('needle not in sample: ' + needle);
    from = idx + 1;
  }
  for (const t of tokens) {
    if (idx >= t.start && idx < t.start + t.len) return t.kind;
  }
  throw new Error('no token covers needle: ' + needle);
}

// ---------------------------------------------------------------------------
// YAML
// ---------------------------------------------------------------------------
const yamlSample = [
  '%YAML 1.2',
  '---',
  'mixed-port: 7890',
  'allow-lan: false',
  'mode: rule # inline comment',
  'log-level: info',
  'base: &base',
  '  timeout: 1.5e2',
  'proxies:',
  '  - name: "US Node"',
  '    type: ss',
  '    server: example.com',
  '    port: 443',
  '    password: \'p\'\'w\'',
  '    tags: !!str [a, b]',
  '  - {name: HK, type: vmess, port: 8080}',
  '    # full line comment',
  'proxy-groups:',
  '  - name: Proxy',
  '    type: select',
  '    proxies: [US Node, HK]',
  '    use: *base',
  'rules:',
  '  - DOMAIN-SUFFIX,google.com,Proxy',
  '  - MATCH,DIRECT',
  'script:',
  '  code: |',
  '    def main(config):',
  '      # not a comment: block scalar body',
  '      return config',
  'after: ok',
  ''
].join('\n');

const yamlTokens = M.tokenize(yamlSample, 'yaml');

check('yaml: contiguous partition', () => assertPartition(yamlSample, yamlTokens, 'yaml'));
check('yaml: token shape is {start,len,kind}', () => {
  const t = yamlTokens[0];
  eq(Object.keys(JSON.parse(JSON.stringify(t))).sort(), ['kind', 'len', 'start'], 'keys');
});
check('yaml: directive', () => eq(kindOfAt(yamlSample, yamlTokens, '%YAML 1.2'), M.TK_DIRECTIVE, 'directive'));
check('yaml: document marker', () => eq(kindOfAt(yamlSample, yamlTokens, '---'), M.TK_KEYWORD, 'doc marker'));
check('yaml: top-level key', () => eq(kindOfAt(yamlSample, yamlTokens, 'mixed-port'), M.TK_KEY, 'key'));
check('yaml: indented key', () => eq(kindOfAt(yamlSample, yamlTokens, 'timeout'), M.TK_KEY, 'indented key'));
check('yaml: number value', () => eq(kindOfAt(yamlSample, yamlTokens, '7890'), M.TK_NUMBER, 'int'));
check('yaml: float/exponent value', () => eq(kindOfAt(yamlSample, yamlTokens, '1.5e2'), M.TK_NUMBER, 'exp'));
check('yaml: boolean value', () => eq(kindOfAt(yamlSample, yamlTokens, 'false'), M.TK_BOOLEAN, 'bool'));
check('yaml: unquoted scalar', () => eq(kindOfAt(yamlSample, yamlTokens, 'rule'), M.TK_STRING, 'scalar'));
check('yaml: inline comment', () => eq(kindOfAt(yamlSample, yamlTokens, '# inline comment'), M.TK_COMMENT, 'comment'));
check('yaml: full-line comment', () => eq(kindOfAt(yamlSample, yamlTokens, '# full line comment'), M.TK_COMMENT, 'comment2'));
check('yaml: double-quoted string', () => eq(kindOfAt(yamlSample, yamlTokens, '"US Node"'), M.TK_STRING, 'dq'));
check('yaml: single-quoted string with escape', () => eq(kindOfAt(yamlSample, yamlTokens, "'p''w'"), M.TK_STRING, 'sq'));
check('yaml: sequence dash is punct', () => eq(kindOfAt(yamlSample, yamlTokens, '- name: "US Node"'), M.TK_PUNCT, 'dash'));
check('yaml: anchor', () => eq(kindOfAt(yamlSample, yamlTokens, '&base'), M.TK_ANCHOR, 'anchor'));
check('yaml: alias', () => eq(kindOfAt(yamlSample, yamlTokens, '*base'), M.TK_ANCHOR, 'alias'));
check('yaml: tag', () => eq(kindOfAt(yamlSample, yamlTokens, '!!str'), M.TK_ANCHOR, 'tag'));
check('yaml: flow map key', () => eq(kindOfAt(yamlSample, yamlTokens, 'type: vmess'), M.TK_KEY, 'flow key'));
check('yaml: flow map value', () => eq(kindOfAt(yamlSample, yamlTokens, 'vmess'), M.TK_STRING, 'flow value'));
check('yaml: flow list item', () => eq(kindOfAt(yamlSample, yamlTokens, 'US Node, HK'), M.TK_STRING, 'flow item'));
check('yaml: flow map value HK', () => eq(kindOfAt(yamlSample, yamlTokens, 'HK, type'), M.TK_STRING, 'flow value HK'));
check('yaml: block scalar header', () => eq(kindOfAt(yamlSample, yamlTokens, '|'), M.TK_KEYWORD, 'block header'));
check('yaml: block scalar body is string (not key/comment)', () => {
  eq(kindOfAt(yamlSample, yamlTokens, 'def main(config):'), M.TK_STRING, 'body line');
  eq(kindOfAt(yamlSample, yamlTokens, '# not a comment'), M.TK_STRING, 'body comment-like');
});
check('yaml: after block scalar resumes normal lexing', () => {
  eq(kindOfAt(yamlSample, yamlTokens, 'after'), M.TK_KEY, 'key after block');
  eq(kindOfAt(yamlSample, yamlTokens, 'ok'), M.TK_STRING, 'value after block');
});
check('yaml: url in value keeps colon in the scalar', () => {
  const t = 'url: https://example.com/a#b\n';
  const toks = M.tokenize(t, 'yaml');
  assertPartition(t, toks, 'url');
  eq(kindOfAt(t, toks, 'https://example.com/a#b'), M.TK_STRING, 'url token');
});
check('yaml: null / ~ are booleans', () => {
  const t = 'a: null\nb: ~\n';
  const toks = M.tokenize(t, 'yaml');
  eq(kindOfAt(t, toks, 'null'), M.TK_BOOLEAN, 'null');
  eq(kindOfAt(t, toks, '~'), M.TK_BOOLEAN, 'tilde');
});
check('yaml: negative number', () => {
  const t = 'x: -12\n';
  const toks = M.tokenize(t, 'yaml');
  eq(kindOfAt(t, toks, '-12'), M.TK_NUMBER, 'negative');
});
check('yaml: empty text → no tokens', () => eq(M.tokenize('', 'yaml'), []));

// ---------------------------------------------------------------------------
// JavaScript
// ---------------------------------------------------------------------------
const jsSample = [
  '// init',
  'function main(config) {',
  '  const n = 42; /* block comment */',
  '  let s = "hi \\"there\\"";',
  '  const t = `tpl ${n}`;',
  '  if (n > 0 && true) { return null; }',
  '}',
  ''
].join('\n');
const jsTokens = M.tokenize(jsSample, 'javascript');

check('js: contiguous partition', () => assertPartition(jsSample, jsTokens, 'js'));
check('js: line comment', () => eq(kindOfAt(jsSample, jsTokens, '// init'), M.TK_COMMENT, 'line comment'));
check('js: block comment', () => eq(kindOfAt(jsSample, jsTokens, '/* block comment */'), M.TK_COMMENT, 'block comment'));
check('js: keyword', () => eq(kindOfAt(jsSample, jsTokens, 'function'), M.TK_KEYWORD, 'function'));
check('js: keyword const', () => eq(kindOfAt(jsSample, jsTokens, 'const'), M.TK_KEYWORD, 'const'));
check('js: identifier stays plain', () => eq(kindOfAt(jsSample, jsTokens, 'main'), M.TK_PLAIN, 'ident'));
check('js: number', () => eq(kindOfAt(jsSample, jsTokens, '42'), M.TK_NUMBER, 'number'));
check('js: double string with escape', () => eq(kindOfAt(jsSample, jsTokens, '"hi \\"there\\""'), M.TK_STRING, 'string'));
check('js: template literal', () => eq(kindOfAt(jsSample, jsTokens, '`tpl ${n}`'), M.TK_STRING, 'template'));
check('js: literal true', () => eq(kindOfAt(jsSample, jsTokens, 'true'), M.TK_BOOLEAN, 'true'));
check('js: literal null', () => eq(kindOfAt(jsSample, jsTokens, 'null'), M.TK_BOOLEAN, 'null'));
check('js: operator', () => eq(kindOfAt(jsSample, jsTokens, '&&'), M.TK_OPERATOR, 'op'));

// ---------------------------------------------------------------------------
// JSON
// ---------------------------------------------------------------------------
const jsonSample = [
  '{',
  '  "name": "value",',
  '  "n": 12.5e3,',
  '  "ok": true,',
  '  "arr": [1, null, -2]',
  '}',
  ''
].join('\n');
const jsonTokens = M.tokenize(jsonSample, 'json');

check('json: contiguous partition', () => assertPartition(jsonSample, jsonTokens, 'json'));
check('json: object key', () => eq(kindOfAt(jsonSample, jsonTokens, '"name"'), M.TK_KEY, 'key'));
check('json: string value', () => eq(kindOfAt(jsonSample, jsonTokens, '"value"'), M.TK_STRING, 'string value'));
check('json: number', () => eq(kindOfAt(jsonSample, jsonTokens, '12.5e3'), M.TK_NUMBER, 'number'));
check('json: true', () => eq(kindOfAt(jsonSample, jsonTokens, 'true'), M.TK_BOOLEAN, 'true'));
check('json: null', () => eq(kindOfAt(jsonSample, jsonTokens, 'null'), M.TK_BOOLEAN, 'null'));
check('json: negative number', () => eq(kindOfAt(jsonSample, jsonTokens, '-2'), M.TK_NUMBER, 'neg'));
check('json: punctuation', () => eq(kindOfAt(jsonSample, jsonTokens, '{'), M.TK_PUNCT, 'brace'));
check('json: invalid text still partitions', () => {
  const bad = '{"a": tru, "b": }';
  assertPartition(bad, M.tokenize(bad, 'json'), 'bad json');
});

check('other language → single plain token', () => {
  const s = 'plain text: here';
  eq(M.tokenize(s, 'text'), [{ start: 0, len: s.length, kind: M.TK_PLAIN }]);
});

// ---------------------------------------------------------------------------
// looksLikeClashConfig
// ---------------------------------------------------------------------------
check('config: full yaml detected', () => ok(M.looksLikeClashConfig(yamlSample), 'sample is a config'));
check('config: snippet not detected', () => ok(!M.looksLikeClashConfig('rules:\n  - MATCH,DIRECT\n'), 'snippet'));
check('config: override keys not detected', () => ok(!M.looksLikeClashConfig('append-rules:\n  - MATCH,DIRECT\n'), 'override'));
check('config: empty not detected', () => ok(!M.looksLikeClashConfig(''), 'empty'));
check('config: two keys detected', () => ok(M.looksLikeClashConfig('mixed-port: 7890\nmode: rule\n'), 'two keys'));

// ---------------------------------------------------------------------------
// lintYamlText
// ---------------------------------------------------------------------------
check('lint: clean yaml → no issues', () => eq(M.lintYamlText('a: 1\nb:\n  - x\n'), []));
check('lint: tab indentation reported with line number', () => {
  const issues = M.lintYamlText('a: 1\n\tb: 2\n');
  eq(issues.length, 1, 'one tab issue');
  ok(issues[0].startsWith('Line 2:'), 'line 2 -> ' + issues[0]);
});
check('lint: duplicate top-level key', () => {
  const issues = M.lintYamlText('mode: rule\ndns:\n  x: 1\nmode: global\n');
  eq(issues.length, 1, 'one duplicate');
  ok(issues[0].startsWith('Line 4:') && issues[0].includes('mode'), 'msg -> ' + issues[0]);
});

// ---------------------------------------------------------------------------
// jsonErrorMessage
// ---------------------------------------------------------------------------
check('json check: valid → empty', () => eq(M.jsonErrorMessage('{"a": [1, 2]}'), ''));
check('json check: invalid → message', () => {
  const msg = M.jsonErrorMessage('{\n  "a": ,\n}');
  ok(msg.length > 0, 'expected a message');
});
check('json check: line/col when position is reported', () => {
  const msg = M.jsonErrorMessage('{\n  "a": 1,\n}');
  // V8-style engines include "at position N"; newer ones may not — only assert when position is present
  if (/position/i.test(msg)) ok(msg.includes('(line '), 'expected line/col in: ' + msg);
});

rmSync(tempDir, { recursive: true, force: true });

const total = passed + failures.length;
console.log('editor_syntax_check: ' + passed + '/' + total + ' passed');
if (failures.length > 0) {
  for (const f of failures) console.error('  FAIL ' + f);
  process.exit(1);
}
console.log('OK');
