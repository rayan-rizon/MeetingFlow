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

    /// Mirrors STTService.isListening so UI can gate the capture button.
    @Published public var isMeetingActive: Bool = false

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
            .assign(to: &$isMeetingActive)
    }

    private func bindAnalysisService() {
        // Mirror analysis service state for UI binding
        analysisService.$isAnalyzing
            .receive(on: DispatchQueue.main)
            .assign(to: &$isAnalyzing)

        analysisService.$isSolvingCode
            .receive(on: DispatchQueue.main)
            .assign(to: &$isSolving)

        analysisService.$solution
            .receive(on: DispatchQueue.main)
            .assign(to: &$solution)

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

        isCapturing = true
        errorMessage = nil
        analysisResult = nil
        solution = nil
        screenContext = ""
        captureThumbnail = nil
        captureStatus = "Capturing screen…"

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
            screenContext = result.screenContext

            // Sync screen context to ConversationContextManager for AI response enrichment
            ConversationContextManager.shared.screenContext = result.screenContext

            // Publish screen context for AI response enrichment
            if !result.screenContext.isEmpty {
                EventBus.shared.publish(.screenContextUpdated(context: result.screenContext))
            }

            // Publish analysis completion
            EventBus.shared.publish(.codeAnalysisComplete(containsCode: result.containsCode))

            // 3. If code detected, auto-generate solution
            if result.containsCode {
                captureStatus = "Generating solution…"

                // Auto-solve
                await analysisService.generateSolution(for: result)
                if analysisService.solution != nil {
                    // Auto-switch to solution tab if generation succeeded
                    selectedTab = .solution
                }
            } else {
                // No code — keep the panel open a moment to show the "context saved"
                // state, then slide it out gracefully (animated so it doesn't just
                // blink away).
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                    guard let self = self else { return }
                    if !self.isAnalyzing && self.analysisResult?.containsCode == false {
                        withAnimation(.easeInOut(duration: 0.28)) {
                            self.showCodePanel = false
                        }
                    }
                }
            }

            // Show brief completion status then auto-clear
            captureStatus = "Done"
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                if self?.captureStatus == "Done" { self?.captureStatus = "" }
            }
        }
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
    }

    // MARK: - Access Gating

    /// Whether the current user can use screen capture features.
    public var isPremiumUser: Bool {
        !SubscriptionService.shared.isFreePlan
    }
}
