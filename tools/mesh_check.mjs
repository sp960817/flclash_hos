// node tools/mesh_check.mjs — real state, settings and active recipe with a controlled core.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const read = name => readFileSync(new URL('../entry/src/main/ets/' + name + '.ets', import.meta.url), 'utf8');
const body = name => read('services/' + name).replace(/^import [^;]+;/gm, '').replace(/^export /gm, '');
const coreSource = body('ConcordCore');
const code = [
  body('models/MeshModels'), body('MeshApi'), body('ActiveRecipe'), body('state/MeshState'),
  coreSource.slice(coreSource.indexOf('class Params {'), coreSource.indexOf('const PROTOCOL_MIN')),
  'return { MeshState, TailscaleSettings, dialerTargets };'
].join('\n');
const values = new Map();
const get = (key, fallback) => values.get(key) ?? fallback;
const set = (key, value) => values.set(key, value);
const prefs = { isReady: () => true, getString: get, getBoolean: get, setString: set, setBoolean: set };
const store = { selectedProfileId: 'a', profiles: [{ id: 'a' }, { id: 'b' }] };
const timers = new Map();
let timerId = 0;
const item = { id: 'a', path: '/test' };
let selected = item;
const profiles = { selected: () => selected, ensureDecrypted: async () => '', recipeOptionsFor: () => ({}),
  currentSelection: () => ({ group: 'node' }) };
const status = (state, login = { state: 'idle' }) => ({ network: 'tailscale', state, login });
let emit;
let watch = async () => true;
let query = async () => status('needsLogin');
let apply = async () => {};
let login = async () => {};
let watches = 0, cancels = 0;
const calls = [];
const core = {
  applyCompose: async (r, selection, inbound) => {
    calls.push({compose: mock.RecipeHooks.forApply(r), selection, tailscaleInbound: inbound});
    return apply();
  },
  onMesh: sink => { emit = sink; }, isConnected: () => true,
  watchMesh: network => { assert.equal(network, 'tailscale'); watches++; return watch(); },
  unwatch: kind => { assert.equal(kind, 'mesh'); cancels++; },
  request: async (method, params) => {
    if (method === 'mesh.status') return query();
    assert.equal(method, 'mesh.login');
    assert.equal(params.by, 'authKey');
    return login();
  }
};
const mock = {
  setTimeout: (fn, ms) => { timers.set(++timerId, { fn, ms }); return timerId; },
  clearTimeout: id => timers.delete(id),
  FeatureState: class {}, AppStore: { get: () => store }, ConcordCore: { get: () => core },
  SettingsStore: { get: () => prefs }, ProfilesState: { ensure: () => profiles },
  Strings: { t: key => key }, K: new Proxy({}, { get: (_, key) => key }),
  profileApplyPending: () => false, buildRecipeForProfile: () => ({ toJson: () => ({}) }), parseMeshStatus: value => value,
  RecipeHooks: { forProfile: (r, id) => ({ id }), applyOptions: () => ({}), forApply: r => {
    const s = TailscaleSettings.load();
    return s.enable ? s.toCoreParams(r.id) : null;
  } }
};
const { MeshState, TailscaleSettings, dialerTargets } = Function(...Object.keys(mock),
  'return ' + stripTypeScriptTypes('(function(){' + code + '})()'))(...Object.values(mock));
const mesh = new MeshState();
mesh.attach({ core, requestRender() {} });
const tick = () => new Promise(resolve => setImmediate(resolve));
const edit = patch => mesh.setSettings(Object.assign(mesh.settings.copy(), patch));
const key = 'tskey-test-PRIVATE';
await edit({ hostname: 'box', authKey: key, inboundTcp: [80], exitNode: 'peer' });
mesh.onCoreConnected();
assert.equal(watches, 0);
assert.equal(calls.length, 0);
assert.equal(await edit({ enable: true }), true);
await tick();
assert.equal(calls[0].compose.hostname, 'box');
assert.equal(calls[0].compose['auth-key'], key);
assert.equal(calls[0].compose['exit-node'], 'peer');
assert.deepEqual(calls[0].tailscaleInbound, { tcp: [80], udp: [] });
assert.equal(mesh.status.state, 'needsLogin');
for (const patch of [{ hostname: 'other' }, { ephemeral: true }, { controlUrl: 'https://test.invalid' },
  { authKey: key + '2' }, { acceptRoutes: true }, { inboundUdp: [53] }]) {
  const n = calls.length;
  await edit(patch);
  await edit(patch);
  assert.equal(calls.length, n + 1);
}
assert.deepEqual(calls.at(-1).tailscaleInbound, { tcp: [80], udp: [53] });
await tick();
const slow = Promise.withResolvers();
query = () => slow.promise;
await mesh.signIn();
const readStatus = mesh.refresh();
await tick();
emit(status('needsLogin', { state: 'fetching' }));
assert.equal(mesh.loginPending, true);
emit(status('needsLogin', { state: 'ready', url: 'https://test.invalid/login' }));
slow.resolve(status('stopped'));
await readStatus;
assert.equal(mesh.status.login.state, 'ready');
assert.equal(mesh.loginPending, false);
watch = async () => false;
query = async () => status('running');
await mesh.refresh();
assert.ok(mesh.watchError);
assert.equal(mesh.status.state, 'running');
emit(status('needsApproval'));
assert.equal(mesh.watchError, '');
const open = Promise.withResolvers();
watch = () => open.promise;
const count = watches;
const reads = [mesh.refresh(), mesh.refresh()];
assert.equal(watches, count + 1);
open.resolve(true);
await Promise.all(reads);

const gate = Promise.withResolvers();
apply = () => gate.promise;
const n = calls.length;
const first = edit({ hostname: 'one' });
await tick();
const second = edit({ hostname: 'two' });
const third = edit({ hostname: 'three' });
await tick();
assert.equal(calls.length, n + 1);
apply = async () => {};
gate.reject(new Error(key));
await Promise.all([first, second, third]);
assert.equal(calls.length, n + 2);
assert.equal(calls.at(-1).compose.hostname, 'three');
assert.equal(mesh.applyError, '');
selected = null;
assert.equal(await edit({ acceptRoutes: false }), false);
assert.equal(mesh.applyError, 'tailnetProxyNoProfile');
selected = item;
apply = async () => { throw new Error(key); };
assert.equal(await mesh.applySettings(), false);
assert.ok(mesh.applyError && !mesh.applyError.includes(key));
apply = async () => {};
assert.equal(await mesh.applySettings(), true);
assert.equal(mesh.applyError, '');
const stale = Promise.withResolvers();
query = () => stale.promise;
const pending = mesh.refresh();
await tick();
const before = cancels;
await edit({ enable: false });
assert.equal(cancels, before + 1);
assert.equal(calls.at(-1).compose, null);
stale.resolve(status('running'));
await pending;
emit(status('running'));
assert.equal(mesh.status, null);
assert.equal(store.meshStatus, null);
query = async () => status('needsLogin');
await edit({ enable: true });
await tick();
login = async () => { throw new Error(key); };
await mesh.signIn();
assert.ok(mesh.lastError && !mesh.lastError.includes(key));
const delayed = Promise.withResolvers();
apply = () => delayed.promise;
const obsolete = edit({ acceptRoutes: true });
await tick();
mesh.onCoreDisconnected();
emit(status('running'));
assert.equal(mesh.status, null);
mesh.onCoreConnected();
await tick();
assert.equal(mesh.status.state, 'needsLogin');
delayed.reject(new Error(key));
assert.equal(await obsolete, false);
assert.equal(mesh.applyError, '');
assert.equal(mesh.inboundBusy, false);
assert.equal(mesh.settings.authKey, key + '2');
emit(status('needsLogin', { state: 'fetching' }));
assert.equal(mesh.loginPending, true);
emit(status('needsLogin', { state: 'failed' }));
assert.equal(mesh.loginPending, false);
assert.equal(timers.size, 0);
query = async () => status('needsLogin', { state: 'failed', error: 'no login link' });
login = async () => {};
await mesh.signIn();
emit(status('needsLogin', { state: 'fetching' }));
const poll = [...timers.values()].find(t => t.ms === 2000);
await poll.fn();
assert.equal(mesh.status.login.state, 'failed');
assert.equal(mesh.loginPending, false);
assert.equal(timers.size, 0);
await mesh.signIn();
assert.equal(mesh.loginPending, true);
emit(status('needsLogin', { state: 'ready', url: 'https://test.invalid' }));
assert.equal(timers.size, 0);

const targets = { groups: ['GLOBAL','A','A','DIRECT'].map(name => ({ name })),
  nodes: ['node','REJECT','PASS','REJECT-DROP','TAILSCALE',''].map(name => ({ name })) };
assert.deepEqual(dialerTargets(targets, true), ['A']);
assert.deepEqual(dialerTargets(targets, false), ['node']);
apply = async () => {};
assert.equal(await mesh.setDialer('b', 'node'), false);
assert.equal(await mesh.setDialer('a', 'A'), true);
assert.equal(calls.at(-1).compose['dialer-proxy'], 'A');
assert.equal(TailscaleSettings.dialer('b'), '');
store.selectedProfileId = item.id = 'b';
assert.equal(await mesh.setDialer('b', 'node'), true);
assert.equal(calls.at(-1).compose['dialer-proxy'], 'node');
assert.equal(TailscaleSettings.dialer('a'), 'A');
assert.equal(await mesh.setDialer('b', ''), true);
assert.equal(calls.at(-1).compose['dialer-proxy'], 'DIRECT');
mesh.dispose();

const page = read('components/mesh/TailscalePage');
for (const field of ['hostname', 'authKey', 'controlUrl']) {
  const callback = page.split('text: this.' + field + ',')[1].split('onTextChange:')[1].split('})')[0];
  assert.match(callback, /identityDirty = true/);
  assert.doesNotMatch(callback, /applyEdit|setSettings/);
}
assert.match(page, /masked: true/);
console.log('Mesh state, apply, watch, login and draft checks passed');
