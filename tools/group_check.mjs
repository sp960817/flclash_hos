// Run with Node 24+. Exercise the actual ArkTS codec without the HarmonyOS kits.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

function source(file) {
  return readFileSync(new URL('../entry/src/main/ets/' + file + '.ets', import.meta.url), 'utf8');
}
const api = source('services/EditorApi').replace(/^import [^;]+;/gm, '');
const page = source('components/customprofile/CustomProfilePage');
const form = page.slice(page.indexOf('  private startAddGroup()'), page.indexOf('  private deleteGroup('));
const saveForm = page.slice(page.indexOf('  private saveProfile()'), page.indexOf('  // ---- reusable builders'));
const picker = source('components/customprofile/GroupIconPicker');
const filter = picker.slice(picker.indexOf('  private filterIcons('), picker.indexOf('  build()'));
const code = [
  'class IconSetIcon {} export class Picker {', filter, '}',
  source('services/models/CoreModels'), source('services/models/EditorModels'),
  'const util = {generateRandomUUID: () => "id"};', api,
  source('services/ProfileDns'),
  'export class Form { draftClone(){return this.draft.clone()} groupNames(){return []} proxyNames(){return []}',
  page.slice(page.indexOf('  private reserved('), page.indexOf('  private proxyNames(')),
  'setDraft(next){this.draft=next}', form, saveForm, '}'
].join('\n');
const js = stripTypeScriptTypes(code);
const { dnsExit, withExit, renameDns, EditorApi, Form, Picker, PROXY_GROUP_KINDS, CustomProfileDraft } =
  await import('data:text/javascript;base64,' + Buffer.from(js).toString('base64'));

const gallery = new Picker();
gallery.sets = [
  { name: 'A', icons: [{name: 'Japan', url: 'jp'}, {name: 'HK', url: 'hk'}] },
  { name: 'B', icons: [{name: 'Tokyo', url: 'jp'}] }
];
gallery.suggested = 'hk';
gallery.filterIcons('');
assert.deepEqual(gallery.choices.map(item => item.url), ['hk', 'jp']);
gallery.filterIcons('TOKYO');
assert.deepEqual(gallery.choices.map(item => item.url), ['jp']);

const icon = "https://cdn.example/a'b.png?x=1&y=2#dark";
const save = draft => EditorApi.buildProfileYaml(draft.clone());
const read = yaml => EditorApi.parseProfileYaml(yaml);
const formPage = new Form();
for (const type of PROXY_GROUP_KINDS) {
  formPage.draft = new CustomProfileDraft();
  formPage.startAddGroup();
  assert.equal(formPage.gIcon, '');
  formPage.gType = type;
  formPage.gName = '测试';
  formPage.gMembers = ['DIRECT', '节点'];
  formPage.gUse = ['provider'];
  formPage.gIcon = '  ' + icon + ' ';
  formPage.submitGroup();
  const yaml = save(formPage.draft);
  assert.equal(yaml.match(/    icon:/g)?.length, 1);
  formPage.draft = read(yaml);
  formPage.startEditGroup(0);
  assert.equal(formPage.gIcon, icon);
  assert.deepEqual(formPage.gMembers, ['DIRECT', '节点']);
  assert.deepEqual(formPage.gUse, ['provider']);
  assert.equal(save(formPage.draft), yaml);
  formPage.gIcon = '';
  formPage.submitGroup();
  assert.doesNotMatch(save(formPage.draft), /    icon:/);
}
formPage.draft = read(`mixed-port: 7890
dns:
  enable: true
  nameserver: [1.1.1.1]
proxy-providers:
  pool:
    type: inline
    health-check: {enable: true, interval: 60}
    payload: [{name: test, type: http, server: example.org, port: 80}]
proxy-groups:
- name: Auto
  type: select
  include-all: true
  filter: '港|日'
  interval: 0
  lazy: false
  timeout: 1500
  icon: '🚀' # current icon
- {name: Balance, type: load-balance, strategy: round-robin, use: [pool], hidden: true}
rules:
- MATCH,Auto
`);
formPage.startEditGroup(0);
assert.equal(formPage.gIcon, '🚀');
formPage.gIcon = 'set:my/icons';
formPage.submitGroup();
const yaml = save(formPage.draft);
const edited = read(yaml);
assert.equal(edited.groups[0].icon, 'set:my/icons');
assert.equal(edited.groups[0].extraFields.get('filter'), '港|日');
assert.equal(edited.groups[0].interval, 0);
assert.equal(edited.groups[0].lazy, false);
assert.equal(edited.groups[0].timeout, 1500);
assert.equal(edited.groups[1].extraFields.get('strategy'), 'round-robin');
assert.equal(edited.groups[1].extraFields.get('hidden'), true);
assert.equal(JSON.parse(edited.proxyProviders[0].payload[0]).port, 80);
assert.match(yaml, /health-check: .*"interval":60/);
assert.match(yaml, /mixed-port: 7890/);
assert.match(yaml, /dns: .*"enable":true/);
assert.match(yaml, /MATCH,Auto/);
assert.equal(save(edited), yaml);
const hashes = read(`proxy-groups:
  - name: first
    icon: https://example.com/#frag # comment
  - name: second
    icon: 'quoted #hash' # comment
`);
assert.deepEqual(hashes.groups.map(g => g.icon), ['https://example.com/#frag', 'quoted #hash']);
for (const rules of ['[MATCH,DIRECT]', '["MATCH,DIRECT"]']) {
  const original = read(`proxy-groups:
  - name: A
    type: select
    proxies: [DIRECT]
    filter: |
      HK|JP
rules: ${rules}
`);
  formPage.draft = original.clone();
  formPage.startEditGroup(0);
  formPage.gIcon = icon;
  formPage.submitGroup();
  const updated = save(formPage.draft);
  const reopened = read(updated);
  assert.equal(reopened.groups[0].extraFields.get('filter'), 'HK|JP\n');
  assert.equal(reopened.groups[0].icon, icon);
  assert.equal(reopened.rules.length, rules.includes('"') ? 1 : 2);
  assert.match(updated, /rules:\n  - 'MATCH,DIRECT'|rules:\n  - MATCH\n  - DIRECT/);
  assert.equal(save(reopened), updated);
}
const literal = read('proxy-groups:\n- name: X\n  filter: |-\n    #regex\n\n    JP\n  proxies: [DIRECT]\n');
assert.equal(literal.groups[0].extraFields.get('filter'), '#regex\n\nJP');
assert.deepEqual(literal.groups[0].members, ['DIRECT']);
for (const bad of ['filter: >\n      folded', 'filter: foo\n      unconsumed']) {
  const partial = read('proxy-groups:\n  - name: A\n    ' + bad + '\nrules: ["MATCH,DIRECT"]');
  assert.ok(partial.parseError);
  assert.equal(save(partial), '');
  formPage.draft = partial.clone();
  formPage.saveProfile();
  assert.match(formPage.message, /Unsupported YAML/);
}
const kept = read('proxy-groups:\r\n- name: A\r\n  filter: |+\r\n    HK\r\n\r\nrules: ["MATCH,A"]');
assert.equal(read(save(kept)).groups[0].extraFields.get('filter'), 'HK\n\n');
kept.rules[0].target = 'DIRECT';
assert.match(save(kept), /MATCH,DIRECT/);
console.log('PASS: literal block icon-only edits, partial save guard, gallery search/deduplication/ranking, URL fragments, 5 group types add/edit/clear, clone, YAML round trip, advanced group/provider and root fields');

const dnsDraft = new CustomProfileDraft();
dnsDraft.dns = { enable: true, nameserver: ['https://dns.test/dns-query#h3=true&Tokyo%201'],
  'nameserver-policy': { 'geosite:cn': ['223.5.5.5#DIRECT'] }, ipv6: true };
const copy = dnsDraft.clone();
renameDns(copy.dns, 'Tokyo 1', '日本 2');
assert.equal(dnsExit(copy.dns.nameserver[0]), '日本 2');
assert.equal(dnsExit(dnsDraft.dns.nameserver[0]), 'Tokyo 1');
assert.equal(withExit('2001:db8::1','DIRECT'), '[2001:db8::1]#DIRECT');
assert.equal(withExit(copy.dns.nameserver[0], ''), 'https://dns.test/dns-query#h3=true');
const roundtrip = EditorApi.parseProfileYaml(EditorApi.buildProfileYaml(copy));
assert.deepEqual(roundtrip.dns, copy.dns);
console.log('PASS DNS form, policy, IPv6, escaping, rename and YAML round trip');
