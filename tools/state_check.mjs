// Node 22.13+. Exercise the actual state classes with deterministic timers and RPCs.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const timers = new Map();
let id = 0;
function schedule(fn, ms) {
  timers.set(++id, {fn, ms});
  return id;
}
const cancel = key => timers.delete(key);
const delays = () => [...timers.values()].map(t => t.ms).sort((a,b) => a-b);
const flush = () => new Promise(resolve => setImmediate(resolve));
const store = {role:'ui', coreState:'connected', filesDir:'', route:null, profiles:[], connectionInfos:[]};
let renders = 0, released = 0, closes = 0, diskFull = false;
let running = false;
const renderTopics = [];
const sinks = {};
const listen = name => fn => {
  sinks[name] = fn;
  return () => { delete sinks[name]; released++; };
};
const host = {
  filesDir:'', requestRender: (topic) => { renders++; renderTopics.push(topic); },
  core:{onConnections:listen('conn'), onDns:listen('dns'), isConnected:()=>true}
};
const fs = {
  OpenMode:{}, accessSync:()=>false, mkdirSync(){}, openSync:()=>({fd:1}),
  writeSync(){if (diskFull) throw Error('full');}, closeSync(){closes++;}, renameSync(){}
};
const rpc = {};
const mocks = {
  fs, setTimeout:schedule, setInterval:schedule, clearTimeout:cancel, clearInterval:cancel,
  AppStore:{get:()=>store}, FeatureState:class {}, ProfilesMetaFile:class {},
  ProbeApi:class {}, probeApi:()=>({}), isEngineRunning:()=>running,
  DEFAULT_DASHBOARD_SLOTS:[], WIDGET_MEMORY_INFO:'memory', WIDGET_CONNECTION_STATS:'connections',
  WIDGET_INTRANET_IP:'ip', WIDGET_MITM_STATUS:'mitm', WIDGET_SERVICE_STATUS:'services',
  WIDGET_TAILNET_STATUS:'mesh', WIDGET_CURRENT_OUTBOUND:'outbound',
  UsageApi:class {}, RequestsApi:rpc, emptyConnFilter:()=>({}), emptyMitmFilter:()=>({}),
  applyConnSnapshot:(_, snapshot)=>snapshot.connections, connTotals:rows=>({active:rows.length}),
  MitmPrefs:class {enable=true}, MitmApi:rpc, ConcordCore:{get:()=>host.core}
};
function state(name, start) {
  const source = readFileSync(new URL('../entry/src/main/ets/services/state/' + name + '.ets', import.meta.url), 'utf8');
  assert.ok(source.includes(start));
  const code = source.slice(source.indexOf(start)).replace(/^export /gm, '');
  const Type = Function(...Object.keys(mocks), stripTypeScriptTypes(code) + '\nreturn ' + name)(...Object.values(mocks));
  return new Type();
}

const dash = state('DashboardState', 'const TICK_MS');
dash.onForegroundChanged(false);
dash.attach(host);
let stats = 0;
dash.api.stats = async () => { stats++; return {rss:10}; };
dash.onCoreConnected();
assert.deepEqual(delays(), []);
assert.equal(stats, 0);
dash.onForegroundChanged(true);
await flush();
assert.deepEqual(delays(), [2000]);
dash.tick();
assert.equal(stats, 1); // initial snapshot only when both cards are absent
const idleRenders = renders;
running = true;
store.engineStatus = {state: 'running'};
dash.slots = ['outbound'];
dash.lastRouteKey = 'running';
dash.tick();
assert.equal(renders, idleRenders + 1, 'running StatusCard refreshes uptime on existing tick');
running = false;
store.engineStatus = {state: 'stopped'};
dash.lastRouteKey = '';
const afterRunRenders = renders;
dash.tick();
assert.equal(renders, afterRunRenders, 'idle StatusCard does not force redraw');
dash.slots = ['memory'];
dash.tick();
await flush();
assert.equal(stats, 2);
dash.setViewVisible(false);
dash.onForegroundChanged(false);
dash.onForegroundChanged(true);
assert.deepEqual(delays(), []);
dash.setViewVisible(true);
dash.ensureTimer();
assert.deepEqual(delays(), [2000]);
dash.dispose();
await flush();
assert.equal(dash.stats, null);
assert.deepEqual(delays(), []);

for (const role of ['extension', 'ui']) {
  store.role = role;
  const profiles = state('ProfilesState', 'const AUTO_TICK_MS');
  profiles.attach(host);
  profiles.onCoreConnected();
  const expected = role === 'ui' ? [3000, 60000] : [];
  assert.deepEqual(delays(), expected);
  profiles.onForegroundChanged(false);
  assert.deepEqual(delays(), []);
  profiles.onForegroundChanged(true);
  assert.deepEqual(delays(), expected);
  profiles.dispose();
  assert.deepEqual(delays(), []);
}

store.filesDir = '/mock';
const usage = state('UsageState', 'export const KEEP_DAYS');
usage.attach(host);
let takes = 0, acks = 0;
const empty = {id:0, entries:[]};
const batch = {id:1, entries:[{slot:Date.now(), up:7, down:0, direct:true, app:'app', domain:'', host:''}]};
usage.api = {take:async()=>{ takes++; return acks ? empty : batch; }, ack:async()=>acks++, stop:async()=>{}};
diskFull = true;
usage.onCoreConnected();
await flush();
assert.deepEqual(delays(), [15000]);
assert.equal(acks, 0);
assert.equal(closes, 1);
usage.onForegroundChanged(false);
assert.deepEqual(delays(), []);
diskFull = false;
usage.onForegroundChanged(true);
await flush();
assert.equal(acks, 1);
assert.equal([...usage.buckets.values()][0].up, 7);
usage.setStatsOn(false);
assert.deepEqual(delays(), []);
const slow = Promise.withResolvers();
usage.api.take = () => slow.promise;
usage.setStatsOn(true);
usage.onCoreDisconnected();
slow.resolve(batch);
await flush();
assert.equal(acks, 1);
assert.deepEqual(delays(), []);
usage.onForegroundChanged(false);
usage.api.take = async()=>{ takes++; return empty; };
const before = takes;
usage.onCoreConnected();
await flush();
assert.equal(takes, before + 1); // start recording after a background handover
assert.deepEqual(delays(), []);
usage.dispose();

const requests = state('RequestsState', 'export const MAX_DNS_ENTRIES');
requests.attach(host);
assert.equal(sinks.conn, undefined, 'no connection sink before a requests screen is retained');
requests.retainPage();
assert.equal(typeof sinks.conn, 'function');
assert.equal(typeof sinks.dns, 'function');
assert.equal(renderTopics.at(-1), 'requests', 'requests renders use their own topic');
sinks.conn([{}], null);
const first = requests.connTotalsAll();
assert.equal(requests.connTotalsAll(), first);
sinks.conn([], null);
assert.equal(requests.connTotalsAll().active, 0);
sinks.dns({});
assert.deepEqual(delays(), [60]);
// Leaving the last requests screen detaches both core sinks and cancels pending redraws.
requests.releasePage();
assert.equal(sinks.conn, undefined);
assert.equal(sinks.dns, undefined);
assert.deepEqual(delays(), []);
const countAfterLeave = renders;
requests.setConnStatus('active');
assert.equal(renders, countAfterLeave, 'inactive requests state cannot trigger store redraws');
// Re-entering restores sinks and reconciles with AppStore's always-on active snapshot.
store.connectionInfos = [{ id: 'live1' }];
requests.retainPage();
assert.equal(typeof sinks.conn, 'function');
assert.equal(typeof sinks.dns, 'function');
assert.equal(requests.records.length, 1, 're-entry resyncs active connections from AppStore');
assert.equal(requests.records[0].id, 'live1');
assert.equal(renders, countAfterLeave + 1);
requests.onForegroundChanged(false);
assert.equal(typeof sinks.conn, 'function', 'connection listener stays attached to buffer background history');
assert.equal(sinks.dns, undefined, 'DNS listener detaches in background');
assert.deepEqual(delays(), []);
const count = renders;
requests.onForegroundChanged(true);
assert.equal(typeof sinks.conn, 'function');
assert.equal(typeof sinks.dns, 'function');
assert.equal(renders, count + 1);
const page = Promise.withResolvers();
rpc.mitmQuery = () => page.promise;
const pending = requests.refreshMitm();
requests.setMitmText('new filter');
page.resolve({exchanges:[{}], facets:null});
await pending;
assert.deepEqual(requests.mitmExchanges, []);
const dns = Promise.withResolvers();
rpc.dnsQuery = () => dns.promise;
const oldLookup = requests.runDnsQuery('example.org', 'A');
requests.clearDnsSelection();
dns.resolve({answer:'old'});
await oldLookup;
assert.equal(requests.dnsQueryResult, null);
requests.dispose();
assert.equal(sinks.conn, undefined);
assert.equal(sinks.dns, undefined);
assert.equal(released, 5);
assert.deepEqual(delays(), []);

// DNS remote watch follows foreground + page + segment visibility, unsubscribes
// on hide/background/dispose, and fences late async opens without blocking.
{
  let dnsWatches = 0, dnsUnwatches = 0;
  const gates = [];
  rpc.watchDns = () => {
    dnsWatches++;
    const gate = gates.shift();
    return gate ? gate.promise : Promise.resolve(true);
  };
  rpc.unwatchDns = () => { dnsUnwatches++; };
  const dnsState = state('RequestsState', 'export const MAX_DNS_ENTRIES');
  dnsState.attach(host);
  dnsState.retainPage();
  assert.equal(dnsWatches, 0, 'no DNS watch before the segment is visible');
  dnsState.setDnsSegmentVisible(true);
  assert.equal(dnsWatches, 1, 'visible DNS segment starts the remote watch immediately');
  await flush();
  assert.equal(dnsState.dnsApplied, true);
  dnsState.setDnsSegmentVisible(false);
  assert.equal(dnsUnwatches, 1, 'leaving the DNS segment unsubscribes remotely');
  await flush();
  assert.equal(dnsState.dnsApplied, false);
  dnsState.setDnsSegmentVisible(true);
  await flush();
  assert.equal(dnsWatches, 2, 're-entering the segment reopens the watch');
  assert.equal(dnsState.dnsApplied, true);
  dnsState.onForegroundChanged(false);
  assert.equal(dnsUnwatches, 2, 'backgrounding unsubscribes the remote DNS watch');
  await flush();
  assert.equal(sinks.dns, undefined);
  assert.equal(typeof sinks.conn, 'function', 'connection listener stays for background buffering');
  dnsState.onForegroundChanged(true);
  await flush();
  assert.equal(dnsWatches, 3, 'foreground return restores the visible DNS watch');
  assert.equal(dnsState.dnsApplied, true);
  assert.equal(typeof sinks.dns, 'function');

  // Hide while the open RPC is still pending: the late reply must not stick
  // and must not issue an extra remote unsubscribe.
  dnsState.setDnsSegmentVisible(false);
  await flush();
  const unwatchesBeforeRace = dnsUnwatches;
  const watchesBeforeRace = dnsWatches;
  const pendingOld = Promise.withResolvers();
  gates.push(pendingOld);
  dnsState.setDnsSegmentVisible(true);
  assert.equal(dnsWatches, watchesBeforeRace + 1);
  dnsState.setDnsSegmentVisible(false);
  assert.equal(dnsUnwatches, unwatchesBeforeRace + 1, 'hide cancels the in-flight open remotely');
  pendingOld.resolve(true);
  await flush();
  await flush();
  await flush();
  assert.equal(dnsState.dnsApplied, false, 'late open reply cannot resurrect a hidden watch');
  assert.equal(dnsWatches, watchesBeforeRace + 1, 'no extra open while hidden');
  assert.equal(dnsUnwatches, unwatchesBeforeRace + 1, 'late old reply does not call unwatch');

  // Bug regression: hide -> show while the old open RPC is still pending must
  // open immediately (not wait up to 30s), and the old late reply must not
  // cancel or overwrite the new subscription.
  dnsState.setDnsSegmentVisible(false);
  await flush();
  const watchesBeforeFlap = dnsWatches;
  const unwatchesBeforeFlap = dnsUnwatches;
  const oldGate = Promise.withResolvers();
  const newGate = Promise.withResolvers();
  gates.push(oldGate, newGate);
  dnsState.setDnsSegmentVisible(true);
  assert.equal(dnsWatches, watchesBeforeFlap + 1, 'old open is pending');
  dnsState.setDnsSegmentVisible(false);
  assert.equal(dnsUnwatches, unwatchesBeforeFlap + 1);
  dnsState.setDnsSegmentVisible(true);
  assert.equal(dnsWatches, watchesBeforeFlap + 2,
    'hide -> show opens a new watch immediately instead of waiting for the old RPC');
  newGate.resolve(true);
  await flush();
  await flush();
  assert.equal(dnsState.dnsApplied, true, 'new watch active');
  const watchesAfterNew = dnsWatches;
  const unwatchesAfterNew = dnsUnwatches;
  oldGate.resolve(true);
  await flush();
  await flush();
  await flush();
  assert.equal(dnsWatches, watchesAfterNew, 'late old reply does not start another open');
  assert.equal(dnsUnwatches, unwatchesAfterNew, 'late old reply does not unsubscribe the new watch');
  assert.equal(dnsState.dnsApplied, true, 'late old reply leaves the new subscription applied');

  // Core disconnect clears applied; reconnect reopens when still wanted;
  // hiding while disconnected removes the deferred definition.
  const watchesBeforeReconnect = dnsWatches;
  dnsState.onCoreDisconnected();
  assert.equal(dnsState.dnsApplied, false);
  dnsState.onCoreConnected();
  assert.equal(dnsWatches, watchesBeforeReconnect + 1);
  await flush();
  assert.equal(dnsState.dnsApplied, true, 'reconnect restores a still-visible DNS watch');
  dnsState.onCoreDisconnected();
  dnsState.setDnsSegmentVisible(false);
  const unwatchesAfterDisconnectHide = dnsUnwatches;
  const watchesWhileHidden = dnsWatches;
  dnsState.onCoreConnected();
  await flush();
  assert.equal(dnsWatches, watchesWhileHidden, 'hidden DNS segment is not opened on reconnect');
  assert.equal(dnsState.dnsApplied, false);
  assert.ok(dnsUnwatches >= unwatchesAfterDisconnectHide);

  // Dispose during an in-flight open must also end unsubscribed.
  dnsState.setDnsSegmentVisible(false);
  await flush();
  const disposeGate = Promise.withResolvers();
  gates.push(disposeGate);
  dnsState.setDnsSegmentVisible(true);
  assert.equal(dnsState.dnsRemote, true, 'open request is in flight before dispose');
  const unwatchesBeforeDispose = dnsUnwatches;
  dnsState.dispose();
  assert.equal(dnsState.dnsRemote, false);
  assert.ok(dnsUnwatches > unwatchesBeforeDispose, 'dispose unsubscribes the remote DNS watch');
  disposeGate.resolve(true);
  await flush();
  await flush();
  assert.equal(sinks.dns, undefined);
  assert.equal(dnsState.dnsApplied, false);
  assert.equal(dnsUnwatches > unwatchesBeforeDispose, true);
  dnsState.releasePage();
}

const mitm = state('MitmState', 'export class MitmState');
let reads = 0;
const cert = Promise.withResolvers();
rpc.applyPrefs = async()=>{};
rpc.moduleStatus = async()=>{ reads++; return {modules:[]}; };
rpc.certificate = ()=>cert.promise;
mitm.onCoreConnected();
await flush();
assert.equal(reads, 1);
mitm.onCoreDisconnected();
cert.resolve({});
await flush();
assert.equal(mitm.cert, null);
assert.equal(reads, 1);
console.log('PASS dashboard visibility, UI-only subscriptions, usage retry and handover, request coalescing and MITM teardown');
