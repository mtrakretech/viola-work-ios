import ActivityKit
import SwiftUI
import UIKit
import WidgetKit

@main
struct ViolaReminderBundle: WidgetBundle {
    var body: some Widget { ReminderActivityWidget() }
}

private let gold = Color(red: 244 / 255, green: 232 / 255, blue: 190 / 255)
private let alarm = Color(red: 1, green: 0.42, blue: 0.36)

private extension Color {
    init(hex: String) {
        let value = Int(hex, radix: 16) ?? 0
        self.init(red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
    }
}

/// The client's own colours. The server (ClientColors.php) already made sure that the text can be read on them.
private struct Palette {
    var from = Color.black, to = Color(red: 0.16, green: 0.14, blue: 0.12), ink = Color.white, accent = gold

    init(_ colors: String?) {
        let list = (colors ?? "").split(separator: ",").map(String.init)
        guard list.count == 4 else { return }
        (from, to, ink, accent) = (Color(hex: list[0]), Color(hex: list[1]), Color(hex: list[2]), Color(hex: list[3]))
    }
}

/// Everything the views need. "Late" is also true once iOS marks the card as stale, which it does by itself at the due time.
private struct Reminder {
    let state: ViolaReminderAttributes.ContentState
    let logo: UIImage?
    let late: Bool
    let link: URL?
    let palette: Palette

    init(_ context: ActivityViewContext<ViolaReminderAttributes>) {
        state = context.state
        late = context.state.late || context.isStale || context.state.due <= Date().timeIntervalSince1970
        logo = Data(base64Encoded: context.attributes.logo).flatMap(UIImage.init(data:))
        palette = Palette(context.attributes.colors)
        link = URL(string: "viola://reminder/" + context.attributes.reminder)
    }

    var due: Date { Date(timeIntervalSince1970: state.due) }
    /// On the black Dynamic Island. The card has the client's colours behind it and uses their text colour instead.
    var color: Color { late ? alarm : palette.accent }
    var people: String {
        var parts: [String] = []
        if !state.by.isEmpty { parts.append("From " + state.by) }
        if state.others > 0 { parts.append("+\(state.others) \(state.others == 1 ? "person" : "people")") }
        if let more = state.more, more > 0 { parts.append("+\(more) more today") }
        return parts.joined(separator: " · ")
    }
}

private struct Logo: View {
    let reminder: Reminder
    let size: CGFloat

    var body: some View {
        let tile = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
        ZStack {
            tile.fill(Color.white.opacity(0.10))
            if let logo = reminder.logo {
                // Screen keeps the glass visible through the push image's black background.
                Image(uiImage: logo).resizable().scaledToFit()
                    .frame(width: size * 0.65, height: size * 0.65)
                    .blendMode(.screen)
            } else {
                Text(String(reminder.state.name.prefix(1)).uppercased())
                    .font(.system(size: size * 0.55, weight: .bold)).foregroundStyle(reminder.palette.accent)
            }
        }
        .frame(width: size, height: size)
        .overlay(tile.strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
        .accessibilityLabel(reminder.state.name)
    }
}

/// Runs by itself on the phone: down to the due time, then up to show how late it is.
/// iOS may redraw the card a little after its time, so this must be right without a redraw (a timerInterval text would stay at 0:00).
private struct Countdown: View {
    let reminder: Reminder
    var color: Color?

    var body: some View {
        Text(reminder.due, style: .timer)
        .monospacedDigit()
        .foregroundStyle(color ?? reminder.color)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .environment(\.layoutDirection, .leftToRight)
    }
}

private struct DueTime: View {
    let reminder: Reminder
    var color: Color?
    var body: some View {
        Label { Text(reminder.due, style: .time) } icon: { Image(systemName: reminder.late ? "exclamationmark.circle.fill" : "alarm.fill") }
            .labelStyle(.titleAndIcon).foregroundStyle(color ?? reminder.color)
    }
}

/// Lock Screen and Notification Center card, and the banner on iPhones without a Dynamic Island.
private struct LockScreenCard: View {
    let reminder: Reminder
    private var ink: Color { reminder.palette.ink }

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Logo(reminder: reminder, size: 50)
                VStack(alignment: .leading, spacing: 3) {
                    Text(reminder.state.name).font(.footnote.weight(.semibold)).lineLimit(1)
                    Text(reminder.state.note.isEmpty ? "Reminder" : reminder.state.note)
                        .font(.headline).lineLimit(2).minimumScaleFactor(0.85)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 3) {
                    Countdown(reminder: reminder, color: ink).font(.system(size: 27, weight: .bold, design: .rounded)).multilineTextAlignment(.trailing)
                    // Red would disappear on a red client: the text colour turned around can always be read.
                    if reminder.late {
                        Text("overdue").font(.caption2.weight(.bold)).foregroundStyle(reminder.palette.from)
                            .padding(.horizontal, 8).padding(.vertical, 2).background(ink, in: Capsule())
                    }
                }
                .frame(width: 104, alignment: .trailing)
            }
            HStack {
                DueTime(reminder: reminder, color: ink)
                Spacer(minLength: 8)
                Text(reminder.people).lineLimit(1)
            }
            .font(.caption.weight(.medium))
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(LinearGradient(colors: [reminder.palette.from, reminder.palette.to], startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}

struct ReminderActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ViolaReminderAttributes.self) { context in
            let reminder = Reminder(context)
            LockScreenCard(reminder: reminder)
                .activityBackgroundTint(reminder.palette.from)
                .activitySystemActionForegroundColor(reminder.palette.ink)
                .widgetURL(reminder.link)
        } dynamicIsland: { context in
            let reminder = Reminder(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Logo(reminder: reminder, size: 48).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 1) {
                        Countdown(reminder: reminder).font(.system(size: 24, weight: .bold, design: .rounded)).multilineTextAlignment(.trailing)
                        if reminder.late { Text("overdue").font(.caption2.weight(.semibold)).foregroundStyle(alarm) }
                    }
                    .frame(width: 92, alignment: .trailing).padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(reminder.state.name).font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(reminder.state.note.isEmpty ? "Reminder" : reminder.state.note)
                            .font(.headline).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.85)
                            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                        HStack {
                            DueTime(reminder: reminder)
                            Spacer(minLength: 8)
                            Text(reminder.people).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                        }
                        .font(.caption.weight(.medium))
                    }
                    .padding(.horizontal, 6)
                }
            } compactLeading: {
                Logo(reminder: reminder, size: 24)
            } compactTrailing: {
                // A timer text takes all the width it can get, so it needs a fixed one.
                Countdown(reminder: reminder).font(.system(size: 14, weight: .semibold)).multilineTextAlignment(.trailing)
                    .frame(width: 54, alignment: .trailing)
            } minimal: {
                Logo(reminder: reminder, size: 22)
            }
            .keylineTint(reminder.color)
            .widgetURL(reminder.link)
        }
    }
}
