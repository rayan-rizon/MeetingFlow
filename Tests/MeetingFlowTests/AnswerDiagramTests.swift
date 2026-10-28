import SwiftUI
import XCTest
import MeetingFlowCore
@testable import MeetingFlow

/// Diagrams in design answers: parsed and laid out by the shared core, carried
/// through the answer pipeline, drawn natively.
final class AnswerDiagramTests: XCTestCase {
    private let answer = """
    I'd put a gateway in front of two services.

    ```mermaid
    flowchart LR
      C[Client] --> G[API Gateway]
      G --> O[Orders] --> DB[(Postgres)]
      G -.-> Q[Kafka]
    ```
    """

    func testABlockBecomesADiagramAndLeavesTheProse() throws {
        let split = splitAnswerDiagram(text: answer)
        XCTAssertEqual(split.prose, "I'd put a gateway in front of two services.")
        let diagram = try XCTUnwrap(split.diagram)
        XCTAssertEqual(diagram.nodes.count, 5)
        XCTAssertEqual(diagram.nodes.first { $0.id == "DB" }?.shape, .database)
        XCTAssertTrue(splitAnswerDiagram(text: String(answer.prefix(70))).drawing)
    }

    func testThePipelineNeverTrimsOrRetriesBecauseOfTheBlock() {
        XCTAssertFalse(qualityIsLikelyCutOff(responseText: answer, minimumWordsForSignal: 6,
                                             isBrief: false, isRolePlay: false, hasPolicy: true))
        XCTAssertTrue(truncateToLastCompleteSentence(text: answer).hasSuffix("G -.-> Q[Kafka]\n```"))
        let cut = String(answer.dropLast(12))
        XCTAssertEqual(truncateToLastCompleteSentence(text: cut), "I'd put a gateway in front of two services.",
                       "a block the budget cut off is dropped")
    }

    @MainActor
    func testTheAnswerViewRendersTheDiagram() throws {
        let host = NSHostingView(rootView: FormattedResponseText(text: answer, fontSize: 13).frame(width: 420))
        host.layoutSubtreeIfNeeded()
        let plain = NSHostingView(rootView: FormattedResponseText(text: "I'd put a gateway in front of two services.", fontSize: 13).frame(width: 420))
        plain.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(host.fittingSize.height, plain.fittingSize.height + 60, "the diagram takes space below the text")
    }
}
