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
  profile.slice(profile.indexOf('class RecipeOptions'), profile.indexOf('function warningCount')),
  core.slice(core.indexOf('class Params {'), core.indexOf('const PROTOCOL_MIN')),
  core.match(/^const CONFIG_APPLY_TIMEOUT_MS\b[^;]+;/m)?.[0] ?? '',
  'class Core { ' + core.slice(start, core.indexOf('\n  }', start) + 4) + ' }',
  'return { Core, MeshApi, MitmApi, MitmStore, installIntegrationHooks, applyProfileWithRecipe, buildRecipeForProfile, RecipeHooks, RecipeOptions };'
].join('\n');
const item = { id: 'r', path: '/remote', type: 'url' };
let selected = item;
const state = {
  selected: () => selected, ensureDecrypted: async () => '',
  currentSelection: () => ({ group: 'node' }), recipeOptionsFor: () => opts
};
const calls = [];
const recipes = [];
async function localProfile({compose}) {
  recipes.push(compose);
  return {path: '/home/effective.yaml', sha256: 'abcd'};
}
const mock = {
  asRecord: value => value, asObjectArray: () => [], errorText: err => err.message, errorKind: () => '',
  ProfilesState: { ensure: () => state },
  AppStore: { get: () => ({ filesDir: '/home' }) },
  SettingsStore: { get: () => ({ init() {} }) },
  OverrideState: { get: () => ({ getOverridePatch: id => id === 'r' ?
    { entries: [{ op: 'replace', path: '/dns/enable', value: true }] } : null }) },
  OVERRIDE_DEFAULT_PROFILE: 'default',
  TailscaleSettings: { load: () => mesh },
  ConcordCore: { get: () => ({ request: async (...args) => calls.push(args) }) }
};
const dialers = new Map();
const mesh = { enable: true, toCoreParams: id => ({ enable: true, 'auth-key': 'secret',
  ...(dialers.has(id) ? { 'dialer-proxy': dialers.get(id) } : {}) }),
  toInboundParams: () => ({ tcp: [80], udp: [53] }) };
const { Core, MeshApi, MitmApi, MitmStore, installIntegrationHooks, applyProfileWithRecipe, buildRecipeForProfile, RecipeHooks, RecipeOptions } =
  Function(...Object.keys(mock), 'return ' + stripTypeScriptTypes('(function(){' + code + '})()'))(...Object.values(mock));
const opts = Object.assign(new RecipeOptions(), { scriptPath: '/script', providersPath: '/providers',
  addedRules: ['DOMAIN,example.com,DIRECT'], hostEffects: false });
const prefs = { enable: true, capture: true, hostname: ['a'], modules: [] };
MitmStore.loadPrefs = () => prefs;
Core.prototype.localProfile = localProfile;
const host = new Core();
host.rpc = {call: mock.ConcordCore.get().request};
host.request = host.rpc.call;
mock.ConcordCore.get = () => host;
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
  assert.deepEqual(Object.keys(params.source), ['whole']);
  const setup = params.source.whole;
  assert.equal(setup.path, '/home/effective.yaml');
  assert.equal(setup.sha256, 'abcd');
  assert.deepEqual(setup.selection, { group: 'node' });
  assert.deepEqual(setup.tailscaleInbound, inbound);
  assert.deepEqual(setup.options, { mitmCapture: capture });
  return recipes.shift();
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
// A switch applies before selection is committed. Even identical source paths
// must resolve the target profile's dialer, without serializing the id.
dialers.set('r', 'group');
dialers.set('s', 'node');
const client = new Core();
client.rpc = { call: async (...args) => { calls.push(args); return {}; } };
const request = mock.ConcordCore.get().request;
mock.ConcordCore.get = () => client;
const switchGate = Promise.withResolvers();
const rpc = client.rpc.call;
client.rpc.call = async (...args) => { await switchGate.promise; return rpc(...args); };
const switching = applyProfileWithRecipe({ ...item, id: 's' }, opts, state.currentSelection());
await assert.rejects(MeshApi.applyTailscaleInbound([], []), /changed/);
switchGate.resolve();
assert.equal((await switching).ok, true);
const switched = take(mesh.toInboundParams(), true);
const dialer = recipe => recipe.patch.find(p => p.path === '/mesh').value.tailscale['dialer-proxy'];
assert.equal(dialer(switched), 'node');
assert.deepEqual(Object.keys(switched), Object.keys(preview));
mock.ConcordCore.get = () => host;
await MeshApi.applyTailscaleInbound([], []);
assert.equal(dialer(take({ tcp: [], udp: [] }, true)), 'group');
await MitmApi.applyPrefs(prefs);
assert.equal(dialer(take(mesh.toInboundParams(), true)), 'group');
assert.deepEqual(preview.patch, base);
console.log('PASS profile-scoped Tailscale dialer on switch, Mesh and MITM');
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
