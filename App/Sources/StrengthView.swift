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

/// Recovery and strength maps behind one switch at the top (James, 17 Dec).
struct BodyMapsView: View {
    let log: ActivityLog
    @AppStorage("bodymaps.strength") private var strength = false

    var body: some View {
        Group {
            if strength { StrengthView() } else { RecoveryView(log: log) }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Map", selection: $strength) {
                    Text("Recovery").tag(false)
                    Text("Strength").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 220)
            }
        }
    }
}
