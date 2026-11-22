import UIKit
import WebKit
import Capacitor

/// Bridge view controller that injects the Viola bridge (alerts, location, downloads) into every page.
/// The JS source is compiled into the binary (BridgeScript.swift, generated from native/bridge.js).
class MainViewController: CAPBridgeViewController {
    private var injected = false

    private func addBridge(to controller: WKUserContentController) {
        guard !injected else { return }
        injected = true
        controller.addUserScript(WKUserScript(source: violaBridgeJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }

    override open func webViewConfiguration(for instanceConfiguration: InstanceConfiguration) -> WKWebViewConfiguration {
        let config = super.webViewConfiguration(for: instanceConfiguration)
        addBridge(to: config.userContentController)
        return config
    }

    override open func capacitorDidLoad() {
        super.capacitorDidLoad()
        guard let webView = webView else { return }
        addBridge(to: webView.configuration.userContentController)
        webView.allowsBackForwardNavigationGestures = true
        // Safety net: also run it on whatever page is already loaded (the script is idempotent).
        webView.evaluateJavaScript(violaBridgeJS, completionHandler: nil)
    }

    override open func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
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
}
