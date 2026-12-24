import Foundation
import Testing
@testable import GymCore

@Suite struct SetTwins {
    @Test func onlyLaterIdenticalSetsFollow() {
        let ten = SetShape(kind: .working, reps: 10, weightKg: 50)
        let sets: [SetShape?] = [ten, ten, SetShape(kind: .ramp, reps: 10, weightKg: 50), ten,
                                 SetShape(kind: .working, reps: 10, weightKg: 55), nil, ten]
        #expect(SetShape.laterTwins(of: ten, after: 1, in: sets) == [3, 6])
        #expect(SetShape.laterTwins(of: ten, after: 6, in: sets) == [])
    }

    @Test func aDifferentRightSideIsNotATwin() {
        let a = SetShape(kind: .working, reps: 10, weightKg: 20, repsRight: 10, weightKgRight: 20)
        let b = SetShape(kind: .working, reps: 10, weightKg: 20, repsRight: 8, weightKgRight: 20)
        #expect(SetShape.laterTwins(of: a, after: 0, in: [a, b, a]) == [2])
    }
}
