import AppKit
import XCTest
@testable import MeetingFlow

/// Six paid vision dispatches: three synthetic screens and their Shorter chips.
@MainActor
final class LiveImageAnswerEvaluationTests: XCTestCase {
    func testVisibleFactsSurviveNativeScreenshotRefinement() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["RUN_IMAGE_ANSWER_EVALUATION"] == "1" else { throw XCTSkip("Paid vision acceptance is opt-in") }
        let root = URL(fileURLWithPath: try XCTUnwrap(env["IMAGE_ANSWER_EVALUATION_DIR"]))
        try await requireSession()
        let billing = BillableSubscription()
        defer { billing.restore() }
        let context = ConversationContextManager.shared
        let saved = context.history
        defer { context.restoreHistory(saved) }
        var records: [[String: String]] = []
        defer {
            try? JSONSerialization.data(withJSONObject: records, options: [.prettyPrinted, .sortedKeys])
                .write(to: root.appendingPathComponent("native-image-results.json"))
        }
        for (id, screen, question, required) in [
            ("plans", "MONTHLY PRICES\nPlan A: $19 per month\nPlan B: $29 per month", "What are the monthly prices of Plan A and Plan B?", ["19", "29"]),
            ("status", "RELEASE STATUS\nSecurity review: PENDING\nLaunch date: NOT AGREED", "Is the security review approved, and has a launch date been agreed?", []),
            ("latency", "PERFORMANCE\nPrevious p95 latency: 900 ms\nCurrent p95 latency: 120 ms", "Compare the previous and current p95 latency values shown here.", ["900", "120"])
        ] {
            context.clear()
            let transport = ImageEvaluationTransport()
            let manager = ResponseManager(transport: transport)
            manager.setupOnce()
            let image = try screenshot(screen)
            try image.write(to: root.appendingPathComponent("screen-\(id).jpg"))
            XCTAssertTrue(manager.askAboutImage(question, imageBase64: image.base64EncodedString()))
            try await settle(manager)
            let initial = try XCTUnwrap(manager.currentResponse?.text, manager.lastErrorMessage ?? "No initial image answer")
            let cooldown = SubscriptionService.shared.intentBubbleCooldownRemaining
            if cooldown > 0 { try await Task.sleep(for: .seconds(cooldown + 0.02)) }
            manager.generateIntentResponse(intent: .shorter)
            try await settle(manager)
            let refined = try XCTUnwrap(manager.currentResponse?.text, manager.lastErrorMessage ?? "No image refinement")
            records.append(["id": id, "question": question, "initial": initial, "shorter": refined])
            verifyFacts(required, id: id, initial: initial, refined: refined)
            let images = await transport.images
            XCTAssertEqual(images.count, 2)
            XCTAssertEqual(images.first, images.last, "The Shorter chip must receive the identical pixels")
            print("LIVE_IMAGE \(id) initial=\(initial) shorter=\(refined)")
        }
        XCTAssertEqual(records.count, 3)
    }

    private func requireSession() async throws {
        let deadline = Date().addingTimeInterval(15)
        while SupabaseService.shared.isLoading && Date() < deadline { try await Task.sleep(for: .milliseconds(100)) }
        guard SupabaseService.shared.isAuthenticated else { throw XCTSkip("No restored app session") }
    }
    private func verifyFacts(_ required: [String], id: String, initial: String, refined: String) {
        for fact in required {
            XCTAssertTrue(initial.contains(fact), "\(id) omitted \(fact): \(initial)")
            XCTAssertTrue(refined.contains(fact), "\(id) refinement omitted \(fact): \(refined)")
        }
    }
    private func settle(_ manager: ResponseManager) async throws {
        let deadline = Date().addingTimeInterval(75)
        while manager.isGenerating || manager.isGeneratingIntent {
            guard Date() < deadline else { throw ImageEvaluationError.timeout }
            try await Task.sleep(for: .milliseconds(50))
        }
    }
    private func screenshot(_ text: String) throws -> Data {
        let image = NSImage(size: NSSize(width: 1000, height: 360))
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 1000, height: 360).fill()
        (text as NSString).draw(in: NSRect(x: 35, y: 30, width: 930, height: 300), withAttributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 32, weight: .medium), .foregroundColor: NSColor.black])
        image.unlockFocus()
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))
        return try XCTUnwrap(bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.95]))
    }
}

private enum ImageEvaluationError: Error { case timeout, unexpectedTextRequest }
private actor ImageEvaluationTransport: AnswerTransport {
    var images: [String] = []
    func generateWithImage(prompt: String, imageBase64: String, systemInstruction: String?, temperature: Double, maxOutputTokens: Int?) async throws -> String {
        guard images.count < 2 else { throw ImageEvaluationError.unexpectedTextRequest }
        images.append(imageBase64)
        return try await LiveAnswerTransport().generateWithImage(prompt: prompt, imageBase64: imageBase64,
            systemInstruction: systemInstruction, temperature: temperature, maxOutputTokens: maxOutputTokens)
    }
    func generate(prompt: String, systemInstruction: String?, model: AIModel, temperature: Double, maxOutputTokens: Int?, priority: AIProxyClient.RequestPriority) async throws -> AIGenerationResult {
        throw ImageEvaluationError.unexpectedTextRequest
    }
    func stream(prompt: String, systemInstruction: String?, model: AIModel, temperature: Double, maxOutputTokens: Int?, topP: Double?, topK: Int?, useAdaptiveModel: Bool?) async -> AsyncThrowingStream<AIStreamEvent, Error> {
        AsyncThrowingStream { $0.finish(throwing: ImageEvaluationError.unexpectedTextRequest) }
    }
}
