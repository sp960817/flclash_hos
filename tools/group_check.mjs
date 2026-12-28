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
const picker = source('components/customprofile/GroupIconPicker');
const filter = picker.slice(picker.indexOf('  private filterIcons('), picker.indexOf('  build()'));
const code = [
  'class IconSetIcon {} export class Picker {', filter, '}',
  source('services/models/CoreModels'), source('services/models/EditorModels'),
  'const util = {generateRandomUUID: () => "id"};', api,
  'export class Form { draftClone(){return this.draft.clone()} groupNames(){return []}',
  'setDraft(next){this.draft=next}', form, '}'
].join('\n');
const js = stripTypeScriptTypes(code);
const { EditorApi, Form, Picker, PROXY_GROUP_KINDS, CustomProfileDraft } =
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
console.log('PASS: gallery search/deduplication/ranking, URL fragments, 5 group types add/edit/clear, clone, YAML round trip, advanced group/provider and root fields');
