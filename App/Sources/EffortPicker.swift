import SwiftUI

/// The session effort, in the style of Apple Fitness's rating (James, 15 Dec): rising bars in four bands,
/// the score with its band, and what each band means.
enum EffortBand: Int, CaseIterable {
    case easy, moderate, hard, allOut

    init(_ n: Int) { self = switch n { case ...3: .easy; case 4...6: .moderate; case 7...8: .hard; default: .allOut } }
    var scores: ClosedRange<Int> { switch self { case .easy: 1...3; case .moderate: 4...6; case .hard: 7...8; case .allOut: 9...10 } }
    var name: String { switch self { case .easy: "Easy"; case .moderate: "Moderate"; case .hard: "Hard"; case .allOut: "All out" } }
    var meaning: String {
        switch self {
        case .easy: "Not challenging. Could keep going a long time."
        case .moderate: "Working, but comfortable. Could keep going for a while."
        case .hard: "Challenging and uncomfortable. Couldn't keep going for long."
        case .allOut: "Extremely uncomfortable. Could barely keep going."
        }
    }
}

/// A bar with round corners whose top slopes up to the right: `drop` is how far below the right edge the left
/// edge starts (0...1). The outline wraps two upright capsules, so a selected column sits exactly inside it.
struct SlopedBar: Shape {
    var drop: CGFloat
    var radius: CGFloat
    func path(in r: CGRect) -> Path {
        let k = min(radius, r.width / 2, r.height * (1 - drop) / 2)
        let left = CGPoint(x: r.minX + k, y: r.minY + r.height * drop + k)
        let right = CGPoint(x: r.maxX - k, y: r.minY + k)
        let slope = Angle(radians: atan2(left.y - right.y, right.x - left.x))
        var p = Path()
        p.addArc(center: left, radius: k, startAngle: .degrees(180), endAngle: .degrees(270) - slope, clockwise: false)
        p.addArc(center: right, radius: k, startAngle: .degrees(270) - slope, endAngle: .degrees(360), clockwise: false)
        p.addArc(center: CGPoint(x: right.x, y: r.maxY - k), radius: k, startAngle: .zero, endAngle: .degrees(90), clockwise: false)
        p.addArc(center: CGPoint(x: left.x, y: r.maxY - k), radius: k, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.closeSubpath()
        return p
    }
}

/// Four rising, sloped bars, filled from the left up to the score (5 fills two thirds of the second): the small
/// mark on the summary row.
struct EffortBarsIcon: View {
    let score: Int?
    var body: some View {
        HStack(alignment: .bottom, spacing: 2.5) {
            ForEach(EffortBand.allCases, id: \.self) { band in
                let scores = band.scores
                let filled: CGFloat = score.map { s in
                    s >= scores.upperBound ? 1 : s < scores.lowerBound ? 0
                        : CGFloat(s - scores.lowerBound + 1) / CGFloat(scores.count)
                } ?? 0
                let height = 10 + CGFloat(band.rawValue) * 5
                let shape = SlopedBar(drop: CGFloat(scores.count) * 1.6 / height, radius: 2.5)   // the same slope on every bar
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Color.secondary.opacity(0.25)
                        EffortScale.colour(score ?? 1).frame(width: g.size.width * filled)
                    }
                }
                .frame(width: CGFloat(scores.count) * 4, height: height)
                .clipShape(shape)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Summary row: the score in a circle, its band in colour, the bars on the right. Tap to rate or change.
struct EffortRow: View {
    let score: Int?
    var body: some View {
        HStack(spacing: 10) {
            if let score {
                Text("\(score)").font(.subheadline.bold().monospacedDigit()).foregroundStyle(EffortScale.colour(score))
                    .frame(width: 32, height: 32).background(EffortScale.colour(score).opacity(0.2), in: .circle)
                Text(EffortBand(score).name).font(.title2.weight(.semibold)).foregroundStyle(EffortScale.colour(score))
            } else {
                Text("Rate your effort").font(.headline).foregroundStyle(.tint)
            }
            Spacer()
            EffortBarsIcon(score: score)
        }
        .contentShape(.rect)
    }
}

/// Full-screen rating: drag or tap the bars, or pick a line from the bands below.
struct EffortSheet: View {
    let initial: Int?
    let done: (Int?) -> Void
    @State private var score: Int
    @Environment(\.dismiss) private var dismiss

    init(initial: Int?, done: @escaping (Int?) -> Void) {
        self.initial = initial
        self.done = done
        _score = State(initialValue: initial ?? 5)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Text("Rate your effort").font(.title.bold()).padding(.top, 8)
                    bars.frame(height: 220)
                    HStack(spacing: 12) {
                        Text("\(score)").font(.headline.monospacedDigit()).frame(width: 34, height: 34).background(.white.opacity(0.2), in: .circle)
                        Text(EffortBand(score).name).font(.title2)
                        Spacer()
                    }
                    .padding().background(.white.opacity(0.12), in: .capsule)
                    ForEach(EffortBand.allCases, id: \.self) { band in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(band.name).font(.title3.bold())
                            Text(band.meaning).font(.subheadline).opacity(0.85)
                            VStack(spacing: 2) {
                                ForEach(Array(band.scores), id: \.self) { n in
                                    Button { withAnimation(.snappy) { score = n } } label: {
                                        HStack {
                                            Text("\(n)").font(.subheadline.bold().monospacedDigit()).frame(width: 30, height: 30).background(.white.opacity(0.2), in: .circle)
                                            Text(band.name).font(.body)
                                            Spacer()
                                            if n == score { Image(systemName: "checkmark") }
                                        }
                                        .padding(.horizontal).padding(.vertical, 8)
                                        .background(.white.opacity(n == score ? 0.22 : 0.1))
                                    }
                                }
                            }
                            .clipShape(.rect(cornerRadius: 14))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if initial != nil {
                        Button("Clear effort", role: .destructive) { done(nil); dismiss() }.padding(.top, 4)
                    }
                }
                .padding()
            }
            .foregroundStyle(.white)
            .background(LinearGradient(colors: [EffortScale.colour(score).opacity(0.9), EffortScale.colour(score).opacity(0.35), .black],
                                       startPoint: .top, endPoint: .bottom).ignoresSafeArea())
            .animation(.easeInOut(duration: 0.25), value: score)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { done(score); dismiss() } }
            }
        }
    }

    /// Ten rising columns in bands of 3, 3, 2 and 2; the chosen one is a white bar.
    private var bars: some View {
        GeometryReader { geo in
            let gap: CGFloat = 8
            let column = (geo.size.width - gap * 3) / 10
            HStack(alignment: .bottom, spacing: gap) {
                ForEach(EffortBand.allCases, id: \.self) { band in
                    HStack(alignment: .bottom, spacing: 0) {
                        ForEach(Array(band.scores), id: \.self) { n in
                            ZStack(alignment: .bottom) {
                                Color.clear
                                if n == score {
                                    Capsule().fill(.white).frame(width: column, height: height(n, geo.size.height))
                                } else {
                                    Circle().fill(.white.opacity(0.5)).frame(width: 5, height: 5).padding(.bottom, 12)
                                }
                            }
                            .frame(width: column, height: height(n, geo.size.height))
                        }
                    }
                    .background(alignment: .bottom) {
                        // Sloping up to the right, from the band's first column to its last.
                        let top = height(band.scores.upperBound, geo.size.height)
                        SlopedBar(drop: (top - height(band.scores.lowerBound, geo.size.height)) / top, radius: column * 0.5)
                            .fill(.white.opacity(0.15))
                            .frame(height: top)
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                let n = Int((v.location.x / geo.size.width * 10).rounded(.down)) + 1
                let clamped = min(max(n, 1), 10)
                if clamped != score { score = clamped }
            })
            .sensoryFeedback(.selection, trigger: score)
        }
    }

    private func height(_ n: Int, _ full: CGFloat) -> CGFloat { full * (0.32 + 0.068 * CGFloat(n - 1)) }
}
