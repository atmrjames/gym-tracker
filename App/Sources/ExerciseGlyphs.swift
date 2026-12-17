import SwiftUI

/// Drawn icons for James's most-done exercises (James, 14 and 17 Dec: custom symbols, top 15 first), in the
/// line style of SF Symbols' fitness figures: a filled head and round-capped strokes in a 100 x 100 box.
struct ExerciseGlyph {
    /// Lines through points (body, limbs, equipment).
    var lines: [[CGPoint]]
    /// Hollow rings (pads, pulleys).
    var rings: [(CGPoint, CGFloat)] = []
    /// The head.
    var head: CGPoint
    var headRadius: CGFloat = 8

    /// A dumbbell centred on a point: a short handle with a plate at each end.
    static func dumbbell(_ c: CGPoint, vertical: Bool = false) -> [[CGPoint]] {
        let h: CGFloat = 7, p: CGFloat = 5
        if vertical {
            return [[pt(c.x, c.y - h), pt(c.x, c.y + h)], [pt(c.x - p, c.y - h), pt(c.x + p, c.y - h)], [pt(c.x - p, c.y + h), pt(c.x + p, c.y + h)]]
        }
        return [[pt(c.x - h, c.y), pt(c.x + h, c.y)], [pt(c.x - h, c.y - p), pt(c.x - h, c.y + p)], [pt(c.x + h, c.y - p), pt(c.x + h, c.y + p)]]
    }

    static func named(_ name: String) -> ExerciseGlyph? { all[name.lowercased()] }

    static let all: [String: ExerciseGlyph] = [
        "machine bench press": ExerciseGlyph(lines: [
            [pt(14, 74), pt(86, 74)], [pt(24, 74), pt(24, 90)], [pt(76, 74), pt(76, 90)],      // bench
            [pt(30, 66), pt(62, 66)], [pt(62, 66), pt(72, 50), pt(78, 74)],                     // body, legs
            [pt(38, 66), pt(38, 30)], [pt(24, 30), pt(52, 30)],                                 // arm, handles
        ], head: pt(20, 62)),
        "dumbbell bicep curl": ExerciseGlyph(lines: [
            [pt(50, 26), pt(50, 58)], [pt(50, 58), pt(40, 90)], [pt(50, 58), pt(60, 90)],
            [pt(50, 32), pt(44, 50), pt(58, 40)], [pt(50, 32), pt(60, 54)],
        ] + dumbbell(pt(60, 38)), head: pt(50, 14)),
        "hammer curls": ExerciseGlyph(lines: [
            [pt(50, 26), pt(50, 58)], [pt(50, 58), pt(40, 90)], [pt(50, 58), pt(60, 90)],
            [pt(50, 32), pt(44, 50), pt(58, 40)], [pt(50, 32), pt(60, 54)],
        ] + dumbbell(pt(60, 38), vertical: true), head: pt(50, 14)),
        "lat pulldown": ExerciseGlyph(lines: [
            [pt(16, 12), pt(84, 12)], [pt(50, 12), pt(50, 2)],                                  // bar, cable
            [pt(50, 34), pt(34, 30), pt(26, 13)], [pt(50, 34), pt(66, 30), pt(74, 13)],         // arms
            [pt(50, 34), pt(50, 64)], [pt(34, 64), pt(66, 64)], [pt(50, 64), pt(74, 64), pt(74, 90)],
        ], head: pt(50, 24), headRadius: 7),
        "dumbbell lateral raise": ExerciseGlyph(lines: [
            [pt(50, 26), pt(50, 58)], [pt(50, 58), pt(40, 90)], [pt(50, 58), pt(60, 90)],
            [pt(50, 32), pt(18, 34)], [pt(50, 32), pt(82, 34)],
        ] + dumbbell(pt(14, 34), vertical: true) + dumbbell(pt(86, 34), vertical: true), head: pt(50, 14)),
        "cable tricep pushdown": ExerciseGlyph(lines: [
            [pt(44, 26), pt(44, 58)], [pt(44, 58), pt(36, 90)], [pt(44, 58), pt(52, 90)],
            [pt(44, 32), pt(48, 48), pt(62, 58)], [pt(62, 58), pt(82, 10)],
        ], rings: [(pt(84, 8), 4)], head: pt(42, 14)),
        "dumbbell rear delt raise": ExerciseGlyph(lines: [
            [pt(32, 40), pt(64, 54)], [pt(64, 54), pt(58, 90)], [pt(64, 54), pt(74, 90)],     // hinged body, legs
            [pt(36, 42), pt(30, 22)], [pt(36, 42), pt(46, 26)],                                 // arms raised
        ] + dumbbell(pt(28, 18), vertical: true) + dumbbell(pt(48, 22), vertical: true), head: pt(22, 38), headRadius: 7),
        "vertical knee raise": ExerciseGlyph(lines: [
            [pt(74, 8), pt(74, 72)], [pt(50, 36), pt(76, 36)], [pt(74, 72), pt(74, 92)],       // chair
            [pt(60, 26), pt(60, 56)], [pt(60, 56), pt(38, 48), pt(38, 70)], [pt(60, 30), pt(56, 36)],
        ], head: pt(60, 15)),
        "standing leg curl": ExerciseGlyph(lines: [
            [pt(48, 22), pt(48, 56)], [pt(48, 56), pt(48, 90)], [pt(48, 56), pt(54, 74), pt(72, 64)],
            [pt(48, 30), pt(30, 40)], [pt(26, 30), pt(26, 90)],
        ], rings: [(pt(74, 62), 5)], head: pt(48, 11)),
        "leg extension": ExerciseGlyph(lines: [
            [pt(30, 28), pt(34, 66)], [pt(34, 66), pt(62, 66)], [pt(48, 66), pt(48, 90)],      // seat
            [pt(40, 30), pt(42, 62)], [pt(42, 62), pt(64, 62), pt(88, 50)], [pt(42, 36), pt(54, 52)],
        ], rings: [(pt(88, 54), 4)], head: pt(40, 19), headRadius: 7),
        "dumbbell romanian deadlift": ExerciseGlyph(lines: [
            [pt(30, 40), pt(60, 50)], [pt(60, 50), pt(58, 90)], [pt(60, 50), pt(66, 90)],
            [pt(34, 42), pt(36, 70)],
        ] + dumbbell(pt(36, 72)), head: pt(22, 36), headRadius: 7),
        "dead bug": ExerciseGlyph(lines: [
            [pt(8, 90), pt(92, 90)],                                                            // floor
            [pt(30, 80), pt(60, 80)], [pt(34, 80), pt(34, 50)], [pt(34, 80), pt(14, 66)],
            [pt(60, 80), pt(68, 58), pt(84, 58)], [pt(60, 80), pt(90, 72)],
        ], head: pt(21, 78), headRadius: 7),
        "cable row": ExerciseGlyph(lines: [
            [pt(38, 28), pt(38, 64)], [pt(28, 64), pt(52, 64)], [pt(38, 64), pt(66, 60), pt(80, 76)],
            [pt(38, 36), pt(28, 46), pt(52, 46)], [pt(52, 46), pt(92, 50)], [pt(84, 66), pt(84, 90)],
        ], head: pt(38, 18)),
        "pallof press": ExerciseGlyph(lines: [
            [pt(10, 10), pt(10, 90)], [pt(10, 34), pt(46, 34)],                                 // post, cable
            [pt(48, 24), pt(48, 58)], [pt(48, 58), pt(40, 90)], [pt(48, 58), pt(56, 90)], [pt(48, 34), pt(82, 34)],
        ], head: pt(48, 13)),
        "machine fly": ExerciseGlyph(lines: [
            [pt(50, 30), pt(50, 64)], [pt(36, 64), pt(64, 64)], [pt(42, 64), pt(42, 90)], [pt(58, 64), pt(58, 90)],
            [pt(50, 36), pt(26, 40), pt(32, 20)], [pt(50, 36), pt(74, 40), pt(68, 20)],
            [pt(32, 14), pt(32, 26)], [pt(68, 14), pt(68, 26)],
        ], head: pt(50, 20), headRadius: 7),
    ]
}

@inline(__always) private func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

/// Draws a glyph at any size, coloured by the foreground style.
struct ExerciseGlyphView: View {
    let glyph: ExerciseGlyph

    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height) / 100
            let dx = (size.width - 100 * s) / 2, dy = (size.height - 100 * s) / 2
            func p(_ q: CGPoint) -> CGPoint { CGPoint(x: dx + q.x * s, y: dy + q.y * s) }
            var path = Path()
            for line in glyph.lines {
                guard let first = line.first else { continue }
                path.move(to: p(first))
                for q in line.dropFirst() { path.addLine(to: p(q)) }
            }
            for (c, r) in glyph.rings { path.addEllipse(in: CGRect(x: p(c).x - r * s, y: p(c).y - r * s, width: 2 * r * s, height: 2 * r * s)) }
            ctx.stroke(path, with: .foreground, style: StrokeStyle(lineWidth: 7 * s, lineCap: .round, lineJoin: .round))
            let h = p(glyph.head), r = glyph.headRadius * s
            ctx.fill(Path(ellipseIn: CGRect(x: h.x - r, y: h.y - r, width: 2 * r, height: 2 * r)), with: .foreground)
        }
    }
}
