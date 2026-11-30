// Local-only presence evidence. No page URLs, tab data, capture or launch.
const alarmName = 'clip-connection';
let lastAttempt = -Infinity;
let pending = false;
async function ping(force = false) {
  if (pending || (!force && Date.now() - lastAttempt < 30000)) return;
  lastAttempt = Date.now();
  pending = true;
  try {
    await chrome.runtime.sendNativeMessage('com.ioant.clip.capture', {version:1, action:'ping'});
  } catch {} finally { pending = false; }
}
async function ensureAlarm() {
  try {
    if (!await chrome.alarms.get(alarmName)) await chrome.alarms.create(alarmName, {periodInMinutes:1});
  } catch {}
}
function connectedEvent() { void ensureAlarm(); void ping(true); }
chrome.runtime.onInstalled.addListener(connectedEvent);
chrome.runtime.onStartup.addListener(connectedEvent);
// Chrome 155+ fires on re-enable. Older Chrome wakes on tab activation.
chrome.runtime.onEnabled?.addListener(connectedEvent);
chrome.alarms.onAlarm.addListener(alarm => { if (alarm.name === alarmName) void ping(); });
chrome.tabs.onActivated.addListener(() => { void ping(); });
void ensureAlarm();
void ping();
