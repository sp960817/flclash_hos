// Run with Node 24+. Exercise the ArkTS logic without a HarmonyOS build.
import assert from 'node:assert/strict';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const source = path => readFileSync(new URL('../entry/src/main/ets/' + path + '.ets', import.meta.url), 'utf8');
const helper = source('services/ProviderDirectory').replace(/^import .*;/, '').replace('export function', 'function');
const directory = new Function('fs', stripTypeScriptTypes(helper) + '\nreturn providerDirectory;')({
  accessSync: existsSync,
  mkdirSync: (path, recursive) => mkdirSync(path, { recursive })
});
const root = mkdtempSync(join(tmpdir(), 'providers-'));
try {
  assert.equal(directory('', 'a'), '');
  assert.equal(directory(root, ''), '');
  const a = directory(root, 'a');
  const b = directory(root, 'b');
  assert.equal(a, join(root, 'profiles/providers/a'));
  assert.notEqual(a, b);
  for (const kind of ['proxies', 'rules']) {
    assert.ok(statSync(join(a, kind)).isDirectory());
    assert.ok(statSync(join(b, kind)).isDirectory());
    writeFileSync(join(a, kind, 'same-hash'), 'cached');
    assert.ok(!existsSync(join(b, kind, 'same-hash')));
    assert.equal(readFileSync(join(directory(root, 'a'), kind, 'same-hash'), 'utf8'), 'cached');
  }
  assert.equal(directory(root, '../b'), join(root, 'profiles/providers/%2E%2E%2Fb'));
  assert.notEqual(directory(root, '../b'), directory(root, '%2E%2E%2Fb'));
} finally {
  rmSync(root, { recursive: true, force: true });
}

const extend = source('components/profiles/ProfileExtendPage');
assert.doesNotMatch(extend, /pickProviders|setProvidersPath|meta\.providersPath|YAML\|/);
assert.match(extend, /this\.providersPath = options\.providersPath/);
const resources = source('components/profiles/ProfileResourcesPage');
const method = resources.match(/  private async applyAddedRules[\s\S]*?\n  }/)[0];
const Page = new Function('errorText', stripTypeScriptTypes('class Page {\n' + method + '\n}') + '\nreturn Page;')(err => err.message);
const page = new Page();
page.ruleSaveVersion = 2;
page.ruleApplyError = '';
page.state = { lastError: () => 'bad script', reapplyIfSelected: async () => false };
await page.applyAddedRules('a', 1);
assert.equal(page.ruleApplyError, '');
await page.applyAddedRules('a', 2);
assert.equal(page.ruleApplyError, 'bad script');
page.state.reapplyIfSelected = async () => { throw new Error('RPC error'); };
await page.applyAddedRules('a', 2);
assert.equal(page.ruleApplyError, 'RPC error');
page.ruleApplyError = '';
page.state.reapplyIfSelected = async () => true;
await page.applyAddedRules('a', 2);
assert.equal(page.ruleApplyError, '');
console.log('PASS provider directory isolation, reuse, picker removal and rule apply feedback');
