import Charts
import HealthKit
import SwiftUI
import GymCore

extension ActivityMetrics {
    /// What else the Watch measures on a run, walk or ride. Read access is asked for when a workout's page opens;
    /// until then these are nil.
    nonisolated static let healthTypes: Set<HKObjectType> = [
        HKQuantityType(.runningSpeed), HKQuantityType(.runningPower), HKQuantityType(.runningStrideLength),
        HKQuantityType(.runningVerticalOscillation), HKQuantityType(.runningGroundContactTime), HKQuantityType(.stepCount),
        HKQuantityType(.distanceWalkingRunning), HKQuantityType(.distanceCycling), HKQuantityType(.cyclingSpeed),
        HKQuantityType(.cyclingPower), HKQuantityType(.cyclingCadence), HKQuantityType(.basalEnergyBurned),
    ]

    /// From the figures Health keeps on the workout itself, so there's nothing to query. Nil when it has none.
    init?(_ w: HKWorkout) {
        self.init()
        func stat(_ ids: HKQuantityTypeIdentifier...) -> HKStatistics? { ids.lazy.compactMap { w.statistics(for: HKQuantityType($0)) }.first }
        func meta(_ key: String, _ unit: HKUnit) -> Double? {
            (w.metadata?[key] as? HKQuantity).flatMap { $0.is(compatibleWith: unit) ? $0.doubleValue(for: unit) : nil }
        }
        let mps = HKUnit.meter().unitDivided(by: .second())
        let perMinute = HKUnit.count().unitDivided(by: .minute())
        climbM = meta(HKMetadataKeyElevationAscended, .meter())
        descentM = meta(HKMetadataKeyElevationDescended, .meter())
        let speed = stat(.runningSpeed, .cyclingSpeed)
        avgSpeedKmh = (speed?.averageQuantity()?.doubleValue(for: mps) ?? meta(HKMetadataKeyAverageSpeed, mps)).map { $0 * 3.6 }
        maxSpeedKmh = (speed?.maximumQuantity()?.doubleValue(for: mps) ?? meta(HKMetadataKeyMaximumSpeed, mps)).map { $0 * 3.6 }
        let power = stat(.runningPower, .cyclingPower)
        avgPowerW = power?.averageQuantity()?.doubleValue(for: .watt())
        maxPowerW = power?.maximumQuantity()?.doubleValue(for: .watt())
        strideM = stat(.runningStrideLength)?.averageQuantity()?.doubleValue(for: .meter())
        verticalOscillationCm = stat(.runningVerticalOscillation)?.averageQuantity()?.doubleValue(for: .meterUnit(with: .centi))
        groundContactMs = stat(.runningGroundContactTime)?.averageQuantity()?.doubleValue(for: .secondUnit(with: .milli))
        steps = stat(.stepCount)?.sumQuantity()?.doubleValue(for: .count())
        cadence = stat(.cyclingCadence)?.averageQuantity()?.doubleValue(for: perMinute)
            ?? ((w.workoutActivityType == .running || w.workoutActivityType == .walking) && w.duration > 0 ? steps.map { $0 / (w.duration / 60) } : nil)
        if let active = stat(.activeEnergyBurned)?.sumQuantity()?.doubleValue(for: .kilocalorie()),
           let basal = stat(.basalEnergyBurned)?.sumQuantity()?.doubleValue(for: .kilocalorie()) { totalKcal = active + basal }
        avgMETs = meta(HKMetadataKeyAverageMETs, HKUnit.kilocalorie().unitDivided(by: .gramUnit(with: .kilo).unitMultiplied(by: .hour())))
        if isEmpty { return nil }
    }
}

/// A run, walk or ride's speed and elevation, its splits, and the Watch's running form (James, 14 Dec).
struct RunSections: View {
    let track: RouteTrack?
    let metrics: ActivityMetrics?
    /// On foot, speed reads as a pace too.
    let onFoot: Bool

    var body: some View {
        let points = track?.points ?? []
        if points.filter({ $0.kmh != nil }).count > 2 {
            Section("Speed") { TrackChart(points: points, metric: .speed, onFoot: onFoot) }
        }
        if points.filter({ $0.altitude != nil }).count > 2 {
            Section("Elevation") { TrackChart(points: points, metric: .elevation, climb: metrics?.climbM ?? track?.climbM, onFoot: onFoot) }
        }
        if let splits = track?.splits, splits.count > 1 { Section("Splits") { table(splits) } }
        if let m = metrics, !rows(m).isEmpty {
            Section("More from the Watch") {
                ForEach(rows(m), id: \.title) { r in
                    LabeledContent { Text(r.value).monospacedDigit() } label: { Label(r.title, systemImage: r.icon) }
                }
            }
        }
    }

    private func table(_ splits: [RouteTrack.Split]) -> some View {
        let whole = splits.filter { $0.km > 0.99 }.map(\.pace)
        let fastest = whole.min() ?? 1
        return ForEach(splits) { s in
            HStack(spacing: 10) {
                Text(s.km > 0.99 ? "\(s.number)" : String(format: "%.2f", s.km)).font(.subheadline.bold().monospacedDigit())
                    .foregroundStyle(.secondary).frame(width: 40, alignment: .leading)
                // Longer is faster; the fastest kilometre fills the row.
                GeometryReader { g in
                    Capsule().fill(Color.orange.opacity(s.pace == fastest ? 0.9 : 0.45))
                        .frame(width: g.size.width * min(1, s.pace > 0 ? fastest / s.pace : 0), height: 8)
                        .frame(maxHeight: .infinity)
                }
                Text(onFoot ? Fmt.duration(s.pace.rounded()) + " /km" : String(format: "%.1f km/h", s.pace > 0 ? 3600 / s.pace : 0))
                    .font(.subheadline.monospacedDigit())
                Text(String(format: "+%.0f m", s.climbM)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func rows(_ m: ActivityMetrics) -> [(title: String, icon: String, value: String)] {
        func f(_ v: Double?, _ format: String) -> String? { v.map { String(format: format, $0) } }
        let power = m.avgPowerW.map { String(format: "%.0f W", $0) + (m.maxPowerW.map { String(format: " · max %.0f", $0) } ?? "") }
        let all: [(String, String, String?)] = [
            ("Power", "bolt.fill", power),
            ("Cadence", "metronome", f(m.cadence, onFoot ? "%.0f steps/min" : "%.0f rpm")),
            ("Stride", "ruler", f(m.strideM, "%.2f m")),
            ("Vertical oscillation", "arrow.up.and.down", f(m.verticalOscillationCm, "%.1f cm")),
            ("Ground contact", "shoe.fill", f(m.groundContactMs, "%.0f ms")),
            ("Steps", "shoeprints.fill", f(m.steps, "%.0f")),
            ("Total calories", "flame", f(m.totalKcal, "%.0f kcal")),
            ("Average METs", "gauge.with.needle", f(m.avgMETs, "%.1f")),
        ]
        return all.compactMap { r in r.2.map { (title: r.0, icon: r.1, value: $0) } }
    }
}

/// One line over the workout's time. Drag along it to read a moment, as on the heart rate chart.
struct TrackChart: View {
    enum Metric { case speed, elevation }
    let points: [RouteTrack.Point]
    let metric: Metric
    var climb: Double? = nil
    let onFoot: Bool
    @State private var selected: Date?

    private func value(_ p: RouteTrack.Point) -> Double? { metric == .speed ? p.kmh : p.altitude }

    private func text(_ v: Double) -> String {
        switch metric {
        case .elevation: return "\(Int(v.rounded())) m"
        case .speed:
            let speed = String(format: "%.1f km/h", v)
            // Standing still has no pace.
            return onFoot && v > 2 ? speed + " · " + Fmt.duration((3600 / v).rounded()) + " /km" : speed
        }
    }

    var body: some View {
        let shown = points.compactMap { p in value(p).map { (time: p.time, v: $0, km: p.km) } }
        let values = shown.map(\.v)
        let low = values.min() ?? 0, high = values.max() ?? 1
        let pad = max(metric == .speed ? 0.5 : 3, (high - low) * 0.1)
        let lo = metric == .speed ? 0 : low - pad, hi = high + pad
        let colour: Color = metric == .speed ? .blue : .brown
        let current = selected.flatMap { t in shown.min { abs($0.time.timeIntervalSince(t)) < abs($1.time.timeIntervalSince(t)) } }
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                if let c = current {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(text(c.v)).font(.title3.bold().monospacedDigit()).foregroundStyle(colour)
                        Text(String(format: "%.2f km · ", c.km) + c.time.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                    }
                } else if metric == .speed {
                    stat("Average", values.reduce(0, +) / Double(max(1, values.count)), colour)
                    Spacer()
                    stat("Fastest", high, colour)
                } else {
                    if let climb { stat("Climb", climb, colour) }
                    Spacer()
                    stat("Lowest", low, colour)
                    Spacer()
                    stat("Highest", high, colour)
                }
            }
            .frame(minHeight: 44, alignment: .topLeading)
            Chart {
                ForEach(shown, id: \.time) { p in
                    AreaMark(x: .value("Time", p.time), yStart: .value("Low", lo), yEnd: .value("Value", p.v))
                        .foregroundStyle(colour.opacity(0.15)).interpolationMethod(.monotone)
                    LineMark(x: .value("Time", p.time), y: .value("Value", p.v))
                        .foregroundStyle(colour).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)).interpolationMethod(.monotone)
                }
                if let c = current {
                    RuleMark(x: .value("Selected", c.time)).foregroundStyle(.secondary.opacity(0.6))
                    PointMark(x: .value("Time", c.time), y: .value("Value", c.v)).foregroundStyle(colour).symbolSize(60)
                }
            }
            .chartYScale(domain: lo...hi)
            .chartXSelection(value: $selected)
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.hour().minute()) } }
            .frame(height: 150)
        }
        .padding(.vertical, 4)
    }

    private func stat(_ title: String, _ v: Double, _ colour: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(metric == .speed ? String(format: "%.1f km/h", v) : "\(Int(v.rounded())) m").font(.title3.bold().monospacedDigit()).foregroundStyle(colour)
        }
    }
}
