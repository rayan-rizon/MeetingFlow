import SwiftUI

// MARK: - CodePanelView

/// Stealthy code analysis panel that appears in the overlay when code is detected.
/// Shows extracted problem + AI-generated solution with syntax highlighting.
struct CodePanelView: View {
    @ObservedObject var viewModel: ScreenCaptureViewModel

    @State private var copiedProblem = false
    @State private var copiedSolution = false
    @AppStorage("codePanelHeight") private var codePanelHeight: Double = 420
    @State private var isResizeHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Drag-to-resize handle
            resizeHandle

            // Header with tabs and dismiss
            codeHeader

            Divider().opacity(0.15)

            // Content area. When there is real (potentially long) content we use
            // the user-resizable height; for transient states (capturing /
            // analyzing / no-code / error) we collapse to a compact card so the
            // panel doesn't render as a large mostly-empty box.
            Group {
                switch viewModel.selectedTab {
                case .problem:
                    problemTab
                case .solution:
                    solutionTab
                }
            }
            .frame(maxWidth: .infinity,
                   minHeight: hasScrollableContent ? 200 : 150,
                   maxHeight: hasScrollableContent ? codePanelHeight : 260)
        }
        .background(Material.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    // MARK: - Content State

    /// Whether the currently-selected tab has real, potentially long content
    /// (a detected problem or a generated solution). Drives the panel height:
    /// transient/empty states stay compact, real content gets the resizable area.
    private var hasScrollableContent: Bool {
        switch viewModel.selectedTab {
        case .problem:
            return viewModel.analysisResult?.containsCode == true
        case .solution:
            return viewModel.solution != nil
        }
    }

    // MARK: - Resize Handle

    private var resizeHandle: some View {
        ZStack {
            // Visual grip lines
            VStack(spacing: 2) {
                ForEach(0..<3, id: \.self) { _ in
                    Capsule()
                        .fill(Color.primary.opacity(isResizeHovered ? 0.45 : 0.18))
                        .frame(width: 28, height: 2)
                }
            }
            .allowsHitTesting(false) // Let the AppKit view underneath get all mouse events

            // AppKit overlay fills the full hit area — handles drag & blocks window movement
            CodePanelResizeHandleRepresentable(
                height: $codePanelHeight,
                onHoverChanged: { isResizeHovered = $0 }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 10)
        .padding(.top, 4)
        .animation(.easeInOut(duration: 0.12), value: isResizeHovered)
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
                    .foregroundStyle(.brandOrange)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.brandOrange.opacity(0.12))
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

            // Status indicator
            if !viewModel.captureStatus.isEmpty {
                Text(viewModel.captureStatus)
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(Capsule())
                    .transition(.opacity)
            }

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
                HStack(spacing: 4) {
                    Text("Close")
                        .font(.system(size: 9, weight: .bold))
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.06))
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Close code panel")
        }
        .padding(.horizontal, 12)
        .padding(.top, 0)
        .padding(.bottom, 4)
    }

    // MARK: - Problem Tab

    private var problemTab: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 12) {
                if viewModel.isCapturing {
                    capturingView
                } else if viewModel.isAnalyzing {
                    analyzingView
                } else if let result = viewModel.analysisResult {
                    if result.containsCode {
                        problemDetailsView(result: result)
                    } else {
                        noCodeFoundView
                    }
                } else if viewModel.errorMessage != nil {
                    errorMessageView
                } else if viewModel.captureThumbnail != nil {
                    // Capture finished but analysis hasn't flipped on yet — keep the
                    // analyzing state instead of flashing the empty "No Code Found".
                    analyzingView
                } else {
                    emptyStateView(icon: "doc.text.magnifyingglass", title: "No Code Found", message: "Take a screenshot to begin.")
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 4)
            .padding(.bottom, 12)
        }
    }

    // MARK: - Solution Tab

    private var solutionTab: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 12) {
                if let sol = viewModel.solution {
                    solutionDetailsView(sol: sol)
                } else if viewModel.isSolving {
                    loadingView(text: "Generating solution...")
                } else if let result = viewModel.analysisResult {
                     if result.containsCode {
                         loadingView(text: "Starting generation...")
                     } else {
                         noCodeFoundView
                     }
                } else if viewModel.errorMessage != nil {
                     // Must be checked before the in-flight branch below.
                     // `captureThumbnail` is not cleared when analysis fails, so
                     // testing it first left this tab on a permanent
                     // "Waiting for analysis…" spinner with the real error
                     // sitting one tab away. `problemTab` already ordered these
                     // correctly; the two tabs simply disagreed.
                     errorMessageView
                } else if viewModel.isCapturing || viewModel.isAnalyzing || viewModel.captureThumbnail != nil {
                    // Capture/analysis still in flight (incl. the brief gap before
                    // isAnalyzing flips on, detected via the thumbnail being set).
                    loadingView(text: "Waiting for analysis...")
                } else {
                    emptyStateView(icon: "lightbulb.slash", title: "No Solution Yet", message: "A solution will be generated after capturing code.")
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 4)
            .padding(.bottom, 12)
        }
    }

    // MARK: - Detail Views

    private var capturingView: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(Color.cyan.opacity(0.12))
                    .frame(width: 52, height: 52)
                Image(systemName: "camera.viewfinder")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.cyan)
                    .symbolEffect(.pulse, isActive: true)
            }

            VStack(spacing: 4) {
                Text("Capturing selected window…")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                Text("Other windows and the desktop stay private")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 150)
        .padding(.vertical, 16)
    }

    private var analyzingView: some View {
        VStack(spacing: 14) {
            if let thumbnail = viewModel.captureThumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 140)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.primary.opacity(0.1), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
            } else {
                ZStack {
                    Circle()
                        .fill(Color.cyan.opacity(0.12))
                        .frame(width: 52, height: 52)
                    Image(systemName: "sparkle.magnifyingglass")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.cyan)
                }
            }

            HStack(spacing: 8) {
                ProgressView()
                    .scaleEffect(0.6)
                Text("Analyzing capture…")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 150)
        .padding(.vertical, 14)
    }

    private var noCodeFoundView: some View {
        VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                if let thumbnail = viewModel.captureThumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 110)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .opacity(0.85)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(Color.primary.opacity(0.1), lineWidth: 1)
                        )
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.green)
                        Text("Screen Context Saved")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(.primary)
                    }

                    Text("No coding problem detected. The AI will use this context in its next answers.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    // What the AI actually saw — so "saved context" isn't a black box.
                    if !viewModel.screenContext.isEmpty {
                        Text(viewModel.screenContext)
                            .font(.system(size: 11))
                            .foregroundStyle(.primary.opacity(0.8))
                            .lineSpacing(3)
                            .lineLimit(4)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.primary.opacity(0.05))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }

                    HStack(spacing: 8) {
                        Button {
                            viewModel.captureAndAnalyze()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "camera")
                                Text("Recapture")
                            }
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.cyan.opacity(0.15))
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)

                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                viewModel.dismiss()
                            }
                        } label: {
                            Text("Close")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.primary.opacity(0.06))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .top)
        .padding(.vertical, 14)
        .padding(.horizontal, 4)
    }

    private var errorMessageView: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 24))
                .foregroundStyle(.red.opacity(0.8))
            
            Text("Analysis Failed")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
            
            if let error = viewModel.errorMessage {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Button {
                viewModel.captureAndAnalyze()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.clockwise")
                    Text("Retry Capture")
                }
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.1))
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
    }

    private func problemDetailsView(result: CodeAnalysisResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            let hasStatement = !result.problemStatement.isEmpty
            let hasCode = !result.extractedCode.isEmpty && result.extractedCode.lowercased() != "none"
            let hasConstraints = !result.constraints.isEmpty

            if !hasStatement && !hasCode && !hasConstraints {
                VStack {
                    Spacer(minLength: 40)
                    emptyStateView(
                        icon: "doc.text.viewfinder",
                        title: "Context Captured",
                        message: "No specific problem detected. Solving based on visible screen context."
                    )
                    Spacer(minLength: 40)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            // Problem statement
            if hasStatement {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        sectionLabel("PROBLEM")
                        Spacer()
                        copyButton(text: result.problemStatement, copied: $copiedProblem)
                    }

                    Text(result.problemStatement)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(.primary.opacity(0.9))
                        .textSelection(.enabled)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // Extracted code
            if hasCode {
                VStack(alignment: .leading, spacing: 6) {
                    sectionLabel("CODE")

                    SyntaxHighlightedCodeView(
                        code: result.extractedCode,
                        language: result.language
                    )
                }
            }

            // Constraints
            if hasConstraints {
                VStack(alignment: .leading, spacing: 4) {
                    sectionLabel("CONSTRAINTS")

                    Text(result.constraints)
                        .font(.system(size: 12, weight: .regular, design: .monospaced))
                        .foregroundStyle(.yellow.opacity(0.8))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func solutionDetailsView(sol: CodeSolution) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            // Approach
            if !sol.approach.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    sectionLabel("APPROACH")
                    Text(sol.approach)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(.primary.opacity(0.9))
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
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
                        sectionLabel("SOLUTION")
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
                    sectionLabel("EXPLANATION")
                    Text(sol.explanation)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(.primary.opacity(0.85))
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            
            if sol.approach.isEmpty && sol.code.isEmpty {
                 VStack {
                     Spacer(minLength: 40)
                     emptyStateView(
                         icon: "doc.text.magnifyingglass",
                         title: "No Problem Detected",
                         message: "We found code, but it doesn't appear to contain a solvable programming problem."
                     )
                     Spacer(minLength: 40)
                 }
                 .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    // MARK: - Helpers

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .foregroundStyle(.secondary)
            .tracking(0.8)
    }

    private func emptyStateView(icon: String, title: String, message: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 24))
                .foregroundStyle(.secondary.opacity(0.5))
            
            Text(title)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary)

            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
    }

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
        ScrollView(.horizontal, showsIndicators: true) {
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

// MARK: - Code Panel Resize Handle (AppKit)

/// Uses an AppKit event-tracking loop to resize the code panel.
/// Writes directly to UserDefaults so @AppStorage picks up changes via KVO
/// even during the .eventTracking runloop mode.
struct CodePanelResizeHandleRepresentable: NSViewRepresentable {
    @Binding var height: Double
    var onHoverChanged: (Bool) -> Void

    func makeNSView(context: Context) -> CodePanelResizeNSView {
        let view = CodePanelResizeNSView()
        view.onHoverChanged = onHoverChanged
        view.onHeightChanged = { newH in
            DispatchQueue.main.async {
                self.height = newH
            }
        }
        return view
    }

    func updateNSView(_ nsView: CodePanelResizeNSView, context: Context) {
        nsView.currentHeight = height
    }
}

class CodePanelResizeNSView: NSView {
    var currentHeight: Double = 420
    var onHeightChanged: ((Double) -> Void)?
    var onHoverChanged: ((Bool) -> Void)?

    private var trackingArea: NSTrackingArea?
    private var isCursorPushed = false

    override var mouseDownCanMoveWindow: Bool { false }
    
    // Draw clear to ensure the entire bounds registers hit tests natively
    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.set()
        dirtyRect.fill()
    }

    // MARK: Cursor tracking

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let opts: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeAlways, .enabledDuringMouseDrag]
        let t = NSTrackingArea(rect: bounds, options: opts, owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
        if !isCursorPushed { NSCursor.resizeUpDown.push(); isCursorPushed = true }
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
        if isCursorPushed { NSCursor.pop(); isCursorPushed = false }
    }

    deinit { if isCursorPushed { NSCursor.pop() } }

    // MARK: Drag

    override func mouseDown(with event: NSEvent) {
        guard let window = self.window else { return }
        let startY = NSEvent.mouseLocation.y
        let startHeight = currentHeight

        var keepGoing = true
        while keepGoing {
            guard let next = window.nextEvent(
                matching: [.leftMouseUp, .leftMouseDragged],
                until: .distantFuture,
                inMode: .eventTracking,
                dequeue: true
            ) else { continue }

            switch next.type {
            case .leftMouseDragged:
                let dy = NSEvent.mouseLocation.y - startY
                // Dragging UP (positive dy on screen) = taller panel
                let newH = min(max(startHeight + dy, 200), 700)
                currentHeight = newH
                onHeightChanged?(newH)
            case .leftMouseUp:
                keepGoing = false
            default:
                break
            }
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
