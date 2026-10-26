import MeetingFlowCore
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

/// Keys the panel answers to once it has the keyboard (⌥⌘T, or a click).
///
/// Kept as data so the hint row and the key handler cannot disagree.
enum CapturePanelKeys {
    static let hint = "1–6 follow-ups · J/K scroll · T tab · L typing · C copy · ←/→ history · Esc"
}

// MARK: - CodePanelView

/// The capture panel: what was read off the screen, and — for a problem — the
/// solution, with follow-ups that work from the same reading.
struct CodePanelView: View {
    @ObservedObject var viewModel: ScreenCaptureViewModel
    var maximumContentHeight: CGFloat = .infinity
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var copiedProblem = CopyConfirmation()
    @State private var copiedSolution = CopyConfirmation()
    @State private var copiedSay = CopyConfirmation()
    @AppStorage("codePanelHeight") private var savedCodePanelHeight: Double = 340
    @State private var codePanelHeight: CGFloat = CodePanelResizeBehavior.defaultHeight
    @State private var resizeStartHeight: CGFloat?
    @State private var isResizeHovered = false
    @State private var anchorIndex = 0
    @FocusState private var hasKeyboard: Bool
    /// The panel takes keys only after the user hands it the keyboard (⌥⌘T or
    /// a click on the panel). Showing the overlay makes it the key window, and
    /// a panel that grabbed focus by default turned whatever the user was
    /// typing elsewhere into commands — "1" sent a billable Optimize request.
    @State private var keyboardArmed = false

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
            resizeHandle
            codeHeader
            Divider().opacity(0.15)

            // Content area. Real (potentially long) content gets the
            // user-resizable height; transient states collapse to a compact card
            // so the panel doesn't render as a large mostly-empty box.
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

            if hasKeyboard && keyboardArmed {
                Text(CapturePanelKeys.hint)
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.04))
                    .transition(.opacity)
            }
        }
        .background(colorScheme == .dark ? Color(white: 0.12) : Color(white: 0.97))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(hasKeyboard && keyboardArmed ? Color.statusInfo.opacity(0.55) : Color.adaptiveStroke, lineWidth: 1)
        )
        // A hairline of the kind's colour along the top edge: the only
        // always-visible signal of what the panel is currently about.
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
        .animation(.easeInOut(duration: 0.15), value: hasKeyboard)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .focusable(keyboardArmed)
        .focusEffectDisabled()
        .focused($hasKeyboard)
        .onKeyPress(phases: .down, action: handleKey)
        .simultaneousGesture(TapGesture().onEnded { armKeyboard() })
        .onChange(of: viewModel.focusRequest) { _, _ in armKeyboard() }
        .onChange(of: hasKeyboard) { _, focused in
            // Losing focus (a click elsewhere, Esc) disarms until asked again.
            if !focused { keyboardArmed = false }
            viewModel.panelHasKeyboard = focused && keyboardArmed
        }
        .onDisappear {
            keyboardArmed = false
            viewModel.panelHasKeyboard = false
        }
        // SwiftUI keeps focus inside a window that is no longer key, so a panel
        // armed once would come back armed the next time the overlay is shown.
        // Any of this app's windows resigning key disarms it.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            keyboardArmed = false
            hasKeyboard = false
            viewModel.panelHasKeyboard = false
        }
        .onChange(of: viewModel.selectedTab) { _, _ in anchorIndex = 0 }
        .onAppear {
            codePanelHeight = CodePanelResizeBehavior.clamped(CGFloat(savedCodePanelHeight))
        }
        .onChange(of: savedCodePanelHeight) { _, newHeight in
            guard resizeStartHeight == nil else { return }
            codePanelHeight = CodePanelResizeBehavior.clamped(CGFloat(newHeight))
        }
    }

    // MARK: - Keyboard

    private func armKeyboard() {
        keyboardArmed = true
        // Focus can only move onto the view once it is focusable, which takes
        // effect on the next update.
        DispatchQueue.main.async { hasKeyboard = true }
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard keyboardArmed, hasKeyboard else { return .ignored }
        switch press.key {
        case .downArrow: viewModel.scroll(by: 1); return .handled
        case .upArrow: viewModel.scroll(by: -1); return .handled
        case .leftArrow: viewModel.showPreviousCapture(); return .handled
        case .rightArrow: viewModel.showNextCapture(); return .handled
        case .tab: viewModel.cycleTab(); return .handled
        case .escape:
            if viewModel.isBusyOnCurrent {
                viewModel.cancelWork()
            } else {
                hasKeyboard = false
                withAnimation(.easeInOut(duration: 0.2)) { viewModel.dismiss() }
            }
            return .handled
        default: break
        }
        guard press.modifiers.isEmpty || press.modifiers == .shift else { return .ignored }
        switch press.characters.lowercased() {
        case "1", "2", "3", "4", "5", "6":
            viewModel.runFollowUp(at: Int(press.characters) ?? 0)
        case "j": viewModel.scroll(by: 1)
        case "k": viewModel.scroll(by: -1)
        case "t": viewModel.cycleTab()
        case "l": viewModel.toggleTypingMode()
        case "r": viewModel.regenerateSolution()
        case "[": viewModel.showPreviousCapture()
        case "]": viewModel.showNextCapture()
        case "c": copyFocusedText()
        default: return .ignored
        }
        return .handled
    }

    private func copyFocusedText() {
        if viewModel.selectedTab == .solution, let code = viewModel.solution?.code, !code.isEmpty {
            copy(code, confirmation: copiedSolution)
        } else if let say = viewModel.screenAnalysis?.say, !say.isEmpty {
            copy(say, confirmation: copiedSay)
        }
    }

    private func copy(_ text: String, confirmation: CopyConfirmation) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        confirmation.flash()
    }

    /// Scroll anchors for the tab on screen, top to bottom. J/K step between them.
    private var anchors: [String] {
        switch viewModel.selectedTab {
        case .screen:
            var ids = ["screen-top"]
            if viewModel.screenAnalysis?.keyPoints.isEmpty == false { ids.append("screen-points") }
            if viewModel.screenAnalysis?.code.containsCode == true { ids.append("screen-code") }
            if viewModel.note != nil { ids.append("note") }
            if !viewModel.followUpActions.isEmpty { ids.append("actions") }
            return ids
        case .solution:
            guard let solution = viewModel.solution else { return ["solution-top"] }
            var ids = ["solution-top", "solution-code"]
            if !solution.checks.isEmpty || !solution.edgeCases.isEmpty { ids.append("solution-checks") }
            if !solution.explanation.isEmpty { ids.append("solution-explanation") }
            if viewModel.note != nil { ids.append("note") }
            if !viewModel.followUpActions.isEmpty { ids.append("actions") }
            return ids
        }
    }

    private func follow(_ step: Int, with proxy: ScrollViewProxy) {
        if viewModel.isTypingMode {
            withAnimation(.easeOut(duration: 0.15)) {
                proxy.scrollTo("code-line-\(viewModel.typingLine + 1)", anchor: .center)
            }
            return
        }
        let ids = anchors
        anchorIndex = min(max(0, anchorIndex + step), ids.count - 1)
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            proxy.scrollTo(ids[anchorIndex], anchor: .top)
        }
    }

    // MARK: - Content State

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

    private func tabTitle(_ tab: ScreenCaptureViewModel.CodeTab) -> String {
        tab == .solution && viewModel.isDebugging ? "Fix" : tab.rawValue
    }

    private var codeHeader: some View {
        HStack(spacing: 8) {
            // Tabs sit first because they are the only control here that
            // changes what you are looking at. A single-tab picker is not a
            // choice, so it is hidden rather than shown permanently selected.
            if viewModel.visibleTabs.count == 1 {
                Label("Screen insight", systemImage: "macwindow")
                    .font(.system(size: 12, weight: .semibold))
            } else {
                HStack(spacing: 2) {
                    ForEach(viewModel.visibleTabs, id: \.self) { tab in
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                viewModel.selectedTab = tab
                            }
                        } label: {
                            Text(tabTitle(tab))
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
                .help("Switch tab (⌥⌘T)")
            }

            if viewModel.records.count > 1 {
                historyPager
            }

            Spacer(minLength: 8)

            if !viewModel.captureStatus.isEmpty {
                Text(viewModel.captureStatus)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
            }

            if viewModel.isBusyOnCurrent {
                headerIconButton(systemName: "stop.fill", help: "Stop (Esc)") { viewModel.cancelWork() }
            }

            headerIconButton(systemName: "xmark", help: "Close capture panel") {
                withAnimation(.easeInOut(duration: 0.2)) { viewModel.dismiss() }
            }
        }
        .animation(.easeInOut(duration: 0.18), value: viewModel.captureStatus)
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
    }

    /// Earlier captures in this meeting. Paging is free: nothing is re-read.
    private var historyPager: some View {
        HStack(spacing: 2) {
            Button(action: viewModel.showPreviousCapture) {
                Image(systemName: "chevron.left").font(.system(size: 9, weight: .bold))
                    .frame(width: 20, height: 22)
            }
            .buttonStyle(.plain)
            .disabled(!viewModel.hasPreviousCapture)
            .help("Earlier capture (←)")

            Text("\(viewModel.currentIndex + 1)/\(viewModel.records.count)")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)

            Button(action: viewModel.showNextCapture) {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                    .frame(width: 20, height: 22)
            }
            .buttonStyle(.plain)
            .disabled(!viewModel.hasNextCapture)
            .help("Later capture (→)")
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 2)
        .background(Capsule().fill(Color.primary.opacity(0.05)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Capture \(viewModel.currentIndex + 1) of \(viewModel.records.count)")
    }

    /// Uniform circular control for the header.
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

    /// What was read off the screen, whatever kind of screen it was.
    private var screenTab: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 12) {
                    Color.clear.frame(height: 0).id("screen-top")
                    screenTabContent
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 14)
                .background(
                    GeometryReader { geometry in
                        Color.clear.preference(key: ScreenTabContentHeightKey.self, value: geometry.size.height)
                    }
                )
            }
            .background(
                GeometryReader { geometry in
                    Color.clear.preference(key: ScreenTabViewportHeightKey.self, value: geometry.size.height)
                }
            )
            .onPreferenceChange(ScreenTabContentHeightKey.self) { screenContentHeight = $0 }
            .onPreferenceChange(ScreenTabViewportHeightKey.self) { screenViewportHeight = $0 }
            .overlay(alignment: .bottom) {
                if screenTabOverflows { moreBelowCue }
            }
            .onReceive(viewModel.scrollRequests) { follow($0, with: proxy) }
        }
    }

    @ViewBuilder
    private var screenTabContent: some View {
        if viewModel.isCapturing && viewModel.screenAnalysis == nil && viewModel.captureThumbnail == nil {
            capturingView
        } else if viewModel.isAnalyzing && viewModel.isBusyOnCurrent {
            analyzingView
        } else if let analysis = viewModel.screenAnalysis {
            if analysis.hasInsight {
                insightView(analysis)
                if analysis.code.containsCode {
                    problemDetailsView(result: analysis.code)
                        .id("screen-code")
                }
                // A solvable problem keeps its follow-ups on the solution tab.
                if !analysis.warrantsSolutionCall {
                    noteAndActions
                }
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
            emptyStateView(icon: "camera.viewfinder", title: "Nothing captured yet",
                           message: "Press \(MeetingShortcut.captureLabel), then drag an area, click a window, or press F for the whole screen.")
        }
        if let error = viewModel.errorMessage, viewModel.screenAnalysis != nil {
            inlineError(error)
        }
    }

    /// Fade plus chevron along the bottom edge when the reading runs past the
    /// visible area. Shown only when the content actually overflows.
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

    /// The kind-agnostic reading: headline, what to say, the facts, the
    /// question to ask, the risk — ordered by what a person mid-meeting needs
    /// first.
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

            if !analysis.say.isEmpty {
                insightCallout(icon: "quote.bubble.fill", label: "Say", text: analysis.say,
                               tint: accent, copy: copiedSay)
            }

            if !analysis.keyPoints.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(Array(analysis.keyPoints.enumerated()), id: \.offset) { _, point in
                        factRow(point, accent: accent, isFlow: analysis.kind == .diagram)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .id("screen-points")
            }

            if !analysis.ask.isEmpty {
                insightCallout(icon: "questionmark.bubble.fill", label: "Ask", text: analysis.ask,
                               tint: accent, copy: copiedProblem)
            }

            if !analysis.watchOut.isEmpty {
                insightCallout(icon: "exclamationmark.triangle.fill", label: "Watch", text: analysis.watchOut,
                               tint: .statusWarning, copy: nil)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Kind badge on the left, what was read on the right.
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

                if analysis.code.containsCode, !analysis.code.language.isEmpty {
                    Text(analysis.code.language.capitalized)
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                }
            }

            Spacer(minLength: 8)

            if !viewModel.sourceName.isEmpty {
                Text(viewModel.sourceName)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 150, alignment: .trailing)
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
                    .help("What was read")
            }
        }
    }

    /// One fact, marked with an accent rail. A diagram's facts are flows
    /// ("A → B: …"), so the arrow is drawn in the accent to read as a link.
    private func factRow(_ text: String, accent: Color, isFlow: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Capsule()
                .fill(accent.opacity(0.55))
                .frame(width: 2.5)

            Text(isFlow ? flowText(text, accent: accent) : AttributedString(text))
                .font(.system(size: 12.5))
                .foregroundStyle(.primary.opacity(0.92))
                .lineSpacing(3.5)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func flowText(_ text: String, accent: Color) -> AttributedString {
        var attributed = AttributedString(text)
        var searchStart = attributed.startIndex
        while let range = attributed[searchStart...].range(of: "→") {
            attributed[range].foregroundColor = accent
            attributed[range].font = .system(size: 12.5, weight: .bold)
            searchStart = range.upperBound
        }
        return attributed
    }

    /// A labelled callout. `Say` and `Ask` are copyable because the user may
    /// want to paste them into chat rather than say them.
    private func insightCallout(
        icon: String,
        label: String,
        text: String,
        tint: Color,
        copy: CopyConfirmation?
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
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 1)

            Spacer(minLength: 0)

            if let copy {
                copyButton(text: text, confirmation: copy)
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

    /// Shown when the model returned nothing usable about the screen.
    ///
    /// Deliberately distinct from a reading: a screen that could not be read
    /// must not look like one that was understood.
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
                        Text("Couldn't read that")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                    }

                    Text("Nothing legible was captured. Try a tighter area around the content, or bring the window to the front first.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        pillButton("Capture again", icon: "camera.viewfinder", hint: MeetingShortcut.captureLabel, prominent: true) {
                            viewModel.beginCapture()
                        }
                        if viewModel.canRecapture {
                            pillButton("Recapture", icon: "arrow.clockwise", hint: MeetingShortcut.recaptureLabel, prominent: false) {
                                viewModel.recaptureLast()
                            }
                        }
                    }
                    .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 130, alignment: .top)
        .padding(.vertical, 12)
    }

    private func pillButton(_ title: String, icon: String, hint: String?, prominent: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                Text(title)
                if let hint {
                    Text(hint).opacity(0.6)
                }
            }
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(prominent ? Color.statusInfo.opacity(0.15) : Color.primary.opacity(0.06))
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Follow-ups

    /// The latest follow-up note, then the follow-up chips.
    @ViewBuilder
    private var noteAndActions: some View {
        if let note = viewModel.note {
            noteCard(note)
                .id("note")
        }
        if !viewModel.followUpActions.isEmpty {
            followUpChips
                .id("actions")
        }
    }

    private func noteCard(_ note: CaptureNote) -> some View {
        let tint = viewModel.screenAnalysis?.kind.accent ?? .statusInfo
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: note.action.iconName)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(tint)
                Text(note.action.label.uppercased())
                    .font(.system(size: 8.5, weight: .black, design: .rounded))
                    .tracking(1.1)
                    .foregroundStyle(tint)
                Spacer(minLength: 0)
                if note.isStreaming {
                    ProgressView().controlSize(.mini)
                } else {
                    copyButton(text: note.text, confirmation: copiedProblem)
                }
            }
            Text(note.text.isEmpty ? "…" : note.text)
                .font(.system(size: 12.5))
                .foregroundStyle(.primary.opacity(0.95))
                .lineSpacing(3.5)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.primary.opacity(0.05))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(tint.opacity(0.25), lineWidth: 0.75))
        )
    }

    /// Numbered chips: the number is the key that runs it once the panel has
    /// the keyboard. Each one is a text request built from this reading — no
    /// screenshot is uploaded again.
    private var followUpChips: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionLabel("ASK NEXT")
            FlowLayout(spacing: 6) {
                ForEach(Array(viewModel.followUpActions.enumerated()), id: \.offset) { index, action in
                    Button { viewModel.runFollowUp(action) } label: {
                        HStack(spacing: 5) {
                            Text("\(index + 1)")
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(width: 14, height: 14)
                                .background(RoundedRectangle(cornerRadius: 3.5).fill(Color.primary.opacity(0.08)))
                            Image(systemName: action.iconName)
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(action.label)
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                        }
                        .foregroundStyle(Color.primary.opacity(0.85))
                        .padding(.leading, 5)
                        .padding(.trailing, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                        .overlay(Capsule().strokeBorder(Color.adaptiveStroke, lineWidth: 0.5))
                    }
                    .buttonStyle(.overlayPress)
                    .help("\(action.label) — key \(index + 1). Uses AI credits.")
                }
            }
        }
        .padding(.top, 2)
    }

    // MARK: - Solution Tab

    private var solutionTab: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 12) {
                    Color.clear.frame(height: 0).id("solution-top")
                    if let solution = viewModel.solution {
                        solutionToolbar(solution)
                        solutionDetailsView(sol: solution)
                        noteAndActions
                    } else if viewModel.isSolving {
                        loadingView(text: viewModel.isDebugging ? "Finding the fix…" : "Writing the solution…")
                    } else if let error = viewModel.errorMessage {
                        inlineError(error)
                        pillButton("Try again", icon: "arrow.clockwise", hint: "R", prominent: true) {
                            viewModel.regenerateSolution()
                        }
                    } else if viewModel.isBusyOnCurrent {
                        loadingView(text: "Reading the screen…")
                    } else {
                        emptyStateView(icon: "lightbulb.slash", title: "No solution yet",
                                       message: "A solution is written when the screen poses a problem.")
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 12)
            }
            .onReceive(viewModel.scrollRequests) { follow($0, with: proxy) }
        }
    }

    /// Language, typing mode and regenerate, above the solution.
    private func solutionToolbar(_ solution: CodeSolution) -> some View {
        HStack(spacing: 6) {
            Menu {
                languageChoice("Match the screen", value: CodingLanguagePreference.auto)
                Divider()
                ForEach(CodingLanguagePreference.choices, id: \.self) { language in
                    languageChoice(language, value: language)
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                    Text(solution.language)
                    Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold))
                }
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(viewModel.isDebugging || viewModel.isBusyOnCurrent)
            .help(viewModel.isDebugging ? "A fix stays in the code's own language" : "Solution language — changing it writes a new solution")

            toolbarButton(viewModel.isTypingMode ? "Typing on" : "Typing mode", icon: "keyboard",
                          isOn: viewModel.isTypingMode, help: "Big numbered code, one line at a time with ⌥⌘J / ⌥⌘K (L)") {
                viewModel.toggleTypingMode()
            }

            Spacer(minLength: 4)

            if !solution.code.isEmpty {
                copyButton(text: solution.code, confirmation: copiedSolution)
            }

            toolbarButton("Regenerate", icon: "arrow.trianglehead.2.counterclockwise", isOn: false,
                          help: "Write a different solution (R). Uses AI credits.") {
                viewModel.regenerateSolution()
            }
            .disabled(viewModel.isBusyOnCurrent)
        }
    }

    @ViewBuilder
    private func languageChoice(_ title: String, value: String) -> some View {
        Button {
            viewModel.setSolutionLanguage(value)
        } label: {
            if viewModel.languagePreference == value {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }

    private func toolbarButton(_ title: String, icon: String, isOn: Bool, help: String,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .foregroundStyle(isOn ? Color.statusInfo : .secondary)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(Capsule().fill(isOn ? Color.statusInfo.opacity(0.14) : Color.primary.opacity(0.06)))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: - Detail Views

    private var capturingView: some View {
        captureLoadingView(isReading: false)
    }

    private var analyzingView: some View {
        captureLoadingView(isReading: true)
    }

    /// The same compact progress surface stays mounted across capture and
    /// analysis, so the panel does not jump between unrelated layouts.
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
                        .accessibilityLabel("Captured preview")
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
                Text(isReading ? "Reading the screen" : "Capturing")
                    .font(.system(size: 13, weight: .semibold))
                Text(isReading
                     ? "Finding what it says, the numbers on it, and what to say…"
                     : "Only what you picked is captured; this app's windows never are.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ProgressView()
                    .progressViewStyle(.linear)
                    .tint(.statusInfo)
                    .accessibilityLabel(isReading ? "Reading screen" : "Capturing")
                HStack(spacing: 10) {
                    Label("Capture", systemImage: isReading ? "checkmark.circle.fill" : "circle.dotted")
                        .foregroundStyle(isReading ? Color.statusSuccess : .primary)
                    Label("Read", systemImage: isReading ? "circle.dotted" : "circle")
                        .foregroundStyle(isReading ? Color.primary : .secondary)
                    Label("Solve", systemImage: "circle")
                        .foregroundStyle(.secondary)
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

            Text("Couldn't read the screen")
                .font(.system(size: 13, weight: .semibold, design: .rounded))

            if let error = viewModel.errorMessage {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 8) {
                pillButton("Capture again", icon: "camera.viewfinder", hint: MeetingShortcut.captureLabel, prominent: true) {
                    viewModel.beginCapture()
                }
                if viewModel.canRecapture {
                    pillButton("Recapture", icon: "arrow.clockwise", hint: MeetingShortcut.recaptureLabel, prominent: false) {
                        viewModel.recaptureLast()
                    }
                }
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }

    private func inlineError(_ message: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 10, weight: .semibold))
            Text(message)
                .font(.system(size: 11, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Color.statusWarning)
    }

    private func problemDetailsView(result: CodeAnalysisResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if !result.problemStatement.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        sectionLabel(viewModel.isDebugging ? "FAILURE" : "PROBLEM")
                        Spacer()
                        copyButton(text: result.problemStatement, confirmation: copiedProblem)
                    }
                    Text(result.problemStatement)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(.primary.opacity(0.9))
                        .textSelection(.enabled)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !result.examples.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    sectionLabel("EXAMPLES")
                    ForEach(Array(result.examples.components(separatedBy: " | ").enumerated()), id: \.offset) { _, example in
                        Text(example)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.primary.opacity(0.85))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if !result.extractedCode.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    sectionLabel("CODE ON SCREEN")
                    SyntaxHighlightedCodeView(code: result.extractedCode, language: result.language)
                }
            }

            if !result.constraints.isEmpty {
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
        let isStreaming = viewModel.isSolving && viewModel.isBusyOnCurrent

        return VStack(alignment: .leading, spacing: 16) {
            // The approach is what the user says out loud, so it leads and gets
            // the largest type on the tab — the code is for typing.
            if !sol.approach.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    sectionLabel("SAY THIS", accent: accent)
                    Text(sol.approach)
                        .font(.system(size: 13.5))
                        .foregroundStyle(.primary.opacity(0.92))
                        .lineSpacing(4.5)
                        .textSelection(.enabled)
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
                if !sol.checks.isEmpty {
                    let passing = sol.passingCheckCount
                    complexityBadge(label: "EXAMPLES", value: "\(passing)/\(sol.checks.count) pass",
                                    color: passing == sol.checks.count ? .statusSuccess : .statusWarning)
                }
            }

            if !sol.changes.isEmpty {
                insightCallout(icon: "wrench.and.screwdriver.fill", label: "What changed", text: sol.changes,
                               tint: .statusSuccess, copy: nil)
            }

            if !sol.code.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel(viewModel.isDebugging ? "FIXED CODE" : "SOLUTION", accent: accent)
                    SyntaxHighlightedCodeView(
                        code: sol.code,
                        language: sol.language,
                        changedLines: viewModel.changedSolutionLines,
                        currentLine: viewModel.isTypingMode ? viewModel.typingLine + 1 : nil,
                        fontSize: viewModel.isTypingMode ? 15 : 12,
                        isStreaming: isStreaming
                    )
                    .padding(.vertical, 2)
                }
                .id("solution-code")
            }

            if !sol.checks.isEmpty || !sol.edgeCases.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    if !sol.checks.isEmpty {
                        bulletSection("CHECKED ON THE EXAMPLES", items: sol.checks, accent: accent)
                    }
                    if !sol.edgeCases.isEmpty {
                        bulletSection("EDGE CASES", items: sol.edgeCases, accent: accent)
                    }
                }
                .id("solution-checks")
            }

            if !sol.explanation.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    sectionLabel("HOW IT WORKS", accent: accent)
                    Text(sol.explanation)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(.primary.opacity(0.85))
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .id("solution-explanation")
            }

            if sol.approach.isEmpty && sol.code.isEmpty && !isStreaming {
                emptyStateView(
                    icon: "doc.text.magnifyingglass",
                    title: "Nothing to solve",
                    message: "There's code on screen, but no problem posed with it."
                )
            }
        }
    }

    private func bulletSection(_ title: String, items: [String], accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            sectionLabel(title, accent: accent)
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Circle().fill(accent.opacity(0.6)).frame(width: 4, height: 4)
                    Text(item)
                        .font(.system(size: 12))
                        .foregroundStyle(.primary.opacity(0.88))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - Helpers

    /// A section header, marked with a short accent tick.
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

    private func copyButton(text: String, confirmation: CopyConfirmation) -> some View {
        Button {
            copy(text, confirmation: confirmation)
        } label: {
            CopyConfirmationLabel(isCopied: confirmation.isShown, idle: "Copy", spacing: 3)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(confirmation.isShown ? .statusSuccess : .secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color.primary.opacity(0.06))
                .clipShape(Capsule())
        }
        .buttonStyle(.overlayPress)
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

/// Line-by-line code view with a small lexer.
///
/// One row per line, so a line can be marked as changed (a bug fix) or as the
/// line being typed (typing mode), and scrolled to by id. The lexer is a single
/// pass per line — the old regex-per-keyword highlighter walked the attributed
/// string once per match, which was quadratic and redrew on every streamed
/// token.
struct SyntaxHighlightedCodeView: View {
    let code: String
    let language: String
    var changedLines: Set<Int> = []
    /// 1-based line being typed, in typing mode.
    var currentLine: Int?
    var fontSize: CGFloat = 12
    var isStreaming: Bool = false

    private var lines: [String] {
        code.components(separatedBy: "\n").map { $0.replacingOccurrences(of: "\t", with: "    ") }
    }

    var body: some View {
        let lines = self.lines
        let numberWidth = CGFloat(String(lines.count).count) * fontSize * 0.62 + 4
        let lexer = CodeLexer(language: language)
        let highlighted = lexer.highlight(lines)

        ScrollView(.horizontal, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(highlighted.enumerated()), id: \.offset) { index, line in
                    row(number: index + 1, text: line, numberWidth: numberWidth,
                        isLast: index == highlighted.count - 1)
                }
            }
            .padding(.vertical, 10)
            .padding(.trailing, 12)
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

    private func row(number: Int, text: AttributedString, numberWidth: CGFloat, isLast: Bool) -> some View {
        let isChanged = changedLines.contains(number)
        let isCurrent = currentLine == number
        return HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(isChanged ? "+" : " ")
                .foregroundStyle(Color.statusSuccess)
                .frame(width: fontSize * 0.9)
            Text("\(number)")
                .foregroundStyle(isCurrent ? Color.white : Color(white: 0.5))
                .frame(width: numberWidth, alignment: .trailing)
                .padding(.trailing, 10)
                .accessibilityHidden(true)
            Text(isLast && isStreaming ? text + AttributedString("▍") : text)
                .textSelection(.enabled)
                .fixedSize(horizontal: true, vertical: false)
        }
        .font(.system(size: fontSize, weight: isCurrent ? .semibold : .regular, design: .monospaced))
        .padding(.vertical, fontSize * 0.13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if isCurrent {
                Color.statusInfo.opacity(0.28)
            } else if isChanged {
                Color.statusSuccess.opacity(0.16)
            }
        }
        .opacity(currentLine == nil || isCurrent || abs(number - (currentLine ?? 0)) <= 2 ? 1 : 0.55)
        .id("code-line-\(number)")
    }

    private var languageLabel: String {
        let trimmed = language.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.lowercased() != "unknown", trimmed.lowercased() != "text" else { return "" }
        return trimmed.uppercased()
    }
}

// MARK: - Code lexer

/// A small single-pass highlighter: comments, strings, numbers, keywords,
/// types and function calls. Not a parser — good enough to read code at a
/// glance mid-meeting, and linear in the length of the code.
struct CodeLexer {
    let language: String

    private static let base = Color(white: 0.86)
    private static let keywordColor = Color(red: 0.72, green: 0.56, blue: 1.0)
    private static let stringColor = Color(red: 0.88, green: 0.68, blue: 0.45)
    private static let numberColor = Color(red: 0.72, green: 0.86, blue: 0.52)
    private static let commentColor = Color(white: 0.5)
    private static let typeColor = Color(red: 0.42, green: 0.80, blue: 0.86)
    private static let callColor = Color(red: 0.52, green: 0.72, blue: 1.0)

    private var family: String {
        let lang = language.lowercased()
        switch lang {
        case "py", "python", "python3": return "python"
        case "js", "javascript", "ts", "typescript", "jsx", "tsx": return "js"
        case "c++", "cpp", "c", "objective-c": return "c"
        case "c#", "csharp", "cs": return "csharp"
        case "golang": return "go"
        case "rb": return "ruby"
        case "kt": return "kotlin"
        case "rs": return "rust"
        case "postgresql", "mysql", "sqlite", "tsql": return "sql"
        default: return lang
        }
    }

    private var keywords: Set<String> {
        switch family {
        case "python":
            return ["def", "class", "return", "if", "elif", "else", "for", "while", "import", "from", "as", "in", "not",
                    "and", "or", "is", "None", "True", "False", "try", "except", "finally", "with", "lambda", "yield",
                    "pass", "break", "continue", "raise", "self", "global", "nonlocal", "async", "await"]
        case "js":
            return ["function", "const", "let", "var", "return", "if", "else", "for", "while", "switch", "case", "break",
                    "class", "new", "this", "async", "await", "import", "export", "default", "null", "undefined", "true",
                    "false", "try", "catch", "finally", "throw", "typeof", "instanceof", "of", "in", "interface", "type",
                    "extends", "implements", "continue", "do"]
        case "java", "kotlin", "csharp", "c":
            return ["public", "private", "protected", "static", "class", "void", "int", "long", "double", "float", "char",
                    "bool", "boolean", "string", "return", "if", "else", "for", "while", "new", "this", "null", "true",
                    "false", "try", "catch", "throw", "final", "abstract", "interface", "extends", "implements", "import",
                    "package", "using", "namespace", "const", "auto", "struct", "fun", "val", "var", "override", "break",
                    "continue", "switch", "case", "default", "nullptr", "template", "typename", "vector", "foreach", "in",
                    "do", "sizeof", "unsigned", "include"]
        case "swift":
            return ["func", "class", "struct", "enum", "var", "let", "return", "if", "else", "for", "while", "switch",
                    "case", "guard", "self", "nil", "true", "false", "import", "public", "private", "async", "await",
                    "throw", "throws", "try", "catch", "protocol", "extension", "where", "in", "inout", "break", "continue"]
        case "go":
            return ["func", "package", "import", "return", "if", "else", "for", "range", "var", "const", "type", "struct",
                    "interface", "map", "chan", "go", "defer", "nil", "true", "false", "break", "continue", "switch",
                    "case", "default", "make", "len", "append"]
        case "rust":
            return ["fn", "let", "mut", "return", "if", "else", "for", "while", "loop", "match", "struct", "enum", "impl",
                    "trait", "pub", "use", "mod", "self", "Self", "None", "Some", "Ok", "Err", "true", "false", "in",
                    "as", "ref", "move", "break", "continue", "const", "where"]
        case "ruby":
            return ["def", "end", "class", "module", "return", "if", "elsif", "else", "unless", "while", "until", "do",
                    "nil", "true", "false", "self", "yield", "begin", "rescue", "ensure", "each", "in"]
        case "sql":
            return ["select", "from", "where", "insert", "update", "delete", "create", "table", "alter", "drop", "join",
                    "left", "right", "inner", "outer", "on", "and", "or", "not", "null", "order", "by", "group", "having",
                    "limit", "as", "in", "between", "like", "set", "values", "into", "distinct", "count", "sum", "avg",
                    "min", "max", "case", "when", "then", "else", "end", "with", "over", "partition", "union", "all",
                    "is", "asc", "desc", "rank", "row_number", "dense_rank", "coalesce"]
        default:
            return ["function", "def", "class", "return", "if", "else", "for", "while", "import", "var", "let", "const",
                    "true", "false", "null", "nil", "None"]
        }
    }

    private var lineComment: [String] {
        switch family {
        case "python", "ruby": return ["#"]
        case "sql": return ["--"]
        default: return ["//"]
        }
    }

    private var caseInsensitive: Bool { family == "sql" }

    func highlight(_ lines: [String]) -> [AttributedString] {
        let keywords = caseInsensitive ? Set(self.keywords.map { $0.lowercased() }) : self.keywords
        var inBlockComment = false
        return lines.map { line in
            highlight(line, keywords: keywords, inBlockComment: &inBlockComment)
        }
    }

    private func highlight(_ line: String, keywords: Set<String>, inBlockComment: inout Bool) -> AttributedString {
        var result = AttributedString()
        let chars = Array(line)
        var index = 0

        func emit(_ text: String, _ color: Color) {
            var piece = AttributedString(text)
            piece.foregroundColor = color
            result += piece
        }

        while index < chars.count {
            if inBlockComment {
                let start = index
                while index < chars.count {
                    if chars[index] == "*", index + 1 < chars.count, chars[index + 1] == "/" {
                        index += 2
                        inBlockComment = false
                        break
                    }
                    index += 1
                }
                emit(String(chars[start..<index]), Self.commentColor)
                continue
            }
            let rest = String(chars[index...])
            if lineComment.contains(where: { rest.hasPrefix($0) }) {
                emit(rest, Self.commentColor)
                break
            }
            if family != "python", family != "ruby", family != "sql", rest.hasPrefix("/*") {
                inBlockComment = true
                emit("/*", Self.commentColor)
                index += 2
                continue
            }
            let char = chars[index]
            if char == "\"" || char == "'" || char == "`" {
                let start = index
                index += 1
                while index < chars.count, chars[index] != char {
                    index += chars[index] == "\\" ? 2 : 1
                }
                index = min(index + 1, chars.count)
                emit(String(chars[start..<index]), Self.stringColor)
                continue
            }
            if char.isNumber {
                let start = index
                while index < chars.count, chars[index].isNumber || chars[index] == "." || chars[index] == "_" || chars[index].isHexDigit && chars[start] == "0" {
                    index += 1
                }
                emit(String(chars[start..<index]), Self.numberColor)
                continue
            }
            if char.isLetter || char == "_" {
                let start = index
                while index < chars.count, chars[index].isLetter || chars[index].isNumber || chars[index] == "_" {
                    index += 1
                }
                let word = String(chars[start..<index])
                let key = caseInsensitive ? word.lowercased() : word
                let color: Color
                if keywords.contains(key) {
                    color = Self.keywordColor
                } else if index < chars.count, chars[index] == "(" {
                    color = Self.callColor
                } else if word.first?.isUppercase == true, !caseInsensitive {
                    color = Self.typeColor
                } else {
                    color = Self.base
                }
                emit(word, color)
                continue
            }
            let start = index
            while index < chars.count {
                let next = chars[index]
                if next.isLetter || next.isNumber || next == "_" || next == "\"" || next == "'" || next == "`" { break }
                if lineComment.contains(where: { String(chars[index...]).hasPrefix($0) }) { break }
                if next == "/", index + 1 < chars.count, chars[index + 1] == "*" { break }
                index += 1
            }
            if index == start { index += 1 }
            emit(String(chars[start..<index]), Self.base)
        }
        if result.characters.isEmpty {
            result = AttributedString(" ")
        }
        return result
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
