import Carbon.HIToolbox
#if DEBUG
import AppKit
import SwiftUI
import MeetingFlowCore

/// Development URL actions, kept separate from the production application lifecycle.
struct DebugURLRequest {
    let path: String
    let url: URL
}

@MainActor
struct DebugURLActions {
    let settingsWindow: NSWindow?

    func handle(_ request: DebugURLRequest) {
        let path = request.path

        guard let action = actions[path] else {
            AppLogger.app.info("Ignored debug URL \(path, privacy: .public)")
            return
        }
        action(request)
    }

    private var actions: [String: (DebugURLRequest) -> Void] {
        [
            // `enabled=1|0` forces echo cancellation on or off; `enabled=default`
            // returns it to automatic. AEC3 is retired: the backend is always neural.
            "/aec": { request in
                if let value = query(request, "enabled") {
                    switch value {
                    case "1": UserDefaults.standard.set(true, forKey: MeetingEchoFrontEnd.preferenceKey)
                    case "0": UserDefaults.standard.set(false, forKey: MeetingEchoFrontEnd.preferenceKey)
                    case "default": UserDefaults.standard.removeObject(forKey: MeetingEchoFrontEnd.preferenceKey)
                    default: break
                    }
                    STTService.shared.acousticEcho.setPreference(MeetingEchoFrontEnd.storedPreference())
                }
                writeDebugReport("aec-state", STTService.shared.acousticEcho.diagnostics)
            },
            // `style=classic|refined`: the overlay layout style (Settings → Layout style).
            "/layout-style": { request in
                let style = OverlayLayoutStyle.resolve(query(request, "style") ?? "")
                UserDefaults.standard.set(style.rawValue, forKey: OverlayLayoutStyle.defaultsKey)
            },
            "/hit-test": { _ in writeDebugReport("overlay-hit-test", UnifiedWindowController.shared.debugHitTestReport()) },
            "/pause": debugPause,
            "/resume": debugResume,
            "/show": debugShow,
            "/opacity": debugOpacity,
            "/preview-appearance": debugPreviewAppearance,
            "/width": debugWidth,
            "/overlay-size": debugOverlaySize,
            "/overlay-appearance": debugOverlayAppearance,
            "/companion": debugCompanion,
            "/search": debugSearch,
            "/toggle": debugToggle,
            "/ask": debugAsk,
            "/regenerate": debugRegenerate,
            "/fail-stream": debugFailStream,
            "/force-answer": debugForceAnswer,
            "/screen": debugScreen,
            "/profile": debugProfile,
            "/profile-state": debugProfileState,
            "/pin": debugPin,
            "/route": debugRoute,
            "/reply-mode": debugReplyMode,
            "/new-session": debugNewSession,
            "/eval": debugEval,
            "/answer-now": debugAnswerNow,
            "/reply-state": debugReplyState,
            "/engine": debugEngine,
            "/answer-model": debugAnswerModel,
            "/report": debugReport,
            "/seed-capture": debugSeedCapture,
            "/capture-scroll": debugCaptureScroll,
            "/capture-history": debugCaptureHistory,
            "/capture-begin": debugCaptureBegin,
            "/capture-pick": debugCapturePick,
            "/capture-state": debugCaptureState,
            "/capture-tab": debugCaptureTab,
            "/capture-reopen": debugCaptureReopen,
            "/capture-key": debugCaptureKey,
            "/capture-image": debugCaptureImage,
            "/vision-probe": debugVisionProbe,
            "/relay-stall": debugRelayStall,
            "/lane-fault": debugLaneFault,
            "/open-panel": debugOpenPanel,
            "/references": debugReferences,
            "/reference-eval": debugReferenceEval,
            "/replay": debugReplay,
            "/watch": { request in
                let seconds = query(request, "seconds").flatMap(Double.init) ?? 60
                // `record=NAME` saves the raw streams under Downloads, the one folder
                // the sandbox lets the app write and a shell read.
                DebugAudioReplay.shared.watch(seconds: seconds, recordTo: query(request, "record").map {
                    FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
                        .appendingPathComponent("meetingflow-aec-debug/\($0)")
                })
            },
            "/seed-answers": debugSeedAnswers,
            "/answer-step": debugAnswerStep,
            "/note": debugNote,
            "/compose": debugCompose,
            "/refine": debugRefine,
            "/fix-question": debugFixQuestion,
            "/stealth": debugStealth,
            "/credits": debugCredits,
            "/seed-history": debugSeedHistory,
            "/clear-samples": debugClearSamples,
            "/simulate-failure": debugSimulateFailure,
            "/snapshot": debugSnapshot,
            "/auto-top-up": debugAutoTopUp,
            "/topup": debugTopup,
            "/overlay": debugOverlay,
            // Opens the answer overlay (the Show Transcript button), for screenshots.
            "/show-transcript": { _ in UnifiedWindowController.shared.toggleTranscript() },
            // The moment row's two meeting questions, as if their pills were pressed.
            "/catch-up": { _ in ResponseManager.shared.runMeetingTask(InteractionBubblesView.catchUpTask) },
            "/ask-them": { _ in ResponseManager.shared.runMeetingTask(InteractionBubblesView.askThemTask) },
            "/live-more": { _ in NotificationCenter.default.post(name: .debugOpenLiveMore, object: nil) },
            // `?on=1|0` — pause or resume listening, to see the bar's paused state.
            "/listen-pause": { request in
                let on = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "on" })?.value != "0"
                if on { STTService.shared.pauseListening() } else { STTService.shared.resumeListening() }
            },
            // `?mode=ticker|column`: the overlay transcript layout trial.
            "/transcript-layout": { request in
                let mode = query(request, "mode") == "column" ? "column" : "ticker"
                UserDefaults.standard.set(mode, forKey: "overlayTranscriptMode")
            },
            "/seed-calendar": debugSeedCalendar,
            "/calendar-start": debugCalendarStart,
            "/calendar-connect": debugCalendarConnect,
            "/calendar-refresh": debugCalendarRefresh,
            "/calendar-ai": debugCalendarAi,
            "/calendar-sheet": debugCalendarSheet,
            "/calendar-restore": debugCalendarRestore,
            "/clear-calendar": debugClearCalendar,
            "/history-delete": debugHistoryDelete,
            "/history-trash": debugHistoryTrash,
            "/history-select": debugHistorySelect,
            "/history-tab": debugHistorySelect,
            "/report-scroll": debugReportScroll,
            "/minimize": debugMinimize,
            "/expand": debugMinimize,
            "/whisper-state": debugWhisperState,
            "/language": debugLanguage,
            "/transcript": debugTranscript,
            "/detect-prompt": debugDetectPrompt,
            "/detect-sample": debugDetectSample,
            "/call-mute": debugCallMute,
            "/history-search": debugHistorySearch,
            "/followup-draft": debugFollowUpDraft,
            "/export-preview": debugExportPreview,
            "/style-clear": { _ in WritingStyleStore.shared.clear() },
        ]
    }

    private func query(_ request: DebugURLRequest, _ name: String) -> String? {
        URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == name })?.value
    }

    /// Writes a line to Downloads/MeetingFlow Snapshots/<name>.txt for scripted checks.
    private func writeDebugReport(_ name: String, _ text: String) {
        guard let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
        let folder = downloads.appendingPathComponent("MeetingFlow Snapshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: folder.appendingPathComponent(name + ".txt"))
        AppLogger.app.info("debug \(name, privacy: .public): \(text, privacy: .public)")
    }

    /// `/detect-prompt?app=zoom|teams|webex|meet` — show the call prompt; `?app=none` hides it.
    private func debugDetectPrompt(_ request: DebugURLRequest) {
        let platform: MeetingPlatform? = switch query(request, "app") ?? "zoom" {
        case "teams": .microsoftTeams
        case "webex": .webex
        case "meet": .googleMeet
        case "none": nil
        default: .zoom
        }
        if let platform { MeetingDetectionService.shared.debugShowPrompt(platform: platform) } else { MeetingDetectedPrompt.dismiss() }
    }

    /// `/detect-sample` — what the detector sees right now → detect-sample.txt.
    private func debugDetectSample(_ request: DebugURLRequest) {
        Task { @MainActor in
            writeDebugReport("detect-sample", await MeetingDetectionService.shared.debugSampleDescription())
        }
    }

    /// `/call-mute?state=muted|unmuted|unknown` — drive the mute gate during a meeting;
    /// writes the STT state to call-mute.txt two seconds later.
    private func debugCallMute(_ request: DebugURLRequest) {
        let state: CallMuteState = switch query(request, "state") {
        case "muted": .muted
        case "unmuted": .unmuted
        default: .unknown
        }
        MeetingDetectionService.shared.debugReportCallMute(state)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.5))
            let stt = STTService.shared
            writeDebugReport("call-mute", "state=\(state) listening=\(stt.isListening) speakerLane=\(stt.isSystemAudioServiceRunning) micPaused=\(stt.isMicrophonePausedForCallMute)")
        }
    }

    /// `/history-search?q=budget` — full-text search over saved meetings → history-search.txt.
    private func debugHistorySearch(_ request: DebugURLRequest) {
        let q = query(request, "q") ?? ""
        Task { @MainActor in
            let started = Date()
            await MeetingSearchService.shared.refresh(SessionStore.shared.summaries)
            let hits = MeetingSearchService.shared.search(q)
            let titles = Dictionary(SessionStore.shared.summaries.map { ($0.id.uuidString, $0.displayTitle) }, uniquingKeysWith: { a, _ in a })
            let lines = hits.prefix(10).map { "\(titles[$0.meetingId] ?? $0.meetingId) [\($0.field)] \(String(format: "%.2f", $0.score)): \(HistoryFormat.searchSnippet($0))" }
            writeDebugReport("history-search", "q=\(q) hits=\(hits.count) ms=\(Int(Date().timeIntervalSince(started) * 1000))\n" + lines.joined(separator: "\n"))
        }
    }

    /// `/style-clear` forgets learnt writing samples (undo `&sample=` below).
    /// `/followup-draft?index=0` — AI follow-up for the nth meeting with notes
    /// (real, metered request) → followup-draft.txt. `&sample=…` adds a style sample first.
    private func debugFollowUpDraft(_ request: DebugURLRequest) {
        let index = Int(query(request, "index") ?? "0") ?? 0
        if let sample = query(request, "sample") { WritingStyleStore.shared.add(sample) }
        Task { @MainActor in
            let withNotes = SessionStore.shared.summaries.filter(\.hasNotes).sorted { $0.date > $1.date }
            guard withNotes.indices.contains(index),
                  let session = await SessionStore.shared.loadFullSession(id: withNotes[index].id),
                  let recap = session.report?.recap else {
                writeDebugReport("followup-draft", "no meeting with notes at index \(index)")
                return
            }
            let style = WritingStyleStore.shared.profile
            let draft = await FollowUpEmailService.shared.draft(recap: recap, title: recap.title ?? withNotes[index].displayTitle)
            writeDebugReport("followup-draft", "style samples=\(style.sampleCount) formality=\(style.formality) greeting=\(style.greeting)\n"
                + (draft ?? "error: \(FollowUpEmailService.shared.error ?? "unknown")"))
        }
    }

    /// `/export-preview?index=0` — the Slack and Notion request bodies for the
    /// nth meeting with notes (nothing is sent) → export-preview.txt.
    private func debugExportPreview(_ request: DebugURLRequest) {
        let index = Int(query(request, "index") ?? "0") ?? 0
        Task { @MainActor in
            let withNotes = SessionStore.shared.summaries.filter(\.hasNotes).sorted { $0.date > $1.date }
            guard withNotes.indices.contains(index),
                  let session = await SessionStore.shared.loadFullSession(id: withNotes[index].id),
                  let report = session.report, let recap = report.recap else {
                writeDebugReport("export-preview", "no meeting with notes at index \(index)")
                return
            }
            let export = MeetingNotesExporter.export(recap: recap, title: recap.title ?? withNotes[index].displayTitle,
                                                     date: report.date, durationSeconds: report.durationSeconds)
            writeDebugReport("export-preview", meetingNotesMarkdown(export: export)
                + "\n\n--- slack ---\n" + buildSlackNotesPayload(export: export)
                + "\n\n--- notion ---\n" + buildNotionPagePayload(export: export, parentPageId: "00000000-0000-0000-0000-000000000000"))
        }
    }

    private func debugPause(_ request: DebugURLRequest) {
        let stt = STTService.shared
        stt.pauseListening()
    }

    private func debugResume(_ request: DebugURLRequest) {
        let stt = STTService.shared
        stt.resumeListening()
    }

    private func debugShow(_ request: DebugURLRequest) {
        NotificationCenter.default.post(name: .showTranscript, object: nil)
    }

    private func debugOpacity(_ request: DebugURLRequest) {
        let url = request.url
        // `?v=0.2` … `1.0`, as the overlay's opacity slider sets it.
        if let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "v" })?.value.flatMap(Double.init) {
            UserDefaults.standard.set(min(max(value, 0.2), 1.0), forKey: "overlayOpacity")
        }
    }

    private func debugPreviewAppearance(_ request: DebugURLRequest) {
        let url = request.url
        // What holding the opacity / text-size slider in Settings does.
        if URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "end" }) != nil {
            AppearancePreviewController.shared.end()
        } else {
            AppearancePreviewController.shared.begin()
        }
    }

    private func debugOverlaySize(_ request: DebugURLRequest) {
        // `?preset=compact|standard|wide` (no value: forget the choice).
        let value = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "preset" })?.value
        if let value, OverlaySizePreset(rawValue: value) != nil {
            UserDefaults.standard.set(value, forKey: OverlaySizePreset.storageKey)
        } else {
            UserDefaults.standard.removeObject(forKey: OverlaySizePreset.storageKey)
        }
    }

    private func debugOverlayAppearance(_ request: DebugURLRequest) {
        // `?mode=dark|system`.
        let value = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "mode" })?.value
        if let value, OverlayAppearance(rawValue: value) != nil {
            UserDefaults.standard.set(value, forKey: OverlayAppearance.storageKey)
        }
    }

    private func debugWidth(_ request: DebugURLRequest) {
        let url = request.url
        // `?v=880…1040`, as Settings › Panel Width sets it.
        if let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "v" })?.value.flatMap(Double.init) {
            UserDefaults.standard.set(value, forKey: "overlayWidth")
            NotificationCenter.default.post(name: .overlayWidthSettingChanged, object: nil)
        }
    }

    private func debugCompanion(_ request: DebugURLRequest) {
        let url = request.url
        // Starts the phone server and puts its pairing URL on the clipboard,
        // so the phone page can be driven from a browser for end-to-end checks.
        LocalWebServer.shared.start()
        Task { @MainActor in
            for _ in 0..<20 where LocalWebServer.shared.localURL == nil {
                try? await Task.sleep(for: .milliseconds(150))
            }
            if let url = LocalWebServer.shared.localURL {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.absoluteString, forType: .string)
            }
        }
    }

    private func debugSearch(_ request: DebugURLRequest) {
        let url = request.url
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "q" })?.value ?? ""
        NotificationCenter.default.post(name: .debugTranscriptSearch, object: query)
    }

    private func debugToggle(_ request: DebugURLRequest) {
        // Same as the Show/Hide Transcript button.
        NotificationCenter.default.post(name: .toggleTranscript, object: nil)
    }

    private func debugAsk(_ request: DebugURLRequest) {
        let url = request.url
        // Injects an interviewer question as if STT had just committed it,
        // for measuring commit → first words without audio capture.
        let question = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "q" })?.value ?? ""
        guard !question.isEmpty else { return }
        let analysis = QuestionClassifier.shared.analyze(question)
        EventBus.shared.publish(.transcriptionFinal(ConversationTurn(
            speaker: .interviewer,
            text: question,
            confidence: 0.95,
            // As live speech is stamped (STTService), so answers follow the spoken language.
            detectedLanguage: SpokenLanguageDetector.detect(
                question,
                fallback: WhisperModelResolver.currentLanguageCode()
            ),
            questionCategory: analysis.category,
            utteranceIntent: analysis.intent
        )))
    }

    private func debugRegenerate(_ request: DebugURLRequest) {
        // Same as the Regenerate button.
        ResponseManager.shared.regenerateLastResponse()
    }

    private func debugFailStream(_ request: DebugURLRequest) {
        // The next answer's stream fails as an overloaded provider does, so it
        // goes through the non-streaming fallback.
        ResponseManager.shared.debugFailNextStream = true
    }

    private func debugForceAnswer(_ request: DebugURLRequest) {
        // The next generated answer is replaced before refinement sees it. A
        // retry still goes to the model.
        ResponseManager.shared.debugForcedAnswer = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "text" })?.value
    }

    private func debugScreen(_ request: DebugURLRequest) {
        // `?text=`: the screen context a capture would leave behind.
        ConversationContextManager.shared.screenContext = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "text" })?.value ?? ""
    }

    private func debugProfile(_ request: DebugURLRequest) {
        let url = request.url
        // `?mode=empty` runs with factory settings (optionally `&extra=<notes>`, `&role=`, `&resume=`
        // as personal notes), `?mode=restore` returns to the saved profile.
        // In memory only; the saved profiles are never touched.
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let manager = ProfileManager.shared
        if items.first(where: { $0.name == "mode" })?.value == "restore" {
            manager.debugOverrideActiveProfile(nil)
        } else {
            var profile = UserProfile(id: manager.activeProfile.id, profileName: "QA empty")
            profile.extraContext = items.first(where: { $0.name == "extra" })?.value ?? ""
            // `&lang=bn`: the Answer Language, to check it against the meeting language.
            if let lang = items.first(where: { $0.name == "lang" })?.value { profile.interviewLanguage = lang }
            // `&company=…&jd=…&name=…`: the vocabulary and name-aware routing inputs.
            if let company = items.first(where: { $0.name == "company" })?.value { profile.companyName = company }
            // `&meeting=<MeetingType raw value>`.
            if let meeting = items.first(where: { $0.name == "meeting" })?.value,
               let type = MeetingType(rawValue: meeting) { profile.meetingType = type }
            if let jd = items.first(where: { $0.name == "jd" })?.value { profile.jobDescription = jd }
            // `&role=<job title>` and `&resume=<résumé text>`: an empty profile, a
            // role-only profile and a profile with a résumé are three different cases.
            if let role = items.first(where: { $0.name == "role" })?.value { profile.role = role }
            if let resume = items.first(where: { $0.name == "resume" })?.value { profile.resumeText = resume }
            // `&tone=<ResponseTone raw value>` ("Friendly & Casual", "Balanced",
            // "Formal & Professional", "Highly Technical", "Executive/Strategic")
            // and `&length=<ResponseLength raw value>` ("Concise & Direct", ...).
            if let tone = items.first(where: { $0.name == "tone" })?.value,
               let value = ResponseTone(rawValue: tone) { profile.tone = value }
            if let length = items.first(where: { $0.name == "length" })?.value,
               let value = ResponseLength(rawValue: length) { profile.length = value }
            manager.debugOverrideActiveProfile(profile)
        }
        STTVocabulary.debugFullName = items.first(where: { $0.name == "name" })?.value
        STTVocabulary.refresh()
        AppLogger.app.notice("🧪 vocabulary: \(STTVocabulary.current.joined(separator: " | "), privacy: .public)")
        AppLogger.app.info("Debug profile: role=\(manager.activeProfile.role, privacy: .public) extra=\(manager.activeProfile.extraContext.count, privacy: .public) chars")
    }

    /// `meetingflow://debug/profile-state` — logs the active profile's answer settings
    /// (no personal text) as `PROFILESTATE tone=… length=… meeting=… resume=…`.
    private func debugProfileState(_ request: DebugURLRequest) {
        let profile = ProfileManager.shared.activeProfile
        let hasResume = !profile.resumeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        AppLogger.app.notice("PROFILESTATE tone=\(profile.tone.rawValue, privacy: .public) length=\(profile.length.rawValue, privacy: .public) meeting=\(profile.meetingType.rawValue, privacy: .public) resume=\(hasResume, privacy: .public)")
    }

    private func debugPin(_ request: DebugURLRequest) {
        // Toggles the pin on the newest transcript line, as its pin button does.
        let context = ConversationContextManager.shared
        if let newest = context.history.last {
            context.togglePin(newest.id)
        }
    }

    private func debugRoute(_ request: DebugURLRequest) {
        let url = request.url
        // Routing only — no answer is generated. Logs "ROUTE <route> <text>".
        // `&prev=o:…&prev=u:…&prev=a:…` scripts the turns before it (other
        // speaker, you, on-screen answer) in place of the meeting's history.
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let text = items.first(where: { $0.name == "q" })?.value ?? ""
        guard !text.isEmpty else { return }
        let scripted: [ConversationTurn] = items.filter { $0.name == "prev" }.compactMap { item in
            guard let value = item.value, value.count > 2 else { return nil }
            let speaker: SpeakerLabel = value.hasPrefix("u:") ? .candidate : value.hasPrefix("a:") ? .ai : .interviewer
            return ConversationTurn(speaker: speaker, text: String(value.dropFirst(2)), confidence: 0.95)
        }
        Task { @MainActor in
            let turn = ConversationTurn(speaker: .interviewer, text: text, confidence: 0.95)
            guard let (decision, _) = await ResponseManager.shared.decideRoute(
                for: turn, history: scripted.isEmpty ? nil : scripted
            ) else { return }
            AppLogger.app.info("ROUTE \(decision.route.rawValue, privacy: .public) by=\(decision.model, privacy: .public) conf=\(String(format: "%.2f", decision.confidence), privacy: .public) :: \(text, privacy: .public)")
        }
    }

    private func debugReplyMode(_ request: DebugURLRequest) {
        let url = request.url
        // `?mode=questions|everything|onRequest[&pause=0|1][&seconds=2|3|5]` — sets
        // When to Answer for reply-mode checks; the sandboxed preferences
        // cannot be written from outside the app.
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let raw = items.first(where: { $0.name == "mode" })?.value, ReplyMode(rawValue: raw) != nil {
            UserDefaults.standard.set(raw, forKey: ReplyMode.defaultsKey)
        }
        if let pause = items.first(where: { $0.name == "pause" })?.value {
            UserDefaults.standard.set(pause == "1", forKey: ReplyMode.answerAfterPauseKey)
        }
        if let seconds = items.first(where: { $0.name == "seconds" })?.value.flatMap(Double.init) {
            UserDefaults.standard.set(seconds, forKey: ReplyMode.pauseSecondsKey)
        }
        AppLogger.app.info("REPLYMODE mode=\(ReplyMode.current.rawValue, privacy: .public) pause=\(UserDefaults.standard.bool(forKey: ReplyMode.answerAfterPauseKey), privacy: .public) seconds=\(ResponseManager.answerPauseSeconds, privacy: .public)")
    }

    private func debugNewSession(_ request: DebugURLRequest) {
        // Clears conversation context, as the control bar's New Session does.
        ResponseManager.shared.startNewSession()
    }

    private func debugEval(_ request: DebugURLRequest) {
        let url = request.url
        // `?cache=0` answers every question fresh, for prompt evaluations.
        // Debug builds only.
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        UserDefaults.standard.set(items.first(where: { $0.name == "cache" })?.value == "0", forKey: "debugSkipResponseCache")
        AppLogger.app.info("EVAL skipCache=\(UserDefaults.standard.bool(forKey: "debugSkipResponseCache"), privacy: .public)")
    }

    private func debugAnswerNow(_ request: DebugURLRequest) {
        let path = request.path
        // The ⌥⌘↩ / Answer now path.
        ResponseManager.shared.answerLatestSpeech()
        AppLogger.app.info("ANSWERNOW requested")
    }

    private func debugReplyState(_ request: DebugURLRequest) {
        let manager = ResponseManager.shared
        AppLogger.app.info("REPLYSTATE generating=\(manager.isGenerating, privacy: .public) notice=\(manager.skippedReplyNotice ?? "none", privacy: .public) streamingQ=\(manager.streamingQuestionText ?? "none", privacy: .public)")
    }

    private func debugEngine(_ request: DebugURLRequest) {
        let url = request.url
        // `?mode=cloud_quality&engine=deepgram_flux` — the sandboxed
        // preferences cannot be written from outside the app.
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        for key in ["mode", "engine"] {
            guard let value = items.first(where: { $0.name == key })?.value else { continue }
            let defaultsKey = key == "mode" ? "transcriptionRoutingMode" : "transcriptionEngine"
            if value == "default" {
                UserDefaults.standard.removeObject(forKey: defaultsKey)
            } else {
                UserDefaults.standard.set(value, forKey: defaultsKey)
            }
        }
        AppLogger.app.info("Debug engine: mode=\(UserDefaults.standard.string(forKey: "transcriptionRoutingMode") ?? "default", privacy: .public) engine=\(UserDefaults.standard.string(forKey: "transcriptionEngine") ?? "default", privacy: .public)")
    }

    private func debugAnswerModel(_ request: DebugURLRequest) {
        let url = request.url
        // `?id=anthropic/claude-sonnet-5.5` — what Settings › Answer Model sets;
        // the sandboxed preferences cannot be written from outside the app.
        if let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "id" })?.value, AIModel(rawValue: id) != nil {
            UserDefaults.standard.set(id, forKey: "selectedModel")
        }
        let effective = SubscriptionService.shared.selectedAnswerModel
        Task { await AdaptiveModelSelector.shared.setUserPreference(effective) }
        AppLogger.app.info("Debug answer model: selected=\(UserDefaults.standard.string(forKey: "selectedModel") ?? "default", privacy: .public) effective=\(effective.rawValue, privacy: .public) plan=\(SubscriptionService.shared.currentPlan?.id ?? "none", privacy: .public)")
    }

    private func debugReport(_ request: DebugURLRequest) {
        // A sample post-meeting report, for checking the report UI.
        MeetingReportService.shared.showSampleReport()
        NotificationCenter.default.post(name: .showTranscript, object: nil)
    }

    private func debugSeedCapture(_ request: DebugURLRequest) {
        let url = request.url
        // `?kind=code|wrong|fix|chart|diagram|report&typing=1&note=1&verify=1` — a sample
        // reading in the capture panel, with no screenshot and no request.
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let kind = items.first(where: { $0.name == "kind" })?.value ?? "code"
        ScreenCaptureViewModel.shared.debugSeedSample(
            kind: kind,
            typing: items.first(where: { $0.name == "typing" })?.value == "1",
            withNote: items.first(where: { $0.name == "note" })?.value == "1",
            verify: items.first(where: { $0.name == "verify" })?.value == "1"
        )
        NotificationCenter.default.post(name: .showTranscript, object: nil)
    }

    /// `meetingflow://debug/capture-reopen` — what ⌥⌘V does: reopen the last
    /// reading when the panel is closed, close it when open.
    private func debugCaptureReopen(_ request: DebugURLRequest) {
        ScreenCaptureViewModel.shared.toggleLastReading()
    }

    /// `meetingflow://debug/capture-key?k=e` — a key as the focused panel would get it.
    private func debugCaptureKey(_ request: DebugURLRequest) {
        let key = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "k" })?.value ?? ""
        guard let action = CapturePanelKeys.action(for: KeyEquivalent(Character(key.isEmpty ? " " : key)), characters: key, modifiers: []) else { return }
        ScreenCaptureViewModel.shared.perform(action)
    }

    private func debugCaptureImage(_ request: DebugURLRequest) {
        guard let path = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "path" })?.value else { return }
        ScreenCaptureViewModel.shared.debugReadImage(path: path)
    }

    private func debugCaptureScroll(_ request: DebugURLRequest) {
        let url = request.url
        let by = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "by" })?.value.flatMap(Int.init) ?? 1
        ScreenCaptureViewModel.shared.scroll(by: by)
    }

    private func debugCaptureHistory(_ request: DebugURLRequest) {
        let url = request.url
        let by = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "by" })?.value.flatMap(Int.init) ?? -1
        by < 0 ? ScreenCaptureViewModel.shared.showPreviousCapture() : ScreenCaptureViewModel.shared.showNextCapture()
    }

    private func debugCaptureBegin(_ request: DebugURLRequest) {
        let url = request.url
        // `?stack=1` opens the overlay in add-to-stack mode: nothing is uploaded.
        let stack = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "stack" })?.value == "1"
        ScreenCaptureViewModel.shared.beginCapture(stackOnly: stack)
    }

    private func debugCapturePick(_ request: DebugURLRequest) {
        let url = request.url
        let target = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "target" })?.value ?? "cancel"
        ScreenCaptureViewModel.shared.debugPick(target)
    }

    private func debugCaptureState(_ request: DebugURLRequest) {
        ScreenCaptureViewModel.shared.debugLogState()
    }

    private func debugVisionProbe(_ request: DebugURLRequest) {
        let items = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first(where: { $0.name == name })?.value }
        let dims = value("dims")?.split(separator: ",").compactMap { Int($0) } ?? [1280, ScreenCaptureService.maxImageDimension]
        let size = value("size")?.split(separator: "x").compactMap { Int($0) } ?? [2880, 1800]
        let points = value("pt").flatMap(Double.init) ?? 11
        Task {
            await VisionResolutionProbe.run(dimensions: dims, width: size.first ?? 2880, height: size.last ?? 1800,
                                            points: CGFloat(points))
        }
    }

    private func debugCaptureTab(_ request: DebugURLRequest) {
        UnifiedWindowController.shared.focusCapturePanel()
    }

    private func debugReplay(_ request: DebugURLRequest) {
        let url = request.url
        let path = request.path
        let stt = STTService.shared
        guard stt.isListening || DebugAudioReplay.startsMeeting(url) else {
            AppLogger.app.info("Ignored debug URL \(path, privacy: .public)")
            return
        }
        if let recording = query(request, "recording") {
            DebugAudioReplay.shared.runRecording(recording, startMeeting: !stt.isListening)
            return
        }
        DebugAudioReplay.shared.run(
            DebugAudioReplay.parse(url),
            startMeeting: !stt.isListening,
            micFloor: DebugAudioReplay.micNoiseFloor(url),
            echo: DebugAudioReplay.speakerEcho(url)
        )
    }

    private func debugRelayStall(_ request: DebugURLRequest) {
        // `?ms=<delay>&refuse=<count>`: stalls or refuses resumed relay admissions.
        let items = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        StreamingLaneEngine.debugResumeStall = (items.first { $0.name == "ms" }?.value).flatMap(Double.init).map { $0 / 1000 } ?? 0
        StreamingLaneEngine.debugRefuseResumes = (items.first { $0.name == "refuse" }?.value).flatMap(Int.init) ?? 0
        StreamingLaneEngine.debugConnectStall = ((items.first { $0.name == "connect" }?.value).flatMap(Double.init) ?? 0) / 1000
        StreamingLaneEngine.debugMicFinalDelay = ((items.first { $0.name == "final" }?.value).flatMap(Double.init) ?? 0) / 1000
        AppLogger.app.info("🧪 relay-stall \(StreamingLaneEngine.debugResumeStall, privacy: .public)s refuse=\(StreamingLaneEngine.debugRefuseResumes, privacy: .public)")
    }

    /// `?close=1` closes it. Opens the same system file picker the résumé upload
    /// uses, so its screen-capture state can be read from outside the app.
    private func debugOpenPanel(_ request: DebugURLRequest) {
        if request.url.query?.contains("close=1") == true {
            NSApp.windows.filter { $0 is NSOpenPanel }.forEach { $0.close() }
            return
        }
        let panel = NSOpenPanel()
        panel.title = "Debug picker"
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { _ in }
        AppLogger.app.notice("🧪 open-panel shown sharingType=\(panel.sharingType.rawValue, privacy: .public)")
    }

    /// `?name=&text=` sets the active profile's reference documents (`clear=1`
    /// removes them); `q=` logs the passages a question would get.
    private func debugReferences(_ request: DebugURLRequest) {
        let items = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value }
        let store = ReferenceDocumentStore.shared
        if value("clear") == "1" {
            store.setForTesting([])
        } else if let text = value("text") {
            store.setForTesting([(value("name") ?? "debug.txt", text)])
        }
        let passages = value("q").map { query in
            store.library?.relevantExcerpts(query: query, maxExcerpts: 3).map(\.document).joined(separator: ",") ?? ""
        } ?? "-"
        AppLogger.app.notice("🧪 references docs=\(store.documents.count, privacy: .public) passages=\(store.library?.passageCount() ?? 0, privacy: .public) hits=\(passages, privacy: .public)")
    }

    /// `?file=bench-hard.json` (in Downloads/MeetingFlow Snapshots): runs the
    /// retrieval benchmark end to end and writes `reference-eval.txt`.
    private func debugReferenceEval(_ request: DebugURLRequest) {
        guard let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
        let file = query(request, "file") ?? "bench-hard.json"
        let url = downloads.appendingPathComponent("MeetingFlow Snapshots", isDirectory: true).appendingPathComponent(file)
        Task { @MainActor in
            let report = await ReferenceRetrievalEval.run(benchURL: url)
            self.writeDebugReport("reference-eval-\((file as NSString).deletingPathExtension)", report)
        }
    }

    private func debugLaneFault(_ request: DebugURLRequest) {
        // `?lane=system|mic&after=<seconds>&mode=drop|stall`: kill or silently
        // stall a live lane mid-meeting, to exercise lost-speech recovery.
        let items = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value }
        let source: AudioSource = value("lane") == "mic" ? .microphone : .systemAudio
        let after = value("after").flatMap(Double.init) ?? 0
        let stall = value("mode") == "stall"
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(after))
            await STTService.shared.debugFaultLane(source, stall: stall)
        }
    }

    private func debugSeedAnswers(_ request: DebugURLRequest) {
        // A report left open from the last meeting covers the answer card.
        MeetingReportService.shared.dismissReport()
        ResponseManager.shared.seedSampleAnswers()
        NotificationCenter.default.post(name: .showTranscript, object: nil)
    }

    private func debugAnswerStep(_ request: DebugURLRequest) {
        let url = request.url
        let by = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "by" })?.value.flatMap(Int.init) ?? -1
        NotificationCenter.default.post(name: .answerBrowseRequested, object: by)
    }

    private func debugRefine(_ request: DebugURLRequest) {
        // Same as tapping a Refine answer chip: `?intent=clarify` is Ask back.
        let raw = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "intent" })?.value ?? ""
        guard let intent = InteractionIntent(rawValue: raw) else { return }
        AppLogger.app.info("REFINE \(raw, privacy: .public)")
        ResponseManager.shared.generateIntentResponse(intent: intent)
    }

    /// `meetingflow://debug/compose?text=…&image=/path.png`: sends text through the answer
    /// box exactly as typing it and pressing send does (`sendComposed`), optionally with
    /// a screenshot attached first. No image: a typed question, or a steer when an answer is
    /// on screen. For testing the box without driving the desktop.
    private func debugCompose(_ request: DebugURLRequest) {
        let items = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first(where: { $0.name == name })?.value }
        let text = value("text") ?? ""
        let path = value("image")
        Task { @MainActor in
            let area = AreaCaptureService.shared
            if let path {
                if let image = NSImage(contentsOfFile: path),
                   let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    let added = await area.append(cgImage)
                    AppLogger.ui.info("compose: image \(cgImage.width)x\(cgImage.height) attached=\(added) stack=\(area.attachments.count)")
                } else {
                    AppLogger.ui.info("compose: cannot load image \(path, privacy: .public)")
                }
            }
            area.sendComposed(text)
            if let reason = area.errorMessage {
                AppLogger.ui.info("compose: refused: \(reason, privacy: .public)")
            }
        }
    }

    private func debugNote(_ request: DebugURLRequest) {
        UnifiedWindowController.shared.focusAnswerNote()
    }

    private func debugFixQuestion(_ request: DebugURLRequest) {
        NotificationCenter.default.post(name: .debugBeginQuestionFix, object: nil)
    }

    private func debugStealth(_ request: DebugURLRequest) {
        let url = request.url
        // Screenshots of the overlay need stealth off; `?on=1` puts it back.
        let on = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "on" })?.value != "0"
        UserDefaults.standard.set(on, forKey: "isStealthMode")
    }

    private func debugCredits(_ request: DebugURLRequest) {
        let url = request.url
        // `?left=40` previews a low balance on the Plans page; `?left=real` restores it.
        let left = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "left" })?.value
        SubscriptionService.shared.debugCreditsLeftOverride = left.flatMap(Double.init)
    }

    private func debugSeedHistory(_ request: DebugURLRequest) {
        MeetingReportService.shared.seedSampleHistory()
    }

    private func debugClearSamples(_ request: DebugURLRequest) {
        MeetingReportService.shared.clearSampleHistory()
    }

    private func debugSimulateFailure(_ request: DebugURLRequest) {
        let url = request.url
        // `?kind=outage|offline|hidden|capture|clear` — the failure states
        // from the 2026-10-27 error audit, without breaking the network.
        let kind = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "kind" })?.value ?? "clear"
        let manager = ResponseManager.shared
        let stt = STTService.shared
        manager.dismissError()
        stt.warningMessage = nil
        AreaCaptureService.shared.debugSetError(nil)
        SubscriptionService.shared.debugSetAccountUnreachable(false)
        manager.debugSetOnline(true)
        switch kind {
        case "outage":
            SubscriptionService.shared.debugSetAccountUnreachable(true)
            manager.debugPresentFailure(SubscriptionService.shared.outOfCreditsMessage)
        case "offline":
            manager.debugSetOnline(false)
            stt.warningMessage = STTService.offlineWarning
        case "offline-answer":
            manager.debugSetOnline(false)
            manager.debugPresentFailure("You're offline. It retries automatically when you reconnect.")
        case "hidden":
            // The persistent warning that used to cover a failed answer.
            stt.warningMessage = "Speaker capture is off. Microphone text is not attributed to you or the speaker; turn on System Audio for speaker transcripts and AI answers."
            manager.debugPresentFailure(AppError.modelOverloaded.userFacingMessage)
        case "capture":
            manager.debugSetOnline(false)
            AreaCaptureService.shared.debugSetError(manager.imageQuestionBlockReason())
        default:
            break
        }
        AppLogger.app.info("SIMULATE kind=\(kind, privacy: .public) reason=\(manager.debugUserActionBlockReason() ?? "none", privacy: .public) outOfCredits=\(SubscriptionService.shared.outOfCreditsMessage, privacy: .public)")
        UnifiedWindowController.shared.show()
    }

    private func debugSnapshot(_ request: DebugURLRequest) {
        let url = request.url
        // `?window=settings&out=name.png` — the app draws its own window into
        // a PNG in Downloads/MeetingFlow Snapshots (the sandbox allows
        // Downloads), for screenshots when screen capture is unavailable.
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let which = items.first(where: { $0.name == "window" })?.value ?? "settings"
        guard let out = items.first(where: { $0.name == "out" })?.value else { return }
        if which == "shortcuts" {
            // `?window=shortcuts&scheme=dark|light&editor=1&out=name.png` — Settings › Shortcuts alone, drawn
            // with two of your own shortcuts and one moved key, then put back exactly as it was.
            let dark = (items.first(where: { $0.name == "scheme" })?.value ?? "dark") != "light"
            let editor = items.first(where: { $0.name == "editor" })?.value == "1"
            let before = ShortcutStore.isEnabled()
            let seeded = [
                CustomShortcutStore.add(name: "Shorter", prompt: "Make it shorter and keep only the key point."),
                CustomShortcutStore.add(name: "Add an example", prompt: "Add one concrete example I can say aloud."),
            ].compactMap { $0 }
            if let first = seeded.first {
                CustomShortcutStore.setBinding(ShortcutBinding.optionCommand(UInt32(kVK_ANSI_Q), "Q"), for: first.id)
            }
            ShortcutStore.set(ShortcutBinding(keyCode: UInt32(kVK_ANSI_Y), carbonModifiers: UInt32(controlKey | optionKey), keyLabel: "Y"),
                              for: "capture")
            let off = items.first(where: { $0.name == "enabled" })?.value == "0"
            if off { ShortcutStore.setEnabled(false) }
            let renderer = ImageRenderer(content: ShortcutsSettingsContent(opensEditor: editor)
                .frame(width: 680)
                .padding(16)
                .background(Color(nsColor: dark ? NSColor(white: 0.13, alpha: 1) : NSColor(white: 0.96, alpha: 1)))
                .environment(\.colorScheme, dark ? .dark : .light))
            renderer.scale = 2
            if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff),
               let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first {
                let folder = downloads.appendingPathComponent("MeetingFlow Snapshots", isDirectory: true)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? rep.representation(using: .png, properties: [:])?
                    .write(to: folder.appendingPathComponent((out as NSString).lastPathComponent))
            }
            seeded.forEach { CustomShortcutStore.delete(id: $0.id) }
            ShortcutStore.reset("capture")
            ShortcutStore.setEnabled(before)
            return
        }
        if which == "auto-top-up" {
            // The row alone, drawn by SwiftUI at 2x on the settings background.
            let renderer = ImageRenderer(content: AutoTopUpSettingRow()
                .frame(width: 680)
                .padding(16)
                .background(Color(nsColor: .windowBackgroundColor))
                .environment(\.colorScheme, .dark))
            renderer.scale = 2
            if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff),
               let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first {
                let folder = downloads.appendingPathComponent("MeetingFlow Snapshots", isDirectory: true)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? rep.representation(using: .png, properties: [:])?
                    .write(to: folder.appendingPathComponent((out as NSString).lastPathComponent))
            }
            return
        }
        guard
              let window = (which == "settings" ? settingsWindow : NSApp.windows.first { $0.isVisible && $0 !== settingsWindow }),
              let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
        let folder = downloads.appendingPathComponent("MeetingFlow Snapshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent((out as NSString).lastPathComponent)
        try? rep.representation(using: .png, properties: [:])?.write(to: file)
        AppLogger.app.info("SNAPSHOT window=\(which, privacy: .public)")
    }

    private func debugAutoTopUp(_ request: DebugURLRequest) {
        let url = request.url
        // `?state=off|on|paused|limit|clear` — the auto top-up setting and
        // the strip's wording, without touching the server or a card.
        let state = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "state" })?.value ?? "clear"
        func status(enabled: Bool, paused: String? = nil, used: Int = 1) -> AutoTopUpStatus {
            AutoTopUpStatus(enabled: enabled, pack_id: "plus", paused_reason: paused,
                            used_this_month: used, monthly_limit: 3, threshold_credits: 45)
        }
        switch state {
        case "off": SubscriptionService.shared.debugSetAutoTopUp(status(enabled: false, used: 0))
        case "on": SubscriptionService.shared.debugSetAutoTopUp(status(enabled: true))
        case "paused": SubscriptionService.shared.debugSetAutoTopUp(status(enabled: true, paused: "card_declined"))
        case "limit": SubscriptionService.shared.debugSetAutoTopUp(status(enabled: true, used: 3))
        default: SubscriptionService.shared.debugSetAutoTopUp(nil)
        }
        AppLogger.app.info("AUTO-TOP-UP preview state=\(state, privacy: .public) plan=\(SubscriptionService.shared.planId, privacy: .public)")
    }

    private func debugTopup(_ request: DebugURLRequest) {
        let url = request.url
        // `?stage=low|soon|reserve|ending|stopped|clear` — the meeting
        // top-up strip at each stage, with no meeting or real balance.
        let stage = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "stage" })?.value ?? "clear"
        let perMinute = MeetingCreditEstimate.creditsPerMinute(engine: STTService.shared.currentTranscriptionEngine())
            ?? AppConfig.estimatedMixedCreditsPerMinute
        let subscription = SubscriptionService.shared
        STTService.shared.warningMessage = nil
        switch stage {
        case "low":
            subscription.debugTopUpPreview = .init(creditsLeft: perMinute * 25, reserveCredits: perMinute * 12, outOfCredits: false)
        case "soon":
            subscription.debugTopUpPreview = .init(creditsLeft: perMinute * 7, reserveCredits: perMinute * 12, outOfCredits: false)
        case "reserve":
            subscription.debugTopUpPreview = .init(creditsLeft: 0, reserveCredits: perMinute * 12, outOfCredits: true)
        case "ending":
            subscription.debugTopUpPreview = .init(creditsLeft: 0, reserveCredits: perMinute * 2, outOfCredits: true)
        case "stopped":
            subscription.debugTopUpPreview = .init(creditsLeft: 0, reserveCredits: 0, outOfCredits: true)
            STTService.shared.warningMessage = STTService.creditsStoppedWarning
        default:
            subscription.debugTopUpPreview = nil
        }
        // `&packs=1` opens the pack row, as if Top up was pressed.
        if URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.contains(where: { $0.name == "packs" && $0.value == "1" }) == true {
            subscription.debugTopUpPreview?.showsPacks = true
        }
        AppLogger.app.info("TOPUP stage=\(stage, privacy: .public) packs=\(subscription.creditPacks.count, privacy: .public)")
        UnifiedWindowController.shared.show()
    }

    private func debugOverlay(_ request: DebugURLRequest) {
        // Brings the floating panel forward, for screenshots of the banners.
        UnifiedWindowController.shared.show()
    }

    private func debugSeedCalendar(_ request: DebugURLRequest) {
        let url = request.url
        // Sample meetings in memory only; no calendar is read or written.
        // `?kind=tomorrow|empty|loading` shows the other strip states.
        let kind = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "kind" })?.value ?? "today"
        CalendarService.shared.debugSeedSampleMeetings(kind: kind)
    }

    private func debugCalendarStart(_ request: DebugURLRequest) {
        let url = request.url
        let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "id" })?.value ?? "dbg-2"
        CalendarService.shared.debugStartSample(id: id)
    }

    private func debugCalendarConnect(_ request: DebugURLRequest) {
        let url = request.url
        // `?provider=google|microsoft`: starts the real sign-in. Stealth must
        // be off for it to open, so this turns it off; `/stealth?on=1` after.
        let name = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "provider" })?.value ?? "google"
        if let provider = CloudCalendarProvider(rawValue: name) {
            UserDefaults.standard.set(false, forKey: "isStealthMode")
            Task { @MainActor in await CloudCalendarService.shared.connect(provider) }
        }
    }

    private func debugCalendarRefresh(_ request: DebugURLRequest) {
        Task { @MainActor in
            await CloudCalendarService.shared.refreshConnections()
            CalendarService.shared.refreshNow()
        }
    }

    private func debugCalendarAi(_ request: DebugURLRequest) {
        let url = request.url
        // `/debug/calendar-ai?on=1|0`: the opt-in, without the consent sheet.
        let on = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "on" })?.value ?? "1"
        CalendarMeetingTypeResolver.shared.isEnabled = on != "0"
    }

    private func debugCalendarSheet(_ request: DebugURLRequest) {
        NotificationCenter.default.post(name: .debugOpenCalendarSources, object: nil)
    }

    private func debugCalendarRestore(_ request: DebugURLRequest) {
        CalendarService.shared.debugRestoreProfile()
    }

    private func debugClearCalendar(_ request: DebugURLRequest) {
        CalendarService.shared.debugClearSampleMeetings()
    }

    private func debugHistoryDelete(_ request: DebugURLRequest) {
        let url = request.url
        let index = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "index" })?.value.flatMap(Int.init) ?? 0
        NotificationCenter.default.post(name: .debugHistoryDelete, object: index)
    }

    private func debugHistoryTrash(_ request: DebugURLRequest) {
        NotificationCenter.default.post(name: .debugHistoryTrash, object: nil)
    }

    private func debugHistorySelect(_ request: DebugURLRequest) {
        let url = request.url
        let path = request.path
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if path == "/history-select", let index = items.first(where: { $0.name == "index" })?.value.flatMap(Int.init) {
            NotificationCenter.default.post(name: .debugHistorySelect, object: index)
        } else if let tab = items.first(where: { $0.name == "to" })?.value {
            NotificationCenter.default.post(name: .debugHistoryTab, object: tab)
        }
    }

    private func debugReportScroll(_ request: DebugURLRequest) {
        let url = request.url
        let section = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "to" })?.value ?? "hero"
        NotificationCenter.default.post(name: .debugReportScroll, object: section)
    }

    private func debugMinimize(_ request: DebugURLRequest) {
        let path = request.path
        let minimized = path == "/minimize"
        withAnimation(ControlBarView.minimizeAnimation) {
            UserDefaults.standard.set(minimized, forKey: "isControlBarMinimized")
        }
        NotificationCenter.default.post(name: .controlBarMinimized, object: minimized)
    }

    private func debugWhisperState(_ request: DebugURLRequest) {
        Task {
            let loaded = await WhisperEngine.shared.loadedModel?.rawValue ?? "none"
            AppLogger.app.info("WHISPERSTATE loaded=\(loaded, privacy: .public) resolved=\(WhisperModelResolver.resolvedModel().rawValue, privacy: .public) language=\(WhisperModelResolver.currentLanguageCode(), privacy: .public)")
        }
    }

    private func debugLanguage(_ request: DebugURLRequest) {
        let url = request.url
        // `?name=Bengali` (a picker display name, or Auto-detect): the meeting
        // audio language, for checking every language end to end.
        if let name = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "name" })?.value {
            UserDefaults.standard.set(name, forKey: "onboardingMeetingAudioLanguage")
            AppLogger.app.info("Debug language: \(name, privacy: .public) → \(WhisperModelResolver.currentLanguageCode(), privacy: .public)")
        }
    }

    private func debugTranscript(_ request: DebugURLRequest) {
        // Plain-text dump of the last turns and answer. Debug builds only.
        for turn in ConversationContextManager.shared.history.suffix(6) {
            AppLogger.app.info("TRANSCRIPT \(turn.speaker.rawValue, privacy: .public) [\(turn.detectedLanguage, privacy: .public)] \(turn.text, privacy: .public)")
        }
        let manager = ResponseManager.shared
        AppLogger.app.info("ANSWER generating=\(manager.isGenerating, privacy: .public) error=\(manager.lastErrorMessage ?? "none", privacy: .public) text=\(manager.currentResponse?.text ?? manager.streamingText, privacy: .public)")
    }
}
#endif
