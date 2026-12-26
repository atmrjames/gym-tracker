import Foundation

/// The plan CSV rules, written once for the context pack and the copyable prompt (ChatGPT's first review asked
/// for them to be explicit). The example is checked by a test, so it always imports cleanly.
public enum PlanFormat {
    public static var rules: [String] {
        let columns: String = PlanWriter.columns.joined(separator: ",")
        let blockTypes: String = BlockType.allCases.map(\.rawValue).joined(separator: ", ")
        let setTypes: String = SetType.allCases.map(\.rawValue).joined(separator: ", ")
        let weightModes: String = WeightMode.allCases.map(\.rawValue).joined(separator: ", ")
        let sideModes: String = SideMode.allCases.map(\.rawValue).joined(separator: ", ")
        var r: [String] = []
        r.append("One row per set, in the order the sets are done. Columns: \(columns).")
        r.append("Required: FormatVersion (1), PlanID, WorkoutName, Block, BlockType, RoundNo, Order, Exercise, SetType, SetNo. Everything else is optional; leave it blank rather than guessing.")
        r.append("Block numbers the blocks 1, 2, 3… in order. BlockType: \(blockTypes).")
        r.append("Single blocks hold one exercise, and every row has RoundNo 1 and Order 1.")
        r.append("Superset and circuit blocks: RoundNo counts the rounds (1, 2, 3…); Order is the exercise's place within the round (1, 2…). Every round lists every exercise, in the same Order.")
        r.append("Warm-up and mobility exercises always go in their own single blocks, never in a superset or circuit.")
        r.append("SetType: \(setTypes). SetNo counts separately for each exercise and SetType within a block: ramps 1, 2 then working 1, 2, 3.")
        r.append("Ramp sets for a superset exercise go in their own single block just before the superset. The app moves them into the superset and lines them up so every exercise's ramps finish in the same round, then its working sets likewise (the exercise with most sets starts, the others join).")
        r.append("WeightMode: \(weightModes) (perSide = the weight of one dumbbell or kettlebell, one in each hand). SideMode: \(sideModes) (eachSide = all reps on one side, then the other; TargetReps is per side). They're independent: Standing Leg Curl is stack + eachSide.")
        r.append("Exercise names carry no equipment (Bench Press, not Machine Bench Press). An exercise done with several kinds of equipment is told apart by WeightMode: stack for a station, perSide for dumbbell pairs, total for one weight. Old names (Dumbbell Bench Press) still work and pick that equipment.")
        r.append("TargetReps is a number or range (10-12). TargetWeightKg must be a load the gym has. TargetDurationS is seconds for timed sets (leave TargetReps blank). TargetRIR is 0-4.")
        r.append("RestS is the rest after that row: 0 between exercises within a superset round, the round's rest on its last row. A RestS above 0 on a working row mid-round is a rest between superset exercises.")
        r.append("SideRestS (optional) is a rest in seconds between the two sides of an eachSide exercise, e.g. 60; give it on the exercise's first row. The app times it after the first side.")
        r.append("TargetLevel and TargetCadenceRpm (optional) are a cardio machine's resistance level and cadence to aim for on a timed set; the cadence is a number or a range (85-95). He logs what he did. Timed sets can run up to 120 min (TargetDurationS 7200); they keep timing with the phone locked.")
        r.append("Plan an indoor cycle (exercise Cycling) in sections, one row per section, as a warm-up or the main exercise: 2 min at level 5 then 2 min at level 6 is two rows with TargetDurationS 120, TargetLevel 5 and 6, RestS 0. The app runs one section straight into the next and records level and cadence as he changes them.")
        r.append("A TargetWeightKg the gym doesn't have on that equipment is refused (save_plan and its dry run).")
        r.append("Cue and Progression go on the first row of each exercise; PlanNote is for anything else.")
        r.append("Gym (optional, the same on every row) is the gym's name, when he has more than one; the workout is linked to it.")
        return r
    }

    public static let example = """
        FormatVersion,PlanID,WorkoutName,WorkoutDate,EstMinutes,Block,BlockType,RoundNo,Order,Exercise,ExerciseID,WeightMode,SideMode,SetType,SetNo,TargetReps,TargetWeightKg,TargetDurationS,TargetRIR,RestS,Cue,Progression,PlanNote
        1,EX-1,Example,2026-12-12,40,1,single,1,1,Wall Slide Stretch,,bodyweight,bilateral,mobility,1,,,60,,0,Slow and controlled,,
        1,EX-1,Example,2026-12-12,40,2,single,1,1,Machine Bench Press,,stack,bilateral,ramp,1,6,85,,,60,Elbows at 45 degrees,Add a rep to set 1,
        1,EX-1,Example,2026-12-12,40,2,single,1,1,Machine Bench Press,,stack,bilateral,ramp,2,3,125,,,90,,,
        1,EX-1,Example,2026-12-12,40,2,single,1,1,Machine Bench Press,,stack,bilateral,working,1,10-12,155,,2,120,,,
        1,EX-1,Example,2026-12-12,40,2,single,1,1,Machine Bench Press,,stack,bilateral,working,2,10-12,155,,2,120,,,
        1,EX-1,Example,2026-12-12,40,3,single,1,1,Lat Pulldown,,stack,bilateral,ramp,1,6,65,,,60,,,
        1,EX-1,Example,2026-12-12,40,4,superset,1,1,Lat Pulldown,,stack,bilateral,working,1,10-12,100,,2,0,Chest up,,
        1,EX-1,Example,2026-12-12,40,4,superset,1,2,Standing Leg Curl,,stack,eachSide,working,1,10-12,35,,2,90,Hips still,,
        1,EX-1,Example,2026-12-12,40,4,superset,2,1,Lat Pulldown,,stack,bilateral,working,2,10-12,100,,2,0,,,
        1,EX-1,Example,2026-12-12,40,4,superset,2,2,Standing Leg Curl,,stack,eachSide,working,2,10-12,35,,2,90,,,
        """
}
