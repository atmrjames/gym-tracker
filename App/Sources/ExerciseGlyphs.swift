import SwiftUI

/// Drawn icons for James's most-done exercises (James, 14 and 17 Dec: custom symbols, top 15 first), drawn like SF
/// Symbols' fitness figures: a filled head, thick soft-jointed limbs and lighter equipment. Coordinates are a rough
/// 100 x 100 sketch; the view fits each one to the same height, so they all sit level with a real symbol.
struct ExerciseGlyph {
    /// Torso, arms and legs.
    var body: [[CGPoint]]
    /// Benches, bars, cables and weights, in a lighter line.
    var gear: [[CGPoint]] = []
    /// Solid round pads and pulleys.
    var pads: [(CGPoint, CGFloat)] = []
    /// Dumbbells: plates heavier than the bars.
    var weights: [(CGPoint, Bool)] = []
    /// Shoulders to hips, the thickest line.
    var torso: [CGPoint]
    var head: CGPoint

    static let trunk: CGFloat = 14, plate: CGFloat = 7.5, limb: CGFloat = 10, line: CGFloat = 6, headRadius: CGFloat = 9.5

    /// A dumbbell's handle and its two plates, centred on a point.
    static func dumbbell(_ c: CGPoint, vertical: Bool) -> (handle: [CGPoint], plates: [[CGPoint]]) {
        let h: CGFloat = 8, p: CGFloat = 5.5
        if vertical {
            return ([pt(c.x, c.y - h), pt(c.x, c.y + h)], [[pt(c.x - p, c.y - h), pt(c.x + p, c.y - h)], [pt(c.x - p, c.y + h), pt(c.x + p, c.y + h)]])
        }
        return ([pt(c.x - h, c.y), pt(c.x + h, c.y)], [[pt(c.x - h, c.y - p), pt(c.x - h, c.y + p)], [pt(c.x + h, c.y - p), pt(c.x + h, c.y + p)]])
    }

    static func named(_ name: String) -> ExerciseGlyph? {
        let n = name.lowercased()
        return all[n] ?? same[n].flatMap { all[$0] }
    }

    /// Exercises drawn the same as another.
    static let same = ["isometric leg extension": "leg extension", "machine leg press": "leg press"]

    static let all: [String: ExerciseGlyph] = [
        "machine bench press": ExerciseGlyph(
            body: [[pt(32, 58), pt(62, 58), pt(76, 46), pt(82, 80)], [pt(40, 56), pt(40, 24)]],
            gear: [[pt(12, 72), pt(66, 72)], [pt(22, 72), pt(22, 88)], [pt(58, 72), pt(58, 88)], [pt(24, 18), pt(56, 18)]],
            torso: [pt(33, 57), pt(60, 57)], head: pt(16, 56)),
        "dumbbell bicep curl": ExerciseGlyph(
            body: [[pt(44, 30), pt(44, 58), pt(36, 92)], [pt(44, 58), pt(54, 92)], [pt(44, 32), pt(42, 52), pt(62, 42)]],
            weights: [(pt(70, 36), false)], torso: [pt(44, 32), pt(44, 56)], head: pt(44, 12)),
        "hammer curls": ExerciseGlyph(
            body: [[pt(44, 30), pt(44, 58), pt(36, 92)], [pt(44, 58), pt(54, 92)], [pt(44, 32), pt(42, 52), pt(62, 42)]],
            weights: [(pt(70, 36), true)], torso: [pt(44, 32), pt(44, 56)], head: pt(44, 12)),
        "lat pulldown": ExerciseGlyph(
            body: [[pt(50, 42), pt(50, 66), pt(68, 68), pt(68, 92)], [pt(50, 42), pt(30, 36), pt(24, 14)], [pt(50, 42), pt(70, 36), pt(76, 14)]],
            gear: [[pt(12, 8), pt(88, 8)], [pt(34, 78), pt(56, 78)], [pt(44, 78), pt(44, 92)]], torso: [pt(50, 45), pt(50, 64)], head: pt(50, 25)),
        "dumbbell lateral raise": ExerciseGlyph(
            body: [[pt(50, 31), pt(50, 58), pt(40, 92)], [pt(50, 58), pt(60, 92)], [pt(20, 34), pt(50, 33), pt(80, 34)]],
            weights: [(pt(10, 34), true), (pt(90, 34), true)], torso: [pt(50, 34), pt(50, 56)], head: pt(50, 12)),
        "cable tricep pushdown": ExerciseGlyph(
            body: [[pt(38, 30), pt(38, 58), pt(30, 92)], [pt(38, 58), pt(48, 92)], [pt(38, 32), pt(38, 50), pt(58, 60)]],
            gear: [[pt(64, 60), pt(74, 8), pt(88, 8)], [pt(88, 8), pt(88, 92)], [pt(57, 63), pt(70, 63)]], torso: [pt(38, 32), pt(38, 56)], head: pt(38, 12)),
        "dumbbell rear delt raise": ExerciseGlyph(
            body: [[pt(34, 44), pt(64, 56), pt(58, 92)], [pt(64, 56), pt(74, 92)], [pt(36, 45), pt(48, 24)]],
            weights: [(pt(52, 14), false)], torso: [pt(37, 45), pt(62, 55)], head: pt(17, 38)),
        "vertical knee raise": ExerciseGlyph(
            body: [[pt(52, 30), pt(52, 58), pt(28, 54), pt(28, 80)], [pt(52, 33), pt(56, 46), pt(40, 44)]],
            gear: [[pt(72, 18), pt(72, 92)], [pt(60, 92), pt(84, 92)], [pt(36, 50), pt(72, 50)]], torso: [pt(52, 32), pt(52, 55)], head: pt(52, 12)),
        "standing leg curl": ExerciseGlyph(
            body: [[pt(46, 30), pt(46, 58), pt(46, 92)], [pt(46, 58), pt(54, 76), pt(76, 72)], [pt(46, 33), pt(30, 46)]],
            gear: [[pt(22, 36), pt(22, 92)]], pads: [(pt(80, 60), 5.5)], torso: [pt(46, 32), pt(46, 56)], head: pt(46, 12)),
        "leg extension": ExerciseGlyph(
            body: [[pt(34, 32), pt(34, 60), pt(60, 60), pt(88, 48)], [pt(34, 35), pt(48, 48)]],
            gear: [[pt(18, 28), pt(20, 73), pt(58, 73)], [pt(38, 73), pt(38, 92)], [pt(26, 92), pt(52, 92)]],
            pads: [(pt(84, 62), 5.5)], torso: [pt(34, 35), pt(34, 57)], head: pt(36, 14)),
        "dumbbell romanian deadlift": ExerciseGlyph(
            body: [[pt(34, 40), pt(64, 48), pt(58, 92)], [pt(37, 41), pt(37, 64)]],
            weights: [(pt(37, 76), false)], torso: [pt(37, 41), pt(60, 47)], head: pt(19, 31)),
        "dead bug": ExerciseGlyph(
            body: [[pt(34, 72), pt(60, 72), pt(66, 46), pt(86, 46)], [pt(38, 70), pt(34, 40)], [pt(60, 72), pt(92, 64)]],
            gear: [[pt(8, 88), pt(92, 88)]], torso: [pt(36, 70), pt(58, 70)], head: pt(17, 70)),
        "cable row": ExerciseGlyph(
            body: [[pt(34, 34), pt(34, 66), pt(58, 58), pt(76, 76)], [pt(34, 38), pt(28, 52), pt(50, 48)]],
            gear: [[pt(56, 47), pt(88, 47)], [pt(88, 26), pt(88, 92)], [pt(20, 79), pt(52, 79)], [pt(36, 79), pt(36, 92)]], torso: [pt(34, 37), pt(34, 62)], head: pt(36, 16)),
        "pallof press": ExerciseGlyph(
            body: [[pt(58, 30), pt(58, 58), pt(50, 92)], [pt(58, 58), pt(68, 92)], [pt(58, 35), pt(88, 35)]],
            gear: [[pt(12, 10), pt(12, 92)], [pt(12, 35), pt(46, 35)]], torso: [pt(58, 32), pt(58, 56)], head: pt(58, 12)),
        "machine fly": ExerciseGlyph(
            body: [[pt(50, 34), pt(50, 62)], [pt(38, 92), pt(38, 66), pt(62, 66), pt(62, 92)],
                   [pt(50, 38), pt(24, 42), pt(24, 22)], [pt(50, 38), pt(76, 42), pt(76, 22)]],
            gear: [[pt(12, 10), pt(12, 42)], [pt(88, 10), pt(88, 42)]], torso: [pt(50, 37), pt(50, 60)], head: pt(50, 15)),
        // Second batch (James, 18 Dec): the next 15 most-done.
        "standing dumbbell calf raise": ExerciseGlyph(
            body: [[pt(48, 58), pt(48, 82), pt(56, 90)], [pt(48, 34), pt(56, 58)]],
            gear: [[pt(48, 95), pt(74, 95)]], weights: [(pt(58, 68), true)], torso: [pt(48, 34), pt(48, 56)], head: pt(48, 14)),
        "single leg standing calf raise": ExerciseGlyph(
            body: [[pt(46, 58), pt(46, 82), pt(54, 90)], [pt(46, 58), pt(54, 74), pt(36, 80)], [pt(46, 34), pt(66, 42), pt(80, 36)]],
            gear: [[pt(88, 10), pt(88, 95)], [pt(46, 95), pt(72, 95)]], torso: [pt(46, 34), pt(46, 56)], head: pt(46, 14)),
        "leg press": ExerciseGlyph(
            body: [[pt(44, 70), pt(62, 46), pt(78, 58)], [pt(32, 54), pt(48, 62)]],
            gear: [[pt(14, 40), pt(32, 82), pt(56, 82)], [pt(44, 82), pt(44, 94)], [pt(78, 40), pt(92, 70)]],
            torso: [pt(28, 50), pt(42, 70)], head: pt(20, 34)),
        "cable rope tricep extension": ExerciseGlyph(
            body: [[pt(44, 60), pt(30, 92)], [pt(44, 60), pt(60, 76), pt(60, 92)], [pt(56, 38), pt(50, 16), pt(78, 12)]],
            gear: [[pt(10, 8), pt(10, 92)], [pt(10, 18), pt(50, 16)], [pt(78, 12), pt(86, 6)], [pt(78, 12), pt(88, 16)]],
            torso: [pt(56, 38), pt(44, 58)], head: pt(69, 33)),
        "crunches": ExerciseGlyph(
            body: [[pt(54, 80), pt(70, 56), pt(86, 82)], [pt(32, 72), pt(30, 56), pt(18, 50)]],
            gear: [[pt(8, 90), pt(92, 90)]], torso: [pt(32, 72), pt(52, 80)], head: pt(22, 60)),
        "dumbbell bulgarian split squat": ExerciseGlyph(
            body: [[pt(46, 58), pt(28, 68), pt(28, 92)], [pt(46, 58), pt(58, 82), pt(78, 72)], [pt(46, 34), pt(40, 58)]],
            gear: [[pt(70, 74), pt(94, 74)], [pt(84, 74), pt(84, 94)]], weights: [(pt(38, 68), true)],
            torso: [pt(46, 34), pt(46, 56)], head: pt(46, 14)),
        "dumbbell fly": ExerciseGlyph(
            body: [[pt(58, 62), pt(74, 62), pt(80, 88)], [pt(38, 60), pt(26, 38)], [pt(38, 60), pt(54, 38)]],
            gear: [[pt(10, 74), pt(68, 74)], [pt(20, 74), pt(20, 90)], [pt(58, 74), pt(58, 90)]],
            weights: [(pt(22, 30), false), (pt(58, 30), false)], torso: [pt(31, 61), pt(58, 61)], head: pt(15, 59)),
        "shotgun row": ExerciseGlyph(
            body: [[pt(44, 58), pt(32, 92)], [pt(44, 58), pt(58, 76), pt(60, 92)], [pt(44, 35), pt(28, 46), pt(44, 44)]],
            gear: [[pt(88, 10), pt(88, 92)], [pt(48, 44), pt(88, 30)]], torso: [pt(44, 35), pt(44, 56)], head: pt(46, 15)),
        "machine shoulder press": ExerciseGlyph(
            body: [[pt(40, 62), pt(64, 62), pt(64, 92)], [pt(40, 37), pt(60, 30), pt(58, 8)]],
            gear: [[pt(24, 18), pt(26, 72)], [pt(24, 72), pt(54, 72)], [pt(40, 72), pt(40, 94)], [pt(50, 5), pt(68, 5)]],
            torso: [pt(38, 37), pt(38, 60)], head: pt(37, 17)),
        "standing dumbbell shoulder press": ExerciseGlyph(
            body: [[pt(50, 58), pt(40, 92)], [pt(50, 58), pt(60, 92)], [pt(50, 35), pt(28, 34), pt(26, 12)], [pt(50, 35), pt(72, 34), pt(74, 12)]],
            weights: [(pt(26, 6), false), (pt(74, 6), false)], torso: [pt(50, 36), pt(50, 56)], head: pt(50, 18)),
        "dumbbell skullcrusher": ExerciseGlyph(
            body: [[pt(32, 58), pt(62, 58), pt(76, 46), pt(82, 80)], [pt(40, 56), pt(40, 28), pt(22, 34)]],
            gear: [[pt(12, 72), pt(66, 72)], [pt(22, 72), pt(22, 88)], [pt(58, 72), pt(58, 88)]],
            weights: [(pt(16, 36), true)], torso: [pt(33, 57), pt(60, 57)], head: pt(16, 56)),
        "dip": ExerciseGlyph(
            body: [[pt(48, 52), pt(52, 74), pt(38, 84)], [pt(48, 30), pt(42, 50)]],
            gear: [[pt(14, 52), pt(82, 52)], [pt(20, 52), pt(20, 94)], [pt(76, 52), pt(76, 94)]],
            torso: [pt(48, 30), pt(48, 50)], head: pt(49, 11)),
        "single leg romanian deadlift": ExerciseGlyph(
            body: [[pt(60, 48), pt(58, 92)], [pt(60, 48), pt(92, 40)], [pt(37, 41), pt(37, 64)]],
            weights: [(pt(37, 76), false)], torso: [pt(37, 41), pt(60, 47)], head: pt(19, 31)),
        "concentration curl": ExerciseGlyph(
            body: [[pt(46, 62), pt(70, 62), pt(70, 92)], [pt(40, 38), pt(62, 58), pt(68, 38)]],
            gear: [[pt(26, 70), pt(56, 70)], [pt(40, 70), pt(40, 94)]], weights: [(pt(72, 30), false)],
            torso: [pt(38, 38), pt(46, 60)], head: pt(36, 18)),
        "dumbbell kickbacks": ExerciseGlyph(
            body: [[pt(62, 50), pt(60, 92)], [pt(62, 50), pt(72, 92)], [pt(36, 44), pt(30, 66)], [pt(40, 46), pt(52, 60), pt(74, 56)]],
            gear: [[pt(16, 68), pt(44, 68)], [pt(22, 68), pt(22, 92)]], weights: [(pt(82, 56), true)],
            torso: [pt(36, 43), pt(60, 49)], head: pt(19, 36)),
    ]

    /// Everything drawn, line widths included.
    var bounds: CGRect {
        var r = CGRect(x: head.x, y: head.y, width: 0, height: 0).insetBy(dx: -Self.headRadius, dy: -Self.headRadius)
        func add(_ p: CGPoint, _ d: CGFloat) { r = r.union(CGRect(x: p.x - d, y: p.y - d, width: 2 * d, height: 2 * d)) }
        for p in body.joined() { add(p, Self.limb / 2) }
        for p in gear.joined() { add(p, Self.line / 2) }
        for p in torso { add(p, Self.trunk / 2) }
        for (c, v) in weights { for p in Self.dumbbell(c, vertical: v).plates.joined() { add(p, Self.plate / 2) } }
        for (p, d) in pads { add(p, d) }
        return r
    }
}

@inline(__always) private func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

/// Draws a glyph at any size, coloured by the foreground style.
struct ExerciseGlyphView: View {
    let glyph: ExerciseGlyph

    var body: some View {
        Canvas { ctx, size in
            let b = glyph.bounds
            let s = min(size.width / b.width, size.height / b.height)
            ctx.translateBy(x: size.width / 2 - b.midX * s, y: size.height / 2 - b.midY * s)
            ctx.scaleBy(x: s, y: s)
            // One weight whatever the drawing's own proportions, so a wide figure isn't thinner than a tall one.
            let weight = min(size.width, size.height) / 100 / s
            func stroke(_ lines: [[CGPoint]], _ width: CGFloat, bend: CGFloat) {
                var path = Path()
                for line in lines {
                    guard let first = line.first else { continue }
                    path.move(to: first)
                    // Elbows and knees bend rather than snap.
                    for (a, b) in zip(line.dropFirst(), line.dropFirst(2)) { path.addArc(tangent1End: a, tangent2End: b, radius: bend) }
                    path.addLine(to: line.last!)
                }
                ctx.stroke(path, with: .foreground, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
            func dot(_ c: CGPoint, _ r: CGFloat) { ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .foreground) }
            stroke(glyph.gear, ExerciseGlyph.line * weight, bend: 3)
            stroke(glyph.body, ExerciseGlyph.limb * weight, bend: 6)
            stroke([glyph.torso], ExerciseGlyph.trunk * weight, bend: 6)
            for (c, v) in glyph.weights {
                let d = ExerciseGlyph.dumbbell(c, vertical: v)
                stroke([d.handle], ExerciseGlyph.line * weight, bend: 0)
                stroke(d.plates, ExerciseGlyph.plate * weight, bend: 0)
            }
            for (c, r) in glyph.pads { dot(c, r * weight) }
            dot(glyph.head, ExerciseGlyph.headRadius * weight)
        }
    }
}
