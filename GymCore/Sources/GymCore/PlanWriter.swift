import Foundation

/// Writes a plan back out as FormatVersion 1 CSV (plan columns only), e.g. for plan_<PlanID>.csv.
public enum PlanWriter {
    public static let columns = ["FormatVersion", "PlanID", "WorkoutName", "WorkoutDate", "EstMinutes", "Block", "BlockType",
                                 "RoundNo", "Order", "Exercise", "ExerciseID", "WeightMode", "SideMode", "SetType", "SetNo",
                                 "TargetReps", "TargetWeightKg", "TargetDurationS", "TargetRIR", "RestS", "Cue", "Progression",
                                 "PlanNote", "SideRestS"]

    public static func csv(_ plan: Plan) -> String {
        func num(_ d: Double?) -> String { d.map(PlanParser.format) ?? "" }
        let body = plan.rows.map { r -> [String] in
            ["\(plan.formatVersion)", plan.planID, plan.workoutName, plan.workoutDate ?? "", plan.estMinutes.map(String.init) ?? "",
             "\(r.block)", r.blockType.rawValue, "\(r.roundNo)", "\(r.order)", r.exercise, r.exerciseID ?? "",
             r.weightMode?.rawValue ?? "", r.sideMode?.rawValue ?? "", r.setType.rawValue, "\(r.setNo)",
             r.targetReps?.description ?? "", num(r.targetWeightKg), num(r.targetDurationS), r.targetRIR.map(String.init) ?? "",
             r.restS.map(String.init) ?? "", r.cue ?? "", r.progression ?? "", r.planNote ?? "",
             r.sideRestS.map(String.init) ?? ""]
        }
        return CSV.write([columns] + body)
    }
}
