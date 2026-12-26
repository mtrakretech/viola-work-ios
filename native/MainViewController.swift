import UIKit
import WebKit
import Capacitor

/// Bridge view controller that injects the Viola bridge (alerts, location, downloads) into every page.
/// The JS source is compiled into the binary (BridgeScript.swift, generated from native/bridge.js).
class MainViewController: CAPBridgeViewController {
    private var splash: UIView?
    private var splashShown = false
    private var loadObservation: NSKeyValueObservation?

    /// In-app splash: same centred logo as the launch screen, shown until the dashboard has loaded.
    /// Independent of iOS's cached launch-screen snapshot, so the logo always appears.
    private func showSplash() {
        guard splash == nil, !splashShown, let host = view.window else { return }
        splashShown = true
        let cover = UIView()
        cover.backgroundColor = UIColor(red: 11/255, green: 11/255, blue: 11/255, alpha: 1)
        cover.translatesAutoresizingMaskIntoConstraints = false
        let logo = UIImageView(image: UIImage(named: "SplashLogo"))
        logo.contentMode = .scaleAspectFit
        logo.translatesAutoresizingMaskIntoConstraints = false
        logo.accessibilityIdentifier = "violaSplashLogo"
        cover.addSubview(logo)
        // Pin to the whole window (not the web view, which starts below the status bar).
        host.addSubview(cover)
        let preferred = logo.widthAnchor.constraint(equalTo: cover.widthAnchor, multiplier: 0.55)
        preferred.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            cover.topAnchor.constraint(equalTo: host.topAnchor),
            cover.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            cover.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            cover.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            logo.centerXAnchor.constraint(equalTo: cover.centerXAnchor),
            logo.centerYAnchor.constraint(equalTo: cover.centerYAnchor),
            preferred,
            logo.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
            logo.heightAnchor.constraint(equalTo: logo.widthAnchor, multiplier: 0.1783),
        ])
        splash = cover
        // Hide when the first page finishes loading (or after 10 s at most).
        loadObservation = webView?.observe(\.isLoading, options: [.new]) { [weak self] wv, _ in
            guard !wv.isLoading else { return }
            // Keep the logo over Hostinger's "Checking your browser" interstitial; hide on the real page.
            wv.evaluateJavaScript("document.body ? document.body.innerText.indexOf('Checking your browser') === -1 : false") { result, _ in
                if (result as? Bool) == true {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self?.hideSplash() }
                }
            }
        }
        if webView?.isLoading == false {   // page already finished before the cover appeared
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.hideSplash() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in self?.hideSplash() }
    }

    private func hideSplash() {
        guard let cover = splash else { return }
        splash = nil
        loadObservation = nil
        UIView.animate(withDuration: 0.3, animations: { cover.alpha = 0 }) { _ in cover.removeFromSuperview() }
    }

    /// Only from capacitorDidLoad: Capacitor replaces the configuration's userContentController after
    /// webViewConfiguration(for:), so a script added there never reaches a page.
    private func addBridge(to controller: WKUserContentController) {
        controller.addUserScript(WKUserScript(source: violaBridgeJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }

    override open func webViewConfiguration(for instanceConfiguration: InstanceConfiguration) -> WKWebViewConfiguration {
        let config = super.webViewConfiguration(for: instanceConfiguration)
        allowFullRefreshRate(config.preferences)
        return config
    }

    /// Web pages are held near 60 fps by default, even on 120 Hz iPhones and iPads. WebKit has a setting for
    /// this but no public API (webkit.org/b/294338), so every step is checked and the app simply stays at 60
    /// when Apple changes it. Also needs CADisableMinimumFrameDurationOnPhone (scripts/patch_ios.rb).
    private func allowFullRefreshRate(_ preferences: WKPreferences) {
        let list = NSSelectorFromString("_features")
        let set = NSSelectorFromString("_setEnabled:forFeature:")
        let get = NSSelectorFromString("_isEnabledForFeature:")
        guard WKPreferences.responds(to: list), preferences.responds(to: set), preferences.responds(to: get),
              let features = (WKPreferences.self as AnyObject).perform(list)?.takeUnretainedValue() as? [NSObject],
              let near60 = features.first(where: {
                  $0.responds(to: NSSelectorFromString("key"))
                      && $0.value(forKey: "key") as? String == "PreferPageRenderingUpdatesNear60FPSEnabled"
              })
        else { NSLog("viola-refresh: setting not found, pages stay near 60 fps"); return }
        typealias Setter = @convention(c) (AnyObject, Selector, ObjCBool, AnyObject) -> Void
        typealias Getter = @convention(c) (AnyObject, Selector, AnyObject) -> ObjCBool
        unsafeBitCast(preferences.method(for: set), to: Setter.self)(preferences, set, false, near60)
        let limited = unsafeBitCast(preferences.method(for: get), to: Getter.self)(preferences, get, near60).boolValue
        NSLog("viola-refresh: near-60 limit is %@", limited ? "ON" : "OFF")
    }

    override open func capacitorDidLoad() {
        super.capacitorDidLoad()
        bridge?.registerPluginInstance(ViolaMediaPlugin())   // photo library, see native/bridge.js
        bridge?.registerPluginInstance(ViolaRemindersPlugin())   // Dynamic Island and Lock Screen reminders
        bridge?.registerPluginInstance(ViolaStoriesPlugin())   // stories fetched while the app was closed
        guard let webView = webView else { return }
        addBridge(to: webView.configuration.userContentController)
        webView.allowsBackForwardNavigationGestures = true
        // Safety net: also run it on whatever page is already loaded (the script is idempotent).
        webView.evaluateJavaScript(violaBridgeJS, completionHandler: nil)
    }

    override open func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        showSplash()
        webView?.evaluateJavaScript(violaBridgeJS, completionHandler: nil)
    }
}

// Forward APNs registration results to @capacitor/push-notifications.
extension AppDelegate {
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        NotificationCenter.default.post(name: .capacitorDidRegisterForRemoteNotifications, object: deviceToken)
    }
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        NotificationCenter.default.post(name: .capacitorDidFailToRegisterForRemoteNotifications, object: error)
    }
    /// A silent push. With a ticket: new stories to download. Without: hand over the tokens of the reminder cards. iOS gives new ones a moment later, so look twice.
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any], fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        Task {
            if let ticket = userInfo["stories"] as? String {
                await ViolaStories.shared.fetch(ticket: ticket)
                completionHandler(.newData)
                return
            }
            await ViolaReminders.handOverAll()
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            await ViolaReminders.handOverAll()
            completionHandler(.newData)
        }
    }
}
