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
const kit = {
  ConcordCore: { get: () => core },
  CoreSession: {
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
await store.syncCoreOwner();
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
const conn = { create: async () => 8, protectProcessNet: () => protect.promise,
  destroy: async () => { destroys++; } };
kit.vpnExtension = { createVpnConnection: () => conn };
let adoptions = 0;
kit.native.adoptFd = () => { adoptions++; return '1'; };
kit.AppStore = { get: () => ({ init: noop, notify: noop, settings: {} }) };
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
console.log('PASS session handover, stale replies, stop/reconnect, extension teardown');
