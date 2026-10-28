import AppKit
import XCTest
import MeetingFlowCore
@testable import MeetingFlow

/// Reference documents: text extraction on this Mac and passage retrieval in
/// the shared core.
final class ReferenceDocumentTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testWordAndTextFilesAreReadOnDevice() throws {
        let body = "The Growth plan costs $199 per month.\n\nOnboarding takes two weeks."
        let docx = directory.appendingPathComponent("pricing.docx")
        let attributed = NSAttributedString(string: body)
        try attributed.data(from: NSRange(location: 0, length: attributed.length),
                            documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
            .write(to: docx)
        XCTAssertTrue(try ReferenceDocumentStore.extractText(from: docx).contains("$199"))

        let markdown = directory.appendingPathComponent("notes.md")
        try "# Notes\nDiscount   up to 15%".write(to: markdown, atomically: true, encoding: .utf8)
        XCTAssertEqual(ReferenceDocumentStore.cleaned(try ReferenceDocumentStore.extractText(from: markdown)),
                       "# Notes\nDiscount up to 15%")

        let broken = directory.appendingPathComponent("broken.pdf")
        try Data("not a pdf".utf8).write(to: broken)
        XCTAssertThrowsError(try ReferenceDocumentStore.extractText(from: broken))
    }

    func testAnswersGetOnlyThePassagesTheQuestionIsAbout() {
        let library = ReferenceLibrary(documents: [
            ReferenceDocument(name: "pricing.pdf", text: "The Growth plan costs $199 per month and includes SSO."),
            ReferenceDocument(name: "security.pdf", text: "Data is encrypted at rest with AES-256 and stored in Frankfurt."),
        ])
        let excerpts = library.relevantExcerpts(query: "Where is our data stored?", maxExcerpts: 3)
        XCTAssertEqual(excerpts.map(\.document), ["security.pdf"])
        XCTAssertTrue(library.relevantExcerpts(query: "How was your weekend?", maxExcerpts: 3).isEmpty)
        XCTAssertEqual(ReferenceDocumentStore.maxDocuments, 5)
    }
}
