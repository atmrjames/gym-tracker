import Foundation
import SwiftUI
import WidgetKit

/// What the widgets and the Watch complication show. The iPhone app writes it to the shared app group whenever the
/// cycle or the workout in progress changes, and sends it to the Watch, which keeps its own copy the same way.
struct WidgetSnapshot: Codable, Equatable {
    /// The start of the day it's for (24 Dec); nil from an older app version.
    var day: Date? = nil
    /// Active days among the three before today, 0 to 3.
    var active = 0
    /// The three days before today, then today: active or not (nil from an older app version).
    var days: [Bool]? = nil
    var restDue = false
    var streak = 0
    var summary = "No workouts yet"
    /// The next planned workout, if any.
    var nextName: String?
    /// The workout in progress, if any.
    var liveName: String?
    var liveStarted: Date?
    /// The workout time so far while it's paused.
    var livePaused: Double? = nil
    /// The three days before today, then today: the SF Symbol of each day's main activity, nil for a rest day.
    var daySymbols: [String?]? = nil
    /// Each of those days' activity colour as RGB, nil for a rest day, for light tinted tiles (James, 12 Dec).
    var dayColours: [[Double]?]? = nil
    /// Today's symbol and colour are a plan from the calendar, not something done yet.
    var todayPlanned: Bool? = nil
    /// The latest workout or Health activity, shown on the day of it and the day after (James, 12 Dec).
    var last: LastWorkout? = nil
    /// The four days after today as planned on the calendar (James, 14 Dec).
    var nextDays: [NextDay]? = nil
    /// The three after those, not shown: they move up as days pass without the app opening.
    var laterDays: [NextDay]? = nil
    /// "Gym today", "Rest day", "Done today": the inline Lock Screen widget beside the date.
    var todayLabel: String? = nil
    /// Today is a rest day or already done: the widget's Start button hides (James, 14 Dec).
    var hideStart: Bool? = nil

    /// The next workout at a glance, as Home's card shows it (James, 18 Dec): the medium widget's right side.
    var plan: NextWorkout? = nil

    struct NextWorkout: Codable, Equatable {
        var name: String
        /// "Today", "Tomorrow", "Saturday 20 Dec"
        var day: String
        var fromClaude: Bool
        var minutes: Int?
        var exercises: Int
        var sets: Int
        /// The working exercises in order.
        var names: [String]
        /// The start of its day; nil when the plan has no date.
        var date: Date? = nil

        /// "40 min · 6 exercises · 13 sets": the app's order.
        var line: String {
            [minutes.map { "\($0) min" }, "\(exercises) exercise\(exercises == 1 ? "" : "s")", "\(sets) set\(sets == 1 ? "" : "s")"]
                .compactMap { $0 }.joined(separator: " · ")
        }
    }

    struct NextDay: Codable, Equatable {
        var symbol: String?
        var rgb: [Double]?
        var date: Date
        /// "Gym", "Run Z2"
        var label: String? = nil
        /// Rest, or a day off for a reason.
        var rest: Bool? = nil
    }

    struct LastWorkout: Codable, Equatable {
        var symbol: String
        var title: String
        var date: Date
        /// "52 min · 410 kcal" (older snapshots also had the sets)
        var line: String
        /// "Chest Press, Cable Row, Leg Press +2"
        var detail: String?
        var effort: Int?
        var pr = false
        /// As the recents row shows them (James, 12 Dec): minutes, active kcal, average heart rate and its zone.
        var minutes: Int? = nil
        var km: Double? = nil
        var calories: Int? = nil
        var avgHR: Int? = nil
        var zone: Int? = nil
    }

    /// The latest workout when it was today or yesterday.
    var recentLast: LastWorkout? {
        guard let last else { return nil }
        let cal = Calendar.current
        return last.date >= cal.date(byAdding: .day, value: -1, to: today)! ? last : nil
    }

    static let kind = "GymCycleWidget"
    private static let key = "widget.snapshot"
    private static var defaults: UserDefaults? { UserDefaults(suiteName: "group.com.atmrjames.gymtracker") }

    static func load() -> WidgetSnapshot {
        guard let data = defaults?.data(forKey: key), let s = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else {
            return WidgetSnapshot()
        }
        return s.moved(to: .now)
    }

    /// Saves and redraws the widgets, only when something changed.
    func save() {
        guard self != Self.load(), let data = try? JSONEncoder().encode(self) else { return }
        Self.defaults?.set(data, forKey: Self.key)
        WidgetCenter.shared.reloadTimelines(ofKind: Self.kind)
    }
}


/// The last four days of the rolling 3-on/1-off check: three past days, then today, which is the rest day after
/// three on, else an active day still to do (dashed) or done (ticked).
struct CycleDots: View {
    let days: [Bool]
    let restDue: Bool
    var spacing: CGFloat = 2

    init(_ s: WidgetSnapshot, spacing: CGFloat = 2) {
        days = s.days ?? Array(repeating: false, count: 3 - s.active) + Array(repeating: true, count: s.active) + [false]
        restDue = s.restDue
        self.spacing = spacing
    }

    init(days: [Bool], restDue: Bool, spacing: CGFloat = 6) { self.days = days; self.restDue = restDue; self.spacing = spacing }

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(Array(days.prefix(3).enumerated()), id: \.offset) { _, on in
                Image(systemName: on ? "circle.fill" : "circle").opacity(on ? 1 : 0.5)
            }
            if restDue {
                Image(systemName: "moon.zzz.fill")
            } else {
                Image(systemName: days.last == true ? "checkmark.circle.fill" : "circle.dashed")
            }
        }
    }
}


/// The app's colours: the icon's navy-to-teal gradient, and the teal accent.
/// The effort and heart-zone colours, shared by the app and the widgets so they match.
enum GymColours {
    /// Apple Fitness's effort scale: 1-3 Easy (green), 4-6 Moderate (indigo), 7-8 Hard (orange), 9-10 All out (red).
    static func effort(_ n: Int) -> Color {
        switch n {
        case ...3: Color(red: 0.30, green: 0.78, blue: 0.47)
        case 4...6: Color(red: 0.35, green: 0.38, blue: 0.95)
        case 7...8: Color(red: 0.97, green: 0.58, blue: 0.20)
        default: Color(red: 0.95, green: 0.25, blue: 0.40)
        }
    }

    /// Heart-rate zones 1-5, as Apple Fitness colours them.
    static func zone(_ z: Int) -> Color {
        switch z {
        case 1: Color(red: 0.35, green: 0.60, blue: 0.98)   // blue
        case 2: Color(red: 0.42, green: 0.90, blue: 0.86)   // cyan
        case 3: Color(red: 0.80, green: 0.97, blue: 0.30)   // lime
        case 4: Color(red: 0.97, green: 0.58, blue: 0.20)   // orange
        default: Color(red: 0.95, green: 0.25, blue: 0.47)  // pink
        }
    }

    /// Dark text on the light cyan and lime of zones 2 and 3, white on the rest.
    static func zoneText(_ z: Int) -> Color { z == 2 || z == 3 ? Color.black.opacity(0.75) : .white }
}

enum GymBrand {
    static let teal = Color(red: 0.0, green: 0.51, blue: 0.545)
    static let navy = Color(red: 0.11, green: 0.13, blue: 0.32)
    static let iconTeal = Color(red: 0.0, green: 0.57, blue: 0.56)
    /// As the app icon: navy at the top left to teal at the bottom right.
    static var background: LinearGradient {
        LinearGradient(colors: [navy, iconTeal], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// The barbell from the app icon, as a shape, so the logo in the app, widgets and Watch matches the icon
/// (James, 12 Dec: SF Symbols' dumbbell is a different drawing). Drawn from the icon's 1024-point artwork; fills
/// its frame at the icon's proportions (about 1.85 wide to 1 tall), centred.
struct BarbellMark: Shape {
    func path(in rect: CGRect) -> Path {
        // The artwork spans x 160-864, y 322-702 in the 1024 icon.
        let w = 704.0, h = 380.0
        let k = min(rect.width / w, rect.height / h)
        let ox = rect.midX - w * k / 2, oy = rect.midY - h * k / 2
        func r(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ radius: Double) -> CGRect {
            CGRect(x: ox + (x - 160) * k, y: oy + (y - 322) * k, width: width * k, height: height * k)
        }
        var p = Path()
        p.addRect(r(190, 486, 644, 52, 0))                                         // bar
        for (x, y, width, height, radius) in [(160.0, 476.0, 30.0, 72.0, 15.0),     // collars
                                              (834, 476, 30, 72, 15),
                                              (202, 382, 54, 260, 27),              // small plates
                                              (768, 382, 54, 260, 27),
                                              (274, 322, 68, 380, 30),              // big plates
                                              (682, 322, 68, 380, 30)] {
            p.addRoundedRect(in: r(x, y, width, height, radius), cornerSize: CGSize(width: radius * k, height: radius * k))
        }
        return p
    }
}

/// The barbell logo sized like a symbol: `height` is the plates' height; the width follows.
struct BarbellLogo: View {
    var height: CGFloat = 14
    var body: some View {
        BarbellMark().frame(width: height * 704 / 380, height: height)
            .accessibilityLabel("Gym")
    }
}

/// The next four days' plans as dashed tiles, a faint plus where nothing's planned.
struct NextDayIcons: View {
    let days: [WidgetSnapshot.NextDay]
    var size: CGFloat = 12
    var labels = false
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        HStack(spacing: size * 0.4) {
            ForEach(days.indices, id: \.self) { i in
                let d = days[i]
                let colour = renderingMode == .fullColor ? d.rgb.map { Color(red: $0[0], green: $0[1], blue: $0[2]) } ?? Color.white : Color.white
                VStack(spacing: 2) {
                    Image(systemName: d.symbol ?? "plus")
                        .font(.system(size: size * (d.symbol == nil ? 0.8 : 1), weight: .semibold))
                        .opacity(d.symbol == nil ? 0 : 1)   // an unplanned day is just the dashed outline (James, 15 Dec)
                        .frame(maxWidth: .infinity, minHeight: size * 2.2)
                        .background(colour.opacity(d.symbol == nil ? 0 : 0.3), in: .rect(cornerRadius: size * 0.6))
                        .overlay(RoundedRectangle(cornerRadius: size * 0.6)
                            .strokeBorder(.white.opacity(d.symbol == nil ? 0.35 : 0.7), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                    if labels {
                        Text(d.date.formatted(.dateTime.weekday(.abbreviated)) + " " + d.date.formatted(.dateTime.day()))
                            .font(.system(size: 9)).opacity(0.8).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

/// The last four days as activity icons (James, 12 Dec: "gym, gym, run, rest"): the three days before today, then
/// today, which is its activity once done, the rest day after three on, else a dashed circle still to do.
struct CycleDayIcons: View {
    let s: WidgetSnapshot
    var size: CGFloat = 13
    var labels = false
    @Environment(\.widgetRenderingMode) private var renderingMode

    /// A light tile in the day's activity colour, grey for rest; plain white when the widget is tinted.
    private func tile(_ i: Int, _ symbol: String?, planned: Bool) -> AnyShapeStyle {
        let rgb = s.dayColours.flatMap { $0.indices.contains(i) ? $0[i] : nil }
        guard renderingMode == .fullColor, s.dayColours != nil else { return AnyShapeStyle(.white.opacity(symbol == nil ? 0.1 : 0.22)) }
        let colour = rgb.map { Color(red: $0[0], green: $0[1], blue: $0[2]) } ?? .gray   // rest: monochrome
        return AnyShapeStyle(colour.opacity(planned ? 0.3 : rgb == nil ? 0.4 : 0.5))
    }

    var body: some View {
        let symbols = s.daySymbols ?? (s.days ?? [false, false, false, false]).map { $0 ? "figure.strengthtraining.traditional" : nil }
        HStack(spacing: size * 0.4) {
            ForEach(0..<4, id: \.self) { i in
                let isToday = i == 3
                let symbol = symbols.indices.contains(i) ? symbols[i] : nil
                VStack(spacing: 2) {
                    // Each day in its own tile (James, 12 Dec); today outlined.
                    Image(systemName: isToday && symbol == nil ? (s.restDue ? "moon.zzz.fill" : "plus") : symbol ?? "moon.zzz")
                        .font(.system(size: size, weight: .semibold))
                        .opacity(symbol == nil && !isToday ? 0.7 : 1)
                        .frame(maxWidth: .infinity, minHeight: size * 2.2)
                        .background(tile(i, symbol, planned: isToday && s.todayPlanned == true), in: .rect(cornerRadius: size * 0.6))
                        .overlay {
                            if isToday {
                                // Dashed while still to do, planned or not.
                                let toDo = (symbol == nil && !s.restDue) || s.todayPlanned == true
                                RoundedRectangle(cornerRadius: size * 0.6)
                                    .strokeBorder(.white.opacity(0.85), style: StrokeStyle(lineWidth: 1, dash: toDo ? [3, 2] : []))
                            }
                        }
                    if labels {
                        let day = Calendar.current.date(byAdding: .day, value: i - 3, to: s.today)!
                        // "Tue 24" (James, 20 Dec).
                        Text(isToday ? "Today" : day.formatted(.dateTime.weekday(.abbreviated)) + " " + day.formatted(.dateTime.day()))
                            .font(.system(size: 9, weight: isToday ? .bold : .regular)).opacity(0.8).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}
