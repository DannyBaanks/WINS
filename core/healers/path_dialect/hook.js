// WINS path dialect hook - runs in the renderer MAIN world of a re-hosted
// Electron desktop whose device agent is a Windows PE under Wine.
//
// Three parties exchange filesystem paths as plain strings:
//   desktop (native Linux, POSIX paths)  <->  cloud  <->  device agent (PE, drive paths)
// The cloud validates and binds paths in the dialect of the *device agent*, so a
// folder registered by the desktop as '/home/u/x' is "authorized" but can never
// be bound (workspace_bind_failed), while 'Z:\home\u\x' is bindable but was
// never registered (permission_denied). This hook is the missing translation at
// the desktop <-> cloud boundary: POSIX going out, drive paths coming in. The
// desktop <-> agent boundary is translated by the companion bridge.
//
// The function is self-contained on purpose: it is serialized into the page.
function winsPathDialect(cfg, env) {
  'use strict';
  const g = (env && env.global) || globalThis;
  if (g.__winsPathDialect) { return g.__winsPathDialect; }

  const LOCAL = cfg.deviceId || '';
  const ROOTS = Array.isArray(cfg.roots) ? cfg.roots : ['/home', '/tmp'];
  const API = new RegExp(cfg.apiPattern || '^https://api\\.manus\\.im/');
  const SOCKET = new RegExp(cfg.socketPattern || '^wss://api\\.manus\\.im/socket\\.io/');
  const PATH_KEY = /(path|paths|folder|folders|directory|dir|cwd|root|location)$/i;
  const DIRECTORY_ID_KEY = /directoryId$/i;
  const log = (...a) => { try { if (cfg.debug) { console.info('[wins-path-dialect]', ...a); } } catch (e) { /* ignore */ } };

  function isPosixAbs(s) {
    if (typeof s !== 'string' || s.length < 2 || s[0] !== '/' || s[1] === '/') { return false; }
    if (s.indexOf('\n') !== -1 || s.indexOf('\\') !== -1) { return false; }
    for (const r of ROOTS) { if (s === r || s.startsWith(r + '/')) { return true; } }
    return false;
  }
  function isDrivePath(s) {
    return typeof s === 'string' && /^[zZ]:[\\/]/.test(s) && s.indexOf('\n') === -1;
  }
  const toDrive = (s) => 'Z:' + s.replace(/\//g, '\\');
  const toPosix = (s) => s.slice(2).replace(/\\/g, '/');

  // directoryId = encodeURIComponent(deviceId) + ':' + encodeURIComponent(path)
  function mapDirectoryId(value, out) {
    const i = value.indexOf(':');
    if (i <= 0) { return value; }
    let dev, p;
    try { dev = decodeURIComponent(value.slice(0, i)); p = decodeURIComponent(value.slice(i + 1)); } catch (e) { return value; }
    if (LOCAL && dev !== LOCAL) { return value; }
    if (out ? !isPosixAbs(p) : !isDrivePath(p)) { return value; }
    return encodeURIComponent(dev) + ':' + encodeURIComponent(out ? toDrive(p) : toPosix(p));
  }

  // Walks a JSON value. `out` = desktop -> cloud. Returns [value, changed].
  // A subtree that names another device (a cloud PC, a second computer) is
  // left alone: its paths are already in that device's own dialect.
  function walk(value, out, key, foreign) {
    if (typeof value === 'string') {
      if (foreign) { return [value, false]; }
      if (key && DIRECTORY_ID_KEY.test(key)) {
        const mapped = mapDirectoryId(value, out);
        return [mapped, mapped !== value];
      }
      if (out) {
        if (key && PATH_KEY.test(key) && isPosixAbs(value)) { return [toDrive(value), true]; }
      } else if (isDrivePath(value)) {
        return [toPosix(value), true];
      }
      return [value, false];
    }
    if (Array.isArray(value)) {
      let changed = false;
      const res = value.map((item) => { const [v, c] = walk(item, out, key, foreign); changed = changed || c; return v; });
      return [changed ? res : value, changed];
    }
    if (value && typeof value === 'object') {
      let f = foreign;
      if (typeof value.deviceId === 'string' && value.deviceId && LOCAL) { f = value.deviceId !== LOCAL; }
      let changed = false;
      const res = {};
      for (const k of Object.keys(value)) {
        const [v, c] = walk(value[k], out, k, f);
        changed = changed || c;
        res[k] = v;
      }
      return [changed ? res : value, changed];
    }
    return [value, false];
  }

  // Translates a JSON text. Returns the original string when nothing changed
  // or when the text is not JSON.
  function translateJson(text, out, post) {
    if (typeof text !== 'string' || text.length < 2) { return text; }
    // Cheap pre-filter: a POSIX path value starts with '"/', an encoded one
    // (directoryId) contains %2F; a drive path contains 'Z:' or its encoding.
    const candidate = out ? (text.indexOf('"/') !== -1 || text.indexOf('%2F') !== -1) : /[zZ](:|%3A)/.test(text);
    if (!candidate && !post) { return text; }
    let parsed;
    try { parsed = JSON.parse(text); } catch (e) { return text; }
    let [value, changed] = walk(parsed, out, '', false);
    if (post) { const r = post(value); if (r !== undefined && r !== value) { value = r; changed = true; } }
    return changed ? JSON.stringify(value) : text;
  }

  // socket.io text packet: <type digits>[/namespace,][ack id]<json>
  function translatePacket(data, out) {
    if (typeof data !== 'string') { return data; }
    const m = /^(4[23](?:\/[^,[{]*,)?\d*)([[{][\s\S]*)$/.exec(data);
    if (!m) { return data; }
    const body = translateJson(m[2], out);
    return body === m[2] ? data : m[1] + body;
  }

  // ---- folder registry migration -------------------------------------
  // Folders registered before this hook existed are stored in POSIX form.
  // They are re-registered in drive form (connect first, then disconnect
  // the POSIX entry), once per path, with the application's own request
  // headers. Runs on the RAW device listing, before translation.
  const migrated = new Set();
  let migrating = Promise.resolve();
  function scheduleMigration(rawDevices, url, reqInit, rawFetch) {
    if (!LOCAL || cfg.migrate === false || !Array.isArray(rawDevices)) { return; }
    const device = rawDevices.find((d) => d && d.deviceId === LOCAL);
    if (!device || !Array.isArray(device.folders)) { return; }
    const have = new Set(device.folders.map((f) => f && f.path));
    const base = url.replace(/[^/]+$/, '');
    const dryRun = cfg.dryRun === true;
    const call = async (body) => {
      // Same headers, mode and credentials as the application's own call: a
      // different credentials mode fails the CORS preflight.
      if (dryRun) { log('dry-run would call UpdateDesktopConfig:', JSON.stringify(body)); return; }
      const init = { method: 'POST', headers: reqInit.headers, body: JSON.stringify(body) };
      if (reqInit.credentials) { init.credentials = reqInit.credentials; }
      if (reqInit.mode) { init.mode = reqInit.mode; }
      const r = await rawFetch(base + 'UpdateDesktopConfig', init);
      if (!r.ok) { throw new Error('UpdateDesktopConfig ' + r.status); }
    };
    for (const folder of device.folders) {
      if (!folder || !isPosixAbs(folder.path) || migrated.has(folder.path)) { continue; }
      migrated.add(folder.path);
      const drive = toDrive(folder.path);
      migrating = migrating.then(async () => {
        const needConnect = !have.has(drive);
        const name = folder.name || folder.path.split('/').pop();
        try {
          if (needConnect) {
            await call({ action: 3, deviceId: LOCAL, folderPath: drive, folderName: name });
          }
          try {
            await call({ action: 1, deviceId: LOCAL, folderPath: folder.path });
          } catch (e) {
            // The POSIX entry must not survive a half migration: either the
            // drive twin is rolled back (folder left in its original POSIX
            // form, retried later) or the inconsistency is reported loudly.
            if (needConnect) {
              try {
                await call({ action: 1, deviceId: LOCAL, folderPath: drive });
                log('folder migration rolled back, kept POSIX registration:', folder.path);
              } catch (e2) {
                log('INCONSISTENT folder registry: drive twin kept but POSIX entry survived:', folder.path, String(e), String(e2));
              }
            } else {
              log('INCONSISTENT folder registry: duplicate registrations (POSIX + drive):', folder.path, String(e));
            }
            throw e;
          }
          log('re-registered folder in device dialect:', folder.path);
        } catch (e) {
          migrated.delete(folder.path);
          log('folder migration failed:', folder.path, String(e));
        }
      });
    }
  }

  // After translation the POSIX entry and its drive twin are the same path.
  function dedupeDevices(value) {
    if (!value || !Array.isArray(value.devices)) { return undefined; }
    let changed = false;
    const devices = value.devices.map((d) => {
      if (!d || !Array.isArray(d.folders)) { return d; }
      const seen = new Set();
      const folders = d.folders.filter((f) => { if (!f || seen.has(f.path)) { return false; } seen.add(f.path); return true; });
      if (folders.length === d.folders.length) { return d; }
      changed = true;
      return { ...d, folders };
    });
    return changed ? { ...value, devices } : undefined;
  }

  const api = { walk, translateJson, translatePacket, mapDirectoryId, isPosixAbs, isDrivePath, toDrive, toPosix, scheduleMigration, dedupeDevices, done: () => migrating };
  g.__winsPathDialect = api;
  if (env && env.noInstall) { return api; }

  // ---- fetch ------------------------------------------------------------
  const rawFetch = g.fetch.bind(g);
  const decoder = new TextDecoder();
  const encoder = new TextEncoder();
  g.fetch = async function winsFetch(input, init) {
    let url = '';
    try { url = typeof input === 'string' ? input : (input && (input.href || input.url)) || ''; } catch (e) { url = ''; }
    if (!API.test(url)) { return rawFetch(input, init); }
    let reqInit = {};
    try {
      const isRequest = typeof Request !== 'undefined' && input instanceof Request;
      if (isRequest && (!init || init.body == null) && input.method !== 'GET' && input.method !== 'HEAD') {
        // fetch(Request): the body lives in the Request object.
        const text = await input.clone().text();
        const nb = translateJson(text, true);
        if (nb !== text) { input = new Request(input, { body: nb }); }
      }
      const src = init && init.headers ? init : (isRequest ? input : (init || {}));
      reqInit = { headers: src.headers, credentials: src.credentials, mode: src.mode };
      if (init && init.body != null) {
        const body = init.body;
        if (typeof body === 'string') {
          const nb = translateJson(body, true);
          if (nb !== body) { init = { ...init, body: nb }; }
        } else if (body instanceof Uint8Array || body instanceof ArrayBuffer) {
          const text = decoder.decode(body);
          const nb = translateJson(text, true);
          if (nb !== text) { init = { ...init, body: encoder.encode(nb) }; }
        }
      }
    } catch (e) { log('request translation failed', String(e)); }
    const response = await rawFetch(input, init);
    try {
      const type = response.headers.get('content-type') || '';
      if (!/^application\/json/i.test(type)) { return response; }
      const listing = /\/GetDesktopDevices$/.test(url);
      const text = await response.clone().text();
      if (listing) {
        try { scheduleMigration(JSON.parse(text).devices, url, reqInit, rawFetch); } catch (e) { /* ignore */ }
      }
      const nt = translateJson(text, false, listing ? dedupeDevices : undefined);
      if (nt === text) { return response; }
      const copy = new Response(nt, { status: response.status, statusText: response.statusText, headers: response.headers });
      try { Object.defineProperty(copy, 'url', { value: response.url }); } catch (e) { /* ignore */ }
      return copy;
    } catch (e) {
      log('response translation failed', String(e));
      return response;
    }
  };

  // ---- WebSocket (socket.io) ------------------------------------------
  const RawWS = g.WebSocket;
  const rawSend = RawWS.prototype.send;
  RawWS.prototype.send = function winsSend(data) {
    try { if (SOCKET.test(String(this.url))) { data = translatePacket(data, true); } } catch (e) { log('send translation failed', String(e)); }
    return rawSend.call(this, data);
  };
  class WinsWebSocket extends RawWS {
    constructor(...args) {
      super(...args);
      let match = false;
      try { match = SOCKET.test(String(this.url)); } catch (e) { match = false; }
      if (match) {
        // Registered first, so it runs before any application listener.
        RawWS.prototype.addEventListener.call(this, 'message', (ev) => {
          try {
            const nd = translatePacket(ev.data, false);
            if (nd !== ev.data) { Object.defineProperty(ev, 'data', { value: nd, configurable: true }); }
          } catch (e) { log('message translation failed', String(e)); }
        });
      }
    }
  }
  g.WebSocket = WinsWebSocket;
  log('installed', { deviceId: LOCAL ? 'set' : 'unknown', roots: ROOTS.length });
  return api;
}
if (typeof module !== 'undefined' && module.exports) { module.exports = winsPathDialect; }
