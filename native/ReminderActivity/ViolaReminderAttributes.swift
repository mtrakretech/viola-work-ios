import ActivityKit
import Foundation

/// One reminder in the Dynamic Island and on the Lock Screen. Compiled into the app and into the widget extension.
/// The server fills it (SendLiveActivity.php): names and types here must match that message exactly.
@available(iOS 16.1, *)
struct ViolaReminderAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var name: String
        var note: String
        var due: Double        // seconds since 1970
        var by: String         // empty when the person set it for themselves
        var others: Int        // how many colleagues have the same reminder
        var late: Bool
        var more: Int?         // on the next reminder's card only: how many more there are today than iOS can show
    }

    var ticket: String         // proves to the server which activity this phone answers for
    var reminder: String       // r12 (calendar reminder) or t5 (task reminder)
    var logo: String           // small WebP on black, base64: a Live Activity has no network access

    var colors: String?        // the client's gradient: "from,to,text,accent for the black island", hex

    /// The server's number for this activity.
    var id: String { String(ticket.prefix { $0 != "." }) }
}
