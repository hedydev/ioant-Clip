const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const events = {};
const event = name => ({addListener: fn => {events[name]=fn}});
let now = 100000, count = 0, alarm = null;
const ctx = vm.createContext({
 Date: {now:()=>now},
 chrome: {
  runtime:{onInstalled:event('install'),onStartup:event('startup'),onEnabled:event('enabled'),
   sendNativeMessage:async (host,msg)=>{assert.equal(host,'com.ioant.clip.capture');assert.equal(JSON.stringify(msg),'{"version":1,"action":"ping"}');count++;}},
  tabs:{onActivated:event('tab')},
  alarms:{onAlarm:event('alarm'),get:async()=>alarm,create:async(name,opts)=>{assert.equal(name,'clip-connection');assert.equal(opts.periodInMinutes,1);alarm={name};}}
 }
});
vm.runInContext(fs.readFileSync(path.join(__dirname,'../BrowserExtension/Background/connection.js'),'utf8'),ctx);
const flush = ()=>new Promise(resolve=>setImmediate(resolve));
(async()=>{
 await flush(); assert.equal(count,1); assert.ok(alarm);
 events.tab(); await flush(); assert.equal(count,1);
 events.enabled(); await flush(); assert.equal(count,2);
 now+=60000; events.alarm({name:'other'}); await flush(); assert.equal(count,2);
 events.alarm({name:'clip-connection'}); await flush(); assert.equal(count,3);
 events.startup(); await flush(); assert.equal(count,4);
 console.log('PASS: re-enable, startup, periodic local ping, tab debounce');
})().catch(e=>{console.error(e);process.exitCode=1;});
