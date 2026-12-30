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
let uptimeNow = 5000;
let startAt = 90000;
let startUptime = 4000;
const journal = [];
const kit = {
  VpnDiagnostics: { record: (...args) => journal.push(args), init: noop, attach: noop },
  Date: { now: () => now }, fs: { accessSync: () => true },
  sessionUptimeMs: () => uptimeNow,
  computeSessionElapsedMs: (startedAt, startedUptimeMs, wallNow, uptimeNow) => {
    if (startedUptimeMs > 0 && uptimeNow > 0) {
      return uptimeNow < startedUptimeMs ? -1 : Math.floor(uptimeNow - startedUptimeMs);
    }
    if (startedAt > 0 && wallNow >= startedAt) return Math.floor(wallNow - startedAt);
    return -1;
  },
  SettingsStore: { get: () => settings }, FeatureState: class {}, DEFAULT_DELAY_TEST_TIMEOUT: 5000,
  ConcordCore: { get: () => core },
  CoreSession: {
    socketPath: () => dir + '/concord.sock',
    read: () => token ? { socket: dir + '/concord.sock', token, startedAt: startAt, startedUptimeMs: startUptime } : null,
    inspect: () => {
      const info = kit.CoreSession.read();
      return info ? { status: 'ok', info, error: '' } : { status: 'missing', info: null, error: '' };
    },
    key: info => info?.token ?? '',
    stopIfVacant: async (_, stop) => stop(), markRunning: () => true
  },
  emptyProxyGroups: () => ({}), hilog: { info: noop, warn: noop, error: noop },
  VpnExtensionAbility: class { context = { filesDir: dir }; },
  installIntegrationHooks: noop, native: { ownsListener: () => true, clearProtectCallback: noop, protectFailures: () => 0 },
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
  onIpcRebuild: noop,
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
assert.equal(store.sessionStartedAt, 90000);
assert.equal(store.sessionStartedUptimeMs, 4000);
assert.equal(store.sessionElapsedMs(), 1000);
const wallBefore = now;
now = 50;
assert.equal(store.sessionElapsedMs(), 1000, 'wall-clock rollback ignored');
now = wallBefore;
uptimeNow = 5000 + 86400000;
assert.equal(store.sessionElapsedMs(), 86401000, 'deep sleep and cross-day elapsed');
uptimeNow = 1000;
assert.equal(store.sessionElapsedMs(), -1, 'rebooted stale session is unknown');
uptimeNow = 5000;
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

assert.equal(store.tunReady, true);
startAt = startUptime = 0;
await store.syncCoreOwner();
assert.equal(store.tunReady, false, 'attached IPC can still be preparing TUN');
assert.equal(store.vpnActive, true, 'preparing extension remains stoppable');
startAt = 90000;
startUptime = 4000;
await store.syncCoreOwner();
assert.equal(store.tunReady, true, 'same owner markRunning promotes readiness');
assert.equal(dials.length, count);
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
assert.equal(store.vpnStopEpoch, 1, 'real stop bumps the stop epoch');
assert.equal(store.vpnSessionKey, '', 'real stop clears the attached session key');
assert.equal(store.sessionStartedAt, 0, 'stop clears session start');
assert.equal(store.sessionStartedUptimeMs, 0);
assert.equal(store.sessionElapsedMs(), -1);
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
assert.equal(store.confirmTunnel('d'), true);
const stopping = Manager.stop();
assert.equal(store.tunReady, false, 'stop intent invalidates readiness without waiting for the RPC');
assert.equal(store.vpnStopEpoch, 1, 'pending stop cannot commit an epoch');
token = 'replacement';
assert.equal(store.confirmTunnel('d'), false);
await store.syncCoreOwner();
assert.equal(store.confirmTunnel('replacement'), true, 'old pending stop cannot suppress new VPN');
const savedInspectAtAck = kit.CoreSession.inspect;
kit.CoreSession.inspect = () => ({ status: 'error', info: null, error: 'io' });
stop.resolve();
await stopping;
kit.CoreSession.inspect = savedInspectAtAck;
assert.equal(store.vpnActive, true, 'late stop acknowledgement with read error cannot retire a replacement');
assert.equal(store.vpnStopEpoch, 1, 'stale stop acknowledgement cannot bump the stop epoch');
assert.equal(store.vpnSessionKey, 'replacement', 'stale stop keeps the replacement session key');
assert.equal(core.external, true, 'replacement external connection stays attached');
assert.equal(store.coreOwner, 'extension');
core.set('disconnected');
assert.equal(store.coreOwner, 'none');
assert.equal(store.vpnSessionKey, '', 'disconnect clears the attached session key');
assert.equal(store.sessionStartedAt, 0, 'disconnect clears session start');
assert.equal(store.sessionStartedUptimeMs, 0);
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
kit.AppStore = { get: () => ({ init: noop, notify: noop, startTunnelMonitor: noop, stopTunnelMonitor: noop, setCoreRecoveryHandler: noop, settings: {}, selectedProfileId: '' }) };
kit.ProfilesState = { ensure: () => ({}) };
core.ownsPublication = () => true;
core.clearPublication = () => false;
core.markTunnelRunning = () => kit.CoreSession.markRunning(dir);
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
  const replies = [];
  const lateProtect = Promise.withResolvers();
  kit.native.finishProtect = (id, ok) => replies.push([id, ok]);
  let protects = 0;
  const preGate = Promise.withResolvers();
  const applyGate = Promise.withResolvers();
  const metaOnly = mode.startsWith('meta-');
  const extensionStore = {
    init: noop, notify: noop, startTunnelMonitor: noop, stopTunnelMonitor: noop, setCoreRecoveryHandler: noop, settings: {}, selectedProfileId: metaOnly || mode === 'none' ? '' : 'selected',
    lastApplyError: 'recipe failed', vpnActive: false,
    applySelectedForCore: async () => { calls.push('whole'); return true; }
  };
  kit.AppStore = { get: () => extensionStore };
  kit.ProfilesState = { ensure: () => {
    // profiles.json has no selectedId. attach() restores it from profile metadata.
    if (metaOnly) extensionStore.selectedProfileId = 'from-meta';
    return { applySelectedForCore: async () => {
      calls.push('recipe');
      callback(42, 1);
      assert.deepEqual(replies, [], 'protect never succeeds synchronously');
      await tick();
      assert.deepEqual(replies, [[1, true]]);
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
      protect: fd => {
        if (fd === 44) return Promise.reject(new Error('refused'));
        if (fd === 45) return lateProtect.promise;
        if (fd === 46) throw new Error('bad fd');
        calls.push('fd:' + fd);
        return Promise.resolve();
      },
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
  core.clearPublication = () => {
    if (!core.ownsPublication()) return false;
    calls.push('clearSession', 'clearSocket');
    return true;
  };
  kit.CoreSession.markRunning = () => { calls.push('markRunning'); return true; };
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
    assert.deepEqual(calls, [...before, 'create', 'protect', 'adopt', 'tun', 'markRunning', 'engine'], mode);
    assert.equal(extensionStore.vpnActive, true);
    calls.length = 0;
    callback(44, 3);
    callback(45, 4);
    await tick();
    assert.deepEqual(replies.at(-1), [3, false], 'rejection reaches Concord');
    callback(46, 5);
    assert.deepEqual(replies.at(-1), [5, false], 'synchronous SDK failure');
    vpn.onDestroy();
    lateProtect.resolve();
    await tick();
    assert.deepEqual(replies.at(-1), [4, false], 'late success after destroy is refused');
    await tick();
    assert.deepEqual(calls, ['clearCallback', 'tunStop', ...cleanup, 'destroy', 'coreStop'], mode);
  }
  if (callback) {
    callback(43, 2);
    assert.deepEqual(replies.at(-1), [2, false], 'no protection after teardown');
  }
}
{
  // tun.start is the running confirmation: engine.start may hang for its RPC
  // timeout, but the session start must already be persisted.
  const calls = [];
  const hangStore = {
    init: noop, notify: noop, startTunnelMonitor: noop, stopTunnelMonitor: noop, setCoreRecoveryHandler: noop, settings: {}, selectedProfileId: '', lastApplyError: '', vpnActive: false
  };
  kit.AppStore = { get: () => hangStore };
  kit.ProfilesState = { ensure: () => ({ applySelectedForCore: async () => true }) };
  kit.vpnExtension.stopVpnExtensionAbility = async () => {};
  kit.vpnExtension.createVpnConnection = () => ({
    create: async () => 8, protectProcessNet: async () => {}, protect: async () => {},
    destroy: async () => calls.push('destroy')
  });
  kit.native.setProtectCallback = () => 0;
  kit.native.clearProtectCallback = noop;
  kit.native.adoptFd = () => '1';
  kit.CoreSession.markRunning = () => { calls.push('markRunning'); return true; };
  core.clearPublication = () => {
    if (!core.ownsPublication()) return false;
    calls.push('clearSession', 'clearSocket');
    return true;
  };
  const engineGate = Promise.withResolvers();
  core.tunStart = async () => calls.push('tun');
  core.engineStart = async () => { calls.push('engine:start'); return engineGate.promise; };
  core.tunStop = async () => calls.push('tunStop');
  core.engineStop = async () => calls.push('engineStop');
  core.stop = () => calls.push('coreStop');
  core.state = 'connected';
  const VPN = load('vpnextension/VpnExtension', 'FlClashVpnExtension');
  const vpn = new VPN();
  const starting = vpn.onCreate({});
  for (let i = 0; i < 5; i++) await tick();
  assert.deepEqual(calls, ['tun', 'markRunning', 'engine:start'],
    'session start stamped right after tun.start while engine.start hangs');
  assert.equal(hangStore.vpnActive, true, 'extension readiness does not wait behind engine.start');
  engineGate.resolve(true);
  await starting;
  assert.equal(hangStore.vpnActive, true);
  vpn.onDestroy();
  await tick();
  calls.length = 0;
  const tunGate = Promise.withResolvers();
  core.tunStart = () => { calls.push('tun'); return tunGate.promise; };
  const pendingTun = new VPN();
  const inFlight = pendingTun.onCreate({});
  await tick();
  assert.deepEqual(calls, ['tun']);
  core.ownsPublication = () => false;
  pendingTun.onDestroy();
  await tick();
  tunGate.resolve();
  await inFlight;
  assert.deepEqual(calls, ['tun', 'tunStop', 'engineStop', 'destroy', 'coreStop'],
    'late tun.start cannot publish readiness or unlink replacement files');
  assert.equal(hangStore.vpnActive, false);
  core.ownsPublication = () => true;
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

// A present-but-unreadable session file is not an absent one: keep the
// attached external session/timing/key and do not dial or start local.
{
  const beforeDials = dials.length;
  const beforeLocal = localStarts;
  const savedInspect = kit.CoreSession.inspect;
  kit.CoreSession.inspect = () => ({ status: 'error', info: null, error: 'io' });
  await retry.syncCoreOwner();
  assert.equal(dials.length, beforeDials, 'read error does not dial');
  assert.equal(localStarts, beforeLocal, 'read error does not start local');
  assert.equal(retry.vpnActive, true, 'read error keeps attached session');
  assert.equal(retry.vpnSessionKey, 'slow', 'read error keeps validated session key');
  assert.equal(core.external, true);
  kit.CoreSession.inspect = () => ({ status: 'missing', info: null, error: '' });
  await retry.syncCoreOwner();
  assert.equal(retry.vpnActive, false, 'missing session closes external');
  assert.equal(retry.coreOwner, 'none');
  assert.equal(retry.vpnSessionKey, '', 'missing session clears session key');
  assert.equal(core.external, false);
  kit.CoreSession.inspect = savedInspect;
}

// Verification after a successful dial still requires an ok snapshot with the
// same token; an unreadable file must close the unverified connection.
{
  const vStore = new Store();
  vStore.filesDir = dir;
  vStore.wireCoreSinks();
  vStore.loadPersisted = vStore.startNetworkMonitor = vStore.startOwnerMonitor = noop;
  vStore.refreshAll = async () => {};
  core.state = 'disconnected';
  core.external = false;
  core.isLocalRetired = () => true;
  token = 'verify';
  let calls = 0;
  const savedInspect = kit.CoreSession.inspect;
  kit.CoreSession.inspect = () => {
    calls++;
    return calls === 1
      ? { status: 'ok', info: { socket: dir + '/concord.sock', token: 'verify', startedAt: 1, startedUptimeMs: 1 }, error: '' }
      : { status: 'error', info: null, error: 'io' };
  };
  await vStore.syncCoreOwner();
  assert.equal(calls, 2, 'verification uses a second snapshot');
  assert.equal(core.external, false, 'unverifiable session cannot stay attached');
  assert.equal(vStore.vpnActive, false);
  kit.CoreSession.inspect = savedInspect;
  core.isLocalRetired = () => false;
}

// CoreSession file: running stamp survives re-read, legacy files load safely, markRunning is idempotent.
const files = new Map();
let fsClock = 700000;
let bootClock = 123456;
const locks = new Set();
const memFs = {
  OpenMode: { CREATE: 1, TRUNC: 2, WRITE_ONLY: 4 },
  accessSync: p => files.has(p),
  unlinkSync: p => files.delete(p),
  openSync: p => ({
    fd: p,
    tryLock(exclusive) {
      assert.equal(exclusive, true);
      if (locks.has(p)) throw Error('busy');
      locks.add(p);
    },
    unlock() { assert.ok(locks.delete(p)); }
  }),
  writeSync: (fd, text) => files.set(fd, text),
  closeSync: () => {},
  renameSync: (a, b) => { files.set(b, files.get(a)); files.delete(a); },
  readTextSync: p => files.get(p) ?? ''
};
const sessionModule = runInNewContext(stripTypeScriptTypes(
  readFileSync(new URL('../entry/src/main/ets/services/CoreSession.ets', import.meta.url), 'utf8')
    .replace(/^import [^;]+;/gm, '').replace(/^export /gm, '')
) + '\n({ CoreSession, sessionUptimeMs })', {
  fs: memFs,
  util: { generateRandomUUID: () => crypto.randomUUID() },
  Date: { now: () => fsClock },
  systemDateTime: { TimeType: { STARTUP: 0 }, getUptime: () => bootClock }
});
const CS = sessionModule.CoreSession;
const sdir = '/sandbox';
const token32 = '0123456789abcdef0123456789abcdef';
assert.equal(CS.write(sdir, '/sandbox/concord.sock', token32), true);
let info = CS.read(sdir);
assert.equal(info.startedAt, 0);
assert.equal(info.startedUptimeMs, 0);
assert.equal(CS.markRunning(sdir, 0, 'unrelated'), false, 'late token cannot mark a replacement');
assert.equal(CS.markRunning(sdir, 1212), false, 'stale extension cannot stamp another owner');
assert.equal(CS.markRunning(sdir), true);
info = CS.read(sdir);
assert.equal(info.token, token32);
assert.equal(info.socket, '/sandbox/concord.sock');
assert.equal(info.startedAt, 700000);
assert.equal(info.startedUptimeMs, 123456);
// Interleave B immediately before A's final atomic rename, after all A checks.
{
  const dir = '/interleaved';
  const socket = CS.socketPath(dir);
  assert.ok(CS.write(dir, socket, 'A'));
  const rename = memFs.renameSync;
  let publishedB;
  memFs.renameSync = (from, to) => {
    memFs.renameSync = rename;
    assert.ok(CS.write(dir, socket, 'B'));
    publishedB = files.get(CS.path(dir));
    rename(from, to);
  };
  assert.equal(CS.markRunning(dir, 0, 'A'), false);
  assert.ok(publishedB);
  assert.equal(files.get(CS.path(dir)), publishedB, 'late A cannot overwrite B');
  assert.equal(CS.read(dir).startedAt, 0);
  assert.ok(CS.markRunning(dir, 0, 'B'));
  assert.equal(CS.read(dir).startedAt, fsClock);
  assert.ok(CS.clear(dir, 'B'));
  assert.ok(![...files.keys()].some(k => k.startsWith(dir + '/')));
}
// A validated its ownership before teardown. B can win before A acquires
// the publication lock, but never between the locked read and unlink.
{
  const dir = '/retire';
  const path = CS.path(dir);
  const socket = CS.socketPath(dir);
  assert.ok(CS.write(dir, socket, 'A'));
  const retired = CS.read(dir);
  assert.ok(CS.write(dir, socket, 'B'));
  files.set(socket, 'B listener');
  assert.equal(CS.clear(dir, retired.token, () => true), false);
  assert.equal(CS.inspect(dir).status, 'ok');
  assert.equal(CS.read(dir).token, 'B');
  assert.equal(files.get(socket), 'B listener');
  const unlink = memFs.unlinkSync;
  let overlap;
  memFs.unlinkSync = p => {
    if (p === path) overlap = CS.write(dir, socket, 'C');
    return unlink(p);
  };
  assert.ok(CS.clear(dir, 'B', () => true));
  memFs.unlinkSync = unlink;
  assert.equal(overlap, false, 'publisher excluded during final unlink');
  assert.ok(CS.write(dir, socket, 'C'));
  assert.equal(CS.clear(dir, 'B'), false);
  assert.equal(CS.read(dir).token, 'C');
  assert.ok(CS.clear(dir, 'C'));
  let stops = 0;
  files.set(path, 'broken');
  await CS.stopIfVacant(dir, async () => stops++);
  files.delete(path);
  files.set(socket, 'starting');
  await CS.stopIfVacant(dir, async () => stops++);
  assert.equal(stops, 0, 'unknown owner or new listener vetoes ability stop');
  files.delete(socket);
  const access = memFs.accessSync;
  memFs.accessSync = p => {
    if (p === socket) throw Error('listener status unknown');
    return access(p);
  };
  await CS.stopIfVacant(dir, async () => stops++);
  assert.equal(stops, 0);
  memFs.accessSync = access;
  await CS.stopIfVacant(dir, async () => { throw Error('stop failed'); });
  assert.equal(locks.size, 0, 'failed global stop releases publication lock');
  const stopGate = Promise.withResolvers();
  const stopping = CS.stopIfVacant(dir, () => stopGate.promise);
  assert.equal(CS.write(dir, socket, 'D'), false);
  stopGate.resolve();
  await stopping;
  assert.ok(CS.write(dir, socket, 'D'));
  assert.equal(locks.size, 0);
}
fsClock += 9999;
bootClock += 999999;
assert.equal(CS.markRunning(sdir), true);
info = CS.read(sdir);
assert.equal(info.startedAt, 700000, 'markRunning never resets an existing start');
assert.equal(info.startedUptimeMs, 123456);
assert.equal(CS.markRunning('/missing'), false);
assert.equal(sessionModule.sessionUptimeMs(), 123456 + 999999);
files.set('/sandbox/concord-session.json', JSON.stringify({ socket: '/sandbox/concord.sock', token: 'legacy' }));
info = CS.read(sdir);
assert.equal(info.startedAt, 0, 'legacy session without stamp stays unknown');
assert.equal(info.startedUptimeMs, 0);
files.delete('/sandbox/concord-session.json');
assert.equal(CS.inspect(sdir).status, 'missing', 'absent session file is missing');
files.set('/sandbox/concord-session.json', 'not json');
assert.equal(CS.read(sdir), null);
assert.equal(CS.inspect(sdir).status, 'error', 'malformed JSON is a read error');
assert.equal(CS.inspect(sdir).info, null);
files.set('/sandbox/concord-session.json', '');
assert.equal(CS.inspect(sdir).status, 'error', 'empty file is a read error');
files.set('/sandbox/concord-session.json', JSON.stringify({ socket: '/sandbox/concord.sock' }));
assert.equal(CS.inspect(sdir).status, 'error', 'missing token is a read error');
files.set('/sandbox/concord-session.json', JSON.stringify({ socket: '', token: 'x' }));
assert.equal(CS.inspect(sdir).status, 'error', 'empty socket is a read error');
files.set('/sandbox/concord-session.json', JSON.stringify({ socket: {}, token: 42 }));
assert.equal(CS.inspect(sdir).status, 'error', 'non-string socket/token are rejected');
assert.equal(CS.read(sdir), null);
files.set('/sandbox/concord-session.json', JSON.stringify({ socket: '/sandbox/concord.sock', token: 42 }));
assert.equal(CS.inspect(sdir).status, 'error', 'numeric token is rejected');
files.set('/sandbox/concord-session.json', JSON.stringify({ socket: {}, token: 'abc' }));
assert.equal(CS.inspect(sdir).status, 'error', 'object socket is rejected');
files.set('/sandbox/concord-session.json', JSON.stringify({ socket: '/sandbox/concord.sock', token: ['abc'] }));
assert.equal(CS.inspect(sdir).status, 'error', 'array token is rejected');
files.set('/sandbox/concord-session.json', '[]');
assert.equal(CS.inspect(sdir).status, 'error', 'array payload is rejected');
files.set('/sandbox/concord-session.json', '42');
assert.equal(CS.inspect(sdir).status, 'error', 'primitive payload is rejected');

// A session replacement between validation and timing must not leak the new
// session's start into the old connection: one snapshot serves both.
const snapA = { socket: dir + '/concord.sock', token: 'snapA', startedAt: 111, startedUptimeMs: 222 };
const snapB = { socket: dir + '/concord.sock', token: 'snapB', startedAt: 999, startedUptimeMs: 888 };
const savedRead = kit.CoreSession.read;
let snapReads = 0;
kit.CoreSession.read = () => (++snapReads === 1 ? snapA : snapB);
// onCoreState path: validation and timing from the same first snapshot.
const stateStore = new Store();
stateStore.loadPersisted = stateStore.startNetworkMonitor = stateStore.startOwnerMonitor = noop;
stateStore.refreshAll = async () => {};
stateStore.sessionAttemptKey = 'snapA';
core.external = true;
core.state = 'connected';
stateStore.onCoreState('connected', 'test');
assert.equal(stateStore.sessionStartedAt, snapA.startedAt, 'connected state uses validated snapshot timing');
assert.equal(stateStore.sessionStartedUptimeMs, snapA.startedUptimeMs);
assert.equal(snapReads, 1, 'connected state reads the session snapshot once');

// syncCoreOwner path: post-connect verification and timing share one read.
let ownerReads = 0;
kit.CoreSession.read = () => (++ownerReads <= 2 ? snapA : snapB);
const fakeCore = {
  state: 'disconnected', external: false,
  getState() { return this.state; }, getDetail: () => '',
  isConnected() { return this.state === 'connected'; },
  isExternalActive() { return this.external; },
  isExternalConnected() { return this.external && this.isConnected(); },
  isLocalActive: () => false, isLocalRetired: () => true,
  async connectExternal() { this.external = true; this.state = 'connected'; return true; },
  closeExternal() { this.external = false; this.state = 'disconnected'; }
};
const savedCoreGet = kit.ConcordCore.get;
kit.ConcordCore.get = () => fakeCore;
const ownerStore = new Store();
kit.ConcordCore.get = savedCoreGet;
ownerStore.filesDir = dir;
ownerStore.loadPersisted = ownerStore.startNetworkMonitor = ownerStore.startOwnerMonitor = noop;
await ownerStore.syncCoreOwner();
assert.equal(ownerStore.coreOwner, 'extension');
assert.equal(ownerStore.sessionStartedAt, snapA.startedAt, 'post-connect timing uses validated snapshot');
assert.equal(ownerStore.sessionStartedUptimeMs, snapA.startedUptimeMs);
assert.equal(ownerReads, 2, 'initial snapshot + one verified snapshot, no second timing read');
kit.CoreSession.read = savedRead;
// Separate VM contexts model the two processes. Simulate partial writes,
// concurrent append, truncated tails, process replacement, and storage failure.
{
  const disk = new Map();
  let clock = 1730000000000, syncs = 0, closes = 0, full = false;
  const fs = {
    OpenMode: { APPEND: 1, CREATE: 2, WRITE_ONLY: 4 },
    accessSync: path => disk.has(path),
    statSync: path => ({ size: disk.get(path).length }),
    readTextSync: path => disk.get(path) ?? '',
    openSync: (fd, flags) => { assert.equal(flags, 7); return { fd }; },
    writeSync: (fd, data) => {
      if (full) throw Error('disk full');
      const part = data.slice(0, 19);
      disk.set(fd, (disk.get(fd) ?? '') + part);
      return part.length;
    },
    fdatasyncSync: () => syncs++,
    closeSync: () => closes++,
    renameSync: (a, b) => { disk.set(b, disk.get(a)); disk.delete(a); }
  };
  const rawSource = readFileSync(new URL(
    '../entry/src/main/ets/services/VpnDiagnostics.ets', import.meta.url), 'utf8')
    .replace(/^import [^;]+;/gm, '').replace(/^export /gm, '');
  const source = stripTypeScriptTypes(rawSource);
  const processLog = () => runInNewContext(source + '\nVpnDiagnostics', { fs, Date: { now: () => ++clock } });
  const ui = processLog(), owner = processLog();
  ui.init(dir, false);
  owner.init(dir, true, 1001);
  ui.attach(1001);
  for (let i = 0; i < 2600; i++) {
    ui.record('keepCancel', [i]);
    owner.record('tunSample', [i, 0, 0, 3, 0]);
  }
  assert.equal(syncs, 5200);
  assert.equal(disk.size, 4);
  for (const text of disk.values()) {
    assert.ok(text.length <= 48 * 1024);
    assert.doesNotMatch(text, /token|socket|concord.sock/);
  }
  const file = dir + '/vpn-ext.log';
  disk.set(file, disk.get(file) + '\n{"time":');
  const restarted = processLog();
  restarted.init(dir, true, 1002);
  restarted.record('extCreate');
  const recent = ui.recent();
  assert.deepEqual([...recent.slice(0, 3)].map(r => [r.id, r.event]), [
    [1002, 'extCreate'], [1001, 'tunSample'], [1001, 'keepCancel']
  ]);
  assert.equal(recent[1].values[0], 2599);
  full = true;
  restarted.record('tunReady');
  assert.equal(closes, syncs + 1, 'file closed even on error');
  const locales = ['EN', 'ES', 'FR', 'JA', 'KO', 'RU', 'ZH'];
  for (const locale of locales) {
    const entries = [0, 1, 2, 3, 4].map(n => readFileSync(new URL(
      '../entry/src/main/ets/services/l10n/' + locale + '_' + n + '.ets', import.meta.url), 'utf8')).join('');
    assert.ok(entries.includes('manualBundleNameHint'));
    for (const [, event] of rawSource.slice(0, rawSource.indexOf('class VpnDiagnostics')).matchAll(/'([a-zA-Z]+)'/g)) {
      assert.ok(entries.includes('diag_' + event), locale + '/' + event);
    }
  }
}
console.log('PASS diagnostic rotation, cross-process merge, torn tail, storage failure, generated keys, asynchronous protect, TUN fences');
console.log('PASS session handover, stale replies, stop/reconnect, extension teardown, profile failures, traffic prefs, CoreSession timing, single-snapshot timing');
