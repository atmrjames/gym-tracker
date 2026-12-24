import SwiftUI
import SwiftData
import PhotosUI
import CoreLocation
import GymCore
import GymStore

// Gyms and their equipment, all editable (James, 19 Dec): several gyms, each with its own pieces (the same treadmill
// can be in two), a piece's brand, model and connectivity, how it's loaded (stack, pairs, single weights, plates),
// its setups (the pulley station's high, mid and low pulleys; a bike's resistance settings) and several photos.

extension GymEquipment {
    var orderedPhotos: [GymEquipmentPhoto] { (photos ?? []).sorted { $0.order < $1.order } }
    var orderedSetups: [GymEquipmentSetup] { (setups ?? []).sorted { $0.order < $1.order } }
    var core: Equipment { GymStore.equipment(self) }
    /// The first photo, for its badge.
    var coverImage: UIImage? { orderedPhotos.lazy.compactMap { $0.data.flatMap(UIImage.init(data:)) }.first ?? photo.flatMap(UIImage.init(data:)) }

    /// "10 to 200 kg · 6 setups · 12 exercises"
    var summary: String {
        let e = core
        var parts: [String] = []
        let kg = e.loads
        if let lo = kg.first, let hi = kg.last {
            parts.append(lo == hi ? Fmt.kg(lo) : "\(Fmt.kg(lo)) to \(Fmt.kg(hi))" + (e.effectiveLoading == .pairs ? " pairs" : ""))
        }
        let s = setups?.count ?? 0
        if s > 0 { parts.append("\(s) setup\(s == 1 ? "" : "s")") }
        let x = exercises?.count ?? 0
        parts.append("\(x) exercise\(x == 1 ? "" : "s")")
        return parts.joined(separator: " · ")
    }
}

struct EquipmentBadge: View {
    let item: GymEquipment
    var size: CGFloat = 36
    var body: some View {
        // His own photo of it when there is one (James, 16 Dec), else its symbol.
        if let image = item.coverImage {
            Image(uiImage: image).resizable().scaledToFill()
                .frame(width: size, height: size)
                .clipShape(.rect(cornerRadius: size * 0.28))
        } else {
            Image(systemName: ExerciseIcon.checked(item.symbol))
                .font(.system(size: size * 0.48, weight: .semibold)).foregroundStyle(item.colour)
                .frame(width: size, height: size)
                .background(item.colour.opacity(0.18), in: .rect(cornerRadius: size * 0.28))
        }
    }
}

/// Every gym's equipment, a section per gym, with adding and the gyms page.
struct EquipmentListView: View {
    @Query(sort: [SortDescriptor(\Gym.order), SortDescriptor(\Gym.name)]) private var gyms: [Gym]
    @Query(sort: \GymEquipment.name) private var equipment: [GymEquipment]
    @State private var adding: Gym?
    @State private var addingLoose = false
    @State private var search = ""

    var body: some View {
        let shown = equipment.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)
            || $0.aliases.contains { $0.localizedCaseInsensitiveContains(search) }
            || ($0.setups ?? []).contains { $0.name.localizedCaseInsensitiveContains(search) } }
        List {
            ForEach(gyms) { gym in
                let mine = shown.filter { $0.gym === gym }
                if !mine.isEmpty || search.isEmpty {
                    Section {
                        ForEach(mine) { row($0) }
                        if search.isEmpty {
                            Button("Add equipment", systemImage: "plus") { adding = gym }
                        }
                    } header: {
                        if gyms.count > 1 || !(gym.name == "My gym") { Text(gym.name) }
                    }
                }
            }
            let loose = shown.filter { $0.gym == nil }
            if !loose.isEmpty { Section("No gym") { ForEach(loose) { row($0) } } }
        }
        .searchable(text: $search, prompt: "Equipment or setup")
        .navigationTitle("Equipment")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                // Gyms moved to their own Library tab (James, 20 Dec), so only Add is left here.
                Button("Add equipment", systemImage: "plus") { if let g = gyms.first { adding = g } else { addingLoose = true } }
            }
        }
        .sheet(item: $adding) { gym in EquipmentEditor(item: nil, gym: gym) }
        .sheet(isPresented: $addingLoose) { EquipmentEditor(item: nil, gym: nil) }
    }

    private func row(_ item: GymEquipment) -> some View {
        NavigationLink(value: item) {
            HStack(spacing: 12) {
                EquipmentBadge(item: item)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                    Text(item.kindLabel + " · " + item.summary).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// One piece: details, photos, weights, setups, then the exercises done on it by muscle group.
struct EquipmentDetailView: View {
    /// "0.4 kg per stack kg (about 2.5:1)" / "2 kg per stack kg (1:2)".
    static func ratioText(_ r: Double) -> String {
        let per = PlanParser.format((r * 100).rounded() / 100) + " kg per stack kg"
        return r < 1 ? per + " (about \(PlanParser.format((1 / r * 10).rounded() / 10)):1)" : per + " (1:\(PlanParser.format((r * 10).rounded() / 10)))"
    }
    let item: GymEquipment
    @State private var activity = ActivityLog.shared
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: [SortDescriptor(\Gym.order), SortDescriptor(\Gym.name)]) private var gyms: [Gym]
    @State private var picked: [PhotosPickerItem] = []
    @State private var editing = false
    @State private var setup: GymEquipmentSetup?
    @State private var addingSetup = false
    @State private var bigPhoto: GymEquipmentPhoto?
    @State private var confirmDelete = false

    var body: some View {
        let e = item.core
        let exercises = (item.exercises ?? []).sorted { $0.name < $1.name }
        let groups = Dictionary(grouping: exercises, by: \.muscleGroup)
        List {
            Section {
                HStack(spacing: 16) {
                    EquipmentBadge(item: item, size: 64)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.kindLabel.uppercased()).font(.caption.weight(.heavy)).foregroundStyle(item.colour)
                        Text(item.name).font(.title2.bold()).lineLimit(2).minimumScaleFactor(0.8)
                        Text(item.summary).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
            Section("Details") {
                LabeledContent("Gym", value: item.gym?.name ?? "None")
                LabeledContent("Weights", value: e.effectiveLoading.label)
                if let b = item.brand, !b.isEmpty { LabeledContent("Brand", value: b) }
                if let m = item.model, !m.isEmpty { LabeledContent("Model", value: m) }
                if let c = item.connectivity, !c.isEmpty { LabeledContent("Connects", value: c) }
                if let r = item.forceRatio, abs(r - 1) > 0.01 { LabeledContent("At the handle", value: Self.ratioText(r)) }
                if !item.aliases.isEmpty { LabeledContent("Also known as", value: item.aliases.joined(separator: ", ")) }
            }
            photos
            if !e.loads.isEmpty {
                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 62), spacing: 6)], spacing: 6) {
                        ForEach(e.loads, id: \.self) { kg in
                            Text(Fmt.kg(kg)).font(.caption.monospacedDigit())
                                .frame(maxWidth: .infinity).padding(.vertical, 4)
                                .background(item.colour.opacity(0.15), in: .capsule)
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text(e.effectiveLoading == .pairs ? "Weights (pairs, per hand)" : e.effectiveLoading == .plates ? "Totals the plates make" : "Weights")
                } footer: {
                    if e.effectiveLoading == .plates, let p = e.plateKg {
                        Text("Plates (a pair each): \(p.map(Fmt.kg).joined(separator: ", ")). Bar \(Fmt.kg(e.barKg ?? 0)).")
                    }
                }
            }
            Section {
                ForEach(item.orderedSetups) { s in
                    Button { setup = s } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.name).foregroundStyle(.primary)
                            let bits = [s.accessories.isEmpty ? nil : s.accessories.joined(separator: ", "), s.settings,
                                        s.availableKg.isEmpty ? nil : "\(Fmt.kg(s.availableKg.first!)) to \(Fmt.kg(s.availableKg.last!))"]
                                .compactMap { $0 }.filter { !$0.isEmpty }
                            if !bits.isEmpty { Text(bits.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
                .onMove { from, to in
                    var list = item.orderedSetups
                    list.move(fromOffsets: from, toOffset: to)
                    for (i, s) in list.enumerated() { s.order = i }
                    try? context.save()
                }
                Button("Add setup", systemImage: "plus") { addingSetup = true }
            } header: {
                Text("Setups")
            } footer: {
                Text("Ways of using it: positions, attachments and settings, like the high, mid and low pulleys or a bike's resistance. A setup uses these weights unless it has its own.")
            }
            ForEach(MuscleGroup.allCases.filter { groups[$0] != nil }, id: \.self) { g in
                Section {
                    ForEach(groups[g]!) { x in
                        NavigationLink { ExerciseDetailView(exercise: x) } label: {
                            HStack(spacing: 10) {
                                ExerciseIcon(exercise: x, name: x.name)
                                Text(x.name)
                                Spacer()
                                if let n = activity.usage[x.persistentModelID]?.count, n > 0 {
                                    Text("\(n)×").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } header: {
                    Label(g.label, systemImage: "circle.fill").foregroundStyle(g.colour).font(.subheadline.weight(.semibold))
                }
            }
            if let notes = item.notes, !notes.isEmpty { Section("Notes") { Text(notes) } }
            Section {
                if gyms.count > 1 {
                    Menu {
                        ForEach(gyms.filter { $0 !== item.gym }) { g in
                            Button("Copy to \(g.name)") { copy(to: g) }
                            Button("Move to \(g.name)") { item.gym = g; try? context.save() }
                        }
                    } label: { Label("Copy or move to another gym", systemImage: "arrow.right.square") }
                }
                Button("Delete equipment", systemImage: "trash", role: .destructive) { confirmDelete = true }
            }
        }
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .primaryAction) { Button("Edit") { editing = true } } }
        .sheet(isPresented: $editing) { EquipmentEditor(item: item, gym: item.gym) }
        .sheet(item: $setup) { SetupEditor(item: item, setup: $0) }
        .sheet(isPresented: $addingSetup) { SetupEditor(item: item, setup: nil) }
        .sheet(item: $bigPhoto) { PhotoSheet(photo: $0, item: item) }
        .confirmationDialog("Delete \(item.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                context.delete(item)
                try? context.save()
                dismiss()
            }
        } message: {
            Text("Its setups and photos go too. Exercises and history stay; they just no longer link to it.")
        }
        .onChange(of: picked) { _, new in
            guard !new.isEmpty else { return }
            Task {
                var order = (item.orderedPhotos.last?.order ?? -1) + 1
                for p in new {
                    if let data = try? await p.loadTransferable(type: Data.self), let jpeg = Self.shrink(data) {
                        let photo = GymEquipmentPhoto(data: jpeg, order: order)
                        order += 1
                        context.insert(photo)
                        photo.equipment = item
                    }
                }
                try? context.save()
                picked = []
            }
        }
    }

    /// Several photos (James, 19 Dec): a row of them, tap one for it full size, its setup and caption.
    private var photos: some View {
        Section {
            let list = item.orderedPhotos
            if !list.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(list) { p in
                            if let data = p.data, let image = UIImage(data: data) {
                                Button { bigPhoto = p } label: {
                                    Image(uiImage: image).resizable().scaledToFill().frame(width: 150, height: 150)
                                        .clipShape(.rect(cornerRadius: 12))
                                        .overlay(alignment: .bottomLeading) {
                                            if let tag = p.setupName ?? p.caption {
                                                Text(tag).font(.caption2.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 3)
                                                    .background(.ultraThinMaterial, in: .capsule).padding(6)
                                            }
                                        }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            }
            PhotosPicker(selection: $picked, maxSelectionCount: 10, matching: .images) {
                Label(list.isEmpty ? "Add photos" : "Add more photos", systemImage: "photo.badge.plus")
            }
        } header: { Text("Photos") }
    }

    private func copy(to gym: Gym) {
        let copy = GymStore(context).insert(item.core, into: gym)
        for p in item.orderedPhotos {
            guard let data = p.data else { continue }
            let n = GymEquipmentPhoto(data: data, order: p.order)
            n.setupName = p.setupName; n.caption = p.caption
            context.insert(n)
            n.equipment = copy
        }
        try? context.save()
        try? GymStore(context).relinkEquipment()
        try? context.save()
    }

    /// At most 1200 px on the long side, JPEG: a phone photo is 5 MB or more otherwise.
    static func shrink(_ data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let scale = min(1, 1200 / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            .jpegData(compressionQuality: 0.8)
    }
}

/// One photo full size, with the setup it shows, a caption, and delete.
private struct PhotoSheet: View {
    let photo: GymEquipmentPhoto
    let item: GymEquipment
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var caption = ""

    var body: some View {
        NavigationStack {
            Form {
                if let data = photo.data, let image = UIImage(data: data) {
                    Image(uiImage: image).resizable().scaledToFit().clipShape(.rect(cornerRadius: 12))
                        .listRowInsets(EdgeInsets())
                }
                if !item.orderedSetups.isEmpty {
                    Picker("Shows", selection: Binding(get: { photo.setupName ?? "" }, set: { photo.setupName = $0.isEmpty ? nil : $0 })) {
                        Text("The whole piece").tag("")
                        ForEach(item.orderedSetups) { Text($0.name).tag($0.name) }
                    }
                }
                TextField("Caption", text: $caption)
                Button("Make it the first photo", systemImage: "star") {
                    let others = item.orderedPhotos.filter { $0 !== photo }
                    photo.order = 0
                    for (i, p) in others.enumerated() { p.order = i + 1 }
                }
                Button("Delete photo", systemImage: "trash", role: .destructive) {
                    context.delete(photo)
                    try? context.save()
                    dismiss()
                }
            }
            .navigationTitle(photo.setupName ?? item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        photo.caption = caption.isEmpty ? nil : caption
                        try? context.save()
                        dismiss()
                    }
                }
            }
            .onAppear { caption = photo.caption ?? "" }
        }
    }
}

/// Weights typed as a list: "10, 15, 20" or ranges "3-10, 12.5, 15" (a range counts in whole kg).
enum WeightList {
    static func parse(_ text: String) -> [Double] {
        var out: [Double] = []
        for part in text.split(whereSeparator: { $0 == "," || $0 == ";" }) {
            let t = part.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "kg", with: "").trimmingCharacters(in: .whitespaces)
            let ends = t.split(separator: "-").map { Double($0.trimmingCharacters(in: .whitespaces)) }
            if ends.count == 2, let a = ends[0], let b = ends[1], a < b, b - a <= 500 {
                out += stride(from: a, through: b, by: 1).map { $0 }
            } else if let v = Double(t), v >= 0 {
                out.append(v)
            }
        }
        return Array(Set(out)).sorted()
    }

    static func text(_ kg: [Double]) -> String { kg.map { PlanParser.format($0) }.joined(separator: ", ") }
}

/// Adding or changing a piece: everything about it but its setups and photos (those are on its page).
struct EquipmentEditor: View {
    let item: GymEquipment?
    let gym: Gym?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: [SortDescriptor(\Gym.order), SortDescriptor(\Gym.name)]) private var gyms: [Gym]

    @State private var name = ""
    @State private var kind = EquipmentKind.accessory
    @State private var loading = EquipmentLoading.none
    @State private var weights = ""
    @State private var plates = ""
    @State private var bar = ""
    @State private var brand = ""
    @State private var model = ""
    @State private var connectivity = ""
    @State private var ratio = ""
    @State private var aliases = ""
    @State private var notes = ""
    @State private var gymID: PersistentIdentifier?

    static let connections = ["None", "Bluetooth (FTMS)", "Apple GymKit (NFC)", "Bluetooth heart rate", "Wi-Fi app"]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                    Picker("Type", selection: $kind) {
                        ForEach(EquipmentKind.allCases, id: \.self) { k in Text(Self.label(k)).tag(k) }
                    }
                    if gyms.count > 0 {
                        Picker("Gym", selection: $gymID) {
                            ForEach(gyms) { Text($0.name).tag(Optional($0.persistentModelID)) }
                        }
                    }
                }
                Section {
                    Picker("Weights", selection: $loading) {
                        ForEach(EquipmentLoading.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    if loading == .plates {
                        TextField("Plates, one per pair (e.g. 20, 10, 5, 2.5)", text: $plates).keyboardType(.numbersAndPunctuation)
                        TextField("Bar weight, kg", text: $bar).keyboardType(.decimalPad)
                        Text("Or list the totals below instead.").font(.caption).foregroundStyle(.secondary)
                    }
                    if loading != .none {
                        TextField(loading == .pairs ? "Weight of each, e.g. 3-10, 12.5, 15" : "Weights, e.g. 10, 15, 20", text: $weights, axis: .vertical)
                            .keyboardType(.numbersAndPunctuation)
                    }
                } header: { Text("Weights") } footer: {
                    if loading != .none, !WeightList.parse(weights).isEmpty {
                        Text("\(WeightList.parse(weights).count) weights: \(ContextPack.loads(WeightList.parse(weights))) kg")
                    }
                }
                Section("Details") {
                    TextField("Brand", text: $brand)
                    TextField("Model", text: $model)
                    Picker("Connects", selection: $connectivity) {
                        ForEach(Self.connections + (Self.connections.contains(connectivity) || connectivity.isEmpty ? [] : [connectivity]), id: \.self) {
                            Text($0).tag($0)
                        }
                    }
                    TextField("Also known as (comma between)", text: $aliases)
                    if loading != .none {
                        // Measured at the gym (James, 20 Dec): stack travel against handle or plate travel.
                        LabeledContent("kg at the handle per stack kg") {
                            TextField("1", text: $ratio).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 70)
                        }
                    }
                }
                Section("Notes") { TextField("Notes", text: $notes, axis: .vertical) }
            }
            .navigationTitle(item == nil ? "New equipment" : "Edit \(item!.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty) }
            }
            .onAppear(perform: load)
        }
    }

    static func label(_ k: EquipmentKind) -> String {
        switch k {
        case .weightStack: "Weight stack"
        case .freeWeights: "Free weights"
        case .station: "Station or bench"
        case .cardio: "Cardio machine"
        case .accessory: "Accessory"
        }
    }

    private func load() {
        gymID = (item?.gym ?? gym ?? gyms.first)?.persistentModelID
        guard let item else { connectivity = "None"; return }
        let e = item.core
        name = item.name
        kind = e.kind
        loading = e.effectiveLoading
        weights = WeightList.text(item.availableKg)
        plates = WeightList.text(item.plateKg)
        bar = item.barKg.map { PlanParser.format($0) } ?? ""
        brand = item.brand ?? ""
        model = item.model ?? ""
        connectivity = item.connectivity ?? "None"
        ratio = item.forceRatio.map { PlanParser.format($0) } ?? ""
        aliases = item.aliases.joined(separator: ", ")
        notes = item.notes ?? ""
    }

    private func save() {
        func clean(_ s: String) -> String? { let t = s.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? nil : t }
        let target = gyms.first { $0.persistentModelID == gymID }
        let q = item ?? {
            let n = GymEquipment(name: name, kind: kind.rawValue, availableKg: [], perSide: false)
            context.insert(n)
            return n
        }()
        q.name = name.trimmingCharacters(in: .whitespaces)
        q.kind = kind.rawValue
        q.loadingRaw = loading.rawValue
        q.perSide = loading == .pairs
        q.availableKg = loading == .none ? [] : WeightList.parse(weights)
        q.plateKg = loading == .plates ? WeightList.parse(plates) : []
        q.barKg = loading == .plates ? Double(bar) : nil
        q.brand = clean(brand)
        q.model = clean(model)
        q.connectivity = connectivity == "None" ? nil : clean(connectivity)
        q.forceRatio = Double(ratio.replacingOccurrences(of: ",", with: ".")).flatMap { $0 > 0 && abs($0 - 1) > 0.001 ? $0 : nil }
        q.aliases = aliases.split(separator: ",").compactMap { clean(String($0)) }
        q.notes = clean(notes)
        if let target { q.gym = target }
        try? context.save()
        try? GymStore(context).relinkEquipment()
        try? context.save()
        Exporter.shared.schedule()
        dismiss()
    }
}

/// A setup: its name, accessories, settings, own weights and notes.
struct SetupEditor: View {
    let item: GymEquipment
    let setup: GymEquipmentSetup?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var accessories = ""
    @State private var settings = ""
    @State private var weights = ""
    @State private var notes = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, e.g. High pulley or Level 1-16", text: $name)
                    TextField("Accessories (comma between), e.g. Rope, Lat bar", text: $accessories)
                    TextField("Settings, e.g. Seat 4, resistance 1-16", text: $settings, axis: .vertical)
                }
                Section {
                    TextField("Its own weights (blank: \(item.name)'s)", text: $weights).keyboardType(.numbersAndPunctuation)
                } footer: { Text("Only if this setup has different weights from the rest of \(item.name).") }
                Section("Notes") { TextField("Notes", text: $notes, axis: .vertical) }
                if let setup {
                    Button("Delete setup", systemImage: "trash", role: .destructive) {
                        context.delete(setup)
                        try? context.save()
                        dismiss()
                    }
                }
            }
            .navigationTitle(setup == nil ? "New setup" : setup!.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty) }
            }
            .onAppear {
                guard let setup else { return }
                name = setup.name; accessories = setup.accessories.joined(separator: ", "); settings = setup.settings ?? ""
                weights = WeightList.text(setup.availableKg); notes = setup.notes ?? ""
            }
        }
    }

    private func save() {
        func clean(_ s: String) -> String? { let t = s.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? nil : t }
        let s = setup ?? {
            let n = GymEquipmentSetup(name: name, order: (item.orderedSetups.last?.order ?? -1) + 1)
            context.insert(n)
            n.equipment = item
            return n
        }()
        let old = s.name
        s.name = name.trimmingCharacters(in: .whitespaces)
        s.accessories = accessories.split(separator: ",").compactMap { clean(String($0)) }
        s.settings = clean(settings)
        s.availableKg = WeightList.parse(weights)
        s.notes = clean(notes)
        // A renamed setup keeps its photos and the exercises that name it.
        if setup != nil, old != s.name {
            for p in item.orderedPhotos where p.setupName == old { p.setupName = s.name }
            for x in item.exercises ?? [] where x.equipmentNames.contains(old) {
                x.equipmentNames = x.equipmentNames.map { $0 == old ? s.name : $0 }
            }
        }
        try? context.save()
        try? GymStore(context).relinkEquipment()
        try? context.save()
        Exporter.shared.schedule()
        dismiss()
    }
}

/// The gyms: add, rename, place on the map, copy equipment from another, delete an empty one.
struct GymsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: [SortDescriptor(\Gym.order), SortDescriptor(\Gym.name)]) private var gyms: [Gym]
    @State private var newName = ""
    @State private var asking = false

    var body: some View {
        List {
            Section {
                ForEach(gyms) { g in
                    NavigationLink { GymDetailView(gym: g) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(g.name)
                            Text("\(g.equipment?.count ?? 0) pieces · \(g.workouts?.count ?? 0) workouts" + (g.latitude == nil ? "" : " · placed on the map"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .onMove { from, to in
                    var list = gyms
                    list.move(fromOffsets: from, toOffset: to)
                    for (i, g) in list.enumerated() { g.order = i }
                    try? context.save()
                }
                Button("Add gym", systemImage: "plus") { newName = ""; asking = true }
            } footer: {
                Text("Each gym has its own equipment; the same machine can be in more than one. A workout started near a gym you've placed on the map is filed under it. The first gym is where new equipment goes.")
            }
        }
        .navigationTitle("Gyms")
        .toolbar { EditButton() }
        .alert("New gym", isPresented: $asking) {
            TextField("Name", text: $newName)
            Button("Add") {
                let g = Gym(name: newName.trimmingCharacters(in: .whitespaces))
                g.order = (gyms.map(\.order).max() ?? -1) + 1
                context.insert(g)
                try? context.save()
            }
            .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Cancel", role: .cancel) {}
        }
    }
}

struct GymDetailView: View {
    @Bindable var gym: Gym
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: [SortDescriptor(\Gym.order), SortDescriptor(\Gym.name)]) private var gyms: [Gym]
    @State private var locating = false
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $gym.name)
                TextField("Address or notes", text: Binding(get: { gym.notes ?? "" }, set: { gym.notes = $0.isEmpty ? nil : $0 }), axis: .vertical)
            }
            Section {
                if let lat = gym.latitude, let lon = gym.longitude {
                    LabeledContent("Location", value: String(format: "%.4f, %.4f", lat, lon))
                    Stepper("Counts within \(Int(gym.radiusM ?? 300)) m", value: Binding(get: { gym.radiusM ?? 300 }, set: { gym.radiusM = $0 }),
                            in: 100...2000, step: 100)
                }
                Button(locating ? "Finding you…" : gym.latitude == nil ? "Set to where I am now" : "Move to where I am now", systemImage: "location") {
                    locating = true
                    Task {
                        if let fix = await WorkoutWeather.location() {
                            gym.latitude = fix.coordinate.latitude
                            gym.longitude = fix.coordinate.longitude
                            if gym.radiusM == nil { gym.radiusM = 300 }
                            try? context.save()
                        } else { message = "Couldn't get your location." }
                        locating = false
                    }
                }
                .disabled(locating)
            } header: { Text("Location") } footer: {
                Text(message ?? "Workouts started within this distance are filed under \(gym.name).")
            }
            Section("Equipment") {
                ForEach((gym.equipment ?? []).sorted { $0.name < $1.name }) { q in
                    // A pushed page inside a pushed page: a value link here didn't open (James, 19 Dec).
                    NavigationLink { EquipmentDetailView(item: q) } label: {
                        HStack(spacing: 12) { EquipmentBadge(item: q, size: 30); Text(q.name) }
                    }
                }
                let others = gyms.filter { $0 !== gym && !($0.equipment ?? []).isEmpty }
                if !others.isEmpty {
                    Menu {
                        ForEach(others) { g in
                            Button("Copy everything from \(g.name)") {
                                let store = GymStore(context)
                                let have = Set((gym.equipment ?? []).map { $0.name.lowercased() })
                                for q in g.equipment ?? [] where !have.contains(q.name.lowercased()) { store.insert(q.core, into: gym) }
                                try? context.save()
                                try? store.relinkEquipment()
                                try? context.save()
                            }
                        }
                    } label: { Label("Copy equipment from another gym", systemImage: "square.on.square") }
                }
            }
            if (gym.equipment ?? []).isEmpty && gyms.count > 1 {
                Button("Delete gym", systemImage: "trash", role: .destructive) {
                    context.delete(gym)
                    try? context.save()
                    dismiss()
                }
            }
        }
        .navigationTitle(gym.name)
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { try? context.save(); Exporter.shared.schedule() }
    }
}

extension WorkoutPlace {
    /// The gym a fix is at: the nearest placed gym within its distance (300 m unless set).
    static func gym(near location: CLLocation, in gyms: [Gym]) -> Gym? {
        gyms.compactMap { g -> (Gym, CLLocationDistance)? in
            guard let lat = g.latitude, let lon = g.longitude else { return nil }
            let d = location.distance(from: CLLocation(latitude: lat, longitude: lon))
            return d <= (g.radiusM ?? 300) ? (g, d) : nil
        }.min { $0.1 < $1.1 }?.0
    }
}
