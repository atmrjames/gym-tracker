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

/// Four rising bars, one per band, filled from the left up to the score (5 fills two thirds of the second): the
/// small mark on the summary row. Plain rounded bars: the sloped ones looked wonky that small (James, 15 Dec).
struct EffortBarsIcon: View {
    let score: Int?
    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(EffortBand.allCases, id: \.self) { band in
                let scores = band.scores
                let filled: CGFloat = score.map { s in
                    s >= scores.upperBound ? 1 : s < scores.lowerBound ? 0
                        : CGFloat(s - scores.lowerBound + 1) / CGFloat(scores.count)
                } ?? 0
                ZStack(alignment: .leading) {
                    Color.secondary.opacity(0.25)
                    GeometryReader { g in EffortScale.colour(score ?? 1).frame(width: g.size.width * filled) }
                }
                .frame(width: 8, height: 8 + CGFloat(band.rawValue) * 5)
                .clipShape(.rect(cornerRadius: 2))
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

