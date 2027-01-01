// Node 24+. Run production store, subscriptions and connection book with a fake transport.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';

const noop = () => {};
const tick = () => new Promise(resolve => setImmediate(resolve));
const intervals = new Map(), timers = new Map();
let id = 0, watcher, stops = 0, destroys = 0, fail = false;
const journal = [];
const VpnDiagnostics = { session: () => 17, record: (...args) => journal.push(args), attach: noop };
const env = {
  VpnDiagnostics,
  SESSION_FILE_NAME: 'concord-session.json',
  fs: { createWatcher(dir, mask, cb) {
    watcher = cb;
    return { start: noop, stop: () => stops++ };
  } },
  setInterval(cb, ms) { intervals.set(++id, { callback: cb, ms }); return id; },
  clearInterval: key => intervals.delete(key),
  setTimeout(cb, ms) { timers.set(++id, { callback: cb, ms: ms ?? 0 }); return id; },
  clearTimeout: key => timers.delete(key),
  hilog: { info: noop, warn: noop, error: noop },
  Params: class {
    constructor() { this.values = {}; }
    set(key, value) { this.values[key] = value; return this; }
    build() { return this.values; }
  },
  SettingsStore: { get: () => ({ init: noop, getBoolean: (_, fallback) => fallback }) },
  http: { RequestMethod: {}, HttpDataType: {}, createHttp: () => ({
    async request() {
      if (fail) throw new Error('transport failed');
      return { responseCode: 200, result: 'profile' };
    },
    destroy: () => destroys++
  }) }
};
function load(name, exports) {
  const source = readFileSync(new URL('../entry/src/main/ets/services/' + name + '.ets', import.meta.url), 'utf8')
    .replace(/^import [^;]+;/gm, '').replace(/^export /gm, '');
  return runInNewContext(stripTypeScriptTypes(source) + '\n' + exports, env);
}
const intervalMs = () => [...intervals.values()].map(entry => entry.ms);
async function fireTimerByMs(ms) {
  for (const [key, entry] of timers) {
    if (entry.ms === ms) {
      timers.delete(key);
      entry.callback();
      await tick();
      return true;
    }
  }
  return false;
}
async function fireInterval() {
  const first = intervals.entries().next();
  if (first.done) return false;
  const [key, entry] = first.value;
  intervals.delete(key);
  entry.callback();
  await tick();
  await tick();
  if (intervals.size === 0) {
    // A real setInterval keeps firing when the callback leaves the interval unchanged.
    intervals.set(key, entry);
  }
  return true;
}
const models = readFileSync(new URL('../entry/src/main/ets/services/models/CoreModels.ets', import.meta.url), 'utf8');
Object.assign(env, await import('data:text/javascript;base64,' + Buffer.from(stripTypeScriptTypes(models)).toString('base64')));
const reqModels = load('models/RequestsModels',
  '({applyConnDelta, applyConnSnapshot, buildConnFacets, cloneConnFilter, connTotals, emptyConnFilter, emptyMitmFilter, filterConnRecords, parseConnPresets, serializeConnPresets, MAX_CONN_PRESETS})');
const { applyConnDelta, applyConnSnapshot } = reqModels;
env.JsonRpcClient = load('JsonRpc', 'JsonRpcClient');
env.ConcordCore = load('ConcordCore', 'ConcordCore');
const Store = load('AppStore', 'AppStore');
const core = env.ConcordCore.get();
const store = new Store();
store.initDone = true;
store.filesDir = '/dir';
store.wireCoreSinks();
let reads = 0;
store.syncCoreOwner = async () => { reads++; };
const events = [];
const feature = key => ({
  key, attach: () => events.push(key + ':attach'), dispose: noop,
  onForegroundChanged: active => events.push(key + ':' + active)
});
store.registerFeature(feature('a'));
store.setUiForeground(true);
assert.deepEqual(events, ['a:attach']);
assert.deepEqual(intervalMs(), [2000]);

let sub = 0, gate, upload = 1;
core.state = 'connected';
core.sessionReady = true;
core.rpc = {
  connected: true, notify: noop,
  callWithId(method, params) {
    const answer = { sub: ++sub };
    if (method === 'connection.watch') {
      answer.snapshot = { connections: [{ id: 7, upload }] };
      if (params.counters && gate) return { id: sub, promise: gate.promise };
    }
    return { id: sub, promise: Promise.resolve(answer) };
  }
};
let records = [];
core.onConnections((snapshot, delta) => {
  records = snapshot ? applyConnSnapshot(records, { connections: snapshot }) : applyConnDelta(records, delta);
});
await store.ensureStreams(0);
const history = core.watchDefs.get('connections');
assert.equal(history.params.counters, false);
assert.equal(core.watchDefs.get('connectionCounters').params.counters, true);
assert.equal(core.watchDefs.get('traffic').params.intervalMs, 1000);
let connNotices = 0;
const offConnNotice = store.subscribe(() => { connNotices++; }, ['connections']);
store.setUiForeground(false);
store.setUiForeground(false);
store.registerFeature(feature('b'));
assert.deepEqual(events, ['a:attach', 'a:false', 'b:false', 'b:attach']);
assert.deepEqual(intervalMs(), [30000]);
watcher({ fileName: '/dir/settings' });
watcher({ fileName: '/dir/concord-session.json' });
assert.equal(reads, 1);
await store.ensureStreams(0);
assert.equal(core.watchDefs.has('connectionCounters'), false);
assert.equal(core.watchDefs.has('traffic'), false);
connNotices = 0;
core.onWatchEvent({ sub: history.sub, seq: 1, data: [{ opened: [{ id: 9 }] }, { closed: [9] }] });
assert.equal(records.find(r => r.info.id === '9').status, 'closed');
core.onWatchEvent({ sub: history.sub, seq: 2, data: [{ opened: [{ id: 11, upload: 5 }] }] });
assert.equal(store.connectionInfos.some(info => info.id === '11'), true,
  'background raw connection delta is retained');
assert.equal(store.connections.some(item => item.id === '11'), false,
  'UI connection rows are deferred in background');
assert.equal(connNotices, 0, 'no connections notification in background');
store.onLogEntry({ text: 'bg-log' });
assert.equal(store.logs[0].message, 'bg-log', 'background log history still records');
await store.ensureStreams(0);
assert.equal(store.connectionInfos.some(info => info.id === '11'), true,
  're-ensuring streams does not drop the raw connection book');
gate = Promise.withResolvers();
store.setUiForeground(true);
store.setUiForeground(false);
gate.resolve({ sub: 100, snapshot: { connections: [{ id: 7, upload: 999 }] } });
await tick();
assert.equal(records.find(r => r.info.id === '7').info.upload, 1);
assert.equal(core.bySub.has(100), false);
gate = null;
upload = 42;
store.setUiForeground(true);
await tick();
assert.deepEqual(events.slice(-2), ['a:true', 'b:true']);
assert.equal(core.watchDefs.get('connections'), history);
assert.equal(core.watchDefs.has('traffic'), true);
assert.equal(records.find(r => r.info.id === '7').info.upload, 42);
assert.equal(records.find(r => r.info.id === '9').status, 'closed');
assert.equal(store.connections.some(item => item.id === '11'), true,
  'return to foreground projects raw connections immediately');
assert.equal(connNotices > 0, true, 'return to foreground notifies connections');
assert.equal(store.logs.some(entry => entry.message === 'bg-log'), true,
  'background log history survives foreground resume');
offConnNotice();
store.stopOwnerMonitor();
assert.equal(stops, 1);
assert.equal(intervals.size, 0);

// Real RequestsState: background short connection (9 open+close, 11 kept) is
// buffered raw (bounded) and appears after returning to foreground, without
// an extra persistent test listener masking the real state.
{
  env.FeatureState = class {};
  env.RequestsApi = { watchDns: async () => false, unwatchDns: noop };
  env.AppStore = Store;
  Object.assign(env, reqModels);
  const RequestsStateClass = load('state/RequestsState', 'RequestsState');
  const histCore = new env.ConcordCore();
  histCore.state = 'connected';
  histCore.sessionReady = true;
  let hsub = 0;
  histCore.rpc = {
    connected: true, notify: noop,
    callWithId(method, params) {
      const answer = { sub: ++hsub };
      if (method === 'connection.watch') {
        answer.snapshot = { connections: [{ id: 7 }] };
      }
      return { id: hsub, promise: Promise.resolve(answer) };
    }
  };
  const histStore = new Store();
  histStore.core = histCore;
  histStore.initDone = true;
  histStore.filesDir = '/dir';
  histStore.coreState = 'connected';
  histStore.wireCoreSinks();
  const prevInstance = Store.instance;
  Store.instance = histStore;
  const hist = new RequestsStateClass();
  histStore.registerFeature(hist);
  hist.retainPage();
  await histCore.watchConnections(false);
  const subId = histCore.watchDefs.get('connections').sub;
  assert.deepEqual([...hist.records.map(r => r.info.id)], ['7']);
  histStore.setUiForeground(false);
  assert.equal(hist.connAttached, true, 'connection listener stays attached to buffer raw background deltas');
  assert.equal(hist.dnsAttached, false, 'DNS listener remains foreground-gated');
  histCore.onWatchEvent({ sub: subId, seq: 1, data: [{ opened: [{ id: 9 }] }] });
  histCore.onWatchEvent({ sub: subId, seq: 2, data: [{ closed: [9] }] });
  histCore.onWatchEvent({ sub: subId, seq: 3, data: [{ opened: [{ id: 11, upload: 5 }] }] });
  assert.deepEqual([...hist.records.map(r => r.info.id)], ['7'],
    'background deltas are buffered raw, not converted into the run-log table');
  assert.equal(hist.bgConnEvents.length, 3, 'background raw events retained');
  assert.equal(histStore.connectionInfos.some(info => info.id === '11'), true,
    'AppStore raw connection book still tracks active 11');
  histStore.setUiForeground(true);
  await tick();
  const byId = {};
  for (const rec of hist.records) byId[rec.info.id] = rec;
  assert.equal(byId['7'].status, 'active', '7 remains active');
  assert.equal(byId['11'].status, 'active', '11 remains active');
  assert.equal(byId['9'].status, 'closed', 'short connection 9 history survives background');
  assert.equal(hist.bgConnEvents.length, 0, 'background buffer flushed on foreground');
  // Background buffering stays bounded.
  histStore.setUiForeground(false);
  for (let i = 0; i < 300; i++) {
    histCore.onWatchEvent({ sub: subId, seq: 4 + i, data: [{ opened: [{ id: 100 + i }] }, { closed: [100 + i] }] });
  }
  assert.equal(hist.bgConnEvents.length, 256, 'background connection buffer is bounded');
  histStore.setUiForeground(true);
  await tick();
  assert.ok(hist.records.length <= 1000);
  hist.dispose();
  histStore.stopOwnerMonitor();
  Store.instance = prevInstance;
}

let registered, released = 0;
env.connection = { createNetConnection: () => ({
  on: noop, register: cb => { registered = cb; }, unregister: () => released++
}) };
store.startNetworkMonitor();
registered();
assert.equal(timers.size, 1);
store.stopNetworkMonitor();
store.netAvailableCb();
assert.equal(timers.size, 0);
assert.equal(released, 1);

// Network report state machine: successful baseline, A -> offline -> B,
// bounded retry, serialized requests, and old-session fencing/replay.
{
  const netUpdates = [];
  let netMode = 'online';
  let netFailRead = false;
  let netHandler = null;
  let netRegistered = null;
  let netUnregisters = 0;
  const netEnv = { id: 1, iface: 'wlan0', dns: ['1.1.1.1'] };
  env.connection = {
    createNetConnection: () => ({
      on: noop,
      register: cb => { netRegistered = cb; },
      unregister: () => netUnregisters++
    }),
    getDefaultNetSync: () => {
      if (netFailRead) throw new Error('net read failed');
      if (netMode === 'offline') return { netId: 0 };
      return { netId: netEnv.id };
    },
    getConnectionPropertiesSync: () => ({
      interfaceName: netEnv.iface,
      dnses: netEnv.dns.map(address => ({ address, family: 1, port: 53 }))
    })
  };
  const netCore = {
    state: 'connected',
    isConnected() { return this.state === 'connected'; },
    getState() { return this.state; },
    isExternalActive() { return false; },
    isExternalConnected() { return false; },
    isLocalActive() { return this.state === 'connected'; },
    closeExternal() {},
    async request(method, params) {
      assert.equal(method, 'network.update');
      netUpdates.push(params);
      if (netHandler) return await netHandler(params);
      return null;
    }
  };
  const netStore = new Store();
  netStore.core = netCore;
  netStore.initDone = true;
  netStore.filesDir = '/dir';
  netStore.refreshAll = async () => {};
  netStore.startNetworkMonitor();
  netRegistered();
  assert.equal(timers.size, 1, 'registration debounces once');
  assert.equal(await fireTimerByMs(300), true);
  assert.equal(netUpdates.length, 0, 'primed network does not send');
  // A -> offline -> B: the reported baseline survives the offline phase.
  netMode = 'offline';
  await netStore.reportNetworkChange();
  assert.equal(netUpdates.length, 0, 'offline observation sends nothing');
  netMode = 'online';
  Object.assign(netEnv, { id: 2, iface: 'rmnet0', dns: ['2.2.2.2'] });
  await netStore.reportNetworkChange();
  assert.equal(netUpdates.length, 1);
  assert.equal(netUpdates[0].interfaceChanged, true);
  assert.deepEqual([...netUpdates[0].dnsServers], ['2.2.2.2:53']);
  assert.equal(netStore.netReportedUplink, '2:rmnet0');
  // offline -> same interface still counts as an interface change.
  netMode = 'offline';
  await netStore.reportNetworkChange();
  netMode = 'online';
  await netStore.reportNetworkChange();
  assert.equal(netUpdates.length, 2);
  assert.equal(netUpdates[1].interfaceChanged, true);
  assert.equal(netUpdates[1].dnsServers, undefined);
  // Bounded exponential retry on failure: 1s, 2s, 4s, then stop.
  Object.assign(netEnv, { id: 3, iface: 'eth0' });
  let attempts = 0;
  netHandler = async () => { attempts++; throw new Error('rpc failed'); };
  await netStore.reportNetworkChange();
  assert.equal(attempts, 1);
  assert.equal(netUpdates[2].interfaceChanged, true);
  assert.equal(await fireTimerByMs(1000), true);
  assert.equal(attempts, 2);
  assert.equal(await fireTimerByMs(2000), true);
  assert.equal(attempts, 3);
  assert.equal(await fireTimerByMs(4000), true);
  assert.equal(attempts, 4);
  assert.equal([...timers.values()].some(timer => timer.ms >= 1000), false,
    'retry budget is finite');
  assert.equal(netStore.netReportedUplink, '2:rmnet0',
    'failed reports never advance the reported baseline');
  // A new network event resets the budget and a successful report advances it.
  netHandler = null;
  netStore.netAvailableCb();
  assert.equal(await fireTimerByMs(300), true);
  assert.equal(netStore.netReportedUplink, '3:eth0', 'event retry succeeds and records baseline');
  // A read failure retries with the same bounded budget instead of sending stale data.
  Object.assign(netEnv, { id: 4, iface: 'wlan1' });
  netFailRead = true;
  await netStore.reportNetworkChange();
  assert.equal(netUpdates.length, 7, 'no RPC while default network cannot be read');
  assert.equal([...timers.values()].some(timer => timer.ms === 1000), true);
  netFailRead = false;
  assert.equal(await fireTimerByMs(1000), true);
  assert.equal(netStore.netReportedUplink, '4:wlan1', 'recovered read reports the pending change');
  // Concurrent calls are serialized: the second change waits for the first.
  Object.assign(netEnv, { id: 5, iface: 'rmnet1' });
  const gateE = Promise.withResolvers();
  netHandler = () => gateE.promise;
  const callBase = netUpdates.length;
  const p1 = netStore.reportNetworkChange();
  await tick();
  assert.equal(netUpdates.length, callBase + 1, 'first change in flight');
  Object.assign(netEnv, { id: 6, iface: 'wlan2' });
  const p2 = netStore.reportNetworkChange();
  await tick();
  assert.equal(netUpdates.length, callBase + 1, 'second change waits while first is in flight');
  gateE.resolve(null);
  await Promise.all([p1, p2]);
  assert.equal(netUpdates.length, callBase + 2, 'second change sent after first completes');
  assert.equal(netUpdates[callBase + 1].interfaceChanged, true);
  assert.equal(netStore.netReportedUplink, '6:wlan2');
  // An old session reply must not update the baseline; reconnect replays.
  Object.assign(netEnv, { id: 7, iface: 'wlan3' });
  const gateOld = Promise.withResolvers();
  netHandler = () => gateOld.promise;
  const pOld = netStore.reportNetworkChange();
  await tick();
  const oldCalls = netUpdates.length;
  netCore.state = 'disconnected';
  netStore.onCoreState('disconnected', 'drop');
  netCore.state = 'connected';
  netStore.onCoreState('connected', 'reconnect');
  netHandler = async () => null;
  gateOld.resolve(null);
  await pOld;
  for (let i = 0; i < 4; i++) await tick();
  assert.equal(netUpdates.length, oldCalls + 1, 'reconnect replays the current network');
  assert.equal(netStore.netReportedUplink, '7:wlan3', 'old session reply did not poison baseline');
  netStore.stopNetworkMonitor();
  assert.equal(netUnregisters, 1);
  assert.equal([...timers.values()].some(timer => timer.ms === 300), false);
}

// Extension-only recovery: registration error, throw, timeout, stale callbacks,
// default uplink transitions, screen resume and independent TUN counters.
{
  const calls = [], callbacks = [];
  let creates = 0, unplug = 0, screenOn, screenOff = 0, sleep = 0;
  let network = 17;
  const owner = new Store();
  owner.role = 'extension';
  const t = { rxPackets: 22, rxDropped: 1, txErrors: 0, tcpActive: 1, udpReplies: 10 };
  owner.core = {
    isConnected: () => true, watchEngineState: async () => true,
    request: async (method, params) => calls.push([method, params?.interfaceChanged]),
    stats: async view => { assert.equal(view, 'detail'); return { tun: t }; },
    resetNetwork: async () => calls.push(['resolver'])
  };
  env.native = { protectFailures: timeouts => timeouts ? 1 : 3, fdSample: () => [] };
  env.systemDateTime = { TimeType: { STARTUP: 0, ACTIVE: 1 }, getUptime: type => 100000 + (type ? 0 : sleep) };
  env.commonEventManager = {
    Support: { COMMON_EVENT_SCREEN_ON: 'on', COMMON_EVENT_SCREEN_OFF: 'off' },
    createSubscriberSync: opts => opts,
    subscribe: (_, cb) => { screenOn = cb; }, unsubscribe: () => screenOff++
  };
  env.connection = {
    getDefaultNetSync: () => ({ netId: network }),
    getConnectionPropertiesSync: () => ({ interfaceName: 'private', dnses: [] }),
    createNetConnection: () => {
      if (++creates === 2) throw Error('service unavailable');
      return { register: cb => callbacks.push(cb), unregister: () => unplug++, on: noop };
    }
  };
  owner.startNetworkMonitor();
  callbacks[0]({ code: 201 });
  assert.equal(await fireTimerByMs(1000), true);
  assert.equal(await fireTimerByMs(2000), true);
  assert.equal(await fireTimerByMs(10000), true, 'hung registration gets a deadline');
  assert.equal(await fireTimerByMs(4000), true);
  callbacks[1]();
  assert.equal(await fireTimerByMs(300), false, 'retired registration cannot report');
  network++;
  callbacks[2]();
  assert.equal(await fireTimerByMs(300), true);
  assert.deepEqual(calls, [['network.update', false]], 'pin true would kill all active TCP');
  owner.startTunnelMonitor();
  owner.startTunnelMonitor();
  await tick();
  assert.deepEqual(intervalMs(), [300000]);
  assert.ok(journal.some(([event, values]) => event === 'tunSample' && values.join() === '22,1,0,1,10'));
  screenOn(null, {event:'off'});
  assert.deepEqual(calls.pop(), ['network.closeIdle', undefined]);
  sleep = 80000;
  screenOn();
  assert.equal(await fireTimerByMs(300), true);
  assert.deepEqual(calls.at(-1), ['resolver']);
  for (let i = 0; i < 4; i++) await owner.auditTunnel();
  assert.equal(calls.length, 2, 'unchanged counters and repeated wake do not reset connections');
  network = 0;
  await owner.reportNetworkChange();
  network = 18;
  await owner.reportNetworkChange();
  assert.deepEqual(calls.slice(2), [['network.update', false]], 'offline -> same uplink stays non-destructive');
  owner.netLostCb({ netId: 18 });
  owner.netAvailableCb({ netId: 18 });
  assert.equal(await fireTimerByMs(300), true);
  assert.deepEqual(calls.slice(3), [['network.update', false]], 'coalesced same-link bounce refreshes safely');
  // A DNS-only update is in flight when the same default route disappears
  // and returns. Its success must not acknowledge the later loss.
  const pendingDns = Promise.withResolvers();
  const updates = [];
  env.connection.getConnectionPropertiesSync = () => ({
    interfaceName: 'private', dnses: [{ address: '9.9.9.9', family: 1, port: 53 }]
  });
  owner.core.request = async (method, params) => {
    updates.push(params);
    if (updates.length === 1) await pendingDns.promise;
  };
  const reporting = owner.reportNetworkChange();
  assert.deepEqual([...updates[0].dnsServers], ['9.9.9.9:53']);
  owner.netLostCb({ netId: 18 });
  owner.netAvailableCb({ netId: 18 });
  assert.equal(await fireTimerByMs(300), true);
  assert.equal(updates.length, 1);
  pendingDns.resolve();
  await reporting;
  assert.equal(updates.length, 2, 'same-route loss during DNS RPC requires a second refresh');
  assert.ok(updates.every(p => p.interfaceChanged === false));
  assert.equal(owner.netOfflinePending, false);
  owner.stopTunnelMonitor();
  screenOn();
  assert.equal(screenOff, 1);
  assert.ok(unplug >= 3);
  assert.deepEqual(intervalMs(), []);
  assert.equal(timers.size, 0, 'registration, screen and network work all released');
  assert.ok(!JSON.stringify(journal).includes('private'));
}

// Owner monitor without a filesystem watcher: stable background ticks back
// off exponentially to the cap, foreground returns to 2s, and reconnect fast
// recovery is bounded to MAX_SESSION_ATTEMPTS before backing off.
{
  const savedCreateWatcher = env.fs.createWatcher;
  env.fs.createWatcher = () => { throw new Error('watcher unavailable'); };
  const bgCore = {
    getState() { return 'connected'; },
    isExternalConnected() { return false; },
    isConnected() { return false; },
    unwatch: noop,
    watchConnectionCounters: async () => false,
    watchTraffic: async () => false
  };
  const bgStore = new Store();
  bgStore.core = bgCore;
  bgStore.initDone = true;
  bgStore.filesDir = '/dir';
  bgStore.syncCoreOwner = async () => {};
  bgStore.setUiForeground(false);
  assert.deepEqual(intervalMs(), [2000], 'watcher-less background starts at base fallback');
  for (const next of [4000, 8000, 16000, 32000, 60000, 60000]) {
    assert.equal(await fireInterval(), true);
    assert.deepEqual(intervalMs(), [next], 'stable background backoff doubles to cap');
  }
  bgStore.setUiForeground(true);
  assert.deepEqual(intervalMs(), [2000], 'foreground restores the 2s cadence');
  bgStore.setUiForeground(false);
  assert.deepEqual(intervalMs(), [2000]);
  bgStore.sessionAttemptKey = 'tok';
  bgStore.stoppedSessionKey = '';
  bgStore.syncCoreOwner = async () => { bgStore.sessionAttempts++; };
  for (let i = 1; i <= 5; i++) {
    assert.equal(await fireInterval(), true);
    if (i < 5) {
      assert.deepEqual(intervalMs(), [2000], 'limited fast recovery attempt ' + i);
    }
  }
  assert.ok(intervalMs()[0] >= 4000, 'fast recovery is bounded then backed off');
  bgStore.stopOwnerMonitor();
  assert.equal(intervals.size, 0);

  // Persistent session read errors during recovery must consume the bounded
  // fast-recovery budget instead of leaving the background poll at 2s forever.
  const savedCoreSession = env.CoreSession;
  env.CoreSession = {
    inspect: () => ({ status: 'error', info: null, error: 'io' }),
    read: () => null,
    key: () => '',
    socketPath: () => '/dir/concord.sock'
  };
  const errCore = {
    getState() { return 'disconnected'; },
    isConnected() { return false; },
    isExternalConnected() { return false; },
    isExternalActive() { return false; },
    isLocalActive() { return false; },
    isLocalRetired() { return true; },
    connectExternal: async () => false,
    closeExternal: noop,
    unwatch: noop,
    watchConnectionCounters: async () => false,
    watchTraffic: async () => false
  };
  const errStore = new Store();
  errStore.core = errCore;
  errStore.initDone = true;
  errStore.filesDir = '/dir';
  errStore.sessionAttemptKey = 'recovering';
  errStore.stoppedSessionKey = '';
  errStore.setUiForeground(false);
  assert.deepEqual(intervalMs(), [2000], 'recovery starts with fast ticks');
  let firstBackoffRound = -1;
  for (let round = 1; round <= 20; round++) {
    assert.equal(await fireInterval(), true);
    if (firstBackoffRound < 0 && intervalMs()[0] > 2000) {
      firstBackoffRound = round;
    }
  }
  assert.equal(firstBackoffRound, 5, 'persistent read errors stop fast ticks after MAX_SESSION_ATTEMPTS');
  assert.equal(intervalMs()[0], 60000, 'background backs off to the cap under persistent read errors');
  assert.equal(errStore.sessionAttempts, 5, 'recovery attempt budget stays bounded');
  errStore.stopOwnerMonitor();
  assert.equal(intervals.size, 0);
  if (savedCoreSession === undefined) {
    delete env.CoreSession;
  } else {
    env.CoreSession = savedCoreSession;
  }
  env.fs.createWatcher = savedCreateWatcher;
}

// Real ConcordCore stream behavior relied on by the DNS reconcile: calling
// watchDns while an older open is pending cancels/replaces the old definition
// synchronously; a late old reply returns false and cannot disturb the new sub.
{
  const dnsCore = new env.ConcordCore();
  dnsCore.state = 'connected';
  dnsCore.sessionReady = true;
  const requests = [];
  const notes = [];
  let rid = 0;
  dnsCore.rpc = {
    connected: true,
    notify: (method, params) => { notes.push({ method, params }); },
    callWithId: (method, params) => {
      const gate = Promise.withResolvers();
      const id = ++rid;
      requests.push({ id, method, gate });
      return { id, promise: gate.promise };
    }
  };
  const pOld = dnsCore.watchDns();
  assert.equal(requests.length, 1);
  const oldId = requests[0].id;
  dnsCore.unwatch('dns');
  assert.equal(notes.filter(n => n.method === '$/cancel' && n.params && n.params.id === oldId).length, 1,
    'unwatch cancels the pending open request');
  const pNew = dnsCore.watchDns();
  assert.equal(requests.length, 2);
  const newRequest = requests[1];
  newRequest.gate.resolve({ sub: 77 });
  assert.equal(await pNew, true);
  assert.equal(dnsCore.bySub.has(77), true);
  requests[0].gate.resolve({ sub: 66 });
  assert.equal(await pOld, false, 'late old open returns false after its definition was replaced');
  assert.equal(dnsCore.bySub.has(77), true, 'new subscription stays active after late old reply');
  assert.equal(dnsCore.bySub.has(66), false, 'late old reply cannot register its sub');
  assert.equal(notes.filter(n => n.method === '$/cancel').length, 1, 'no cancel targeting the new request');
}

const extension = new Store();
extension.role = 'extension';
extension.initDone = true;
extension.registerFeature(feature('ext'));
extension.setUiForeground(false);
assert.equal(events.at(-1), 'ext:attach');
assert.equal(core.watchDefs.has('traffic'), true);
assert.equal(intervals.size, 0);
for (const kind of ['Proxies', 'Mesh', 'Connections', 'Dns']) {
  const other = new env.ConcordCore();
  const seen = [];
  const off = other['on' + kind](() => { seen.push(1); off(); });
  other['on' + kind](() => seen.push(2));
  other['emit' + kind]();
  off();
  other['emit' + kind]();
  assert.deepEqual(seen, [1, 2, 2]);
}
for (let i = 0; i < 1000; i++) store.onLogEntry({ text: String(i) });
assert.equal(timers.size, 1);
assert.equal(store.logs.length, 500);
assert.equal(store.logs[0].message, '999');
assert.equal(await store.fetchProfile('test'), 'profile');
fail = true;
assert.equal(await store.fetchProfile('test'), null);
assert.equal(destroys, 2);
const rpc = new env.JsonRpcClient();
rpc.handshakeDone = true;
const frames = [];
rpc.onRpcFrame = payload => frames.push(payload[0]);
const bytes = Uint8Array.from(Array.from({ length: 2000 }, (_, i) => [1, 0, 0, 0, i % 256]).flat());
for (const chunk of [bytes.slice(0, 3), bytes.slice(3, 5219), bytes.slice(5219)]) {
  rpc.onChunk(chunk);
  await rpc.pump;
}
assert.deepEqual(frames, Array.from({ length: 2000 }, (_, i) => i % 256));

// H2: scoped topics filter high-frequency stream events; generic notify() stays global.
const scopeEvents = [];
const offAll = store.subscribe(() => scopeEvents.push('all'));
const offProxy = store.subscribe(() => scopeEvents.push('proxy'), ['proxies']);
const offTraffic = store.subscribe(() => scopeEvents.push('traffic'), ['traffic']);
const offLogs = store.subscribe(() => scopeEvents.push('logs'), ['logs']);
let offSelf = store.subscribe(() => { scopeEvents.push('self'); offSelf(); }, ['core']);
const offAfterSelf = store.subscribe(() => scopeEvents.push('after'), ['core']);
store.notify('proxies');
assert.deepEqual(scopeEvents, ['all', 'proxy'], 'proxies topic only reaches proxies scope');
scopeEvents.length = 0;
store.notify('traffic');
assert.deepEqual(scopeEvents, ['all', 'traffic'], 'traffic topic skips unrelated scopes');
scopeEvents.length = 0;
store.notify('logs');
assert.deepEqual(scopeEvents, ['all', 'logs'], 'logs topic skips traffic/proxies scopes');
scopeEvents.length = 0;
store.notify('core');
assert.deepEqual(scopeEvents, ['all', 'self', 'after'], 'unsubscribe during notify cannot skip later listeners');
scopeEvents.length = 0;
store.notify('core');
assert.deepEqual(scopeEvents, ['all', 'after'], 'unsubscribed listener is gone');
scopeEvents.length = 0;
store.notify();
assert.deepEqual(scopeEvents, ['all', 'proxy', 'traffic', 'logs', 'after'], 'generic notify still fans out');
offAll(); offProxy(); offTraffic(); offLogs(); offAfterSelf();

// Optional location keepalive: a start that resolves after destroy must release
// its continuous task and listeners instead of leaving an orphan running.
const keepSource = readFileSync(new URL('../entry/src/main/ets/services/LocationKeepAlive.ets', import.meta.url), 'utf8')
  .replace(/^import [^;]+;/gm, '').replace(/^export /gm, '');
const keepCalls = [];
const keepStorage = {};
const keepSettingsWrites = [];
let keepWantGate = Promise.resolve(1);
let wantCalls = 0;
let keepStartGate;
let keepTimerId = 0;
const keepTimers = new Map();
let keepLocRequest = null;
let keepListener = null;
let keepStartContext = null;
let keepStopContext = null;
let keepEnabledPref = false;
let keepPermission = true;
let keepLocation = true;
let cancelCallback;
const keepStore = {
  ready: true, vpnStopping: false, current: true,
  confirmTunnel(key) { return this.current && this.tunReady && key === this.vpnSessionKey; },
  get tunReady() { return !this.vpnStopping && this.ready && this.vpnActive && this.coreOwner === 'extension'; },
  vpnActive: true,
  coreOwner: 'extension',
  vpnStopEpoch: 0,
  vpnSessionKey: 'A',
  subscribe(fn) {
    keepListener = fn;
    return () => { if (keepListener === fn) keepListener = null; };
  },
  emit(patch) {
    Object.assign(this, patch);
    if (keepListener) keepListener();
  }
};
const keepContext = { applicationInfo: { name: 'com.flclash.harmony' }, abilityInfo: { name: 'EntryAbility' } };
let keepUptime = 90000;
const keepSandbox = {
  sessionUptimeMs: () => keepUptime,
  VpnDiagnostics,
  AppStorage: { setOrCreate: (k, v) => { keepStorage[k] = v; } },
  AppStore: { get: () => keepStore },
  SettingsStore: { get: () => ({ getBoolean: () => keepEnabledPref, setBoolean: (_k, v) => keepSettingsWrites.push(v) }) },
  abilityAccessCtrl: { createAtManager: () => ({ checkAccessTokenSync: () => keepPermission ? 0 : -1, requestPermissionsFromUser: async () => ({ authResults: [keepPermission ? 0 : -1] }) }) },
  wantAgent: { getWantAgent: () => { wantCalls++; return keepWantGate; }, OperationType: { START_ABILITY: 1 }, WantAgentFlags: { UPDATE_PRESENT_FLAG: 1 } },
  backgroundTaskManager: {
    ContinuousTaskRequest: class { backgroundTaskModes = []; backgroundTaskSubmodes = []; },
    BackgroundTaskMode: { MODE_LOCATION: 1 },
    BackgroundTaskSubmode: { SUBMODE_NORMAL_NOTIFICATION: 1 },
    on: (_, cb) => { cancelCallback = cb; keepCalls.push('cancelOn'); },
    off: () => keepCalls.push('cancelOff'),
    startBackgroundRunning: (ctx) => { keepCalls.push('start'); keepStartContext = ctx; return keepStartGate.promise; },
    stopBackgroundRunning: (ctx, id) => {
      keepCalls.push('stop:' + (id === undefined ? 'ctx' : id));
      keepStopContext = ctx;
      return Promise.resolve();
    }
  },
  geoLocationManager: {
    isLocationEnabled: () => keepLocation,
    on: (type, request) => { keepCalls.push('locOn'); keepLocRequest = request; },
    off: () => keepCalls.push('locOff'),
    PowerConsumptionScenario: { LOW_POWER_CONSUMPTION: 1 }
  },
  canIUse: () => true,
  setTimeout: (cb, ms) => { keepTimers.set(++keepTimerId, { callback: cb, ms }); return keepTimerId; },
  clearTimeout: key => { keepTimers.delete(key); }
};
const keep = runInNewContext(stripTypeScriptTypes(keepSource) + '\nlocationKeepAlive', keepSandbox);
keep.bind(keepContext);
keep.setForeground(true);
keepStartGate = Promise.withResolvers();
const enabling = keep.toggle(true);
await tick();
assert.deepEqual(keepCalls, ['cancelOn', 'locOn', 'start'], 'task start in flight');
keep.destroy();
keepStartGate.resolve({ continuousTaskId: 7 });
await enabling;
await tick();
await tick();
assert.deepEqual(keepCalls, ['cancelOn', 'locOn', 'start', 'locOff', 'cancelOff', 'stop:ctx', 'stop:7'],
  'destroy during pending start releases task and listeners');
assert.equal(keep.task, undefined);
assert.equal(keep.owner, undefined);

keepCalls.length = 0;
keep.bind({ ...keepContext });
keep.setForeground(true);
keepStartGate = { promise: Promise.resolve({ continuousTaskId: 9 }) };
await keep.toggle(true);
await tick();
await tick();
assert.deepEqual(keepCalls, ['cancelOn', 'locOn', 'start'], 'keepalive starts after toggle');
assert.equal(keep.task, 9);
keep.destroy();
await tick();
await tick();
assert.deepEqual(keepCalls, ['cancelOn', 'locOn', 'start', 'locOff', 'cancelOff', 'stop:9'],
  'destroy releases the active task');
assert.equal(keep.task, undefined);

// Going to background while the system start is pending must NOT cancel the
// keepalive; only destroy/disable/VPN disconnect releases it.
keepCalls.length = 0;
keep.bind({ ...keepContext });
keep.setForeground(true);
keepStartGate = Promise.withResolvers();
const bgEnabling = keep.toggle(true);
await tick();
assert.deepEqual(keepCalls, ['cancelOn', 'locOn', 'start']);
keep.setForeground(false);
keepStartGate.resolve({ continuousTaskId: 11 });
await bgEnabling;
await tick();
await tick();
assert.deepEqual(keepCalls, ['cancelOn', 'locOn', 'start'], 'background during pending start keeps task');
assert.equal(keep.task, 11);
assert.equal(keepStorage.locationKeepAliveStatus, 'keepAliveRunning');
keep.destroy();
await tick();
await tick();
assert.deepEqual(keepCalls, ['cancelOn', 'locOn', 'start', 'locOff', 'cancelOff', 'stop:11'],
  'destroy after background start releases task');
assert.equal(keep.task, undefined);

keepCalls.length = 0;
keep.bind({ ...keepContext });
keep.setForeground(true);
keepStartGate = Promise.withResolvers();
const disableEnabling = keep.toggle(true);
await tick();
keep.disable('test-disable');
keepStartGate.resolve({ continuousTaskId: 12 });
await disableEnabling;
await tick();
await tick();
assert.deepEqual(keepCalls, ['cancelOn', 'locOn', 'start', 'locOff', 'cancelOff', 'stop:ctx', 'stop:12'],
  'disable during pending start releases task');
assert.equal(keep.task, undefined);

keepCalls.length = 0;
keep.bind({ ...keepContext });
keep.setForeground(true);
keepStartGate = Promise.withResolvers();
const vpnEnabling = keep.toggle(true);
await tick();
keep.vpn = false;
keep.setForeground(true);
keepStartGate.resolve({ continuousTaskId: 13 });
await vpnEnabling;
await tick();
await tick();
assert.deepEqual(keepCalls, ['cancelOn', 'locOn', 'start', 'locOff', 'cancelOff', 'stop:ctx', 'stop:13'],
  'VPN disconnect during pending start releases task');
assert.equal(keep.task, undefined);

// Going to background while getWantAgent is still pending must abort before
// listener registration and task request without disabling the setting; back
// in foreground a later sync starts normally.
keepCalls.length = 0;
keepSettingsWrites.length = 0;
wantCalls = 0;
keep.bind({ ...keepContext });
keep.setForeground(true);
const wantGate = Promise.withResolvers();
keepWantGate = wantGate.promise;
const wantEnabling = keep.toggle(true);
await tick();
assert.equal(wantCalls, 1, 'WantAgent request in flight');
keep.setForeground(false);
wantGate.resolve(21);
await wantEnabling;
await tick();
await tick();
assert.deepEqual(keepCalls, [], 'background wait registers no listeners and requests no task');
assert.deepEqual(keepSettingsWrites, [true], 'background wait does not disable the persisted setting');
assert.equal(keep.task, undefined);
assert.equal(keepStorage.locationKeepAlive, true);
keepWantGate = Promise.resolve(22);
keepStartGate = { promise: Promise.resolve({ continuousTaskId: 14 }) };
keep.setForeground(true);
await tick();
await tick();
assert.equal(wantCalls, 2, 'foreground retry resolves WantAgent again');
assert.deepEqual(keepCalls, ['cancelOn', 'locOn', 'start'], 'foreground retry starts keepalive');
assert.equal(keep.task, 14);
assert.equal(keepStorage.locationKeepAliveStatus, 'keepAliveRunning');
keep.destroy();
await tick();
await tick();
assert.deepEqual(keepCalls, ['cancelOn', 'locOn', 'start', 'locOff', 'cancelOff', 'stop:14']);

// Short control-link drops and session replacement keep an already-granted
// task (bounded grace); real stop/destroy/toggle release it immediately.
keepCalls.length = 0;
keepTimers.clear();
wantCalls = 0;
Object.assign(keepStore, { vpnActive: true, coreOwner: 'extension', vpnStopEpoch: 0, vpnSessionKey: 'A' });
keepWantGate = Promise.resolve(31);
keep.bind(keepContext);
keep.setForeground(true);
keepStartGate = { promise: Promise.resolve({ continuousTaskId: 20 }) };
await keep.toggle(true);
await tick();
await tick();
assert.deepEqual(keepCalls, ['cancelOn', 'locOn', 'start']);
assert.equal(keep.task, 20);
assert.equal(keepLocRequest.interval, 7200, 'SDK ContinuousLocationRequest uses seconds');
assert.equal(keepLocRequest.locationScenario, 1, 'low power consumption scenario unchanged');

// Background short control drop: retain task and arm one bounded grace timer.
keep.setForeground(false);
await tick();
keepStore.emit({ vpnActive: false, coreOwner: 'none' });
await tick();
await tick();
assert.equal(keep.task, 20, 'short control drop retains acquired task');
assert.deepEqual(keepCalls, ['cancelOn', 'locOn', 'start'], 'no immediate release on short drop');
assert.equal(keepTimers.size, 1, 'grace timer armed');
assert.equal([...keepTimers.values()][0].ms, 30000, 'grace lifetime is bounded');

// Duplicate inactive notifications neither extend nor duplicate the grace timer.
keepStore.emit({ vpnActive: false, coreOwner: 'none' });
await tick();
assert.equal(keepTimers.size, 1, 'inactive updates do not extend grace');

// Control link recovers in background: reuse the granted task, no new request.
keepStore.emit({ vpnActive: true, coreOwner: 'extension' });
await tick();
await tick();
assert.equal(keepTimers.size, 0, 'grace cleared on recovery');
assert.equal(keep.task, 20);
assert.deepEqual(keepCalls, ['cancelOn', 'locOn', 'start'], 'background recovery keeps task without re-request');

// Session replacement (drop then new session key): still keeps the task.
keepStore.emit({ vpnActive: false, coreOwner: 'none', vpnSessionKey: '' });
await tick();
await tick();
assert.equal(keepTimers.size, 1);
keepStore.emit({ vpnActive: true, coreOwner: 'extension', vpnSessionKey: 'B' });
await tick();
await tick();
assert.equal(keepTimers.size, 0, 'replacement cancels grace');
assert.equal(keep.task, 20);
assert.deepEqual(keepCalls, ['cancelOn', 'locOn', 'start'], 'session replacement keeps granted task');

// Bounded abnormal lifetime: grace expiry releases task/listeners; background
// recovery afterwards must not request a new task.
keepStore.emit({ vpnActive: false, coreOwner: 'none' });
await tick();
await tick();
assert.equal(keepTimers.size, 1);
const [graceKey, graceEntry] = keepTimers.entries().next().value;
keepTimers.delete(graceKey);
graceEntry.callback();
await tick();
await tick();
await tick();
assert.equal(keep.task, undefined, 'grace expiry releases task');
assert.deepEqual(keepCalls.slice(3), ['locOff', 'cancelOff', 'stop:20'], 'grace expiry unsubscribes and stops');
assert.equal(keep.enabled, true, 'abnormal loss preserves the user setting');
keepStore.emit({ vpnActive: true, coreOwner: 'extension', vpnSessionKey: 'C' });
await tick();
await tick();
assert.equal(keep.task, undefined, 'background never requests a new task');
assert.deepEqual(keepCalls.slice(3), ['locOff', 'cancelOff', 'stop:20']);

// Foreground allows a new request again.
keepStartGate = { promise: Promise.resolve({ continuousTaskId: 21 }) };
keep.setForeground(true);
await tick();
await tick();
assert.equal(keep.task, 21, 'foreground starts a fresh task');
assert.deepEqual(keepCalls.slice(6), ['cancelOn', 'locOn', 'start']);

// Real stop signal (vpnStopEpoch) releases immediately with no grace.
keep.setForeground(false);
await tick();
const beforeRealStop = keepCalls.length;
keepStore.emit({ vpnActive: false, coreOwner: 'none', vpnStopEpoch: 1 });
await tick();
await tick();
assert.deepEqual(keepCalls.slice(beforeRealStop), ['locOff', 'cancelOff', 'stop:21'],
  'real stop releases immediately');
assert.equal(keepTimers.size, 0, 'real stop does not arm grace');
assert.equal(keep.task, undefined);

// Destroy during grace clears the timer and releases the task.
keepStore.emit({ vpnActive: true, coreOwner: 'extension', vpnSessionKey: 'D' });
await tick();
await tick();
keepStartGate = { promise: Promise.resolve({ continuousTaskId: 22 }) };
keep.setForeground(true);
await tick();
await tick();
assert.equal(keep.task, 22);
keepStore.emit({ vpnActive: false, coreOwner: 'none' });
await tick();
await tick();
assert.equal(keepTimers.size, 1);
const beforeKeepDestroy = keepCalls.length;
keep.destroy();
await tick();
await tick();
assert.equal(keepTimers.size, 0, 'destroy clears grace timer');
assert.deepEqual(keepCalls.slice(beforeKeepDestroy), ['locOff', 'cancelOff', 'stop:22']);

// Toggle off during grace releases immediately and clears the timer.
keepCalls.length = 0;
keepTimers.clear();
Object.assign(keepStore, { vpnActive: true, coreOwner: 'extension', vpnStopEpoch: 1, vpnSessionKey: 'E' });
keep.bind(keepContext);
keep.setForeground(true);
keepStartGate = { promise: Promise.resolve({ continuousTaskId: 23 }) };
await keep.toggle(true);
await tick();
await tick();
assert.equal(keep.task, 23);
keepStore.emit({ vpnActive: false, coreOwner: 'none' });
await tick();
await tick();
assert.equal(keepTimers.size, 1);
keep.disable('user-off');
await tick();
await tick();
assert.equal(keepTimers.size, 0, 'toggle off clears grace');
assert.equal(keep.task, undefined);
assert.deepEqual(keepCalls.slice(-3), ['locOff', 'cancelOff', 'stop:23']);

// Synchronous destroy + bind(new context): the old task is owned by the old
// context and must be released before the new context can acquire per
// foreground rules (background never auto-acquires).
{
  keepCalls.length = 0;
  keepTimers.clear();
  keepEnabledPref = false;
  keepStartContext = null;
  keepStopContext = null;
  Object.assign(keepStore, { vpnActive: true, coreOwner: 'extension', vpnStopEpoch: 0, vpnSessionKey: 'F' });
  keepWantGate = Promise.resolve(51);
  const oldContext = { applicationInfo: { name: 'com.flclash.harmony' }, abilityInfo: { name: 'EntryAbility' }, tag: 'old' };
  const newContext = { applicationInfo: { name: 'com.flclash.harmony' }, abilityInfo: { name: 'EntryAbility' }, tag: 'new' };
  keep.bind(oldContext);
  keep.setForeground(true);
  keepStartGate = { promise: Promise.resolve({ continuousTaskId: 30 }) };
  await keep.toggle(true);
  await tick();
  await tick();
  assert.equal(keep.task, 30);
  assert.equal(keep.owner, oldContext);
  assert.equal(keepStartContext, oldContext);
  // Rebind reads the persisted preference as true (toggle enabled it).
  keepEnabledPref = true;
  keepStartGate = { promise: Promise.resolve({ continuousTaskId: 31 }) };
  keep.destroy();
  keep.bind(newContext);
  assert.equal(keep.context, newContext);
  await tick();
  await tick();
  await tick();
  assert.equal(keep.task, undefined, 'old-context task must be released after synchronous rebind');
  assert.equal(keep.owner, undefined, 'no mismatched owner remains');
  assert.equal(keepStopContext, oldContext, 'old task stopped with its owning context');
  assert.deepEqual(keepCalls, ['cancelOn', 'locOn', 'start', 'locOff', 'cancelOff', 'stop:30'],
    'no new task is requested while backgrounded');
  assert.equal(keep.foreground, false);
  keep.setForeground(true);
  await tick();
  await tick();
  assert.equal(keep.task, 31, 'new context acquires a task in foreground');
  assert.equal(keep.owner, newContext);
  assert.equal(keepStartContext, newContext, 'new task requested with the new context');
  assert.deepEqual(keepCalls.slice(6), ['cancelOn', 'locOn', 'start']);
  keep.destroy();
  await tick();
  await tick();
  keepEnabledPref = false;
}
// Exercise the actual singleton against suspended calls without real time.
async function keepFire(ms) {
  const item = [...keepTimers].find(([, timer]) => timer.ms === ms);
  assert.ok(item, 'expected keepalive timer ' + ms);
  keepTimers.delete(item[0]);
  item[1].callback();
  await tick();
}
{
  keepSettingsWrites.length = 0;
  keepCalls.length = 0;
  Object.assign(keepStore, { ready: false, vpnActive: true, coreOwner: 'extension', vpnSessionKey: 'H' });
  keep.bind(keepContext);
  keep.setForeground(true);
  assert.equal(keep.enabled, false, 'kept opt-in');
  keepStartGate = { promise: Promise.resolve({ continuousTaskId: 41 }) };
  await keep.toggle(true);
  await tick();
  assert.deepEqual(keepCalls, [], 'no task during IPC-only attach');
  keepStore.emit({ ready: true });
  await tick();
  assert.equal(keep.task, 41);
  const oldCancel = cancelCallback;
  cancelCallback({ id: 41, reason: 9 });
  assert.equal(keep.task, undefined);
  assert.equal(keepStorage.locationKeepAliveStatus, 'keepAliveCancelled');
  assert.equal(keepStorage.locationKeepAlive, true);
  assert.ok(journal.some(([e, v]) => e === 'keepCancel' && v[0] === 9));
  keepLocation = false;
  for (const delay of [5000, 10000, 20000, 40000]) {
    assert.equal(keepTimers.size, 1);
    await keepFire(delay);
    assert.equal(keepStorage.locationKeepAliveStatus, 'keepAliveLocation');
  }
  assert.equal(keepTimers.size, 0, 'retry budget exhausted');
  keep.setForeground(false);
  keepLocation = true;
  keep.setForeground(true);
  await tick();
  assert.equal(keep.task, 41);
  oldCancel({ id: 41, reason: 8 });
  assert.equal(keep.task, 41, 'late cancellation cannot retire a reused task ID');
  keep.setForeground(false);
  keepPermission = false;
  keep.setForeground(true);
  assert.equal(keepStorage.locationKeepAliveStatus, 'keepAlivePermission');
  assert.equal(keep.task, undefined);
  assert.equal(keepTimers.size, 1);
  keep.setForeground(false);
  assert.equal(keepTimers.size, 0);
  assert.deepEqual(keepSettingsWrites, [true]);
  keepPermission = true;
  const stuck = Promise.withResolvers();
  keepStartGate = stuck;
  keep.setForeground(true);
  await tick();
  const count = keepCalls.length;
  await keepFire(15000);
  assert.deepEqual(keepCalls.slice(count), ['locOff', 'cancelOff', 'stop:ctx']);
  assert.equal(keepStorage.locationKeepAliveStatus, 'keepAliveTimeout');
  keepStartGate = { promise: Promise.resolve({ continuousTaskId: 42 }) };
  await keepFire(5000);
  assert.equal(keep.task, 42);
  stuck.resolve({ continuousTaskId: 43 });
  await tick();
  assert.equal(keep.task, 42);
  assert.equal(keepCalls.at(-1), 'stop:43', 'late task stopped by ID only');
  cancelCallback({ id: 42, reason: 7 });
  const oldStart = Promise.withResolvers();
  keepStartGate = oldStart;
  keep.setForeground(false);
  keep.setForeground(true);
  await tick();
  keepStartGate = { promise: Promise.resolve({ continuousTaskId: 44 }) };
  keepStore.emit({ vpnSessionKey: 'I' });
  await tick();
  assert.equal(keep.task, 44, 'pending start cannot block replacement');
  oldStart.resolve({ continuousTaskId: 45 });
  await tick();
  assert.equal(keepCalls.at(-1), 'stop:45');
  assert.equal(keep.task, 44);
  keep.setForeground(false);
  cancelCallback({ id: 44, reason: 2 });
  assert.equal(keepTimers.size, 0, 'no background retry');
  const pending = Promise.withResolvers();
  keepWantGate = pending.promise;
  keep.setForeground(true);
  await tick();
  await keepFire(15000);
  await keep.toggle(false);
  const offCount = keepCalls.length;
  pending.resolve(7);
  await tick();
  assert.equal(keepCalls.length, offCount);
  assert.equal(keepTimers.size, 0);
  assert.deepEqual(keepSettingsWrites, [true, false]);
  keepPermission = false;
  await keep.toggle(true);
  assert.equal(keep.enabled, true, 'denial does not turn off the switch');
  assert.deepEqual(keepSettingsWrites, [true, false, true]);
  keep.destroy();
  assert.equal(keepTimers.size, 0);
  keepPermission = true;
  keepWantGate = Promise.resolve(77);
}

// A disk replacement can precede the watcher. Recheck it after WantAgent
// and after the system start, including an early system cancellation.
{
  const original = keepSandbox.backgroundTaskManager;
  const stop = original.stopBackgroundRunning;
  const perms = keepSandbox.abilityAccessCtrl;
  const oldManager = perms.createAtManager;
  keepSettingsWrites.length = 0;
  keepCalls.length = 0;
  keep.bind(keepContext);
  keep.setForeground(true);
  const permission = Promise.withResolvers();
  perms.createAtManager = () => ({ ...oldManager(), requestPermissionsFromUser: () => permission.promise });
  const enabling = keep.toggle(true);
  await keep.toggle(false);
  permission.resolve({ authResults: [0] });
  await enabling;
  assert.equal(keep.enabled, false, 'pending permission cannot undo user-off');
  assert.equal(keepTimers.size, 0);
  perms.createAtManager = oldManager;
  const prep = Promise.withResolvers();
  keepWantGate = prep.promise;
  await keep.toggle(true);
  keepStore.current = false;
  prep.resolve(8);
  await tick();
  assert.deepEqual(keepCalls, [], 'disk replacement blocks a prepared start');
  keepStore.current = true;
  keepStartGate = Promise.withResolvers();
  await keepFire(5000);
  keepStore.current = false;
  keepStartGate.resolve({ continuousTaskId: 51 });
  await tick();
  assert.equal(keepCalls.at(-1), 'stop:51', 'unobserved replacement also defeats a late grant');
  keepStore.current = true;
  keepStartGate = Promise.withResolvers();
  await keepFire(10000);
  cancelCallback({ id: 52, reason: 2, detailedReason: 8 });
  keepStartGate.resolve({ continuousTaskId: 52 });
  await tick();
  assert.equal(keep.task, undefined);
  assert.equal(keepStorage.locationKeepAliveStatus, 'keepAliveCancelled');
  assert.ok(journal.some(([event, values]) => event === 'keepCancel' && values.join() === '2,8'));
  keepStartGate = Promise.withResolvers();
  await keepFire(20000);
  keepStartGate.reject({ code: 9800005 });
  await tick();
  assert.equal(keepStorage.locationKeepAliveStatus, 'keepAliveFailed');
  assert.deepEqual(keepSettingsWrites, [true, false, true]);
  keepStartGate = { promise: Promise.resolve({ continuousTaskId: 53 }) };
  await keepFire(40000);
  assert.equal(keep.task, 53);
  const stopRpc = Promise.withResolvers();
  original.stopBackgroundRunning = (_, id) => { keepCalls.push('hung:' + id); return stopRpc.promise; };
  keepStore.emit({ vpnStopping: true });
  assert.equal(keepCalls.at(-1), 'hung:53');
  assert.equal(keep.task, undefined);
  assert.equal(keepTimers.size, 0, 'no grace or callback timer while stop hangs');
  keepStartGate = { promise: Promise.resolve({ continuousTaskId: 54 }) };
  keepStore.emit({ vpnStopping: false, vpnSessionKey: 'successor' });
  await tick();
  assert.equal(keep.task, 54);
  stopRpc.resolve();
  await tick();
  assert.equal(keep.task, 54, 'stale stop completion does not alter new owner');
  let retries = 0;
  original.stopBackgroundRunning = (_, id) => {
    assert.equal(id, 54);
    if (++retries === 1) return Promise.reject(new Error('service error'));
    return Promise.resolve();
  };
  original.getAllContinuousTasks = async () => [{ continuousTaskId: 54 }];
  await keep.toggle(false);
  await tick();
  assert.equal(retries, 2, 'failed stop reconciled by ID');
  keep.destroy();
  original.stopBackgroundRunning = stop;
  assert.equal(keepTimers.size, 0);
}
// The system accepts a pending start after access changed in background.
for (const issue of ['keepAliveLocation', 'keepAlivePermission']) {
  keepSettingsWrites.length = 0;
  keepCalls.length = 0;
  keepStartGate = Promise.withResolvers();
  keep.bind(keepContext);
  keep.setForeground(true);
  await keep.toggle(true);
  await tick();
  assert.equal(keepCalls.at(-1), 'start');
  keep.setForeground(false);
  keepLocation = issue !== 'keepAliveLocation';
  keepPermission = issue !== 'keepAlivePermission';
  keep.setForeground(true);
  keepStartGate.resolve({ continuousTaskId: 71 });
  await tick();
  assert.deepEqual(keepCalls.slice(-3), ['locOff', 'cancelOff', 'stop:71']);
  assert.equal(keep.task, undefined);
  assert.equal(keepStorage.locationKeepAliveStatus, issue);
  keepLocation = keepPermission = true;
  keepStartGate = { promise: Promise.resolve({ continuousTaskId: 72 }) };
  await keepFire(5000);
  assert.equal(keep.task, 72);
  assert.deepEqual(keepSettingsWrites, [true]);
  keep.destroy();
}
// Both direct dismissal and an early notification removal must survive IPC
// churn and foreground access refresh until a real foreground transition.
for (const early of [false, true]) {
  keepSettingsWrites.length = 0;
  keepStartGate = Promise.withResolvers();
  keep.bind(keepContext);
  keep.setForeground(true);
  await keep.toggle(true);
  await tick();
  if (early) {
    cancelCallback({ id: 73, reason: 2, detailedReason: 3 });
    cancelCallback({ id: 90, reason: 2, detailedReason: 8 });
  }
  keepStartGate.resolve({ continuousTaskId: 73 });
  await tick();
  if (!early) cancelCallback({ id: 73, reason: 1 });
  assert.equal(keep.task, undefined);
  const before = wantCalls;
  keepStore.emit({ ready: false });
  keepStore.emit({ ready: true });
  keep.refreshAccess();
  await tick();
  assert.equal(wantCalls, before);
  assert.equal(keepTimers.size, 0);
  assert.equal(keepStorage.locationKeepAliveStatus, 'keepAliveCancelled');
  keepStartGate = { promise: Promise.resolve({ continuousTaskId: 74 }) };
  keep.setForeground(false);
  keep.setForeground(true);
  await tick();
  assert.equal(keep.task, 74);
  cancelCallback({ id: 74, reason: 2, detailedReason: 8 });
  keepStartGate = { promise: Promise.resolve({ continuousTaskId: 75 }) };
  await keepFire(5000);
  assert.equal(keep.task, 75);
  assert.deepEqual(keepSettingsWrites, [true]);
  keep.destroy();
}
// A frozen UI can observe a reconnect before its expired timer runs.
{
  keepStartGate = { promise: Promise.resolve({ continuousTaskId: 59 }) };
  keep.bind(keepContext);
  keep.setForeground(true);
  await keep.toggle(true);
  await tick();
  assert.equal(keep.task, 59);
  keep.setForeground(false);
  keepStore.emit({ ready: false });
  keepUptime += 31000;
  keepStore.emit({ ready: true });
  assert.equal(keep.task, undefined, 'expired grace cannot be resurrected behind a suspended timer');
  assert.equal(keepTimers.size, 0);
  keep.destroy();
}
console.log('PASS extension registration retries, sleep, safe link changes, keepalive cancellation, backoff, hung RPC and stale grants');
console.log('PASS visibility, history, late counters, resume, extension, unsubscribe, logs, HTTP cleanup, RPC framing, scoped notify, keepalive grace/stop/replacement/rebind');
