const assert=require('node:assert/strict');
const fs=require('node:fs'),vm=require('node:vm'),path=require('node:path');
const events={},event=name=>({addListener:fn=>{events[name]=fn}});
let now=100000,count=0,alarm=null,resolvePing,cache;
const ctx=vm.createContext({
 Date:{now:()=>now},
 chrome:{runtime:{id:'fixture-extension',onInstalled:event('install'),onStartup:event('startup'),onEnabled:event('enabled'),onMessage:event('message'),
 sendNativeMessage:async(host,msg)=>{assert.equal(host,'com.ioant.clip.capture');assert.equal(JSON.stringify(msg),'{"version":1,"action":"ping"}');count++;return new Promise(resolve=>{resolvePing=resolve;});}},
 tabs:{onActivated:event('tab')},alarms:{onAlarm:event('alarm'),get:async()=>alarm,create:async(name,opts)=>{assert.equal(name,'clip-connection');assert.equal(opts.periodInMinutes,1);assert.equal(opts.delayInMinutes,.5);alarm={name};}},
 storage:{local:{set:async value=>{cache=value['clip.connection.v1'];}}}}
});
vm.runInContext(fs.readFileSync(path.join(__dirname,'../BrowserExtension/Background/connection.js'),'utf8'),ctx);
const flush=()=>new Promise(resolve=>setImmediate(resolve));
function check(){return new Promise(resolve=>assert.equal(events.message({type:'clip-check-connection',version:1},{id:'fixture-extension'},resolve),true));}
(async()=>{
 await flush();assert.equal(count,0);assert.ok(alarm);assert.equal(events.tab,undefined);
 events.install();events.enabled();events.startup();await flush();assert.equal(count,0);
 assert.equal(events.message({type:'clip-connection-status',version:1},{id:'fixture-extension'},()=>assert.fail()),false);
 assert.equal(events.message({type:'clip-check-connection',version:1},{id:'fixture-extension',tab:{}},()=>assert.fail()),false);
 assert.equal(events.message({type:'clip-check-connection',version:1},{id:'foreign'},()=>assert.fail()),false);
 events.alarm({name:'other'});await flush();assert.equal(count,0);
 events.alarm({name:'clip-connection'});await flush();assert.equal(count,1);
 const a=check(),b=check();await flush();assert.equal(count,1);
 resolvePing({ok:true,state:'reachable',appState:'available',language:'ja',url:'private fixture not retained'});
 assert.equal((await a).language,'ja');assert.equal((await b).appState,'available');
 await flush();assert.equal(cache.reply.language,'ja');assert.equal(cache.reply.url,undefined);assert.equal(cache.at,now);
 now+=1000;events.alarm({name:'clip-connection'});await flush();assert.equal(count,1);
 now+=60000;events.alarm({name:'clip-connection'});await flush();assert.equal(count,2);
 resolvePing({ok:false,language:'invalid'});await flush();assert.equal(cache.reply.state,'unavailable');assert.equal(cache.reply.language,undefined);
 console.log('PASS: zero worker-start/tab/popup probes, scheduled health cache, explicit check, shared pending, narrow storage schema');
})().catch(e=>{console.error(e);process.exitCode=1;});
