const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const base = path.join(__dirname, '../BrowserExtension');
const buttons = Object.fromEntries(['viewport','page','selection'].map(name => [
  name, {addEventListener(event, handler) { this[event] = handler; }}
]));
const status = {dataset:{}};
const elements = {...buttons,status};
const sample = {version:1,html:'<p>Fixture</p>',text:'Fixture',mode:'page'};
const tab = {id:7,windowId:1,url:'https://example.com/'};
let injectedResult, browserFailure = false, nativeFailure = false, queued, expectedMode = 'page', sent = 0;
let screenshot = {version:1,html:'<img>',text:'Screenshot',mode:'viewport'};
const context = vm.createContext({
  document:{
    querySelector: selector => {assert.ok(elements[selector.slice(1)], selector);return elements[selector.slice(1)];},
    querySelectorAll: selector => selector === 'button' ? Object.values(buttons) : []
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
    runtime:{sendNativeMessage:async(_,message)=>{
      if(message.action==='ping') return {ok:true};
      assert.equal(message.action,'capture');
      sent++;
      if(nativeFailure) throw Error('error_native');
      queued=message.capture;
      return {ok:true,state:'queued'};
    }}
  },
  capture(){},viewportCapture(meta,image){assert.equal(meta.sourceURL,tab.url);assert.ok(image.startsWith('data:image/png'));return screenshot;},
  localizePopup(){},message:key=>key,localizedError:error=>error.message,
  setTimeout:()=>{}
});
vm.runInContext(fs.readFileSync(path.join(base,'Popup/popup.js'),'utf8'),context);
async function check(){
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
  assert.ok(Object.values(buttons).every(button=>!button.disabled));
  console.log('PASS: all three modes queue directly; errors, partial capture and duplicate-click guard verified');
}
check().catch(error=>{console.error(error);process.exitCode=1;});
