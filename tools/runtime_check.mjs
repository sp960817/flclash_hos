// Node 24+. Run production store, subscriptions and connection book with a fake transport.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';

const noop = () => {};
const tick = () => new Promise(resolve => setImmediate(resolve));
const intervals = new Map(), timers = new Map();
let id = 0, watcher, stops = 0, destroys = 0, fail = false;
const env = {
  SESSION_FILE_NAME: 'concord-session.json',
  fs: { createWatcher(dir, mask, cb) {
    watcher = cb;
    return { start: noop, stop: () => stops++ };
  } },
  setInterval(cb, ms) { intervals.set(++id, ms); return id; },
  clearInterval: key => intervals.delete(key),
  setTimeout(cb) { timers.set(++id, cb); return id; },
  clearTimeout: key => timers.delete(key),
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
const models = readFileSync(new URL('../entry/src/main/ets/services/models/CoreModels.ets', import.meta.url), 'utf8');
Object.assign(env, await import('data:text/javascript;base64,' + Buffer.from(stripTypeScriptTypes(models)).toString('base64')));
const { applyConnDelta, applyConnSnapshot } = load('models/RequestsModels', '({applyConnDelta,applyConnSnapshot})');
env.JsonRpcClient = load('JsonRpc', 'JsonRpcClient');
env.ConcordCore = load('ConcordCore', 'ConcordCore');
const Store = load('AppStore', 'AppStore');
const core = env.ConcordCore.get();
const store = new Store();
store.initDone = true;
store.filesDir = '/dir';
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
assert.deepEqual([...intervals.values()], [2000]);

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
store.setUiForeground(false);
store.setUiForeground(false);
store.registerFeature(feature('b'));
assert.deepEqual(events, ['a:attach', 'a:false', 'b:false', 'b:attach']);
assert.deepEqual([...intervals.values()], [30000]);
watcher({ fileName: '/dir/settings' });
watcher({ fileName: '/dir/concord-session.json' });
assert.equal(reads, 1);
await store.ensureStreams(0);
assert.equal(core.watchDefs.has('connectionCounters'), false);
assert.equal(core.watchDefs.has('traffic'), false);
core.onWatchEvent({ sub: history.sub, seq: 1, data: [{ opened: [{ id: 9 }] }, { closed: [9] }] });
assert.equal(records.find(r => r.info.id === '9').status, 'closed');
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
store.stopOwnerMonitor();
assert.equal(stops, 1);
assert.equal(intervals.size, 0);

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
const keepContext = { applicationInfo: { name: 'com.flclash.harmony' }, abilityInfo: { name: 'EntryAbility' } };
const keepSandbox = {
  AppStorage: { setOrCreate: (k, v) => { keepStorage[k] = v; } },
  AppStore: { get: () => ({ vpnActive: true, coreOwner: 'extension', subscribe: () => () => {} }) },
  SettingsStore: { get: () => ({ getBoolean: () => false, setBoolean: (_k, v) => keepSettingsWrites.push(v) }) },
  abilityAccessCtrl: { createAtManager: () => ({ requestPermissionsFromUser: async () => ({ authResults: [0] }) }) },
  wantAgent: { getWantAgent: () => { wantCalls++; return keepWantGate; }, OperationType: { START_ABILITY: 1 }, WantAgentFlags: { UPDATE_PRESENT_FLAG: 1 } },
  backgroundTaskManager: {
    ContinuousTaskRequest: class { backgroundTaskModes = []; backgroundTaskSubmodes = []; },
    BackgroundTaskMode: { MODE_LOCATION: 1 },
    BackgroundTaskSubmode: { SUBMODE_NORMAL_NOTIFICATION: 1 },
    on: () => keepCalls.push('cancelOn'),
    off: () => keepCalls.push('cancelOff'),
    startBackgroundRunning: () => { keepCalls.push('start'); return keepStartGate.promise; },
    stopBackgroundRunning: (_ctx, id) => { keepCalls.push('stop:' + (id === undefined ? 'ctx' : id)); return Promise.resolve(); }
  },
  geoLocationManager: {
    isLocationEnabled: () => true,
    on: () => keepCalls.push('locOn'),
    off: () => keepCalls.push('locOff'),
    PowerConsumptionScenario: { LOW_POWER_CONSUMPTION: 1 }
  },
  canIUse: () => true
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
assert.deepEqual(keepCalls, ['cancelOn', 'locOn', 'start', 'locOff', 'cancelOff', 'stop:7'],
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
assert.deepEqual(keepCalls, ['cancelOn', 'locOn', 'start', 'locOff', 'cancelOff', 'stop:12'],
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
assert.deepEqual(keepCalls, ['cancelOn', 'locOn', 'start', 'locOff', 'cancelOff', 'stop:13'],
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
console.log('PASS visibility, history, late counters, resume, extension, unsubscribe, logs, HTTP cleanup, RPC framing, scoped notify, keepalive cleanup');
