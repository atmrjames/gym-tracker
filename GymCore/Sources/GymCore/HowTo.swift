import Foundation

/// Short how-to-do-it instructions for the usual gym movements, found by what the exercise's name says (James,
/// 18 Dec: show instructions from an exercise's menu). Nil where the name isn't one it knows.
public enum HowTo {
    /// First match wins, so the particular comes before the general.
    static let moves: [(words: [String], text: String)] = [
        (["pallof"], "Stand side-on to the cable, handle at the chest. Press straight out, hold a second without letting it turn you, and bring it back."),
        (["dead bug"], "On your back, arms up, knees over hips. Keep the lower back flat as you lower the opposite arm and leg, then swap."),
        (["bird dog"], "On all fours, reach the opposite arm and leg long without twisting the hips. Pause, then swap."),
        (["lateral raise", "side laterals"], "Slight bend in the elbows. Raise out to the sides to shoulder height, leading with the elbows, and lower slowly."),
        (["front raise"], "Raise to shoulder height in front with nearly straight arms, without swinging, and lower slowly."),
        (["rear delt", "reverse fly", "back fly"], "Chest supported or hinged forward. Open the arms wide, leading with the elbows, squeeze, and lower slowly."),
        (["face pull"], "Cable at face height. Pull the rope towards the eyes, elbows high and wide, then return slowly."),
        (["shrug"], "Arms long. Lift the shoulders straight up towards the ears, pause, and lower all the way."),
        (["glute bridge", "hip bridge", "hip thrust", "frog pump"], "Feet flat, chin tucked. Drive through the heels until the hips are level with the knees, squeeze the glutes, and lower under control."),
        (["romanian deadlift", "stiff legged", "good morning", "pull through"], "Soft knees, back flat. Push the hips back until you feel the hamstrings stretch, then drive the hips forward to stand."),
        (["leg curl"], "Line the knee up with the machine's pivot. Curl the heel towards the glutes without lifting the hips, and lower slowly."),
        (["leg extension"], "Line the knee up with the machine's pivot. Straighten the legs, squeeze the quads, and lower slowly. For a hold, stop part way and stay still."),
        (["leg press"], "Feet about shoulder width, lower back against the pad. Lower until the knees are near 90°, then press without locking them."),
        (["split squat", "lunge", "step up"], "Torso tall, most of the weight on the front foot. Lower under control, front knee over the toes, and drive up through the heel."),
        (["squat"], "Feet about shoulder width, chest up. Sit down between the hips, knees following the toes, and stand by driving through the whole foot."),
        (["calf raise"], "Balls of the feet on the edge. Rise as high as you can, pause, and lower until the calves stretch."),
        (["hip abduction", "side leg raise", "leg side hold", "clam", "band side step"], "Keep the hips still and square. Move the leg out to the side from the hip, pause, and return slowly."),
        (["hip adduction"], "Stand tall and keep the hips still. Draw the leg across the body, pause, and return slowly."),
        (["kickback"], "Keep the upper part still: for triceps, straighten the elbow behind you; for glutes, press the leg back from the hip without arching. Pause and return."),
        (["hip extension"], "Brace, and take the leg back from the hip without arching the lower back. Squeeze the glute and return slowly."),
        (["skullcrusher", "tricep extension", "triceps extension", "tate press", "tricep side extension"], "Keep the upper arms still. Bend at the elbows to lower, then straighten them fully."),
        (["pushdown"], "Elbows by your sides. Straighten the arms down fully, pause, and let the bar up only as far as the elbows stay put."),
        (["pulldown"], "Chest up, lean back slightly. Pull the elbows down towards the ribs, pause, and let the arms go long again. Straight-arm: keep the elbows nearly straight throughout."),
        (["pull up", "chin up"], "Start from a full hang. Pull the chest towards the bar, elbows down, and lower all the way."),
        (["pullover", "pull over"], "On your back, elbows slightly bent. Lower the weight behind the head until the lats stretch, then bring it back over the chest."),
        (["wrist curl"], "Forearms supported, only the wrists move. Curl up, pause, and lower slowly."),
        (["bicep curl", "biceps curl", "hammer", "curl"], "Elbows by your sides and still. Curl without swinging, squeeze at the top, and lower all the way slowly."),
        (["rowing machine", "rower"], "Push with the legs, then swing the body, then pull the arms. Return in the opposite order."),
        (["row"], "Chest up, back flat. Pull the elbow back past the ribs, squeeze the shoulder blades, and let the arms go long again."),
        (["shoulder press", "arnold", "overhead press", "military press"], "Brace, ribs down. Press overhead until the arms are nearly straight, then lower to about ear height. Arnold: turn the palms from facing you to facing forward."),
        (["machine fly", "dumbbell fly", "cable fly", "pec deck", "chest fly"], "Slight bend in the elbows. Open the arms until the chest stretches, then bring them together as if hugging a barrel."),
        (["bench press", "chest press", "squeeze press", "floor press", "larson press", "cable press"], "Shoulder blades back and down, feet planted. Lower to mid-chest with the elbows about 45° from the body, then press up."),
        (["push up"], "Hands under the shoulders, body in one line. Lower the chest to the floor and press back up without the hips sagging."),
        (["dip"], "Shoulders down. Lower until the upper arms are about level with the floor, then press up. Lean forward for chest, stay upright for triceps."),
        (["knee raise", "leg raise", "leg pull-in", "reverse crunch", "scissor", "flutter"], "Brace and keep the lower back from arching. Move the legs with the abs, without swinging, and lower slowly."),
        (["russian twist", "core twist", "seated twist"], "Sit tall or stand braced. Turn from the ribs, not the arms, and control the way back."),
        (["side bridge", "side plank"], "On one forearm, body in a straight line. Lift the hips and hold without letting them drop."),
        (["plank"], "Forearms or hands under the shoulders, body in one line. Squeeze the glutes and brace, breathing steadily."),
        (["crunch", "sit up", "sit-up", "toe touch"], "Curl the ribs towards the hips without pulling on the neck, pause, and lower slowly."),
        (["side bend"], "Stand tall, weight in one hand. Lean to that side, then pull back up with the opposite side of the waist."),
        (["superman", "back extension"], "Lift the chest and legs with the back and glutes, neck long. Pause, and lower under control."),
        (["prone y", "prone t", "prone w", "prone i"], "Face down, arms in the shape of the letter. Squeeze the shoulder blades, lift the arms a little, pause and lower."),
        (["bear crawl"], "On hands and toes with the knees just off the floor. Step the opposite hand and foot together, hips low and level."),
        (["burpee"], "Squat, hands down, step or jump back to a plank, come back in and jump up tall."),
        (["mountain climber", "high knee"], "Stay braced and drive the knees up one after the other at a steady, quick pace."),
        (["farmer"], "Heavy weight in each hand. Stand tall, shoulders down, and walk with short steady steps."),
        (["wall slide"], "Back and arms against the wall. Slide the arms up and down slowly, keeping the ribs down and the arms touching."),
        (["cat cow", "cat-cow"], "On all fours, round then arch the back with the breath."),
        (["elliptical"], "Stand tall and keep an even push through both feet and handles."),
        (["cycling", "bike"], "Seat at hip height, so the knee is just short of straight at the bottom. Keep an easy, steady cadence for a warm-up."),
    ]

    public static func text(for name: String) -> String? {
        if let s = Stretches.named(name) { return s.cue + (s.eachSide ? " Each side." : "") }
        let n = " " + name.lowercased() + " "
        // "row" mustn't match "narrow" or "throw": words start where a word starts.
        return moves.first { $0.words.contains { n.contains(" " + $0) } }?.text
    }
}
