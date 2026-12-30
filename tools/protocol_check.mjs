#!/usr/bin/env node
/**
 * WS0 protocol check: unit-tests the pure parsers of
 * entry/src/main/ets/services/models/CoreModels.ets against payload samples
 * taken from concord @ 75f4014's own tests / proto definitions:
 *
 *   crates/rpc/tests/rpc.rs            (watch open {sub,snapshot}, $/event batches,
 *                                       dropped, resync, traffic/log samples)
 *   crates/ipc/tests/socket.rs         (connection.watch snapshot, engine.state snapshot)
 *   crates/proto/src/tests.rs          (general_state() wire sample, CoreEvent, sparse GroupInfo)
 *   crates/controller/src/shapes.rs    (ConnectionInfo wire samples, incl. the u64 edge)
 *   crates/proto/src/types/*.rs        (field names / enum spellings)
 *   schema/api.json                    (error kinds: not_found -32010, conflict -32012, ...)
 *
 * How: CoreModels.ets is pure TypeScript-compatible ArkTS (no kit imports, no
 * enums/namespaces), so the script copies it to a temp .ts file and lets
 * Node's built-in type stripping load it. Run: node tools/protocol_check.mjs
 */
import { readFileSync, writeFileSync, copyFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const sourceEts = join(here, '..', 'entry', 'src', 'main', 'ets', 'services', 'models', 'CoreModels.ets');
const tempDir = mkdtempSync(join(tmpdir(), 'ws0-protocol-check-'));
const tempTs = join(tempDir, 'CoreModels.ts');
copyFileSync(sourceEts, tempTs);

let M;
try {
  M = await import(pathToFileURL(tempTs).href);
} catch (err) {
  console.error('FAIL: cannot load CoreModels.ets as TypeScript:', err);
  process.exit(2);
} finally {
  // keep the temp file until the import completed; it is already loaded in memory
}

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
function throwsKind(fn, kind, label) {
  try {
    fn();
  } catch (err) {
    if (!(err instanceof M.RpcError)) {
      throw new Error((label || '') + ' expected RpcError, got ' + err);
    }
    if (err.kind !== kind) {
      throw new Error((label || '') + ' expected kind ' + kind + ', got ' + err.kind);
    }
    return err;
  }
  throw new Error((label || '') + ' expected throw ' + kind);
}

// ---------------------------------------------------------------------------
// 1. RpcError reads error.data.kind (not the numeric code)
// ---------------------------------------------------------------------------
check('rpc error: not_found (-32010, data.kind=not_found)', () => {
  const e = M.parseRpcError({
    code: -32010,
    message: 'no proxy named p',
    data: { kind: 'not_found', entity: 'proxy', name: 'p' }
  });
  ok(e instanceof Error, 'is Error');
  ok(e instanceof M.RpcError, 'is RpcError');
  eq(e.kind, 'not_found');
  eq(e.code, -32010);
  eq(e.message, 'no proxy named p');
  eq(e.data.entity, 'proxy');
  eq(e.data.name, 'p');
});
check('rpc error: conflict hello_required', () => {
  const e = M.parseRpcError({ code: -32012, message: 'm', data: { kind: 'conflict', state: 'hello_required' } });
  eq(e.kind, 'conflict');
  eq(e.data.state, 'hello_required');
});
check('rpc error: unsupported protocol capability', () => {
  const e = M.parseRpcError({ code: -32601, message: 'm', data: { kind: 'unsupported', method: null, capability: 'protocol' } });
  eq(e.kind, 'unsupported');
  eq(e.data.capability, 'protocol');
});
check('rpc error: invalid_params (-32602)', () => {
  const e = M.parseRpcError({ code: -32602, message: 'bad', data: { kind: 'invalid_params', path: 'home' } });
  eq(e.kind, 'invalid_params');
  eq(e.data.path, 'home');
});
check('rpc error: missing data falls back to internal', () => {
  const e = M.parseRpcError({ code: -32603, message: 'boom' });
  eq(e.kind, 'internal');
  eq(e.code, -32603);
});
check('rpc error: null object', () => {
  const e = M.parseRpcError(null);
  ok(e instanceof M.RpcError);
  eq(e.kind, 'internal');
});

// ---------------------------------------------------------------------------
// 2. *.watch open result {sub, snapshot?}
// ---------------------------------------------------------------------------
check('watch open: traffic snapshot (rpc.rs a_subscription_answers_...)', () => {
  const opened = M.parseWatchOpen({ sub: 1, snapshot: { up: 0, down: 0, totalUp: 0, totalDown: 0 } });
  ok(opened !== null);
  eq(opened.sub, 1);
  ok(opened.hasSnapshot);
  eq(M.parseTraffic(opened.snapshot).totalUp, 0);
});
check('watch open: log.watch has no snapshot -> {"sub":1} (session.rs)', () => {
  const opened = M.parseWatchOpen({ sub: 1 });
  ok(opened !== null);
  eq(opened.sub, 1);
  eq(opened.hasSnapshot, false);
  eq(opened.snapshot, null);
});
check('watch open: connection.watch snapshot {connections:[]} (ipc socket.rs)', () => {
  const opened = M.parseWatchOpen({ sub: 2, snapshot: { connections: [] } });
  ok(opened !== null);
  eq(opened.sub, 2);
  eq(M.parseConnectionSnapshot(opened.snapshot).connections.length, 0);
});
check('watch open: invalid results are refused', () => {
  eq(M.parseWatchOpen(null), null);
  eq(M.parseWatchOpen({}), null);
  eq(M.parseWatchOpen({ sub: 'x' }), null);
  eq(M.parseWatchOpen({ snapshot: {} }), null);
});

// ---------------------------------------------------------------------------
// 3. $/event batches: {sub, seq, data:[...], dropped?} and {sub, seq, resync:true}
// ---------------------------------------------------------------------------
check('event: first traffic batch (rpc.rs seq 1, data up=5)', () => {
  const b = M.parseWatchEvent({ sub: 1, seq: 1, data: [{ up: 5, down: 0, totalUp: 0, totalDown: 0 }] });
  ok(b !== null);
  eq(b.sub, 1);
  eq(b.seq, 1);
  eq(b.resync, false);
  eq(b.dropped, 0);
  eq(b.data.length, 1);
  eq(M.parseTraffic(b.data[0]).up, 5);
});
check('event: log batch with text field (rpc.rs entry("one"))', () => {
  const b = M.parseWatchEvent({ sub: 4, seq: 1, data: [{ level: 'info', time: 1, text: 'one' }] });
  ok(b !== null);
  const entry = M.parseLogEntry(b.data[0]);
  ok(entry !== null);
  eq(entry.level, 'info');
  eq(entry.time, 1);
  eq(entry.text, 'one');
  const item = M.toLogItem(entry);
  eq(item.message, 'one', 'legacy LogItem.message mirrors text');
  eq(item.text, 'one');
});
check('event: drop_oldest reports dropped=12 (rpc.rs)', () => {
  const data = [];
  for (let i = 12; i < 20; i++) data.push({ level: 'info', time: 1, text: String(i) });
  const b = M.parseWatchEvent({ sub: 3, seq: 9, data, dropped: 12 });
  ok(b !== null);
  eq(b.dropped, 12);
  eq(b.data.length, 8);
  eq(M.parseLogEntry(b.data[0]).text, '12');
});
check('event: resync frame carries no data (rpc.rs resync_overflow...)', () => {
  const b = M.parseWatchEvent({ sub: 1, seq: 2, resync: true });
  ok(b !== null);
  eq(b.resync, true);
  eq(b.seq, 2);
  eq(b.data.length, 0);
  eq(b.dropped, 0);
});
check('event: malformed params are ignored', () => {
  eq(M.parseWatchEvent(null), null);
  eq(M.parseWatchEvent({ seq: 1, data: [] }), null);
  eq(M.parseWatchEvent({ sub: -1 }), null);
});

// ---------------------------------------------------------------------------
// 4. Credit bookkeeping (FlClash core_watch.dart: initial 4, refill at half)
// ---------------------------------------------------------------------------
check('credit: initial credit 4, owed batches granted at 2', () => {
  eq(M.WATCH_INITIAL_CREDIT, 4);
  eq(M.WATCH_CREDIT_REFILL_AT, 2);
  const ledger = new M.CreditLedger();
  eq(ledger.onBatchDelivered(), 0, 'batch 1 owed');
  eq(ledger.onBatchDelivered(), 2, 'batch 2 -> $/credit n=2');
  eq(ledger.owed, 0);
  eq(ledger.onBatchDelivered(), 0, 'batch 3 owed');
  eq(ledger.onBatchDelivered(), 2, 'batch 4 -> $/credit n=2');
});
check('credit: paused holds owed batches until resume', () => {
  const ledger = new M.CreditLedger();
  ledger.paused = true;
  eq(ledger.onBatchDelivered(), 0);
  eq(ledger.onBatchDelivered(), 0);
  eq(ledger.onBatchDelivered(), 0);
  eq(ledger.owed, 3);
  eq(ledger.onResume(), 3, 'resume grants all owed');
  eq(ledger.owed, 0);
  eq(ledger.paused, false);
});
check('credit: reset drops owed', () => {
  const ledger = new M.CreditLedger();
  eq(ledger.onBatchDelivered(), 0);
  ledger.reset();
  eq(ledger.onBatchDelivered(), 0, 'needs 2 fresh batches again');
  eq(ledger.onBatchDelivered(), 2);
});
check('credit: resync delay is the FlClash 50 ms pause', () => {
  eq(M.WATCH_RESYNC_DELAY_MS, 50);
});

// ---------------------------------------------------------------------------
// 5. proxy.watch: ProxyGroups snapshot + ProxyDelta (crates/proto/src/types/proxy.rs)
// ---------------------------------------------------------------------------
const proxySnapshot = {
  order: ['GLOBAL', 'G'],
  groups: [
    {
      name: 'GLOBAL', type: 'Selector', now: 'G', all: ['G', 'DIRECT', 'a'],
      testUrl: '', hidden: false, icon: '', emptyFallback: 'COMPATIBLE'
    },
    {
      // sparse GroupInfo from crates/proto/src/tests.rs: no `now`, testUrl ""
      name: 'G', type: 'Selector', all: ['DIRECT', 'a'],
      testUrl: '', hidden: false, icon: '', emptyFallback: 'COMPATIBLE'
    }
  ],
  nodes: [
    { name: 'DIRECT', type: 'Direct' },
    { name: 'a', type: 'Socks5', provider: 'prov' }
  ]
};

check('proxy snapshot: order/groups/nodes parsed', () => {
  const state = M.parseProxyGroups(proxySnapshot);
  eq(state.order, ['GLOBAL', 'G']);
  eq(state.groups.length, 2);
  eq(state.groups[0].now, 'G');
  eq(state.groups[0].all, ['G', 'DIRECT', 'a']);
  eq(state.groups[1].now, undefined, 'absent now stays undefined');
  eq(state.groups[1].testUrl, '');
  eq(state.groups[1].hidden, false);
  eq(state.groups[1].emptyFallback, 'COMPATIBLE');
  eq(state.nodes.length, 2);
  eq(state.nodes[1].type, 'Socks5');
  eq(state.nodes[1].provider, 'prov');
  eq(state.nodes[0].provider, undefined);
});
check('proxy snapshot: the old {proxies:[...]} shape is not what concord sends', () => {
  const state = M.parseProxyGroups({ proxies: [{ name: 'x', type: 'Selector', all: [] }] });
  eq(state.groups.length, 0);
  eq(state.order.length, 0);
});
check('proxy delta: group replaced whole, node appended, order replaced', () => {
  let state = M.parseProxyGroups(proxySnapshot);
  const delta = M.parseProxyDelta({
    order: ['GLOBAL', 'G'],
    groups: [{
      name: 'G', type: 'Selector', now: 'a', all: ['DIRECT', 'a', 'b'],
      testUrl: 'https://www.gstatic.com/generate_204', hidden: false, icon: '', emptyFallback: 'COMPATIBLE'
    }],
    nodes: [{ name: 'b', type: 'Vmess', provider: 'p2' }]
  });
  state = M.applyProxyDelta(state, delta);
  eq(state.groups.length, 2, 'replaced in place, not appended');
  eq(state.groups[1].now, 'a');
  eq(state.groups[1].all, ['DIRECT', 'a', 'b']);
  eq(state.nodes.length, 3);
  eq(state.nodes[2].name, 'b');
  eq(state.nodes[2].provider, 'p2');
  eq(state.order, ['GLOBAL', 'G']);
});
check('proxy delta: removed drops names from groups, nodes and order', () => {
  let state = M.parseProxyGroups(proxySnapshot);
  state = M.applyProxyDelta(state, M.parseProxyDelta({ removed: ['G', 'a'] }));
  eq(state.groups.map((g) => g.name), ['GLOBAL']);
  eq(state.nodes.map((n) => n.name), ['DIRECT']);
  eq(state.order, ['GLOBAL']);
});
check('proxy delta: empty delta is a no-op copy', () => {
  const state = M.parseProxyGroups(proxySnapshot);
  const next = M.applyProxyDelta(state, M.parseProxyDelta({}));
  eq(next, state);
  ok(next !== state, 'returns a new state object');
});
check('proxy UI projection: types, selection flags, nested group type', () => {
  const state = M.parseProxyGroups(proxySnapshot);
  const ui = M.proxyGroupsToUi(state);
  eq(ui.length, 2);
  eq(ui[0].name, 'GLOBAL');
  eq(ui[0].now, 'G');
  eq(ui[0].nodes.map((n) => n.name), ['G', 'DIRECT', 'a']);
  eq(ui[0].nodes.map((n) => n.type), ['Selector', 'Direct', 'Socks5']);
  eq(ui[0].nodes.map((n) => n.selected === true), [true, false, false]);
  eq(ui[1].now, undefined);
  eq(ui[1].nodes.map((n) => n.selected === true), [false, false]);
});

// ---------------------------------------------------------------------------
// 6. connection.watch: snapshot + delta {opened, closed, counters, ended}
// ---------------------------------------------------------------------------
const connTcpMinimal = {
  id: 2, start: 0, network: 'tcp', sourceIp: '127.0.0.1', sourcePort: 0,
  destinationPort: 443, inboundType: 'socks5', chains: [], rule: 'MATCH', upload: 0, download: 0
};
const connUdpMultihop = {
  id: 10, start: 1700000000500, network: 'udp', sourceIp: '::1', sourcePort: 65535,
  destinationIp: '2001:db8::1', destinationPort: 53, host: 'sub."quoted"\\host\n\t\u0001中文.example.test',
  sniffHost: 'sniff/"a"\\b', inboundType: 'tun', inboundIp: '198.18.0.1', inboundPort: 7890,
  inboundName: 'in-"main"\\1', inboundUser: 'u"ser\r\n', dnsMode: 'fake-ip', uid: 1000,
  process: 'app "name" 日本語', processPath: 'C:\\Program Files\\"My App"\\bin\\代理\t\u001f.exe',
  remoteDestination: '93.184.216.34', sourceGeoIp: ['CN', 'PRIVATE'], destinationGeoIp: [],
  sourceAsn: 'AS13335', destinationAsn: 'AS15169', rematchName: 're"match',
  specialRules: 'sp\\rules', specialProxy: 'sp"proxy',
  chains: ['exit-node', 'relay-hop-2', 'relay-hop-1', 'GLOBAL'],
  providerChains: ['provider-a', 'provider-b'], rule: 'DOMAIN-SUFFIX',
  rulePayload: 'example."test"\\path', upload: 987654321, download: 987654321000
};

check('connection snapshot: fields parsed (shapes.rs wire samples)', () => {
  const snap = M.parseConnectionSnapshot({ connections: [connTcpMinimal, connUdpMultihop] });
  eq(snap.connections.length, 2);
  const tcp = snap.connections[0];
  eq(tcp.id, '2');
  eq(tcp.idNum, 2);
  eq(tcp.network, 'tcp');
  eq(tcp.inboundType, 'socks5');
  eq(tcp.destinationPort, 443);
  eq(tcp.rule, 'MATCH');
  eq(tcp.rulePayload, '', 'absent rulePayload -> ""');
  eq(tcp.host, undefined, 'absent host stays undefined');
  eq(tcp.chains, []);
  const udp = snap.connections[1];
  eq(udp.id, '10');
  eq(udp.host, connUdpMultihop.host);
  eq(udp.sniffHost, 'sniff/"a"\\b');
  eq(udp.inboundPort, 7890);
  eq(udp.uid, 1000);
  eq(udp.dnsMode, 'fake-ip');
  eq(udp.destinationIp, '2001:db8::1');
  eq(udp.sourceGeoIp, ['CN', 'PRIVATE']);
  eq(udp.destinationAsn, 'AS15169');
  eq(udp.chains, ['exit-node', 'relay-hop-2', 'relay-hop-1', 'GLOBAL']);
  eq(udp.providerChains, ['provider-a', 'provider-b']);
  eq(udp.specialRules, 'sp\\rules');
  eq(udp.download, 987654321000);
});
check('connection: u64 boundary id parses without crashing (precision above 2^53 noted)', () => {
  const boundary = {
    id: 18446744073709551615, start: 9223372036854775807, network: 'tcp', sourceIp: '10.0.0.2',
    sourcePort: 12345, destinationPort: 80, inboundType: 'http', chains: ['DIRECT'],
    rule: 'IP-CIDR', rulePayload: '10.0.0.0/8', upload: 42, download: 99
  };
  const info = M.parseConnectionInfo(boundary);
  ok(info !== null);
  ok(info.id.length > 0 && Number(info.id) > 2 ** 53, 'id kept as decimal string (' + info.id + ')');
  eq(info.rule, 'IP-CIDR');
  const negTime = M.parseConnectionInfo({
    id: 100, start: -1250, network: 'udp', sourceIp: '192.168.1.10', sourcePort: 5353,
    destinationPort: 5353, inboundType: 'mixed', chains: ['REJECT'], rule: 'MATCH', upload: 1, download: 2
  });
  ok(negTime !== null);
  eq(negTime.start, -1250);
});
check('connection delta: opened/counters/closed/ended applied in contract order', () => {
  let list = M.parseConnectionSnapshot({ connections: [connTcpMinimal, connUdpMultihop] }).connections;
  const delta = M.parseConnectionDelta({
    opened: [{
      id: 11, start: 1700000001000, network: 'tcp', sourceIp: '172.19.0.1', sourcePort: 51000,
      destinationIp: '1.1.1.1', destinationPort: 443, host: 'cloudflare.com', inboundType: 'tun',
      chains: ['exit-node'], rule: 'MATCH', upload: 5, download: 7, ruleIndex: 3,
      failure: { kind: 'timeout', message: 'dial timeout' },
      timing: { accepted: 1700000001000, routed: 1200, dialStart: 1300, dialEnd: 2500 },
      dnsQueries: [1, 2]
    }],
    counters: [{ id: 10, upload: 2000000000, download: 3000000000 }],
    ended: [{ id: 2, reason: 'local', endedAt: 1700000002000, message: '' }],
    closed: [2]
  });
  eq(delta.opened.length, 1);
  eq(delta.closed, ['2']);
  eq(delta.counters.length, 1);
  eq(delta.counters[0].upload, 2000000000);
  eq(delta.ended[0].reason, 'local');
  eq(delta.ended[0].endedAt, 1700000002000);
  list = M.applyConnectionDelta(list, delta);
  eq(list.length, 2, 'one closed(-1), one opened(+1)');
  eq(list.map((c) => c.id), ['11', '10'], 'newest open at the front, closed id 2 gone');
  eq(list[0].failure.kind, 'timeout');
  eq(list[0].timing.routed, 1200);
  eq(list[0].dnsQueries, ['1', '2']);
  eq(list[0].ruleIndex, 3);
  eq(list[1].upload, 2000000000, 'counter applied to id 10');
  eq(list[1].download, 3000000000);
});
check('connection delta: repeat opened replaces, open+close in one batch ends gone', () => {
  let list = M.parseConnectionSnapshot({ connections: [connTcpMinimal] }).connections;
  list = M.applyConnectionDelta(list, M.parseConnectionDelta({
    opened: [{ ...connTcpMinimal, upload: 9 }]
  }));
  eq(list.length, 1);
  eq(list[0].upload, 9);
  list = M.applyConnectionDelta(list, M.parseConnectionDelta({
    opened: [{ ...connTcpMinimal, id: 5 }],
    closed: [5]
  }));
  eq(list.map((c) => c.id), ['2'], 'id 5 opened then closed in the same delta is gone');
});
check('connection UI projection (legacy ConnectionItem for ConnectionsView)', () => {
  const infos = M.parseConnectionSnapshot({ connections: [connTcpMinimal, connUdpMultihop] }).connections;
  const item = M.toConnectionItem(infos[1]);
  ok(item.host.startsWith('sub."quoted"'), 'host first');
  eq(item.destinationPort, '53');
  eq(item.network, 'udp');
  eq(item.type, 'tun');
  eq(item.rule, 'DOMAIN-SUFFIX');
  eq(item.proxyName, 'exit-node', 'first chain is the exit proxy');
  eq(item.upload, 987654321);
  const tcpItem = M.toConnectionItem(infos[0]);
  eq(tcpItem.host, 'unknown', 'no host/destinationIp -> unknown');
  eq(tcpItem.destinationPort, '443');
});

// ---------------------------------------------------------------------------
// 7. traffic / log / stats / general / rules / engine
// ---------------------------------------------------------------------------
check('traffic: {up, down, totalUp, totalDown} (no ts on the wire)', () => {
  const t = M.parseTraffic({ up: 1024, down: 2048, totalUp: 1048576, totalDown: 2097152 });
  eq(t, { up: 1024, down: 2048, totalUp: 1048576, totalDown: 2097152 });
  eq(M.parseTraffic({}), { up: 0, down: 0, totalUp: 0, totalDown: 0 });
  eq(M.parseTraffic(null), { up: 0, down: 0, totalUp: 0, totalDown: 0 });
});
check('core.stats: {rss:42} (rpc.rs) and detail view fields', () => {
  const minimal = M.parseCoreStats({ rss: 42 });
  eq(minimal.rss, 42);
  eq(minimal.memoryBytes, 42, 'legacy memoryBytes aliases rss');
  eq(minimal.connections, undefined);
  const detail = M.parseCoreStats({
    rss: 1048576,
    process: { rssAnonBytes: 100, rssFileBytes: 200, physicalFootprintBytes: 300 },
    geo: { ipSourceBytes: 10, siteCount: 3 },
    connections: { open: 4, udpFlows: 5, natSlots: 6, recordEstimatedBytes: 7 },
    mitm: {
      captureBytes: { used: 21, limit: 22 },
      bodyBytes: { used: 23, limit: 24 },
      cachedLeafCount: 3,
      cachedLeafDerBytes: 25
    },
    dns: { mainCache: { used: 1, limit: 2 }, cacheEntries: 8, fakeIpV4: { used: 0, limit: 100 } },
    rules: { mainTableBytes: 9, mainCount: 10 },
    sharedIdleBytes: 11,
    tailscale: { goBytes: 12 },
    tun: {
      rxPackets: 1, rxDropped: 2, txErrors: 3, tcpAccepted: 4, tcpRefused: 5, tcpActive: 6,
      udpPackets: 7, udpReplies: 8, udpOversize: 9, udpSessions: 10, dnsHijacked: 11, icmpEcho: 12
    },
    runtime: { workers: 2, aliveTasks: 3, globalQueueDepth: 4 }
  });
  eq(detail.rss, 1048576);
  eq(detail.process.rssAnonBytes, 100);
  eq(detail.connections.open, 4, 'connections is an object (ConnectionStats)');
  eq(detail.connections.udpFlows, 5);
  eq(detail.dns.mainCache.limit, 2);
  eq(detail.rules.mainCount, 10);
  eq(detail.tun.icmpEcho, 12);
  eq(detail.runtime.workers, 2);
  eq(detail.tailscale.goBytes, 12);
  eq(detail.sharedIdleBytes, 11);
  eq(detail.geo.siteCount, 3);
  eq(detail.mitm.captureBytes, { used: 21, limit: 22 }, 'mitm.captureBytes is a Budget {used, limit}');
  eq(detail.mitm.bodyBytes, { used: 23, limit: 24 }, 'mitm.bodyBytes is a Budget {used, limit}');
  eq(detail.mitm.cachedLeafCount, 3);
  eq(detail.mitm.cachedLeafDerBytes, 25);
});
check('config.general: full GeneralState wire sample (proto tests general_state())', () => {
  const state = M.parseGeneralState({
    seq: 1, port: 0, socksPort: 0, redirPort: 0, tproxyPort: 0, mixedPort: 7890, allowLan: false,
    bindAddress: '*', lanAllowedIps: [], lanDisallowedIps: [], authentication: [],
    skipAuthPrefixes: [], mode: 'rule', logLevel: 'info', ipv6: false, tcpConcurrent: false,
    unifiedDelay: false, findProcessMode: 'strict', interfaceName: '', routingMark: 0,
    sniffing: false, globalUa: '', keepAliveIdle: 0, keepAliveInterval: 0, disableKeepAlive: false,
    geoAutoUpdate: false, geoUpdateInterval: 24, geoxUrl: {},
    tun: {
      enable: false, device: '', autoRoute: false, autoDetectInterface: false,
      dnsHijack: [], mtu: 9000
    },
    selections: {}
  });
  ok(state !== null);
  eq(state.seq, 1);
  eq(state.mixedPort, 7890);
  eq(state.port, 0);
  eq(state.mode, 'rule');
  eq(state.logLevel, 'info');
  eq(state.findProcessMode, 'strict');
  eq(state.geoUpdateInterval, 24);
  eq(state.tun.enable, false);
  eq(state.tun.mtu, 9000);
  eq(state.selections, {});
  eq(state.fellBack, false, 'fellBack omitted false');
});
check('config.general: fellBack + selections + tun on (engine accepted header sample)', () => {
  const state = M.parseGeneralState({
    seq: 7, port: 7891, socksPort: 7892, redirPort: 7893, tproxyPort: 7894, mixedPort: 7890,
    allowLan: true, bindAddress: '192.168.1.2', lanAllowedIps: ['192.168.0.0/16', 'fd00::/8'],
    lanDisallowedIps: ['192.168.1.1/32'], authentication: ['user'], skipAuthPrefixes: ['127.0.0.0/8'],
    mode: 'global', logLevel: 'warning', ipv6: true, tcpConcurrent: true, unifiedDelay: false,
    findProcessMode: 'always', interfaceName: 'wlan0', routingMark: 255, sniffing: true,
    globalUa: 'UA', keepAliveIdle: 30, keepAliveInterval: 10, disableKeepAlive: false,
    geoAutoUpdate: true, geoUpdateInterval: 12, geoxUrl: { mmdb: 'https://example.com/country.mmdb' },
    tun: {
      enable: true, device: 'utun9', autoRoute: false, autoDetectInterface: true,
      dnsHijack: ['any:53'], mtu: 1400
    },
    selections: { G: 'DIRECT' },
    fellBack: true
  });
  ok(state !== null);
  eq(state.allowLan, true);
  eq(state.lanAllowedIps.length, 2);
  eq(state.tun.enable, true);
  eq(state.tun.device, 'utun9');
  eq(state.tun.dnsHijack, ['any:53']);
  eq(state.geoxUrl.mmdb, 'https://example.com/country.mmdb');
  eq(state.selections.G, 'DIRECT');
  eq(state.fellBack, true);
});
check('rule.list: {rules:[{type,payload,target}]} -> RuleItem rows', () => {
  const entries = M.parseRuleList({
    rules: [
      { type: 'DomainSuffix', payload: 'example.com', target: 'Proxy' },
      { type: 'Match', payload: '', target: 'DIRECT' }
    ]
  });
  eq(entries.length, 2);
  eq(entries[0].target, 'Proxy');
  const items = M.toRuleItems(entries);
  eq(items[0], { index: 0, type: 'DomainSuffix', payload: 'example.com', proxy: 'Proxy' });
  eq(items[1], { index: 1, type: 'Match', payload: '', proxy: 'DIRECT' });
  eq(M.parseRuleList({ rules: 'nope' }).length, 0);
});
check('engine.state: EngineStatus {state, kind?, faults?}', () => {
  const created = M.parseEngineStatus({ state: 'created' });
  ok(created !== null);
  eq(created.state, 'created');
  eq(created.faults.length, 0);
  eq(created.kind, undefined);
  eq(M.isEngineRunning(created), false);
  const failed = M.parseEngineStatus({
    state: 'failed', kind: 'listener',
    faults: [{
      service: 'mixed', name: '', address: '127.0.0.1:7890', reason: 'addressInUse', message: 'in use'
    }]
  });
  eq(failed.state, 'failed');
  eq(failed.kind, 'listener');
  eq(failed.faults[0].service, 'mixed');
  eq(failed.faults[0].reason, 'addressInUse');
  eq(failed.faults[0].address, '127.0.0.1:7890');
  eq(M.isEngineRunning(M.parseEngineStatus({ state: 'running' })), true);
  eq(M.parseEngineStatus(null), null);
});
check('delay.test / delay.run payloads', () => {
  const r = M.parseDelayResult({ name: 'a', url: 'https://www.gstatic.com/generate_204', value: 120 });
  eq(r.value, 120);
  eq(M.parseDelayResult({ name: 'a', url: '', value: -1 }).value, -1);
  const first = M.parseDelayRunEvent({ type: 'result', name: 'a', url: 'u', value: 55 });
  eq(first.type, 'result');
  eq(first.name, 'a');
  eq(first.value, 55);
  const done = M.parseDelayRunEvent({ type: 'done' });
  eq(done.type, 'done');
});

// ---------------------------------------------------------------------------
// 8. Secondary streams dispatched by the session (dns, route, mesh, events)
// ---------------------------------------------------------------------------
check('dns.watch: DnsEntry', () => {
  const e = M.parseDnsEntry({
    id: 1, domain: 'example.com', type: 'A', initiator: 'app', upstream: '223.5.5.5',
    cached: false, answers: ['93.184.216.34'], rcode: 'noerror', delay: 3, time: 1700000000000
  });
  ok(e !== null);
  eq(e.domain, 'example.com');
  eq(e.type, 'A');
  eq(e.answers, ['93.184.216.34']);
  eq(e.cached, false);
  eq(e.delay, 3);
});
check('route.watch: RouteStamp', () => {
  const s = M.parseRouteStamp({ epoch: 1, version: 2, running: true });
  ok(s !== null);
  eq(s, { epoch: 1, version: 2, running: true });
  eq(M.parseRouteStamp({ epoch: 1, version: 2 }).running, false);
});
check('events.watch: CoreEvent resourceUpdate (proto tests exact wire sample)', () => {
  const ev = M.parseCoreEvent({ type: 'resourceUpdate', kind: 'proxyProvider', name: 'p', phase: 'updated' });
  ok(ev !== null);
  eq(ev.type, 'resourceUpdate');
  eq(ev.kind, 'proxyProvider');
  eq(ev.name, 'p');
  eq(ev.phase, 'updated');
  eq(ev.error, '');
  const stateEv = M.parseCoreEvent({ type: 'stateChanged', seq: 4, origin: 'host', change: { type: 'selected' } });
  eq(stateEv.type, 'stateChanged');
  eq(stateEv.seq, 4);
  eq(stateEv.origin, 'host');
});
check('mesh.watch: MeshStatus with login link', () => {
  const m = M.parseMeshStatus({
    network: 'tailscale', state: 'needsLogin', login: { state: 'ready', url: 'https://login.example' },
    name: 'phone', own: null, exitNode: '', peers: []
  });
  ok(m !== null);
  eq(m.state, 'needsLogin');
  eq(m.login.state, 'ready');
  eq(m.login.url, 'https://login.example');
  eq(m.exitNode, '');
  const running = M.parseMeshStatus({
    network: 'tailscale', state: 'running', login: { state: 'idle' }, name: 'phone',
    own: { name: 'phone' }, exitNode: 'node1', peers: [{ name: 'p1' }]
  });
  eq(running.login.state, 'idle');
  eq(running.peers.length, 1);
  eq(running.exitNode, 'node1');
});
check('proxy.states: history records', () => {
  const states = M.parseProxyStates({
    proxies: [
      { name: 'a', udp: true, alive: true, history: [{ time: 1000, delay: 120 }, { time: 2000, delay: 0 }], extra: [] }
    ]
  });
  eq(states.length, 1);
  eq(states[0].name, 'a');
  eq(states[0].udp, true);
  eq(states[0].alive, true);
  eq(states[0].history.length, 2);
  eq(states[0].history[0].delay, 120);
  eq(states[0].history[1].delay, 0, 'delay 0 is a failed test');
});
check('warnings: core.lastWarnings shape', () => {
  const warnings = M.parseWarnings({
    warnings: [{ level: 'warning', code: 'x', path: 'rules[2]', message: 'bad rule', subject: { kind: 'node', name: 's' } }]
  });
  eq(warnings.length, 1);
  eq(warnings[0].path, 'rules[2]');
  eq(warnings[0].message, 'bad rule');
  // subject is a typed WarningSubject {kind, name}, not String(obj) -> "[object Object]"
  eq(warnings[0].subject !== null && warnings[0].subject.kind, 'node');
  eq(warnings[0].subject !== null && warnings[0].subject.name, 's');
  const noSubject = M.parseWarnings({
    warnings: [{ level: 'warning', code: 'y', path: 'rules[3]', message: 'no subject' }]
  });
  eq(noSubject[0].subject, null);
});

// ---------------------------------------------------------------------------
check('subscription ids must be unsigned integers without coercion', () => {
  for (const sub of ['1', true, 1.5, Number.MAX_SAFE_INTEGER + 1]) {
    eq(M.parseWatchOpen({ sub }), null);
    eq(M.parseWatchEvent({ sub }), null);
  }
});

// Exercise production RPC, timers, dispatch and reconnect code. Replace kit imports
// and the socket dial only. Keep the actual length-prefixed JSON request bytes.
const services = dirname(dirname(sourceEts));
const source = name => readFileSync(join(services, name + '.ets'), 'utf8')
  .replace(/^import [^;]+;/gm, '');
const runtime = join(tempDir, 'session.ts');
writeFileSync(runtime, [
  "import * as models from './CoreModels.ts';",
  'const { ' + Object.keys(M).join(', ') + ' } = models;',
  'const hilog = { info() {} };',
  'const native = { bridgeVersion: () => "test", startCore: () => 0, listenStart: () => 0, listenStop() {} };',
  'export const publications = [];',
  'let published = null;',
  'const CoreSession = { socketPath: () => "/test", read: () => published, clear() { published = null; },',
  '  write(dir, socket, token) { published = { socket, token }; return !!publications.push(dir); } };',
  'const RecipeHooks = { forApply: r => ({ ...r, applied: true }),',
  '  applyOptions: () => ({ testOption: true }), tailscaleInbound: () => ({ enabled: true }) };',
  // A deterministic async kit stub lets us close while verification is suspended.
  'const cryptoFramework = {',
  '  createRandom: () => ({ generateRandomSync: n => ({ data: new Uint8Array(n) }) }),',
  '  createSymKeyGenerator: () => ({ convertKey: async b => b }),',
  '  createMac: () => ({ init() {}, update() {}, doFinal: () => ({ data: new Uint8Array(32) }) })',
  '};',
  'export const utilStats = { encoders: 0, decoders: 0 };',
  'const util = { TextEncoder: class { constructor() { utilStats.encoders++; } encodeInto(s) { return new TextEncoder().encode(s); } },',
  '  TextDecoder: { create: () => { utilStats.decoders++; return { decodeToString: b => new TextDecoder().decode(b) }; } } };',
  source('JsonRpc'), source('ConcordCore')
].join('\n'));
const { ConcordCore, JsonRpcClient, frameBytes, publications, utilStats } = await import(pathToFileURL(runtime).href);
{
  const body = Uint8Array.from([1, 2, 3]);
  const frame = frameBytes(body);
  eq(frame.length, 7, 'frameBytes allocates header+body once');
  eq(frame.byteOffset, 0, 'frameBytes view starts at buffer offset 0');
  eq(frame.buffer.byteLength, 7, 'frameBytes owns an exact-sized buffer');
  eq(Array.from(frame), [3, 0, 0, 0, 1, 2, 3], 'frameBytes writes little-endian length + body');
  const raw = new JsonRpcClient();
  let sent = null;
  raw.local = { send: async ({ data }) => { sent = data; } };
  await raw.rawSend(frame);
  eq(sent === frame.buffer, true, 'rawSend reuses full frame buffer without slicing');
  await raw.rawSend(frame.subarray(2, 5));
  eq(sent === frame.buffer, false, 'subarray view is copied to exact ArrayBuffer');
  eq(sent.byteLength, 3, 'subarray copy keeps view length');
}
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
const tick = () => new Promise(resolve => setImmediate(resolve));
const clients = [];
async function dial() {
  this.isOpen = this.handshakeDone = true;
  this.sent = [];
  this.rawSend = async frame => {
    const bytes = Buffer.from(frame);
    eq(bytes.readUInt32LE(), bytes.length - 4);
    this.sent.push(JSON.parse(bytes.subarray(4).toString()));
  };
  clients.push(this);
}
JsonRpcClient.prototype.connectUnix = dial;
JsonRpcClient.prototype.connectTcp = dial;
function receive(rpc, message) {
  const frame = frameBytes(Buffer.from(JSON.stringify({ jsonrpc: '2.0', ...message })));
  rpc.onChunk(frame.slice(0, 3));
  rpc.onChunk(frame.slice(3));
  return tick();
}
function reply(rpc, result) {
  return receive(rpc, { id: rpc.sent.findLast(m => m.id).id, result });
}
function event(rpc, sub, data, resync = false) {
  return receive(rpc, { method: '$/event', params: { sub, data, resync } });
}
async function connect(core, state = 'running') {
  const ready = core.connectExternal('/socket', 'token', '/home');
  const rpc = clients.at(-1);
  await tick();
  eq(rpc.sent[0].method, 'core.hello');
  await reply(rpc, { protocol: 1, engine: { state } });
  return { ready, rpc };
}
async function sessionCheck(name, test) {
  const core = new ConcordCore();
  try {
    await test(core);
    passed++;
  } catch (err) {
    failures.push(name + ' :: ' + err.stack);
  } finally {
    core.stop();
  }
}
await sessionCheck('close during handshake rejects waiter and prevents late proof send', async () => {
  const rpc = new JsonRpcClient();
  const sent = [];
  rpc.rawSend = async bytes => sent.push(bytes.length);
  const ready = rpc.handshake('token').then(() => 'connected', e => e.message);
  const verifying = rpc.onHandshakeFrame(new Uint8Array(48));
  rpc.close();
  await verifying;
  eq(await ready, 'client closed');
  eq(sent, [20]);
  eq(rpc.connected, false);
  eq(rpc.handshakeDone, false);
});
await sessionCheck('hello refusal cannot lead to init or connected', async core => {
  const ready = core.connectExternal('/socket', 'token', '/home');
  const rpc = clients.at(-1);
  await tick();
  await receive(rpc, { id: 1, error: { code: -1, message: 'refused' } });
  eq(await ready, false);
  eq(core.getState(), 'error');
  eq(rpc.sent.length, 1);
  eq(rpc.connected, false);
});
await sessionCheck('init only for created, timeout sends cancel', async core => {
  const { ready, rpc } = await connect(core, 'created');
  eq(rpc.sent[1].method, 'core.init');
  eq(rpc.sent[1].params.home, '/home');
  await reply(rpc, null);
  ok(await ready);
  const call = rpc.callWithId('slow', null, 5);
  eq(await call.promise.catch(e => e.message), 'RPC timeout: slow');
  eq(rpc.sent.at(-1), { jsonrpc: '2.0', method: '$/cancel', params: { id: call.id } });
});
await sessionCheck('superseded hello cannot clobber a new external dial', async core => {
  const old = core.connectExternal('/old', 'old', '/home');
  await tick();
  core.closeExternal();
  const { ready, rpc } = await connect(core);
  eq(await old, false);
  ok(await ready && core.isExternalConnected());
  eq(rpc.sent.length, 1);
});
await sessionCheck('late snapshot cancellation stays on the originating session', async core => {
  const { ready, rpc } = await connect(core);
  ok(await ready);
  const snapshot = core.snapshot('engine.state').catch(() => null);
  rpc.onRpcFrame(Buffer.from(JSON.stringify({ id: 2, result: { sub: 7, snapshot: { state: 'running' } } })));
  const next = core.connectTcp('localhost', 1, 'token', '/home');
  const replacement = clients.at(-1);
  eq(await snapshot, null);
  eq(replacement.sent.map(m => m.method), ['core.hello']);
  await reply(replacement, { protocol: 1, engine: { state: 'running' } });
  ok(await next);
});
await sessionCheck('old open reply and resubscribe loop cannot populate replacement', async core => {
  await core.watchEvents();
  await core.watchTraffic();
  const { ready, rpc } = await connect(core);
  eq(rpc.sent[1].method, 'events.watch');
  rpc.onRpcFrame(Buffer.from(JSON.stringify({ id: 2, result: { sub: 8 } })));
  const next = core.connectTcp('localhost', 1, 'token', '/home');
  const replacement = clients.at(-1);
  eq(await ready, false);
  eq(replacement.sent.map(m => m.method), ['core.hello']);
  await reply(replacement, { protocol: 1, engine: { state: 'running' } });
  eq(replacement.sent[1].method, 'events.watch');
  await reply(replacement, { sub: 8 });
  eq(replacement.sent.at(-1).method, 'traffic.watch');
  eq(replacement.sent.at(-1).params.maxBatchMs, 0);
  await reply(replacement, { sub: 9 });
  ok(await next);
});
await sessionCheck('event gap, fresh credit, filter changes and cancelled reopen', async core => {
  const seen = [];
  core.onEvents(e => seen.push(e.type));
  const { ready, rpc } = await connect(core);
  ok(await ready);
  const open = core.watchEvents();
  eq(rpc.sent.at(-1).params.credit, 0);
  await reply(rpc, { sub: 7 });
  ok(await open);
  eq(rpc.sent.at(-1).params, { sub: 7, n: 4 });
  await event(rpc, 7, [{ type: 'delay' }]);
  await event(rpc, 7, []);
  eq(rpc.sent.at(-1).params, { sub: 7, n: 2 });
  await event(rpc, 7, [], true);
  await event(rpc, 7, [{ type: 'late' }]);
  await sleep(M.WATCH_RESYNC_DELAY_MS + 10);
  eq(rpc.sent.at(-1).method, 'events.watch');
  await reply(rpc, { sub: 8 });
  eq(rpc.sent.at(-1).params, { sub: 8, n: 4 });
  eq(seen, ['delay', 'eventsResynced']);
  const changed = core.watchEvents(true, true);
  eq(rpc.sent.at(-2).method, '$/cancel');
  eq(rpc.sent.at(-1).params.state, true);
  await reply(rpc, { sub: 9 });
  ok(await changed);
  await event(rpc, 9, [], true);
  core.unwatch('events');
  const count = rpc.sent.length;
  await sleep(M.WATCH_RESYNC_DELAY_MS + 10);
  eq(rpc.sent.length, count);
});
await sessionCheck('owner publishes only after successful init', async core => {
  const ready = core.startLocal('/home', true);
  const rpc = clients.at(-1);
  await tick();
  eq(publications, []);
  await reply(rpc, { protocol: 1, engine: { state: 'created' } });
  eq(publications, []);
  await reply(rpc, null);
  ok(await ready);
  eq(publications, ['/home']);
  rpc.failAll(new Error('owner IPC dropped'));
  const redial = core.reconnectOwner();
  const restored = clients.at(-1);
  await tick();
  ok(restored !== rpc);
  await reply(restored, { protocol: 1, engine: { state: 'running' } });
  ok(await redial);
  eq(restored.sent.map(m => m.method), ['core.hello'], 'recovery does not reload or start');
  eq(publications, ['/home'], 'recovery must not publish another session');
  restored.failAll(new Error('drop'));
  core.token = 'replacement';
  eq(await core.reconnectOwner(), false, 'mismatched identity cannot redial');
});
await sessionCheck('whole and compose apply inherit the official three-minute timeout', async core => {
  const calls = [];
  core.rpc.call = async (method, params, timeout) => {
    calls.push([method, Object.keys(params.source)[0], timeout]);
    return {};
  };
  await core.applyConfig('/home/profile.yaml', {});
  await core.applyCompose({ profileId: 9 }, {});
  eq(calls, [['config.apply', 'whole', 180000], ['config.apply', 'compose', 180000]]);
});
await sessionCheck('apply hooks affect compose and leave preview unchanged', async core => {
  const { ready, rpc } = await connect(core);
  ok(await ready);
  const recipe = { profileId: 9 };
  const applying = core.applyCompose(recipe, { select: 'a' });
  eq(rpc.sent.at(-1).params.source.compose, {
    compose: { profileId: 9, applied: true }, selection: { select: 'a' },
    options: { testOption: true }, tailscaleInbound: { enabled: true }
  });
  await reply(rpc, {});
  await applying;
  const preview = core.previewProfile(recipe);
  eq(rpc.sent.at(-1).params, { compose: { profileId: 9 } });
  await reply(rpc, {});
  await preview;
});
await sessionCheck('failed resync retries and delivers a single gap marker', async core => {
  const seen = [];
  core.onEvents(e => seen.push(e.type));
  const { ready, rpc } = await connect(core);
  ok(await ready);
  const open = core.watchEvents();
  await reply(rpc, { sub: 1 });
  ok(await open);
  await event(rpc, 1, [], true);
  await sleep(M.WATCH_RESYNC_DELAY_MS + 10);
  const failed = rpc.sent.at(-1);
  eq(failed.method, 'events.watch');
  await receive(rpc, { id: failed.id, error: { code: -1, message: 'temporary' } });
  eq(seen, []);
  await sleep(2 * M.WATCH_RESYNC_DELAY_MS + 10);
  eq(rpc.sent.at(-1).id, failed.id + 1);
  await reply(rpc, { sub: 2 });
  await event(rpc, 2, [{ type: 'delay' }]);
  eq(seen, ['eventsResynced', 'delay']);
});
await sessionCheck('refresh keeps explicit log filter across reconnect', async core => {
  const { ready, rpc } = await connect(core);
  ok(await ready);
  const open = core.watchLogs('debug', true);
  await reply(rpc, { sub: 1 });
  ok(await open);
  core.closeExternal();
  const next = await connect(core);
  eq(next.rpc.sent.at(-1).params, { level: 'debug', ignoreLogLevel: true, credit: 0 });
  await reply(next.rpc, { sub: 2 });
  ok(await next.ready);
  const count = next.rpc.sent.length;
  const ensure = core.watchLogs();
  eq(next.rpc.sent.length, count);
  ok(await ensure);
  core.unwatch('logs');
  const restore = core.watchLogs();
  eq(next.rpc.sent.at(-1).params, { credit: 0 });
  await reply(next.rpc, { sub: 3 });
  ok(await restore);
});
await sessionCheck('log and DNS loss are visible without dropping data or stalling credit', async core => {
  const logs = [], dns = [];
  core.onLog(e => logs.push(e.text));
  core.onDns(e => dns.push(e.domain));
  const { ready, rpc } = await connect(core);
  ok(await ready);
  for (const sub of [1, 2]) {
    const open = sub === 1 ? core.watchLogs() : core.watchDns();
    await reply(rpc, { sub });
    ok(await open);
    await receive(rpc, { method: '$/event', params: { sub, dropped: 3, data: [] } });
    await event(rpc, sub, [sub === 1 ? { text: 'survivor' } : { domain: 'example.org' }]);
    eq(rpc.sent.at(-1).params, { sub, n: 2 });
  }
  eq(logs, ['log.watch dropped 3 records', 'survivor', 'dns.watch dropped 3 records']);
  eq(dns, ['example.org']);
});
await sessionCheck('delay.run replaces prior run and stops at done without replay', async core => {
  const seen = [];
  core.onDelayRun(e => seen.push(e.type));
  const { ready, rpc } = await connect(core);
  ok(await ready);
  const first = core.watchDelayRun(['a']);
  await reply(rpc, { sub: 1 });
  ok(await first);
  const second = core.watchDelayRun(['b']);
  eq(rpc.sent.at(-1).params.proxies, ['b']);
  await reply(rpc, { sub: 2 });
  ok(await second);
  await event(rpc, 1, [{ type: 'done' }]);
  await event(rpc, 2, [{ type: 'result', name: 'b', value: 12 }, { type: 'done' }, { type: 'result' }]);
  eq(seen, ['result', 'done']);
  core.closeExternal();
  const next = await connect(core);
  eq(next.rpc.sent.length, 1);
  ok(await next.ready);
});

try {
  eq(utilStats.encoders, 1, 'TextEncoder is created once and reused');
  eq(utilStats.decoders, 1, 'TextDecoder is created once and reused');
} catch (err) {
  failures.push('util codec reuse :: ' + (err && err.message ? err.message : String(err)));
}
try {
  rmSync(tempDir, { recursive: true, force: true });
} catch (err) {
  // temp cleanup is best effort
}

console.log('protocol_check: ' + passed + ' checks passed, ' + failures.length + ' failed');
for (const f of failures) {
  console.log('FAIL ' + f);
}
if (failures.length > 0) {
  process.exit(1);
}
