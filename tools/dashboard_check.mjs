// Run with Node 22.13+. Exercise real ArkTS state and parsers in memory,
// replacing only platform dependencies, transport and the store.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const source = path => readFileSync(new URL('../entry/src/main/ets/' + path + '.ets', import.meta.url), 'utf8');
const moduleUrl = ts => 'data:text/javascript;base64,' +
  Buffer.from(stripTypeScriptTypes(ts)).toString('base64');
const core = moduleUrl(source('services/models/CoreModels'));
const models = moduleUrl(source('services/models/DashboardModels').replace('./CoreModels', core));
const M = await import(models);
// Running-duration math: monotonic clock wins over wall-clock jumps, rebooted
// or unmarked sessions stay unknown, hours do not wrap across days.
assert.equal(M.computeSessionElapsedMs(90000, 4000, 90000, 5000), 1000);
assert.equal(M.computeSessionElapsedMs(90000, 4000, 1000, 5000), 1000, 'wall clock rollback ignored');
assert.equal(M.computeSessionElapsedMs(90000, 4000, 99999999, 5000), 1000, 'wall clock jump ignored');
assert.equal(M.computeSessionElapsedMs(1, 4000, 100000, 4000 + 86400000 + 3723000), 90123000, 'deep sleep/cross-day');
assert.equal(M.computeSessionElapsedMs(1, 4000, 99999999, 1000), -1, 'rebooted stale session');
assert.equal(M.computeSessionElapsedMs(1000, 0, 5000, 9000), 4000, 'legacy wall fallback');
assert.equal(M.computeSessionElapsedMs(5000, 0, 1000, 9000), -1, 'legacy clock rollback');
assert.equal(M.computeSessionElapsedMs(0, 0, 5000, 9000), -1, 'old session without stamp');
assert.equal(M.computeSessionElapsedMs(-1, NaN, 5000, 9000), -1, 'malformed stamps');
assert.equal(M.formatRunTime(0), '00:00:00');
assert.equal(M.formatRunTime(-5), '00:00:00');
assert.equal(M.formatRunTime(NaN), '00:00:00');
assert.equal(M.formatRunTime(3723000), '01:02:03');
assert.equal(M.formatRunTime(90000000), '25:00:00', 'hours do not wrap at 24h');
assert.equal(M.formatRunTime(360000000), '100:00:00');
const state = source('services/state/DashboardState');
const dependencies = `
import {isEngineRunning,parseMeshStatus} from '${core}';
import {${Object.keys(M).join(',')}} from '${models}';
class FeatureState {}
class ProbeApi { static kindOf(){return 'failed'} }
const probeApi = () => ({});
const PROBE_ROUTED = '', PROBE_DIRECT = 'DIRECT', OUTBOUND_IP_TIMEOUT_MS = 1, SERVICES_TIMEOUT_MS = 1;
export const store = {route:null,coreState:'connected',engineStatus:{state:'running'},filesDir:'mock'};
const AppStore = {get:()=>store};
let saved = '';
const fs = {accessSync:()=>!!saved,readTextSync:()=>saved,OpenMode:{},openSync:()=>({}),
  writeSync:(_,text)=>{saved=text},closeSync:()=>{}};
const connection = {getDefaultNetSync:()=>({netId:0})};
`;
const {DashboardState,store} = await import(moduleUrl(dependencies + state.slice(state.indexOf('const TICK_MS'))));
const d = new DashboardState();
const starter = M.WIDGET_CURRENT_OUTBOUND;
const defaults = M.DEFAULT_DASHBOARD_SLOTS;
assert.deepEqual(M.normalizeSlots(['bad','profiles','profiles']), [starter,'profiles']);
d.removeWidget(starter);
d.replaceWidget(0, 'memoryInfo');
assert.deepEqual(d.slots, defaults);
d.moveWidget(0,1);
d.replaceWidget(0, 'memoryInfo');
d.addWidget('memoryInfo');
d.addWidget('bad');
assert.deepEqual(d.slots, ['memoryInfo',starter,...defaults.slice(2)]);
d.setMemoryTrend(true);
const restored = new DashboardState();
restored.ensureLoaded();
assert.deepEqual(restored.slots,d.slots);
assert.equal(restored.memoryTrend,true);
d.resetLayout();
assert.deepEqual(d.slots,defaults);
console.log('PASS starter protection, reorder, replace, dedupe, persist and reset');

const pending = [];
const flush = () => new Promise(resolve=>setImmediate(resolve));
const result = ip => ({url:'https://ipinfo.io/json',body:JSON.stringify({ip,country:'US'}),
  route:ip,delay:10,chains:[],reused:false,hasError:false});
d.api = {
  outboundIp:()=>new Promise((resolve,reject)=>pending.push({resolve,reject})),
  stats:async()=>({rss:0,connections:{open:7}}),
};
d.onCoreConnected();
await flush();
assert.equal(d.stats.connections.open,7);
assert.deepEqual(d.memoryTrendPoints,[]);
store.route = {epoch:1,version:1,running:true};
d.tick();
assert.equal(pending.length,2);
pending[1].resolve(result('203.0.113.2'));
await flush();
pending[0].resolve(result('203.0.113.1'));
await flush();
assert.equal(d.outboundInfo.ip,'203.0.113.2');
store.route.version++;
d.tick();
assert.equal(d.outboundInfo,null);
d.setStatusCardExitAddress(false);
pending[2].resolve(result('203.0.113.3'));
await flush();
assert.equal(d.outboundInfo,null);
d.setStatusCardExitAddress(true);
d.onCoreDisconnected();
d.onCoreConnected();
pending[3].reject(new Error('old core'));
await flush();
assert.equal(d.outboundLoading,true);
assert.equal(d.outboundError,'');
pending[4].resolve(result('203.0.113.4'));
await flush();
assert.equal(d.outboundInfo.ip,'203.0.113.4');
assert.equal(d.outboundLoading,false);
console.log('PASS route change, late success, disable, reconnect, late failure and connection-only stats');

const batches = [];
d.api.services = proxy => new Promise(resolve=>batches.push({proxy,resolve}));
d.addWidget('serviceStatus');
store.route.version++;
d.tick();
store.engineStatus.state = 'stopped';
d.tick();
assert.equal(batches.length,1);
batches[0].resolve([{name:'obsolete'}]);
await flush();
assert.deepEqual(d.services,[]);
assert.equal(batches.length,2);
assert.equal(batches[1].proxy,'DIRECT');
batches[1].resolve([{name:'current'}]);
await flush();
assert.equal(d.services[0].name,'current');
console.log('PASS service route changes coalesced and stopped engine uses direct probe');

for (const [method,api,field] of [
  ['refreshServices','services','services'],['sampleStats','stats','stats'],
  ['refreshMesh','meshStatus','mesh'],['refreshMitm','mitmCertificate','mitmCert']
]) {
  const s = new DashboardState();
  let complete;
  s.api = {[api]:()=>new Promise(resolve=>{complete=resolve}),mitmModules:async()=>[]};
  const task = s[method]();
  s.onCoreDisconnected();
  complete(api==='services'?[{name:'old'}]:{rss:100,state:'running'});
  await task;
  assert.deepEqual(s[field],api==='services'?[]:null);
}
console.log('PASS disconnected service, stats, mesh and MITM responses ignored');

const view = source('components/DashboardView');
assert.match(view,/ForEach\(this.slots,[\s\S]*?}, \(id: string\) => id\)/);
const cards = ['WidgetCards','WidgetCards2'].flatMap(file =>
  source('components/dashboard/'+file).split('export struct ').slice(1));
assert.equal(cards.length,M.DASHBOARD_WIDGETS.length);
for (const card of cards) assert.match(card,/this\.rev\b/,card.split(' ')[0]);
console.log('PASS static check of stable list identity and revision reads in all '+cards.length+' cards');

// Load the profile card's actual non-UI methods without an ArkUI runtime.
const profile = source('components/dashboard/WidgetCards').split('export struct ProfilesCard')[1];
const methods = profile.slice(profile.indexOf('@State applyingId'),profile.indexOf('  build()')).replaceAll('@State ', '');
// Before integration, pass the subs worktree's ProfilesState.ets as argv[2].
const subs = process.argv[2] ? readFileSync(process.argv[2],'utf8') : source('services/state/ProfilesState');
const online = subs.slice(subs.indexOf('  private fail(reason:'),subs.indexOf('  async applySelectedForCore('));
const select = subs.slice(subs.indexOf('  select(id:'),subs.indexOf('  recipeOptionsFor('));
if (process.argv[2]) assert.match(online, /async applyProfile\(/);
const {Card,app,profiles} = await import(moduleUrl(`
  import {isEngineRunning} from '${core}';
  export const app = {core:{isConnected:()=>app.online},online:false,selectedProfileId:'a',
    engineStatus:{state:'stopped'},lastApplyError:''};
  app.profiles = [{id:'a',name:'A'},{id:'b',name:'B'}];
  const applyProfileWithRecipe = async () => ({ok:profiles.ok,error:'bad script'});
  class TestProfiles {
    store=app; selections={}; ok=false;
    lastError(){return app.lastApplyError}
    find(id){return app.profiles.find(item=>item.id===id)}
    tryLoad(){} touch(){} persist(){} recipeOptionsFor(){} currentSelection(){return {}}
    async ensureDecrypted(){return ''}
    ${select}
    ${online}
  }
  export const profiles = new TestProfiles();
  const ProfilesState = {ensure:()=>profiles}, cardStore = ()=>app;
  const K = {running:'running',loading:'loading'}, Strings = {t:key=>key};
  export class Card { ${methods} }
`));
const card = new Card();
const [a,b] = app.profiles;
// A standalone dashboard branch may predate the transactional ProfilesState.
// Simulate the same contract there, and run the actual methods after integration.
if (!online.includes('async applyProfile(')) {
  profiles.applyProfile = async id => {
    if (!app.online) { app.selectedProfileId=id; return false; }
    app.lastApplyError=profiles.ok?'':'bad script';
    if (profiles.ok) app.selectedProfileId=id;
    return profiles.ok;
  };
}
await card.pick(b);
assert.equal(app.selectedProfileId,'b');
assert.equal(card.selectionLabel('b'),'✓');
assert.equal(card.failureText(),'');
await card.pick(a);
app.online=true;
assert.equal(card.selectionLabel('a'),'✓');
app.engineStatus.state='running';
const applying = card.pick(b);
assert.equal(card.selectionLabel('b'),'loading');
await applying;
assert.equal(app.selectedProfileId,'a');
assert.equal(card.selectionLabel('a'),'running');
assert.equal(card.failureText(),'B · bad script');
app.lastApplyError='';
assert.equal(card.failureText(),'');
await card.pick(b);
assert.equal(card.failureText(),'B · bad script');
profiles.ok=true;
await card.pick(b);
assert.equal(app.selectedProfileId,'b');
assert.equal(card.failureText(),'');
assert.equal(card.selectionLabel('b'),'running');
console.log('PASS offline, A → B failure retains A, shows B error, external clear and retry',
  online.includes('async applyProfile(') ? '(real ProfilesState methods)' : '(mock apply)');

const status = source('components/dashboard/WidgetCards').split('export struct StatusCard')[1];
const statusMethods = status.slice(status.indexOf('  private running()'), status.indexOf('  build()'));
assert.match(status, /if \(this\.uptimeText\(\) !== ''\) \{[\s\S]*?Text\(this\.uptimeText\(\)\)/, 'uptime rendered in StatusCard');
const {Status,vpn} = await import(moduleUrl(`
  import {isEngineRunning} from '${core}';
  import {formatRunTime} from '${models}';
  export const vpn = {vpnActive:true,engineStatus:{state:'initialized'},notify(){},actions:[],
    sessionElapsedMs(){return vpn.elapsed;},elapsed:4000};
  const VpnManager = {async start(){vpn.actions.push('start')},async stop(){vpn.actions.push('stop')}};
  const cardStore = ()=>vpn, DashboardState = {peek:()=>({statusCardExitAddress:true})};
  const K = {running:'running',connecting:'connecting',notRunning:'idle',runTime:'runTime'}, Strings = {t:key=>key};
  export class Status {
    theme={colors:{warning:'amber',success:'green',onSurfaceVariant:'grey',surfaceContainerHigh:'neutral'}};
    ${statusMethods}
  }
`));
const statusCard = new Status();
assert.equal(statusCard.statusLabel(),'connecting');
assert.equal(statusCard.chipColor(),'amber');
assert.equal(statusCard.chipBg(),'neutral');
assert.equal(statusCard.hasExitAddress(),false);
assert.equal(statusCard.canStop(),true);
const toggleButton = status.match(/Button\([^\n]*\) \{\s*if \(this\.busy\)[\s\S]*?\.onClick\(\(\) => \{[\s\S]*?\}\)/)?.[0];
assert.ok(toggleButton, 'native status button with busy state and click handler');
assert.match(toggleButton,/SymbolGlyph\(this\.canStop\(\) \? \$r\('sys\.symbol\.pause_fill'\) : \$r\('sys\.symbol\.play_fill'\)\)/);
assert.match(toggleButton,/\.onClick\(\(\) => \{\s*this\.toggle\(\);\s*\}\)/);
statusCard.toggle();
await flush();
assert.deepEqual(vpn.actions,['stop']);
assert.equal(statusCard.uptimeText(),'', 'hidden when not running');
vpn.engineStatus.state='running';
vpn.coreOwner='extension';
vpn.tunReady=false;
assert.equal(statusCard.statusLabel(),'connecting','IPC and engine alone cannot confirm inherited TUN');
assert.equal(statusCard.canStop(),true);
vpn.tunReady=true;
assert.equal(statusCard.statusLabel(),'running');
assert.equal(statusCard.chipColor(),'green');
assert.equal(statusCard.hasExitAddress(),true);
assert.equal(statusCard.uptimeText(),'runTime 00:00:04', 'localized label and HH:MM:SS');
vpn.elapsed = 3723000;
assert.equal(statusCard.uptimeText(),'runTime 01:02:03');
vpn.elapsed = -1;
assert.equal(statusCard.uptimeText(),'', 'unknown/stale session hides uptime');
vpn.elapsed = 4000;
statusCard.preview = true;
assert.equal(statusCard.uptimeText(),'', 'preview has no live uptime');
statusCard.preview = false;
vpn.vpnActive=false;
assert.equal(statusCard.canStop(),true);
vpn.engineStatus.state='stopped';
assert.equal(statusCard.statusLabel(),'idle');
assert.equal(statusCard.canStop(),false);
assert.equal(statusCard.chipColor(),'grey');
statusCard.toggle();
assert.deepEqual(vpn.actions,['stop','start']);
console.log('PASS active VPN + initialized engine shows connecting, supports stop, then running and idle');

// Exercise visibility with a retained TabContent, a covering editor and final teardown.
const lifecycle = view.slice(view.indexOf('  aboutToAppear()'), view.indexOf('  private sync()'));
const area = view.match(/\.onVisibleAreaChange\(\[0\], \(visible: boolean, ratio: number\) => \{([\s\S]*?)\n    \}\)/);
assert.ok(area);
const {Dashboard,events} = await import(moduleUrl(`
  export const events = [];
  const registerWs6Pages = () => {};
  const DashboardState = {peek:()=>({
    setViewVisible(v){events.push(v)},ensureTimer(){events.push('timer')}
  })};
  const UsageState = {ensure:()=>({collectNow(){}})};
  const SYNC_COALESCE_MS = 150;
  const setTimeout = () => 42, clearTimeout = id => events.push(id);
  export class Dashboard {
    store = {subscribe:cb=>{this.notify=cb;return ()=>events.push('unsubscribe')}};
    unsub=null;syncTimer=-1;areaVisible=false;editVisible=false;
    sync(){events.push('sync')}
    area(visible,ratio){${area[1]}}
    ${lifecycle}
  }
`));
const dashboard = new Dashboard();
dashboard.aboutToAppear();
dashboard.area(true,1);
dashboard.notify();
dashboard.area(false,0);
assert.deepEqual(events,['sync',true,'timer','sync',false,'unsubscribe',42]);
dashboard.area(true,1);
dashboard.editVisible=true;
dashboard.updateVisibility();
dashboard.editVisible=false;
dashboard.updateVisibility();
dashboard.aboutToDisappear();
dashboard.area(true,1);
assert.deepEqual(events.slice(7),[true,'timer','sync',false,'unsubscribe',true,'timer','sync',false,'unsubscribe']);
console.log('PASS retained dashboard tab, pending timer cancellation, editor, return and teardown');

// H2 static: retained sibling tabs gate subscriptions on visibility and scope topics.
for (const [path, topics, gate] of [
  ['components/ProxiesView', "['proxies', 'core']", /onVisibleAreaChange/],
  ['components/ProfilesView', "['profiles', 'core']", /onVisibleAreaChange/],
  ['components/proxies/ProxiesListView', "['proxies']", /onVisibleChanged/],
  ['components/proxies/ProxiesTabView', "['proxies']", /onVisibleChanged/],
]) {
  const view = source(path);
  assert.match(view, gate, path + ' gates hidden tab work');
  assert.ok(view.includes(topics), path + ' subscribes to its own topics');
}
const requestsView = source('components/requests/RequestsView');
assert.match(requestsView, /retainPage\(\)/);
assert.match(requestsView, /releasePage\(\)/);
assert.match(requestsView, /\['requests', 'core', 'route', 'events'\]/);
console.log('PASS hidden tabs gate subscriptions and requests pages retain/release state');
