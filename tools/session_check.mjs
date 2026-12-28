// Run with Node 24+ from the checkout. Exercise the production ArkTS methods
// with controlled RPC completion and lifecycle callbacks, without a device.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';

const noop = () => {};
const tick = () => new Promise(resolve => setImmediate(resolve));
const dir = '/private';
let token = 'a';
let core;
const prefs = new Map();
const settings = {
  init: noop, isReady: () => true,
  getBoolean: (k, fallback) => prefs.get(k) ?? fallback,
  setBoolean: (k, v) => prefs.set(k, v),
  getNumber: (_, fallback) => fallback, getString: (_, fallback) => fallback
};
let now = 100000;
const kit = {
  Date: { now: () => now }, fs: { accessSync: () => true },
  SettingsStore: { get: () => settings }, FeatureState: class {}, DEFAULT_DELAY_TEST_TIMEOUT: 5000,
  ConcordCore: { get: () => core },
  CoreSession: {
    socketPath: () => dir + '/concord.sock',
    read: () => token ? { socket: dir + '/concord.sock', token } : null,
    key: info => info?.token ?? '',
    clear: noop, clearSocket: noop
  },
  emptyProxyGroups: () => ({}), hilog: { info: noop, warn: noop, error: noop },
  VpnExtensionAbility: class { context = { filesDir: dir }; },
  installIntegrationHooks: noop, native: { clearProtectCallback: noop },
  setTimeout: () => 1, clearTimeout: noop
};
function load(file, name) {
  const src = readFileSync(new URL('../entry/src/main/ets/' + file + '.ets', import.meta.url), 'utf8')
    .replace(/^import [^;]+;/gm, '').replace(/^export (default )?/gm, '');
  return runInNewContext(stripTypeScriptTypes(src) + '\n' + name, { ...kit });
}
const Store = load('services/AppStore', 'AppStore');
const dials = [];
let gate;
let localStarts = 0;
core = {
  state: 'disconnected', external: false,
  getState() { return this.state; }, getDetail: () => '',
  isConnected() { return this.state === 'connected'; },
  isExternalActive() { return this.external; },
  isExternalConnected() { return this.external && this.isConnected(); },
  isLocalActive: () => false, isLocalRetired: () => false,
  startLocal: async () => { localStarts++; return false; },
  set(state) { this.state = state; this.emitState(state, 'test'); },
  async connectExternal(path, key) {
    dials.push(key);
    this.external = true;
    this.set('connecting');
    if (gate && !(await gate.promise)) { this.set('error'); return false; }
    this.set('connected');
    return true;
  },
  closeExternal() { this.external = false; this.set('disconnected'); },
  general: async () => ({ token }), listRules: async () => [token], lastWarnings: async () => [token]
};
for (const name of ['State','EngineStatus','Traffic','Proxies','Connections','Log','Dns','Route','Mesh','Events']) {
  core['on' + name] = cb => { core['emit' + name] = cb; };
  core['watch' + name] = async () => true;
}
const traffic = [];
core.watchTraffic = async (...args) => { traffic.push(args); return true; };
core.unwatch = kind => traffic.push(kind);
const store = new Store();
store.loadPersisted = store.startNetworkMonitor = store.startOwnerMonitor = noop;
gate = Promise.withResolvers();
const init = store.init(dir);
await store.syncCoreOwner();
assert.deepEqual(dials, ['a']);
gate.resolve(false);
await init;
await tick();
assert.equal(localStarts, 0, 'no local listener after transient cold dial failure');
gate = null;
await store.syncCoreOwner();
await tick();
assert.equal(store.coreOwner, 'extension');
assert.equal(store.general.token, 'a');
assert.deepEqual(traffic.at(-1), [1000, false, false], 'default counts all traffic');
kit.AppStore = { get: () => store };
const Settings = load('services/state/SettingsState', 'SettingsState');
const state = new Settings();
state.attach({ filesDir: dir, requestRender: noop });
state.setOnlyStatisticsProxy(true);
assert.deepEqual(traffic.slice(-2), ['traffic', [1000, true, false]], 'live preference replaces watch');
assert.equal(prefs.get('settings.onlyStatisticsProxy'), true);
const count = dials.length;
await store.syncCoreOwner();
assert.equal(dials.length, count, 'same session stays connected');

const stale = Promise.withResolvers();
core.general = () => stale.promise;
const old = store.refreshAll();
store.connections = [1];
store.trafficHistoryUp = [1];
store.selectedProfileId = 'saved';
core.general = async () => ({ token });
token = 'b';
await store.syncCoreOwner();
await tick();
assert.equal(dials.at(-1), 'b', 'token rotation without EOF');
assert.equal(store.connections.length + store.trafficHistoryUp.length, 0);
assert.equal(store.selectedProfileId, 'saved');
stale.resolve({ token: 'a' });
await old;
assert.deepEqual(traffic.at(-1), [1000, true, false], 'reconnect retains proxy-only');
state.setOnlyStatisticsProxy(false);
assert.deepEqual(traffic.slice(-2), ['traffic', [1000, false, false]]);
assert.equal(store.general.token, 'b', 'old reply discarded');
assert.equal(store.rules[0], 'b');

gate = Promise.withResolvers();
token = 'c';
const pending = store.syncCoreOwner();
store.onVpnStopRequested();
gate.resolve(true);
await pending;
await store.syncCoreOwner();
assert.equal(store.vpnActive, false, 'stop beats pending dial');
assert.equal(store.general, null);
assert.equal(dials.filter(t => t === 'c').length, 1);
gate = null;
token = 'd';
await store.syncCoreOwner();
assert.equal(store.vpnActive, true);
kit.AppStore = { get: () => store };
const stop = Promise.withResolvers();
kit.vpnExtension = { stopVpnExtensionAbility: () => stop.promise };
const Manager = load('services/VpnManager', 'VpnManager');
const stopping = Manager.stop();
token = 'replacement';
await store.syncCoreOwner();
stop.resolve();
await stopping;
assert.equal(store.vpnActive, true, 'late stop acknowledgement cannot retire a replacement');
core.set('disconnected');
assert.equal(store.coreOwner, 'none');
const offlineCount = traffic.length;
state.setOnlyStatisticsProxy(true);
assert.deepEqual(traffic.slice(offlineCount), ['traffic'], 'offline change removes old definition');
await store.syncCoreOwner();
await tick();
assert.deepEqual(traffic.at(-1), [1000, true, false], 'offline preference restored');
assert.equal(dials.filter(t => t === 'replacement').length, 2, 'same-token reconnect after EOF');
const applying = Promise.withResolvers();
store.profiles = [{ id: 'saved', path: 'saved.yaml' }];
store.saveProfiles = noop;
store.currentSelection = () => ({});
core.applyConfig = () => applying.promise;
const result = store.applyProfile('saved');
token = '';
core.isLocalRetired = () => true;
await store.syncCoreOwner();
assert.equal(localStarts, 0, 'retired local listener cannot be reopened');
assert.equal(store.coreOwner, 'none');
applying.reject(new Error('old session'));
assert.equal(await result, false);
assert.equal(store.lastApplyError, '', 'old failure discarded');
core.isLocalRetired = () => false;
await store.syncCoreOwner();
assert.equal(localStarts, 1);
assert.equal(store.vpnActive, false);

let destroys = 0;
const protect = Promise.withResolvers();
let protectCalls = 0;
kit.native.setProtectCallback = () => 0;
const conn = { create: async () => 8, protectProcessNet: async () => {
  if (++protectCalls === 2) await protect.promise;
},
  destroy: async () => { destroys++; } };
kit.vpnExtension = { createVpnConnection: () => conn };
let adoptions = 0;
kit.native.adoptFd = () => { adoptions++; return '1'; };
kit.AppStore = { get: () => ({ init: noop, notify: noop, settings: {}, selectedProfileId: '' }) };
kit.ProfilesState = { ensure: () => ({}) };
core.stop = noop;
core.state = 'connected';
const Extension = load('vpnextension/VpnExtension', 'FlClashVpnExtension');
const ext = new Extension();
const starting = ext.onCreate({});
await tick();
assert.equal(ext.tunFd, 8);
ext.onDestroy();
protect.resolve();
await starting;
await tick();
assert.equal(adoptions, 0, 'no fd adoption after destroy');
assert.equal(destroys, 1);
assert.equal(ext.store.vpnActive, false);
for (const mode of ['reject', 'throw', 'none', 'ok', 'meta-ok', 'meta-reject', 'destroy-pending', 'pre-protect-fails', 'callback-fails', 'destroy-pre']) {
  const calls = [];
  let callback;
  let protects = 0;
  const preGate = Promise.withResolvers();
  const applyGate = Promise.withResolvers();
  const metaOnly = mode.startsWith('meta-');
  const extensionStore = {
    init: noop, notify: noop, settings: {}, selectedProfileId: metaOnly || mode === 'none' ? '' : 'selected',
    lastApplyError: 'recipe failed', vpnActive: false,
    applySelectedForCore: async () => { calls.push('whole'); return true; }
  };
  kit.AppStore = { get: () => extensionStore };
  kit.ProfilesState = { ensure: () => {
    // profiles.json has no selectedId. attach() restores it from profile metadata.
    if (metaOnly) extensionStore.selectedProfileId = 'from-meta';
    return { applySelectedForCore: async () => {
      calls.push('recipe');
      if (!callback?.(42)) throw new Error('unprotected MMDB socket');
      if (mode === 'destroy-pending' || mode === 'ok') return applyGate.promise;
      if (mode === 'throw') throw new Error('recipe failed');
      return mode === 'pre-protect-fails' || mode === 'meta-ok';
    } };
  } };
  kit.vpnExtension.stopVpnExtensionAbility = async () => calls.push('stop');
  kit.vpnExtension.createVpnConnection = () => {
    calls.push('connection');
    return {
      create: async () => { calls.push('create'); return 8; },
      protectProcessNet: async () => {
        calls.push('protect');
        if (++protects === 1 && mode === 'pre-protect-fails') throw new Error('not created yet');
        if (mode === 'destroy-pre') await preGate.promise;
      },
      protect: async fd => calls.push('fd:' + fd),
      destroy: async () => calls.push('destroy')
    };
  };
  kit.native.setProtectCallback = cb => {
    calls.push('callback');
    if (mode === 'callback-fails') return -1;
    callback = cb;
    return 0;
  };
  kit.native.adoptFd = () => { calls.push('adopt'); return '1'; };
  kit.native.clearProtectCallback = () => calls.push('clearCallback');
  kit.CoreSession.clear = () => calls.push('clearSession');
  kit.CoreSession.clearSocket = () => calls.push('clearSocket');
  core.tunStart = async () => calls.push('tun');
  core.engineStart = async () => calls.push('engine');
  core.tunStop = async () => calls.push('tunStop');
  core.engineStop = async () => calls.push('engineStop');
  core.stop = () => calls.push('coreStop');
  const VPN = load('vpnextension/VpnExtension', 'FlClashVpnExtension');
  const vpn = new VPN();
  const starting = vpn.onCreate({});
  const cancelled = mode === 'destroy-pending' || mode === 'destroy-pre';
  const before = ['connection', 'protect'];
  if (mode !== 'destroy-pre') before.push('callback');
  if (!['none', 'destroy-pre', 'callback-fails'].includes(mode)) before.push('recipe', 'fd:42');
  if (cancelled || mode === 'ok') {
    await tick();
    assert.deepEqual(calls, before, 'no network takeover while recipe is pending');
    if (cancelled) vpn.onDestroy();
    preGate.resolve();
    applyGate.resolve(true);
  }
  await starting;
  const fail = mode === 'reject' || mode === 'throw' || mode === 'meta-reject' || mode === 'callback-fails';
  const cleanup = ['engineStop', 'clearSession', 'clearSocket'];
  if (fail || cancelled) {
    await tick();
    assert.deepEqual(calls, [...before, 'clearCallback', ...cleanup, 'destroy', 'coreStop', ...(fail ? ['stop'] : [])], mode);
    assert.equal(extensionStore.vpnActive, false);
  } else {
    assert.deepEqual(calls, [...before, 'create', 'protect', 'adopt', 'tun', 'engine'], mode);
    assert.equal(extensionStore.vpnActive, true);
    calls.length = 0;
    vpn.onDestroy();
    await tick();
    assert.deepEqual(calls, ['clearCallback', 'tunStop', ...cleanup, 'destroy', 'coreStop'], mode);
  }
  if (callback) assert.equal(callback(43), false, 'no protection after teardown');
}
const legacy = new Store();
legacy.role = 'extension';
legacy.selectedProfileId = 'selected';
legacy.profiles = [{id: 'selected', path: 'selected.yaml'}];
let wholeCalls = 0;
core.applyConfig = async () => { wholeCalls++; };
assert.equal(await legacy.applySelectedForCore(), false);
assert.equal(wholeCalls, 0, 'unsupported compose cannot bypass recipe in extension');

const retry = new Store();
retry.filesDir = dir;
retry.wireCoreSinks();
core.state = 'disconnected';
core.isLocalRetired = () => true;
token = 'recover';
gate = { promise: Promise.resolve(false) };
for (let i = 0; i < 5; i++) await retry.syncCoreOwner();
gate = null;
await retry.syncCoreOwner();
assert.equal(dials.filter(t => t === token).length, 5, 'fast retry capped');
now += 2000;
await retry.syncCoreOwner();
assert.equal(retry.vpnActive, true, 'sixth same-token dial after backoff');
core.isLocalRetired = () => false;
token = 'slow';
gate = { promise: Promise.resolve(false) };
for (let i = 0; i < 5; i++) await retry.syncCoreOwner();
now += 2000;
gate = null;
await retry.syncCoreOwner();
assert.equal(localStarts, 1, 'no additional local listener over a present socket');
assert.equal(retry.vpnActive, true);
console.log('PASS session handover, stale replies, stop/reconnect, extension teardown, profile failures, traffic prefs');
