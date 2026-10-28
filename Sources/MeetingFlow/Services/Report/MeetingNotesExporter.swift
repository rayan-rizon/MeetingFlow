import Foundation
import MeetingFlowCore

/// Where meeting notes can be sent, as the user connected them.
///
/// Slack: an incoming-webhook URL for one channel (the user creates it in
/// Slack and pastes it). Notion: an internal-integration secret plus the page
/// the notes go under (the user shares that page with their integration).
/// Both live in the Keychain, per account; nothing is sent without a click.
@MainActor
final class MeetingNotesExporter: ObservableObject {
    static let shared = MeetingNotesExporter()

    enum Destination: String, CaseIterable, Identifiable {
        case slack, notion
        var id: String { rawValue }
        var title: String { self == .slack ? "Slack" : "Notion" }
    }

    enum ExportError: LocalizedError, Equatable {
        case notConnected, invalidSlackURL, invalidNotionPage, missingNotionSecret
        case rejected(Int, String), network(String)

        var errorDescription: String? {
            switch self {
            case .notConnected: "Connect this destination first."
            case .invalidSlackURL: "That isn't a Slack incoming-webhook URL. It starts with https://hooks.slack.com/."
            case .invalidNotionPage: "Paste the Notion page link or its 32-character ID."
            case .missingNotionSecret: "Paste your Notion integration secret."
            case .rejected(let status, let detail):
                status == 401 || status == 403 || status == 404
                    ? "\(detail.isEmpty ? "Access was refused" : detail). Check the secret, and that the page is shared with your integration."
                    : "The service refused the notes (\(status)). \(detail)"
            case .network(let message): "Couldn't reach the service: \(message)"
            }
        }
    }

    @Published private(set) var connected: Set<Destination> = []
    @Published private(set) var sending: Destination?

    private let send: @Sendable (URLRequest) async throws -> (Data, URLResponse)
    private let keyPrefix: () -> String

    init(
        send: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) },
        keyPrefix: @escaping () -> String = { "export." + LocalDataScope.scopeID(for: SupabaseService.shared.currentUser?.id) + "." }
    ) {
        self.send = send
        self.keyPrefix = keyPrefix
        refresh()
    }

    private func key(_ name: String) -> String { keyPrefix() + name }

    func refresh() {
        var next: Set<Destination> = []
        if KeychainService.exists(key: key("slack.webhook")) { next.insert(.slack) }
        if KeychainService.exists(key: key("notion.secret")), KeychainService.exists(key: key("notion.page")) { next.insert(.notion) }
        connected = next
    }

    func connectSlack(webhookURL: String) throws {
        let url = webhookURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidSlackWebhookUrl(url: url) else { throw ExportError.invalidSlackURL }
        try KeychainService.store(key: key("slack.webhook"), value: url)
        refresh()
    }

    func connectNotion(secret: String, page: String) throws {
        let token = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw ExportError.missingNotionSecret }
        guard let pageID = normalizeNotionPageId(input: page) else { throw ExportError.invalidNotionPage }
        try KeychainService.store(key: key("notion.secret"), value: token)
        try KeychainService.store(key: key("notion.page"), value: pageID)
        refresh()
    }

    func disconnect(_ destination: Destination) {
        switch destination {
        case .slack: _ = KeychainService.delete(key: key("slack.webhook"))
        case .notion:
            _ = KeychainService.delete(key: key("notion.secret"))
            _ = KeychainService.delete(key: key("notion.page"))
        }
        refresh()
    }

    nonisolated static func export(recap: MeetingRecap, title: String, date: Date, durationSeconds: TimeInterval) -> MeetingNotesExport {
        MeetingNotesExport(
            title: title,
            dateLabel: date.formatted(date: .abbreviated, time: .shortened),
            durationMinutes: UInt32(max(0, (durationSeconds / 60).rounded())),
            summary: recap.summary.map(\.reviewedText),
            decisions: recap.decisions.map(\.reviewedText),
            actions: recap.actions.map {
                ExportActionItem(
                    text: $0.reviewedText,
                    owner: $0.review?.owner ?? $0.owner ?? "",
                    due: $0.review?.due ?? $0.due ?? "",
                    completed: $0.review?.completed == true
                )
            },
            openQuestions: recap.openQuestions.map(\.reviewedText),
            followUp: recap.followUpDraft.map { FollowUpEmail.compose($0).body }
        )
    }

    nonisolated static func request(for destination: Destination, export: MeetingNotesExport, secret: String, target: String) -> URLRequest? {
        switch destination {
        case .slack:
            guard isValidSlackWebhookUrl(url: target), let url = URL(string: target) else { return nil }
            var request = URLRequest(url: url, timeoutInterval: 20)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(buildSlackNotesPayload(export: export).utf8)
            return request
        case .notion:
            guard let url = URL(string: "https://api.notion.com/v1/pages") else { return nil }
            var request = URLRequest(url: url, timeoutInterval: 20)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
            request.setValue(notionApiVersion(), forHTTPHeaderField: "Notion-Version")
            request.httpBody = Data(buildNotionPagePayload(export: export, parentPageId: target).utf8)
            return request
        }
    }

    /// Send the notes. Returns the created Notion page URL when there is one.
    @discardableResult
    func send(_ export: MeetingNotesExport, to destination: Destination) async throws -> URL? {
        let request: URLRequest?
        switch destination {
        case .slack:
            guard let hook = try? KeychainService.retrieve(key: key("slack.webhook")) else { throw ExportError.notConnected }
            request = Self.request(for: .slack, export: export, secret: "", target: hook)
        case .notion:
            guard let secret = try? KeychainService.retrieve(key: key("notion.secret")),
                  let page = try? KeychainService.retrieve(key: key("notion.page")) else { throw ExportError.notConnected }
            request = Self.request(for: .notion, export: export, secret: secret, target: page)
        }
        guard let request else { throw ExportError.notConnected }
        sending = destination
        defer { sending = nil }
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await send(request)
        } catch {
            throw ExportError.network(error.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw ExportError.rejected(status, Self.errorDetail(data))
        }
        if destination == .notion,
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let link = object["url"] as? String {
            return URL(string: link)
        }
        return nil
    }

    /// Notion and Slack both put a readable reason in the body.
    nonisolated static func errorDetail(_ data: Data) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let message = object["message"] as? String {
            return String(message.prefix(160))
        }
        return String(String(decoding: data, as: UTF8.self).prefix(160))
    }
}
