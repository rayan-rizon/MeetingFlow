import Combine
import Foundation

// MARK: - ScreenCaptureViewModel

/// Orchestrates the unified screen capture → analysis → solution pipeline.
/// Single manual action: capture screen, analyze for context + code, generate solution if code found.
@MainActor
public final class ScreenCaptureViewModel: ObservableObject {

    // MARK: - Published State

    @Published public var isCapturing: Bool = false
    @Published public var isAnalyzing: Bool = false
    @Published public var isSolving: Bool = false
    @Published public var analysisResult: CodeAnalysisResult?
    @Published public var solution: CodeSolution?
    @Published public var screenContext: String = ""
    @Published public var errorMessage: String?
    @Published public var showCodePanel: Bool = false
    @Published public var selectedTab: CodeTab = .problem

    public enum CodeTab: String, CaseIterable {
        case problem = "Problem"
        case solution = "Solution"
    }

    // MARK: - Private

    private let captureService = ScreenCaptureService.shared
    private let analysisService = CodeAnalysisService.shared
    private var cancellables = Set<AnyCancellable>()

    // MARK: - Init

    public init() {
        subscribeToEvents()
        bindAnalysisService()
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
        // Premium gate check
        guard !SubscriptionService.shared.isFreePlan else {
            errorMessage = "Screen capture requires a Starter plan or above."
            return
        }

        guard !isCapturing, !isAnalyzing else { return }

        isCapturing = true
        errorMessage = nil
        analysisResult = nil
        solution = nil
        screenContext = ""

        Task {
            defer { isCapturing = false }

            // 1. Capture screen
            guard let base64 = captureService.captureScreen() else {
                errorMessage = captureService.errorMessage ?? "Screen capture failed."
                return
            }

            // 2. Analyze for context + code
            guard let result = await analysisService.analyzeScreenshot(imageBase64: base64) else {
                errorMessage = analysisService.errorMessage ?? "Analysis failed."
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

            // 3. If code detected, show panel and auto-generate solution
            if result.containsCode {
                showCodePanel = true
                selectedTab = .problem

                // Auto-solve
                await analysisService.generateSolution(for: result)
                if analysisService.solution != nil {
                    selectedTab = .solution
                }
            } else {
                // No code — just screen context was captured
                showCodePanel = false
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
        errorMessage = nil
        analysisService.reset()
        captureService.clearCapture()
    }

    // MARK: - Access Gating

    /// Whether the current user can use screen capture features.
    public var isPremiumUser: Bool {
        !SubscriptionService.shared.isFreePlan
    }
}
