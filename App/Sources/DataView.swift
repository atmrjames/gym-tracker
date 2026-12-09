import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import GymCore
import GymStore

struct DataView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \GymEquipment.name) private var equipment: [GymEquipment]
    @State private var model = ImportModel()
    @State private var picking: Picking = .fitbod
    @State private var showPicker = false
    @State private var counts = (workouts: 0, sets: 0, exercises: 0)
    @State private var exportMessage: String?

    enum Picking: Hashable { case fitbod, library, export(ExportFile), contextLog }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Workouts", value: "\(counts.workouts)")
                    LabeledContent("Sets", value: "\(counts.sets)")
                    LabeledContent("Exercises", value: "\(counts.exercises)")
                }
                Section {
                    Button("Import FitBod history (WorkoutExport.csv)") { picking = .fitbod; showPicker = true }
                    Button("Import exercise library (GymApp_Library_v1.csv)") { picking = .library; showPicker = true }
                    if let progress = model.progress { ProgressView(value: progress) }
                    if let status = model.status { Text(status).font(.callout) }
                    ForEach(model.issues, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                } footer: {
                    Text("Importing again is safe: nothing is duplicated, and corrected FitBod sets update in place.")
                }
                .disabled(model.progress != nil)
                ExportsSection(pick: { picking = $0; showPicker = true }, message: $exportMessage)
                Section("Gym equipment") {
                    ForEach(equipment) { item in
                        VStack(alignment: .leading) {
                            Text(item.name)
                            Text(loads(item)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Data")
            .task { refreshCounts() }
            // The picker's binding is cleared before this runs, so the button's choice is kept in `picking`.
            .fileImporter(isPresented: $showPicker, allowedContentTypes: [.commaSeparatedText, .plainText, .text, .item]) { result in
                let kind = picking
                guard case .success(let url) = result else { return }
                switch kind {
                case .export(let file): exportMessage = Exporter.shared.choose(file, url: url)
                case .contextLog: exportMessage = Exporter.shared.chooseContextLog(url)
                case .fitbod, .library:
                    Task {
                        if kind == .fitbod {
                            await model.importFitBod(from: url, container: context.container)
                        } else {
                            model.importLibrary(from: url, context: context)
                        }
                        refreshCounts()
                        Exporter.shared.schedule()
                    }
                }
            }
        }
    }

    private func loads(_ item: GymEquipment) -> String {
        let exercises = (item.exercises ?? []).count
        let kg = item.availableKg
        let range = kg.isEmpty ? "" : "\(Fmt.kg(kg.first!)) to \(Fmt.kg(kg.last!))\(item.perSide ? " each" : "") · "
        return range + "\(exercises) exercises"
    }

    private func refreshCounts() {
        counts = ((try? context.fetchCount(FetchDescriptor<Workout>())) ?? 0,
                  (try? context.fetchCount(FetchDescriptor<WorkoutSet>())) ?? 0,
                  (try? context.fetchCount(FetchDescriptor<Exercise>())) ?? 0)
    }
}
