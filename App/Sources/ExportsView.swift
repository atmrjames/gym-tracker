import SwiftUI
import SwiftData
import UIKit
import GymCore
import GymStore

/// Data tab: where the exports go, their status, and the AI hand-off copies.
struct ExportsSection: View {
    /// Opens DataView's file picker (one picker per screen; several on one screen interfere).
    let pick: (DataView.Picking) -> Void
    @Binding var message: String?
    @Environment(\.modelContext) private var context
    @State private var exporter = Exporter.shared
    /// Opens DataView's save screen for a new export file.
    let create: (ExportFile) -> Void
    @State private var confirmCutOver = false
    @State private var confirmOverwrite = false

    var body: some View {
        Section {
            ForEach(ExportFile.allCases) { file in
                Menu {
                    Button("Choose existing file…", systemImage: "doc") { pick(.export(file)) }
                    Button("Create new file…", systemImage: "doc.badge.plus") { create(file) }
                    if exporter.fileNames[file] != nil {
                        Button("Stop exporting this file", systemImage: "xmark", role: .destructive) { exporter.forget(file) }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(file.fileName).foregroundStyle(.primary)
                            Spacer()
                            Text(exporter.fileNames[file] == nil ? "Not set" : "Set").font(.caption).foregroundStyle(.secondary)
                        }
                        Text(file.purpose).font(.caption).foregroundStyle(.secondary)
                        if let problem = exporter.problems[file] {
                            Label(problem, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                        } else if file == .legacy && exporter.fileNames[file] != nil && !exporter.legacyEnabled {
                            Text("Paused until you switch on the cut-over below.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if exporter.legacyBlocked {
                Button("Overwrite WorkoutExport.csv anyway…", systemImage: "arrow.up.doc",
                       role: .destructive) { confirmOverwrite = true }
            }
            Toggle(isOn: Binding(get: { exporter.legacyEnabled }, set: { on in
                if on { confirmCutOver = true } else { exporter.legacyEnabled = false }
            })) {
                VStack(alignment: .leading) {
                    Text("App writes WorkoutExport.csv")
                    Text("Cut-over from FitBod: switch off FitBod's exports first").font(.caption).foregroundStyle(.secondary)
                }
            }
            Menu {
                Button("Choose context log…", systemImage: "doc.text") { pick(.contextLog) }
            } label: {
                LabeledContent("Context log", value: exporter.contextLogName ?? "Not set")
            }
            Button {
                Task { await exporter.exportNow() }
            } label: {
                HStack {
                    Label("Export now", systemImage: "arrow.up.doc")
                    Spacer()
                    if exporter.running { ProgressView() }
                }
            }
            .disabled(!exporter.isSetUp || exporter.running)
            if let message { Text(message).font(.caption).foregroundStyle(.orange) }
        } header: {
            Text("Exports")
        } footer: {
            Text(footer)
        }
        .alert("Overwrite WorkoutExport.csv?", isPresented: $confirmOverwrite) {
            Button("Overwrite", role: .destructive) { Task { await exporter.overwriteLegacy() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Sessions in the file that the app doesn't have will be replaced by the app's history. "
                 + "Your workouts in the app aren't changed.")
        }
        .alert("Cut over from FitBod?", isPresented: $confirmCutOver) {
            Button("Switch on") { exporter.legacyEnabled = true }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The app will keep WorkoutExport.csv up to date, so switch off FitBod's own exports to that file. "
                 + "It's only ever overwritten when the app holds every session already in it.")
        }

        Section("AI hand-off") {
            Button("Copy prompt snippet", systemImage: "text.quote") {
                UIPasteboard.general.string = PromptSnippet.text(equipment: Equipment.gym)
                message = nil
            }
            Button("Copy context pack", systemImage: "doc.on.doc") {
                Task {
                    let texts = try? await ExportBuilder.build(context.container, exportedAt: .now, contextLog: nil,
                                                                                                                       cardio: ActivityLog.shared.cardio)
                    UIPasteboard.general.string = texts?[.context]
                }
            }
        }
    }

    private var footer: String {
        var parts = ["Each file is picked once, then updated after every finished, edited or deleted workout."]
        if let last = exporter.lastExport {
            parts.append("Last export \(last.formatted(date: .abbreviated, time: .shortened)).")
        }
        if let copy = DatedBackups.list().first {
            parts.append("Weekly dated backup copies are in Files › On My iPhone › Gym › Backups (latest \(copy.date.formatted(date: .abbreviated, time: .omitted)), last \(DatedBackups.keepCount) kept).")
        }
        return parts.joined(separator: " ")
    }

    /// First contents of a new file: a header the app recognises as its own.
    static func starter(_ file: ExportFile) -> String {
        switch file {
        case .legacy: FitBod.columns.joined(separator: ",")
        case .history: HistoryCSV.columns.joined(separator: ",") + "\n"
        case .context: ContextPack.title + "\n"
        case .backup: (try? Backup(exportedAt: .now, library: [], workouts: []).json()) ?? ""
        }
    }
}
