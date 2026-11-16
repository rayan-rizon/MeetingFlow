import AppKit
import Combine
import Foundation
import MeetingFlowCore
import SwiftUI

// MARK: - Capture record

/// One capture and everything worked out from it, kept so the panel can page
/// back to an earlier screen without paying to read it again.
public struct CaptureRecord: Identifiable {
    public let id = UUID()
    public let capturedAt = Date()
    public var thumbnail: NSImage?
    /// The window, area or screen that was read, for the panel's source row.
    public var sourceName: String
    public var imageCount: Int
    public var analysis: ScreenAnalysis?
    public var solution: CodeSolution?
    /// The latest follow-up note (dry run, edge cases, talking points…).
    public var note: CaptureNote?
    /// Solutions this capture had before an Optimize / Brute force replaced them.
    public var earlierSolutions: [CodeSolution] = []
    /// Why the examples were not run, when they could have been ("install Python 3…").
    public var examplesNote: String?
}

/// A short answer to a follow-up, shown under the reading or the solution.
public struct CaptureNote: Equatable {
    public let action: MeetingFlowCore.CaptureFollowUp
    public var text: String
    public var isStreaming: Bool
}

/// Where the last capture came from, so ⌥⌘R can take it again with no picker.
enum CaptureSource {
    case window(CGWindowID, name: String)
    case area(CGRect, displayID: CGDirectDisplayID)
    case fullScreen(displayID: CGDirectDisplayID)

    var displayName: String {
        switch self {
        case .window(_, let name): return name
        case .area(let rect, _): return "Area \(Int(rect.width))×\(Int(rect.height))"
        case .fullScreen: return "Full screen"
        }
    }
}

// MARK: - ScreenCaptureViewModel

/// The one capture pipeline: pick → capture → read → solve → follow up.
///
/// There used to be two: ⌥⌘S read a window chosen in a popover and showed the
/// result in this panel, while ⌥⌘A dragged out an area that went to the
/// composer and answered in the answer card. Both now open the same overlay
/// (``CaptureSelectionController``) and differ only in *when* the capture is
/// read: ⌥⌘S reads it now, ⌥⌘A adds it to the stack for a question or a
/// combined reading.
///
/// Singleton so state persists across overlay show/hide cycles (the OverlayView
/// is removed from the tree on hide, which would destroy @StateObject instances).
@MainActor
public final class ScreenCaptureViewModel: ObservableObject {

    public static let shared = ScreenCaptureViewModel()

    // MARK: - Published state

    /// Grabbing pixels (between the overlay closing and the thumbnail landing).
    @Published public var isCapturing: Bool = false
    /// The vision request is in flight.
    @Published public var isAnalyzing: Bool = false
    /// A solution is streaming.
    @Published public var isSolving: Bool = false
    /// A follow-up is streaming.
    @Published public private(set) var isRunningFollowUp: Bool = false

    /// What the panel shows: the current record's fields, mirrored.
    @Published public var screenAnalysis: ScreenAnalysis?
    @Published public var solution: CodeSolution?
    @Published public private(set) var note: CaptureNote?
    @Published public var captureThumbnail: NSImage?
    @Published public private(set) var sourceName: String = ""

    @Published public private(set) var records: [CaptureRecord] = []
    @Published public private(set) var currentIndex: Int = 0

    @Published public var errorMessage: String?
    /// The current solution's examples are being run.
    @Published public var isRunningExamples = false
    @Published public var showCodePanel: Bool = false {
        didSet {
            if oldValue != showCodePanel {
                NotificationCenter.default.post(name: .codePanelToggled, object: showCodePanel)
            }
        }
    }
    @Published public var selectedTab: CodeTab = .screen
    /// How tall the panel's body wants to be to show everything without
    /// scrolling (or the height the user dragged it to). The panel reports it
    /// and the overlay window grows to host it, the way it grows for a long
    /// answer. 0 until something has been measured.
    @Published public var panelWantedHeight: CGFloat = 0
    @Published public var captureStatus: String = ""

    /// Capture refusals are shown separately from capture progress and results.
    public var captureStatusIsNotice: Bool {
        !captureStatus.isEmpty && captureStatus == noticeText
    }
    private var noticeText: String?
    /// Large, numbered code for typing it in by hand; ⌥⌘J / ⌥⌘K move the line.
    @Published public var isTypingMode: Bool = false
    @Published public var typingLine: Int = 0
    /// Bumped to make the panel take the keyboard (⌥⌘T).
    @Published public private(set) var focusRequest = 0

    /// Mirrors STTService.isListening.
    @Published public var isMeetingActive: Bool = false

    /// Scroll commands from the keyboard, consumed by the panel.
    public let scrollRequests = PassthroughSubject<Int, Never>()

    /// Every capture analysed during the current meeting, oldest first, for the
    /// session report. Cleared when the meeting ends — `MeetingPipeline.finish()` reads
    /// it before tearing the pipeline down.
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
        (CodingSupport.isEnabled && screenAnalysis?.warrantsSolutionCall == true) ? [.screen, .solution] : [.screen]
    }

    /// What the answer model is told about the screen on display.
    public var screenContext: String { screenAnalysis?.screenContext ?? "" }

    /// Code detail of the current analysis, or nil when the screen was not code.
    public var analysisResult: CodeAnalysisResult? {
        guard let screenAnalysis, screenAnalysis.kind == .code else { return nil }
        return screenAnalysis.code
    }

    /// Whether the current capture is a bug to fix rather than a problem to solve.
    public var isDebugging: Bool {
        guard let screenAnalysis, screenAnalysis.warrantsSolutionCall else { return false }
        return screenAnalysis.kind == .diagnostic || screenAnalysis.code.problemType == .debugging
    }

    /// Follow-ups offered for the current capture, in key order (1–6).
    public var followUpActions: [MeetingFlowCore.CaptureFollowUp] {
        guard let screenAnalysis, !isBusyOnCurrent else { return [] }
        return MeetingFlowCore.captureFollowUpActions(analysis: screenAnalysis.toRust(), hasSolution: solution != nil)
    }

    /// Lines of the current solution that differ from the user's code (bug fixes).
    public var changedSolutionLines: Set<Int> {
        guard isDebugging, let solution, let original = screenAnalysis?.code.extractedCode else { return [] }
        return Set(MeetingFlowCore.codeSolutionChangedLines(original: original, fixed: solution.code).map { Int($0) })
    }

    /// The language the next solution will be written in.
    public var solutionLanguage: String {
        guard let code = screenAnalysis?.code else { return CodingLanguagePreference.current }
        return CodingLanguagePreference.resolved(for: code)
    }

    public var languagePreference: String { CodingLanguagePreference.current }

    public var stackCount: Int { area.attachments.count }
    public var canRecapture: Bool { lastSource != nil }
    /// A reading from this meeting is kept but its panel is closed.
    public var canReopen: Bool { !records.isEmpty && !showCodePanel }
    /// Why the current solution's examples were not run, if they could have been.
    public var examplesNote: String? { currentRecord?.examplesNote }
    public var hasPreviousCapture: Bool { currentIndex > 0 }
    public var hasNextCapture: Bool { currentIndex < records.count - 1 }

    /// True while the capture on screen is still being read or solved.
    public var isBusyOnCurrent: Bool {
        guard let busyRecordID, let current = currentRecord else { return isCapturing }
        return busyRecordID == current.id && (isCapturing || isAnalyzing || isSolving || isRunningFollowUp)
    }

    private var currentRecord: CaptureRecord? {
        records.indices.contains(currentIndex) ? records[currentIndex] : nil
    }

    // MARK: - Private

    private let captureService = ScreenCaptureService.shared
    private let analysisService = CodeAnalysisService.shared
    private let area = AreaCaptureService.shared
    private var cancellables = Set<AnyCancellable>()

    private var selection: CaptureSelectionController?
    private var lastSource: CaptureSource?
    /// The record the in-flight pipeline is writing to. Paging away does not
    /// redirect its results onto whatever capture is now on screen.
    private var busyRecordID: UUID?
    private var pipelineTask: Task<Void, Never>?
    private var followUpTask: Task<Void, Never>?
    private var statusClearTask: Task<Void, Never>?
    private var statusClearID = UUID()

    /// History is for paging within a meeting, not an archive.
    static let maximumRecords = 12

    // MARK: - Init

    private init() {
        EventBus.shared.subscribe(filter: {
            if case .screenCaptureRequested = $0 { return true }
            return false
        }) { [weak self] _ in
            Task { @MainActor in self?.beginCapture() }
        }
        .store(in: &cancellables)

        STTService.shared.$isListening
            .receive(on: DispatchQueue.main)
            .sink { [weak self] listening in
                self?.isMeetingActive = listening
                if !listening { self?.clearSensitiveCaptureState() }
            }
            .store(in: &cancellables)

        // The stack lives in AreaCaptureService; the panel and toolbar read its
        // count through this object.
        area.$attachments
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    // MARK: - Capture

    /// ⌥⌘S (read now) and ⌥⌘A (add to stack): open the one capture overlay.
    public func beginCapture(stackOnly: Bool = false) {
        guard selection == nil, !area.isSelecting else { return }
        if let reason = AreaCaptureService.noMeetingReason {
            stackOnly ? area.report(reason) : flashNotice(AreaCaptureService.noMeetingNotice)
            return
        }
        guard SubscriptionService.shared.canUseVision else {
            let reason = SubscriptionService.shared.visionUnavailableReason ?? "Screen capture isn't on your plan."
            stackOnly ? area.report(reason) : flashStatus(reason, seconds: 3)
            return
        }
        if stackOnly, !area.canAddAttachment {
            area.report("Up to \(AreaCaptureService.maximumAttachments) screenshots. Read or send them first.")
            return
        }
        area.setSelecting(true)
        let previous = NSWorkspace.shared.frontmostApplication
        let controller = CaptureSelectionController(stackOnly: stackOnly)
        selection = controller
        controller.begin { [weak self] picked in
            guard let self else { return }
            self.selection = nil
            self.area.setSelecting(false)
            // Give focus back to the app the user was in.
            if let previous, previous.bundleIdentifier != Bundle.main.bundleIdentifier {
                previous.activate()
            }
            guard let picked else { return }
            Task { await self.handle(picked) }
        }
    }

    /// Kept for callers that predate the overlay (retry buttons, the event bus).
    public func captureAndAnalyze() {
        beginCapture()
    }

    /// ⌥⌘R: take the last window or area again and read it, with no picker.
    /// The fast loop for a problem that changed on the same screen.
    public func recaptureLast() {
        if AreaCaptureService.noMeetingReason != nil {
            flashNotice(AreaCaptureService.noMeetingNotice)
            return
        }
        guard let lastSource else {
            beginCapture()
            return
        }
        guard SubscriptionService.shared.canUseVision else {
            flashStatus(SubscriptionService.shared.visionUnavailableReason ?? "Screen capture isn't on your plan.", seconds: 3)
            return
        }
        Task {
            guard let image = await grab(lastSource) else { return }
            await read([image], sourceName: lastSource.displayName)
        }
    }

    /// ⌥⌘↩ with screenshots stacked, or the composer's Analyze: read the whole
    /// stack as one screen.
    public func analyzeStack() {
        guard !area.attachments.isEmpty else { return }
        if let reason = AreaCaptureService.noMeetingReason {
            area.report(reason)
            return
        }
        let images = area.attachments.map(\.image)
        Task { await read(images, sourceName: images.count == 1 ? "Screenshot" : "\(images.count) screenshots", fromStack: true) }
    }

    private func handle(_ picked: CaptureSelection) async {
        let source: CaptureSource
        switch picked.target {
        case .window(let id, let name):
            source = .window(id, name: name)
        case .area(let rect, let screen):
            source = .area(rect, displayID: screen.displayID)
        case .fullScreen(let screen):
            source = .fullScreen(displayID: screen.displayID)
        }
        guard let image = await grab(source) else { return }
        lastSource = source

        if picked.stackOnly {
            // The options button's badge pops and ripples; no status text.
            await area.append(image)
            return
        }
        if !area.attachments.isEmpty, area.canAddAttachment {
            // Something is already stacked: this capture is its last piece.
            await area.append(image)
            analyzeStack()
        } else {
            await read([image], sourceName: source.displayName)
        }
    }

    /// Takes the pixels for a source. Free: nothing is uploaded here.
    private func grab(_ source: CaptureSource) async -> CGImage? {
        isCapturing = true
        defer { isCapturing = false }
        switch source {
        case .window(let id, _):
            if let image = await captureService.captureWindowImage(id: id) { return image }
            report(captureService.errorMessage ?? "That window could not be captured.")
            if case .window = lastSource { lastSource = nil }
            return nil
        case .area(let rect, let displayID):
            guard let screen = NSScreen.screen(withDisplayID: displayID) else {
                report("That display is no longer connected. Capture again.")
                return nil
            }
            return await grabRect(rect, on: screen)
        case .fullScreen(let displayID):
            guard let screen = NSScreen.screen(withDisplayID: displayID) ?? NSScreen.main else { return nil }
            return await grabRect(screen.frame, on: screen)
        }
    }

    private func grabRect(_ rect: CGRect, on screen: NSScreen) async -> CGImage? {
        do {
            return try await AreaCaptureService.captureImage(rect, on: screen)
        } catch {
            report("Couldn't capture the screen. Check Screen Recording access in System Settings.")
            AppLogger.ai.error("Capture failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private func report(_ message: String) {
        errorMessage = message
        if showCodePanel { return }
        flashStatus(message, seconds: 3)
    }

    // MARK: - Reading

    /// Reads one capture, or a stack of them as one screen, into a new record.
    private func read(_ images: [CGImage], sourceName: String, fromStack: Bool = false) async {
        guard busyRecordID == nil || !(isAnalyzing || isSolving) else {
            flashStatus("Already reading — one moment", seconds: 1.5)
            return
        }
        if let reason = CaptureBilling.blockReason(for: .vision) {
            report(reason)
            return
        }

        let combined = images.count > 1 ? AreaCaptureService.combinedImage(images) : images.first
        guard let shown = combined else { return }

        var record = CaptureRecord(thumbnail: NSImage(cgImage: shown, size: NSSize(width: shown.width, height: shown.height)),
                                   sourceName: sourceName, imageCount: images.count)
        record.analysis = nil
        push(record)
        let recordID = record.id
        busyRecordID = recordID
        errorMessage = nil
        isTypingMode = false
        showCodePanel = true
        selectedTab = .screen
        isAnalyzing = true
        captureStatus = "Reading \(images.count > 1 ? "\(images.count) screenshots" : "screen")…"

        pipelineTask?.cancel()
        pipelineTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.busyRecordID == recordID { self.busyRecordID = nil }
            }
            let base64: String?
            let signature: CaptureSignature?
            if images.count > 1 {
                base64 = self.area.combinedBase64()
                signature = nil
            } else {
                base64 = await self.captureService.imageToBase64(shown)
                signature = CaptureSignature(image: shown)
            }
            guard let base64 else {
                self.isAnalyzing = false
                self.errorMessage = "That capture could not be prepared. Try again."
                self.captureStatus = ""
                return
            }
            if fromStack { self.area.clear() }

            let result: ScreenAnalysis
            do {
                result = try await self.analysisService.analyzeScreenshot(
                    imageBase64: base64, imageCount: images.count, precomputedSignature: signature,
                    onRetry: { [weak self] in self?.captureStatus = "Couldn't read it the first time — trying once more…" }
                )
            } catch is CancellationError {
                self.isAnalyzing = false
                return
            } catch {
                self.isAnalyzing = false
                self.errorMessage = Self.message(for: error, fallback: "Couldn't read that screen. Check your connection and try again.")
                self.captureStatus = ""
                return
            }
            self.isAnalyzing = false
            self.update(recordID) { $0.analysis = result }
            self.recordForReport(result, recordID: recordID)
            self.shareContext(result)

            if CodingSupport.isEnabled, result.warrantsSolutionCall {
                await self.solve(recordID: recordID, analysis: result)
            }
            self.flashStatus(Self.completionStatus(for: result), seconds: 2.5)
        }
        await pipelineTask?.value
    }

    /// Streams a solution into a record.
    private func solve(recordID: UUID, analysis: ScreenAnalysis) async {
        let language = CodingLanguagePreference.resolved(for: analysis.code)
        isSolving = true
        busyRecordID = recordID
        captureStatus = isDebugging ? "Finding the fix…" : "Writing the solution…"
        if currentRecord?.id == recordID {
            withAnimation(.easeInOut(duration: 0.2)) { selectedTab = .solution }
        }
        defer { isSolving = false }
        do {
            let solution = try await analysisService.streamSolution(for: analysis.code, language: language) { [weak self] partial in
                self?.update(recordID) { $0.solution = partial }
            }
            update(recordID) { $0.solution = solution }
            let checked = await runExamples(of: solution, recordID: recordID)
            attachSolutionToReport(checked, recordID: recordID)
        } catch is CancellationError {
        } catch CodeAnalysisService.CaptureRequestError.nothingToSolve {
        } catch {
            errorMessage = Self.message(for: error, fallback: "Couldn't write a solution. Check your connection and try again.")
        }
    }

    /// Runs the solution's examples for real and puts the outcome on the record.
    /// The code is already on screen by now, so this only changes the Examples
    /// card from "traced by the model" to what ran. A solution that was
    /// replaced while the run was going is left alone.
    @discardableResult
    private func runExamples(of solution: CodeSolution, recordID: UUID, force: Bool = false) async -> CodeSolution {
        guard force || CodeVerifier.isEnabled else { return solution }
        isRunningExamples = true
        defer { isRunningExamples = false }
        let result = await CodeVerifier.check(solution, force: force)
        update(recordID) { record in
            guard record.solution?.code == solution.code else { return }
            record.examplesNote = result.note
            if !result.solution.verifiedBy.isEmpty { record.solution = result.solution }
        }
        return result.solution.verifiedBy.isEmpty ? solution : result.solution
    }

    /// Runs the examples again on the solution on screen (E).
    public func rerunExamples() {
        guard let record = currentRecord, var solution = record.solution, !solution.code.isEmpty,
              !isRunningExamples, !isSolving, !isRunningFollowUp else { return }
        solution.verifiedBy = ""
        let recordID = record.id
        Task { await self.runExamples(of: solution, recordID: recordID, force: true) }
    }

    // MARK: - Solution actions

    /// Writes a different solution for the current problem. Billed as a text call.
    public func regenerateSolution() {
        guard let record = currentRecord, let analysis = record.analysis, analysis.warrantsSolutionCall,
              !isSolving, !isRunningFollowUp else { return }
        if let earlier = record.solution {
            update(record.id) { $0.earlierSolutions.append(earlier) }
        }
        update(record.id) { $0.solution = nil; $0.note = nil }
        pipelineTask?.cancel()
        pipelineTask = Task { [weak self] in
            await self?.solve(recordID: record.id, analysis: analysis)
            self?.busyRecordID = nil
        }
    }

    /// Sets the solution language and, when a solution is showing, rewrites it.
    public func setSolutionLanguage(_ language: String) {
        guard language != CodingLanguagePreference.current else { return }
        CodingLanguagePreference.current = language
        objectWillChange.send()
        if solution != nil, !isDebugging { regenerateSolution() }
    }

    /// Runs one follow-up on the current capture.
    public func runFollowUp(_ action: MeetingFlowCore.CaptureFollowUp) {
        guard let record = currentRecord, let analysis = record.analysis,
              !isRunningFollowUp, !isSolving, !isAnalyzing else { return }
        let language = record.solution?.language ?? CodingLanguagePreference.resolved(for: analysis.code)
        let recordID = record.id
        busyRecordID = recordID
        isRunningFollowUp = true
        errorMessage = nil
        captureStatus = "\(action.label)…"
        if action.producesCode, let earlier = record.solution {
            update(recordID) { $0.earlierSolutions.append(earlier) }
        } else {
            update(recordID) { $0.note = CaptureNote(action: action, text: "", isStreaming: true) }
        }

        followUpTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.isRunningFollowUp = false
                if self.busyRecordID == recordID { self.busyRecordID = nil }
            }
            do {
                let output = try await self.analysisService.streamFollowUp(
                    action, analysis: analysis, solution: record.solution, language: language,
                    onSolution: { [weak self] partial in self?.update(recordID) { $0.solution = partial } },
                    onNote: { [weak self] text in
                        self?.update(recordID) { $0.note = CaptureNote(action: action, text: text, isStreaming: true) }
                    }
                )
                switch output {
                case .solution(let solution):
                    self.update(recordID) { $0.solution = solution }
                    let checked = await self.runExamples(of: solution, recordID: recordID)
                    self.attachSolutionToReport(checked, recordID: recordID)
                case .note(let text):
                    self.update(recordID) { $0.note = CaptureNote(action: action, text: text, isStreaming: false) }
                }
                self.flashStatus("\(action.label) ready", seconds: 2)
            } catch is CancellationError {
                self.update(recordID) { $0.note?.isStreaming = false }
                self.captureStatus = ""
            } catch {
                self.update(recordID) { $0.note = nil }
                self.errorMessage = Self.message(for: error, fallback: "Couldn't run that. Check your connection and try again.")
                self.captureStatus = ""
            }
        }
    }

    /// Runs the follow-up at a 1-based position (keys 1–6 in the panel).
    public func runFollowUp(at position: Int) {
        let actions = followUpActions
        guard actions.indices.contains(position - 1) else { return }
        runFollowUp(actions[position - 1])
    }

    /// Stops whatever is streaming. The proxy bills only what was generated.
    public func cancelWork() {
        pipelineTask?.cancel()
        followUpTask?.cancel()
        isAnalyzing = false
        isSolving = false
        captureStatus = ""
    }

    // MARK: - History

    public func showPreviousCapture() { moveInHistory(by: -1) }
    public func showNextCapture() { moveInHistory(by: 1) }

    private func moveInHistory(by step: Int) {
        let target = currentIndex + step
        guard records.indices.contains(target) else { return }
        currentIndex = target
        load(records[target])
        isTypingMode = false
        if !visibleTabs.contains(selectedTab) { selectedTab = .screen }
    }

    private func push(_ record: CaptureRecord) {
        records.append(record)
        if records.count > Self.maximumRecords { records.removeFirst(records.count - Self.maximumRecords) }
        currentIndex = records.count - 1
        load(record)
    }

    private func update(_ id: UUID, _ mutate: (inout CaptureRecord) -> Void) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        mutate(&records[index])
        if index == currentIndex { load(records[index]) }
    }

    private func load(_ record: CaptureRecord) {
        screenAnalysis = record.analysis
        solution = record.solution
        note = record.note
        captureThumbnail = record.thumbnail
        sourceName = record.sourceName
    }

    // MARK: - Keyboard

    /// ⌥⌘J / ⌥⌘K and J / K in the panel: scroll, or step lines in typing mode.
    public func scroll(by step: Int) {
        if isTypingMode, let solution {
            let lines = solution.code.components(separatedBy: "\n").count
            typingLine = min(max(0, typingLine + step), max(0, lines - 1))
        }
        scrollRequests.send(step)
    }

    /// Set by the panel while it holds the keyboard.
    @Published public var panelHasKeyboard = false

    /// ⌥⌘T and T / Tab in the panel: the first press gives the panel the
    /// keyboard; once it has it, each press switches tab.
    public func cycleTab() {
        guard panelHasKeyboard else {
            focusRequest += 1
            return
        }
        let tabs = visibleTabs
        if tabs.count > 1, let index = tabs.firstIndex(of: selectedTab) {
            withAnimation(.easeInOut(duration: 0.18)) { selectedTab = tabs[(index + 1) % tabs.count] }
        }
    }

    public func toggleTypingMode() {
        guard solution != nil else { return }
        selectedTab = .solution
        isTypingMode.toggle()
        typingLine = 0
    }

    // MARK: - Context, report, status

    private func shareContext(_ result: ScreenAnalysis) {
        ConversationContextManager.shared.screenContext = result.screenContext
        if !result.screenContext.isEmpty {
            EventBus.shared.publish(.screenContextUpdated(context: result.screenContext))
        }
        EventBus.shared.publish(.codeAnalysisComplete(containsCode: result.code.containsCode))
    }

    func dismissCaptureNotice() {
        guard captureStatusIsNotice else { return }
        statusClearTask?.cancel()
        statusClearTask = nil
        captureStatus = ""
    }

    private func flashNotice(_ text: String, seconds: TimeInterval = 2.5) {
        noticeText = text
        flashStatus(text, seconds: seconds)
    }

    private func flashStatus(_ text: String, seconds: TimeInterval) {
        captureStatus = text
        scheduleStatusClear(after: seconds, matching: text)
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
            guard let self, !Task.isCancelled, self.statusClearID == clearID,
                  self.captureStatus == expectedStatus else { return }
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
        if CodingSupport.isEnabled, analysis.warrantsSolutionCall { return "Answer ready" }
        return "\(analysis.kind.displayName) read"
    }

    static func message(for error: Error, fallback: String) -> String {
        if let request = error as? CodeAnalysisService.CaptureRequestError, let text = request.errorDescription {
            return text
        }
        return ErrorPresentation.message(for: error, fallback: fallback)
    }

    // MARK: - Session report

    /// The report records what the screen said, not just that a screenshot
    /// happened: a chart contributes its figures the same way a coding problem
    /// contributes its statement.
    private func recordForReport(_ analysis: ScreenAnalysis, recordID: UUID) {
        sessionCaptures.append(
            ReportCapture(
                id: recordID,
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

    /// The report shows the solution the user ended up with, not every attempt.
    private func attachSolutionToReport(_ solution: CodeSolution, recordID: UUID) {
        guard let index = sessionCaptures.firstIndex(where: { $0.id == recordID }) else { return }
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

    // MARK: - Dismiss

    /// Closes the panel. History stays for the meeting, and the shortcut that
    /// brings it back is shown at once, because a closed panel gives no sign
    /// that anything is still there.
    public func dismiss() {
        statusClearTask?.cancel()
        statusClearTask = nil
        cancelWork()
        showCodePanel = false
        isTypingMode = false
        errorMessage = nil
        captureStatus = ""
        captureService.clearCapture()
        if !records.isEmpty {
            ShortcutFeedback.shared.show("\(MeetingShortcut.lastCaptureLabel) to reopen", systemImage: "rectangle.on.rectangle")
        }
    }

    /// Brings the last reading back without capturing again. Free: nothing is read twice.
    public func reopenLast() {
        guard !records.isEmpty else { return }
        load(records[min(currentIndex, records.count - 1)])
        showCodePanel = true
    }

    /// The shortcut: reopen when closed, close when open.
    public func toggleLastReading() {
        if showCodePanel { dismiss() } else { reopenLast() }
    }

    private func clearSensitiveCaptureState() {
        statusClearTask?.cancel()
        statusClearTask = nil
        cancelWork()
        showCodePanel = false
        records = []
        currentIndex = 0
        screenAnalysis = nil
        solution = nil
        note = nil
        captureThumbnail = nil
        sourceName = ""
        captureStatus = ""
        isTypingMode = false
        lastSource = nil
        // Captures are session-scoped and hold screen content, so they go with
        // the rest of the sensitive state. `MeetingPipeline.finish()` snapshots them into
        // the report before it stops the pipeline, which is what triggers this.
        sessionCaptures = []
        ConversationContextManager.shared.screenContext = ""
        // The dedup cache holds readings of the user's screen, so it ends with
        // the meeting rather than with the panel.
        analysisService.clearAnalysisCache()
        captureService.clearSensitiveState()
    }

    // MARK: - Access gating

    /// Whether the current plan reaches any multimodal path.
    public var isPremiumUser: Bool {
        let subscription = SubscriptionService.shared
        // A failed plan load falls back to Free, which locked the button on
        // people who have the feature. Unknown is not "not included".
        // Not yet loaded is not "not included": Screen showed up a beat after the
        // rest of the bar on every launch, once the plan arrived.
        return subscription.canUseVision || subscription.isAccountUnreachable
            || !subscription.hasLoadedInitialData
    }

    #if DEBUG
    func debugPick(_ target: String) {
        selection?.debugFinish(target)
    }

    /// `meetingflow://debug/capture-image?path=…` — runs a saved image through
    /// the real read → solve → run pipeline, with the live model, instead of
    /// grabbing the desktop. For testing with a problem page and nothing else.
    func debugReadImage(path: String) {
        guard let image = NSImage(contentsOfFile: path),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            AppLogger.ui.info("capture-image: cannot load \(path, privacy: .public)")
            return
        }
        Task { await self.read([cgImage], sourceName: "Debug image") }
    }

    func debugLogState() {
        AppLogger.ui.info("CAPTURESTATE stack=\(self.area.attachments.count) records=\(self.records.count) selecting=\(self.area.isSelecting) recapture=\(self.canRecapture) error=\(self.area.errorMessage ?? self.errorMessage ?? "none", privacy: .public)")
    }

    /// `meetingflow://debug/seed-capture`: put a sample reading (and solution)
    /// in the panel without a screenshot or a request, for visual checks. The
    /// samples go through the real shared-core parsers, so they also show what
    /// a model response of that shape turns into.
    func debugSeedSample(kind: String, typing: Bool, withNote: Bool, verify: Bool = false) {
        let samples = DebugCaptureSamples.self
        let reading: String
        var solutionText: String?
        var noteAction: MeetingFlowCore.CaptureFollowUp?
        var noteText = ""
        switch kind {
        case "fix":
            reading = samples.fixReading
            solutionText = samples.fixSolution
        case "wrong":
            reading = samples.codeReading
            solutionText = samples.codeWrongSolution
        case "chart":
            reading = samples.chartReading
            noteAction = .talkingPoints
            noteText = samples.chartNote
        case "diagram":
            reading = samples.diagramReading
            noteAction = .pokeHoles
            noteText = samples.diagramNote
        case "report":
            reading = samples.reportReading
        default:
            reading = samples.codeReading
            solutionText = samples.codeSolution
            noteAction = .dryRun
            noteText = samples.codeNote
        }
        let analysis = MeetingFlowCore.parseScreenInsightResponse(response: reading).toSwift()
        var record = CaptureRecord(thumbnail: nil, sourceName: "Debug sample · \(kind)", imageCount: 1)
        record.analysis = analysis
        if let solutionText {
            record.solution = CodeAnalysisService.parseSolution(solutionText, language: CodingLanguagePreference.resolved(for: analysis.code))
        }
        if withNote, let noteAction {
            record.note = CaptureNote(action: noteAction, text: noteText, isStreaming: false)
        }
        push(record)
        showCodePanel = true
        selectedTab = record.solution != nil ? .solution : .screen
        isTypingMode = typing && record.solution != nil
        typingLine = isTypingMode ? 2 : 0
        if verify, let seeded = record.solution {
            let recordID = record.id
            Task { _ = await self.runExamples(of: seeded, recordID: recordID) }
        }
    }
    #endif
}

// MARK: - Screen lookup

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    static func screen(withDisplayID id: CGDirectDisplayID) -> NSScreen? {
        screens.first { $0.displayID == id }
    }
}
