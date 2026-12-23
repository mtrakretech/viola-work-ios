import UIKit
import WebKit

/// Added to the app only by launch-check.yml, never to a release: opens the photo library through the page
/// (window.violaPickMedia) and shows what the page received.
enum PickerCheckHook {
    private static var started = false
    static func start(_ webView: WKWebView?) {
        guard !started, ProcessInfo.processInfo.arguments.contains("-violaPickerCheck"), let webView = webView else { return }
        started = true
        let label = UILabel(frame: CGRect(x: 0, y: 60, width: 380, height: 120))
        label.numberOfLines = 0
        label.font = .systemFont(ofSize: 10)
        label.backgroundColor = .white
        label.textColor = .black
        label.accessibilityIdentifier = "pickResult"
        webView.addSubview(label)
        var asked = false
        var seconds = 0
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            seconds += 1
            if !asked && seconds > 12 {
                webView.evaluateJavaScript("typeof window.violaPickMedia === 'function' && document.readyState !== 'loading'") { ready, _ in
                    guard !asked, ready as? Bool == true else { return }
                    asked = true
                    webView.evaluateJavaScript(code, completionHandler: nil)
                }
            }
            webView.evaluateJavaScript("window.__pick || ('waiting: page ' + document.readyState + ', violaPickMedia ' + typeof window.violaPickMedia + ', plugins ' + Object.keys((window.Capacitor || {}).Plugins || {}).join(' '))") { text, error in
                label.text = text as? String ?? "no answer from the page: \(error?.localizedDescription ?? "")"
            }
        }
    }
    private static let code = """
    window.__pick = 'open';
    window.violaPickMedia({ limit: 5 }).then(async function (r) {
      var out = [];
      for (var f of r.files) {
        var size = '';
        if (/^image/.test(f.type)) { var b = await createImageBitmap(f); size = b.width + 'x' + b.height; }
        out.push([f.name, f.type, f.size, size, Array.from(new Uint8Array(await f.slice(0, 3).arrayBuffer())).join('.')].join(' '));
      }
      window.__pick = 'done ' + r.files.length + ' [' + (r.problem || 'ok') + '] ' + out.join(' | ');
    }).catch(function (e) { window.__pick = 'error ' + (e && e.message || e); }); 0
    """
}
