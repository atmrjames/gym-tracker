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

    @Test func aWaysOwnPrecautionAndPreferenceStayWithIt() {
        var machine = ref("Machine Fly", ["Chest fly"], .stack)
        machine.precautions = "Keep elbows soft."
        var dumbbell = ref("Dumbbell Fly", ["Dumbbell pairs"], .perSide, pref: .low)
        dumbbell.precautions = "Keep elbows soft if performed elsewhere.\nUse machine fly instead."
        let m = LibraryRework.Merge(name: "Chest Fly", from: [], aliases: [], extra: [])
        // The dumbbell one is first (it had the name), the machine done far more.
        let r = LibraryRework.merged(m, parts: [dumbbell, machine], uses: [3, 40])
        #expect(r.weightMode == .stack)
        #expect(r.equipmentOptions?.first?.label == "Chest fly")
        #expect(r.preference == nil)
        #expect(r.precautions == "Keep elbows soft.")
        let db = r.equipmentOptions?.first { $0.label == "Dumbbell pairs" }
        #expect(db?.preference == .low && db?.precautions == "Use machine fly instead.")
        #expect(r.equipmentOptions?.first?.preference == nil)
    }

    @Test func nearCopiesOfAPrecautionGo() {
        #expect(LibraryRework.dedupe(["Brace the core.", "brace the core if performed elsewhere", "Slow down."]) == ["Brace the core.", "Slow down."])
    }

    @Test func clashingNamesAreFound() {
        var squat = ref("Squat", [], .bodyweight); squat.aliases = ["Bodyweight Squat"]
        let stretch = ref("Bodyweight squats", [], .bodyweight)
        let c = ExerciseLibrary.clashes([squat, stretch, ref("Bench Press", [], .stack)])
        #expect(c.count == 1 && c[0].0 == "Squat" && c[0].1 == "Bodyweight squats")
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

    // Claude, 20 Dec: "Mobility" isn't equipment; the category says what kind of exercise it is.
    @Test func mobilityLeavesEquipmentAndCategoryDecides() {
        var bridge = ref("Glute Bridge", ["Mobility", "Barbell"], .total, [.glutes])
        bridge.equipmentOptions = [EquipmentOption(["Mobility"], weightMode: .bodyweight, precautions: "Slow."),
                                   EquipmentOption(["Barbell"], weightMode: .total)]
        let r = LibraryRework.withoutMobility(bridge)
        #expect(r.equipmentNames == ["Barbell"])
        #expect(r.equipmentOptions?.map(\.equipment) == [[], ["Barbell"]])
        var mob = ref("Cat Cow", ["Mobility"], .bodyweight, [.lowerBack])
        mob.equipmentOptions = [EquipmentOption(["Mobility"], weightMode: .bodyweight, precautions: "Gentle."),
                                EquipmentOption([], weightMode: .bodyweight)]
        let m = LibraryRework.withoutMobility(mob)
        #expect(m.equipmentNames.isEmpty && m.equipmentOptions == nil && m.precautions == "Gentle.")
        var x = r; x.category = .strength
        #expect(ExerciseClass(x).region != .mobility)
        x.category = .mobility
        #expect(ExerciseClass(x).region == .mobility)
        #expect(Stretches.named("Single Leg Wall Sit")?.strength == true)
        #expect(Stretches.named("Bodyweight squats")?.name == "Warm-up Squat")
    }

    @Test func mergedNotesSkipLinesAlreadyThere() {
        var a = ref("Squat", ["Barbell"], .total, [.quads]); a.notes = "Slow and deep."
        var b = ref("Squats", [], .bodyweight, [.quads]); b.notes = "Slow and deep."
        let r = LibraryRework.merged(.init(name: "Squat", from: ["Squat", "Squats"], aliases: [], extra: []), parts: [a, b])
        #expect(r.notes?.components(separatedBy: "Slow and deep").count == 2)
    }

    // James, 20 Dec: the launch rework wiped every option's preference and precautions.
    @Test func fixingEquipmentKeepsEachWaysOwnDetails() {
        var fly = ref("Chest Fly", ["Chest fly", "Dumbbells"], .stack)
        fly.equipmentOptions = [EquipmentOption(["Chest fly"], weightMode: .stack, preference: .preferred, precautions: "Comfortable grip."),
                                EquipmentOption(["Dumbbells"], weightMode: .perSide, preference: .low, precautions: "Thumb discomfort.")]
        let r = LibraryRework.fixEquipment(fly)
        #expect(r.equipmentOptions?.map(\.preference) == [.preferred, .low])
        #expect(r.equipmentOptions?.map(\.precautions) == ["Comfortable grip.", "Thumb discomfort."])
        #expect(LibraryRework.fixEquipment(r) == r)
    }
}
