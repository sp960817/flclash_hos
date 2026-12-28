#!/usr/bin/env node
/**
 * WS4 proxy model check: unit-tests the pure parsers/helpers of
 * entry/src/main/ets/services/models/ProxyModels.ets against concord pin
 * 75f4014's `schema/api.json` shapes ($defs ProviderList / ProviderInfo /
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

let M;
try {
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

if (failures.length > 0) {
  console.error('FAILED ' + failures.length + ' check(s):');
  for (const f of failures) {
    console.error('  - ' + f);
  }
  process.exit(1);
}
console.log('proxy_check: ' + passed + ' checks passed');
