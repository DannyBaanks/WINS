// WINS port controls (main world). Adds a "Reconnect" entry next to
// "Settings" in the menu of the device the task runs on ("Running on" popover).
// The entry calls the desktop's own operator restart through the WINS shim
// (window.__winsOperator.restart, exposed by the preload), which stops the
// companion and starts a fresh one: new Wine bridge, new local API channel.
//
// The menu is React-rendered; the entry is a clone of the existing "Settings"
// row so it inherits the app's styling, and it is re-added whenever the menu
// is rendered again.
function winsPortControls(cfg) {
  'use strict';
  if (!cfg || !cfg.operator || window.__winsPortControls) { return; }
  window.__winsPortControls = 2;

  const SETTINGS = /^(Configuración|Settings|Configuration|设置|設定)$/;
  const RUNNING_ON = /^(Ejecutándose en|Running on|Ejecutar en|运行于)/;
  const LABEL = /^es\b/i.test(navigator.language || '') ? 'Reconectar' : 'Reconnect';
  const BUSY = LABEL === 'Reconectar' ? 'Reconectando…' : 'Reconnecting…';
  const DONE = LABEL === 'Reconectar' ? 'Reconectado' : 'Reconnected';
  const FAIL = LABEL === 'Reconectar' ? 'No se pudo reconectar' : 'Reconnect failed';
  const MARK = 'data-wins-reconnect';

  const ICON = '<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 24 24" fill="none" ' +
    'stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" class="wins-reconnect-icon">' +
    '<path d="M21 12a9 9 0 1 1-2.64-6.36"/><path d="M21 3v6h-6"/></svg>';

  // Preloads run before the document exists: start once the DOM is there.
  if (!document.documentElement || !document.head) {
    document.addEventListener('DOMContentLoaded', () => { window.__winsPortControls = 0; winsPortControls(cfg); }, { once: true });
    window.__winsPortControls = 1;
    return;
  }

  const style = document.createElement('style');
  style.textContent = '@keyframes wins-spin{to{transform:rotate(360deg)}}' +
    '[' + MARK + '].wins-busy .wins-reconnect-icon{animation:wins-spin .9s linear infinite}' +
    '[' + MARK + '].wins-busy{pointer-events:none;opacity:.75}';
  (document.head || document.documentElement).appendChild(style);

  let busy = false;

  function runningOnOpen() {
    const ps = document.querySelectorAll('p');
    for (let i = 0; i < ps.length; i++) {
      if (RUNNING_ON.test((ps[i].textContent || '').trim())) { return true; }
    }
    return false;
  }

  function closeMenus() {
    const ev = { key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true };
    document.dispatchEvent(new KeyboardEvent('keydown', ev));
  }

  // The clickable row that carries the "Settings" label: start at the label's
  // text node and climb to the first ancestor with a pointer cursor (the panel
  // around a single row would match by text alone).
  function settingsRows(root) {
    const rows = [];
    const dialogs = root.querySelectorAll('[role=dialog]');
    for (let d = 0; d < dialogs.length; d++) {
      const walker = document.createTreeWalker(dialogs[d], NodeFilter.SHOW_TEXT);
      let node = walker.nextNode();
      while (node) {
        if (SETTINGS.test(node.nodeValue.trim())) {
          // cursor is inherited: take the outermost element of the pointer run.
          let row = node.parentElement;
          while (row && row !== dialogs[d] && getComputedStyle(row).cursor !== 'pointer') {
            row = row.parentElement;
          }
          while (row && row.parentElement && row.parentElement !== dialogs[d] &&
                 getComputedStyle(row.parentElement).cursor === 'pointer') {
            row = row.parentElement;
          }
          if (row && row !== dialogs[d] && !row.closest('[' + MARK + ']') &&
              row.querySelector('svg') && rows.indexOf(row) < 0) {
            rows.push(row);
          }
        }
        node = walker.nextNode();
      }
    }
    return rows;
  }

  function setLabel(row, text) {
    const walker = document.createTreeWalker(row, NodeFilter.SHOW_TEXT);
    let node = walker.nextNode();
    let first = true;
    while (node) {
      if (node.nodeValue.trim()) {
        node.nodeValue = first ? text : '';
        first = false;
      }
      node = walker.nextNode();
    }
  }

  function addEntry(settingsRow) {
    const parent = settingsRow.parentElement;
    if (!parent || parent.querySelector('[' + MARK + ']')) { return; }
    const row = settingsRow.cloneNode(true);
    row.setAttribute(MARK, '1');
    row.removeAttribute('id');
    const svg = row.querySelector('svg');
    if (svg) { svg.outerHTML = ICON; }
    setLabel(row, busy ? BUSY : LABEL);
    if (busy) { row.classList.add('wins-busy'); }
    row.addEventListener('click', (event) => {
      event.preventDefault();
      event.stopPropagation();
      if (busy) { return; }
      busy = true;
      row.classList.add('wins-busy');
      setLabel(row, BUSY);
      const api = window.__winsOperator;
      const call = api && typeof api.restart === 'function'
        ? api.restart()
        : Promise.resolve({ ok: false, error: 'WINS operator control unavailable' });
      call.then((res) => {
        busy = false;
        row.classList.remove('wins-busy');
        setLabel(row, res && res.ok ? DONE : FAIL);
        if (!(res && res.ok) && res && res.error) { row.title = String(res.error); }
        setTimeout(closeMenus, res && res.ok ? 700 : 2500);
      }, (err) => {
        busy = false;
        row.classList.remove('wins-busy');
        setLabel(row, FAIL);
        row.title = String(err && err.message || err);
      });
    }, true);
    parent.insertBefore(row, settingsRow.nextSibling);
  }

  function scan() {
    if (!runningOnOpen()) { return; }
    const rows = settingsRows(document);
    for (let i = 0; i < rows.length; i++) { addEntry(rows[i]); }
  }

  try { scan(); } catch (e) { /* menu not open yet */ }
  let queued = false;
  new MutationObserver(() => {
    if (queued) { return; }
    queued = true;
    requestAnimationFrame(() => { queued = false; try { scan(); } catch (e) { /* never break the app */ } });
  }).observe(document.documentElement, { childList: true, subtree: true });
}
if (typeof module !== 'undefined' && module.exports) { module.exports = winsPortControls; }
