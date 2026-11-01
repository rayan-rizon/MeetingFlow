import SwiftUI

/// What a stretch of a line of code is, as far as the highlighter can tell.
enum CodeTokenKind: CaseIterable {
    case plain, keyword, string, number, comment, type, call
}

struct CodeToken: Equatable {
    let text: String
    let kind: CodeTokenKind
}

/// Code as the panel shows it: one entry per line, with tabs spread to four spaces.
struct CodeLines {
    let lines: [String]

    init(_ code: String) {
        self.init(lines: code.components(separatedBy: "\n"))
    }

    init(lines: [String]) {
        self.lines = lines.map { $0.replacingOccurrences(of: "\t", with: "    ") }
    }

    var count: Int { lines.count }
}

/// A small single-pass highlighter: comments, strings, numbers, keywords, types
/// and function calls. Not a parser, good enough to read code at a glance
/// mid-meeting, and linear in the length of the code.
///
/// It says what each stretch is (`tokens`); the colours are chosen separately
/// (`highlight`), so the rules can be checked without looking at a colour.
struct CodeLexer {
    private let language: CodeLanguage

    init(language: CodeLanguage) {
        self.language = language
    }

    /// One list of tokens per line, in order. A block comment that opens on one
    /// line carries on over the lines after it, until it closes.
    func tokens(_ code: CodeLines) -> [[CodeToken]] {
        var scanner = LineScanner(language: language)
        return code.lines.map { scanner.scan($0) }
    }

    func highlight(_ code: CodeLines) -> [AttributedString] {
        tokens(code).map(Self.attributed)
    }

    // MARK: - Colours

    private static func attributed(_ tokens: [CodeToken]) -> AttributedString {
        // A blank line still renders a row.
        guard !tokens.isEmpty else { return AttributedString(" ") }
        var result = AttributedString()
        for token in tokens {
            var piece = AttributedString(token.text)
            piece.foregroundColor = color(for: token.kind)
            result += piece
        }
        return result
    }

    private static let plainColor = Color(white: 0.86)

    private static let palette: [CodeTokenKind: Color] = [
        .keyword: Color(red: 0.72, green: 0.56, blue: 1.0),
        .string: Color(red: 0.88, green: 0.68, blue: 0.45),
        .number: Color(red: 0.72, green: 0.86, blue: 0.52),
        .comment: Color(white: 0.5),
        .type: Color(red: 0.42, green: 0.80, blue: 0.86),
        .call: Color(red: 0.52, green: 0.72, blue: 1.0),
    ]

    private static func color(for kind: CodeTokenKind) -> Color {
        palette[kind, default: plainColor]
    }
}

// MARK: - One line at a time

/// Reads lines left to right. Each step takes the stretch that starts at the
/// current position and says what it is; adjacent stretches of the same kind
/// join into one token. Whether a block comment is still open is the one thing
/// that carries over from a line to the next.
private struct LineScanner {
    private let language: CodeLanguage
    private var chars: [Character] = []
    private var index = 0
    /// Where the stretch being read began.
    private var tokenStart = 0
    private var tokens: [CodeToken] = []
    private var inBlockComment = false

    init(language: CodeLanguage) {
        self.language = language
    }

    mutating func scan(_ line: String) -> [CodeToken] {
        chars = Array(line)
        index = 0
        tokens = []
        while index < chars.count {
            tokenStart = index
            if inBlockComment {
                scanBlockCommentBody()
            } else if atLineComment {
                scanRestOfLineAsComment()
            } else if language.hasBlockComments, atSlashStar {
                openBlockComment()
            } else {
                scanToken()
            }
        }
        return tokens
    }

    // MARK: Comments

    private mutating func scanRestOfLineAsComment() {
        index = chars.count
        emit(.comment)
    }

    private mutating func openBlockComment() {
        index += 2
        inBlockComment = true
        emit(.comment)
    }

    private mutating func scanBlockCommentBody() {
        while index < chars.count, !atBlockClose { index += 1 }
        if index < chars.count {
            index += 2
            inBlockComment = false
        }
        emit(.comment)
    }

    // MARK: Everything else

    private mutating func scanToken() {
        let char = chars[index]
        if char.isQuote {
            scanString()
        } else if char.isNumber {
            scanNumber()
        } else if char.isLetter || char == "_" {
            scanWord()
        } else {
            scanPunctuation()
        }
    }

    /// Up to the matching quote, past any escaped one, or to the end of the line.
    private mutating func scanString() {
        let quote = chars[index]
        index += 1
        while index < chars.count, chars[index] != quote {
            index += chars[index] == "\\" ? 2 : 1
        }
        index = min(index + 1, chars.count)
        emit(.string)
    }

    /// A number goes on through digits, points and separators, and through hex
    /// digits when it began with a zero.
    private mutating func scanNumber() {
        while index < chars.count, atNumberPart { index += 1 }
        emit(.number)
    }

    private var atNumberPart: Bool {
        let char = chars[index]
        return char.isNumberPart || (char.isHexDigit && chars[tokenStart] == "0")
    }

    private mutating func scanWord() {
        while index < chars.count, chars[index].isWordPart { index += 1 }
        emit(wordKind)
    }

    /// A keyword, else a call, else a type (a capital), else plain.
    private var wordKind: CodeTokenKind {
        let word = String(chars[tokenStart..<index])
        let key = language.isCaseInsensitive ? word.lowercased() : word
        if language.keywords.contains(key) { return .keyword }
        if index < chars.count, chars[index] == "(" { return .call }
        if !language.isCaseInsensitive, chars[tokenStart].isUppercase { return .type }
        return .plain
    }

    /// Spaces and symbols, up to whatever starts the next word, string or comment.
    private mutating func scanPunctuation() {
        while index < chars.count, !atPunctuationEnd { index += 1 }
        if index == tokenStart { index += 1 }
        emit(.plain)
    }

    // MARK: Looking ahead

    private var atLineComment: Bool { chars[index...].starts(with: language.lineComment) }
    private var atSlashStar: Bool { chars[index...].starts(with: "/*") }
    private var atBlockClose: Bool { chars[index...].starts(with: "*/") }

    private var atPunctuationEnd: Bool {
        chars[index].startsWordOrString || atLineComment || atSlashStar
    }

    // MARK: Tokens

    private mutating func emit(_ kind: CodeTokenKind) {
        let text = String(chars[tokenStart..<index])
        if let last = tokens.last, last.kind == kind {
            tokens[tokens.count - 1] = CodeToken(text: last.text + text, kind: kind)
        } else {
            tokens.append(CodeToken(text: text, kind: kind))
        }
    }
}

private extension Character {
    var isQuote: Bool { self == "\"" || self == "'" || self == "`" }
    var isWordPart: Bool { isLetter || isNumber || self == "_" }
    var isNumberPart: Bool { isNumber || self == "." || self == "_" }
    var startsWordOrString: Bool { isWordPart || isQuote }
}
