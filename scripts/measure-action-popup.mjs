import {spawn,execFileSync} from "node:child_process";
import {mkdtemp, cp, readFile, writeFile, rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join, resolve, dirname} from "node:path";
import {fileURLToPath} from "node:url";
const root=resolve(dirname(fileURLToPath(import.meta.url)),"..");
const chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
const modeArg=process.argv.slice(2);
if(modeArg.length>1||(modeArg.length===1&&modeArg[0]!=="--loading-page-voter"))throw Error("Unknown fixture option");
const featureFlags=modeArg.length?["--enable-features=PMLoadingPageVoter"]:[];
console.log("POPUP_CHROMIUM_FIXTURE_MODE",modeArg.length?"loading-page-voter":"default");
const work=await mkdtemp(join(tmpdir(),"clip-popup-perf-"));
const pause=ms=>new Promise(r=>setTimeout(r,ms));
let child, seq=0, buffer="", dead=false;
const pending=new Map(), targets=new Map();
const assert=(ok,msg)=>{if(!ok)throw Error(msg)};
let workerSession;
try{
  const ext=join(work,"extension"), profile=join(work,"profile");
  await cp(join(root,"BrowserExtension"),ext,{recursive:true});
  const m=JSON.parse(await readFile(join(ext,"manifest.json"),"utf8"));
  // Use a different ID, never call the actual native host or write Clip data.
  delete m.key;
  m.permissions=m.permissions.filter(p=>p!=="nativeMessaging");
  // Simulate worker connection delay; run the genuine popup document and JS.
  await writeFile(join(ext,"manifest.json"),JSON.stringify(m));
  const baseline=execFileSync("git",["show","9429007b41bf16f7da86d28897902285b0b2536f:BrowserExtension/Popup/popup.js"],{cwd:root,encoding:"utf8"});
  const baselineHTML=execFileSync("git",["show","9429007b41bf16f7da86d28897902285b0b2536f:BrowserExtension/Popup/popup.html"],{cwd:root,encoding:"utf8"});
  const html=await readFile(join(ext,"Popup/popup.html"),"utf8");
  // Three matched popup documents: old startup, new startup, static control.
  await writeFile(join(ext,"Popup/baseline.js"),baseline);
  await writeFile(join(ext,"Popup/baseline.html"),baselineHTML.replace('src="popup.js"','src="baseline.js"'));
  await writeFile(join(ext,"Popup/static.html"),html.replace(/<script\b[^>]*><\/script>/g,"").replace('data-ready="pending"','data-ready="ready"'));
  await writeFile(join(ext,"Background/connection.js"),'chrome.runtime.onMessage.addListener((m,s,reply)=>{if(!["clip-connection-status","clip-check-connection"].includes(m.type))return false;setTimeout(()=>reply({ok:true,state:"reachable",appState:"available",language:"zh-Hans"}),2500);return true;});\n');
  child=spawn(chrome,["--headless","--no-first-run","--no-default-browser-check","--disable-background-networking","--disable-sync","--disable-component-update","--enable-unsafe-extension-debugging","--remote-debugging-pipe","--user-data-dir="+profile,...featureFlags,"about:blank"],{stdio:["ignore","ignore","ignore","pipe","pipe"]});
  child.on("exit",()=>{dead=true;for(const p of pending.values()){clearTimeout(p.timer);p.reject(Error("Chrome exited"));}pending.clear()});
  child.on("error",e=>{dead=true;for(const p of pending.values()){clearTimeout(p.timer);p.reject(e)}pending.clear()});
  child.stdio[4].on("data",bytes=>{
    buffer+=bytes.toString("utf8");let end;
    while((end=buffer.indexOf("\0"))>=0){
      const line=buffer.slice(0,end);buffer=buffer.slice(end+1);if(!line)continue;
      const msg=JSON.parse(line);
      if(msg.id&&pending.has(msg.id)){const p=pending.get(msg.id);pending.delete(msg.id);clearTimeout(p.timer);msg.error?p.reject(Error(msg.error.message)):p.resolve(msg.result);}
      if(msg.method==="Target.targetCreated"||msg.method==="Target.targetInfoChanged")targets.set(msg.params.targetInfo.targetId,msg.params.targetInfo);
      if(msg.method==="Target.targetDestroyed")targets.delete(msg.params.targetId);
    }
  });
  function send(method,params={},sessionId){
    return new Promise((resolve,reject)=>{
      if(dead){reject(Error("Chrome unavailable"));return}
      const id=++seq,timer=setTimeout(()=>{pending.delete(id);reject(Error("CDP timeout: "+method))},8000);
      pending.set(id,{resolve,reject,timer});child.stdio[3].write(JSON.stringify({id,method,params,...(sessionId?{sessionId}:{})})+"\0");
    });
  }
  async function evaluate(sessionId,expression){
    const r=await send("Runtime.evaluate",{expression,returnByValue:true,awaitPromise:true},sessionId);
    if(r.exceptionDetails)throw Error("JS exception: "+(r.exceptionDetails.exception?.description||r.exceptionDetails.text));
    return r.result.value;
  }
  await send("Browser.getVersion");
  await send("Target.setDiscoverTargets",{discover:true});
  const loaded=await send("Extensions.loadUnpacked",{path:ext});
  console.log("ISOLATED_EXTENSION_LOADED",loaded.id);
  const origin="chrome-extension://"+loaded.id;
  let worker;
  for(let i=0;i<60;i++){const r=await send("Target.getTargets");worker=r.targetInfos.find(x=>x.type==="service_worker"&&x.url.startsWith(origin));if(worker)break;await pause(50)}
  assert(worker,"Fixture extension worker not running");
  workerSession=(await send("Target.attachToTarget",{targetId:worker.targetId,flatten:true})).sessionId;
  const samples=[];
  const order=["baseline","popup","static","popup","baseline","static","baseline","popup"];
  for(let i=0;i<order.length;i++){
    const mode=order[i], popupPath="/Popup/"+mode+".html";
    await evaluate(workerSession,"chrome.action.setPopup({popup:"+JSON.stringify(popupPath.slice(1))+"}).then(()=>true)");
    const start=performance.now(), openedAt=Date.now();
    // Runtime command stays pending until Chromium has opened the action popup.
    // Observe its real extension view independently of command completion.
    let openError;
    const opening=evaluate(workerSession,"chrome.action.openPopup().then(()=>true)").catch(e=>{openError=e;return false});
    let popup;
    for(let k=0;k<100;k++){
      if(openError)throw openError;
      const r=await send("Target.getTargets");
      popup=r.targetInfos.find(x=>x.url===origin+popupPath);
      if(popup)break;
      await pause(25);
    }
    assert(popup,"No actual action popup target");
    const targetMs=Math.round(performance.now()-start);
    const ps=(await send("Target.attachToTarget",{targetId:popup.targetId,flatten:true})).sessionId;
    let state;
    for(let k=0;k<80;k++){
      try {
        state=await evaluate(ps,"({ready:document.documentElement?.dataset.ready, buttons:document.querySelectorAll('.actions button').length, origin:Math.round(performance.timeOrigin), marks:performance.getEntriesByType('mark').map(x=>({name:x.name,ms:Math.round(x.startTime)})), paint:performance.getEntriesByType('paint').map(x=>({name:x.name,ms:Math.round(x.startTime)})), nav:performance.getEntriesByType('navigation').map(x=>({dom:Math.round(x.domContentLoadedEventEnd),response:Math.round(x.responseStart),load:Math.round(x.loadEventEnd)})), connection:document.querySelector('#connection')?.dataset.i18n})");
      } catch {await pause(20);continue;}
      if(state.ready==="ready"&&state.buttons===3)break;await pause(20);
    }
    const elapsed=Math.round(performance.now()-start);
    assert(state.ready==="ready"&&state.buttons===3,"Menu failed to initialize");
    assert(await opening,"Chrome did not complete openPopup");
    const mark=state.marks?.find(x=>x.name==="clip-menu-ready");
    samples.push({mode,targetMs,menuMs:elapsed,navigationStartFromOpen:state.origin-openedAt,readyMarkFromOpen:mark?state.origin-openedAt+mark.ms:null,...state});
    console.log("ACTION_POPUP_SAMPLE",i+1,JSON.stringify(samples.at(-1)));
    await evaluate(ps,"window.close(); true").catch(()=>{});
    await pause(150);
  }
  console.log("ACTION_POPUP_TIMING",JSON.stringify(samples));
  for(const mode of ["baseline","popup","static"]){
    const items=samples.filter(x=>x.mode===mode);
    console.log("POPUP_COMPARE",mode,JSON.stringify({menuMs:items.map(x=>x.menuMs),targetMs:items.map(x=>x.targetMs),readyMarkFromOpen:items.map(x=>x.readyMarkFromOpen)}));
  }
  // A cold start exceeding the threshold is an observed performance issue, not a claim
  // that the page itself is responsible. Report it without aborting other diagnostics.
  console.log("ACTION_POPUP_MEASUREMENT_COMPLETE");
}catch(e){console.error("POPUP_MEASUREMENT_BLOCKED",String(e));process.exitCode=1;}
finally{
  if(child&&!dead){
    child.kill("SIGTERM");
    for(let i=0;i<40&&!dead;i++)await pause(100);
    if(!dead)child.kill("SIGKILL");
  }
  if(child&&!dead)await pause(500);
  // Delete only the owned temporary profile after process exit.
  if(!child||dead)await rm(work,{recursive:true,force:true});
  else console.error("Owned temporary browser did not exit; preserving fixture directory");
}
