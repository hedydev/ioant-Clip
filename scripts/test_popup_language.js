const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const base = path.join(__dirname, '../BrowserExtension');
const elements = [{dataset:{i18n:'popup_description'},textContent:''}];
const document = {documentElement:{},querySelectorAll:()=>elements};
const en = JSON.parse(fs.readFileSync(path.join(base,'_locales/en/messages.json')));
const ctx = vm.createContext({
  Object, document,
  chrome:{i18n:{getMessage:key=>en[key]?.message||'',getUILanguage:()=> 'en-US'},runtime:{getURL:p=>p}},
  fetch:async p=>({ok:true,json:async()=>JSON.parse(fs.readFileSync(path.join(base,p)))})
});
vm.runInContext(fs.readFileSync(path.join(base,'Popup/localization.js'),'utf8'),ctx);
(async()=>{
 for (const [code,folder] of Object.entries({'en':'en','zh-Hans':'zh_CN','zh-Hant':'zh_TW','ja':'ja','ko':'ko'})){
   const catalog=JSON.parse(fs.readFileSync(path.join(base,'_locales',folder,'messages.json')));
   await ctx.applyAppLanguage(code,document);
   assert.equal(document.documentElement.lang,code);
   assert.equal(elements[0].textContent,catalog.popup_description.message);
   assert.equal(ctx.localizedError(new Error('error_native')),catalog.error_native.message);
   assert.equal(ctx.localizedError(new Error('Raw English OS diagnostic')),catalog.error_capture.message);
 }
 const previous=elements[0].textContent;
 for (const bad of ['../en','constructor',null,{},'fr']) assert.equal(await ctx.applyAppLanguage(bad,document),false);
 assert.equal(elements[0].textContent,previous);
 ctx.fetch=async()=>{throw Error('resource unavailable')};
 assert.equal(await ctx.applyAppLanguage('en',document),false);
 assert.equal(elements[0].textContent,previous);
 ctx.fetch=async()=>({ok:true,json:async()=>({popup_description:{message:'partial'}})});
 assert.equal(await ctx.applyAppLanguage('en',document),false);
 assert.equal(elements[0].textContent,previous);
 let resolveOld;
 ctx.fetch=p=>p.includes('/en/')?new Promise(resolve=>{resolveOld=resolve}):Promise.resolve({ok:true,json:async()=>JSON.parse(fs.readFileSync(path.join(base,p)))});
 const old=ctx.applyAppLanguage('en',document);
 assert.equal(await ctx.applyAppLanguage('ja',document),true);
 resolveOld({ok:true,json:async()=>en});
 assert.equal(await old,false);
 assert.equal(document.documentElement.lang,'ja');
 ctx.chrome.i18n.getMessage=()=>{throw Error('context invalidated')};
 ctx.chrome.i18n.getUILanguage=()=>{throw Error('context invalidated')};
 ctx.localizePopup(document);
 assert.equal(document.documentElement.lang,'ja');
 console.log('PASS: five locales, missing/malformed catalogs, stale reply and invalidated i18n fallback');
})().catch(err=>{console.error(err);process.exitCode=1;});
