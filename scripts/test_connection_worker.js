const assert=require('node:assert/strict');
const fs=require('node:fs'),vm=require('node:vm'),path=require('node:path');
const events={},event=name=>({addListener:fn=>{events[name]=fn}});
let now=100000,count=0,alarm=null,resolvePing;
const ctx=vm.createContext({
 Date:{now:()=>now},
 chrome:{runtime:{id:'fixture-extension',onInstalled:event('install'),onStartup:event('startup'),onEnabled:event('enabled'),onMessage:event('message'),
 sendNativeMessage:async(host,msg)=>{assert.equal(host,'com.ioant.clip.capture');assert.equal(JSON.stringify(msg),'{"version":1,"action":"ping"}');count++;return new Promise(resolve=>{resolvePing=resolve;});}},
 tabs:{onActivated:event('tab')},alarms:{onAlarm:event('alarm'),get:async()=>alarm,create:async(name,opts)=>{assert.equal(name,'clip-connection');assert.equal(opts.periodInMinutes,1);alarm={name};}}}
});
vm.runInContext(fs.readFileSync(path.join(__dirname,'../BrowserExtension/Background/connection.js'),'utf8'),ctx);
const flush=()=>new Promise(resolve=>setImmediate(resolve));
function popup(){return new Promise(resolve=>assert.equal(events.message({type:'clip-connection-status',version:1},{id:'fixture-extension'},resolve),true));}
(async()=>{
 await flush();assert.equal(count,1);assert.ok(alarm);
 const a=popup(),b=popup();events.tab();events.enabled();await flush();assert.equal(count,1);
 resolvePing({ok:true,state:'reachable',appState:'available',language:'ja'});
 assert.equal((await a).language,'ja');assert.equal((await b).appState,'available');
 await flush();assert.equal((await popup()).language,'ja');assert.equal(count,1);
 assert.equal(events.message({type:'clip-connection-status',version:1},{id:'fixture-extension',tab:{}},()=>assert.fail()),false);
 assert.equal(events.message({type:'clip-connection-status',version:1},{id:'foreign'},()=>assert.fail()),false);
 now+=16000;const next=popup();await flush();assert.equal(count,2);resolvePing({ok:true,state:'reachable',language:'en'});assert.equal((await next).language,'en');
 await flush();events.tab();await flush();assert.equal(count,2);
 now+=60000;events.alarm({name:'other'});await flush();assert.equal(count,2);
 events.alarm({name:'clip-connection'});await flush();assert.equal(count,3);resolvePing({ok:true,state:'reachable'});await flush();
 events.startup();await flush();assert.equal(count,4);resolvePing({ok:false});await flush();
 console.log('PASS: worker shares pending probes, short cache, invalid sender rejected, startup/alarm and tab debounce');
})().catch(e=>{console.error(e);process.exitCode=1;});
