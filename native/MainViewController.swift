import UIKit
import WebKit
import Capacitor

/// Bridge view controller that injects bridge.js (notifications, location, downloads) into every page.
class MainViewController: CAPBridgeViewController {
    override open func capacitorDidLoad() {
        super.capacitorDidLoad()
        guard let url = Bundle.main.url(forResource: "bridge", withExtension: "js"),
              let js = try? String(contentsOf: url, encoding: .utf8) else { return }
        let script = WKUserScript(source: js, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
        webView?.configuration.userContentController.addUserScript(script)
        webView?.allowsBackForwardNavigationGestures = true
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
