import Foundation

/// Heart rate zones as Apple Fitness shows them. Apple doesn't share its zones with apps, so the top of each of
/// zones 1 to 4 is set here from James's Fitness app (11 Dec 2026): ≤130, 131-143, 144-156, 157-168, 169+.
public struct HeartZones: Equatable, Sendable {
    /// Highest bpm in zones 1 to 4.
    public var tops: [Int]

    public init(tops: [Int]) { self.tops = tops }

    public static let mine = HeartZones(tops: [130, 143, 156, 168])

    public func zone(for bpm: Double) -> Int {
        let b = Int(bpm.rounded())
        return (tops.firstIndex { b <= $0 } ?? tops.count) + 1
    }
}
