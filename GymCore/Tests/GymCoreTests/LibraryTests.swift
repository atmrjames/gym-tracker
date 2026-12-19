import Foundation
import Testing
@testable import GymCore

@Suite struct Library {
    let base = ExerciseLibrary([
        ExerciseRef(name: "Lat Pulldown", measurement: .repsWeight, weightMode: .stack, needsConfirmation: true),
        ExerciseRef(name: "Cycling - Stationary", aliases: ["Upright Bike"], measurement: .durationDistance),
    ])

    @Test func writesOneRowPerExerciseMostUsedFirst() throws {
        let csv = LibraryCSV.write(base, usage: ["Cycling - Stationary": .init(sets: 40, last: "2026-12-01"),
                                                 "Lat Pulldown": .init(sets: 3, last: "2026-11-30")])
        let t = CSVTable(text: csv)
        #expect(t.header == LibraryCSV.columns + LibraryCSV.infoColumns)
        #expect(t.rows.count == 2)
        #expect(t.value("Exercise", row: 0) == "Cycling - Stationary")
        #expect(t.value("Aliases", row: 0) == "Upright Bike")
        #expect(t.value("TimesLogged", row: 0) == "40")
        #expect(t.value("WeightMode", row: 1) == "stack")
    }

    @Test func aiFilledFileMergesIntoLibrary() throws {
        let filled = """
        ```csv
        FormatVersion,Exercise,Aliases,Equipment,Measurement,WeightMode,PrimaryMuscles,SecondaryMuscles,TertiaryMuscles,Preference,DefaultRestS,Precautions,Notes,Link,TimesLogged,LastLogged
        1,Lat Pulldown,Wide Grip Lat Pulldown,High pulley,repsWeight,stack,Lats,Biceps; Rear delts; upper back,Forearms,preferred,120,"Don't pull behind the neck, shoulder",,,3,2026-11-30
        1,Upright Bike,,,,,,,,occasional,,,,,40,2026-12-01
        1,Hip Thrust Machine,,Low pulley,repsWeight,stack,Glutes,Hamstrings,,,,,,,0,
        ```
        """
        let result = LibraryCSV.parse(filled, into: base)
        #expect(result.errors.isEmpty)
        #expect(result.added == ["Hip Thrust Machine"])
        #expect(result.updated == ["Lat Pulldown", "Cycling - Stationary"])
        let lat = try #require(result.library.match("wide grip lat pulldown"))
        #expect(lat.name == "Lat Pulldown")
        #expect(lat.primaryMuscles == [.lats])
        #expect(lat.secondaryMuscles == [.biceps, .rearDelts, .upperBack])
        #expect(lat.preference == .preferred && lat.defaultRestS == 120 && !lat.needsConfirmation)
        #expect(lat.precautions == "Don't pull behind the neck, shoulder")
        #expect(lat.equipment?.name == "High pulley" && lat.equipmentNames == ["High pulley"])
        // Matched by alias; blank cells leave the bike's fields alone.
        let bike = try #require(result.library.match("Cycling - Stationary"))
        #expect(bike.preference == .occasional && bike.measurement == .durationDistance)
        #expect(result.issues.contains { $0.message.contains("matched Cycling - Stationary by alias") })
    }

    @Test func badRowsAreSkippedWithReasons() {
        let text = """
        FormatVersion,Exercise,Measurement,WeightMode,PrimaryMuscles,Preference,DefaultRestS
        2,Squat,,,,,
        1,,,,,,
        1,Leg Press,reps,,Quads,,
        1,Leg Curl,,,Hamstrings; Wings,occasional,
        1,Calf Raise,,,Calves,,ninety
        1,Leg Extension,,,Quads,,
        1,leg extension,,,Quads,,
        """
        let result = LibraryCSV.parse(text, into: ExerciseLibrary())
        #expect(result.added == ["Leg Curl", "Leg Extension"])
        #expect(result.errors.count == 5)
        #expect(result.issues.contains { $0.message.contains("muscle 'Wings'") })
    }

    @Test func aliasNamingAnotherExerciseMergesIt() throws {
        let lib = ExerciseLibrary([ExerciseRef(name: "Leg Press", weightMode: .stack),
                                   ExerciseRef(name: "Machine Leg Press", aliases: ["Seated Leg Press"], weightMode: .stack),
                                   ExerciseRef(name: "Standing Leg Curl", weightMode: .perSide)])
        let text = """
        FormatVersion,Exercise,Aliases,WeightMode,SideMode,PrimaryMuscles,Preference
        1,Leg Press,Machine Leg Press,stack,,Quads,low
        1,Standing Leg Curl,,stack,eachSide,Hamstrings,preferred
        """
        let result = LibraryCSV.parse(text, into: lib)
        #expect(result.errors.isEmpty)
        #expect(result.merged == ["Machine Leg Press → Leg Press"])
        #expect(result.library.exercises.map(\.name) == ["Leg Press", "Standing Leg Curl"])
        let press = try #require(result.library.match("Seated Leg Press"))
        #expect(press.name == "Leg Press" && press.aliases == ["Machine Leg Press", "Seated Leg Press"] && press.preference == .low)
        let curl = try #require(result.library.match("Standing Leg Curl"))
        #expect(curl.weightMode == .stack && curl.sideMode == .eachSide)
    }

    @Test func aliasThatIsAlsoItsOwnRowIsNotMerged() {
        let lib = ExerciseLibrary([ExerciseRef(name: "Leg Press"), ExerciseRef(name: "Machine Leg Press")])
        let text = """
        FormatVersion,Exercise,Aliases,PrimaryMuscles
        1,Leg Press,Machine Leg Press,Quads
        1,Machine Leg Press,,Quads
        """
        let result = LibraryCSV.parse(text, into: lib)
        #expect(result.merged.isEmpty && result.library.exercises.count == 2)
        #expect(result.issues.contains { $0.message.contains("also listed as its own exercise") })
    }

    @Test func roundTripsThroughWriteAndParse() throws {
        var e = ExerciseRef(name: "Seated Row", equipment: Equipment.named("mid PULLEY"), weightMode: .stack)
        e.primaryMuscles = [.upperBack, .lats]
        e.secondaryMuscles = [.biceps]
        e.preference = .avoid
        e.sideMode = .alternating
        e.precautions = "Neutral spine;\nno jerking"
        let lib = ExerciseLibrary([e])
        let back = LibraryCSV.parse(LibraryCSV.write(lib), into: ExerciseLibrary())
        #expect(back.errors.isEmpty)
        #expect(back.library.exercises == [e])
    }

    @Test func exerciseCanUseSeveralPiecesOfEquipment() throws {
        let text = """
        FormatVersion,Exercise,Equipment,PrimaryMuscles
        1,Dumbbell Bench Press,Adjustable bench; Dumbbells,Chest
        1,Push Up,Bodyweight,Chest
        1,Barbell Bench Press,Barbell; Bench rack,Chest
        """
        let result = LibraryCSV.parse(text, into: ExerciseLibrary())
        let db = try #require(result.library.match("Dumbbell Bench Press"))
        #expect(db.equipmentNames == ["Adjustable bench", "Dumbbell pairs"] && db.equipment == .dumbbells)
        #expect(result.library.match("Push Up")?.equipmentNames == [])
        #expect(result.issues.filter { $0.message.contains("isn't in your gym") }.count == 2)
        #expect(Muscle(text: "rotator cuff") == .rotatorCuff)
    }

    @Test func musclesAcceptDisplayAndRawNames() {
        #expect(Muscle(text: "Front delts") == .frontDelts)
        #expect(Muscle(text: "front-delts") == .frontDelts)
        #expect(Muscle(text: "HIPFLEXORS") == .hipFlexors)
        #expect(Muscle(text: "pecs") == nil)
    }

    /// Writes the seed library from the real FitBod export for the AI to fill in. Run with GYM_LIBRARY_OUT=/path.csv.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["GYM_FITBOD_EXPORT"] != nil))
    func realSeedLibraryFile() throws {
        let text = try String(contentsOfFile: try #require(ProcessInfo.processInfo.environment["GYM_FITBOD_EXPORT"]), encoding: .utf8)
        let rows = try FitBod.parse(text)
        let library = ExerciseLibrary.seed(fromFitBod: rows)
        let csv = LibraryCSV.write(library, usage: LibraryCSV.usage(fromFitBod: rows))
        let back = LibraryCSV.parse(csv, into: library)
        #expect(back.errors.isEmpty && back.added.isEmpty)
        if let out = ProcessInfo.processInfo.environment["GYM_LIBRARY_OUT"] { try csv.write(toFile: out, atomically: true, encoding: .utf8) }
    }
}

extension Library {
    /// Checks an AI-filled library file against the real history. Run with GYM_FITBOD_EXPORT and GYM_LIBRARY_FILLED.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["GYM_LIBRARY_FILLED"] != nil
                   && ProcessInfo.processInfo.environment["GYM_FITBOD_EXPORT"] != nil))
    func realFilledLibraryImports() throws {
        let env = ProcessInfo.processInfo.environment
        let rows = try FitBod.parse(try String(contentsOfFile: try #require(env["GYM_FITBOD_EXPORT"]), encoding: .utf8))
        let seed = ExerciseLibrary.seed(fromFitBod: rows)
        let result = LibraryCSV.parse(try String(contentsOfFile: try #require(env["GYM_LIBRARY_FILLED"]), encoding: .utf8), into: seed)
        for issue in result.issues { print("LIBRARY", issue) }
        let missing = seed.exercises.map(\.name).filter { n in !result.updated.contains(n) }
        print("LIBRARY added:", result.added, "updated:", result.updated.count, "not updated:", missing)
        for e in result.library.exercises {
            let s = seed.match(e.name)!
            if s.measurement != e.measurement || s.weightMode != e.weightMode {
                print("LIBRARY changed", e.name, "\(s.measurement)/\(s.weightMode.map(\.rawValue) ?? "-")", "->",
                      "\(e.measurement)/\(e.weightMode.map(\.rawValue) ?? "-")")
            }
        }
        #expect(result.errors.isEmpty && result.added.isEmpty)
    }
}
