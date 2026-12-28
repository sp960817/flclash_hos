// node tools/recipe_check.mjs — execute the actual ArkTS builders with a mock RPC transport.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const read = name => readFileSync(new URL('../entry/src/main/ets/services/' + name + '.ets', import.meta.url), 'utf8');
const body = name => read(name).replace(/^import [^;]+;/gm, '').replace(/^export /gm, '');
const profile = body('ProfileApi');
const core = body('ConcordCore');
const start = core.indexOf('async applyCompose(');
const code = [
  body('Recipe'), body('IntegrationHooks'), body('ActiveRecipe'), body('MeshApi'), body('MitmApi'),
  profile.slice(profile.indexOf('class RecipeOptions'), profile.indexOf('async function applyProfileWithRecipe')),
  core.slice(core.indexOf('class Params {'), core.indexOf('const PROTOCOL_MIN')),
  core.match(/^const CONFIG_APPLY_TIMEOUT_MS\b[^;]+;/m)?.[0] ?? '',
  'class Core { ' + core.slice(start, core.indexOf('\n  }', start) + 4) + ' }',
  'return { Core, MeshApi, MitmApi, MitmStore, installIntegrationHooks, buildRecipeForProfile, RecipeHooks, RecipeOptions };'
].join('\n');
const item = { id: 'r', path: '/remote', type: 'url' };
let selected = item;
const state = {
  selected: () => selected, ensureDecrypted: async () => '',
  currentSelection: () => ({ group: 'node' }), recipeOptionsFor: () => opts
};
const calls = [];
const mock = {
  ProfilesState: { ensure: () => state },
  AppStore: { get: () => ({ filesDir: '/home' }) },
  SettingsStore: { get: () => ({ init() {} }) },
  OverrideState: { get: () => ({ getOverridePatch: id => id === 'r' ?
    { entries: [{ op: 'replace', path: '/dns/enable', value: true }] } : null }) },
  OVERRIDE_DEFAULT_PROFILE: 'default',
  TailscaleSettings: { load: () => mesh },
  ConcordCore: { get: () => ({ request: async (...args) => calls.push(args) }) }
};
const mesh = { enable: true, toCoreParams: () => ({ enable: true, 'auth-key': 'secret' }),
  toInboundParams: () => ({ tcp: [80], udp: [53] }) };
const { Core, MeshApi, MitmApi, MitmStore, installIntegrationHooks, buildRecipeForProfile, RecipeHooks, RecipeOptions } =
  Function(...Object.keys(mock), 'return ' + stripTypeScriptTypes('(function(){' + code + '})()'))(...Object.values(mock));
const opts = Object.assign(new RecipeOptions(), { scriptPath: '/script', providersPath: '/providers',
  addedRules: ['DOMAIN,example.com,DIRECT'], hostEffects: false });
const prefs = { enable: true, capture: true, hostname: ['a'], modules: [] };
MitmStore.loadPrefs = () => prefs;
installIntegrationHooks();
const preview = buildRecipeForProfile(item, opts).toJson();
const base = [{ op: 'replace', path: '/dns/enable', value: true },
  { op: 'prepend', path: '/rules', value: opts.addedRules }];
function check(recipe, enabled, hostname) {
  assert.deepEqual(recipe.source, { path: '/remote', inbounds: false, system: false });
  assert.equal(recipe.script, '/script');
  assert.equal(recipe.providers, '/providers');
  assert.equal(recipe['host-effects'], false);
  assert.deepEqual(recipe.patch.slice(0, 2), base);
  assert.equal(recipe.patch.length, 4);
  const mitm = recipe.patch.find(p => p.path === '/mitm');
  assert.equal(mitm.op, 'replace');
  assert.deepEqual(mitm.value.hostname, hostname);
  assert.deepEqual(recipe.patch.find(p => p.path === '/mesh'), enabled ?
    { op: 'replace', path: '/mesh', value: { tailscale: mesh.toCoreParams() } } : { op: 'delete', path: '/mesh' });
}
function take(inbound, capture) {
  const [method, params, timeout] = calls.shift();
  assert.equal(method, 'config.apply');
  assert.equal(timeout, 180000);
  assert.deepEqual(Object.keys(params.source), ['compose']);
  const setup = params.source.compose;
  assert.deepEqual(setup.selection, { group: 'node' });
  assert.deepEqual(setup.tailscaleInbound, inbound);
  assert.deepEqual(setup.options, { mitmCapture: capture });
  return setup.compose;
}
check(RecipeHooks.forApply(preview), true, ['a']);
// Run the ordinary apply path once the companion ConcordCore hook wiring is present.
if (process.argv.includes('--integrated') || core.includes('RecipeHooks.forApply')) {
  const client = new Core();
  client.rpc = { call: mock.ConcordCore.get().request };
  await client.applyCompose(preview, state.currentSelection());
  check(take(mesh.toInboundParams(), true), true, ['a']);
  console.log('PASS ordinary ConcordCore.applyCompose');
}
assert.deepEqual(preview.patch, base);
assert.equal(await MeshApi.applyTailscaleInbound([123], []), true);
check(take({ tcp: [123], udp: [] }, true), true, ['a']);
await MitmApi.applyPrefs({ ...prefs, capture: false, hostname: ['b'] });
check(take(mesh.toInboundParams(), false), true, ['b']);
mesh.enable = false;
check(RecipeHooks.forApply(preview), false, ['a']);
selected = null;
assert.equal(await MeshApi.applyTailscaleInbound([], []), false);
await assert.rejects(MitmApi.applyPrefs(prefs), /no profile/);
selected = item;
state.ensureDecrypted = async () => 'bad decrypt';
await assert.rejects(MitmApi.applyPrefs(prefs), /bad decrypt/);
state.ensureDecrypted = async () => { selected = null; return ''; };
await assert.rejects(MeshApi.applyTailscaleInbound([], []), /changed/);
assert.equal(calls.length, 0);
console.log('PASS recipe hooks, preview isolation, Mesh and MITM compose, missing profile, decrypt and selection guards');
