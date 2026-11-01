import Foundation

/// What a language's name means to the code highlighter: the words it treats as
/// keywords, how it writes comments, and whether it cares about case.
///
/// Any common spelling works ("py", "Python3", "TSX", "c#", "golang", "PostgreSQL"),
/// and a name it does not know gets a short list of the keywords most languages share.
struct CodeLanguage {
    private enum Family {
        case python, javascript, cLike, swift, go, rust, ruby, sql, other
    }

    private let family: Family

    private static let families: [String: Family] = {
        let spellings: [(Family, [String])] = [
            (.python, ["py", "python", "python3"]),
            (.javascript, ["js", "javascript", "ts", "typescript", "jsx", "tsx"]),
            (.cLike, ["c++", "cpp", "c", "objective-c", "c#", "csharp", "cs", "java", "kotlin", "kt"]),
            (.swift, ["swift"]),
            (.go, ["go", "golang"]),
            (.rust, ["rust", "rs"]),
            (.ruby, ["ruby", "rb"]),
            (.sql, ["sql", "postgresql", "mysql", "sqlite", "tsql"]),
        ]
        return Dictionary(uniqueKeysWithValues: spellings.flatMap { family, names in names.map { ($0, family) } })
    }()

    init(name: String) {
        family = Self.families[name.lowercased()] ?? .other
    }

    /// Keywords are kept lowercase in SQL, which is matched without regard to case.
    var keywords: Set<String> {
        switch family {
        case .python: Self.python
        case .javascript: Self.javascript
        case .cLike: Self.cLike
        case .swift: Self.swift
        case .go: Self.go
        case .rust: Self.rust
        case .ruby: Self.ruby
        case .sql: Self.sql
        case .other: Self.common
        }
    }

    var isCaseInsensitive: Bool { family == .sql }

    var lineComment: String {
        switch family {
        case .python, .ruby: "#"
        case .sql: "--"
        default: "//"
        }
    }

    var hasBlockComments: Bool {
        switch family {
        case .python, .ruby, .sql: false
        default: true
        }
    }

    // MARK: - Keyword tables

    private static let python: Set<String> = [
        "def", "class", "return", "if", "elif", "else", "for", "while", "import", "from", "as", "in", "not",
        "and", "or", "is", "None", "True", "False", "try", "except", "finally", "with", "lambda", "yield",
        "pass", "break", "continue", "raise", "self", "global", "nonlocal", "async", "await",
    ]

    private static let javascript: Set<String> = [
        "function", "const", "let", "var", "return", "if", "else", "for", "while", "switch", "case", "break",
        "class", "new", "this", "async", "await", "import", "export", "default", "null", "undefined", "true",
        "false", "try", "catch", "finally", "throw", "typeof", "instanceof", "of", "in", "interface", "type",
        "extends", "implements", "continue", "do",
    ]

    /// C, C++, Objective-C, C#, Java and Kotlin share one list.
    private static let cLike: Set<String> = [
        "public", "private", "protected", "static", "class", "void", "int", "long", "double", "float", "char",
        "bool", "boolean", "string", "return", "if", "else", "for", "while", "new", "this", "null", "true",
        "false", "try", "catch", "throw", "final", "abstract", "interface", "extends", "implements", "import",
        "package", "using", "namespace", "const", "auto", "struct", "fun", "val", "var", "override", "break",
        "continue", "switch", "case", "default", "nullptr", "template", "typename", "vector", "foreach", "in",
        "do", "sizeof", "unsigned", "include",
    ]

    private static let swift: Set<String> = [
        "func", "class", "struct", "enum", "var", "let", "return", "if", "else", "for", "while", "switch",
        "case", "guard", "self", "nil", "true", "false", "import", "public", "private", "async", "await",
        "throw", "throws", "try", "catch", "protocol", "extension", "where", "in", "inout", "break", "continue",
    ]

    private static let go: Set<String> = [
        "func", "package", "import", "return", "if", "else", "for", "range", "var", "const", "type", "struct",
        "interface", "map", "chan", "go", "defer", "nil", "true", "false", "break", "continue", "switch",
        "case", "default", "make", "len", "append",
    ]

    private static let rust: Set<String> = [
        "fn", "let", "mut", "return", "if", "else", "for", "while", "loop", "match", "struct", "enum", "impl",
        "trait", "pub", "use", "mod", "self", "Self", "None", "Some", "Ok", "Err", "true", "false", "in",
        "as", "ref", "move", "break", "continue", "const", "where",
    ]

    private static let ruby: Set<String> = [
        "def", "end", "class", "module", "return", "if", "elsif", "else", "unless", "while", "until", "do",
        "nil", "true", "false", "self", "yield", "begin", "rescue", "ensure", "each", "in",
    ]

    private static let sql: Set<String> = [
        "select", "from", "where", "insert", "update", "delete", "create", "table", "alter", "drop", "join",
        "left", "right", "inner", "outer", "on", "and", "or", "not", "null", "order", "by", "group", "having",
        "limit", "as", "in", "between", "like", "set", "values", "into", "distinct", "count", "sum", "avg",
        "min", "max", "case", "when", "then", "else", "end", "with", "over", "partition", "union", "all",
        "is", "asc", "desc", "rank", "row_number", "dense_rank", "coalesce",
    ]

    /// For a language it does not know.
    private static let common: Set<String> = [
        "function", "def", "class", "return", "if", "else", "for", "while", "import", "var", "let", "const",
        "true", "false", "null", "nil", "None",
    ]
}
