#!/usr/bin/env node
/**
 * WS5 Requests check: unit-tests the PURE helpers of
 * entry/src/main/ets/services/models/RequestsModels.ets in Node (type stripping):
 * connection run-log snapshot/delta folding, status/query/facet filters, sort,
 * facets, totals, related connections, DNS query-result parser + rcode/type
 * names, MITM (mitm.query / mitm.exchange / mitm.body / mitm.exchanges)
 * parsers, and level/status helpers.
 *
 * RequestsModels.ets and CoreModels.ets are copied to a temp dir as .ts; the
 * interface-only names are dropped from the import (Node erases types only,
 * not interface imports). Run: node tools/ws5_requests_check.mjs
 */
import { copyFileSync, mkdtempSync, readFileSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const modelsDir = join(here, '..', 'entry', 'src', 'main', 'ets', 'services', 'models');
const tempDir = mkdtempSync(join(tmpdir(), 'ws5-requests-check-'));
copyFileSync(join(modelsDir, 'CoreModels.ets'), join(tempDir, 'CoreModels.ts'));
let src = readFileSync(join(modelsDir, 'RequestsModels.ets'), 'utf8');
src = src.replace(/import \{[^}]*\} from '\.\/CoreModels';/, "import { asObjectArray, asRecord, recBool, recNum, recOptNum, recOptStr, recStr } from './CoreModels.ts';");
if (!src.includes('./CoreModels.ts')) {
  console.error('FAIL: cannot rewrite the CoreModels import of RequestsModels.ets');
  process.exit(2);
}
writeFileSync(join(tempDir, 'RequestsModels.ts'), src);

const C = await import(pathToFileURL(join(tempDir, 'CoreModels.ts')).href);
const R = await import(pathToFileURL(join(tempDir, 'RequestsModels.ts')).href);
let n = 0, bad = 0;
function ok(cond, name) { n++; if (!cond) { bad++; console.log('FAIL', name); } else console.log('ok  ', name); }

// --- connection snapshot → records → delta
const snap = C.parseConnectionSnapshot({ connections: [
  { id: 7, start: 2000, network: 'tcp', sourceIp: '172.19.0.2', sourcePort: 5555, destinationIp: '1.2.3.4', destinationPort: 443,
    host: 'example.com', inboundType: 'tun', mitm: true, chains: ['Proxy', 'HK-01'], rule: 'DomainSuffix', rulePayload: 'example.com', upload: 10, download: 20,
    process: 'com.example.app', processPath: '/data/app', ruleIndex: 3,
    timing: { accepted: 100, dnsStart: 105, dnsEnd: 121, dialStart: 125, connected: 180, tls: 210, dialEnd: 211 } },
  { id: 8, start: 1500, network: 'udp', sourceIp: '172.19.0.2', sourcePort: 5555, destinationIp: '9.9.9.9', destinationPort: 53,
    inboundType: 'tun', mitm: false, chains: ['Direct'], rule: 'Match', rulePayload: '', upload: 1, download: 2 }
]});
let recs = R.applyConnSnapshot([], snap);
ok(recs.length === 2 && recs[0].info.id === '7' && recs[0].status === 'active', 'snapshot newest-first active');
ok(R.connHost(recs[0].info) === 'example.com' && R.connHost(recs[1].info) === '9.9.9.9', 'connHost');
ok(recs[0].info.process === 'com.example.app' && recs[0].info.timing.dnsEnd === 121, 'connection fields parsed');

const delta = C.parseConnectionDelta({
  opened: [{ id: 9, start: 2500, network: 'tcp', sourceIp: '172.19.0.2', sourcePort: 6000, destinationIp: '5.6.7.8', destinationPort: 80, host: 'api.test', inboundType: 'tun', mitm: false, chains: ['Proxy'], rule: 'DomainKeyword', rulePayload: 'test', upload: 0, download: 0 }],
  closed: [7, 8],
  counters: [{ id: 9, upload: 100, download: 200 }, { id: 7, upload: 50, download: 60 }],
  ended: [{ id: 7, reason: 'failed', endedAt: 3000, message: 'dial failed' }, { id: 8, reason: 'finished', endedAt: 3000, message: '' }]
});
recs = R.applyConnDelta(recs, delta);
ok(recs.length === 3 && recs[0].info.id === '9' && recs[0].status === 'active' && recs[0].info.upload === 100, 'delta opened+counters');
const r7 = recs.find(r => r.info.id === '7');
ok(r7.status === 'closed' && r7.endReason === 'failed' && r7.closedAt === 3000 && R.connIsFailed(r7) && r7.info.download === 60, 'delta closed/ended kept in run log');
const r8 = recs.find(r => r.info.id === '8');
ok(r8.status === 'closed' && !R.connIsFailed(r8), 'finished not failed');

// --- filter / sort / facets
let f = R.emptyConnFilter();
ok(R.filterConnRecords(recs, f).map(r => r.info.id).join(',') === '9,7,8', 'sort time_desc (9 newest, then 7, 8)');
f.status = 'active'; ok(R.filterConnRecords(recs, f).map(r => r.info.id).join(',') === '9', 'status active');
f = R.emptyConnFilter(); f.status = 'failed'; ok(R.filterConnRecords(recs, f).map(r => r.info.id).join(',') === '7', 'status failed');
f = R.emptyConnFilter(); f.status = 'closed'; ok(R.filterConnRecords(recs, f).map(r => r.info.id).join(',') === '7,8', 'status closed');
f = R.emptyConnFilter(); f.query = 'API.TEST'; ok(R.filterConnRecords(recs, f).map(r => r.info.id).join(',') === '9', 'query case-insensitive host');
f = R.emptyConnFilter(); f.query = 'hk-01'; ok(R.filterConnRecords(recs, f).map(r => r.info.id).join(',') === '7', 'query chain');
f = R.emptyConnFilter(); f.process = 'com.example.app'; ok(R.filterConnRecords(recs, f).map(r => r.info.id).join(',') === '7', 'facet process');
f = R.emptyConnFilter(); f.rule = 'DomainKeyword'; ok(R.filterConnRecords(recs, f).map(r => r.info.id).join(',') === '9', 'facet rule');
f = R.emptyConnFilter(); f.chain = 'Direct'; ok(R.filterConnRecords(recs, f).map(r => r.info.id).join(',') === '8', 'facet chain (last)');
f = R.emptyConnFilter(); f.sort = 'download_desc'; ok(R.filterConnRecords(recs, f).map(r => r.info.id).join(',') === '9,7,8', 'sort download_desc');
f = R.emptyConnFilter(); f.sort = 'upload_desc'; ok(R.filterConnRecords(recs, f).map(r => r.info.id).join(',') === '9,7,8', 'sort upload_desc');
f = R.emptyConnFilter(); f.sort = 'time_asc'; ok(R.filterConnRecords(recs, f).map(r => r.info.id).join(',') === '8,7,9', 'sort time_asc');
f = R.emptyConnFilter(); f.sort = 'host_asc'; ok(R.filterConnRecords(recs, f).map(r => r.info.id).join(',') === '8,9,7', 'sort host_asc (9.9.9.9 < api.test < example.com)');
const fa = R.buildConnFacets(recs);
ok(fa.hosts.join('|') === '9.9.9.9|api.test|example.com', 'facets hosts sorted: ' + fa.hosts.join('|'));
ok(fa.processes.join('|') === 'com.example.app', 'facets processes');
ok(fa.rules.join('|') === 'DomainKeyword|DomainSuffix|Match', 'facets rules');
ok(fa.chains.join('|') === 'Direct|HK-01|Proxy', 'facets chains');
const tot = R.connTotals(recs);
ok(tot.active === 1 && tot.failed === 1 && tot.upload === 100 && tot.download === 200, 'connTotals');
ok(R.connEndReasonKey('failed') === 'connectionsFailed' && R.connEndReasonKey('local') === 'connectionEndLocal' && R.connEndReasonKey('x') === '', 'connEndReasonKey');
// --- condition rows (FlClash connection_query.dart: same-field OR, other fields AND, negated drops)
const condIds = (conds) => { const f = R.emptyConnFilter(); f.conditions = conds; return R.filterConnRecords(recs, f).map(r => r.info.id).join(','); };
ok(condIds([{ field: 'host', op: 'contains', value: 'EXAMPLE' }]) === '7', 'condition host contains (case-insensitive)');
ok(condIds([{ field: 'host', op: 'equals', value: 'API.TEST' }]) === '9', 'condition host equals');
ok(condIds([{ field: 'host', op: 'contains', value: 'api' }, { field: 'host', op: 'equals', value: 'example.com' }]) === '9,7', 'conditions same field widen (OR)');
ok(condIds([{ field: 'app', op: 'contains', value: 'example' }, { field: 'host', op: 'contains', value: 'api' }]) === '', 'conditions different fields narrow (AND)');
ok(condIds([{ field: 'net', op: 'equals', value: 'tcp' }, { field: 'rule', op: 'contains', value: 'domain' }]) === '9,7', 'conditions net AND rule');
ok(condIds([{ field: 'host', op: 'not_contains', value: 'example' }]) === '9,8', 'condition not_contains excludes');
ok(condIds([{ field: 'host', op: 'not_equals', value: 'example.com' }]) === '9,8', 'condition not_equals excludes');
ok(condIds([{ field: 'exit', op: 'equals', value: 'hk-01' }]) === '7' && condIds([{ field: 'ip', op: 'contains', value: '9.9.9.9' }]) === '8', 'condition exit (chains) + ip fields');
ok(condIds([{ field: 'state', op: 'equals', value: 'failed' }]) === '7' && condIds([{ field: 'state', op: 'equals', value: 'active' }]) === '9', 'condition state field');
ok(condIds([{ field: 'host', op: 'regex', value: '^api\\.' }]) === '9', 'condition regex');
ok(condIds([{ field: 'host', op: 'regex', value: '(' }]) === '', 'condition bad regex matches nothing');
ok(condIds([{ field: 'host', op: 'contains', value: '   ' }]) === '9,7,8', 'empty condition value ignored');
let cf = R.emptyConnFilter(); cf.conditions = [{ field: 'host', op: 'contains', value: 'example' }];
ok(R.connFilterActive(cf) === true, 'connFilterActive counts conditions');
cf.process = 'com.example.app'; cf.conditions.push({ field: 'rule', op: 'contains', value: 'domain' });
ok(R.filterConnRecords(recs, cf).map(r => r.info.id).join(',') === '7', 'conditions combine with facet filters');
// --- saved presets round-trip
const pj = R.serializeConnPresets([{ name: 'api only', filter: cf }]);
const pp = R.parseConnPresets(pj);
ok(pp.length === 1 && pp[0].name === 'api only' && pp[0].filter.conditions.length === 2 && pp[0].filter.conditions[1].value === 'domain' && pp[0].filter.process === 'com.example.app', 'preset serialize→parse round-trip');
const pbad = R.parseConnPresets('[{"name":"x","conditions":[{"field":"host","op":"contains","value":"a"},{"field":"bogus","op":"contains","value":"b"},{"field":"host","op":"wat","value":"c"}]},{"name":""},42]');
ok(pbad.length === 1 && pbad[0].filter.conditions.length === 1, 'preset parse drops unknown field/op and nameless rows');
ok(R.parseConnPresets('not json').length === 0 && R.parseConnPresets('').length === 0, 'preset parse tolerates garbage/empty');
ok(R.relatedConnections(recs, '7').length === 0, 'related: none share host/process/rulePayload');
const rel = R.relatedConnections(recs, '9');
ok(rel.length === 0, 'related 9 none');
// snapshot again after resync: active 9 missing → closed
const snap2 = C.parseConnectionSnapshot({ connections: [] });
const recs2 = R.applyConnSnapshot(recs, snap2);
ok(recs2.length === 3 && recs2.every(r => r.status === 'closed'), 'resync snapshot closes missing actives, keeps history');

// --- DNS
const dq = R.parseDnsQueryResult({ rcode: 0, questions: [{ name: 'example.com', qtype: 1, qclass: 1 }], truncated: false, recursionDesired: true, recursionAvailable: true, authenticData: false, checkingDisabled: false,
  answers: [{ name: 'example.com', rtype: 1, ttl: 60, data: '93.184.216.34' }], authorities: [], additionals: [] });
ok(dq !== null && dq.rcode === 0 && dq.answers.length === 1 && R.dnsTypeName(dq.answers[0].rtype) === 'A' && R.dnsRcodeName(3) === 'NXDOMAIN', 'parseDnsQueryResult + type/rcode names');
const de = C.parseDnsEntry({ id: 1, domain: 'x.test', type: 'AAAA', initiator: 'app', upstream: 'https://dns', cached: false, answers: [], rcode: 'NXDOMAIN', error: '', delay: 12, time: 1700000000000 });
ok(R.dnsEntryFailed(de) && de.type === 'AAAA', 'dnsEntryFailed rcode');
const de2 = C.parseDnsEntry({ id: 2, domain: 'y.test', type: 'A', initiator: 'app', upstream: 'system', cached: true, answers: ['1.1.1.1'], rcode: 'NOERROR', error: '', delay: 0, time: 1 });
ok(!R.dnsEntryFailed(de2) && R.dnsQtypeNumber('aaaa') === 28 && R.dnsQtypeNumber('A') === 1, 'dnsEntryFailed clean + qtype');

// --- MITM parsers
const qa = R.parseMitmQueryAnswer({ capturing: true, since: '2026-12-28T00:00:00Z', version: 42, oldest: 1, held: 10, matched: 3, next: 17,
  exchanges: [{ id: 30, start: '2026-12-28T00:00:01Z', pending: false, duration: 120, method: 'GET', url: 'https://api.test/v1?a=1', status: 200, 'request-size': 10, 'response-size': 1000, error: '', host: 'api.test', path: '/v1?a=1', 'content-type': 'application/json', 'status-class': '2xx', kind: 'json', rewritten: true, 'action-kinds': ['url-rewrite'], answer: 'map-local', 'connection-id': 9, app: { process: 'com.example.app', 'process-path': '/data/app', uid: 101 } }],
  unmatched: [3], facets: { status: { '2xx': 2, '4xx': 1 }, method: { GET: 3 }, kind: { json: 3 }, app: { 'com.example.app': 3 } }, 'median-duration': 95 });
ok(qa !== null && qa.next === 17 && qa.matched === 3 && qa.version === 42 && qa.facets.status['2xx'] === 2 && qa.medianDuration === 95, 'parseMitmQueryAnswer header');
ok(qa.exchanges[0].id === 30 && qa.exchanges[0].method === 'GET' && qa.exchanges[0].responseSize === 1000 && qa.exchanges[0].statusClass === '2xx' && qa.exchanges[0].answer === 'map-local' && qa.exchanges[0].connectionId === 9 && qa.exchanges[0].app.process === 'com.example.app' && qa.exchanges[0].actionKinds[0] === 'url-rewrite' && qa.exchanges[0].rewritten, 'parseMitmExchangeSummary');
const xd = R.parseMitmExchangeDetail({ result: { id: 30, start: 's', pending: false, duration: 5, method: 'POST', url: 'https://a/b', status: 201, 'request-size': 1, 'response-size': 2, error: '', host: 'a', path: '/b', 'content-type': 'json', 'status-class': '2xx', kind: 'json', rewritten: false, 'action-kinds': [], answer: null, 'connection-id': 9, app: null, connection: 'c1', 'original-url': 'https://a/b', proto: 'h2', reason: 'Created', ttfb: 12, 'request-header': { 'host': ['a'], 'x-test': ['1', '2'] }, 'response-header': null, actions: [{ kind: 'body', phase: 'response', detail: 'd', module: 'm' }], route: { rule: 'DomainSuffix', 'rule-payload': 'a', chains: ['P'] } } });
ok(xd !== null && xd.summary.id === 30 && xd.requestHeader.length === 2 && xd.requestHeader[1].value === '1, 2' && xd.responseHeader.length === 0 && xd.actions.length === 1 && xd.actions[0].module === 'm' && xd.route.rule === 'DomainSuffix' && xd.route.chains[0] === 'P' && xd.ttfb === 12, 'parseMitmExchangeDetail headers/actions/route');
ok(R.parseMitmExchangeDetail({ result: null }) === null, 'mitm.exchange missing → null');
const mb = R.parseMitmBody({ result: { data: 'aGVsbG8=', truncated: true, encoding: '' } });
ok(mb !== null && mb.data === 'aGVsbG8=' && mb.truncated, 'parseMitmBody');
const ml = R.parseMitmExchangesList({ result: { capturing: true, since: 'x', exchanges: [{ id: 1, start: 's', pending: false, duration: 1, method: 'GET', url: 'u', status: 200, 'request-size': 0, 'response-size': 0, error: '', host: 'h', path: '/', 'content-type': '', 'status-class': '2xx', kind: 'other', rewritten: false, 'action-kinds': [], answer: null }], closed: true } });
ok(ml.capturing && ml.closed && ml.since === 'x' && ml.exchanges.length === 1 && ml.exchanges[0].id === 1, 'parseMitmExchangesList');
ok(R.isSuccessStatus('2xx', 200) && !R.isSuccessStatus('4xx', 404) && R.isSuccessStatus('', 302) && !R.isSuccessStatus('', 500), 'isSuccessStatus');
ok(R.mitmFilterEmpty(R.emptyMitmFilter()) && !R.mitmFilterEmpty({ ...R.emptyMitmFilter(), text: 'x' }), 'mitmFilterEmpty');
console.log(`ws5 requests_check: ${n - bad}/${n} passed, ${bad} failed`);
try { rmSync(tempDir, { recursive: true, force: true }); } catch (err) {}
process.exit(bad === 0 ? 0 : 1);
