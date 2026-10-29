import AppKit
import Combine
import Foundation
import PDFKit
#if canImport(MeetingFlowCore)
import MeetingFlowCore
#endif

/// One file the user attached to a profile, as text.
struct ReferenceDocumentFile: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var text: String
    var addedAt = Date()
}

enum ReferenceDocumentError: LocalizedError {
    case limitReached(Int)
    case unreadable(String)
    case empty(String)

    var errorDescription: String? {
        switch self {
        case .limitReached(let limit): return "A profile can hold up to \(limit) documents. Remove one first."
        case .unreadable(let name): return "Couldn't read \(name). Try a PDF, Word, text or Markdown file."
        case .empty(let name): return "\(name) has no text to read. A scanned PDF needs text recognition first."
        }
    }
}

/// Reference documents for the active profile: price sheets, product briefs,
/// notes. Text is extracted on this Mac and stored encrypted next to the
/// profiles; each answer gets only the few passages its question is about
/// (`reference_documents.rs` in the shared core).
///
/// To find passages that answer a question in other words or another language,
/// each passage is embedded once through the proxy (voyage-4-lite): that sends
/// the document text to the embedding provider at indexing time. The vectors
/// are stored encrypted beside the documents. Until indexing finishes, or if it
/// fails, search runs on words alone and nothing else changes.
@MainActor
final class ReferenceDocumentStore: ObservableObject {
    static let shared = ReferenceDocumentStore()

    enum IndexingState: Equatable {
        case idle
        case indexing(done: Int, total: Int)
        /// Words-only search until the next attempt (next launch, document
        /// change or meeting start).
        case failed
    }

    @Published private(set) var documents: [ReferenceDocumentFile] = []
    @Published private(set) var indexing: IndexingState = .idle

    #if canImport(MeetingFlowCore)
    /// The searchable passages of `documents`; nil when there are none.
    private(set) var library: ReferenceLibrary?
    #endif

    /// Stored chunk vectors (chunk key → base64 float32) for `vectorModel`.
    private var vectors: [String: String] = [:]
    private var indexTask: Task<Void, Never>?
    private var loadedKey = ""
    private var cancellable: AnyCancellable?

    /// Embedding batches sent at once while indexing.
    private static let indexingConcurrency = 3

    /// True when at least one passage has a vector, so a question's own vector
    /// is worth fetching.
    var isSemanticallyIndexed: Bool {
        #if canImport(MeetingFlowCore)
        (library?.indexedCount() ?? 0) > 0
        #else
        false
        #endif
    }

    nonisolated static var maxDocuments: Int {
        #if canImport(MeetingFlowCore)
        Int(MeetingFlowCore.maxReferenceDocuments())
        #else
        5
        #endif
    }

    private init() {
        cancellable = ProfileManager.shared.$activeProfile
            .map(\.id)
            .removeDuplicates()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reloadForActiveProfile() }
            }
        reloadForActiveProfile()
    }

    /// Loads the active profile's documents when the profile or account changed.
    func reloadForActiveProfile() {
        let profileID = ProfileManager.shared.activeProfile.id
        let scopeID = ProfileManager.shared.scopeID
        let key = "\(scopeID)/\(profileID.uuidString)"
        guard key != loadedKey else { return }
        loadedKey = key
        indexTask?.cancel()
        documents = Self.load(scopeID: scopeID, profileID: profileID)
        vectors = Self.loadVectors(scopeID: scopeID, profileID: profileID)
        rebuildLibrary()
    }

    /// Indexes whatever is missing — after a failure, or for documents added
    /// before semantic search existed. Called when a meeting starts.
    func resumeIndexingIfNeeded() {
        guard indexTask == nil else { return }
        scheduleIndexing()
    }

    /// Reads `url`, keeps its text and saves it with the active profile.
    @discardableResult
    func add(contentsOf url: URL) throws -> ReferenceDocumentFile {
        guard documents.count < Self.maxDocuments else {
            throw ReferenceDocumentError.limitReached(Self.maxDocuments)
        }
        let name = url.lastPathComponent
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let text = Self.cleaned(try Self.extractText(from: url))
        guard !text.isEmpty else { throw ReferenceDocumentError.empty(name) }
        let document = ReferenceDocumentFile(name: name, text: text)
        documents.append(document)
        persistAndRebuild()
        return document
    }

    func remove(id: UUID) {
        documents.removeAll { $0.id == id }
        persistAndRebuild()
    }

    /// Removes a deleted profile's files.
    nonisolated static func deleteDocuments(scopeID: String, profileID: UUID) {
        try? FileManager.default.removeItem(at: fileURL(scopeID: scopeID, profileID: profileID))
        try? FileManager.default.removeItem(at: vectorsURL(scopeID: scopeID, profileID: profileID))
    }

    #if DEBUG
    /// Replaces the active profile's documents with `texts` (name → text).
    func setForTesting(_ texts: [(String, String)]) {
        documents = texts.map { ReferenceDocumentFile(name: $0.0, text: Self.cleaned($0.1)) }
        persistAndRebuild()
    }
    #endif

    // MARK: - Text extraction

    nonisolated static func extractText(from url: URL) throws -> String {
        let name = url.lastPathComponent
        switch url.pathExtension.lowercased() {
        case "pdf":
            guard let pdf = PDFDocument(url: url) else { throw ReferenceDocumentError.unreadable(name) }
            return (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n\n")
        case "docx", "doc", "rtf", "odt":
            guard let attributed = try? NSAttributedString(url: url, options: [:], documentAttributes: nil) else {
                throw ReferenceDocumentError.unreadable(name)
            }
            return attributed.string
        default:
            if let text = try? String(contentsOf: url, encoding: .utf8) { return text }
            if let text = try? String(contentsOf: url, encoding: .isoLatin1) { return text }
            throw ReferenceDocumentError.unreadable(name)
        }
    }

    nonisolated static func cleaned(_ text: String) -> String {
        #if canImport(MeetingFlowCore)
        MeetingFlowCore.cleanReferenceText(text: text)
        #else
        text.trimmingCharacters(in: .whitespacesAndNewlines)
        #endif
    }

    // MARK: - Storage

    private func persistAndRebuild() {
        let snapshot = documents
        let scopeID = ProfileManager.shared.scopeID
        let profileID = ProfileManager.shared.activeProfile.id
        do {
            let url = Self.fileURL(scopeID: scopeID, profileID: profileID)
            if snapshot.isEmpty {
                try? FileManager.default.removeItem(at: url)
            } else {
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try LocalDataProtection.write(
                    try JSONEncoder().encode(snapshot), to: url,
                    context: Self.context(scopeID: scopeID, profileID: profileID))
            }
        } catch {
            AppLogger.app.error("Failed to save reference documents: \(error.localizedDescription)")
        }
        rebuildLibrary()
        // Answers cached before the change were grounded in the old documents.
        Task { await ResponseCache.shared.clearAll() }
    }

    private func rebuildLibrary(thenIndex: Bool = true) {
        #if canImport(MeetingFlowCore)
        library = documents.isEmpty ? nil : ReferenceLibrary.withVectors(
            documents: documents.map { ReferenceDocument(name: $0.name, text: $0.text) },
            vectors: vectors.map { ReferenceChunkVector(key: $0.key, vectorBase64: $0.value) })
        #endif
        if thenIndex { scheduleIndexing() }
    }

    // MARK: - Indexing

    /// Embeds every chunk that has no stored vector, a few batches at a time,
    /// saving after each so an interrupted run resumes where it stopped.
    private func scheduleIndexing() {
        indexTask?.cancel()
        indexTask = nil
        #if canImport(MeetingFlowCore)
        guard let library else {
            indexing = .idle
            return
        }
        let chunks = library.chunks()
        let live = Set(chunks.map(\.key))
        if vectors.keys.contains(where: { !live.contains($0) }) {
            vectors = vectors.filter { live.contains($0.key) }
            persistVectors()
        }
        let missing = chunks.filter { vectors[$0.key] == nil }
        guard !missing.isEmpty else {
            indexing = .idle
            return
        }
        let batchSize = Int(MeetingFlowCore.referenceEmbeddingBatch())
        // Plain strings: the generated `ReferenceChunk` is not Sendable.
        let batches: [[EmbeddingInput]] = stride(from: 0, to: missing.count, by: batchSize).map {
            missing[$0..<min($0 + batchSize, missing.count)].map { EmbeddingInput(key: $0.key, text: $0.text) }
        }
        let total = missing.count
        let key = loadedKey
        indexing = .indexing(done: 0, total: total)
        indexTask = Task { [weak self] in
            var done = 0
            var failed = false
            for wave in stride(from: 0, to: batches.count, by: Self.indexingConcurrency) {
                let slice = batches[wave..<min(wave + Self.indexingConcurrency, batches.count)]
                let results = await withTaskGroup(of: [(String, String)]?.self) { group in
                    for batch in slice {
                        group.addTask { await Self.embed(batch) }
                    }
                    var collected: [[(String, String)]?] = []
                    for await result in group { collected.append(result) }
                    return collected
                }
                guard let self, !Task.isCancelled, self.loadedKey == key else { return }
                for result in results {
                    guard let result else { failed = true; continue }
                    for (chunkKey, vector) in result { self.vectors[chunkKey] = vector }
                    done += result.count
                }
                self.persistVectors()
                self.indexing = .indexing(done: done, total: total)
                if failed { break }
            }
            guard let self, !Task.isCancelled, self.loadedKey == key else { return }
            AppLogger.app.info("RETRIEVAL indexed \(done, privacy: .public)/\(total, privacy: .public) chunks failed=\(failed, privacy: .public)")
            self.indexing = failed ? .failed : .idle
            self.indexTask = nil
            self.rebuildLibrary(thenIndex: false)
            // Answers cached before indexing were grounded in words-only passages.
            if done > 0 { Task { await ResponseCache.shared.clearAll() } }
        }
        #endif
    }

    private struct EmbeddingInput: Sendable {
        let key: String
        let text: String
    }

    #if canImport(MeetingFlowCore)
    /// One metered embedding request; nil when it failed.
    private static func embed(_ batch: [EmbeddingInput]) async -> [(String, String)]? {
        let metered = await MainActor.run { SubscriptionService.shared.beginMeteredAIRequest() }
        defer { Task { @MainActor in SubscriptionService.shared.finishMeteredAIRequest(metered) } }
        do {
            let vectors = try await GeminiAPIClient.shared.generateEmbeddings(batch.map(\.text), as: .document)
            return Array(zip(batch.map(\.key), vectors))
        } catch {
            AppLogger.app.error("Reference indexing batch failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
    #endif

    private struct StoredVectors: Codable {
        var model: String
        var vectors: [String: String]
    }

    private static var vectorModel: String {
        #if canImport(MeetingFlowCore)
        MeetingFlowCore.referenceEmbeddingModel()
        #else
        ""
        #endif
    }

    private func persistVectors() {
        let scopeID = ProfileManager.shared.scopeID
        let profileID = ProfileManager.shared.activeProfile.id
        let url = Self.vectorsURL(scopeID: scopeID, profileID: profileID)
        do {
            if vectors.isEmpty {
                try? FileManager.default.removeItem(at: url)
                return
            }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try LocalDataProtection.write(
                try JSONEncoder().encode(StoredVectors(model: Self.vectorModel, vectors: vectors)), to: url,
                context: Self.vectorsContext(scopeID: scopeID, profileID: profileID))
        } catch {
            AppLogger.app.error("Failed to save reference vectors: \(error.localizedDescription)")
        }
    }

    /// Stored vectors, or none when they belong to another embedding model.
    private static func loadVectors(scopeID: String, profileID: UUID) -> [String: String] {
        guard let payload = try? Data(contentsOf: vectorsURL(scopeID: scopeID, profileID: profileID)),
              let opened = try? LocalDataProtection.open(
                payload, context: vectorsContext(scopeID: scopeID, profileID: profileID)),
              let stored = try? JSONDecoder().decode(StoredVectors.self, from: opened.data),
              stored.model == vectorModel else {
            return [:]
        }
        return stored.vectors
    }

    nonisolated static func vectorsURL(scopeID: String, profileID: UUID) -> URL {
        fileURL(scopeID: scopeID, profileID: profileID)
            .deletingLastPathComponent()
            .appendingPathComponent("\(profileID.uuidString).vectors.json")
    }

    nonisolated private static func vectorsContext(scopeID: String, profileID: UUID) -> String {
        "reference-vectors:\(scopeID):\(profileID.uuidString)"
    }

    private static func load(scopeID: String, profileID: UUID) -> [ReferenceDocumentFile] {
        guard let payload = try? Data(contentsOf: fileURL(scopeID: scopeID, profileID: profileID)),
              let opened = try? LocalDataProtection.open(
                payload, context: context(scopeID: scopeID, profileID: profileID)),
              let documents = try? JSONDecoder().decode([ReferenceDocumentFile].self, from: opened.data) else {
            return []
        }
        return documents
    }

    nonisolated static func fileURL(scopeID: String, profileID: UUID) -> URL {
        LocalDataScope.scopedDirectory(scopeID: scopeID)
            .appendingPathComponent("reference-documents", isDirectory: true)
            .appendingPathComponent("\(profileID.uuidString).json")
    }

    nonisolated private static func context(scopeID: String, profileID: UUID) -> String {
        "reference-documents:\(scopeID):\(profileID.uuidString)"
    }
}
