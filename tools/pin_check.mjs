// Run after scripts/build-concord-ohos.sh has fetched Concord.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, readdirSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';
const root = fileURLToPath(new URL('../', import.meta.url));
const read = path => readFileSync(join(root, path), 'utf8');
const pin = read('core/concord.pin').trim();
assert.equal(execFileSync('git', ['-C', join(root, 'core/concord'), 'rev-parse', 'HEAD'],
  {encoding: 'utf8'}).trim(), pin);
const api = JSON.parse(read('core/concord/schema/api.json'));
const methods = new Set(api.methods.map(m => m.name));
const used = new Set();
const dir = 'entry/src/main/ets';
for (const file of readdirSync(join(root, dir), {recursive:true})) {
  if (!file.endsWith('.ets')) continue;
  const source = read(join(dir, file));
  for (const match of source.matchAll(/\.(?:call|request|subscribe)\(\s*(?:'\w+',\s*)?'([a-zA-Z]+\.[a-zA-Z]+)'/g)) {
    assert.ok(methods.has(match[1]), file + ' uses removed RPC ' + match[1]);
    used.add(match[1]);
  }
  assert.ok(!/set\('compose',\s*(setup|compose)\)/.test(source), file + ' uses old apply envelope');
}
assert.ok(used.has('rule.match') && used.has('config.apply') && used.has('delay.test'));
const version = JSON.parse(read('AppScope/app.json5')).app.versionName;
for (const path of ['oh-package.json5', 'entry/oh-package.json5', 'entry/src/main/cpp/types/libconcordbridge/oh-package.json5']) {
  assert.ok(read(path).includes('"' + version + '"'), path);
}
console.log('PASS', pin, used.size, 'RPC names checked against', methods.size, 'methods, app', version);
