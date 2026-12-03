// The popup must remain usable when language data or browser APIs fail.
let clipMessages = null;
let clipLanguage = null;
let languageRequest = 0;
function browserMessage(key) {
  try { return chrome.i18n.getMessage(key) || ''; } catch { return ''; }
}
function message(key) {
  return clipMessages?.[key]?.message || browserMessage(key) || key;
}
function localizePopup(doc) {
  let browserLanguage = 'en';
  try { browserLanguage = chrome.i18n.getUILanguage() || 'en'; } catch {}
  doc.documentElement.lang = clipLanguage || browserLanguage;
  const refreshLabels={'en':'Check connection','zh-Hans':'检查连接','zh-Hant':'檢查連線','ja':'接続を確認','ko':'연결 확인'};
  for (const el of doc.querySelectorAll('[data-i18n-label]')) {
    if(el.dataset.i18nLabel!=='popup_check_connection')continue;
    const code=String(clipLanguage||browserLanguage).replace('_','-');
    const locale=/^zh-(TW|HK|Hant)/i.test(code)?'zh-Hant':/^zh/i.test(code)?'zh-Hans':code.split('-')[0];
    const label=refreshLabels[locale]||refreshLabels.en;
    el.setAttribute('aria-label',label);
    el.title=label;
  }
  for (const el of doc.querySelectorAll('[data-i18n]')) {
    const key = el.dataset.i18n;
    const text = message(key);
    // Preserve the embedded readable fallback rather than showing raw keys.
    if (text !== key) el.textContent = text;
  }
}
async function applyAppLanguage(language, doc) {
  const locales = {'en':'en','zh-Hans':'zh_CN','zh-Hant':'zh_TW','ja':'ja','ko':'ko'};
  if (typeof language !== 'string' || !Object.prototype.hasOwnProperty.call(locales, language)) return false;
  const request = ++languageRequest;
  try {
    const response = await fetch(chrome.runtime.getURL('_locales/' + locales[language] + '/messages.json'));
    if (!response.ok) return false;
    const catalog = await response.json();
    if (request !== languageRequest || !catalog || typeof catalog !== 'object') return false;
    const keys = ['popup_description','popup_page','popup_page_detail','popup_viewport','popup_viewport_detail','popup_selection','popup_selection_detail'];
    if (!keys.every(key => typeof catalog[key]?.message === 'string' && catalog[key].message.trim())) return false;
    clipMessages = catalog;
    clipLanguage = language;
    localizePopup(doc);
    return true;
  } catch { return false; }
}
function localizedError(error, fallback = 'error_capture') {
  const detail = error?.message || String(error);
  const known = detail.match(/^(?:Error:\s*)?(error_[a-z_]+)$/)?.[1];
  if (known && (clipMessages?.[known]?.message || browserMessage(known))) return message(known);
  return message(fallback);
}
