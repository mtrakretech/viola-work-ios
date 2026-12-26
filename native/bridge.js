// Viola Workspace native bridge — injected into every page by MainViewController.
(function () {
  if (window.__violaBridge) return;
  window.__violaBridge = true;
  var P = function () { return (window.Capacitor && window.Capacitor.Plugins) || {}; };
  var nid = 1;

  // Bottom navigation uses one light native tap per press, without blocking the page.
  window.violaTabHaptic = function () {
    try {
      var haptics = P().Haptics;
      if (haptics) return Promise.resolve(haptics.impact({ style: 'LIGHT' })).catch(function () {});
    } catch (e) {}
    return Promise.resolve();
  };

  // ---------- Photo library -> native picker, without the iPhone's three-choice file menu ----------
  // violaPickMedia({ photos, videos, limit, maxVideoMB }) resolves to { files: File[], problem?: string }.
  // Cancel gives no files. The page must check that it exists: older app versions do not have it.
  var PART = 2 * 1024 * 1024;   // a large video comes over in parts, never as one long text
  async function readPicked(media, item) {
    var parts = [], at = 0;
    while (at < item.size) {
      var bytes = fromB64url((await media.read({ id: item.id, offset: at, length: PART })).data || '');
      if (!bytes.length) throw new Error('This file could not be read completely.');
      parts.push(new Blob([bytes])); at += bytes.length;
    }
    return new File(parts, item.name, { type: item.type, lastModified: Date.now() });
  }
  async function pickMedia(options) {
    options = options || {};
    var media = P().ViolaMedia, files = [], big = 0;
    var picked = await media.pick({ photos: options.photos !== false, videos: options.videos !== false, limit: Math.min(options.limit || 30, 30) });
    var items = picked.files || [], failed = picked.failed || 0;
    try {
      for (var i = 0; i < items.length; i++) {
        if (options.maxVideoMB && /^video\//.test(items[i].type) && items[i].size > options.maxVideoMB * 1048576) { big++; continue; }
        try { files.push(await readPicked(media, items[i])); } catch (e) { failed++; }
        await media.discard({ ids: [items[i].id] }).catch(function () {});
      }
    } finally {
      if (items.length) media.discard({ ids: items.map(function (item) { return item.id; }) }).catch(function () {});
    }
    var problem = [];
    if (big) problem.push(big === 1 ? 'A video is larger than ' + options.maxVideoMB + ' MB.' : big + ' videos are larger than ' + options.maxVideoMB + ' MB.');
    if (failed) problem.push(failed === 1 ? 'One file could not be opened.' : failed + ' files could not be opened.');
    return problem.length ? { files: files, problem: problem.join(' ') } : { files: files };
  }
  Object.defineProperty(window, 'violaPickMedia', { configurable: true, get: function () { return P().ViolaMedia ? pickMedia : undefined; } });

  // ---------- Stories the app fetched while it was closed (native/ViolaStories.swift) ----------
  // violaStory('stories/12/media') resolves to a Blob, or null when this iPhone does not have it.
  async function readStory(path) {
    var stories = P().ViolaStories, found = await stories.find({ path: path }), parts = [], at = 0;
    if (!found.size) return null;
    while (at < found.size) {
      var bytes = fromB64url((await stories.read({ path: path, offset: at, length: PART })).data || '');
      if (!bytes.length) return null;
      parts.push(bytes); at += bytes.length;
    }
    return new Blob(parts, { type: found.type });
  }
  Object.defineProperty(window, 'violaStory', { configurable: true, get: function () { return P().ViolaStories ? readStory : undefined; } });
  window.violaForgetStories = function () { if (P().ViolaStories) P().ViolaStories.clear().catch(function () {}); };

  // ---------- Reminders in the Dynamic Island and on the Lock Screen ----------
  // violaReminders.token() gives this iPhone's start token, or nothing when it cannot show them.
  // violaReminders.keep(ids) closes every reminder the server no longer lists.
  // The page hears "viola-reminder-token" when iOS replaced the token, and "viola-reminder-open" after a tap;
  // the tapped reminder waits in violaReminders.opened until the page has taken it.
  var reminders = {
    opened: null,
    token: async function () { return (await P().ViolaReminders.phone()).token; },
    phone: function () { return P().ViolaReminders.phone(); },
    start: function (items) { return P().ViolaReminders.start({ items: items }); },
    keep: function (ids) { return P().ViolaReminders.keep({ ids: ids }); }
  };
  Object.defineProperty(window, 'violaReminders', { configurable: true, get: function () { return P().ViolaReminders ? reminders : undefined; } });
  function wireReminders() {
    if (P().ViolaReminders) P().ViolaReminders.addListener('token', function () { window.dispatchEvent(new CustomEvent('viola-reminder-token')); });
    if (P().App) P().App.addListener('appUrlOpen', function (event) {
      var found = /^viola:\/\/reminder\/([rt]\d{1,18})$/.exec((event && event.url) || '');
      if (!found) return;
      reminders.opened = found[1];
      window.dispatchEvent(new CustomEvent('viola-reminder-open'));
    });
  }

  // ---------- Report as an installed (standalone) app, like a Home Screen web app ----------
  try { Object.defineProperty(navigator, 'standalone', { value: true, configurable: true }); } catch (e) {}
  var mm = window.matchMedia && window.matchMedia.bind(window);
  if (mm) window.matchMedia = function (q) {
    var r = mm(q);
    if (/display-mode\s*:\s*(standalone|fullscreen)/i.test(q)) {
      try { Object.defineProperty(r, 'matches', { value: true, configurable: true }); } catch (e) {}
    }
    return r;
  };

  // Hide the iPhone form toolbar while composing AI messages.
  document.addEventListener('focusin', function (event) {
    var keyboard = P().Keyboard;
    if (!keyboard || !keyboard.setAccessoryBarVisible) return;
    var composer = event.target && event.target.closest &&
      event.target.closest('.ai-composer-controls textarea');
    keyboard.setAccessoryBarVisible({ isVisible: !composer }).catch(function (error) {
      console.warn('Could not update keyboard toolbar', error);
    });
  });

  // ---------- Web Push polyfill: serviceWorker.pushManager -> APNs ----------
  // The site's DeviceAlerts flow works unchanged: it gets a subscription whose endpoint is
  // https://apns.violakrd.app/<device-token>; the Laravel backend sends those via APNs.
  var LS = window.localStorage;
  function b64url(bytes) {
    var s = ''; for (var i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i]);
    return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  }
  function fromB64url(str) {
    var s = atob(str.replace(/-/g, '+').replace(/_/g, '/')), a = new Uint8Array(s.length);
    for (var i = 0; i < s.length; i++) a[i] = s.charCodeAt(i); return a;
  }
  function fakeKeys() {
    var k = LS.getItem('viola-apns-keys');
    if (k) return JSON.parse(k);
    var p = new Uint8Array(65), a = new Uint8Array(16);
    crypto.getRandomValues(p); crypto.getRandomValues(a); p[0] = 4;
    k = { p256dh: b64url(p), auth: b64url(a) };
    LS.setItem('viola-apns-keys', JSON.stringify(k)); return k;
  }
  function makeSub(token) {
    var keys = fakeKeys(), endpoint = 'https://apns.violakrd.app/' + token;
    return {
      endpoint: endpoint, expirationTime: null, options: { userVisibleOnly: true },
      getKey: function (n) { return keys[n] ? fromB64url(keys[n]).buffer : null; },
      toJSON: function () { return { endpoint: endpoint, expirationTime: null, keys: keys }; },
      unsubscribe: async function () { LS.removeItem('viola-apns-on'); return true; }
    };
  }
  function getToken() {
    if (window.violaPushToken) return Promise.resolve(window.violaPushToken);
    return new Promise(function (res, rej) {
      var PN = P().PushNotifications, done = false;
      if (!PN) return rej(new Error('Push is not available'));
      var t = setTimeout(function () { if (!done) rej(new Error('Could not register this iPhone for alerts. Try again.')); }, 20000);
      window.addEventListener('viola-push-token', function (e) { done = true; clearTimeout(t); res(e.detail); }, { once: true });
      PN.register();
    });
  }
  var pushManager = {
    getSubscription: async function () {
      var tok = window.violaPushToken || LS.getItem('viola-apns-token');
      return (tok && LS.getItem('viola-apns-on') && NativeNotification.permission === 'granted') ? makeSub(tok) : null;
    },
    subscribe: async function () {
      var r = await NativeNotification.requestPermission();
      if (r !== 'granted') { var e = new Error('Notifications are not allowed'); e.name = 'NotAllowedError'; throw e; }
      var tok = await getToken();
      LS.setItem('viola-apns-token', tok); LS.setItem('viola-apns-on', '1');
      return makeSub(tok);
    },
    permissionState: async function () { return NativeNotification.permission === 'default' ? 'prompt' : NativeNotification.permission; }
  };
  var registration = {
    scope: location.origin + '/', active: { state: 'activated' }, installing: null, waiting: null,
    pushManager: pushManager,
    showNotification: async function (title, opts) { new NativeNotification(title, opts); },
    getNotifications: async function () { return []; },
    update: async function () {}, unregister: async function () { return true; },
    addEventListener: function () {}, removeEventListener: function () {}
  };
  var swc = {
    controller: null, ready: Promise.resolve(registration),
    register: async function () { return registration; },
    getRegistration: async function () { return registration; },
    getRegistrations: async function () { return [registration]; },
    addEventListener: function () {}, removeEventListener: function () {}, startMessages: function () {}
  };
  try { Object.defineProperty(navigator, 'serviceWorker', { value: swc, configurable: true }); } catch (e) {}
  if (!window.PushManager) window.PushManager = function () {};
  if (!window.PushManager.supportedContentEncodings) window.PushManager.supportedContentEncodings = ['aes128gcm'];

  // ---------- Notifications: Web Notification API -> native ----------
  function NativeNotification(title, opts) {
    opts = opts || {};
    var LN = P().LocalNotifications;
    if (LN) LN.schedule({ notifications: [{ id: nid++, title: String(title), body: opts.body || '', sound: opts.silent ? undefined : 'm4.wav', extra: opts.data || null }] });
    this.title = title; this.body = opts.body;
    this.close = function () {};
  }
  NativeNotification.permission = LS.getItem('viola-notif-perm') || 'default';
  function setPerm(p) { NativeNotification.permission = p; LS.setItem('viola-notif-perm', p); }
  NativeNotification.requestPermission = async function (cb) {
    var r = 'denied';
    try {
      var PN = P().PushNotifications, LN = P().LocalNotifications;
      var s = PN ? await PN.requestPermissions() : await LN.requestPermissions();
      if (LN) await LN.requestPermissions();
      r = (s.receive || s.display) === 'granted' ? 'granted' : 'denied';
    } catch (e) {}
    setPerm(r);
    if (typeof cb === 'function') cb(r);
    return r;
  };
  window.Notification = NativeNotification;

  // Push token -> page (site should POST it to its backend)
  function wirePush() {
    var PN = P().PushNotifications;
    if (!PN) return;
    PN.addListener('registration', function (t) {
      window.violaPushToken = t.value;
      LS.setItem('viola-apns-token', t.value);
      window.dispatchEvent(new CustomEvent('viola-push-token', { detail: t.value }));
    });
    PN.addListener('pushNotificationActionPerformed', function (a) {
      var url = a.notification && a.notification.data && a.notification.data.url;
      if (url) location.href = url;
    });
    PN.checkPermissions().then(function (s) {
      setPerm(s.receive === 'granted' ? 'granted' : (s.receive === 'denied' ? 'denied' : 'default'));
      if (s.receive === 'granted') PN.register();
    });
  }

  // ---------- Geolocation -> native ----------
  function wireGeo() {
    var G = P().Geolocation;
    if (!G || !navigator.geolocation) return;
    var toPos = function (p) { return { coords: p.coords, timestamp: p.timestamp }; };
    var toErr = function (e) { return { code: 1, message: (e && e.message) || 'Location unavailable' }; };
    var watches = {};
    navigator.geolocation.getCurrentPosition = function (ok, fail, o) {
      G.requestPermissions().catch(function () {}).then(function () {
        return G.getCurrentPosition({ enableHighAccuracy: !!(o && o.enableHighAccuracy), timeout: (o && o.timeout) || 15000 });
      }).then(function (p) { ok && ok(toPos(p)); }, function (e) { fail && fail(toErr(e)); });
    };
    navigator.geolocation.watchPosition = function (ok, fail, o) {
      var key = nid++;
      G.watchPosition({ enableHighAccuracy: !!(o && o.enableHighAccuracy) }, function (p, e) {
        if (e) { fail && fail(toErr(e)); } else if (p) { ok && ok(toPos(p)); }
      }).then(function (id) { watches[key] = id; });
      return key;
    };
    navigator.geolocation.clearWatch = function (key) {
      if (watches[key]) { G.clearWatch({ id: watches[key] }); delete watches[key]; }
    };
  }

  // ---------- Downloads -> save to Files + share sheet ----------
  var EXT = /\.(pdf|zip|rar|7z|docx?|xlsx?|pptx?|csv|txt|json|png|jpe?g|gif|webp|heic|svg|mp4|mov|mp3|wav|m4a|psd|ai|eps)(\?|#|$)/i;
  function nameFrom(a, url) {
    var n = a.getAttribute('download');
    if (n) return n;
    try { n = decodeURIComponent(new URL(url, location.href).pathname.split('/').pop()); } catch (e) {}
    return n || ('download-' + Date.now());
  }
  function b64(blob) {
    return new Promise(function (res, rej) {
      var r = new FileReader();
      r.onload = function () { res(String(r.result).split(',')[1]); };
      r.onerror = rej; r.readAsDataURL(blob);
    });
  }
  async function save(url, name) {
    var FS = P().Filesystem, SH = P().Share, path = 'Viola/' + name.replace(/[\\/:*?"<>|]/g, '_'), uri;
    try {
      var resp = await fetch(url, { credentials: 'include' });
      if (!resp.ok) throw new Error('HTTP ' + resp.status);
      var data = await b64(await resp.blob());
      uri = (await FS.writeFile({ path: path, data: data, directory: 'DOCUMENTS', recursive: true })).uri;
    } catch (e) {
      if (!/^https?:/i.test(url)) throw e;
      uri = (await FS.downloadFile({ url: url, path: path, directory: 'DOCUMENTS', recursive: true })).path;
    }
    if (P().Haptics) P().Haptics.notification({ type: 'SUCCESS' }).catch(function () {});
    if (SH) await SH.share({ title: name, files: [uri] }).catch(function () {});
  }
  window.violaDownload = function (url, name) { return save(url, name || nameFrom(document.createElement('a'), url)); };
  document.addEventListener('click', function (ev) {
    var a = ev.target && ev.target.closest && ev.target.closest('a[href]');
    if (!a || !P().Filesystem) return;
    var href = a.href;
    if (!(a.hasAttribute('download') || /^(blob|data):/i.test(href) || EXT.test(href))) return;
    ev.preventDefault(); ev.stopPropagation();
    save(href, nameFrom(a, href)).catch(function (e) { alert('Download failed: ' + (e && e.message || e)); });
  }, true);

  // ---------- External links open in Safari ----------
  document.addEventListener('click', function (ev) {
    var a = ev.target && ev.target.closest && ev.target.closest('a[href]');
    if (!a || a.hasAttribute('download')) return;
    try {
      var u = new URL(a.href);
      if (/^https?:$/.test(u.protocol) && !/(^|\.)violakrd\.com$/.test(u.hostname)) {
        ev.preventDefault(); window.open(u.href, '_system');
      }
    } catch (e) {}
  });

  var inited = false, tries = 0;
  function init() {
    if (inited) return;
    if (!window.Capacitor || !window.Capacitor.Plugins) { if (tries++ < 50) setTimeout(init, 100); return; }
    inited = true; wirePush(); wireGeo(); wireReminders();
  }
  init();
})();

/* ---------- Viola apps: universal downloads + login autofill (Android + iPhone) ----------
   Runs only inside the native Viola apps. Catches every way a page saves a file:
   <a download> clicks, programmatic a.click() on detached links (jsPDF / FileSaver),
   window.open(blob:/data:), and the same inside same-origin iframes (e.g. Monthly Report). */
(function () {
  var W = window;
  function platform() {
    if (W.ViolaAndroid && W.ViolaAndroid.saveBase64) return 'android';
    var c = W.Capacitor, wk = W.webkit && W.webkit.messageHandlers;
    if ((c && c.Plugins && c.Plugins.Filesystem) || (/ViolaWorkspaceApp/.test(navigator.userAgent) && wk && wk.bridge)) return 'ios';
    return null;
  }
  if (W.__violaDl || !platform()) return;
  W.__violaDl = true;

  var EXT = /\.(pdf|zip|rar|7z|docx?|xlsx?|pptx?|csv|txt|json|png|jpe?g|gif|webp|heic|svg|mp4|mov|mp3|wav|m4a|psd|ai|eps)(\?|#|$)/i;
  function clean(n) { return String(n || 'download').replace(/[\\/:*?"<>|]+/g, '_').slice(0, 150) || 'download'; }
  function nameFrom(url, fallback) {
    var n = '';
    try { n = decodeURIComponent(new URL(url, location.href).pathname.split('/').pop()); } catch (e) {}
    if (/^(blob|data):/i.test(url) || !n) n = fallback || ('Viola-' + new Date().toISOString().slice(0, 10));
    return clean(n);
  }
  function extFor(type) {
    var m = { 'application/pdf': '.pdf', 'image/png': '.png', 'image/jpeg': '.jpg', 'text/csv': '.csv', 'application/zip': '.zip',
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet': '.xlsx', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document': '.docx' };
    return m[type] || '';
  }
  function toB64(blob) {
    return new Promise(function (res, rej) {
      var r = new FileReader();
      r.onload = function () { res(String(r.result).split(',')[1] || ''); };
      r.onerror = rej; r.readAsDataURL(blob);
    });
  }
  function toast(msg) {
    try {
      var d = document.createElement('div');
      d.textContent = msg;
      d.style.cssText = 'position:fixed;left:50%;bottom:110px;transform:translateX(-50%);z-index:2147483647;background:#f4e9be;color:#0b0b0b;padding:10px 16px;border-radius:12px;font:600 14px system-ui;box-shadow:0 6px 24px rgba(0,0,0,.4);max-width:86vw;text-align:center';
      document.body.appendChild(d); setTimeout(function () { d.remove(); }, 2600);
    } catch (e) {}
  }

  // Saves a Blob: Android -> Downloads/Viola ; iPhone -> Files (Viola folder) + share sheet.
  W.__violaSaveBlob = function (blob, name) {
    name = clean(name);
    if (!/\.[a-z0-9]{2,5}$/i.test(name)) name += extFor(blob.type);
    return toB64(blob).then(function (data) {
      if (platform() === 'android') { W.ViolaAndroid.saveBase64(name, blob.type || 'application/octet-stream', data); return; }
      var P = W.Capacitor.Plugins;
      return P.Filesystem.writeFile({ path: 'Viola/' + name, data: data, directory: 'DOCUMENTS', recursive: true })
        .then(function (r) { toast('Saved to Files › Viola › ' + name); return P.Share && P.Share.share({ title: name, files: [r.uri] }).catch(function () {}); });
    }).catch(function (e) { toast('Download failed'); throw e; });
  };
  W.__violaSaveUrl = function (url, name) {
    if (/^https?:/i.test(url) && platform() === 'android' && W.ViolaAndroid.downloadUrl) { W.ViolaAndroid.downloadUrl(url, clean(name)); return Promise.resolve(); }
    return fetch(url, { credentials: 'include' }).then(function (r) {
      if (!r.ok) throw new Error('HTTP ' + r.status);
      var cd = r.headers.get('content-disposition') || '', m = /filename\*?=(?:UTF-8'')?"?([^";]+)/i.exec(cd);
      if (m) name = decodeURIComponent(m[1]);
      return r.blob();
    }).then(function (b) { return W.__violaSaveBlob(b, name); });
  };

  function patch(win) {
    try { if (!win || win.__violaPatched) return; win.__violaPatched = true; } catch (e) { return; }
    var blobs = {};
    var oCreate = win.URL.createObjectURL, oRevoke = win.URL.revokeObjectURL;
    if (oCreate) win.URL.createObjectURL = function (o) { var u = oCreate.call(win.URL, o); try { if (o && typeof o.size === 'number' && typeof o.slice === 'function') blobs[u] = o; } catch (e) {} return u; };
    if (oRevoke) win.URL.revokeObjectURL = function (u) { setTimeout(function () { delete blobs[u]; }, 120000); return oRevoke.call(win.URL, u); };

    function handle(a) {
      var href = a.getAttribute && a.getAttribute('href');
      if (!href) return false;
      try { href = new win.URL(href, win.location.href).href; } catch (e) {}
      var hasDl = a.hasAttribute('download');
      if (!(hasDl || /^(blob|data):/i.test(href) || EXT.test(href))) return false;
      var name = nameFrom(href, a.getAttribute('download'));
      if (hasDl && a.getAttribute('download')) name = clean(a.getAttribute('download'));
      var p = blobs[href] ? W.__violaSaveBlob(blobs[href], name) : W.__violaSaveUrl(href, name);
      p.catch(function () {});
      return true;
    }
    var AP = win.HTMLAnchorElement.prototype, oClick = AP.click;
    AP.click = function () { if (handle(this)) return; return oClick.apply(this, arguments); };
    var EP = win.EventTarget.prototype, oDispatch = EP.dispatchEvent;
    EP.dispatchEvent = function (ev) {
      if (ev && ev.type === 'click' && this instanceof win.HTMLAnchorElement && !this.isConnected && handle(this)) return false;
      return oDispatch.apply(this, arguments);
    };
    win.document.addEventListener('click', function (ev) {
      if (ev.defaultPrevented) return;            // already handled by the app's own bridge
      var a = ev.target && ev.target.closest && ev.target.closest('a[href]');
      if (a && handle(a)) { ev.preventDefault(); ev.stopImmediatePropagation(); }
    }, true);
    var oOpen = win.open;
    win.open = function (u) {
      if (typeof u === 'string' && /^(blob|data):/i.test(u)) {
        (blobs[u] ? W.__violaSaveBlob(blobs[u], nameFrom(u)) : W.__violaSaveUrl(u, nameFrom(u))).catch(function () {});
        return null;
      }
      return oOpen.apply(win, arguments);
    };

    // Login: help the phone's password manager recognise and save the sign-in form.
    function autofill(root) {
      try {
        [].forEach.call(root.querySelectorAll('input[type=password]:not([autocomplete])'), function (i) { i.setAttribute('autocomplete', 'current-password'); });
        [].forEach.call(root.querySelectorAll('input[type=email]:not([autocomplete])'), function (i) { i.setAttribute('autocomplete', 'username'); });
      } catch (e) {}
    }
    function hookFrame(f) {
      var go = function () { try { patch(f.contentWindow); } catch (e) {} };
      f.addEventListener('load', go); go();
    }
    function scan(node) {
      if (!node || node.nodeType !== 1) return;
      if (node.tagName === 'IFRAME') hookFrame(node);
      [].forEach.call(node.querySelectorAll ? node.querySelectorAll('iframe') : [], hookFrame);
      autofill(node);
    }
    var start = function () {
      scan(win.document.documentElement);
      new win.MutationObserver(function (ms) {
        ms.forEach(function (m) { [].forEach.call(m.addedNodes, scan); });
      }).observe(win.document.documentElement, { childList: true, subtree: true });
    };
    if (win.document.documentElement) start(); else win.addEventListener('DOMContentLoaded', start);
  }
  patch(W);
})();
