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
    @Published public var isSolving: Bool = false
    @Published public var analysisResult: CodeAnalysisResult?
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
    @Published public var selectedTab: CodeTab = .problem
    @Published public var captureStatus: String = ""
    @Published public var showTargetPicker: Bool = false

    /// Mirrors STTService.isListening so UI can gate the capture button.
    @Published public var isMeetingActive: Bool = false

    /// Every capture analysed during the current meeting, oldest first.
    ///
    /// `analysisResult` and `solution` only ever hold the most recent capture,
    /// so without this the session report had nothing to record. Cleared with
    /// the rest of the capture state when a meeting ends — `finishMeeting()`
    /// reads it before tearing the pipeline down.
    @Published public private(set) var sessionCaptures: [ReportCapture] = []

    public enum CodeTab: String, CaseIterable {
        case problem = "Problem"
        case solution = "Solution"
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
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                if self?.captureStatus == "Start a meeting first" { self?.captureStatus = "" }
            }
            return
        }

        // Premium gate check
        guard !SubscriptionService.shared.isFreePlan else {
            errorMessage = "Screen capture requires a Starter plan or above."
            return
        }

        guard !isCapturing, !isAnalyzing else {
            // Let user know a capture is already in progress
            captureStatus = "Already processing…"
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                if self?.captureStatus == "Already processing…" { self?.captureStatus = "" }
            }
            return
        }

        guard captureService.selectedTarget != nil else {
            presentTargetPicker()
            return
        }

        isCapturing = true
        errorMessage = nil
        analysisResult = nil
        solution = nil
        screenContext = ""
        captureThumbnail = nil
        captureStatus = "Capturing selected window…"

        // Immediately show code panel to preview capture
        showCodePanel = true
        selectedTab = .problem

        Task {
            // 1. Capture screen
            guard let base64 = await captureService.captureScreen() else {
                isCapturing = false
                errorMessage = captureService.errorMessage ?? "Screen capture failed."
                captureStatus = ""
                return
            }

            if let data = Data(base64Encoded: base64) {
                self.captureThumbnail = NSImage(data: data)
            }
            
            isCapturing = false // Display thumbnail immediately by exiting capturing state

            // 2. Analyze for context + code
            captureStatus = "Analyzing…"
            guard let result = await analysisService.analyzeScreenshot(imageBase64: base64) else {
                errorMessage = analysisService.errorMessage ?? "Analysis failed."
                captureStatus = ""
                return
            }

            analysisResult = result
            recordCapture(result)
            await SubscriptionService.shared.refresh()
            screenContext = result.screenContext

            // Sync screen context to ConversationContextManager for AI response enrichment
            ConversationContextManager.shared.screenContext = result.screenContext

            // Publish screen context for AI response enrichment
            if !result.screenContext.isEmpty {
                EventBus.shared.publish(.screenContextUpdated(context: result.screenContext))
            }

            // Publish analysis completion
            EventBus.shared.publish(.codeAnalysisComplete(containsCode: result.containsCode))

            // 3. If code detected, auto-generate solution.
            //    `generateSolution` now awaits its own work, so by the time this
            //    returns the solution has either landed or failed — the status
            //    below is no longer set while generation is still running.
            //    The tab switch itself is driven by the `$solution` subscription.
            if result.containsCode {
                captureStatus = "Generating solution…"
                await analysisService.generateSolution(for: result)
            }
            // No-code path: panel STAYS open showing the saved screen context.
            // (Previously auto-closed after a delay — users saw "Analyzing…" then the
            // panel vanish with nothing shown. The user closes it explicitly now.)

            // Show brief completion status then auto-clear
            let doneStatus = result.containsCode ? "Done" : "Context saved"
            captureStatus = doneStatus
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                if self?.captureStatus == doneStatus { self?.captureStatus = "" }
            }
        }
    }

    // MARK: - Session Capture Log

    /// Append a freshly analysed capture to the session log.
    private func recordCapture(_ result: CodeAnalysisResult) {
        sessionCaptures.append(
            ReportCapture(
                capturedAt: Date(),
                screenContext: result.screenContext,
                problemType: result.problemType.displayName,
                language: result.language,
                problemText: result.problemStatement.isEmpty
                    ? result.screenContext
                    : result.problemStatement,
                containsCode: result.containsCode
            )
        )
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
        guard let result = analysisResult, result.containsCode else { return }
        solution = nil
        selectedTab = .solution

        Task {
            await analysisService.generateSolution(for: result)
        }
    }

    // MARK: - Dismiss

    /// Dismisses the code panel and clears state.
    public func dismiss() {
        showCodePanel = false
        analysisResult = nil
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
        showTargetPicker = false
        showCodePanel = false
        analysisResult = nil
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
        captureService.clearSensitiveState()
    }

    // MARK: - Access Gating

    /// Whether the current user can use screen capture features.
    public var isPremiumUser: Bool {
        !SubscriptionService.shared.isFreePlan
    }
}
