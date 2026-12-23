import Foundation
import ImageIO
import Security
import UniformTypeIdentifiers
import SwiftData
import SwiftUI
import GymCore
import GymStore

/// The app's side of the Claude connector (worker/README.md). After each change (with the exports), and on
/// opening: pull Claude's edits and apply them, upload what changed, then fetch plans waiting for Start.
/// The app's store stays the record; the Worker holds a copy for Claude.
@MainActor @Observable
final class CloudSync {
    static let shared = CloudSync()

    private(set) var serverURL: URL?
    private(set) var running = false
    private(set) var lastSync: Date?
    private(set) var problem: String?
    private(set) var progress: String?
    /// Plans Claude saved that the app hasn't imported or dismissed.
    private(set) var plans: [SyncPlanOffer] = []
    /// Claude's edits applied here, newest first (kept for Undo).
    private(set) var edits: [AppliedEdit] = []

    var isSetUp: Bool { serverURL != nil && Keychain.read(Self.keyAccount) != nil }

    struct AppliedEdit: Codable, Identifiable, Equatable {
        var change: SyncChange
        var workoutName: String
        var appliedAt: Date
        var undone = false
        /// The workout as it was, when the edit deleted it, so Undo can put it back.
        var deletedCopy: SyncWorkout?
        var id: Int { change.seq }
    }

    private struct State: Codable {
        var workouts: [String: String] = [:]
        var activities: [String: String] = [:]
        var context: String?
        var library: [String: String]? = [:]
    }

    private static let keyAccount = "cloud.appKey"
    private var container: ModelContainer?
    private var pending: Task<Void, Never>?
    /// A sync was asked for while one was running.
    @ObservationIgnored private var again = false
    private let defaults = UserDefaults.standard
    private static var folder: URL { URL.applicationSupportDirectory }
    private static var stateURL: URL { folder.appending(path: "cloud-sync.json") }
    private static var editsURL: URL { folder.appending(path: "cloud-edits.json") }

    private init() {
        serverURL = defaults.string(forKey: "cloud.url").flatMap(URL.init(string:))
        lastSync = defaults.object(forKey: "cloud.last") as? Date
        if let data = try? Data(contentsOf: Self.editsURL) { edits = (try? JSONDecoder().decode([AppliedEdit].self, from: data)) ?? [] }
        if let data = defaults.data(forKey: "cloud.plans") { plans = (try? JSONDecoder().decode([SyncPlanOffer].self, from: data)) ?? [] }
    }

    func attach(_ container: ModelContainer) { self.container = container }

    // MARK: Setup

    /// Checks the address and key against the server before keeping them. Nil on success, else what went wrong.
    func connect(url text: String, key: String) async -> String? {
        var address = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Plain http only for a server on this Mac (a local test server for the simulator).
        let local = address.hasPrefix("http://127.0.0.1") || address.hasPrefix("http://localhost")
        if !address.hasPrefix("https://") && !local { address = "https://" + address }
        while address.hasSuffix("/") { address.removeLast() }
        if address.hasSuffix("/mcp") { address.removeLast(4) }
        guard let url = URL(string: address), url.host() != nil else { return "That isn't a web address." }
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            _ = try await request("GET", "/api/status", base: url, key: key)
        } catch {
            return error.localizedDescription
        }
        Keychain.save(key, account: Self.keyAccount)
        serverURL = url
        defaults.set(url.absoluteString, forKey: "cloud.url")
        problem = nil
        schedule(after: 0)
        return nil
    }

    /// Forgets the server here (the Worker keeps its copy).
    func disconnect() {
        Keychain.delete(Self.keyAccount)
        serverURL = nil
        defaults.removeObject(forKey: "cloud.url")
        try? FileManager.default.removeItem(at: Self.stateURL)
        plans = []
        defaults.removeObject(forKey: "cloud.plans")
    }

    // MARK: Syncing

    /// Syncs a few seconds after the last change, so a burst of edits uploads once.
    func schedule(after seconds: Double = 5) {
        guard isSetUp else { return }
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            // In a task of its own: cancelling `pending` only stops the wait, never a sync under way. Applying
            // Claude's edit to a calendar day schedules a sync, which used to cancel the one applying it before it
            // could confirm the edit or fetch plans, over and over (James, 20 Dec: a plan not showing).
            Task { await syncNow() }
        }
    }

    func syncNow() async {
        guard let container, isSetUp else { return }
        // Asked for during a sync: run once more after it, for what changed meanwhile.
        guard !running else { again = true; return }
        running = true
        again = false
        defer {
            running = false; progress = nil
            if again { again = false; schedule() }
        }
        // Each step on its own, so one failing step can't stop the others (defence in depth after a
        // plan went missing on 20 Dec). Plans come first: they're what James is waiting for.
        var problems: [String] = []
        func step(_ name: String, _ work: () async throws -> Void) async {
            do { try await work() } catch { problems.append("\(name): \(error.localizedDescription)") }
        }
        var changed = false
        await step("Plans") { try await fetchPlans() }
        await step("Claude's edits") { changed = try await pullEdits(container) }
        await step("Workouts") { try await uploadWorkouts(container) }
        await step("Health activities") { try await uploadActivities() }
        await step("Library") { try await uploadLibrary(container) }
        await step("Context") { try await uploadContext(container) }
        if problems.isEmpty {
            lastSync = .now
            defaults.set(lastSync, forKey: "cloud.last")
        }
        problem = problems.isEmpty ? nil : problems.joined(separator: "\n")
        if changed {
            Exporter.shared.schedule()
            await ActivityLog.shared.refresh(container, force: true)
        }
    }

    /// Claude's edits, in order. Returns true if any changed the store.
    private func pullEdits(_ container: ModelContainer) async throws -> Bool {
        struct Page: Decodable { var changes: [SyncChange] }
        let page = try JSONDecoder().decode(Page.self, from: try await request("GET", "/api/changes?v=2&swims=1"))
        guard !page.changes.isEmpty else { return false }
        progress = "Applying \(page.changes.count) edit\(page.changes.count == 1 ? "" : "s") from Claude"
        var applied: [AppliedEdit] = []
        var failure: Error?, upTo: Int?
        for change in page.changes {
          do {
            if change.target == .swimPlan || change.target == .swimLog {
                if SwimStore.shared.apply(change) { applied.append(AppliedEdit(change: change, workoutName: "Swim", appliedAt: .now)) }
                upTo = change.seq
                continue
            }
            // Days on the calendar and settings live outside the store.
            if change.isLibrary, change.target == .day || change.target == .setting {
                if applyOutsideStore(change) {
                    applied.append(AppliedEdit(change: change, workoutName: change.target == .day ? "Calendar" : "Settings", appliedAt: .now))
                }
                upTo = change.seq
                continue
            }
            let (result, name, copy) = try await Background.write(container) { context in
                let store = GymStore(context)
                let name = change.isLibrary ? store.libraryName(change) : UUID(uuidString: change.workoutUid).flatMap { try? store.workout(uid: $0)?.name } ?? ""
                var copy: SyncWorkout?
                let result = try store.apply(change) { copy = $0 }
                return (result, name, copy)
            }
            if result == .needsRestore {
                let doc = try JSONDecoder().decode(SyncWorkout.self, from: try await request("GET", "/api/workouts/\(change.workoutUid)"))
                try await Background.write(container) { try GymStore($0).restore(doc) }
            }
            if result != .skipped {
                applied.append(AppliedEdit(change: change, workoutName: name.isEmpty ? (copy?.name ?? "") : name, appliedAt: .now, deletedCopy: copy))
            }
            upTo = change.seq
          } catch {
            // Keep what applied; the failing edit and those after it are tried again next sync.
            failure = error
            break
          }
        }
        for edit in applied where !edit.change.isLibrary { noteUpdate(edit.change.workoutUid) }
        if let upTo { _ = try await request("POST", "/api/changes/ack", body: ["upTo": upTo]) }
        edits = Array((applied.reversed() + edits).prefix(100))
        saveEdits()
        if let failure { throw failure }
        return !applied.isEmpty
    }

    private func uploadWorkouts(_ container: ModelContainer) async throws {
        var state = loadState()
        let previous = state.workouts
        // Fingerprinting every workout is done in the background too: it paused the app a few seconds after opening.
        let plan = try await Background.run(container) { context in
            SyncPlan(items: try GymStore(context).records().map { SyncWorkout($0) }, uid: \.uid, fingerprint: \.fingerprint, previous: previous)
        }
        let all = plan.upload + plan.deleted.map { SyncWorkout(deleted: $0) }
        guard !all.isEmpty else { return }
        // Pages of 50 keep each request inside the free plan's CPU limit (the first upload is ~840 workouts).
        for start in stride(from: 0, to: all.count, by: 50) {
            let page = Array(all[start..<min(start + 50, all.count)])
            progress = all.count > 50 ? "Uploading workouts \(min(start + 50, all.count)) of \(all.count)" : "Uploading workouts"
            _ = try await request("PUT", "/api/workouts", body: ["workouts": page])
            for doc in page {
                if doc.deleted == true { state.workouts[doc.uid] = nil } else { state.workouts[doc.uid] = plan.fingerprints[doc.uid] }
            }
            saveState(state)
        }
    }

    /// A day planned on the calendar, or a setting. False when there's nothing to do.
    private func applyOutsideStore(_ change: SyncChange) -> Bool {
        let value: JSONValue? = change.op == .delete ? nil : change.op == .insert ? change.after?["doc"]?.object?[change.target == .day ? "plan" : "value"]
            : change.after?[change.target == .day ? "plan" : "value"]
        switch change.target {
        case .day:
            guard let date = DayPlan.date(fromKey: change.targetKey) else { return false }
            if change.op == .delete { PlanStore.shared.set(nil, for: date); PlanStore.shared.setNote(nil, for: date); return true }
            // A note on the day (Claude, 19 Dec), with or without a plan.
            let fields = change.op == .insert ? change.after?["doc"]?.object : change.after
            if let note = fields?["note"] { PlanStore.shared.setNote(note.string, for: date) }
            if fields?["plan"] != nil {
                if fields?["plan"]?.string == nil { PlanStore.shared.set(nil, for: date) }
                else if let plan = value?.string.flatMap(DayPlan.init(rawValue:)) { PlanStore.shared.set(plan, for: date) }
                else { return false }
            } else if fields?["note"] == nil { return false }
        case .setting:
            if change.targetKey == "weeklySetTargets" {
                // {"sideDelts": [8, 10]}; null clears them (Claude, 20 Dec).
                if let v = value, v != .null, let data = try? JSONEncoder().encode(v) {
                    defaults.set(String(data: data, encoding: .utf8), forKey: change.targetKey)
                } else { defaults.removeObject(forKey: change.targetKey) }
                Exporter.shared.schedule()
                return true
            }
            guard change.targetKey == "stretches.auto", let b = value?.bool else { return false }
            defaults.set(b, forKey: change.targetKey)
        default: return false
        }
        return true
    }

    /// Exercises, equipment, planned days and settings, for Claude to read and change (James, 18 Dec).
    private func uploadLibrary(_ container: ModelContainer) async throws {
        var items = try await Background.run(container) { try GymStore($0).libraryItems() }
        // Equipment photos, small, so Claude can look at a setup (Claude's review, 19 Dec). Sent once each: the
        // upload only sends what changed.
        items += try await Background.run(container) { ctx in
            try ctx.fetch(FetchDescriptor<GymEquipmentPhoto>()).compactMap { p -> SyncLibraryItem? in
                guard let e = p.equipment, let data = p.data, let jpeg = PhotoThumb.base64(data, id: p.uid) else { return nil }
                var doc: [String: JSONValue] = ["equipment": .string(e.uid.uuidString), "equipmentName": .string(e.name),
                                                "order": .number(Double(p.order)), "jpeg": .string(jpeg)]
                if let s = p.setupName { doc["setupName"] = .string(s) }
                if let c = p.caption { doc["caption"] = .string(c) }
                if let t = p.takenAt { doc["takenAt"] = .string(String(SyncDate.string(t)!.prefix(10))) }
                return SyncLibraryItem(kind: "photo", key: p.uid.uuidString, doc: doc)
            }
        }
        let plans = PlanStore.load(), notes = PlanStore.loadNotes()
        for day in Set(plans.keys).union(notes.keys) {
            var doc: [String: JSONValue] = [:]
            if let p = plans[day] { doc["plan"] = .string(p.rawValue) }
            if let n = notes[day] { doc["note"] = .string(n) }
            items.append(SyncLibraryItem(kind: "day", key: day, doc: doc))
        }
        items.append(SyncLibraryItem(kind: "setting", key: "stretches.auto",
                                     doc: ["value": .bool(defaults.object(forKey: "stretches.auto") as? Bool ?? true)]))
        // Weight, HRV, resting HR and sleep per day, when Health is connected (Claude, 20 Dec).
        if ActivityLog.shared.cardio != nil { items += await DailyHealth.items() }  // never waits on the Health prompt
        let targets = defaults.string(forKey: "weeklySetTargets").flatMap { try? JSONDecoder().decode(JSONValue.self, from: Data($0.utf8)) }
        items.append(SyncLibraryItem(kind: "setting", key: "weeklySetTargets", doc: ["value": targets ?? .null]))
        if defaults.bool(forKey: "cloud.swims") {
            let swims = SwimStore.shared.book
            items += swims.plans.map(\.syncItem) + swims.logs.map { $0.syncItem() }
        }
        var state = loadState()
        let plan = SyncPlan(items: items, uid: \.uid, fingerprint: \.fingerprint, previous: state.library ?? [:])
        let all = plan.upload + plan.deleted.map { SyncLibraryItem(deleted: $0) }
        guard !all.isEmpty else { return }
        // Photos (about 100 KB each) go ten to a request; the rest 500 at a time.
        let photos = all.filter { $0.kind == "photo" }, rest = all.filter { $0.kind != "photo" }
        let pages = stride(from: 0, to: rest.count, by: 500).map { Array(rest[$0..<min($0 + 500, rest.count)]) }
            + stride(from: 0, to: photos.count, by: 10).map { Array(photos[$0..<min($0 + 10, photos.count)]) }
        for page in pages {
            _ = try await request("PUT", "/api/library", body: ["items": page])
            var done = state.library ?? [:]
            for item in page { done[item.uid] = item.deleted == true ? nil : plan.fingerprints[item.uid] }
            state.library = done
            saveState(state)
        }
    }

    private func uploadActivities() async throws {
        guard let health = ActivityLog.shared.cardio else { return }
        var state = loadState()
        let previous = state.activities
        let plan = await Task.detached {
            SyncPlan(items: health.map { SyncActivity($0) }, uid: \.uid, fingerprint: \.fingerprint, previous: previous)
        }.value
        let all = plan.upload + plan.deleted.map { SyncActivity(deleted: $0) }
        for start in stride(from: 0, to: all.count, by: 200) {
            let page = Array(all[start..<min(start + 200, all.count)])
            _ = try await request("PUT", "/api/activities", body: ["activities": page])
            for doc in page {
                if doc.deleted == true { state.activities[doc.uid] = nil } else { state.activities[doc.uid] = plan.fingerprints[doc.uid] }
            }
            saveState(state)
        }
    }

    private func uploadContext(_ container: ModelContainer) async throws {
        let markdown = try await ExportBuilder.context(container, contextLog: await Exporter.shared.contextLogInfo(),
                                                       cardio: ActivityLog.shared.cardio)
        // The pack carries the time it was made, which changes every time: compare without that line.
        let fingerprint = await Task.detached {
            SyncFingerprint.of(markdown.split(separator: "\n").filter { !$0.hasPrefix("- Generated:") }.joined(separator: "\n"))
        }.value
        var state = loadState()
        guard state.context != fingerprint else { return }
        _ = try await request("PUT", "/api/context", body: ["markdown": markdown])
        state.context = fingerprint
        saveState(state)
    }

    private func fetchPlans() async throws {
        struct Page: Decodable { var plans: [SyncPlanOffer]; var swims: Bool? }
        let page = try JSONDecoder().decode(Page.self, from: try await request("GET", "/api/plans"))
        plans = page.plans
        // A server from before swims refuses them, and the rest of the library with them.
        defaults.set(page.swims == true, forKey: "cloud.swims")
        defaults.set(try? JSONEncoder().encode(plans), forKey: "cloud.plans")
        updatePlanned()
    }

    /// Claude can change a plan after it's been opened here (James, 18 Dec): a plan saved again under the PlanID of
    /// a workout still planned here replaces it, without asking. Once started, the workout is his: the new version
    /// is turned down, which Claude sees in list_plans.
    private func updatePlanned() {
        guard let container else { return }
        let context = container.mainContext
        for offer in plans {
            let id = offer.planId
            var d = FetchDescriptor<Workout>(predicate: #Predicate { $0.planID == id })
            d.fetchLimit = 1
            guard let existing = try? context.fetch(d).first else { continue }
            guard existing.statusRaw == WorkoutStatus.planned.rawValue else { mark(planID: id, "dismissed"); continue }
            // Shown as a quiet line on the plan card, not an alert (James, 18 Dec).
            if PlanLoader.handle(PendingPlan(text: offer.csv, cloudPlanID: id, quiet: true), router: AppRouter.shared, context) {
                noteUpdate(id)
            }
        }
    }

    /// When Claude last changed a planned workout, by its PlanID or workout uid, for the plan card's "Updated" line.
    private(set) var updates: [String: Date] = (UserDefaults.standard.dictionary(forKey: "cloud.updates") as? [String: Date]) ?? [:]

    private func noteUpdate(_ key: String) {
        updates[key] = .now
        let cutoff = Date.now.addingTimeInterval(-14 * 86_400)
        updates = updates.filter { $0.value > cutoff }
        defaults.set(updates, forKey: "cloud.updates")
    }

    /// When Claude last changed this planned workout, if it has.
    func updatedAt(_ w: Workout) -> Date? {
        [w.planID.flatMap { updates[$0] }, updates[w.uid.uuidString]].compactMap { $0 }.max()
    }

    // MARK: Plans

    /// The plan to offer at Start today: one for today, else one with no date.
    func planForToday() -> SyncPlanOffer? {
        let today = SyncDate.string(.now)!.prefix(10)
        return plans.first { $0.workoutDate == String(today) } ?? plans.first { $0.workoutDate == nil }
    }

    /// The next plan to show on Home (James, 16 Dec): today's, else the soonest dated one from today on, else an
    /// undated one. Past-dated plans are left for Start's own offer logic.
    func nextPlan() -> SyncPlanOffer? {
        let today = String(SyncDate.string(.now)!.prefix(10))
        if let p = plans.first(where: { $0.workoutDate == today }) { return p }
        if let p = plans.filter({ ($0.workoutDate ?? "") > today }).min(by: { $0.workoutDate! < $1.workoutDate! }) { return p }
        return plans.first { $0.workoutDate == nil }
    }

    /// The plan was imported (or dismissed) here: the Worker stops offering it.
    func mark(planID: String, _ status: String) {
        plans.removeAll { $0.planId == planID }
        defaults.set(try? JSONEncoder().encode(plans), forKey: "cloud.plans")
        Task { _ = try? await request("POST", "/api/plans/\(planID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? planID)", body: ["status": status]) }
    }

    // MARK: Undo

    /// Reverses one of Claude's edits here; the next sync uploads the result.
    func undo(_ edit: AppliedEdit) async -> String? {
        guard let container, !edit.undone else { return nil }
        let inverse = edit.change.inverse
        if inverse.target == .swimPlan || inverse.target == .swimLog {
            guard SwimStore.shared.apply(inverse) else { return "That swim or plan has changed since." }
            if let i = edits.firstIndex(of: edit) { edits[i].undone = true }
            saveEdits()
            return nil
        }
        if inverse.isLibrary, inverse.target == .day || inverse.target == .setting {
            guard applyOutsideStore(inverse) else { return "That's no longer here." }
            if let i = edits.firstIndex(of: edit) { edits[i].undone = true }
            saveEdits()
            schedule()
            return nil
        }
        do {
            let result = try await Background.write(container) { try GymStore($0).apply(inverse) }
            if result == .needsRestore {
                guard let copy = edit.deletedCopy else { return "This workout can't be put back here." }
                try await Background.write(container) { try GymStore($0).restore(copy) }
            } else if result == .skipped {
                return "That set or workout is no longer here."
            }
        } catch {
            return error.localizedDescription
        }
        if let i = edits.firstIndex(of: edit) { edits[i].undone = true }
        saveEdits()
        Exporter.shared.schedule()
        await ActivityLog.shared.refresh(container, force: true)
        return nil
    }

    // MARK: Plumbing

    private func loadState() -> State {
        (try? Data(contentsOf: Self.stateURL)).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
    }

    private func saveState(_ state: State) {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(state).write(to: Self.stateURL, options: .atomic)
    }

    private func saveEdits() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(edits).write(to: Self.editsURL, options: .atomic)
    }

    struct ServerError: LocalizedError {
        var errorDescription: String?
    }

    private func request(_ method: String, _ path: String, body: (any Encodable)? = nil,
                         base: URL? = nil, key: String? = nil) async throws -> Data {
        guard let base = base ?? serverURL, let key = key ?? Keychain.read(Self.keyAccount) else {
            throw ServerError(errorDescription: "Not connected to Claude.")
        }
        var r = URLRequest(url: URL(string: base.absoluteString + path)!)
        r.httpMethod = method
        r.timeoutInterval = 60
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONEncoder().encode(AnyEncodable(body))
        }
        let (data, response) = try await URLSession.shared.data(for: r)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            struct Failure: Decodable { var error: String }
            let message = (try? JSONDecoder().decode(Failure.self, from: data))?.error ?? "HTTP \(status)"
            throw ServerError(errorDescription: status == 401 ? "The server refused the app key. Check it in Settings › Claude." : message)
        }
        return data
    }
}

private struct AnyEncodable: Encodable {
    let value: any Encodable
    init(_ value: any Encodable) { self.value = value }
    func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }
}

/// The app key lives in the Keychain, this device only.
enum Keychain {
    private static let service = "com.atmrjames.gymtracker.cloud"

    static func save(_ value: String, account: String) {
        delete(account)
        let item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account,
            kSecValueData as String: Data(value.utf8), kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        SecItemAdd(item as CFDictionary, nil)
    }

    static func read(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account,
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(_ account: String) {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                       kSecAttrAccount as String: account] as CFDictionary)
    }
}

// MARK: Settings

struct ClaudeSection: View {
    @State private var sync = CloudSync.shared
    @State private var address = ""
    @State private var key = ""
    @State private var message: String?
    @State private var connecting = false

    var body: some View {
        Section {
            if sync.isSetUp {
                LabeledContent("Server", value: sync.serverURL?.host() ?? "")
                if let progress = sync.progress {
                    HStack { Text(progress); Spacer(); ProgressView() }
                } else if let last = sync.lastSync {
                    LabeledContent("Last sync", value: last.formatted(.relative(presentation: .named)))
                }
                if let problem = sync.problem { Text(problem).font(.caption).foregroundStyle(.orange) }
                Button("Sync now") { Task { await sync.syncNow() } }.disabled(sync.running)
                if !sync.edits.isEmpty {
                    NavigationLink { ClaudeEditsView() } label: { LabeledContent("Edits from Claude", value: "\(sync.edits.count)") }
                }
                Button("Disconnect", role: .destructive) { sync.disconnect() }
            } else {
                TextField("Server address", text: $address)
                    .textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("App key", text: $key)
                Button {
                    connecting = true
                    Task {
                        message = await sync.connect(url: address, key: key)
                        connecting = false
                        if message == nil { key = "" }
                    }
                } label: {
                    HStack { Text("Connect"); if connecting { Spacer(); ProgressView() } }
                }
                .disabled(address.isEmpty || key.isEmpty || connecting)
                if let message { Text(message).font(.caption).foregroundStyle(.orange) }
            }
        } header: {
            Text("Claude")
        } footer: {
            Text("Keeps a copy of your workouts, Health activities and context pack on your own server, so Claude can read them, send plans (Start offers today's) and fix logged sets. Every edit Claude makes is listed here and can be undone. The OneDrive exports carry on as before.")
        }
    }
}

struct ClaudeEditsView: View {
    @State private var sync = CloudSync.shared
    @State private var message: String?

    var body: some View {
        List {
            if let message { Text(message).foregroundStyle(.orange) }
            ForEach(sync.edits) { edit in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(edit.workoutName.isEmpty ? "Workout" : edit.workoutName).font(.headline)
                        Spacer()
                        Text(edit.appliedAt, format: .dateTime.day().month().hour().minute()).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(edit.change.summary).font(.callout)
                    if let reason = edit.change.reason, !reason.isEmpty { Text(reason).font(.caption).foregroundStyle(.secondary) }
                    if edit.undone {
                        Text("Undone").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Button("Undo") { Task { message = await sync.undo(edit) } }.font(.callout).buttonStyle(.borderless)
                    }
                }
            }
        }
        .navigationTitle("Edits from Claude")
    }
}


/// An equipment photo as a small JPEG for the server: 768 px on its long side, kept in Caches so it's made once.
enum PhotoThumb {
    nonisolated static func base64(_ data: Data, id: UUID) -> String? {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("claude-photos", isDirectory: true)
        let file = dir.appendingPathComponent("\(id.uuidString)-\(data.count).jpg")
        if let cached = try? Data(contentsOf: file) { return cached.base64EncodedString() }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 768,
              ] as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.6] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? (out as Data).write(to: file)
        return (out as Data).base64EncodedString()
    }
}
