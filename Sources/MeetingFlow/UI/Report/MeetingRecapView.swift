import SwiftUI
import AppKit
import Combine

struct MeetingRecapView: View {
    let recap: MeetingRecap
    var onChange: ((MeetingRecap) -> Void)? = nil
    // A local editable copy; incoming AI/report updates are synchronized below.
    @State private var value: MeetingRecap
    @State private var editing: MeetingRecapEntry?
    @State private var draftRequest: FollowUpDraftRequest?
    @State private var actionsOnly = false
    @State private var copied = false

    init(recap: MeetingRecap, onChange: ((MeetingRecap) -> Void)? = nil) {
        self.recap = recap
        self.onChange = onChange
        _value = State(initialValue: recap)
    }

    private func save(_ next: MeetingRecap) { value = next; onChange?(next) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Meeting notes").font(.headline)
                Spacer()
                Button(copied ? "Copied" : "Copy notes") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(value.plainText, forType: .string)
                    copied = true
                }.buttonStyle(.bordered).font(.caption)
            }
            Text("Draft from captured speech. Review facts and speaker labels before sharing.")
                .font(.caption).foregroundStyle(.secondary)
            Picker("Notes view", selection: $actionsOnly) {
                Text("All notes").tag(false)
                Text("Actions (\(value.actions.count))").tag(true)
            }.pickerStyle(.segmented).labelsHidden().accessibilityLabel("Notes view")
            if !value.actions.isEmpty {
                Text("\(value.reviewedActionCount) of \(value.actions.count) actions reviewed · \(value.completedActionCount) completed")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if onChange != nil { followUpControls }
            if value.isPartial == true {
                Text("Based on excerpts. Other commitments may be missing.").font(.caption).foregroundStyle(.secondary)
            }
            if (value.omittedItemCount ?? 0) > 0 {
                Text("Items without a matching transcript quote were left out.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(value.sections.filter { !actionsOnly || $0.0 == "Action items" }, id: \.0) { title, items in
                VStack(alignment: .leading, spacing: 8) {
                    HStack { Text(title).font(.subheadline.bold()); Spacer(); Text("\(items.count)").font(.caption).foregroundStyle(.secondary) }
                    if items.isEmpty { Text("None captured.").font(.caption).foregroundStyle(.secondary) }
                    ForEach(items) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.reviewedText).font(.system(size: 13)).textSelection(.enabled)
                                .strikethrough(item.review?.completed == true)
                            if title == "Action items" {
                                Text("Owner: \(item.reviewedOwner) · Due: \(item.reviewedDue)")
                                    .font(.caption).foregroundStyle(.secondary)
                                if onChange != nil {
                                    ViewThatFits(in: .horizontal) {
                                      HStack {
                                        Button(item.review == nil ? "Review action" : "Edit action") { editing = item }
                                        if let review = item.review {
                                            Button(review.completed ? "Reopen" : "Mark complete") {
                                                var next = value
                                                if let i = next.actions.firstIndex(where: { $0.id == item.id }) {
                                                    next.actions[i].review?.completed.toggle(); save(next)
                                                }
                                            }
                                            Text(review.completed ? "Completed" : "Reviewed").foregroundStyle(.secondary)
                                        }
                                      }
                                      VStack(alignment: .leading, spacing: 6) {
                                        Button(item.review == nil ? "Review action" : "Edit action") { editing = item }
                                        if let review = item.review {
                                            Button(review.completed ? "Reopen" : "Mark complete") { toggleCompletion(item) }
                                        }
                                      }
                                    }.font(.caption).buttonStyle(.bordered)
                                }
                            }
                            DisclosureGroup("\(item.timeLabel) · Transcript evidence") {
                                Text("“\(item.quote)”").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            }.font(.caption)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
        .onChange(of: recap) { _, next in value = next; copied = false }
        .sheet(item: $editing) { item in
            MeetingActionEditor(item: item) { review in
                var next = value
                if let i = next.actions.firstIndex(where: { $0.id == item.id }) {
                    next.actions[i].review = review; save(next)
                }
                editing = nil
            }
        }
        .sheet(item: $draftRequest) { request in
            FollowUpDraftEditor(initialText: request.text) { text in
                var next = value
                next.followUpDraft = String(text.prefix(12000))
                save(next)
                draftRequest = nil
            }
        }
    }

    private func toggleCompletion(_ item: MeetingRecapEntry) {
        var next = value
        if let index = next.actions.firstIndex(where: { $0.id == item.id }) {
            next.actions[index].review?.completed.toggle(); save(next)
        }
    }

    private var followUpControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(value.followUpDraft == nil ? "Create follow-up draft" : "Open saved draft") {
                draftRequest = FollowUpDraftRequest(text: value.followUpDraft ?? value.suggestedFollowUp)
            }.buttonStyle(.bordered)
            Text("Local draft · no extra AI credits · includes reviewed actions only")
                .font(.caption).foregroundStyle(.secondary)
            if value.followUpDraft != nil {
                Button("Rebuild from current notes") { draftRequest = FollowUpDraftRequest(text: value.suggestedFollowUp) }.font(.caption)
            }
        }
    }
}

private struct FollowUpDraftRequest: Identifiable {
    let id = UUID()
    let text: String
}

private struct FollowUpDraftEditor: View {
    let save: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var copied = false
    @State private var confirmDiscard = false
    private let originalText: String
    init(initialText: String, save: @escaping (String) -> Void) {
        self.save = save
        originalText = initialText
        _text = State(initialValue: initialText)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Review follow-up draft").font(.headline)
            Text("Check names, dates and decisions before sharing.").font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $text).font(.body).frame(minHeight: 220)
                .accessibilityLabel("Follow-up draft")
            HStack {
                Button("Close") { if text == originalText { dismiss() } else { confirmDiscard = true } }
                Spacer()
                Button("Save draft") { save(text) }
                Button(copied ? "Copied" : "Copy draft") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    copied = true
                }
            }
        }.padding(20).frame(width: 480, height: 370)
            .interactiveDismissDisabled(text != originalText)
            .confirmationDialog("Discard unsaved draft changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard changes", role: .destructive) { dismiss() }
                Button("Keep editing", role: .cancel) { }
            }
            .onChange(of: text) { _, _ in copied = false }
    }
}

private struct MeetingActionEditor: View {
    let item: MeetingRecapEntry
    let save: (MeetingActionReview) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var owner: String
    @State private var due: String
    init(item: MeetingRecapEntry, save: @escaping (MeetingActionReview) -> Void) {
        self.item = item; self.save = save
        _text = State(initialValue: item.reviewedText)
        _owner = State(initialValue: item.review?.owner ?? item.owner ?? "")
        _due = State(initialValue: item.review?.due ?? item.due ?? "")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Review action item").font(.headline)
            VStack(alignment: .leading, spacing: 4) { Text("Action").font(.caption); TextField("Action", text: $text).accessibilityLabel("Action") }
            VStack(alignment: .leading, spacing: 4) { Text("Owner (optional)").font(.caption); TextField("Not assigned", text: $owner).accessibilityLabel("Action owner") }
            VStack(alignment: .leading, spacing: 4) { Text("Due date (optional)").font(.caption); TextField("Not specified", text: $due).accessibilityLabel("Action due date") }
            Text("Your edits are separate from the original evidence.").font(.caption).foregroundStyle(.secondary)
            Text("“\(item.quote)”").font(.caption).textSelection(.enabled)
            HStack { Button("Cancel") { dismiss() }; Spacer(); Button("Save reviewed action") {
                save(MeetingActionReview(text: String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600)),
                    owner: String(owner.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)),
                    due: String(due.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)), completed: item.review?.completed ?? false))
            }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
        }.textFieldStyle(.roundedBorder).padding(20).frame(width: 420)
    }
}

struct LiveMeetingNotesView: View {
    var onShowTranscript: () -> Void = {}
    @ObservedObject private var notes = LiveMeetingNotesService.shared
    @ObservedObject private var context = ConversationContextManager.shared
    @ObservedObject private var subscription = SubscriptionService.shared
    @State private var tick = Date()
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    var body: some View {
        let _ = tick
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Live notes").font(.headline)
                    Spacer()
                    if notes.isUpdating { ProgressView().controlSize(.small) }
                    Button(updateTitle) { notes.update() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!notes.canUpdate || !notes.hasChanges || context.history.allSatisfy { $0.speaker == .ai })
                }
                Text("Draft during the meeting. Finalize after stopping to include the latest conversation.")
                    .font(.caption).foregroundStyle(.secondary)
                Text(subscription.canUseAIInsights ? "Manual updates use AI credits. Reviewing, copying and drafting are local." : "AI meeting notes require Pro or Premium.")
                    .font(.caption).foregroundStyle(.secondary)
                if subscription.canUseAIInsights && !subscription.canStartBillableRequest {
                    Text(subscription.outOfCreditsMessage).font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Text(notes.updatedAt.map { "Updated \($0.formatted(date: .omitted, time: .shortened)) · \(notes.newTurnCount) new speech segments" } ?? "\(notes.newTurnCount) speech segments ready")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button("Review speakers", action: onShowTranscript).font(.caption)
                }
                if subscription.pendingAIRequests > 0 { Text("AI usage pending · balance syncs after processing").font(.caption).foregroundStyle(.secondary) }
                if let error = notes.error { Text(error).font(.caption).foregroundStyle(.secondary) }
            }.padding(12)
            Divider()
            ScrollView {
                if let recap = notes.recap { MeetingRecapView(recap: recap, onChange: notes.edit).padding(8) }
                else {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Turn conversation into clear next steps", systemImage: "note.text").font(.headline)
                        Text("1. Capture some conversation.\n2. Choose Create notes.\n3. Review actions and their transcript evidence.")
                            .font(.callout).foregroundStyle(.secondary)
                        Text("Voice labels are estimates. Soniox can separate voices; review names before sharing.")
                            .font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .onReceive(clock) { tick = $0 }
    }
    private var updateTitle: String {
        if notes.isUpdating { return "Updating…" }
        if !notes.hasChanges && notes.recap != nil { return "Up to date" }
        if notes.waitSeconds > 0 { return "Update in \(notes.waitSeconds)s" }
        return notes.recap == nil ? "Create notes" : "Update notes"
    }
}

/// Reads the saved report rather than retaining a stale history-screen value.
struct ReportMeetingNotesView: View {
    let report: MeetingReport
    @ObservedObject private var reports = MeetingReportService.shared
    @ObservedObject private var store = SessionStore.shared
    @ObservedObject private var subscription = SubscriptionService.shared
    private var current: MeetingReport {
        store.sessions.first(where: { $0.report?.id == report.id })?.report
            ?? (reports.currentReport?.id == report.id ? reports.currentReport : nil) ?? report
    }
    private var turns: [ConversationTurn] { reports.turns(for: current) }
    private var hasSpeech: Bool { turns.contains { $0.speaker != .ai && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
    private var needsUpdate: Bool { current.recap?.needsUpdate(for: turns) ?? true }
    private var isThisReport: Bool { reports.notesReportID == report.id }
    private var busy: Bool { isThisReport && reports.isLoadingInsights }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(current.recap == nil ? "Meeting notes" : needsUpdate ? "Notes need an update" : "Notes up to date",
                      systemImage: needsUpdate ? "note.text" : "checkmark.circle")
                    .font(.headline)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button(busy ? "Updating…" : !needsUpdate ? "Up to date" : current.recap == nil ? "Create notes" : "Finalize notes") {
                    reports.finalizeNotes(for: current, turns: turns)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!needsUpdate || !hasSpeech || reports.isLoadingInsights || !subscription.canUseAIInsights || !subscription.canStartBillableRequest)
            }
            Text(statusText).font(.caption).foregroundStyle(.secondary)
            if let time = current.recap?.generatedAt {
                Text("Updated \(time.formatted(date: .abbreviated, time: .shortened)) · Review before sharing")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text(subscription.canUseAIInsights ? "Creating or finalizing uses AI credits. Viewing and editing saved notes are local." : "AI meeting notes require Pro or Premium.")
                .font(.caption).foregroundStyle(.secondary)
            if subscription.canUseAIInsights && !subscription.canStartBillableRequest {
                Text(subscription.outOfCreditsMessage).font(.caption).foregroundStyle(.secondary)
            }
            if isThisReport, let error = reports.insightsError {
                Text(error).font(.caption).foregroundStyle(.secondary)
            }
            if let recap = current.recap {
                MeetingRecapView(recap: recap) { reports.updateRecap($0, for: current) }
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
    }
    private var statusText: String {
        if !hasSpeech { return "No captured speech is available for notes." }
        if current.recap == nil { return "Your transcript is saved. Create a recap when you are ready." }
        if needsUpdate { return current.recap?.sourceFingerprint == nil ? "These saved notes have no coverage record. Finalize to check them against the saved conversation." : "Speech or speaker details changed after the last update. Finalize to include those changes." }
        return "These notes use the latest captured conversation. No additional AI request is needed."
    }
}
