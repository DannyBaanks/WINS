// WINS path dialect preload (generated - see core/healers/path_dialect).
// Sandboxed preload: only Electron built-ins are available, so the hook is
// inlined below and injected into the page's main world before its scripts.
const { contextBridge, ipcRenderer, webFrame } = require('electron');
/*@HOOK@*/
(function () {
  try {
    if (location.protocol !== '@APP_PROTOCOL@:' || window.top !== window) { return; }
    const cfg = ipcRenderer.sendSync('wins-path-dialect-config') || {};
    if (cfg.enabled === false) { return; }
    let how;
    if (contextBridge && typeof contextBridge.executeInMainWorld === 'function') {
      contextBridge.executeInMainWorld({ func: winsPathDialect, args: [cfg] });
      how = 'executeInMainWorld';
    } else {
      webFrame.executeJavaScript('(' + winsPathDialect.toString() + ')(' + JSON.stringify(cfg) + ');');
      how = 'webFrame.executeJavaScript';
    }
    ipcRenderer.send('wins-path-dialect-log', 'hook injected via ' + how + ' into ' + location.href);
  } catch (e) {
    try { ipcRenderer.send('wins-path-dialect-log', 'preload failed: ' + (e && e.stack || e)); } catch (e2) { /* ignore */ }
  }
})();
