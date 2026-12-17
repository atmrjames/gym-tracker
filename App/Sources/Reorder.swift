import SwiftData
import SwiftUI
import GymCore
import GymStore

/// An exercise (or a whole superset) being dragged to a new place in the workout: what's moving, where the finger
/// is and where it would land.
@MainActor @Observable final class Reorder {
    struct Item: Identifiable { var id: PersistentIdentifier; var name: String; var exercise: Exercise?; var moving: Bool }
    struct Group: Identifiable { var id: PersistentIdentifier; var title: String; var items: [Item] }

    private(set) var dragging: WorkoutExercise?
    private(set) var groups: [Group] = []
    private(set) var layout = ReorderLayout([])
    private(set) var slot: ReorderLayout.Slot?
    private(set) var point = CGPoint.zero
    private(set) var label = ""
    private(set) var whole = false
    /// Top of the panel's list on screen: what's dragged starts under the finger.
    private(set) var top: CGFloat = 0
    /// The panel's place on screen, known once it's drawn.
    @ObservationIgnored private var frame: CGRect?
    @ObservationIgnored private var moving = ReorderLayout.Moving.block(0)
    @ObservationIgnored private var blocks: [ReorderLayout.Block] = []
    @ObservationIgnored private var start = CGPoint.zero

    func begin(_ entry: WorkoutExercise, whole: Bool, in workout: Workout, at p: CGPoint) {
        let visible = WorkoutEdit.visibleBlocks(workout)
        guard let block = entry.block, let b = visible.firstIndex(where: { $0 === block }),
              let i = block.orderedExercises.firstIndex(where: { $0 === entry }) else { return }
        hideKeyboard()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        self.whole = whole
        moving = whole ? .block(b) : .exercise(block: b, index: i)
        label = whole ? block.orderedExercises.map(\.exerciseName).joined(separator: " + ") : entry.exerciseName
        blocks = visible.map { .init(count: $0.orderedExercises.count, warmUp: $0.orderedExercises.contains(where: WorkoutEdit.isWarmUp)) }
        groups = visible.map { v in
            Group(id: v.persistentModelID, title: v.kindRaw.capitalized, items: v.orderedExercises.map {
                Item(id: $0.persistentModelID, name: $0.exerciseName, exercise: $0.exercise, moving: whole ? v === block : $0 === entry)
            })
        }
        frame = nil
        layout = ReorderLayout(blocks)
        slot = nil
        point = p
        start = p
        dragging = entry
    }

    /// The panel has been laid out: fit the list to it, with what's dragged under the finger where there's room.
    func show(in rect: CGRect) {
        guard dragging != nil, frame != rect, rect.height > 0 else { return }
        frame = rect
        layout = ReorderLayout(blocks, available: rect.height)
        top = min(max(rect.minY, start.y - layout.middle(of: moving)), max(rect.minY, rect.maxY - layout.height))
        aim()
    }

    func move(to p: CGPoint) {
        point = p
        aim()
    }

    private func aim() {
        // Nothing moves until the finger does.
        guard frame != nil, abs(point.y - start.y) > 12 else { if slot != nil { slot = nil }; return }
        let new = layout.slot(at: point.y - top, moving: moving)
        if new != slot { slot = new }
    }

    func stop() { dragging = nil; slot = nil; frame = nil }
}

extension EnvironmentValues {
    @Entry var reorder: Reorder? = nil
}

/// Press and hold, then drag, in screen coordinates. A gesture of our own: a List never hands system drops to its
/// rows or to itself, so a dragged header always flew back (17 Dec). Scrolling still wins until the hold.
struct HoldAndDrag: UIGestureRecognizerRepresentable {
    let entry: WorkoutExercise?
    /// The whole superset, held by its heading.
    let whole: Bool
    let workout: Workout
    let reorder: Reorder?
    let context: ModelContext

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let g = UILongPressGestureRecognizer()
        g.minimumPressDuration = 0.35
        return g
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        guard let reorder, let entry, workout.status != .completed else { return }
        let point = recognizer.location(in: nil)
        switch recognizer.state {
        case .began: reorder.begin(entry, whole: whole, in: workout, at: point)
        case .changed: reorder.move(to: point)
        case .ended:
            let slot = reorder.slot
            let held = reorder.dragging
            reorder.stop()
            guard let slot, held === entry else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.smooth(duration: 0.25)) { WorkoutEdit.place(entry, whole: whole, at: slot, in: workout, self.context) }
        default: reorder.stop()
        }
    }
}

/// Just the exercises' names in order, over the workout while one is dragged (James, 14 Dec). A line shows where it
/// will land; a superset lights up when it would join it.
struct ReorderPanel: View {
    let reorder: Reorder

    var body: some View {
        let l = reorder.layout
        GeometryReader { geo in
            let origin = geo.frame(in: .global)
            ZStack(alignment: .topLeading) {
                Color(.systemGroupedBackground).ignoresSafeArea()
                ForEach(Array(zip(reorder.groups, l.cards).enumerated()), id: \.element.0.id) { i, pair in
                    card(pair.0, pair.1, scale: l.scale, joining: joining(i))
                        .frame(width: geo.size.width - 32, height: pair.1.height)
                        .offset(x: 16, y: reorder.top - origin.minY + pair.1.y)
                }
                if let slot = reorder.slot {
                    let inside = if case .into = slot { true } else { false }
                    Capsule().fill(.tint).frame(width: geo.size.width - (inside ? 64 : 32), height: 4)
                        .offset(x: inside ? 32 : 16, y: reorder.top - origin.minY + l.y(of: slot) - 2)
                }
                Label(reorder.label, systemImage: "line.3.horizontal").font(.headline).lineLimit(1)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(.regularMaterial, in: .capsule).shadow(radius: 6)
                    .frame(width: geo.size.width - 48)
                    .position(x: geo.size.width / 2, y: reorder.point.y - origin.minY - 38)   // above the finger, so it's seen
            }
            .onAppear { reorder.show(in: origin) }
            .onChange(of: origin) { _, r in reorder.show(in: r) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func joining(_ block: Int) -> Bool {
        if case .into(let b, _) = reorder.slot { b == block } else { false }
    }

    private func card(_ g: Reorder.Group, _ c: ReorderLayout.Card, scale: Double, joining: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if c.titled {
                Text(g.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .frame(height: ReorderLayout.title * scale, alignment: .bottomLeading).padding(.leading, 14)
            }
            ForEach(g.items) { item in
                HStack(spacing: 10) {
                    ExerciseIcon(exercise: item.exercise, name: item.name)
                    Text(item.name).font(.headline).foregroundStyle(.tint).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer()
                    Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 14)
                .frame(height: ReorderLayout.row * scale)
                .opacity(item.moving ? 0.3 : 1)
            }
            Spacer(minLength: 0)
        }
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 14))
        .overlay { if joining { RoundedRectangle(cornerRadius: 14).stroke(.tint, lineWidth: 2) } }
    }
}
