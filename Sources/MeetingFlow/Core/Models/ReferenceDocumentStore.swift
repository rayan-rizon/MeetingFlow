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
/// notes. Text is extracted on this Mac, stored encrypted next to the profiles
/// and never uploaded; each answer gets only the few passages its question is
/// about (`reference_documents.rs` in the shared core).
@MainActor
final class ReferenceDocumentStore: ObservableObject {
    static let shared = ReferenceDocumentStore()

    @Published private(set) var documents: [ReferenceDocumentFile] = []

    #if canImport(MeetingFlowCore)
    /// The searchable passages of `documents`; nil when there are none.
    private(set) var library: ReferenceLibrary?
    #endif

    private var loadedKey = ""
    private var cancellable: AnyCancellable?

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
        documents = Self.load(scopeID: scopeID, profileID: profileID)
        rebuildLibrary()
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

    /// Removes a deleted profile's file.
    nonisolated static func deleteDocuments(scopeID: String, profileID: UUID) {
        try? FileManager.default.removeItem(at: fileURL(scopeID: scopeID, profileID: profileID))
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

    private func rebuildLibrary() {
        #if canImport(MeetingFlowCore)
        library = documents.isEmpty ? nil : ReferenceLibrary(
            documents: documents.map { ReferenceDocument(name: $0.name, text: $0.text) })
        #endif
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
