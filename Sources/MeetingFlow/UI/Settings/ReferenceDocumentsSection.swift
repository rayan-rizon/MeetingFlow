import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Files attached to the active profile. Answers quote the passages a question
/// is about. The text is stored encrypted on this Mac and indexed once through
/// the cloud embedding model, so questions in other words or languages find it.
struct ReferenceDocumentsSection: View {
    @ObservedObject private var store = ReferenceDocumentStore.shared
    @State private var error: String?

    var body: some View {
        ModernSettingsSection("Reference Documents", icon: "doc.text.magnifyingglass") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Price sheets, product briefs, notes. Each answer reads only the parts it needs. Stored encrypted on this Mac and indexed once in the cloud.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.settingsSecondary)
                    .lineSpacing(2)

                ForEach(store.documents) { document in
                    HStack(spacing: 10) {
                        Image(systemName: "doc.text")
                            .foregroundStyle(Color.settingsSecondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(document.name)
                                .font(.system(size: 12, weight: .medium))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text("\(document.text.count.formatted()) characters")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.settingsSecondary)
                        }
                        Spacer()
                        Button {
                            store.remove(id: document.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(Color.settingsSecondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(document.name)")
                    }
                }

                if let status = indexingStatus {
                    Text(status)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.settingsSecondary)
                }

                if let error {
                    Text(error)
                        .font(.system(size: 11))
                        .foregroundStyle(.statusDanger)
                }

                HStack {
                    Spacer()
                    Button(action: pickFiles) {
                        HStack(spacing: 8) {
                            Image(systemName: "doc.badge.plus")
                            Text("Add Document")
                        }
                    }
                    .buttonStyle(.pill)
                    .disabled(store.documents.count >= ReferenceDocumentStore.maxDocuments)
                }
            }
        }
    }

    private var indexingStatus: String? {
        switch store.indexing {
        case .idle: return nil
        case .indexing(let done, let total): return "Indexing for search… \(done) of \(total) passages"
        case .failed: return "Searching by words only for now. Indexing retries when a meeting starts."
        }
    }

    private func pickFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.pdf, .plainText, .rtf, UTType(filenameExtension: "md"),
                                     UTType(filenameExtension: "docx")].compactMap { $0 }
        guard panel.runModal() == .OK else { return }
        error = nil
        for url in panel.urls {
            do {
                try store.add(contentsOf: url)
            } catch {
                self.error = error.localizedDescription
                break
            }
        }
    }
}
