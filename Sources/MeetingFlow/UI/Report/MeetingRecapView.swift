import SwiftUI
import AppKit
import Combine

// MARK: - MeetingRecapView

/// The notes themselves: summary, decisions, action items and open questions.
///
/// Every item still carries its transcript quote, but as a quiet timestamp
/// chip (hover for the quote, click to pin it) rather than an open
/// disclosure under every line. Actions are confirmed and ticked off in
/// place; only the wording, owner and date need the editor.
struct MeetingRecapView: View {
    let recap: MeetingRecap
    var onChange: ((MeetingRecap) -> Void)? = nil
    /// When and how long the meeting was, for Share; nil while it is live.
    var meetingDate: Date? = nil
    var meetingDuration: TimeInterval = 0
    // A local editable copy; incoming AI/report updates are synchronized below.
    @State private var value: MeetingRecap
    @State private var editing: MeetingRecapEntry?
    @State private var draftRequest: FollowUpDraftRequest?
    @State private var copied = CopyConfirmation()

    init(recap: MeetingRecap, meetingDate: Date? = nil, meetingDuration: TimeInterval = 0, onChange: ((MeetingRecap) -> Void)? = nil) {
        self.recap = recap
        self.onChange = onChange
        self.meetingDate = meetingDate
        self.meetingDuration = meetingDuration
        _value = State(initialValue: recap)
    }

    private var isEditable: Bool { onChange != nil }

    private func save(_ next: MeetingRecap) { value = next; onChange?(next) }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if value.isPartial == true {
                RecapNotice(
                    icon: "text.magnifyingglass",
                    text: "A long meeting: these notes draw on its opening, its close and an even sample of the middle. Check the transcript before relying on them."
                )
            }

            if !value.hasContent {
                Text("Nothing in this conversation needed a note: no decisions, commitments or open questions were captured.")
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }

            if !value.summary.isEmpty {
                RecapSection(title: "Summary", icon: "text.alignleft") {
                    ForEach(value.summary) { item in
                        RecapLine(item: item, marker: .dot)
                    }
                }
            }

            if !value.decisions.isEmpty {
                RecapSection(title: "Decisions", icon: "checkmark.seal") {
                    ForEach(value.decisions) { item in
                        RecapLine(item: item, marker: .icon("checkmark.seal.fill", .statusSuccess))
                    }
                }
            }

            if !value.actions.isEmpty {
                RecapSection(
                    title: "Action items",
                    icon: "checklist",
                    trailing: "\(value.completedActionCount) of \(value.actions.count) done"
                ) {
                    ForEach(value.actions) { item in
                        RecapActionRow(
                            item: item,
                            isEditable: isEditable,
                            toggleDone: { toggleDone(item) },
                            confirm: { confirm(item) },
                            edit: { editing = item }
                        )
                    }
                }
            }

            if !value.openQuestions.isEmpty {
                RecapSection(title: "Open questions", icon: "questionmark.circle") {
                    ForEach(value.openQuestions) { item in
                        RecapLine(item: item, marker: .icon("questionmark.circle.fill", .statusWarning))
                    }
                }
            }

            if value.hasContent {
                footer
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: recap) { _, next in value = next; copied.reset() }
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
            FollowUpDraftEditor(initialText: request.text, recap: value) { text in
                var next = value
                next.followUpDraft = String(text.prefix(12000))
                save(next)
                draftRequest = nil
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider().opacity(0.6)
            HStack(spacing: 8) {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(value.plainText, forType: .string)
                    copied.flash()
                } label: {
                    CopyConfirmationLabel(isCopied: copied.isShown, idle: "Copy notes")
                }
                .buttonStyle(.pill)

                MeetingNotesShareMenu {
                    MeetingNotesExporter.export(
                        recap: value,
                        title: value.title ?? "Meeting notes",
                        date: meetingDate ?? Date(),
                        durationSeconds: meetingDuration
                    )
                }

                if isEditable {
                    Button {
                        draftRequest = FollowUpDraftRequest(text: value.followUpDraft ?? value.suggestedFollowUp)
                    } label: {
                        Label(value.followUpDraft == nil ? "Write follow-up" : "Open follow-up", systemImage: "envelope")
                    }
                    .buttonStyle(.pill)
                    .help("A local draft from these notes. No AI credits; nothing is sent.")

                    if value.followUpDraft != nil {
                        Button("Rebuild") {
                            draftRequest = FollowUpDraftRequest(text: value.suggestedFollowUp)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.brandOrangeSoft)
                        .help("Start the follow-up again from the current notes")
                    }
                }
            }
            if isEditable && !value.actions.isEmpty {
                Text(value.reviewedActionCount == 0
                     ? "Confirm an action to include it in the follow-up."
                     : "The follow-up includes the \(value.reviewedActionCount) confirmed action\(value.reviewedActionCount == 1 ? "" : "s").")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: Actions

    /// A tick is a human decision: it confirms the action as written and marks
    /// it done in one step.
    private func toggleDone(_ item: MeetingRecapEntry) {
        var next = value
        guard let i = next.actions.firstIndex(where: { $0.id == item.id }) else { return }
        if next.actions[i].review == nil {
            next.actions[i].review = Self.review(for: item, completed: true)
        } else {
            next.actions[i].review?.completed.toggle()
        }
        save(next)
    }

    private func confirm(_ item: MeetingRecapEntry) {
        var next = value
        guard let i = next.actions.firstIndex(where: { $0.id == item.id }), next.actions[i].review == nil else { return }
        next.actions[i].review = Self.review(for: item, completed: false)
        save(next)
    }

    static func review(for item: MeetingRecapEntry, completed: Bool) -> MeetingActionReview {
        MeetingActionReview(text: item.text, owner: item.owner ?? "", due: item.due ?? "", completed: completed)
    }
}

// MARK: - Pieces

private struct RecapSection<Content: View>: View {
    let title: String
    let icon: String
    var trailing: String? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.brandOrangeSoft)
                Text(title)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                Spacer()
                if let trailing {
                    Text(trailing)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 9) {
                content
            }
        }
    }
}

private enum RecapMarker {
    case dot
    case icon(String, Color)
}

private struct RecapLine: View {
    let item: MeetingRecapEntry
    let marker: RecapMarker

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Group {
                switch marker {
                case .dot:
                    Circle().fill(Color.primary.opacity(0.45)).frame(width: 5, height: 5)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 4 }
                case .icon(let name, let color):
                    Image(systemName: name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(color)
                }
            }
            .frame(width: 14)

            Text(item.reviewedText)
                .font(.system(size: 14, weight: .regular, design: .rounded))
                .lineSpacing(3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            EvidenceChip(item: item)
        }
    }
}

private struct RecapActionRow: View {
    let item: MeetingRecapEntry
    let isEditable: Bool
    let toggleDone: () -> Void
    let confirm: () -> Void
    let edit: () -> Void

    @State private var isHovering = false

    private var isDone: Bool { item.review?.completed == true }
    private var isConfirmed: Bool { item.review != nil }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button(action: toggleDone) {
                Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(isDone ? Color.statusSuccess : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .disabled(!isEditable)
            .help(isDone ? "Mark as not done" : "Mark as done")
            .accessibilityLabel(isDone ? "Mark \(item.reviewedText) as not done" : "Mark \(item.reviewedText) as done")
            .frame(width: 18)

            VStack(alignment: .leading, spacing: 6) {
                Text(item.reviewedText)
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(isDone ? .secondary : .primary)
                    .strikethrough(isDone, color: .secondary)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 6) {
                    ActionFact(icon: "person", value: item.reviewedOwner, isMissing: item.reviewedOwner == "Not assigned")
                    ActionFact(icon: "calendar", value: item.reviewedDue, isMissing: item.reviewedDue == "Not specified")
                    if isEditable && !isConfirmed {
                        Button("Confirm", action: confirm)
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.brandOrangeSoft)
                            .help("Confirm this action as written. Confirmed actions go into the follow-up.")
                    } else if isConfirmed && !isDone {
                        Label("Confirmed", systemImage: "checkmark")
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isEditable {
                Button(action: edit) {
                    Image(systemName: "pencil")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(isHovering ? 1 : 0.35)
                .help("Edit wording, owner or due date")
                .accessibilityLabel("Edit \(item.reviewedText)")
            }
            EvidenceChip(item: item)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(isHovering ? 0.05 : 0.03))
        )
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.15), value: isDone)
    }
}

private struct ActionFact: View {
    let icon: String
    let value: String
    let isMissing: Bool

    var body: some View {
        Label(isMissing ? (icon == "person" ? "No owner" : "No date") : value, systemImage: icon)
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundStyle(isMissing ? .tertiary : .secondary)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.primary.opacity(isMissing ? 0.03 : 0.06)))
    }
}

/// Where an item came from: the moment in the meeting, with the exact quote
/// on hover and on click.
private struct EvidenceChip: View {
    let item: MeetingRecapEntry
    @State private var showsQuote = false

    var body: some View {
        Button { showsQuote.toggle() } label: {
            Text(item.timeLabel)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.primary.opacity(showsQuote ? 0.12 : 0.05)))
        }
        .buttonStyle(.plain)
        .help("“\(item.quote)”")
        .accessibilityLabel("Said at \(item.timeLabel). Show the quote.")
        .popover(isPresented: $showsQuote, arrowEdge: .trailing) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Said at \(item.timeLabel)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                Text("“\(item.quote)”")
                    .font(.system(size: 13, design: .rounded))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(width: 300, alignment: .leading)
        }
    }
}

struct RecapNotice: View {
    let icon: String
    let text: String
    var color: Color = .statusWarning

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(color)
            Text(text)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(color.opacity(0.09)))
    }
}

/// "How notes work" in one place, behind an info button, instead of five
/// caption lines stacked above the notes on every screen.
struct NotesInfoButton: View {
    var lines: [String]
    @State private var isShown = false

    var body: some View {
        Button { isShown.toggle() } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help("About these notes")
        .accessibilityLabel("About these notes")
        .popover(isPresented: $isShown, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text("About these notes")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                ForEach(lines, id: \.self) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Circle().fill(Color.secondary).frame(width: 4, height: 4)
                            .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
                        Text(line)
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(14)
            .frame(width: 320, alignment: .leading)
        }
    }
}

enum NotesCopy {
    static let basics = [
        "Drafted by AI from the captured speech. Check names, numbers and dates before sharing.",
        "Every point links to the moment it was said. Hover a time to see the exact quote.",
        "Only what people said counts as evidence, never the AI's own answers.",
        "Voice labels are estimates. Correct speakers in the transcript and update the notes."
    ]

    static func credits(canUseAI: Bool) -> String {
        canUseAI
            ? "Creating or updating notes uses AI credits. Reading, editing, copying and the follow-up draft are free and stay on this Mac."
            : "AI notes are part of Pro and Premium."
    }
}

private struct NotesSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ShimmerLine(width: 120)
            ShimmerLine(width: 420)
            ShimmerLine(width: 380)
            ShimmerLine(width: 300)
            ShimmerLine(width: 110).padding(.top, 10)
            ShimmerLine(width: 360)
            ShimmerLine(width: 260)
        }
        .accessibilityLabel("Writing notes")
    }
}

/// Notes are a paid AI feature; say so once, with the way to get them.
private struct NotesPlanPrompt: View {
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "sparkles")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.brandOrange)
            VStack(alignment: .leading, spacing: 6) {
                Text("Notes come with Pro")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                Text("A summary, decisions, action items and open questions from every meeting, each linked to the moment it was said.")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("See plans") {
                    // A URL rather than the tab notification: live notes sit in
                    // the overlay, where the settings window may not exist yet.
                    if let url = URL(string: "meetingflow://settings/Subscription") { NSWorkspace.shared.open(url) }
                }
                .buttonStyle(.pill)
                .padding(.top, 2)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.brandOrange.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.brandOrange.opacity(0.2), lineWidth: 0.7))
    }
}

private struct NotesStatusTag: View {
    let title: String
    let color: Color

    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.13)))
    }
}

// MARK: - Sheets

private struct FollowUpDraftRequest: Identifiable {
    let id = UUID()
    let text: String
}

/// Hands a follow-up draft to the user's mail app as a new, unsent message.
enum FollowUpEmail {
    static let defaultSubject = "Follow-up from our meeting"

    /// A draft that starts with "Subject: …" gives the email its subject;
    /// that line is then left out of the body.
    static func compose(_ draft: String) -> (subject: String, body: String) {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = trimmed.components(separatedBy: .newlines)
        if let first = lines.first, first.lowercased().hasPrefix("subject:") {
            let subject = first.dropFirst("subject:".count).trimmingCharacters(in: .whitespaces)
            let body = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return (subject.isEmpty ? defaultSubject : subject, body)
        }
        return (defaultSubject, trimmed)
    }

    static func mailtoURL(_ draft: String) -> URL? {
        let (subject, body) = compose(draft)
        var components = URLComponents()
        components.scheme = "mailto"
        components.queryItems = [URLQueryItem(name: "subject", value: subject), URLQueryItem(name: "body", value: body)]
        return components.url
    }

    @MainActor
    static func open(_ draft: String) {
        let (subject, body) = compose(draft)
        // The system's compose service works with any mail app and has no
        // URL length limit; mailto is the fallback.
        if let service = NSSharingService(named: .composeEmail), service.canPerform(withItems: [body]) {
            service.subject = subject
            service.perform(withItems: [body])
        } else if let url = mailtoURL(draft) {
            NSWorkspace.shared.open(url)
        }
    }
}

private struct FollowUpDraftEditor: View {
    let recap: MeetingRecap
    let save: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var subject: String
    @State private var message: String
    @State private var copied = CopyConfirmation()
    @State private var confirmDiscard = false
    @State private var showsStyle = false
    @ObservedObject private var writer = FollowUpEmailService.shared
    @ObservedObject private var style = WritingStyleStore.shared
    private let originalText: String
    /// What the text started as (template or AI draft); a real rewrite of it
    /// is the user's own writing and teaches the style.
    @State private var startingText: String

    init(initialText: String, recap: MeetingRecap, save: @escaping (String) -> Void) {
        self.save = save
        self.recap = recap
        originalText = initialText
        _startingText = State(initialValue: initialText)
        let parts = FollowUpEmail.compose(initialText)
        _subject = State(initialValue: parts.subject)
        _message = State(initialValue: parts.body)
    }

    /// Stored as before: a "Subject:" line, a blank line, then the body.
    private var text: String { "Subject: \(subject.trimmingCharacters(in: .whitespaces))\n\n\(message)" }
    private var hasChanges: Bool { FollowUpEmail.compose(text) != FollowUpEmail.compose(originalText) }
    private var wordCount: Int { message.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count }

    private var fieldBackground: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.04))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "envelope.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.statusInfo)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.statusInfo.opacity(0.14)))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Follow-up email").font(.system(size: 17, weight: .bold, design: .rounded))
                    Text("Written from your meeting notes. Check names, dates and decisions before you send it.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Subject").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                TextField("Subject", text: $subject)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(fieldBackground)
                    .accessibilityLabel("Email subject")
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Message").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Text("\(wordCount) words")
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                }
                TextEditor(text: $message)
                    .font(.system(size: 13))
                    .lineSpacing(3)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(fieldBackground)
                    .frame(minHeight: 220)
                    .accessibilityLabel("Follow-up message")
            }

            HStack(spacing: 8) {
                Button {
                    Task { await draftInMyStyle() }
                } label: {
                    Label(writer.isDrafting ? "Drafting…" : "Draft in my style", systemImage: "wand.and.stars")
                        .fixedSize()
                }
                .buttonStyle(.pill)
                .disabled(writer.isDrafting || !writer.canDraft)
                .help(writer.canDraft
                      ? "Rewrite this email from the notes in your own voice. Uses AI credits."
                      : "Available on plans with meeting notes.")
                Button(style.samples.isEmpty ? "Teach my style…" : "Style: \(style.samples.count) sample\(style.samples.count == 1 ? "" : "s")") {
                    showsStyle = true
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(Color.brandOrangeSoft)
                Spacer()
                if let error = writer.error {
                    Text(error)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.statusWarning)
                        .lineLimit(2)
                }
            }

            HStack(spacing: 8) {
                Button("Close") { if hasChanges { confirmDiscard = true } else { dismiss() } }
                    .buttonStyle(.pill)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(message, forType: .string)
                    copied.flash()
                } label: {
                    CopyConfirmationLabel(isCopied: copied.isShown, idle: "Copy")
                }
                .buttonStyle(.pill)
                Button("Save draft") { commit() }
                    .buttonStyle(.pill)
                Button {
                    commit()
                    FollowUpEmail.open(text)
                } label: {
                    Label("Open email", systemImage: "paperplane.fill")
                        .fixedSize()
                }
                .buttonStyle(.pillProminent)
                .keyboardShortcut(.defaultAction)
                .help("Save, then open this as a new email in your mail app. Nothing is sent until you press Send there.")
            }
        }
        .padding(22)
        .frame(width: 580, height: 560)
        .interactiveDismissDisabled(hasChanges)
        .confirmationDialog("Discard unsaved draft changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard changes", role: .destructive) { dismiss() }
            Button("Keep editing", role: .cancel) { }
        }
        .onChange(of: message) { _, _ in copied.reset() }
        .sheet(isPresented: $showsStyle) { WritingStyleSheet() }
        .onAppear { style.load(scopeID: LocalDataScope.scopeID(for: SupabaseService.shared.currentUser?.id)) }
    }

    private func commit() {
        FollowUpEmailService.shared.learnFromEdit(original: startingText, saved: text)
        save(text)
    }

    private func draftInMyStyle() async {
        guard let draft = await writer.draft(recap: recap, title: recap.title ?? "") else { return }
        let parts = FollowUpEmail.compose(draft)
        subject = parts.subject
        message = parts.body
        startingText = draft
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
        VStack(alignment: .leading, spacing: 14) {
            Text("Edit action").font(.system(size: 17, weight: .bold, design: .rounded))
            VStack(alignment: .leading, spacing: 4) { Text("Action").font(.caption).foregroundStyle(.secondary); TextField("Action", text: $text).accessibilityLabel("Action") }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) { Text("Owner").font(.caption).foregroundStyle(.secondary); TextField("Not assigned", text: $owner).accessibilityLabel("Action owner") }
                VStack(alignment: .leading, spacing: 4) { Text("Due").font(.caption).foregroundStyle(.secondary); TextField("Not specified", text: $due).accessibilityLabel("Action due date") }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Said at \(item.timeLabel)").font(.caption).foregroundStyle(.secondary)
                Text("“\(item.quote)”").font(.system(size: 12, design: .rounded)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
            Text("Saving confirms the action. The quote stays as it was said.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Cancel") { dismiss() }.buttonStyle(.pill)
                Spacer()
                Button("Save") {
                    save(MeetingActionReview(text: String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600)),
                        owner: String(owner.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)),
                        due: String(due.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)), completed: item.review?.completed ?? false))
                }
                .buttonStyle(.pillProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.textFieldStyle(.roundedBorder).padding(20).frame(width: 440)
    }
}

// MARK: - Live notes (during a meeting)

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
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text("Live notes")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                    NotesInfoButton(lines: NotesCopy.basics + [
                        "Live notes update when you ask, not on every sentence. Stopping the meeting saves them with the transcript.",
                        NotesCopy.credits(canUseAI: subscription.canUseAIInsights)
                    ])
                    Spacer()
                    if notes.isUpdating { ProgressView().controlSize(.small) }
                    if subscription.canUseAIInsights {
                        Button(updateTitle) { notes.update() }
                            .buttonStyle(.pillProminent)
                            .disabled(!notes.canUpdate || !notes.hasChanges || context.history.allSatisfy { $0.speaker == .ai })
                    }
                }
                Text(statusLine)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                if subscription.canUseAIInsights && !subscription.canStartBillableRequest {
                    Text(subscription.outOfCreditsMessage)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.statusWarning)
                }
                if let error = notes.error {
                    Text(error)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.statusWarning)
                }
            }
            .padding(14)
            Divider()
            ScrollView {
                Group {
                    if !subscription.canUseAIInsights {
                        NotesPlanPrompt()
                    } else if let recap = notes.recap {
                        MeetingRecapView(recap: recap, onChange: notes.edit)
                    } else if notes.isUpdating {
                        NotesSkeleton()
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("Catch up without breaking focus", systemImage: "note.text")
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                            Text("When there is something to capture, choose Create notes for a summary, decisions, action items and open questions so far.")
                                .font(.system(size: 13, design: .rounded))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Check speakers in the transcript", action: onShowTranscript)
                                .buttonStyle(.plain)
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(Color.brandOrangeSoft)
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .onReceive(clock) { tick = $0 }
    }

    private var statusLine: String {
        if let updated = notes.updatedAt {
            let fresh = notes.newTurnCount
            return "Updated \(updated.formatted(date: .omitted, time: .shortened))"
                + (fresh > 0 ? " · \(fresh) new line\(fresh == 1 ? "" : "s") since" : " · up to date")
        }
        let count = notes.newTurnCount
        return count == 0 ? "Waiting for conversation" : "\(count) line\(count == 1 ? "" : "s") of conversation so far"
    }

    private var updateTitle: String {
        if notes.isUpdating { return "Updating…" }
        if !notes.hasChanges && notes.recap != nil { return "Up to date" }
        if notes.waitSeconds > 0 { return "Update in \(notes.waitSeconds)s" }
        return notes.recap == nil ? "Create notes" : "Update notes"
    }
}

// MARK: - Saved notes (after a meeting)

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
    private var canRun: Bool {
        needsUpdate && hasSpeech && !reports.isLoadingInsights
            && subscription.canUseAIInsights && subscription.canStartBillableRequest
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header

            if subscription.canUseAIInsights && !subscription.canStartBillableRequest && needsUpdate && hasSpeech {
                RecapNotice(icon: "creditcard", text: subscription.outOfCreditsMessage)
            }
            if isThisReport, let error = reports.insightsError {
                RecapNotice(icon: "exclamationmark.triangle", text: error)
            }
            if current.recap != nil && needsUpdate && hasSpeech && !busy {
                RecapNotice(
                    icon: "arrow.triangle.2.circlepath",
                    text: current.recap?.sourceFingerprint == nil
                        ? "These notes were saved before coverage was tracked. Update them to check against the full conversation."
                        : "The conversation or speaker names changed after these notes were written. Update to include the changes.",
                    color: .statusInfo
                )
            }

            if busy && current.recap == nil {
                NotesSkeleton()
            } else if let recap = current.recap {
                MeetingRecapView(
                    recap: recap,
                    meetingDate: current.date.addingTimeInterval(-current.durationSeconds),
                    meetingDuration: current.durationSeconds
                ) { reports.updateRecap($0, for: current) }
                    .opacity(busy ? 0.5 : 1)
            } else if !subscription.canUseAIInsights {
                NotesPlanPrompt()
            } else if !hasSpeech {
                Text("No speech was captured in this meeting, so there is nothing to take notes from.")
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            } else {
                notesPrompt
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("Meeting notes")
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                    if let tag = statusTag {
                        NotesStatusTag(title: tag.0, color: tag.1)
                    }
                    NotesInfoButton(lines: NotesCopy.basics + [NotesCopy.credits(canUseAI: subscription.canUseAIInsights)])
                }
                if let time = current.recap?.generatedAt {
                    Text("Written \(time.formatted(date: .abbreviated, time: .shortened)) · Review before sharing")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if busy { ProgressView().controlSize(.small) }
            if subscription.canUseAIInsights && hasSpeech && (needsUpdate || busy) {
                Button(busy ? "Writing…" : current.recap == nil ? "Create notes" : "Update notes") {
                    reports.finalizeNotes(for: current, turns: turns)
                }
                .buttonStyle(.pillProminent)
                .disabled(!canRun)
            }
        }
    }

    private var statusTag: (String, Color)? {
        guard let recap = current.recap else { return nil }
        if busy { return ("Updating", .statusInfo) }
        if !hasSpeech { return nil }
        return recap.needsUpdate(for: turns) ? ("Out of date", .statusWarning) : ("Up to date", .statusSuccess)
    }

    private var notesPrompt: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Turn this conversation into notes you can share.")
                .font(.system(size: 14, weight: .semibold, design: .rounded))
            VStack(alignment: .leading, spacing: 7) {
                promptPoint("text.alignleft", "A short summary of what was discussed")
                promptPoint("checkmark.seal", "Decisions that were actually agreed")
                promptPoint("checklist", "Action items with owners and dates, ready to tick off")
                promptPoint("questionmark.circle", "Questions left open")
            }
            Text("Each point links back to the moment it was said.")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.tertiary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.03)))
    }

    private func promptPoint(_ icon: String, _ text: String) -> some View {
        Label {
            Text(text).font(.system(size: 13, design: .rounded)).foregroundStyle(.secondary)
        } icon: {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.brandOrangeSoft)
        }
    }
}
