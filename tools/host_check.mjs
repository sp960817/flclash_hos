// Exercise the ArkTS network policy and lookup logic with platform calls stubbed.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
const read = file => readFileSync(new URL('../entry/src/main/ets/' + file + '.ets', import.meta.url), 'utf8');
function compile(src, mocks, name) {
  const js = stripTypeScriptTypes(src.replace(/^import [^;]+;/gm, '').replace(/^export /gm, ''));
  return Function(...Object.keys(mocks), js + '\nreturn ' + name)(...Object.values(mocks));
}

let id = 1, bearer = 'wifi', next, callback;
const watch = {on: (_, cb) => { callback = cb; }, register: cb => cb(), unregister() {}};
const actions = [];
const store = {vpnActive:false, vpnStopping:false};
const prefs = {isReady:()=>true, getBoolean:()=>true, getString:key=>key.endsWith('.wifi') ? 'run' : 'pause'};
const policy = compile(read('services/OnDemand'), {
  AppStore:{get:()=>store}, SettingsStore:{get:()=>prefs},
  VpnManager:{start:async()=>{actions.push('start');store.vpnActive=true;},
    stop:async()=>{actions.push('stop');store.vpnActive=false;}},
  connection:{createNetConnection:()=>watch, getDefaultNetSync:()=>({netId:id}),
    getNetCapabilitiesSync:()=>({bearerTypes:[bearer]}),
    NetBearType:{BEARER_WIFI:'wifi',BEARER_CELLULAR:'mobile',BEARER_VPN:'vpn'}},
  AppStorage:{setOrCreate(){}}, setTimeout:fn=>{next=fn;return 1;}, clearTimeout:()=>{next=null;}
}, 'OnDemand');
const tick = async () => { next(); await new Promise(resolve => setImmediate(resolve)); };
policy.foreground(true);
await tick();
assert.deepEqual(actions,['start']);
callback(); await tick();
bearer='vpn'; callback(); await tick();
assert.deepEqual(actions,['start']);
id=2; bearer='mobile'; callback(); await tick();
assert.deepEqual(actions,['start','stop']);
callback(); policy.foreground(false);
assert.equal(next,null);

const view = read('components/settings/LookupPage');
const methods = view.slice(view.indexOf('  private async resolve'), view.indexOf('  build()'));
const requests = [];
class Params {
  set(k,v){ this[k]=v; return this; }
  build(){ return {...this}; }
}
const Lookup = compile('class Lookup { run = 0; '+methods+'}', {
  Params, Strings:{current:()=>'en'}, requestsErrorText:e=>e.message,
  ConcordCore:{get:()=>({request:async(method, params)=>{
    requests.push([method,params]);
    return {mode:'rule',rule:'MATCH',chains:['A','B']};
  }})},
  RequestsApi:{dnsQuery:async(host,type)=>({answers:[{rtype:type==='A'?1:28,data:host}]})}
}, 'Lookup');
const page=new Lookup();
for (const [target,host,port] of [['Example.org.', 'Example.org',443],['http://a.b/path','a.b',80],
    ['[::1]:8443','::1',8443],['2001:db8::1','2001:db8::1',443]]) {
  page.target=target;
  await page.lookup();
  assert.deepEqual(requests.pop(),['rule.match',{host,port}]);
  assert.ok(page.route.includes('A → B'));
}
for (const invalid of ['bad host','host:65536','host:0','ftp://example.org']) {
  page.target=invalid;
  await page.lookup();
}
assert.equal(requests.length,0);
console.log('PASS physical bearer transitions, foreground cancellation, lookup hosts, ports and IPv6');
