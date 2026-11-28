// Viola Workspace native bridge — injected into every page by MainViewController.
(function () {
  if (window.__violaBridge) return;
  window.__violaBridge = true;
  var P = function () { return (window.Capacitor && window.Capacitor.Plugins) || {}; };
  var nid = 1;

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
    if (LN) LN.schedule({ notifications: [{ id: nid++, title: String(title), body: opts.body || '', extra: opts.data || null }] });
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
    inited = true; wirePush(); wireGeo();
  }
  init();
})();
