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
    }

    public static let row = 46.0, title = 26.0, gap = 14.0, foot = 8.0

    public private(set) var cards: [Card] = []
    public private(set) var height = 0.0
    public let scale: Double
    private let blocks: [Block]

    /// Squeezed a little to fit `available`, so most workouts show whole; a longer one scrolls.
    public init(_ blocks: [Block], available: Double = .infinity) {
        self.blocks = blocks
        let full = blocks.reduce(Self.gap) { $0 + Self.size($1) + Self.gap }
        scale = full > available && full > 0 ? max(0.8, available / full) : 1
        var y = Self.gap * scale
        for b in blocks {
            let titled = b.count > 1
            let first = y + (titled ? Self.title * scale : 0)
            let h = Self.size(b) * scale
            cards.append(Card(y: y, height: h, titled: titled, rows: (0..<b.count).map { first + Double($0) * Self.row * scale }))
            y += h + Self.gap * scale
        }
        height = y
    }

    private static func size(_ b: Block) -> Double { Double(b.count) * row + (b.count > 1 ? title + foot : 0) }

    /// Height of the line that marks a slot.
    public func y(of slot: Slot) -> Double {
        switch slot {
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

    /// A lone exercise the drag is over, which it can join as a superset after a moment's hover (James, 17 Dec).
    public func joinable(at y: Double, moving m: Moving) -> Int? {
        guard case .exercise(let b, _) = m, !blocks[b].warmUp else { return nil }
        return cards.indices.first { i in
            i != b && blocks[i].count == 1 && !blocks[i].warmUp && y >= cards[i].y && y <= cards[i].y + cards[i].height
        }
    }

    /// Once hovering has offered a superset: a little up from where it was offered goes first in it, down goes
    /// second. Nil once the drag has left the exercise.
    public func joined(_ block: Int, offeredAt anchor: Double, y: Double) -> Slot? {
        let c = cards[block], slack = Self.gap * scale
        guard y >= c.y - slack, y <= c.y + c.height + slack else { return nil }
        let first = abs(y - anchor) < 5 ? y < c.y + c.height / 2 : y < anchor
        return .into(block: block, index: first ? 0 : 1)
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
        var slots: [Slot] = (0...blocks.count).map { .before($0) }
        if case .exercise(let b, _) = m, !blocks[b].warmUp {
            for (i, block) in blocks.enumerated() where block.count > 1 { slots += (0...block.count).map { .into(block: i, index: $0) } }
        }
        guard let best = slots.min(by: { abs(self.y(of: $0) - y) < abs(self.y(of: $1) - y) }) else { return nil }
        return isNoChange(best, m) ? nil : best
    }
}
