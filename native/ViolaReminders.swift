import ActivityKit
import Capacitor
import UIKit

/// Reminders in the Dynamic Island and on the Lock Screen (iOS 17.2 and later).
/// The server starts, changes and ends them by push; the app only hands over the two kinds of tokens that needs.
enum ViolaReminders {
    static let tokenChanged = Notification.Name("violaReminderToken")
    private static let tokenKey = "viola-reminder-start-token"
    private static let ticketURL = URL(string: "https://workspace.violakrd.com/clients-calendar/workspace/live-activities/ticket")!
    private static var watching = false

    /// Called when the app launches, also when iOS wakes it in the background because a push started an activity.
    static func watch() {
        guard #available(iOS 17.2, *), !watching else { return }
        watching = true
        Task {
            for await data in Activity<ViolaReminderAttributes>.pushToStartTokenUpdates {
                let token = hex(data)
                guard token != UserDefaults.standard.string(forKey: tokenKey) else { continue }
                UserDefaults.standard.set(token, forKey: tokenKey)
                NotificationCenter.default.post(name: tokenChanged, object: nil)
            }
        }
        Task {
            var followed = Set<String>()
            for activity in Activity<ViolaReminderAttributes>.activities where followed.insert(activity.id).inserted { follow(activity) }
            for await activity in Activity<ViolaReminderAttributes>.activityUpdates where followed.insert(activity.id).inserted { follow(activity) }
        }
    }

    @available(iOS 17.2, *)
    private static func follow(_ activity: Activity<ViolaReminderAttributes>) {
        Task {
            for await data in activity.pushTokenUpdates { await send(ticket: activity.attributes.ticket, token: hex(data)) }
        }
    }

    /// Nobody may be signed in while iOS wakes the app, so the ticket from the start push is the proof.
    private static func send(ticket: String, token: String) async {
        var request = URLRequest(url: ticketURL, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try? JSONEncoder().encode(["ticket": ticket, "token": token])
        let time = await MainActor.run { UIApplication.shared.beginBackgroundTask(withName: "Reminder token") }
        for wait in [0, 2, 5] as [UInt64] {
            try? await Task.sleep(nanoseconds: wait * 1_000_000_000)
            guard let (_, response) = try? await URLSession.shared.data(for: request) else { continue }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status < 500 && status != 429 { break }   // saved, or this activity is already over
        }
        await MainActor.run { UIApplication.shared.endBackgroundTask(time) }
    }

    /// Nil when this iPhone cannot show them or the person switched Live Activities off for Viola.
    static func startToken() -> String? {
        guard #available(iOS 17.2, *), ActivityAuthorizationInfo().areActivitiesEnabled else { return nil }
        return Activity<ViolaReminderAttributes>.pushToStartToken.map(hex) ?? UserDefaults.standard.string(forKey: tokenKey)
    }

    /// Closes what the server no longer knows, for example when the app could not hand over a token in time.
    static func keep(_ ids: [String]) async {
        guard #available(iOS 17.2, *) else { return }
        for activity in Activity<ViolaReminderAttributes>.activities where !ids.contains(activity.attributes.id) {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    #if DEBUG
    /// Simulator screenshots only (scripts/reminder_shots): shows one made-up reminder without the server.
    static func demo() {
        let args = ProcessInfo.processInfo.arguments
        guard #available(iOS 17.2, *), let at = args.firstIndex(of: "-violaDemoReminder"), args.count > at + 2, let seconds = Double(args[at + 1]) else { return }
        let due = Date().addingTimeInterval(seconds)
        let state = ViolaReminderAttributes.ContentState(name: "Sample client", note: "Send the final reel and the cover to the client", due: due.timeIntervalSince1970, by: "Sara", others: 2, late: seconds <= 0)
        Task {
            for old in Activity<ViolaReminderAttributes>.activities { await old.end(nil, dismissalPolicy: .immediate) }
            _ = try? Activity.request(attributes: ViolaReminderAttributes(ticket: "0.demo", reminder: "r1", logo: args[at + 2]),
                                      content: ActivityContent(state: state, staleDate: seconds > 0 ? due : nil))
        }
    }
    #endif

    private static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
}

/// The page's side of it, see "Reminders" in native/bridge.js.
@objc(ViolaRemindersPlugin)
public class ViolaRemindersPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "ViolaRemindersPlugin"
    public let jsName = "ViolaReminders"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "token", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "keep", returnType: CAPPluginReturnPromise),
    ]

    public override func load() {
        NotificationCenter.default.addObserver(forName: ViolaReminders.tokenChanged, object: nil, queue: .main) { [weak self] _ in
            self?.notifyListeners("token", data: [:])
        }
    }

    @objc func token(_ call: CAPPluginCall) {
        call.resolve(ViolaReminders.startToken().map { ["token": $0] } ?? [:])
    }

    @objc func keep(_ call: CAPPluginCall) {
        let ids = (call.getArray("ids") ?? []).compactMap { $0 as? String }
        Task { await ViolaReminders.keep(ids); call.resolve() }
    }
}
