import HealthKit
import SwiftUI
import Charts
import GymCore

/// Swims planned in sections and matched to what the Watch recorded (James, 23 Dec). Kept in one file on the phone,
/// in the backup, and on Claude's server. He records with the Watch's own Workout app, which saves every length.
@MainActor @Observable
final class SwimStore {
    static let shared = SwimStore()
    nonisolated private static var url: URL { URL.applicationSupportDirectory.appending(path: "swims.json") }

    private(set) var book: SwimBook

    private init() {
        book = Self.load()
        // A file this version can't read is set aside rather than written over.
        if book == SwimBook(), let data = try? Data(contentsOf: Self.url), (try? JSONDecoder().decode(SwimBook.self, from: data)) == nil {
            try? FileManager.default.moveItem(at: Self.url, to: Self.url.deletingLastPathComponent().appending(path: "swims-unreadable-\(Int(Date.now.timeIntervalSince1970)).json"))
        }
    }

    /// Readable off the main actor, for the exports.
    nonisolated static func load() -> SwimBook {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(SwimBook.self, from: $0) } ?? SwimBook()
    }

    private func save() {
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(book).write(to: Self.url, options: .atomic)
        Exporter.shared.schedule()   // and with it Claude's server
    }

    func plan(for day: Date) -> SwimPlan? { book.plan(on: DayPlan.key(day)) }
    func log(_ id: UUID?) -> SwimLog? { book.logs.first { $0.id == id } }
    /// From Health's list too, as a swim shows there before its lengths have been read.
    func hasSwim(on day: Date) -> Bool {
        DayPlan.swim.isDone(on: day, in: ActivityLog.shared.health) || book.logs.contains { Calendar.current.isDate($0.start, inSameDayAs: day) }
    }

    /// Saves a plan; its day becomes a swim day if nothing else is planned.
    func save(_ plan: SwimPlan) {
        let old = book.plans.first { $0.id == plan.id }
        book.save(plan)
        if let old, old.date != plan.date { book.rematch(day: old.date) }
        book.rematch(day: plan.date)
        markDay(plan.date)
        save()
    }

    func delete(_ plan: SwimPlan) {
        book.plans.removeAll { $0.id == plan.id }
        save()   // a swim already matched keeps its copy of the plan
    }

    /// Changes a logged swim's sections by hand.
    func edit(_ id: UUID, _ change: (inout SwimLog) -> Void) {
        guard let i = book.logs.firstIndex(where: { $0.id == id }) else { return }
        change(&book.logs[i])
        save()
    }

    /// Claude's change to a plan or a logged swim. False when it no longer fits.
    func apply(_ change: SyncChange) -> Bool {
        guard book.apply(change) else { return false }
        if change.target == .swimPlan, change.op != .delete, let p = book.plans.first(where: { $0.id.uuidString == change.targetKey.uppercased() }) { markDay(p.date) }
        save()
        return true
    }

    func restore(_ other: SwimBook) {
        book.restore(other)
        save()
    }

    private func markDay(_ key: String) {
        guard let day = DayPlan.date(fromKey: key), !PlanStore.isPast(day), PlanStore.shared.plan(for: day) == nil else { return }
        PlanStore.shared.set(.swim, for: day)
    }

    // MARK: From Apple Health

    /// Reads the lengths of swims the app hasn't got yet, and of ones just finished again, as the Watch's heart rate
    /// can reach the phone after the workout does.
    func read(_ workouts: [HKWorkout], force: Bool = false) async {
        var changed = false
        for w in workouts where w.workoutActivityType == .swimming {
            if !force, let old = log(w.uuid), old.readAt > w.endDate.addingTimeInterval(3600) { continue }
            let pool = (w.metadata?[HKMetadataKeyLapLength] as? HKQuantity)?.doubleValue(for: .meter())
            let lengths = await Self.lengths(w)
            guard let pool, pool > 0, !lengths.isEmpty else { continue }   // open water, or no lengths recorded
            // Looked up again: he may have corrected it while Health was being read.
            if let i = book.logs.firstIndex(where: { $0.id == w.uuid }) {
                book.logs[i].update(lengths: lengths, readAt: .now)
            } else {
                book.save(SwimLog(id: w.uuid, start: w.startDate, end: w.endDate, poolLengthM: pool, lengths: lengths))
                book.rematch(day: DayPlan.key(w.startDate))
            }
            changed = true
        }
        if changed { save() }
    }

    /// Each length with its stroke, strokes, SWOLF and heart rate.
    private static func lengths(_ w: HKWorkout) async -> [SwimLength] {
        let events = w.workoutEvents ?? []
        let laps = events.filter { $0.type == .lap && $0.dateInterval.duration > 0 }.sorted { $0.dateInterval.start < $1.dateInterval.start }
        guard !laps.isEmpty else { return [] }
        let sets = events.filter { $0.type == .segment }.map(\.dateInterval)
        let store = HealthWorkout.store
        let strokes = (try? await HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.swimmingStrokeCount), predicate: HKQuery.predicateForSamples(withStart: w.startDate, end: w.endDate))],
            sortDescriptors: []).result(for: store)) ?? []
        let hr = await HealthWorkout.heartRates(from: w.startDate, to: w.endDate)
        return laps.map { lap in
            var span = lap.dateInterval
            let middle = span.start.addingTimeInterval(span.duration / 2)
            // Within the Watch's own set, so a length never takes in the rest beside it.
            if let set = sets.first(where: { $0.contains(middle) }), let inside = span.intersection(with: set), inside.duration > 0 { span = inside }
            let count = strokes.filter { span.contains($0.startDate.addingTimeInterval($0.endDate.timeIntervalSince($0.startDate) / 2)) }
                .reduce(0) { $0 + $1.quantity.doubleValue(for: .count()) }
            let bpm = hr.filter { span.contains($0.date) }.map(\.bpm)
            let style = (lap.metadata?[HKMetadataKeySwimmingStrokeStyle] as? NSNumber).flatMap { HKSwimmingStrokeStyle(rawValue: $0.intValue) }
            return SwimLength(start: span.start, end: span.end, stroke: style.flatMap(SwimStroke.init), strokes: count > 0 ? count : nil,
                              swolf: score(lap.metadata?[HKMetadataKeySWOLFScore]),
                              avgHR: bpm.isEmpty ? nil : bpm.reduce(0, +) / Double(bpm.count), maxHR: bpm.max())
        }
    }

    private static func score(_ v: Any?) -> Double? {
        let d = (v as? NSNumber)?.doubleValue ?? (v as? HKQuantity).flatMap { $0.is(compatibleWith: .count()) ? $0.doubleValue(for: .count()) : nil }
        return d.flatMap { $0 > 0 ? $0 : nil }
    }
}

extension SwimStroke {
    init?(_ s: HKSwimmingStrokeStyle) {
        switch s {
        case .freestyle: self = .freestyle
        case .backstroke: self = .backstroke
        case .breaststroke: self = .breaststroke
        case .butterfly: self = .butterfly
        case .mixed: self = .mixed
        case .kickboard: self = .kickboard
        default: return nil
        }
    }
}

extension SwimSectionType {
    var colour: Color {
        switch self {
        case .warmUp: .orange
        case .normal: .blue
        case .push: .red
        case .coolDown: .teal
        }
    }
}

extension SwimMeasure {
    var colour: Color {
        switch self {
        case .speed: .primary
        case .swolf: .purple
        case .strokes: .brown
        }
    }
    /// Told apart without the colours too.
    var stroke: StrokeStyle {
        switch self {
        case .speed: StrokeStyle(lineWidth: 1.5, lineJoin: .round)
        case .swolf: StrokeStyle(lineWidth: 1.5, lineJoin: .round, dash: [5, 2])
        case .strokes: StrokeStyle(lineWidth: 1.5, lineJoin: .round, dash: [2, 2])
        }
    }
}

struct SwimTypeTag: View {
    let type: SwimSectionType
    var body: some View {
        Text(type.label).font(.caption.weight(.bold)).foregroundStyle(type.colour).fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 3).background(type.colour.opacity(0.16), in: .capsule)
    }
}

// MARK: - The plan

extension SwimStore {
    /// "50 lengths · 1250 m · about 33 min", at his own pace for each type of section.
    func summary(_ p: SwimPlan) -> String {
        let pace = book.paces()
        return [SwimText.lengths(p.lengths), "\(Int(p.distanceM)) m", "about " + Fmt.minutes(p.estimatedS(pace: pace.byType, usual: pace.usual))].joined(separator: " · ")
    }

    /// Whether there's still a swim to do on a day: one planned, or the day marked Swim on the calendar.
    func swimToDo(on day: Date, _ days: [String: DayPlan]) -> Bool {
        (days[DayPlan.key(day)] == .swim || plan(for: day) != nil) && !hasSwim(on: day)
    }
}

/// A day's swim plan, opened to change it; offers to write one when there's none.
struct SwimPlanRow: View {
    let day: Date
    /// Every section listed, to read at the pool.
    var full = false
    @State private var store = SwimStore.shared
    @State private var editing = false

    var body: some View {
        let plan = store.plan(for: day)
        Button { editing = true } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    ActivityBadge(style: .swim)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(plan == nil ? "Plan the swim" : plan?.name ?? "Swim plan").font(.body.weight(.semibold)).foregroundStyle(.primary)
                        Text(plan.map(store.summary) ?? "Sections, strokes and rests, matched to the swim afterwards")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: plan == nil ? "plus" : "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
                if full, let plan {
                    if let note = plan.note { Text(note).font(.caption).foregroundStyle(.secondary) }
                    ForEach(Array(plan.sections.enumerated()), id: \.element.id) { i, s in
                        SwimPlanLine(section: s, last: i == plan.sections.count - 1)
                    }
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $editing) {
            SwimPlanEditor(plan: plan ?? SwimPlan(date: DayPlan.key(day), poolLengthM: store.book.logs.last?.poolLengthM ?? 25,
                                                  sections: [SwimPlanSection(type: .warmUp, lengths: 4, restS: 30)]), isNew: plan == nil)
        }
    }
}

struct SwimPlanLine: View {
    let section: SwimPlanSection
    let last: Bool
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(section.lengths)").font(.headline.monospacedDigit()).frame(width: 34, alignment: .trailing)
            SwimTypeTag(type: section.type)
            VStack(alignment: .leading, spacing: 1) {
                Text(section.stroke.label).font(.subheadline)
                if let n = section.note { Text(n).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            if section.restS > 0 && !last {
                Label(SwimText.clock(Double(section.restS)), systemImage: "pause.circle").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .accessibilityLabel("Then rest \(SwimText.clock(Double(section.restS)))")
            }
        }
    }
}

/// Home's card on the day of a swim, with the whole plan to read at the pool. Not before the day (James, 24 Dec): the
/// calendar has the days ahead.
struct NextSwimSection: View {
    @State private var store = SwimStore.shared
    @State private var plans = PlanStore.shared

    var body: some View {
        let today = DayClock.shared.today   // observed, so the card comes and goes at midnight
        if store.swimToDo(on: today, plans.plans) {
            Section("Today's swim") { SwimPlanRow(day: today, full: true) }
        }
    }
}

struct SwimPlanEditor: View {
    @State var plan: SwimPlan
    let isNew: Bool
    @State private var store = SwimStore.shared
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach($plan.sections) { $s in
                        SwimPlanSectionRow(section: $s, poolLengthM: plan.poolLengthM, last: s.id == plan.sections.last?.id)
                            .swipeActions(edge: .leading) {
                                Button("Duplicate", systemImage: "plus.square.on.square") { duplicate(s) }.tint(.blue)
                            }
                    }
                    .onMove { plan.sections.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { plan.sections.remove(atOffsets: $0) }
                    Button("Add section", systemImage: "plus.circle.fill") {
                        withAnimation { plan.sections.append(SwimPlanSection(stroke: plan.sections.last?.stroke ?? .freestyle)) }
                    }
                } header: {
                    Text(plan.sections.isEmpty ? "Sections" : store.summary(plan))
                } footer: {
                    Text("Swipe right to repeat a section, left to delete it. Hold and drag to reorder.")
                }
                Section {
                    Picker("Pool length", selection: $plan.poolLengthM) {
                        ForEach(Array(Set([20, 25, 30, 33, 50, plan.poolLengthM])).sorted(), id: \.self) { Text("\(PlanParser.format($0)) m").tag($0) }
                    }
                    TextField("Name (optional)", text: Binding(get: { plan.name ?? "" }, set: { plan.name = $0.isEmpty ? nil : $0 }))
                    TextField("Note (optional)", text: Binding(get: { plan.note ?? "" }, set: { plan.note = $0.isEmpty ? nil : $0 }), axis: .vertical)
                }
                if !isNew { Section { Button("Delete plan", role: .destructive) { confirmDelete = true } } }
            }
            .navigationTitle(DayPlan.date(fromKey: plan.date).map { $0.formatted(.dateTime.weekday(.abbreviated).day().month()) } ?? "Swim")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if !templates.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Menu("Copy from", systemImage: "doc.on.doc") {
                            ForEach(templates, id: \.title) { t in Button(t.title) { withAnimation { plan.sections = t.sections } } }
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { store.save(plan); dismiss() }.disabled(plan.sections.isEmpty)
                }
            }
            .confirmationDialog("Delete this swim plan?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { store.delete(plan); dismiss() }
            }
        }
        .interactiveDismissDisabled()
    }

    private func duplicate(_ s: SwimPlanSection) {
        guard let i = plan.sections.firstIndex(where: { $0.id == s.id }) else { return }
        var copy = s
        copy.id = UUID()
        withAnimation { plan.sections.insert(copy, at: i + 1) }
    }

    /// Earlier plans, and what he actually swam, as a starting point.
    private var templates: [(title: String, sections: [SwimPlanSection])] {
        func day(_ d: Date?) -> String { d?.formatted(.dateTime.weekday(.abbreviated).day().month()) ?? "" }
        let plans = store.book.plans.filter { $0.id != plan.id }.suffix(5).reversed().map { p in
            (title: "Plan, \(day(DayPlan.date(fromKey: p.date)))" + (p.name.map { ": \($0)" } ?? ""),
             sections: p.sections.map { SwimPlanSection(type: $0.type, lengths: $0.lengths, stroke: $0.stroke, restS: $0.restS, note: $0.note) })
        }
        let swims = store.book.logs.suffix(3).reversed().map { log in
            (title: "Swim, \(day(log.start)): \(SwimText.lengths(log.lengths.count))",
             sections: log.sections.indices.filter { log.sections[$0].lengths > 0 }.map { i -> SwimPlanSection in
                 let f = log.figures(i)
                 return SwimPlanSection(type: log.sections[i].type, lengths: log.sections[i].lengths, stroke: f.stroke ?? .freestyle,
                                        restS: min(SwimPlan.maxRestS, Int(((f.restAfterS ?? 0) / 5).rounded()) * 5))
             })
        }
        return plans + swims
    }
}

struct SwimPlanSectionRow: View {
    @Binding var section: SwimPlanSection
    let poolLengthM: Double
    let last: Bool
    private static let rests = [0, 10, 15, 20, 30, 45, 60, 90, 120, 180, 300]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Menu {
                    Picker("Type", selection: $section.type) { ForEach(SwimSectionType.allCases, id: \.self) { Text($0.label).tag($0) } }
                } label: { SwimTypeTag(type: section.type) }
                Spacer()
                Stepper(value: $section.lengths, in: 1...SwimPlan.maxLengths) {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(SwimText.lengths(section.lengths)).font(.subheadline.weight(.semibold).monospacedDigit())
                        Text("\(Int(Double(section.lengths) * poolLengthM)) m").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            HStack {
                Menu {
                    Picker("Stroke", selection: $section.stroke) { ForEach(SwimStroke.allCases, id: \.self) { Text($0.label).tag($0) } }
                } label: { Label(section.stroke.label, systemImage: "figure.pool.swim") }
                Spacer()
                if !last {
                    Menu {
                        Picker("Rest after", selection: $section.restS) {
                            ForEach(Array(Set(Self.rests + [section.restS])).sorted(), id: \.self) { Text($0 == 0 ? "No rest" : SwimText.clock(Double($0))).tag($0) }
                        }
                    } label: { Label(section.restS == 0 ? "No rest after" : "Rest \(SwimText.clock(Double(section.restS)))", systemImage: "pause.circle") }
                }
            }
            .font(.subheadline)
            TextField("Note", text: Binding(get: { section.note ?? "" }, set: { section.note = $0.isEmpty ? nil : $0 }))
                .font(.caption).foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 2)
    }
}

// MARK: - The swim

/// A logged swim from start to end: its sections, the rests between them, and how each compared with the plan.
struct SwimLogSections: View {
    let log: SwimLog
    @State private var store = SwimStore.shared
    @Binding var sheet: SwimSheet?

    var body: some View {
        let t = log.total
        Section("Swimming") {
            if let p = t.pace { InfoRow(title: "Pace", icon: "speedometer", value: SwimText.clock(p) + " /100 m") }
            if let s = t.swolf { InfoRow(title: "SWOLF", icon: "gauge.with.needle", value: "\(Int(s.rounded()))", detail: "seconds + strokes per length") }
            InfoRow(title: "Swimming", icon: "stopwatch", value: SwimText.clock(t.swimS))
            InfoRow(title: "Resting", icon: "pause.circle", value: SwimText.clock(t.pausedS))
        }
        Section {
            if log.startS >= 1 { marker("Start", "flag", log.startS) }
            ForEach(Array(log.sections.enumerated()), id: \.element.id) { i, s in
                Button { sheet = .section(s.id) } label: { SwimSectionRow(log: log, index: i) }.buttonStyle(.plain)
                if let rest = log.figures(i).restAfterS, rest >= 1 { marker("Rest", "pause.circle", rest) }
            }
            if log.endS >= 1 { marker("End", "flag.checkered", log.endS) }
        } header: {
            HStack {
                Text(log.plan.map { "Sections · \(log.lengths.count) of \(SwimText.lengths($0.lengths)) planned" } ?? "Sections")
                Spacer()
                planMenu.textCase(nil)
            }
        } footer: {
            Text(log.plan == nil ? "Split at each rest of 10 seconds or more. Tap a section to correct it or mark an interruption."
                 : "Matched to the plan by lengths, rests and strokes. Tap a section to correct it or mark an interruption.")
        }
        Section {
            if log.typed {
                ForEach(log.byType, id: \.self) { f in
                    Button { sheet = .trend(f.type, f.stroke) } label: { SwimTypeRow(figures: f, usual: store.book.usual(f.type, f.stroke, before: log.start)) }
                        .buttonStyle(.plain)
                }
            } else {
                Text("Set this swim's section types (warm-up, normal, push, cool-down) to compare them with other swims.").font(.subheadline).foregroundStyle(.secondary)
            }
        } header: { Text("Like for like") } footer: {
            if log.typed { Text("Each type against the average of the same type and stroke in up to five swims before. Tap one to see it over time.") }
        }
    }

    private var planMenu: some View {
        Menu {
            Button(store.book.plan(on: DayPlan.key(log.start)) == nil ? "Add the plan for this day" : "Edit the plan", systemImage: "list.bullet.clipboard") { sheet = .plan }
            Menu("Match to another plan", systemImage: "arrow.triangle.2.circlepath") {
                ForEach(store.book.plans.suffix(8).reversed()) { p in
                    Button([p.date, p.name].compactMap { $0 }.joined(separator: " ") + " · " + SwimText.lengths(p.lengths)) {
                        store.edit(log.id) { $0.match(p); $0.edited = true }
                    }
                }
            }
            .disabled(store.book.plans.isEmpty)
            if log.edited {
                Button("Undo my corrections", systemImage: "arrow.uturn.backward", role: .destructive) { store.edit(log.id) { $0.undoCorrections() } }
            }
            if log.plan != nil {
                Button("Remove the plan", systemImage: "xmark") { store.edit(log.id) { $0.match(nil); $0.edited = true } }
            }
        } label: { Label("Plan", systemImage: "list.bullet.clipboard").font(.subheadline.weight(.semibold)) }
    }

    private func marker(_ title: String, _ icon: String, _ s: Double) -> some View {
        HStack {
            Label(title, systemImage: icon)
            Spacer()
            Text(SwimText.clock(s)).monospacedDigit()
        }
        .font(.caption).foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }
}

/// What a swim's page opens over itself.
enum SwimSheet: Identifiable, Hashable {
    case section(UUID), plan, trend(SwimSectionType, SwimStroke?)
    var id: Self { self }
}

extension View {
    /// Goes on the page, not on the sections: a sheet on those closed when splitting or joining changed their rows.
    func swimSheets(_ sheet: Binding<SwimSheet?>, log: SwimLog?) -> some View {
        self.sheet(item: sheet) { s in
            if let log {
                switch s {
                case .section(let id): SwimSectionEditor(logID: log.id, sectionID: id)
                case .trend(let type, let stroke): SwimTrendView(type: type, stroke: stroke, current: log.id)
                case .plan:
                    let day = DayPlan.key(log.start)
                    let plan = SwimStore.shared.book.plan(on: day)
                    SwimPlanEditor(plan: plan ?? SwimPlan(date: day, poolLengthM: log.poolLengthM, sections: [SwimPlanSection(type: .warmUp)]), isNew: plan == nil)
                }
            }
        }
    }
}

struct SwimSectionRow: View {
    let log: SwimLog
    let index: Int

    var body: some View {
        let s = log.sections[index], f = log.figures(index)
        let differences = log.differences(index)
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                SwimTypeTag(type: s.type)
                Text([SwimText.lengths(s.lengths), f.stroke?.label].compactMap { $0 }.joined(separator: " · ")).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 0)
                if s.lengths > 0 { Text(SwimText.clock(f.swimS)).font(.subheadline.monospacedDigit()) }
            }
            if s.lengths > 0 {
                HStack(spacing: 12) {
                    if let p = f.pace { Text(SwimText.clock(p) + " /100 m") }
                    if let hr = f.avgHR {
                        HStack(spacing: 2) { Image(systemName: "heart.fill"); Text("\(Int(hr.rounded()))" + (f.maxHR.map { " max \(Int($0.rounded()))" } ?? "")) }
                            .foregroundStyle(.red)
                    }
                    if let w = f.swolf { Text("SWOLF \(Int(w.rounded()))") }
                    Spacer(minLength: 0)
                }
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            }
            if f.pausedS >= SwimMatch.restGapS {
                Text("Stopped \(SwimText.clock(f.pausedS)) during it").font(.caption).foregroundStyle(.secondary)
            }
            if !differences.isEmpty { Text(differences.joined(separator: " · ")).font(.caption).foregroundStyle(.orange) }
            if !s.interruptions.isEmpty {
                HStack(spacing: 4) { Image(systemName: "exclamationmark.triangle.fill"); Text(s.interruptions.map(\.label).joined(separator: ", ")) }
                    .font(.caption).foregroundStyle(.yellow)
            }
            if let n = s.note { Text(n).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(.vertical, 2)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the section to correct it")
    }
}

/// One section of a logged swim: its type, how many lengths were in it, what interrupted it, and each length.
struct SwimSectionEditor: View {
    let logID: UUID
    let sectionID: UUID
    @State private var store = SwimStore.shared
    @State private var note = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            if let log = store.log(logID), let i = log.sections.firstIndex(where: { $0.id == sectionID }) {
                form(log, i)
            } else {
                ContentUnavailableView("This section is gone", systemImage: "figure.pool.swim")
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func form(_ log: SwimLog, _ i: Int) -> some View {
        let s = log.sections[i], r = log.range(i)
        let detected = SwimLog.detected(log, r)
        return List {
            Section {
                Picker("Type", selection: bind(s.type) { $0.type = $1 }) { ForEach(SwimSectionType.allCases, id: \.self) { Text($0.label).tag($0) } }
                if log.sections.count > 1 {
                    Stepper(value: Binding(get: { s.lengths }, set: { n in edit { log, i in log.setLengths(i, n) } }), in: 0...log.maxLengths(i)) {
                        LabeledContent("Lengths", value: "\(s.lengths)")
                    }
                } else { LabeledContent("Lengths", value: "\(s.lengths)") }
                Picker("Stroke", selection: bind(s.stroke) { $0.stroke = $1 }) {
                    Text("From the Watch" + (detected.map { ": \($0.label)" } ?? "")).tag(SwimStroke?.none)
                    ForEach(SwimStroke.allCases, id: \.self) { Text($0.label).tag(SwimStroke?.some($0)) }
                }
            } footer: {
                if log.sections.count > 1 { Text("Lengths move to or from the \(i + 1 < log.sections.count ? "next" : "previous") section.") }
            }
            Section("Interrupted by") {
                ForEach(SwimInterruption.allCases, id: \.self) { x in
                    Toggle(x.label, isOn: bind(s.interruptions.contains(x)) { s, on in
                        s.interruptions.removeAll { $0 == x }
                        if on { s.interruptions.append(x) }
                    })
                }
                TextField("Note", text: $note, axis: .vertical)
            }
            if !r.isEmpty {
                Section {
                    ForEach(Array(r), id: \.self) { n in length(log, n, number: n - r.lowerBound + 1, last: n == r.upperBound - 1) }
                } header: { Text("Lengths") } footer: {
                    Text("If the Watch missed a turn, hold the length to split it in two. Its time and strokes are shared evenly." + (r.count > 1 ? " Hold a length to start a new section after it, too." : ""))
                }
            }
            if i + 1 < log.sections.count {
                Section { Button("Join with the next section", systemImage: "arrow.triangle.merge") { saveNote(); edit { log, i in log.mergeNext(i) }; loadNote() } }
            }
        }
        .navigationTitle("Section \(i + 1)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .onAppear { loadNote() }
        .onDisappear { saveNote() }
    }

    private func length(_ log: SwimLog, _ n: Int, number: Int, last: Bool) -> some View {
        let l = log.lengths[n], parts = log.parts(n)
        return VStack(alignment: .leading, spacing: 6) {
            lengthFigures(l, number: number, split: parts != nil)
            if log.looksMerged(n) {
                Button("Looks like two lengths. Split it?", systemImage: "square.split.2x1") { withAnimation { edit { log, _ in log.splitLength(n) } } }
                    .font(.caption.weight(.semibold)).buttonStyle(.borderless)
            }
        }
        .contentShape(.rect)
        .contextMenu {
            if let parts {
                Button("Join back into one length", systemImage: "arrow.triangle.merge") { edit { log, _ in log.joinLength(n) } }
                if parts < SwimSplit.maxParts { Button("Split into \(parts + 1) lengths", systemImage: "square.split.2x1") { edit { log, _ in log.splitLength(n) } } }
            } else {
                Button("Split into two lengths", systemImage: "square.split.2x1") { edit { log, _ in log.splitLength(n) } }
            }
            if !last { Button("New section after this length", systemImage: "scissors") { edit { log, i in log.split(i, after: number) } } }
        }
    }

    private func lengthFigures(_ l: SwimLength, number: Int, split: Bool) -> some View {
        HStack(spacing: 10) {
            Text("\(number)").font(.caption.bold()).foregroundStyle(.secondary).frame(width: 24)
            Text(SwimText.clock(l.seconds)).font(.subheadline.weight(.semibold))
            HStack(spacing: 4) {
                Text(l.stroke?.label ?? "").lineLimit(1)
                // An icon, as there's no room for the word: it was cut off to "Freestyle, sp…".
                if split { Image(systemName: "square.split.2x1").accessibilityLabel("Split").layoutPriority(1) }
            }
            .font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Group {
                if let c = l.strokes { Text("\(Int(c.rounded())) strokes").foregroundStyle(.secondary) }
                if let w = l.swolf { Text("SWOLF \(Int(w.rounded()))").foregroundStyle(.secondary) }
                // Not a Label: a list gives its icon a wide column, which wrapped the heart rate onto two lines.
                if let hr = l.avgHR {
                    HStack(spacing: 2) { Image(systemName: "heart.fill"); Text("\(Int(hr.rounded()))") }
                        .foregroundStyle(.red)
                        .accessibilityElement(children: .ignore).accessibilityLabel("Heart rate \(Int(hr.rounded()))")
                }
            }
            .font(.caption).fixedSize()
        }
        .monospacedDigit()
    }

    private func edit(_ change: (inout SwimLog, Int) -> Void) {
        store.edit(logID) { log in
            guard let i = log.sections.firstIndex(where: { $0.id == sectionID }) else { return }
            change(&log, i)
            log.edited = true
        }
    }

    private func bind<T>(_ value: T, _ set: @escaping (inout SwimLogSection, T) -> Void) -> Binding<T> {
        Binding(get: { value }, set: { new in edit { log, i in set(&log.sections[i], new) } })
    }

    private func loadNote() { note = store.log(logID)?.sections.first { $0.id == sectionID }?.note ?? "" }

    private func saveNote() {
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let s = store.log(logID)?.sections.first(where: { $0.id == sectionID }), (s.note ?? "") != text else { return }
        edit { log, i in log.sections[i].note = text.isEmpty ? nil : text }
    }
}

// MARK: - Like with like (James, 24 Dec)

/// All of a swim's sections of one type, and how they compare with the swims before.
struct SwimTypeRow: View {
    let figures: SwimTypeFigures
    let usual: (figures: SwimTypeFigures, swims: Int)?

    var body: some View {
        let differences = usual.map { figures.differences(from: $0.figures) }
        HStack {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    SwimTypeTag(type: figures.type)
                    Text([figures.setsText, figures.stroke?.label].compactMap { $0 }.joined(separator: " · ")).font(.subheadline.weight(.semibold)).lineLimit(1)
                }
                HStack(spacing: 12) {
                    if let p = figures.pace { Text(SwimText.clock(p) + " /100 m") }
                    if let hr = figures.avgHR { HStack(spacing: 2) { Image(systemName: "heart.fill"); Text("\(Int(hr.rounded()))") }.foregroundStyle(.red) }
                    if let w = figures.swolf { Text("SWOLF \(Int(w.rounded()))") }
                }
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                if let usual, let differences {
                    Text((differences.isEmpty ? "About the same as" : differences.joined(separator: ", ") + " than") + " your last \(usual.swims == 1 ? "one" : "\(usual.swims)")")
                        .font(.caption)
                } else {
                    Text("Nothing earlier to compare with yet").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .contentShape(.rect)
    }
}

/// One type of section over every swim that has it.
struct SwimTrendView: View {
    let type: SwimSectionType
    let stroke: SwimStroke?
    let current: UUID
    @State private var store = SwimStore.shared
    @State private var figure = Figure.pace
    @Environment(\.dismiss) private var dismiss

    enum Figure: String, CaseIterable, Identifiable {
        case pace = "Pace", swolf = "SWOLF", hr = "Heart rate"
        var id: Self { self }
        func value(_ f: SwimTypeFigures) -> Double? {
            switch self {
            case .pace: f.pace
            case .swolf: f.swolf
            case .hr: f.avgHR
            }
        }
        func text(_ v: Double) -> String { self == .pace ? SwimText.clock(v) : "\(Int(v.rounded()))" }
        var note: String {
            switch self {
            case .pace: "Minutes per 100 m while swimming. Higher on the chart is faster."
            case .swolf: "Seconds plus strokes per length. Lower is more efficient."
            case .hr: "Average bpm while swimming."
            }
        }
    }

    var body: some View {
        let points = store.book.history(type, stroke)
        let shown = points.compactMap { p in figure.value(p.figures).map { (point: p, value: $0) } }
        NavigationStack {
            List {
                Section {
                    Picker("Show", selection: $figure) { ForEach(Figure.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                    if shown.count > 1 {
                        chart(shown)
                    } else {
                        Text("The chart starts once two swims have \(type.label.lowercased()) sections\(stroke.map { " of " + $0.rawValue } ?? "").")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                } footer: {
                    Text(figure.note + " Only swims matched to a plan, or with types you've set, are counted.")
                }
                Section("Swims") {
                    ForEach(points.reversed()) { p in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(p.date.formatted(Date.FormatStyle.dateTime.weekday(.abbreviated).day().month().withYear(unlessThisYear: p.date)))
                                    .fontWeight(p.id == current ? .bold : .regular)
                                Spacer()
                                Text(p.figures.setsText).foregroundStyle(.secondary)
                            }
                            .font(.subheadline)
                            HStack(spacing: 12) {
                                if let v = p.figures.pace { Text(SwimText.clock(v) + " /100 m") }
                                if let hr = p.figures.avgHR { HStack(spacing: 2) { Image(systemName: "heart.fill"); Text("\(Int(hr.rounded()))") }.foregroundStyle(.red) }
                                if let w = p.figures.swolf { Text("SWOLF \(Int(w.rounded()))") }
                            }
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle([type.label, stroke?.label].compactMap { $0 }.joined(separator: " · "))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func chart(_ shown: [(point: SwimTypePoint, value: Double)]) -> some View {
        let values = shown.map(\.value)
        let pad = max(2, (values.max()! - values.min()!) * 0.15)
        let low = values.min()! - pad, high = values.max()! + pad
        // A smaller pace is faster, so it's drawn upside down: up is faster.
        let domain = figure == .pace ? [high, low] : [low, high]
        return Chart(shown, id: \.point.id) { p in
            LineMark(x: .value("Swim", p.point.date), y: .value(figure.rawValue, p.value)).foregroundStyle(type.colour.opacity(0.5))
            PointMark(x: .value("Swim", p.point.date), y: .value(figure.rawValue, p.value))
                .foregroundStyle(type.colour).symbolSize(p.point.id == current ? 90 : 40)
        }
        .chartYScale(domain: domain)
        .chartXScale(range: .plotDimension(padding: 10))   // the last swim's dot covered the axis label beside it
        .chartYAxis { AxisMarks { v in AxisGridLine(); AxisValueLabel { if let d = v.as(Double.self) { Text(figure.text(d)) } } } }
        .frame(height: 180)
        .padding(.vertical, 4)
    }
}
