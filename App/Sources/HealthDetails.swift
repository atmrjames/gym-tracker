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
    /// Speed, elevation and splits, from the route (or the Watch's speeds without one).
    var track: RouteTrack?
    var metrics: ActivityMetrics?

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
        let read = ActivityMetrics.healthTypes.union([
            HKObjectType.workoutType(), HKSeriesType.workoutRoute(), HKQuantityType(.waterTemperature),
            HKQuantityType(.distanceSwimming), HKQuantityType(.swimmingStrokeCount),
        ])
        try? await store.requestAuthorization(toShare: Set<HKSampleType>(), read: read)
        guard let w = try? await HKSampleQueryDescriptor(predicates: [.workout(HKQuery.predicateForObject(with: id))],
                                                         sortDescriptors: [], limit: 1).result(for: store).first else { return out }
        out.metrics = ActivityMetrics(w)
        // Steps for anything on foot (runs, walks, golf, football...), James 19 Dec. Health often keeps no step
        // total on the workout itself, so add up the steps in its time (the statistics query counts the Watch's
        // and the phone's overlapping steps once).
        if out.metrics?.steps == nil, ![.swimming, .cycling, .handCycling, .rowing, .traditionalStrengthTraining,
                                         .functionalStrengthTraining].contains(w.workoutActivityType) {
            let predicate = HKQuery.predicateForSamples(withStart: w.startDate, end: w.endDate, options: .strictStartDate)
            let query = HKStatisticsQueryDescriptor(predicate: .quantitySample(type: HKQuantityType(.stepCount), predicate: predicate),
                                                    options: .cumulativeSum)
            if let steps = try? await query.result(for: store)?.sumQuantity()?.doubleValue(for: .count()), steps > 0 {
                var m = out.metrics ?? ActivityMetrics()
                m.steps = steps
                out.metrics = m
            }
        }
        let route = await route(w)
        if w.workoutActivityType == .swimming {
            out.swim = await swim(w)
            // Read again now that strokes may be read, if they weren't when the swim first came in.
            if SwimStore.shared.log(w.uuid)?.lengths.contains(where: { $0.strokes != nil }) != true { await SwimStore.shared.read([w], force: true) }
        } else if !route.isEmpty {
            // Off the main thread: a long walk has tens of thousands of points.
            out.track = await Task.detached {
                RouteTrack(route.filter { $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy < 50 }.map { l in
                    .init(time: l.timestamp, latitude: l.coordinate.latitude, longitude: l.coordinate.longitude,
                          altitude: l.verticalAccuracy > 0 ? l.altitude : nil, speed: l.speed >= 0 ? l.speed : nil)
                })
            }.value
        } else if w.workoutActivityType == .running || w.workoutActivityType == .cycling {
            out.track = await speeds(w)
        }
        if let start = route.first {
            out.coordinate = start.coordinate
            out.placeName = await WorkoutPlace.name(start)
        }
        return out
    }

    /// Every point of the route, in order; a paused workout can have it in several pieces.
    @MainActor private static func route(_ w: HKWorkout) async -> [CLLocation] {
        guard let pieces = try? await HKSampleQueryDescriptor(predicates: [.workoutRoute(HKQuery.predicateForObjects(from: w))],
                                                              sortDescriptors: [SortDescriptor(\.startDate)]).result(for: store) else { return [] }
        var all: [CLLocation] = []
        for piece in pieces {
            do {
                for try await location in HKWorkoutRouteQueryDescriptor(piece).results(for: store) { all.append(location) }
            } catch {}
        }
        return all.sorted { $0.timestamp < $1.timestamp }
    }

    /// Indoors there's no route, so the Watch's own speeds draw the line.
    @MainActor private static func speeds(_ w: HKWorkout) async -> RouteTrack? {
        let type = HKQuantityType(w.workoutActivityType == .cycling ? .cyclingSpeed : .runningSpeed)
        guard let samples = try? await HKSampleQueryDescriptor(predicates: [.quantitySample(type: type, predicate: HKQuery.predicateForObjects(from: w))],
                                                               sortDescriptors: [SortDescriptor(\.startDate)]).result(for: store), samples.count > 2 else { return nil }
        let mps = HKUnit.meter().unitDivided(by: .second())
        let step = max(1, samples.count / 160)
        var km = 0.0
        var points: [RouteTrack.Point] = []
        for start in stride(from: 0, to: samples.count, by: step) {
            let slice = samples[start..<min(start + step, samples.count)]
            let speed = slice.map { $0.quantity.doubleValue(for: mps) }.reduce(0, +) / Double(slice.count)
            points.append(.init(time: slice.first!.startDate, km: km, kmh: speed * 3.6))
            let end = start + step < samples.count ? samples[start + step].startDate : slice.last!.endDate
            km += speed * end.timeIntervalSince(slice.first!.startDate) / 1000
        }
        return RouteTrack(points: points)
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
    /// The Watch's own sets, when the swim has no sections of its own.
    var showsSets = true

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
        if showsSets, !swim.sets.isEmpty {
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
