if (typeof document !== 'undefined') {
  const status = document.querySelector('#status');
  const buttons = Array.from(document.querySelectorAll('.actions button'));
  const viewportButton = document.querySelector('#viewport');
  const connection = document.querySelector('#connection');
  const refresh = document.querySelector('#refresh-connection');
  const safari = document.documentElement.dataset.transport === 'safari';
  let connectionRequest = 0;
  let checking = false;
  let busy = false;
  function connectionStatus(key, state = '') {
    connection.dataset.i18n = key;
    connection.dataset.state = state;
    const text = message(key);
    if (text !== key) connection.textContent = text;
    else if (safari) connection.textContent = ({status_safari_ready:'Capture service ready',status_safari_checking:'Checking capture service…',status_safari_unverified:'Capture service not confirmed',status_safari_error:'Capture service unavailable'})[key] || connection.textContent;
  }
  function applyConnection(reply) {
    if (safari) {
      if (reply?.ok && reply.state === 'reachable' && reply.captureReady === true)
        return connectionStatus('status_safari_ready','success');
      if (reply?.ok === false) return connectionStatus('status_safari_error','error');
      return connectionStatus('status_safari_unverified','warning');
    }
    if (!reply?.ok || reply.state !== 'reachable') return connectionStatus('status_bridge_unavailable', 'error');
    if (reply.appState === 'available') return connectionStatus('status_app_available', 'success');
    if (reply.appState === 'missing' || reply.appState === 'invalid') return connectionStatus('status_app_target_missing', 'error');
    connectionStatus('status_bridge_reachable');
  }
  function showStatus(text, state = '') { status.textContent = text; status.dataset.state = state; }
  function updateCapabilities(localize = true) {
    let canScreenshot = false;
    try { canScreenshot = typeof chrome.tabs?.captureVisibleTab === 'function'; } catch {}
    buttons.forEach(button => button.disabled = busy);
    viewportButton.disabled = busy || !canScreenshot;
    if (localize) viewportButton.title = canScreenshot ? '' : message('error_viewport_unavailable');
  }
  const scripts = new Map();
  function loadEngine(mode) {
    const source = mode === 'viewport' ? '../CaptureEngine/viewport.js' : '../CaptureEngine/injected.js';
    if (!scripts.has(source)) {
      const pending = new Promise((resolve, reject) => {
        const script = document.createElement('script');
        script.src = source;
        script.onload = resolve;
        script.onerror = () => reject(new Error('error_capture'));
        document.head.appendChild(script);
      }).catch(error => { scripts.delete(source); throw error; });
      scripts.set(source, pending);
    }
    return scripts.get(source);
  }
  async function save(mode) {
    if (busy) return;
    document.documentElement.dataset.ready = 'ready';
    busy = true;
    updateCapabilities();
    showStatus(message('status_capturing'));
    try {
      await loadEngine(mode);
      const [tab] = await chrome.tabs.query({active:true,currentWindow:true});
      if (!tab?.id) throw new Error('error_no_tab');
      let data;
      if (mode === 'viewport') {
        if (typeof chrome.tabs.captureVisibleTab !== 'function') throw new Error('error_viewport_unavailable');
        const [meta] = await chrome.scripting.executeScript({target:{tabId:tab.id},func:()=>({title:document.title,sourceURL:location.href,width:window.innerWidth})});
        const [before] = await chrome.tabs.query({active:true,windowId:tab.windowId});
        if (before?.id !== tab.id || before.url !== tab.url) throw new Error('error_tab_changed');
        const image = await chrome.tabs.captureVisibleTab(tab.windowId,{format:'png'});
        const [after] = await chrome.tabs.query({active:true,windowId:tab.windowId});
        if (after?.id !== tab.id || after.url !== tab.url) throw new Error('error_tab_changed');
        data = viewportCapture(meta?.result,image);
      } else {
        let response;
        try {
          [response] = await chrome.scripting.executeScript({
            target:{tabId:tab.id},func:capture,args:[mode,{returnOutcome:true}]
          });
        } catch {
          throw new Error('error_capture_tab');
        }
        const result = response?.result;
        if (result?.error) throw new Error(result.error);
        if (!result?.capture) throw new Error('error_capture_result');
        data = result.capture;
      }
      let resultMessage, state = 'success';
      try {
        const reply = await chrome.runtime.sendNativeMessage('com.ioant.clip.capture', {version:1, action:'capture', capture:data});
        if (!reply?.ok || reply.state !== 'queued') throw new Error(reply?.error || 'error_native');
        resultMessage = reply.opened ? message('status_sent') : message('status_queued');
        ++connectionRequest;
        applyConnection({ok:true,state:'reachable',captureReady:safari,appState:reply.opened?'available':'unknown'});
      } catch(error) {
        state = 'error';
        ++connectionRequest;
        connectionStatus(safari?'status_safari_unverified':'status_bridge_unavailable',safari?'warning':'error');
        resultMessage = [message('status_import_unconfirmed'), localizedError(error, 'error_native')].join('\n');
      }
      showStatus([resultMessage, data.truncated ? message('status_partial') : ''].filter(Boolean).join('\n'), state === 'success' && data.truncated ? '' : state);
    } catch(error) { showStatus(localizedError(error), 'error'); }
    finally { busy = false; updateCapabilities(); }
  }
  document.querySelector('#viewport').addEventListener('click', () => save('viewport'));
  document.querySelector('#page').addEventListener('click', () => save('page'));
  document.querySelector('#selection').addEventListener('click', () => save('selection'));
  // The static HTML already has complete labels and all three actions.
  // Reveal immediately after binding; reserve RAF and timers only for optional work.
  // Actions are bound and usable now. No synchronous extension API calls,
  // locale lookup, animation frame or timer gates menu readiness.
  document.documentElement.dataset.ready = 'ready';
  if (typeof performance !== 'undefined') performance.mark('clip-menu-ready');
  // Chromium popup open is a cache read, not a worker wake-up or native probe.
  async function applyCached(entry) {
    const request=++connectionRequest;
    const age=Date.now()-Number(entry?.at);
    if(age>=0&&age<=90000&&entry?.reply)applyConnection(entry.reply);
    else connectionStatus('status_bridge_unavailable');
    if(entry?.reply?.language&&request===connectionRequest)await applyAppLanguage(entry.reply.language,document);
  }
  async function readCache() {
    try {
      const values=await chrome.storage.local.get('clip.connection.v1');
      if(!connectionRequest)await applyCached(values['clip.connection.v1']);
    } catch { if(!connectionRequest)connectionStatus('status_bridge_unavailable'); }
  }
  async function checkConnection() {
    if(checking)return;
    checking=true;
    const request=++connectionRequest;
    refresh.disabled=true;
    connectionStatus(safari?'status_safari_checking':'status_bridge_checking');
    let timeout;
    try {
      const reply=await Promise.race([
        Promise.resolve().then(()=>safari
          ?chrome.runtime.sendNativeMessage('com.ioant.clip.capture',{version:1,action:'ping'})
          :chrome.runtime.sendMessage({type:'clip-check-connection',version:1})),
        new Promise(resolve=>{timeout=setTimeout(()=>resolve(null),safari?8000:3000);})
      ]);
      if(request!==connectionRequest)return;
      applyConnection(reply);
      if(reply?.ok&&reply.language)await applyAppLanguage(reply.language,document);
    } catch {if(request===connectionRequest)connectionStatus(safari?'status_safari_unverified':'status_bridge_unavailable',safari?'warning':'error');}
    finally {clearTimeout(timeout);checking=false;refresh.disabled=false;}
  }
  refresh.addEventListener('click',()=>{void checkConnection();});
  let initialized=false;
  const initialize=()=>{
    if(initialized)return;
    initialized=true;
    clearTimeout(fallback);
    if(typeof performance!=='undefined')performance.mark('clip-optional-init');
    try{localizePopup(document);}catch{}
    updateCapabilities();
    if(safari){if(!connectionRequest)void checkConnection();return;}
    void readCache();
    try {
      chrome.storage.onChanged.addListener((changes,area)=>{
        if(area==='local'&&changes['clip.connection.v1']&&!checking&&!busy)void applyCached(changes['clip.connection.v1'].newValue);
      });
    }catch{}
  };
  const fallback=setTimeout(initialize,250);
  requestAnimationFrame(()=>requestAnimationFrame(()=>setTimeout(initialize,0)));

}
