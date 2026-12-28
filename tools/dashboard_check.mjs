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
const {Card,app,profiles} = await import(moduleUrl(`
  import {isEngineRunning} from '${core}';
  export const app = {core:{isConnected:()=>app.online},online:false,selectedProfileId:'a',
    engineStatus:{state:'stopped'},lastApplyError:''};
  export const profiles = {lastError:()=>app.lastApplyError};
  const ProfilesState = {ensure:()=>profiles}, cardStore = ()=>app;
  const K = {running:'running',loading:'loading'}, Strings = {t:key=>key};
  export class Card { ${methods} }
`));
const card = new Card();
profiles.applyProfile = async id => { app.selectedProfileId=id; return false; };
await card.pick({id:'b'});
assert.equal(card.selectionLabel(),'✓');
assert.equal(card.failureText(),'');
app.online=true;
assert.equal(card.selectionLabel(),'✓');
app.engineStatus.state='running';
app.lastApplyError='bad script';
const applying = card.pick({id:'c'});
assert.equal(card.selectionLabel(),'loading');
await applying;
assert.equal(card.failureText(),'bad script');
assert.equal(card.selectionLabel(),'✓');
app.lastApplyError='';
assert.equal(card.failureText(),'');
app.lastApplyError='bad script';
profiles.applyProfile = async () => { app.lastApplyError=''; return true; };
await card.pick({id:'c'});
assert.equal(card.failureText(),'');
assert.equal(card.selectionLabel(),'running');
console.log('PASS profile offline selection, stopped engine, pending, script failure and same-profile retry');
