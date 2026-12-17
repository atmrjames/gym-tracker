import Testing
@testable import GymCore

@Suite struct ExerciseSearchTests {
    @Test func alternativeNamesFindTheExercise() {
        #expect(ExerciseSearch.matches("bench press", name: "Machine Bench Press"))
        #expect(ExerciseSearch.matches("chest press", name: "Machine Bench Press"))
        #expect(ExerciseSearch.matches("bench", name: "Machine Bench Press"))
        #expect(ExerciseSearch.matches("ohp", name: "Seated Shoulder Press"))
        #expect(ExerciseSearch.matches("db curl", name: "Dumbbell Bicep Curl"))
        #expect(ExerciseSearch.matches("hamstring curl", name: "Lying Leg Curl"))
        #expect(ExerciseSearch.matches("pull-down", name: "Lat Pulldown"))
        #expect(ExerciseSearch.matches("rdl", name: "Romanian Deadlift"))
        #expect(ExerciseSearch.matches("farmer's walk", name: "Farmers Carry"))
        #expect(ExerciseSearch.matches("Wall", name: "Something", aliases: ["Wall Slide"]))
    }

    @Test func unrelatedQueriesDont() {
        #expect(!ExerciseSearch.matches("leg press", name: "Machine Bench Press"))
        #expect(ExerciseSearch.matches("curl", name: "Leg Curl"))
        #expect(!ExerciseSearch.matches("squat", name: "Leg Curl"))
    }

    @Test func partTypedAlternativeNames() {
        #expect(ExerciseSearch.matches("Chest P", name: "Machine Bench Press"))
        #expect(ExerciseSearch.matches("chest pr", name: "Bench Press"))
        #expect(!ExerciseSearch.matches("Chest P", name: "Leg Press"))
    }
}
