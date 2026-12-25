// WINS path dialect preload (generated - see core/healers/path_dialect).
// Sandboxed preload: only Electron built-ins are available, so the hook is
// inlined below and injected into the page's main world before its scripts.
const { contextBridge, ipcRenderer, webFrame } = require('electron');
/*@HOOK@*/
/*@CONTROLS@*/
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

// Port controls: expose the operator restart and add the "Reconnect" entry.
(function () {
  try {
    if (location.protocol !== '@APP_PROTOCOL@:' || window.top !== window) { return; }
    const cfg = ipcRenderer.sendSync('wins-port-controls-config') || {};
    if (!cfg.operator) { return; }
    contextBridge.exposeInMainWorld('__winsOperator', {
      restart: () => ipcRenderer.invoke('wins:operator-restart'),
    });
    if (typeof contextBridge.executeInMainWorld === 'function') {
      contextBridge.executeInMainWorld({ func: winsPortControls, args: [cfg] });
    } else {
      webFrame.executeJavaScript('(' + winsPortControls.toString() + ')(' + JSON.stringify(cfg) + ');');
    }
    ipcRenderer.send('wins-path-dialect-log', 'port controls injected');
  } catch (e) {
    try { ipcRenderer.send('wins-path-dialect-log', 'port controls failed: ' + (e && e.stack || e)); } catch (e2) { /* ignore */ }
  }
})();
