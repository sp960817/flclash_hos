// Node 24+. Regression coverage for RPC hard timeouts, close-abort release,
// doze-deferred timers, tunnel audit watchdog/latch recovery, controlled core
// restart ordering, owner/token hand-over races and hiAppEvent exit diagnostics.
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';

const noop = () => {};
const plain = v => JSON.parse(JSON.stringify(v));
const hostTick = () => new Promise(resolve => setImmediate(resolve));
async function flush(times = 4) {
  for (let i = 0; i < times; i++) await hostTick();
}

const base = new URL('../entry/src/main/ets/', import.meta.url);
const readEts = rel => readFileSync(new URL(rel + '.ets', base), 'utf8');

function stripModuleSyntax(src) {
  return src
    .replace(/^import [^;]+;/gm, '')
    .replace(/^export\s*\{[\s\S]*?\}\s*from\s*'[^']+';/gm, '')
    .replace(/^export (default )?/gm, '');
}

async function importPureTs(src) {
  const js = stripTypeScriptTypes(src);
  return import('data:text/javascript;base64,' + Buffer.from(js).toString('base64'));
}

const coreModels = await importPureTs(readEts('services/models/CoreModels'));
const modelsSrc = readEts('services/Models')
  .replace(/^import [^;]+;/gm, '')
  .replace(/^export\s*\{[\s\S]*?\}\s*from\s*'[^']+';/gm, '');
const modelsExports = await importPureTs(modelsSrc);

function loadInContext(env, rel, returnExpr) {
  const src = stripModuleSyntax(readEts(rel));
  return runInNewContext(stripTypeScriptTypes(src) + '\n' + returnExpr, env);
}

function createMemoryFs() {
  const files = new Map();
  const handles = new Map();
  const locks = new Set();
  let fdSeq = 0;
  const OPEN_CREATE = 1, OPEN_TRUNC = 2, OPEN_APPEND = 8;
  const fs = {
    OpenMode: { CREATE: OPEN_CREATE, TRUNC: OPEN_TRUNC, WRITE_ONLY: 4, APPEND: OPEN_APPEND, READ_ONLY: 16 },
    accessSync: path => files.has(path),
    statSync: path => ({ size: (files.get(path) ?? '').length }),
    readTextSync: path => files.get(path) ?? '',
    openSync: (path, flags) => {
      if (!files.has(path)) {
        if (!(flags & OPEN_CREATE)) throw new Error('ENOENT ' + path);
        files.set(path, '');
      }
      if (flags & OPEN_TRUNC) files.set(path, '');
      const handle = { fd: ++fdSeq, path, flags, offset: 0 };
      handle.tryLock = () => {
        if (locks.has(path)) throw Error('busy');
        locks.add(path);
      };
      handle.unlock = () => locks.delete(path);
      handles.set(handle.fd, handle);
      return handle;
    },
    writeSync: (fdOrFile, data) => {
      const fd = typeof fdOrFile === 'object' && fdOrFile !== null ? fdOrFile.fd : fdOrFile;
      const handle = handles.get(fd);
      const text = typeof data === 'string' ? data : Buffer.from(data).toString('utf8');
      const path = handle.path;
      const prev = files.get(path) ?? '';
      const at = (handle.flags & OPEN_APPEND) ? prev.length : handle.offset;
      const next = prev.slice(0, at) + text + prev.slice(at + text.length);
      files.set(path, next);
      handle.offset = at + text.length;
      return text.length;
    },
    closeSync: fileOrHandle => {
      const fd = typeof fileOrHandle === 'object' && fileOrHandle !== null ? fileOrHandle.fd : fileOrHandle;
      handles.delete(fd);
    },
    fdatasyncSync: noop,
    renameSync: (from, to) => {
      if (!files.has(from)) throw new Error('ENOENT rename ' + from);
      files.set(to, files.get(from));
      files.delete(from);
    },
    unlinkSync: path => { files.delete(path); },
    createWatcher: (dir, mask, cb) => {
      fs.watchers.push(cb);
      return { start: noop, stop: noop };
    },
    watchers: []
  };
  return { fs, files };
}

function createTimers() {
  let wall = 1700000000000;
  let sleepTotal = 0;
  let activeTotal = 500000;
  let seq = 0;
  const timers = new Map();

  const setTimer = (cb, ms, interval) => {
    const id = ++seq;
    const dur = Math.max(interval ? 1 : 0, Number(ms) || 0);
    timers.set(id, { cb, due: wall + dur, ms: dur, interval: interval ? dur : 0 });
    return id;
  };

  async function advance(ms, runTimers = true, sleptMs = 0) {
    sleepTotal += sleptMs;
    const target = wall + ms;
    if (!runTimers) {
      wall = target;
      return;
    }
    let guard = 0;
    while (guard++ < 2000) {
      const due = [...timers.entries()]
        .filter(([, t]) => t.due <= target)
        .sort((a, b) => a[1].due - b[1].due || a[0] - b[0]);
      if (due.length === 0) break;
      const [id, t] = due[0];
      wall = Math.max(wall, t.due);
      if (t.interval > 0) {
        t.due = wall + t.interval;
      } else {
        timers.delete(id);
      }
      t.cb();
      await flush(3);
    }
    assert.ok(guard < 2000, 'timer loop did not converge');
    wall = target;
    await flush(3);
  }

  async function fireTimerByMs(ms) {
    const found = [...timers.entries()].find(([, t]) => t.ms === ms);
    if (!found) return false;
    const [id, t] = found;
    if (t.interval > 0) t.due = wall + t.interval;
    else timers.delete(id);
    t.cb();
    await flush(4);
    return true;
  }

  return {
    timers,
    setTimeout: (cb, ms) => setTimer(cb, ms, false),
    clearTimeout: id => timers.delete(id),
    setInterval: (cb, ms) => setTimer(cb, ms, true),
    clearInterval: id => timers.delete(id),
    Date: { now: () => wall },
    advance,
    advanceNoTimers: ms => { wall += ms; sleepTotal += ms; },
    fireTimerByMs,
    sleepDelta: () => sleepTotal,
    activeNow: () => activeTotal,
    bumpActive: ms => { activeTotal += ms; }
  };
}

function createHmacCrypto(hangMac = false) {
  const enc = new TextEncoder();
  return {
    createRandom: () => ({ generateRandomSync: n => ({ data: new Uint8Array(crypto.randomBytes(n)) }) }),
    createSymKeyGenerator: () => ({ convertKey: async blob => blob }),
    createMac: () => {
      let key = new Uint8Array(0);
      const parts = [];
      return {
        init: async k => { key = k.data; },
        update: async d => { parts.push(Buffer.from(d.data)); },
        doFinal: async () => {
          if (hangMac) return new Promise(() => {});
          const mac = crypto.createHmac('sha256', Buffer.from(key));
          for (const p of parts) mac.update(p);
          return { data: new Uint8Array(mac.digest()) };
        }
      };
    },
    _enc: enc
  };
}

function createConcordMocks() {
  const core = {
    state: 'disconnected',
    connectedFlag: true,
    reconnectCalls: 0,
    dropCalls: 0,
    statsCalls: 0,
    resetCalls: [],
    lastDropCause: 1,
    reconnectImpl: async () => true,
    statsImpl: async () => ({ rss: 0, tun: { rxPackets: 10, rxDropped: 0, txErrors: 0, tcpActive: 1, udpReplies: 2 } }),
    isConnected() { return this.connectedFlag; },
    getState() { return this.state; },
    getDetail: () => '',
    isExternalActive() { return false; },
    isExternalConnected() { return false; },
    isLocalActive() { return false; },
    isLocalRetired() { return true; },
    reconnectOwner: async () => { core.reconnectCalls++; const ok = await core.reconnectImpl(); if (ok) core.connectedFlag = true; return ok; },
    stats: async (...args) => { core.statsCalls++; return core.statsImpl(...args); },
    resetNetwork: async ms => { core.resetCalls.push(ms); },
    dropSessionClient: () => { core.dropCalls++; core.connectedFlag = false; },
    ownsPublication: () => true,
    request: async () => null,
    watchEngineState: async () => true,
    watchConnectionCounters: async () => true,
    watchTraffic: async () => true,
    unwatch: noop
  };
  for (const name of ['State', 'EngineStatus', 'Traffic', 'Proxies', 'Connections', 'Log', 'Dns', 'Route', 'Mesh', 'Events']) {
    core['on' + name] = noop;
  }
  core.onIpcRebuild = noop;
  return core;
}

// Shared production module loader with real CoreSession + real VpnDiagnostics.
function createWorld(options = {}) {
  const clock = createTimers();
  const { fs, files } = createMemoryFs();
  const journal = [];
  const settingsStub = { init: noop, isReady: () => false, getBoolean: (_, d) => d, getNumber: (_, d) => d, getString: (_, d) => d };
  let sleepStartExtra = 0;
  const systemDateTime = {
    TimeType: { STARTUP: 0, ACTIVE: 1 },
    getUptime: type => type === 0 ? clock.activeNow() + clock.sleepDelta() + sleepStartExtra : clock.activeNow()
  };
  const env = {
    ...coreModels,
    ...modelsExports,
    fs,
    socket: options.socket || {},
    cryptoFramework: options.cryptoFramework || createHmacCrypto(false),
    util: {
      TextEncoder: class { encodeInto(s) { return new TextEncoder().encode(s); } },
      TextDecoder: { create: () => ({ decodeToString: b => new TextDecoder().decode(b) }) },
      generateRandomUUID: () => crypto.randomUUID()
    },
    hilog: { info: noop, warn: noop, error: noop },
    native: {
      bridgeVersion: () => 'concord-test', startCore: () => 0, listenStart: () => 0,
      listenStop: noop, ownsListener: () => true, protectFailures: () => 0,
      clearProtectCallback: noop, setProtectCallback: () => 0, finishProtect: noop, adoptFd: () => '1',
      fdSample: () => []
    },
    systemDateTime,
    connection: {
      getDefaultNetSync: () => ({ netId: 1 }),
      getConnectionPropertiesSync: () => ({ interfaceName: 'wlan0', dnses: [{ address: '223.5.5.5', family: 1 }] }),
      createNetConnection: () => ({ on: noop, register: cb => cb({ code: 0 }), unregister: noop })
    },
    commonEventManager: {
      Support: { COMMON_EVENT_SCREEN_ON: 'screenOn' },
      createSubscriberSync: o => o,
      subscribe: noop,
      unsubscribe: noop
    },
    SettingsStore: { get: () => settingsStub },
    FeatureState: class {},
    RecipeHooks: { forApply: r => r, applyOptions: () => ({}), tailscaleInbound: () => ({}) },
    http: { createHttp: () => ({ request: async () => ({ responseCode: 200 }), destroy: noop }) },
    Params: null,
    setTimeout: clock.setTimeout,
    clearTimeout: clock.clearTimeout,
    setInterval: clock.setInterval,
    clearInterval: clock.clearInterval,
    Date: clock.Date,
    computeSessionElapsedMs: (at, up, wallNow, upNow) => {
      if (up > 0 && upNow > 0) return upNow < up ? -1 : Math.floor(upNow - up);
      if (at > 0 && wallNow >= at) return Math.floor(wallNow - at);
      return -1;
    }
  };
  if (options.hiAppEvent) env.hiAppEvent = options.hiAppEvent;

  const csExports = loadInContext({ fs, util: env.util, Date: clock.Date, systemDateTime }, 'services/CoreSession',
    '({ CoreSession, sessionUptimeMs })');
  env.CoreSession = csExports.CoreSession;
  env.sessionUptimeMs = csExports.sessionUptimeMs;
  env.SESSION_FILE_NAME = 'concord-session.json';
  const VpnDiagnostics = loadInContext({ fs, Date: clock.Date }, 'services/VpnDiagnostics', 'VpnDiagnostics');
  VpnDiagnostics.init(options.diagDir || '/vpn-diag-default', true, 100);
  env.VpnDiagnostics = VpnDiagnostics;
  const rpcExports = loadInContext(env, 'services/JsonRpc', '({ JsonRpcClient, frameBytes, bytesToHex })');
  env.JsonRpcClient = rpcExports.JsonRpcClient;
  env.frameBytes = rpcExports.frameBytes;
  env.bytesToHex = rpcExports.bytesToHex;
  const coreExports = loadInContext(env, 'services/ConcordCore', '({ ConcordCore, Params })');
  env.ConcordCore = coreExports.ConcordCore;
  env.Params = coreExports.Params;
  const Store = loadInContext(env, 'services/AppStore', 'AppStore');

  return {
    clock, fs, files, env, VpnDiagnostics, journal, Store,
    CoreSession: env.CoreSession,
    JsonRpcClient: env.JsonRpcClient,
    ConcordCore: env.ConcordCore,
    AppStore: Store,
    rpcExports
  };
}

const tickFrames = () => new Promise(resolve => setImmediate(resolve));

// ---------------------------------------------------------------------------
// 1. JsonRpcClient: close-abort on hanging native connect, late-connect socket
//    cleanup, connect/HMAC timeout deadlines, pending map & timeout listener.
// ---------------------------------------------------------------------------
{
  const fakeSockFactory = () => {
    const socks = [];
    return {
      socks,
      constructLocalSocketInstance: () => {
        const handlers = {};
        const sock = {
          connectCalls: 0, closeCalls: 0, sendCalls: 0,
          connectImpl: () => new Promise(() => {}),
          sendImpl: async () => {},
          handlers,
          on(name, cb) { handlers[name] = cb; },
          connect(opts) { sock.connectCalls++; return sock.connectImpl(opts); },
          send(opts) { sock.sendCalls++; return sock.sendImpl(opts); },
          close() { sock.closeCalls++; return Promise.resolve(); }
        };
        socks.push(sock);
        return sock;
      }
    };
  };
  const fac = fakeSockFactory();
  const w = createWorld({ socket: fac });
  const Client = w.JsonRpcClient;
  const token = '0123456789abcdef0123456789abcdef';

  for (const local of [true, false]) {
    for (const stage of ['on', 'connect', 'reject']) {
      const socket = fakeSockFactory();
      const sock = socket.constructLocalSocketInstance();
      const fail = () => { throw new Error('setup failed'); };
      if (stage === 'on') sock.on = fail;
      sock.connectImpl = stage === 'reject' ? async () => fail() : fail;
      socket.constructLocalSocketInstance = socket.constructTCPSocketInstance = () => sock;
      const client = new (createWorld({ socket }).JsonRpcClient)();
      await assert.rejects(local ? client.connectUnix('/tmp/c.sock', token) :
        client.connectTcp('127.0.0.1', 1, token), /setup failed|socket connect failed/);
      client.close();
      assert.equal(sock.closeCalls, 1);
    }
  }

  // Reusing a client must retire the old timeout before installing a new socket.
  {
    const client = new Client();
    const first = client.connectUnix('/tmp/a.sock', token).catch(e => e.message);
    await flush();
    const old = fac.socks.at(-1);
    const second = client.connectUnix('/tmp/b.sock', token).catch(e => e.message);
    await flush();
    assert.equal(old.closeCalls, 1);
    assert.equal(client.closeWaiters.size, 1);
    assert.equal(fac.socks.at(-1).closeCalls, 0);
    client.close();
    assert.equal(await first, 'client closed');
    assert.equal(await second, 'client closed');
  }

  // 1a. Native connect never settles AND timers never run -> close() still settles await.
  {
    const client = new Client();
    let outcome = null;
    const p = client.connectUnix('/tmp/c.sock', token).then(v => { outcome = ['ok', v]; }, e => { outcome = ['err', e.message]; });
    await flush();
    assert.equal(outcome, null, 'precondition: native connect still hanging');
    const sock = fac.socks.at(-1);
    client.close();
    await flush();
    assert.deepEqual(outcome, ['err', 'client closed'], 'close() rejects hanging connect without timer delivery');
    assert.equal(sock.closeCalls, 1);
    await p;
  }

  // 1b. Explicit late-resolving native connect after close closes socket again.
  {
    const late = Promise.withResolvers();
    const sock = {
      closeCalls: 0,
      on: noop,
      connect: () => late.promise,
      close() { sock.closeCalls++; return Promise.resolve(); }
    };
    fac.constructLocalSocketInstance = () => sock;
    const client = new Client();
    const seen = [];
    const p = client.connectUnix('/tmp/late.sock', token).catch(e => seen.push(e.message));
    await flush();
    client.close();
    await flush();
    assert.deepEqual(seen, ['client closed'], 'connectUnix settled on close before native connect finished');
    const before = sock.closeCalls;
    late.resolve();
    await flush(6);
    assert.equal(sock.closeCalls, before + 1, 'late native connect fd is closed explicitly');
    await p;
  }

  // 1c. Hard JS timeout on native connect even when native timeout option never fires.
  {
    const sock = { on: noop, connect: () => new Promise(() => {}), close: () => Promise.resolve(), send: async () => {} };
    fac.constructLocalSocketInstance = () => sock;
    const client = new Client();
    let errMsg = '';
    client.connectUnix('/tmp/t.sock', token).catch(e => { errMsg = e.message; });
    await flush();
    await w.clock.advance(6100);
    assert.equal(errMsg, 'local socket connect timed out', 'connect timeout fires from JS timer');
    assert.equal(client.connected, false);
  }

  // 1d. Hung HMAC during handshake: close() unblocks onHandshakeFrame (drain pump) with zero timers fired.
  {
    const hangCrypto = createHmacCrypto(true); // doFinal never resolves
    const wh = createWorld({ cryptoFramework: hangCrypto, socket: fac });
    const client = new wh.JsonRpcClient();
    client.local = { send: async () => {} };
    const hs = client.handshake('0123456789abcdef0123456789abcdef');
    let hsRejected = false;
    hs.catch(() => { hsRejected = true; });
    const verifying = client.onHandshakeFrame(new Uint8Array(48));
    await flush();
    client.close();
    await verifying;
    await flush();
    assert.equal(hsRejected, true, 'close rejects handshake waiter while HMAC still hung');
    assert.equal(client.connected, false);
  }

  // 1e. callWithId timeout cleans pending, sends cancel, drops late reply, notifies timeout listener.
  {
    const client = new Client();
    const sent = [];
    client.local = { send: async ({ data }) => { sent.push(JSON.parse(Buffer.from(data).subarray(4).toString())); } };
    client.tcp = null;
    client.isOpen = true;
    client.handshakeDone = true;
    const timeouts = [];
    client.setRpcTimeoutListener((method, pendingCount) => timeouts.push([method, pendingCount]));
    const handle = client.callWithId('core.stats', null, 8000);
    let rejection = null;
    handle.promise.catch(e => { rejection = e.message; });
    await flush();
    assert.equal(client.pendingCount, 1);
    await w.clock.advance(8100);
    assert.equal(rejection, 'RPC timeout: core.stats');
    assert.equal(client.pendingCount, 0, 'timed-out id removed from pending map');
    assert.deepEqual(timeouts, [['core.stats', 0]]);
    assert.deepEqual(sent.at(-1), { jsonrpc: '2.0', method: '$/cancel', params: { id: handle.id } });
    // Late response after timeout is dropped without throwing or resurrecting state.
    client.onRpcFrame(Buffer.from(JSON.stringify({ jsonrpc: '2.0', id: handle.id, result: { rss: 1 } })));
    await flush();
    assert.equal(client.pendingCount, 0);
  }
  console.log('PASS rpc_watchdog: JsonRpc connect/HMAC/RPC timeouts, close-abort and late-fd cleanup');
}

// ---------------------------------------------------------------------------
// 2. ConcordCore: stale generation isolation, bounded handshake/resubscribe,
//    RPC timeout streak rebuild, resetNetwork/stats timeout budgets.
// ---------------------------------------------------------------------------
{
  const w = createWorld();
  const CC = w.ConcordCore;
  const Client = w.JsonRpcClient;
  const clients = [];
  Client.prototype.connectUnix = async function () {
    this.isOpen = true;
    this.handshakeDone = true;
    this.sent = [];
    this.rawSend = async frame => {
      const b = Buffer.from(frame);
      this.sent.push(JSON.parse(b.subarray(4).toString()));
    };
    clients.push(this);
  };
  const flushTick = async (n = 4) => { for (let i = 0; i < n; i++) await tickFrames(); };
  const replyOn = (rpc, match, result) => {
    const msg = rpc.sent.findLast(m => (typeof match === 'function' ? match(m) : m.method === match));
    assert.ok(msg, 'request ' + match + ' sent');
    rpc.onRpcFrame(Buffer.from(JSON.stringify({ jsonrpc: '2.0', id: msg.id, result })));
    return flushTick();
  };

  // 2a. connectExternal supersession while previous dial's hello never answers (timers deferred).
  {
    const core = new CC();
    const first = core.connectExternal('/sock', 'tokA', '/home');
    await flushTick();
    assert.equal(core.getState(), 'connecting');
    const rpcA = clients.at(-1);
    assert.equal(rpcA.sent[0].method, 'core.hello');
    // Deep sleep: wall advances 2 min, no timers run -> hello promise still pending.
    await w.clock.advance(120000, false);
    const second = core.connectExternal('/sock', 'tokB', '/home');
    assert.notEqual(core.rpc, rpcA, 'second connectExternal superseded stale client without closeExternal');
    await flushTick();
    assert.equal(await first, false, 'superseded first dial settles false promptly');
    const rpcB = core.rpc;
    assert.notEqual(rpcB, rpcA);
    await replyOn(rpcB, 'core.hello', { protocol: 1, engine: { state: 'running' } });
    assert.equal(await second, true);
    assert.equal(core.getState(), 'connected');
    assert.equal(core.token, 'tokB');
    assert.equal(core.externalActive, true);
    // Late reply on old rpcA cannot touch connected state or client identity.
    rpcA.onRpcFrame(Buffer.from(JSON.stringify({ jsonrpc: '2.0', id: 1, result: { protocol: 1, engine: { state: 'running' } } })));
    await flushTick();
    assert.equal(core.rpc, rpcB);
    assert.equal(core.getState(), 'connected');
    core.stop();
  }

  // 2b. Stale same-target 'connecting' latch is superseded after DIAL_STALE_MS without timer delivery.
  {
    const core = new CC();
    const first = core.connectExternal('/sock', 'sameTok', '/home');
    await flushTick();
    const rpcA = core.rpc;
    await w.clock.advance(30000, false); // > DIAL_STALE_MS (25s), timers NOT run
    const second = core.connectExternal('/sock', 'sameTok', '/home');
    assert.notEqual(core.rpc, rpcA, 'stale same-key connecting dial superseded');
    assert.equal(await first, false);
    await flushTick();
    await replyOn(core.rpc, 'core.hello', { protocol: 1, engine: { state: 'running' } });
    assert.equal(await second, true);
    assert.equal(core.getState(), 'connected');
    core.stop();
  }

  // 2c. afterHandshake watch resubscribe bounded by overall budget; does not hold 'connecting' forever.
  {
    const core = new CC();
    await core.watchEvents(); // registers active watchDef while offline
    const p = core.connectExternal('/sock', 'tokW', '/home');
    await flushTick();
    const rpc = core.rpc;
    await replyOn(rpc, 'core.hello', { protocol: 1, engine: { state: 'running' } });
    assert.ok(rpc.sent.some(m => m.method === 'events.watch'), 'resubscribe sent events.watch');
    // Watch reply never comes; watch open timer is 30s (not yet due), budget is 12s.
    await w.clock.advance(12500, true);
    assert.equal(await p, true, 'handshake completes within watch budget despite hung watch reply');
    assert.equal(core.getState(), 'connected', 'state reached connected rather than stuck connecting');
    await w.clock.advance(20000, true); // fire delayed 30s watch open timeout -> must be handled cleanly
    assert.equal(core.getState(), 'connected');
    core.stop();
  }

  // 2d. resetNetwork has explicit bounded timeout so catch paths always fire.
  {
    const core = new CC();
    const p = core.connectExternal('/sock', 'tokR', '/home');
    await flushTick();
    const rpc = core.rpc;
    await replyOn(rpc, 'core.hello', { protocol: 1, engine: { state: 'running' } });
    assert.equal(await p, true);
    let rejected = false;
    const resetP = core.resetNetwork().then(noop, () => { rejected = true; });
    assert.ok(rpc.sent.some(m => m.method === 'network.reset'));
    await w.clock.advance(10100, true);
    await resetP;
    assert.equal(rejected, true, 'network.reset rejects via bounded timeout instead of hanging forever');
    core.stop();
  }

  // 2e. RPC timeout streak on connected external link rebuilds IPC client & rejects other hung calls.
  {
    const dir = '/ipc-rebuild';
    w.CoreSession.diagnosticId = 777;
    w.CoreSession.write(dir, w.CoreSession.socketPath(dir), 'tokRebuild');
    const core = new CC();
    const rebuildEvents = [];
    core.onIpcRebuild((reason, detail) => rebuildEvents.push([reason, detail]));
    const p0 = core.connectExternal(w.CoreSession.socketPath(dir), 'tokRebuild', dir);
    await flushTick();
    const rpc1 = core.rpc;
    await replyOn(rpc1, 'core.hello', { protocol: 1, engine: { state: 'running' } });
    assert.equal(await p0, true);

    const settled = [];
    rpc1.call('req.a', null, 100).then(() => settled.push('a'), e => settled.push('a:' + e.message));
    rpc1.call('req.b', null, 100).then(() => settled.push('b'), e => settled.push('b:' + e.message));
    rpc1.call('req.c', null, 100).then(() => settled.push('c'), e => settled.push('c:' + e.message));
    rpc1.call('req.long', null, 60000).then(() => settled.push('long'), e => settled.push('long:' + e.message));
    await flushTick();
    assert.equal(core.rpc, rpc1);
    await w.clock.advance(150, true);
    await flushTick(6);
    assert.equal(rebuildEvents.length, 1, 'streak of 3 RPC timeouts triggered one IPC rebuild');
    assert.equal(rebuildEvents[0][0], 1, 'ipcRebuild reason 1 = RPC timeout streak');
    assert.notEqual(core.rpc, rpc1, 'core switched to a fresh JsonRpcClient');
    assert.ok(settled.some(s => s.startsWith('long:')), 'other hanging RPC rejected immediately by client close');
    // Complete the rebuild dial hello on new client.
    const rpc2 = core.rpc;
    await flushTick();
    if (rpc2.sent.some(m => m.method === 'core.hello')) {
      await replyOn(rpc2, 'core.hello', { protocol: 1, engine: { state: 'running' } });
    }
    await w.clock.advance(20000, true);
    assert.equal(core.getState(), 'connected', 'external link restored after RPC-timeout rebuild');
    core.stop();
  }

  // 2f. Extension owner timeout-streak rebuild never re-listens or re-publishes session.
  {
    const dir = '/owner-rebuild';
    const w2 = createWorld();
    w2.CoreSession.diagnosticId = 888;
    // Mock local start/listen by calling real startLocal with native mocks + real connectUnix mock.
    const Client2 = w2.JsonRpcClient;
    const localClients = [];
    Client2.prototype.connectUnix = async function () {
      this.isOpen = true;
      this.handshakeDone = true;
      this.sent = [];
      this.rawSend = async frame => {
        const b = Buffer.from(frame);
        this.sent.push(JSON.parse(b.subarray(4).toString()));
      };
      localClients.push(this);
    };
    const core2 = new w2.ConcordCore();
    const startP = core2.startLocal(dir, true);
    await flushTick();
    const rpc0 = localClients.at(-1);
    await replyOn(rpc0, 'core.hello', { protocol: 1, engine: { state: 'running' } });
    assert.equal(await startP, true, 'startLocal succeeded with mocked connectUnix');
    const tokBefore = core2.token;
    // Directly drive 3 timeout notifications as if 3 RPCs timed out on live link.
    const rebuilds = [];
    core2.onIpcRebuild((r, d) => rebuilds.push([r, d]));
    core2.rpcTimeoutListenerTest = true;
    // Trigger via rpcTimeoutListener callback set by attachRpcListeners:
    const timeoutCb = rpc0.rpcTimeoutListener;
    assert.equal(typeof timeoutCb, 'function');
    timeoutCb('core.stats', 1);
    timeoutCb('core.stats', 1);
    timeoutCb('core.stats', 1);
    await flushTick();
    assert.equal(rebuilds.length, 1, 'extension timeout streak scheduled one IPC rebuild');
    assert.equal(core2.token, tokBefore, 'owner rebuild reuses published token');
    assert.equal(w2.CoreSession.read(dir).token, tokBefore, 'session file token unchanged');
    core2.stop();
  }
  console.log('PASS rpc_watchdog: ConcordCore dial supersession, handshake budget, timeout rebuilds');
}

// ---------------------------------------------------------------------------
// 3. AppStore.auditTunnel watchdog, doze timer deferral recovery, pacing and
//    controlled shutdown escalation; VpnExtension iron-rule teardown.
// ---------------------------------------------------------------------------
{
  // 3a. Inner step deadline releases a hung reconnectOwner when timers DO run.
  {
    const w = createWorld();
    const store = new w.AppStore();
    store.role = 'extension';
    store.filesDir = '/audit-a';
    store.wireCoreSinks();
    const core = createConcordMocks();
    core.connectedFlag = false;
    core.reconnectImpl = () => new Promise(() => {}); // never resolves nor rejects
    store.core = core;
    store.tunnelTimer = 4242; // active monitor latch without a background interval
    const a1 = store.auditTunnel();
    await flush();
    assert.equal(store.sampling, true);
    await w.clock.advance(16000, true); // > AUDIT_RECONNECT_TIMEOUT_MS (15s)
    await a1;
    assert.equal(store.sampling, false, 'hung reconnectOwner cannot hold sampling past step deadline');
    assert.ok(w.VpnDiagnostics.recent().some(r => r.event === 'sampleFailed' && r.values[0] === 1 && r.values[1] === 1),
      'timeout sampleFailed carries stage 1 and timeout flag');
    // Subsequent audit on a healthy core succeeds and records resume/tunSample.
    core.connectedFlag = true;
    store.replayNetworkChange = noop;
    await store.auditTunnel();
    assert.equal(store.sampling, false);
    assert.ok(w.VpnDiagnostics.recent().some(r => r.event === 'tunSample'));
    // Native classification samples are persisted as three <=6-value rows.
    w.env.native.fdSample = () => [111, 50, 10, 35, 0, 10, 35, 5, 0, 0, 4, 2, 1, 0, 3];
    await store.auditTunnel();
    const fdRows = w.VpnDiagnostics.recent();
    assert.deepEqual(plain(fdRows.find(r => r.event === 'fdSample').values), [111, 50, 10, 35, 0]);
    assert.deepEqual(plain(fdRows.find(r => r.event === 'fdKinds').values), [10, 35, 5, 0, 0]);
    assert.deepEqual(plain(fdRows.find(r => r.event === 'fdTcp').values), [4, 2, 1, 0, 3]);
    for (const row of fdRows.filter(r => ['fdSample', 'fdKinds', 'fdTcp'].includes(r.event))) {
      assert.match(row.event, /^[a-zA-Z]{1,24}$/);
      assert.ok(row.values.length <= 6 && row.values.every(Number.isSafeInteger));
    }
    store.stopTunnelMonitor();
  }

  // 3b. Doze with ALL JS timers deferred: 10 min wall stall reclaimed on next tick/wake without timer firing.
  {
    const w = createWorld();
    w.VpnDiagnostics.init('/logs-doze', true, 413647263);
    const store = new w.AppStore();
    store.role = 'extension';
    store.filesDir = '/audit-b';
    store.core = createConcordMocks();
    store.replayNetworkChange = noop;
    store.tunnelTimer = 555;
    const core = store.core;
    core.connectedFlag = false;
    const hungGate = Promise.withResolvers();
    core.reconnectImpl = () => hungGate.promise;
    const a1 = store.auditTunnel();
    await flush();
    assert.equal(store.sampling, true, 'round 1 stuck at reconnectOwner');
    const oldWatchdogTimers = [...w.clock.timers.values()].filter(t => t.ms === 45000).length;
    assert.equal(oldWatchdogTimers, 1, 'outer watchdog timer scheduled');

    // 10m13s pass in wall clock, zero timer callbacks execute (doze alignment).
    await w.clock.advance(613000, false, 170000);
    assert.equal(store.sampling, true, 'timers deferred -> latch still held before any callback');

    // Wake/network event triggers audit tick -> stale latch reclaimed without timer callbacks.
    core.connectedFlag = true;
    core.reconnectImpl = async () => true;
    core.statsImpl = async () => ({ rss: 100, tun: { rxPackets: 57512, rxDropped: 14, txErrors: 0, tcpActive: 16, udpReplies: 19957 } });
    const a2 = store.auditTunnel();
    await a2;
    assert.equal(store.sampling, false);
    const rows = w.VpnDiagnostics.recent();
    const timeoutRow = rows.find(r => r.event === 'auditTimeout');
    const blockRow = rows.find(r => r.event === 'auditBlock');
    const resumeRow = rows.find(r => r.event === 'auditResume');
    assert.ok(timeoutRow && blockRow && resumeRow, 'auditBlock, auditTimeout and auditResume all recorded');
    assert.equal(timeoutRow.values[0], 1, 'auditTimeout stage identifies reconnectOwner step');
    assert.ok(timeoutRow.values[1] >= 613, 'auditTimeout records true wall elapsed seconds across doze');
    assert.equal(core.dropCalls >= 1, true, 'wedged IPC client dropped during stale latch release');
    assert.ok(!w.clock.timers.size || [...w.clock.timers.values()].every(t => t.ms !== 45000),
      'superseded round watchdog timer cleaned up');
    assert.ok(rows.some(r => r.event === 'tunSample' && r.values[0] === 57512), 'fresh audit produced tunSample');

    // Now late resolution of the old hung reconnect must be a complete no-op.
    const samplesBefore = w.VpnDiagnostics.recent().filter(r => r.event === 'tunSample').length;
    hungGate.resolve(true);
    await a1;
    await flush();
    assert.equal(store.sampling, false, 'late old finally cannot set/clear sampling wrongly');
    assert.equal(w.VpnDiagnostics.recent().filter(r => r.event === 'tunSample').length, samplesBefore,
      'superseded round never writes late tunSample');
    store.stopTunnelMonitor();
  }

  // 3c. Outer 45s watchdog timer releases latch directly and stops late writes on stopTunnelMonitor.
  {
    const w = createWorld();
    const store = new w.AppStore();
    store.role = 'extension';
    store.filesDir = '/audit-c';
    store.core = createConcordMocks();
    store.core.connectedFlag = false;
    let reconnectAttempt = 0;
    store.core.reconnectImpl = () => {
      reconnectAttempt++;
      if (reconnectAttempt === 1) return new Promise(() => {});
      store.core.connectedFlag = true;
      return Promise.resolve(true);
    };
    store.tunnelTimer = 888;
    // Hold inner step timer from running by firing ONLY the 45s watchdog timer callback.
    const a1 = store.auditTunnel();
    await flush();
    assert.equal(await w.clock.fireTimerByMs(45000), true);
    await a1;
    await flush(6);
    assert.equal(store.sampling, false, 'outer watchdog released stale latch and follow-up audit completed');
    assert.ok(w.VpnDiagnostics.recent().some(r => r.event === 'auditTimeout' && r.values[0] === 1));
    assert.ok(w.VpnDiagnostics.recent().some(r => r.event === 'tunSample'), 'follow-up audit produced tunSample');
    // Stop monitor while another round is hung -> late resolution cannot emit tunSample.
    store.tunnelTimer = 889;
    store.core.connectedFlag = true;
    const samplesBeforeStop = w.VpnDiagnostics.recent().filter(r => r.event === 'tunSample').length;
    const hangStats = Promise.withResolvers();
    store.core.statsImpl = () => hangStats.promise;
    const a2 = store.auditTunnel();
    await flush();
    store.stopTunnelMonitor();
    hangStats.resolve({ tun: { rxPackets: 1, rxDropped: 0, txErrors: 0, tcpActive: 0, udpReplies: 0 } });
    await a2;
    await flush();
    assert.equal(store.sampling, false);
    assert.equal(w.VpnDiagnostics.recent().filter(r => r.event === 'tunSample').length, samplesBeforeStop, 'no tunSample after stopTunnelMonitor');
    assert.equal(w.clock.timers.size, 0, 'stopTunnelMonitor released interval/watchdog/net timers');
  }

  // 3d. Optional stats and even the fallback after a rejected stats RPC
  // do not establish that an active VPN has failed.
  {
    const w = createWorld();
    const store = new w.AppStore();
    store.role = 'extension';
    const core = createConcordMocks();
    core.connectedFlag = true;
    store.core = core;
    store.replayNetworkChange = noop;
    store.tunnelTimer = 999;
    let stops = 0;
    store.setCoreRecoveryHandler(() => stops++);
    core.statsImpl = async () => ({ rss: 0 });
    for (let i = 0; i < 6; i++) await store.auditTunnel();
    core.statsImpl = async () => { throw Error('not supported'); };
    for (let i = 0; i < 3; i++) await store.auditTunnel();
    assert.equal(core.dropCalls, 0);
    assert.equal(stops, 0);
    assert.ok(w.VpnDiagnostics.recent().some(r => r.event === 'sampleFailed'));
    assert.ok(!w.VpnDiagnostics.recent().some(r => r.event === 'coreRestart'));
    core.statsImpl = () => new Promise(() => {});
    const hanging = store.auditTunnel();
    await w.clock.advance(12000);
    await hanging;
    assert.equal(core.dropCalls, 1, 'outer deadline recovers IPC only');
    assert.equal(store.ownerReconnectFails, 0);
    core.statsImpl = async () => ({ rss: 1 });
    await w.clock.advance(5000);
    assert.equal(core.reconnectCalls, 1);
    assert.equal(stops, 0);
    store.stopTunnelMonitor();
    assert.equal(w.clock.timers.size, 0);
  }

  // 3e. Advance the clock without manual audits. Losing publication before
  // or during the final dial must not stop another session.
  for (const mode of ['failed', 'absent', 'replaced', 'during', 'healthy', 'stop']) {
    const w = createWorld();
    const store = new w.AppStore();
    store.role = 'extension';
    const core = createConcordMocks();
    core.connectedFlag = false;
    let owned = mode !== 'absent';
    core.ownsPublication = () => owned;
    core.reconnectImpl = async () => {
      if (core.reconnectCalls === 4 && mode === 'during') owned = false;
      return mode === 'healthy' && core.reconnectCalls === 2;
    };
    store.core = core;
    store.replayNetworkChange = noop;
    store.tunnelTimer = 111;
    let stops = 0;
    store.setCoreRecoveryHandler(() => stops++);
    await store.auditTunnel();
    await store.auditTunnel();
    if (mode === 'absent') {
      await w.clock.advance(90000);
      assert.equal(core.reconnectCalls, 0);
    } else {
      assert.equal(core.reconnectCalls, 1);
      await w.clock.advance(4999);
      assert.equal(core.reconnectCalls, 1);
      await w.clock.advance(1);
      assert.equal(core.reconnectCalls, 2);
      if (mode === 'stop') store.stopTunnelMonitor();
      await w.clock.advance(9999);
      assert.equal(core.reconnectCalls, 2);
      await w.clock.advance(1);
      if (mode === 'healthy' || mode === 'stop') {
        await w.clock.advance(60000);
        assert.equal(core.reconnectCalls, 2);
      } else {
        assert.equal(core.reconnectCalls, 3);
        if (mode === 'replaced') owned = false;
        await w.clock.advance(19999);
        assert.equal(stops, 0);
        assert.equal(core.reconnectCalls, 3);
        await w.clock.advance(1);
        assert.equal(core.reconnectCalls, mode === 'replaced' ? 3 : 4);
      }
    }
    assert.equal(stops, mode === 'failed' ? 1 : 0, mode);
    const rows = w.VpnDiagnostics.recent().filter(r => r.event === 'coreRestart');
    assert.equal(rows.length, stops);
    if (stops) {
      assert.deepEqual(plain(rows[0].values), [1, 4]);
      await store.auditTunnel();
      await w.clock.advance(35000);
      assert.equal(stops, 1, 'cooldown bounds controlled shutdown');
    } else {
      assert.equal(w.clock.timers.size, 0, mode);
    }
    store.stopTunnelMonitor();
    assert.equal(w.clock.timers.size, 0);
  }

  // 3f. hiAppEvent app-level OS fault watcher writes integer-only appExit rows, dedups and cleans up.
  {
    const added = [];
    const removed = [];
    const hiAppEventMock = {
      domain: { OS: 'OS' },
      event: { APP_KILLED: 'APP_KILLED' },
      addWatcher: w => { added.push(w); return {}; },
      removeWatcher: w => { removed.push(w); }
    };
    const w = createWorld({ hiAppEvent: hiAppEventMock });
    w.VpnDiagnostics.init('/logs-exit', false);
    const store = new w.AppStore();
    store.role = 'ui';
    store.filesDir = '/ui-exit';
    store.startOwnerMonitor();
    assert.equal(added.length, 1, 'UI monitor registered one hiAppEvent watcher without permissions');
    const watcher = added[0];
    assert.equal(watcher.name, 'flclashVpnExit');
    assert.equal(watcher.appEventFilters[0].domain, 'OS');
    assert.deepEqual(Array.from(watcher.appEventFilters[0].names), ['APP_CRASH', 'APP_FREEZE', 'APP_KILLED']);
    const group = name => [{ name, appEventInfos: [{ domain: 'OS', name, eventType: 1, params: { pid: 54038, reason: name === 'APP_KILLED' ? 3 : '11' } }] }];
    watcher.onReceive('OS', group('APP_KILLED'));
    watcher.onReceive('OS', group('APP_KILLED')); // duplicate inside 2s window deduped
    watcher.onReceive('OS', group('APP_CRASH'));
    watcher.onReceive('OTHER', group('APP_FREEZE')); // wrong domain ignored
    const exits = w.VpnDiagnostics.recent().filter(r => r.event === 'appExit');
    assert.equal(exits.length, 2, 'two distinct fault events recorded');
    assert.deepEqual(plain(exits.map(e => e.values).sort((a, b) => a[0] - b[0])), [[1, 54038, 11], [3, 54038, 3]]);
    for (const row of w.VpnDiagnostics.recent()) {
      assert.match(row.event, /^[a-zA-Z]{1,24}$/);
      assert.ok(row.values.length <= 6 && row.values.every(Number.isSafeInteger));
    }
    store.stopExitEventWatch();
    store.stopExitEventWatch();
    assert.equal(removed.length, 1, 'removeWatcher called once on stop');
    store.stopOwnerMonitor();

    // Bare environment without hiAppEvent global must not throw.
    const bare = createWorld();
    const bareStore = new bare.AppStore();
    bareStore.role = 'ui';
    bareStore.startExitEventWatch();
    assert.equal(bareStore.exitWatcher, null);
  }

  // 3g. VpnExtension teardown: hung tun.stop/engine.stop never delay session/socket cleanup past conn.destroy.
  {
    const w = createWorld();
    w.VpnDiagnostics.init('/ext-td', true, 321);
    const dir = '/ext-td';
    w.CoreSession.diagnosticId = 321;
    w.CoreSession.write(dir, w.CoreSession.socketPath(dir), 'tokTD', 1, 1);
    w.files.set(w.CoreSession.socketPath(dir), 'socket-node');
    const order = [];
    const coreMock = {
      isConnected: () => true,
      tunStop: () => new Promise(() => {}), // hung forever
      engineStop: () => new Promise(() => {}), // hung forever
      ownsPublication: () => true,
      stop: () => order.push('coreStop')
    };
    const storeMock = {
      stopTunnelMonitor: noop, vpnActive: true, notify: noop, settings: {},
      setCoreRecoveryHandler: noop
    };
    const unlink = w.fs.unlinkSync;
    let trace = order;
    w.fs.unlinkSync = p => {
      if (p === w.CoreSession.path(dir)) trace.push('clearSession');
      if (p === w.CoreSession.socketPath(dir)) trace.push('clearSocket');
      return unlink(p);
    };
    const owner = token => Object.assign(new w.ConcordCore(), {
      usingNative: true, publishedSession: true, filesDir: dir,
      socketPath: w.CoreSession.socketPath(dir), token
    });
    coreMock.clearPublication = () => owner('tokTD').clearPublication();
    const conn = {
      destroy: async () => {
        order.push('connDestroy');
        assert.equal(w.files.has(w.CoreSession.path(dir)), false, 'session file removed BEFORE conn.destroy()');
        assert.equal(w.files.has(w.CoreSession.socketPath(dir)), false, 'socket file removed BEFORE conn.destroy()');
        assert.equal(storeMock.vpnActive, false, 'vpnActive cleared BEFORE conn.destroy()');
      }
    };
    const globalStop = Promise.withResolvers();
    let exits = 0;
    const extEnv = {
      VpnExtensionAbility: class { constructor() { this.context = { filesDir: dir }; } },
      vpnExtension: { stopVpnExtensionAbility: () => { order.push('stopVpnExtension'); return globalStop.promise; } },
      process: { ProcessManager: class { exit(code) { exits++; order.push(code); } } },
      native: w.env.native,
      ConcordCore: { get: () => coreMock },
      VpnDiagnostics: w.VpnDiagnostics,
      CoreSession: w.CoreSession,
      AppStore: { get: () => storeMock },
      ProfilesState: { ensure: () => ({}) },
      AccessPolicy: { get: () => ({ init: noop, vpnPolicy: () => ({}) }) },
      installIntegrationHooks: noop,
      hilog: { info: noop, warn: noop, error: noop },
      setTimeout: w.clock.setTimeout,
      clearTimeout: w.clock.clearTimeout
    };
    const Ext = loadInContext(extEnv, 'vpnextension/VpnExtension', 'FlClashVpnExtension');
    const ext = new Ext();
    ext.core = coreMock;
    ext.store = storeMock;
    ext.conn = conn;
    ext.tunRequested = true;
    ext.tunFd = 8;
    const td = ext.cleanup();
    await w.clock.advance(15000, true);
    await td;
    assert.deepEqual(order.slice(0, 4), ['clearSession', 'clearSocket', 'connDestroy', 'coreStop'],
      'bounded teardown completes cleanup before conn.destroy despite hung RPCs');
    assert.ok(w.VpnDiagnostics.recent().some(r => r.event === 'stopFailed'), 'tun.stop timeout recorded as stopFailed');

    // Controlled shutdown path also cleans session/socket before destroy and stops VPN extension.
    const order2 = [];
    const coreOk = {
      isConnected: () => true, tunStop: async () => {}, engineStop: async () => true,
      ownsPublication: () => true, stop: () => order2.push('coreStop')
    };
    w.CoreSession.diagnosticId = 322;
    w.CoreSession.write(dir, w.CoreSession.socketPath(dir), 'tokTD2', 1, 1);
    w.files.set(w.CoreSession.socketPath(dir), 'socket-node');
    trace = order2;
    const store2 = { stopTunnelMonitor: noop, vpnActive: true, notify: noop };
    coreOk.clearPublication = () => owner('tokTD2').clearPublication();
    const extEnv2 = { ...extEnv, ConcordCore: { get: () => coreOk }, AppStore: { get: () => store2 } };
    const Ext2 = loadInContext(extEnv2, 'vpnextension/VpnExtension', 'FlClashVpnExtension');
    const ext3 = new Ext2();
    ext3.listenerOwned = true;
    ext3.core = coreOk;
    ext3.store = store2;
    ext3.tunRequested = true;
    ext3.conn = {
      destroy: async () => {
        order2.push('connDestroy');
        assert.equal(w.files.has(w.CoreSession.path(dir)), false, 'shutdown path cleared session before destroy');
        assert.equal(store2.vpnActive, false);
      }
    };
    ext3.stopUnresponsiveCore();
    assert.equal(ext3.cleanupTask, null, 'recovered IPC vetoes shutdown');
    coreOk.isConnected = () => false;
    coreOk.ownsPublication = () => false;
    ext3.stopUnresponsiveCore();
    assert.equal(ext3.cleanupTask, null, 'unowned publication vetoes shutdown');
    coreOk.ownsPublication = () => true;
    ext3.stopUnresponsiveCore();
    await w.clock.advance(10, true);
    await flush(10);
    assert.ok(order2.includes('connDestroy') && order2.includes('clearSession') && order2.includes('coreStop'));
    assert.ok(order2.indexOf('clearSession') < order2.indexOf('connDestroy'));
    // A global stop would hang forever, holding the publication lock.
    await w.clock.advance(600000);
    const nextSocket = w.CoreSession.socketPath(dir);
    assert.ok(w.CoreSession.write(dir, nextSocket, 'afterHang', 1, 1),
      'after 600 seconds a pending global stop must not block publication');
    assert.equal(order.includes('stopVpnExtension'), false, 'no ability-wide side effect dispatched');
    assert.equal(exits, 1, 'only the retiring process exits');
    globalStop.resolve();
    await flush();
    assert.equal(w.CoreSession.read(dir).token, 'afterHang');
    assert.equal(exits, 1);

    // A has removed its own publication but conn.destroy has not settled.
    // B starts with the same diagnostic ID: only the publication matters.
    const socket = w.CoreSession.socketPath(dir);
    assert.ok(w.CoreSession.write(dir, socket, 'oldA', 1, 1));
    w.files.set(socket, 'old listener');
    const delayed = new Ext2();
    delayed.listenerOwned = true;
    const retiring = owner('oldA');
    retiring.isConnected = () => false;
    delayed.core = retiring;
    const destroyGate = Promise.withResolvers();
    delayed.conn = { destroy: () => destroyGate.promise };
    delayed.stopUnresponsiveCore();
    await flush();
    assert.equal(w.CoreSession.inspect(dir).status, 'missing');
    assert.ok(w.CoreSession.write(dir, socket, 'newB', 1, 1));
    w.files.set(socket, 'new listener');
    destroyGate.resolve();
    await delayed.cleanupTask;
    await flush(10);
    await w.clock.advance(250);
    assert.equal(exits, 2);
    assert.equal(order.includes('stopVpnExtension'), false, 'late A cannot globally stop B');
    assert.equal(w.CoreSession.read(dir).token, 'newB');
    assert.equal(w.files.get(socket), 'new listener');

    // A never-settling connection destroy cannot pin cleanup. Its late
    // success or rejection after the deadline cannot touch the next owner.
    for (const reject of [false, true]) {
      const stalled = new Ext2();
      stalled.listenerOwned = true;
      const prior = owner(w.CoreSession.read(dir).token);
      prior.isConnected = () => false;
      stalled.core = prior;
      const gate = Promise.withResolvers();
      stalled.conn = { destroy: () => gate.promise };
      const before = exits;
      stalled.stopUnresponsiveCore();
      await flush();
      assert.equal(w.CoreSession.inspect(dir).status, 'missing');
      await w.clock.advance(5000);
      assert.equal(exits, before + 1, 'hung destroy still exits this process within the deadline');
      const successor = 'successor-' + before;
      assert.ok(w.CoreSession.write(dir, socket, successor, 1, 1));
      w.files.set(socket, successor);
      await w.clock.advance(600000);
      if (reject) gate.reject(Error('late destroy failure'));
      else gate.resolve();
      await flush(10);
      await w.clock.advance(1000);
      assert.equal(w.CoreSession.read(dir).token, successor);
      assert.equal(w.files.get(socket), successor);
      assert.equal(exits, before + 1);
      assert.equal(order.includes('stopVpnExtension'), false);
    }
    // Failure before the tunnel starts uses the same process-only path.
    const failed = new Ext2();
    failed.startTunnel = async () => { failed.listenerOwned = true; throw Error('startup failed'); };
    failed.core = owner('obsolete');
    failed.core.isConnected = () => false;
    const beforeFailure = exits;
    await failed.onCreate({});
    await w.clock.advance(250);
    assert.equal(exits, beforeFailure + 1);
    assert.equal(order.includes('stopVpnExtension'), false);
    assert.equal(w.CoreSession.read(dir).token, w.files.get(socket));
  }
  console.log('PASS rpc_watchdog: audit watchdog, doze stale-latch recovery, pacing, coreRestart, appExit, iron-rule teardown');
}

// ---------------------------------------------------------------------------
// 4. End-to-end UI <-> real ConcordCore hand-over after extension SIGKILL:
//    stale token dial superseded without timer delivery, no second uiLost on
//    the new session id, stale round cannot close newer connection.
// ---------------------------------------------------------------------------
{
  const w = createWorld();
  w.VpnDiagnostics.init('/ui-world', false);
  const dir = '/ui-world';
  const socketPath = w.CoreSession.socketPath(dir);
  const Client = w.JsonRpcClient;
  const clients = [];
  Client.prototype.connectUnix = async function (path, token) {
    this.isOpen = true;
    this.handshakeDone = true;
    this.path = path;
    this.tokenUsed = token;
    this.sent = [];
    this.rawSend = async frame => {
      const b = Buffer.from(frame);
      this.sent.push(JSON.parse(b.subarray(4).toString()));
    };
    clients.push(this);
  };

  // Old session 413647263 published by old extension.
  w.CoreSession.diagnosticId = 413647263;
  w.CoreSession.write(dir, socketPath, 'tokOld', 1700000000000, 5000);
  w.files.set(socketPath, 'sock');

  const store = new w.AppStore();
  store.role = 'ui';
  store.filesDir = dir;
  store.initDone = true;
  store.refreshAll = async () => {}; // isolate owner-link state machine from stream loads
  store.wireCoreSinks();

  // Attach UI to old session.
  const attachOld = store.syncCoreOwner();
  await flush(4);
  const rpcOld = clients.at(-1);
  assert.equal(rpcOld.tokenUsed, 'tokOld');
  rpcOld.onRpcFrame(Buffer.from(JSON.stringify({ jsonrpc: '2.0', id: rpcOld.sent[0].id, result: { protocol: 1, engine: { state: 'running' } } })));
  assert.equal(await attachOld, undefined);
  await flush(4);
  assert.equal(store.coreOwner, 'extension');
  assert.equal(store.coreState, 'connected');
  assert.equal(store.vpnActive, true);
  assert.ok(store.vpnSessionKey.endsWith('tokOld'));

  // t=09:22:53.752 old extension SIGKILLed -> UI socket EOF -> uiLost #1 under old session id, reason 1.
  rpcOld.close();
  await flush(4);
  let uiLostRows = w.VpnDiagnostics.recent().filter(r => r.event === 'uiLost');
  assert.equal(uiLostRows.length, 1, 'one uiLost on real old session EOF');
  assert.equal(uiLostRows[0].id, 413647263, 'uiLost #1 tagged with old session id');
  assert.deepEqual(plain(uiLostRows[0].values), [1], 'uiLost reason 1 = transport socket closed');

  // Stale session file still names tokOld (old extension never cleared it on SIGKILL).
  // UI's owner tick starts dialing stale tokOld; its core.hello never answers and doze defers timers.
  const staleSync = store.syncCoreOwner();
  await flush(4);
  assert.equal(store.core.getState(), 'connecting');
  const rpcStale = clients.at(-1);
  assert.equal(rpcStale.tokenUsed, 'tokOld');
  await w.clock.advance(20000, false, 170000); // 20s doze: 8s hello timeout timer deferred, never ran

  // t=09:22:55.238..607 new extension (id 45621996, tokenNew) publishes and marks running.
  w.CoreSession.diagnosticId = 45621996;
  w.CoreSession.write(dir, socketPath, 'tokNew', 0, 0);
  w.CoreSession.markRunning(dir, 45621996, 'tokNew');

  // fs.Watcher event / owner poll arrives while stale tokOld dial still hung:
  // must immediately supersede stale-token dial (NOT merely mark dirty behind hung hello).
  const newSync = store.syncCoreOwner();
  await staleSync; // old superseded sync finishes promptly with no side effects
  await flush(4);
  const rpcNew = clients.at(-1);
  assert.notEqual(rpcNew, rpcStale, 'new dial opened a fresh socket client');
  assert.equal(rpcNew.tokenUsed, 'tokNew', 'UI now dialing published new token instead of stale token');

  rpcNew.onRpcFrame(Buffer.from(JSON.stringify({ jsonrpc: '2.0', id: rpcNew.sent[0].id, result: { protocol: 1, engine: { state: 'running' } } })));
  await newSync;
  await flush(4);
  assert.equal(store.coreOwner, 'extension');
  assert.equal(store.coreState, 'connected');
  assert.equal(store.vpnActive, true);
  assert.ok(store.vpnSessionKey.endsWith('tokNew'), 'UI attached to new session key');
  assert.equal(store.vpnSessionKey, w.CoreSession.key(w.CoreSession.read(dir)));
  assert.equal(store.core.rpc, rpcNew, 'UI connected over the new client');

  // t=+1.37s window: timer ticks / watcher events / foreground sync + markRunning stamp rewrite.
  w.CoreSession.markRunning(dir, 45621996, 'tokNew');
  store.syncCoreOwner();
  await flush(6);
  await store.syncCoreOwner();
  await flush(6);
  uiLostRows = w.VpnDiagnostics.recent().filter(r => r.event === 'uiLost');
  assert.equal(uiLostRows.length, 1, 'NO second uiLost after attaching to new extension session');
  assert.equal(w.VpnDiagnostics.recent().some(r => r.event === 'uiLost' && r.id === 45621996), false,
    'no uiLost recorded under new session id 45621996');
  assert.equal(store.core.rpc, rpcNew, 'new external client not replaced by duplicate dials');
  assert.equal(store.coreState, 'connected');
  assert.equal(store.coreOwner, 'extension');

  // A late close/error on the OLD superseded rpc client cannot disturb the new connection.
  rpcStale.close();
  await flush(4);
  assert.equal(store.core.rpc, rpcNew);
  assert.equal(store.coreState, 'connected');
  store.stopOwnerMonitor();
  store.core.stop();
  await flush(4);
  console.log('PASS rpc_watchdog: UI restart hand-over without stale-token block or duplicate uiLost on new session');
}

console.log('rpc_watchdog_check: all checks passed');
