import SwiftUI

enum CodePanelResizeBehavior {
    static let minimumHeight: CGFloat = 200
    static let maximumHeight: CGFloat = 700
    // Keep the first-run panel compact enough that the live answer remains
    // useful above it. The panel is still resizable and persists the user's
    // chosen height after the first adjustment.
    static let defaultHeight: CGFloat = 340

    /// A display change may reduce the viewport without changing the saved preference.
    static func viewportHeight(preferred: CGFloat, available: CGFloat) -> CGFloat {
        min(preferred, max(130, available))
    }

    static func clamped(_ height: CGFloat) -> CGFloat {
        min(max(height, minimumHeight), maximumHeight)
    }

    /// SwiftUI's vertical drag translation is negative when the pointer moves
    /// upward. The panel grows upward from its top handle, hence the subtraction.
    static func height(startHeight: CGFloat, verticalTranslation: CGFloat) -> CGFloat {
        clamped(startHeight - verticalTranslation)
    }
}

// MARK: - CodePanelView

/// Stealthy code analysis panel that appears in the overlay when code is detected.
/// Shows extracted problem + AI-generated solution with syntax highlighting.
struct CodePanelView: View {
    @ObservedObject var viewModel: ScreenCaptureViewModel
    var maximumContentHeight: CGFloat = .infinity
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var copiedProblem = false
    @State private var copiedSolution = false
    @AppStorage("codePanelHeight") private var savedCodePanelHeight: Double = 340
    @State private var codePanelHeight: CGFloat = CodePanelResizeBehavior.defaultHeight
    @State private var resizeStartHeight: CGFloat?
    @State private var isResizeHovered = false

    /// Height of the screen tab's content, and of the box it has to fit in.
    ///
    /// Needed because the panel shares vertical space with the transcript: with
    /// the transcript open the panel compresses, and the Ask and Watch callouts
    /// — the two most useful lines — end up below the fold. The content still
    /// scrolls, but nothing on screen said so, so they read as missing.
    @State private var screenContentHeight: CGFloat = 0
    @State private var screenViewportHeight: CGFloat = 0

    private var screenTabOverflows: Bool {
        screenViewportHeight > 0 && screenContentHeight > screenViewportHeight + 1
    }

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
                case .screen:
                    screenTab
                case .solution:
                    solutionTab
                }
            }
            .frame(maxWidth: .infinity,
                   minHeight: displayedContentHeight,
                   idealHeight: displayedContentHeight,
                   maxHeight: displayedContentHeight)
        }
        .background(colorScheme == .dark ? Color(white: 0.12) : Color(white: 0.97))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Color.adaptiveStroke, lineWidth: 1)
        )
        // A hairline of the kind's colour along the top edge. It is the only
        // always-visible signal of what the panel is currently about, and it
        // survives the panel being scrolled or compressed.
        .overlay(alignment: .top) {
            if let kind = viewModel.screenAnalysis?.kind {
                LinearGradient(
                    colors: [.clear, kind.accent.opacity(0.9), kind.accent.opacity(0.35), .clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(height: 1.5)
                .allowsHitTesting(false)
            }
        }
        .shadow(color: .black.opacity(0.22), radius: 18, y: 6)
        .animation(.easeInOut(duration: 0.25), value: viewModel.screenAnalysis?.kind)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .onAppear {
            codePanelHeight = CodePanelResizeBehavior.clamped(CGFloat(savedCodePanelHeight))
        }
        .onChange(of: savedCodePanelHeight) { _, newHeight in
            guard resizeStartHeight == nil else { return }
            codePanelHeight = CodePanelResizeBehavior.clamped(CGFloat(newHeight))
        }
    }

    // MARK: - Content State

    /// Whether the currently-selected tab has real, potentially long content
    /// (a detected problem or a generated solution). Drives the panel height:
    /// transient/empty states stay compact, real content gets the resizable area.
    private var displayedContentHeight: CGFloat {
        CodePanelResizeBehavior.viewportHeight(
            preferred: hasScrollableContent ? codePanelHeight : 150,
            available: maximumContentHeight
        )
    }

    private var hasScrollableContent: Bool {
        switch viewModel.selectedTab {
        case .screen:
            return viewModel.screenAnalysis?.hasInsight == true
        case .solution:
            return viewModel.solution != nil
        }
    }

    // MARK: - Resize Handle

    private var resizeHandle: some View {
        ZStack {
            ScreenInsightResizeSurface(
                onDrag: resizePanel,
                onEnd: finishResizingPanel,
                onHover: { isResizeHovered = $0 }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 5) {
                Capsule()
                    .fill(Color.primary.opacity(isResizeHovered ? 0.58 : 0.32))
                    .frame(width: 30, height: 3)
                Image(systemName: "arrow.up.and.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 20)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Resize screen insight")
        .accessibilityValue("\(Int(codePanelHeight)) points high")
        .accessibilityHint("Drag up or down to resize the screen insight panel")
        .accessibilityAdjustableAction { direction in
            let step: CGFloat = 40
            switch direction {
            case .increment:
                codePanelHeight = CodePanelResizeBehavior.clamped(codePanelHeight + step)
            case .decrement:
                codePanelHeight = CodePanelResizeBehavior.clamped(codePanelHeight - step)
            @unknown default:
                return
            }
            savedCodePanelHeight = Double(codePanelHeight)
        }
        .help("Drag up or down to resize Screen insight")
        .animation(.easeInOut(duration: 0.12), value: isResizeHovered)
    }

    private func resizePanel(verticalTranslation: CGFloat) {
        let startHeight = resizeStartHeight ?? codePanelHeight
        if resizeStartHeight == nil { resizeStartHeight = startHeight }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            codePanelHeight = CodePanelResizeBehavior.height(
                startHeight: startHeight,
                verticalTranslation: verticalTranslation
            )
        }
    }

    private func finishResizingPanel(verticalTranslation: CGFloat) {
        let startHeight = resizeStartHeight ?? codePanelHeight
        let finalHeight = CodePanelResizeBehavior.height(
            startHeight: startHeight,
            verticalTranslation: verticalTranslation
        )
        codePanelHeight = finalHeight
        resizeStartHeight = nil
        // One preference write per gesture; not one per pointer event.
        savedCodePanelHeight = Double(finalHeight)
    }

    // MARK: - Header

    private var codeHeader: some View {
        HStack(spacing: 8) {
            // Tabs sit first because they are the only control here that
            // changes what you are looking at. A single-tab picker is not a
            // choice, so it is hidden rather than shown permanently selected.
            if viewModel.visibleTabs.count == 1 {
                Label("Screen insight", systemImage: "macwindow")
                    .font(.system(size: 12, weight: .semibold))
            }
            if viewModel.visibleTabs.count > 1 {
                HStack(spacing: 2) {
                    ForEach(viewModel.visibleTabs, id: \.self) { tab in
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                viewModel.selectedTab = tab
                            }
                        } label: {
                            Text(tab.rawValue)
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(viewModel.selectedTab == tab ? Color.primary : .secondary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 4.5)
                                .background {
                                    if viewModel.selectedTab == tab {
                                        Capsule().fill(Color.adaptiveHighlight)
                                            .overlay(Capsule().strokeBorder(Color.adaptiveStroke, lineWidth: 0.5))
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(Capsule().fill(Color.primary.opacity(0.05)))
            }

            Spacer(minLength: 8)

            if !viewModel.captureStatus.isEmpty {
                Text(viewModel.captureStatus)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
            }

            if viewModel.selectedTab == .solution, viewModel.solution != nil {
                // Labelled: a bare circular-arrows icon beside Close read as
                // "refresh the capture", not "write another solution".
                Button(action: viewModel.regenerateSolution) {
                    Label("Regenerate", systemImage: "arrow.trianglehead.2.counterclockwise")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .help("Write a different solution")
                .accessibilityLabel("Regenerate solution")
            }

            headerIconButton(systemName: "xmark", help: "Close capture panel") {
                withAnimation(.easeInOut(duration: 0.2)) { viewModel.dismiss() }
            }
        }
        .animation(.easeInOut(duration: 0.18), value: viewModel.captureStatus)
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
    }

    /// Uniform circular control for the header, so Close and Regenerate stop
    /// being two differently-shaped affordances sitting next to each other.
    private func headerIconButton(
        systemName: String,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.primary.opacity(0.06)))
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    // MARK: - Screen Tab

    /// What was read off the shared window, whatever kind of window it was.
    private var screenTab: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 12) {
                if viewModel.isCapturing {
                    capturingView
                } else if viewModel.isAnalyzing {
                    analyzingView
                } else if let analysis = viewModel.screenAnalysis {
                    if analysis.kind == .code, analysis.code.containsCode {
                        // A coding problem still gets the code-shaped treatment;
                        // the insight fields sit above it.
                        VStack(alignment: .leading, spacing: 12) {
                            insightView(analysis)
                            problemDetailsView(result: analysis.code)
                        }
                    } else if analysis.hasInsight {
                        insightView(analysis)
                    } else {
                        unreadableScreenView
                    }
                } else if viewModel.errorMessage != nil {
                    errorMessageView
                } else if viewModel.captureThumbnail != nil {
                    // Capture finished but analysis hasn't flipped on yet — keep the
                    // analyzing state instead of flashing an empty state.
                    analyzingView
                } else {
                    emptyStateView(icon: "doc.text.magnifyingglass", title: "Nothing Captured", message: "Capture a window to read it.")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 14)
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(key: ScreenTabContentHeightKey.self, value: proxy.size.height)
                }
            )
        }
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: ScreenTabViewportHeightKey.self, value: proxy.size.height)
            }
        )
        .onPreferenceChange(ScreenTabContentHeightKey.self) { screenContentHeight = $0 }
        .onPreferenceChange(ScreenTabViewportHeightKey.self) { screenViewportHeight = $0 }
        .overlay(alignment: .bottom) {
            if screenTabOverflows { moreBelowCue }
        }
    }

    /// Fade plus chevron along the bottom edge when the reading runs past the
    /// visible area. Shown only when the content actually overflows — a
    /// permanent fade would claim there is more to read when there is not.
    private var moreBelowCue: some View {
        VStack(spacing: 0) {
            LinearGradient(
                colors: [Color.clear, Color.black.opacity(0.28)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 22)
            .allowsHitTesting(false)

            Image(systemName: "chevron.compact.down")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.secondary)
                .padding(.bottom, 2)
                .allowsHitTesting(false)
        }
        .transition(.opacity)
    }

    // MARK: - Insight

    /// The kind-agnostic reading: headline, the facts, the question to ask, the risk.
    ///
    /// Ordered by what a person mid-meeting needs first. The headline is the
    /// hero — it is the one line worth reading if you only get one — so it runs
    /// full width at the top. The screenshot is demoted to a small proof chip:
    /// it matters that you can confirm *which* window was read, not that you can
    /// read the window again from a thumbnail.
    private func insightView(_ analysis: ScreenAnalysis) -> some View {
        let accent = analysis.kind.accent

        return VStack(alignment: .leading, spacing: 14) {
            sourceRow(analysis, accent: accent)

            if !analysis.headline.isEmpty {
                Text(analysis.headline)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                    .lineSpacing(3.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !analysis.keyPoints.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(Array(analysis.keyPoints.enumerated()), id: \.offset) { _, point in
                        factRow(point, accent: accent)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !analysis.ask.isEmpty {
                insightCallout(
                    icon: "questionmark.bubble.fill",
                    label: "Ask",
                    text: analysis.ask,
                    tint: accent,
                    copyable: true
                )
            }

            if !analysis.watchOut.isEmpty {
                insightCallout(
                    icon: "exclamationmark.triangle.fill",
                    label: "Watch",
                    text: analysis.watchOut,
                    tint: .statusWarning,
                    copyable: false
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Kind badge on the left, the window that was read on the right.
    ///
    /// Naming the source window matters more than it looks: the panel is
    /// answering questions about something off to the side of the screen, and
    /// "which window is this about" was previously unanswerable from the panel.
    private func sourceRow(_ analysis: ScreenAnalysis, accent: Color) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: analysis.kind == .code ? analysis.code.problemType.icon : analysis.kind.icon)
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(RoundedRectangle(cornerRadius: 5.5).fill(analysis.kind.accentGradient))
                    .shadow(color: accent.opacity(0.45), radius: 4, y: 1)

                Text(analysis.kind == .code ? analysis.code.problemType.displayName : analysis.kind.displayName)
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(accent)

                if analysis.kind == .code, !analysis.code.language.isEmpty {
                    Text(analysis.code.language.capitalized)
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                }
            }

            Spacer(minLength: 8)

            if let target = viewModel.selectedTarget {
                Text(target.displayName)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 130, alignment: .trailing)
            }

            if let thumbnail = viewModel.captureThumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 40, height: 26)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .strokeBorder(Color.adaptiveStroke, lineWidth: 0.5)
                    )
                    .help("The window that was read")
            }
        }
    }

    /// One fact, marked with an accent rail rather than a bullet dot.
    ///
    /// A 4pt dot next to an 11pt line was invisible against the panel's
    /// material; a full-height rail also shows where a wrapped fact begins and
    /// ends, which the dot could not.
    private func factRow(_ text: String, accent: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Capsule()
                .fill(accent.opacity(0.55))
                .frame(width: 2.5)

            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(.primary.opacity(0.92))
                .lineSpacing(3.5)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// A labelled callout. `Ask` is copyable because the user may want to paste
    /// it into chat rather than say it.
    private func insightCallout(
        icon: String,
        label: String,
        text: String,
        tint: Color,
        copyable: Bool
    ) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 22, height: 22)
                .background(Circle().fill(tint.opacity(0.16)))

            VStack(alignment: .leading, spacing: 4) {
                Text(label.uppercased())
                    .font(.system(size: 8.5, weight: .black, design: .rounded))
                    .tracking(1.1)
                    .foregroundStyle(tint)

                Text(text)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.primary.opacity(0.95))
                    .lineSpacing(3.5)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 1)

            Spacer(minLength: 0)

            if copyable {
                copyButton(text: text, copied: $copiedProblem)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(tint.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(tint.opacity(0.22), lineWidth: 0.75)
                )
        )
    }

    /// Shown when the model returned nothing usable about the window.
    ///
    /// Deliberately distinct from the "context saved" success state: a screen
    /// that could not be read must not look like one that was understood.
    private var unreadableScreenView: some View {
        VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                if let thumbnail = viewModel.captureThumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 96)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .opacity(0.7)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "eye.slash")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Text("Couldn't read that window")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                    }

                    Text("Nothing legible was on screen. Try the window that has the content, or bring it to the front first.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        Button {
                            viewModel.presentTargetPicker()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "macwindow")
                                Text("Pick window")
                            }
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.statusInfo.opacity(0.15))
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)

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
        .frame(maxWidth: .infinity, minHeight: 130, alignment: .top)
        .padding(.vertical, 12)
    }

    // MARK: - Solution Tab

    private var solutionTab: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 12) {
                if let sol = viewModel.solution {
                    solutionDetailsView(sol: sol)
                } else if viewModel.isSolving {
                    loadingView(text: "Generating solution...")
                } else if let analysis = viewModel.screenAnalysis {
                     if analysis.warrantsSolutionCall {
                         loadingView(text: "Starting generation...")
                     } else {
                         // The tab is not offered in this case; this only renders
                         // during the brief window before `visibleTabs` updates.
                         emptyStateView(icon: "lightbulb.slash", title: "Nothing to Solve", message: "This screen doesn't pose a problem.")
                     }
                } else if viewModel.errorMessage != nil {
                     // Must be checked before the in-flight branch below.
                     // `captureThumbnail` is not cleared when analysis fails, so
                     // testing it first left this tab on a permanent
                     // "Waiting for analysis…" spinner with the real error
                     // sitting one tab away. `screenTab` already ordered these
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
        captureLoadingView(isReading: false)
    }

    private var analyzingView: some View {
        captureLoadingView(isReading: true)
    }

    /// The same compact progress surface stays mounted across capture and
    /// analysis, so the panel does not jump from a centred camera to an unrelated
    /// row. The native indeterminate progress view supplies the motion and
    /// respects Reduce Motion; the icon pulse is only an optional extra cue.
    private func captureLoadingView(isReading: Bool) -> some View {
        HStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.statusInfo.opacity(0.10))
                if isReading, let thumbnail = viewModel.captureThumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .scaledToFit()
                        .padding(4)
                        .accessibilityLabel("Captured window preview")
                } else {
                    Image(systemName: "camera.viewfinder")
                        .font(.system(size: 25, weight: .medium))
                        .foregroundStyle(.statusInfo)
                        .symbolEffect(.pulse, isActive: !reduceMotion)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: 104, height: 78)

            VStack(alignment: .leading, spacing: 8) {
                Text(isReading ? "Reading the window" : "Capturing the window")
                    .font(.system(size: 13, weight: .semibold))
                Text(isReading
                     ? "Finding key points and useful follow-ups…"
                     : "Only the selected window is captured.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ProgressView()
                    .progressViewStyle(.linear)
                    .tint(.statusInfo)
                    .accessibilityLabel(isReading ? "Reading window" : "Capturing window")
                HStack(spacing: 10) {
                    Label("Capture", systemImage: isReading ? "checkmark.circle.fill" : "circle.dotted")
                        .foregroundStyle(isReading ? Color.statusSuccess : .primary)
                    Label("Read", systemImage: isReading ? "circle.dotted" : "circle")
                        .foregroundStyle(isReading ? Color.primary : .secondary)
                }
                .font(.system(size: 10, weight: .medium))
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 125, alignment: .leading)
        .padding(.vertical, 10)
    }

    private var errorMessageView: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 24))
                .foregroundStyle(.statusDanger.opacity(0.8))
            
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
                        .foregroundStyle(.brandOrangeSoft.opacity(0.8))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func solutionDetailsView(sol: CodeSolution) -> some View {
        let accent = ScreenKind.code.accent

        return VStack(alignment: .leading, spacing: 16) {
            // The approach is what the user says out loud, so it leads and it
            // gets the largest type on the tab — the code is for pasting.
            if !sol.approach.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    sectionLabel("APPROACH", accent: accent)
                    Text(sol.approach)
                        .font(.system(size: 13.5))
                        .foregroundStyle(.primary.opacity(0.92))
                        .lineSpacing(4.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 8) {
                if !sol.timeComplexity.isEmpty {
                    complexityBadge(label: "TIME", value: sol.timeComplexity, color: Color(red: 0.24, green: 0.80, blue: 0.55))
                }
                if !sol.spaceComplexity.isEmpty {
                    complexityBadge(label: "SPACE", value: sol.spaceComplexity, color: Color(red: 0.36, green: 0.68, blue: 0.92))
                }
            }

            if !sol.code.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        sectionLabel("SOLUTION", accent: accent)
                        Spacer()
                        copyButton(text: sol.code, copied: $copiedSolution)
                    }

                    SyntaxHighlightedCodeView(
                        code: sol.code,
                        language: sol.language
                    )
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 10)
                            .fill(Color.primary.opacity(0.05))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .strokeBorder(Color.adaptiveStroke, lineWidth: 0.5)
                            )
                    )
                }
            }

            // Explanation
            if !sol.explanation.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    sectionLabel("EXPLANATION", accent: accent)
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

    /// A section header, marked with a short accent tick.
    ///
    /// The tick is what makes a run of small grey capitals scan as structure
    /// rather than as more body text.
    private func sectionLabel(_ title: String, accent: Color = .statusInfo) -> some View {
        HStack(spacing: 6) {
            Capsule()
                .fill(accent.opacity(0.8))
                .frame(width: 8, height: 2)
            Text(title)
                .font(.system(size: 9.5, weight: .black, design: .rounded))
                .foregroundStyle(.secondary)
                .tracking(1.1)
        }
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
            .foregroundStyle(copied.wrappedValue ? .statusSuccess : .secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Color.primary.opacity(0.06))
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func complexityBadge(label: String, value: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Text(label)
                .font(.system(size: 8, weight: .black, design: .rounded))
                .tracking(0.8)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            Capsule()
                .fill(color.opacity(0.12))
                .overlay(Capsule().strokeBorder(color.opacity(0.25), lineWidth: 0.75))
        )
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

// MARK: - Screen Tab Overflow Measurement

private struct ScreenTabContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct ScreenTabViewportHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

// MARK: - Syntax Highlighted Code View

/// Simple regex-based syntax highlighter for common programming languages.
/// Renders code in a dark code-block style matching the overlay aesthetic.
struct SyntaxHighlightedCodeView: View {
    let code: String
    let language: String

    private var lineCount: Int {
        max(1, code.components(separatedBy: "\n").count)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            // Line numbers, so "line 4" can be said and found. Same font and
            // spacing as the code, and code never wraps (it scrolls), so the
            // two columns stay level.
            if lineCount > 1 {
                Text((1...lineCount).map(String.init).joined(separator: "\n"))
                    .font(.system(size: 12, weight: .regular, design: .monospaced))
                    .lineSpacing(3)
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(Color(white: 0.5))
                    .padding(.vertical, 12)
                    .padding(.leading, 10)
                    .padding(.trailing, 8)
                    .accessibilityHidden(true)
                Rectangle()
                    .fill(Color.white.opacity(0.08))
                    .frame(width: 1)
            }
            ScrollView(.horizontal, showsIndicators: true) {
                Text(attributedCode)
                    .font(.system(size: 12, weight: .regular, design: .monospaced))
                    .textSelection(.enabled)
                    .lineSpacing(3)
                    .padding(12)
            }
        }
        .overlay(alignment: .topTrailing) {
            if !languageLabel.isEmpty {
                Text(languageLabel)
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .tracking(0.6)
                    .foregroundStyle(Color(white: 0.6))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
                    .padding(6)
                    .accessibilityLabel("Language: \(language)")
            }
        }
        .background(Color.black.opacity(0.35))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var languageLabel: String {
        let trimmed = language.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.lowercased() != "unknown", trimmed.lowercased() != "text" else { return "" }
        return trimmed.uppercased()
    }

    private var attributedCode: AttributedString {
        var attr = AttributedString(code)
        attr.foregroundColor = Color(white: 0.85) // Base color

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
                // A SwiftUI colour: an NSColor lands in the AppKit attribute
                // scope, which `Text` ignores — the code rendered all white.
                attr[start..<end].foregroundColor = Color(nsColor: color)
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
                .fill(Color.statusSuccess)
                .frame(width: 5, height: 5)
                .shadow(color: .statusSuccess.opacity(0.5), radius: 2)

            Text("Screen")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundStyle(.statusSuccess.opacity(0.8))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(Color.statusSuccess.opacity(isHovered ? 0.15 : 0.08))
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
