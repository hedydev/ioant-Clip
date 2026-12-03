// Periodic health checks are independent of popup creation.
// Waking a worker, changing tabs or opening the popup never launches a host.
const alarmName = 'clip-connection';
const cacheKey = 'clip.connection.v1';
let pending = null;
let lastAttempt = -Infinity;
async function ensureAlarm() {
  try {
    if (!await chrome.alarms.get(alarmName)) await chrome.alarms.create(alarmName, {delayInMinutes:0.5,periodInMinutes:1});
  } catch {}
}
function ping(force = false) {
  if (pending) return pending;
  if (!force && Date.now()-lastAttempt < 30000) return Promise.resolve(null);
  lastAttempt=Date.now();
  const unavailable={ok:false,state:'unavailable'};
  pending=Promise.resolve().then(()=>chrome.runtime.sendNativeMessage('com.ioant.clip.capture',{version:1,action:'ping'}))
    .catch(()=>unavailable)
    .then(async reply=>{
      const ok=reply?.ok===true && reply?.state==='reachable';
      const value={ok,state:ok?'reachable':'unavailable',appState:['available','missing','invalid'].includes(reply?.appState)?reply.appState:'unknown'};
      if (['en','zh-Hans','zh-Hant','ja','ko'].includes(reply?.language)) value.language=reply.language;
      try { await chrome.storage.local.set({[cacheKey]:{at:Date.now(),reply:value}}); } catch {}
      return value;
    }).finally(()=>{pending=null;});
  return pending;
}
function schedule(){void ensureAlarm();}
chrome.runtime.onInstalled.addListener(schedule);
chrome.runtime.onStartup.addListener(schedule);
chrome.runtime.onEnabled?.addListener(schedule);
chrome.alarms.onAlarm.addListener(alarm=>{if(alarm.name===alarmName)void ping();});
chrome.runtime.onMessage.addListener((message,sender,sendResponse)=>{
  if(sender.id!==chrome.runtime.id||sender.tab||message?.type!=='clip-check-connection'||message.version!==1)return false;
  ping(true).then(sendResponse,()=>sendResponse({ok:false,state:'unavailable'}));
  return true;
});
void ensureAlarm();
