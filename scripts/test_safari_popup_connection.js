const assert=require('node:assert/strict');
const fs=require('node:fs'), vm=require('node:vm'), path=require('node:path');
const source=fs.readFileSync(path.join(__dirname,'../BrowserExtension/Popup/popup.js'),'utf8');
async function run(reply, expected, state) {
  const buttons=Object.fromEntries(['viewport','page','selection','refresh-connection'].map(k=>[k,{addEventListener(e,h){this[e]=h}}]));
  const elements={...buttons,connection:{dataset:{}},status:{dataset:{}}};
  let init, timeout, calls=0;
  const context=vm.createContext({
    document:{documentElement:{dataset:{transport:'safari',ready:'pending'}},querySelector:s=>elements[s.slice(1)],querySelectorAll:()=>[buttons.page,buttons.selection,buttons.viewport]},
    chrome:{tabs:{captureVisibleTab(){}},runtime:{sendNativeMessage:async(_,m)=>{assert.equal(m.action,'ping');calls++;if(reply==='timeout')return new Promise(()=>{});if(reply==='throw')throw Error('transport');return reply;}}},
    message:key=>key+' localized',localizePopup(){},applyAppLanguage:async()=>true,
    requestAnimationFrame(){},setTimeout(cb,ms){if(ms===250)init=cb;else if(ms===8000)timeout=cb;return ms;},clearTimeout(){}
  });
  vm.runInContext(source,context);
  assert.equal(context.document.documentElement.dataset.ready,'ready');
  assert.equal(calls,0);
  init();await new Promise(resolve=>setImmediate(resolve));
  if(reply==='timeout'){timeout();await new Promise(resolve=>setImmediate(resolve));}
  assert.equal(calls,1);
  assert.equal(elements.connection.dataset.i18n,expected);
  assert.equal(elements.connection.dataset.state,state);
  assert.equal(buttons.page.disabled,false);
}
(async()=>{
 await run({ok:true,state:'reachable',captureReady:true},'status_safari_ready','success');
 await run({ok:true,state:'reachable'},'status_safari_unverified','warning');
 await run({ok:false,error:'error_native'},'status_safari_error','error');
 await run('timeout','status_safari_unverified','warning');
 await run('throw','status_safari_unverified','warning');
 console.log('PASS: Safari verified inbox, old response, explicit error, timeout and transport failure; actions remain available');
})().catch(e=>{console.error(e);process.exitCode=1});
