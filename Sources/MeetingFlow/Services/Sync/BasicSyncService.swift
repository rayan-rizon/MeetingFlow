import AppKit
import Combine
import Foundation

indirect enum SyncValue: Codable, Equatable, Sendable {
    case string(String), bool(Bool), number(Double), object([String: SyncValue]), array([SyncValue]), null
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode([String: SyncValue].self) { self = .object(v) }
        else { self = .array(try c.decode([SyncValue].self)) }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }
}

struct BasicSyncRecord: Codable, Equatable, Sendable {
    let record_key: String
    let revision: Int
    let payload: [String: SyncValue]
    let deleted: Bool
    var livePayload: [String: SyncValue]? { deleted ? nil : payload }
}

/// Three-way comparison never uses device clocks and never silently overwrites a conflict.
enum BasicSyncDecision: Equatable {
    case acceptRemote, upload, conflict
    static func decide(local: [String: SyncValue]?, base: [String: SyncValue]?, remote: [String: SyncValue]?, remoteWasDeleted: Bool = false, hasBaseline: Bool = false) -> Self {
        if remoteWasDeleted, !hasBaseline, local != nil { return .conflict }
        if local == remote || local == base { return .acceptRemote }
        if remote == base { return .upload }
        return .conflict
    }
}

/// Canonical JSON matches web and Windows, including lowercase UUIDs and non-null context.
enum BasicSyncProfileWire {
    static func payload(for profile: UserProfile) throws -> [String: SyncValue] {
        var value = try JSONDecoder().decode([String: SyncValue].self, from: JSONEncoder().encode(profile))
        value["id"] = .string(profile.id.uuidString.lowercased())
        if value["meetingContext"] == nil || value["meetingContext"] == .null {
            value["meetingContext"] = .object(["goal": .string(""), "agenda": .string(""), "reference": .string(""), "boundaries": .string("")])
        }
        return value
    }
}

@MainActor
final class BasicSyncService: ObservableObject {
    static let shared = BasicSyncService()
    @Published private(set) var status = "Available on Starter, Pro and Premium."
    @Published private(set) var isSyncing = false
    @Published private(set) var lastSyncedAt: Date?
    @Published private(set) var conflictKeys: [String] = []
    var conflictNames: [String] {
        conflicts.values.map { row in
            if case .string(let name) = row.payload["profileName"] { return name }
            return row.record_key.hasPrefix("profile:") ? "Deleted profile" : "Shared preference"
        }.sorted()
    }
    private var userID: String?
    private var baseline: [String: BasicSyncRecord] = [:]
    private var conflicts: [String: BasicSyncRecord] = [:]
    private var observers = Set<AnyCancellable>()
    private var scheduled: Task<Void, Never>?
    private var generation = UUID()
    private var applying = false
    /// The synced data as of the last completed sync. A local trigger that
    /// leaves it unchanged (most UserDefaults writes are caches, not synced
    /// settings) has nothing to upload, so it skips the server round trip.
    private var lastSyncedSnapshot: [String: [String: SyncValue]]?
    static let settingDefaults: [String: SyncValue] = [
        "selectedModel": .string(AppConfig.primaryGeminiModel.rawValue),
        "onboardingMeetingAudioLanguage": .string("English"),
        "highlightKeyLines": .bool(true), "answerReadyChime": .bool(false)
    ]

    private init() {}

    func start(userID: String?) async {
        // Settings are device-global in the legacy app; retain a protected account copy before sign-out resets them.
        if let previous = self.userID { saveLocalSettings(previous) }
        // An account switch invalidates in-flight requests before changing local scope.
        generation = UUID()
        scheduled?.cancel()
        observers.removeAll()
        self.userID = userID
        baseline = [:]; conflicts = [:]; conflictKeys = []; lastSyncedSnapshot = nil
        guard let userID else { status = "Sign in to sync."; return }
        if let bytes = try? Data(contentsOf: stateURL(userID)),
           let opened = try? LocalDataProtection.open(bytes, context: "basic-sync:\(userID)"),
           let saved = try? JSONDecoder().decode([String: BasicSyncRecord].self, from: opened.data) { baseline = saved }
        restoreLocalSettings(userID)
        ProfileManager.shared.objectWillChange
            .sink { [weak self] _ in self?.schedule(localChange: true) }.store(in: &observers)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.schedule(localChange: true) }.store(in: &observers)
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.schedule() }.store(in: &observers)
        SubscriptionService.shared.$subscription.dropFirst()
            .sink { [weak self] _ in self?.schedule() }.store(in: &observers)
        await sync()
    }

    /// `localChange` triggers only matter when the synced data changed;
    /// the others (app activation, plan change) also pull remote edits.
    private func schedule(localChange: Bool = false) {
        guard !applying else { return }
        // A pending full sync must not be downgraded by a later local trigger.
        let localChange = localChange && (scheduled == nil || scheduledIsLocalOnly)
        scheduled?.cancel()
        scheduledIsLocalOnly = localChange
        scheduled = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self else { return }
            self.scheduled = nil
            if let userID = self.userID { self.saveLocalSettings(userID) }
            if localChange, let synced = self.lastSyncedSnapshot, (try? self.snapshot()) == synced { return }
            await self.sync()
        }
    }
    private var scheduledIsLocalOnly = false

    private static func localSettingKey(_ key: String) -> String {
        key
    }

    private func snapshot() throws -> [String: [String: SyncValue]] {
        var result: [String: [String: SyncValue]] = [:]
        for profile in ProfileManager.shared.profiles {
            let payload = try BasicSyncProfileWire.payload(for: profile)
            result["profile:\(profile.id.uuidString.lowercased())"] = payload
        }
        for (key, fallback) in Self.settingDefaults {
            let value: SyncValue
            switch fallback {
            case .bool(let defaultValue): value = .bool(UserDefaults.standard.object(forKey: Self.localSettingKey(key)) as? Bool ?? defaultValue)
            case .string(let defaultValue): value = .string(UserDefaults.standard.string(forKey: Self.localSettingKey(key)) ?? defaultValue)
            default: continue
            }
            result["setting:\(key)"] = ["value": value]
        }
        return result
    }

    func sync() async {
        guard !isSyncing, let userID, SupabaseService.shared.currentUser?.id == userID else { return }
        guard !SubscriptionService.shared.isFreePlan else { status = "Device sync requires an active paid plan."; return }
        isSyncing = true
        let run = generation
        defer { isSyncing = false; if run != generation, self.userID != nil { schedule() } }
        do {
            ProfileManager.shared.flushPendingSave()
            let original = try snapshot()
            let rows = try await SupabaseService.shared.readBasicSync(userID: userID).filter { $0.record_key.hasPrefix("profile:") || Self.settingDefaults[String($0.record_key.dropFirst(8))] != nil }
            guard run == generation, SupabaseService.shared.currentUser?.id == userID else { return }
            ProfileManager.shared.flushPendingSave()
            guard try snapshot() == original else { schedule(); return }
            var local = original
            var remote = Dictionary(uniqueKeysWithValues: rows.map { ($0.record_key, $0) })
            // A fresh install's untouched placeholder must not replace cloud profiles.
            if baseline.isEmpty {
                if rows.contains(where: { $0.record_key.hasPrefix("profile:") && !$0.deleted }),
                   ProfileManager.shared.profiles == [ProfileManager.defaultProfile(scopeID: LocalDataScope.scopeID(for: userID))] {
                    local = local.filter { !$0.key.hasPrefix("profile:") }
                }
                for row in rows where !row.deleted && (row.record_key.hasPrefix("setting:") || local[row.record_key] == nil) {
                    local[row.record_key] = row.payload
                }
            }
            let keys = Set(local.keys).union(baseline.keys).union(remote.keys)
            conflicts = [:]
            for key in keys {
                if BasicSyncDecision.decide(local: local[key], base: baseline[key]?.livePayload, remote: remote[key]?.livePayload, remoteWasDeleted: remote[key]?.deleted ?? false, hasBaseline: baseline[key] != nil) == .conflict,
                   let row = remote[key] { conflicts[key] = row }
            }
            conflictKeys = conflicts.keys.sorted()
            guard conflicts.isEmpty else { status = "Changes on another device need review. Choose which version to keep."; return }
            for key in keys.sorted() {
                if BasicSyncDecision.decide(local: local[key], base: baseline[key]?.livePayload, remote: remote[key]?.livePayload, remoteWasDeleted: remote[key]?.deleted ?? false, hasBaseline: baseline[key] != nil) == .upload {
                    let written = try await SupabaseService.shared.writeBasicSync(
                        userID: userID, key: key, revision: remote[key]?.revision ?? 0, payload: local[key] ?? [:], deleted: local[key] == nil)
                    guard run == generation, SupabaseService.shared.currentUser?.id == userID else { return }
                    remote[key] = written
                    baseline[key] = written
                    try persist(userID)
                }
            }
            // Do not replace edits typed while network writes were in flight.
            ProfileManager.shared.flushPendingSave()
            guard try snapshot() == original else { schedule(); return }
            try apply(remote)
            baseline = remote
            try persist(userID)
            lastSyncedSnapshot = try snapshot()
            status = "Synced across your devices."
            lastSyncedAt = Date()
        } catch {
            guard run == generation else { return }
            status = "Sync paused. Local changes are safe. Retry sync. \(ErrorPresentation.message(for: error, fallback: "Check your connection."))"
        }
    }

    func resolveConflicts(useCloud: Bool) async {
        guard let userID, !isSyncing else { return }
        do {
            if useCloud {
                var current = try snapshot().mapValues { $0 }
                for (key, row) in conflicts { current[key] = row.livePayload }
                var records: [String: BasicSyncRecord] = [:]
                for (key, payload) in current { records[key] = BasicSyncRecord(record_key: key, revision: 0, payload: payload, deleted: false) }
                try apply(records)
            }
            for (key, row) in conflicts { baseline[key] = row }
            try persist(userID)
            conflicts = [:]; conflictKeys = []
            await sync()
        } catch { status = "Could not resolve sync. Local data is safe. Retry." }
    }

    private func apply(_ records: [String: BasicSyncRecord]) throws {
        let profiles = try records.values.filter { $0.record_key.hasPrefix("profile:") && !$0.deleted }.map {
            try JSONDecoder().decode(UserProfile.self, from: JSONEncoder().encode($0.payload))
        }.sorted { $0.id.uuidString < $1.id.uuidString }
        applying = true
        defer { applying = false }
        ProfileManager.shared.applySyncedProfiles(profiles)
        for (key, _) in Self.settingDefaults {
            guard let value = records["setting:\(key)"]?.livePayload?["value"] else { continue }
            switch value {
            case .string(let text):
                if UserDefaults.standard.string(forKey: Self.localSettingKey(key)) != text { UserDefaults.standard.set(text, forKey: Self.localSettingKey(key)) }
            case .bool(let flag):
                if UserDefaults.standard.object(forKey: Self.localSettingKey(key)) as? Bool != flag { UserDefaults.standard.set(flag, forKey: Self.localSettingKey(key)) }
            default: break
            }
        }
    }

    private func saveLocalSettings(_ userID: String) {
        guard let settings = try? snapshot().filter({ $0.key.hasPrefix("setting:") }),
              let data = try? JSONEncoder().encode(settings) else { return }
        try? LocalDataProtection.write(data, to: LocalDataScope.scopedDirectory(for: userID).appendingPathComponent("sync-local-settings.json"), context: "sync-settings:\(userID)")
    }
    private func restoreLocalSettings(_ userID: String) {
        let url = LocalDataScope.scopedDirectory(for: userID).appendingPathComponent("sync-local-settings.json")
        let previousScope = UserDefaults.standard.string(forKey: "basicSyncSettingsScope")
        var settings: [String: [String: SyncValue]]?
        if let bytes = try? Data(contentsOf: url), let opened = try? LocalDataProtection.open(bytes, context: "sync-settings:\(userID)") {
            settings = try? JSONDecoder().decode([String: [String: SyncValue]].self, from: opened.data)
        } else if let previousScope, previousScope != userID {
            settings = Self.settingDefaults.reduce(into: [:]) { result, item in result["setting:\(item.key)"] = ["value": item.value] }
        }
        if let settings { try? apply(settings.mapValues { BasicSyncRecord(record_key: "", revision: 0, payload: $0, deleted: false) }) }
        UserDefaults.standard.set(userID, forKey: "basicSyncSettingsScope")
    }

    private func stateURL(_ userID: String) -> URL {
        LocalDataScope.scopedDirectory(for: userID).appendingPathComponent("basic-sync-state.json")
    }
    private func persist(_ userID: String) throws {
        try LocalDataProtection.write(JSONEncoder().encode(baseline), to: stateURL(userID), context: "basic-sync:\(userID)")
    }
}
