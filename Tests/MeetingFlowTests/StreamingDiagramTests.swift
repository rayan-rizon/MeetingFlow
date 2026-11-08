import XCTest
import MeetingFlowCore

/// A design answer streams its Mermaid block. The streaming view shows only
/// the prose and a placeholder until the block closes, so the split must never
/// hand back raw fence text at any point of the stream.
final class StreamingDiagramTests: XCTestCase {
    private let lead = "I'd put an API gateway in front of the services."
    private let block = "```mermaid\nflowchart LR\n  C[Client] --> G[Gateway]\n  G --> S[Service]\n```"

    func testNoPrefixOfTheStreamEverExposesDiagramMarkup() {
        let full = lead + "\n\n" + block
        for end in full.indices {
            let split = splitAnswerDiagram(text: String(full[...end]))
            XCTAssertFalse(split.prose.contains("`"), "fence leaked into prose: \(split.prose)")
            XCTAssertFalse(split.prose.contains("flowchart"), "diagram source leaked: \(split.prose)")
            XCTAssertFalse(split.prose.contains("-->"), "diagram source leaked: \(split.prose)")
        }
    }

    func testPlaceholderShowsOnceTheBlockOpensAndTheDiagramWhenItCloses() {
        XCTAssertTrue(splitAnswerDiagram(text: lead + "\n\n```mer").drawing)
        XCTAssertTrue(splitAnswerDiagram(text: lead + "\n\n```mermaid\nflowchart LR\nC[Cli").drawing)
        let done = splitAnswerDiagram(text: lead + "\n\n" + block)
        XCTAssertNotNil(done.diagram)
        XCTAssertFalse(done.drawing)
        XCTAssertEqual(done.prose, lead)
    }
}
