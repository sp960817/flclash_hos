#!/usr/bin/env node
// Node 22.13+. Exercise the actual ArkTS methods with in-memory kit and transport doubles.
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { randomUUID } from 'node:crypto';

const source = file => readFileSync(new URL('../entry/src/main/ets/services/' + file + '.ets', import.meta.url), 'utf8');
const code = ['models/CoreModels', 'models/ProfileModels', 'Recipe', 'ProfileApi', 'state/ProfilesState']
  .map(source).join('\n').replace(/^import [^;]+;/gm, '').replace(/^export /gm, '');
const files = new Map();
let failMeta = false;
const fs = {
  OpenMode: {}, openSync: path => ({fd: path}), closeSync() {},
  writeSync(path, bytes) {
    files.set(path, new TextDecoder().decode(bytes));
    return bytes.byteLength;
  },
  accessSync: path => files.has(path), readTextSync: path => files.get(path),
  unlinkSync: path => files.delete(path),
  copyFileSync: (from, to) => files.set(to, files.get(from)),
  renameSync(from, to) {
    if (failMeta && to.endsWith('profiles_meta.json')) throw Error('disk full');
    assert(files.has(from));
    files.set(to, files.get(from));
    files.delete(from);
  }
};
const good = 'proxies: [{name: 新节点}]';
const old = 'proxies: [{name: old}]';
const age = '-----BEGIN AGE ENCRYPTED FILE-----\nlocked';
let body = good, status = 200, online = true, reject = false;
const http = {
  RequestMethod: {}, HttpDataType: {},
  createHttp: () => ({
    destroy() {},
    request: async () => ({responseCode: status, result: body, header: {'subscription-userinfo':'total=500'}})
  })
};
const calls = [];
const core = {
  isConnected: () => online,
  decryptConfig: async (_, key) => ({text: key === 'right' ? good : ''}),
  async request(method, params) {
    if (!online) throw Error('offline');
    if (method === 'convert.subscription') {
      return {proxies: files.get(params.profile.path) === 'links' ? [{name:'converted'}] : []};
    }
    assert.equal(method, 'profile.preview');
    assert.equal(params.document, true);
    const text = files.get(params.compose.source.path);
    if (text === 'links' || text === 'malformed') throw new RpcError('bad YAML', 'rejected', 0, null);
    return text.startsWith('proxies:') ? {proxies:[{name:'node',type:'ss'}]} : {};
  },
  async applyCompose(recipe, picks) {
    calls.push([files.get(recipe.source.path), picks]);
    if (reject) throw Error('apply rejected');
    return {};
  }
};
const store = {
  filesDir: '/app', profiles: [], selectedProfileId: 'a', lastApplyError: '', core,
  general: {selections: {group: 'A'}}, notify() {}, refreshAll: async () => {},
  addProfileFromContent(name, text, type, url) {
    const item = {name, type, url, path:'/app/import.yaml', id:'import'};
    files.set(item.path, text);
    this.profiles.push(item);
    return item;
  }
};
const params = source('ConcordCore').match(/export class Params [^]*?\n}/)[0].slice(7);
const {ProfilesState, RpcError} = Function('fs','http','util','AppStore','ConcordCore','FeatureState','Strings','K','providerDirectory',
  stripTypeScriptTypes(params + '\n' + code) + '\nreturn {ProfilesState, RpcError}')(
  fs, http, {generateRandomUUID:() => randomUUID(), TextEncoder:class { encodeInto(s) {return new TextEncoder().encode(s);} }},
  {get:()=>store}, {get:()=>core}, class {}, {t:()=> 'key required'}, {}, (dir, id) => dir + '/profiles/providers/' + id);
const state = new ProfilesState();
for (const id of ['a','b']) {
  const path = '/app/' + id + '.yaml';
  files.set(path, old);
  store.profiles.push({id, path, url:'https://example.test/' + id, type:'url', updatedAt:1, selected:id==='a'});
}
const a = store.profiles[0];
const meta = state.metaOf('a');
meta.providersPath = '/untrusted.yaml';
assert.equal(state.recipeOptionsFor(a).providersPath, '/app/profiles/providers/a');
assert.deepEqual(state.currentSelection(), {group:'A'});
meta.lastUpdateMs = 1;
meta.subscriptionInfo = {total:10,toJson:()=>({total:10})};
function unchanged() {
  assert.equal(files.get(a.path), old);
  assert.equal(meta.lastUpdateMs, 1);
  assert.equal(a.updatedAt, 1);
  assert.equal(meta.subscriptionInfo.total, 10);
  assert.equal(state.isUpdating('a'), false);
  assert.deepEqual([...files.keys()].filter(k => !['/app/a.yaml','/app/b.yaml','/app/profiles_meta.json'].includes(k)), []);
}
for (body of ['', '  ', '<html>login', '{"error":"expired"}', 'malformed', age]) {
  assert.equal(await state.updateProfile('a'), false);
  unchanged();
}
meta.ageSecretKey = 'wrong';
assert.equal(await state.updateProfile('a'), false);
unchanged();
body = good;
status = 206;
assert.equal(await state.updateProfile('a'), false);
status = 200;
unchanged();
assert.equal(calls.length, 0);
reject = true;
assert.equal(await state.updateProfile('a'), false);
assert.equal(state.lastError(), 'apply rejected');
unchanged();
assert.equal(await state.reapplyIfSelected('b'), true);
assert.equal(await state.reapplyIfSelected('a'), false);
assert.equal(await state.applyProfile('b'), false);
assert.equal(store.selectedProfileId, 'a');
assert.equal(a.selected, true);
assert.deepEqual(calls.at(-1)[1], {});
reject = false;
failMeta = true;
assert.equal(await state.updateProfile('a'), false);
assert.equal(calls.at(-1)[0], old);
unchanged();
failMeta = false;
reject = true;
meta.autoUpdate = true;
meta.autoUpdateIntervalMinutes = 1;
const beforeAuto = calls.length;
await state.autoTick();
assert.equal(calls.length, beforeAuto + 1);
unchanged();
const count = calls.length;
assert.equal(await state.updateAll(), 1);
assert.equal(calls.length, count + 1);
assert.equal(state.message, 'failed 1');
unchanged();
assert.equal(files.get('/app/b.yaml'), good);
assert.equal(JSON.parse(files.get('/app/profiles_meta.json')).selectedId,'a');
reject = false;
const pending = state.updateProfile('a');
assert.equal(await state.updateProfile('a'), false);
a.url = 'https://example.test/changed';
assert.equal(await pending, false);
unchanged();
body = age;
meta.ageSecretKey = 'right';
assert.equal(await state.updateProfile('a'), true);
assert.equal(files.get(a.path), good);
assert.equal(meta.subscriptionInfo.total, 500);
assert(meta.lastUpdateMs > 1);
assert.equal(await state.applyProfile('b'), true);
store.general.selections.group = 'B';
assert.equal(await state.applyProfile('a'), true);
assert.deepEqual(calls.at(-1)[1], {group:'A'});
online = false;
assert.equal(await state.reapplyIfSelected('a'), true);
assert.equal(await state.applyProfile('b'), false);
assert.equal(JSON.parse(files.get('/app/profiles_meta.json')).selectedId, 'b');
online = true;
body = 'malformed';
assert.equal((await state.importFromUrl('https://example.test/c')).ok, false);
assert.equal(store.profiles.length, 2);
body = 'links';
assert.equal((await state.importFromUrl('https://example.test/c')).ok, true);
assert.match(files.get('/app/import.yaml'), /converted/);
console.log('PASS subscription download, validation, conversion, rollback, batch, selection and import');
