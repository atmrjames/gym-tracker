import HealthKit
import HealthKitUI
import SwiftUI

/// Today's Apple activity rings, for the top of Home (James, 26 Dec). Read from Apple Health, which has them from
/// his Watch.
@MainActor @Observable
final class ActivityRings {
    static let shared = ActivityRings()
    /// Nil until read, and on a day with nothing recorded yet.
    private(set) var today: HKActivitySummary?
    @ObservationIgnored private var asked = false

    func load() async {
        guard ActivityLog.shared.healthConnected, HKHealthStore.isHealthDataAvailable() else { today = nil; return }
        let store = HealthWorkout.store
        if !asked {
            asked = true
            // Shows Health's sheet the first time only.
            try? await store.requestAuthorization(toShare: Set<HKSampleType>(), read: [HKObjectType.activitySummaryType()])
        }
        let calendar = Calendar.current
        var day = calendar.dateComponents([.era, .year, .month, .day], from: .now)
        day.calendar = calendar   // the predicate needs it
        let query = HKActivitySummaryQueryDescriptor(predicate: HKQuery.predicateForActivitySummary(with: day))
        // A failed read (Health is closed while the phone is locked) keeps what's showing, unless that's yesterday's.
        guard let found = try? await query.result(for: store) else {
            if let shown = today?.dateComponents(for: calendar), shown.day != day.day { today = nil }
            return
        }
        today = found.first
    }

    /// Keeps them up to date for as long as Home is up and the app is in front.
    func follow() async {
        while !Task.isCancelled {
            await load()
            try? await Task.sleep(for: .seconds(120))
        }
    }
}

/// The rings with Move, Exercise and Stand against their goals, in one short row.
struct RingsSection: View {
    @State private var rings = ActivityRings.shared

    var body: some View {
        if let s = rings.today {
            Section {
                HStack(spacing: 14) {
                    // Apple's own rings, on black as in Fitness.
                    RingsView(summary: s).frame(width: 52, height: 52).padding(5).background(.black, in: .circle)
                        .accessibilityHidden(true)
                    figure("Move", Self.move, s.activeEnergyBurned, s.activeEnergyBurnedGoal, .kilocalorie(), "kcal")
                    figure("Exercise", Self.exercise, s.appleExerciseTime, s.exerciseTimeGoal, .minute(), "min")
                    figure("Stand", Self.stand, s.appleStandHours, s.standHoursGoal, .count(), "h")
                }
                .padding(.vertical, 2)
            }
        }
    }

    // Fitness's ring colours.
    private static let move = Color(red: 0.98, green: 0.07, blue: 0.31)
    private static let exercise = Color(red: 0.45, green: 0.85, blue: 0.0)
    private static let stand = Color(red: 0.0, green: 0.78, blue: 0.85)

    private func figure(_ name: String, _ colour: Color, _ done: HKQuantity, _ goal: HKQuantity?, _ unit: HKUnit, _ label: String) -> some View {
        let now = Int(done.doubleValue(for: unit).rounded())
        let target = goal.map { Int($0.doubleValue(for: unit).rounded()) }
        return VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Circle().fill(colour).frame(width: 7, height: 7)
                Text(name).font(.caption).foregroundStyle(.secondary)
            }
            Text("\(now)").font(.headline.monospacedDigit()).contentTransition(.numericText())
            Text((target.map { "of \($0) " } ?? "") + label).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name): \(now)" + (target.map { " of \($0)" } ?? "") + " \(label)")
    }
}

private struct RingsView: UIViewRepresentable {
    let summary: HKActivitySummary

    func makeUIView(context: Context) -> HKActivityRingView {
        let view = HKActivityRingView()
        view.setActivitySummary(summary, animated: false)
        return view
    }

    func updateUIView(_ view: HKActivityRingView, context: Context) { view.setActivitySummary(summary, animated: true) }
}
