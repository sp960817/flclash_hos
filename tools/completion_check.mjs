#!/usr/bin/env node
// node tools/completion_check.mjs (Node 22.13+). Runs actual ArkTS logic in memory.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const source = path => readFileSync(new URL('../entry/src/main/ets/' + path, import.meta.url), 'utf8');
const engine = source('services/EditorCompletion.ets');
const page = source('components/editor/EditorPage.ets');
const load = async code => import('data:text/javascript;base64,' +
  Buffer.from(stripTypeScriptTypes(code)).toString('base64'));
const { editorCompletions, completionEdit } = await load(engine);

function options(input, lang = 'yaml') {
  const pos = input.indexOf('|');
  assert.ok(pos >= 0);
  return editorCompletions(input.replace('|', ''), lang, pos, pos);
}
const labels = input => options(input).map(x => x.label);
const js = input => options(input, 'javascript').map(x => x.label);
function apply(input, label, expected, language = 'yaml') {
  const item = options(input, language).find(x => x.label === label);
  assert.ok(item, input + ' missing ' + label);
  assert.deepEqual(completionEdit(input.replace('|', ''), item),
    { text: expected.replace('|', ''), caret: expected.indexOf('|') });
}

apply('# 🚀\nmix|\nmode: rule', 'mixed-port', '# 🚀\nmixed-port: |\nmode: rule');
apply('mix|: 7890', 'mixed-port', 'mixed-port|: 7890');
apply('proxy-g|', 'proxy-groups', 'proxy-groups:\n  - |');
apply('proxy-groups:\r\n  - pro|', 'proxies', 'proxy-groups:\r\n  - proxies:\r\n      - |');
assert.deepEqual(labels('dns: # resolver\n  en|\n  enable: true'), ['enhanced-mode']);
assert.deepEqual(labels('dns:\n  enhanced-mode: fa|'), ['fake-ip']);
assert.deepEqual(labels('mode: "g|"'), ['global']);
assert.ok(labels('proxies:\n  - name: a\n    type: vmess\n    alt|').includes('alterId'));
assert.ok(!labels('proxies:\n  - name: a\n    alt|\n    type: ss').includes('alterId'));
assert.ok(!labels('external-controller-|').includes('external-controller-tls'));
assert.deepEqual(labels('mode: rule # gl|'), []);
assert.deepEqual(labels('hosts:\n  example: 1.1.1.1\n  exa|'), ['example']);

const profile = 'proxies:\n  - name: node-a\n    type: vmess\n  - {name: node-b, type: trojan}\n' +
  'proxy-groups:\n  - name: Proxy\n    type: select\n    proxies:\n      - node-a\n' +
  'rule-providers:\n  ads:\n    type: http\nrules:\n  - ';
apply('rules:\n- dsuf|', 'DOMAIN-SUFFIX', 'rules:\n- DOMAIN-SUFFIX,|');
apply('rules:\n  - AN|', 'AND', 'rules:\n  - AND,((|))');
assert.deepEqual(labels(profile + 'RULE-SET,a|'), ['ads']);
assert.equal(labels(profile + 'DOMAIN,example.com,Pr|')[0], 'Proxy');
assert.deepEqual(labels(profile + 'MATCH,GL|'), ['GLOBAL']);
assert.deepEqual(labels(profile + 'GEOIP,CN,DIRECT,no|'), ['no-resolve']);
assert.deepEqual(labels(profile + 'AND,((DOMAIN,a),(NET|'), ['NETWORK']);
const names = options(profile + 'AND,((DOMAIN,a),(NETWORK,udp)),node|');
assert.deepEqual(names.map(x => x.label), ['node-a', 'node-b']);
assert.equal(names[1].detail, 'trojan');
assert.deepEqual(labels('proxy-groups:\n  - name: G\n    proxies: [DIRECT, REJ|]'), ['REJECT', 'REJECT-DROP']);
assert.deepEqual(labels('proxy-groups:\n  - name: G\n    proxies: [DIRECT, GL|]'), []);

apply('config.prox|; return config', 'proxy-groups', "config['proxy-groups']|; return config", 'javascript');
apply('config.proxies.fil|;', 'filter', 'config.proxies.filter(|);', 'javascript');
apply('console.lo|()', 'log', 'console.log|()', 'javascript');
apply('proxies.push({\n  skip|})', 'skip-cert-verify', "proxies.push({\n  'skip-cert-verify': |})", 'javascript');
assert.equal(js("config['proxy-p|']")[0], 'proxy-providers');
assert.deepEqual(js("config.proxies?.[0]?.type === 'hyst|"), ['hysteria', 'hysteria2']);
assert.deepEqual(js("proxy?.['type'] === 'hyst|"), ['hysteria', 'hysteria2']);
assert.deepEqual(js("group.type === 'hyst|"), []);
assert.deepEqual(js("({ type: 'vm|"), ['vmess']);
assert.deepEqual(js('if (ok) {\n ret|'), ['return']);
assert.ok(js('const connections = [];\n con|').includes('connections'));
for (const input of ['// con|', '/*\nconfig.prox|', "const a = 'con|"]) {
  assert.deepEqual(js(input), []);
}
assert.deepEqual(editorCompletions('mix', 'yaml', 1, 3), []);
assert.deepEqual(editorCompletions('mix', 'yaml', 3, 3, true), []);
assert.deepEqual(editorCompletions('mix', 'text', 3, 3), []);
assert.deepEqual(editorCompletions('mix', 'json', 3, 3), []);
assert.equal(labels(' '.repeat(150000) + '\nmix|')[0], 'mixed-port');
assert.deepEqual(editorCompletions('mix' + 'a'.repeat(200000), 'yaml', 3, 3), []);

// Exercise EditorPage's actual click/undo/redo guards with a controller stub.
// This does not simulate ArkUI rendering, focus dispatch or keyboard behavior.
function methodRange(first, endExclusive) {
  const start = page.indexOf('  private ' + first + '(');
  const end = page.indexOf('  private ' + endExclusive + '(');
  assert.ok(start >= 0 && end > start, 'Missing EditorPage method range ' + first + ' to ' + endExclusive);
  return page.slice(start, end);
}
const { Harness } = await load(engine + `
const MAX_HISTORY = 100;
class CompletionFrame { constructor(move) { this.move = move; } }
export class Harness {
  getUIContext() { return { postFrameCallback: frame => frame.move() }; }
  recomputeMatches() {}
  ${methodRange('dismissSuggestions', 'isDirty')}
  ${methodRange('updateText', 'editorHeight')}
}`);
function harness() {
  const text = 'mix\nmode: rule';
  const controller = { pos: 3, getCaretOffset() { return { index: this.pos }; },
    caretPosition(pos) { this.pos = pos; } };
  const instance = Object.assign(new Harness(), { lineTotal: 1, editorFocused: true, selectionCollapsed: true, revision: 0,
    history: [text], historyIndex: 0, language: 'yaml', controller, suggestions: options('mix|\nmode: rule') });
  instance.updateText(text);
  return instance;
}
const editor = harness();
editor.acceptSuggestion(editor.suggestions[0]);
assert.equal(editor.text, 'mixed-port: \nmode: rule');
assert.equal(editor.controller.pos, 'mixed-port: '.length);
assert.equal(editor.history.length, 2);
assert.equal(editor.lineTotal, 2);
editor.undo();
assert.equal(editor.text, 'mix\nmode: rule');
editor.redo();
assert.equal(editor.text, 'mixed-port: \nmode: rule');
const lines = harness();
lines.applyEdit('first\r\n\nlast\n');
assert.equal(lines.lineTotal, 4);
assert.equal(lines.gutterText(), '1\n2\n3\n4');
lines.undo();
assert.equal(lines.lineTotal, 2);
lines.redo();
assert.equal(lines.lineTotal, 4);
lines.applyEdit('');
assert.equal(lines.lineTotal, 1);
assert.equal(lines.gutterText(), '1');
for (const guard of [{ readOnly: true }, { highlightMode: true }, { selectionCollapsed: false },
  { editorFocused: false }, { findOpen: true }, { controller: { getCaretOffset: () => ({ index: 2 }) } }]) {
  const blocked = Object.assign(harness(), guard);
  blocked.acceptSuggestion(blocked.suggestions[0]);
  assert.equal(blocked.history.length, 1);
}
console.log('PASS completion: YAML, rules, script, caret insertion, line counts, gutter, undo/redo and guards');
