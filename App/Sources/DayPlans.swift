import SwiftUI
import UserNotifications
import GymCore

/// Planned days from the calendar (James, 12 Dec): today or a later day set to rest, gym, a run and so on. Kept
/// in the app group so the widget can read them, and written into the context pack for the AI.
@MainActor @Observable
final class PlanStore {
    static let shared = PlanStore()
    nonisolated private static let key = "plans.days"
    nonisolated private static var defaults: UserDefaults? { UserDefaults(suiteName: "group.com.atmrjames.gymtracker") }

    private(set) var plans: [String: DayPlan]

    private init() { plans = Self.load() }

    /// Readable off the main actor, for the exports.
    nonisolated static func load() -> [String: DayPlan] {
        guard let data = defaults?.data(forKey: key), let plans = try? JSONDecoder().decode([String: DayPlan].self, from: data)
        else { return [:] }
        return plans
    }

    func plan(for day: Date) -> DayPlan? { plans[DayPlan.key(day)] }

    // A short note on a day, "physio 8 am" (Claude, 19 Dec), kept beside the plans.
    nonisolated private static let notesKey = "plans.notes"
    private(set) var notes: [String: String] = PlanStore.loadNotes()

    nonisolated static func loadNotes() -> [String: String] {
        guard let data = defaults?.data(forKey: notesKey), let n = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return n
    }

    func note(for day: Date) -> String? { notes[DayPlan.key(day)] }

    func setNote(_ note: String?, for day: Date) {
        let text = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        notes[DayPlan.key(day)] = (text?.isEmpty ?? true) ? nil : text
        let cutoff = DayPlan.key(Calendar.current.date(byAdding: .day, value: -14, to: .now)!)
        notes = notes.filter { $0.key >= cutoff }
        if let data = try? JSONEncoder().encode(notes) { Self.defaults?.set(data, forKey: Self.notesKey) }
        Exporter.shared.schedule()
    }

    func set(_ plan: DayPlan?, for day: Date) {
        plans[DayPlan.key(day)] = plan
        // Past plans have done their job: keep a fortnight back, no more.
        let cutoff = DayPlan.key(Calendar.current.date(byAdding: .day, value: -14, to: .now)!)
        plans = plans.filter { $0.key >= cutoff }
        if let data = try? JSONEncoder().encode(plans) { Self.defaults?.set(data, forKey: Self.key) }
        GymActions.syncWidget()
        Exporter.shared.schedule()
        PlanReminder.reschedule()
    }

    // What he did on a past day, set by hand (James, 23 Dec). Kept for good, unlike plans: the streak and calendar
    // are worked out from these every time.
    nonisolated private static let editsKey = "days.edited"
    private(set) var edits: [String: DayPlan] = PlanStore.loadEdits()

    nonisolated static func loadEdits() -> [String: DayPlan] {
        guard let data = defaults?.data(forKey: editsKey), let raw = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return raw.compactMapValues(DayPlan.init(rawValue:))
    }

    static func isPast(_ day: Date) -> Bool { day < Calendar.current.startOfDay(for: .now) }

    /// What's chosen for a day: what he did on a past one, what's planned on today or later.
    func choice(for day: Date) -> DayPlan? { Self.isPast(day) ? edits[DayPlan.key(day)] : plan(for: day) }

    func choose(_ plan: DayPlan?, for day: Date) {
        guard Self.isPast(day) else {
            set(plan, for: day)
            // Already done today: it's the day's main activity too. It only changed the plan, so today stayed as it was
            // (James, 26 Dec).
            if plan == nil || ActivityLog.shared.types(on: day).contains(where: { $0.sameType(as: plan!) }) { setMain(plan, for: day) }
            return
        }
        edits[DayPlan.key(day)] = plan
        mains[DayPlan.key(day)] = nil
        saveMains()
        saveEdits()
    }

    // Which of a day's activities is its main one, picked by hand (James, 26 Dec); the most calories otherwise. Unlike an
    // edit, everything logged that day still counts.
    nonisolated private static let mainsKey = "days.main"
    private(set) var mains: [String: DayPlan] = PlanStore.loadMains()

    nonisolated static func loadMains() -> [String: DayPlan] {
        guard let data = defaults?.data(forKey: mainsKey), let raw = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return raw.compactMapValues(DayPlan.init(rawValue:))
    }

    /// Nil goes back to the most calories.
    func setMain(_ plan: DayPlan?, for day: Date) {
        let key = DayPlan.key(day)
        guard mains[key] != plan || edits[key] != nil else { return }
        mains[key] = plan
        saveMains()
        if plan != nil { edits[key] = nil }   // the day was set to something else before: back to its log
        saveEdits()
    }

    func restoreMains(_ saved: [String: String]) {
        let missing = saved.compactMapValues(DayPlan.init(rawValue:)).filter { mains[$0.key] == nil && edits[$0.key] == nil }
        guard !missing.isEmpty else { return }
        mains.merge(missing) { mine, _ in mine }
        saveMains()
        ActivityLog.shared.daysEdited()
    }

    private func saveMains() {
        if let data = try? JSONEncoder().encode(mains.mapValues(\.rawValue)) { Self.defaults?.set(data, forKey: Self.mainsKey) }
    }

    /// A backup's days, except any already set here.
    func restoreEdits(_ saved: [String: String]) {
        let missing = saved.compactMapValues(DayPlan.init(rawValue:)).filter { edits[$0.key] == nil }
        guard !missing.isEmpty else { return }
        edits.merge(missing) { mine, _ in mine }
        saveEdits()
    }

    private func saveEdits() {
        if let data = try? JSONEncoder().encode(edits.mapValues(\.rawValue)) { Self.defaults?.set(data, forKey: Self.editsKey) }
        ActivityLog.shared.daysEdited()   // redraws the streak, calendar and widgets
        Exporter.shared.schedule()
        PlanReminder.reschedule()
    }

    /// Plans that would break the rolling cycle, for the calendar to warn about.
    func warnings(_ log: ActivityLog) -> [String] {
        var done: [Date: Bool] = [:]
        for (day, mark) in log.marks where mark == .gym || mark == .other { done[day] = true }
        return DayPlan.warnings(plans: plans, done: done, from: .now)
    }
}

extension DayPlan {
    var style: ActivityStyle {
        switch self {
        case .gym: .gym
        case .run: .run
        case .swim: .swim
        case .walk: .walk
        case .football: .football
        case .golf: .golf
        case .other: .other
        case .rest: .rest
        case .runZ2: .runZ2
        case .runZ3: .runZ3
        case .runAllOut: .runAllOut
        case .breakDay: ActivityStyle("cup.and.saucer.fill", .gray, "Break")
        case .injured: ActivityStyle("bandage.fill", .gray, "Injured")
        case .sick: ActivityStyle("facemask.fill", .gray, "Sick")
        case .holiday: ActivityStyle("airplane", .gray, "Holiday")
        case .busy: ActivityStyle("briefcase.fill", .gray, "Busy")
        case .cycleIndoor: ActivityStyle("figure.indoor.cycle", .green, "Indoor cycle")
        case .cycleOutdoor: ActivityStyle("figure.outdoor.cycle", .green, "Outdoor cycle")
        }
    }
}

/// Today or a later day picked on the calendar: what's planned for it, changed from a menu.
struct DayPlanRow: View {
    let day: Date
    @State private var store = PlanStore.shared
    @State private var editingNote = false
    @State private var noteText = ""

    var body: some View {
        let _ = DayClock.shared.today   // redrawn when the day changes
        let plan = store.plan(for: day)
        Menu {
            DayPlanMenuItems(day: day)
            Divider()
            Button { noteText = store.note(for: day) ?? ""; editingNote = true } label: {
                Label(store.note(for: day) == nil ? "Add note" : "Edit note", systemImage: "note.text")
            }
        } label: {
            HStack(spacing: 12) {
                if let plan {
                    ActivityBadge(style: plan.style)
                    VStack(alignment: .leading, spacing: 2) {
                        // Rest today is confirmed; anything else is planned until it's been done (James, 12 Dec).
                        let confirmedRest = plan.isRestLike && Calendar.current.isDateInToday(day)
                        Text(confirmedRest ? "Confirmed" : "Planned").font(.caption).foregroundStyle(.secondary)
                        Text(confirmedRest && plan == .rest ? "Rest day" : plan.label).font(.body.weight(.semibold)).foregroundStyle(.primary)
                        if let note = store.note(for: day) { Text(note).font(.caption).foregroundStyle(.secondary) }
                    }
                } else {
                    Image(systemName: "calendar.badge.plus").font(.title3).foregroundStyle(.tint).frame(width: 36, height: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Calendar.current.isDateInToday(day) ? "Plan today or rest" : "Plan this day").foregroundStyle(.primary)
                        if let note = store.note(for: day) { Text(note).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundStyle(.tertiary)
            }
        }
        .sensoryFeedback(.selection, trigger: plan)
        .alert("Note for this day", isPresented: $editingNote) {
            TextField("Physio 8 am", text: $noteText)
            Button("Save") { store.setNote(noteText, for: day) }
            if store.note(for: day) != nil { Button("Remove", role: .destructive) { store.setNote(nil, for: day) } }
            Button("Cancel", role: .cancel) {}
        }
    }
}

/// A past day picked on the calendar: what it counts as, changed from the same menu as a plan (James, 23 Dec).
struct DayEditRow: View {
    let day: Date
    @State private var store = PlanStore.shared
    @State private var log = ActivityLog.shared

    var body: some View {
        let _ = DayClock.shared.today   // redrawn when the day changes
        let edit = store.choice(for: day)
        let style = edit?.style ?? log.style(on: day)
        Menu {
            DayPlanMenuItems(day: day)
        } label: {
            HStack(spacing: 12) {
                ActivityBadge(style: style ?? .rest)
                VStack(alignment: .leading, spacing: 2) {
                    Text(edit != nil || store.mains[DayPlan.key(day)] != nil ? "Set by you" : style != nil ? "From your log" : "Nothing logged").font(.caption).foregroundStyle(.secondary)
                    Text(edit?.label ?? style?.tag ?? "Rest").font(.body.weight(.semibold)).foregroundStyle(.primary)
                }
                Spacer()
                Text("Change").font(.subheadline).foregroundStyle(.tint)
                Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundStyle(.tertiary)
            }
        }
        .sensoryFeedback(.selection, trigger: edit)
        .accessibilityHint("Changes what this day counts as in the calendar and streak")
    }
}

/// Today with more than one type of activity logged: its main one, picked from a menu (James, 26 Dec).
struct MainActivityRow: View {
    let day: Date
    @State private var log = ActivityLog.shared
    @State private var store = PlanStore.shared

    var body: some View {
        let style = log.style(on: day) ?? .other
        Menu { MainActivityItems(day: day) } label: {
            HStack(spacing: 12) {
                ActivityBadge(style: style)
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.mains[DayPlan.key(day)] == nil ? "Main activity · most calories" : "Main activity · set by you")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(style.tag).font(.body.weight(.semibold)).foregroundStyle(.primary)
                }
                Spacer()
                Text("Change").font(.subheadline).foregroundStyle(.tint)
                Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundStyle(.tertiary)
            }
        }
        .sensoryFeedback(.selection, trigger: store.mains)
    }
}

/// What was logged that day, to pick its main activity from.
struct MainActivityItems: View {
    let day: Date
    @State private var log = ActivityLog.shared
    @State private var store = PlanStore.shared

    var body: some View {
        let picked = store.mains[DayPlan.key(day)]
        Section("Main activity") {
            ForEach(log.types(on: day), id: \.self) { t in
                let on = picked.map { $0.sameType(as: t) } ?? false
                Button { withAnimation { store.setMain(t, for: day) } } label: { Label(t.label, systemImage: on ? "checkmark" : t.style.symbol) }
            }
            if picked != nil {
                Button("Most calories", systemImage: "flame") { withAnimation { store.setMain(nil, for: day) } }
            }
        }
    }
}

extension ActivityLog {
    /// The different types logged on a day, before any change by hand.
    func types(on day: Date) -> [DayPlan] { MainActivity.types(on: day, in: all) }

    /// A day's main activity as the calendar shows it, a light one included; nil when there was nothing.
    func style(on day: Date) -> ActivityStyle? {
        switch marks[day] {
        case .gym: .gym
        case .other: dayStyles[day] ?? .other
        case .notCounted: lightStyles[day] ?? .other
        case nil: nil
        }
    }
}

/// A nudge to plan (James, 15 Dec): at the time set in Settings, when none of the next four days is planned, or
/// the day before had nothing done and nothing set. Local notifications can't look at the plans when they fire,
/// so the next week's are worked out now and again whenever the plans or the log change.
@MainActor
enum PlanReminder {
    static let enabledKey = "planReminder.on"
    static let timeKey = "planReminder.minutes"   // minutes after midnight
    static let defaultMinutes = 20 * 60
    private static let prefix = "plan-reminder-"

    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
    static var minutes: Int { UserDefaults.standard.object(forKey: timeKey) as? Int ?? defaultMinutes }

    /// Notification calls wait on a system service, which can take long enough to freeze the app as it opens, so
    /// they're made here, off the main thread, one reschedule after another.
    private static let queue = DispatchQueue(label: "plan-reminder", qos: .utility)
    private struct Reminder: Sendable { var id: String; var body: String; var when: DateComponents }

    static func reschedule() {
        let reminders = enabled ? upcoming() : []
        let ids = (0..<8).map { prefix + String($0) }
        queue.async {
            let center = UNUserNotificationCenter.current()
            center.removePendingNotificationRequests(withIdentifiers: ids)
            for r in reminders {
                let content = UNMutableNotificationContent()
                content.title = "Plan your next few days"
                content.body = r.body
                content.sound = .default
                center.add(UNNotificationRequest(identifier: r.id, content: content,
                                                 trigger: UNCalendarNotificationTrigger(dateMatching: r.when, repeats: false)))
            }
        }
    }

    private static func upcoming() -> [Reminder] {
        var out: [Reminder] = []
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let plans = PlanStore.shared.plans
        let marks = ActivityLog.shared.marks
        for i in 0..<8 {
            let day = cal.date(byAdding: .day, value: i, to: today)!
            guard let fire = cal.date(byAdding: .minute, value: minutes, to: day), fire > .now else { continue }
            let ahead = (1...4).map { cal.date(byAdding: .day, value: i == 0 ? $0 - 1 : $0, to: day)! }
            let nothingAhead = ahead.allSatisfy { plans[DayPlan.key($0)] == nil }
            let before = cal.date(byAdding: .day, value: -1, to: day)!
            let beforeEmpty = plans[DayPlan.key(before)] == nil && PlanStore.shared.edits[DayPlan.key(before)] == nil && (before >= today || marks[before] == nil)
            guard nothingAhead || beforeEmpty else { continue }
            let body = nothingAhead ? "Nothing's planned for the next four days." : "Yesterday has nothing logged or planned. Set it, then plan ahead."
            let when = cal.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
            out.append(Reminder(id: prefix + String(i), body: body, when: when))
        }
        return out
    }
}
