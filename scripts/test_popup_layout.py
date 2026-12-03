"""Actual Chromium CSS geometry at provisional narrow width, all locales.
Uses a disposable profile, not the user's installed extension or browser.
"""
import pathlib, subprocess, tempfile, html, json, re
root=pathlib.Path(__file__).resolve().parents[1]
source=root/"BrowserExtension"
chrome=pathlib.Path("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
assert chrome.is_file(), "Chrome unavailable"
page=(source/"Popup/popup.html").read_text()
css=(source/"Popup/popup.css").read_text()
page=re.sub(r'<script[^>]*>.*?</script>', '', page, flags=re.S)
assert '<style id="popup-critical-css">\n'+css+'</style>' in page, "Inline first-paint CSS must match maintained source"
frames=[]
for locale in ("en","zh_CN","zh_TW","ja","ko"):
    catalog=json.loads((source/"_locales"/locale/"messages.json").read_text())
    localized=re.sub(r'(data-i18n="([^"]+)">)[^<]*',lambda m:m[1]+html.escape(catalog[m[2]]["message"]),page)
    for platform,width in (("desktop",150),("desktop",320),("ios",280),("ios",393),("ios",768)):
        for scheme in ("light","dark"):
            content=localized.replace('data-platform="desktop"',f'data-platform="{platform}"').replace('data-ready="pending"','data-ready="ready"')
            content=content.replace("</head>",f"<style>html{{color-scheme:{scheme}}}</style></head>")
            for state in ("ready","pending"):
                variant=content.replace('data-ready="ready"',f'data-ready="{state}"')
                frames.append(f'<iframe data-platform="{platform}" data-width="{width}" data-state="{state}" width="{width}" height="550" srcdoc="{html.escape(variant,quote=True)}"></iframe>')
check=r"""<pre id="result"></pre><script>
window.addEventListener('load',()=>{
 try{
  for(const frame of document.querySelectorAll('iframe')){
   const d=frame.contentDocument, w=+frame.dataset.width, desktop=frame.dataset.platform==='desktop';
   const expected=desktop?320:w;
   if(Math.abs(d.body.getBoundingClientRect().width-expected)>1)throw Error('body '+d.body.getBoundingClientRect().width+' expected '+expected);
   const heading=d.querySelector('h1');
   if(d.documentElement.dataset.ready!==frame.dataset.state)throw Error('unexpected state');
   if(d.querySelector('.brand-mark').getBoundingClientRect().width!==(desktop?28:40))throw Error('logo geometry');
   if(getComputedStyle(d.querySelector('.action-title')).fontWeight!=='400')throw Error('title weight');
   if(d.querySelector('.actions').getBoundingClientRect().height<160)throw Error('menu geometry');
   if(heading.getBoundingClientRect().height>30 || heading.scrollWidth>heading.clientWidth+1)throw Error('brand wraps');
   for(const b of d.querySelectorAll('.actions button')){
    const title=b.querySelector('.action-title'), copy=b.querySelector('.action-copy');
    if(b.getBoundingClientRect().height>100 || copy.getBoundingClientRect().width<(desktop?140:120) || title.scrollWidth>title.clientWidth+1)throw Error('action collapsed '+b.id+' '+b.getBoundingClientRect().height);
   }
   if(d.body.scrollHeight>(desktop?330:400))throw Error('unexpected tall popup '+d.body.scrollHeight);
  }
  document.querySelector('#result').textContent='POPUP_LAYOUT_PASS';
 }catch(e){document.querySelector('#result').textContent='POPUP_LAYOUT_FAIL '+e.message;}
});
</script>"""
with tempfile.TemporaryDirectory(prefix="clip-popup-layout-") as tmp:
    p=pathlib.Path(tmp); fixture=p/"test.html"
    fixture.write_text("<!doctype html><meta charset=utf-8>"+"".join(frames)+check)
    command=[str(chrome),"--headless","--disable-gpu","--no-first-run","--no-default-browser-check","--disable-background-networking","--disable-component-update","--user-data-dir="+str(p/"profile"),"--window-size=1000,800","--virtual-time-budget=4000","--dump-dom",fixture.as_uri()]
    result=subprocess.run(command,capture_output=True,text=True,timeout=45)
    match=re.search(r'<pre id="result">(.*?)</pre>',result.stdout,re.S)
    status=html.unescape(match[1]) if match else "missing result"
    print(status, "100 layouts including script-free skeleton")
    assert result.returncode==0 and status=="POPUP_LAYOUT_PASS",result.stderr[-1000:]
