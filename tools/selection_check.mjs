#!/usr/bin/env node
// node tools/selection_check.mjs (Node 22.13+). Exercise the actual ArkTS
// AppStore / ProfilesState / ProxiesState / ProxyApi with an in-memory core.
//
// Regression: selecting a node on the Proxies page (proxy.select) used to leave
// AppStore.general.selections at the pre-selection snapshot. Editing a profile
// (Config -> Edit -> Save) then re-applied that stale snapshot and rolled the
// node back. A successful select must refresh the cached selections for both
// currentSelection() copies (including computed pin and clear); a failed select
// must not touch them.
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const source = file => readFileSync(new URL('../entry/src/main/ets/services/' + file + '.ets', import.meta.url), 'utf8');
const body = file => source(file).replace(/^import [^;]+;/gm, '').replace(/^export /gm, '');
// ProxyModels and ProfileModels both declare parseProviderList; keep them apart
// while bundling the production sources into one scope.
const proxyModels = body('models/ProxyModels').replace(/\bparseProviderList\b/g, 'proxyModelsParseProviderList');
const proxyApi = body('ProxyApi').replace(/\bparseProviderList\b/g, 'proxyModelsParseProviderList');
const code = [
  'class Params { constructor() { this.map = {}; } set(key, value) { this.map[key] = value; return this; } build() { return this.map; } }',
  body('models/CoreModels'),
  body('models/ProfileModels'),
  proxyModels,
  body('Recipe'),
  body('ProfileApi'),
  body('AppStore'),
  body('state/ProfilesState'),
  body('state/ProxiesState'),
  proxyApi
].join('\n');

const files = new Map();
const dirs = new Set(['/app', '/app/profiles', '/app/profiles/providers']);
const fs = {
  OpenMode: { CREATE: 1, TRUNC: 2, WRITE_ONLY: 4 },
  openSync: path => ({ fd: path }),
  closeSync() {},
  writeSync(fd, bytes) {
    const text = typeof bytes === 'string' ? bytes : new TextDecoder().decode(bytes);
    files.set(fd, text);
    return typeof bytes === 'string' ? bytes.length : bytes.byteLength;
  },
  accessSync: path => dirs.has(path) || files.has(path),
  readTextSync: path => files.get(path),
  unlinkSync: path => files.delete(path),
  copyFileSync: (from, to) => files.set(to, files.get(from)),
  renameSync(from, to) {
    assert.ok(files.has(from), 'rename source ' + from);
    files.set(to, files.get(from));
    files.delete(from);
  },
  mkdirSync: path => dirs.add(path)
};

const sinks = {};
const coreState = {
  connected: true,
  selections: {},
  rejectSelect: false,
  changed: true,
  generalFails: false,
  generalCalls: 0,
  requests: [],
  applies: [],
  applyConfigs: []
};
const clone = value => JSON.parse(JSON.stringify(value));
const core = {
  isConnected: () => coreState.connected,
  general: async () => {
    coreState.generalCalls++;
    return coreState.generalFails ? null : {
      seq: 1,
      mode: 'rule',
      mixedPort: 7890,
      selections: { ...coreState.selections },
      raw: JSON.stringify({ selections: { ...coreState.selections } })
    };
  },
  request: async (method, params) => {
    coreState.requests.push({ method, params: clone(params) });
    assert.equal(method, 'proxy.select', 'unexpected RPC ' + method);
    if (coreState.rejectSelect) {
      throw new Error('select rejected');
    }
    if (params.proxy === '') {
      delete coreState.selections[params.group];
    } else {
      coreState.selections[params.group] = params.proxy;
    }
    return { changed: coreState.changed };
  },
  applyCompose: async (recipe, selection) => {
    coreState.applies.push(clone(selection));
    coreState.selections = clone(selection);
    return {};
  },
  applyConfig: async (path, selection) => {
    coreState.applyConfigs.push({ path, selection: clone(selection) });
    coreState.selections = clone(selection);
    return {};
  },
  listRules: async () => [],
  lastWarnings: async () => [],
  watchEngineState: async () => true,
  watchProxies: async () => true,
  watchConnections: async () => true,
  watchLogs: async () => true,
  watchTraffic: async () => true,
  watchRoute: async () => true,
  watchEvents: async () => true,
  unwatch: () => {},
  onIpcRebuild() {}
};
for (const name of ['State', 'EngineStatus', 'Traffic', 'Proxies', 'Connections', 'Log', 'Dns', 'Route', 'Mesh', 'Events']) {
  core['on' + name] = callback => {
    sinks[name] = callback;
  };
}

const settingsStore = {
  init() {},
  getString: (key, fallback) => fallback,
  getNumber: (key, fallback) => fallback,
  getBoolean: (key, fallback) => fallback,
  setString() {},
  setNumber() {},
  setBoolean() {}
};
const mock = {
  fs,
  http: {},
  util: {
    generateRandomUUID: () => randomUUID(),
    TextEncoder: class {
      encodeInto(text) {
        return new TextEncoder().encode(text);
      }
    }
  },
  connection: {},
  hilog: { info() {}, warn() {}, error() {} },
  ConcordCore: { get: () => core },
  SettingsStore: { get: () => settingsStore },
  OverrideState: { get: () => ({ get: () => null }) },
  FeatureState: class {},
  Strings: { t: key => key },
  K: new Proxy({}, { get: (_, key) => key }),
  providerDirectory: (dir, id) => dir + '/profiles/providers/' + id,
  CoreSession: { read: () => null, key: () => '', socketPath: () => '' }
};
const names = Object.keys(mock);
const { AppStore, ProfilesState, ProxiesState, ProxyApi } = Function(...names,
  stripTypeScriptTypes(code) +
  '\nreturn { AppStore, ProfilesState, ProxiesState, ProxyApi };')(...Object.values(mock));

const store = AppStore.get();
store.wireCoreSinks();
store.filesDir = '/app';
store.selectedProfileId = 'p1';
store.profiles = [
  { id: 'p1', name: 'P1', type: 'file', path: '/app/p1.yaml', url: '', selected: true, updatedAt: 1 },
  { id: 'p2', name: 'P2', type: 'file', path: '/app/p2.yaml', url: '', selected: false, updatedAt: 1 }
];
files.set('/app/p1.yaml', 'proxies: []\n');
files.set('/app/p2.yaml', 'proxies: []\n');
files.set('/app/profiles_meta.json', JSON.stringify({
  selectedId: 'p1',
  order: ['p1', 'p2'],
  items: {},
  selections: { p1: { main: 'A', auto: 'B' } }
}));

const snapshot = (mainNow, autoFixed, autoNow) => ({
  order: ['main', 'auto'],
  groups: [
    {
      name: 'main', type: 'Selector', now: mainNow, all: ['A', 'B', 'C', 'D'],
      testUrl: '', hidden: false, icon: '', emptyFallback: ''
    },
    {
      name: 'auto', type: 'URLTest', now: autoNow, all: ['A', 'B'], fixed: autoFixed,
      testUrl: 'https://example.test/204', expectedStatus: '204', hidden: false, icon: '',
      emptyFallback: ''
    }
  ],
  nodes: ['A', 'B', 'C', 'D'].map(name => ({ name, type: 'Direct' }))
});

const profiles = ProfilesState.ensure();
profiles.tryLoad();
const proxies = new ProxiesState();
proxies.connected = true;

function emitProxies(snap) {
  store.onProxiesState(snap);
  proxies.applyState(snap);
}

async function seedCore(selections, mainNow = 'A', autoFixed = '', autoNow = 'A') {
  coreState.selections = clone(selections);
  coreState.generalFails = false;
  coreState.rejectSelect = false;
  coreState.changed = true;
  store.general = await core.general();
  emitProxies(snapshot(mainNow, autoFixed, autoNow));
}

// 1. Old rollback reproduction: switch node on Proxies page, then Edit -> Save.
await seedCore({ main: 'A', auto: 'B' }, 'A', 'B', 'B');
assert.deepEqual(profiles.currentSelection(), { main: 'A', auto: 'B' });
assert.deepEqual(store.currentSelection(), { main: 'A', auto: 'B' });
const generalCallsBeforeSelect = coreState.generalCalls;
await proxies.select('main', 'B');
assert.equal(coreState.generalCalls, generalCallsBeforeSelect,
  'select reuses cached general selections without an extra config.general RPC');
assert.deepEqual(coreState.requests.at(-1), {
  method: 'proxy.select', params: { group: 'main', proxy: 'B' }
});
assert.deepEqual(coreState.selections, { main: 'B', auto: 'B' });
assert.deepEqual(profiles.currentSelection(), { main: 'B', auto: 'B' },
  'ProfilesState.currentSelection follows a successful select');
assert.deepEqual(store.currentSelection(), { main: 'B', auto: 'B' },
  'AppStore.currentSelection follows a successful select');

profiles.renameProfile('p1', 'P1 renamed');
assert.equal(await profiles.reapplyIfSelected('p1'), true);
assert.deepEqual(coreState.applies.at(-1), { main: 'B', auto: 'B' },
  'Edit -> Save re-applies the fresh pick, not the old snapshot');
assert.deepEqual(JSON.parse(files.get('/app/profiles_meta.json')).selections.p1,
  { main: 'B', auto: 'B' }, 'selection persistence keeps the fresh pick');
assert.equal(files.has('/app/profiles_selections.json'), false,
  'full meta persist clears the selection sidecar');

// Raw whole-profile apply (AppStore.applyProfile) uses its own currentSelection copy.
assert.equal(await store.applyProfile('p1'), true);
assert.deepEqual(coreState.applyConfigs.at(-1).selection, { main: 'B', auto: 'B' },
  'raw AppStore.applyProfile re-applies the fresh pick');

// 2. Startup seeding: applySelectedForCore fetches config.general before apply.
store.general = { selections: { main: 'STALE' }, raw: '' };
coreState.selections = { main: 'C', auto: 'B' };
assert.equal(await store.applySelectedForCore(), true);
assert.deepEqual(store.general.selections, { main: 'C', auto: 'B' },
  'startup seeding refreshes general from core');
assert.deepEqual(coreState.applyConfigs.at(-1).selection, { main: 'C', auto: 'B' });

// 3. Watch-driven refreshAll still updates the cached picks.
coreState.selections = { main: 'D', auto: 'B' };
await store.refreshAll();
assert.deepEqual(store.general.selections, { main: 'D', auto: 'B' });
assert.deepEqual(profiles.currentSelection(), { main: 'D', auto: 'B' });

// 4. A slow refreshAll reply cannot overwrite a newer post-select snapshot.
const oldReply = Promise.withResolvers();
const newReply = Promise.withResolvers();
const queue = [oldReply, newReply];
const realGeneral = core.general;
core.general = () => queue.shift().promise;
coreState.selections = { main: 'D', auto: 'B' };
const refreshing = store.refreshAll();
const selecting = ProxyApi.get().select('main', 'A');
newReply.resolve({ seq: 2, mode: 'rule', mixedPort: 7890, selections: { main: 'A', auto: 'B' }, raw: '{}' });
await selecting;
assert.deepEqual(store.general.selections, { main: 'A', auto: 'B' });
oldReply.resolve({ seq: 1, mode: 'rule', mixedPort: 7890, selections: { main: 'D', auto: 'B' }, raw: '{}' });
await refreshing;
core.general = realGeneral;
assert.deepEqual(store.general.selections, { main: 'A', auto: 'B' },
  'stale refreshAll reply discarded after newer select refresh');

// 4b. stateChanged events update the cache for selects made outside ProxyApi
// (dashboard group cycling, external controller, core dropping a dead pin).
await seedCore({ main: 'A', auto: 'B' }, 'A', 'B', 'B');
store.general = { seq: 7, selections: { main: 'A', auto: 'B' }, raw: '{}' };
const sendSelected = (seq, group, proxy) => sinks.Events({
  type: 'stateChanged',
  seq,
  raw: {
    type: 'stateChanged',
    seq,
    origin: 'host',
    change: { type: 'selected', group, proxy }
  }
});
sendSelected(8, 'main', 'D');
assert.deepEqual(store.general.selections, { main: 'D', auto: 'B' });
assert.deepEqual(profiles.currentSelection(), { main: 'D', auto: 'B' });
sendSelected(7, 'main', 'A');
assert.deepEqual(store.general.selections, { main: 'D', auto: 'B' },
  'stale stateChanged event is ignored');
sendSelected(9, 'main', '');
assert.deepEqual(store.general.selections, { auto: 'B' },
  'clear stateChanged event removes the pick');

// 5. A rejected select must not mutate the cache.
await seedCore({ main: 'A', auto: 'B' }, 'A', 'B', 'B');
coreState.rejectSelect = true;
await proxies.select('main', 'C');
assert.equal(proxies.lastMessage, 'select rejected');
assert.deepEqual(coreState.selections, { main: 'A', auto: 'B' });
assert.deepEqual(store.general.selections, { main: 'A', auto: 'B' },
  'failed select leaves AppStore.general.selections untouched');
assert.deepEqual(profiles.currentSelection(), { main: 'A', auto: 'B' });
assert.deepEqual(store.currentSelection(), { main: 'A', auto: 'B' });
coreState.rejectSelect = false;

// 6. Computed group pin / clear (and changed=false pin refresh).
await seedCore({ main: 'A' }, 'A', '', 'A');
await proxies.select('auto', 'B');
assert.deepEqual(coreState.requests.at(-1).params, { group: 'auto', proxy: 'B' });
assert.deepEqual(profiles.currentSelection(), { main: 'A', auto: 'B' },
  'computed pin is cached');
emitProxies(snapshot('A', 'B', 'B'));
// Pinning the live member can return changed=false yet still adds the pick.
await seedCore({ main: 'A' }, 'A', '', 'A');
coreState.changed = false;
await proxies.select('auto', 'B');
assert.deepEqual(profiles.currentSelection(), { main: 'A', auto: 'B' },
  'changed=false pin still refreshes cached selections');
assert.deepEqual(store.currentSelection(), { main: 'A', auto: 'B' });
// Tapping the pinned member clears the computed pick (proxy: '').
emitProxies(snapshot('A', 'B', 'B'));
await proxies.select('auto', 'B');
assert.deepEqual(coreState.requests.at(-1).params, { group: 'auto', proxy: '' });
assert.deepEqual(store.general.selections, { main: 'A' },
  'computed clear removes the pick from cache');
assert.deepEqual(profiles.currentSelection(), { main: 'A' });
assert.deepEqual(store.currentSelection(), { main: 'A' });
// clearSelection() uses the same refresh path.
emitProxies(snapshot('A', '', 'A'));
await proxies.select('auto', 'B');
emitProxies(snapshot('A', 'B', 'B'));
await proxies.clearSelection('auto');
assert.deepEqual(coreState.requests.at(-1).params, { group: 'auto', proxy: '' });
assert.deepEqual(store.general.selections, { main: 'A' });

// Clearing the only selection leaves an authoritative empty map (not watch `now`).
await seedCore({ auto: 'B' }, 'A', 'B', 'B');
await proxies.clearSelection('auto');
assert.deepEqual(store.general.selections, {});
assert.deepEqual(profiles.currentSelection(), {},
  'cleared computed group is not re-pinned from watch now');
assert.deepEqual(store.currentSelection(), {});
assert.equal(await profiles.reapplyIfSelected('p1'), true);
assert.deepEqual(coreState.applies.at(-1), {},
  'Edit -> Save after clear applies an empty selection map');

// Before any general snapshot exists, currentSelection still falls back to watch now,
// and a successful select seeds the general snapshot.
store.general = null;
assert.deepEqual(profiles.currentSelection(), { main: 'A', auto: 'B' },
  'watch fallback preserved while general is unavailable');
assert.deepEqual(store.currentSelection(), { main: 'A', auto: 'B' });
await proxies.select('main', 'B');
assert.deepEqual(store.general.selections, { main: 'B' },
  'select refreshes an absent general snapshot too');
assert.deepEqual(profiles.currentSelection(), { main: 'B' });

// 7. Profile switch saves picks per profile and restores them (persistence).
await seedCore({ main: 'C' }, 'C', '', 'A');
assert.equal(await profiles.applyProfile('p2'), true);
assert.deepEqual(coreState.applies.at(-1), {}, 'new profile starts with no picks');
assert.equal(store.selectedProfileId, 'p2');
let meta = JSON.parse(files.get('/app/profiles_meta.json'));
assert.equal(meta.selectedId, 'p2');
assert.deepEqual(meta.selections.p1, { main: 'C' }, 'previous profile picks persisted');

coreState.selections = {};
store.general = await core.general();
assert.equal(await profiles.applyProfile('p1'), true);
assert.deepEqual(coreState.applies.at(-1), { main: 'C' },
  'returning to a profile restores its persisted picks');
assert.equal(store.selectedProfileId, 'p1');
meta = JSON.parse(files.get('/app/profiles_meta.json'));
assert.equal(meta.selectedId, 'p1');
assert.deepEqual(meta.selections.p1, { main: 'C' });

// Extension startup path: applySelectedForCore uses persisted picks without
// overwriting them with an empty live selection.
coreState.selections = { main: 'OTHER' };
assert.equal(await profiles.applySelectedForCore(), true);
assert.deepEqual(coreState.applies.at(-1), { main: 'C' });

// 8. Regression: a pick made on the Proxies page survives a VPN reconnect.
// The extension restarts with a fresh process/core, so applySelectedForCore
// must use the persisted mirror updated by proxy.select (not the snapshot
// from the last profile apply).
await seedCore({ main: '自动选择' }, '自动选择', '', '自动选择');
const metaBeforePick = files.get('/app/profiles_meta.json');
const callsBeforePick = coreState.generalCalls;
await proxies.select('main', '故障转移');
assert.deepEqual(coreState.selections, { main: '故障转移' });
assert.equal(coreState.generalCalls, callsBeforePick,
  'proxy.select does not refetch config.general when a snapshot exists');
assert.equal(files.get('/app/profiles_meta.json'), metaBeforePick,
  'proxy.select does not rewrite the full profiles_meta.json');
const pickSidecar = JSON.parse(files.get('/app/profiles_selections.json'));
assert.deepEqual(pickSidecar.profiles.p1, { main: '故障转移' },
  'proxy.select persists only selections to the sidecar');
assert.equal(pickSidecar.iconSets, undefined, 'selection sidecar omits metadata/icon sets/scripts');
const reconnected = new ProfilesState();
reconnected.tryLoad();
store.general = null;
coreState.selections = {};
assert.equal(await reconnected.applySelectedForCore(), true);
assert.deepEqual(coreState.applies.at(-1), { main: '故障转移' },
  'reconnect startup apply keeps 故障转移 instead of the old snapshot');

// A rejected select must not rewrite the persisted selection.
const persistedBeforeReject = files.get('/app/profiles_meta.json');
const sidecarBeforeReject = files.get('/app/profiles_selections.json');
await seedCore({ main: '故障转移' }, '故障转移', '', 'A');
coreState.rejectSelect = true;
await proxies.select('main', 'B');
assert.equal(proxies.lastMessage, 'select rejected');
assert.equal(files.get('/app/profiles_meta.json'), persistedBeforeReject,
  'rejected select leaves profiles_meta.json untouched');
assert.equal(files.get('/app/profiles_selections.json'), sidecarBeforeReject,
  'rejected select leaves the selection sidecar untouched');
coreState.rejectSelect = false;

// Clear selection persists an authoritative empty map across reconnect too.
await seedCore({ main: '故障转移' }, '故障转移', '', 'A');
await proxies.clearSelection('main');
assert.deepEqual(store.general.selections, {});
assert.deepEqual(JSON.parse(files.get('/app/profiles_selections.json')).profiles.p1, {},
  'clearSelection persists the authoritative empty selection sidecar');
const afterClear = new ProfilesState();
afterClear.tryLoad();
store.general = null;
coreState.selections = { main: 'STALE' };
assert.equal(await afterClear.applySelectedForCore(), true);
assert.deepEqual(coreState.applies.at(-1), {},
  'reconnect after clear does not resurrect the old pick');

console.log('PASS selection refresh on pin/clear, failed-select isolation, apply and persistence, reconnect resume');
