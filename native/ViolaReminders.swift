import ActivityKit
import Capacitor
import UIKit

/// Reminders in the Dynamic Island and on the Lock Screen.
/// iOS 17.2 and later: the server starts, changes and ends them by push, also when the app is closed; the app only
/// hands over the two kinds of tokens that needs. iOS 16.2 to 17.1: Apple lets only the open app start one, so the
/// page passes on what the server wants shown (start); changes and the end still come by push.
enum ViolaReminders {
    static let tokenChanged = Notification.Name("violaReminderToken")
    private static let tokenKey = "viola-reminder-start-token"
    private static let beforeKey = "viola-reminder-start-token-before"
    private static let savedKey = "viola-reminder-tokens-saved"
    private static let numberKey = "viola-reminder-phone-number"
    private static let ticketURL = URL(string: "https://workspace.violakrd.com/clients-calendar/workspace/live-activities/ticket")!
    private static var watching = false

    /// Called when the app launches, also when iOS wakes it in the background because a push started an activity.
    static func watch() {
        guard #available(iOS 16.2, *), !watching else { return }
        watching = true
        if #available(iOS 17.2, *) { watchStartToken() }
        Task {
            var followed = Set<String>()
            for activity in Activity<ViolaReminderAttributes>.activities where followed.insert(activity.id).inserted { follow(activity) }
            for await activity in Activity<ViolaReminderAttributes>.activityUpdates where followed.insert(activity.id).inserted {
                follow(activity)
                // The newest card of a reminder is the right one: never two of the same.
                for old in Activity<ViolaReminderAttributes>.activities where old.id != activity.id && old.attributes.reminder == activity.attributes.reminder {
                    await old.end(nil, dismissalPolicy: .immediate)
                }
            }
        }
    }

    @available(iOS 17.2, *)
    private static func watchStartToken() {
        Task {
            for await data in Activity<ViolaReminderAttributes>.pushToStartTokenUpdates {
                let token = hex(data)
                let before = UserDefaults.standard.string(forKey: tokenKey)
                guard token != before else { continue }
                UserDefaults.standard.set(before, forKey: beforeKey)
                UserDefaults.standard.set(token, forKey: tokenKey)
                NotificationCenter.default.post(name: tokenChanged, object: nil)
            }
        }
    }

    @available(iOS 16.2, *)
    private static func follow(_ activity: Activity<ViolaReminderAttributes>) {
        Task {
            for await data in activity.pushTokenUpdates { await handOver(activity, hex(data)) }
        }
    }

    /// The server woke the app silently because it knows a card but not its token (WakeIPhones.php).
    static func handOverAll() async {
        guard #available(iOS 16.2, *) else { return }
        for activity in Activity<ViolaReminderAttributes>.activities {
            if let token = activity.pushToken { await handOver(activity, hex(token)) }
        }
    }

    @available(iOS 16.2, *)
    private static func handOver(_ activity: Activity<ViolaReminderAttributes>, _ token: String) async {
        var saved = UserDefaults.standard.dictionary(forKey: savedKey) as? [String: String] ?? [:]
        guard saved[activity.id] != token, await send(ticket: activity.attributes.ticket, token: token) else { return }
        let current = Set(Activity<ViolaReminderAttributes>.activities.map(\.id))
        saved = (UserDefaults.standard.dictionary(forKey: savedKey) as? [String: String] ?? [:]).filter { current.contains($0.key) }
        saved[activity.id] = token
        UserDefaults.standard.set(saved, forKey: savedKey)
    }

    /// Nobody may be signed in while iOS wakes the app, so the ticket from the start push is the proof.
    private static func send(ticket: String, token: String) async -> Bool {
        var request = URLRequest(url: ticketURL, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try? JSONEncoder().encode(["ticket": ticket, "token": token])
        let time = await MainActor.run { UIApplication.shared.beginBackgroundTask(withName: "Reminder token") }
        var done = false
        for wait in [0, 2, 5] as [UInt64] {
            try? await Task.sleep(nanoseconds: wait * 1_000_000_000)
            guard let (_, response) = try? await URLSession.shared.data(for: request) else { continue }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status < 500 && status != 429 { done = status == 200 || status == 404; break }   // saved, or this activity is already over
        }
        await MainActor.run { UIApplication.shared.endBackgroundTask(time) }
        return done
    }

    /// What the server needs to know about this iPhone. Empty when it cannot show reminders or the person switched
    /// Live Activities off for Viola. "local" (before iOS 17.2) comes with a made-up number instead of a push token.
    static func phone() -> [String: Any] {
        guard #available(iOS 16.2, *), ActivityAuthorizationInfo().areActivitiesEnabled else { return [:] }
        // The page passes these on: a card the person swiped away is started again, because reminders stay until they are done.
        let shown = Activity<ViolaReminderAttributes>.activities.filter { $0.activityState == .active || $0.activityState == .stale }.map { $0.attributes.id }
        if #available(iOS 17.2, *) {
            let token = Activity<ViolaReminderAttributes>.pushToStartToken.map(hex) ?? UserDefaults.standard.string(forKey: tokenKey)
            guard let token else { return [:] }
            // iOS changes the token now and then. The old one tells the server that this is still the same phone.
            return ["token": token, "before": UserDefaults.standard.string(forKey: beforeKey) ?? "", "shown": shown]
        }
        let number = UserDefaults.standard.string(forKey: numberKey) ?? hex(Data((0..<32).map { _ in UInt8.random(in: 0...255) }))
        UserDefaults.standard.set(number, forKey: numberKey)
        return ["token": number, "local": true, "shown": shown]
    }

    @available(iOS 16.2, *)
    private struct Item: Decodable {
        let attributes: ViolaReminderAttributes
        let state: ViolaReminderAttributes.ContentState
        let score: Double
    }

    /// Starts these while the app is open: all of them before iOS 17.2, later only those that were swiped away. One that iOS refuses is offered again the next time.
    static func start(_ items: [Any]) {
        guard #available(iOS 16.2, *), let data = try? JSONSerialization.data(withJSONObject: items), let list = try? JSONDecoder().decode([Item].self, from: data) else { return }
        for item in list {
            let content = ActivityContent(state: item.state, staleDate: item.state.late ? nil : Date(timeIntervalSince1970: item.state.due), relevanceScore: item.score)
            do { _ = try Activity.request(attributes: item.attributes, content: content, pushType: .token) } catch { NSLog("viola-reminders: not shown, %@", "\(error)") }
        }
    }

    /// Closes what the server no longer knows, for example when the app could not hand over a token in time.
    static func keep(_ ids: [String]) async {
        guard #available(iOS 16.2, *) else { return }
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
        let state = ViolaReminderAttributes.ContentState(name: "Sample client", note: "Send the final reel and the cover to the client", due: due.timeIntervalSince1970, by: "Sara", others: 2, late: seconds <= 0, more: seconds > 3600 ? 3 : nil)
        Task {
            for old in Activity<ViolaReminderAttributes>.activities { await old.end(nil, dismissalPolicy: .immediate) }
            _ = try? Activity.request(attributes: ViolaReminderAttributes(ticket: "0.demo", reminder: "r1", logo: args[at + 2], colors: args.count > at + 3 ? args[at + 3] : nil),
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
        CAPPluginMethod(name: "phone", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "start", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "keep", returnType: CAPPluginReturnPromise),
    ]

    public override func load() {
        NotificationCenter.default.addObserver(forName: ViolaReminders.tokenChanged, object: nil, queue: .main) { [weak self] _ in
            self?.notifyListeners("token", data: [:])
        }
    }

    @objc func phone(_ call: CAPPluginCall) { call.resolve(ViolaReminders.phone()) }

    @objc func start(_ call: CAPPluginCall) {
        ViolaReminders.start(call.getArray("items") ?? [])
        call.resolve()
    }

    @objc func keep(_ call: CAPPluginCall) {
        let ids = (call.getArray("ids") ?? []).compactMap { $0 as? String }
        Task { await ViolaReminders.keep(ids); call.resolve() }
    }
}
