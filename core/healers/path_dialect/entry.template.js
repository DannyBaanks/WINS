// WINS application shim (generated - see core/healers/path_dialect).
// The real bundle was moved to resources/wins-real/app.asar, so Electron falls
// back to resources/app: this file runs first, registers the path dialect preload and then hands over to the real
// application bundle, which stays untouched.
'use strict';
const path = require('path');
const fs = require('fs');
const { app, ipcMain, session } = require('electron');

const realApp = path.join(process.resourcesPath, 'wins-real', 'app.asar');
const realMain = path.join(realApp, '@REAL_MAIN@');
app.setAppPath(realApp);

// Breadcrumbs: a shim that fails silently is indistinguishable from one that
// was never loaded. Kept tiny (truncated on every start).
const logFile = path.join(process.env.WINS_LOG_DIR || path.join(require('os').homedir(), '.cache', 'wins', 'logs'), 'path-dialect.log');
let logStarted = false;
function crumb(message) {
  try {
    fs.mkdirSync(path.dirname(logFile), { recursive: true });
    const line = new Date().toISOString() + ' ' + message + '\n';
    if (logStarted) { fs.appendFileSync(logFile, line); } else { fs.writeFileSync(logFile, line); logStarted = true; }
  } catch (e) { /* diagnostics only */ }
}
crumb('shim loaded; real main = ' + realMain);

function readDeviceId() {
  try {
    const store = JSON.parse(fs.readFileSync(path.join(app.getPath('userData'), 'localStorage.json'), 'utf8'));
    return typeof store.deviceId === 'string' ? store.deviceId : '';
  } catch (e) { return ''; }
}
function readRoots() {
  try {
    return fs.readdirSync('/', { withFileTypes: true })
      .filter((d) => d.isDirectory() || d.isSymbolicLink())
      .map((d) => '/' + d.name);
  } catch (e) { return ['/home', '/tmp', '/mnt', '/media', '/opt']; }
}

if (process.env.WINS_PATH_DIALECT !== '0') {
  ipcMain.on('wins-path-dialect-config', (event) => {
    event.returnValue = {
      enabled: true,
      deviceId: readDeviceId(),
      roots: readRoots(),
      debug: process.env.WINS_PATH_DIALECT_DEBUG === '1',
      migrate: process.env.WINS_PATH_DIALECT_MIGRATE !== '0',
      dryRun: process.env.WINS_PATH_DIALECT_DRY_RUN === '1',
    };
  });
  let crumbs = 0;
  ipcMain.on('wins-path-dialect-log', (_event, message) => {
    if (crumbs++ < 200) { crumb('renderer: ' + String(message).slice(0, 500)); }
  });
  app.once('ready', () => {
    try {
      session.defaultSession.registerPreloadScript({
        type: 'frame',
        id: 'wins-path-dialect',
        filePath: path.join(__dirname, 'wins-path-dialect-preload.js'),
      });
      crumb('preload registered');
    } catch (e) {
      crumb('could not register preload: ' + (e && e.stack || e));
    }
  });
} else {
  crumb('disabled by WINS_PATH_DIALECT=0');
}

// Port controls: the renderer's "Reconnect" entry (controls.js) asks for the
// desktop's own operator restart. The operator manager is the real bundle's
// singleton (same module file, so the same instance the app uses).
const operatorManagerFile = path.join(realApp, 'dist', 'agentManager', 'operatorManager.js');
const portControls = process.env.WINS_PORT_CONTROLS !== '0' && fs.existsSync(operatorManagerFile);
ipcMain.on('wins-port-controls-config', (event) => {
  event.returnValue = { operator: portControls };
});
if (portControls) {
  let restarting = null;
  ipcMain.handle('wins:operator-restart', () => {
    if (restarting) { return restarting; }
    restarting = (async () => {
      try {
        const { operatorManager } = require(operatorManagerFile);
        crumb('operator restart requested from the UI');
        await operatorManager.restart();
        const state = typeof operatorManager.getState === 'function' ? operatorManager.getState() : {};
        crumb('operator restart done: running=' + (state && state.running));
        return { ok: true };
      } catch (e) {
        crumb('operator restart failed: ' + (e && e.stack || e));
        return { ok: false, error: String(e && e.message || e) };
      } finally {
        setTimeout(() => { restarting = null; }, 0);
      }
    })();
    return restarting;
  });
}

require(realMain);
