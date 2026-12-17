import Foundation

/// The headers-only list shown while an exercise is dragged (James, 14 Dec): where each block and exercise sits,
/// and every place the dragged one can go. Plain numbers, so it can be tested away from the screen.
public struct ReorderLayout: Equatable, Sendable {
    public struct Block: Equatable, Sendable {
        public var count: Int
        /// Warm-ups are never supersetted.
        public var warmUp: Bool
        public init(count: Int, warmUp: Bool = false) { self.count = count; self.warmUp = warmUp }
    }
    public enum Moving: Equatable, Sendable { case block(Int), exercise(block: Int, index: Int) }
    public enum Slot: Equatable, Hashable, Sendable {
        /// On its own (or as the same superset) before a block; the number of blocks means at the end.
        case before(Int)
        /// Into a superset, before one of its exercises; its count means last.
        case into(block: Int, index: Int)
    }
    public struct Card: Equatable, Sendable {
        public var y: Double, height: Double
        public var titled: Bool
        /// Top of each exercise's row.
        public var rows: [Double]
        /// Drawn as one card with the block above or below it: the warm-up (James, 18 Dec).
        public var joinsAbove = false, joinsBelow = false
    }

    public static let row = 46.0, title = 26.0, gap = 14.0, foot = 8.0

    public private(set) var cards: [Card] = []
    public private(set) var height = 0.0
    public let scale: Double
    private let blocks: [Block]

    /// Squeezed a little to fit `available`, so most workouts show whole; a longer one scrolls.
    public init(_ blocks: [Block], available: Double = .infinity) {
        self.blocks = blocks
        // The warm-ups and stretches at the start share one card under a heading, as in the workout.
        let lead = blocks.prefix { $0.warmUp && $0.count == 1 }.count
        let warm = lead > 1 ? lead : 0
        func top(_ i: Int) -> Double { blocks[i].count > 1 || (i == 0 && warm > 0) ? Self.title : 0 }
        func foot(_ i: Int) -> Double { blocks[i].count > 1 || i == warm - 1 ? Self.foot : 0 }
        func after(_ i: Int) -> Double { i < warm - 1 ? 0 : Self.gap }
        let full = blocks.indices.reduce(Self.gap) { $0 + top($1) + Double(blocks[$1].count) * Self.row + foot($1) + after($1) }
        let scale = full > available && full > 0 ? max(0.8, available / full) : 1
        self.scale = scale
        var y = Self.gap * scale
        for (i, b) in blocks.enumerated() {
            let first = y + top(i) * scale
            let h = (top(i) + Double(b.count) * Self.row + foot(i)) * scale
            cards.append(Card(y: y, height: h, titled: top(i) > 0, rows: (0..<b.count).map { first + Double($0) * Self.row * scale },
                              joinsAbove: i > 0 && i < warm, joinsBelow: i < warm - 1))
            y += h + after(i) * scale
        }
        height = y
    }

    /// Height of the line that marks a slot.
    public func y(of slot: Slot) -> Double {
        switch slot {
        case .before(let i) where i < cards.count && cards[i].joinsAbove: return cards[i].y
        case .before(let i): return i < cards.count ? cards[i].y - Self.gap * scale / 2 : height - Self.gap * scale / 2
        case .into(let b, let i):
            let rows = cards[b].rows
            return i < rows.count ? rows[i] : rows[rows.count - 1] + Self.row * scale
        }
    }

    /// Where the middle of what's dragged sits before it moves.
    public func middle(of m: Moving) -> Double {
        switch m {
        case .block(let i): return cards[i].y + cards[i].height / 2
        case .exercise(let b, let i): return cards[b].rows[i] + Self.row * scale / 2
        }
    }

    /// Over a lone exercise it offers a superset with it at once (James, 17 Dec): its upper half goes first, its
    /// lower half second. A margin at its top and foot stays for dropping above or below it instead.
    public func joined(at y: Double, moving m: Moving) -> Slot? {
        guard case .exercise(let b, _) = m, !blocks[b].warmUp else { return nil }
        let margin = Self.row * scale / 6
        guard let i = cards.indices.first(where: { i in
            i != b && blocks[i].count == 1 && !blocks[i].warmUp && y >= cards[i].y + margin && y <= cards[i].y + cards[i].height - margin
        }) else { return nil }
        return .into(block: i, index: y < cards[i].y + cards[i].height / 2 ? 0 : 1)
    }

    /// A drop that would leave everything as it is.
    public func isNoChange(_ slot: Slot, _ m: Moving) -> Bool {
        switch (m, slot) {
        case (.block(let i), .before(let j)): return j == i || j == i + 1
        case (.exercise(let b, _), .before(let j)) where blocks[b].count == 1: return j == b || j == b + 1
        case (.exercise(let b, let i), .into(let c, let j)): return b == c && (j == i || j == i + 1)
        default: return false
        }
    }

    /// The nearest place for what's dragged; nil where nothing would change.
    public func slot(at y: Double, moving m: Moving) -> Slot? {
        if let join = joined(at: y, moving: m) { return join }
        var slots: [Slot] = (0...blocks.count).map { .before($0) }
        if case .exercise(let b, _) = m, !blocks[b].warmUp {
            for (i, block) in blocks.enumerated() where block.count > 1 { slots += (0...block.count).map { .into(block: i, index: $0) } }
        }
        guard let best = slots.min(by: { abs(self.y(of: $0) - y) < abs(self.y(of: $1) - y) }) else { return nil }
        return isNoChange(best, m) ? nil : best
    }
}
