import Testing
import Foundation
@testable import GymCore

struct LibraryReworkTests {
    func ref(_ name: String, _ equipment: [String], _ mode: WeightMode?, _ muscles: [Muscle] = [.chest], pref: ExercisePreference? = nil) -> ExerciseRef {
        var r = ExerciseRef(name: name, weightMode: mode)
        r.equipmentNames = equipment
        r.primaryMuscles = muscles
        r.preference = pref
        return r
    }

    @Test func stackStartsAt10AndDumbbellsArePairsFrom3() {
        #expect(Equipment.stackLoads == [10, 15, 20, 25, 30, 35, 45, 55, 65, 75, 85, 95, 105, 115, 125, 140, 155, 170, 185, 200])
        #expect(Equipment.dumbbells.availableKg.first == 3)
        #expect(Equipment.named("Dumbbells")?.name == "Dumbbell pairs")
        #expect(Equipment.named("Medicine ball")?.availableKg == [6])
    }

    @Test func setupsResolveToTheirStation() {
        let high = Equipment.named("high pulley")
        #expect(high?.name == "High pulley")
        #expect(high?.availableKg == Equipment.stackLoads)
        let (piece, setup) = Equipment.resolve("Leg press machine")!
        #expect(piece.name == "Pulley station" && setup?.name == "Leg press")
        #expect(Equipment.named("Stability ball")?.setups?.map(\.name) == ["55 cm ball", "65 cm ball"])
    }

    @Test func plateTotals() {
        #expect(Equipment.plateTotals(bar: 10, pairs: [5, 2.5]) == [10, 15, 20, 25])
        var e = Equipment(name: "Plate-loaded row", kind: .station, loading: .plates)
        e.plateKg = [10]; e.barKg = 0
        #expect(e.loads == [0, 20])
    }

    @Test func bench_press_merges_with_equipment_as_options() {
        let lib = ExerciseLibrary([
            ref("Machine Bench Press", ["Press station"], .stack),
            ref("Dumbbell Bench Press", ["Dumbbells", "Adjustable bench"], .perSide),
            ref("Hanging Knee Raise", ["Power tower"], .bodyweight, [.abs]),
            ref("Hanging Leg Raise", ["Power tower"], .bodyweight, [.abs]),
            ref("Dumbbell Pullover", ["Dumbbells", "Adjustable bench"], .total, [.lats]),
        ].map(LibraryRework.fixEquipment))
        let plan = LibraryRework.plan(lib)
        let bench = plan.first { $0.name == "Bench Press" }!
        #expect(bench.from == ["Machine Bench Press", "Dumbbell Bench Press"])
        #expect(plan.contains { $0.name == "Hanging Leg Raise" && $0.from == ["Hanging Leg Raise", "Hanging Knee Raise"] })
        #expect(plan.contains { $0.name == "Pullover" && $0.from == ["Dumbbell Pullover"] })

        let merged = LibraryRework.merged(bench, parts: bench.from.map { lib.match($0)! })
        #expect(merged.aliases.contains("Machine Bench Press") && merged.aliases.contains("Chest Press"))
        #expect(merged.equipmentOptions?.map(\.label) == ["Press station", "Dumbbell pairs + Adjustable bench"])
        #expect(merged.option(named: "Dumbbell Bench Press", weightMode: nil)?.label == "Dumbbell pairs + Adjustable bench")
        #expect(merged.option(named: "Bench Press", weightMode: .stack)?.label == "Press station")
        #expect(merged.option(named: "Bench Press", weightMode: nil) == nil)
    }

    @Test func avoidWinsAndRunningTwiceDoesNothing() {
        let lib = ExerciseLibrary([ref("Dumbbell Squat", ["Dumbbells"], .perSide, [.quads], pref: .preferred),
                                   ref("Air Squats", [], .bodyweight, [.quads], pref: .avoid)])
        let m = LibraryRework.plan(lib).first { $0.name == "Squat" }!
        let merged = LibraryRework.merged(m, parts: m.from.map { lib.match($0)! })
        #expect(merged.preference == .avoid)
        let after = ExerciseLibrary([merged])
        #expect(LibraryRework.plan(after).isEmpty)
    }

    @Test func variantsRoundTrip() {
        let v = LibraryRework.Variants(options: [EquipmentOption(["Press station"], weightMode: .stack)], byName: ["a": "b"])
        #expect(LibraryRework.Variants.read(v.json()) == v)
        #expect(LibraryRework.Variants().json() == nil)
    }

    @Test func swimsRunsAndRidesCountForMuscles() {
        #expect(Recovery.activities(for: .lats).contains("Swimming"))
        #expect(Recovery.activities(for: .quads).contains("Cycling"))
        let ride = Activity(date: .now, kind: .other, name: "Cycling", minutes: 30, km: 10)
        #expect(Recovery.load(for: ride)?[.quads] != nil)
    }
}
