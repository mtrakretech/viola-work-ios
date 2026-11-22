// Viola Workspace native bridge — injected into every page by MainViewController.
(function () {
  if (window.__violaBridge) return;
  window.__violaBridge = true;
  var P = function () { return (window.Capacitor && window.Capacitor.Plugins) || {}; };
  var nid = 1;

  // ---------- Notifications: Web Notification API -> native ----------
  function NativeNotification(title, opts) {
    opts = opts || {};
    var LN = P().LocalNotifications;
    if (LN) LN.schedule({ notifications: [{ id: nid++, title: String(title), body: opts.body || '', extra: opts.data || null }] });
    this.title = title; this.body = opts.body;
    this.close = function () {};
  }
  NativeNotification.permission = 'default';
  NativeNotification.requestPermission = async function (cb) {
    var r = 'denied';
    try {
      var PN = P().PushNotifications, LN = P().LocalNotifications;
      var s = PN ? await PN.requestPermissions() : await LN.requestPermissions();
      if (LN) await LN.requestPermissions();
      r = (s.receive || s.display) === 'granted' ? 'granted' : 'denied';
      if (r === 'granted' && PN) await PN.register();
    } catch (e) {}
    NativeNotification.permission = r;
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
      window.dispatchEvent(new CustomEvent('viola-push-token', { detail: t.value }));
    });
    PN.addListener('pushNotificationActionPerformed', function (a) {
      var url = a.notification && a.notification.data && a.notification.data.url;
      if (url) location.href = url;
    });
    PN.checkPermissions().then(function (s) {
      NativeNotification.permission = s.receive === 'granted' ? 'granted' : (s.receive === 'denied' ? 'denied' : 'default');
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
