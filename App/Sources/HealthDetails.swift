import CoreLocation
import HealthKit
import SwiftUI
import GymCore

/// More from a Health workout, read when its page opens (James, 16 Dec): where it was (the route's start), and
/// for a swim its pool, lengths, sets and water temperature.
struct HealthDetails {
    var coordinate: CLLocationCoordinate2D?
    var placeName: String?
    var swim: Swim?

    struct Swim {
        var poolLengthM: Double?
        var lengths: Int
        var distanceM: Double?
        var strokes: Double?
        var waterTempC: (min: Double, max: Double)?
        var sets: [SwimSet]
    }

    struct SwimSet: Identifiable {
        var id: Date { start }
        var start: Date
        var duration: TimeInterval
        var lengths: Int
        var distanceM: Double?
        var stroke: String?
    }

    @MainActor private static var store: HKHealthStore { HealthWorkout.store }

    /// Read access for these comes on top of what the app already asked for; iOS asks once, only for the new ones.
    @MainActor static func load(_ id: UUID) async -> HealthDetails {
        var out = HealthDetails()
        // Routes must be asked for with workouts, their parent type, or HealthKit throws (17 Dec crash).
        let read: Set<HKObjectType> = [
            HKObjectType.workoutType(), HKSeriesType.workoutRoute(), HKQuantityType(.waterTemperature),
            HKQuantityType(.distanceSwimming), HKQuantityType(.swimmingStrokeCount),
        ]
        try? await store.requestAuthorization(toShare: Set<HKSampleType>(), read: read)
        guard let w = try? await HKSampleQueryDescriptor(predicates: [.workout(HKQuery.predicateForObject(with: id))],
                                                         sortDescriptors: [], limit: 1).result(for: store).first else { return out }
        if let start = await routeStart(w) {
            out.coordinate = start.coordinate
            out.placeName = await WorkoutPlace.name(start)
        }
        if w.workoutActivityType == .swimming { out.swim = await swim(w) }
        return out
    }

    @MainActor private static func routeStart(_ w: HKWorkout) async -> CLLocation? {
        guard let route = try? await HKSampleQueryDescriptor(predicates: [.workoutRoute(HKQuery.predicateForObjects(from: w))],
                                                             sortDescriptors: [], limit: 1).result(for: store).first else { return nil }
        do {
            for try await location in HKWorkoutRouteQueryDescriptor(route).results(for: store) { return location }
        } catch {}
        return nil
    }

    @MainActor private static func swim(_ w: HKWorkout) async -> Swim {
        let events = w.workoutEvents ?? []
        let laps = events.filter { $0.type == .lap }
        let pool = (w.metadata?[HKMetadataKeyLapLength] as? HKQuantity)?.doubleValue(for: .meter())
        let segments = events.filter { $0.type == .segment }
        func stroke(_ laps: [HKWorkoutEvent]) -> String? {
            let styles = laps.compactMap { ($0.metadata?[HKMetadataKeySwimmingStrokeStyle] as? NSNumber).flatMap { HKSwimmingStrokeStyle(rawValue: $0.intValue) } }
            let counts = Dictionary(styles.map { ($0, 1) }, uniquingKeysWith: +)
            return counts.max { $0.value < $1.value }.flatMap { name($0.key) }
        }
        let sets = segments.map { seg -> SwimSet in
            let inside = laps.filter { seg.dateInterval.contains($0.dateInterval.start) }
            return SwimSet(start: seg.dateInterval.start, duration: seg.dateInterval.duration, lengths: inside.count,
                           distanceM: pool.map { $0 * Double(inside.count) }, stroke: stroke(inside))
        }
        var temps: (min: Double, max: Double)?
        let predicate = HKQuery.predicateForSamples(withStart: w.startDate, end: w.endDate)
        if let samples = try? await HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(.waterTemperature), predicate: predicate)],
                                                            sortDescriptors: []).result(for: store), !samples.isEmpty {
            let c = samples.map { $0.quantity.doubleValue(for: .degreeCelsius()) }
            temps = (c.min()!, c.max()!)
        }
        return Swim(poolLengthM: pool, lengths: laps.count,
                    distanceM: w.statistics(for: HKQuantityType(.distanceSwimming))?.sumQuantity()?.doubleValue(for: .meter()),
                    strokes: w.statistics(for: HKQuantityType(.swimmingStrokeCount))?.sumQuantity()?.doubleValue(for: .count()),
                    waterTempC: temps, sets: sets)
    }

    private static func name(_ s: HKSwimmingStrokeStyle) -> String? {
        switch s {
        case .freestyle: "Freestyle"
        case .backstroke: "Backstroke"
        case .breaststroke: "Breaststroke"
        case .butterfly: "Butterfly"
        case .mixed: "Mixed"
        case .kickboard: "Kickboard"
        default: nil
        }
    }
}

/// A swim's pool, lengths and sets, under its numbers (James, 16 Dec).
struct SwimSections: View {
    let swim: HealthDetails.Swim

    var body: some View {
        Section("Swim") {
            if let pool = swim.poolLengthM { row("Pool", "ruler", "\(Int(pool.rounded())) m") }
            if swim.lengths > 0 { row("Lengths", "arrow.left.arrow.right", "\(swim.lengths)") }
            if let d = swim.distanceM, d > 0, let pool = swim.poolLengthM, pool > 0 {
                row("Laps", "repeat", String(format: "%.0f", d / pool / 2) + " (\(Int(pool * 2)) m each)")
            }
            if let t = swim.waterTempC {
                row("Water", "drop.degreesign", abs(t.max - t.min) < 0.5 ? String(format: "%.1f °C", t.min) : String(format: "%.1f–%.1f °C", t.min, t.max))
            }
            if let s = swim.strokes, s > 0 { row("Strokes", "figure.pool.swim", "\(Int(s))") }
        }
        if !swim.sets.isEmpty {
            Section("Sets") {
                ForEach(Array(swim.sets.enumerated()), id: \.element.id) { i, set in
                    HStack {
                        Text("\(i + 1)").font(.caption.bold()).foregroundStyle(.secondary).frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text([set.distanceM.map { "\(Int($0)) m" }, "\(set.lengths) length\(set.lengths == 1 ? "" : "s")"]
                                .compactMap { $0 }.joined(separator: " · "))
                            if let stroke = set.stroke { Text(stroke).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(Fmt.duration(set.duration)).monospacedDigit()
                            if let d = set.distanceM, d > 0 {
                                let per100 = set.duration / d * 100
                                Text(Fmt.duration(per100.rounded()) + " /100 m").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private func row(_ title: String, _ icon: String, _ value: String) -> some View {
        LabeledContent { Text(value) } label: { Label(title, systemImage: icon) }
    }
}
