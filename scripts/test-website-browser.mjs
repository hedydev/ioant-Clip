import { spawn, spawnSync } from "node:child_process";
import { createServer } from "node:http";
import { mkdtemp, readFile, writeFile, mkdir, rm, access, stat } from "node:fs/promises";
import { tmpdir } from "node:os";
import { resolve, join, dirname, extname, sep } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const dist = join(root, "Website", "dist");
const zip = join(dist, "clip-website.zip");
const chrome = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
if (typeof WebSocket !== "function") throw new Error("Node runtime lacks native WebSocket support (Node 22+ required)");
await access(chrome);
await access(zip);
const work = await mkdtemp(join(tmpdir(), "clip-website-browser-"));
let server, child, socket;
const pause = ms => new Promise(r => setTimeout(r, ms));
const mime = {".html":"text/html; charset=utf-8", ".css":"text/css; charset=utf-8", ".svg":"image/svg+xml", ".json":"application/json", ".xml":"application/xml", ".txt":"text/plain; charset=utf-8"};
const assert = (ok, message) => { if (!ok) throw new Error(message); };
try {
  const result = spawnSync("/usr/bin/unzip", ["-q", zip, "-d", work], {encoding:"utf8"});
  assert(result.status === 0, "Cannot unpack package: " + result.stderr);
  const site = join(work, "clip-website");
  server = createServer(async (req, res) => {
    try {
      const path = decodeURIComponent(new URL(req.url,"http://localhost").pathname);
      let file = resolve(site, "." + path);
      if (file !== site && !file.startsWith(site + sep)) {res.writeHead(403);res.end();return;}
      if ((await stat(file)).isDirectory()) file = join(file,"index.html");
      const bytes = await readFile(file);
      res.writeHead(200,{"Content-Type":mime[extname(file)] || "application/octet-stream","Cache-Control":"no-store"});
      res.end(bytes);
    } catch {res.writeHead(404);res.end("Not found");}
  });
  await new Promise((ok,fail)=>{server.once("error",fail);server.listen(0,"127.0.0.1",ok);});
  const origin = "http://127.0.0.1:" + server.address().port;
  const profile = join(work,"profile");
  child = spawn(chrome, ["--headless","--no-first-run","--no-default-browser-check","--disable-background-networking","--disable-sync","--disable-extensions","--disable-component-update","--remote-debugging-address=127.0.0.1","--remote-debugging-port=0","--user-data-dir="+profile,"about:blank"], {stdio:"ignore"});
  let launchError;
  child.once("error",e=>{launchError=e;});
  let port;
  for(let i=0;i<100;i++){
    if(launchError)throw launchError;
    if(child.exitCode!==null)throw new Error("Headless Chrome exited early");
    try{port=Number((await readFile(join(profile,"DevToolsActivePort"),"utf8")).split("\n")[0]);if(port>0)break;}catch{}
    await pause(100);
  }
  assert(port>0,"Chrome DevTools port unavailable");
  const targets = await (await fetch("http://127.0.0.1:"+port+"/json/list")).json();
  const page = targets.find(x=>x.type==="page");
  assert(page?.webSocketDebuggerUrl,"No headless page target");
  socket = new WebSocket(page.webSocketDebuggerUrl);
  await new Promise((ok,fail)=>{const timer=setTimeout(()=>fail(new Error("CDP connection timeout")),5000);socket.addEventListener("open",()=>{clearTimeout(timer);ok();},{once:true});socket.addEventListener("error",()=>{clearTimeout(timer);fail(new Error("CDP connection error"));},{once:true});});
  let id=0;
  const pending = new Map();
  socket.addEventListener("message",ev=>{const msg=JSON.parse(ev.data);if(!msg.id||!pending.has(msg.id))return;const cb=pending.get(msg.id);pending.delete(msg.id);clearTimeout(cb.timer);msg.error?cb.reject(new Error(JSON.stringify(msg.error))):cb.resolve(msg.result);});
  function cdp(method,params={}){
    return new Promise((resolve,reject)=>{const seq=++id;const timer=setTimeout(()=>{pending.delete(seq);reject(new Error("CDP timeout: "+method));},8000);pending.set(seq,{resolve,reject,timer});socket.send(JSON.stringify({id:seq,method,params}));});
  }
  async function evaluate(expression){
    const r=await cdp("Runtime.evaluate",{expression,returnByValue:true,awaitPromise:true});
    if(r.exceptionDetails)throw new Error("Page JS error: "+JSON.stringify(r.exceptionDetails));
    return r.result.value;
  }
  await cdp("Page.enable");
  const screenshots=join(dist,"website-preview");
  await mkdir(screenshots,{recursive:true});
  const locales=["en","zh-Hans","zh-Hant","ja","ko"];
  const pages=["","pricing.html","downloads.html","support.html","privacy.html","terms.html","changelog.html","guide"];
  let checked=0, demos=0;
  for(const width of [375,768,1440]){
    const height=width===1440?1000:900;
    await cdp("Emulation.setDeviceMetricsOverride",{width,height,deviceScaleFactor:1,mobile:false});
    for(const locale of locales){
      const prefix=locale==="en"?"/":"/"+locale+"/";
      for(const path of pages){
        const url=origin+(path==="guide"?"/guide/"+locale+".html":prefix+path);
        const nav=await cdp("Page.navigate",{url});
        assert(!nav.errorText,"Navigation failure "+url);
        let ready=false;
        for(let i=0;i<80;i++){
          try{ready=await evaluate("location.href==="+JSON.stringify(url)+" && document.readyState==='complete'");}catch{}
          if(ready)break;
          await pause(50);
        }
        assert(ready,"Page did not load: "+url);
        const info=await evaluate("(async()=>{await document.fonts.ready;return {lang:document.documentElement.lang,viewport:innerWidth,width:document.documentElement.clientWidth,scroll:document.documentElement.scrollWidth,images:[...document.images].every(i=>i.complete&&i.naturalWidth>0),nav:document.querySelectorAll('.locale-nav a').length,current:document.querySelector('.locale-nav [aria-current=page]')?.getAttribute('lang'),title:document.title}})()");
        const label=locale+"/"+(path||"index.html")+" @ "+width;
        assert(info.lang===locale && info.current===locale && info.nav===5 && info.images && info.title && info.viewport===width && info.width<=width && info.width>=width-24,"Page metadata/assets failure "+label+" "+JSON.stringify(info));
        assert(info.scroll<=info.width+1,"Horizontal overflow "+label+" "+JSON.stringify(info));
        if(path==="guide"){
          const guideOK=await evaluate("(()=>{const g=document.querySelector('main.guide-content');const nav=document.querySelector('body>header nav');const a=nav?.querySelector('[aria-current=page]');return !!g&&g.querySelectorAll('section[data-for]').length===9&&[...g.querySelectorAll('section[data-for]')].every(s=>getComputedStyle(s).display!=='none')&&!!a&&a.getAttribute('href')==='/guide/'+document.documentElement.lang+'.html'&&!!document.querySelector('body>footer .brand')&&getComputedStyle(document.body).backgroundColor==='rgb(248, 250, 249)'})()");
          assert(guideOK,"Guide website shell failure "+label);
        }
        if(path==="support.html"){
          const ok=await evaluate("(()=>{const list=[...document.querySelectorAll(\'details\')]; if(list.length!==9)return false;list[0].querySelector(\'summary\').click();return list[0].open && document.documentElement.scrollWidth<=document.documentElement.clientWidth+1})()");
          assert(ok,"FAQ interaction failed "+label);
        }
        checked++;
        if(!path){
          const featuresOK=await evaluate("(()=>{const names=['copy','browser','screenshot','organize','media','sync','export'];return names.every(n=>{const e=document.getElementById('feature-'+n);return e&&e.getBoundingClientRect().width>0&&e.querySelector('h3')?.textContent.trim()&&e.querySelector('p')?.textContent.trim()})&&document.querySelectorAll('.feature-grid .feature').length===7})()");
          assert(featuresOK,"Core feature coverage failure "+label);
          const previewOK=await evaluate("(()=>{const w=document.querySelector('[data-preview=clip-main]');const cols=w?.querySelector('.app-columns');const r=w?.getBoundingClientRect();const art=['rich','table','svg','code'].every(k=>{const e=w?.querySelector('[data-format='+k+']');return e&&e.getBoundingClientRect().width>0&&e.getBoundingClientRect().height>0});return !!w&&!!cols&&r.width>0&&r.right<=document.documentElement.clientWidth+1&&cols.scrollWidth<=cols.clientWidth+1&&!!w.querySelector('.clip-row.selected')&&w.querySelectorAll('.clip-row').length===5&&w.querySelectorAll('.reader-tabs span').length===3&&getComputedStyle(w).getPropertyValue('--violet').trim()==='#8059c5'&&art&&!w.querySelector('input,button,a')})()");
          assert(previewOK,"Static purple app preview failure "+label);
          demos++;
          if((locale==="en"||locale==="zh-Hans")&&(width===375||width===1440)){
            const image=await cdp("Page.captureScreenshot",{format:"png",captureBeyondViewport:false});
            await writeFile(join(screenshots,locale+"-"+width+".png"),Buffer.from(image.data,"base64"));
          }
        }
      }
    }
    console.log("BROWSER_WIDTH_PASS",width,"pages="+(locales.length*pages.length));
  }
  console.log("BROWSER_ACCEPTANCE_PASS pages="+checked+" product_previews="+demos);
  console.log("SCREENSHOTS="+screenshots);
} finally {
  if(socket)socket.close();
  if(child&&child.exitCode===null){
    child.kill("SIGTERM");
    for(let i=0;i<40&&child.exitCode===null;i++)await pause(50);
    if(child.exitCode===null)child.kill("SIGKILL");
  }
  if(server)await new Promise(r=>server.close(r));
  await rm(work,{recursive:true,force:true});
}
