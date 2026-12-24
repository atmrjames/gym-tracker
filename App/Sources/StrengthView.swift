import SwiftUI
import SwiftData
import GymCore
import GymStore

/// Which muscles are relatively strong or weak against his own average (James, 15 Dec), on the same body map as
/// recovery: orange stronger, blue weaker, grey about average or no data.
struct StrengthView: View {
    @Environment(\.modelContext) private var context
    @State private var scores: [Strength.MuscleScore]?
    @State private var selected: Muscle?

    static func colour(_ score: Double?) -> Color {
        guard let score else { return Color.gray.opacity(0.25) }
        let d = max(-0.4, min(0.4, score - 1)) / 0.4   // -1 ... 1
        if abs(d) < 0.12 { return Color.gray.opacity(0.45) }
        return (d > 0 ? Color.orange : Color.blue).opacity(0.3 + 0.6 * abs(d))
    }

    static func percent(_ score: Double) -> String {
        let p = Int(((score - 1) * 100).rounded())
        return p == 0 ? "average" : (p > 0 ? "+\(p)%" : "\(p)%")
    }

    var body: some View {
        let byMuscle = Dictionary((scores ?? []).map { ($0.muscle, $0) }, uniquingKeysWith: { a, _ in a })
        List {
            Section {
                HStack(spacing: 16) {
                    ForEach([BodyMap.Side.front, .back], id: \.self) { side in
                        VStack(spacing: 6) {
                            BodyMap(side: side, freshness: [:], selected: selected, onTap: { m in
                                withAnimation(.snappy) { selected = selected == m ? nil : m }
                            }, colour: { Self.colour(byMuscle[$0]?.score) })
                            Text(side == .front ? "Front" : "Back").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(height: 330)
                .frame(maxWidth: .infinity)
                .sensoryFeedback(.selection, trigger: selected)
                if let m = selected {
                    if let s = byMuscle[m] {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(m.displayName).font(.headline)
                                Spacer()
                                Text(Self.percent(s.score)).font(.headline.monospacedDigit()).foregroundStyle(Self.colour(s.score))
                            }
                            ForEach(s.lifts, id: \.exercise) { l in
                                HStack {
                                    Text(l.exercise).font(.subheadline)
                                    Spacer()
                                    Text("\(Fmt.kg(l.e1RM.rounded())) 1RM · \(Self.percent(l.relative))")
                                        .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                                }
                            }
                        }
                    } else {
                        Text("\(m.displayName): no weighted lifts in the last 12 weeks that this can compare.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                } else if scores == nil {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    HStack(spacing: 14) {
                        ForEach([(1.35, "Stronger"), (1.0, "About average"), (0.65, "Weaker")], id: \.1) { s, label in
                            HStack(spacing: 5) {
                                Circle().fill(Self.colour(s)).frame(width: 9, height: 9)
                                Text(label).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                    }
                }
            }
            if let scores, !scores.isEmpty {
                Section("Strongest to weakest") {
                    ForEach(scores, id: \.muscle) { s in
                        Button { withAnimation(.snappy) { selected = s.muscle } } label: {
                            HStack {
                                Circle().fill(Self.colour(s.score)).frame(width: 10, height: 10)
                                Text(s.muscle.displayName)
                                Spacer()
                                Text(Self.percent(s.score)).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                        .tint(.primary)
                    }
                }
            }
            Section {
                Text("Each lift's best estimated one-rep max from the last 12 weeks, compared with how much people typically lift on it relative to a bench press. That puts every lift on one scale; your median is \"average\", and a muscle's score is the average of the lifts that train it most. It compares your muscles with each other, not with other people, and machines vary, so treat it as a rough guide.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Strength")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            let since = Date.now.addingTimeInterval(-12 * 7 * 86400)
            scores = (try? await Background.run(context.container) { ctx in
                let store = GymStore(ctx)
                return Strength.compute(try store.completedRecords(since: since), library: try store.library())
            }) ?? []
        }
    }
}

/// Recovery, strength and neglect maps behind one switch at the top (James, 17 Dec).
struct BodyMapsView: View {
    let log: ActivityLog
    @AppStorage("bodymaps.page") private var page = 0

    var body: some View {
        Group {
            switch page {
            case 1: StrengthView()
            case 2: NeglectView()
            default: RecoveryView(log: log)
            }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Map", selection: $page) {
                    Text("Recovery").tag(0)
                    Text("Strength").tag(1)
                    Text("Neglect").tag(2)
                }
                .pickerStyle(.segmented)
                .frame(width: 270)
            }
        }
    }
}

/// Muscles trained less than usual: the last 14 days against the 8 weeks before (James, 14 Dec).
struct NeglectView: View {
    @Environment(\.modelContext) private var context
    @State private var entries: [Neglect.Entry]?
    @State private var selected: Muscle?

    static func colour(_ ratio: Double?) -> Color {
        guard let ratio else { return Color.gray.opacity(0.2) }
        if ratio >= 0.8 { return Color.green.opacity(0.35) }
        return Color.purple.opacity(0.35 + 0.6 * (1 - max(0, ratio) / 0.8))
    }

    var body: some View {
        let by = Dictionary((entries ?? []).map { ($0.muscle, $0) }, uniquingKeysWith: { a, _ in a })
        List {
            Section {
                HStack(spacing: 16) {
                    ForEach([BodyMap.Side.front, .back], id: \.self) { side in
                        BodyMap(side: side, freshness: [:], selected: selected, onTap: { m in
                            withAnimation(.snappy) { selected = selected == m ? nil : m }
                        }, colour: { Self.colour(by[$0]?.ratio) })
                    }
                }
                .frame(height: 330).frame(maxWidth: .infinity)
                if let m = selected {
                    if let e = by[m] { row(e) } else { Text("\(m.displayName): not enough history to compare.").foregroundStyle(.secondary) }
                } else if entries == nil {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            let low = (entries ?? []).filter { $0.ratio < 0.6 }
            if !low.isEmpty {
                Section("Under their usual amount") { ForEach(low, id: \.muscle) { row($0) } }
            } else if entries != nil {
                Section { Text("Nothing well under its usual amount. Nice.").foregroundStyle(.secondary) }
            }
            Section {
                Text("Working sets in the last 14 days against your average for 14 days over the 8 weeks before. Purple is under 80% of usual; the darker, the bigger the gap. Claude sees the same list.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Neglect")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            let since = Date.now.addingTimeInterval(-72 * 86400)
            entries = (try? await Background.run(context.container) { ctx in
                let store = GymStore(ctx)
                return Neglect.compute(try store.completedRecords(since: since), library: try store.library())
            }) ?? []
        }
    }

    private func row(_ e: Neglect.Entry) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Circle().fill(Self.colour(e.ratio)).frame(width: 10, height: 10)
                Text(e.muscle.displayName).font(.headline)
                Spacer()
                Text("\(Int((e.ratio * 100).rounded()))% of usual").monospacedDigit().foregroundStyle(.secondary)
            }
            if !e.exercises.isEmpty {
                Text("Usually from " + e.exercises.joined(separator: ", ")).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}
