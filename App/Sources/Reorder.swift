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
    private(set) var label = ""
    private(set) var whole = false
    /// Top of the panel's list on screen: what's dragged starts under the finger.
    private(set) var top: CGFloat = 0
    /// Where the drag points, in the list.
    var aimY: Double { point.y - top }
    /// An exercise hovered over long enough to offer a superset with it.
    private(set) var offered: Int?
    private var point = CGPoint.zero
    /// The panel's place on screen, known once it's drawn.
    @ObservationIgnored private var frame: CGRect?
    @ObservationIgnored private var moving = ReorderLayout.Moving.block(0)
    @ObservationIgnored private var blocks: [ReorderLayout.Block] = []
    @ObservationIgnored private var start = CGPoint.zero
    @ObservationIgnored private var hover: (block: Int, since: Date)?
    @ObservationIgnored private var anchor = 0.0
    @ObservationIgnored private var moved = false
    /// How far the list can scroll either way; the start can be past it, to sit under the finger.
    @ObservationIgnored private var tops: ClosedRange<CGFloat> = 0...0
    @ObservationIgnored private var clock: Task<Void, Never>?

    static let hoverTime = 1.0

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
        hover = nil; offered = nil; moved = false
        dragging = entry
        // Runs the hover's time and the scrolling near the edges while the finger is still.
        clock?.cancel()
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(16))
                guard let self, self.dragging != nil else { return }
                self.tick()
            }
        }
    }

    /// The panel has been laid out: the list goes where what's dragged is under the finger.
    func show(in rect: CGRect) {
        guard dragging != nil, frame != rect, rect.height > 0 else { return }
        frame = rect
        layout = ReorderLayout(blocks, available: rect.height)
        top = start.y - layout.middle(of: moving)
        let low = min(rect.minY, rect.maxY - layout.height)
        tops = min(low, top)...max(rect.minY, top)
        aim()
    }

    func move(to p: CGPoint) {
        point = p
        aim()
    }

    /// Scrolled by a second finger, or near an edge.
    func scroll(by dy: CGFloat) {
        let new = min(tops.upperBound, max(tops.lowerBound, top + dy))
        guard new != top else { return }
        top = new
        moved = true
        aim()
    }

    private func tick() {
        if let h = hover, offered == nil, Date.now.timeIntervalSince(h.since) >= Self.hoverTime {
            offered = h.block
            anchor = aimY
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
            aim()
        }
        // Within 90 pt of the top or foot the list scrolls, faster nearer the edge, only the way the finger has gone.
        guard let frame, moved else { return }
        let edge: CGFloat = 90
        let up = edge - (point.y - frame.minY), down = edge - (frame.maxY - point.y)
        if up > 0, point.y < start.y { scroll(by: min(1, up / edge) * 9) }
        else if down > 0, point.y > start.y { scroll(by: -min(1, down / edge) * 9) }
    }

    private func aim() {
        guard frame != nil else { return }
        // Nothing moves until the finger does.
        if !moved, abs(point.y - start.y) > 12 { moved = true }
        guard moved else { return }
        var new: ReorderLayout.Slot?
        if let o = offered {
            new = layout.joined(o, offeredAt: anchor, y: aimY)
            if new == nil { offered = nil; hover = nil }
        }
        if offered == nil {
            let over = layout.joinable(at: aimY, moving: moving)
            if over != hover?.block { hover = over.map { ($0, .now) } }
            new = layout.slot(at: aimY, moving: moving)
        }
        if new != slot { slot = new }
    }

    func stop() {
        clock?.cancel(); clock = nil
        dragging = nil; slot = nil; frame = nil; hover = nil; offered = nil
    }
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
                if let o = reorder.offered, case .into(_, let i) = reorder.slot {
                    Text(i == 0 ? "Superset: goes first" : "Superset: goes second").font(.caption.bold()).foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 4).background(.tint, in: .capsule)
                        .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 24)
                        .offset(y: reorder.top - origin.minY + l.cards[o].y + l.cards[o].height / 2 - 12)
                }
                Label(reorder.label, systemImage: "line.3.horizontal").font(.headline).lineLimit(1)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(.regularMaterial, in: .capsule).shadow(radius: 6)
                    .frame(width: geo.size.width - 48)
                    .position(x: geo.size.width / 2, y: reorder.top - origin.minY + reorder.aimY - 38)   // above the line, so both are seen
            }
            // A second finger scrolls while the first holds the exercise (James, 17 Dec).
            .overlay { SecondFinger { reorder.scroll(by: $0) } }
            .onAppear { reorder.show(in: origin) }
            .onChange(of: origin) { _, r in reorder.show(in: r) }
        }
        .clipped()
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

/// Pans by any finger that lands on the panel; the one holding the exercise went down on the list underneath.
private struct SecondFinger: UIViewRepresentable {
    let pan: (CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var pan: (CGFloat) -> Void = { _ in }
        @objc func moved(_ g: UIPanGestureRecognizer) {
            pan(g.translation(in: nil).y)
            g.setTranslation(.zero, in: nil)
        }
        func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer) -> Bool { true }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        let g = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.moved))
        g.delegate = context.coordinator
        v.addGestureRecognizer(g)
        return v
    }
    func updateUIView(_: UIView, context: Context) { context.coordinator.pan = pan }
}
