#!/usr/bin/env node
/**
 * WS4 proxy model check: unit-tests the pure parsers/helpers of
 * entry/src/main/ets/services/models/ProxyModels.ets against concord pin
 * c6d556a's `schema/api.json` shapes ($defs ProviderList / ProviderInfo /
 * SubscriptionInfo / ProviderKind) and FlClash v0.9.7 defaults
 * (models/config.dart ProxiesStyleProps, lib/common/constant.dart
 * defaultDelayTestTimeout, lib/ui/delay_color.dart thresholds).
 *
 * How: ProxyModels.ets is pure TypeScript-compatible ArkTS (no kit imports);
 * the script copies it + CoreModels.ets to a temp dir as .ts (rewriting the
 * relative import to an explicit .ts specifier) and lets Node's type
 * stripping load them. Run: node tools/proxy_check.mjs
 */
import { copyFileSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const modelsDir = join(here, '..', 'entry', 'src', 'main', 'ets', 'services', 'models');
const tempDir = mkdtempSync(join(tmpdir(), 'ws4-proxy-check-'));
copyFileSync(join(modelsDir, 'CoreModels.ets'), join(tempDir, 'CoreModels.ts'));
const proxySource = readFileSync(join(modelsDir, 'ProxyModels.ets'), 'utf8')
  .replace("from './CoreModels'", "from './CoreModels.ts'");
writeFileSync(join(tempDir, 'ProxyModels.ts'), proxySource);

// Run the real state and RPC adapter against a fake transport. ArkUI, host
// services and type-only imports are unavailable under Node.
const service = name => readFileSync(join(modelsDir, '..', name + '.ets'), 'utf8');
const body = name => service(name).replace(/^import [^;]+;$/gm, '');
const displayCache = readFileSync(join(here, '..', 'entry', 'src', 'main', 'ets', 'components', 'proxies', 'ProxyDisplayCache.ets'), 'utf8')
  .replace(/^import [^;]+;$/gm, '');
writeFileSync(join(tempDir, 'Session.ts'), `
import { asRecord, emptyProxyGroups, parseProxyGroups, parseProxyStates, parseDelayResult,
  proxyGroupsToUi, RpcError } from './CoreModels.ts';
import { defaultProxiesStyle, normalizeProxiesStyle, cloneProxiesStyle, latestHistoryDelay,
  normalizeTimeoutMs, DEFAULT_DELAY_URL, DEFAULT_DELAY_TIMEOUT, parseProviderInfo, parseProviderList }
  from './ProxyModels.ts';
class FeatureState {}
const SettingsStore = { get: () => ({ getNumber: () => 0 }) };
export const app = {
  selectedProfileId: '', general: null, refreshCalls: 0, localSelections: [],
  async refreshGeneral() {
    app.refreshCalls++;
    app.general = { selections: {} };
    return true;
  },
  recordLocalSelection(group, proxy) {
    app.localSelections.push([group, proxy]);
    if (app.general !== null) {
      if (proxy === '') { delete app.general.selections[group]; }
      else { app.general.selections[group] = proxy; }
    }
  }
};
const AppStore = { get: () => app };
const ProfilesState = { ensure: () => ({ recordSelection() {} }) };
const Strings = { t: key => key };
const K = { notSelectedTip: 'unsupported' };
export const transport = {};
const ConcordCore = { get: () => transport };
class Params {
  values = {};
  set(k, v) { this.values[k] = v; return this; }
  build() { return this.values; }
}
${body('ProxyApi')}
${body('state/ProxiesState')}
${displayCache}
`);
let M, session;
try {
  session = await import(pathToFileURL(join(tempDir, 'Session.ts')).href);
  M = await import(pathToFileURL(join(tempDir, 'ProxyModels.ts')).href);
} catch (err) {
  console.error('FAIL: cannot load ProxyModels.ets as TypeScript:', err);
  rmSync(tempDir, { recursive: true, force: true });
  process.exit(2);
}
rmSync(tempDir, { recursive: true, force: true });

let passed = 0;
const failures = [];
function check(name, fn) {
  try {
    fn();
    passed++;
  } catch (err) {
    failures.push(name + ' :: ' + (err && err.message ? err.message : String(err)));
  }
}
function eq(actual, expected, label) {
  const a = JSON.stringify(actual);
  const b = JSON.stringify(expected);
  if (a !== b) {
    throw new Error((label ? label + ': ' : '') + 'expected ' + b + ', got ' + a);
  }
}
function ok(cond, label) {
  if (!cond) {
    throw new Error(label || 'expected truthy');
  }
}

// ---- FlClash ProxiesStyleProps defaults (lib/models/config.dart) ----
check('defaultProxiesStyle matches FlClash defaults', () => {
  eq(M.defaultProxiesStyle(), {
    type: 'list',
    sortType: 'none',
    layout: 'standard',
    iconStyle: 'filled',
    cardType: 'standard',
    hideTimeoutProxies: false
  });
});

check('normalizeProxiesStyle clamps garbage to defaults', () => {
  const s = M.normalizeProxiesStyle({
    type: 'grid', sortType: 'bogus', layout: 'x', iconStyle: 'y', cardType: 'z', hideTimeoutProxies: true
  });
  eq(s, {
    type: 'list', sortType: 'none', layout: 'standard', iconStyle: 'filled', cardType: 'standard', hideTimeoutProxies: true
  });
});

check('normalizeProxiesStyle keeps valid tab/compact values', () => {
  const s = M.normalizeProxiesStyle({
    type: 'tab', sortType: 'delay', layout: 'tight', iconStyle: 'hidden', cardType: 'compact', hideTimeoutProxies: false
  });
  eq(s.type, 'tab');
  eq(s.sortType, 'delay');
  eq(s.layout, 'tight');
  eq(s.iconStyle, 'hidden');
  eq(s.cardType, 'compact');
});

check('cloneProxiesStyle returns a detached copy', () => {
  const a = M.defaultProxiesStyle();
  const b = M.cloneProxiesStyle(a);
  b.sortType = 'name';
  eq(a.sortType, 'none');
  eq(b.sortType, 'name');
});

// ---- delay helpers (FlClash delay_color.dart + defaultDelayTestTimeout) ----
check('delay settings defaults: gstatic 204 / 8000 ms / any status', () => {
  eq(M.defaultDelaySettings(), { url: 'https://www.gstatic.com/generate_204', timeout: 8000, expected: '' });
  eq(M.DEFAULT_DELAY_TIMEOUT, 8000);
});

check('normalizeTimeoutMs: 0 keeps default, ms kept, small value read as seconds', () => {
  eq(M.normalizeTimeoutMs(0), 8000);
  eq(M.normalizeTimeoutMs(-5), 8000);
  eq(M.normalizeTimeoutMs(8000), 8000);
  eq(M.normalizeTimeoutMs(5000), 5000);
  eq(M.normalizeTimeoutMs(10), 10000);
});

check('delayKind thresholds: <600 good, >=600 warn, <0 fail, undefined none', () => {
  eq(M.delayKind(undefined), 'none');
  eq(M.delayKind(0), 'good');
  eq(M.delayKind(599), 'good');
  eq(M.delayKind(600), 'warn');
  eq(M.delayKind(1500), 'warn');
  eq(M.delayKind(-1), 'fail');
  eq(M.delayKind(-2), 'fail');
});

check('latestHistoryDelay: last record wins; 0 is a timeout; empty is undefined', () => {
  eq(M.latestHistoryDelay([]), undefined);
  eq(M.latestHistoryDelay([{ time: 1, delay: 100 }, { time: 2, delay: 250 }]), 250);
  eq(M.latestHistoryDelay([{ time: 1, delay: 100 }, { time: 2, delay: 0 }]), -1);
  eq(M.latestHistoryDelay([{ time: 1, delay: 0 }, { time: 2, delay: 42 }]), 42);
});

// ---- provider shapes (concord schema/api.json ProviderList / ProviderInfo) ----
const PROVIDER_LIST_SAMPLE = {
  providers: [
    {
      name: 'airport',
      type: 'proxy',
      vehicleType: 'HTTP',
      count: 42,
      path: '/data/providers/airport.yaml',
      updatedAt: 1766900000000,
      subscriptionInfo: { upload: 1024, download: 2048, total: 1073741824, expire: 1769900000000 },
      testUrl: 'https://www.gstatic.com/generate_204',
      expectedStatus: '204'
    },
    {
      name: 'ads',
      type: 'rule',
      vehicleType: 'Inline',
      count: 1024,
      path: '/data/rule-providers/ads.yaml',
      behavior: 'domain',
      format: 'yaml'
    }
  ]
};

check('parseProviderList reads proxy + rule ProviderInfo from provider.list', () => {
  const list = M.parseProviderList(PROVIDER_LIST_SAMPLE);
  eq(list.length, 2, 'count');
  const p = list[0];
  eq(p.name, 'airport');
  eq(p.type, 'proxy');
  eq(p.vehicleType, 'HTTP');
  eq(p.count, 42);
  eq(p.path, '/data/providers/airport.yaml');
  eq(p.updatedAt, 1766900000000);
  eq(p.hasSubscriptionInfo, true);
  eq(p.upload, 1024);
  eq(p.download, 2048);
  eq(p.total, 1073741824);
  eq(p.expire, 1769900000000);
  eq(p.testUrl, 'https://www.gstatic.com/generate_204');
  eq(p.expectedStatus, '204');
  eq(p.behavior, '');
  eq(p.format, '');
  ok(M.isProxyProvider(p), 'isProxyProvider proxy');
  ok(p.raw.indexOf('"airport"') >= 0, 'raw keeps the JSON');

  const r = list[1];
  eq(r.name, 'ads');
  eq(r.type, 'rule');
  eq(r.count, 1024);
  eq(r.updatedAt, 0, 'absent updatedAt → 0');
  eq(r.hasSubscriptionInfo, false);
  eq(r.behavior, 'domain');
  eq(r.format, 'yaml');
  eq(r.testUrl, '', 'rule providers have no testUrl');
  ok(!M.isProxyProvider(r), 'isProxyProvider rule');
});

check('parseProviderInfo handles null/missing optional fields', () => {
  eq(M.parseProviderInfo(null), null);
  const info = M.parseProviderInfo({ name: 'x', type: 'proxy', vehicleType: 'File', count: 1, path: '' });
  ok(info !== null, 'parsed');
  eq(info.updatedAt, 0);
  eq(info.hasSubscriptionInfo, false);
  eq(info.testUrl, '');
  eq(info.expectedStatus, '');
});

check('parseProviderList tolerates empty / malformed results', () => {
  eq(M.parseProviderList(null), []);
  eq(M.parseProviderList({}), []);
  eq(M.parseProviderList({ providers: [] }), []);
});

check('definitionText pretty-prints a proxy.definition proxy object', () => {
  const text = M.definitionText({ name: 'HK 01', type: 'Shadowsocks', server: '1.2.3.4', port: 443 });
  ok(text.indexOf('\n  "name": "HK 01"') >= 0, 'pretty JSON with two-space indent');
  eq(M.definitionText(null), '');
});

// ---- display helpers ----
check('nodeTypeInitials maps common outbound kinds', () => {
  eq(M.nodeTypeInitials('Shadowsocks'), 'SS');
  eq(M.nodeTypeInitials('Vmess'), 'VM');
  eq(M.nodeTypeInitials('VLESS'), 'VL');
  eq(M.nodeTypeInitials('Trojan'), 'TR');
  eq(M.nodeTypeInitials('Hysteria2'), 'H2');
  eq(M.nodeTypeInitials('Selector'), 'G');
  eq(M.nodeTypeInitials(''), '?');
});

check('isGroupType recognises the Clash group kinds', () => {
  ok(M.isGroupType('Selector'));
  ok(M.isGroupType('URLTest'));
  ok(M.isGroupType('Fallback'));
  ok(M.isGroupType('LoadBalance'));
  ok(!M.isGroupType('Shadowsocks'));
  ok(!M.isGroupType('Direct'));
});

check('formatBytesShort formats traffic figures', () => {
  eq(M.formatBytesShort(0), '0 B');
  eq(M.formatBytesShort(512), '512 B');
  eq(M.formatBytesShort(1536), '1.5 KB');
  eq(M.formatBytesShort(1073741824), '1.0 GB');
});

check('emptyProviderInfo has neutral defaults', () => {
  const e = M.emptyProviderInfo();
  eq(e.name, '');
  eq(e.type, 'proxy');
  eq(e.count, 0);
  eq(e.hasSubscriptionInfo, false);
});

// Transport-level regressions. Use actual wire groups, including a hidden
// subgroup, a cyclic group and two different probe URLs for the same node.
const { ProxiesState, ProxyApi, ProxyDisplayCache, transport } = session;
const state = new ProxiesState();
const groups = [
  { name: 'main', type: 'Selector', now: 'auto', all: ['auto', 'A', 'loop'], testUrl: 'https://main' },
  { name: 'auto', type: 'URLTest', now: 'A', all: ['A', 'B'], testUrl: 'https://auto', expectedStatus: '204' },
  { name: 'loop', type: 'Fallback', hidden: true, now: 'loop', all: ['loop'], testUrl: '' },
  { name: 'balance', type: 'LoadBalance', all: [], testUrl: '' }
];
const snapshot = { order: [], groups, nodes: ['A', 'B'].map(name => ({ name, type: 'Direct' })) };
state.applyState(snapshot);
state.connected = true;
const calls = [];
transport.request = async (method, params) => {
  calls.push([method, params]);
  if (method === 'provider.update' && params.name === 'bad') throw new Error('offline');
  if (method === 'delay.test') return { name: params.proxy, url: params.url, value: params.url === 'https://auto' ? 40 : 93 };
  return { changed: true };
};
await state.select('auto', 'A');
groups[1].fixed = 'B';
state.applyState(snapshot);
await state.select('auto', 'B');
await state.select('main', 'A');
await state.select('balance', 'A');
check('pin current, unpin fixed even when inactive, select, reject unsupported', () => {
  eq(calls.splice(0), [
    ['proxy.select', { group: 'auto', proxy: 'A' }],
    ['proxy.select', { group: 'auto', proxy: '' }],
    ['proxy.select', { group: 'main', proxy: 'A' }]
  ]);
  eq(state.lastMessage, 'unsupported');
});
calls.splice(0);
session.app.general = { selections: { main: 'A' } };
session.app.refreshCalls = 0;
session.app.localSelections = [];
await state.select('main', 'A');
check('accepted select updates cached picks locally without config.general RPC', () => {
  eq(calls.splice(0), [['proxy.select', { group: 'main', proxy: 'A' }]]);
  eq(session.app.refreshCalls, 0);
  eq(session.app.localSelections, [['main', 'A']]);
});
await state.testAll();
check('nested probes use effective URL, deduplicate, skip cycles and isolate results', () => {
  eq(calls.splice(0), [
    ['delay.test', { proxy: 'A', timeout: 8000, url: 'https://auto', expected: '204' }],
    ['delay.test', { proxy: 'A', timeout: 8000, url: 'https://main' }],
    ['delay.test', { proxy: 'B', timeout: 8000, url: 'https://auto', expected: '204' }]
  ]);
  eq(state.delayOf('auto', 'main'), 40);
  eq(state.delayOf('A', 'main'), 93);
  eq(state.delayOf('A', 'auto'), 40);
});
const errors = await ProxyApi.get().updateProviders([{ name: 'bad' }, { name: 'good' }]);
check('update all attempts every provider and reports individual failures', () => {
  eq(calls.splice(0), [['provider.update', { type: 'proxy', name: 'bad' }], ['provider.update', { type: 'proxy', name: 'good' }]]);
  eq(errors, ['bad: offline']);
});
state.style.hideTimeoutProxies = true;
state.searchText = 'b';
transport.request = async () => ({ value: -1 });
await state.testNode('B', 'auto');
check('hidden timeout excluded from cards', () => eq(state.displayNodes(state.groups[1]), []));
let finish;
transport.request = (method, params) => {
  calls.push(params.proxy);
  return new Promise(resolve => { finish = resolve; });
};
const batch = state.testGroup('auto');
await state.testGroup('auto');
check('retest hidden timeouts, respect search and suppress duplicate batch', () => {
  eq(calls.splice(0), ['B']);
  ok(state.isTesting('B', 'auto'));
});
finish({ value: 32 });
await batch;
check('recovered node visible and idle', () => {
  eq(state.displayNodes(state.groups[1]).map(n => n.name), ['B']);
  eq(state.delayRunning, false);
  eq(state.isTesting('B', 'auto'), false);
});
const old = state.testNode('A', 'auto');
state.onCoreDisconnected();
state.connected = true;
finish({ value: 700 });
await old;
check('late results discarded after reconnect', () => eq(state.hasDelay('A', 'auto'), false));

const early = new ProxiesState();
early.connected = true;
transport.request = async () => ({ proxies: [{ name: 'A', history: [{ time: 1, delay: 89 }] }] });
await early.refreshStates(undefined, true);
early.applyState(snapshot);
check('history received before initial watch remains keyed by leaf', () => {
  eq(early.delayOf('A'), 89);
  eq(early.hasDelay('B'), false);
  eq(early.hasDelay('A', 'main'), false);
});
transport.request = async () => { throw new Error('probe failed'); };
await early.testGroup('main');
check('RPC failure clears batch and node indicators', () => {
  eq(early.delayRunning, false);
  eq(early.isGroupTesting('main'), false);
  eq(early.isTesting('A', 'main'), false);
  eq(early.delayOf('A', 'main'), -2);
  eq(early.lastMessage, 'probe failed');
});

const switched = new ProxiesState();
switched.connected = true;
switched.style.hideTimeoutProxies = true;
const one = (type, provider = 'p') => ({
  order: [], groups: [{ name: 'g', type: 'Selector', now: 'A', all: ['A'], testUrl: '' }],
  nodes: [{ name: 'A', type, provider }]
});
switched.applyState(one('HTTP'));
transport.request = async () => ({ value: -1 });
await switched.testNode('A', 'g');
switched.applyState(one('HTTP'));
check('unchanged watch keeps timeout', () => eq(switched.displayNodes(switched.groups[0]), []));
switched.applyState(one('Socks5'));
check('replacement node with same name is visible', () => {
  eq(switched.hasDelay('A', 'g'), false);
  eq(switched.displayNodes(switched.groups[0]).map(n => n.type), ['Socks5']);
});
let historyDone, probeDone;
transport.request = method => new Promise(resolve => {
  if (method === 'proxy.states') historyDone = resolve;
  else probeDone = resolve;
});
const historyRead = switched.refreshStates();
const obsolete = switched.testGroup('g');
switched.applyState(one('Socks5', 'q'));
check('provider change releases batch immediately', () => {
  eq(switched.delayRunning, false);
  eq(switched.isTesting('A'), false);
});
probeDone({ value: -1 });
await obsolete;
historyDone({ proxies: [{ name: 'A', history: [{ time: 1, delay: 0 }] }] });
await historyRead;
check('obsolete history and probe ignored', () => eq(switched.hasDelay('A'), false));
transport.request = async () => ({ value: 23 });
await switched.testNode('A');
session.app.selectedProfileId = 'another';
switched.applyState(one('Socks5', 'q'));
check('profile switch isolates identical node metadata', () => eq(switched.hasDelay('A'), false));
await switched.testNode('A');
switched.applyState({ order: [], groups: [], nodes: [] });
switched.applyState(one('Socks5', 'q'));
check('removed and reintroduced node starts fresh', () => eq(switched.hasDelay('A'), false));

// H1: per-revision row cache, layout chunking and batch render coalescing.
{
  const big = new ProxiesState();
  const bigNodes = [];
  const bigNames = [];
  for (let i = 0; i < 1000; i++) {
    bigNodes.push({ name: 'N' + i, type: i % 2 ? 'Shadowsocks' : 'Vmess' });
    bigNames.push('N' + i);
  }
  big.applyState({ order: ['g'], groups: [{ name: 'g', type: 'Selector', now: 'N1', all: bigNames, testUrl: '' }], nodes: bigNodes });
  big.connected = true;
  let probeCalls = 0;
  const realProbeKey = big.probeKey.bind(big);
  big.probeKey = (name, group) => { probeCalls++; return realProbeKey(name, group); };
  const cache = new ProxyDisplayCache();
  const rows = cache.tabRows(big, big.revision);
  eq(rows.length, 500, 'standard layout packs 1000 nodes into 500 two-card rows');
  eq(rows[0].cards.length, 2);
  eq(probeCalls, 1000, 'one probe-key lookup per node per revision');
  const cachedAgain = cache.tabRows(big, big.revision);
  eq(cachedAgain.length, 500);
  eq(probeCalls, 1000, 'same revision reuses row cache');
  big.style.layout = 'tight';
  eq(new ProxyDisplayCache().tabRows(big, big.revision + 1).length, 334, 'tight layout packs three cards');
  big.style.layout = 'loose';
  eq(new ProxyDisplayCache().tabRows(big, big.revision + 2).length, 1000, 'loose layout is one card per row');

  const batchState = new ProxiesState();
  batchState.applyState({
    order: [],
    groups: [{ name: 'g', type: 'Selector', now: 'A', all: ['A', 'B', 'C'], testUrl: '' }],
    nodes: ['A', 'B', 'C'].map(name => ({ name, type: 'Direct' }))
  });
  batchState.connected = true;
  let batchRenders = 0;
  batchState.host = { filesDir: '', requestRender: () => { batchRenders++; } };
  const queue = [];
  transport.request = (method, params) => new Promise(resolve => queue.push({ method, params, resolve }));
  const batch = batchState.testGroup('g');
  eq(queue.length, 3);
  const revBefore = batchState.revision;
  queue[0].resolve({ value: 10 });
  queue[1].resolve({ value: 20 });
  await new Promise(resolve => setImmediate(resolve));
  eq(batchState.revision, revBefore, 'batch results wait for the coalesced timer');
  await new Promise(resolve => setTimeout(resolve, 130));
  eq(batchState.revision, revBefore + 1, 'coalesced batch timer bumps revision once');
  queue[2].resolve({ value: 30 });
  await batch;
  eq(batchState.delayRunning, false);
  eq(batchState.delayOf('A', 'g'), 10);
  eq(batchState.delayOf('B', 'g'), 20);
  eq(batchState.delayOf('C', 'g'), 30);
  const finalRev = batchState.revision;
  await new Promise(resolve => setTimeout(resolve, 130));
  eq(batchState.revision, finalRev, 'batch end leaves no pending render timer');
  passed++;
}

if (failures.length > 0) {
  console.error('FAILED ' + failures.length + ' check(s):');
  for (const f of failures) {
    console.error('  - ' + f);
  }
  process.exit(1);
}
console.log('proxy_check: ' + passed + ' checks passed');
