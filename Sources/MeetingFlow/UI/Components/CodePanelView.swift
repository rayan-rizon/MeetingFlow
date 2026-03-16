import SwiftUI

// MARK: - CodePanelView

/// Stealthy code analysis panel that appears in the overlay when code is detected.
/// Shows extracted problem + AI-generated solution with syntax highlighting.
struct CodePanelView: View {
    @ObservedObject var viewModel: ScreenCaptureViewModel

    @State private var copiedProblem = false
    @State private var copiedSolution = false
    @AppStorage("codePanelHeight") private var codePanelHeight: Double = 350
    @State private var isResizeHovered = false
    @State private var dragStartHeight: Double = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Drag-to-resize handle
            resizeHandle

            // Header with tabs and dismiss
            codeHeader

            Divider().opacity(0.15)

            // Content area with user-resizable height
            Group {
                switch viewModel.selectedTab {
                case .problem:
                    problemTab
                case .solution:
                    solutionTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: codePanelHeight, alignment: .leading)
        }
        .background(Material.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        )
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    // MARK: - Resize Handle

    private var resizeHandle: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color.primary.opacity(isResizeHovered ? 0.35 : 0.15))
                .frame(width: 40, height: 4)
                .animation(.easeInOut(duration: 0.15), value: isResizeHovered)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 14)
        .contentShape(Rectangle())
        .onHover { hovering in
            isResizeHovered = hovering
            if hovering {
                NSCursor.resizeUpDown.push()
            } else {
                NSCursor.pop()
            }
        }
        .gesture(
            DragGesture()
                .onChanged { value in
                    if dragStartHeight == 0 { dragStartHeight = codePanelHeight }
                    // Dragging up (negative y) = larger panel
                    let newHeight = dragStartHeight - value.translation.height
                    codePanelHeight = min(max(newHeight, 150), 600)
                }
                .onEnded { _ in
                    dragStartHeight = 0
                }
        )
    }

    // MARK: - Header

    private var codeHeader: some View {
        HStack(spacing: 8) {
            // Problem type badge
            if let result = viewModel.analysisResult {
                HStack(spacing: 4) {
                    Image(systemName: result.problemType.icon)
                        .font(.system(size: 9, weight: .bold))
                    Text(result.problemType.displayName)
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(.cyan)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.cyan.opacity(0.12))
                .clipShape(Capsule())
            }

            // Language badge
            if let lang = viewModel.analysisResult?.language, !lang.isEmpty {
                Text(lang.capitalized)
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.orange.opacity(0.12))
                    .clipShape(Capsule())
            }

            Spacer()

            // Tab picker
            HStack(spacing: 2) {
                ForEach(ScreenCaptureViewModel.CodeTab.allCases, id: \.self) { tab in
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            viewModel.selectedTab = tab
                        }
                    } label: {
                        Text(tab.rawValue)
                            .font(.system(size: 10, weight: viewModel.selectedTab == tab ? .bold : .medium, design: .rounded))
                            .foregroundStyle(viewModel.selectedTab == tab ? .white : .secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(viewModel.selectedTab == tab ? Color.cyan.opacity(0.35) : Color.clear)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(Color.primary.opacity(0.06))
            .clipShape(Capsule())

            // Regenerate button (solution tab only)
            if viewModel.selectedTab == .solution, viewModel.solution != nil {
                Button {
                    viewModel.regenerateSolution()
                } label: {
                    Image(systemName: "arrow.trianglehead.2.counterclockwise")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Regenerate solution")
            }

            // Dismiss
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    viewModel.dismiss()
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Dismiss code panel")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: - Problem Tab

    private var problemTab: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 10) {
                if let result = viewModel.analysisResult {
                    // Problem statement
                    if !result.problemStatement.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("PROBLEM")
                                    .font(.system(size: 10, weight: .bold, design: .rounded))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                copyButton(text: result.problemStatement, copied: $copiedProblem)
                            }

                            Text(result.problemStatement)
                                .font(.system(size: 13, weight: .regular))
                                .foregroundStyle(.primary.opacity(0.9))
                                .textSelection(.enabled)
                                .lineSpacing(3)
                        }
                    }

                    // Extracted code
                    if !result.extractedCode.isEmpty, result.extractedCode != "none" {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("CODE")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .foregroundStyle(.secondary)

                            SyntaxHighlightedCodeView(
                                code: result.extractedCode,
                                language: result.language
                            )
                        }
                    }

                    // Constraints
                    if !result.constraints.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("CONSTRAINTS")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .foregroundStyle(.secondary)

                            Text(result.constraints)
                                .font(.system(size: 12, weight: .regular, design: .monospaced))
                                .foregroundStyle(.yellow.opacity(0.8))
                        }
                    }
                } else if viewModel.isAnalyzing {
                    loadingView(text: "Analyzing screenshot...")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
    }

    // MARK: - Solution Tab

    private var solutionTab: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 10) {
                if let sol = viewModel.solution {
                    // Approach
                    if !sol.approach.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("APPROACH")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .foregroundStyle(.secondary)
                            Text(sol.approach)
                                .font(.system(size: 13, weight: .regular))
                                .foregroundStyle(.primary.opacity(0.9))
                                .lineSpacing(3)
                        }
                    }

                    // Complexity badges
                    HStack(spacing: 8) {
                        if !sol.timeComplexity.isEmpty {
                            complexityBadge(label: "Time", value: sol.timeComplexity, color: .green)
                        }
                        if !sol.spaceComplexity.isEmpty {
                            complexityBadge(label: "Space", value: sol.spaceComplexity, color: .blue)
                        }
                    }

                    // Solution code
                    if !sol.code.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("SOLUTION")
                                    .font(.system(size: 10, weight: .bold, design: .rounded))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                copyButton(text: sol.code, copied: $copiedSolution)
                            }

                            SyntaxHighlightedCodeView(
                                code: sol.code,
                                language: sol.language
                            )
                        }
                    }

                    // Explanation
                    if !sol.explanation.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("EXPLANATION")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .foregroundStyle(.secondary)
                            Text(sol.explanation)
                                .font(.system(size: 12, weight: .regular))
                                .foregroundStyle(.primary.opacity(0.85))
                                .lineSpacing(2)
                        }
                    }
                } else if viewModel.isSolving {
                    loadingView(text: "Generating solution...")
                } else if viewModel.analysisResult != nil {
                    Text("Waiting for analysis to complete...")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
    }

    // MARK: - Helpers

    private func copyButton(text: String, copied: Binding<Bool>) -> some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied.wrappedValue = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                copied.wrappedValue = false
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: copied.wrappedValue ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 9, weight: .bold))
                Text(copied.wrappedValue ? "Copied" : "Copy")
                    .font(.system(size: 9, weight: .medium))
            }
            .foregroundStyle(copied.wrappedValue ? .green : .secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Color.primary.opacity(0.06))
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func complexityBadge(label: String, value: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 8, weight: .bold, design: .rounded))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(0.1))
        .clipShape(Capsule())
    }

    private func loadingView(text: String) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                ProgressView()
                    .scaleEffect(0.6)
                Text(text)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            // Shimmer lines
            VStack(alignment: .leading, spacing: 6) {
                ShimmerLine(width: 220)
                ShimmerLine(width: 180)
                ShimmerLine(width: 200)
            }
        }
        .padding(.vertical, 8)
    }
}

// MARK: - Syntax Highlighted Code View

/// Simple regex-based syntax highlighter for common programming languages.
/// Renders code in a dark code-block style matching the overlay aesthetic.
struct SyntaxHighlightedCodeView: View {
    let code: String
    let language: String

    var body: some View {
        ScrollView([.horizontal, .vertical], showsIndicators: true) {
            Text(attributedCode)
                .font(.system(size: 12, weight: .regular, design: .monospaced))
                .textSelection(.enabled)
                .lineSpacing(3)
                .padding(12)
        }
        .background(Color.black.opacity(0.35))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var attributedCode: AttributedString {
        var attr = AttributedString(code)
        attr.foregroundColor = .init(white: 0.85) // Base color

        let lang = language.lowercased()

        // Keywords by language family
        let keywords: [String]
        switch lang {
        case "python":
            keywords = ["def", "class", "return", "if", "elif", "else", "for", "while",
                         "import", "from", "as", "in", "not", "and", "or", "is", "None",
                         "True", "False", "try", "except", "finally", "with", "lambda",
                         "yield", "pass", "break", "continue", "raise", "self"]
        case "javascript", "typescript", "js", "ts":
            keywords = ["function", "const", "let", "var", "return", "if", "else", "for",
                         "while", "switch", "case", "break", "class", "new", "this", "async",
                         "await", "import", "export", "default", "null", "undefined", "true",
                         "false", "try", "catch", "finally", "throw", "typeof", "instanceof"]
        case "java", "c++", "cpp", "c#", "csharp":
            keywords = ["public", "private", "protected", "static", "class", "void", "int",
                         "String", "boolean", "return", "if", "else", "for", "while", "new",
                         "this", "null", "true", "false", "try", "catch", "throw", "final",
                         "abstract", "interface", "extends", "implements", "import", "package"]
        case "swift":
            keywords = ["func", "class", "struct", "enum", "var", "let", "return", "if",
                         "else", "for", "while", "switch", "case", "guard", "self", "nil",
                         "true", "false", "import", "public", "private", "async", "await",
                         "throw", "throws", "try", "catch", "protocol", "extension", "where"]
        case "sql":
            keywords = ["SELECT", "FROM", "WHERE", "INSERT", "UPDATE", "DELETE", "CREATE",
                         "TABLE", "ALTER", "DROP", "JOIN", "LEFT", "RIGHT", "INNER", "ON",
                         "AND", "OR", "NOT", "NULL", "ORDER", "BY", "GROUP", "HAVING",
                         "LIMIT", "AS", "IN", "BETWEEN", "LIKE", "SET", "VALUES", "INTO"]
        default:
            keywords = ["function", "def", "class", "return", "if", "else", "for", "while",
                         "import", "var", "let", "const", "true", "false", "null", "nil", "None"]
        }

        // Apply keyword coloring
        for keyword in keywords {
            highlightKeyword(keyword, in: &attr, color: NSColor(red: 0.6, green: 0.5, blue: 1.0, alpha: 1.0))
        }

        // Highlight strings (basic: "..." and '...')
        highlightPattern("\"[^\"]*\"", in: &attr, color: NSColor(red: 0.8, green: 0.6, blue: 0.4, alpha: 1.0))
        highlightPattern("'[^']*'", in: &attr, color: NSColor(red: 0.8, green: 0.6, blue: 0.4, alpha: 1.0))

        // Highlight numbers
        highlightPattern("\\b\\d+\\.?\\d*\\b", in: &attr, color: NSColor(red: 0.7, green: 0.85, blue: 0.5, alpha: 1.0))

        // Highlight comments (// and #)
        highlightPattern("(?://|#).*$", in: &attr, color: NSColor(white: 0.5, alpha: 1.0), multiline: true)

        return attr
    }

    private func highlightKeyword(_ keyword: String, in attr: inout AttributedString, color: NSColor) {
        let pattern = "\\b\(NSRegularExpression.escapedPattern(for: keyword))\\b"
        highlightPattern(pattern, in: &attr, color: color)
    }

    private func highlightPattern(_ pattern: String, in attr: inout AttributedString, color: NSColor, multiline: Bool = false) {
        guard let regex = try? NSRegularExpression(
            pattern: pattern,
            options: multiline ? [.anchorsMatchLines] : []
        ) else { return }

        let nsString = code as NSString
        let matches = regex.matches(in: code, range: NSRange(location: 0, length: nsString.length))

        for match in matches {
            guard let range = Range(match.range, in: code) else { continue }
            let attrRange = AttributedString(code[range]).startIndex ..< AttributedString(code[range]).endIndex

            // Find the range in the attributed string
            if let start = attr.index(attr.startIndex, offsetByCharacters: code.distance(from: code.startIndex, to: range.lowerBound)),
               let end = attr.index(attr.startIndex, offsetByCharacters: code.distance(from: code.startIndex, to: range.upperBound)) {
                attr[start..<end].foregroundColor = color
            }
        }
    }
}

// MARK: - Screen Context Badge

/// Small inline badge showing captured screen context text.
/// Displayed in the overlay header when screen context is available.
struct ScreenContextBadge: View {
    let context: String
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(Color.green)
                .frame(width: 5, height: 5)
                .shadow(color: .green.opacity(0.5), radius: 2)

            Text("Screen")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundStyle(.green.opacity(0.8))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(Color.green.opacity(isHovered ? 0.15 : 0.08))
        .clipShape(Capsule())
        .help(context)
        .onHover { isHovered = $0 }
    }
}

// MARK: - AttributedString Extension

extension AttributedString {
    func index(_ start: AttributedString.Index, offsetByCharacters offset: Int) -> AttributedString.Index? {
        var current = start
        for _ in 0..<offset {
            guard current < self.endIndex else { return nil }
            current = self.index(afterCharacter: current)
        }
        return current
    }
}
