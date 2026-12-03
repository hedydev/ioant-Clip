const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const base = path.join(__dirname, '../BrowserExtension');
const buttons = Object.fromEntries(['viewport','page','selection'].map(name => [
  name, {addEventListener(event, handler) { this[event] = handler; }}
]));
const status = {dataset:{}};
const connection = {dataset:{}};
const refresh={disabled:false,addEventListener(event,handler){this[event]=handler;}};
const elements={...buttons,status,connection,'refresh-connection':refresh};
const sample = {version:1,html:'<p>Fixture</p>',text:'Fixture',mode:'page'};
const tab = {id:7,windowId:1,url:'https://example.com/'};
let injectedResult, browserFailure = false, nativeFailure = false, queued, expectedMode = 'page', sent = 0;
let pingCount = 0, storageReads = 0, frames = [], timers = new Map(), timerID = 0, engineLoads = [], localeCalls = 0;
let screenshot = {version:1,html:'<img>',text:'Screenshot',mode:'viewport'};
const context = vm.createContext({
  document:{
    documentElement:{dataset:{transport:'chromium',ready:'pending'}},
    createElement: tag => { assert.equal(tag,'script'); return {}; },
    head:{appendChild: script => { engineLoads.push(script.src); script.onload(); }},
    querySelector: selector => {assert.ok(elements[selector.slice(1)], selector);return elements[selector.slice(1)];},
    querySelectorAll: selector => selector === '.actions button' ? Object.values(buttons) : []
  },
  chrome:{
    tabs:{query:async()=>[tab],captureVisibleTab:async()=> 'data:image/png;base64,fixture'},
    scripting:{executeScript:async request=>{
      assert.equal(request.target.tabId,7);
      if (!request.args) return [{result:{title:'Fixture',sourceURL:tab.url,width:100}}];
      assert.equal(request.args[0],expectedMode);
      assert.equal(request.args[1].returnOutcome,true);
      assert.equal(typeof request.func,'function');
      if (browserFailure) throw Error('Synthetic tab unavailable');
      return [{result:injectedResult}];
    }},
    storage:{local:{get:async key=>{assert.equal(key,'clip.connection.v1');storageReads++;return {};}},onChanged:{addListener:()=>{}}},
    runtime:{sendMessage:async message=>{assert.equal(message.type,'clip-check-connection');pingCount++;return new Promise(()=>{});},sendNativeMessage:async(_,message)=>{
      if(message.action==='ping') throw Error('Chromium popup must not launch native ping');
      assert.equal(message.action,'capture');
      sent++;
      if(nativeFailure) throw Error('error_native');
      queued=message.capture;
      return {ok:true,state:'queued'};
    }}
  },
  capture(){},viewportCapture(meta,image){assert.equal(meta.sourceURL,tab.url);assert.ok(image.startsWith('data:image/png'));return screenshot;},
  localizePopup(){localeCalls++;throw Error('simulated locale initialization failure');},message:key=>key==='status_bridge_checking'?'status_bridge_checking fixture':key==='status_bridge_unavailable'?'status_bridge_unavailable fixture':key,localizedError:error=>error.message,
  requestAnimationFrame: cb => { frames.push(cb); },
  setTimeout: (cb,delay) => {const id=++timerID;timers.set(id,{cb,delay});return id;}, clearTimeout:id=>timers.delete(id)
});
vm.runInContext(fs.readFileSync(path.join(base,'Popup/popup.js'),'utf8'),context);
async function check(){
  assert.equal(connection.textContent,undefined);
  assert.equal(context.document.documentElement.dataset.ready,'ready');
  assert.equal(localeCalls,0);
  assert.equal(pingCount,0);
  assert.deepEqual(engineLoads,[]);
  assert.ok(Object.values(buttons).every(button=>!button.disabled));
  assert.ok(Object.values(buttons).every(button=>typeof button.click==='function'));
  // Verify a real click is accepted BEFORE either frame or optional initialization.
  injectedResult={error:'error_empty'};
  await buttons.page.click();
  assert.equal(status.textContent,'error_empty');
  assert.equal(pingCount,0);
  frames.shift()(); // first frame: still no native work or localization
  assert.equal(pingCount,0);assert.equal(localeCalls,0);
  frames.shift()();
  assert.equal(pingCount,0);
  const initial=Array.from(timers).find(([,t])=>t.delay===0);
  assert.ok(initial);timers.delete(initial[0]);initial[1].cb();
  await Promise.resolve();await Promise.resolve();
  assert.equal(pingCount,0); // Popup open never sends a worker message.
  assert.equal(storageReads,1);
  assert.equal(localeCalls,1);
  assert.equal(context.document.documentElement.dataset.ready,'ready');
  assert.equal(connection.textContent,'status_bridge_unavailable fixture');
  refresh.click();await Promise.resolve();await Promise.resolve();
  assert.equal(pingCount,1); // Explicit refresh only.
  assert.equal(connection.textContent,'status_bridge_checking fixture');
  assert.ok(!Array.from(timers.values()).some(t=>t.delay===250));
  injectedResult={error:'error_empty'};
  await buttons.page.click();
  assert.equal(status.textContent,'error_empty');
  assert.equal(status.dataset.state,'error');
  assert.equal(sent,0);
  injectedResult=undefined;
  await buttons.page.click();
  assert.equal(status.textContent,'error_capture_result');
  browserFailure=true;
  await buttons.page.click();
  assert.equal(status.textContent,'error_capture_tab');
  assert.equal(sent,0);
  browserFailure=false;
  injectedResult={capture:sample};
  await Promise.all([buttons.page.click(),buttons.page.click()]);
  assert.equal(status.textContent,'status_queued');
  assert.equal(status.dataset.state,'success');
  assert.equal(queued,sample);
  assert.equal(sent,1);
  expectedMode='selection';
  injectedResult={capture:{...sample,mode:'selection',truncated:true}};
  await buttons.selection.click();
  assert.equal(queued.mode,'selection');
  assert.equal(status.textContent,'status_queued\nstatus_partial');
  await buttons.viewport.click();
  assert.equal(queued,screenshot);
  assert.equal(sent,3);
  nativeFailure=true;
  await buttons.viewport.click();
  assert.equal(status.textContent,'status_import_unconfirmed\nerror_native');
  assert.equal(status.dataset.state,'error');
  assert.equal(sent,4);
  const timeout=Array.from(timers.values()).find(t=>t.delay===3000);
  assert.ok(timeout);timeout.cb();
  await Promise.resolve();await Promise.resolve();await Promise.resolve();
  assert.equal(connection.textContent,'status_bridge_unavailable fixture');
  assert.ok(Object.values(buttons).every(button=>!button.disabled));
  assert.deepEqual(engineLoads,['../CaptureEngine/injected.js','../CaptureEngine/viewport.js']);
  console.log('PASS: zero startup native/worker calls, explicit refresh, lazy engines; all three modes queue directly; errors, partial capture and duplicate-click guard verified');
}
check().catch(error=>{console.error(error);process.exitCode=1;});
