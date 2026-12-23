import Foundation

/// The widgets and the complication only hear from the app when it runs, so overnight they kept yesterday's
/// snapshot, showing its last tile as today (James, 24 Dec). A snapshot knows its day and can move itself on.
extension WidgetSnapshot {
    /// The day this snapshot is for (today, for one from an older app version).
    var today: Date { day ?? Calendar.current.startOfDay(for: .now) }

    /// As it stands on a later day, if nothing more is logged. An unknown or earlier day leaves it as it is.
    func moved(to date: Date, calendar cal: Calendar = .current) -> WidgetSnapshot {
        guard day != nil else { return self }
        let target = cal.startOfDay(for: date)
        var s = self
        // A month on, every tile is empty anyway.
        for _ in 0..<31 {
            guard let d = s.day, d < target else { break }
            s = s.nextDay(cal.date(byAdding: .day, value: 1, to: d)!, cal)
        }
        if let d = s.day, d < target { s.day = target }
        return s
    }

    private func nextDay(_ next: Date, _ cal: Calendar) -> WidgetSnapshot {
        var s = self
        s.day = next
        let done = days ?? Array(repeating: false, count: 3 - active) + Array(repeating: true, count: active) + [false]
        let recent = Array(done.suffix(3))
        // As CycleStatus: a finished day whose last four had fewer than three active ends the streak; the new day
        // adds to it once its own last four have three, which three days on already give it.
        let kept = done.filter { $0 }.count >= 3 ? streak : 0
        s.days = recent + [false]
        s.active = recent.filter { $0 }.count
        s.restDue = s.active == 3
        s.streak = kept + (s.restDue ? 1 : 0)
        s.summary = s.restDue ? "3 days on, rest day today" : "\(s.active) of the last 3 days active, active day today"

        // The day just gone shows what was done, not what was only planned; the new one shows its plan.
        let plan = nextDays?.first
        let planned = plan?.symbol != nil
        let gone = done.last == true
        s.daySymbols = daySymbols.map { Self.shifted($0, keepLast: gone, new: plan?.symbol) }
        s.dayColours = dayColours.map { Self.shifted($0, keepLast: gone, new: plan?.label == "Rest" ? nil : plan?.rgb) }
        s.todayPlanned = planned ? plan?.label != "Rest" : nil
        if let ahead = nextDays {
            let more = laterDays?.first ?? NextDay(symbol: nil, rgb: nil, date: cal.date(byAdding: .day, value: ahead.count, to: next)!)
            s.nextDays = Array(ahead.dropFirst()) + [more]
            s.laterDays = laterDays.map { Array($0.dropFirst()) }
        }
        let resting = planned ? plan?.rest == true : s.restDue
        s.hideStart = liveName == nil && resting
        if liveName == nil { s.todayLabel = resting ? "Rest day" : planned ? "\(plan?.label ?? "Workout") today" : "Active day" }

        // The next workout's day in words; one whose day has gone isn't next any more.
        if let date = self.plan?.date {
            if date < next { s.plan = nil }
            else if date == next { s.plan?.day = "Today" }
            else if date == cal.date(byAdding: .day, value: 1, to: next) { s.plan?.day = "Tomorrow" }
        }
        return s
    }

    private static func shifted<T>(_ tiles: [T?], keepLast: Bool, new: T?) -> [T?] {
        var out = Array(tiles.dropFirst())
        if !keepLast, !out.isEmpty { out[out.count - 1] = nil }
        out.append(new)
        return out
    }

    /// Now, and each of the next three midnights, so the widget turns over with the day whether or not iOS gets
    /// round to asking for it again.
    static func timeline(now: Date = .now) -> [(date: Date, snapshot: WidgetSnapshot)] {
        let cal = Calendar.current
        let s = load()
        let today = cal.startOfDay(for: now)
        return [(now, s)] + (1...3).map { i in
            let day = cal.date(byAdding: .day, value: i, to: today)!
            return (day, s.moved(to: day))
        }
    }
}
