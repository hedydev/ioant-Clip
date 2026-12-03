// Local-only presence evidence. No page URLs, tab data, capture or launch.
// One worker-owned probe serves both presence events and popup status.
const alarmName = 'clip-connection';
const cacheMs = 15000;
const intervalMs = 30000;
let lastAttempt = -Infinity;
let cached = null;
let pending = null;
function ping(force = false, forPopup = false) {
  if (pending) return pending;
  const now = Date.now();
  if (forPopup && cached && now - cached.at < cacheMs) return Promise.resolve(cached.reply);
  if (!force && !forPopup && now - lastAttempt < intervalMs) return Promise.resolve(null);
  lastAttempt = now;
  const unavailable = {ok:false, state:'unavailable'};
  pending = Promise.resolve().then(() =>
    chrome.runtime.sendNativeMessage('com.ioant.clip.capture', {version:1, action:'ping'}))
    .catch(() => unavailable)
    .then(reply => {
      const value = reply && typeof reply === 'object' ? reply : unavailable;
      cached = {at:Date.now(), reply:value};
      return value;
    })
    .finally(() => { pending = null; });
  return pending;
}
async function ensureAlarm() {
  try {
    if (!await chrome.alarms.get(alarmName)) await chrome.alarms.create(alarmName, {periodInMinutes:1});
  } catch {}
}
function connectedEvent() { void ensureAlarm(); void ping(true); }
chrome.runtime.onInstalled.addListener(connectedEvent);
chrome.runtime.onStartup.addListener(connectedEvent);
chrome.runtime.onEnabled?.addListener(connectedEvent);
chrome.alarms.onAlarm.addListener(alarm => { if (alarm.name === alarmName) void ping(); });
chrome.tabs.onActivated.addListener(() => { void ping(); });
chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  if (sender.id !== chrome.runtime.id || sender.tab || message?.type !== 'clip-connection-status' || message.version !== 1) return false;
  ping(false, true).then(sendResponse, () => sendResponse({ok:false,state:'unavailable'}));
  return true;
});
void ensureAlarm();
void ping();
