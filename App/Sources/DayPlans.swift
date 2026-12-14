import SwiftUI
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

    func set(_ plan: DayPlan?, for day: Date) {
        plans[DayPlan.key(day)] = plan
        // Past plans have done their job: keep a fortnight back, no more.
        let cutoff = DayPlan.key(Calendar.current.date(byAdding: .day, value: -14, to: .now)!)
        plans = plans.filter { $0.key >= cutoff }
        if let data = try? JSONEncoder().encode(plans) { Self.defaults?.set(data, forKey: Self.key) }
        GymActions.syncWidget()
        Exporter.shared.schedule()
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
        }
    }
}

/// Today or a later day picked on the calendar: what's planned for it, changed from a menu.
struct DayPlanRow: View {
    let day: Date
    @State private var store = PlanStore.shared

    var body: some View {
        let plan = store.plan(for: day)
        Menu {
            ForEach(DayPlan.offered, id: \.self) { p in
                Button { withAnimation { store.set(p, for: day) } } label: { Label(p.label, systemImage: p.style.symbol) }
            }
            if plan != nil {
                Divider()
                Button("Clear plan", systemImage: "xmark", role: .destructive) { withAnimation { store.set(nil, for: day) } }
            }
        } label: {
            HStack(spacing: 12) {
                if let plan {
                    ActivityBadge(style: plan.style)
                    VStack(alignment: .leading, spacing: 2) {
                        // Rest today is confirmed; anything else is planned until it's been done (James, 12 Dec).
                        let confirmedRest = plan == .rest && Calendar.current.isDateInToday(day)
                        Text(confirmedRest ? "Confirmed" : "Planned").font(.caption).foregroundStyle(.secondary)
                        Text(confirmedRest ? "Rest day" : plan.label).font(.body.weight(.semibold)).foregroundStyle(.primary)
                    }
                } else {
                    Image(systemName: "calendar.badge.plus").font(.title3).foregroundStyle(.tint).frame(width: 36, height: 36)
                    Text(Calendar.current.isDateInToday(day) ? "Plan today or rest" : "Plan this day").foregroundStyle(.primary)
                }
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundStyle(.tertiary)
            }
        }
        .sensoryFeedback(.selection, trigger: plan)
    }
}
