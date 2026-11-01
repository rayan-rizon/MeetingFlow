import SwiftUI
import XCTest
@testable import MeetingFlow

/// What the code panel colours, and what it leaves alone.
///
/// The old lexer returned only coloured text, so the one test it had could check
/// that no characters were lost and nothing about the colours, which are the
/// point. The lexer now says what each stretch of a line *is* (a keyword, a
/// string, a call...) and the colours are chosen separately, so each rule is
/// checked by name.
///
/// Adjacent stretches of the same kind are one token: that is all the eye sees.
final class CodeLexerTests: XCTestCase {

    private func lex(_ language: String, _ lines: [String]) -> [[CodeToken]] {
        CodeLexer(language: CodeLanguage(name: language)).tokens(CodeLines(lines: lines))
    }

    private func lex(_ language: String, _ line: String) -> [CodeToken] {
        lex(language, [line])[0]
    }

    private func tok(_ kind: CodeTokenKind, _ text: String) -> CodeToken {
        CodeToken(text: text, kind: kind)
    }

    // MARK: Words

    func testAKeywordACallAndTheRestOfAPythonLine() {
        XCTAssertEqual(lex("python", "def f(x):  # comment"), [
            tok(.keyword, "def"), tok(.plain, " "), tok(.call, "f"),
            tok(.plain, "(x):  "), tok(.comment, "# comment"),
        ])
    }

    func testACallWinsOverATypeAndATypeWinsOverPlain() {
        XCTAssertEqual(lex("typescript", "new Foo(Bar, baz(1))"), [
            tok(.keyword, "new"), tok(.plain, " "), tok(.call, "Foo"), tok(.plain, "("),
            tok(.type, "Bar"), tok(.plain, ", "), tok(.call, "baz"), tok(.plain, "("),
            tok(.number, "1"), tok(.plain, "))"),
        ])
    }

    func testAKeywordWinsEvenWhenItIsCalled() {
        XCTAssertEqual(lex("sql", "COUNT(*)"), [tok(.keyword, "COUNT"), tok(.plain, "(*)")])
    }

    func testSwiftKeywords() {
        XCTAssertEqual(lex("swift", "guard let x = y else { return }"), [
            tok(.keyword, "guard"), tok(.plain, " "), tok(.keyword, "let"), tok(.plain, " x = y "),
            tok(.keyword, "else"), tok(.plain, " { "), tok(.keyword, "return"), tok(.plain, " }"),
        ])
    }

    func testRustKeywordsAndATypeWithGenerics() {
        XCTAssertEqual(lex("rust", "fn main() { let mut x: Option<i32> = None; }"), [
            tok(.keyword, "fn"), tok(.plain, " "), tok(.call, "main"), tok(.plain, "() { "),
            tok(.keyword, "let"), tok(.plain, " "), tok(.keyword, "mut"), tok(.plain, " x: "),
            tok(.type, "Option"), tok(.plain, "<i32> = "), tok(.keyword, "None"), tok(.plain, "; }"),
        ])
    }

    func testSQLIsCaseInsensitiveAndHasNoTypes() {
        XCTAssertEqual(lex("sql", "SELECT Name FROM Users -- all"), [
            tok(.keyword, "SELECT"), tok(.plain, " Name "), tok(.keyword, "FROM"),
            tok(.plain, " Users "), tok(.comment, "-- all"),
        ])
        XCTAssertEqual(lex("sql", "select name from users"), [
            tok(.keyword, "select"), tok(.plain, " name "), tok(.keyword, "from"), tok(.plain, " users"),
        ])
    }

    func testKeywordsAreCaseSensitiveOutsideSQL() {
        XCTAssertEqual(lex("python", "None none"), [tok(.keyword, "None"), tok(.plain, " none")])
    }

    // MARK: Strings

    func testStringsOfAllThreeKindsAreOneTokenEach() {
        XCTAssertEqual(lex("python", "    return \"a\" + 'b' * 3"), [
            tok(.plain, "    "), tok(.keyword, "return"), tok(.plain, " "), tok(.string, "\"a\""),
            tok(.plain, " + "), tok(.string, "'b'"), tok(.plain, " * "), tok(.number, "3"),
        ])
        XCTAssertEqual(lex("typescript", "const url = `/api/${id}`; // done"), [
            tok(.keyword, "const"), tok(.plain, " url = "), tok(.string, "`/api/${id}`"),
            tok(.plain, "; "), tok(.comment, "// done"),
        ])
    }

    func testAnEscapedQuoteDoesNotEndTheString() {
        XCTAssertEqual(lex("typescript", #""a\"b" + c"#), [
            tok(.string, #""a\"b""#), tok(.plain, " + c"),
        ])
    }

    func testAStringWithoutAClosingQuoteRunsToTheEndOfTheLine() {
        XCTAssertEqual(lex("typescript", #"x = "abc"#), [tok(.plain, "x = "), tok(.string, #""abc"#)])
        XCTAssertEqual(lex("typescript", #""ab\"#), [tok(.string, #""ab\"#)], "a trailing backslash must not run past the end")
    }

    func testACommentMarkerInsideAStringIsNotAComment() {
        XCTAssertEqual(lex("typescript", #""a // b" // c"#), [
            tok(.string, #""a // b""#), tok(.plain, " "), tok(.comment, "// c"),
        ])
        XCTAssertEqual(lex("python", "'#' + x # y"), [
            tok(.string, "'#'"), tok(.plain, " + x "), tok(.comment, "# y"),
        ])
    }

    // MARK: Numbers

    func testNumbersWithDecimalPointsAndSeparators() {
        XCTAssertEqual(lex("python", "x = 3.14 + 1_000 + 42"), [
            tok(.plain, "x = "), tok(.number, "3.14"), tok(.plain, " + "), tok(.number, "1_000"),
            tok(.plain, " + "), tok(.number, "42"),
        ])
    }

    /// Only a number that began with a zero goes on through hex digits. (`0xFF`
    /// is not recognised as one literal: the `x` ends it, as it always did.)
    func testOnlyAZeroLedNumberTakesHexDigits() {
        XCTAssertEqual(lex("typescript", "1e5"), [tok(.number, "1"), tok(.plain, "e5")])
        XCTAssertEqual(lex("typescript", "0ff"), [tok(.number, "0ff")])
    }

    func testALetterRightAfterANumberStartsAWord() {
        XCTAssertEqual(lex("typescript", "10px"), [tok(.number, "10"), tok(.plain, "px")])
        XCTAssertEqual(lex("typescript", ".5"), [tok(.plain, "."), tok(.number, "5")])
    }

    // MARK: Comments

    func testEachLanguageFamilyHasItsOwnLineComment() {
        XCTAssertEqual(lex("python", "a // b"), [tok(.plain, "a // b")], "// is floor division in Python")
        XCTAssertEqual(lex("typescript", "a # b"), [tok(.plain, "a # b")])
        XCTAssertEqual(lex("ruby", "x = 1 # note"), [tok(.plain, "x = "), tok(.number, "1"), tok(.plain, " "), tok(.comment, "# note")])
        XCTAssertEqual(lex("go", "x := 1 // note"), [tok(.plain, "x := "), tok(.number, "1"), tok(.plain, " "), tok(.comment, "// note")])
    }

    func testABlockCommentEndsWhereItCloses() {
        XCTAssertEqual(lex("go", "/* c */ x"), [tok(.comment, "/* c */"), tok(.plain, " x")])
    }

    func testABlockCommentCarriesOverTheLinesBetweenItsEnds() {
        let lines = lex("typescript", ["a /* start", "middle", "end */ b", "c"])
        XCTAssertEqual(lines[0], [tok(.plain, "a "), tok(.comment, "/* start")])
        XCTAssertEqual(lines[1], [tok(.comment, "middle")])
        XCTAssertEqual(lines[2], [tok(.comment, "end */"), tok(.plain, " b")])
        XCTAssertEqual(lines[3], [tok(.plain, "c")], "and is over once it has closed")
    }

    func testPythonAndSQLHaveNoBlockComments() {
        XCTAssertEqual(lex("python", "/* not python */"), [
            tok(.plain, "/* "), tok(.keyword, "not"), tok(.plain, " python */"),
        ])
        XCTAssertEqual(lex("sql", ["/* x", "select"])[1], [tok(.keyword, "select")])
    }

    func testBlockCommentStateDoesNotLeakBetweenLexers() {
        _ = lex("typescript", ["/* never closed"])
        XCTAssertEqual(lex("typescript", "plain"), [tok(.plain, "plain")])
    }

    // MARK: Colours

    /// Every kind of token the lexer can tell apart looks different on screen.
    func testEveryKindOfTokenHasItsOwnColour() {
        let line = "class Foo: x = f(\"a\", 1)  # c"
        let tokens = lex("python", line)
        XCTAssertEqual(Set(tokens.map(\.kind)), Set(CodeTokenKind.allCases), "the sample line should show every kind")

        let runs = Array(CodeLexer(language: CodeLanguage(name: "python")).highlight(CodeLines(lines: [line]))[0].runs)
        XCTAssertEqual(runs.count, tokens.count, "neighbouring tokens are always of different kinds, so none merge")

        var colourOfKind: [CodeTokenKind: Color] = [:]
        for (token, run) in zip(tokens, runs) {
            let colour = run.foregroundColor
            XCTAssertNotNil(colour, "\(token.kind) has no colour")
            if let known = colourOfKind[token.kind] {
                XCTAssertEqual(known, colour, "\(token.kind) is not always the same colour")
            } else {
                colourOfKind[token.kind] = colour
            }
        }
        XCTAssertEqual(Set(colourOfKind.values).count, CodeTokenKind.allCases.count, "two kinds share a colour")
    }

    // MARK: Lines

    func testCodeIsSplitIntoLinesWithTabsSpreadToFourSpaces() {
        XCTAssertEqual(CodeLines("a\n\tb\n").lines, ["a", "    b", ""])
        XCTAssertEqual(CodeLines("").lines, [""], "no code is one blank line, as the panel always showed")
        XCTAssertEqual(CodeLines("one").count, 1)
        XCTAssertEqual(CodeLines(lines: ["x\ty"]).lines, ["x    y"])
    }

    func testABlankLineHasNoTokensAndAWhitespaceLineIsPlain() {
        XCTAssertEqual(lex("go", ""), [])
        XCTAssertEqual(lex("go", "   "), [tok(.plain, "   ")])
    }

    func testEveryLineComesBackInOrder() {
        let lines = ["a", "", "b"]
        XCTAssertEqual(lex("go", lines).count, 3)
    }

    func testNoTextIsEverLost() {
        let lines = [
            "def f(x):  # comment", "    return \"a\" + 'b' * 3", "/* not python */", "x = \"open",
            "é + 漢字 + ٣ + 😀", "a\\", "\"\\", "if (a && b) { c[0] = d; }",
        ]
        for language in ["python", "typescript", "go", "sql", "ruby", "swift", "nonsense"] {
            let rebuilt = lex(language, lines).map { $0.map(\.text).joined() }
            XCTAssertEqual(rebuilt, lines, "\(language) lost or changed some text")
        }
    }

    // MARK: Languages

    func testLanguageNamesAreRecognisedByAnyCommonSpelling() {
        let expectations: [(names: [String], keyword: String)] = [
            (["py", "python", "Python3"], "def"),
            (["js", "JavaScript", "ts", "TypeScript", "jsx", "tsx"], "const"),
            (["c++", "cpp", "C", "objective-c"], "nullptr"),
            (["c#", "CSharp", "cs"], "using"),
            (["Java"], "public"),
            (["kt", "Kotlin"], "fun"),
            (["Swift"], "guard"),
            (["go", "golang"], "defer"),
            (["rs", "Rust"], "impl"),
            (["rb", "Ruby"], "elsif"),
        ]
        for (names, keyword) in expectations {
            for name in names {
                XCTAssertTrue(CodeLanguage(name: name).keywords.contains(keyword), "\(name) should know \(keyword)")
            }
        }
    }

    func testEverySQLDialectIsCaseInsensitiveWithDashComments() {
        for name in ["SQL", "PostgreSQL", "mysql", "sqlite", "tsql"] {
            let language = CodeLanguage(name: name)
            XCTAssertTrue(language.isCaseInsensitive, name)
            XCTAssertEqual(language.lineComment, "--", name)
            XCTAssertFalse(language.hasBlockComments, name)
            XCTAssertTrue(language.keywords.contains("select"), "\(name): keywords are kept lowercase to match case-insensitively")
        }
    }

    func testOnlySQLIsCaseInsensitive() {
        for name in ["python", "typescript", "go", "ruby", "swift", "rust", "java", "nonsense"] {
            XCTAssertFalse(CodeLanguage(name: name).isCaseInsensitive, name)
        }
    }

    func testCommentSyntaxPerFamily() {
        XCTAssertEqual(CodeLanguage(name: "Python").lineComment, "#")
        XCTAssertEqual(CodeLanguage(name: "Ruby").lineComment, "#")
        XCTAssertEqual(CodeLanguage(name: "Go").lineComment, "//")
        XCTAssertEqual(CodeLanguage(name: "nonsense").lineComment, "//")
        XCTAssertFalse(CodeLanguage(name: "Python").hasBlockComments)
        XCTAssertFalse(CodeLanguage(name: "Ruby").hasBlockComments)
        XCTAssertTrue(CodeLanguage(name: "Go").hasBlockComments)
        XCTAssertTrue(CodeLanguage(name: "nonsense").hasBlockComments)
    }

    func testAnUnknownLanguageStillHighlightsTheCommonKeywords() {
        let keywords = CodeLanguage(name: "brainfuck").keywords
        XCTAssertTrue(keywords.isSuperset(of: ["function", "def", "class", "return", "nil", "None"]))
        XCTAssertEqual(CodeLanguage(name: "").keywords, keywords, "no language at all is the same as an unknown one")
    }
}
