import AppKit
import Combine
import Foundation
import SwiftUI

// MARK: - ScreenCaptureViewModel

/// Orchestrates the unified screen capture → analysis → solution pipeline.
/// Singleton so state persists across overlay show/hide cycles (the OverlayView
/// is removed from the tree on hide, which would destroy @StateObject instances).
@MainActor
public final class ScreenCaptureViewModel: ObservableObject {

    public static let shared = ScreenCaptureViewModel()

    // MARK: - Published State

    @Published public var isCapturing: Bool = false
    @Published public var isAnalyzing: Bool = false

    /// True for the whole capture-then-analyze flow.
    ///
    /// `isCapturing` and `isAnalyzing` are *display* state and do not overlap:
    /// `isCapturing` is cleared as soon as the thumbnail is ready so the user
    /// sees it immediately, while `isAnalyzing` only becomes true once the
    /// vision service sets it and the Combine binding propagates. Between those
    /// two moments both were false, and the entry guard read them directly — so
    /// a second hotkey press in that window started a second capture and a
    /// second billable vision call for one user intent.
    private var isCaptureFlowActive = false
    @Published public var isSolving: Bool = false
    @Published public var screenAnalysis: ScreenAnalysis?

    /// Code detail of the current analysis, or nil when the screen was not code.
    public var analysisResult: CodeAnalysisResult? {
        guard let screenAnalysis, screenAnalysis.kind == .code else { return nil }
        return screenAnalysis.code
    }
    @Published public var solution: CodeSolution?
    @Published public var screenContext: String = ""
    @Published public var captureThumbnail: NSImage?
    @Published public var errorMessage: String?
    @Published public var showCodePanel: Bool = false {
        didSet {
            if oldValue != showCodePanel {
                NotificationCenter.default.post(name: .codePanelToggled, object: showCodePanel)
            }
        }
    }
    @Published public var selectedTab: CodeTab = .screen
    @Published public var captureStatus: String = ""
    @Published public var showTargetPicker: Bool = false

    /// Mirrors STTService.isListening so UI can gate the capture button.
    @Published public var isMeetingActive: Bool = false

    private var statusClearTask: Task<Void, Never>?
    private var statusClearID = UUID()

    /// Every capture analysed during the current meeting, oldest first.
    ///
    /// `analysisResult` and `solution` only ever hold the most recent capture,
    /// so without this the session report had nothing to record. Cleared with
    /// the rest of the capture state when a meeting ends — `finishMeeting()`
    /// reads it before tearing the pipeline down.
    @Published public private(set) var sessionCaptures: [ReportCapture] = []

    /// Panel tabs.
    ///
    /// `screen` is the tab every capture lands on, whatever kind of surface it
    /// was; `solution` exists only for a code screen that actually poses a
    /// problem, so the panel never shows a tab that can only ever be empty.
    public enum CodeTab: String, CaseIterable {
        case screen = "Screen"
        case solution = "Solution"
    }

    /// Tabs to render for the current analysis.
    public var visibleTabs: [CodeTab] {
        (screenAnalysis?.warrantsSolutionCall ?? false) ? [.screen, .solution] : [.screen]
    }

    // MARK: - Private

    private let captureService = ScreenCaptureService.shared
    private let analysisService = CodeAnalysisService.shared
    private var cancellables = Set<AnyCancellable>()

    // MARK: - Init

    private init() {
        subscribeToEvents()
        bindAnalysisService()
        bindSTTService()
    }

    private func subscribeToEvents() {
        EventBus.shared.subscribe(filter: {
            if case .screenCaptureRequested = $0 { return true }
            return false
        }) { [weak self] _ in
            Task { @MainActor in
                self?.captureAndAnalyze()
            }
        }
        .store(in: &cancellables)
    }

    /// Mirrors STTService.isListening so the camera button disables when no meeting is running.
    private func bindSTTService() {
        STTService.shared.$isListening
            .receive(on: DispatchQueue.main)
            .sink { [weak self] listening in
                self?.isMeetingActive = listening
                if !listening {
                    self?.clearSensitiveCaptureState()
                }
            }
            .store(in: &cancellables)
    }

    private func bindAnalysisService() {
        // Mirror analysis service state for UI binding
        analysisService.$isAnalyzing
            .receive(on: DispatchQueue.main)
            .assign(to: &$isAnalyzing)

        analysisService.$isSolvingCode
            .receive(on: DispatchQueue.main)
            .assign(to: &$isSolving)

        // Reveal the answer the moment it exists, rather than only at the end of
        // `captureAndAnalyze`. That covers regeneration and any future caller,
        // and means a solution can never land silently behind the Problem tab.
        analysisService.$solution
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newSolution in
                guard let self else { return }
                self.solution = newSolution
                guard let newSolution else { return }
                self.recordSolutionOnLatestCapture(newSolution)
                withAnimation(.easeInOut(duration: 0.2)) {
                    self.selectedTab = .solution
                }
            }
            .store(in: &cancellables)

        analysisService.$errorMessage
            .receive(on: DispatchQueue.main)
            .sink { [weak self] msg in
                if let msg, !msg.isEmpty {
                    self?.errorMessage = msg
                }
            }
            .store(in: &cancellables)
    }

    // MARK: - Main Action

    public var availableTargets: [ScreenCaptureService.CaptureTarget] {
        captureService.availableTargets
    }

    public var selectedTarget: ScreenCaptureService.CaptureTarget? {
        captureService.selectedTarget
    }

    public func presentTargetPicker() {
        guard isMeetingActive else {
            captureStatus = "Start a meeting first"
            return
        }
        Task {
            await captureService.refreshAvailableTargets()
            errorMessage = captureService.errorMessage
            showTargetPicker = true
        }
    }

    public func selectTarget(_ target: ScreenCaptureService.CaptureTarget) {
        captureService.selectTarget(target)
        errorMessage = nil
    }

    public func captureSelectedTarget() {
        guard selectedTarget != nil else {
            errorMessage = "Choose one window to analyze."
            return
        }
        showTargetPicker = false
        captureAndAnalyze()
    }

    /// The single unified action: capture → analyze → solve (if code found).
    /// Called by ⌥⌘S hotkey or the capture button in the overlay header.
    public func captureAndAnalyze() {
        // Meeting must be active — screenshots are only meaningful during a live session
        guard isMeetingActive else {
            captureStatus = "Start a meeting first"
            scheduleStatusClear(after: 2.0, matching: captureStatus)
            return
        }

        // Multimodal gate — same tier the server enforces.
        guard SubscriptionService.shared.canUseVision else {
            errorMessage = SubscriptionService.shared.visionUnavailableReason
            return
        }

        guard !isCaptureFlowActive, !isCapturing, !isAnalyzing else {
            // Let user know a capture is already in progress
            captureStatus = "Already processing…"
            scheduleStatusClear(after: 1.5, matching: captureStatus)
            return
        }

        guard captureService.selectedTarget != nil else {
            presentTargetPicker()
            return
        }

        isCaptureFlowActive = true
        isCapturing = true
        errorMessage = nil
        screenAnalysis = nil
        solution = nil
        screenContext = ""
        captureThumbnail = nil
        captureStatus = "Capturing selected window…"

        // Immediately show code panel to preview capture
        showCodePanel = true
        selectedTab = .screen

        Task {
            // Released on every exit path, including the early returns below.
            defer { isCaptureFlowActive = false }

            // 1. Capture screen
            guard let capture = await captureService.captureScreenPayload() else {
                isCapturing = false
                errorMessage = captureService.errorMessage ?? "Screen capture failed."
                captureStatus = ""
                return
            }
            let base64 = capture.base64JPEG

            if let data = Data(base64Encoded: base64) {
                self.captureThumbnail = NSImage(data: data)
            }

            isCapturing = false // Display thumbnail immediately by exiting capturing state

            // 2. Read the screen — one vision call, whatever kind of surface it is
            captureStatus = "Reading screen…"
            guard let result = await analysisService.analyzeScreenshot(
                imageBase64: base64,
                precomputedSignature: capture.signature
            ) else {
                errorMessage = analysisService.errorMessage ?? "Could not read that window."
                captureStatus = ""
                return
            }

            screenAnalysis = result
            recordCapture(result)
            screenContext = result.screenContext

            // Credit balance is display-only here, and the capture is already
            // paid for. Awaiting it added a network round-trip between the
            // analysis landing and the panel showing it.
            Task { await SubscriptionService.shared.refresh() }

            // Sync screen context to ConversationContextManager for AI response enrichment
            ConversationContextManager.shared.screenContext = result.screenContext

            // Publish screen context for AI response enrichment
            if !result.screenContext.isEmpty {
                EventBus.shared.publish(.screenContextUpdated(context: result.screenContext))
            }

            // Publish analysis completion
            EventBus.shared.publish(.codeAnalysisComplete(containsCode: result.code.containsCode))

            // 3. Escalate to a solution only when the screen poses a problem.
            //    Code merely being visible is not enough — see
            //    `ScreenAnalysis.warrantsSolutionCall`.
            //    `generateSolution` awaits its own work, so by the time this
            //    returns the solution has either landed or failed. The tab switch
            //    itself is driven by the `$solution` subscription.
            if result.warrantsSolutionCall {
                captureStatus = "Working out the answer…"
                await analysisService.generateSolution(for: result.code)
            }
            // Every other kind: the panel stays open showing what was read.

            // Show brief completion status then auto-clear
            let doneStatus = Self.completionStatus(for: result)
            captureStatus = doneStatus
            scheduleStatusClear(after: 2.5, matching: doneStatus)
        }
    }

    private func scheduleStatusClear(after seconds: TimeInterval, matching expectedStatus: String) {
        statusClearTask?.cancel()
        let clearID = UUID()
        statusClearID = clearID
        statusClearTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(seconds))
            } catch {
                return
            }

            guard let self,
                  !Task.isCancelled,
                  self.statusClearID == clearID,
                  self.captureStatus == expectedStatus else {
                return
            }
            self.captureStatus = ""
            self.statusClearTask = nil
        }
    }

    /// The one-word outcome shown under the capture button.
    ///
    /// Reports what happened rather than a generic "Done": a screen the model
    /// could not read must not look the same as one it understood.
    static func completionStatus(for analysis: ScreenAnalysis) -> String {
        guard analysis.hasInsight else { return "Couldn't read that" }
        if analysis.warrantsSolutionCall { return "Answer ready" }
        return "\(analysis.kind.displayName) read"
    }

    // MARK: - Session Capture Log

    /// Append a freshly analysed capture to the session log.
    ///
    /// The report now records what the screen said, not just that a screenshot
    /// happened: a slide contributes its headline and figures the same way a
    /// coding problem contributes its statement.
    private func recordCapture(_ analysis: ScreenAnalysis) {
        sessionCaptures.append(
            ReportCapture(
                capturedAt: Date(),
                screenContext: analysis.screenContext,
                problemType: analysis.kind == .code
                    ? analysis.code.problemType.displayName
                    : analysis.kind.displayName,
                language: analysis.code.language,
                problemText: Self.reportText(for: analysis),
                containsCode: analysis.code.containsCode
            )
        )
    }

    /// What the report shows as the body of a capture.
    static func reportText(for analysis: ScreenAnalysis) -> String {
        if !analysis.code.problemStatement.isEmpty {
            return analysis.code.problemStatement
        }
        var lines: [String] = []
        if !analysis.headline.isEmpty { lines.append(analysis.headline) }
        lines.append(contentsOf: analysis.keyPoints.map { "• \($0)" })
        if !analysis.watchOut.isEmpty { lines.append("Watch: \(analysis.watchOut)") }
        return lines.isEmpty ? analysis.screenContext : lines.joined(separator: "\n")
    }

    /// Attach a generated solution to the capture it belongs to.
    ///
    /// Regeneration replaces the stored solution rather than adding a row — the
    /// report should show what the user ended up with, not every attempt.
    private func recordSolutionOnLatestCapture(_ solution: CodeSolution) {
        guard let index = sessionCaptures.indices.last else { return }
        let existing = sessionCaptures[index]
        sessionCaptures[index] = ReportCapture(
            id: existing.id,
            capturedAt: existing.capturedAt,
            screenContext: existing.screenContext,
            problemType: existing.problemType,
            language: existing.language,
            problemText: existing.problemText,
            containsCode: existing.containsCode,
            solutionApproach: solution.approach,
            solutionCode: solution.code
        )
    }

    // MARK: - Solution Regeneration

    /// Regenerates the solution for the current problem.
    public func regenerateSolution() {
        guard let analysis = screenAnalysis, analysis.warrantsSolutionCall else { return }
        let result = analysis.code
        solution = nil
        selectedTab = .solution

        Task {
            await analysisService.generateSolution(for: result)
        }
    }

    // MARK: - Dismiss

    /// Dismisses the code panel and clears state.
    public func dismiss() {
        statusClearTask?.cancel()
        statusClearTask = nil
        showCodePanel = false
        screenAnalysis = nil
        solution = nil
        screenContext = ""
        captureThumbnail = nil
        errorMessage = nil
        captureStatus = ""
        analysisService.reset()
        captureService.clearCapture()
        ConversationContextManager.shared.screenContext = ""
    }

    private func clearSensitiveCaptureState() {
        statusClearTask?.cancel()
        statusClearTask = nil
        showTargetPicker = false
        showCodePanel = false
        screenAnalysis = nil
        solution = nil
        screenContext = ""
        captureThumbnail = nil
        captureStatus = ""
        // Captures are session-scoped and hold screen content, so they go with
        // the rest of the sensitive state. `finishMeeting()` snapshots them into
        // the report before it stops the pipeline, which is what triggers this.
        sessionCaptures = []
        ConversationContextManager.shared.screenContext = ""
        analysisService.reset()
        // The dedup cache holds readings of the user's screen, so it ends with
        // the meeting rather than with the panel.
        analysisService.clearAnalysisCache()
        captureService.clearSensitiveState()
    }

    // MARK: - Access Gating

    /// Whether the current plan reaches any multimodal path.
    public var isPremiumUser: Bool {
        SubscriptionService.shared.canUseVision
    }

    /// Whether the sharper vision model is available, as opposed to the basic
    /// Gemini path Starter gets.
    public var hasAdvancedVision: Bool {
        SubscriptionService.shared.canUseAdvancedVision
    }
}
